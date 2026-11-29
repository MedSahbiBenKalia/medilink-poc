// Configuration des deux services : tout vient des variables d'environnement (fichier .env).
// Aucune IP ni aucun port ne doit être écrit ailleurs dans le code.
const path = require('path');
require('dotenv').config({ path: path.join(__dirname, '..', '.env'), quiet: true });

const env = process.env;

// Construit l'URL de connexion PostgreSQL en y ajoutant l'utilisateur et le mot de passe.
// Note : si DB_URL est défini, son pathname (nom de base) est REMPLACÉ par nomBase
// pour que db-soins et db-pharmacie pointent chacun vers la bonne base.
function urlBase(nomBase) {
  const url = new URL(env.DB_URL || `postgres://localhost:5432/${nomBase}`);
  url.pathname = '/' + nomBase;   // force le bon nom de base, même si DB_URL en contient un autre
  url.username = encodeURIComponent(env.DB_USER || 'medilink');
  url.password = encodeURIComponent(env.DB_PASSWORD || 'medilink');
  return url.toString();
}

module.exports = {
  dbSoinsUrl: urlBase(env.DB_SOINS || 'soins'),
  dbPharmacieUrl: urlBase(env.DB_PHARMACIE || 'pharmacie'),
  sejourPort: Number(env.SEJOUR_PORT || 8093),
  stockPort: Number(env.STOCK_PORT || 8094),
  // URL du Service Patient (tâche 2) — utilisée par le Service Séjour pour vérifier l'existence du patient
  patientServiceUrl: env.PATIENT_SERVICE_URL || 'http://localhost:8091',
  esbSoinsUrl: env.ESB_SOINS_URL || 'http://localhost:8081/esb-soins',
  esbMode: (env.ESB_MODE || 'mock').toLowerCase(), // 'mock' ou 'real'
  rabbitmqUrl: env.RABBITMQ_URL || 'amqp://medilink:medilink@localhost:5672',
  rabbitmqExchange: env.RABBITMQ_EXCHANGE || 'soins.evenements',
  rabbitmqRoutingKey: env.RABBITMQ_ROUTING_KEY || 'stock.sous-seuil',
  outboxPollMs: Number(env.STOCK_OUTBOX_POLL_MS || 5000),

  // Point d'entrée unique (exposition par un seul tunnel ngrok)
  entreePort: Number(env.ENTREE_PORT || 8099),
  sejourServiceUrl: env.SEJOUR_SERVICE_URL || 'http://localhost:8093',
  stockServiceUrl: env.STOCK_SERVICE_URL || 'http://localhost:8094',
  // Basic Auth optionnel pour le tunnel (vide = désactivé)
  entreeUtilisateur: env.ENTREE_UTILISATEUR || '',
  entreeMotDePasse: env.ENTREE_MOT_DE_PASSE || '',
};
