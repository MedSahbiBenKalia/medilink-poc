# Plan reseau (deploiement reel : PC + 4 VM, reliees par Tailscale)

Configuration de reference : [`panel/config/pc-4vm.json`](../panel/config/pc-4vm.json), **le meme fichier sur toutes les machines**
(chacune lance son agent avec `--machine <id>`). Les adresses ci-dessous sont celles de ce fichier ; elles ne
sont ecrites que la-bas (jamais dans le code ni dans les flux).

L'ancien plan (5 PC physiques, sous-reseau `192.168.1.0/24`, IP fixes, une seule box) n'est plus utilise.
Il reste decrit dans [`interfaces.md`](../interfaces.md) section 1 comme plan de secours historique.

## 1. Vue d'ensemble

```mermaid
flowchart TB
    TS(("Tailscale<br/>100.106.0.0/24<br/>aucun port ouvert sur Internet"))
    TS --- PC["PC - 100.106.0.1 (Windows 10)<br/>agent + panneau 7070<br/>ESB Soins 8081, ESB Gestion 8082<br/>Generateur DossierSoins 8105"]
    TS --- VM1["VM1 Railway - 100.106.0.2 (Linux)<br/>agent 7070<br/>Services 8091-8096<br/>Kong 8000 (proxy), 8001 (admin)"]
    TS --- VM2["VM2 Azure - 100.106.0.3 (Ubuntu 24.04)<br/>agent 7070<br/>PostgreSQL 5432, RabbitMQ 5672/15672<br/>Mailpit 1025/8025"]
    TS --- VM3["VM3 Azure - 100.106.0.4 (Windows Server 2025)<br/>agent 7070<br/>CNAM SOAP 8101<br/>Assureur 8102, Portail CNAM 8103, Fournisseur 8104"]
    TS --- VM4["VM4 Azure - 100.106.0.5 (Windows Server 2025)<br/>agent 7070<br/>Camunda 7 : 8080"]
```

## 2. Les machines

| Machine | id panneau | IP Tailscale | OS / hebergement | Role | Ports |
|---|---|---|---|---|---|
| PC | `local` | `100.106.0.1` | Windows 10, local | Integration + poste de pilotage | 8081 ESB Soins, 8082 ESB Gestion, 8105 DossierSoins, 7070 panneau |
| VM1 | `railway` | `100.106.0.2` | Linux (conteneur Railway, `ssh dev.new`) | Services metier + passerelle | 8091 Patient, 8092 Couverture, 8093 Sejour & Actes, 8094 Stock, 8095 Facturation, 8096 Commandes ; Kong 8000 / 8001 (Manager 8002 sur 127.0.0.1 seulement) |
| VM2 | `vm2` | `100.106.0.3` | Azure `medilink-vm2`, Ubuntu 24.04, B2als_v2 | Donnees et messagerie (Docker, profil `all`) | PostgreSQL 5432 (bases `soins`, `pharmacie`, `gestion`), RabbitMQ 5672 / 15672, Mailpit 1025 / 8025 |
| VM3 | `vm3` | `100.106.0.4` | Azure `medilink-vm3`, Windows Server 2025, B2ls_v2 | Partenaires externes (faux) | CNAM SOAP 8101 (SoapUI), Assureur 8102, Portail CNAM 8103, Fournisseur 8104 (Mockoon) |
| VM4 | `vm4` | `100.106.0.5` | Azure `medilink-vm4`, Windows Server 2025, B2ls_v2 | Orchestration BPMN | Camunda 7 (moteur, Tasklist, Cockpit) 8080 |

Chaque machine a un agent du panneau (port 7070). Le panneau du PC est le « hub » : il voit les 5 machines
et pilote leurs briques (demarrer, arreter, deployer les processus) par l'agent de chacune.
Groupe de ressources Azure : `medilink-rg`, utilisateur `sahbi`. Le RDP ne sert qu'a l'installation initiale.
Les IP Tailscale sont fixees dans la console d'administration (Edit machine IPv4) et la **cle n'expire pas** (Disable key expiry).

## 3. Qui parle a qui

