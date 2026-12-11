# VM2 (Azure) — données et messagerie — Ubuntu ou Windows Server

Les scripts sont rangés **par système** : [`linux/`](linux) (`*.sh`, Ubuntu) et [`windows/`](windows) (`*.ps1`, Windows Server ou Windows 10/11).
Le **panneau** détecte tout seul le système de la machine et lance les scripts du bon dossier : la VM2 peut être Linux ou Windows sans rien changer
côté PC (même `pc-4vm.json`, même identifiant `vm2`). Cette page décrit la VM2 **Linux** ; la variante Windows est décrite en fin de page.

> Les etapes de bascule ci-dessous ont ete faites **une machine a la fois** (`pc-1vm` > `pc-2vm` > `pc-3vm` > `pc-3vm-kong` > `pc-4vm`). Dans la disposition finale, **toutes les machines utilisent `panel/config/pc-4vm.json`** (agents compris) ; les actions du panneau (mise a jour du code, redemarrage de l'agent, etat, verification de l'installation) evitent de retourner sur la VM : voir [`panel/GUIDE.md`](../../panel/GUIDE.md).

Cette machine héberge **PostgreSQL** (5432 : bases `soins`, `pharmacie`, `gestion`), **RabbitMQ** (5672, console 15672)
et **Mailpit** (SMTP 1025, web 8025), avec le même `infra/docker-compose.yml` que sur le PC (profil `all`).
Elle est reliée au PC et à Railway par Tailscale ; aucun de ces ports n'est ouvert sur Internet.

Qui l'utilise :

| Brique | Utilise | Réglé par |
|---|---|---|
| 6 services (Railway) | PostgreSQL ; RabbitMQ (Stock) | `.env` des services : panneau (« Appliquer la configuration ») ou `DATA=... bash deploy/vm1/linux/start-services.sh` |
| ESB Soins / Gestion (PC) | RabbitMQ ; Mailpit (Gestion) | arguments `-M-Drabbitmq.host` / `-M-Dmail.host` écrits par le panneau |

## 1. Créer la VM (portail Azure)

| Champ | Valeur |
|---|---|
| Groupe de ressources | `medilink-rg` (nouveau) |
| Nom | `medilink-vm2` |
| Région | celle choisie (vérifier le quota « Total Regional vCPUs » : Abonnements > Utilisation + quotas) |
| Image | Ubuntu Server 24.04 LTS – x64 Gen2 |
| Taille | `Standard_B2s` (2 vCPU, 4 Gio) |
| Authentification | Clé publique SSH, utilisateur `azureuser` (garder le fichier `.pem` téléchargé) |
| Ports entrants publics | **SSH (22) uniquement** — surtout pas 5432, 5672, 15672, 1025, 8025, 7070 |
| Disque | SSD Standard, 30 Gio (par défaut) |
| Gestion > Arrêt automatique | conseillé (économise le crédit) ; penser à redémarrer la VM avant une démo |

Connexion depuis le PC (PowerShell) :

```powershell
ssh -i $HOME\Downloads\medilink-vm2_key.pem azureuser@<IP-publique>
```

## 2. Installer (une seule fois, sur la VM)

```bash
sudo apt-get update && sudo apt-get install -y git
git clone -b deploy/multi-machine https://github.com/MedSahbiBenKalia/medilink-poc.git ~/medilink-poc
cd ~/medilink-poc
bash deploy/vm2/linux/install.sh        # Docker, Node.js 22, Tailscale
exit                              # puis se reconnecter en ssh (groupe docker)
```

```bash
sudo tailscale up                 # ouvrir le lien affiché, même compte Tailscale que le PC
tailscale ip -4                   # noter l'adresse
```

Dans la console d'administration Tailscale (Machines > `medilink-vm2`) :
- **Edit machine IPv4** → `100.106.0.3` (suite logique : PC `.1`, Railway `.2`) ;
- **Disable key expiry**, sinon la VM sort du réseau au bout de 180 jours.

## 3. Démarrer les données

