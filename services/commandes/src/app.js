const express = require('express');
const { journalRequetes } = require('./journal');
const { pool, withTransaction } = require('./db');
const { HttpError, wrap } = require('./errors');
const { nextCommandeId } = require('./ids');
const { STATUTS, calculerMontant, transitionValide } = require('./logic');

const num = (v) => (v === null || v === undefined ? v : Number(v));

function commandeJson(c) {
  return {
    commandeId: c.id,
    codeArticle: c.code_article,
    fournisseur: c.fournisseur,
    quantite: c.quantite,
    prixUnitaire: num(c.prix_unitaire),
    montant: num(c.montant),
    statut: c.statut,
  };
}

async function lireCommande(db, id, forUpdate = false) {
  const { rows } = await db.query(`SELECT * FROM commande WHERE id = $1${forUpdate ? ' FOR UPDATE' : ''}`, [id]);
  if (!rows[0]) throw new HttpError(404, `Commande introuvable : ${id}`);
  return rows[0];
}

function createApp() {
  const app = express();
  app.use(journalRequetes('commandes'));
  app.use(express.json());

  app.get('/health', wrap(async (req, res) => {
    await pool.query('SELECT 1');
    res.json({ status: 'UP', service: 'commandes' });
  }));

  // Propose une commande pour un article sous le seuil (fournisseur, quantite et prix habituels)
  app.post('/commandes/proposition', wrap(async (req, res) => {
    const { codeArticle, stockActuel, seuil } = req.body || {};
    if (!codeArticle) throw new HttpError(400, 'codeArticle requis');
    for (const [nom, v] of [['stockActuel', stockActuel], ['seuil', seuil]]) {
      if (!Number.isFinite(v) || v < 0) throw new HttpError(400, `${nom} : nombre >= 0 requis`);
    }
    const commande = await withTransaction(async (client) => {
      const f = await client.query('SELECT * FROM fournisseur_article WHERE code_article = $1', [codeArticle]);
      if (!f.rows[0]) throw new HttpError(404, `Aucun fournisseur pour l'article : ${codeArticle}`);
      const { fournisseur, prix_unitaire: prix, quantite_cmd: quantite } = f.rows[0];
      const id = await nextCommandeId(client);
      const { rows } = await client.query(
        `INSERT INTO commande (id, code_article, fournisseur, quantite, prix_unitaire, montant, statut)
         VALUES ($1,$2,$3,$4,$5,$6,'PROPOSEE') RETURNING *`,
        [id, codeArticle, fournisseur, quantite, prix, calculerMontant(quantite, Number(prix))]
      );
      return rows[0];
    });
    res.status(201).json(commandeJson(commande));
  }));

  app.get('/commandes/:id', wrap(async (req, res) => {
    res.json(commandeJson(await lireCommande(pool, req.params.id)));
  }));

  app.put('/commandes/:id/statut', wrap(async (req, res) => {
    const { statut } = req.body || {};
    if (!STATUTS.includes(statut)) throw new HttpError(400, `statut invalide, attendu : ${STATUTS.join(', ')}`);
    const c = await withTransaction(async (client) => {
      const cur = await lireCommande(client, req.params.id, true);
      if (!transitionValide(cur.statut, statut)) {
        throw new HttpError(409, `Transition refusee : ${cur.statut} -> ${statut}`);
      }
      const { rows } = await client.query('UPDATE commande SET statut = $1 WHERE id = $2 RETURNING *', [statut, req.params.id]);
      return rows[0];
    });
    res.json(commandeJson(c));
  }));

  // Enregistre la livraison : statut LIVREE + date de livraison
  app.post('/commandes/:id/reception', wrap(async (req, res) => {
    const c = await withTransaction(async (client) => {
      const cur = await lireCommande(client, req.params.id, true);
      // Livraison possible une fois la commande validee ou envoyee ; pas depuis PROPOSEE ni apres facturation
      if (!['VALIDEE', 'ENVOYEE', 'LIVREE'].includes(cur.statut)) {
        throw new HttpError(409, `Reception impossible depuis le statut ${cur.statut}`);
      }
      const { rows } = await client.query(
        `UPDATE commande SET statut = 'LIVREE', date_livraison = CURRENT_DATE WHERE id = $1 RETURNING *`,
        [req.params.id]
      );
      return rows[0];
    });
    res.json(commandeJson(c));
  }));

  app.use((req, res) => res.status(404).json({ error: `Route inconnue : ${req.method} ${req.path}` }));
  // eslint-disable-next-line no-unused-vars
  app.use((err, req, res, next) => {
    if (err.type === 'entity.parse.failed') return res.status(400).json({ error: 'JSON invalide' });
    if (err.status) return res.status(err.status).json({ error: err.message });
    console.error(err);
    res.status(500).json({ error: 'Erreur interne' });
  });

  return app;
}

module.exports = { createApp };
