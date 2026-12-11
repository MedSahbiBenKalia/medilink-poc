#!/bin/bash
# VM1 (Railway, Linux) : configure et demarre les 6 services Node MediLink.
#
# Usage (depuis la racine du depot, apres un `git pull`) :
#   bash deploy/vm1/linux/start-services.sh
#   PC=100.106.0.1 bash deploy/vm1/linux/start-services.sh     # autre adresse du PC
#   DATA=100.106.0.3 bash deploy/vm1/linux/start-services.sh   # PostgreSQL + RabbitMQ sur la VM2 Azure
#
# Prerequis :
#   - tailscaled en mode tun (interface tailscale0), voir deploy/docs/railway-troubleshooting.md
#   - ESB Soins en marche sur le PC ; PostgreSQL et RabbitMQ sur le PC ou sur la VM2 (DATA), ports ouverts
#
# Le script peut etre relance a volonte : il arrete d'abord les services deja lances.
# Les fichiers .env sont crees a partir de .env.example (jamais commites).
# Logs : /app/logs/<service>.log

PC="${PC:-100.106.0.1}"                      # adresse Tailscale du PC (ESB Soins)
DATA="${DATA:-$PC}"                          # machine des donnees (PostgreSQL, RabbitMQ) : le PC par defaut
RACINE="$(cd "$(dirname "$0")/../../.." && pwd)"
SVC="$RACINE/services"
LOGS="${LOGS:-/app/logs}"
mkdir -p "$LOGS"

# --- Verifications ---
ip -br addr | grep -q tailscale0 || echo "ATTENTION : pas d'interface tailscale0 : les connexions vers le PC et la VM2 vont echouer"
timeout 5 bash -c "</dev/tcp/$DATA/5432" && echo "PostgreSQL ($DATA:5432) : OPEN" || echo "PostgreSQL ($DATA:5432) : CLOSED"

# --- Fonctions ---
# setenv <fichier> <cle> <valeur> : remplace la cle dans le fichier, ou l'ajoute
setenv() { grep -q "^$2=" "$1" && sed -i "s|^$2=.*|$2=$3|" "$1" || echo "$2=$3" >> "$1"; }
# prep <dossier> : cree le .env et installe les dependances
prep()   { cd "$SVC/$1" || exit 1; [ -f .env ] || cp .env.example .env; npm install --omit=dev --silent; }
# lance <dossier> <nom-log> <commande...> : demarre en arriere-plan
lance()  { cd "$SVC/$1" || exit 1; nohup "${@:3}" > "$LOGS/$2.log" 2>&1 & }

# --- Arret des services deja lances ---
pkill -f "node src/" 2>/dev/null
sleep 1

# --- Facturation (8095) et Commandes (8096) ---
# PORT est deja defini dans l'environnement Railway (8080) et dotenv ne l'ecrase pas :
# on le passe donc explicitement sur la ligne de commande.
prep facturation
setenv .env DB_HOST "$DATA"
lance facturation facturation env PORT=8095 node src/server.js

prep commandes
setenv .env DB_HOST "$DATA"
lance commandes commandes env PORT=8096 node src/server.js

# --- Patient (8091) et Couverture (8092) ---
prep patient-couverture
setenv .env DB_URL "postgres://$DATA:5432/soins"
setenv .env ESB_SOINS_URL "http://$PC:8081/esb-soins"
setenv .env ESB_MODE real
lance patient-couverture patient npm run patient
lance patient-couverture couverture npm run couverture

# --- Sejour (8093) et Stock (8094) ---
prep sejour-pharmacie
setenv .env DB_URL "postgres://$DATA:5432/soins"
setenv .env ESB_SOINS_URL "http://$PC:8081/esb-soins"
setenv .env ESB_MODE real
setenv .env RABBITMQ_URL "amqp://medilink:medilink@$DATA:5672"
lance sejour-pharmacie sejour npm run sejour
lance sejour-pharmacie stock npm run stock

# --- Controle ---
sleep 5
for p in 8091 8092 8093 8094 8095 8096; do
  echo "port $p : $(curl -s -m 10 localhost:$p/health || echo PAS DE REPONSE)"
done
