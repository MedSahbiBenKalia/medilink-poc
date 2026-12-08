# VM1 (Railway, Linux) — commandes

Scripts à lancer **sur la machine Railway** (`ssh dev.new`), depuis la racine du dépôt :

```bash
cd /app/medilink-poc
bash deploy/vm1/<script>.sh
```

Cette machine héberge les 6 services Node (Patient 8091, Couverture 8092, Séjour 8093, Stock 8094, Facturation 8095,
Commandes 8096) et, en option, l'**agent du panneau** (port 7070) qui permet au panneau du PC de les piloter.

## Les commandes

| Script | Ce qu'il fait |
|---|---|
| `start-services.sh` | Met à jour la config (`.env`) et démarre les 6 services. Relançable : il arrête d'abord ceux qui tournent. |
| `stop-services.sh` | Arrête les 6 services (qu'ils aient été lancés par le script ou par le panneau). N'arrête pas l'agent. |
| `start-agent.sh` | Démarre l'agent du panneau (port 7070). Relançable : il remplace l'agent déjà lancé. |
| `stop-agent.sh` | Arrête l'agent du panneau. Les services continuent de tourner. |
| `status.sh` | Liste les services (patient, couverture, séjour, stock, facturation, commandes) : en marche ou arrêté, pid, réponse de `/health`. Indique aussi l'agent et Tailscale. |
| `check-install.sh` | Dit ce qui est installé ou manquant (Node, Git, Tailscale en mode tun, dépôt, `.env` et `node_modules` des services, jeton). Ne modifie rien. |
| `ports.sh` | Liste tous les ports en écoute avec le programme qui les tient. Les ports MediLink sont marqués d'une `*`. |

## Premier démarrage

```bash
cd /app/medilink-poc
git pull origin deploy/multi-machine
bash deploy/vm1/start-services.sh     # crée les .env, installe les dépendances, démarre les 6 services
bash deploy/vm1/status.sh             # vérifier
```

Pour piloter les services depuis le panneau du PC :

```bash
echo "<jeton>" > panel/.token         # le MÊME jeton que dans panel/.token sur le PC
bash deploy/vm1/start-agent.sh
```

## Détail

**`start-services.sh`**
- Vérifie que Tailscale est en mode tun (interface `tailscale0`) et que PostgreSQL du PC répond (`100.106.0.1:5432`).
- Crée chaque `.env` à partir de `.env.example` s'il n'existe pas, y écrit l'adresse du PC (base de données, ESB Soins,
  RabbitMQ), puis lance les services en arrière-plan.
- Autre adresse du PC : `PC=100.106.0.5 bash deploy/vm1/start-services.sh`.
- Données (PostgreSQL, RabbitMQ) sur la VM2 Azure : `DATA=100.106.0.3 bash deploy/vm1/start-services.sh`
  (ESB Soins reste sur `PC`). Voir [../vm2/README.md](../vm2/README.md).
- Logs : `/app/logs/<service>.log`. Fait un contrôle `/health` de chaque port à la fin.
- Ne fait pas de `git pull` : le faire avant.

**`start-agent.sh`**
- Lance `panel/server.js --config "$CONFIG" --machine railway` en arrière-plan. `CONFIG` vaut `config/pc-3vm.json` par défaut ; à l'étape 1 : `CONFIG=config/pc-1vm.json bash deploy/vm1/start-agent.sh`.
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
