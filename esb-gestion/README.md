# ESB Gestion (tache 7) - PC3, port 8082

> Les mentions « PC2 », « PC3 », « jour J » et les adresses `192.168.1.x` decrivent le **plan initial** (5 PC sur un meme Wi-Fi).
> Le deploiement reel (PC + 4 VM reliees par Tailscale, `100.106.0.x`) est decrit dans [`docs/reseau.md`](../docs/reseau.md) ; les adresses y sont ecrites dans `panel/config/pc-4vm.json`, jamais dans le code.

Application Mule 4 qui relie le domaine Gestion au workflow Camunda, au portail CNAM, a Sage et a Mailpit,
**uniquement par configuration** (HTTP, Transform Message / DataWeave, Until Successful, File / SFTP, Email).
Contrat : [`../interfaces.md`](../interfaces.md) sections 5, 6 et 9.

Base : `http://<PC3>:8082/esb-gestion`

## Acces distant pour les tests (avant le jour J)

Pendant le developpement, l'ESB Gestion est expose avec ngrok :

**https://flavia-overmellow-uncially.ngrok-free.dev/esb-gestion**

| Usage | Methode et URL |
|---|---|
| Verifier qu'il repond | `GET https://flavia-overmellow-uncially.ngrok-free.dev/esb-gestion/health` |
| Callback du portail CNAM (T5) | `POST https://flavia-overmellow-uncially.ngrok-free.dev/esb-gestion/cnam/reponses` |
| Autres routes | meme base + les chemins du tableau "Flux" ci-dessous |

- Disponible seulement quand le PC de la tache 7 est allume (ESB + ngrok lances).
- Environnement de test : BDD Gestion, Service Facturation et Camunda de test sur ce PC, pas le processus de la tache 8.
- Dans un navigateur, ngrok affiche d'abord une page d'avertissement : cliquer sur "Visit Site". Postman, Mule et Mockoon ne sont pas concernes.
- Le jour J, on n'utilise pas ngrok : `http://192.168.1.13:8082/esb-gestion` (meme Wi-Fi).

## Flux

| Flux | Route | Ce qu'il fait |
|---|---|---|
| 1. Facturation exposee au workflow | `POST /factures` | SortieValidee + `numeroAssure`, `organisme` -> Service Facturation -> facture |
| | `GET /factures/{factureId}` | lit la facture |
| | `POST /factures/{factureId}/encaissement` | `{ "montant": 240.000 }` |
| | `PUT /factures/{factureId}/controle` | `{ "decision": "VALIDEE" \| "REFUSEE" }` |
| 2. Bordereau CNAM | `POST /bordereaux` | `{ "factureId": "FAC-0001" }` -> Facturation cree le bordereau -> **JSON vers XML CNAM** -> portail avec **Until Successful** (5 essais, 10 s) |
| | `PUT /bordereaux/{bordereauId}/correction` | apres un rejet : Facturation passe le bordereau en version + 1 -> XML -> portail (meme Until Successful) |
| 3. Reponse CNAM | `POST /cnam/reponses` | `{ "bordereauId", "decision": "ACCEPTE" \| "REJETE", "motif" }` -> message `reponseCnam` a Camunda (correle sur `bordereauId`) ; si `REJETE` -> e-mail a `facturation@medilink.tn` (Mailpit) |
| 4. Adaptateur Sage | `POST /sage/factures` | `{ "factureId", "statut" (optionnel, defaut ACCEPTEE) }` -> lit la facture, `IPG-0001` -> `CLI-0001`, ajoute une ligne a `factures.csv` |
| Sante | `GET /health` | `{ "status": "UP" }` (test reseau, Kong) |

Les codes HTTP de Facturation (201, 400, 404, 409) sont renvoyes tels quels ; erreurs au format `{ "error": "..." }`.
Service injoignable : 503. Portail ou Camunda injoignable apres tous les essais : 502.

### Ajouts par rapport a interfaces.md (a valider par le groupe)
- `GET /factures/{id}`, `POST /factures/{id}/encaissement`, `PUT /factures/{id}/controle` : pour que Camunda
  (tache 8) passe aussi par l'ESB pour l'encaissement et le controle, pas seulement pour la creation.
- `PUT /bordereaux/{bordereauId}/correction` : le Service Facturation refuse un 2e `POST /bordereaux` pour la meme
  facture (409). Apres un rejet, Camunda appelle donc cette route pour envoyer la version 2.
- `statut` optionnel dans `POST /sage/factures`.

Les flux du processus 2 (`/commandes`, `/sage/factures-fournisseurs`) sont ajoutes par la tache 9 dans ce projet.
Le sous-flux `sage-ajouter-ligne` (dans `sage.xml`) est reutilisable : il ajoute une ligne a n'importe quel CSV Sage
sans ecraser le fichier ni dupliquer l'en-tete.

## Fichiers

