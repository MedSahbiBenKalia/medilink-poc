// Point d'entrée unique (port ENTREE_PORT, 8099 par défaut)
// Permet d'exposer les deux services par UN SEUL tunnel ngrok :
//   /sejours...      -> Service Séjour & Actes  (SEJOUR_SERVICE_URL)
//   /lits...         -> Service Séjour & Actes  (SEJOUR_SERVICE_URL)
//   /stocks...       -> Service Stock Pharmacie (STOCK_SERVICE_URL)
//   /consommations...-> Service Stock Pharmacie (STOCK_SERVICE_URL)
//   /receptions...   -> Service Stock Pharmacie (STOCK_SERVICE_URL)
//   /health          -> état des deux services
// Les chemins restent ceux d'interfaces.md : les autres membres ne changent que l'URL de base.
// Ce n'est pas une API Gateway (c'est le rôle de Kong, tâche 10) : simple relais pour les tests à distance.
const http = require('http');
const config = require('../config');

const ENTETES_JSON = { 'Content-Type': 'application/json; charset=utf-8', 'Access-Control-Allow-Origin': '*' };

function repondre(res, status, corps, entetes = {}) {
  res.writeHead(status, { ...ENTETES_JSON, ...entetes });
  res.end(JSON.stringify(corps));
}

// Choisit le service cible selon le début du chemin.
function cibleDe(chemin) {
  // Service Séjour & Actes
  if (
    chemin === '/sejours' || chemin.startsWith('/sejours/') || chemin.startsWith('/sejours?') ||
    chemin === '/lits' || chemin.startsWith('/lits/') || chemin.startsWith('/lits?')
  ) {
    return { nom: 'Sejour', url: config.sejourServiceUrl };
  }
  // Service Stock Pharmacie
  if (
    chemin === '/stocks' || chemin.startsWith('/stocks/') || chemin.startsWith('/stocks?') ||
    chemin === '/consommations' || chemin.startsWith('/consommations/') || chemin.startsWith('/consommations?') ||
    chemin === '/receptions' || chemin.startsWith('/receptions/') || chemin.startsWith('/receptions?')
  ) {
    return { nom: 'Stock', url: config.stockServiceUrl };
  }
  return null;
}

// Mot de passe optionnel (Basic Auth). Les requêtes OPTIONS (preflight CORS) passent sans identifiants.
const authActive = config.entreeUtilisateur !== '' && config.entreeMotDePasse !== '';
const authAttendue = 'Basic ' + Buffer.from(`${config.entreeUtilisateur}:${config.entreeMotDePasse}`).toString('base64');

function autorise(req) {
  return !authActive || req.method === 'OPTIONS' || req.headers.authorization === authAttendue;
}

// Relaie la requête telle quelle (méthode, en-têtes, corps) et renvoie la réponse du service.
function relayer(req, res, cible) {
  const url = new URL(req.url, cible.url);
  const entetes = { ...req.headers, host: url.host };
  delete entetes.authorization; // les identifiants du tunnel ne concernent pas les services

  const sortant = http.request(url, { method: req.method, headers: entetes, timeout: 15000 }, (rep) => {
    res.writeHead(rep.statusCode, rep.headers);
    rep.pipe(res);
  });
  sortant.on('timeout', () => sortant.destroy(new Error('délai dépassé')));
  sortant.on('error', () => {
    if (!res.headersSent) repondre(res, 503, { erreur: `Service ${cible.nom} injoignable` });
    else res.end();
  });
  req.pipe(sortant);
}

// État d'un service : 'ok' ou 'injoignable' (délai 3 s).
function etat(urlBase) {
  return new Promise((resolve) => {
    const r = http.get(new URL('/health', urlBase), { timeout: 3000 }, (rep) => {
      rep.resume();
      resolve(rep.statusCode === 200 ? 'ok' : 'injoignable');
    });
    r.on('timeout', () => r.destroy());
    r.on('error', () => resolve('injoignable'));
  });
}

const serveur = http.createServer(async (req, res) => {
  if (!autorise(req)) {
    return repondre(res, 401, { erreur: 'Identifiants requis' }, { 'WWW-Authenticate': 'Basic realm="MediLink tache 3"' });
  }

  if (req.url === '/health' || req.url.startsWith('/health?')) {
    const [sejour, stock] = await Promise.all([etat(config.sejourServiceUrl), etat(config.stockServiceUrl)]);
    const ok = sejour === 'ok' && stock === 'ok';
    return repondre(res, ok ? 200 : 503, { statut: ok ? 'ok' : 'degrade', service: 'entree', services: { sejour, stock } });
  }

  const cible = cibleDe(req.url);
  if (!cible) return repondre(res, 404, { erreur: `Route inconnue : ${req.method} ${req.url.split('?')[0]}` });
  relayer(req, res, cible);
});

serveur.on('error', (err) => {
  if (err.code === 'EADDRINUSE') {
    console.error(`[entree] le port ${config.entreePort} est déjà utilisé : changer ENTREE_PORT dans .env`);
  } else {
    console.error('[entree] impossible de démarrer :', err.message);
  }
  process.exit(1);
});

serveur.listen(config.entreePort, '0.0.0.0', () => {
  console.log(`[entree] à l'écoute sur 0.0.0.0:${config.entreePort}`);
  console.log(`[entree] /sejours /lits -> ${config.sejourServiceUrl} | /stocks /consommations /receptions -> ${config.stockServiceUrl}`);
  console.log(`[entree] mot de passe : ${authActive ? 'activé' : 'désactivé'}`);
});
