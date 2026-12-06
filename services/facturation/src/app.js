const express = require('express');
const { journalRequetes } = require('./journal');
const config = require('./config');
const { pool, withTransaction } = require('./db');
const { HttpError, wrap } = require('./errors');
const { nextId } = require('./ids');
const { calculerFacture, validerActes } = require('./logic');

const regles = { seuilControle: config.seuilControle, tauxOrganisme: config.tauxOrganisme };
const num = (v) => (v === null || v === undefined ? v : Number(v));

async function chargerTarifs(db) {
  const { rows } = await db.query('SELECT code, prix FROM tarif');
  return new Map(rows.map((r) => [r.code, Number(r.prix)]));
}

function factureJson(f) {
  return {
    factureId: f.id,
    ipg: f.ipg,
    sejourId: f.sejour_id,
    montantTotal: num(f.montant_total),
    partOrganisme: num(f.part_organisme),
    partPatient: num(f.part_patient),
    aControler: f.a_controler,
    anomalie: f.anomalie,
  };
}

async function lireFacture(db, id) {
  const { rows } = await db.query('SELECT * FROM facture WHERE id = $1', [id]);
  if (!rows[0]) throw new HttpError(404, `Facture introuvable : ${id}`);
  return rows[0];
}

async function insererLignes(client, factureId, lignes) {
  for (const l of lignes) {
    await client.query(
      'INSERT INTO facture_ligne (facture_id, code_acte, quantite, prix_unitaire, montant) VALUES ($1,$2,$3,$4,$5)',
      [factureId, l.codeActe, l.quantite, l.prixUnitaire, l.montant]
    );
  }
}

async function bordereauJson(db, b) {
  const f = await lireFacture(db, b.facture_id);
  const { rows } = await db.query(
    'SELECT code_acte, SUM(quantite)::int AS quantite, SUM(montant) AS montant FROM facture_ligne WHERE facture_id = $1 GROUP BY code_acte ORDER BY MIN(id)',
    [b.facture_id]
  );
  return {
    bordereauId: b.id,
    version: b.version,
    factureId: b.facture_id,
    ipg: f.ipg,
    numeroAssure: f.numero_assure,
    organisme: f.organisme,
    montantOrganisme: num(f.part_organisme),
    actes: rows.map((r) => ({ codeActe: r.code_acte, quantite: r.quantite, montant: num(r.montant) })),
    statut: b.statut,
  };
}

