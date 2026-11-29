# Service Facturation (port 8095)

Tache 4. Node.js + Express, BDD `gestion` (PostgreSQL). Contrat : [`../../interfaces.md`](../../interfaces.md) section 3.

## Lancer
```bash
cp .env.example .env     # DB_HOST, DB_PORT, PORT... : seul fichier a changer le jour J
npm install
npm test                 # regles metier (node:test, sans base)
npm start
```
Prerequis : la base `gestion` (`cd ../../infra && docker compose --profile pc3 up -d`).

## Endpoints
| Methode | Chemin | Corps | Reponse |
|---|---|---|---|
| POST | `/factures` | SortieValidee + `numeroAssure`, `organisme` | facture (201) |
| GET | `/factures/{id}` | - | facture + actes, statut (ajout : l'ESB Gestion lit la facture pour Sage) |
| POST | `/factures/{id}/encaissement` | `{ "montant": 240.000 }` | `{ factureId, montantEncaisse, resteAPayer, statut }` |
| PUT | `/factures/{id}/controle` | `{ "decision": "VALIDEE" \| "REFUSEE" }` | facture + statut |
| POST | `/bordereaux` | `{ "factureId": "FAC-0001" }` | bordereau, version 1 (201) ; 409 si deja cree |
| PUT | `/bordereaux/{id}/correction` | `{ "actes": [...] }` (optionnel : recalcule la facture) | bordereau, version + 1 |
| GET | `/health` | - | `{ status: "UP" }` |

Regles : prix lus dans la table `tarif` (le `prixUnitaire` envoye est ignore pour un code connu) ;
part organisme 80 %, part patient = total - part organisme ; `aControler = true` si total > 3000 DT
ou code d'acte inconnu (`anomalie` = message). Erreurs : `{ "error": "..." }` en 400 / 404 / 409.

## Points hors interfaces.md (a valider avec le groupe)
Corps de `/encaissement`, `/controle` et `/correction`, et `GET /factures/{id}`, ne sont pas definis dans
`interfaces.md` : valeurs ci-dessus a confirmer avec les taches 7 (ESB Gestion) et 8 (Camunda).

## Test
Collection Postman : `postman/facturation.postman_collection.json` (variable `baseUrl`).
Service teste : **oui** (4 scenarios : nominal 1200 DT, 4500 DT a controler, code inconnu, bordereau + correction v2).
