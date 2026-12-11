# VM1 (services métier + Kong) — Linux (Railway) ou Windows

Les scripts sont rangés **par système** : [`linux/`](linux) (`*.sh`, boîte Railway) et [`windows/`](windows) (`*.ps1`, PC ou VM Windows).
Les deux dossiers font la même chose et ont les mêmes noms ; [`lib/`](lib) (formateur du journal Kong, écriture de la config) est du Node,
commun aux deux. Le **panneau** détecte tout seul le système de la machine et lance les scripts du bon dossier : la VM1 peut être Linux
ou Windows sans rien changer côté PC (même `pc-4vm.json`, même identifiant de machine `railway`).

Cette page décrit d'abord la VM1 **Linux** ; la section « [VM1 sous Windows](#vm1-sous-windows) » en fin de page décrit la variante Windows.

Scripts à lancer **sur la machine Railway** (`ssh dev.new`), depuis la racine du dépôt :

```bash
cd /app/medilink-poc
bash deploy/vm1/<script>.sh
```

Cette machine héberge la **gateway Kong** (Docker, ports 8000 proxy et 8001 administration) et les 6 services Node (Patient 8091, Couverture 8092, Séjour 8093, Stock 8094, Facturation 8095,
Commandes 8096) et, en option, l'**agent du panneau** (port 7070) qui permet au panneau du PC de les piloter.

## Les commandes

| Script | Ce qu'il fait |
|---|---|
| `start-services.sh` | Met à jour la config (`.env`) et démarre les 6 services. Relançable : il arrête d'abord ceux qui tournent. |
| `stop-services.sh` | Arrête les 6 services (qu'ils aient été lancés par le script ou par le panneau). N'arrête pas l'agent. |
| `start-agent.sh` | Démarre l'agent du panneau (port 7070). Relançable : il remplace l'agent déjà lancé. |
| `stop-agent.sh` | Arrête l'agent du panneau. Les services continuent de tourner. |
| `status.sh` | Liste les services (patient, couverture, séjour, stock, facturation, commandes) : en marche ou arrêté, pid, réponse de `/health`. Indique aussi l'agent et Tailscale. |
| `check-install.sh` | Dit ce qui est installé ou manquant (Node, Git, Tailscale en mode tun, Docker, image Kong, `gateway/.env`, dépôt, `.env` et `node_modules` des services, jeton). Ne modifie rien. |
| `install-missing.sh` | Installe ce qui manque : curl, git, Node 22, Docker (script officiel), plugin Compose, lance le service Docker s'il ne tourne pas, télécharge l'image Kong, écrit `gateway/.env` depuis la config du panneau. Relançable. |
| `start-gateway.sh` / `stop-gateway.sh` | Démarre (recrée) ou arrête la gateway Kong. Le démarrage écrit `gateway/.env` (adresses Tailscale des briques), attend que Kong soit sain, puis vérifie qu'une requête sans clé donne 401. |
| `logs-kong.sh` | Journal de Kong **en direct**, lisible (voir ci-dessous). Option `--sans-suivi` : affiche les dernières requêtes puis s'arrête (c'est ce que lance le panneau : actions « Dernières requêtes Kong » et « Requêtes refusées »). |
| `ports.sh` | Liste tous les ports en écoute avec le programme qui les tient. Les ports MediLink sont marqués d'une `*`. |

## Gateway Kong sur la VM1

Kong tourne dans Docker à côté des 6 services, mode sans base (`gateway/kong.template.yml`). Toutes les adresses sont des
adresses Tailscale écrites dans `gateway/.env` par le panneau (config `pc-4vm.json`) : services en `100.106.0.2`, ESB en `100.106.0.1`, Camunda
en `100.106.0.5` (VM4). Point d'entrée : `http://100.106.0.2:8000/api/...` avec l'en-tête `apikey` ; administration : port 8001.
**Bascule depuis le PC** : arrêter la gateway du PC (panneau : Gateway > Arrêter) *avant* de changer de config, puis `git pull` sur le PC et la VM1, `bash deploy/vm1/linux/install-missing.sh`, `bash deploy/vm1/linux/start-gateway.sh`, relancer le panneau du PC avec `config/pc-4vm.json` et « Appliquer la configuration ». Retour arrière : config `pc-3vm.json`, `bash deploy/vm1/linux/stop-gateway.sh`, redémarrer la gateway du PC.
Kong Manager n'est pas exposé : `ssh -L 8002:localhost:8002 dev.new`, puis `http://localhost:8002`.

