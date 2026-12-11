# MediLink control panel: full guide

This guide explains how to install, start and use the MediLink control panel (`panel/`): on one PC, on several
machines linked by Tailscale, and from a phone. The panel's interface is in French; button names are quoted exactly as
they appear on screen.

---

## 1. What the panel does

The panel is a small web app (Node.js, no npm dependencies) that:

- starts and stops every MediLink component in the right order (Docker infrastructure, 6 services, partner mocks,
  Camunda, both ESBs, Kong);
- deploys the BPMN processes and demo accounts when they are missing;
- runs process 1 and process 2 with buttons: start a scenario, fill each human task in the page, validate the discharge,
  trigger a stock alert, and so on;
- shows each component's log, checks every URL, tests the gateway, shows the Sage and DossierSoins files;
- runs the administrator commands (free ports, open the firewall) with a Windows UAC prompt.

Everything you used to type in terminals is a button.

**Which sections to read**

| Setup | Sections |
|---|---|
| Everything on one PC | 2 (install), 3 (start), 4 to 7 (use), 10 (stop), 11 (troubleshooting) |
| Several machines (Tailscale) | 2 on each machine, then 9 (multi-machine setup and start), then 4 to 7 (use, identical) |
| Phone | 8 (works with both setups) |

The panel works the same way in both setups. Only the configuration file changes:
`config/local.json` for one PC, `config/multi.json` for several machines.

---

## 2. One-time installation (per machine)

### 2.1 Software

| Software | Used for | Check |
|---|---|---|
| Docker Desktop | PostgreSQL, RabbitMQ, Mailpit, Kong | `docker info` |
| Node.js 18 or newer | the panel and the 6 services | `node -v` |
| Python 3 with FastAPI and Uvicorn | DossierSoins generator | `python -m uvicorn --version` (install: `pip install fastapi uvicorn`) |
| JDK 17 | Camunda | `java -version` |
| Camunda Run 7.24 | workflow engine | unzip to `C:\camunda` |
| SoapUI 5.10.1 | fake CNAM (SOAP) | installed in `C:\Program Files\SmartBear\SoapUI-5.10.1` |
| Anypoint Studio | provides the Mule runtime for the ESBs | installed in `C:\AnypointStudio` |
| Maven | builds the ESB applications | `mvn -v` |

Mockoon does not need to be installed: the panel uses the Mockoon command line (`npx @mockoon/cli`), downloaded
automatically the first time (internet needed once).

### 2.2 Project files

From the repository root, once:

```powershell
# configuration files (skip any that already exist)
copy infra\.env.example infra\.env
copy gateway\.env.local.example gateway\.env
foreach ($s in 'patient-couverture','sejour-pharmacie','facturation','commandes') {
  if (-not (Test-Path services\$s\.env)) { copy services\$s\.env.example services\$s\.env }
  Push-Location services\$s; npm install; Pop-Location
}
```

Then in `services\patient-couverture\.env` and `services\sejour-pharmacie\.env`, set `ESB_MODE=real`.

### 2.3 ESB dependencies

Open `esb-soins` and `esb-gestion` once in Anypoint Studio and run them once (Run As > Mule Application). This downloads
their Maven dependencies. After that, the panel builds them offline. You can then close Studio.

### 2.4 Check the paths

Open `panel\config\local.json`, section `paths`, and correct any folder that differs on your PC:

| Key | Default |
|---|---|
| `camundaRun` | `C:/camunda` |
| `soapuiBin` | `C:/Program Files/SmartBear/SoapUI-5.10.1/bin` |
| `muleHome` | `C:/AnypointStudio/plugins/org.mule.tooling.server.4.13.ee_7.25.0.202611031411/mule` |
| `anypointStudio` | `C:/AnypointStudio/AnypointStudio.exe` |
| `sageDir` | `C:/medilink/sage/import` |
| `dossiersoinsRoot` | `~/medilink/dossiersoins` (`~` = your user folder) |

`muleHome` contains the Studio version number: check the exact folder name under `C:\AnypointStudio\plugins`.

---

## 3. Start everything (one PC)

1. Start **Docker Desktop** (the panel can also start it, but it is faster if it is already running).
2. Start the panel:
   ```powershell
   cd panel
   .\start-panel.ps1
   ```
   The browser opens http://localhost:7070. Keep the panel's PowerShell window open.
   Use `.\start-panel.ps1 -Admin` to run it as administrator: then the protected actions run without a UAC prompt.
