// Lancement et arret des programmes, ports, PowerShell (avec elevation administrateur si besoin).
'use strict';
const { spawn, execFile } = require('child_process');
const fs = require('fs');
const net = require('net');
const os = require('os');
const path = require('path');

const WINDOWS = process.platform === 'win32';
const SANS_ANSI = /\x1b\[[0-9;?]*[A-Za-z]/g;

// Processus que le panneau ne doit jamais tuer quand il libere un port (Docker publie les ports des conteneurs).
const INTOUCHABLES = /^(com\.docker\.backend|com\.docker\.proxy|vpnkit|wslrelay|wsl|docker|dockerd|docker-proxy|System|Idle|svchost)$/i;

// ---------------------------------------------------------------- tampon circulaire de journal
class Tampon {
  constructor(max = 800) {
    this.max = max;
    this.lignes = [];
    this.reste = '';
  }
  ajouter(morceau) {
    const texte = this.reste + morceau.toString('utf8').replace(SANS_ANSI, '');
    const parties = texte.split(/\r?\n/);
    this.reste = parties.pop();
    for (const p of parties) if (p.trim() !== '') this.lignes.push(p.replace(/\s+$/, ''));
    if (this.lignes.length > this.max) this.lignes.splice(0, this.lignes.length - this.max);
  }
  tout() {
    return this.reste.trim() ? [...this.lignes, this.reste] : [...this.lignes];
  }
}

// ---------------------------------------------------------------- lancement par le shell
function lancerShell(commande, { cwd, env } = {}) {
  const environnement = { ...process.env, NO_COLOR: '1', FORCE_COLOR: '0', ...(env || {}) };
  if (WINDOWS) {
    return spawn('cmd.exe', ['/d', '/s', '/c', `"${commande}"`], {
      cwd,
      env: environnement,
      windowsHide: true,
      windowsVerbatimArguments: true,
    });
  }
  return spawn('sh', ['-c', commande], { cwd, env: environnement, detached: true });
}

function tuerArbre(pid) {
  return new Promise((resolve) => {
    if (!pid) return resolve();
    if (WINDOWS) {
      execFile('taskkill', ['/PID', String(pid), '/T', '/F'], { windowsHide: true }, () => resolve());
    } else {
      // Groupe de processus si le programme en est le chef (lance par le panneau), sinon le processus seul
      // (lance hors du panneau, par exemple par un script : il partage alors le groupe du script).
      try {
        process.kill(-pid, 'SIGTERM');
      } catch {
        try {
          process.kill(pid, 'SIGTERM');
        } catch {
          /* deja fini */
        }
      }
      resolve();
    }
  });
}

// ---------------------------------------------------------------- programmes geres par le panneau
// Chaque programme ecrit dans panel/logs/<id>.log et tourne independamment du panneau :
// fermer ou relancer le panneau ne l'arrete pas (et il ne plante pas faute de console).
// Le fichier <id>.pid permet a un panneau relance de retrouver ce qu'il avait demarre.
const DOSSIER_LOGS = path.join(__dirname, '..', 'logs');
const geres = new Map(); // id -> { pid, debut, code }

function fichiersGere(id) {
  return { log: path.join(DOSSIER_LOGS, `${id}.log`), pid: path.join(DOSSIER_LOGS, `${id}.pid`) };
}

function processusVivant(pid) {
  try {
    process.kill(pid, 0);
    return true;
  } catch (e) {
    return e.code === 'EPERM';
  }
}

// Le fichier .pid contient "pid;debut;pidDescendant1,pidDescendant2..." : cmd.exe meurt avec le panneau,
// mais ses descendants (node, java...) continuent ; il faut les connaitre pour pouvoir les arreter.
function lirePid(id) {
  const f = fichiersGere(id);
  if (!fs.existsSync(f.pid)) return null;
  const [pid, debut, desc] = fs.readFileSync(f.pid, 'utf8').trim().split(';');
  return { pid: Number(pid), debut: Number(debut), descendants: (desc || '').split(',').filter(Boolean).map(Number) };
}

function ecrirePid(id, info) {
  fs.writeFileSync(fichiersGere(id).pid, `${info.pid};${info.debut};${(info.descendants || []).join(',')}`);
}

function infoGere(id) {
  let info = geres.get(id);
  if (!info) {
    // panneau relance : relire les PID enregistres
    const lu = lirePid(id);
    if (!lu) return null;
    info = { ...lu, code: null };
    geres.set(id, info);
  }
  if (info.code === null) {
    const vivants = [info.pid, ...(info.descendants || [])].filter(processusVivant);
    if (vivants.length === 0) info.code = -1;
  }
  return info;
}

// Tous les descendants d'un processus (Windows : Win32_Process)
async function descendants(pidRacine) {
  if (!WINDOWS) return [];
  const r = await powershell('Get-CimInstance Win32_Process | ForEach-Object { "$($_.ProcessId);$($_.ParentProcessId)" }', { delaiMs: 30000 });
  const enfants = new Map();
  for (const l of r.lignes) {
    const [p, parent] = l.split(';').map(Number);
    if (!p) continue;
    if (!enfants.has(parent)) enfants.set(parent, []);
    enfants.get(parent).push(p);
  }
  const resultat = [];
  const pile = [pidRacine];
  while (pile.length) {
    for (const e of enfants.get(pile.pop()) || []) {
      if (!resultat.includes(e)) {
        resultat.push(e);
        pile.push(e);
      }
    }
  }
  return resultat;
}

// A appeler une fois le programme demarre : memorise ses descendants
async function memoriserDescendants(id) {
  const info = infoGere(id);
  if (!info || info.code !== null) return;
  const d = await descendants(info.pid);
  if (d.length) {
    info.descendants = [...new Set([...(info.descendants || []), ...d])];
    ecrirePid(id, info);
  }
}

function demarrerGere(id, commande, options) {
  const actuel = infoGere(id);
  if (actuel && actuel.code === null) throw new Error(`${id} est deja lance par le panneau (PID ${actuel.pid})`);
  fs.mkdirSync(DOSSIER_LOGS, { recursive: true });
  const f = fichiersGere(id);
  fs.writeFileSync(f.log, `$ ${commande}\n(dossier : ${options.cwd})\n(demarre le ${new Date().toLocaleString('fr-FR')})\n`);
  const sortie = fs.openSync(f.log, 'a');
  const environnement = { ...process.env, NO_COLOR: '1', FORCE_COLOR: '0', ...(options.env || {}) };
  // Windows : pas de "detached" (sinon node/java lances par cmd n'ecrivent plus rien). Le job de libuv ne
  // contient que cmd.exe ; le vrai programme (petit-enfant) survit au panneau et continue d'ecrire dans le fichier.
  const enfant = WINDOWS
    ? spawn('cmd.exe', ['/d', '/s', '/c', `"chcp 65001 >nul & ${commande}"`], { cwd: options.cwd, env: environnement, windowsHide: true, windowsVerbatimArguments: true, stdio: ['ignore', sortie, sortie] })
    : spawn('sh', ['-c', commande], { cwd: options.cwd, env: environnement, detached: true, stdio: ['ignore', sortie, sortie] });
  fs.closeSync(sortie);
  const info = { pid: enfant.pid, debut: Date.now(), code: null };
  enfant.on('error', (e) => fs.appendFileSync(f.log, `[panneau] impossible de lancer : ${e.message}\n`));
  enfant.on('exit', (code) => {
    info.code = code === null ? -1 : code;
    try {
      fs.appendFileSync(f.log, `\n[panneau] programme termine (code ${info.code})\n`);
      fs.rmSync(f.pid, { force: true });
    } catch {
      /* ignore */
    }
  });
  enfant.unref();
  info.descendants = [];
  ecrirePid(id, info);
  geres.set(id, info);
  return info;
}

async function arreterGere(id) {
  const info = infoGere(id);
  if (!info || info.code !== null) return false;
  if (processusVivant(info.pid)) await memoriserDescendants(id);
  // d'abord les descendants (le vrai programme), puis cmd.exe
  for (const p of [...(info.descendants || [])].reverse()) if (processusVivant(p)) await tuerArbre(p);
  await tuerArbre(info.pid);
  info.code = -1;
  fs.rmSync(fichiersGere(id).pid, { force: true });
  return true;
}

function etatGere(id) {
  const info = infoGere(id);
  if (!info) return null;
  return { pid: info.pid, debut: info.debut, actif: info.code === null, code: info.code };
}

function journalGere(id, octets = 96 * 1024) {
  const f = fichiersGere(id).log;
  if (!fs.existsSync(f)) return null;
  const taille = fs.statSync(f).size;
  const fd = fs.openSync(f, 'r');
  const tampon = Buffer.alloc(Math.min(octets, taille));
  fs.readSync(fd, tampon, 0, tampon.length, taille - tampon.length);
  fs.closeSync(fd);
  const lignes = tampon.toString('utf8').replace(SANS_ANSI, '').split(/\r?\n/);
  if (taille > octets) lignes.shift();
  return lignes.filter((l) => l.trim() !== '');
}

// ---------------------------------------------------------------- commandes ponctuelles
function executer(commande, { cwd, env, log, delaiMs = 10 * 60 * 1000 } = {}) {
  return new Promise((resolve) => {
    const enfant = lancerShell(commande, { cwd, env });
    const tampon = new Tampon(5000);
    let vu = 0;
    const vider = () => {
      const lignes = tampon.tout();
      if (log) for (const l of lignes.slice(vu)) log(l);
      vu = lignes.length;
    };
    const minuteur = setTimeout(() => {
      if (log) log(`[panneau] delai depasse (${Math.round(delaiMs / 1000)} s) : arret`);
      tuerArbre(enfant.pid);
    }, delaiMs);
    enfant.stdout.on('data', (d) => {
      tampon.ajouter(d);
      vider();
    });
    enfant.stderr.on('data', (d) => {
      tampon.ajouter(d);
      vider();
    });
    enfant.on('error', (e) => {
      if (log) log(`[panneau] ${e.message}`);
    });
    enfant.on('close', (code) => {
      clearTimeout(minuteur);
      tampon.ajouter(Buffer.from('\n'));
      vider();
      resolve({ code, lignes: tampon.tout() });
    });
  });
}

// ---------------------------------------------------------------- PowerShell
const ENTETE_PS = "[Console]::OutputEncoding=[Text.Encoding]::UTF8; $ProgressPreference='SilentlyContinue'; ";

// Le script est ecrit dans un .ps1 temporaire et tous ses flux (Write-Host, erreurs, avertissements)
// sont convertis en texte : sinon PowerShell renvoie du CLIXML illisible quand la sortie est redirigee.
function ecrireScript(script, versFichier = false) {
  const dossier = fs.mkdtempSync(path.join(os.tmpdir(), 'medilink-panneau-'));
  const fichier = path.join(dossier, 'action.ps1');
  const sortie = path.join(dossier, 'sortie.txt');
  const redirection = versFichier ? ` | Out-File -LiteralPath '${sortie}' -Encoding utf8` : '';
  const contenu =
    ENTETE_PS +
    `\n$global:__erreur = $false\n` +
    `& {\n${script}\n} *>&1 | ForEach-Object { if ($_ -is [System.Management.Automation.ErrorRecord]) { $global:__erreur = $true; "ERREUR : $($_.Exception.Message)" } else { "$_" } }${redirection}\n` +
    `if ($global:__erreur) { exit 1 }\nif ($LASTEXITCODE) { exit $LASTEXITCODE }\nexit 0\n`;
  fs.writeFileSync(fichier, '﻿' + contenu, 'utf8');
  return { dossier, fichier, sortie };
}

function supprimer(dossier) {
  try {
    fs.rmSync(dossier, { recursive: true, force: true });
  } catch {
    /* ignore */
  }
}

function powershell(script, { cwd, log, delaiMs = 10 * 60 * 1000 } = {}) {
  return new Promise((resolve) => {
    const { dossier, fichier } = ecrireScript(script);
    const enfant = spawn('powershell.exe', ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', fichier], {
      cwd,
      windowsHide: true,
    });
    const tampon = new Tampon(5000);
    let vu = 0;
    const vider = () => {
      const lignes = tampon.tout();
      if (log) for (const l of lignes.slice(vu)) log(l);
      vu = lignes.length;
    };
    const minuteur = setTimeout(() => {
      if (log) log('[panneau] delai depasse : arret de PowerShell');
      tuerArbre(enfant.pid);
    }, delaiMs);
    enfant.stdout.on('data', (d) => {
      tampon.ajouter(d);
      vider();
    });
    enfant.stderr.on('data', (d) => {
      tampon.ajouter(d);
      vider();
    });
    enfant.on('close', (code) => {
      clearTimeout(minuteur);
      tampon.ajouter(Buffer.from('\n'));
      vider();
      supprimer(dossier);
      resolve({ code, lignes: tampon.tout() });
    });
  });
}