Conformement a `interfaces.md` section 8 et a la tache 10 : **Kong est le point d'entree des postes de travail**
(une cle d'API par role simule le Service Habilitation). Les echanges entre briques (Camunda, ESB, services) restent
directs, avec les URL de `interfaces.md` section 1.

```mermaid
flowchart LR
    U["Postes (panneau du PC, Postman)<br/>cle d'API du role"] -->|/api/...| K["Kong<br/>VM1 :8000"]
    K -->|/api/patients ... /api/commandes| S["Services<br/>VM1 8091-8096"]
    K -->|/api/workflow| CAM["Camunda<br/>VM4 :8080"]
    K -->|/api/esb-soins, /api/esb-gestion| E["ESB Soins / Gestion<br/>PC 8081 / 8082"]
    CAM -->|http-connector| S
    CAM -->|http-connector| E
    CAM -->|http-connector| DS["DossierSoins<br/>PC :8105"]
    S -->|JDBC| PG[("PostgreSQL<br/>VM2 :5432")]
    S -->|stock.sous-seuil| MQ["RabbitMQ<br/>VM2 :5672"]
    MQ --> ES["ESB Soins<br/>PC :8081"]
    ES -->|message / demarrage| CAM
    ES --> S
    ES --> P["Partenaires<br/>VM3 8101-8104"]
    E --> P
    P -->|callback portail CNAM| E
```

| Trafic | Chemin | Pourquoi |
|---|---|---|
| Actions metier du panneau (demarrer un processus, terminer une tache, sortie du patient, stock, facture) | **par Kong**, cle du role (`cle-accueil`, `cle-soins`, `cle-facturation`, `cle-pharmacie` ; `cle-admin` pour la validation DAF) | le panneau joue les postes |
| Supervision du panneau (liste des instances, historique, relance, annulation) | direct vers Camunda | console d'administration ; evite la limite de 5 req/s d'un role |
| Declencheurs techniques du panneau (consommation / reception de stock, reponse du portail CNAM) | direct | simulent un systeme exterieur ; pas de route Kong |
| Camunda vers services et ESB (http-connector) | direct, URL passees au demarrage | tache 8 / `interfaces.md` section 9 |
| ESB vers services, Camunda, partenaires, RabbitMQ | direct | integration interne a l'ESB |
| Services vers PostgreSQL et RabbitMQ | direct | infrastructure |
| Tasklist et Cockpit | navigateur vers Camunda :8080 | applications web de Camunda |

Active par `"viaGateway": true` dans `pc-4vm.json` (sans ce drapeau, le panneau appelle tout directement).
Kong applique la cle (401 sans cle), les roles (403) et la limite de debit 5 req/s par role (429).
Fichiers : le generateur DossierSoins et l'ESB Soins partagent `~/medilink/dossiersoins/entree` (d'ou leur place commune sur le PC) ;
l'export Sage de l'ESB Gestion est ecrit dans `C:/medilink/sage/import` (PC).

Routes Kong (10) : `/api/patients`, `/api/couvertures`, `/api/sejours`, `/api/lits`, `/api/stocks`, `/api/factures`, `/api/commandes`,
`/api/workflow`, `/api/esb-soins`, `/api/esb-gestion`. Details et roles : [`gateway/README.md`](../gateway/README.md)
et [`interfaces.md`](../interfaces.md) section 8.

## 4. Pare-feu

| Machine | Regle | Cree par |
|---|---|---|
| PC | ports 8081, 8082, 8105 et 7070, depuis la plage Tailscale | panneau : boutons « Ouvrir les ports MediLink de ce PC » et « Autoriser le panneau (port 7070) depuis Tailscale » (administrateur) |
| VM1 | aucune (conteneur Railway) | - |
| VM2 | aucune regle creee par les scripts ; on y accede par Tailscale, et seul l'acces d'installation (SSH) est ouvert cote Azure | - |
| VM3 | `MediLink VM3 (Tailscale)` : 8101-8104 et 7070 | `deploy/vm3/install-missing.ps1` |
| VM4 | `MediLink VM4 (Tailscale)` : 8080 et 7070 | `deploy/vm4/install-missing.ps1` |

Les regles Windows n'autorisent que la source `100.64.0.0/10` (Tailscale). Aucun port applicatif n'est expose sur Internet.

## 5. Demarrer (ordre)

