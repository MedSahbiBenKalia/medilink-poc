require('dotenv').config();

const num = (v, def) => (v === undefined || v === '' ? def : Number(v));

module.exports = {
  port: num(process.env.PORT, 8095),
  db: {
    host: process.env.DB_HOST || 'localhost',
    port: num(process.env.DB_PORT, 5432),
    database: process.env.DB_NAME || 'gestion',
    user: process.env.DB_USER || 'medilink',
    password: process.env.DB_PASSWORD || 'medilink',
  },
  seuilControle: num(process.env.SEUIL_CONTROLE, 3000),
  tauxOrganisme: num(process.env.TAUX_ORGANISME, 0.8),
};
