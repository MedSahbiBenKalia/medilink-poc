// Catalogue des briques MediLink : comment les lancer, sur quels ports, dans quel ordre.
// Tout chemin vient de la configuration (section "paths", modifiable par machine).
'use strict';
const path = require('path');
const { argumentsMule } = require('./appliquer');

const PORTS_INFRA = {
  all: [5432, 5672, 15672, 1025, 8025],
  pc2: [5432],
  pc3: [5432],
  pc4: [5672, 15672, 1025, 8025],
};

// Groupes demarres l'un apres l'autre ; dans un groupe, tout part en parallele.
const ORDRE_DEMARRAGE = [
  ['infra'],
  ['patient', 'couverture', 'sejour', 'stock', 'facturation', 'commandes', 'cnam', 'mockoon', 'dossiersoins', 'camunda'],
  ['esb', 'gateway'],
];

const GROUPES = ['Infrastructure', 'Services', 'Partenaires', 'Workflow', 'ESB', 'Gateway'];

function briques(cfg, machine) {
  const R = cfg.repo;
  const P = { ...cfg.paths, ...(machine && machine.paths ? machine.paths : {}) };
  const svc = (dossier) => path.join(R, 'services', dossier);
  const profil = (machine && machine.infraProfile) || 'all';

  return [
    {
      id: 'infra',
      nom: 'PostgreSQL, RabbitMQ, Mailpit',
      groupe: 'Infrastructure',
      type: 'docker',
      cwd: path.join(R, 'infra'),
      compose: `docker compose --profile ${profil}`,
      ports: PORTS_INFRA[profil] || PORTS_INFRA.all,
      demarrageS: 90,
      note: `Docker, profil "${profil}"`,
    },
    { id: 'patient', nom: 'Service Patient', groupe: 'Services', type: 'process', cwd: svc('patient-couverture'), cmd: 'npm run patient', ports: [8091], demarrageS: 40 },
    { id: 'couverture', nom: 'Service Couverture', groupe: 'Services', type: 'process', cwd: svc('patient-couverture'), cmd: 'npm run couverture', ports: [8092], demarrageS: 40 },
    { id: 'sejour', nom: 'Service Sejour & Actes', groupe: 'Services', type: 'process', cwd: svc('sejour-pharmacie'), cmd: 'npm run sejour', ports: [8093], demarrageS: 40 },
    { id: 'stock', nom: 'Service Stock Pharmacie', groupe: 'Services', type: 'process', cwd: svc('sejour-pharmacie'), cmd: 'npm run stock', ports: [8094], demarrageS: 40 },
    // PORT explicite : sur Railway la variable PORT est deja definie (8080) et dotenv ne l'ecrase pas.
    { id: 'facturation', nom: 'Service Facturation', groupe: 'Services', type: 'process', cwd: svc('facturation'), cmd: 'npm start', env: { PORT: '8095' }, ports: [8095], demarrageS: 40 },
    { id: 'commandes', nom: 'Service Commandes', groupe: 'Services', type: 'process', cwd: svc('commandes'), cmd: 'npm start', env: { PORT: '8096' }, ports: [8096], demarrageS: 40 },
    {
      id: 'cnam',
      nom: 'Faux CNAM SOAP (SoapUI)',
      groupe: 'Partenaires',
      type: 'process',
      cwd: P.soapuiBin,
      // chemins absolus : cmd lance par Node ne cherche pas les programmes dans le dossier courant.
      // Le runner attend "une touche" en lisant son entree : on lui donne un tuyau ouvert et muet
      // (un PowerShell qui dort), sinon il s'arrete aussitot sans clavier.
      cmd: `powershell -NoProfile -Command "Start-Sleep -Seconds 2000000" | "${path.join(P.soapuiBin || '', 'mockservicerunner.bat')}" -m CNAMMockService -p 8101 -a /cnam/droits "${path.join(R, 'mocks', 'MediLink-CNAM-soapui-project.xml')}"`,
      ports: [8101],
      demarrageS: 90,
    },
    {
      id: 'mockoon',
      nom: 'Assureur, Portail CNAM, Fournisseur (Mockoon)',
      groupe: 'Partenaires',
      type: 'process',
      cwd: path.join(R, 'mocks'),
      // le fichier du portail est une copie generee (callback vers l'ESB Gestion de la configuration)
      cmd: `npx --yes @mockoon/cli@9 start --data assureur-rest/assureur-mockoon.json --data "${path.join(cfg.panelDir, 'generated', 'portail-mockoon.json')}" --data fournisseur/fournisseur-mockoon.json`,
      ports: [8102, 8103, 8104],
      demarrageS: 120,
      note: 'Mockoon CLI (telecharge au 1er lancement)',
    },
    {
      id: 'dossiersoins',
      nom: 'Generateur DossierSoins (FastAPI)',
      groupe: 'Partenaires',
      type: 'process',
      cwd: path.join(R, 'mocks', 'dossiersoins', 'api'),
      cmd: 'python -m uvicorn main:app --host 0.0.0.0 --port 8105',
      env: P.dossiersoinsRoot ? { DOSSIERSOINS_ENTREE: path.join(P.dossiersoinsRoot, 'entree') } : {},
      ports: [8105],
      demarrageS: 40,
      dossiers: true,
    },
    {
      id: 'camunda',
      nom: 'Camunda 7 (moteur, Tasklist, Cockpit)',
      groupe: 'Workflow',
      type: 'process',
      cwd: P.camundaRun,
      cmd: `"${path.join(P.camundaRun || '', 'start.bat')}" --webapps --rest`,
      ports: [8080],
      demarrageS: 180,
    },
    {
      id: 'esb',
      nom: 'ESB Soins + ESB Gestion (runtime Mule)',
      groupe: 'ESB',
      type: 'process',
      cwd: P.muleHome ? path.join(P.muleHome, 'bin') : undefined,
      // dossiersoins.racine : meme dossier que le generateur DossierSoins (configuration du panneau)
      cmd: `"${path.join(P.muleHome || '', 'bin', 'mule.bat')}" ${argumentsMule(cfg)} ${cfg.muleArgs}${P.dossiersoinsRoot ? ` -M-Ddossiersoins.racine=${P.dossiersoinsRoot.replace(/\\/g, '/')}` : ''}`,
      ports: [8081, 8082],
      demarrageS: 300,
      dossiers: true,
      applications: ['esb-soins', 'esb-gestion'],
      fichiersJournal: P.muleHome ? [path.join(P.muleHome, 'logs', 'esb-soins.log'), path.join(P.muleHome, 'logs', 'esb-gestion.log')] : [],
      note: 'Applications deployees par Anypoint Studio (ou lancer Studio a la place)',
    },
    {
      id: 'gateway',
      nom: 'API Gateway Kong',
      groupe: 'Gateway',
      type: 'docker',
      cwd: path.join(R, 'gateway'),
      compose: 'docker compose',
      ports: [8000, 8001, 8002],
      demarrageS: 90,
    },
  ];
}

module.exports = { briques, ORDRE_DEMARRAGE, GROUPES, PORTS_INFRA };
