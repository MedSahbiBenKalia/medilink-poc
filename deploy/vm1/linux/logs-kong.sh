#!/bin/bash
# VM1 (Railway, Linux) : journal de la gateway Kong EN DIRECT, lisible : chaque requete sur une ligne avec l'heure, le chemin
# appele, le role, le code de reponse, la duree et l'adresse a laquelle Kong l'a transmise (ou la raison du refus).
#
# Usage :
#   bash deploy/vm1/linux/logs-kong.sh                      # les 20 dernieres requetes, puis en direct
#   bash deploy/vm1/linux/logs-kong.sh --detail             # un bloc par requete (client, route, adresse transmise, latences, correlation)
#   bash deploy/vm1/linux/logs-kong.sh --erreurs            # seulement les reponses >= 400 (401, 403, 429, 502...)
#   bash deploy/vm1/linux/logs-kong.sh --role=accueil       # un seul role
#   bash deploy/vm1/linux/logs-kong.sh --chemin=/api/stocks # seulement les chemins contenant ce texte
#   bash deploy/vm1/linux/logs-kong.sh --lignes=100         # historique plus long (--lignes=0 : seulement le direct)
#   bash deploy/vm1/linux/logs-kong.sh --sans-suivi         # affiche les dernieres requetes puis s'arrete (utilise par le panneau)
#   bash deploy/vm1/linux/logs-kong.sh --brut               # lignes JSON telles quelles
#   bash deploy/vm1/linux/logs-kong.sh --erreurs-kong       # ajoute les erreurs internes de Kong (brique injoignable, config...)
# Les options se combinent. Ctrl+C affiche un bilan (nombre de requetes par classe de code et par role).
#
# Source : fichier /tmp/kong-requests.log du conteneur, ecrit par le plugin file-log (gateway/kong.template.yml).
# La cle d'API n'est jamais affichee (seul le role l'est).

RACINE="$(cd "$(dirname "$0")/../../.." && pwd)"
CONTENEUR="${CONTENEUR:-medilink-kong}"
LIGNES=20
POUR_FORMAT=()
ERREURS_KONG=0
SANS_SUIVI=0
for a in "$@"; do
  case "$a" in
    --lignes=*) LIGNES="${a#--lignes=}" ;;
    --erreurs-kong) ERREURS_KONG=1 ;;
    --sans-suivi) SANS_SUIVI=1 ;;
    -h|--help) sed -n 2,17p "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) POUR_FORMAT+=("$a") ;;
  esac
done

if ! docker ps --format '{{.Names}}' 2>/dev/null | grep -qx "$CONTENEUR"; then
  echo "Le conteneur $CONTENEUR ne tourne pas. Le demarrer : bash deploy/vm1/linux/start-gateway.sh"
  exit 1
fi

# couleurs seulement si la sortie est un terminal (le formatteur le decide lui-meme sur sa sortie)
trap 'kill 0 2>/dev/null' EXIT

{
  if [ "$SANS_SUIVI" = 1 ]; then SUIVI="-n $LIGNES"; else SUIVI="-n $LIGNES -F"; fi
  docker exec "$CONTENEUR" sh -c "touch /tmp/kong-requests.log; tail $SUIVI /tmp/kong-requests.log 2>/dev/null" &
  if [ "$ERREURS_KONG" = 1 ] && [ "$SANS_SUIVI" = 0 ]; then
    # erreurs internes de Kong (stderr du conteneur) : affichees en rouge a part, sans JSON
    docker logs -f --tail 0 "$CONTENEUR" 2>&1 >/dev/null | grep --line-buffered -E '\[(error|crit|alert|emerg)\]' | sed -u 's/^/ERREUR KONG  /' &
  fi
  wait
} | ( cd "$RACINE" && exec node deploy/vm1/lib/kong-log.js "${POUR_FORMAT[@]}" )
