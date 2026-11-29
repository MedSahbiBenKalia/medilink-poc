require('dotenv').config();

const num = (v, def) => (v === undefined || v === '' ? def : Number(v));

module.exports = {
  port: num(process.env.PORT, 8096),
  db: {
    host: process.env.DB_HOST || 'localhost',
    port: num(process.env.DB_PORT, 5432),
    database: process.env.DB_NAME || 'gestion',
    user: process.env.DB_USER || 'medilink',
    password: process.env.DB_PASSWORD || 'medilink',
  },
};
