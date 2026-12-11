# gateway/ - API Gateway Kong (tache 10)

Point d'entree unique de MediLink pour les **postes de travail** : ils appellent `http://<Kong>:8000/api/...` avec l'en-tete
`apikey` (une cle par role). Dans le deploiement reel Kong tourne sur la **VM1** : `http://100.106.0.2:8000` (le panneau du PC joue les postes avec la cle du role de chaque action) ; les echanges entre briques (Camunda, ESB, services) restent directs, comme le prevoit `interfaces.md`. Kong tourne en **mode sans base** (DB-less) : toute la configuration est declarative, rien n'est code.

| Exigence (repartition des taches) | Ou c'est fait |
|---|---|
| Routes vers Camunda, les services et les ESB | `kong.template.yml`, section `services` (10 routes) |
| Une cle d'API par role (simule le Service Habilitation) | `consumers` + plugin `key-auth` (global) + plugin `acl` (par route) |
| Limite de debit | plugin `rate-limiting` (global, par role) : 5 req/s, 300 req/min |
| Demonstration du refus sans cle | 401 sans cle ou cle inconnue, 403 si le role n'a pas acces |
| Aucune IP ni port en dur | `kong.template.yml` ne contient que des `${VAR}` ; les valeurs sont dans `.env` |

## Contenu

| Fichier | Role |
|---|---|
| `kong.template.yml` | configuration Kong (services, routes, consommateurs, plugins), avec des `${VAR}` |
| `.env.example` | valeurs du plan initial (IP de `interfaces.md`) - a copier en `.env` ; dans le deploiement reel le panneau ecrit `.env` avec les adresses Tailscale de `pc-4vm.json` |
| `.env.local.example` | valeurs du plan B (tout sur un PC, `host.docker.internal`) |
| `render.sh` | au demarrage du conteneur : remplace les `${VAR}` par les valeurs de `.env`, puis lance Kong |
| `docker-compose.yml` | conteneur `kong:3.9` (proxy 8000, admin 8001, Kong Manager 8002 local) |
| `tests/test-gateway.ps1` | verification automatique : 401, 403 par role, passage, 429 |
| `tests/faux-upstreams.js` | faux services (echo) pour tester la gateway sans les autres briques |
| `postman/medilink-tache10-gateway.postman_collection.json` | collection Postman (securite, processus 1, processus 2, admin) |
| `captures/` | sorties des tests (script et Newman) |

## Demarrer (VM1, PC4 du plan initial, ou plan B)

Deploiement reel : `bash deploy/vm1/linux/start-gateway.sh` sur la VM1 (ou le panneau : composant Gateway). A la main, Docker doit etre lance (Docker Desktop sous Windows). Dans `gateway/` :

```powershell
copy .env.example .env          # demo multi-PC  (plan B : copy .env.local.example .env)
docker compose up -d
docker compose logs kong        # doit afficher "[medilink-kong] configuration generee"
```

Si une IP ou un port change : modifier **uniquement** `.env`, puis `docker compose up -d --force-recreate`.
Pour verifier la configuration sans demarrer Kong : `docker compose run --rm kong kong config parse /tmp/kong.yml`.

Ports ouverts par `infra/scripts/pare-feu.ps1 -Pc PC4` : 8000 (proxy) et 8001 (admin, lecture seule en DB-less).
Kong Manager (`http://localhost:8002`) n'est accessible que depuis le PC4 : utile pour les captures.

## Routes

`strip_path` est actif : `/api/patients/IPG-0001` arrive sur le Service Patient en `/patients/IPG-0001`.

