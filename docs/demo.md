# Script de la demo multi-PC (tache 10)

Qui fait quoi, sur quel PC, dans quel ordre. Source des adresses, comptes et donnees : [`interfaces.md`](../interfaces.md).
> **Deploiement reel.** Ce script a ete ecrit pour 5 PC (IP `192.168.1.x`). Dans le deploiement final, les memes roles sont tenus ainsi : Workflow (PC1) = **VM4** `100.106.0.5` ; Soins/Gestion (PC2, PC3) = services sur la **VM1** `.2` + ESB sur le **PC** `.1` ; Gateway, RabbitMQ, Mailpit (PC4) = Kong sur la **VM1**, RabbitMQ/Mailpit sur la **VM2** `.3` ; Partenaires (PC5) = **VM3** `.4`. Le panneau (`panel/`) remplace les etapes manuelles : « Tout demarrer », puis les deux processus. Voir [`reseau.md`](reseau.md).

Toutes les requetes des postes passent par la gateway : `http://192.168.1.14:8000/api/...` + en-tete `apikey`
(voir [`gateway/README.md`](../gateway/README.md)).

| PC | IP | Personne (role pendant la demo) | Ecran montre |
|---|---|---|---|
| PC1 | 192.168.1.11 | Workflow (taches 8-9) : joue `accueil1`, `factu1`, `pharma1`, `daf1` | Tasklist, Cockpit |
| PC2 | 192.168.1.12 | Soins (taches 2, 3, 6) : joue le medecin | logs ESB Soins, Postman (`cle-soins`) |
| PC3 | 192.168.1.13 | Gestion (taches 4, 7) | logs ESB Gestion, dossier Sage |
| PC4 | 192.168.1.14 | Gateway et outils (tache 10) : presentateur | Postman gateway, RabbitMQ, Mailpit |
| PC5 | 192.168.1.15 | Partenaires (tache 5) : joue la CNAM | SoapUI, Mockoon, Postman (decision CNAM) |

Duree visee : 15 min (P1 nominal 4 min, 3 variantes 2 min chacune, P2 3 min, securite 2 min).

---

## 0. Veille de la demo : integration (checklist)

A cocher pendant la repetition, dans cet ordre. Une ligne KO bloque les suivantes.

| # | Qui / PC | Action | Attendu | OK |
|---|---|---|---|---|
| 1 | tous | IP fixe, `infra/scripts/pare-feu.ps1 -Pc PCx` (admin) | voir `docs/reseau.md` | [ ] |
| 2 | tous | `infra/scripts/test-reseau.ps1` | ping OK vers les 5 PC | [ ] |
| 3 | PC4 | `infra/` : `docker compose --profile pc4 up -d` | RabbitMQ `:15672`, Mailpit `:8025` | [ ] |
| 4 | PC4 | `gateway/` : `copy .env.example .env`, `docker compose up -d` | `docker compose ps` : `healthy` | [ ] |
| 5 | PC2, PC3 | `infra/` : `docker compose --profile pc2` (ou `pc3`) `up -d` | bases remplies | [ ] |
| 6 | PC5 | SoapUI MockService CNAM (8101), Mockoon assureur/portail/fournisseur (8102-8104) | `mocks/README.md` | [ ] |
| 7 | PC2 | services 8091-8094 (`services/patient-couverture`, `services/sejour-pharmacie`) | `/health` OK | [ ] |
| 8 | PC3 | services 8095-8096 (`services/facturation`, `services/commandes`) | `/health` OK | [ ] |
| 9 | PC2 | ESB Soins (8081), `config.properties` avec les IP du jour J | logs sans erreur | [ ] |
| 10 | PC3 | ESB Gestion (8082), profil `config-demo.yaml` | `GET /esb-gestion/health` | [ ] |
| 11 | PC1 | Camunda Run (8080), `bpmn/deploy.ps1`, `setup-users.ps1` (+ `deploy-processus2.ps1`, `setup-users-processus2.ps1`) | 2 definitions dans Cockpit | [ ] |
| 12 | PC1 | `bpmn/config.psd1` et `config-processus2.psd1` avec les IP du jour J (puis redeployer) | URL de `interfaces.md` | [ ] |
| 13 | n'importe quel PC | `gateway/tests/test-gateway.ps1 -Gateway http://192.168.1.14:8000` | **0 KO et 0 AVERT** (un AVERT = brique eteinte) | [ ] |
| 14 | PC4 | collection Postman gateway, dossiers 2 et 3, `gateway` = `http://192.168.1.14:8000` | aucun echec | [ ] |
| 15 | tous | derouler les 5 scenarios ci-dessous une fois sans public | Cockpit : 5 instances terminees | [ ] |
| 16 | PC4 | enregistrer la video de secours (section 4) | fichier MP4 sur 2 cles USB | [ ] |

