// Pilotage des processus 1 et 2 par l'API REST de Camunda et des services (depuis le hub).
'use strict';
const { ErreurApi, httpJson, messageErreur } = require('./util');

const PROCESSUS = {
  p1: {
    cle: 'processus1-admission-facturation',
    nom: 'Processus 1 - Admission et facturation',
    variables: ['ipg', 'organisme', 'droitsValides', 'accordId', 'sejourId', 'litId', 'factureId', 'montantTotal', 'bordereauId', 'decisionCnam', 'motifRejet'],
  },
  p2: {
    cle: 'processus2-reapprovisionnement',
    nom: 'Processus 2 - Reapprovisionnement pharmacie',
    variables: ['codeArticle', 'libelle', 'stockActuel', 'seuil', 'commandeId', 'fournisseur', 'quantite', 'montant', 'quantiteRecue', 'montantFacture', 'decisionPharmacien', 'decisionDaf'],
  },
};

// Valeurs proposees dans les formulaires (l'utilisateur peut les changer)
const SUGGESTIONS = {
  Encaisser: (v) => ({ montantEncaisse: v.partPatient, moyenPaiement: 'ESPECES' }),
  ControlerFacture: () => ({ decisionControle: 'VALIDEE', motifControle: 'Controle effectue depuis le panneau' }),
  CorrigerRejet: () => ({ motifCorrection: 'Code acte corrige' }),
  RegulariserDroits: () => ({ droitsRegularises: true }),
  T_ValiderCommande: () => ({ decisionPharmacien: 'VALIDEE' }),
  T_ValiderDepense: () => ({ decisionDaf: 'VALIDEE' }),
  T_Receptionner: (v) => ({ quantiteRecue: v.quantite, montantFacture: v.montant }),
  T_TraiterEcart: () => ({ commentaireEcart: 'Fournisseur contacte, reliquat a venir' }),
  T_Payer: (v) => ({ referencePaiement: `VIR-${v.commandeId || 'PANNEAU'}` }),
};

function valeurs(vars) {
  const r = {};
  for (const [k, v] of Object.entries(vars || {})) r[k] = v.value;
  return r;
}

