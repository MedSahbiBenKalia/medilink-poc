// API "machine" : ce que CE PC sait faire sur lui-meme (etat, demarrer, arreter, journaux, actions).
// Le hub appelle cette API directement pour sa propre machine, et par HTTP pour les autres.
'use strict';
const fs = require('fs');
const path = require('path');
const R = require('./runner');
const { appliquerConfig, preparerMockoonPortail } = require('./appliquer');
const { briques } = require('./catalogue');
const { spawn } = require('child_process');
const { ErreurApi, httpJson, creerJob, lireJob, listeJobs, pause } = require('./util');

function lireFin(fichier, octets = 48 * 1024) {
  if (!fs.existsSync(fichier)) return [`(fichier absent : ${fichier})`];
  const taille = fs.statSync(fichier).size;
  const fd = fs.openSync(fichier, 'r');
  const tampon = Buffer.alloc(Math.min(octets, taille));
  fs.readSync(fd, tampon, 0, tampon.length, taille - tampon.length);
  fs.closeSync(fd);
  const lignes = tampon.toString('utf8').split(/\r?\n/);
  if (taille > octets) lignes.shift();
  return lignes.filter((l) => l.trim() !== '');
}

module.exports = function creerMachine(cfg) {
  const machine = cfg.self;
  // Windows Server : deploy/*/windows/install-missing.ps1 installe une commande "docker.cmd" (moteur Docker dans WSL 2) dans ce
  // dossier et l'ajoute au PATH de la machine ; un agent lance avant l'installation ne la voit pas : on l'ajoute ici.
  const dossierDockerWsl = path.join(process.env.ProgramData || 'C:\\ProgramData', 'MediLink', 'bin');
  if (R.WINDOWS && fs.existsSync(path.join(dossierDockerWsl, 'docker.cmd')) && !String(process.env.PATH || '').toLowerCase().includes(dossierDockerWsl.toLowerCase())) {
    process.env.PATH = `${process.env.PATH};${dossierDockerWsl}`;
  }
  const toutes = briques(cfg, machine);
  const miennes = toutes.filter((b) => (machine.components || []).includes(b.id));
  const parId = (id) => {
    const b = miennes.find((x) => x.id === id);
    if (!b) throw new ErreurApi(404, `Brique "${id}" non geree par la machine ${machine.id}`);
    return b;
  };

  // ------------------------------------------------------------ dossiers partages (DossierSoins, Sage)
  function creerDossiers(log) {
    const cibles = [];
    if (cfg.paths.dossiersoinsRoot) for (const s of ['entree', 'traite', 'erreur']) cibles.push(path.join(cfg.paths.dossiersoinsRoot, s));
    if (cfg.paths.sageDir) cibles.push(cfg.paths.sageDir);
    for (const d of cibles) {
      if (!fs.existsSync(d)) {
        fs.mkdirSync(d, { recursive: true });
        log(`   dossier cree : ${d}`);
      }
    }
  }

  // Ecrit les .env / la config des briques de CETTE machine a partir de la configuration du panneau.
  function ecrireConfiguration(log, silencieux) {
    const modifies = appliquerConfig(cfg, machine, log);
    for (const l of modifies) log(`   configuration mise a jour : ${l}`);
    if (!silencieux && modifies.length === 0) log('Les fichiers de configuration sont deja a jour.');
    return modifies.length;
  }

  // ------------------------------------------------------------ Docker
  async function assurerDocker(log) {
    const docker = path.join(process.env.ProgramFiles || 'C:\\Program Files', 'Docker', 'Docker', 'Docker Desktop.exe');
    const outilsDocker = path.join(cfg.repo, 'deploy', 'lib', 'windows-commun.ps1');
    // Windows Server (pas de Docker Desktop) : le moteur vit dans une distribution WSL 2 que Windows arrete des qu'aucun
    // programme ne la tient ouverte (les conteneurs s'arretent alors proprement, "Exited (0)"). On passe donc TOUJOURS par le
    // script, meme si docker repond deja : il (re)lance le processus qui maintient la distribution allumee.
    const moteurWsl = R.WINDOWS && !fs.existsSync(docker) && fs.existsSync(outilsDocker);
    const test = await R.executer('docker info --format "{{.ServerVersion}}"', { delaiMs: 30000 });
    if (test.code === 0 && !moteurWsl) return true;
    if (!R.WINDOWS) return demarrerDockerLinux(log);
    if (moteurWsl) {
      if (test.code !== 0) log('   Docker ne repond pas : demarrage du moteur Docker (WSL 2)...');
      const r = await R.powershell(`& '${outilsDocker}' -ActionDocker Demarrer`, { cwd: cfg.repo, log: (l) => log(`   ${l}`), delaiMs: 6 * 60 * 1000 });
      if (r.code !== 0) throw new Error('le moteur Docker (WSL 2) ne demarre pas (deploy\\vmN\\windows\\install-missing.ps1 a-t-il ete lance ?)');
      return true;
    }
    log('   Docker ne repond pas : lancement de Docker Desktop...');
    await R.powershell(`Start-Process "$env:ProgramFiles\\Docker\\Docker\\Docker Desktop.exe"`);
    for (let i = 0; i < 60; i++) {
      await pause(3000);
      const r = await R.executer('docker info --format "{{.ServerVersion}}"', { delaiMs: 20000 });
      if (r.code === 0) {
        log(`   Docker pret apres ${(i + 1) * 3} s`);
        return true;
      }
    }
    throw new Error('Docker Desktop ne repond toujours pas apres 3 minutes');
  }

  // Linux : service systemd, sinon "service docker start", sinon dockerd lance a la main (conteneur sans systemd, ex. Railway)
  async function demarrerDockerLinux(log) {
    const sudo = process.getuid && process.getuid() === 0 ? '' : 'sudo -n ';
    log('   Docker ne repond pas : demarrage du service Docker...');
    let r = await R.executer(`${sudo}systemctl start docker`, { delaiMs: 60000 });
    if (r.code !== 0) r = await R.executer(`${sudo}service docker start`, { delaiMs: 60000 });
    if (r.code !== 0) {
      fs.mkdirSync(path.join(cfg.panelDir, 'logs'), { recursive: true });
      const journal = path.join(cfg.panelDir, 'logs', 'dockerd.log');
      log(`   pas de service : lancement direct de dockerd (journal : ${journal})`);
      const sortie = fs.openSync(journal, 'a');
      spawn(`${sudo}dockerd`, [], { shell: true, detached: true, stdio: ['ignore', sortie, sortie] }).unref();
    }
    for (let i = 0; i < 30; i++) {
      await pause(2000);
      const t = await R.executer('docker info --format "{{.ServerVersion}}"', { delaiMs: 20000 });
      if (t.code === 0) {
        log(`   Docker pret apres ${(i + 1) * 2} s`);
        return true;
      }
    }
    throw new Error('Docker ne demarre pas sur cette machine (voir panel/logs/dockerd.log)');
  }

  // Ports de l'infra occupes par un PostgreSQL/RabbitMQ installe sous Windows ?
  async function conflitsInfra(brique, log) {
    const proprietaires = await R.proprietairesPorts(brique.ports);
    const genants = proprietaires.filter((p) => !R.INTOUCHABLES.test(p.nom));
    if (genants.length === 0) return;
    for (const g of genants) log(`   port ${g.port} deja pris par ${g.nom} (PID ${g.pid})`);
    // Linux (VM2 Azure) : pas de liberation automatique, on laisse docker compose signaler le conflit.
    if (!R.WINDOWS) return;
    log('   => liberation des ports (arret des services Windows PostgreSQL / RabbitMQ)');
    await R.powershellAdmin(SCRIPTS.libererPorts, { log });
  }

  // Le runtime Mule fourni avec Anypoint Studio s'arrete tout seul s'il n'a pas ete lance par Studio
  // ("Studio Checker"). Pour le lancer depuis le panneau, on desactive ce controle dans conf/mule-agent.yml
  // (Studio le reecrit a son prochain lancement du runtime ; lancer depuis Studio fonctionne toujours).
  function autoriserMuleSansStudio(log) {
    const fichier = path.join(cfg.paths.muleHome || '', 'conf', 'mule-agent.yml');
    if (!fs.existsSync(fichier)) return;
    const contenu = fs.readFileSync(fichier, 'utf8');
    if (!/studioCheckerEnabled:\s*true/.test(contenu)) return;
    fs.writeFileSync(fichier, contenu.replace(/studioCheckerEnabled:\s*true/, 'studioCheckerEnabled: false'));
    log(`   ${fichier} : studioCheckerEnabled passe a false (sinon le runtime s'arrete hors de Studio)`);
  }

  // Construit (Maven, hors ligne) et copie les applications ESB dans le runtime Mule.
  // forcer = false : seulement si l'application n'est pas deja dans mule/apps.
  async function deployerApplicationsMule(b, log, forcer) {
    const apps = path.join(cfg.paths.muleHome || '', 'apps');
    if (!fs.existsSync(apps)) throw new Error(`dossier introuvable : ${apps} (corriger paths.muleHome)`);
    for (const nom of b.applications || []) {
      const deploye = fs.existsSync(path.join(apps, `${nom}.jar`)) || fs.existsSync(path.join(apps, `${nom}-anchor.txt`)) || fs.existsSync(path.join(apps, nom));
      if (deploye && !forcer) continue;
      const projet = path.join(cfg.repo, nom);
      const cible = path.join(projet, 'target');
      let jar = fs.existsSync(cible) ? fs.readdirSync(cible).find((f) => f.endsWith('-mule-application.jar')) : null;
      if (!jar || forcer) {
        log(`   construction de ${nom} (mvn -o package, environ 1 min)...`);
        const r = await R.executer('mvn -o -q package -DskipTests -DskipMunitTests', { cwd: projet, log: (l) => log(`   | ${l}`), delaiMs: 10 * 60 * 1000 });
        if (r.code !== 0) throw new Error(`construction Maven de ${nom} en echec (sans reseau, ouvrir le projet une fois dans Anypoint Studio pour telecharger les dependances)`);
        jar = fs.readdirSync(cible).find((f) => f.endsWith('-mule-application.jar'));
      }
      fs.copyFileSync(path.join(cible, jar), path.join(apps, `${nom}.jar`));
      log(`   ${nom} deploye dans ${apps}`);
    }
  }

  // ------------------------------------------------------------ etat
  async function etat() {
    const resultat = [];
    for (const b of miennes) {
      const ports = await Promise.all(b.ports.map(async (p) => ({ port: p, ouvert: await R.portLocalOuvert(p) })));
      const gere = R.etatGere(b.id);
      const nbOuverts = ports.filter((p) => p.ouvert).length;
      resultat.push({
        id: b.id,
        nom: b.nom,
        groupe: b.groupe,
        type: b.type,
        note: b.note || null,
        ports,
        etat: nbOuverts === b.ports.length ? 'marche' : nbOuverts > 0 ? 'partiel' : gere && gere.actif ? 'demarrage' : 'arret',
        gere: gere && gere.actif ? { pid: gere.pid, debut: gere.debut } : null,
        dernierCode: gere && !gere.actif ? gere.code : null,
      });
    }
    return { machine: machine.id, nom: machine.label || machine.id, admin: await R.estAdmin(), plateforme: process.platform, briques: resultat };
  }

  // ------------------------------------------------------------ demarrer / arreter
  async function demarrer(b, log) {
    const ouverts = await Promise.all(b.ports.map((p) => R.portLocalOuvert(p)));
    if (ouverts.every(Boolean)) {
      log(`${b.nom} : deja en marche (port ${b.ports.join(', ')})`);
      return true;
    }
    if (b.dossiers) creerDossiers(log);
    ecrireConfiguration(log, true);
    if (b.id === 'mockoon') {
      const m = preparerMockoonPortail(cfg);
      log(`   callback du portail CNAM : ${m.uri}`);
    }
    if (b.type === 'docker') {
      await assurerDocker(log);
      if (b.id === 'infra') await conflitsInfra(b, log);
      // --wait : attend que les conteneurs soient "healthy" (le port Docker s'ouvre avant que le service reponde)
      const commande = `${b.compose} up -d --wait --wait-timeout ${b.demarrageS}`;
      log(`$ ${commande}`);
      const r = await R.executer(commande, { cwd: b.cwd, log, delaiMs: 15 * 60 * 1000 });
      if (r.code !== 0) throw new Error(`docker compose a echoue (code ${r.code})`);
    } else {
      if (ouverts.some(Boolean)) {
        log(`${b.nom} : une partie des ports est deja prise (lance hors du panneau ?). Arreter d'abord.`);
        return false;
      }
      if (!b.cwd || !fs.existsSync(b.cwd)) throw new Error(`dossier introuvable : ${b.cwd} (corriger "paths" dans la configuration)`);
      if (b.id === 'esb') {
        autoriserMuleSansStudio(log);
        await deployerApplicationsMule(b, log, false);
      }
      R.demarrerGere(b.id, b.cmd, { cwd: b.cwd, env: b.env });
      log(`$ ${b.cmd}`);
    }
    log(`   attente du port ${b.ports.join(', ')} (max ${b.demarrageS} s)`);
    if (b.type === 'process') setTimeout(() => R.memoriserDescendants(b.id).catch(() => {}), 4000);
    const ok = await R.attendrePorts(b.ports, b.demarrageS, log, b.type === 'process' ? b.id : null);
    if (b.type === 'process') await R.memoriserDescendants(b.id).catch(() => {});
    if (ok) {
      log(`${b.nom} : en marche`);
      return true;
    }
    log(`${b.nom} : pas pret apres ${b.demarrageS} s. Dernieres lignes du journal :`);
    for (const l of (R.journalGere(b.id) || []).slice(-15)) log(`   | ${l}`);
    return false;
  }

  async function arreter(b, log) {
    if (b.type === 'docker') {
      log(`$ ${b.compose} down`);
      const r = await R.executer(`${b.compose} down`, { cwd: b.cwd, log, delaiMs: 5 * 60 * 1000 });
      return r.code === 0;
    }
    if (await R.arreterGere(b.id)) log(`${b.nom} : programme du panneau arrete`);
    await pause(800);
    const encore = await Promise.all(b.ports.map((p) => R.portLocalOuvert(p)));
    if (encore.some(Boolean)) {
      log(`${b.nom} : lance hors du panneau, arret du programme qui tient le port`);
      await R.libererPorts(b.ports.filter((p, i) => encore[i]), log);
    }
    for (let i = 0; i < 15; i++) {
      const restants = await Promise.all(b.ports.map((p) => R.portLocalOuvert(p)));
      if (!restants.some(Boolean)) {
        log(`${b.nom} : arrete`);
        return true;
      }
      await pause(1000);
    }
    log(`${b.nom} : un port est toujours ouvert`);
    return false;
  }

  async function journal(b) {
    const geres = R.journalGere(b.id);
    if (geres && (R.etatGere(b.id) || {}).actif) return { source: 'Programme lance par le panneau', lignes: geres.slice(-400) };
    if (b.type === 'docker') {
      const r = await R.executer(`${b.compose} logs --tail 150 --no-color`, { cwd: b.cwd, delaiMs: 30000 });
      return { source: `${b.compose} logs`, lignes: r.lignes };
    }
    if (b.fichiersJournal && b.fichiersJournal.length) {
      const lignes = [];
      for (const f of b.fichiersJournal) lignes.push(`===== ${f}`, ...lireFin(f).slice(-150));
      return { source: 'Fichiers journaux Mule', lignes };
    }
    if (geres) return { source: `Fichier panel/logs/${b.id}.log (dernier lancement par le panneau)`, lignes: geres.slice(-400) };
    return { source: 'Lance hors du panneau', lignes: ["Ce programme n'a pas ete lance par le panneau : son journal est dans sa propre fenetre.", 'Arreter puis demarrer depuis le panneau pour suivre son journal ici.'] };
  }

  // ------------------------------------------------------------ actions ponctuelles
  const SCRIPTS = {
    libererPorts:
      `$s = Get-Service | Where-Object { $_.Name -match 'postgres|rabbit' -and $_.Status -eq 'Running' }\n` +
      `if (-not $s) { 'Aucun service Windows PostgreSQL/RabbitMQ en marche.' }\n` +
      `foreach ($x in $s) { Stop-Service -Name $x.Name -Force; Set-Service -Name $x.Name -StartupType Manual; "Service arrete (demarrage passe en Manuel) : $($x.Name)" }\n` +
      `Start-Sleep 2\n` +
      `Get-NetTCPConnection -State Listen -LocalPort 5432,5672,15672 -ErrorAction SilentlyContinue | ForEach-Object { $p = Get-Process -Id $_.OwningProcess -ErrorAction SilentlyContinue; ` +
      `if ($p -and $p.ProcessName -notmatch '^(com\\.docker|vpnkit|wslrelay|wsl|docker|svchost|System)') { Stop-Process -Id $p.Id -Force; "Processus arrete : $($p.ProcessName) (port $($_.LocalPort))" } }\n` +
      `'Ports 5432 / 5672 / 15672 : liberes (hors Docker).'`,
  };

  const portsMachine = [...new Set(miennes.flatMap((b) => b.ports))].sort((a, b) => a - b);
  const aBrique = (id) => miennes.some((b) => b.id === id);
  const aUneBrique = (...ids) => ids.some(aBrique);
  // Le PC de pilotage est la premiere machine de la configuration ; les autres sont des VM gerees par agent.
  const poste = cfg.machines[0].id === machine.id;
  const dossierVm = { railway: 'vm1', vm2: 'vm2', vm3: 'vm3', vm4: 'vm4' }[machine.id];
  // VM1 et VM2 ont un dossier par systeme (deploy/vm1/linux, deploy/vm1/windows...) : le panneau prend celui de CETTE machine.
  // VM3 et VM4 sont toujours Windows : leurs scripts sont directement dans deploy/vm3, deploy/vm4.
  const dossierParOs = dossierVm === 'vm1' || dossierVm === 'vm2' ? [R.WINDOWS ? 'windows' : 'linux'] : [];
  const scriptVm = (nom) => (dossierVm ? path.join(cfg.repo, 'deploy', dossierVm, ...dossierParOs, nom + (R.WINDOWS ? '.ps1' : '.sh')) : null);
  const aScript = (nom) => !!scriptVm(nom) && fs.existsSync(scriptVm(nom));
  const lancerScript = async (nom, log, args = '') => {
    const f = scriptVm(nom);
    const r = R.WINDOWS ? await R.powershell(`& '${f}' ${args}`, { cwd: cfg.repo, log }) : await R.executer(`bash '${f}' ${args}`, { cwd: cfg.repo, log });
    return r.code === 0;
  };
  const baseLocale = (port, chemin) => `http://127.0.0.1:${port}${chemin}`;
  const sonde = async (port, chemin, nom, log) => {
    const debut = Date.now();
    const r = await httpJson('GET', baseLocale(port, chemin), undefined, { delaiMs: 6000 });
    const ms = Date.now() - debut;
    if (r.status > 0) log(`[OK]  ${String(port).padEnd(6)} ${nom.padEnd(44)} HTTP ${r.status} (${ms} ms)`);
    else log(`[KO]  ${String(port).padEnd(6)} ${nom.padEnd(44)} ne repond pas : ${r.error || 'aucune reponse'}`);
    return r.status > 0;
  };
  // Pages de controle de chaque brique, interrogees depuis la machine elle-meme
  const SONDES_BRIQUES = {
    patient: [[8091, '/patients/IPG-0001']],
    couverture: [[8092, '/couvertures/IPG-0001']],
    sejour: [[8093, '/lits/libres']],
    stock: [[8094, '/stocks']],
    facturation: [[8095, '/health']],
    commandes: [[8096, '/health']],
    cnam: [[8101, '/cnam/droits?wsdl']],
    mockoon: [[8102, '/'], [8103, '/'], [8104, '/']],
    dossiersoins: [[8105, '/docs']],
    camunda: [[8080, '/engine-rest/engine']],
    esb: [[8081, '/esb-soins/droits'], [8082, '/esb-gestion/health']],
    gateway: [[8001, '/status'], [8000, '/']],
    infra: [[15672, '/'], [8025, '/api/v1/info']],
  };
  const basicRabbit = 'Basic ' + Buffer.from('medilink:medilink').toString('base64');

  const ACTIONS = [
    {
      id: 'ports',
      nom: 'Voir les ports utilises',
      groupe: 'Diagnostic',
      fn: async (log) => {
        const tous = [5432, 5672, 15672, 1025, 8025, 8000, 8001, 8002, 8080, 8081, 8082, 8091, 8092, 8093, 8094, 8095, 8096, 8101, 8102, 8103, 8104, 8105, cfg.port];
        const p = await R.proprietairesPorts(tous);
        if (p.length === 0) log('Aucun des ports MediLink n\'est utilise.');
        for (const x of p) log(`${String(x.port).padStart(6)}  ${x.nom.padEnd(26)} PID ${x.pid}`);
      },
    },
    {
      id: 'liberer-ports',
      nom: 'Liberer les ports (arreter PostgreSQL / RabbitMQ Windows)',
      groupe: 'Administrateur',
      admin: true,
      // utile seulement ou tournent PostgreSQL / RabbitMQ (Docker) : ces ports doivent etre libres
      visible: R.WINDOWS && aBrique('infra'),
      fn: async (log) => (await R.powershellAdmin(SCRIPTS.libererPorts, { log })).code === 0,
    },
    {
      id: 'parefeu-panneau',
      nom: `Autoriser le panneau (port ${cfg.port}) depuis Tailscale`,
      groupe: 'Administrateur',
      admin: true,
      visible: R.WINDOWS,
      fn: async (log) =>
        (
          await R.powershellAdmin(
            `Get-NetFirewallRule -DisplayName 'MediLink Panneau (Tailscale)' -ErrorAction SilentlyContinue | Remove-NetFirewallRule\n` +
              `New-NetFirewallRule -DisplayName 'MediLink Panneau (Tailscale)' -Direction Inbound -Protocol TCP -LocalPort ${cfg.port} -RemoteAddress 100.64.0.0/10 -Action Allow -Profile Any | Out-Null\n` +
              `'Regle creee : port ${cfg.port} ouvert aux appareils Tailscale (100.64.0.0/10) uniquement.'`,
            { log }
          )
        ).code === 0,
    },
    {
      id: 'parefeu-briques',
      nom: `Ouvrir les ports MediLink de cette machine (${portsMachine.join(', ') || 'aucun'})`,
      groupe: 'Administrateur',
      admin: true,
      visible: R.WINDOWS && portsMachine.length > 0,
      fn: async (log) =>
        (
          await R.powershellAdmin(
            `$nom = 'MediLink ${machine.id} (Tailscale)'\n` +
              `Get-NetFirewallRule -DisplayName $nom -ErrorAction SilentlyContinue | Remove-NetFirewallRule\n` +
              `New-NetFirewallRule -DisplayName $nom -Direction Inbound -Protocol TCP -LocalPort ${portsMachine.join(',')} -RemoteAddress 100.64.0.0/10,LocalSubnet -Action Allow -Profile Any | Out-Null\n` +
              `"Regle creee : $nom (Tailscale + reseau local)"`,
            { log }
          )
        ).code === 0,
    },
    {
      id: 'docker',
      nom: R.WINDOWS ? 'Demarrer Docker (Docker Desktop, ou le moteur dans WSL 2)' : 'Demarrer le service Docker',
      groupe: 'Preparation',
      visible: aBrique('infra') || aBrique('gateway'),
      fn: async (log) => {
        await assurerDocker(log);
        log('Docker est pret.');
      },
    },
    {
      id: 'appliquer-config',
      nom: 'Appliquer la configuration (ecrit les .env a partir du panneau)',
      groupe: 'Preparation',
      // seulement les machines dont des briques lisent un .env ou un fichier genere
      visible: aUneBrique('patient', 'couverture', 'sejour', 'stock', 'facturation', 'commandes', 'gateway', 'mockoon'),
      fn: async (log) => {
        ecrireConfiguration(log, false);
        if (aBrique('mockoon')) log(`Callback du portail CNAM : ${preparerMockoonPortail(cfg).uri}`);
        log('Redemarrer les briques modifiees pour qu\'elles relisent leur configuration.');
      },
    },
    {
      id: 'dossiers',
      nom: 'Creer les dossiers DossierSoins et Sage',
      groupe: 'Preparation',
      visible: aBrique('esb') || aBrique('dossiersoins'),
      fn: async (log) => {
        creerDossiers(log);
        log(`DossierSoins : ${cfg.paths.dossiersoinsRoot}`);
        log(`Sage         : ${cfg.paths.sageDir}`);
      },
    },
    {
      id: 'connecteur-camunda',
      nom: 'Installer le connecteur HTTP de Camunda (une fois)',
      groupe: 'Preparation',
      visible: aBrique('camunda'),
      fn: async (log) =>
        (await R.powershell(`& '${path.join(cfg.repo, 'bpmn', 'setup-http-connector.ps1')}' -CamundaRunPath '${cfg.paths.camundaRun}'`, { cwd: path.join(cfg.repo, 'bpmn'), log })).code === 0,
    },
    {
      id: 'deployer',
      nom: 'Deployer les processus 1 et 2 + comptes',
      groupe: 'Preparation',
      visible: aBrique('camunda'),
      fn: async (log) => {
        let ok = true;
        for (const s of ['deploy.ps1', 'setup-users.ps1', 'deploy-processus2.ps1', 'setup-users-processus2.ps1']) {
          log(`$ .\\${s}`);
          const r = await R.powershell(`& '.\\${s}'`, { cwd: path.join(cfg.repo, 'bpmn'), log: (l) => log(l.length > 300 ? l.slice(0, 300) + ' ...' : l) });
          if (r.code !== 0) ok = false;
        }
        return ok;
      },
    },
    {
      id: 'construire-esb',
      nom: 'Reconstruire et redeployer les ESB (Maven)',
      groupe: 'Preparation',
      visible: aBrique('esb'),
      fn: async (log) => {
        await deployerApplicationsMule(parId('esb'), log, true);
        log("Le runtime Mule recharge les applications tout seul s'il tourne (sinon : Demarrer l'ESB).");
      },
    },
    {
      id: 'studio',
      nom: 'Ouvrir Anypoint Studio',
      groupe: 'Preparation',
      visible: aBrique('esb') && !!cfg.paths.anypointStudio,
      fn: async (log) => {
        await R.powershell(`Start-Process '${cfg.paths.anypointStudio}'`);
        log('Anypoint Studio lance sur ce PC.');
        log("Attention : Studio et le runtime Mule du panneau utilisent les memes ports (8081, 8082) : n'en lancer qu'un.");
      },
    },
    {
      id: 'test-gateway',
      nom: 'Tester la gateway (401 / 403 / 200 / 429)',
      groupe: 'Tests',
      // la gateway peut tourner sur une autre machine (VM1) : le test se lance depuis le PC de pilotage, comme un poste
      visible: poste && R.WINDOWS && cfg.machines.some((m) => (m.components || []).includes('gateway')),
      fn: async (log) =>
        (await R.powershell(`& '.\\tests\\test-gateway.ps1' -Gateway '${cfg.urls.kong || 'http://localhost:8000'}'`, { cwd: path.join(cfg.repo, 'gateway'), log })).code === 0,
    },
    {
      id: 'voir-sage',
      nom: 'Voir les fichiers Sage (CSV)',
      groupe: 'Resultats',
      visible: aBrique('esb'),
      fn: async (log) => {
        const d = cfg.paths.sageDir;
        if (!d || !fs.existsSync(d)) return log(`Dossier Sage absent : ${d}`);
        const fichiers = fs.readdirSync(d).filter((f) => f.endsWith('.csv'));
        if (fichiers.length === 0) log(`Aucun fichier CSV dans ${d} (il est cree au premier paiement).`);
        for (const f of fichiers) {
          log(`===== ${path.join(d, f)}`);
          for (const l of fs.readFileSync(path.join(d, f), 'utf8').split(/\r?\n/)) if (l.trim()) log(l);
        }
      },
    },
    {
      id: 'voir-dossiersoins',
      nom: 'Voir les dossiers DossierSoins',
      groupe: 'Resultats',
      visible: aBrique('esb') || aBrique('dossiersoins'),
      fn: async (log) => {
        const racine = cfg.paths.dossiersoinsRoot;
        for (const s of ['entree', 'traite', 'erreur']) {
          const d = path.join(racine, s);
          const fichiers = fs.existsSync(d) ? fs.readdirSync(d) : null;
          log(`${s.padEnd(7)} (${d}) : ${fichiers === null ? 'ABSENT' : fichiers.length === 0 ? 'vide' : fichiers.join(', ')}`);
        }
        log("entree doit se vider en quelques secondes : l'ESB Soins deplace chaque CSV dans traite (ou erreur).");
      },
    },
    {
      id: 'sondes',
      nom: 'Tester les briques de cette machine (HTTP)',
      groupe: 'Diagnostic',
      visible: miennes.some((b) => SONDES_BRIQUES[b.id]),
      fn: async (log) => {
        let ok = true;
        for (const b of miennes) {
          for (const [port, chemin] of SONDES_BRIQUES[b.id] || []) if (!(await sonde(port, chemin, b.nom, log))) ok = false;
          if (b.id === 'infra') {
            for (const [port, nom] of [[5432, 'PostgreSQL'], [5672, 'RabbitMQ (AMQP)'], [1025, 'Mailpit (SMTP)']]) {
              const o = await R.portLocalOuvert(port);
              log(`[${o ? 'OK' : 'KO'}]  ${String(port).padEnd(6)} ${nom.padEnd(44)} ${o ? 'port ouvert' : 'ferme'}`);
              if (!o) ok = false;
            }
          }
        }
        log(ok ? 'Toutes les briques de cette machine repondent.' : 'Au moins une brique ne repond pas (eteinte ? la demarrer depuis le panneau).');
        return ok;
      },
    },
    {
      id: 'statut',
      nom: 'Etat de la machine (ports, agent, Tailscale)',
      groupe: 'Diagnostic',
      visible: aScript('status'),
      fn: async (log) => lancerScript('status', log),
    },
    {
      id: 'verifier-install',
      nom: "Verifier l'installation (ce qui manque)",
      groupe: 'Diagnostic',
      visible: aScript('check-install'),
      fn: async (log) => lancerScript('check-install', log),
    },
    {
      id: 'logs-kong',
      nom: 'Dernieres requetes Kong (lisible)',
      groupe: 'Diagnostic',
      visible: aBrique('gateway') && aScript('logs-kong'),
      fn: async (log) => (await lancerScript('logs-kong', log, '--sans-suivi --lignes=40'), true), // le code de sortie du formateur ne signifie rien ici
    },
    {
      id: 'logs-kong-erreurs',
      nom: 'Requetes refusees ou en erreur par Kong (401, 403, 429, 502)',
      groupe: 'Diagnostic',
      visible: aBrique('gateway') && aScript('logs-kong'),
      fn: async (log) => (await lancerScript('logs-kong', log, '--sans-suivi --lignes=200 --erreurs'), true),
    },
    {
      id: 'etat-donnees',
      nom: 'Contenu des bases, files RabbitMQ et e-mails',
      groupe: 'Diagnostic',
      visible: aBrique('infra') && !(poste && R.WINDOWS),
      fn: async (log) => {
        const profil = machine.infraProfile || 'all';
        log('--- Bases PostgreSQL (lignes par table)');
        for (const base of ['soins', 'pharmacie', 'gestion']) {
          const sql = `select table_name || ' = ' || (xpath('/row/c/text()', query_to_xml('select count(*) as c from public.' || quote_ident(table_name), false, true, '')))[1]::text from information_schema.tables where table_schema = 'public' and table_type = 'BASE TABLE' order by table_name`;
          const r = await R.executer(`docker compose --profile ${profil} exec -T postgres psql -U medilink -d ${base} -Atc "${sql}"`, { cwd: path.join(cfg.repo, 'infra'), delaiMs: 30000 });
          log(`${base} : ${r.code === 0 ? r.lignes.join(', ') || '(aucune table)' : 'ne repond pas'}`);
        }
        log('--- Files RabbitMQ');
        const q = await httpJson('GET', baseLocale(15672, '/api/queues'), undefined, { entetes: { Authorization: basicRabbit }, delaiMs: 8000 });
        if (!q.ok || !Array.isArray(q.data)) log(`RabbitMQ ne repond pas (${q.error || 'HTTP ' + q.status})`);
        else if (q.data.length === 0) log('aucune file');
        else for (const f of q.data) log(`${f.name} : ${f.messages} message(s) en attente, ${f.consumers} consommateur(s)`);
        log('--- Mailpit');
        const m = await httpJson('GET', baseLocale(8025, '/api/v1/messages?limit=5'), undefined, { delaiMs: 8000 });
        if (!m.ok || !m.data) log(`Mailpit ne repond pas (${m.error || 'HTTP ' + m.status})`);
        else {
          log(`${m.data.total} e-mail(s), ${m.data.unread} non lu(s)`);
          for (const x of m.data.messages || []) log(`   ${x.Created}  ${x.Subject}`);
        }
      },
    },
    {
      id: 'vider-mailpit',
      nom: 'Vider les e-mails de Mailpit (remise a zero avant une demo)',
      groupe: 'Preparation',
      visible: aBrique('infra'),
      fn: async (log) => {
        const r = await httpJson('DELETE', baseLocale(8025, '/api/v1/messages'), undefined, { delaiMs: 8000 });
        if (!r.ok) throw new Error(`Mailpit : ${r.error || 'HTTP ' + r.status}`);
        log('Boite Mailpit videe.');
      },
    },
    {
      id: 'etat-camunda',
      nom: 'Etat de Camunda (processus deployes, instances, taches, incidents)',
      groupe: 'Diagnostic',
      visible: aBrique('camunda'),
      fn: async (log) => {
        const get = (chemin) => httpJson('GET', baseLocale(8080, `/engine-rest${chemin}`), undefined, { delaiMs: 8000 });
        const v = await get('/version');
        if (!v.ok) throw new Error(`Camunda ne repond pas (${v.error || 'HTTP ' + v.status})`);
        log(`Camunda ${v.data.version}`);
        const defs = await get('/process-definition?latestVersion=true');
        for (const d of (defs.data || [])) {
          const n = await get(`/process-instance/count?processDefinitionKey=${d.key}`);
          log(`processus ${d.key} v${d.version} : ${n.data ? n.data.count : '?'} instance(s) en cours`);
        }
        if (!defs.data || defs.data.length === 0) log('aucun processus deploye : lancer "Deployer les processus 1 et 2 + comptes"');
        for (const [nom, chemin] of [['taches ouvertes', '/task/count'], ['incidents', '/incident/count'], ['comptes', '/user/count'], ['groupes', '/group/count']]) {
          const r = await get(chemin);
          log(`${nom} : ${r.data ? r.data.count : '?'}`);
        }
      },
    },
    {
      id: 'mise-a-jour',
      nom: 'Mettre a jour le code (git pull)',
      groupe: 'Maintenance',
      fn: async (log) => {
        const git = async (args) => R.executer(`git ${args}`, { cwd: cfg.repo, delaiMs: 120000 });
        const branche = (await git('rev-parse --abbrev-ref HEAD')).lignes.join('').trim();
        const avant = (await git('rev-parse HEAD')).lignes.join('').trim();
        log(`branche ${branche}, version actuelle ${avant.slice(0, 7)}`);
        await git('checkout -- panel/generated'); // copie Mockoon regeneree a chaque demarrage : ne doit pas bloquer le pull
        const p = await R.executer(`git pull --ff-only origin ${branche}`, { cwd: cfg.repo, log, delaiMs: 180000 });
        if (p.code !== 0) throw new Error('git pull a echoue (fichiers modifies localement ? branche divergente ?)');
        const apres = (await git('rev-parse HEAD')).lignes.join('').trim();
        if (apres === avant) return log('Deja a jour.');
        const changes = (await git(`diff --name-only ${avant} ${apres}`)).lignes;
        log(`${changes.length} fichier(s) modifie(s) :`);
        for (const f of changes.slice(0, 40)) log(`   ${f}`);
        if (changes.some((f) => f.startsWith('panel/'))) log("Le code du panneau a change : lancer \"Redemarrer l'agent\" pour qu'il en tienne compte.");
        if (changes.some((f) => f.startsWith('services/'))) log('Le code des services a change : les redemarrer.');
        if (changes.some((f) => f.startsWith('gateway/'))) log('La configuration de Kong a change : redemarrer la gateway.');
        if (changes.some((f) => f.startsWith('bpmn/'))) log('Les processus BPMN ont change : "Deployer les processus 1 et 2".');
      },
    },
    {
      id: 'redemarrer-agent',
      nom: "Redemarrer l'agent (apres une mise a jour du code)",
      groupe: 'Maintenance',
      visible: !poste && aScript('start-agent'),
      fn: async (log) => {
        const config = path.relative(cfg.panelDir, cfg.fichier).replace(/\\/g, '/');
        const script = scriptVm('start-agent');
        log(`Relance de l'agent avec la configuration ${config} (il sera indisponible quelques secondes).`);
        // processus independant de cet agent : il survit a son arret (le script de demarrage le remplace)
        if (R.WINDOWS) {
          // cree par WMI : sans lien de parente avec l'agent (un enfant direct disparait avec lui)
          const lancement = `powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -Command "Start-Sleep 2; & '${script}' -Config '${config}'"`;
          const r = await R.powershell(
            `$r = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{ CommandLine = '${lancement.replace(/'/g, "''")}' }
` +
              `if ($r.ReturnValue -ne 0) { "Echec de creation du processus de relance : code $($r.ReturnValue)"; exit 1 }
` +
              `"Processus de relance cree (PID $($r.ProcessId))"`,
            { log }
          );
          if (r.code !== 0) return false;
        } else spawn('sh', ['-c', `sleep 2; CONFIG='${config}' bash '${script}'`], { detached: true, stdio: 'ignore' }).unref();
        log("Actualiser le panneau dans quelques secondes : l'agent doit revenir en ligne.");
      },
    },
    {
      id: 'docker-ps',
      nom: 'Conteneurs Docker',
      groupe: 'Diagnostic',
      visible: aBrique('infra') || aBrique('gateway'),
      fn: async (log) => (await R.executer('docker ps -a --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}"', { log, delaiMs: 30000 })).code === 0,
    },
  ].filter((a) => a.visible !== false);

  // ------------------------------------------------------------ routeur de l'API machine
  async function traiter(methode, chemin, corps, query) {
    const morceaux = chemin.split('/').filter(Boolean);
    if (methode === 'GET' && chemin === 'etat') return etat();
    if (methode === 'GET' && chemin === 'actions') return ACTIONS.map((a) => ({ id: a.id, nom: a.nom, groupe: a.groupe, admin: !!a.admin }));
    if (methode === 'GET' && chemin === 'jobs') return listeJobs();
    if (methode === 'GET' && morceaux[0] === 'jobs' && morceaux[1]) {
      const j = lireJob(morceaux[1], Number(query.depuis || 0));
      if (!j) throw new ErreurApi(404, 'Tache inconnue (panneau redemarre ?)');
      return j;
    }
    if (morceaux[0] === 'brique' && morceaux[1]) {
      const b = parId(morceaux[1]);
      const op = morceaux[2];
      if (methode === 'GET' && op === 'journal') return journal(b);
      if (methode === 'POST' && op === 'demarrer') return { job: creerJob(`Demarrer ${b.nom}`, (log) => demarrer(b, log)).id };
      if (methode === 'POST' && op === 'arreter') return { job: creerJob(`Arreter ${b.nom}`, (log) => arreter(b, log)).id };
      if (methode === 'POST' && op === 'redemarrer')
        return {
          job: creerJob(`Redemarrer ${b.nom}`, async (log) => {
            await arreter(b, log);
            await pause(1500);
            return demarrer(b, log);
          }).id,
        };
    }
    if (methode === 'POST' && morceaux[0] === 'action' && morceaux[1]) {
      const a = ACTIONS.find((x) => x.id === morceaux[1]);
      if (!a) throw new ErreurApi(404, `Action inconnue : ${morceaux[1]}`);
      return { job: creerJob(a.nom, a.fn).id };
    }
    throw new ErreurApi(404, `Route machine inconnue : ${methode} ${chemin}`);
  }

  return { traiter, miennes };
};