| Route Kong | Brique (variable de `.env`) | Chemin cote brique | Roles autorises |
|---|---|---|---|
| `/api/patients` | Service Patient (`PATIENT_URL`) | `/patients/...` | accueil, soins, admin |
| `/api/couvertures` | Couverture / Droits (`COUVERTURE_URL`) | `/couvertures/...` | accueil, admin |
| `/api/sejours` | Sejour & Actes (`SEJOUR_URL`) | `/sejours/...` | accueil, soins, admin |
| `/api/lits` | Sejour & Actes (`SEJOUR_URL`) | `/lits/...` | accueil, soins, admin |
| `/api/stocks` | Stock Pharmacie (`STOCK_URL`) | `/stocks/...` | soins, pharmacie, admin |
| `/api/factures` | Facturation (`FACTURATION_URL`) | `/factures/...` | facturation, admin |
| `/api/commandes` | Commandes & Fournisseurs (`COMMANDES_URL`) | `/commandes/...` | pharmacie, facturation, admin |
| `/api/workflow` | Camunda (`CAMUNDA_URL`) | `/engine-rest/...` | tous les roles |
| `/api/esb-soins` | ESB Soins (`ESB_SOINS_URL`) | `/esb-soins/...` | soins, admin |
| `/api/esb-gestion` | ESB Gestion (`ESB_GESTION_URL`) | `/esb-gestion/...` | facturation, pharmacie, admin |

Les routes `/api/couvertures`, `/api/stocks` et `/api/commandes` completent la liste de `interfaces.md` section 8
(mise a jour dans ce meme commit).

## Cles et roles

| Role (consommateur Kong) | Cle | Groupe ACL |
|---|---|---|
| Agent d'accueil | `cle-accueil` | `accueil` |
| Soins (medecin, infirmier) | `cle-soins` | `soins` |
| Facturation | `cle-facturation` | `facturation` |
| Pharmacie | `cle-pharmacie` | `pharmacie` |
| Administrateur / demo | `cle-admin` | `admin` |

La cle est envoyee dans l'en-tete `apikey` (ou `?apikey=` pour un test dans le navigateur). Kong la **retire**
avant de transmettre la requete (`hide_credentials`) et ajoute `X-Consumer-Username` (le role) et
`X-Correlation-ID` (pour suivre la requete dans les logs des ESB).

Reponses de la gateway :

| Cas | Code | Corps |
|---|---|---|
| Pas de cle | 401 | `{"message":"No API key found in request"}` |
| Cle inconnue | 401 | `{"message":"Unauthorized"}` |
| Role non autorise sur la route | 403 | `{"message":"You cannot consume this service"}` |
| Plus de 5 requetes/s (ou 300/min) pour un role | 429 | `{"message":"API rate limit exceeded"}` |
| Brique eteinte ou injoignable | 502 / 504 | erreur Kong (ce n'est pas un probleme de gateway) |

## Tester

```powershell
# Gateway seule, sans les autres briques (plan B) :
node .\tests\faux-upstreams.js          # dans un autre terminal
.\tests\test-gateway.ps1 -Faux          # verifie aussi le chemin transmis et le masquage de la cle

# Avec les vraies briques, depuis n'importe quel PC le jour J :
.\tests\test-gateway.ps1 -Gateway http://192.168.1.14:8000
```

Un `AVERT ... 502` signifie que Kong a bien laisse passer mais que la brique n'est pas lancee.

Postman : importer la collection, regler la variable `gateway` (`http://192.168.1.14:8000` le jour J).
Pour la limite de debit : Runner sur la requete *Limite de debit*, 10 iterations, delai 0 ms.

## Resultats verifies

Kong 3.9 (DB-less) sous Docker Desktop, plan B, avec `tests/faux-upstreams.js` :

- `tests/test-gateway.ps1 -Faux` : **53 OK, 0 KO** - 401 sans cle et cle inconnue, matrice complete des
  5 roles x 10 routes (403 la ou il faut, chemin amont correct, cle jamais transmise), 5 x 429 sur une rafale
  de 10 requetes. Sortie : `captures/test-gateway-faux.txt`.
- Collection Postman via Newman : **21 requetes, 21 assertions, 0 echec**. Sortie : `captures/postman-newman-faux.txt`.
- Briques eteintes : les routes autorisees renvoient 502 (signale en avertissement), les refus 401/403/429
  restent corrects.

Le deroulement des scenarios sur les vrais PC est decrit dans [`../docs/demo.md`](../docs/demo.md).
