# MediLink — Tâche 5 : Faux partenaires externes

## 1. Objectif

Simulation des systèmes externes de MediLink et mise à disposition
des services pour les ESB et les processus Camunda, même à distance.

### Technologies utilisées

- SoapUI : simulation du CNAM SOAP.
- Mockoon : simulation de l'assureur, du portail CNAM et du fournisseur.
- FastAPI : génération automatique des CSV DossierSoins.
- OpenSSH / SFTP : échange de fichiers.
- Nginx : reverse proxy des services web.
- Ngrok : accès distant aux services SOAP et REST.
- Tailscale : accès privé aux fichiers via SFTP.

## 2. Services disponibles

| Service | Port local | Accès distant |
|---|---|---|
| CNAM SOAP | 8101 | Ngrok |
| Assureur REST | 8102 | Ngrok |
| Portail CNAM | 8103 | Ngrok |
| Fournisseur | 8104 | Ngrok |
| DossierSoins API | 8105 | Ngrok |
| Nginx | 8100 | Ngrok |
| DossierSoins / Sage | 22 | Tailscale + SFTP |

URL web commune :

`https://capital-borax-festivity.ngrok-free.dev`

Adresse IP Tailscale :

`100.97.114.27`

Les identifiants sont communiqués séparément.

## 3. T6 — ESB Soins

### CNAM SOAP

Utiliser Web Service Consumer dans Mule.

- WSDL : `https://capital-borax-festivity.ngrok-free.dev/cnam/droits?wsdl`
- Service Address : `https://capital-borax-festivity.ngrok-free.dev/cnam/droits`
- Opération : `verifierDroits`
- Paramètre : `numeroAssure`

| Numéro assuré | Résultat |
|---|---|
| CN-100001 | Droits valides |
| CN-100002 | Droits invalides |
| CN-100004 | Droits valides |

Attention : remplacer l'adresse locale annoncée dans le WSDL
par l'adresse publique du service SOAP.

### Assureur REST

Utiliser HTTP Request GET :

`https://capital-borax-festivity.ngrok-free.dev/assureurs/{assureur}/droits/{numeroAssure}`

Exemple :

`GET /assureurs/STAR/droits/ST-300003`

Réponse :

```json
{
  "droitsValides": true,
  "accordId": "STAR-ACC-77",
  "motif": null
}
```

### DossierSoins

1. Installer Tailscale et accepter mon invitation.
2. Ajouter le connecteur SFTP dans Anypoint Studio.
3. Configurer la connexion selon la section 7.
4. Utiliser SFTP Listener pour surveiller :

`/dossiersoins/entree`

5. Filtrer les fichiers `*.csv`.
6. Traiter les actes et les consommations.
7. Déplacer les fichiers traités avec SFTP Move vers :

`/dossiersoins/traite`

Les fichiers sont générés automatiquement par mon API.

Exemple CSV :

```csv
type;ipg;sejourId;code;quantite;date
ACTE;IPG-0001;SEJ-0001;CHIR-A;1;2026-12-10
ACTE;IPG-0001;SEJ-0001;NUIT;2;2026-12-11
```

## 4. T7 — ESB Gestion

### Portail CNAM

Utiliser HTTP Request POST :

`https://capital-borax-festivity.ngrok-free.dev/portail/bordereaux`

Content-Type : `application/xml`
Envoyer le bordereau XML selon `interfaces.md`.


Le portail retourne HTTP 202, puis envoie automatiquement
la décision CNAM après 15 secondes vers l'ESB Gestion :

`https://DOMAINE-NGROK-T7/esb-gestion/cnam/reponses`

**T7 :** me communiquer ton URL Ngrok et les identifiants
HTTP si ton endpoint est protégé, afin que je configure
les deux callbacks dans Mockoon.

| Scénario | Décision |
|---|---|
| IPG-0004, version 1 | REJETE |
| IPG-0004, version 2 | ACCEPTE |
| Autres | ACCEPTE |

Exemple de callback :

```json
{
  "bordereauId": "BRD-0001",
  "decision": "ACCEPTE",
  "motif": null
}
```

L'identifiant du bordereau est récupéré dynamiquement.
En cas de rejet, le motif est `Code acte invalide`.

Aucune modification de l'endpoint défini dans
`interfaces.md` n'est nécessaire côté T7.

### Sage 100

1. Installer Tailscale et accepter mon invitation.
2. Configurer le connecteur SFTP selon la section 7.
3. Utiliser SFTP Write en mode Append dans :

`/sage/import/factures.csv`

Format CSV :

```csv
codeClient;ipg;numeroFacture;date;montantTotal;partPatient;partOrganisme;statut
```

Ne pas écraser les données ni dupliquer les en-têtes.

## 5. T8 — Camunda (Processus 1)

Après l'ouverture du séjour, ajouter une tâche HTTP POST :

`https://capital-borax-festivity.ngrok-free.dev/dossiersoins/export`

Content-Type : `application/json`

Exemple :

```json
{
  "ipg": "IPG-0001",
  "sejourId": "SEJ-0001",
  "stock": false
}
```

