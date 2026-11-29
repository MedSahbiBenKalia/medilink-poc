// Genere CMD-0001... Un verrou de transaction evite deux ids identiques en parallele.
async function nextCommandeId(client) {
  await client.query('SELECT pg_advisory_xact_lock(7003)');
  const { rows } = await client.query(
    `SELECT COALESCE(MAX(SUBSTRING(id FROM 5)::int), 0) + 1 AS n FROM commande`
  );
  return `CMD-${String(rows[0].n).padStart(4, '0')}`;
}

module.exports = { nextCommandeId };
