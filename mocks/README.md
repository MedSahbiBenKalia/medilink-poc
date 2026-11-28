# MediLink — Tâche 5 : Faux partenaires externes

## Objectif

Simulation des systèmes externes de MediLink avec SoapUI,
Mockoon, FastAPI et SMB.

Adresse IP actuelle : `192.168.1.12`

## Services disponibles

| Service | Technologie | Port |
|---|---|---|
| CNAM SOAP | SoapUI | 8101 |
| Assureur privé | Mockoon | 8102 |
| Portail CNAM | Mockoon | 8103 |
| Fournisseur | Mockoon | 8104 |
| DossierSoins | FastAPI | 8105 |
| Dossiers partagés | SMB | 445 |

## 1. T6 — ESB Soins

### CNAM SOAP

Utiliser le WSDL suivant dans Web Service Consumer de Mule :

http://192.168.1.12:8101/cnam/droits?wsdl

- Opération : `verifierDroits`
- Entrée : `numeroAssure`
- Sortie : `droitsValides`, `dateFinDroits`, `motif`

| Numéro assuré | Droits |
|---|---|
| CN-100001 | Valides |
| CN-100002 | Invalides |
| CN-100004 | Valides |

### Assureur privé

Utiliser un HTTP Request GET :

`http://192.168.1.12:8102/assureurs/{assureur}/droits/{numeroAssure}`

Exemple valide : `/assureurs/STAR/droits/ST-300003`

### DossierSoins

1. Se connecter au dossier partagé depuis PowerShell :

```powershell
net use \\192.168.1.12\dossiersoins /user:DESKTOP-5NENLH2\medilink *
```

2. Saisir le mot de passe communiqué séparément.
3. Configurer le connecteur File de Mule :

- Dossier surveillé : `\\192.168.1.12\dossiersoins\entree`
- Dossier d'archivage : `\\192.168.1.12\dossiersoins\traite`
- Filtre : `*.csv`
- Séparateur : `;`

Les CSV sont générés automatiquement par mon API.
L'ESB doit les traiter puis les déplacer vers `traite`.

## 2. T7 — ESB Gestion

### Portail CNAM

Utiliser un HTTP Request POST :

`http://192.168.1.12:8103/portail/bordereaux`

Envoyer le bordereau XML selon `interfaces.md`.

Le portail retourne `202 Accepted`, puis envoie automatiquement
la décision après 15 secondes vers :

`http://192.168.1.13:8082/esb-gestion/cnam/reponses`

| Scénario | Décision |
|---|---|
| IPG-0004, version 1 | REJETE |
| IPG-0004, version 2 | ACCEPTE |
| Autres | ACCEPTE |

Me communiquer l'adresse IP réelle de l'ESB Gestion
pour configurer le callback.

### Sage 100

1. Se connecter depuis PowerShell :

```powershell
net use \\192.168.1.12\sage /user:DESKTOP-5NENLH2\medilink *
```

2. Saisir le mot de passe communiqué séparément.
3. Utiliser le connecteur File de Mule pour ajouter les factures dans :

`\\192.168.1.12\sage\import\factures.csv`

Utiliser le mode Append, le séparateur `;` et respecter
le format défini dans `interfaces.md`.

## 3. T8 — Camunda (Processus 1)

Après l'ouverture du séjour, ajouter une tâche HTTP POST :

`http://192.168.1.12:8105/dossiersoins/export`

Body JSON :

```json
{
  "ipg": "IPG-0001",
  "sejourId": "SEJ-0001",
  "stock": false
}
```

Utiliser les valeurs réelles des variables Camunda.

L'API génère automatiquement le CSV correspondant au patient
dans le dossier surveillé par l'ESB Soins.

| Patient | Scénario |
|---|---|
| IPG-0001 | Facture nominale : 1200 DT |
| IPG-0003 | Facture à contrôler : 4500 DT |
| IPG-0004 | Rejet CNAM |

HTTP 201 signifie que le CSV est généré.
Attendre son traitement par l'ESB avant de valider la sortie.

Swagger : http://192.168.1.12:8105/docs

## 4. T9 — Réapprovisionnement (Processus 2)

### Déclenchement du scénario

Pour simuler une consommation de 10 PARA500, appeler
l'API DossierSoins avec :

```json
{
  "ipg": "IPG-0001",
  "sejourId": "SEJ-0001",
  "stock": true
}
```

Utiliser un identifiant de séjour existant.

Le traitement de la consommation déclenche le processus 2
lorsque le stock passe sous le seuil.

### Fournisseur

L'ESB Gestion utilise un HTTP Request POST :

`http://192.168.1.12:8104/fournisseurs/commandes`

Réponse :

```json
{
  "commandeId": "CMD-0001",
  "statut": "RECUE",
  "delaiLivraisonJours": 2
}
```

### Sage fournisseurs

L'ESB Gestion ajoute les lignes comptables dans :

`\\192.168.1.12\sage\import\factures-fournisseurs.csv`

Camunda passe par l'ESB Gestion pour ces opérations.

## 5. T1 — Infrastructure

- Adresse IP actuelle : `192.168.1.12`
- Ports TCP : 8101, 8102, 8103, 8104, 8105 et 445.
- Confirmer l'adresse IP définitive pour la démonstration.

## 6. Démarrage des services

### SoapUI

Importer `mocks/cnam-soap/cnam-soapui-project.xml`
et démarrer le MockService.

### Mockoon

Importer et démarrer :

- `mocks/assureur-rest/assureur-mockoon.json`
- `mocks/portail-cnam/portail-mockoon.json`
- `mocks/fournisseur/fournisseur-mockoon.json`

Adapter l'adresse du callback CNAM si nécessaire.

### FastAPI

Depuis la racine du projet :

```powershell
python -m pip install fastapi uvicorn
cd mocks/dossiersoins/api
python -m uvicorn main:app --host 0.0.0.0 --port 8105
```

### SMB

Depuis la racine du projet, dans PowerShell administrateur :

```powershell
.\mocks\scripts\setup-smb.ps1
```

Autoriser les ports HTTP sur le réseau privé :

```powershell
New-NetFirewallRule -DisplayName "MediLink Web Services" -Direction Inbound -Protocol TCP -LocalPort 8101,8102,8103,8104,8105 -Action Allow -Profile Private -RemoteAddress LocalSubnet
```

Initialiser les fichiers Sage s'ils n'existent pas :

```powershell
Get-ChildItem ".\mocks\sage\import\*.csv" | ForEach-Object {
    $destination = Join-Path "C:\medilink\sage\import" $_.Name
    if (-not (Test-Path $destination)) {
        Copy-Item $_.FullName $destination
    }
}
```

## 7. Modes d'utilisation

### Mode distribué

Se connecter au même réseau Wi-Fi que le PC T5.

Utiliser directement son adresse IP.
Aucune installation des mocks sur les autres PC
n'est nécessaire.

### Mode local

Récupérer le dépôt GitHub et démarrer les services
sur son propre PC en suivant la section 6.

Utiliser localhost pour les services locaux et adapter
les chemins SMB ainsi que le callback CNAM.

## 8. Notes

- Configurer les IP et ports dans les fichiers de configuration.
- Ne pas versionner les mots de passe.
- Les formats CSV, JSON et XML suivent `interfaces.md`.
- L'export automatique DossierSoins et le callback CNAM
  automatique sont des extensions du contrat initial.
- Les tests d'intégration réseau restent à valider.
