# Multi-machine deployment

## Goal

Run the MediLink POC across several machines connected by Tailscale, with both processes
working end to end. First make it work on one laptop, then move one machine's role at a time
and test after each move.

## Responsibilities

| Machine | Planned host | Responsibility | Runs |
|---|---|---|---|
| Laptop | own PC | Integration | ESB Soins (8081), ESB Gestion (8082), DossierSoins file generator (8105), Kong gateway (8000-8002) |
| VM 1 | Azure | Workflow orchestration | Camunda 7 (8080) |
| VM 2 | Azure, Ubuntu 24.04 + Docker | Data and messaging | PostgreSQL (5432), RabbitMQ (5672, 15672), Mailpit (1025, 8025) |
| VM 3 | Railway (Linux) | Business services | Six Node.js services (8091-8096) |
| VM 4 | Azure | External partners | Fake CNAM (8101), insurer (8102), CNAM portal (8103), supplier (8104) |

Status: VM 3 (Railway) runs and is driven by the panel (scripts in `deploy/vm1/`).
VM 2 is next (scripts and steps in `deploy/vm2/`). VM 1 and VM 4 are not created yet.
Note: the folder `deploy/vm1/` is the Railway machine (named before this numbering was used here).

Kong stays on the laptop with the ESBs: it needs Docker, keeps no data, and the laptop must be on anyway
for the ESBs. Its addresses come from `gateway/.env`, written by the panel, so moving it later is a config change.

## Rules

- Machines talk to each other over Tailscale only. No application port is open to the internet.
- Addresses go in configuration files, never in code or flows.
- The file generator stays with ESB Soins because they share a folder.
- No passwords or Tailscale keys in git.
