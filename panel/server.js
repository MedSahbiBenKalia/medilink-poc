#!/usr/bin/env node
// Panneau de pilotage MediLink : demarre les briques, joue les processus 1 et 2, en un clic.
//   node server.js                                  (1 PC : config/local.json)
//   node server.js --config config/multi.json --machine laptop   (plusieurs machines)
// Aucune dependance npm : Node.js 18+ suffit.
'use strict';
const http = require('http');
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const os = require('os');
const { chargerConfig } = require('./lib/config');
const { ErreurApi } = require('./lib/util');
const creerMachine = require('./lib/machine');
const creerProcessus = require('./lib/processus');
const creerHub = require('./lib/hub');

const cfg = chargerConfig(process.argv.slice(2));
const machine = creerMachine(cfg);
const processus = creerProcessus(cfg);
const hub = creerHub(cfg, machine, processus);

const PUBLIC = path.join(__dirname, 'public');
const TYPES = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8', '.svg': 'image/svg+xml', '.json': 'application/json' };

const COMPTES = [
  { compte: 'demo / demo', role: 'Administrateur Camunda (Cockpit, Admin)' },
  { compte: 'accueil1 / accueil1', role: 'Accueil : admission, ouverture du sejour, encaissement' },
  { compte: 'medecin1 / medecin1', role: 'Soins' },
  { compte: 'factu1 / factu1', role: 'Facturation : controle, correction du rejet, paiement fournisseur' },
  { compte: 'pharma1 / pharma1', role: 'Pharmacie : validation, reception, ecart' },
  { compte: 'daf1 / daf1', role: 'DAF : validation des depenses > 2000 DT' },
];

// ------------------------------------------------------------ securite
function estLocal(req) {
  const a = req.socket.remoteAddress || '';
  return a === '127.0.0.1' || a === '::1' || a === '::ffff:127.0.0.1';
}

function jetonValide(req, url) {
  const fourni = req.headers['x-panel-token'] || url.searchParams.get('token') || '';
  const a = Buffer.from(String(fourni));
  const b = Buffer.from(cfg.token);
  return a.length === b.length && crypto.timingSafeEqual(a, b);
}

// ------------------------------------------------------------ routes
async function routerApi(methode, morceaux, corps, url) {
  const [a, b, c, d] = morceaux;
  const q = Object.fromEntries(url.searchParams);

  if (a === 'info' && methode === 'GET') {
    return {
      self: cfg.self.id,
      config: path.relative(cfg.panelDir, cfg.fichier),
      machines: cfg.machines.map((m) => ({ id: m.id, nom: String(m.label || m.id).replace(/\s*\((Linux|Windows|macOS)\)\s*$/i, ''), agent: hub.avecAgent(m), composants: m.components || [] })),
      urls: cfg.urls,
      comptes: COMPTES,
      cles: { accueil: 'cle-accueil', soins: 'cle-soins', facturation: 'cle-facturation', pharmacie: 'cle-pharmacie', admin: 'cle-admin' },
    };
  }
  if (a === 'ensemble' && methode === 'GET') return hub.vueEnsemble();
  if (a === 'moteur' && methode === 'GET') return processus.etatMoteur();
  if (a === 'tout' && methode === 'POST' && b === 'demarrer') return { job: hub.toutDemarrer().id, machine: cfg.self.id };
  if (a === 'tout' && methode === 'POST' && b === 'arreter') return { job: hub.toutArreter().id, machine: cfg.self.id };

  // API d'une machine (locale ou relayee)
  if (a === 'm' && b) {
    const reste = morceaux.slice(2).join('/') + (url.search ? url.search : '');
    if (b === cfg.self.id) return machine.traiter(methode, morceaux.slice(2).join('/'), corps, q);
    return hub.appeler(hub.parId(b), methode, reste, corps);
  }

  // Processus
  if (a === 'p' && b && c === 'instances' && methode === 'GET') return processus.instances(b);
  if (a === 'p' && b && c === 'historique' && methode === 'GET') return processus.historique(b);
  if (a === 'p' && b && c === 'demarrer' && methode === 'POST') return processus.demarrer(b, corps || {});
  if (a === 'tache' && b && c === 'formulaire' && methode === 'GET') return processus.formulaire(b);
  if (a === 'tache' && b && c === 'terminer' && methode === 'POST') return processus.terminer(b, corps || {});
  if (a === 'instance' && b && methode === 'DELETE' && !c) return processus.annuler(b);
  if (a === 'instance' && b && c === 'parcours' && methode === 'GET') return processus.parcours(b);
  if (a === 'instance' && b && c === 'reessayer' && methode === 'POST') return processus.reessayer(b);
  if (a === 'instance' && b && c === 'action' && d && methode === 'POST') return processus.action(b, d, corps || {});
  if (a === 'stocks' && methode === 'GET') return processus.stocks();
  if (a === 'stocks' && b && c === 'declencher' && methode === 'POST') return processus.declencher(b);
  if (a === 'stocks' && b && c === 'reapprovisionner' && methode === 'POST') return processus.reapprovisionner(b, (corps || {}).quantite);

  // Tests
  if (a === 'verifier' && methode === 'GET') return processus.verifierUrls();
  if (a === 'gateway' && methode === 'GET') return processus.sonderGateway(q.cle || '');
  if (a === 'facture' && b && methode === 'GET') return processus.facture(b);

  throw new ErreurApi(404, `Route inconnue : ${methode} /api/${morceaux.join('/')}`);
}

