#!/usr/bin/env bash
# Installs Docker if needed and starts (or updates) the rating site.
# Never touches other projects: if ports 80/443 are taken, the site gets its own port.
set -euo pipefail
cd "$(dirname "$0")"

if ! command -v docker >/dev/null 2>&1; then
  echo "Устанавливаю Docker..."
  curl -fsSL https://get.docker.com | sh
fi
[ -f .env ] || cp .env.example .env
mkdir -p data

get_env() { grep -E "^$1=" .env | tail -1 | cut -d= -f2- ; }
set_env() { if grep -qE "^$1=" .env; then sed -i "s|^$1=.*|$1=$2|" .env; else echo "$1=$2" >> .env; fi; }
busy() { ss -tlnH "( sport = :$1 )" | grep -q . ; }

# stop our own containers first, so our old ports do not look "taken"
docker compose --profile caddy down --remove-orphans >/dev/null 2>&1 || true

MODE=$(get_env PROXY_MODE); MODE=${MODE:-auto}
if [ "$MODE" = "auto" ]; then
  if busy 80 || busy 443; then MODE=port; else MODE=caddy; fi
fi

# a free port for the app (in Caddy mode it is only reachable from this machine)
PORT=$(get_env APP_PORT); PORT=${PORT:-8080}
if busy "$PORT"; then
  for p in 8080 8081 8090 8888 9080; do if ! busy "$p"; then PORT=$p; break; fi; done
fi
set_env APP_PORT "$PORT"

if [ "$MODE" = "caddy" ]; then
  set_env APP_BIND 127.0.0.1
  docker compose --profile caddy up -d --build
  ADDR=$(get_env SITE_ADDRESS)
  if [ "${ADDR:-:80}" = ":80" ]; then URL="http://$(hostname -I | awk '{print $1}')/"; else URL="https://${ADDR}/"; fi
else
  BIND=$(get_env APP_BIND); BIND=${BIND:-0.0.0.0}
  [ "$BIND" = "127.0.0.1" ] && [ "$(get_env PROXY_MODE)" = "auto" ] && BIND=0.0.0.0 && set_env APP_BIND 0.0.0.0
  if command -v ufw >/dev/null 2>&1 && ufw status | grep -q "Status: active"; then ufw allow "$PORT"/tcp >/dev/null; fi
  docker compose up -d --build
  URL="http://$(hostname -I | awk '{print $1}'):${PORT}/"
  echo
  echo "Порты 80/443 заняты другим проектом, их я не трогал. Сайт рейтинга работает на своём порту."
fi

if [ "$MODE" = "caddy" ] && command -v ufw >/dev/null 2>&1 && ufw status | grep -q "Status: active"; then
  ufw allow 80/tcp >/dev/null; ufw allow 443/tcp >/dev/null
fi
sleep 3
docker compose ps
echo
echo "Готово. Сайт: ${URL}"
