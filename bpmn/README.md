# BPMN - Tache 8

Workflow Camunda 7 executable du processus 1, avec formulaires, connecteurs HTTP,
decisions, evenements de message et comptes de demonstration.

## Contenu

- `processus1-admission-facturation.bpmn` : processus executable
- `*.form` : formulaire d'accueil et formulaires des cinq taches humaines
- `config.psd1` : URL du moteur et des services (seul fichier a modifier pour le reseau)
- `setup-http-connector.ps1` : installation des bibliotheques du connecteur HTTP
- `deploy.ps1` : deploiement BPMN + formulaires
- `setup-users.ps1` : creation des groupes, comptes et appartenances

## Demarrer Camunda 7

Le service Camunda n'est pas lance par `infra/docker-compose.yml`. Utiliser Camunda Run
sur le PC1, avec Java 17 et les Webapps Tasklist, Cockpit et Admin :

1. Telecharger le ZIP Camunda Run 7 depuis
   <https://downloads.camunda.cloud/release/camunda-bpm/run/7.24/>.
2. Extraire le ZIP, verifier `java -version` (Java 17), puis installer le connecteur HTTP
   dans le `configuration/userlib` de Camunda Run :

   ```powershell
   .\setup-http-connector.ps1 -CamundaRunPath 'C:\chemin\vers\camunda-bpm-run-7.24.0'
   ```

3. Lancer ou redemarrer Camunda Run apres l'installation des bibliotheques.
4. Verifier `http://localhost:28080/engine-rest/engine` dans cette configuration locale.
   Si le port est libre sur le PC de demo, utiliser le port `8080` de `interfaces.md` a la
   place en modifiant `CamundaRestUrl` dans `config.psd1`.

Le profil `all` de l'infrastructure reste reserve a PostgreSQL, RabbitMQ et Mailpit.

## Deployer et preparer les utilisateurs

Depuis PowerShell, dans `bpmn/` :

```powershell
.\deploy.ps1
.\setup-users.ps1
.\tests\run-scenarios.ps1
```

Le script de comptes cree les groupes `accueil`, `soins` et `facturation`, avec les
utilisateurs `accueil1`, `medecin1` et `factu1`. En POC, chaque mot de passe est identique
au nom de connexion, conformement a `interfaces.md`.

Ouvrir ensuite Tasklist sur `http://localhost:28080/camunda/app/tasklist/`, se connecter
avec `accueil1`, puis demarrer `processus1-admission-facturation`. Le formulaire de demarrage
demande seulement l'IPG du patient et les URL de service.
Les informations de couverture (numero assure, type, assureur) ne sont pas ressaisies : le Service
Couverture les obtient du Service Patient lors de la verification et renvoie `organisme` et
`numeroAssure`, que le processus transmet ensuite a la facturation. Apres une regularisation,
c'est le numero renvoye par la regularisation (eventuellement nouveau) qui est utilise.
Recopier les URL depuis `config.psd1`. Pour la demo
multi-PC, modifier uniquement ce fichier avant de deployer.

## Parcours a verifier

La verification des droits appelle `POST /couvertures/verification` avec le seul IPG.
Le Service Couverture lit les donnees du patient, appelle l'ESB Soins et enregistre le
resultat. Si les droits sont invalides, l'accueil peut regulariser la prise en charge;
apres confirmation du Service Couverture, le processus ouvre directement le sejour sans
relancer une verification ESB. Apres la creation du sejour, la tache automatique "Exporter les actes"
appelle `POST {dossiersoinsUrl}/dossiersoins/export` : l'API DossierSoins (tache 5) depose le CSV d'actes
dans le dossier surveille par l'ESB Soins. Le service attend ensuite le message `sortieValidee` correle
sur `ipg`. Une facture de plus de 3000 DT passe par le controle de facturation. La decision
CNAM arrive par `reponseCnam`, correlee sur `bordereauId`. Un rejet ouvre la tache de
correction; le connecteur ESB corrige et renvoie le bordereau avant l'attente de la decision
suivante.

| Scenario | Donnees de depart | Chemin attendu |
|---|---|---|
| Nominal | `IPG-0001`, CNAM | droits OK, 1200 DT, CNAM accepte, encaissement |
| Droits invalides | `IPG-0002` | regularisation enregistree par Couverture, puis ouverture |
| Facture a controler | `IPG-0003`, STAR | facture 4500 DT, controle valide, CNAM |
| Rejet CNAM | `IPG-0004`, CNAM | rejet version 1, correction, acceptation version 2 |

## Resultats verifies

Les quatre parcours ont ete executes jusqu'a `EndPaiement` avec Camunda Run 7.24.0,
Java 17.0.9 et les mocks HTTP du repertoire `tests/`. Le script verifie egalement la
branche attendue et le montant calcule.

| Scenario | Montant | Verification |
|---|---:|---|
| Nominal | 1200 DT | CNAM accepte, encaissement termine |
| Droits invalides | 1200 DT | droits invalides enregistres, regularisation confirmee, sejour ouvert sans nouvel appel de verification |
| Facture a controler | 4500 DT | controle valide puis encaissement |
| Rejet CNAM | 170 DT | correction du bordereau puis acceptation |

Ces resultats utilisent les mocks, pas les ESB Mule des taches 6 et 7. Leurs branches
existent mais doivent etre integrees/configurees avant de valider la connexion aux ESB
reels. Remplacer les URL dans `config.psd1` pour la demo multi-PC.

## Messages REST

La sortie du sejour (correlation sur `ipg`) :

```json
{
  "messageName": "sortieValidee",
  "correlationKeys": {
    "ipg": { "value": "IPG-0001", "type": "String" }
  },
  "processVariables": {
    "dateSortie": { "value": "2026-12-12", "type": "String" },
    "actes": {
      "value": "[{\"codeActe\":\"CHIR-A\",\"quantite\":1,\"prixUnitaire\":800},{\"codeActe\":\"NUIT\",\"quantite\":2,\"prixUnitaire\":200}]",
      "type": "Json",
      "valueInfo": { "serializationDataFormat": "application/json" }
    }
  }
}
```

Reponse CNAM (correlation sur `bordereauId`) :

```json
{
  "messageName": "reponseCnam",
  "correlationKeys": {
    "bordereauId": { "value": "BRD-0001", "type": "String" }
  },
  "processVariables": {
    "decisionCnam": { "value": "ACCEPTE", "type": "String" },
    "motifRejet": { "value": null, "type": "String" }
  }
}
```

Le mock ecoute par defaut sur le port 8090. Pour en choisir un autre, definir
`MOCK_PORT` avant son lancement et mettre a jour `MockServiceBaseUrl` dans `config.psd1` :

```powershell
$env:MOCK_PORT = '8095'
python .\tests\mock_esbs.py
```

## Livraison

La capture `captures/processus1-cockpit.png` montre la definition deployee et l'absence
d'instances en cours dans Cockpit.
L'edition Community de Camunda 7 ne fournit pas la vue d'historique des instances dans
Cockpit; les quatre parcours sont donc verifies par `tests/run-scenarios.ps1` et le tableau
ci-dessus, plutot que par des captures d'instances historiques.

Versions utilisees pour les tests locaux : Camunda Run 7.24.0 et Java 17.0.9. Mule n'a pas
ete lance; les appels HTTP passent par les mocks.