```bash
bash deploy/vm1/linux/install-missing.sh     # une fois : Docker, Compose, image Kong, gateway/.env
bash deploy/vm1/linux/start-gateway.sh       # démarre Kong et vérifie (401 sans clé)
bash deploy/vm1/linux/logs-kong.sh           # requêtes en direct
```

**`logs-kong.sh`** : une ligne par requête (heure, méthode, chemin appelé, rôle, code, durée) puis l'adresse exacte où Kong
l'a transmise, ou la raison du refus :

```
HEURE         METHODE CHEMIN APPELE                      ROLE        CODE DUREE    TRANSMIS A LA BRIQUE (ou raison du refus)
19:09:12.846  GET     /api/patients/IPG-0001?x=1         accueil     200  405 ms   -> service-patient http://100.106.0.2:8091/patients/IPG-0001?x=1
19:09:12.477  GET     /api/patients/IPG-0001             facturation 403  0 ms     x refuse par Kong : ce role n'a pas le droit sur cette route
19:09:12.117  GET     /api/patients/IPG-0001             -           401  0 ms     x refuse par Kong : cle d'API absente ou inconnue
```

Options (combinables) : `--detail` (un bloc par requête : client, route, adresse transmise, taille, latences, X-Correlation-ID, débit
restant), `--erreurs` (codes >= 400), `--role=accueil`, `--chemin=/api/stocks`, `--lignes=100` (historique), `--brut` (JSON),
`--erreurs-kong` (ajoute les erreurs internes de Kong, par exemple brique injoignable). Ctrl+C affiche un bilan par classe de code
et par rôle. La source est le plugin `file-log` de Kong (`/tmp/kong-requests.log` dans le conteneur, vidé à chaque recréation) ;
la clé d'API n'est jamais affichée.

**Tests depuis le PC** : `.\deploy\tests\vm1\test-gateway.ps1` (configuration chargée, 401, 403 par rôle, passage vers les vraies briques, réponse identique
à un appel direct, 429 sur une rafale ; `-SansRafale` pour éviter la rafale).

## Premier démarrage

```bash
cd /app/medilink-poc
git pull origin deploy/multi-machine
bash deploy/vm1/linux/start-services.sh     # crée les .env, installe les dépendances, démarre les 6 services
bash deploy/vm1/linux/status.sh             # vérifier
```

Pour piloter les services depuis le panneau du PC :

```bash
echo "<jeton>" > panel/.token         # le MÊME jeton que dans panel/.token sur le PC
bash deploy/vm1/linux/start-agent.sh
```

## Détail

**`start-services.sh`**
- Vérifie que Tailscale est en mode tun (interface `tailscale0`) et que PostgreSQL du PC répond (`100.106.0.1:5432`).
- Crée chaque `.env` à partir de `.env.example` s'il n'existe pas, y écrit l'adresse du PC (base de données, ESB Soins,
  RabbitMQ), puis lance les services en arrière-plan.
- Autre adresse du PC : `PC=100.106.0.5 bash deploy/vm1/linux/start-services.sh`.
- Données (PostgreSQL, RabbitMQ) sur la VM2 Azure : `DATA=100.106.0.3 bash deploy/vm1/linux/start-services.sh`
  (ESB Soins reste sur `PC`). Voir [../vm2/README.md](../vm2/README.md).
- Logs : `/app/logs/<service>.log`. Fait un contrôle `/health` de chaque port à la fin.
- Ne fait pas de `git pull` : le faire avant.

**`start-agent.sh`**
- Lance `panel/server.js --config "$CONFIG" --machine railway` en arrière-plan. `CONFIG` vaut `config/pc-4vm.json` par défaut (le même fichier que sur toutes les machines) ; étape intermédiaire : `CONFIG=config/pc-1vm.json bash deploy/vm1/linux/start-agent.sh`.
- Refuse de démarrer sans jeton (`panel/.token`, ou variable `PANEL_TOKEN`).
- Log : `/app/logs/panel.log`.
- Les services démarrés **par le panneau** écrivent dans `panel/logs/<service>.log`.

**`stop-services.sh` / `stop-agent.sh`**
- Vérifient ensuite que les ports sont bien libres et le disent. Si un port reste ouvert, ils le signalent (code de sortie 1).
- Tailscale n'est jamais arrêté : sans lui, la machine perd son adresse et la liaison avec le PC.

