# Processus 2 - Reapprovisionnement en pharmacie (tache 9)

Workflow Camunda 7 executable : du message `stockSousSeuil` jusqu'au paiement du fournisseur.
Memes conventions que le processus 1 : formulaires Camunda Forms (`*.form`), connecteurs HTTP (aucune classe Java, aucun script),
URL des services passees au demarrage (variables `commandesUrl`, `stockUrl`, `esbGestionUrl`).

## Contenu

| Fichier | Role |
|---|---|
| `processus2-reapprovisionnement.bpmn` | processus executable (cle `processus2-reapprovisionnement`) |
| `reappro-*.form` | formulaire de demarrage et formulaires des 5 taches humaines |
| `config-processus2.psd1` | URL des services du processus 2 (seul fichier a modifier pour le reseau) |
| `deploy-processus2.ps1` | deploiement BPMN + formulaires (utilise `CamundaRestUrl` de `config.psd1`) |
| `setup-users-processus2.ps1` | groupes `pharmacie`, `daf`, `facturation` et comptes `pharma1`, `daf1`, `factu1` |
| `tests/mock_processus2.js` | faux services (Node.js, port 8091) pour tester le BPMN seul |
| `tests/run-scenarios-processus2.ps1` | joue 5 scenarios et verifie le chemin dans l'historique |
| `tests/processus2.postman_collection.json` | collection Postman |

Flux ESB : `esb-soins/src/main/mule/processus2.xml` (RabbitMQ -> Camunda) et `esb-gestion/src/main/mule/processus2.xml`
(commande -> fournisseur, facture -> Sage).

## Lancer

```powershell
.\deploy-processus2.ps1
.\setup-users-processus2.ps1
node .\tests\mock_processus2.js          # dans un autre terminal
.\tests\run-scenarios-processus2.ps1
```

| Scenario | Chemin attendu |
|---|---|
| S1 nominal (PARA500, 1000 DT) | validation pharmacien, envoi, reception, Sage, paiement |
| S2 > 2000 DT (CHER, 3000 DT) | + validation du DAF |
| S3 ecart de livraison (480 recus) | + traitement de l'ecart |
| S4 refus du pharmacien | fin `Commande annulee (pharmacien)` |
| S5 refus du DAF | fin `Commande annulee (DAF)` |
