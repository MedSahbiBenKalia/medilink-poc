# VM3 (Azure, Windows Server 2025) — partenaires

> Les etapes de bascule ci-dessous ont ete faites **une machine a la fois** (`pc-1vm` > `pc-2vm` > `pc-3vm` > `pc-3vm-kong` > `pc-4vm`). Dans la disposition finale, **toutes les machines utilisent `panel/config/pc-4vm.json`** (agents compris) ; les actions du panneau (mise a jour du code, redemarrage de l'agent, etat, verification de l'installation) evitent de retourner sur la VM : voir [`panel/GUIDE.md`](../../panel/GUIDE.md).

Cette machine héberge les **faux partenaires** : CNAM SOAP (SoapUI, 8101) et Mockoon (Assureur 8102, Portail CNAM 8103,
Fournisseur 8104), plus l'**agent du panneau** (7070) qui permet au panneau du PC de les piloter.
Elle est reliée au PC, à Railway et à la VM2 par Tailscale (`100.106.0.4`) ; aucun de ces ports n'est ouvert sur Internet.
Le générateur DossierSoins (8105) reste sur le PC (il partage un dossier avec l'ESB Soins).

Qui l'utilise :

| Brique | Utilise | Réglé par |
|---|---|---|
| ESB Soins (PC) | CNAM SOAP, Assureur, Portail CNAM | arguments `-M-Dcnam.adresse`, `-M-Dassureur.host`, `-M-Dportail.host` écrits par le panneau |
| ESB Gestion (PC) | Fournisseur | `-M-Dfournisseur.host` |
| Portail CNAM (VM3) | ESB Gestion (callback `/cnam/reponses`) | copie générée `panel/generated/portail-mockoon.json` |

## 1. Créer la VM (portail Azure)

| Champ | Valeur |
|---|---|
| Groupe de ressources | `medilink-rg` |
| Nom | `medilink-vm3` |
| Image | Windows Server 2025 Datacenter – Gen2 |
| Taille | `Standard_B2ls_v2` (2 vCPU, 4 Gio ; `B2als_v2` : pas de capacité dans la région) |
| Utilisateur | `sahbi` (mot de passe d'au moins 12 caractères) |
| Ports entrants publics | RDP (3389) limité à ton IP, à fermer une fois Tailscale en place |
| Gestion > Arrêt automatique | conseillé ; une VM désallouée ne coûte que son disque |

Tailscale : installer, `tailscale up` (même compte que le PC), `tailscale ip -4` doit donner `100.106.0.4`,
puis désactiver l'expiration de la clé dans la console d'administration.

## 2. Installer ce qui manque (une fois, dans PowerShell **en administrateur**)

Sur une VM vide, le dépôt n'est pas encore là : télécharger le seul script d'installation, puis le lancer.

```powershell
curl.exe -L -o install-missing.ps1 https://raw.githubusercontent.com/MedSahbiBenKalia/medilink-poc/deploy/multi-machine/deploy/vm3/install-missing.ps1
powershell -ExecutionPolicy Bypass -File .\install-missing.ps1 -Jeton "<jeton du PC>"
```

Il installe ce qui manque (Git, Node.js 22, Tailscale, SoapUI 5.10.1 avec son JRE, Mockoon CLI 9), clone le dépôt dans
`%USERPROFILE%\medilink-poc` (branche `deploy/multi-machine`), écrit `panel\.token`, crée la règle de pare-feu
« MediLink VM3 (Tailscale) » (TCP 8101-8104 et 7070, depuis `100.64.0.0/10` seulement) et finit par `check-install.ps1`.
Relançable : ce qui est déjà installé est sauté. Il ne connecte pas Tailscale.

## 3. Démarrer

```powershell
cd $HOME\medilink-poc
git pull origin deploy/multi-machine
powershell -ExecutionPolicy Bypass -File deploy\vm3\start-partners.ps1   # agent + faux CNAM + Mockoon + état
```

Contrôle depuis le PC :

```powershell
Test-NetConnection 100.106.0.4 -Port 8101
Test-NetConnection 100.106.0.4 -Port 7070
```

## 4. Basculer le PC (les partenaires ne tournent plus sur le PC)

1. **PC** : arrêter le faux CNAM et Mockoon du PC (panneau : Partenaires > Arrêter), *avant* de changer la configuration.
2. **Configuration** : passer de `pc-2vm.json` à `panel/config/pc-3vm.json` (déjà dans le dépôt) : machine `vm3` avec `cnam` et `mockoon`
   (retirés de `local`), et `urls.cnam / assureur / portail / fournisseur` → `100.106.0.4`.
3. `git pull` sur le PC, Railway et la VM3 ; sur la VM3, `panel\.token` = le même jeton que sur le PC.
4. **PC** : relancer le panneau (`panel\start-panel.ps1 -Config config/pc-3vm.json -Machine local`),
   « Appliquer la configuration », puis redémarrer **ESB** (nouvelles adresses des partenaires).
5. Tests : processus 1 (CNAM, assureur, portail) et 2 (fournisseur) depuis le panneau.

Retour arrière : remettre `cnam`/`mockoon` sur `local`, retirer `vm3`, remettre les 4 `urls` sur `100.106.0.1`, refaire 4.

## Les commandes

À lancer sur la VM3 depuis la racine du dépôt : `powershell -ExecutionPolicy Bypass -File deploy\vm3\<script>.ps1`

| Script | Ce qu'il fait |
|---|---|
| `check-install.ps1` | Dit ce qui est installé ou manquant (Tailscale, Git, Node, SoapUI, Mockoon, dépôt, jeton, pare-feu) et l'état des ports. Ne modifie rien ; code de sortie = nombre de manques. |
| `install-missing.ps1` | Installe ce qui manque (voir 2). Relançable. |
| `start-partners.ps1` | Démarre l'agent s'il manque, puis le faux CNAM et Mockoon via l'agent ; attend les 4 ports (4 min max). |
| `stop-partners.ps1` | Arrête le faux CNAM et Mockoon (via l'agent ; sinon arrêt direct des `java`/`node` qui tiennent les ports). |
| `start-agent.ps1` / `stop-agent.ps1` | Agent du panneau (machine `vm3`, port 7070, log `%USERPROFILE%\logs\panel.log`). `stop-agent` ne tue qu'un `node server.js`. |
| `status.ps1` | Les 4 partenaires (en marche ou arrêté, pid, réponse HTTP), l'agent, Tailscale. |
| `ports.ps1` | Tous les ports en écoute avec leur programme ; les ports MediLink sont marqués d'une `*`. |

`check-install.sh` existe aussi pour la VM1 (`deploy/vm1/`) et la VM2 (`deploy/vm2/`).

## Tests (depuis le PC)

```powershell
.\deploy\tests\vm3\test-partners.ps1              # ports, WSDL, 3 appels SOAP, assureur, fournisseur, agent
.\deploy\tests\vm3\test-partners.ps1 -Ecriture    # + dépose un bordereau sur le portail (callback vers l'ESB Gestion)
.\deploy\tests\vm3\test-partners.ps1 -Hote localhost   # partenaires sur le PC (étapes 1 et 2)
```

VM2 : `deploy\tests\vm2\test-data.ps1` ; VM1 : `deploy\tests\vm1\test-services.ps1`.

## Notes

- Les partenaires démarrés par le panneau écrivent dans `panel\logs\cnam.log` et `panel\logs\mockoon.log`.
- L'agent tourne dans la session ouverte (fenêtre cachée) : il survit à une déconnexion RDP, pas à une fermeture de session
  ni à un redémarrage de la VM (relancer `start-partners.ps1`).
- Mockoon est lancé par `npx @mockoon/cli@9` ; `install-missing.ps1` l'installe en global, donc plus de téléchargement au démarrage.
- Les `.ps1` sont en ASCII (pas d'accents) pour que PowerShell 5.1 les lise sans BOM.
