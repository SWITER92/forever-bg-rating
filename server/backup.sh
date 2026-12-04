#!/usr/bin/env bash
# Copies the database into backups/ with the date in the name. Keeps the last 14.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p backups
f="backups/rating-$(date +%Y%m%d-%H%M).db"
docker compose exec -T app python -c "import sqlite3; s=sqlite3.connect('/data/rating.db'); d=sqlite3.connect('/data/backup.tmp'); s.backup(d); d.close()"
mv data/backup.tmp "$f"
ls -1t backups/rating-*.db | tail -n +15 | xargs -r rm --
echo "Копия: $f"