let adminCache = null;
function estAdmin() {
  if (!WINDOWS) return Promise.resolve(typeof process.getuid === 'function' && process.getuid() === 0);
  if (adminCache !== null) return Promise.resolve(adminCache);
  return new Promise((resolve) => {
    execFile('net', ['session'], { windowsHide: true }, (err) => {
      adminCache = !err;
      resolve(adminCache);
    });
  });
}

// Lance un script PowerShell en administrateur. Si le panneau n'est pas administrateur,
// Windows affiche la fenetre UAC sur CE PC (il faut cliquer "Oui" devant l'ecran).
async function powershellAdmin(script, { cwd, log } = {}) {
  if (await estAdmin()) return powershell(script, { cwd, log });
  if (log) log('[panneau] droits administrateur requis : confirmer la fenetre Windows (UAC) sur ce PC...');
  // la fenetre elevee ne peut pas ecrire dans nos tuyaux : sa sortie passe par un fichier
  const { dossier, fichier, sortie } = ecrireScript(script, true);
  const lanceur =
    `try { $p = Start-Process powershell.exe -Verb RunAs -Wait -PassThru -WindowStyle Hidden ` +
    `-ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File','"${fichier}"'; exit $p.ExitCode } ` +
    `catch { Write-Output "Elevation refusee ou impossible : $($_.Exception.Message)"; exit 5 }`;
  const r = await powershell(lanceur, { cwd });
  let lignes = r.lignes;
  if (fs.existsSync(sortie)) {
    lignes = fs.readFileSync(sortie, 'utf8').replace(/^﻿/, '').split(/\r?\n/).filter((l) => l.trim() !== '');
  }
  if (log) for (const l of lignes) log(l);
  supprimer(dossier);
  return { code: r.code, lignes };
}

