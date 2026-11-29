// Point d'entree unique (port ENTREE_PORT, 8099 par defaut)
// Permet d'exposer les deux services par UN SEUL tunnel ngrok :
//   /patients...    -> Service Patient    (PATIENT_SERVICE_URL)
//   /couvertures... -> Service Couverture (COUVERTURE_SERVICE_URL)
//   /health         -> etat des deux services
// Les chemins restent ceux de interfaces.md : les autres membres ne changent que l'URL de base.
// Ce n'est pas une API Gateway (c'est le role de Kong, tache 10) : un simple relais pour les tests a distance.
const http = require('http');
const config = require('../config');

const ENTETES_JSON = { 'Content-Type': 'application/json; charset=utf-8', 'Access-Control-Allow-Origin': '*' };

function repondre(res, status, corps, entetes = {}) {
  res.writeHead(status, { ...ENTETES_JSON, ...entetes });
  res.end(JSON.stringify(corps));
}

// Choisit le service cible selon le debut du chemin.
function cibleDe(chemin) {
  if (chemin === '/patients' || chemin.startsWith('/patients/') || chemin.startsWith('/patients?')) {
    return { nom: 'Patient', url: config.patientServiceUrl };
  }
  if (chemin === '/couvertures' || chemin.startsWith('/couvertures/') || chemin.startsWith('/couvertures?')) {
    return { nom: 'Couverture', url: config.couvertureServiceUrl };
  }
  return null;
}

// Mot de passe optionnel (Basic Auth). Les requetes OPTIONS (preflight CORS des navigateurs)
// ne portent jamais d'identifiants : on les laisse passer.
const authActive = config.entreeUtilisateur !== '' && config.entreeMotDePasse !== '';
const authAttendue = 'Basic ' + Buffer.from(`${config.entreeUtilisateur}:${config.entreeMotDePasse}`).toString('base64');

function autorise(req) {
  return !authActive || req.method === 'OPTIONS' || req.headers.authorization === authAttendue;
}

// Relaie la requete telle quelle (methode, en-tetes, corps) et renvoie la reponse du service.
function relayer(req, res, cible) {
  const url = new URL(req.url, cible.url);
  const entetes = { ...req.headers, host: url.host };
  delete entetes.authorization; // les identifiants du tunnel ne concernent pas les services

  const sortant = http.request(url, { method: req.method, headers: entetes, timeout: 15000 }, (rep) => {
    res.writeHead(rep.statusCode, rep.headers);
    rep.pipe(res);
  });
  sortant.on('timeout', () => sortant.destroy(new Error('delai depasse')));
  sortant.on('error', () => {
    if (!res.headersSent) repondre(res, 503, { erreur: `Service ${cible.nom} injoignable` });
    else res.end();
  });
  req.pipe(sortant);
}

// Etat d'un service : 'ok' ou 'injoignable' (delai 3 s).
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
    return repondre(res, 401, { erreur: 'Identifiants requis' }, { 'WWW-Authenticate': 'Basic realm="MediLink tache 2"' });
  }

  if (req.url === '/health' || req.url.startsWith('/health?')) {
    const [patient, couverture] = await Promise.all([etat(config.patientServiceUrl), etat(config.couvertureServiceUrl)]);
    const ok = patient === 'ok' && couverture === 'ok';
    return repondre(res, ok ? 200 : 503, { statut: ok ? 'ok' : 'degrade', service: 'entree', services: { patient, couverture } });
  }

  const cible = cibleDe(req.url);
  if (!cible) return repondre(res, 404, { erreur: `Route inconnue : ${req.method} ${req.url.split('?')[0]}` });
  relayer(req, res, cible);
});

serveur.on('error', (err) => {
  if (err.code === 'EADDRINUSE') {
    console.error(`[entree] le port ${config.entreePort} est deja utilise : changer ENTREE_PORT dans .env`);
  } else {
    console.error("[entree] impossible de demarrer :", err.message);
  }
  process.exit(1);
});

serveur.listen(config.entreePort, '0.0.0.0', () => {
  console.log(`[entree] a l'ecoute sur 0.0.0.0:${config.entreePort}`);
  console.log(`[entree] /patients -> ${config.patientServiceUrl} | /couvertures -> ${config.couvertureServiceUrl}`);
  console.log(`[entree] mot de passe : ${authActive ? 'active' : 'desactive'}`);
});
