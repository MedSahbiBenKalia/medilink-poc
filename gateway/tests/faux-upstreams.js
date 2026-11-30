// MediLink - tache 10 : faux services pour tester la gateway seule (plan B, sans les vraies briques).
// Ecoute sur les ports des briques et renvoie ce qu'il a recu (methode, chemin, en-tetes utiles).
// Lancement :  node tests/faux-upstreams.js
// Ports : variable FAUX_PORTS (ex. "8080,8081"), sinon ceux de interfaces.md.
const http = require('http');

const ports = (process.env.FAUX_PORTS || '8080,8081,8082,8091,8092,8093,8094,8095,8096')
  .split(',')
  .map((p) => Number(p.trim()))
  .filter(Boolean);

for (const port of ports) {
  http
    .createServer((req, res) => {
      let corps = '';
      req.on('data', (c) => (corps += c));
      req.on('end', () => {
        const reponse = {
          fauxService: port,
          methode: req.method,
          chemin: req.url,
          apikeyRecue: req.headers.apikey || null, // doit rester null : Kong masque la cle
          consommateur: req.headers['x-consumer-username'] || null,
          correlationId: req.headers['x-correlation-id'] || null,
          corps: corps || null,
        };
        res.writeHead(200, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify(reponse));
      });
    })
    .listen(port, () => console.log(`faux service sur le port ${port}`));
}
