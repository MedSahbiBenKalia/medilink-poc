// Chargement de la configuration du panneau.
// Un seul fichier JSON decrit toutes les machines (1 PC ou plusieurs) ; chaque panneau sait
// laquelle il est grace a --machine <id> (ou PANEL_MACHINE, ou defaultMachine du fichier).
'use strict';
const fs = require('fs');
const os = require('os');
const path = require('path');
const crypto = require('crypto');

const PANEL_DIR = path.resolve(__dirname, '..');
const REPO = path.resolve(PANEL_DIR, '..');

function argument(argv, nom) {
  const i = argv.indexOf(`--${nom}`);
  return i >= 0 ? argv[i + 1] : undefined;
}

// "~" -> dossier utilisateur, "${repo}" -> racine du depot
function developper(p) {
  if (typeof p !== 'string') return p;
  let r = p.replace(/\$\{repo\}/g, REPO);
  if (r.startsWith('~')) r = path.join(os.homedir(), r.slice(1));
  return path.normalize(r);
}

function lireToken(brut) {
  if (process.env.PANEL_TOKEN) return process.env.PANEL_TOKEN;
  if (brut.token) return brut.token;
  const fichier = path.join(PANEL_DIR, '.token');
  if (fs.existsSync(fichier)) return fs.readFileSync(fichier, 'utf8').trim();
  const token = crypto.randomBytes(9).toString('base64url');
  fs.writeFileSync(fichier, token);
  return token;
}

function chargerConfig(argv) {
  const fichier = path.resolve(PANEL_DIR, argument(argv, 'config') || process.env.PANEL_CONFIG || 'config/local.json');
  const brut = JSON.parse(fs.readFileSync(fichier, 'utf8').replace(/^﻿/, ''));
  const idMachine = argument(argv, 'machine') || process.env.PANEL_MACHINE || brut.defaultMachine || brut.machines[0].id;
  const self = brut.machines.find((m) => m.id === idMachine);
  if (!self) throw new Error(`Machine "${idMachine}" absente de ${fichier}`);

  const chemins = { ...(brut.paths || {}), ...(self.paths || {}) };
  for (const k of Object.keys(chemins)) chemins[k] = developper(chemins[k]);

  const urls = {};
  for (const [k, v] of Object.entries(brut.urls || {})) urls[k] = String(v).replace(/\/+$/, '');

  return {
    fichier,
    repo: REPO,
    panelDir: PANEL_DIR,
    self,
    machines: brut.machines,
    urls,
    paths: chemins,
    token: lireToken(brut),
    port: Number(argument(argv, 'port') || self.panelPort || brut.panelPort || 7070),
    bind: brut.bind || '0.0.0.0',
    viaGateway: brut.viaGateway === true,
    muleArgs: self.muleArgs || brut.muleArgs || '-M-Denv=local',
  };
}

module.exports = { chargerConfig, developper, REPO, PANEL_DIR };
