#!/bin/bash
# VM2 (Azure, Ubuntu) : installe une fois Docker, Node.js 22 (pour l'agent du panneau) et Tailscale.
#
# Usage (depuis la racine du depot) :
#   bash deploy/vm2/linux/install.sh
#
# Relancable : ce qui est deja installe est saute.
# Ensuite : se deconnecter / reconnecter (ssh) pour utiliser docker sans sudo, puis `sudo tailscale up`.

set -e

if command -v docker >/dev/null; then
  echo "Docker deja installe."
else
  echo "--- Installation de Docker"
  curl -fsSL https://get.docker.com | sudo sh
fi
sudo usermod -aG docker "$USER"

if command -v node >/dev/null; then
  echo "Node.js deja installe."
else
  echo "--- Installation de Node.js 22"
  curl -fsSL https://deb.nodesource.com/setup_22.x | sudo -E bash -
  sudo apt-get install -y nodejs
fi

if command -v tailscale >/dev/null; then
  echo "Tailscale deja installe."
else
  echo "--- Installation de Tailscale"
  curl -fsSL https://tailscale.com/install.sh | sh
fi

echo
echo "Versions :"
docker --version
docker compose version
node --version
tailscale version | head -1
echo
echo "Etapes suivantes :"
echo "  1. exit, puis se reconnecter en ssh (groupe docker)"
echo "  2. sudo tailscale up            (ouvrir le lien affiche et se connecter au meme compte que le PC)"
echo "  3. bash deploy/vm2/linux/start-data.sh"
