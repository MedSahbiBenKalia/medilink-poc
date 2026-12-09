// Met en forme le journal JSON du plugin file-log de Kong (une ligne JSON par requete) pour le lire en direct.
// Lit l'entree standard ; utilise par logs-kong.sh :  docker exec medilink-kong tail -F /tmp/kong-requests.log | node kong-log.js
//
// Options :
//   --erreurs        n'affiche que les reponses >= 400
//   --role=NOM       n'affiche que ce role (accueil, soins, facturation, pharmacie, admin)
//   --chemin=TEXTE   n'affiche que les chemins contenant TEXTE
//   --detail         un bloc de plusieurs lignes par requete (client, route, adresse transmise, latences...)
//   --brut           affiche les lignes JSON telles quelles
//   --sans-couleur   pas de couleurs (par defaut : couleurs si la sortie est un terminal)
'use strict';

const args = process.argv.slice(2);
const opt = (nom) => args.some((a) => a === `--${nom}`);
const val = (nom) => {
  const a = args.find((x) => x.startsWith(`--${nom}=`));
  return a ? a.slice(nom.length + 3) : null;
};
const SEULEMENT_ERREURS = opt('erreurs');
const ROLE = val('role');
const CHEMIN = val('chemin');
const DETAIL = opt('detail');
const BRUT = opt('brut');
const COULEUR = !opt('sans-couleur') && (process.stdout.isTTY || opt('couleur'));

const c = (code, t) => (COULEUR ? `\x1b[${code}m${t}\x1b[0m` : t);
const vert = (t) => c(32, t);
const jaune = (t) => c(33, t);
const rouge = (t) => c(31, t);
const cyan = (t) => c(36, t);
const gris = (t) => c(90, t);
const gras = (t) => c(1, t);

const couleurStatut = (s) => (s >= 500 ? rouge : s >= 400 ? jaune : s >= 300 ? cyan : vert);
const pad = (t, n) => (String(t).length > n ? `${String(t).slice(0, n - 1)}~` : String(t).padEnd(n));
const heure = (ms) => {
  const d = new Date(ms);
  const p = (n, l = 2) => String(n).padStart(l, '0');
  return `${p(d.getHours())}:${p(d.getMinutes())}:${p(d.getSeconds())}.${p(d.getMilliseconds(), 3)}`;
};
const octets = (n) => (n == null ? '-' : n < 1024 ? `${n} o` : `${(n / 1024).toFixed(1)} Ko`);
const ms = (n) => (n == null || n < 0 ? '-' : `${n} ms`);

// Pourquoi Kong a-t-il repondu lui-meme (sans appeler la brique) ?
function refusKong(e) {
  const s = e.response.status;
  const sansAmont = !e.tries || e.tries.length === 0;
  if (s === 401) return 'refuse par Kong : cle d\'API absente ou inconnue';
  if (s === 403) return 'refuse par Kong : ce role n\'a pas le droit sur cette route';
  if (s === 429) {
    const lim = e.response.headers && (e.response.headers['x-ratelimit-limit-second'] || e.response.headers['ratelimit-limit']);
    return `refuse par Kong : limite de debit depassee${lim ? ` (${lim}/s par role)` : ''}`;
  }
  if (s === 404 && !e.route) return 'aucune route Kong ne correspond a ce chemin';
  if (sansAmont && s >= 400) return 'repondu par Kong sans appeler la brique';
  return null;
}

function adresseTransmise(e) {
  const s = e.service;
  if (!s) return null;
  // upstream_uri = chemin + parametres envoyes a la brique (apres strip_path)
  return `${s.protocol || 'http'}://${s.host}${s.port ? `:${s.port}` : ''}${e.upstream_uri || s.path || ''}`;
}

const stats = { total: 0, '2xx': 0, '3xx': 0, '4xx': 0, '5xx': 0 };
const parRole = {};
let lignes = 0;

function entete() {
  console.log(gris(`${pad('HEURE', 12)}  ${pad('METHODE', 7)} ${pad('CHEMIN APPELE', 34)} ${pad('ROLE', 11)} ${pad('CODE', 4)} ${pad('DUREE', 8)} TRANSMIS A LA BRIQUE (ou raison du refus)`));
  console.log(gris('-'.repeat(130)));
}

