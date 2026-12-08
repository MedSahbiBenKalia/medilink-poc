# infra/

> Deploiement reel : PostgreSQL, RabbitMQ et Mailpit tournent sur la **VM2** (Ubuntu, Docker, profil `all`, IP Tailscale `100.106.0.3`) ; le profil `all` sert aussi au plan B (un seul PC). Voir [`../docs/reseau.md`](../docs/reseau.md).

Tache 1 : bases de donnees, RabbitMQ, Mailpit, docker-compose, plan reseau.
Toutes les valeurs (IP, ports, comptes, noms) viennent de [`../interfaces.md`](../interfaces.md).

## Contenu prevu

```
infra/
  .env.example          # ports et comptes (copier en .env)
  docker-compose.yml    # profils pc2 / pc3 / pc4 / all (plan B)
  postgres/init/        # scripts SQL : schemas + donnees de test
  rabbitmq/             # exchange soins.evenements, file stock.sous-seuil
  README.md
```

## Avancement

- [x] Etape 1 : squelette (ce fichier, `.env.example`)
- [x] Etape 2 : schemas SQL et donnees de test (`postgres/init/01-soins.sql`, `02-pharmacie.sql`, `03-gestion.sql`)
- [x] Etape 3 : docker-compose, RabbitMQ, Mailpit
- [x] Etape 4 : verification sur un PC (profil `all`)
- [x] Etape 5 : plan reseau ([`../docs/reseau.md`](../docs/reseau.md), `scripts/pare-feu.ps1`, `scripts/test-reseau.ps1`)
- [ ] Repetition sur les vrais PC (envoyer au groupe : nom du reseau et IP de chaque PC)
