%dw 2.0
// Bordereau JSON (Service Facturation) -> XML au format CNAM (interfaces.md section 9)
output application/xml encoding="UTF-8"
fun montant(n) = (n default 0) as Number as String {format: "0.000", locale: "en"}
---
{
    bordereau @(xmlns: "urn:cnam:tiers-payant"): {
        numero: payload.bordereauId,
        version: payload.version,
        clinique: p('cnam.clinique'),
        dateEnvoi: now() as Date as String {format: "yyyy-MM-dd"},
        dossier: {
            numeroAssure: payload.numeroAssure,
            ipg: payload.ipg,
            montantOrganisme: montant(payload.montantOrganisme),
            actes: {(
                (payload.actes default []) map (a) -> {
                    acte @(code: a.codeActe, quantite: a.quantite, montant: montant(a.montant)): null
                }
            )}
        }
    }
}
