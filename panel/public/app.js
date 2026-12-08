// Panneau MediLink - interface (aucune dependance).
'use strict';

const $ = (sel, racine = document) => racine.querySelector(sel);
const $$ = (sel, racine = document) => [...racine.querySelectorAll(sel)];
const etat = { info: null, onglet: 'demarrage', actions: {}, formsOuverts: new Set(), parcoursOuverts: new Set(), job: null, minuteur: null };

// ------------------------------------------------------------ outils
function el(tag, attrs = {}, ...enfants) {
  const e = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs || {})) {
    if (v === undefined || v === null || v === false) continue;
    if (k === 'class') e.className = v;
    else if (k.startsWith('on')) e.addEventListener(k.slice(2), v);
    else if (k === 'html') e.innerHTML = v;
    else e.setAttribute(k, v === true ? '' : v);
  }
  for (const c of enfants.flat()) if (c !== null && c !== undefined && c !== false) e.append(c.nodeType ? c : document.createTextNode(String(c)));
  return e;
}
const heure = (iso) => (iso ? new Date(iso).toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit', second: '2-digit' }) : '');
const jourHeure = (iso) => (iso ? new Date(iso).toLocaleString('fr-FR', { day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' }) : '');

function notifier(texte, type = '') {
  const n = el('div', { class: `notif ${type}` }, texte);
  $('#notifs').append(n);
  setTimeout(() => n.remove(), type === 'erreur' ? 9000 : 5000);
}

// Adresse utilisable depuis l'appareil qui affiche la page (telephone : localhost -> IP du PC)
function adresse(url) {
  if (!url) return url;
  const h = location.hostname;
  if (h === 'localhost' || h === '127.0.0.1') return url;
  return url.replace(/\/\/(localhost|127\.0\.0\.1)(?=[:/])/, `//${h}`);
}

// ------------------------------------------------------------ API + jeton
const jeton = {
  lire: () => localStorage.getItem('panneau-jeton') || '',
  ecrire: (t) => localStorage.setItem('panneau-jeton', t),
};
(function jetonDansUrl() {
  const p = new URLSearchParams(location.search);
  if (p.get('token')) {
    jeton.ecrire(p.get('token'));
    history.replaceState(null, '', location.pathname);
  }
})();

let demandeJetonEnCours = null;
function demanderJeton() {
  if (demandeJetonEnCours) return demandeJetonEnCours;
  demandeJetonEnCours = new Promise((resolve) => {
    const champ = el('input', { type: 'password', placeholder: 'jeton affiche dans la console du panneau', autocomplete: 'off' });
    const form = el(
      'form',
      { class: 'ligne-form' },
      el('label', {}, 'Jeton du panneau', champ),
      el('button', { class: 'btn primaire', type: 'submit' }, 'Valider')
    );
    form.addEventListener('submit', (e) => {
      e.preventDefault();
      jeton.ecrire(champ.value.trim());
      fermerModale();
      demandeJetonEnCours = null;
      resolve();
    });
    ouvrirModale('Acces au panneau', el('div', {}, el('p', { class: 'aide' }, "Cet appareil n'est pas le PC du panneau : saisir le jeton (console du panneau, ou fichier panel/.token)."), form));
    setTimeout(() => champ.focus(), 50);
  });
  return demandeJetonEnCours;
}

async function api(methode, chemin, corps) {
  for (let essai = 0; essai < 2; essai++) {
    const r = await fetch(`/api/${chemin}`, {
      method: methode,
      headers: { 'Content-Type': 'application/json', 'x-panel-token': jeton.lire() },
      body: corps !== undefined ? JSON.stringify(corps) : undefined,
    });
    if (r.status === 401 && essai === 0) {
      await demanderJeton();
      continue;
    }
    const data = await r.json().catch(() => ({}));
    if (!r.ok) throw new Error(data.erreur || `HTTP ${r.status}`);
    return data;
  }
  throw new Error('Jeton refuse');
}

// Execute une action en affichant l'erreur eventuelle
async function agir(bouton, fn) {
  if (bouton) bouton.disabled = true;
  try {
    return await fn();
  } catch (e) {
    notifier(e.message, 'erreur');
  } finally {
    if (bouton) bouton.disabled = false;
  }
}

// ------------------------------------------------------------ modale
function ouvrirModale(titre, contenu) {
  $('#modale-titre').textContent = titre;
  const corps = $('#modale-corps');
  corps.replaceChildren(contenu);
  $('#modale').hidden = false;
}
function fermerModale() {
  $('#modale').hidden = true;
  $('#modale-corps').replaceChildren();
  clearInterval(etat.minuteurJournal);
}
$('#modale-fermer').addEventListener('click', fermerModale);
$('#modale').addEventListener('click', (e) => e.target.id === 'modale' && fermerModale());

// ------------------------------------------------------------ tiroir des taches (jobs)
function classeLigne(l) {
  if (/^=====/.test(l)) return 'ligne-titre';
  if (/ERREUR|echec|ECHEC|Exception|FAILED|refus|introuvable|pas pret/i.test(l)) return 'ligne-err';
  if (/en marche|deja en marche|pret|termine|OK\b|DEPLOYED|arrete$/i.test(l)) return 'ligne-ok';
  return '';
}

async function suivreJob(machine, idJob, titre, apres) {
  const tiroir = $('#tiroir');
  tiroir.classList.remove('plie');
  document.body.classList.remove('tiroir-plie');
  $('#tiroir-plier').textContent = 'Reduire';
  $('#tiroir-titre').textContent = titre;
  const badge = $('#tiroir-etat');
  badge.className = 'badge orange';
  badge.textContent = 'en cours';
  const console_ = $('#tiroir-console');
  console_.replaceChildren();
  const jeton_ = Symbol('job');
  etat.job = jeton_;
  let depuis = 0;
  for (;;) {
    if (etat.job !== jeton_) return;
    let j;
    try {
      j = await api('GET', `m/${machine}/jobs/${idJob}?depuis=${depuis}`);
    } catch (e) {
      console_.append(el('div', { class: 'ligne-err' }, e.message));
      break;
    }
    const enBas = console_.scrollTop + console_.clientHeight >= console_.scrollHeight - 30;
    for (const l of j.lignes) console_.append(el('div', { class: classeLigne(l) }, l));
    if (enBas) console_.scrollTop = console_.scrollHeight;
    depuis = j.total;
    if (j.fini) {
      badge.className = `badge ${j.ok ? 'vert' : 'rouge'}`;
      badge.textContent = j.ok ? 'termine' : 'echec';
      notifier(`${titre} : ${j.ok ? 'termine' : 'echec, voir la console'}`, j.ok ? 'ok' : 'erreur');
      break;
    }
    await new Promise((r) => setTimeout(r, 900));
  }
  if (apres) apres();
  rafraichir();
}

async function lancerJob(machine, chemin, titre, corps) {
  const { job } = await api('POST', chemin, corps);
  suivreJob(machine, job, titre);
}

$('#tiroir-plier').addEventListener('click', () => {
  const plie = $('#tiroir').classList.toggle('plie');
  document.body.classList.toggle('tiroir-plie', plie);
  $('#tiroir-plier').textContent = plie ? 'Agrandir' : 'Reduire';
});
$('#tiroir-jobs').addEventListener('click', async () => {
  const lignes = [];
  for (const m of etat.info.machines.filter((x) => x.agent)) {
    try {
      const jobs = await api('GET', `m/${m.id}/jobs`);
      for (const j of jobs) lignes.push({ ...j, machine: m.id });
    } catch (e) {
      notifier(`${m.nom} : ${e.message}`, 'erreur');
    }
  }
  lignes.sort((a, b) => b.debut - a.debut);
  const table = el(
    'table',
    { class: 'tableau' },
    el('tr', {}, el('th', {}, 'Heure'), el('th', {}, 'Tache'), el('th', {}, 'Machine'), el('th', {}, 'Resultat'), el('th', {})),
    lignes.map((j) =>
      el(
        'tr',
        {},
        el('td', {}, heure(j.debut)),
        el('td', {}, j.titre),
        el('td', {}, j.machine),
        el('td', {}, el('span', { class: `badge ${!j.fini ? 'orange' : j.ok ? 'vert' : 'rouge'}` }, !j.fini ? 'en cours' : j.ok ? 'ok' : 'echec')),
        el('td', {}, el('button', { class: 'btn petit', onclick: () => (fermerModale(), suivreJob(j.machine, j.id, j.titre)) }, 'Voir'))
      )
    )
  );
  ouvrirModale('Historique des taches', lignes.length ? table : el('p', { class: 'aide' }, 'Aucune tache pour le moment.'));
});

// ------------------------------------------------------------ onglets
$$('#onglets button').forEach((b) =>
  b.addEventListener('click', () => {
    etat.onglet = b.dataset.onglet;
    $$('#onglets button').forEach((x) => x.classList.toggle('actif', x === b));
    $$('.page').forEach((p) => p.classList.toggle('actif', p.id === etat.onglet));
    rafraichir();
  })
);

// ------------------------------------------------------------ DEMARRAGE
const GROUPES = ['Infrastructure', 'Services', 'Partenaires', 'Workflow', 'ESB', 'Gateway'];
const LIBELLE_ETAT = { marche: 'en marche', partiel: 'partiel', demarrage: 'demarrage...', arret: 'arrete' };

async function actionsDe(machine) {
  if (!etat.actions[machine]) etat.actions[machine] = await api('GET', `m/${machine}/actions`);
  return etat.actions[machine];
}

function boutonAction(machine, a) {
  return el(
    'button',
    {
      class: `btn petit ${a.admin ? 'admin' : ''}`,
      title: a.admin ? 'Demande les droits administrateur (fenetre UAC sur ce PC si le panneau ne tourne pas en administrateur)' : '',
      onclick: (e) => agir(e.currentTarget, () => lancerJob(machine, `m/${machine}/action/${a.id}`, a.nom)),
    },
    a.nom
  );
}

function ouvrirJournal(machine, brique) {
  const pre = el('pre', { class: 'console' }, 'Chargement...');
  const source = el('p', { class: 'aide' });
  const charger = async () => {
    try {
      const j = await api('GET', `m/${machine}/brique/${brique.id}/journal`);
      const enBas = pre.scrollTop + pre.clientHeight >= pre.scrollHeight - 30;
      source.textContent = `Source : ${j.source} (actualise toutes les 3 s)`;
      pre.textContent = j.lignes.join('\n') || '(vide)';
      if (enBas) pre.scrollTop = pre.scrollHeight;
    } catch (e) {
      pre.textContent = e.message;
    }
  };
  ouvrirModale(`Journal - ${brique.nom}`, el('div', {}, source, pre));
  charger().then(() => (pre.scrollTop = pre.scrollHeight));
  clearInterval(etat.minuteurJournal);
  etat.minuteurJournal = setInterval(charger, 3000);
}

function ligneBrique(m, b) {
  const ops = (op, libelle, classe = '') =>
    el('button', { class: `btn petit ${classe}`, onclick: (e) => agir(e.currentTarget, () => lancerJob(m.id, `m/${m.id}/brique/${b.id}/${op}`, `${libelle} ${b.nom}`)) }, libelle);
  const enMarche = b.etat === 'marche' || b.etat === 'partiel';
  const boutons = m.sansAgent
    ? el('span', { class: 'aide' }, 'sans agent')
    : el(
        'div',
        { class: 'boutons' },
        enMarche ? ops('arreter', 'Arreter', 'danger') : ops('demarrer', 'Demarrer', 'bleu'),
        enMarche ? ops('redemarrer', 'Redemarrer') : null,
        el('button', { class: 'btn petit', onclick: () => ouvrirJournal(m.id, b) }, 'Journal')
      );
  const infos = [LIBELLE_ETAT[b.etat] || b.etat];
  if (b.gere) infos.push(`lance par le panneau, PID ${b.gere.pid}`);
  else if (enMarche && !m.sansAgent && b.type !== 'docker') infos.push('lance hors du panneau');
  if (b.dernierCode !== null && b.dernierCode !== undefined && !enMarche) infos.push(`dernier code de sortie ${b.dernierCode}`);
  if (b.note) infos.push(b.note);
  return el(
    'div',
    { class: 'brique' },
    el('span', { class: `point ${b.etat}` }),
    el('div', {}, el('div', { class: 'nom' }, b.nom), el('div', { class: 'details' }, infos.join(' - '))),
    el('div', { class: 'ports' }, b.ports.map((p) => el('span', { class: `port ${p.ouvert ? 'ok' : ''}` }, p.port))),
    boutons
  );
}

async function afficherDemarrage() {
  const vue = await api('GET', 'ensemble');
  // Resume dans l'entete
  const toutes = vue.machines.flatMap((m) => m.briques);
  const nbMarche = toutes.filter((b) => b.etat === 'marche').length;
  const m = vue.moteur || {};
  $('#resume').replaceChildren(
    el('span', { class: 'puce' }, el('span', { class: `point ${nbMarche === toutes.length && toutes.length ? 'marche' : nbMarche ? 'partiel' : 'arret'}` }), `${nbMarche}/${toutes.length} briques`),
    el('span', { class: 'puce' }, el('span', { class: `point ${m.camunda ? 'marche' : 'arret'}` }), m.camunda ? `Camunda - P1 ${m.p1 ? 'v' + m.p1.version : 'non deploye'} - P2 ${m.p2 ? 'v' + m.p2.version : 'non deploye'}` : 'Camunda arrete')
  );

  // Alertes
  const alertes = [];
  const machineCamunda = etat.info.machines.find((x) => x.composants.includes('camunda'));
  if (m.camunda && (!m.p1 || !m.p2 || !m.comptes) && machineCamunda) {
    alertes.push(
      el(
        'div',
        { class: 'alerte' },
        'Camunda tourne mais les processus ou les comptes ne sont pas deployes.',
        el('button', { class: 'btn petit primaire', onclick: (e) => agir(e.currentTarget, () => lancerJob(machineCamunda.id, `m/${machineCamunda.id}/action/deployer`, 'Deploiement')) }, 'Deployer maintenant')
      )
    );
  }
  for (const mach of vue.machines.filter((x) => x.injoignable)) alertes.push(el('div', { class: 'alerte' }, `${mach.nom} : panneau injoignable (${mach.erreur}). Le lancer sur cette machine.`));
  $('#alertes').replaceChildren(...alertes);

  // Machines
  const blocs = [];
  for (const mach of vue.machines) {
    const tete = el(
      'div',
      { class: 'machine-tete' },
      el('h2', {}, mach.nom),
      mach.injoignable ? el('span', { class: 'badge rouge' }, 'injoignable') : mach.sansAgent ? el('span', { class: 'badge bleu' }, `sans agent - ${mach.hote || ''}`) : el('span', { class: 'badge vert' }, 'agent OK'),
      mach.admin === true ? el('span', { class: 'badge' }, 'administrateur') : mach.admin === false ? el('span', { class: 'badge orange', title: 'Les actions marquees du bouclier ouvriront une fenetre UAC sur ce PC' }, 'pas administrateur') : null,
      vue.machines.length > 1 ? el('span', { class: 'aide' }, mach.id) : null
    );
    const contenu = [tete];
    for (const g of GROUPES) {
      const liste = mach.briques.filter((b) => b.groupe === g);
      if (!liste.length) continue;
      contenu.push(el('div', { class: 'groupe-titre' }, g), ...liste.map((b) => ligneBrique(mach, b)));
    }
    if (!mach.injoignable && !mach.sansAgent) {
      const actions = await actionsDe(mach.id).catch(() => []);
      const parGroupe = {};
      for (const a of actions) (parGroupe[a.groupe] = parGroupe[a.groupe] || []).push(a);
      contenu.push(
        el(
          'div',
          { class: 'actions-machine' },
          ['Preparation', 'Administrateur', 'Diagnostic', 'Maintenance'].filter((g) => parGroupe[g]).map((g) => el('div', {}, el('div', { class: 'groupe-titre' }, g), el('div', { class: 'boutons' }, parGroupe[g].map((a) => boutonAction(mach.id, a)))))
        )
      );
    }
    blocs.push(el('div', { class: 'carte' }, contenu));
  }
  $('#machines').replaceChildren(...blocs);
}

$('#btn-tout-demarrer').addEventListener('click', (e) => agir(e.currentTarget, () => lancerJob(etat.info.self, 'tout/demarrer', 'Tout demarrer')));
$('#btn-tout-arreter').addEventListener('click', (e) => agir(e.currentTarget, () => lancerJob(etat.info.self, 'tout/arreter', 'Tout arreter')));
$('#btn-actualiser').addEventListener('click', () => rafraichir());

// ------------------------------------------------------------ PROCESSUS (commun 1 et 2)
const NOMS_VARIABLES = {
  ipg: 'IPG', organisme: 'Organisme', droitsValides: 'Droits', accordId: 'Accord', sejourId: 'Sejour', litId: 'Lit', factureId: 'Facture',
  montantTotal: 'Montant', bordereauId: 'Bordereau', decisionCnam: 'CNAM', motifRejet: 'Motif rejet', codeArticle: 'Article', libelle: 'Libelle',
  stockActuel: 'Stock', seuil: 'Seuil', commandeId: 'Commande', fournisseur: 'Fournisseur', quantite: 'Quantite', montant: 'Montant',
  quantiteRecue: 'Recu', montantFacture: 'Facture fourn.', decisionPharmacien: 'Pharmacien', decisionDaf: 'DAF',
};

function blocVariables(vars) {
  return el('div', { class: 'vars' }, Object.entries(vars).map(([k, v]) => el('span', {}, `${NOMS_VARIABLES[k] || k} `, el('b', {}, typeof v === 'number' && /montant/i.test(k) ? `${v} DT` : String(v)))));
}

function champFormulaire(c) {
  const commun = { name: c.cle, disabled: c.lectureSeule || undefined, required: c.obligatoire && !c.lectureSeule ? true : undefined };
  let entree;
  if (c.type === 'select') {
    entree = el('select', commun, el('option', { value: '' }, '-- choisir --'), c.options.map((o) => el('option', { value: o.valeur, selected: String(o.valeur) === String(c.valeur) }, o.libelle)));
  } else if (c.type === 'checkbox' || c.type === 'boolean') {
    entree = el('input', { ...commun, type: 'checkbox', checked: c.valeur === true || c.valeur === 'true' });
    return el('label', { class: 'case plein' }, entree, c.libelle);
  } else if (c.type === 'textarea') {
    entree = el('textarea', { ...commun, rows: 2 }, c.valeur ?? '');
    return el('label', { class: 'plein' }, `${c.libelle}${c.obligatoire ? ' *' : ''}`, entree);
  } else {
    entree = el('input', { ...commun, type: c.type === 'number' ? 'number' : 'text', step: c.type === 'number' ? 'any' : undefined, value: c.valeur ?? '' });
  }
  return el('label', {}, `${c.libelle}${c.obligatoire ? ' *' : ''}`, entree);
}

async function ouvrirTache(boite, tache) {
  etat.formsOuverts.add(tache.id);
  const zone = $('.zone-form', boite);
  zone.replaceChildren(el('p', { class: 'aide' }, 'Chargement du formulaire...'));
  try {
    const f = await api('GET', `tache/${tache.id}/formulaire`);
    const form = el('form', { class: 'formulaire' }, f.champs.map(champFormulaire));
    const boutons = el(
      'div',
      { class: 'boutons plein' },
      el('button', { class: 'btn primaire', type: 'submit' }, 'Terminer la tache'),
      el('button', { class: 'btn', type: 'button', onclick: () => (etat.formsOuverts.delete(tache.id), zone.replaceChildren(), rafraichir()) }, 'Annuler')
    );
    form.append(boutons);
    form.addEventListener('submit', (e) => {
      e.preventDefault();
      const valeurs = {};
      for (const c of f.champs) {
        const champ = form.elements[c.cle];
        if (!champ || c.lectureSeule) continue;
        valeurs[c.cle] = champ.type === 'checkbox' ? champ.checked : champ.value;
      }
      agir($('button[type=submit]', form), async () => {
        await api('POST', `tache/${tache.id}/terminer`, valeurs);
        etat.formsOuverts.delete(tache.id);
        notifier(`Tache "${tache.nom}" terminee`, 'ok');
        setTimeout(rafraichir, 800);
      });
    });
    zone.replaceChildren(form);
  } catch (e) {
    etat.formsOuverts.delete(tache.id);
    zone.replaceChildren(el('p', { class: 'incident' }, e.message));
  }
}

async function basculerParcours(bloc, inst) {
  if (etat.parcoursOuverts.has(inst.id)) {
    etat.parcoursOuverts.delete(inst.id);
    bloc.replaceChildren();
    return;
  }
  etat.parcoursOuverts.add(inst.id);
  await remplirParcours(bloc, inst.id);
}

async function remplirParcours(bloc, id) {
  try {
    const p = await api('GET', `instance/${id}/parcours`);
    bloc.replaceChildren(
      el(
        'ul',
        { class: 'parcours' },
        p.map((a) => el('li', { class: a.fin ? '' : 'encours' }, el('span', { class: 'h' }, heure(a.debut)), el('span', {}, a.nom, a.annule ? ' (annulee)' : a.fin ? '' : ' - en cours')))
      )
    );
  } catch (e) {
    bloc.replaceChildren(el('p', { class: 'incident' }, e.message));
  }
}

function carteInstance(idProc, inst) {
  const titre = idProc === 'p1' ? [inst.variables.ipg, inst.variables.sejourId].filter(Boolean).join(' - ') || 'Admission' : [inst.variables.codeArticle, inst.variables.commandeId].filter(Boolean).join(' - ') || 'Reapprovisionnement';
  const etapes = el(
    'div',
    { class: 'etape-courante' },
    inst.etapes.map((s) => el('span', { class: `etape ${s.type === 'userTask' ? 'tache' : /Catch|receive/i.test(s.type) ? 'attente' : ''}` }, s.type === 'userTask' ? 'Tache : ' : /Catch|receive/i.test(s.type) ? 'Attend : ' : 'En cours : ', s.nom))
  );
  const incidents = inst.incidents.map((i) =>
    el(
      'div',
      { class: 'incident' },
      el('b', {}, `Incident sur ${i.activite} : `),
      i.message || i.type,
      el('div', { class: 'boutons', style: 'margin-top:6px' }, el('button', { class: 'btn petit', onclick: (e) => agir(e.currentTarget, async () => (notifier((await api('POST', `instance/${inst.id}/reessayer`)).message), rafraichir())) }, 'Reessayer'))
    )
  );
  const taches = inst.taches.map((t) => {
    const boite = el(
      'div',
      { class: 'tache-boite' },
      el('div', { class: 'tache-titre' }, el('span', {}, t.nom), el('button', { class: 'btn petit primaire', onclick: () => ouvrirTache(boite, t) }, 'Remplir')),
      el('div', { class: 'zone-form' })
    );
    return boite;
  });
  const actions = inst.actions.map((a) =>
    el(
      'div',
      { class: 'action-ctx' },
      el(
        'button',
        {
          class: `btn ${a.id === 'cnam-rejete' ? 'danger' : 'bleu'}`,
          onclick: (e) =>
            agir(e.currentTarget, async () => {
              try {
                const r = await api('POST', `instance/${inst.id}/action/${a.id}`, {});
                notifier(r.message, 'ok');
              } catch (err) {
                if (a.id === 'sortie' && /Aucun acte/.test(err.message)) {
                  const forcer = el('button', { class: 'btn petit danger', onclick: (ev) => agir(ev.currentTarget, async () => (notifier((await api('POST', `instance/${inst.id}/action/sortie`, { forcer: true })).message, 'ok'), fermerModale())) }, 'Forcer quand meme');
                  ouvrirModale('Sortie impossible pour le moment', el('div', {}, el('p', {}, err.message), forcer));
                  return;
                }
                throw err;
              }
              setTimeout(rafraichir, 1500);
            }),
        },
        a.nom
      ),
      el('span', { class: 'aide' }, a.aide)
    )
  );
  const zoneParcours = el('div');
  if (etat.parcoursOuverts.has(inst.id)) remplirParcours(zoneParcours, inst.id);
  return el(
    'div',
    { class: 'carte instance' },
    el('div', { class: 'instance-tete' }, el('div', {}, el('div', { class: 'titre' }, titre), el('div', { class: 'id' }, `${inst.id.slice(0, 8)} - demarre ${jourHeure(inst.debut)}`)), inst.incidents.length ? el('span', { class: 'badge rouge' }, 'incident') : inst.taches.length ? el('span', { class: 'badge vert' }, 'action humaine') : el('span', { class: 'badge orange' }, 'en attente')),
    etapes,
    blocVariables(inst.variables),
    incidents,
    taches,
    actions,
    el(
      'div',
      { class: 'pied' },
      el('button', { class: 'btn petit', onclick: () => basculerParcours(zoneParcours, inst) }, 'Parcours'),
      el('a', { class: 'btn petit', href: adresse(`${etat.info.urls.camunda}/camunda/app/cockpit/default/#/process-instance/${inst.id}/runtime`), target: '_blank', rel: 'noopener' }, 'Cockpit'),
      el('span', { class: 'espace' }),
      el('button', { class: 'btn petit danger', onclick: (e) => agir(e.currentTarget, async () => (notifier((await api('DELETE', `instance/${inst.id}`)).message), rafraichir())) }, 'Annuler l\'instance')
    ),
    zoneParcours
  );
}

async function afficherInstances(idProc) {
  const conteneur = $(`#${idProc}-instances`);
  if (etat.formsOuverts.size > 0 && conteneur.children.length) return; // ne pas effacer un formulaire en cours de saisie
  const [instances, histo] = await Promise.all([api('GET', `p/${idProc}/instances`), api('GET', `p/${idProc}/historique`)]);
  $(`#${idProc}-compteur`).textContent = `(${instances.length})`;
  conteneur.replaceChildren(...(instances.length ? instances.map((i) => carteInstance(idProc, i)) : [el('div', { class: 'vide' }, 'Aucune instance en cours.')]));
  $(`#${idProc}-historique`).replaceChildren(
    histo.length
      ? el(
          'div',
          { class: 'carte defile' },
          el(
            'table',
            { class: 'tableau' },
            el('tr', {}, el('th', {}, 'Fin'), el('th', {}, 'Resultat'), el('th', {}, 'Donnees'), el('th', {})),
            histo.map((h) =>
              el(
                'tr',
                {},
                el('td', {}, jourHeure(h.fin)),
                el('td', {}, el('span', { class: `badge ${/annul|refus|rejet/i.test(h.finNom) ? 'orange' : 'vert'}` }, h.finNom)),
                el('td', {}, blocVariables(h.variables)),
                el('td', {}, el('a', { class: 'btn petit', href: adresse(`${etat.info.urls.camunda}/camunda/app/cockpit/default/#/history/process-instance/${h.id}`), target: '_blank', rel: 'noopener' }, 'Cockpit'))
              )
            )
          )
        )
      : el('div', { class: 'vide' }, 'Aucune instance terminee.')
  );
}

// ------------------------------------------------------------ PROCESSUS 1
const SCENARIOS_P1 = [
  { ipg: 'IPG-0001', nom: 'Nominal', desc: 'CNAM, droits OK, 1200 DT, accepte' },
  { ipg: 'IPG-0002', nom: 'Droits invalides', desc: 'regularisation par l\'accueil' },
  { ipg: 'IPG-0003', nom: 'Facture a controler', desc: 'assureur STAR, 4500 DT' },
  { ipg: 'IPG-0004', nom: 'Rejet CNAM', desc: 'rejet, correction, acceptation v2' },
];
$('#p1-scenarios').replaceChildren(...SCENARIOS_P1.map((s) => el('button', { class: 'scenario', type: 'button', onclick: () => ($('#p1-ipg').value = s.ipg) }, el('b', {}, `${s.ipg} - ${s.nom}`), el('span', {}, s.desc))));
$('#p1-form').addEventListener('submit', (e) => {
  e.preventDefault();
  agir($('#p1-form button'), async () => {
    const r = await api('POST', 'p/p1/demarrer', { ipg: $('#p1-ipg').value.trim() });
    notifier(r.message, 'ok');
    setTimeout(rafraichir, 1500);
  });
});

// ------------------------------------------------------------ PROCESSUS 2
async function afficherStocks() {
  try {
    const stocks = await api('GET', 'stocks');
    $('#p2-stocks').replaceChildren(
      el(
        'table',
        { class: 'tableau' },
        el('tr', {}, el('th', {}, 'Article'), el('th', {}, 'Stock'), el('th', {}, 'Seuil'), el('th', {})),
        stocks.map((s) => {
          const sous = s.stockActuel < s.seuil;
          return el(
            'tr',
            {},
            el('td', {}, el('b', {}, s.codeArticle), el('div', { class: 'aide' }, `${s.libelle} - ${s.fournisseur || ''}`)),
            el('td', {}, el('span', { class: `badge ${sous ? 'rouge' : 'vert'}` }, s.stockActuel)),
            el('td', {}, s.seuil),
            el(
              'td',
              {},
              el(
                'div',
                { class: 'boutons' },
                sous
                  ? null
                  : el('button', { class: 'btn petit primaire', onclick: (e) => agir(e.currentTarget, async () => (notifier((await api('POST', `stocks/${s.codeArticle}/declencher`)).message, 'ok'), setTimeout(rafraichir, 3000))) }, `Declencher (-${s.stockActuel - s.seuil + 1})`),
                el('button', { class: 'btn petit', onclick: (e) => agir(e.currentTarget, async () => (notifier((await api('POST', `stocks/${s.codeArticle}/reapprovisionner`, {})).message, 'ok'), rafraichir())) }, sous ? 'Remettre au-dessus du seuil' : '+ stock')
              )
            )
          );
        })
      )
    );
  } catch (e) {
    $('#p2-stocks').replaceChildren(el('p', { class: 'incident' }, e.message));
  }
}
$('#p2-form').addEventListener('submit', (e) => {
  e.preventDefault();
  const f = new FormData(e.currentTarget);
  agir($('#p2-form button'), async () => {
    const r = await api('POST', 'p/p2/demarrer', Object.fromEntries(f));
    notifier(r.message, 'ok');
    setTimeout(rafraichir, 1500);
  });
});

// ------------------------------------------------------------ TESTS
$('#btn-verifier').addEventListener('click', (e) =>
  agir(e.currentTarget, async () => {
    $('#verif-urls').replaceChildren(el('p', { class: 'aide' }, 'Verification...'));
    const r = await api('GET', 'verifier');
    $('#verif-urls').replaceChildren(
      el(
        'div',
        { class: 'defile' },
        el(
          'table',
          { class: 'tableau' },
          el('tr', {}, el('th', {}), el('th', {}, 'Brique'), el('th', {}, 'Reponse'), el('th', {}, 'URL')),
          r.map((x) =>
            el('tr', {}, el('td', {}, el('span', { class: `point ${x.joignable ? 'marche' : 'arret'}` })), el('td', {}, x.nom), el('td', {}, x.joignable ? `HTTP ${x.status} - ${x.ms} ms` : x.erreur), el('td', { class: 'aide' }, x.url))
          )
        )
      )
    );
  })
);

function initTests() {
  const cles = etat.info.cles;
  const sondes = [
    ['Sans cle (401)', ''],
    ['Cle inconnue (401)', 'cle-bidon'],
    ['Accueil (200)', cles.accueil],
    ['Pharmacie (403)', cles.pharmacie],
  ];
  $('#sondes-gateway').replaceChildren(
    ...sondes.map(([nom, cle]) =>
      el('button', {
        class: 'btn petit',
        onclick: (e) =>
          agir(e.currentTarget, async () => {
            const r = await api('GET', `gateway?cle=${encodeURIComponent(cle)}`);
            $('#sonde-resultat').textContent = `${nom}\nHTTP ${r.status}${r.erreur ? ' - ' + r.erreur : ''}\n${typeof r.corps === 'string' ? r.corps : JSON.stringify(r.corps, null, 2)}`;
          }),
      }, nom)
    )
  );
}

$('#form-facture').addEventListener('submit', (e) => {
  e.preventDefault();
  const id = new FormData(e.currentTarget).get('id');
  agir($('#form-facture button'), async () => {
    const r = await api('GET', `facture/${encodeURIComponent(id)}`);
    $('#facture-resultat').textContent = `HTTP ${r.status}\n${JSON.stringify(r.data, null, 2)}`;
  });
});

async function afficherResultats() {
  const zone = $('#actions-resultats');
  if (zone.dataset.pret) return;
  const boutons = [];
  for (const m of etat.info.machines.filter((x) => x.agent)) {
    const actions = await actionsDe(m.id).catch(() => []);
    for (const a of actions.filter((x) => ['Resultats', 'Tests'].includes(x.groupe))) {
      const b = boutonAction(m.id, a);
      if (etat.info.machines.length > 1) b.textContent += ` (${m.nom})`;
      boutons.push(b);
    }
  }
  zone.replaceChildren(...(boutons.length ? boutons : [el('p', { class: 'aide' }, 'Aucune action disponible.')]));
  zone.dataset.pret = '1';
}

// ------------------------------------------------------------ LIENS
function initLiens() {
  const u = etat.info.urls;
  const liens = [
    ['Tasklist (taches humaines)', `${u.camunda}/camunda/app/tasklist/`],
    ['Cockpit (suivi des instances)', `${u.camunda}/camunda/app/cockpit/`],
    ['Admin Camunda', `${u.camunda}/camunda/app/admin/`],
    ['RabbitMQ (medilink / medilink)', u.rabbitmq],
    ['Mailpit (e-mails de rejet)', u.mailpit],
    ['Kong Manager', u.kongManager],
    ['Console API ESB Soins', u.esbSoins && u.esbSoins.replace(/\/esb-soins$/, '/console/')],
    ['Sante ESB Gestion', u.esbGestion && `${u.esbGestion}/health`],
    ['API DossierSoins (Swagger)', u.dossiersoins && `${u.dossiersoins}/docs`],
    ['WSDL du faux CNAM', u.cnam && `${u.cnam}/cnam/droits?wsdl`],
  ].filter(([, url]) => url);
  $('#liste-liens').replaceChildren(...liens.map(([nom, url]) => el('a', { class: 'lien', href: adresse(url), target: '_blank', rel: 'noopener' }, el('b', {}, nom), el('span', {}, adresse(url)))));
  $('#comptes').replaceChildren(el('tr', {}, el('th', {}, 'Compte / mot de passe'), el('th', {}, 'Role')), ...etat.info.comptes.map((c) => el('tr', {}, el('td', {}, el('code', {}, c.compte)), el('td', {}, c.role))));
  $('#cles').replaceChildren(el('tr', {}, el('th', {}, 'Role'), el('th', {}, 'En-tete apikey')), ...Object.entries(etat.info.cles).map(([r, c]) => el('tr', {}, el('td', {}, r), el('td', {}, el('code', {}, c)))));
  $('#url-tel').textContent = `http://<IP Tailscale du PC>:${location.port || 7070}/?token=<jeton>`;
}
$('#btn-oublier-jeton').addEventListener('click', () => (localStorage.removeItem('panneau-jeton'), notifier('Jeton oublie sur cet appareil')));

// ------------------------------------------------------------ boucle d'actualisation
let enCours = false;
async function rafraichir() {
  if (enCours || !etat.info) return;
  enCours = true;
  try {
    if (etat.onglet === 'demarrage') await afficherDemarrage();
    else if (etat.onglet === 'p1') await afficherInstances('p1');
    else if (etat.onglet === 'p2') await Promise.all([afficherInstances('p2'), afficherStocks()]);
    else if (etat.onglet === 'tests') await afficherResultats();
  } catch (e) {
    if (etat.onglet === 'p1' || etat.onglet === 'p2') $(`#${etat.onglet}-instances`).replaceChildren(el('div', { class: 'vide' }, `Impossible de lire les instances : ${e.message}`));
    else notifier(e.message, 'erreur');
  } finally {
    enCours = false;
  }
}

async function demarrer() {
  try {
    etat.info = await api('GET', 'info');
  } catch (e) {
    notifier(e.message, 'erreur');
    return setTimeout(demarrer, 3000);
  }
  const multi = etat.info.machines.length > 1;
  $('#sous-titre').textContent = multi ? `Hub : ${etat.info.self} - ${etat.info.machines.length} machines` : 'Panneau de pilotage - 1 PC';
  const u = etat.info.urls;
  $('#p1-urls').textContent = `couvertureUrl   ${u.couverture}/couvertures\nsejourUrl       ${u.sejour}\nesbGestionUrl   ${u.esbGestion}\ndossiersoinsUrl ${u.dossiersoins}`;
  initLiens();
  initTests();
  $('#tiroir').classList.add('plie');
  document.body.classList.add('tiroir-plie');
  $('#tiroir-plier').textContent = 'Agrandir';
  $('#tiroir-console').textContent = 'Les sorties des taches (demarrages, scripts, tests) s\'affichent ici.';
  await rafraichir();
  setInterval(() => document.visibilityState === 'visible' && rafraichir(), 5000);
}
demarrer();
