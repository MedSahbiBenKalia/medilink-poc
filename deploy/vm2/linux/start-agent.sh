#!/bin/bash
# VM2 (Azure, Ubuntu) : demarre le panneau MediLink en mode agent (machine "vm2").
# Le panneau du PC peut alors demarrer / arreter / suivre PostgreSQL, RabbitMQ et Mailpit depuis son interface.
#
# Usage (depuis la racine du depot, apres un `git pull`) :
#   bash deploy/vm2/linux/start-agent.sh
#
# Prerequis :
#   - la machine "vm2" existe dans la config (pc-2vm.json, pc-3vm.json, pc-3vm-kong.json ou pc-4vm.json, avec le composant "infra")
#   - config : par defaut config/pc-4vm.json ; sinon  CONFIG=config/pc-2vm.json bash deploy/vm2/linux/start-agent.sh
#   - panel/.token contient le MEME jeton que sur le PC :  echo "<jeton>" > panel/.token
#
# Log de l'agent : ~/logs/panel.log

CONFIG="${CONFIG:-config/pc-4vm.json}"   # le MEME fichier que sur le PC
RACINE="$(cd "$(dirname "$0")/../../.." && pwd)"
LOGS="${LOGS:-$HOME/logs}"
mkdir -p "$LOGS"

if [ ! -s "$RACINE/panel/.token" ] && [ -z "$PANEL_TOKEN" ]; then
  echo "ERREUR : jeton absent. Creer panel/.token avec le meme jeton que sur le PC :"
  echo "  echo \"<jeton>\" > $RACINE/panel/.token"
  exit 1
fi

if ! grep -q '"id": "vm2"' "$RACINE/panel/$CONFIG"; then
  echo "ERREUR : pas de machine \"vm2\" dans panel/$CONFIG (config pc-2vm.json a pc-4vm.json ; git pull ?)."
  exit 1
fi

pkill -f "server.js --config" 2>/dev/null
sleep 1

cd "$RACINE/panel" || exit 1
nohup node server.js --config "$CONFIG" --machine vm2 > "$LOGS/panel.log" 2>&1 &
sleep 2
cat "$LOGS/panel.log"
curl -s -m 5 localhost:7070/api/m/vm2/etat | head -c 300; echo
