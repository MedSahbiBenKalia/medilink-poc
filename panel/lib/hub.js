// Hub : vue d'ensemble de toutes les machines et demarrage / arret global dans le bon ordre.
// Le panneau ouvert dans le navigateur (PC ou telephone) joue le role de hub.
'use strict';
const R = require('./runner');
const { briques, ORDRE_DEMARRAGE } = require('./catalogue');
const { ErreurApi, httpJson, messageErreur, creerJob, pause } = require('./util');

module.exports = function creerHub(cfg, machineLocale, processus) {
  const machines = cfg.machines;
  const parId = (id) => {
    const m = machines.find((x) => x.id === id);
    if (!m) throw new ErreurApi(404, `Machine inconnue : ${id}`);
    return m;
  };
  const avecAgent = (m) => m.id === cfg.self.id || !!m.panelUrl;
  // Nom affiche : le "label" de la configuration, suivi du systeme REEL de la machine (renvoye par son agent) :
  // "VM1 - Services metier (Windows)". Un "(Linux)" / "(Windows)" ecrit a la main dans le label est ignore.
  const SYSTEMES = { win32: 'Windows', linux: 'Linux', darwin: 'macOS' };
  const nomSansSysteme = (m) => String(m.label || m.id).replace(/\s*\((Linux|Windows|macOS)\)\s*$/i, '');
  const systemeConnu = {}; // dernier systeme vu par machine : garde le suffixe quand l'agent devient injoignable
  const nomAffiche = (m, plateforme) => {
    if (plateforme) systemeConnu[m.id] = plateforme;
    const p = plateforme || systemeConnu[m.id];
    return SYSTEMES[p] ? `${nomSansSysteme(m)} (${SYSTEMES[p]})` : nomSansSysteme(m);
  };

  // Appel de l'API machine : en direct pour soi, en HTTP (avec le jeton) pour les autres.
  async function appeler(m, methode, chemin, corps) {
    if (m.id === cfg.self.id) {
      const [base, requete] = chemin.split('?');
      return machineLocale.traiter(methode, base, corps, Object.fromEntries(new URLSearchParams(requete || '')));
    }
    if (!m.panelUrl) throw new ErreurApi(400, `${m.label || m.id} n'a pas de panneau (agent) : action impossible a distance`);
    const r = await httpJson(methode, `${m.panelUrl.replace(/\/+$/, '')}/api/m/${m.id}/${chemin}`, corps, {
      delaiMs: 60000,
      entetes: { 'x-panel-token': cfg.token },
    });
    if (!r.ok) throw new ErreurApi(r.status || 503, `${m.label || m.id} : ${messageErreur(r)}`);
    return r.data;
  }

  // Etat d'une machine sans agent (ex. service heberge sur Railway) : test des ports depuis le hub.
  async function etatSansAgent(m) {
    const hote = m.host;
    const liste = briques(cfg, m).filter((b) => (m.components || []).includes(b.id));
    const res = [];
    for (const b of liste) {
      const ports = await Promise.all(b.ports.map(async (p) => ({ port: p, ouvert: hote ? await R.portOuvert(p, hote, 1500) : false })));
      const n = ports.filter((p) => p.ouvert).length;
      res.push({ id: b.id, nom: b.nom, groupe: b.groupe, type: 'distant', ports, etat: n === ports.length ? 'marche' : n ? 'partiel' : 'arret', gere: null });
    }
    return { machine: m.id, nom: nomSansSysteme(m), sansAgent: true, hote, briques: res };
  }

  async function vueEnsemble() {
    const etats = await Promise.all(
      machines.map(async (m) => {
        try {
          const e = avecAgent(m) ? await appeler(m, 'GET', 'etat') : await etatSansAgent(m);
          return { ...e, id: m.id, nom: nomAffiche(m, e.plateforme), injoignable: false };
        } catch (e) {
          return { id: m.id, machine: m.id, nom: nomAffiche(m, null), injoignable: true, erreur: e.message, briques: [] };
        }
      })
    );
    let moteur;
    try {
      moteur = await processus.etatMoteur();
    } catch (e) {
      moteur = { camunda: false, raison: e.message };
    }
    return { hub: cfg.self.id, machines: etats, moteur };
  }

  // Suit une tache d'une machine jusqu'a la fin en recopiant ses lignes.
  async function suivre(m, idJob, log, prefixe) {
    let depuis = 0;
    for (;;) {
      const j = await appeler(m, 'GET', `jobs/${idJob}?depuis=${depuis}`);
      for (const l of j.lignes) log(`${prefixe}${l}`);
      depuis = j.total;
      if (j.fini) return j.ok;
      await pause(1000);
    }
  }

  function machineDe(idBrique) {
    return machines.find((m) => (m.components || []).includes(idBrique));
  }

  async function operer(idBrique, op, log) {
    const m = machineDe(idBrique);
    if (!m) return null;
    if (!avecAgent(m)) {
      log(`- ${idBrique} (${m.label || m.id}) : pas d'agent, a gerer sur place`);
      return null;
    }
    const prefixe = machines.length > 1 ? `[${m.id}/${idBrique}] ` : `[${idBrique}] `;
    try {
      const { job } = await appeler(m, 'POST', `brique/${idBrique}/${op}`);
      return await suivre(m, job, log, prefixe);
    } catch (e) {
      log(`${prefixe}ERREUR : ${e.message}`);
      return false;
    }
  }

  async function assurerDeploiement(log) {
    const e = await processus.etatMoteur();
    if (!e.camunda) return log('Camunda injoignable : deploiement saute');
    if (e.p1 && e.p2 && e.comptes) return log(`Processus deja deployes (P1 v${e.p1.version}, P2 v${e.p2.version}) et comptes presents.`);
    const m = machineDe('camunda');
    if (!m || !avecAgent(m)) return log('Deploiement : lancer les scripts bpmn/*.ps1 sur la machine Camunda');
    log('Deploiement des processus et des comptes...');
    const { job } = await appeler(m, 'POST', 'action/deployer');
    await suivre(m, job, log, '[deploiement] ');
  }

  function toutDemarrer() {
    return creerJob('Tout demarrer', async (log) => {
      const debut = Date.now();
      const echecs = [];
      for (const groupe of ORDRE_DEMARRAGE) {
        const presents = groupe.filter((id) => machineDe(id));
        if (presents.length === 0) continue;
        log(`===== ${presents.join(', ')}`);
        const res = await Promise.all(presents.map((id) => operer(id, 'demarrer', log)));
        presents.forEach((id, i) => res[i] === false && echecs.push(id));
        if (groupe.includes('camunda')) await assurerDeploiement(log);
      }
      log(`===== Termine en ${Math.round((Date.now() - debut) / 1000)} s${echecs.length ? ` - a verifier : ${echecs.join(', ')}` : ' - tout est en marche'}`);
      return echecs.length === 0;
    });
  }

  function toutArreter() {
    return creerJob('Tout arreter', async (log) => {
      for (const groupe of [...ORDRE_DEMARRAGE].reverse()) {
        const presents = groupe.filter((id) => machineDe(id));
        if (presents.length === 0) continue;
        log(`===== ${presents.join(', ')}`);
        await Promise.all(presents.map((id) => operer(id, 'arreter', log)));
      }
      log('===== Tout est arrete');
    });
  }

  return { appeler, parId, vueEnsemble, toutDemarrer, toutArreter, avecAgent };
};
