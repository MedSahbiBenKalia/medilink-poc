# VM4 (Azure, Windows Server 2025) — Camunda

Cette machine héberge **Camunda 7** (Camunda Run 7.24 : moteur + REST, Tasklist, Cockpit, Admin ; port **8080**) et l'**agent du
panneau** (7070) qui permet au panneau du PC de la piloter. Elle est reliée aux autres machines par Tailscale (`100.106.0.5`) ;
aucun de ces ports n'est ouvert sur Internet. La base de Camunda est la base H2 de Camunda Run (`C:\camunda\camunda-h2-default`),
comme sur le PC.

Qui l'utilise :

| Brique | Utilise | Réglé par |
|---|---|---|
| Panneau (processus 1 et 2) | REST `http://100.106.0.5:8080/engine-rest` | `urls.camunda` de `pc-4vm.json` |
| Kong (VM1) | route `/api/workflow` → `100.106.0.5:8080/engine-rest` | `gateway/.env`, écrit par `start-gateway.sh` |
| ESB Soins / Gestion (PC) | messages `sortieValidee`, `reponseCnam`... | arguments `-M-Dcamunda.host` / `-M-Dcamunda.port` écrits par le panneau |
| Camunda → services | HTTP vers les services et l'ESB | URL passées au démarrage du processus (formulaire ou panneau) |

## 1. Créer la VM (portail Azure)