3. First time only, in the **Demarrage** tab, under "Preparation", click
   **Installer le connecteur HTTP de Camunda (une fois)**.
4. Click **Tout demarrer**. The "Activite" console at the bottom shows each step. The first start takes a few minutes
   (Mockoon download, ESB build). Later starts take about 1 minute.
5. When it ends with "tout est en marche", the header shows **13/13 briques** and **Camunda - P1 v1 - P2 v1**.

What "Tout demarrer" does, in this order:

| Step | Components | Notes |
|---|---|---|
| 1 | PostgreSQL, RabbitMQ, Mailpit | Docker. If a Windows PostgreSQL/RabbitMQ holds the port, the panel stops it (UAC prompt). |
| 2 | 6 services, fake CNAM, Mockoon, DossierSoins, Camunda | in parallel; then deploys processes 1 and 2 and the accounts if missing |
| 3 | ESB Soins + ESB Gestion, Kong | ESB: built with Maven if needed, then started without Studio |

A component that is already running (started by hand, in a terminal or in Studio) is detected by its port and left
as it is.

---

## 4. The Demarrage tab

Each line is a component:

- the dot: green = running, orange = starting or partly running, red = stopped;
- the port chips: green = open;
- **Demarrer / Arreter / Redemarrer**;
- **Journal**: the component's log, refreshed every 3 seconds.

Notes:

- Programs started by the panel write to `panel\logs\<component>.log` and **keep running if you close the panel**.
  When you start the panel again it finds them.
- **Arreter** on a component started outside the panel (a terminal, the SoapUI or Mockoon window, Studio) stops the
  program holding its port. Docker itself is never touched.

Actions under the components. Each machine only shows the actions that fit its role (the list comes from that machine's agent):

| Group | Action | Where | When |
|---|---|---|---|
| Preparation | Demarrer Docker (Docker Desktop, ou le moteur dans WSL 2) / le service Docker | machines with Docker (infra, Kong) | Docker is not running (Windows: Docker Desktop; Linux: systemd, `service`, or `dockerd`) |
| | Appliquer la configuration | machines with services, Kong or Mockoon | writes the `.env` / generated files from the panel's configuration (automatic at each start) |
| | Creer les dossiers DossierSoins et Sage | PC (ESB, DossierSoins) | done automatically at start; manual if needed |
| | Installer le connecteur HTTP de Camunda (une fois) | Camunda machine | first installation |
| | Deployer les processus 1 et 2 + comptes | Camunda machine | after changing a BPMN or a form |
| | Reconstruire et redeployer les ESB (Maven) | PC | after changing a Mule flow |
| | Ouvrir Anypoint Studio | PC | to edit the ESBs |
| | Vider les e-mails de Mailpit | data machine | reset before a demo |
| Administrateur (shield) | Liberer les ports | machine running the infra on Windows | a Windows PostgreSQL or RabbitMQ blocks 5432 / 5672 |
| | Autoriser le panneau (port 7070) depuis Tailscale | Windows machines | once, for phone or remote access |
| | Ouvrir les ports MediLink de cette machine | Windows machines | other machines must reach its ports |
| Diagnostic | Voir les ports utilises | all | who holds which port |
| | Tester les briques de cette machine (HTTP) | all | probes every component of the machine from the machine itself |
| | Etat de la machine / Verifier l'installation | VMs | runs the machine's `status` / `check-install` script |
| | Dernieres requetes Kong / requetes refusees | Kong machine | readable gateway log (last 40 requests / errors 401, 403, 429, 502) |
| | Contenu des bases, files RabbitMQ et e-mails | data machine | rows per table, queue depth, Mailpit mails |
| | Etat de Camunda | Camunda machine | deployed processes, instances, tasks, incidents |
| | Conteneurs Docker | machines with Docker | `docker ps -a` |
| Tests / Resultats | Tester la gateway, Voir les fichiers Sage, Voir les dossiers DossierSoins | PC | tab "Tests & resultats" |
| Maintenance | Mettre a jour le code (git pull) | all | `git pull --ff-only`, then says what to restart |
| | Redemarrer l'agent | VMs | after a pull that changed `panel/` (relaunches the agent with the same configuration) |

Shield actions need administrator rights: if the panel is not administrator, a Windows UAC window appears **on this
PC's screen** and must be accepted there.

---

## 5. Run process 1 (admission and billing)

Tab **Processus 1**.

1. Click a scenario card, then **Demarrer le processus 1**:

   | Scenario | What happens |
   |---|---|
   | IPG-0001 - Nominal | CNAM, rights OK, invoice 1200 DT, CNAM accepts |
   | IPG-0002 - Droits invalides | a "Regulariser les droits" task appears first |
   | IPG-0003 - Facture a controler | STAR insurer, 4500 DT: a "Controler la facture" task appears |
   | IPG-0004 - Rejet CNAM | CNAM rejects: e-mail in Mailpit, "Corriger le rejet CNAM" task, then version 2 is accepted |

2. The instance appears under "Instances en cours". The chips show where it is:
   "Tache" (green) = waiting for a person; "Attend" (orange) = waiting for a message; "En cours" = automatic step.
3. For each task, click **Remplir**: the Camunda form opens in the card, with suggested values (free bed, amount to
   collect, decision...). Change them if you want, then **Terminer la tache**.
4. After "Ouvrir le sejour", the process waits for the discharge. Click **Valider la sortie du patient**.
   If the panel says no medical act has been imported yet, wait a few seconds: the ESB Soins imports the DossierSoins
   CSV in about 5 s. Then click again.
5. The invoice and the CNAM bordereau are created automatically. The CNAM portal (Mockoon) answers by itself in about
   15 s. The **Reponse CNAM : ACCEPTE / REJETE** buttons are only a fallback.
6. Complete **Encaisser la part patient**. The process writes the Sage line and ends: the instance moves to "Terminees".

Card buttons: **Parcours** (every step with its time), **Cockpit** (opens the instance in Camunda Cockpit),
**Annuler l'instance**. An incident shows in red with a **Reessayer** button (fix the cause first, for example start
the stopped component).

