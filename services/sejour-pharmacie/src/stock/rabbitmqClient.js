// Client RabbitMQ pour le Service Stock Pharmacie.
// Patron Outbox : publie tous les événements non encore publiés depuis stock_event_outbox.
// Si RabbitMQ est indisponible, les événements restent en base et seront publiés au prochain passage.
// Le service démarre même si RabbitMQ est absent : les événements seront publiés dès qu'il reviendra.
const amqp = require('amqplib');
const config = require('../config');

let enCours = false;

/**
 * Vérifie la connectivité RabbitMQ au démarrage et loggue l'état.
 * N'empêche jamais le service de démarrer.
 */
async function verifierRabbitmq() {
  let connexion;
  try {
    connexion = await amqp.connect(config.rabbitmqUrl);
    await connexion.close();
    console.log('[stock] RabbitMQ joignable :', config.rabbitmqUrl);
  } catch (err) {
    console.warn(
      `[stock] AVERTISSEMENT : RabbitMQ indisponible (${err.message}).\n` +
      `  → Le service démarre quand même. Les événements stockSousSeuil seront\n` +
      `    conservés dans stock_event_outbox et publiés dès que RabbitMQ sera joignable.\n` +
      `  → Vérifier : docker compose --profile pc4 up -d`
    );
  }
}

// Lancer la vérification de connectivité au chargement du module (sans bloquer).
verifierRabbitmq();

async function flushOutbox(db) {
  if (enCours) return; // Évite les appels concurrents
  enCours = true;
  let connexion;
  let canal;
  try {
    // Lire les événements non publiés
    const { rows } = await db.query(
      `SELECT id, payload FROM stock_event_outbox WHERE publie = FALSE ORDER BY id`
    );
    if (rows.length === 0) return;

    connexion = await amqp.connect(config.rabbitmqUrl);
    canal = await connexion.createConfirmChannel();
    await canal.assertExchange(config.rabbitmqExchange, 'topic', { durable: true });

    for (const evt of rows) {
      canal.publish(
        config.rabbitmqExchange,
        config.rabbitmqRoutingKey,
        Buffer.from(JSON.stringify(evt.payload)),
        { contentType: 'application/json', persistent: true }
      );
      await canal.waitForConfirms();

      // Marquer comme publié
      await db.query('UPDATE stock_event_outbox SET publie = TRUE WHERE id = $1', [evt.id]);
      console.log(`[stock] Événement stockSousSeuil publié (outbox #${evt.id}) :`, JSON.stringify(evt.payload));
    }
  } finally {
    try { if (canal) await canal.close(); } catch (_) { /* ignore */ }
    try { if (connexion) await connexion.close(); } catch (_) { /* ignore */ }
    enCours = false;
  }
}

module.exports = { flushOutbox };
