#!/bin/bash
# VM1 (Railway, Linux) : liste les services en marche (patient, couverture, sejour, stock, facturation, commandes),
# la gateway Kong (conteneur, ports, routes), l'agent du panneau et l'etat de Tailscale.
#
# Usage : bash deploy/vm1/linux/status.sh

SERVICES="patient:8091 couverture:8092 sejour:8093 stock:8094 facturation:8095 commandes:8096"

# pid du programme qui ecoute sur un port (vide si personne)
pid_du_port() {
  ss -H -tlnp | grep -E ":$1[[:space:]]" | grep -o 'pid=[0-9]*' | head -1 | cut -d= -f2
}

printf "%-13s %-6s %-8s %-10s %s\n" SERVICE PORT PID ETAT SANTE
for s in $SERVICES; do
  nom="${s%%:*}"; port="${s##*:}"
  pid="$(pid_du_port "$port")"
  if [ -n "$pid" ]; then
    sante="$(curl -s -m 5 "localhost:$port/health" || echo "ne repond pas")"
    printf "%-13s %-6s %-8s %-10s %s\n" "$nom" "$port" "$pid" "EN MARCHE" "$sante"
  else
    printf "%-13s %-6s %-8s %-10s %s\n" "$nom" "$port" "-" "ARRETE" "-"
  fi
done

echo
# --- Gateway Kong (Docker)
etat_kong="$(docker inspect -f '{{.State.Status}} / sante {{.State.Health.Status}}' medilink-kong 2>/dev/null)"
if [ -n "$etat_kong" ]; then
  echo "Gateway Kong     : $etat_kong (proxy 8000, admin 8001)"
  if [ "$(curl -s -m 5 -o /dev/null -w '%{http_code}' localhost:8001/status)" = "200" ]; then
    echo "                   $(curl -s -m 5 localhost:8001/services | grep -o '"name"' | wc -l) services, $(curl -s -m 5 localhost:8001/routes | grep -o '"name"' | wc -l) routes, $(curl -s -m 5 localhost:8001/consumers | grep -o '"username"' | wc -l) consommateurs ; journal : bash deploy/vm1/linux/logs-kong.sh"
  else
    echo "                   l'API d'administration ne repond pas"
  fi
else
  echo "Gateway Kong     : ARRETEE (bash deploy/vm1/linux/start-gateway.sh)"
fi

echo
pid="$(pid_du_port 7070)"
if [ -n "$pid" ]; then echo "Agent du panneau : EN MARCHE (port 7070, pid $pid)"; else echo "Agent du panneau : ARRETE"; fi

if ip -br addr | grep -q tailscale0; then
  echo "Tailscale        : mode tun OK ($(ip -br addr | grep tailscale0 | awk '{print $3}'))"
else
  echo "Tailscale        : PAS d'interface tailscale0 (mode userspace) : les services ne joindront pas le PC."
  echo "                   Voir deploy/docs/railway-troubleshooting.md"
fi
