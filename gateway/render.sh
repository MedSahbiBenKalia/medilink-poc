#!/bin/sh
# MediLink - tache 10
# Remplace chaque ${VAR} de kong.template.yml par la variable d'environnement du meme nom
# (fournie par gateway/.env), ecrit /tmp/kong.yml, puis demarre Kong en mode sans base.
# Avec des arguments, execute la commande donnee a la place (ex. : kong config parse /tmp/kong.yml).
set -eu

src=/kong-config/kong.template.yml
out=/tmp/kong.yml
cp "$src" "$out"

missing=""
for var in $(grep -o '\${[A-Z_][A-Z0-9_]*}' "$src" | sort -u | sed 's/[${}]//g'); do
  val=$(printenv "$var" || true)
  if [ -z "$val" ]; then
    missing="$missing $var"
    continue
  fi
  esc=$(printf '%s' "$val" | sed 's/[|&\\]/\\&/g')
  sed -i "s|\${$var}|$esc|g" "$out"
done

if [ -n "$missing" ]; then
  echo "[medilink-kong] variables manquantes dans gateway/.env :$missing" >&2
  exit 1
fi

echo "[medilink-kong] configuration generee : $out"
export KONG_DECLARATIVE_CONFIG="$out"

if [ "$#" -gt 0 ]; then
  exec "$@"
fi
exec /docker-entrypoint.sh kong docker-start
