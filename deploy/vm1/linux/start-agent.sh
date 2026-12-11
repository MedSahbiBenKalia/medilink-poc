#!/bin/bash
# VM1 (Railway, Linux) : demarre le panneau MediLink en mode agent (machine "railway").
# Le panneau du PC peut alors demarrer / arreter / suivre les 6 services depuis son interface.
#
# Usage (depuis la racine du depot, apres un `git pull`) :
#   bash deploy/vm1/linux/start-agent.sh
#
# Prerequis :
#   - panel/.token contient le MEME jeton que sur le PC :  echo "<jeton>" > panel/.token
#   - tailscaled en mode tun (voir deploy/docs/railway-troubleshooting.md)
#   - les .env des services existent (premier lancement : bash deploy/vm1/linux/start-services.sh, qui installe aussi les dependances)
#
# Le panneau ecrit lui-meme les cles des .env (adresses du PC, ESB, RabbitMQ) a partir de la config choisie (par defaut config/pc-4vm.json ; etape 1 : CONFIG=config/pc-1vm.json)
# a chaque demarrage d'un service. Logs du panneau : /app/logs/panel.log ; logs des services : panel/logs/<service>.log

CONFIG="${CONFIG:-config/pc-4vm.json}"   # le MEME fichier que sur le PC (pc-1vm, pc-2vm, pc-3vm, pc-3vm-kong ou pc-4vm)
RACINE="$(cd "$(dirname "$0")/../../.." && pwd)"
LOGS="${LOGS:-/app/logs}"
mkdir -p "$LOGS"

if [ ! -s "$RACINE/panel/.token" ] && [ -z "$PANEL_TOKEN" ]; then
  echo "ERREUR : jeton absent. Creer panel/.token avec le meme jeton que sur le PC :"
  echo "  echo \"<jeton>\" > $RACINE/panel/.token"
  exit 1
fi

pkill -f "server.js --config" 2>/dev/null
sleep 1

cd "$RACINE/panel" || exit 1
nohup node server.js --config "$CONFIG" --machine railway > "$LOGS/panel.log" 2>&1 &
sleep 2
cat "$LOGS/panel.log"
curl -s -m 5 localhost:7070/api/m/railway/etat | head -c 300; echo