---

## 6. Run process 2 (pharmacy restocking)

Tab **Processus 2**.

**Real trigger (recommended).** In the stock table, click **Declencher (-N)** on an article. The panel consumes just
enough stock to go under the threshold. The Stock service publishes `stockSousSeuil` to RabbitMQ, the ESB Soins reads it
and starts process 2 in Camunda. The instance appears a few seconds later.
If the article is already under its threshold, first click **Remettre au-dessus du seuil**.

**Direct start.** The "Demarrage direct (sans RabbitMQ)" form starts the process directly in Camunda.

Then complete the tasks with **Remplir**:

| Task | Variants |
|---|---|
| Valider la commande (pharmacist) | `REFUSEE` ends the process ("Commande annulee") |
| Valider la depense (DAF) | only when the amount is over 2000 DT |
| Receptionner et controler la livraison | enter a received quantity lower than ordered to get the "Traiter l'ecart" task |
| Payer le fournisseur | enter a payment reference |

---

## 7. Tests and results

Tab **Tests & resultats**:

- **Verifier**: calls every component's URL and shows the HTTP code and response time.
- **Gateway Kong**: four probes through Kong (no key 401, unknown key 401, reception 200, pharmacy 403).
- **Tester la gateway (401 / 403 / 200 / 429)**: the full script `gateway\tests\test-gateway.ps1` (53 checks).
- **Facture**: shows an invoice (`FAC-0001`...).
- **Voir les fichiers Sage (CSV)** and **Voir les dossiers DossierSoins**: the files written by the ESBs.

Tab **Liens & comptes**: links to Tasklist, Cockpit, RabbitMQ, Mailpit, Kong Manager, the ESB Soins console, plus the
demo accounts (password = user name: `accueil1`, `medecin1`, `factu1`, `pharma1`, `daf1`; Camunda admin `demo / demo`)
and the Kong API keys.

---

## 8. Use it from a phone (Tailscale)

1. Install Tailscale on the phone and the PC and sign in with the same account.
2. On the PC, tab Demarrage > **Autoriser le panneau (port 7070) depuis Tailscale** (once; UAC prompt on the PC).
3. In the panel's PowerShell window, copy the line `Tailscale : http://100.x.x.x:7070/?token=...` and open it on the
   phone.

The token is saved in the phone's browser. Every request that does not come from the PC itself needs it. The token is
in `panel\.token` (created at first start). To revoke access, delete that file and restart the panel: a new token is
created. "Oublier le jeton" (tab Liens & comptes) removes it from a browser.

