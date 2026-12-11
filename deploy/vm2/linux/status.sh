#!/bin/bash
# VM2 (Azure, Ubuntu) : etat des conteneurs, des ports, des bases, de l'agent du panneau et de Tailscale.
#
# Usage : bash deploy/vm2/linux/status.sh

RACINE="$(cd "$(dirname "$0")/../../.." && pwd)"
cd "$RACINE/infra" || exit 1

echo "--- Conteneurs"
docker compose --profile all ps --format "table {{.Service}}\t{{.Status}}"

echo
echo "--- Ports"
for s in postgres:5432 rabbitmq-amqp:5672 rabbitmq-console:15672 mailpit-smtp:1025 mailpit-web:8025 agent-panneau:7070; do
  nom="${s%%:*}"; port="${s##*:}"
  if ss -H -tln | grep -qE ":$port[[:space:]]"; then etat="OUVERT"; else etat="ferme"; fi
  printf "%-18s %-6s %s\n" "$nom" "$port" "$etat"
done

echo
echo "--- Bases PostgreSQL"
docker compose --profile all exec -T postgres psql -U medilink -d postgres -Atc \
  "select string_agg(datname, ', ' order by datname) from pg_database where not datistemplate and datname <> 'postgres'" 2>/dev/null \
  || echo "PostgreSQL ne repond pas"

echo
if command -v tailscale >/dev/null && tailscale ip -4 >/dev/null 2>&1; then
  echo "Tailscale : $(tailscale ip -4 | head -1)"
else
  echo "Tailscale : non connecte (sudo tailscale up)"
fi
