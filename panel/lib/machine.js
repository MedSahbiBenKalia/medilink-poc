// API "machine" : ce que CE PC sait faire sur lui-meme (etat, demarrer, arreter, journaux, actions).
// Le hub appelle cette API directement pour sa propre machine, et par HTTP pour les autres.
'use strict';
const fs = require('fs');
const path = require('path');
const R = require('./runner');
const { appliquerConfig, preparerMockoonPortail } = require('./appliquer');
const { briques } = require('./catalogue');
const { ErreurApi, creerJob, lireJob, listeJobs, pause } = require('./util');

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
    const test = await R.executer('docker info --format "{{.ServerVersion}}"', { delaiMs: 30000 });
    if (test.code === 0) return true;
    if (!R.WINDOWS) throw new Error('Docker ne repond pas');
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
      `if ($p -and $p.ProcessName -notmatch '^(com\\.docker|vpnkit|wslrelay|wsl|docker)') { Stop-Process -Id $p.Id -Force; "Processus arrete : $($p.ProcessName) (port $($_.LocalPort))" } }\n` +
      `'Ports 5432 / 5672 / 15672 : liberes (hors Docker).'`,
  };

  const portsMachine = [...new Set(miennes.flatMap((b) => b.ports))].sort((a, b) => a - b);
  const aBrique = (id) => miennes.some((b) => b.id === id);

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
      visible: R.WINDOWS,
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
      nom: `Ouvrir les ports MediLink de ce PC (${portsMachine.join(', ') || 'aucun'})`,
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
      nom: 'Demarrer Docker Desktop',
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
      // la gateway peut tourner sur une autre machine (VM1) : l'action est proposee sur tout PC Windows du plan
      visible: R.WINDOWS && cfg.machines.some((m) => (m.components || []).includes('gateway')),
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
