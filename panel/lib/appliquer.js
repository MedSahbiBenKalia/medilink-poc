// Ecrit la configuration propre a chaque brique (fichiers .env, gateway, callback Mockoon) a partir de la
// configuration du panneau (config/*.json). Un seul endroit a modifier : "urls" et "machines".
// Chaque fichier n'est modifie que pour les cles concernees ; le reste du fichier est conserve.
'use strict';
const fs = require('fs');
const path = require('path');

const hoteDe = (url) => {
  try {
    return new URL(url).hostname;
  } catch {
    return 'localhost';
  }
};
const portDe = (url, defaut) => {
  try {
    return new URL(url).port || String(defaut);
  } catch {
    return String(defaut);
  }
};
const estLocal = (h) => h === 'localhost' || h === '127.0.0.1' || h === '::1';

// Hote d'une machine du plan : celui de son panneau (panelUrl), sinon "host"
function hoteMachine(m) {
  if (!m) return 'localhost';
  return m.panelUrl ? hoteDe(m.panelUrl) : m.host || 'localhost';
}

// Modifie "CLE=valeur" dans un fichier .env (ajoute la cle si absente). Renvoie true si le fichier change.
function ecrireCle(fichier, cle, valeur) {
  const brut = fs.existsSync(fichier) ? fs.readFileSync(fichier, 'utf8') : '';
  const fin = brut.includes('\r\n') ? '\r\n' : '\n';
  const lignes = brut.split(/\r?\n/);
  const re = new RegExp(`^\\s*${cle}\\s*=`);
  let trouve = false;
  let change = false;
  const sortie = lignes.map((l) => {
    if (!trouve && re.test(l)) {
      trouve = true;
      const nouvelle = `${cle}=${valeur}`;
      if (l.trim() !== nouvelle) change = true;
      return nouvelle;
    }
    return l;
  });
  if (!trouve) {
    if (sortie.length && sortie[sortie.length - 1] === '') sortie.pop();
    sortie.push(`${cle}=${valeur}`, '');
    change = true;
  }
  if (change) fs.writeFileSync(fichier, sortie.join(fin));
  return change;
}

// Remplace seulement l'hote dans une URL deja presente (postgres://..., amqp://user:mdp@...), pour garder comptes et chemins.
function remplacerHoteDansCle(fichier, cle, hote, parDefaut) {
  const brut = fs.existsSync(fichier) ? fs.readFileSync(fichier, 'utf8') : '';
  const m = brut.match(new RegExp(`^\\s*${cle}\\s*=\\s*(.+?)\\s*$`, 'm'));
  const actuelle = m ? m[1] : parDefaut;
  const nouvelle = actuelle.replace(/^([a-z]+:\/\/(?:[^@/]*@)?)(\[[^\]]+\]|[^:/]+)/i, `$1${hote}`);
  return ecrireCle(fichier, cle, nouvelle);
}