module.exports = function creerProcessus(cfg) {
  const U = cfg.urls;
  const moteur = () => `${U.camunda}/engine-rest`;

  // Passerelle Kong ("viaGateway": true) : le panneau joue les postes de travail. Chaque ACTION METIER passe par
  // http://<kong>:8000/api/... avec la cle d'API du role qui la ferait (accueil, soins, facturation, pharmacie ;
  // "admin" pour la validation DAF, qui n'a pas de role Kong). Hors passerelle, par choix :
  //  - la supervision de Camunda (liste des instances, historique, relance, annulation) : console d'administration,
  //    elle interroge le moteur sans passer par un role metier (et sans subir la limite de 5 req/s) ;
  //  - les declencheurs techniques (consommation et reception de stock, reponse du portail CNAM), qui
  //    simulent des systemes exterieurs ou l'ESB et n'ont pas de route Kong.
  const kong = cfg.viaGateway && U.kong ? U.kong.replace(/\/+$/, '') : null;
  const CLES = { accueil: 'cle-accueil', soins: 'cle-soins', facturation: 'cle-facturation', pharmacie: 'cle-pharmacie', admin: 'cle-admin' };
  // Role de chaque tache humaine = son groupe candidat dans le BPMN
  const ROLE_TACHE = {
    RegulariserDroits: 'accueil', OuvrirSejour: 'accueil', Encaisser: 'accueil',
    ControlerFacture: 'facturation', CorrigerRejet: 'facturation', T_Payer: 'facturation',
    T_ValiderCommande: 'pharmacie', T_Receptionner: 'pharmacie', T_TraiterEcart: 'pharmacie',
    T_ValiderDepense: 'admin',
  };
  const ROUTE_SERVICE = { sejour: '/api', stock: '/api', facturation: '/api', esbGestion: '/api/esb-gestion' };

  // role : si fourni et que la passerelle est active, l'appel passe par Kong (/api/workflow) avec la cle de ce role
  async function cam(methode, chemin, corps, role) {
    const parKong = kong && role;
    const url = parKong ? `${kong}/api/workflow${chemin}` : moteur() + chemin;
    const r = await httpJson(methode, url, corps, { delaiMs: 30000, entetes: parKong ? { apikey: CLES[role] } : undefined });
    if (!r.ok) {
      if (r.status === 404 && methode === 'GET') return null;
      throw new ErreurApi(r.status === 0 ? 503 : 502, `Camunda ${methode} ${chemin.split('?')[0]} : ${messageErreur(r)}`);
    }
    return r.data;
  }

  // role : si fourni et que la passerelle est active, l'appel passe par Kong avec la cle de ce role
  async function service(nom, methode, chemin, corps, role) {
    if (!U[nom]) throw new ErreurApi(500, `URL "${nom}" absente de la configuration`);
    const parKong = kong && role && ROUTE_SERVICE[nom];
    const base = parKong ? kong + ROUTE_SERVICE[nom] : U[nom];
    const r = await httpJson(methode, base + chemin, corps, { delaiMs: 60000, entetes: parKong ? { apikey: CLES[role] } : undefined });
    return r;
  }

  const proc = (id) => {
    const p = PROCESSUS[id];
    if (!p) throw new ErreurApi(404, `Processus inconnu : ${id}`);
    return p;
  };

  // ------------------------------------------------------------ etat du moteur
  async function etatMoteur() {
    const moteurOk = await httpJson('GET', `${moteur()}/engine`, undefined, { delaiMs: 4000 });
    if (!moteurOk.ok) return { camunda: false, raison: messageErreur(moteurOk) };
    const [d1, d2, u1, u2] = await Promise.all([
      cam('GET', `/process-definition/key/${PROCESSUS.p1.cle}`),
      cam('GET', `/process-definition/key/${PROCESSUS.p2.cle}`),
      cam('GET', '/user/accueil1/profile'),
      cam('GET', '/user/pharma1/profile'),
    ]);
    return {
      camunda: true,
      p1: d1 ? { version: d1.version } : null,
      p2: d2 ? { version: d2.version } : null,
      comptes: !!u1 && !!u2,
    };
  }

  // ------------------------------------------------------------ instances en cours
  function actionsContextuelles(idProc, actives, vars) {
    const ids = new Set(actives.map((a) => a.id));
    const a = [];
    if (idProc === 'p1') {
      if (ids.has('AttenteSortie')) a.push({ id: 'sortie', nom: 'Valider la sortie du patient', aide: `PUT ${kong ? kong + '/api' : U.sejour}/sejours/${vars.sejourId}/sortie : Sejour -> ESB Soins -> Camunda` });
      if (ids.has('AttenteReponseCnam') || ids.has('AttenteReponseCorrigee')) {
        a.push({ id: 'cnam-accepte', nom: 'Reponse CNAM : ACCEPTE', aide: 'Le portail Mockoon repond normalement tout seul en ~15 s. Bouton de secours.' });
        a.push({ id: 'cnam-rejete', nom: 'Reponse CNAM : REJETE', aide: 'Simule un rejet (e-mail dans Mailpit, puis tache de correction).' });
      }
    }
    return a;
  }

  async function instances(idProc) {
    const p = proc(idProc);
    const liste = (await cam('GET', `/process-instance?processDefinitionKey=${p.cle}`)) || [];
    const details = await Promise.all(
      liste.map(async (pi) => {
        const [actives, taches, incidents, vars, histo] = await Promise.all([
          cam('GET', `/history/activity-instance?processInstanceId=${pi.id}&unfinished=true`),
          cam('GET', `/task?processInstanceId=${pi.id}`),
          cam('GET', `/incident?processInstanceId=${pi.id}`),
          cam('GET', `/process-instance/${pi.id}/variables?deserializeValues=false`),
          cam('GET', `/history/process-instance/${pi.id}`),
        ]);
        const v = valeurs(vars);
        const etapes = (actives || [])
          .filter((a) => !['processDefinition', 'subProcess'].includes(a.activityType))
          .map((a) => ({ id: a.activityId, nom: a.activityName || a.activityId, type: a.activityType, depuis: a.startTime }));
        const garde = {};
        for (const k of p.variables) if (v[k] !== undefined && v[k] !== null && v[k] !== '') garde[k] = v[k];
        return {
          id: pi.id,
          businessKey: pi.businessKey,
          debut: histo ? histo.startTime : null,
          etapes,
          taches: (taches || []).map((t) => ({ id: t.id, nom: t.name, cle: t.taskDefinitionKey, creee: t.created, assignee: t.assignee })),
          incidents: (incidents || []).map((i) => ({ id: i.id, message: i.incidentMessage, activite: i.activityId, type: i.incidentType, job: i.configuration })),
          variables: garde,
          actions: actionsContextuelles(idProc, etapes, v),
        };
      })
    );
    return details.sort((a, b) => String(b.debut).localeCompare(String(a.debut)));
  }

  async function historique(idProc) {
    const p = proc(idProc);
    const liste = (await cam('GET', `/history/process-instance?processDefinitionKey=${p.cle}&finished=true&sortBy=endTime&sortOrder=desc&maxResults=10`)) || [];
    return Promise.all(
      liste.map(async (h) => {
        const [fins, vars] = await Promise.all([
          cam('GET', `/history/activity-instance?processInstanceId=${h.id}&activityType=noneEndEvent`),
          cam('GET', `/history/variable-instance?processInstanceId=${h.id}&deserializeValues=false`),
        ]);
        const v = {};
        for (const x of vars || []) if (p.variables.includes(x.name) && x.value !== null && x.value !== '') v[x.name] = x.value;
        const fin = (fins || [])[0];
        return { id: h.id, debut: h.startTime, fin: h.endTime, etat: h.state, finNom: fin ? fin.activityName : h.state === 'EXTERNALLY_TERMINATED' ? 'Annulee' : '-', variables: v };
      })
    );
  }

  async function parcours(idInstance) {
    const acts = (await cam('GET', `/history/activity-instance?processInstanceId=${idInstance}&sortBy=startTime&sortOrder=asc`)) || [];
    return acts
      .filter((a) => !['processDefinition', 'sequenceFlow'].includes(a.activityType))
      .map((a) => ({ nom: a.activityName || a.activityId, type: a.activityType, debut: a.startTime, fin: a.endTime, annule: a.canceled }));
  }

  // ------------------------------------------------------------ demarrage
  async function demarrer(idProc, corps) {
    const p = proc(idProc);
    let variables;
    if (idProc === 'p1') {
      const ipg = String(corps.ipg || '').trim();
      if (!/^IPG-\d+$/.test(ipg)) throw new ErreurApi(400, 'IPG attendu au format IPG-0001');
      variables = {
        ipg: { value: ipg, type: 'String' },
        couvertureUrl: { value: `${U.couverture}/couvertures`, type: 'String' },
        sejourUrl: { value: U.sejour, type: 'String' },
        esbGestionUrl: { value: U.esbGestion, type: 'String' },
        dossiersoinsUrl: { value: U.dossiersoins, type: 'String' },
      };
    } else {
      const code = String(corps.codeArticle || '').trim();
      if (!code) throw new ErreurApi(400, 'codeArticle obligatoire');
      variables = {
        codeArticle: { value: code, type: 'String' },
        libelle: { value: corps.libelle || '', type: 'String' },
        stockActuel: { value: Number(corps.stockActuel), type: 'Integer' },
        seuil: { value: Number(corps.seuil), type: 'Integer' },
        commandesUrl: { value: U.commandes, type: 'String' },
        stockUrl: { value: U.stock, type: 'String' },
        esbGestionUrl: { value: U.esbGestion, type: 'String' },
      };
    }
    const r = await cam('POST', `/process-definition/key/${p.cle}/start`, { variables, businessKey: corps.businessKey || undefined }, idProc === 'p1' ? 'accueil' : 'pharmacie');
    return { id: r.id, message: `${p.nom} demarre (instance ${r.id.slice(0, 8)})` };
  }

  // ------------------------------------------------------------ taches humaines
  async function formulaire(idTache) {
    const t = await cam('GET', `/task/${idTache}`);
    if (!t) throw new ErreurApi(404, 'Tache introuvable (deja terminee ?)');
    const schema = await cam('GET', `/task/${idTache}/deployed-form`);
    const vars = valeurs(await cam('GET', `/process-instance/${t.processInstanceId}/variables?deserializeValues=false`));
    const suggestion = SUGGESTIONS[t.taskDefinitionKey] ? SUGGESTIONS[t.taskDefinitionKey](vars) : {};
    if (t.taskDefinitionKey === 'OuvrirSejour' && U.sejour) {
      const lits = await service('sejour', 'GET', '/lits/libres', undefined, 'accueil');
      if (lits.ok && Array.isArray(lits.data) && lits.data.length) {
        const l = lits.data[0];
        suggestion.litId = l.litId || l.id || l.lit_id;
        if (l.service) suggestion.serviceSejour = l.service;
      }
    }
    const champs = ((schema && schema.components) || [])
      .filter((c) => c.key)
      .map((c) => ({
        cle: c.key,
        libelle: c.label || c.key,
        type: c.type,
        options: (c.values || []).map((o) => ({ valeur: o.value, libelle: o.label || o.value })),
        obligatoire: !!(c.validate && c.validate.required),
        lectureSeule: !!(c.disabled || c.readonly),
        valeur: vars[c.key] !== undefined && vars[c.key] !== null ? vars[c.key] : suggestion[c.key] !== undefined ? suggestion[c.key] : c.defaultValue !== undefined ? c.defaultValue : '',
      }));
    return { id: t.id, nom: t.name, cle: t.taskDefinitionKey, groupe: null, champs };
  }

  async function terminer(idTache, saisies) {
    const schema = await cam('GET', `/task/${idTache}/deployed-form`);
    if (schema === null) throw new ErreurApi(404, 'Tache introuvable (deja terminee ?)');
    const tache = await cam('GET', `/task/${idTache}`);
    const variables = {};
    for (const c of schema.components || []) {
      if (!c.key || c.disabled || c.readonly) continue;
      const brut = saisies[c.key];
      const vide = brut === undefined || brut === null || brut === '';
      if (vide) {
        if (c.validate && c.validate.required && c.type !== 'checkbox' && c.type !== 'boolean') throw new ErreurApi(400, `Champ obligatoire : ${c.label || c.key}`);
        if (c.type !== 'checkbox' && c.type !== 'boolean') continue;
      }
      if (c.type === 'number') {
        const n = Number(String(brut).replace(',', '.'));
        if (Number.isNaN(n)) throw new ErreurApi(400, `Nombre invalide : ${c.label || c.key}`);
        variables[c.key] = { value: n, type: Number.isInteger(n) ? 'Long' : 'Double' };
      } else if (c.type === 'checkbox' || c.type === 'boolean') {
        variables[c.key] = { value: brut === true || brut === 'true', type: 'Boolean' };
      } else {
        variables[c.key] = { value: String(brut), type: 'String' };
      }
    }
    await cam('POST', `/task/${idTache}/complete`, { variables }, tache ? ROLE_TACHE[tache.taskDefinitionKey] || 'admin' : 'admin');
    return { message: 'Tache terminee' };
  }

  // ------------------------------------------------------------ actions contextuelles et maintenance
  async function variablesInstance(id) {
    const v = await cam('GET', `/process-instance/${id}/variables?deserializeValues=false`);
    if (!v) throw new ErreurApi(404, 'Instance introuvable (terminee ?)');
    return valeurs(v);
  }

  async function action(idInstance, idAction, corps = {}) {
    const v = await variablesInstance(idInstance);
    if (idAction === 'sortie') {
      if (!v.sejourId) throw new ErreurApi(409, "Pas encore de sejour pour cette instance");
      const actes = await service('sejour', 'GET', `/sejours/${v.sejourId}/actes`, undefined, 'soins');
      if (!corps.forcer && actes.ok && Array.isArray(actes.data) && actes.data.length === 0) {
        throw new ErreurApi(
          409,
          `Aucun acte importe pour ${v.sejourId}. L'ESB Soins doit d'abord traiter le CSV DossierSoins (dossier "entree" -> "traite"). ` +
            'Verifier l\'ESB et le dossier, puis reessayer (ou forcer : la facture sera refusee sans acte).'
        );
      }
      const r = await service('sejour', 'PUT', `/sejours/${v.sejourId}/sortie`, undefined, 'soins');
      if (!r.ok) throw new ErreurApi(502, `Sortie refusee : ${messageErreur(r)}`);
      const nb = (r.data && r.data.actes ? r.data.actes.length : 0);
      return { message: `Sortie validee pour ${v.sejourId} (${nb} acte(s)) : la facture va etre creee`, data: r.data };
    }
    if (idAction === 'cnam-accepte' || idAction === 'cnam-rejete') {
      if (!v.bordereauId) throw new ErreurApi(409, 'Pas de bordereau pour cette instance');
      const decision = idAction === 'cnam-accepte' ? 'ACCEPTE' : 'REJETE';
      const r = await service('esbGestion', 'POST', '/cnam/reponses', { bordereauId: v.bordereauId, decision, motif: decision === 'REJETE' ? 'Code acte invalide (panneau)' : null });
      if (!r.ok) throw new ErreurApi(502, `ESB Gestion : ${messageErreur(r)}`);
      return { message: `Reponse CNAM ${decision} envoyee pour ${v.bordereauId}` };
    }
    throw new ErreurApi(404, `Action inconnue : ${idAction}`);
  }

  async function reessayer(idInstance) {
    const incidents = (await cam('GET', `/incident?processInstanceId=${idInstance}`)) || [];
    let n = 0;
    for (const i of incidents) {
      if (i.incidentType === 'failedJob' && i.configuration) {
        await cam('PUT', `/job/${i.configuration}/retries`, { retries: 1 });
        n++;
      }
    }
    return { message: n ? `${n} incident(s) relance(s)` : 'Aucun incident relancable' };
  }

  async function annuler(idInstance) {
    await cam('DELETE', `/process-instance/${idInstance}?skipCustomListeners=true`);
    return { message: 'Instance annulee' };
  }

  // ------------------------------------------------------------ processus 2 : stock
  async function stocks() {
    const r = await service('stock', 'GET', '/stocks', undefined, 'pharmacie');
    if (!r.ok) throw new ErreurApi(502, `Service Stock : ${messageErreur(r)}`);
    return r.data;
  }

  async function article(code) {
    const r = await service('stock', 'GET', `/stocks/${encodeURIComponent(code)}`, undefined, 'pharmacie');
    if (!r.ok) throw new ErreurApi(r.status === 404 ? 404 : 502, `Service Stock : ${messageErreur(r)}`);
    return r.data;
  }

  // Consomme juste ce qu'il faut pour passer sous le seuil : le Service Stock publie stockSousSeuil
  // dans RabbitMQ, l'ESB Soins le lit et demarre le processus 2 dans Camunda.
  async function declencher(code) {
    const a = await article(code);
    if (a.stockActuel < a.seuil) throw new ErreurApi(409, `${code} est deja sous le seuil (${a.stockActuel} < ${a.seuil}) : le reapprovisionner d'abord`);
    const quantite = a.stockActuel - a.seuil + 1;
    const r = await service('stock', 'POST', '/consommations', { sejourId: 'PANNEAU', codeArticle: code, quantite });
    if (!r.ok) throw new ErreurApi(502, `Service Stock : ${messageErreur(r)}`);
    return {
      message: `${quantite} ${code} consommes : stock ${r.data.stockActuel} < seuil ${r.data.seuil}, evenement ${r.data.publication}. Le processus 2 demarre via RabbitMQ -> ESB Soins.`,
      data: r.data,
    };
  }

  async function reapprovisionner(code, quantite) {
    const a = await article(code);
    const q = Number(quantite) > 0 ? Number(quantite) : Math.max(a.seuil - a.stockActuel + 5, 5);
    const r = await service('stock', 'POST', '/receptions', { codeArticle: code, quantite: q });
    if (!r.ok) throw new ErreurApi(502, `Service Stock : ${messageErreur(r)}`);
    return { message: `+${q} ${code} en stock`, data: r.data };
  }

  // ------------------------------------------------------------ verifications et tests
  async function verifierUrls() {
    const cibles = [
      ['camunda', '/engine-rest/engine'],
      ['patient', '/patients/IPG-0001'],
      ['couverture', '/couvertures/IPG-0001'],
      ['sejour', '/lits/libres'],
      ['stock', '/stocks'],
      ['facturation', '/health'],
      ['commandes', '/health'],
      ['esbSoins', '/droits'],
      ['esbGestion', '/health'],
      ['dossiersoins', '/docs'],
      ['cnam', '/cnam/droits?wsdl'],
      ['assureur', '/'],
      ['portail', '/'],
      ['fournisseur', '/'],
      ['kong', '/'],
      ['mailpit', '/'],
      ['rabbitmq', '/'],
    ].filter(([k]) => U[k]);
    return Promise.all(
      cibles.map(async ([k, chemin]) => {
        const debut = Date.now();
        const r = await httpJson('GET', U[k] + chemin, undefined, { delaiMs: 5000 });
        return { nom: k, url: U[k] + chemin, joignable: r.status > 0, status: r.status, ms: Date.now() - debut, erreur: r.error || null };
      })
    );
  }

  async function sonderGateway(cle) {
    const r = await httpJson('GET', `${U.kong}/api/patients/IPG-0001`, undefined, { delaiMs: 8000, entetes: cle ? { apikey: cle } : {} });
    return { status: r.status, corps: r.data, erreur: r.error || null };
  }

  async function facture(id) {
    const r = await service('facturation', 'GET', `/factures/${encodeURIComponent(id)}`, undefined, 'facturation');
    return { status: r.status, data: r.data };
  }

  return { PROCESSUS, etatMoteur, instances, historique, parcours, demarrer, formulaire, terminer, action, reessayer, annuler, stocks, declencher, reapprovisionner, verifierUrls, sonderGateway, facture };
};
