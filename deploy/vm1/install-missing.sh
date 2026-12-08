#!/bin/bash
# VM1 (Railway, Linux) : installe ce qui manque pour les 6 services et la gateway Kong. Relancable : ce qui est deja la est saute.
#
# Usage (depuis la racine du depot, apres un `git pull`) :
#   bash deploy/vm1/install-missing.sh
#
# Ce que le script fait, dans l'ordre : curl et git, Node.js 22, Docker (client), Docker Compose (plugin), demarrage du
# service Docker s'il ne tourne pas, image Kong, puis gateway/.env a partir de la config du panneau (config/pc-3vm-kong.json).
# Il ne touche ni a Tailscale (voir deploy/docs/railway-troubleshooting.md) ni au jeton du panneau.
# Variables : CONFIG=config/pc-3vm-kong.json (config du panneau), IMAGE_KONG=kong:3.9
# Journal du service Docker lance a la main : /app/logs/dockerd.log

RACINE="$(cd "$(dirname "$0")/../.." && pwd)"
CONFIG="${CONFIG:-config/pc-3vm-kong.json}"
IMAGE_KONG="${IMAGE_KONG:-kong:3.9}"
LOGS="${LOGS:-/app/logs}"
mkdir -p "$LOGS"

SUDO=""; SUDOE=""   # SUDOE : sudo qui garde l'environnement (script NodeSource)
[ "$(id -u)" -ne 0 ] && { SUDO="sudo"; SUDOE="sudo -E"; }

titre() { echo; echo "=== $1"; }

# paquets : choisit apt, apk ou dnf selon la machine
installer_paquets() {
  if command -v apt-get >/dev/null; then $SUDO apt-get update -qq && $SUDO apt-get install -y -qq "$@"
  elif command -v apk >/dev/null; then $SUDO apk add --no-cache "$@"
  elif command -v dnf >/dev/null; then $SUDO dnf install -y -q "$@"
  else echo "  Aucun gestionnaire de paquets connu (apt, apk, dnf) : installer a la main : $*"; return 1; fi
}

# --- curl et git
titre "curl et git"
for p in curl git; do
  if command -v "$p" >/dev/null; then echo "  $p : deja installe."; else echo "  installation de $p"; installer_paquets "$p" || exit 1; fi
done

# --- Node.js
titre "Node.js 22"
if command -v node >/dev/null && [ "$(node -v | tr -d v | cut -d. -f1)" -ge 18 ]; then
  echo "  deja installe : $(node -v)"
elif command -v apt-get >/dev/null; then
  curl -fsSL https://deb.nodesource.com/setup_22.x | $SUDOE bash - && $SUDO apt-get install -y -qq nodejs
  echo "  installe : $(node -v)"
else
  echo "  Node.js absent et pas d'apt : l'installer a la main (version 18 ou plus)."; exit 1
fi

# --- Docker (client)
titre "Docker"
if command -v docker >/dev/null; then
  echo "  client deja installe : $(docker --version)"
else
  echo "  installation de Docker (script officiel get.docker.com)"
  curl -fsSL https://get.docker.com | $SUDO sh || { echo "  Echec de l'installation de Docker."; exit 1; }
  echo "  installe : $(docker --version)"
fi

# --- Docker Compose (plugin) : binaire officiel, marche sur toutes les distributions
titre "Docker Compose"
if docker compose version >/dev/null 2>&1; then
  echo "  deja installe : $(docker compose version --short)"
else
  arch="$(uname -m)"; case "$arch" in x86_64) arch=x86_64 ;; aarch64|arm64) arch=aarch64 ;; esac
  dest="/usr/local/lib/docker/cli-plugins"
  $SUDO mkdir -p "$dest"
  echo "  telechargement du plugin compose ($arch)"
  $SUDO curl -fsSL "https://github.com/docker/compose/releases/latest/download/docker-compose-linux-$arch" -o "$dest/docker-compose" && $SUDO chmod +x "$dest/docker-compose"
  docker compose version >/dev/null 2>&1 && echo "  installe : $(docker compose version --short)" || { echo "  Echec : le plugin compose ne repond pas."; exit 1; }
fi

# --- Service Docker : le demarrer s'il ne tourne pas
titre "Service Docker"
if docker info >/dev/null 2>&1; then
  echo "  deja en marche : version $(docker info --format '{{.ServerVersion}}')"
else
  echo "  le service ne repond pas : tentative de demarrage"
  if command -v systemctl >/dev/null && $SUDO systemctl start docker >/dev/null 2>&1; then :
  elif command -v service >/dev/null && $SUDO service docker start >/dev/null 2>&1; then :
  else
    # conteneur sans systemd : on lance dockerd directement (ex. boite Railway)
    nohup $SUDO dockerd > "$LOGS/dockerd.log" 2>&1 &
  fi
  for i in $(seq 1 30); do docker info >/dev/null 2>&1 && break; sleep 1; done
  if docker info >/dev/null 2>&1; then echo "  demarre : version $(docker info --format '{{.ServerVersion}}')"
  else
    echo "  ECHEC : le service Docker ne demarre pas sur cette machine (voir $LOGS/dockerd.log)."
    echo "  Sans Docker, Kong ne peut pas tourner ici : le mettre sur la VM2 (voir deploy/vm2/README.md)."
    exit 1
  fi
fi

# --- Image Kong
titre "Image $IMAGE_KONG"
if docker image inspect "$IMAGE_KONG" >/dev/null 2>&1; then
  echo "  deja telechargee."
else
  docker pull "$IMAGE_KONG" || { echo "  Echec du telechargement de $IMAGE_KONG."; exit 1; }
fi

# --- gateway/.env a partir de la config du panneau (meme code que le bouton "Appliquer la configuration")
titre "gateway/.env"
( cd "$RACINE/panel" && node ../deploy/vm1/lib/appliquer-config.js --config "$CONFIG" --machine railway ) || { echo "  Echec de l'ecriture de la configuration."; exit 1; }

titre "Controle"
bash "$RACINE/deploy/vm1/check-install.sh"
