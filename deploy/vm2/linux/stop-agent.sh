#!/bin/bash
# VM2 (Azure, Ubuntu) : arrete l'agent du panneau (port 7070). Les conteneurs continuent de tourner.
#
# Usage : bash deploy/vm2/linux/stop-agent.sh

pkill -f "server.js --config" 2>/dev/null
sleep 1

if ss -H -tln | grep -qE ":7070[[:space:]]"; then
  echo "ATTENTION : le port 7070 est encore ouvert (voir : sudo ss -tlnp)"
  exit 1
fi
echo "Agent du panneau arrete (port 7070 libre)."
