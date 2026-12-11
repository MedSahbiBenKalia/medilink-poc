#!/bin/bash
# VM2 (Azure, Ubuntu) : demarre PostgreSQL (5432), RabbitMQ (5672, 15672) et Mailpit (1025, 8025).
# Meme docker-compose que sur le PC (infra/docker-compose.yml, profil "all").
#
# Usage (depuis la racine du depot, apres un `git pull`) :
#   bash deploy/vm2/linux/start-data.sh
#
# Au tout premier demarrage, PostgreSQL cree les bases soins, pharmacie et gestion
# (scripts infra/postgres/init). Les donnees sont gardees dans le volume Docker "pgdata".

RACINE="$(cd "$(dirname "$0")/../../.." && pwd)"
cd "$RACINE/infra" || exit 1

if [ ! -f .env ]; then
  cp .env.example .env
  echo ".env cree a partir de .env.example"
fi

# --wait : attend que PostgreSQL et RabbitMQ soient "healthy"
docker compose --profile all up -d --wait --wait-timeout 180 || {
  echo "ERREUR : docker compose a echoue. Voir : docker compose --profile all logs --tail 50"
  exit 1
}

echo
bash "$RACINE/deploy/vm2/linux/status.sh"
