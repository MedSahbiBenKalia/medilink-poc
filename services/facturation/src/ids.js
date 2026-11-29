// Genere FAC-0001, BRD-0001... Un verrou de transaction evite deux ids identiques en parallele.
const LOCKS = { facture: 7001, bordereau: 7002 };

async function nextId(client, table, prefix) {
  await client.query('SELECT pg_advisory_xact_lock($1)', [LOCKS[table]]);
  const { rows } = await client.query(
    `SELECT COALESCE(MAX(SUBSTRING(id FROM ${prefix.length + 2})::int), 0) + 1 AS n FROM ${table}`
  );
  return `${prefix}-${String(rows[0].n).padStart(4, '0')}`;
}

module.exports = { nextId };
