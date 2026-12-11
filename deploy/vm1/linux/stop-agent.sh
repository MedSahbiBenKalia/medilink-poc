#!/bin/bash
# VM1 (Railway, Linux) : arrete l'agent du panneau (port 7070).
# Les services ne sont PAS arretes : ils continuent de tourner (voir stop-services.sh).
# Tant que l'agent est arrete, le panneau du PC affiche la machine Railway comme "injoignable".
#
# Usage : bash deploy/vm1/linux/stop-agent.sh

pkill -f "server.js --config" 2>/dev/null
sleep 1

if ss -H -tln | grep -qE ":7070[[:space:]]"; then
  echo "ATTENTION : le port 7070 est encore ouvert. Voir : bash deploy/vm1/linux/ports.sh"
  exit 1
fi
echo "Agent du panneau arrete (port 7070 libre)."