Depuis l'onglet « Demarrage » du panneau du PC (`panel\start-panel.ps1 -Config config/pc-4vm.json -Machine local`), « Tout demarrer » respecte l'ordre :
infrastructure (VM2) → services (VM1) et partenaires (VM3) → Camunda (VM4) + deploiement des processus → ESB et DossierSoins (PC) → Kong (VM1).
Chaque machine peut aussi etre geree par ses scripts (`deploy/vm1` a `deploy/vm4`, documentes dans leur `README.md`).

Apres un redemarrage d'une VM : relancer son agent (`start-agent`), puis ses briques. Les conteneurs Docker (VM2, Kong) ne redemarrent pas seuls.

## 6. Tests de connexion (depuis le PC)

| Machine | Commande | Verifie |
|---|---|---|
| VM1 | `deploy\tests\vm1\test-services.ps1` | les 6 services (`-Ecriture -Sejour -Esb` pour les ecritures) |
| VM1 | `deploy\tests\vm1\test-gateway.ps1` | Kong : API d'admin (10 services, 10 routes, 5 consommateurs), matrice 401/403, corps identique via Kong, 429 en rafale |
| VM2 | `deploy\tests\vm2\test-data.ps1` | ports, 3 bases et leurs tables, API RabbitMQ, API Mailpit |
| VM3 | `deploy\tests\vm3\test-partners.ps1` | SOAP CNAM, assureur, fournisseur, portail (`-Ecriture` : bordereau et callback vers l'ESB Gestion) |
| VM4 | `deploy\tests\vm4\test-camunda.ps1` | moteur, webapps, 2 processus + 6 formulaires, comptes, chemin Camunda via Kong |

Chaque ligne affiche `[OK]`, `[KO]` ou `[AVERT]` (code de sortie 1 s'il y a un KO). Un `[AVERT]` signale une brique eteinte.
Sur le PC, le bouton « Voir les ports utilises » et `deploy\vmN\ports` (ou `status`) donnent l'etat local de chaque machine.

## 7. Verifie de bout en bout

Sur la disposition finale (PC + VM1 a VM4, tout par les adresses Tailscale), les deux processus ont ete joues depuis le panneau
dans leur scenario nominal : processus 1 (IPG-0001 : droits CNAM, sejour, sortie, facture, bordereau, reponse du portail, encaissement)
et processus 2 (PARA500 : seuil franchi, evenement RabbitMQ, ESB Soins, validation, commande au fournisseur, reception, paiement).
Ces executions ont eu lieu **avec les appels du panneau directs aux services** ; le passage des actions du panneau par Kong
(`viaGateway`, cle du role) est code et verifie contre un faux Kong, mais reste a rejouer sur les vraies machines
(panneau du PC redemarre avec la configuration a jour). Premiere vraie preuve a obtenir : Kong (VM1) vers l'ESB Gestion et Camunda (VM4).

## Pieges connus

- **Tailscale sur la VM1 (Railway)** demarre en mode « userspace » (pas d'interface `tailscale0`) : les programmes ne joignent pas les `100.x`.
  Relancer `tailscaled` avec `--tun=tailscale0` ; ne survit pas a un redemarrage de la VM (voir `deploy/docs/railway-troubleshooting.md`).
- **Port 8000 pris sur la VM1** par un processus Python errant : le liberer avant de demarrer Kong.
- **Kong qui joint un upstream arrete** : reponse 502 apres ~12 s (Kong retente).
- **Cle Tailscale expiree** : une VM sort du reseau au bout de 180 jours si la cle n'est pas desactivee.
- **VM Azure arretee** : les conteneurs (VM2, Kong) et les agents Windows ne repartent pas seuls ; relancer `start-agent` puis les briques.
- **PostgreSQL ou RabbitMQ installes sur Windows (PC)** : s'ils occupent 5432 / 5672 / 15672, utiliser le bouton « Liberer les ports » du panneau
  (administrateur) ou `Stop-Service` ; les bases tournent sur la VM2, pas sur le PC.
- **Runtime Mule** : Anypoint Studio et son « Studio Checker » peuvent arreter un Mule lance par le panneau ; des processus Mule/Java orphelins
  peuvent tenir 8081/8082 (« Liberer les ports »).
- **Docker Desktop (PC)** : n'est plus necessaire pour la disposition finale (Kong tourne sur la VM1) ; il ne sert que pour les configurations a une machine.
