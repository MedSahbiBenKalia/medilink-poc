// Ecrit les fichiers de configuration des briques de CETTE machine (gateway/.env, services/*/.env) a partir de la
// configuration du panneau, sans demarrer le panneau. Meme code que le bouton "Appliquer la configuration".
//
// Usage (depuis la racine du depot) :
//   node deploy/vm1/lib/appliquer-config.js --config config/pc-3vm-kong.json --machine railway
'use strict';
const { chargerConfig } = require('../../../panel/lib/config');
const { appliquerConfig } = require('../../../panel/lib/appliquer');

const cfg = chargerConfig(process.argv.slice(2));
const modifies = appliquerConfig(cfg, cfg.self, console.log);
console.log(`Machine ${cfg.self.id} (${cfg.fichier}) : ${modifies.length} cle(s) mise(s) a jour.`);
for (const m of modifies) console.log(`  ${m}`);
