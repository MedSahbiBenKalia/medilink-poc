# MediLink - POC

POC d'integration d'un systeme de clinique : services REST, deux ESB Mule, workflow Camunda,
API Gateway Kong et faux partenaires externes.

Contrat commun (ports, URL, formats, donnees de test) : [`interfaces.md`](interfaces.md).

## Dossiers

| Dossier | Contenu |
|---|---|
| [`infra/`](infra/README.md) | PostgreSQL, RabbitMQ, Mailpit (Docker) |
| [`services/`](services/README.md) | six services Node.js (ports 8091-8096) |
| [`esb-soins/`](esb-soins/README.md), [`esb-gestion/`](esb-gestion/README.md) | applications Mule (8081, 8082) |
| [`bpmn/`](bpmn/README.md) | processus Camunda 1 et 2 (8080) |
| [`mocks/`](mocks/README.md) | CNAM, assureur, portail, fournisseur, generateur DossierSoins |
| [`gateway/`](gateway/README.md) | Kong (8000) : point d'entree des postes, une cle d'API par role |
| [`panel/`](panel/README.md) | panneau de pilotage web : tout demarrer et jouer les processus en un clic (PC, multi-PC, telephone) |
| [`deploy/`](deploy/vm1/README.md) | scripts et tests par machine du deploiement reparti : [VM1](deploy/vm1/README.md) (services + Kong), [VM2](deploy/vm2/README.md) (donnees) : ces deux-la en `linux/` et `windows/`, [VM3](deploy/vm3/README.md) (partenaires), [VM4](deploy/vm4/README.md) (Camunda) |
| [`docs/`](docs/README.md) | [plan reseau reel](docs/reseau.md), [roles par machine](docs/multi-machine.md), script de demo |

## Deux facons de l'executer

| Disposition | Quand | Comment |
|---|---|---|
| **Repartie** (deploiement reel) | demo et validation | PC (ESB, DossierSoins, panneau) + 4 VM reliees par Tailscale : VM1 services et Kong, VM2 donnees, VM3 partenaires, VM4 Camunda. Configuration `panel/config/pc-4vm.json`, plan et adresses dans [`docs/reseau.md`](docs/reseau.md). |
| **Plan B** (un seul PC) | secours, developpement | tout sur le PC avec `panel/config/local.json` (ci-dessous) |

Dans les deux cas le plus simple est le **panneau de pilotage** : `cd panel`, puis
`.\start-panel.ps1 -Config config/local.json` (plan B) ou `.\start-panel.ps1 -Config config/pc-4vm.json -Machine local` (reparti),
onglet **Demarrage** > **Tout demarrer**, puis les onglets **Processus 1** et **Processus 2** ([`panel/README.md`](panel/README.md)).
Chaque machine du plan reparti execute un agent du meme panneau ; ses scripts sont dans `deploy/`.

## Lancer sur un seul PC (a la main)

Prerequis : Docker Desktop, Node.js 20+, JDK 17, Python, Anypoint Studio, Camunda Run 7.24, SoapUI, Mockoon.
Un PostgreSQL ou RabbitMQ installe sur Windows doit etre arrete (voir `infra/README.md`).

1. `infra/` : `copy .env.example .env`, puis `docker compose --profile all up -d`.
2. Services : dans chaque dossier de `services/`, `copy .env.example .env`, `npm install`, puis lancer
   `patient`, `couverture`, `sejour`, `stock` (`npm run ...`), `facturation` et `commandes` (`npm start`).
   Mettre `ESB_MODE=real` dans les deux services Soins.
3. Partenaires : SoapUI (8101), Mockoon (8102-8104), et dans `mocks/dossiersoins/api` :
   `python -m uvicorn main:app --port 8105`.
4. Camunda : installer le connecteur HTTP (`bpmn/README.md`), demarrer, puis dans `bpmn/` :
   `deploy.ps1`, `setup-users.ps1`, `deploy-processus2.ps1`, `setup-users-processus2.ps1`.
5. Anypoint Studio : lancer `esb-soins`, puis `esb-gestion` avec l'argument `-M-Denv=local`.
6. Gateway : dans `gateway/`, `copy .env.local.example .env`, puis `docker compose up -d`.

Au demarrage du processus 1, saisir :

| Champ | Valeur |
|---|---|
| URL Couverture | `http://localhost:8092/couvertures` |
| URL Sejour | `http://localhost:8093` |
| URL ESB Gestion | `http://localhost:8082/esb-gestion` |
| URL DossierSoins | `http://localhost:8105` |