Utiliser les variables réelles du processus Camunda.
| Patient | Scénario |
|---|---|
| IPG-0001 | Facture nominale : 1200 DT |
| IPG-0002 | Après régularisation des droits : 1200 DT |
| IPG-0003 | Facture à contrôler : 4500 DT |
| IPG-0004 | Rejet CNAM : 1200 DT |

L'API génère automatiquement le CSV correspondant.
L'ESB Soins détecte ensuite le fichier et traite les actes.

HTTP 201 confirme la génération du fichier.
Attendre l'intégration des actes avant de valider la sortie.

Swagger :

`https://capital-borax-festivity.ngrok-free.dev/docs`

Tailscale n'est pas nécessaire pour cet appel HTTP.

## 6. T9 — Réapprovisionnement (Processus 2)

### Déclenchement du scénario

Pour simuler une consommation de 10 PARA500, appeler :

`POST https://capital-borax-festivity.ngrok-free.dev/dossiersoins/export`

```json
{
  "ipg": "IPG-0001",
  "sejourId": "SEJ-0001",
  "stock": true
}
```

Utiliser un séjour existant.

L'ESB Soins traite la consommation.
Le passage du stock de 105 à 95 déclenche le processus 2
si le stock initial et le seuil sont correctement configurés.

### Fournisseur

L'ESB Gestion utilise HTTP Request POST :

`https://capital-borax-festivity.ngrok-free.dev/fournisseurs/commandes`

Réponse :

```json
{
  "commandeId": "CMD-0001",
  "statut": "RECUE",
  "delaiLivraisonJours": 2
}
```

### Sage fournisseurs

L'ESB Gestion utilise SFTP Write en mode Append dans :

`/sage/import/factures-fournisseurs.csv`

Format :

```csv
codeFournisseur;commandeId;date;montant
```

Camunda communique avec l'ESB Gestion, pas directement
avec le fournisseur ou les fichiers Sage.

## 7. Configuration des accès

### Accès SOAP et REST — Ngrok

Aucune installation de Ngrok n'est nécessaire côté client.

Utiliser l'URL HTTPS commune et les identifiants Basic Auth
communiqués séparément.

### Accès aux fichiers — Tailscale et SFTP

Uniquement pour les responsables manipulant les CSV :

1. Installer Tailscale.
2. Se connecter avec un compte personnel.
3. Accepter l'invitation de partage du PC T5.
4. Configurer SFTP dans Mule.

| Paramètre | Valeur |
|---|---|
| Host | 100.97.114.27 |
| Port | 22 |
| Username | medilink |
| Password | Communiqué séparément |

Tester depuis PowerShell :

```powershell
sftp medilink@100.97.114.27
```

Vérifier la clé d'hôte ED25519 :

SHA256:Fwny1WV5sYzY13GbQrdWygnItDV9RERLK8Dc0zCqI1U

Puis exécuter `ls` pour afficher les dossiers.

Le connecteur SFTP de Mule doit également vérifier la clé d'hôte.

## 8. Démarrage des services — T5

### SoapUI

Importer et démarrer :

`mocks/cnam-soap/cnam-soapui-project.xml`

### Mockoon

Importer et démarrer :

- `mocks/assureur-rest/assureur-mockoon.json`
- `mocks/portail-cnam/portail-mockoon.json`
- `mocks/fournisseur/fournisseur-mockoon.json`

### FastAPI

```powershell
cd mocks/dossiersoins/api
python -m uvicorn main:app --host 0.0.0.0 --port 8105
```

### Nginx

Depuis le dossier d'installation Nginx :

```powershell
Start-Process .\nginx.exe
```

Nginx redirige les requêtes du port 8100 vers les cinq services.

### Ngrok

```powershell
ngrok http 8100 --traffic-policy-file "$env:USERPROFILE\medilink-policy.yml"
```

### SFTP et Tailscale

Vérifier que le service OpenSSH est démarré :

```powershell
Get-Service sshd
```

Vérifier la connexion Tailscale :

```powershell
& "C:\Program Files\Tailscale\tailscale.exe" status
```

Les fichiers sont stockés physiquement dans :

- `C:\medilink\dossiersoins\entree`
- `C:\medilink\dossiersoins\traite`
- `C:\medilink\sage\import`

## 9. Architecture

PC clients → Ngrok HTTPS → Nginx → SoapUI / Mockoon / FastAPI

ESB clients → Tailscale → SFTP → DossierSoins / Sage

Les services restent hébergés sur le PC T5.
Le serveur doit rester allumé et connecté à Internet.

SMB reste disponible pour les tests sur le même réseau local.

## 10. Conclusion et état du travail

- Simulation des partenaires externes réalisée.
- Scénarios de démonstration préparés.
- Génération automatique des CSV DossierSoins.
- Décisions CNAM automatisées.
- Reverse proxy Nginx configuré.
- Accès distant HTTP via Ngrok configuré.
- Serveur SFTP et réseau privé Tailscale configurés.
- Test SFTP depuis le PC T5 réussi.
- Invitations Tailscale et tests inter-PC à finaliser.

