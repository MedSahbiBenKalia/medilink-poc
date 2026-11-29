// Regles metier pures (sans base ni HTTP) : testables seules.
// Les calculs se font en millimes (entiers) pour eviter les erreurs d'arrondi des flottants.

const toMillimes = (dt) => Math.round(Number(dt) * 1000);
const fromMillimes = (m) => m / 1000;

/**
 * @param actes   [{ codeActe, quantite, prixUnitaire? }]
 * @param tarifs  Map code -> prix (DT), issue de la table tarif
 * @param opts    { seuilControle, tauxOrganisme }
 * @returns { lignes, montantTotal, partOrganisme, partPatient, aControler, anomalie }
 */
function calculerFacture(actes, tarifs, { seuilControle, tauxOrganisme }) {
  const anomalies = [];
  const lignes = actes.map((a) => {
    const quantite = Number(a.quantite);
    let prix;
    if (tarifs.has(a.codeActe)) {
      prix = toMillimes(tarifs.get(a.codeActe));
    } else {
      anomalies.push(`Code acte inconnu : ${a.codeActe}`);
      prix = a.prixUnitaire !== undefined ? toMillimes(a.prixUnitaire) : 0;
    }
    return {
      codeActe: a.codeActe,
      quantite,
      prixUnitaire: fromMillimes(prix),
      montant: fromMillimes(prix * quantite),
      _millimes: prix * quantite,
    };
  });

  const total = lignes.reduce((s, l) => s + l._millimes, 0);
  const organisme = Math.round(total * tauxOrganisme);
  const patient = total - organisme; // la somme des deux parts est toujours egale au total

  if (total > toMillimes(seuilControle)) {
    anomalies.push(`Montant superieur a ${seuilControle} DT`);
  }

  return {
    lignes: lignes.map(({ _millimes, ...l }) => l),
    montantTotal: fromMillimes(total),
    partOrganisme: fromMillimes(organisme),
    partPatient: fromMillimes(patient),
    aControler: anomalies.length > 0,
    anomalie: anomalies.length > 0 ? anomalies.join(' ; ') : null,
  };
}

function validerActes(actes) {
  if (!Array.isArray(actes) || actes.length === 0) return 'actes : liste non vide requise';
  for (const a of actes) {
    if (!a || typeof a.codeActe !== 'string' || !a.codeActe) return 'acte : codeActe requis';
    if (!Number.isInteger(a.quantite) || a.quantite <= 0) return `acte ${a.codeActe} : quantite entiere > 0 requise`;
  }
  return null;
}

module.exports = { calculerFacture, validerActes, toMillimes, fromMillimes };
