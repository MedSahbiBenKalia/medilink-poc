#!/bin/bash
# VM2 (Azure, Ubuntu) : arrete PostgreSQL, RabbitMQ et Mailpit. Les donnees sont GARDEES (volume pgdata).
# N'arrete pas l'agent du panneau ni Tailscale.
#
# Usage : bash deploy/vm2/linux/stop-data.sh
#
# Remise a zero complete des bases (efface tout) : cd infra && docker compose --profile all down -v

RACINE="$(cd "$(dirname "$0")/../../.." && pwd)"
cd "$RACINE/infra" || exit 1

docker compose --profile all down

reste=""
for p in 5432 5672 15672 1025 8025; do
  ss -H -tln | grep -qE ":$p[[:space:]]" && reste="$reste $p"
done
if [ -z "$reste" ]; then
  echo "Donnees arretees (ports 5432 5672 15672 1025 8025 libres)."
else
  echo "ATTENTION : ces ports sont encore ouverts :$reste (voir : sudo ss -tlnp)"
  exit 1
fi