function lireCorps(req) {
  return new Promise((resolve, reject) => {
    let taille = 0;
    const morceaux = [];
    req.on('data', (d) => {
      taille += d.length;
      if (taille > 1e6) reject(new ErreurApi(413, 'Corps trop gros'));
      else morceaux.push(d);
    });
    req.on('end', () => {
      if (morceaux.length === 0) return resolve(undefined);
      try {
        resolve(JSON.parse(Buffer.concat(morceaux).toString('utf8')));
      } catch {
        reject(new ErreurApi(400, 'JSON invalide'));
      }
    });
    req.on('error', reject);
  });
}

function envoyer(res, status, objet) {
  const corps = JSON.stringify(objet);
  res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' });
  res.end(corps);
}

function servirFichier(res, chemin) {
  const cible = path.normalize(path.join(PUBLIC, chemin === '/' ? 'index.html' : chemin));
  if (!cible.startsWith(PUBLIC) || !fs.existsSync(cible) || fs.statSync(cible).isDirectory()) {
    res.writeHead(404, { 'Content-Type': 'text/plain' });
    return res.end('Introuvable');
  }
  res.writeHead(200, { 'Content-Type': TYPES[path.extname(cible)] || 'application/octet-stream', 'Cache-Control': 'no-cache' });
  fs.createReadStream(cible).pipe(res);
}

const serveur = http.createServer(async (req, res) => {
  const url = new URL(req.url, 'http://panneau');
  if (!url.pathname.startsWith('/api/')) return servirFichier(res, decodeURIComponent(url.pathname));
  try {
    if (!estLocal(req) && !jetonValide(req, url)) throw new ErreurApi(401, 'Jeton du panneau requis');
    const corps = ['POST', 'PUT', 'PATCH', 'DELETE'].includes(req.method) ? await lireCorps(req) : undefined;
    const morceaux = url.pathname.slice(5).split('/').filter(Boolean).map(decodeURIComponent);
    const r = await routerApi(req.method, morceaux, corps, url);
    envoyer(res, 200, r === undefined ? { ok: true } : r);
  } catch (e) {
    const status = e.status || 500;
    if (status >= 500 && !e.status) console.error(e);
    envoyer(res, status, { erreur: e.message || String(e) });
  }
});

serveur.on('error', (e) => {
  if (e.code === 'EADDRINUSE') console.error(`[panneau] le port ${cfg.port} est deja utilise (un panneau tourne deja ?)`);
  else console.error('[panneau]', e.message);
  process.exit(1);
});

serveur.listen(cfg.port, cfg.bind, () => {
  const ips = Object.values(os.networkInterfaces())
    .flat()
    .filter((i) => i && i.family === 'IPv4' && !i.internal)
    .map((i) => i.address);
  const tailscale = ips.find((ip) => ip.startsWith('100.'));
  console.log('');
  console.log(`  Panneau MediLink - machine "${cfg.self.id}" (${cfg.self.label || ''})`);
  console.log(`  Configuration : ${cfg.fichier}`);
  console.log(`  Sur ce PC     : http://localhost:${cfg.port}`);
  if (tailscale) console.log(`  Tailscale     : http://${tailscale}:${cfg.port}/?token=${cfg.token}`);
  for (const ip of ips.filter((x) => x !== tailscale)) console.log(`  Reseau        : http://${ip}:${cfg.port}/?token=${cfg.token}`);
  console.log(`  Jeton (acces depuis un autre appareil) : ${cfg.token}`);
  console.log('');
});
