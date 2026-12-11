# Multi-machine deployment

## Goal

Run the MediLink POC across several machines connected by Tailscale, with both processes working end to end.
The work was done one machine at a time (PC only, then Railway, then the data VM, the partner VM, Kong on Railway,
and finally Camunda on its own VM), testing after each move. Final result: **the PC plus four VMs**, all driven by
the same control panel configuration, `panel/config/pc-4vm.json`.

Addresses, ports, who talks to whom and firewall rules: [`reseau.md`](reseau.md).

## Responsibilities (final layout)

| Machine | Id in the panel | Tailscale | Host | Responsibility | Runs |
|---|---|---|---|---|---|
| PC | `local` | `100.106.0.1` | own Windows PC | Integration and control | ESB Soins (8081), ESB Gestion (8082), DossierSoins generator (8105), the panel (7070) |
| VM1 | `railway` | `100.106.0.2` | Railway (Linux container) | Business services and gateway | Six Node.js services (8091-8096), Kong (8000 proxy, 8001 admin) |
| VM2 | `vm2` | `100.106.0.3` | Azure, Ubuntu 24.04 + Docker | Data and messaging | PostgreSQL (5432), RabbitMQ (5672, 15672), Mailpit (1025, 8025) |
| VM3 | `vm3` | `100.106.0.4` | Azure, Windows Server 2025 | External partners (fake) | CNAM SOAP (8101), insurer (8102), CNAM portal (8103), supplier (8104) |
| VM4 | `vm4` | `100.106.0.5` | Azure, Windows Server 2025 | Workflow | Camunda 7 (8080) |

Scripts per machine are in `deploy/vm1/` (Railway) and `deploy/vm2/` (each with a `linux/` and a `windows/` folder: the panel picks the one of the machine's OS), `deploy/vm3/`, `deploy/vm3/` and `deploy/vm4/`; their PC-side tests are in
`deploy/tests/vmN/`. Every machine runs a panel **agent**; the panel on the PC is the hub (see `panel/GUIDE.md`, section 9).

## What goes through Kong

Kong is the entry point of the **workstations** (`interfaces.md` section 8): one API key per role (`accueil`, `soins`,
`facturation`, `pharmacie`, `admin`), 401 without a key, 403 for a role without access, 429 above 5 requests per second.
In the final layout the panel on the PC plays the workstations: each business action (start a process, complete a task,
validate the discharge, read the stock or an invoice) goes through `http://100.106.0.2:8000/api/...` with the key of the
role that would do it (`viaGateway: true` in `pc-4vm.json`).

Calls between components stay direct, with the URLs of `interfaces.md` section 1: Camunda's HTTP connectors to the
services and ESBs, the ESBs to the services, Camunda and the partners, the services to PostgreSQL and RabbitMQ.
Routing them through Kong was tried and reverted: it required the admin key everywhere and extra routes, and the
specification only asks for the 10 routes to Camunda, the services and the ESBs.

## Plan B (everything on the PC)

`panel/config/local.json` runs the 13 components on the PC (Docker for the infrastructure and Kong). It was run end to end
with both processes and all their scenarios. The panel calls the services directly in that layout.

## Rules

- Machines talk to each other over Tailscale only. No application port is open to the internet.
- Addresses go in configuration files (`panel/config/*.json`, then the `.env` files the panel writes), never in code or flows.
- The file generator stays with ESB Soins because they share a folder.
- The same configuration file is used on every machine (each agent starts with `--machine <id>`).
- No passwords or Tailscale keys in git (the panel token is in the git-ignored `panel/.token`).

## What is verified

Both processes were played from the panel on this layout: process 1 (nominal, invalid rights with regularisation, invoice to
control, CNAM rejection then acceptance of version 2) and process 2 (nominal through RabbitMQ and the ESB Soins, delivery gap,
pharmacist refusal, DAF validation above 2000 DT). Per-VM tests: `test-services`, `test-gateway`, `test-data`,
`test-partners`, `test-camunda` (see `deploy/tests/`); the gateway test gives 53 OK, 0 KO.
