#!/bin/bash
# VM1 (Railway, Linux) : demarre la gateway Kong (Docker, mode sans base) a cote des 6 services.
#
# Usage (depuis la racine du depot, apres un `git pull` et `bash deploy/vm1/linux/install-missing.sh`) :
#   bash deploy/vm1/linux/start-gateway.sh
#   CONFIG=config/pc-4vm.json bash deploy/vm1/linux/start-gateway.sh     # autre config du panneau
#
# Ecrit gateway/.env a partir de la config du panneau (adresses Tailscale des briques), recree le conteneur
# medilink-kong, attend qu'il soit en bonne sante, puis fait un controle (une requete sans cle doit donner 401).
# Point d'entree : http://100.106.0.2:8000/api/...   Administration : http://localhost:8001 (sur la boite)
# Journal des requetes en direct : bash deploy/vm1/linux/logs-kong.sh

RACINE="$(cd "$(dirname "$0")/../../.." && pwd)"
CONFIG="${CONFIG:-config/pc-4vm.json}"

if ! docker info >/dev/null 2>&1; then
  echo "ERREUR : Docker ne repond pas. Lancer : bash deploy/vm1/linux/install-missing.sh"
  exit 1
fi
if ip -br addr 2>/dev/null | grep -q tailscale0; then :; else
  echo "ATTENTION : pas d'interface tailscale0 : Kong ne joindra pas le PC (ESB, Camunda). Voir deploy/docs/railway-troubleshooting.md"
fi

echo "--- Configuration (panneau : $CONFIG)"
( cd "$RACINE/panel" && node ../deploy/vm1/lib/appliquer-config.js --config "$CONFIG" --machine railway ) || exit 1

echo
echo "--- Demarrage de Kong"
cd "$RACINE/gateway" || exit 1
docker compose up -d --force-recreate --wait --wait-timeout 90 || { echo "ERREUR : Kong n'est pas en bonne sante. Journal : docker compose logs --tail 30 kong"; docker compose logs --tail 30 kong; exit 1; }

echo
echo "--- Controle"
sleep 1
code="$(curl -s -m 10 -o /dev/null -w '%{http_code}' localhost:8000/api/patients/IPG-0001)"
if [ "$code" = "401" ]; then echo "Sans cle : 401 (attendu) : la gateway repond et refuse bien."
else echo "ATTENTION : sans cle, code $code (attendu 401)"; fi
echo "Services : $(curl -s -m 10 localhost:8001/services | grep -o '"name"' | wc -l) | Routes : $(curl -s -m 10 localhost:8001/routes | grep -o '"name"' | wc -l) | Consommateurs : $(curl -s -m 10 localhost:8001/consumers | grep -o '"username"' | wc -l)"
echo "Depuis le PC : .\\deploy\\tests\\vm1\\test-gateway.ps1"
