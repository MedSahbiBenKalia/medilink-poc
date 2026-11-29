// Regles metier pures des commandes.
const STATUTS = ['PROPOSEE', 'VALIDEE', 'ENVOYEE', 'LIVREE', 'FACTUREE', 'PAYEE'];

// Montant en DT, 3 decimales, calcule en millimes pour eviter les erreurs de flottants.
function calculerMontant(quantite, prixUnitaire) {
  return Math.round(Math.round(prixUnitaire * 1000) * quantite) / 1000;
}

// Le statut ne fait qu'avancer, d'une etape ou plus (ex. VALIDEE -> ENVOYEE). Meme statut = idempotent.
function transitionValide(actuel, cible) {
  return STATUTS.indexOf(cible) >= STATUTS.indexOf(actuel);
}

module.exports = { STATUTS, calculerMontant, transitionValide };
