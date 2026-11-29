# Service Commandes & Fournisseurs (port 8096)

Tache 4. Node.js + Express, BDD `gestion` (PostgreSQL). Contrat : [`../../interfaces.md`](../../interfaces.md) section 3.

## Lancer
```bash
cp .env.example .env     # DB_HOST, DB_PORT, PORT... : seul fichier a changer le jour J
npm install
npm test
npm start
```
Prerequis : la base `gestion` (`cd ../../infra && docker compose --profile pc3 up -d`).

## Endpoints
| Methode | Chemin | Corps | Reponse |
|---|---|---|---|
| POST | `/commandes/proposition` | `{ codeArticle, stockActuel, seuil }` | commande `PROPOSEE` (201) |
| GET | `/commandes/{id}` | - | commande (ajout utile aux ESB / Camunda) |
| PUT | `/commandes/{id}/statut` | `{ "statut": "VALIDEE" }` | commande ; 400 statut inconnu, 409 recul |
| POST | `/commandes/{id}/reception` | vide | commande `LIVREE` (depuis VALIDEE ou ENVOYEE) |
| GET | `/health` | - | `{ status: "UP" }` |

Fournisseur, quantite et prix viennent de la table `fournisseur_article` (PARA500 : SIPHAT, 500 x 2.000 = 1000.000).
Statuts dans l'ordre : `PROPOSEE`, `VALIDEE`, `ENVOYEE`, `LIVREE`, `FACTUREE`, `PAYEE` (on peut avancer, pas reculer).

## Points hors interfaces.md
`/reception` ne prend pas de corps (la quantite recue = la quantite commandee). Le prix et la quantite d'AMOX1G
(5.000 DT, 200) sont des valeurs a confirmer, deja signalees dans `03-gestion.sql`.

## Test
Collection Postman : `postman/commandes.postman_collection.json` (variable `baseUrl`).
Service teste : **oui** (proposition, statuts jusqu'a PAYEE, refus d'un statut invalide, d'un recul, d'un article inconnu).
