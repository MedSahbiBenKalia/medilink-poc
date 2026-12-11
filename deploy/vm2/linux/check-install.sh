#!/bin/bash
# VM2 (Azure, Ubuntu) : verifie ce qui est deja installe pour les donnees (Docker, PostgreSQL, RabbitMQ, Mailpit)
# et pour l'agent du panneau. Ne modifie rien. Code de sortie = nombre d'elements manquants.
# Pour installer ce qui manque : bash deploy/vm2/linux/install.sh (saute ce qui est deja la).
#
# Usage : bash deploy/vm2/linux/check-install.sh

RACINE="$(cd "$(dirname "$0")/../../.." && pwd)"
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
if command -v docker >/dev/null; then
  etat "Docker" ok "$(docker --version | cut -d' ' -f3 | tr -d ,)"
  docker compose version >/dev/null 2>&1 && etat "Docker Compose" ok "$(docker compose version --short)" || etat "Docker Compose" ko "plugin absent" "bash deploy/vm2/linux/install.sh"
  if docker info >/dev/null 2>&1; then etat "Docker sans sudo" ok "groupe docker actif"
  else etat "Docker sans sudo" ko "daemon inaccessible pour $USER" "se reconnecter en ssh (groupe docker) ou : sudo systemctl start docker"; fi
else
  etat "Docker" ko "absent" "bash deploy/vm2/linux/install.sh"
fi
if command -v node >/dev/null; then
  v="$(node -v | tr -d v | cut -d. -f1)"
  [ "$v" -ge 18 ] && etat "Node.js" ok "$(node -v) (conseille 22)" || etat "Node.js" ko "$(node -v) (minimum 18)" "bash deploy/vm2/linux/install.sh"
else etat "Node.js" ko "absent" "bash deploy/vm2/linux/install.sh"; fi
command -v git >/dev/null && etat "Git" ok "$(git --version | cut -d' ' -f3)" || etat "Git" ko "absent" "sudo apt-get install -y git"
if command -v tailscale >/dev/null; then
  if tailscale ip -4 >/dev/null 2>&1; then etat "Tailscale" ok "connecte, $(tailscale ip -4 | head -1)"
  else etat "Tailscale" ko "installe mais non connecte" "sudo tailscale up"; fi
else etat "Tailscale" ko "absent" "bash deploy/vm2/linux/install.sh"; fi

echo
echo "--- Depot et donnees"
[ -d "$RACINE/.git" ] && etat "Depot MediLink" ok "branche $(git -C "$RACINE" rev-parse --abbrev-ref HEAD)" || etat "Depot MediLink" ko "pas un depot git"
[ -f "$RACINE/infra/.env" ] && etat "infra/.env" ok "present" || etat "infra/.env" ko "absent" "bash deploy/vm2/linux/start-data.sh (le cree)"
grep -qs '"id": "vm2"' "$RACINE"/panel/config/pc-2vm.json "$RACINE"/panel/config/pc-3vm.json "$RACINE"/panel/config/pc-3vm-kong.json "$RACINE"/panel/config/pc-4vm.json && etat "Config machine vm2" ok "panel/config/pc-2vm.json a pc-4vm.json" || etat "Config machine vm2" ko "absente" "git pull"
[ -s "$RACINE/panel/.token" ] && etat "Jeton du panneau" ok "panel/.token" || etat "Jeton du panneau" ko "panel/.token absent" "echo \"<jeton>\" > panel/.token"
if command -v docker >/dev/null && docker info >/dev/null 2>&1; then
  n="$(cd "$RACINE/infra" && docker compose --profile all ps -q 2>/dev/null | wc -l)"
  [ "$n" -ge 3 ] && etat "Conteneurs infra" ok "$n en marche" || etat "Conteneurs infra" ko "$n en marche sur 3" "bash deploy/vm2/linux/start-data.sh"
fi

echo
echo "--- Etat des ports (information)"
for s in postgres:5432 rabbitmq-amqp:5672 rabbitmq-console:15672 mailpit-smtp:1025 mailpit-web:8025 agent-panneau:7070; do
  nom="${s%%:*}"; port="${s##*:}"
  if ss -H -tln | grep -qE ":$port[[:space:]]"; then e="EN ECOUTE"; else e="ferme"; fi
  printf "  %-18s %-6s %s\n" "$nom" "$port" "$e"
done

echo
if [ "$MANQUE" -eq 0 ]; then echo "Tout est installe."; else echo "$MANQUE element(s) manquant(s)."; fi
exit "$MANQUE"
