# ESB Soins (tâche 6) - Mule 4

> Les mentions « PC2 », « PC3 », « jour J » et les adresses `192.168.1.x` decrivent le **plan initial** (5 PC sur un meme Wi-Fi).
> Le deploiement reel (PC + 4 VM reliees par Tailscale, `100.106.0.x`) est decrit dans [`docs/reseau.md`](../docs/reseau.md) ; les adresses y sont ecrites dans `panel/config/pc-4vm.json`, jamais dans le code.

Application Mule qui relie le domaine Soins aux partenaires (CNAM, assureur), à l'existant
(DossierSoins) et au workflow (Camunda). Elle tourne sur **PC2, port 8081**.
Contrat : [`interfaces.md`](../interfaces.md) §4 et §6.

## Les 3 flux

| Flux | Déclencheur | Ce que fait l'ESB |
|---|---|---|
| **Droits** | `POST /esb-soins/droits` (appelé par le Service Couverture) | **Choice** : CNAM → web service **SOAP** ; ASSUREUR → API **REST**. Les deux réponses sont transformées dans le même JSON `{droitsValides, motif, accordId}` |
| **DossierSoins** | un fichier `*.csv` déposé dans `dossiersoins/entree` | lignes ACTE → Service Séjour & Actes ; lignes MEDICAMENT → Service Stock. Fichier déplacé dans `traite` (ou `erreur` en cas d'échec) |
| **Sortie validée** | `POST /esb-soins/evenements/sortie` (appelé par le Service Séjour) | envoie le message `sortieValidee` à Camunda (`POST /engine-rest/message`) |

Codes d'erreur : **400** requête invalide, **502** le partenaire répond en erreur
(ex. aucun processus Camunda n'attend ce patient), **503** partenaire injoignable.

## Fichiers

```
src/main/mule/global.xml          configuration des connecteurs (HTTP, Web Service Consumer, File, APIKit)
src/main/mule/esb-soins.xml       API REST (APIKit) : flux Droits et Sortie validée
src/main/mule/dossiersoins.xml    flux DossierSoins (connecteur File)
src/main/resources/config.properties   IP, ports, dossiers  <- seul fichier à modifier
src/main/resources/api/esb-soins.raml  contrat de l'API
src/main/resources/wsdl/cnam.wsdl      WSDL du faux CNAM
tests/                            collection Postman, CSV d'exemple, BPMN de test
```

La tâche 9 ajoutera son flux RabbitMQ dans un fichier séparé `src/main/mule/processus2.xml`.

## Configuration

Pas de variables d'environnement : tout est dans `src/main/resources/config.properties`.
Par défaut tout pointe sur `localhost` (plan B, un seul PC).
Pour la **démo multi-PC**, modifier seulement ces clés :

| Clé | Plan B (défaut) | Démo multi-PC |
|---|---|---|
| `cnam.adresse` | `http://localhost:8101/cnam/droits` | `http://192.168.1.15:8101/cnam/droits` |
| `assureur.host` | `localhost` | `192.168.1.15` |
| `camunda.host` | `localhost` | `192.168.1.11` |
| `dossiersoins.racine` | `${user.home}/medilink/dossiersoins` | dossier convenu avec la tâche 5 |

`sejour.host` et `stock.host` restent `localhost` (mêmes PC que l'ESB).
Sur PC2, le port **8081** doit être ouvert dans le pare-feu.

## Lancer

1. Démarrer les autres composants : `infra/` (Docker), Camunda, services des tâches 2 et 3,
   faux partenaires de la tâche 5 (SoapUI port 8101, Mockoon port 8102).
2. Anypoint Studio : *File → Import → Anypoint Studio project from File System* → `esb-soins`,
   puis clic droit → *Run As → Mule Application*. Attendre `DEPLOYED`.

Le dossier DossierSoins (`entree`, `traite`, `erreur`) doit exister ; sinon l'ESB réessaie toutes les 10 s.

## Tester

- **Postman** : importer `tests/postman/medilink-tache6-esb-soins.postman_collection.json`,
  puis *Run collection* avec un délai de **6000 ms**. Résultat attendu : **35/35 assertions**.
  En ligne de commande : `npx newman run tests/postman/medilink-tache6-esb-soins.postman_collection.json --delay-request 6000`
- **Console APIKit** : http://localhost:8081/console/
- Tant que le BPMN de la tâche 8 n'est pas prêt, déployer `tests/camunda/test-sortie-validee.bpmn`
  dans Camunda pour tester la sortie validée.

Testé de bout en bout (un seul PC) avec les services des tâches 2 et 3, les faux partenaires
de la tâche 5, Camunda 7 et RabbitMQ.
