# panel/ - Panneau de pilotage MediLink

Une page web pour demarrer toute la POC et jouer les processus 1 et 2 en cliquant, sur un PC ou sur plusieurs
machines reliees par Tailscale, y compris depuis un telephone. Node.js 18+ suffit (aucune dependance npm).

Guide complet (installation, utilisation, telephone, multi-machines, depannage) : [GUIDE.md](GUIDE.md).

## Lancer (1 PC)

```powershell
cd panel
.\start-panel.ps1            # ouvre http://localhost:7070
.\start-panel.ps1 -Admin     # idem en administrateur : plus de fenetre UAC pour les actions protegees
```

Puis onglet **Demarrage** > **Tout demarrer**. L'ordre est gere par le panneau :
infrastructure (Docker) > services, partenaires, Camunda (+ deploiement des processus et des comptes si besoin) > ESB, gateway.

## Ce que fait chaque onglet

| Onglet | Contenu |
|---|---|
| Demarrage | etat de chaque brique (ports), Demarrer / Arreter / Redemarrer / Journal, actions de preparation et d'administration |
| Processus 1 | les 4 scenarios en un clic, chaque instance avec son etape, ses taches (formulaire Camunda affiche dans la page), Valider la sortie, reponse CNAM de secours, parcours, incidents (Reessayer) |
| Processus 2 | stock pharmacie : Declencher (consommation sous le seuil > RabbitMQ > ESB Soins > Camunda) ou demarrage direct, puis les taches |
| Tests & resultats | toutes les URL, sondes de la gateway (401/403/200), test complet de la gateway, factures, fichiers Sage et DossierSoins |
| Liens & comptes | Tasklist, Cockpit, RabbitMQ, Mailpit, Kong Manager..., comptes de demo et cles d'API |

## Comment les briques sont lancees

| Brique | Commande |
|---|---|
| Infrastructure, gateway | `docker compose up -d --wait` (attend que les conteneurs soient "healthy") |
| 6 services | `npm run ...` / `npm start` dans `services/` |
| Faux CNAM | `mockservicerunner.bat` de SoapUI (sans interface graphique) |
| Assureur, portail, fournisseur | Mockoon CLI (`npx @mockoon/cli`, telecharge au premier lancement) |
| DossierSoins | `python -m uvicorn` (ecoute sur 0.0.0.0) |
| Camunda | `C:\camunda\start.bat --webapps --rest` |
| ESB | runtime Mule fourni avec Anypoint Studio, applications construites par Maven (`mvn -o package`) et copiees dans `mule/apps` |

- Les programmes lances par le panneau ecrivent dans `panel/logs/<brique>.log` (bouton **Journal**) et **continuent de tourner
  si le panneau est ferme**. Un panneau relance les retrouve (`panel/logs/<brique>.pid`).
- Une brique lancee a la main (terminal, SoapUI, Mockoon, Studio) est detectee par son port ; **Arreter** arrete le programme
  qui tient ce port (jamais Docker).
- ESB : le panneau passe `-M-Ddossiersoins.racine=<paths.dossiersoinsRoot>` : l'ESB Soins et le generateur DossierSoins
  utilisent toujours le meme dossier. Il desactive aussi `studioCheckerEnabled` dans `mule/conf/mule-agent.yml`
  (sinon ce runtime s'arrete s'il n'est pas lance par Studio). Lancer les ESB depuis Studio **ou** depuis le panneau, pas les deux
  (memes ports). Apres une modification des flux : action **Reconstruire et redeployer les ESB**.

## Actions administrateur

Marquees d'un bouclier : liberer les ports (PostgreSQL / RabbitMQ installes sous Windows), ouvrir le pare-feu
(panneau et briques, pour les adresses Tailscale 100.64.0.0/10 seulement). Si le panneau n'est pas administrateur,
Windows affiche la fenetre UAC **sur le PC** : la valider devant l'ecran (ou lancer `start-panel.ps1 -Admin`).

## Telephone (Tailscale)

1. Tailscale sur le telephone et le PC, meme compte.
2. Onglet Demarrage > **Autoriser le panneau depuis Tailscale** (une fois).
3. Ouvrir l'adresse affichee dans la console du panneau : `http://100.x.x.x:7070/?token=...`.

Hors du PC lui-meme, chaque appel demande le **jeton** (`panel/.token`, cree au premier lancement, ou `token` dans la
configuration). Le jeton est memorise dans le navigateur du telephone.

## Plusieurs machines

1. Copier `config/multi.example.json` en `config/multi.json`, mettre les IP Tailscale, un jeton commun, la repartition
   des briques (`components`) et, si besoin, les chemins propres a une machine (`paths`).
2. Copier le depot (avec ce fichier) sur chaque machine et lancer : `.\start-panel.ps1 -Config config/multi.json -Machine <id>`.
3. Ouvrir le panneau de n'importe quelle machine : il sert de hub (etat de toutes les machines, Tout demarrer dans l'ordre,
   journaux et actions relayes vers la bonne machine).

Une machine sans `panelUrl` (ex. services sur Railway) n'a pas d'agent : le hub teste seulement ses ports sur `host`.
Les adresses des briques elles-memes restent dans leurs fichiers (`services/*/.env`, `esb-*/...config`, `gateway/.env`) ;
pour l'ESB, `muleArgs` permet de les surcharger (`-M-Dcamunda.host=100.x.x.x ...`).

## Fichiers

| Fichier | Role |
|---|---|
| `server.js` | serveur HTTP, securite (jeton), routes |
| `lib/catalogue.js` | les briques : commande, dossier, ports, ordre de demarrage |
| `lib/machine.js` | ce qu'une machine fait sur elle-meme : etat, demarrer/arreter, journaux, actions |
| `lib/hub.js` | vue de toutes les machines, Tout demarrer / Tout arreter |
| `lib/processus.js` | processus 1 et 2 par l'API REST Camunda (instances, formulaires, sortie, CNAM, stock) |
| `lib/runner.js` | lancement des programmes, ports, PowerShell (et elevation administrateur) |
| `public/` | l'interface (HTML, CSS, JS sans dependance) |
| `config/local.json` | 1 PC ; `config/multi.example.json` : modele multi-machines |
