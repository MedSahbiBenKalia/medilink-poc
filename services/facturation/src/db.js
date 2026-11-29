const { Pool, types } = require('pg');
const config = require('./config');

// Les DATE restent des chaines 'YYYY-MM-DD' (evite le decalage de fuseau horaire)
types.setTypeParser(1082, (v) => v);

const pool = new Pool(config.db);

// Execute fn(client) dans une transaction ; annule tout en cas d'erreur.
async function withTransaction(fn) {
  const client = await pool.connect();
  try {
    await client.query('BEGIN');
    const result = await fn(client);
    await client.query('COMMIT');
    return result;
  } catch (e) {
    await client.query('ROLLBACK').catch(() => {});
    throw e;
  } finally {
    client.release();
  }
}

module.exports = { pool, withTransaction };
