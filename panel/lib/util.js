// Outils communs : erreurs HTTP, appels HTTP avec delai, journal des taches (jobs).
'use strict';

class ErreurApi extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}

// Appel HTTP JSON avec delai. Ne leve jamais : renvoie { status, ok, data, error }.
async function httpJson(methode, url, corps, { delaiMs = 15000, entetes = {} } = {}) {
  const ctrl = new AbortController();
  const minuteur = setTimeout(() => ctrl.abort(), delaiMs);
  try {
    const res = await fetch(url, {
      method: methode,
      headers: { ...(corps !== undefined ? { 'Content-Type': 'application/json' } : {}), ...entetes },
      body: corps !== undefined ? JSON.stringify(corps) : undefined,
      signal: ctrl.signal,
    });
    const texte = await res.text();
    let data = texte;
    try {
      data = texte ? JSON.parse(texte) : null;
    } catch {
      /* texte brut */
    }
    return { status: res.status, ok: res.ok, data };
  } catch (e) {
    const raison = e.name === 'AbortError' ? 'delai depasse' : (e.cause && e.cause.code) || e.message;
    return { status: 0, ok: false, data: null, error: raison };
  } finally {
    clearTimeout(minuteur);
  }
}

// Message d'erreur lisible a partir d'une reponse httpJson
function messageErreur(r) {
  if (r.error) return r.error;
  const d = r.data;
  if (d && typeof d === 'object') return d.message || d.erreur || d.error || JSON.stringify(d);
  return `HTTP ${r.status}${d ? ' : ' + String(d).slice(0, 300) : ''}`;
}

const pause = (ms) => new Promise((r) => setTimeout(r, ms));

// --- Taches longues (jobs) : sortie ligne par ligne, consultee par le navigateur ---
const jobs = new Map();
let compteur = 0;

function creerJob(titre, fn) {
  const id = `${Date.now().toString(36)}-${++compteur}`;
  const job = { id, titre, lignes: [], fini: false, ok: null, debut: Date.now(), fin: null };
  const log = (texte) => {
    for (const ligne of String(texte).replace(/\x1b\[[0-9;]*[A-Za-z]/g, '').split(/\r?\n/)) {
      if (ligne.trim() !== '') job.lignes.push(ligne.replace(/\s+$/, ''));
    }
    if (job.lignes.length > 3000) job.lignes.splice(0, job.lignes.length - 3000);
  };
  jobs.set(id, job);
  Promise.resolve()
    .then(() => fn(log))
    .then(
      (r) => {
        job.ok = r !== false;
      },
      (e) => {
        log(`ERREUR : ${e.message || e}`);
        job.ok = false;
      }
    )
    .finally(() => {
      job.fini = true;
      job.fin = Date.now();
    });
  // garder les 60 dernieres taches
  if (jobs.size > 60) jobs.delete(jobs.keys().next().value);
  return job;
}

function lireJob(id, depuis = 0) {
  const job = jobs.get(id);
  if (!job) return null;
  return { id: job.id, titre: job.titre, fini: job.fini, ok: job.ok, debut: job.debut, fin: job.fin, total: job.lignes.length, lignes: job.lignes.slice(depuis) };
}

function listeJobs() {
  return [...jobs.values()].reverse().slice(0, 20).map((j) => ({ id: j.id, titre: j.titre, fini: j.fini, ok: j.ok, debut: j.debut, fin: j.fin }));
}

module.exports = { ErreurApi, httpJson, messageErreur, pause, creerJob, lireJob, listeJobs };
