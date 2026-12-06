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
| [`gateway/`](gateway/README.md) | Kong (8000) |
| [`panel/`](panel/README.md) | panneau de pilotage web : tout demarrer et jouer les processus en un clic (PC, multi-PC, telephone) |
| [`docs/`](docs/demo.md) | script de demo, [plan reseau](docs/reseau.md), [deploiement multi-machine](docs/multi-machine.md) |

## Lancer sur un seul PC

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
