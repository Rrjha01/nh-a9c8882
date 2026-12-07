#!/bin/bash
# NaukriHunter /jobs 500 fix v4: cache only plain arrays (Laravel 12 serializable_classes=false).
# Copies individual files only — never cp -a a directory onto the site root.
set -u
D=/var/www/naukrihunter
PHP=/www/server/php/83/bin/php
cd "$D" || { echo STOPPED; exit 1; }
[ -f artisan ] || { echo STOPPED; exit 1; }

U=$(ps -eo user:20,args 2>/dev/null | grep '[p]hp-fpm' | awk '$1!="root"{print $1; exit}')
[ -n "$U" ] && id "$U" >/dev/null 2>&1 || U=www-data
fixperms() { chown -R "$U:$U" database storage bootstrap/cache 2>/dev/null || true; }
cleanup() { fixperms; [ -n "${TMP:-}" ] && rm -rf "$TMP"; }
trap cleanup EXIT
echo "php-fpm user: $U"
fixperms

ok=1
for p in \
  "app/Http/Controllers/Public/JobController.php 3a1f27703ab3c7febe47985359d7473f30d265d1" \
  "app/Services/JobSearch.php 68e69e6ff5e74c025ef4a19255497bdb2ef933a5"
do
  set -- $p
  if [ ! -f "$1" ] || [ "$(git hash-object "$1")" != "$2" ]; then
    echo "LIVE_DIFFERS $1"
    ok=0
  fi
done
if [ "$ok" != 1 ]; then
  echo STOPPED
  exit 1
fi

B=storage/app/backups/dec8-jobs500-v4
mkdir -p "$B" || { echo STOPPED; exit 1; }
cp -p app/Http/Controllers/Public/JobController.php "$B/JobController.php" || { echo STOPPED; exit 1; }
cp -p app/Services/JobSearch.php "$B/JobSearch.php" || { echo STOPPED; exit 1; }

restore() {
  cp -p "$B/JobController.php" app/Http/Controllers/Public/JobController.php 2>/dev/null || true
  cp -p "$B/JobSearch.php" app/Services/JobSearch.php 2>/dev/null || true
  "$PHP" artisan optimize:clear >/dev/null 2>&1 || true
  "$PHP" artisan optimize >/dev/null 2>&1 || true
  echo STOPPED
  exit 1
}

TMP=$(mktemp -d) || { echo STOPPED; exit 1; }
if ! base64 -d <<'NH_PAYLOAD' | tar -xz -C "$TMP"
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
NH_PAYLOAD
then
  echo STOPPED
  exit 1
fi
[ -f "$TMP/app/Http/Controllers/Public/JobController.php" ] || { echo STOPPED; exit 1; }
cp -p "$TMP/app/Http/Controllers/Public/JobController.php" app/Http/Controllers/Public/JobController.php || restore
cp -p "$TMP/app/Services/JobSearch.php" app/Services/JobSearch.php || restore
"$PHP" artisan optimize:clear || restore
"$PHP" artisan cache:clear || true
"$PHP" artisan optimize || restore
systemctl reload php8.3-fpm >/dev/null 2>&1 || true
/etc/init.d/php-fpm-83 reload >/dev/null 2>&1 || true
echo ALL_DONE