## Suivre les logs en direct

```bash
tail -n 20 -F panel/logs/{patient,couverture,sejour,stock,facturation,commandes}.log   # services lancés par le panneau
tail -n 20 -F /app/logs/{patient,couverture,sejour,stock,facturation,commandes}.log    # services lancés par start-services.sh
tail -F /app/logs/panel.log                                                              # agent
```

`Ctrl+C` pour quitter. Chaque requête reçue par un service produit une ligne (`GET /health` n'est pas journalisé).

## Si les services n'atteignent pas la base du PC

Cause fréquente : après un redémarrage de la machine, Tailscale revient en mode « userspace » (pas d'interface
`tailscale0`). `status.sh` le signale. Voir [../docs/railway-troubleshooting.md](../docs/railway-troubleshooting.md).

## Tester les services depuis le PC

Le script `deploy/tests/vm1/test-services.ps1` (PowerShell, à lancer **sur le PC**) envoie une série de requêtes aux 6 services
et affiche `[OK]` / `[KO]` pour chacune :

```powershell
.\deploy\tests\vm1\test-services.ps1              # lecture seule + erreurs de validation (ne modifie rien)
.\deploy\tests\vm1\test-services.ps1 -Ecriture    # + crée un patient, des factures, un bordereau, une commande
.\deploy\tests\vm1\test-services.ps1 -Sejour      # + séjour complet, consommation, réception, sortie (ESB Soins requis)
.\deploy\tests\vm1\test-services.ps1 -Esb         # + vérification des droits via l'ESB Soins et la CNAM
```

## VM1 sous Windows

À lancer dans PowerShell depuis la racine du dépôt : `powershell -ExecutionPolicy Bypass -File deploy\vm1\windows\<script>.ps1`.
Mêmes rôles que les scripts Linux (tableau plus haut), noms identiques :
`check-install`, `install-missing` (**administrateur**), `start-services`, `stop-services`, `start-gateway`, `stop-gateway`, `start-agent`, `stop-agent`,
`status`, `ports`, `logs-kong` (mêmes options avec deux tirets : `--erreurs`, `--role=accueil`, `--lignes=100`, `--sans-suivi`...).
Les services tournent comme processus Node cachés (journaux dans `%USERPROFILE%\logs\<service>.log`) ; Kong tourne dans Docker.

**Installation sur une machine vide** (PowerShell en administrateur) : télécharger `install-missing.ps1` seul (commande `curl.exe` en tête du script),
puis `.\install-missing.ps1 -Jeton "<jeton du PC>"`. Il installe Git, Node.js 22, Tailscale, Docker, clone le dépôt, écrit le jeton, ouvre le pare-feu
(8000, 8001, 8091-8096, 7070 depuis Tailscale + le réseau Docker), télécharge l'image Kong et écrit `gateway\.env`. Il ne connecte pas Tailscale (`tailscale up`).
Ensuite : `start-services.ps1`, `start-gateway.ps1`, `start-agent.ps1`, puis `check-install.ps1` et `status.ps1`.

**Docker sous Windows — deux modes, choisis automatiquement** (`-Docker auto|desktop|wsl`) :

| Mode | Quand | Comment |
|---|---|---|
| `desktop` | Windows 10/11 (un PC) | Docker Desktop. |
| `wsl` | Windows Server (Docker Desktop n'y est pas pris en charge) | Moteur Docker dans une distribution WSL 2 `medilink-docker` (Ubuntu importée, sans question). Une commande `docker.cmd` (`C:\ProgramData\MediLink\bin`, ajoutée au PATH) relaie `docker ...` vers elle : scripts et panneau ne voient pas la différence. Les ports 8000 et 8001 sont rendus joignables par l'adresse Tailscale (`netsh interface portproxy`). **Sur Azure : taille avec virtualisation imbriquée (Dlsv5, Dsv5, Dasv5, Fsv2...), pas la série B ; type de sécurité Standard.** La 1re installation demande un redémarrage : le script s'arrête, redémarrer puis le relancer. |

Les fonctions communes (Git, Node, Tailscale, Docker, pare-feu) sont dans [`../lib/windows-commun.ps1`](../lib/windows-commun.ps1), partagées avec la VM2 Windows.