// ---------------------------------------------------------------- ports
function portOuvert(port, hote = '127.0.0.1', delaiMs = 700) {
  return new Promise((resolve) => {
    const s = net.connect({ port, host: hote });
    const fin = (ok) => {
      s.destroy();
      resolve(ok);
    };
    s.setTimeout(delaiMs, () => fin(false));
    s.once('connect', () => fin(true));
    s.once('error', () => fin(false));
  });
}

async function portLocalOuvert(port) {
  return (await portOuvert(port, '127.0.0.1')) || (await portOuvert(port, '::1'));
}

// idGere : si le programme lance par le panneau s'arrete pendant l'attente, inutile d'attendre la fin du delai.
async function attendrePorts(ports, secondes, log, idGere) {
  const debut = Date.now();
  let dernierMessage = 0;
  while (Date.now() - debut < secondes * 1000) {
    const etats = await Promise.all(ports.map((p) => portLocalOuvert(p)));
    if (etats.every(Boolean)) return true;
    if (idGere) {
      const e = etatGere(idGere);
      if (e && !e.actif) {
        if (log) log(`   le programme s'est arrete (code ${e.code}) avant d'ouvrir le port`);
        return false;
      }
    }
    if (log && Date.now() - dernierMessage > 15000) {
      dernierMessage = Date.now();
      const manquants = ports.filter((p, i) => !etats[i]);
      log(`   ... attente du port ${manquants.join(', ')} (${Math.round((Date.now() - debut) / 1000)} s)`);
    }
    await new Promise((r) => setTimeout(r, 1000));
  }
  return false;
}