function appliquerConfig(cfg, machine, log) {
  const R = cfg.repo;
  const U = cfg.urls;
  const mesComposants = new Set(machine.components || []);
  const machineInfra = cfg.machines.find((m) => (m.components || []).includes('infra'));
  const hoteInfra = hoteMachine(machineInfra);
  const modifies = [];

  const noter = (fichier, cle, change) => {
    if (change) modifies.push(`${path.relative(R, fichier)} : ${cle}`);
  };
  const cle = (fichier, k, v) => noter(fichier, k, ecrireCle(fichier, k, v));
  const hoteDansCle = (fichier, k, h, defaut) => noter(fichier, k, remplacerHoteDansCle(fichier, k, h, defaut));
  const existe = (f) => fs.existsSync(f);

  // ---- Services Soins : patient + couverture
  if (mesComposants.has('patient') || mesComposants.has('couverture')) {
    const f = path.join(R, 'services', 'patient-couverture', '.env');
    if (existe(f)) {
      hoteDansCle(f, 'DB_URL', hoteInfra, 'postgres://localhost:5432/soins');
      if (U.esbSoins) cle(f, 'ESB_SOINS_URL', U.esbSoins);
      if (U.patient) cle(f, 'PATIENT_SERVICE_URL', U.patient);
      if (U.couverture) cle(f, 'COUVERTURE_SERVICE_URL', U.couverture);
      cle(f, 'ESB_MODE', 'real');
    }
  }
  // ---- Services Soins : sejour + stock
  if (mesComposants.has('sejour') || mesComposants.has('stock')) {
    const f = path.join(R, 'services', 'sejour-pharmacie', '.env');
    if (existe(f)) {
      hoteDansCle(f, 'DB_URL', hoteInfra, 'postgres://localhost:5432/soins');
      hoteDansCle(f, 'RABBITMQ_URL', hoteInfra, 'amqp://medilink:medilink@localhost:5672');
      if (U.esbSoins) cle(f, 'ESB_SOINS_URL', U.esbSoins);
      if (U.patient) cle(f, 'PATIENT_SERVICE_URL', U.patient);
      if (U.sejour) cle(f, 'SEJOUR_SERVICE_URL', U.sejour);
      if (U.stock) cle(f, 'STOCK_SERVICE_URL', U.stock);
      cle(f, 'ESB_MODE', 'real');
    }
  }
  // ---- Services Gestion
  for (const [id, dossier] of [['facturation', 'facturation'], ['commandes', 'commandes']]) {
    if (!mesComposants.has(id)) continue;
    const f = path.join(R, 'services', dossier, '.env');
    if (existe(f)) cle(f, 'DB_HOST', hoteInfra);
  }

  // ---- Gateway Kong (tourne dans Docker : "localhost" doit devenir host.docker.internal)
  if (mesComposants.has('gateway')) {
    const f = path.join(R, 'gateway', '.env');
    const pourDocker = (u) => (u ? u.replace(/\/\/(localhost|127\.0\.0\.1)(?=[:/])/, '//host.docker.internal') : u);
    const carte = {
      CAMUNDA_URL: U.camunda && `${U.camunda}/engine-rest`,
      ESB_SOINS_URL: U.esbSoins,
      PATIENT_URL: U.patient,
      COUVERTURE_URL: U.couverture,
      SEJOUR_URL: U.sejour,
      STOCK_URL: U.stock,
      ESB_GESTION_URL: U.esbGestion,
      FACTURATION_URL: U.facturation,
      COMMANDES_URL: U.commandes,
    };
    if (!existe(f) && existe(path.join(R, 'gateway', '.env.local.example'))) fs.copyFileSync(path.join(R, 'gateway', '.env.local.example'), f);
    for (const [k, v] of Object.entries(carte)) if (v) cle(f, k, pourDocker(v));
    if (U.kongManager) cle(f, 'KONG_GUI_URL', U.kongManager);   // URL du navigateur : pas de reecriture Docker
  }

  return modifies;
}

// Copie du fichier Mockoon du portail CNAM dont les callbacks pointent vers l'ESB Gestion de la configuration.
// (le fichier du depot n'est jamais modifie)
function preparerMockoonPortail(cfg) {
  const source = path.join(cfg.repo, 'mocks', 'portail-cnam', 'portail-mockoon.json');
  const dossier = path.join(cfg.panelDir, 'generated');
  fs.mkdirSync(dossier, { recursive: true });
  const cible = path.join(dossier, 'portail-mockoon.json');
  const contenu = JSON.parse(fs.readFileSync(source, 'utf8').replace(/^﻿/, ''));
  const uri = `${(cfg.urls.esbGestion || 'http://localhost:8082/esb-gestion').replace(/\/+$/, '')}/cnam/reponses`;
  for (const c of contenu.callbacks || []) c.uri = uri;
  fs.writeFileSync(cible, JSON.stringify(contenu, null, 2));
  return { cible, uri };
}

// Arguments -M-D du runtime Mule : adresses des autres briques, deduites de "urls".
function argumentsMule(cfg) {
  const U = cfg.urls;
  const a = [];
  const hp = (prefixe, url, portDefaut) => {
    if (!url) return;
    a.push(`-M-D${prefixe}.host=${hoteDe(url)}`, `-M-D${prefixe}.port=${portDe(url, portDefaut)}`);
  };
  hp('camunda', U.camunda, 8080);
  hp('sejour', U.sejour, 8093);
  hp('stock', U.stock, 8094);
  hp('facturation', U.facturation, 8095);
  hp('assureur', U.assureur, 8102);
  hp('portail', U.portail, 8103);
  hp('fournisseur', U.fournisseur, 8104);
  if (U.cnam) a.push(`-M-Dcnam.adresse=${U.cnam}/cnam/droits`);
  if (U.mailpit) a.push(`-M-Dmail.host=${hoteDe(U.mailpit)}`);
  const infra = cfg.machines.find((m) => (m.components || []).includes('infra'));
  if (infra) a.push(`-M-Drabbitmq.host=${hoteMachine(infra)}`);
  if (U.commandes) a.push(`-M-Dp2.commandes.url=${U.commandes}`);
  if (U.stock) a.push(`-M-Dp2.stock.url=${U.stock}`);
  if (U.esbGestion) a.push(`-M-Dp2.esbgestion.url=${U.esbGestion}`);
  if (cfg.paths.sageDir) a.push(`-M-Dsage.file.dir=${cfg.paths.sageDir.replace(/\\/g, '/')}`);
  return a.join(' ');
}

module.exports = { appliquerConfig, preparerMockoonPortail, argumentsMule, hoteMachine, estLocal };
