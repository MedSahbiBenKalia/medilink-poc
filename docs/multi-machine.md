# Multi-machine deployment

## Goal

Run the MediLink POC across several machines connected by Tailscale, with both processes
working end to end. First make it work on one laptop, then move one machine's role at a time
and test after each move.

## Responsibilities

| Machine | Planned host | Responsibility | Runs |
|---|---|---|---|
| Laptop | own PC | Integration | ESB Soins (8081), ESB Gestion (8082), DossierSoins file generator (8105) |
| VM 1 | Azure | Workflow orchestration | Camunda 7 (8080) |
| VM 2 | Azure | Data and messaging | PostgreSQL (5432), RabbitMQ (5672, 15672), Mailpit (1025, 8025) |
| VM 3 | Railway | Business services | Six Node.js services (8091-8096) |
| VM 4 | Azure | External partners | Fake CNAM (8101), insurer (8102), CNAM portal (8103), supplier (8104) |

Hosts are not confirmed yet: check the Azure core limit and that the Railway VM stays running.

## Rules

- Machines talk to each other over Tailscale only. No application port is open to the internet.
- Addresses go in configuration files, never in code or flows.
- The file generator stays with ESB Soins because they share a folder.
- No passwords or Tailscale keys in git.

## Not covered yet

Kong (API gateway, 8000) is in `gateway/`, but no machine is assigned to it yet.