```bash
cd ~/medilink-poc
git pull origin deploy/multi-machine
bash deploy/vm2/linux/start-data.sh     # PostgreSQL, RabbitMQ, Mailpit + état
```

Contrôle depuis le PC (PowerShell) :

```powershell
Test-NetConnection 100.106.0.3 -Port 5432
Test-NetConnection 100.106.0.3 -Port 5672
```

## 4. Bascule (le PC n'héberge plus les données)

Les bases de la VM2 partent **vides** (scripts `infra/postgres/init`) : les données de test du PC n'y sont pas.

1. **PC** : arrêter l'infra du PC (panneau : PostgreSQL, RabbitMQ, Mailpit > Arrêter), *avant* de modifier la configuration
   (ensuite le panneau du PC ne la gère plus).
2. **Configuration** : passer de `panel/config/pc-1vm.json` à `panel/config/pc-2vm.json` (déjà dans le dépôt) ; en résumé la différence :
   - retirer `"infra"` des composants de la machine `local` ;
   - ajouter la machine :
     ```json
     {
       "id": "vm2",
       "label": "VM2 Azure - Donnees et messagerie (Linux)",
       "panelUrl": "http://100.106.0.3:7070",
       "infraProfile": "all",
       "components": ["infra"]
     }
     ```
   - `urls.rabbitmq` → `http://100.106.0.3:15672`, `urls.mailpit` → `http://100.106.0.3:8025`.
   - commit, push, puis `git pull` sur le PC, Railway et la VM2.
3. **VM2** : `echo "<jeton>" > panel/.token` (le même que sur le PC), puis `bash deploy/vm2/linux/start-agent.sh`.
4. **PC** : relancer le panneau (`panel\start-panel.ps1 -Config config/pc-2vm.json -Machine local`),
   « Appliquer la configuration », puis redémarrer **ESB** (nouvelle adresse RabbitMQ / Mailpit).
5. **Railway** : `git pull`, puis redémarrer les 6 services depuis le panneau du PC
   (ou `DATA=100.106.0.3 bash deploy/vm1/linux/start-services.sh`).
6. **Tests** : `deploy/tests/vm1/test-services.ps1` (mode sûr) et `deploy/tests/vm2/test-data.ps1`, puis processus 1 et 2 depuis le panneau.

Retour arrière : remettre `"infra"` sur `local`, retirer `vm2`, remettre les `urls` sur `100.106.0.1`, refaire 4 et 5.

## Les commandes

| Script | Ce qu'il fait |
|---|---|
| `install.sh` | Installe Docker, Node.js 22 et Tailscale (une fois). |
| `start-data.sh` | Crée `infra/.env` s'il manque, démarre les 3 conteneurs, attend qu'ils soient prêts, affiche l'état. |
| `stop-data.sh` | Arrête les conteneurs. Les données sont gardées (`down -v` pour tout effacer). |
| `check-install.sh` | Dit ce qui est installé ou manquant (Docker, Node, Git, Tailscale, `infra/.env`, jeton, conteneurs). Ne modifie rien ; `install.sh` installe le reste. |
| `status.sh` | Conteneurs, ports, bases présentes, agent du panneau, adresse Tailscale. |
| `start-agent.sh` / `stop-agent.sh` | Agent du panneau (machine `vm2`, port 7070, log `~/logs/panel.log`). |

Logs des conteneurs : `cd ~/medilink-poc/infra && docker compose --profile all logs -f --tail 20`.

## Tests (depuis le PC)

```powershell
.\deploy\tests\vm2\test-data.ps1              # ports, 3 bases et leurs tables, RabbitMQ (API), Mailpit (API), agent
.\deploy\tests\vm2\test-data.ps1 -Ecriture    # + envoie un courriel de test à Mailpit puis le supprime
.\deploy\tests\vm2\test-data.ps1 -Hote localhost   # données sur le PC (étape 1)
```

Le mot de passe est lu dans `infra\.env` (jamais affiché) ; sinon `-MotDePasse`.

## VM2 sous Windows (Windows Server sur Azure)

