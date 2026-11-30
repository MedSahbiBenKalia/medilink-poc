// Faux services du processus 2 pour tester le BPMN SEUL (sans les services des taches 3, 4 et sans ESB Gestion).
// Un seul serveur, port 8091 (MOCK_PORT pour le changer). Aucune dependance : node mock_processus2.js
//   POST /commandes/proposition               (Service Commandes, tache 4)  -> 201
//   PUT  /commandes/{id}/statut               -> 200
//   POST /commandes/{id}/reception            -> 200 (statut LIVREE)
//   POST /receptions                          (Service Stock, tache 3)     -> 201
//   POST /esb-gestion/commandes               (ESB Gestion, tache 7)       -> accuse du fournisseur
//   POST /esb-gestion/sage/factures-fournisseurs                           -> 201
//   POST /fournisseurs/commandes              (faux fournisseur, tache 5)  -> accuse RECUE
//   (pour jouer le faux fournisseur de l'ESB Gestion : MOCK_PORT=8104 node mock_processus2.js)
// Articles : PARA500 (1000 DT), AMOX1G (1000 DT), CHER (3000 DT : pour tester la validation du DAF, > 2000 DT).
const http = require('http');
const PORT = +process.env.MOCK_PORT || 8091;
const ARTICLES = { PARA500: ['SIPHAT', 2.0, 500], AMOX1G: ['SAIPH', 5.0, 200], CHER: ['SIPHAT', 10.0, 300] };
let compteur = 0;

const lire = (req) => new Promise((ok) => { let b = ''; req.on('data', (c) => (b += c)); req.on('end', () => ok(b)); });
const repondre = (res, code, obj) => {
  res.writeHead(code, { 'Content-Type': 'application/json' });
  res.end(obj === undefined ? '' : JSON.stringify(obj));
};

http.createServer(async (req, res) => {
  const texte = await lire(req);
  console.log(`${req.method} ${req.url} ${texte}`);
  let b = {};
  try { b = texte ? JSON.parse(texte) : {}; } catch (e) { return repondre(res, 400, { error: 'JSON invalide' }); }
  const u = req.url;
  if (req.method === 'POST' && u === '/commandes/proposition') {
    const a = ARTICLES[b.codeArticle];
    if (!a) return repondre(res, 404, { error: 'Aucun fournisseur pour l\'article : ' + b.codeArticle });
    compteur++;
    return repondre(res, 201, { commandeId: 'CMD-' + String(compteur).padStart(4, '0'), codeArticle: b.codeArticle,
      fournisseur: a[0], quantite: a[2], prixUnitaire: a[1], montant: a[1] * a[2], statut: 'PROPOSEE' });
  }
  if (req.method === 'PUT' && /^\/commandes\/[^/]+\/statut$/.test(u)) return repondre(res, 200, { statut: b.statut });
  if (req.method === 'POST' && /^\/commandes\/[^/]+\/reception$/.test(u)) return repondre(res, 200, { statut: 'LIVREE' });
  if (req.method === 'POST' && u === '/receptions') return repondre(res, 201, { ok: true });
  if (req.method === 'POST' && u === '/esb-gestion/commandes')
    return repondre(res, 200, { commandeId: b.commandeId, statut: 'RECUE', delaiLivraisonJours: 2 });
  if (req.method === 'POST' && u === '/esb-gestion/sage/factures-fournisseurs')
    return repondre(res, 201, { commandeId: b.commandeId, statut: 'ENREGISTREE' });
  if (req.method === 'POST' && u === '/fournisseurs/commandes')
    return repondre(res, 200, { commandeId: b.commandeId, statut: 'RECUE', delaiLivraisonJours: 2 });
  repondre(res, 404, { error: 'Route inconnue : ' + req.method + ' ' + u });
}).listen(PORT, () => console.log('Faux services du processus 2 sur le port ' + PORT));