// Lecture de la sortie de `ss -H -tlnp` (Linux) : [{ port, pid, nom }] pour les ports demandes
function analyserSs(texte, ports) {
  const resultat = [];
  for (const l of texte.split(/\r?\n/)) {
    const colonnes = l.trim().split(/\s+/);
    const local = colonnes[3] || '';
    const port = Number(local.slice(local.lastIndexOf(':') + 1));
    if (!ports.includes(port)) continue;
    if (resultat.some((x) => x.port === port)) continue; // meme port en IPv4 et IPv6
    const m = l.match(/users:\(\("([^"]+)",pid=(\d+)/);
    // Sans "users:" le programme appartient a un autre utilisateur (ex. docker-proxy, root) : le port est pris quand meme.
    resultat.push(m ? { port, pid: Number(m[2]), nom: m[1] } : { port, pid: 0, nom: 'docker ou autre utilisateur' });
  }
  return resultat;
}

// Proprietaires des ports en ecoute : [{ port, pid, nom }] (Windows : PowerShell, Linux : ss)
async function proprietairesPorts(ports) {
  if (ports.length === 0) return [];
  if (!WINDOWS) {
    const r = await executer('ss -H -tlnp', { delaiMs: 15000 });
    return r.code === 0 ? analyserSs(r.lignes.join('\n'), ports) : [];
  }
  const r = await powershell(
    `Get-NetTCPConnection -State Listen -LocalPort ${ports.join(',')} -ErrorAction SilentlyContinue | ` +
      `Sort-Object LocalPort,OwningProcess -Unique | ForEach-Object { ` +
      `$p = Get-Process -Id $_.OwningProcess -ErrorAction SilentlyContinue; "$($_.LocalPort);$($_.OwningProcess);$($p.ProcessName)" }`,
    { delaiMs: 30000 }
  );
  return r.lignes
    .map((l) => l.split(';'))
    .filter((p) => p.length === 3 && /^\d+$/.test(p[0]))
    .map(([port, pid, nom]) => ({ port: Number(port), pid: Number(pid), nom }));
}

// Tue les programmes (hors Docker) qui ecoutent sur ces ports
async function libererPorts(ports, log) {
  const proprietaires = await proprietairesPorts(ports);
  const vus = new Set();
  for (const p of proprietaires) {
    if (vus.has(p.pid)) continue;
    vus.add(p.pid);
    if (p.pid <= 4 || INTOUCHABLES.test(p.nom)) {
      if (log) log(`   port ${p.port} tenu par ${p.nom} (PID ${p.pid}) : laisse tel quel`);
      continue;
    }
    if (log) log(`   arret de ${p.nom} (PID ${p.pid}) qui ecoute sur ${p.port}`);
    await tuerArbre(p.pid);
  }
  return proprietaires.length;
}

module.exports = {
  WINDOWS,
  INTOUCHABLES,
  demarrerGere,
  arreterGere,
  memoriserDescendants,
  etatGere,
  journalGere,
  executer,
  powershell,
  powershellAdmin,
  estAdmin,
  portOuvert,
  portLocalOuvert,
  attendrePorts,
  proprietairesPorts,
  analyserSs,
  libererPorts,
  tuerArbre,
};