function createApp() {
  const app = express();
  app.use(journalRequetes('facturation'));
  app.use(express.json());

  app.get('/health', wrap(async (req, res) => {
    await pool.query('SELECT 1');
    res.json({ status: 'UP', service: 'facturation' });
  }));

  // --- Factures ---------------------------------------------------------------
  app.post('/factures', wrap(async (req, res) => {
    const b = req.body || {};
    for (const champ of ['ipg', 'sejourId', 'numeroAssure', 'organisme']) {
      if (!b[champ]) throw new HttpError(400, `${champ} requis`);
    }
    const erreur = validerActes(b.actes);
    if (erreur) throw new HttpError(400, erreur);

    const facture = await withTransaction(async (client) => {
      const calc = calculerFacture(b.actes, await chargerTarifs(client), regles);
      const id = await nextId(client, 'facture', 'FAC');
      const { rows } = await client.query(
        `INSERT INTO facture (id, ipg, sejour_id, numero_assure, organisme, date_facture,
                              montant_total, part_organisme, part_patient, a_controler, anomalie)
         VALUES ($1,$2,$3,$4,$5,COALESCE($6::date, CURRENT_DATE),$7,$8,$9,$10,$11) RETURNING *`,
        [id, b.ipg, b.sejourId, b.numeroAssure, b.organisme, b.dateSortie || null,
         calc.montantTotal, calc.partOrganisme, calc.partPatient, calc.aControler, calc.anomalie]
      );
      await insererLignes(client, id, calc.lignes);
      return rows[0];
    });
    res.status(201).json(factureJson(facture));
  }));

  // Lecture d'une facture (utile a l'ESB Gestion pour /sage/factures)
  app.get('/factures/:id', wrap(async (req, res) => {
    const f = await lireFacture(pool, req.params.id);
    const { rows } = await pool.query(
      'SELECT code_acte, quantite, prix_unitaire, montant FROM facture_ligne WHERE facture_id = $1 ORDER BY id',
      [f.id]
    );
    res.json({
      ...factureJson(f),
      numeroAssure: f.numero_assure,
      organisme: f.organisme,
      dateFacture: f.date_facture,
      statut: f.statut,
      actes: rows.map((r) => ({ codeActe: r.code_acte, quantite: r.quantite, prixUnitaire: num(r.prix_unitaire), montant: num(r.montant) })),
    });
  }));

  app.post('/factures/:id/encaissement', wrap(async (req, res) => {
    const montant = Number(req.body && req.body.montant);
    if (!Number.isFinite(montant) || montant <= 0) throw new HttpError(400, 'montant > 0 requis');
    const result = await withTransaction(async (client) => {
      const f = await lireFacture(client, req.params.id);
      await client.query('INSERT INTO encaissement (facture_id, montant) VALUES ($1,$2)', [f.id, montant]);
      const { rows } = await client.query('SELECT COALESCE(SUM(montant),0) AS total FROM encaissement WHERE facture_id = $1', [f.id]);
      const encaisse = Number(rows[0].total);
      const reste = Math.max(0, Math.round((Number(f.part_patient) - encaisse) * 1000) / 1000);
      const statut = reste === 0 ? 'ENCAISSEE' : f.statut;
      await client.query('UPDATE facture SET statut = $1 WHERE id = $2', [statut, f.id]);
      return { factureId: f.id, montantEncaisse: encaisse, resteAPayer: reste, statut };
    });
    res.status(201).json(result);
  }));

  app.put('/factures/:id/controle', wrap(async (req, res) => {
    const { decision } = req.body || {}; // commentaire (optionnel) accepte mais non stocke
    if (!['VALIDEE', 'REFUSEE'].includes(decision)) throw new HttpError(400, 'decision requise : VALIDEE ou REFUSEE');
    const f = await withTransaction(async (client) => {
      await lireFacture(client, req.params.id);
      const { rows } = await client.query(
        'UPDATE facture SET statut = $1, a_controler = FALSE WHERE id = $2 RETURNING *',
        [decision, req.params.id]
      );
      return rows[0];
    });
    res.json({ ...factureJson(f), statut: f.statut });
  }));

  // --- Bordereaux -------------------------------------------------------------
  app.post('/bordereaux', wrap(async (req, res) => {
    const { factureId } = req.body || {};
    if (!factureId) throw new HttpError(400, 'factureId requis');
    const b = await withTransaction(async (client) => {
      await lireFacture(client, factureId);
      const dejaLa = await client.query('SELECT id FROM bordereau WHERE facture_id = $1', [factureId]);
      if (dejaLa.rows[0]) throw new HttpError(409, `Bordereau deja cree pour ${factureId} : ${dejaLa.rows[0].id}`);
      const id = await nextId(client, 'bordereau', 'BRD');
      const { rows } = await client.query(
        'INSERT INTO bordereau (id, facture_id, version, statut) VALUES ($1,$2,1,\'ENVOYE\') RETURNING *',
        [id, factureId]
      );
      return rows[0];
    });
    res.status(201).json(await bordereauJson(pool, b));
  }));

  // Correction apres rejet : meme id, version + 1. Si "actes" est fourni, la facture est recalculee.
  app.put('/bordereaux/:id/correction', wrap(async (req, res) => {
    const { actes } = req.body || {};
    if (actes !== undefined) {
      const erreur = validerActes(actes);
      if (erreur) throw new HttpError(400, erreur);
    }
    const b = await withTransaction(async (client) => {
      const cur = await client.query('SELECT * FROM bordereau WHERE id = $1 FOR UPDATE', [req.params.id]);
      if (!cur.rows[0]) throw new HttpError(404, `Bordereau introuvable : ${req.params.id}`);
      const factureId = cur.rows[0].facture_id;
      if (actes !== undefined) {
        const calc = calculerFacture(actes, await chargerTarifs(client), regles);
        await client.query('DELETE FROM facture_ligne WHERE facture_id = $1', [factureId]);
        await insererLignes(client, factureId, calc.lignes);
        await client.query(
          `UPDATE facture SET montant_total=$1, part_organisme=$2, part_patient=$3, a_controler=$4, anomalie=$5 WHERE id=$6`,
          [calc.montantTotal, calc.partOrganisme, calc.partPatient, calc.aControler, calc.anomalie, factureId]
        );
      }
      const { rows } = await client.query(
        `UPDATE bordereau SET version = version + 1, statut = 'ENVOYE', motif_rejet = NULL WHERE id = $1 RETURNING *`,
        [req.params.id]
      );
      return rows[0];
    });
    res.json(await bordereauJson(pool, b));
  }));

  // --- Erreurs ----------------------------------------------------------------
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
