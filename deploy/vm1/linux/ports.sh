#!/bin/bash
# VM1 (Railway, Linux) : liste tous les ports TCP en ecoute avec le programme qui les tient.
# Les ports MediLink (8000-8002 : Kong, 8091 a 8096 : services, 7070 : agent du panneau) sont marques d'une etoile.
#
# Usage : bash deploy/vm1/linux/ports.sh

printf "%-2s %-7s %-26s %s\n" "" PORT ADRESSE PROGRAMME
ss -H -tlnp | while read -r etat rq sq local peer users; do
  port="${local##*:}"
  prog="$(echo "$users" | sed -E 's/users:\(\("([^"]+)",pid=([0-9]+).*/\1 (pid \2)/')"
  echo "$port|$local|$prog"
done | sort -n -t'|' -k1,1 -u | while IFS='|' read -r port local prog; do
  marque=" "
  case "$port" in 7070|8000|8001|8002|8091|8092|8093|8094|8095|8096) marque="*";; esac
  printf "%-2s %-7s %-26s %s\n" "$marque" "$port" "$local" "$prog"
done