**Remise a zero avant la demo** (les identifiants SEJ/FAC/BRD repartent de 0001 et correspondent aux CSV) :
PC2 et PC3 `docker compose --profile pc2 down -v` puis `up -d` (resp. `pc3`) ; PC1 supprimer les instances de test
dans Cockpit ; PC5 vider `dossiersoins/traite` ; PC3 vider le CSV Sage ; PC4 vider Mailpit (bouton *Delete all*).

---

## 1. Ouverture : la gateway (PC4, 2 min)

PC4, Postman, collection *MediLink - Tache 10*, dossier **1. Securite** :

1. *Sans cle -> 401* : « aucun poste n'accede au SI sans etre identifie ».
2. *Cle inconnue -> 401*.
3. *Pharmacie lit une facture -> 403* : « la cle porte le role ; la pharmacie n'a pas acces a la facturation »
   (simule le Service Habilitation).
4. *Accueil lit un patient -> 200* : le patient `IPG-0001` revient.
5. Runner sur *Limite de debit*, 10 iterations sans delai : les 5 premieres passent, puis 429.
6. (option) Kong Manager `http://localhost:8002` : les 10 routes et les 5 consommateurs.

---

## 2. Processus 1 - admission, sejour, facturation

Ordre impose : 1 nominal, 2 droits invalides, 3 facture a controler, 4 rejet CNAM
(les sejours prennent alors les numeros `SEJ-0001` a `SEJ-0004`, ceux des CSV).

### Scenario 1 - nominal : `IPG-0001` Ali Ben Salah, CNAM (4 min)

| # | PC | Qui | Action | On montre |
|---|---|---|---|---|
| 1 | PC1 | `accueil1` | Tasklist > *Start process* > `processus1-admission-facturation`, IPG `IPG-0001` | formulaire d'accueil |
| 2 | PC2 | - | auto : Couverture -> ESB Soins -> Choice CNAM -> SOAP PC5 | log ESB Soins « CNAM », SoapUI recoit la requete |
| 3 | PC1 | `accueil1` | tache *Ouvrir le sejour* : `CHIRURGIE`, lit `L-12` | `SEJ-0001` cree |
| 4 | PC5 | - | auto : le processus appelle `POST /dossiersoins/export` (generateur, port 8105). Ne pas deposer de CSV a la main | ESB Soins : actes recus, fichier deplace dans `traite` |
| 5 | PC2 | medecin | Postman via gateway (`cle-soins`) : `PUT /api/sejours/SEJ-0001/sortie` | ESB Soins -> Camunda `sortieValidee` |
| 6 | PC1 | - | auto : facture via ESB Gestion = **1200 DT**, pas de controle, bordereau | Cockpit : jeton sur *Attendre reponse CNAM* |
| 7 | PC5 | CNAM | Mockoon portail : bordereau XML recu (202) | XML au format CNAM |
| 8 | PC5 | CNAM | Postman : `POST http://192.168.1.13:8082/esb-gestion/cnam/reponses` `{"bordereauId":"BRD-0001","decision":"ACCEPTE","motif":null}` | message `reponseCnam` |
| 9 | PC1 | `accueil1` | tache *Encaisser la part patient* : 240 DT, especes | instance terminee (*Paiement termine*) |
| 10 | PC3 | - | auto : le processus ecrit la facture dans Sage apres l'encaissement | ligne `CLI-0001` dans le CSV Sage |

### Scenario 2 - droits invalides : `IPG-0002` Sarra Trabelsi, CN-100002 (2 min)