**1. Créer la VM** (portail Azure) : image **Windows Server 2022 ou 2025**, mêmes réglages que VM3/VM4 (RDP seulement pour l'installation, puis Tailscale), avec **deux contraintes pour Docker** :

| Champ | Valeur |
|---|---|
| Taille | avec **virtualisation imbriquée** : `Standard_D2ls_v5` (2 vCPU, 4 Gio, minimum), `Standard_F2s_v2` (4 Gio) ; plus confortable : `Standard_D2s_v5` (8 Gio). **Pas la série B** (`B2ls_v2`, `B2als_v2`...) : WSL 2 n'y démarre pas. |
| Type de sécurité | **Standard** (pas Trusted Launch) |
| Nom / adresse | `medilink-vm2` ; supprimer l'ancienne VM Ubuntu pour reprendre l'adresse Tailscale `100.106.0.3` (sinon changer l'adresse dans les configs) |

**2. Installer** (PowerShell **en administrateur**, sur la VM) : télécharger `install-missing.ps1` seul, puis le lancer avec le jeton du PC :

```powershell
curl.exe -L -o install-missing.ps1 https://raw.githubusercontent.com/MedSahbiBenKalia/medilink-poc/deploy/multi-machine/deploy/vm2/windows/install-missing.ps1
powershell -ExecutionPolicy Bypass -File .\install-missing.ps1 -Jeton "<jeton du PC>"
```

Il active WSL 2 puis **s'arrête pour demander un redémarrage** (`shutdown /r /t 0`) ; après le redémarrage, relancer la même commande : il importe la distribution
Ubuntu `medilink-docker`, y installe Docker Engine, crée la commande `docker.cmd` (relais vers cette distribution), clone le dépôt, écrit le jeton, ouvre le pare-feu
(5432, 5672, 15672, 1025, 8025, 7070 depuis Tailscale), crée les redirections Tailscale vers WSL, télécharge les images et lance `check-install.ps1`.
Puis `tailscale up` (lien à ouvrir dans un navigateur).

**3. Commandes** (`powershell -ExecutionPolicy Bypass -File deploy\vm2\windows\<script>.ps1`) :

| Script | Ce qu'il fait |
|---|---|
| `check-install.ps1` | Dit ce qui est installé ou manquant (Docker/WSL, distribution, redirections, dépôt, jeton, pare-feu...). Ne modifie rien. |
| `install-missing.ps1` | Installe ce qui manque (voir ci-dessus). Relançable. `-Docker wsl\|desktop` force le mode. |
| `start-data.ps1` / `stop-data.ps1` | Démarre (moteur Docker compris) / arrête PostgreSQL, RabbitMQ, Mailpit. Les données restent dans le volume `pgdata`. |
| `start-agent.ps1` / `stop-agent.ps1` | Agent du panneau (port 7070, processus caché, journal `%USERPROFILE%\logs\panel.log`). |
| `status.ps1` / `ports.ps1` | Conteneurs, ports, bases, redirections, Tailscale / ports en écoute avec leur programme. |

**Comment ça marche sous Windows Server.** Docker Desktop n'est pas pris en charge sur Windows Server : le moteur Docker tourne dans une distribution WSL 2.
`C:\ProgramData\MediLink\bin\docker.cmd` (ajouté au PATH) relaie `docker ...` vers elle en gardant le dossier courant, donc `docker compose --profile all up -d` fonctionne
comme sur le PC, y compris lancé par le panneau. WSL arrête sa machine virtuelle quand plus rien ne tourne : un processus `sleep infinity` la maintient (relancé par `start-data.ps1`
et par l'action « Démarrer Docker » du panneau ; **après un redémarrage de la VM, lancer `start-data.ps1`**). Les ports publiés par Docker sont joignables en local (`127.0.0.1`) ;
`netsh interface portproxy` les expose sur l'adresse Tailscale de la VM (persistant). Sur un Windows 10/11 (un PC), le mode `desktop` utilise Docker Desktop à la place.
Les fonctions communes sont dans [`../lib/windows-commun.ps1`](../lib/windows-commun.ps1).

**Tests depuis le PC** : `.\deploy\tests\vm2\test-data.ps1` (identique, Linux ou Windows).
