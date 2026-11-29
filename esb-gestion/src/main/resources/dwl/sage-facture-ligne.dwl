%dw 2.0
// Facture (Service Facturation) -> ligne du CSV Sage factures.csv (interfaces.md section 9)
// codeClient;ipg;numeroFacture;date;montantTotal;partPatient;partOrganisme;statut
output text/plain
fun montant(n) = (n default 0) as Number as String {format: "0.000", locale: "en"}
// dateFacture peut arriver en "2026-12-12" ou en horodatage UTC ("2026-12-11T23:00:00.000Z") : on la ramene au fuseau de la clinique
fun jour(d) =
    if (d == null) now() as Date as String {format: "yyyy-MM-dd"}
    else if (sizeOf(d as String) <= 10) d as String
    else ((d as DateTime) >> p('sage.timezone')) as Date as String {format: "yyyy-MM-dd"}
---
[
    payload.ipg replace /^IPG-/ with "CLI-",
    payload.ipg,
    payload.factureId,
    jour(payload.dateFacture),
    montant(payload.montantTotal),
    montant(payload.partPatient),
    montant(payload.partOrganisme),
    vars.statutSage
] joinBy ";"