1. PC1 `accueil1` demarre avec `IPG-0002` -> le faux CNAM repond « invalides » -> tache **Regulariser les droits**.
2. `accueil1` regularise (nouveau numero ou prise en charge acceptee) -> le processus ouvre le sejour (`SEJ-0002`).
3. Suite identique au scenario 1 (le CSV d'actes est genere automatiquement).
   Sortie `SEJ-0002`, decision CNAM `ACCEPTE` pour `BRD-0002`, encaissement.

### Scenario 3 - facture a controler : `IPG-0003` Mohamed Gharbi, assureur STAR (2 min)

1. PC1 demarre avec `IPG-0003` -> Choice de l'ESB Soins : **REST** vers le faux assureur (Mockoon PC5) -> droits OK.
2. Sejour `SEJ-0003`, actes generes automatiquement (CHIR-B + 5 nuits), sortie.
3. Facture **4500 DT > 3000** -> tache **Controler la facture** pour `factu1` (se connecter sur PC1) -> valider.
4. Bordereau, decision `ACCEPTE` pour `BRD-0003`, encaissement.

### Scenario 4 - rejet CNAM : `IPG-0004` Amira Jlassi (2 min)

1. PC1 demarre avec `IPG-0004`, sejour `SEJ-0004`, actes generes automatiquement, sortie.
2. PC5 CNAM envoie `{"bordereauId":"BRD-0004","decision":"REJETE","motif":"Code acte invalide"}`.
3. PC4 Mailpit `http://192.168.1.14:8025` : **e-mail d'alerte** a `facturation@medilink.tn`.
4. PC1 `factu1` : tache **Corriger le rejet CNAM** -> l'ESB Gestion renvoie le bordereau **version 2**
   (Until Successful : si le portail PC5 est eteint a ce moment, l'ESB reessaie ; a montrer en option).
5. PC5 CNAM envoie `ACCEPTE` pour `BRD-0004` -> encaissement -> fin.

---

## 3. Processus 2 - reapprovisionnement PARA500 (3 min)

| # | PC | Qui | Action | On montre |
|---|---|---|---|---|
| 1 | PC4 | presentateur | Postman via gateway `cle-pharmacie` : `GET /api/stocks/PARA500` | stock 105, seuil 100 |
| 2 | PC5 | - | deposer `mocks/dossiersoins/scenario/04-stock-sous-seuil.csv` (10 PARA500) | ESB Soins -> Stock : 95 |
| 3 | PC4 | - | RabbitMQ `http://192.168.1.14:15672`, file `stock.sous-seuil` | message `StockSousSeuil` publie puis consomme |
| 4 | PC1 | - | auto : ESB Soins demarre `processus2-reapprovisionnement` | Cockpit : nouvelle instance |
| 5 | PC1 | `pharma1` | tache *Valider la commande* : SIPHAT, 500 x 2 DT = 1000 DT (< 2000, pas de DAF) | |
| 6 | PC5 | fournisseur | Mockoon fournisseur : commande recue, accuse `RECUE` | |
| 7 | PC1 | `pharma1` | tache *Receptionner et controler la livraison* : 500 recus | stock remonte |
| 8 | PC3 | - | auto : ESB Gestion ecrit la facture fournisseur | ligne dans `factures-fournisseurs.csv` |
| 9 | PC1 | `factu1` | tache *Payer le fournisseur* | instance terminee, commande `PAYEE` |

Variante si le temps le permet : montant > 2000 DT -> tache *Valider la depense (DAF)* pour `daf1`.

Conclusion (PC4) : Cockpit avec les 5 instances terminees, puis retour aux gains (rejets, delais, ruptures).

---

## 4. Video de secours

A enregistrer pendant la derniere repetition reussie, sur le PC4 (ecran du presentateur) :

- Outil : **OBS Studio** (scene = ecran entier, 1080p, 30 i/s, MP4) ou, a defaut, la Xbox Game Bar de Windows
  (`Win + Alt + R`, une fenetre a la fois). Activer le micro et commenter comme le jour J.
- Contenu : sections 1, 2 (scenarios 1 et 4 au minimum) et 3, dans l'ordre du script. Pour les ecrans des
  autres PC, les afficher sur le PC4 (Tasklist/Cockpit et Mailpit/RabbitMQ s'ouvrent dans un navigateur via
  leurs URL) ou les enregistrer sur chaque PC et monter a la suite.
- Duree <= 12 min. Copier le MP4 sur deux cles USB et dans le drive du groupe (pas dans le repo : trop lourd).
- Le jour J : si un PC ou le reseau tombe et que le plan B (`docker compose --profile all`) ne suffit pas,
  lancer la video et commenter en direct.

## 5. Plan B pendant la demo

| Panne | Reaction |
|---|---|
| Une brique ne repond pas (502 via la gateway) | relancer la brique ; montrer la suite avec la video |
| Portail CNAM eteint | l'ESB Gestion reessaie (5 essais, 10 s) : le rallumer, l'envoi passe - c'est une demonstration en soi |
| Reseau Wi-Fi inutilisable | tout sur un PC : `infra` profil `all`, `gateway/.env.local.example`, configs `localhost` |
| Rien ne marche | video de secours |