| Champ | Valeur |
|---|---|
| Groupe de ressources | `medilink-rg` |
| Nom | `medilink-vm4` |
| Image | Windows Server 2025 Datacenter – Gen2 |
| Taille | `Standard_B2ls_v2` (2 vCPU, 4 Gio) ; si pas de capacité, `B2als_v2` ou une autre zone (Camunda utilise environ 1 Gio) |
| Utilisateur | `sahbi` (mot de passe d'au moins 12 caractères) |
| Ports entrants publics | RDP (3389) limité à ton IP, à fermer une fois Tailscale en place |
| Gestion > Arrêt automatique | conseillé ; une VM désallouée ne coûte que son disque |

Tailscale : installer, `tailscale up` (même compte que le PC), puis dans la console d'administration Tailscale
(Machines > `medilink-vm4`) : **Edit machine IPv4** → `100.106.0.5` et **Disable key expiry**.

## 2. Installer ce qui manque (une fois, dans PowerShell **en administrateur**)

Sur une VM vide, le dépôt n'est pas encore là : télécharger le seul script d'installation, puis le lancer.

```powershell
curl.exe -L -o install-missing.ps1 https://raw.githubusercontent.com/MedSahbiBenKalia/medilink-poc/deploy/multi-machine/deploy/vm4/install-missing.ps1
powershell -ExecutionPolicy Bypass -File .\install-missing.ps1 -Jeton "<jeton du PC>"
```

Le jeton peut aussi être ajouté plus tard (`Set-Content -Path panel\.token -Value "<jeton>" -Encoding ascii`) ; il faut le même que sur le PC.
Le script installe ce qui manque (Git, Node.js 22 pour l'agent, Java 17 Temurin, Tailscale), clone le dépôt dans
`%USERPROFILE%\medilink-poc`, installe Camunda Run 7.24 dans `C:\camunda` et son connecteur HTTP
(`bpmn\setup-http-connector.ps1`), crée la règle de pare-feu « MediLink VM4 (Tailscale) » (TCP 8080 et 7070, depuis `100.64.0.0/10`
seulement) et finit par `check-install.ps1`. Relançable : ce qui est déjà installé est sauté. Il ne connecte pas Tailscale.

## 3. Démarrer et déployer

```powershell
cd $HOME\medilink-poc
git pull origin deploy/multi-machine
powershell -ExecutionPolicy Bypass -File deploy\vm4\start-camunda.ps1       # agent + Camunda (1er démarrage : jusqu'à quelques minutes)
powershell -ExecutionPolicy Bypass -File deploy\vm4\deploy-processes.ps1    # processus 1 et 2, formulaires, groupes et comptes
```

`deploy-processes.ps1` est relançable : un déploiement identique ne crée pas de nouvelle version. Comptes de démonstration
(mot de passe = identifiant) : `accueil1`, `medecin1`, `factu1`, `pharma1`, `daf1`. Contrôle depuis le PC :

```powershell
.\deploy\tests\vm4\test-camunda.ps1
```

Tasklist : `http://100.106.0.5:8080/camunda/app/tasklist/`.

## 4. Basculer (Camunda ne tourne plus sur le PC)

Les instances en cours sur le PC ne sont **pas** migrées (base H2 locale) : les processus sont redéployés, les instances repartent de zéro.

1. **PC** : arrêter Camunda (panneau : Workflow > Arrêter), *avant* de changer de configuration.
2. **Configuration** : passer de `pc-3vm-kong.json` à `panel/config/pc-4vm.json` (déjà dans le dépôt) : machine `vm4` avec `camunda`
   (retiré de `local`) et `urls.camunda` → `100.106.0.5`. Commit, push, puis `git pull` sur le PC, la VM1 et la VM4.
3. **VM4** : étape 2 et 3 ci-dessus (installation, `start-camunda.ps1`, `deploy-processes.ps1`).
4. **VM1** : Kong doit joindre le nouveau Camunda : `CONFIG=config/pc-4vm.json bash deploy/vm1/linux/start-gateway.sh`.
5. **PC** : relancer le panneau (`panel\start-panel.ps1 -Config config/pc-4vm.json -Machine local`), « Appliquer la configuration »,
   puis redémarrer **ESB** (nouvelle adresse de Camunda).
6. **Agents des autres VM** : ils doivent lire la même configuration : `CONFIG=config/pc-4vm.json bash deploy/vm1/linux/start-agent.sh`
   (idem `vm2`), `powershell deploy\vm3\start-agent.ps1 -Config config/pc-4vm.json`.
7. **Tests** : `deploy\tests\vm4\test-camunda.ps1`, `deploy\tests\vm1\test-gateway.ps1` (la route Camunda passe en OK), puis processus 1 et 2 depuis le panneau.

Retour arrière : remettre `camunda` sur `local`, retirer `vm4`, `urls.camunda` sur `100.106.0.1` (config `pc-3vm-kong.json`), refaire 4 et 5.

**Statut** : VM4 créée et validée (processus 1 et 2 joués de bout en bout sur la disposition finale). Le dépôt peut se trouver dans n'importe quel dossier ; après un `git pull` (action « Mettre à jour le code » du panneau), relancer l'agent (action « Redémarrer l'agent »).

## Les commandes

À lancer sur la VM4 depuis la racine du dépôt : `powershell -ExecutionPolicy Bypass -File deploy\vm4\<script>.ps1`

| Script | Ce qu'il fait |
|---|---|
| `check-install.ps1` | Dit ce qui est installé ou manquant (Tailscale, Git, Node, Java 17, Camunda Run, connecteur HTTP, dépôt, jeton, pare-feu) et l'état des ports. Ne modifie rien ; code de sortie = nombre de manques. |
| `install-missing.ps1` | Installe ce qui manque (voir 2). Relançable. |
| `start-camunda.ps1` | Démarre l'agent s'il manque, puis Camunda via l'agent ; attend que le moteur réponde (5 min max). |
| `stop-camunda.ps1` | Arrête Camunda (via l'agent ; sinon arrêt direct du `java` qui tient le port 8080). Les données sont gardées. |
| `deploy-processes.ps1` | Déploie les 2 processus et crée les groupes et comptes (scripts de `bpmn\`). Relançable. |
| `start-agent.ps1` / `stop-agent.ps1` | Agent du panneau (machine `vm4`, port 7070, log `%USERPROFILE%\logs\panel.log`). |
| `status.ps1` | Camunda (version, processus déployés, comptes, instances), agent, Tailscale. |
| `ports.ps1` | Tous les ports en écoute avec leur programme ; 8080 et 7070 marqués d'une `*`. |

## Tests (depuis le PC)

```powershell
.\deploy\tests\vm4\test-camunda.ps1              # moteur, webapps, processus, comptes, chemin via Kong, agent
.\deploy\tests\vm4\test-camunda.ps1 -Ecriture    # + mini processus déployé, démarré, vérifié puis supprimé
.\deploy\tests\vm4\test-camunda.ps1 -Hote localhost   # Camunda sur le PC (étapes 1 à 3)
```

## Notes

- Camunda démarré par le panneau écrit dans `panel\logs\camunda.log`.
- L'agent tourne dans la session ouverte (fenêtre cachée) : il survit à une déconnexion RDP, pas à une fermeture de session ni à un
  redémarrage de la VM (relancer `start-camunda.ps1`).
- Les scripts `bpmn\*.ps1` visent `CamundaRestUrl` de `bpmn\config.psd1` (`localhost:8080`) : sur la VM4 c'est la bonne valeur ; depuis
  un autre poste, modifier ce fichier.
- Les `.ps1` sont en ASCII (pas d'accents) pour que PowerShell 5.1 les lise sans BOM.