On the phone, links to Tasklist, Cockpit, etc. automatically use the PC's address instead of `localhost`.

---

## 9. Several machines (Tailscale)

### 9.1 How it works

Every machine runs its own panel, called the **agent**: it starts, stops and reads the logs of the components on that
machine only. The panel you open in a browser (any machine, or a phone) is the **hub**: it reads the same configuration
file, shows every machine on one page and sends each command to the right agent. Agents talk to each other with the
shared token.

A machine that cannot run the panel (for example the services hosted on Railway) is declared **without an agent**:
the hub only checks its ports. Its components must be started where they run.

Everything is configured in one place:

1. **The panel**: one file, `panel\config\multi.json`, identical on every machine.
2. **The components themselves**: their `.env` files, gateway file and Mockoon callback. You do not edit them: the panel
   writes them from `multi.json` (section 9.5).

### 9.2 Example plan

The deployed plan is in `docs/multi-machine.md` and `docs/reseau.md`; its configuration is the committed file
`panel\config\pc-4vm.json`, identical on every machine:

| Machine (`id`) | Tailscale IP | Components | Agent |
|---|---|---|---|
| `local` (the PC) | 100.106.0.1 | ESB Soins + ESB Gestion, DossierSoins generator | yes |
| `railway` (VM1) | 100.106.0.2 | the 6 services, Kong | yes |
| `vm2` | 100.106.0.3 | PostgreSQL, RabbitMQ, Mailpit | yes |
| `vm3` | 100.106.0.4 | fake CNAM (SoapUI), Mockoon (insurer, CNAM portal, supplier) | yes |
| `vm4` | 100.106.0.5 | Camunda | yes |

The rest of this section explains how to build a plan of your own (`multi.json`); the steps are the same.
Rules:

- the ESB and the DossierSoins generator must stay on the **same** machine (they share a folder);
- every component runs exactly once (one machine in `components`);
- if the services move to a machine that can run the panel, give that machine a `panelUrl` and the hub will start them too.

### 9.3 Prepare each machine

On every machine with an agent:

1. Install and connect **Tailscale**, then note its address: `tailscale ip -4`.
2. Install only the software its components need (section 2.1):

   | Machine | Needs |
   |---|---|
   | PC (`local`) | Node.js, Python + FastAPI/Uvicorn, Anypoint Studio + Maven (section 2.3) |
   | VM1 (`railway`, Linux or Windows) | Node.js, Docker (Kong); Linux `bash deploy/vm1/linux/install-missing.sh`, Windows `deploy\vm1\windows\install-missing.ps1` (as administrator) |
   | VM2 (`vm2`, Linux or Windows) | Node.js, Docker + Compose; Linux `bash deploy/vm2/linux/install.sh`, Windows `deploy\vm2\windows\install-missing.ps1` (as administrator; Windows Server runs Docker in WSL 2: Azure size with nested virtualization, not the B series) |
   | VM3 (`vm3`, Windows) | Node.js, SoapUI 5.10.1, Mockoon CLI; `deploy\vm3\install-missing.ps1` |
   | VM4 (`vm4`, Windows) | Node.js, JDK 17, Camunda Run in `C:\camunda`; `deploy\vm4\install-missing.ps1` |

3. Copy the repository to the machine (git clone or copy). The services need `npm install` only where they run
   (section 2.2).

### 9.4 Write `panel\config\multi.json`

On one machine:

```powershell
cd panel
copy config\multi.example.json config\multi.json
```

Edit it:

