// Journal des requetes HTTP : une ligne par appel, au format
//   2026-12-06 16:49:07  [facturation]  POST    /factures/FAC-0001/encaissement   200   12 ms
// Ni corps ni en-tetes ne sont affiches (ils peuvent contenir des donnees de patients).
// Ce fichier est identique dans les 4 dossiers de services (chaque dossier est un projet npm separe).

const COULEURS = { reset: '\x1b[0m', gris: '\x1b[90m', vert: '\x1b[32m', jaune: '\x1b[33m', rouge: '\x1b[31m' };
const colore = process.stdout.isTTY && !process.env.NO_COLOR;

function peindre(couleur, texte) {
  return colore ? `${COULEURS[couleur]}${texte}${COULEURS.reset}` : texte;
}

function deuxChiffres(n) {
  return String(n).padStart(2, '0');
}

// Date locale "AAAA-MM-JJ HH:MM:SS"
function horodatage(date = new Date()) {
  return (
    `${date.getFullYear()}-${deuxChiffres(date.getMonth() + 1)}-${deuxChiffres(date.getDate())} ` +
    `${deuxChiffres(date.getHours())}:${deuxChiffres(date.getMinutes())}:${deuxChiffres(date.getSeconds())}`
  );
}

function couleurStatut(status) {
  if (status >= 500) return 'rouge';
  if (status >= 400) return 'jaune';
  return 'vert';
}

// Middleware Express : a mettre avant les autres (app.use(journalRequetes('nom'))).
// Les appels GET /health ne sont pas affiches (ils viennent des controles de disponibilite).
function journalRequetes(nomService) {
  const etiquette = `[${nomService}]`.padEnd(14);
  return (req, res, next) => {
    const debut = process.hrtime.bigint();
    res.on('finish', () => {
      const chemin = req.originalUrl || req.url;
      if (req.method === 'GET' && chemin === '/health') return;
      const ms = Number(process.hrtime.bigint() - debut) / 1e6;
      const duree = ms < 10 ? ms.toFixed(1) : String(Math.round(ms));
      console.log(
        `${peindre('gris', horodatage())}  ${etiquette}${req.method.padEnd(7)} ${chemin.padEnd(44)} ` +
          `${peindre(couleurStatut(res.statusCode), String(res.statusCode))}  ${duree.padStart(5)} ms`
      );
    });
    next();
  };
}

module.exports = { journalRequetes, horodatage };
