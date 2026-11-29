const config = require('./config');
const { createApp } = require('./app');

createApp().listen(config.port, () => {
  console.log(`Service Commandes & Fournisseurs en ecoute sur le port ${config.port} (BDD ${config.db.host}:${config.db.port}/${config.db.database})`);
});
