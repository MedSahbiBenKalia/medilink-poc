#!/bin/bash
# VM1 (Railway, Linux) : arrete la gateway Kong (supprime le conteneur medilink-kong). N'arrete ni les services ni l'agent.
#
# Usage : bash deploy/vm1/linux/stop-gateway.sh

RACINE="$(cd "$(dirname "$0")/../../.." && pwd)"

if docker info >/dev/null 2>&1; then
  ( cd "$RACINE/gateway" && docker compose down )
else
  echo "Docker ne repond pas : rien a arreter."
fi
sleep 1

reste=""
for p in 8000 8001; do
  ss -H -tln | grep -qE ":$p[[:space:]]" && reste="$reste $p"
done
if [ -z "$reste" ]; then echo "Gateway arretee (ports 8000 et 8001 libres)."
else
  echo "ATTENTION : ces ports sont encore ouverts :$reste. Voir : bash deploy/vm1/linux/ports.sh"
  exit 1
fi