| Fichier | Contenu |
|---|---|
| `src/main/mule/global.xml` | connexions (listener, Facturation, portail, Camunda, SMTP, File, SFTP) et gestion d'erreurs commune |
| `src/main/mule/facturation.xml` | flux 1 + sous-flux `appeler-facturation` + `/health` |
| `src/main/mule/bordereaux.xml` | flux 2 (Until Successful) |
| `src/main/mule/cnam-reponses.xml` | flux 3 (Camunda + e-mail) |
| `src/main/mule/sage.xml` | flux 4 + sous-flux `sage-ajouter-ligne` |
| `src/main/resources/dwl/*.dwl` | les 3 transformations DataWeave (bordereau XML, message Camunda, ligne Sage) |
| `src/main/resources/config-*.yaml` | toutes les IP, ports, chemins et delais |
| `postman/esb-gestion.postman_collection.json` | 17 requetes avec tests |
| `captures/` | resultats des tests + e-mail de rejet dans Mailpit |

## Configuration : aucune IP dans les flux

Trois profils, choisis avec la propriete `env` :

| Profil | Usage | Lancement |
|---|---|---|
| `demo` (defaut) | jour J, IP de `interfaces.md` | rien a ajouter |
| `local` | plan B, tout sur `localhost` | `-M-Denv=local` |
| `distant` | developpement avec les mocks de T5 (ngrok + SFTP via Tailscale) | `-M-Denv=distant -M-Dportail.user=... -M-Dportail.password=... -M-Dsage.sftp.password=... -M-Dsage.sftp.knownHostsFile=...` |

Toute propriete peut etre surchargee au lancement (`-M-Dportail.host=...`). Les mots de passe ne sont jamais commites.
Dans Anypoint Studio : *Run > Run Configurations > Arguments*, puis ajouter les `-M-D...`.

Sage : `sage.mode = file` ecrit dans `sage.file.dir` (dossier local ou partage reseau) ; `sage.mode = sftp`
ecrit sur le PC T5 dans `sage.sftp.dir`. Les dossiers manquants sont crees a la premiere ecriture.
En SFTP, la cle du serveur est verifiee : creer le fichier `known_hosts` avec `ssh-keyscan 100.97.114.27 > known_hosts`
(toutes les cles, pas seulement ED25519), comparer l'empreinte ED25519 avec celle de `mocks/README.md`,
puis passer son chemin dans `sage.sftp.knownHostsFile`. Sans ce fichier, Mule journalise au demarrage
`known_hosts collection is empty` : sans effet en mode `file`.

## Lancer

1. Anypoint Studio : *File > Import > Anypoint Studio project from File System*, choisir `esb-gestion/`.
2. Runtime Mule 4.6 ou plus recent, Java 17.
3. Prerequis : Service Facturation (port 8095) et BDD Gestion (`cd infra && docker compose --profile pc3 up -d`).
4. *Run As > Mule Application* (avec `-M-Denv=local` en plan B).
5. Verifier : `GET http://localhost:8082/esb-gestion/health`.

## Demo : garantie de livraison (Until Successful)

1. Eteindre le faux portail CNAM (Mockoon, PC5).
2. Envoyer `POST /esb-gestion/bordereaux`. La console Mule affiche `Envoi du bordereau ... au portail CNAM` a chaque essai.
3. Rallumer le portail avant le 5e essai (moins de 40 s) : le bordereau passe, reponse `201`.
4. Si le portail reste eteint, l'ESB abandonne apres 5 essais et renvoie `502` (Camunda cree alors un incident).

## Tests

Teste sur Mule 4.9 CE avec le Service Facturation de la tache 4, la BDD Gestion de la tache 1, le portail CNAM
Mockoon de la tache 5 (callback vers l'ESB), Camunda 7.22 et Mailpit. Detail : `captures/tests-integration.txt`.

| Scenario | Resultat |
|---|---|
| Nominal IPG-0001 | facture 1200 DT, encaissement, bordereau v1 accepte, `reponseCnam` correle, ligne Sage `CLI-0001` |
| Facture a controler IPG-0003 | 4500 DT, `aControler = true`, controle VALIDEE |
| Rejet CNAM IPG-0004 | v1 rejetee par le portail, e-mail Mailpit, tache "Corriger le rejet", correction v2 acceptee |
| Portail eteint puis rallume | bordereau livre au 2e essai |
| Portail eteint | 5 essais puis 502 |
| Reponse CNAM avant que Camunda attende | correlee grace aux essais (5 x 3 s) |
| Erreurs | 400, 404, 409, 503 |
| Sage | fichier absent, fichier de T5 sans fin de ligne, mode SFTP avec verification de la cle |
| Collection Postman (Newman) | 17 requetes, 24 assertions, 0 echec |

Service teste : **oui**.

Le Runtime CE n'a pas `ee:transform` : pour les tests, chaque *Transform Message* a ete remplace
automatiquement par un `set-payload` qui execute le meme fichier `.dwl`. Dans Studio, le projet tourne tel quel.
