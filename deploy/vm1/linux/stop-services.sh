#!/bin/bash
# VM1 (Railway, Linux) : arrete les 6 services Node MediLink (8091 a 8096).
# Arrete aussi ceux lances par le panneau. N'arrete PAS l'agent du panneau (voir stop-agent.sh) ni Tailscale.
#
# Usage : bash deploy/vm1/linux/stop-services.sh

PORTS="8091 8092 8093 8094 8095 8096"

pkill -f "node src/" 2>/dev/null
sleep 2

reste=""
for p in $PORTS; do
  ss -H -tln | grep -qE ":$p[[:space:]]" && reste="$reste $p"
done

if [ -z "$reste" ]; then
  echo "Services arretes (ports $PORTS libres)."
else
  echo "ATTENTION : ces ports sont encore ouverts :$reste"
  echo "Voir ce qui les tient : bash deploy/vm1/linux/ports.sh"
  exit 1
fi