| Field | What to put |
|---|---|
| `token` | one long random secret, the same on all machines (for example the content of a `panel\.token`) |
| `defaultMachine` | the id used when `-Machine` is not given |
| `machines[].id`, `label` | name of the machine |
| `machines[].panelUrl` | `http://<Tailscale IP>:7070` (leave it out for a machine without an agent) |
| `machines[].host` | Tailscale IP of a machine **without** an agent |
| `machines[].components` | ids of the components it runs: `infra`, `patient`, `couverture`, `sejour`, `stock`, `facturation`, `commandes`, `cnam`, `mockoon`, `dossiersoins`, `camunda`, `esb`, `gateway` |
| `machines[].infraProfile` | for the machine running `infra`: `all` (PostgreSQL + RabbitMQ + Mailpit), or `pc2`/`pc3` (PostgreSQL only), `pc4` (RabbitMQ + Mailpit only) |
| `machines[].paths` | only if a folder differs on that machine (same keys as section 2.4) |
| `urls` | every component's Tailscale address. The hub calls them, and passes them to Camunda when a process starts |
| `muleArgs` | keep `-M-Denv=local`. Add other `-M-D...` options only to override a value (the ESB's addresses are derived from `urls`) |

Copy this `multi.json` to `panel\config\` on every machine. It is ignored by git (it contains the token).

### 9.5 Component configuration (written by the panel)

You do **not** edit the components' own files. `multi.json` is the only place: the panel reads `urls` and `machines`
and writes everything else, on the machine where each component runs:

| Written file | Keys set from `multi.json` |
|---|---|
| `services\patient-couverture\.env` | `DB_URL` host (the machine running `infra`), `ESB_SOINS_URL`, `PATIENT_SERVICE_URL`, `COUVERTURE_SERVICE_URL`, `ESB_MODE=real` |
| `services\sejour-pharmacie\.env` | `DB_URL` and `RABBITMQ_URL` host, `ESB_SOINS_URL`, `PATIENT_SERVICE_URL`, `SEJOUR_SERVICE_URL`, `STOCK_SERVICE_URL`, `ESB_MODE=real` |
| `services\facturation\.env`, `services\commandes\.env` | `DB_HOST` |
| `gateway\.env` | every `*_URL` (a `localhost` address becomes `host.docker.internal`, because Kong runs in Docker) |
| `panel\generated\portail-mockoon.json` | copy of the CNAM portal mock whose two callbacks point to the ESB Gestion address (the file in `mocks\` is never modified) |
| ESB (command line of the Mule runtime) | `-M-D...` addresses and ports of Camunda, services, partners, RabbitMQ, Mailpit, the process 2 URLs, the Sage folder |

Only the keys listed are changed; the rest of each `.env` is kept (users, passwords, ports).

When it runs: automatically every time a component is started from the panel, and on demand with the action
**Appliquer la configuration** (tab Demarrage, group Preparation). A component that is already running must be
restarted to read the new values.

Two exceptions, outside the panel's control:

- a **machine without an agent** (Railway) is not written to: set its variables in its own hosting settings, with the
  same values;
- `bpmn\config.psd1` only matters if you start process 1 from Tasklist instead of the panel.

To override one value for the ESB, add it to `muleArgs` in `multi.json` (for example `-M-Dcamunda.host=...`): it is
applied last and wins.

### 9.6 Start the agents

On the PC, in a PowerShell window:

```powershell
cd panel
.\start-panel.ps1 -Config config/pc-4vm.json -Machine local
```

On each VM, run its agent script from the repository root (they default to `config/pc-4vm.json`):
`bash deploy/vm1/linux/start-agent.sh`, `bash deploy/vm2/linux/start-agent.sh` (or, if VM1/VM2 are Windows, `powershell -ExecutionPolicy Bypass -File deploy\vm1\windows\start-agent.ps1` / `deploy\vm2\windows\start-agent.ps1`), `powershell -ExecutionPolicy Bypass -File deploy\vm3\start-agent.ps1`,
`powershell -ExecutionPolicy Bypass -File deploy\vm4\start-agent.ps1`. After a `git pull`, the panel actions **Mettre a jour le code** and
**Redemarrer l'agent** (group Maintenance) do the same without logging into the VM. For a custom `multi.json`, pass it with
`-Config config/multi.json` (or `CONFIG=config/multi.json` on Linux).

Then, once per machine, in its panel (tab Demarrage, administrator actions, accept the UAC prompt on that machine):

1. **Autoriser le panneau (port 7070) depuis Tailscale**: lets the hub reach this agent;
2. **Ouvrir les ports MediLink de ce PC**: lets the other machines reach this machine's components;
3. on the Camunda machine only: **Installer le connecteur HTTP de Camunda (une fois)** (done by `install-missing.ps1` on VM4).

### 9.7 Start everything and check

1. Open the panel of any machine (or from a phone, section 8). The Demarrage tab shows one card per machine:
   "agent OK", "injoignable" (agent not started, firewall, or wrong `panelUrl`) or "sans agent".
2. Only for a machine declared without an agent: start its components where they run.
3. Click **Tout demarrer**. The console shows each step prefixed with `[machine/component]`, in this order:
   VM2 infrastructure, then the services (VM1), partners (VM3) and Camunda (VM4, + deployment), then the PC's ESB and Kong (VM1).
4. Tab **Tests & resultats** > **Verifier**: every URL must answer. A red line gives the machine and port to check.
5. Run process 1 and process 2 as in sections 5 and 6. Nothing changes in the use of the panel.

### 9.8 Multi-machine troubleshooting

| Symptom | Fix |
|---|---|
| A machine shows "injoignable" | its panel is not started, or its firewall rule is missing (9.6 step 1), or `panelUrl` has the wrong IP |
| "Jeton du panneau requis" between machines | the `token` differs between the `multi.json` copies: copy the same file everywhere |
| A component is green on its machine but red in **Verifier** | its port is closed to the network: run **Ouvrir les ports MediLink de ce PC** on that machine; check the IP in `urls` |
| Process 1 stops on "Verifier les droits" or "Creer le sejour" (incident) | the service was not restarted after the configuration changed: restart it (or **Appliquer la configuration**, then restart) |
| Process 1 waits forever on "Attendre reponse CNAM" | Mockoon was not restarted after `urls.esbGestion` changed: restart the Mockoon component |
| Process 2 never starts after "Declencher" | RabbitMQ is not on the machine that has `infra` in `components`, or the Stock service / ESB was not restarted after a change |
| Kong returns 502 | wrong address in `urls`, or Kong not restarted after the change |

---

## 10. Stop

- **Tout arreter** stops everything in reverse order (Docker containers are removed, data is kept in the Docker volume).
- Closing the panel window does **not** stop the components. Start the panel again to control them.

---

## 11. Troubleshooting

| Symptom | Cause and fix |
|---|---|
| Infrastructure does not start: port 5432 or 5672 taken | A PostgreSQL or RabbitMQ installed on Windows. Click **Liberer les ports** (accept UAC). |
| A component stays orange then "pas pret" | Click **Journal**: the last lines give the error (wrong path in `config/local.json`, missing `npm install`, missing `.env`...). |
| ESB: "construction Maven ... en echec" | Dependencies not downloaded: open and run the ESB once in Anypoint Studio (section 2.3), or connect to the internet. |
| ESB does not start, or stops after a few seconds | Studio's ESB runtime is still running (same ports). Stop it in Studio, or use only Studio. |
| "Aucun acte importe" when validating the discharge | The ESB Soins has not processed the CSV. Wait 5 s; check **Voir les dossiers DossierSoins** (`entree` must empty itself). If the CSV stays in `entree`, the ESB is down: restart it. |
| Red incident on an instance | Read the message (usually a stopped component), start that component, then **Reessayer**. |
| A service started in a terminal stops answering | A click in a Windows terminal pauses the program. Press Esc in that terminal, or restart the component from the panel (no terminal, no freeze). |
| Kong answers 502 / 503 | The target service is down: check its line in Demarrage. |
| Phone: "Jeton du panneau requis" | Enter the token from `panel\.token`, or open the full link printed in the panel window. |
| Phone cannot reach the panel | Run **Autoriser le panneau depuis Tailscale** on the PC; check Tailscale is connected on both devices. |
| Process 2 does not start after "Declencher" | The ESB (it reads RabbitMQ) or RabbitMQ is down. Check both, then trigger again after **Remettre au-dessus du seuil**. |
| Port 7070 already in use | A panel is already running: use it, or close it first. |

---

## 12. Reference

| Port | Component |
|---|---|
| 7070 | this panel |
| 5432 / 5672, 15672 / 1025, 8025 | PostgreSQL / RabbitMQ / Mailpit |
| 8091 to 8096 | Patient, Couverture, Sejour, Stock, Facturation, Commandes |
| 8101 / 8102, 8103, 8104 / 8105 | fake CNAM / Mockoon (insurer, CNAM portal, supplier) / DossierSoins |
| 8080 | Camunda |
| 8081 / 8082 | ESB Soins / ESB Gestion |
| 8000, 8001, 8002 | Kong proxy, admin, Kong Manager |

| File | Content |
|---|---|
| `panel\config\local.json` | one-PC configuration (paths, URLs) |
| `panel\config\multi.example.json` | multi-machine template |
| `panel\logs\` | logs of the programs started by the panel |
| `panel\.token` | access token for other devices (do not share) |
