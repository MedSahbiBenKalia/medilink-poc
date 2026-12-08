#!/bin/bash
# VM1 (Railway, Linux) : verifie ce qui est deja installe pour les 6 services et l'agent du panneau.
# Ne modifie rien. Code de sortie = nombre d'elements manquants.
#
# Usage : bash deploy/vm1/check-install.sh

RACINE="$(cd "$(dirname "$0")/../.." && pwd)"
MANQUE=0

# etat <nom> <ok|ko> <detail> [aide]
etat() {
  if [ "$2" = ok ]; then printf "  [OK]     %-22s %s\n" "$1" "$3"
  else MANQUE=$((MANQUE+1)); printf "  [MANQUE] %-22s %s\n" "$1" "$3"; [ -n "$4" ] && printf "           -> %s\n" "$4"; fi
}

echo "Machine : $(hostname)  ($(. /etc/os-release 2>/dev/null; echo "${PRETTY_NAME:-linux}"))"
echo "Depot   : $RACINE"
echo
echo "--- Logiciels"
if command -v node >/dev/null; then
  v="$(node -v | tr -d v | cut -d. -f1)"
  [ "$v" -ge 18 ] && etat "Node.js" ok "$(node -v)" || etat "Node.js" ko "$(node -v) (minimum 18)"
else etat "Node.js" ko "absent"; fi
command -v npm >/dev/null && etat "npm" ok "$(npm -v)" || etat "npm" ko "absent (vient avec Node.js)"
command -v git >/dev/null && etat "Git" ok "$(git --version | cut -d' ' -f3)" || etat "Git" ko "absent" "sudo apt-get install -y git"
command -v curl >/dev/null && etat "curl" ok "present" || etat "curl" ko "absent" "sudo apt-get install -y curl"
if command -v tailscale >/dev/null; then
  if tailscale ip -4 >/dev/null 2>&1; then etat "Tailscale" ok "connecte, $(tailscale ip -4 | head -1)"
  else etat "Tailscale" ko "installe mais non connecte" "deploy/docs/railway-troubleshooting.md"; fi
else etat "Tailscale" ko "absent"; fi
if ip -br addr 2>/dev/null | grep -q tailscale0; then etat "Tailscale (mode tun)" ok "interface tailscale0"
else etat "Tailscale (mode tun)" ko "pas d'interface tailscale0 (mode userspace)" "deploy/docs/railway-troubleshooting.md"; fi

echo
echo "--- Depot et services"
[ -d "$RACINE/.git" ] && etat "Depot MediLink" ok "branche $(git -C "$RACINE" rev-parse --abbrev-ref HEAD)" || etat "Depot MediLink" ko "pas un depot git"
for d in patient-couverture sejour-pharmacie facturation commandes; do
  S="$RACINE/services/$d"
  if [ ! -d "$S" ]; then etat "service $d" ko "dossier absent" "git pull"; continue; fi
  m=""; [ -f "$S/.env" ] || m="$m .env"; [ -d "$S/node_modules" ] || m="$m node_modules"
  [ -z "$m" ] && etat "service $d" ok ".env et node_modules presents" || etat "service $d" ko "manque :$m" "bash deploy/vm1/start-services.sh"
done
[ -s "$RACINE/panel/.token" ] && etat "Jeton du panneau" ok "panel/.token" || etat "Jeton du panneau" ko "panel/.token absent" "echo \"<jeton>\" > panel/.token"
echo "  PORT d'environnement : ${PORT:-non defini} (Railway : 8080, ignore grace a 'PORT=...' en ligne de commande)"

echo
echo "--- Etat des ports (information)"
for s in patient:8091 couverture:8092 sejour:8093 stock:8094 facturation:8095 commandes:8096 agent-panneau:7070; do
  nom="${s%%:*}"; port="${s##*:}"
  if ss -H -tln | grep -qE ":$port[[:space:]]"; then e="EN ECOUTE"; else e="ferme"; fi
  printf "  %-14s %-6s %s\n" "$nom" "$port" "$e"
done

echo
if [ "$MANQUE" -eq 0 ]; then echo "Tout est installe."; else echo "$MANQUE element(s) manquant(s)."; fi
exit "$MANQUE"