function afficher(e) {
  const s = e.response.status;
  const role = (e.consumer && e.consumer.username) || '-';
  const chemin = e.request.uri || '/';
  const refus = refusKong(e);
  const amont = adresseTransmise(e);
  const colS = couleurStatut(s);
  const duree = ms(e.latencies && e.latencies.request);

  if (!DETAIL) {
    if (lignes % 40 === 0) entete();
    lignes++;
    let fin;
    if (refus) fin = colS(`x ${refus}`);
    else if (s >= 502 && s <= 504) fin = rouge(`-> ${e.service ? e.service.name : '?'} ${amont || ''}  (brique injoignable ou trop lente)`);
    else fin = `${gras('->')} ${cyan(e.service ? e.service.name : '?')} ${amont || ''}`;
    console.log(`${gris(heure(e.started_at))}  ${pad(e.request.method, 7)} ${pad(chemin, 34)} ${pad(role, 11)} ${colS(pad(s, 4))} ${pad(duree, 8)} ${fin}`);
    return;
  }

  console.log('');
  console.log(`${gris(heure(e.started_at))}  ${gras(e.request.method)} ${chemin}   ${colS(gras(String(s)))}`);
  const l = (nom, v) => console.log(`   ${gris(pad(nom, 12))}${v}`);
  l('client', e.client_ip || '-');
  l('role', `${role}${e.consumer ? gris('  (cle masquee)') : gris('  (aucune cle valide)')}`);
  l('route', e.route ? `${e.route.name}  ->  ${e.service ? e.service.name : '?'}` : 'aucune');
  if (refus) l('decision', colS(refus));
  if (amont) l('transmis a', `${e.request.method} ${amont}${e.tries && e.tries.length > 1 ? `   (${e.tries.length} essais)` : ''}`);
  l('reponse', `${colS(String(s))}  ${octets(e.response.size)}  type ${(e.response.headers && e.response.headers['content-type']) || '-'}`);
  const lat = e.latencies || {};
  l('duree', `${ms(lat.request)} au total (brique : ${ms(lat.proxy)}, Kong : ${ms(lat.kong)})`);
  const id = (e.request.headers && e.request.headers['x-correlation-id']) || (e.response.headers && e.response.headers['x-correlation-id']);
  if (id) l('correlation', id);
  const rh = e.response.headers || {};
  if (rh['x-ratelimit-remaining-second'] !== undefined) {
    l('debit', `${rh['x-ratelimit-remaining-second']}/${rh['x-ratelimit-limit-second']} restants cette seconde, ${rh['x-ratelimit-remaining-minute']}/${rh['x-ratelimit-limit-minute']} cette minute`);
  }
}

function retenir(e) {
  const s = e.response.status;
  stats.total++;
  stats[`${Math.floor(s / 100)}xx`] = (stats[`${Math.floor(s / 100)}xx`] || 0) + 1;
  const role = (e.consumer && e.consumer.username) || 'sans cle';
  parRole[role] = (parRole[role] || 0) + 1;
}

function traiter(ligne) {
  const t = ligne.trim();
  if (!t) return;
  if (BRUT) return console.log(t);
  if (t.startsWith('ERREUR KONG')) return console.log(rouge(t)); // erreur interne de Kong (--erreurs-kong)
  let e;
  try {
    e = JSON.parse(t);
  } catch {
    return console.log(gris(t)); // ligne qui n'est pas du JSON (message d'erreur de tail, par exemple)
  }
  if (!e.request || !e.response) return console.log(gris(t));
  if (SEULEMENT_ERREURS && e.response.status < 400) return;
  if (ROLE && !(e.consumer && e.consumer.username === ROLE)) return;
  if (CHEMIN && !String(e.request.uri).includes(CHEMIN)) return;
  retenir(e);
  afficher(e);
}

function bilan() {
  if (BRUT || stats.total === 0) return;
  const roles = Object.entries(parRole).map(([r, n]) => `${r} ${n}`).join(', ');
  console.log('');
  console.log(gras(`Bilan : ${stats.total} requete(s) - ${vert(`${stats['2xx']} en 2xx`)}, ${stats['3xx']} en 3xx, ${jaune(`${stats['4xx']} en 4xx`)}, ${rouge(`${stats['5xx']} en 5xx`)}  (${roles})`));
}

let reste = '';
process.stdin.setEncoding('utf8');
process.stdin.on('data', (morceau) => {
  reste += morceau;
  let i;
  while ((i = reste.indexOf('\n')) >= 0) {
    traiter(reste.slice(0, i));
    reste = reste.slice(i + 1);
  }
});
process.stdin.on('end', () => {
  if (reste) traiter(reste);
  bilan();
});
process.on('SIGINT', () => {
  bilan();
  process.exit(0);
});
if (!BRUT) {
  console.log(gras('Journal Kong en direct') + gris(`  (Ctrl+C pour arreter${SEULEMENT_ERREURS ? ' ; erreurs seulement' : ''}${ROLE ? ` ; role ${ROLE}` : ''}${CHEMIN ? ` ; chemin ${CHEMIN}` : ''})`));
}
