#!/bin/bash
# VM1 (Railway, Linux) : verifie ce qui est deja installe pour les 6 services, la gateway Kong et l'agent du panneau.
# Ne modifie rien. Code de sortie = nombre d'elements manquants.
# Pour installer ce qui manque : bash deploy/vm1/linux/install-missing.sh
#
# Usage : bash deploy/vm1/linux/check-install.sh

RACINE="$(cd "$(dirname "$0")/../../.." && pwd)"
MANQUE=0
IMAGE_KONG="kong:3.9"

# etat <nom> <ok|ko> <detail> [aide]
etat() {
  if [ "$2" = ok ]; then printf "  [OK]     %-24s %s\n" "$1" "$3"
  else MANQUE=$((MANQUE+1)); printf "  [MANQUE] %-24s %s\n" "$1" "$3"; [ -n "$4" ] && printf "           -> %s\n" "$4"; fi
}

echo "Machine : $(hostname)  ($(. /etc/os-release 2>/dev/null; echo "${PRETTY_NAME:-linux}"))"
echo "Depot   : $RACINE"
echo
echo "--- Logiciels"
if command -v node >/dev/null; then
  v="$(node -v | tr -d v | cut -d. -f1)"
  [ "$v" -ge 18 ] && etat "Node.js" ok "$(node -v)" || etat "Node.js" ko "$(node -v) (minimum 18)" "bash deploy/vm1/linux/install-missing.sh"
else etat "Node.js" ko "absent" "bash deploy/vm1/linux/install-missing.sh"; fi
command -v npm >/dev/null && etat "npm" ok "$(npm -v)" || etat "npm" ko "absent (vient avec Node.js)" "bash deploy/vm1/linux/install-missing.sh"
command -v git >/dev/null && etat "Git" ok "$(git --version | cut -d' ' -f3)" || etat "Git" ko "absent" "bash deploy/vm1/linux/install-missing.sh"
command -v curl >/dev/null && etat "curl" ok "present" || etat "curl" ko "absent" "bash deploy/vm1/linux/install-missing.sh"
if command -v tailscale >/dev/null; then
  if tailscale ip -4 >/dev/null 2>&1; then etat "Tailscale" ok "connecte, $(tailscale ip -4 | head -1)"
  else etat "Tailscale" ko "installe mais non connecte" "deploy/docs/railway-troubleshooting.md"; fi
else etat "Tailscale" ko "absent"; fi
if ip -br addr 2>/dev/null | grep -q tailscale0; then etat "Tailscale (mode tun)" ok "interface tailscale0"
else etat "Tailscale (mode tun)" ko "pas d'interface tailscale0 (mode userspace)" "deploy/docs/railway-troubleshooting.md"; fi

echo
echo "--- Docker et gateway Kong"
if command -v docker >/dev/null; then
  etat "Docker (client)" ok "$(docker --version | cut -d' ' -f3 | tr -d ,)"
  if docker info >/dev/null 2>&1; then
    etat "Docker (service)" ok "version $(docker info --format '{{.ServerVersion}}' 2>/dev/null)"
    if docker image inspect "$IMAGE_KONG" >/dev/null 2>&1; then etat "Image $IMAGE_KONG" ok "telechargee"
    else etat "Image $IMAGE_KONG" ko "pas encore telechargee" "bash deploy/vm1/linux/install-missing.sh"; fi
  else
    etat "Docker (service)" ko "le service ne repond pas" "bash deploy/vm1/linux/install-missing.sh (tente de le lancer)"
  fi
  docker compose version >/dev/null 2>&1 && etat "Docker Compose" ok "$(docker compose version --short)" || etat "Docker Compose" ko "plugin absent" "bash deploy/vm1/linux/install-missing.sh"
else
  etat "Docker (client)" ko "absent" "bash deploy/vm1/linux/install-missing.sh"
fi
[ -f "$RACINE/gateway/.env" ] && etat "gateway/.env" ok "present" || etat "gateway/.env" ko "absent" "bash deploy/vm1/linux/install-missing.sh (ou start-gateway.sh) l'ecrit depuis la config du panneau"
grep -qs "\"gateway\"" "$RACINE/panel/config/pc-4vm.json" && etat "Config pc-4vm.json" ok "gateway sur la machine railway" || etat "Config pc-4vm.json" ko "absente" "git pull"

echo
echo "--- Depot et services"
[ -d "$RACINE/.git" ] && etat "Depot MediLink" ok "branche $(git -C "$RACINE" rev-parse --abbrev-ref HEAD)" || etat "Depot MediLink" ko "pas un depot git"
for d in patient-couverture sejour-pharmacie facturation commandes; do
  S="$RACINE/services/$d"
  if [ ! -d "$S" ]; then etat "service $d" ko "dossier absent" "git pull"; continue; fi
  m=""; [ -f "$S/.env" ] || m="$m .env"; [ -d "$S/node_modules" ] || m="$m node_modules"
  [ -z "$m" ] && etat "service $d" ok ".env et node_modules presents" || etat "service $d" ko "manque :$m" "bash deploy/vm1/linux/start-services.sh"
done
[ -s "$RACINE/panel/.token" ] && etat "Jeton du panneau" ok "panel/.token" || etat "Jeton du panneau" ko "panel/.token absent" "echo \"<jeton>\" > panel/.token"
echo "  PORT d'environnement : ${PORT:-non defini} (Railway : 8080, ignore grace a 'PORT=...' en ligne de commande)"

echo
echo "--- Etat des ports (information)"
for s in kong-proxy:8000 kong-admin:8001 patient:8091 couverture:8092 sejour:8093 stock:8094 facturation:8095 commandes:8096 agent-panneau:7070; do
  nom="${s%%:*}"; port="${s##*:}"
  if ss -H -tln 2>/dev/null | grep -qE ":$port[[:space:]]"; then e="EN ECOUTE"; else e="ferme"; fi
  printf "  %-14s %-6s %s\n" "$nom" "$port" "$e"
done

echo
if [ "$MANQUE" -eq 0 ]; then echo "Tout est installe."; else echo "$MANQUE element(s) manquant(s) : bash deploy/vm1/linux/install-missing.sh"; fi
exit "$MANQUE"
