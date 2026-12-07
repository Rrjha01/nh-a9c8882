#!/bin/bash
# NaukriHunter /jobs query-string 500 fix (do not cache Eloquent sidebar models).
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
  "app/Http/Controllers/Public/JobController.php c4c3fcbc1dac8dbf63f18d19c85841c194c10248" \
  "app/Services/JobSearch.php ecc6515933bef8f81dd74c89b53faf988013b350"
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

B=storage/app/backups/dec8-jobs500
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
"$PHP" artisan optimize || restore
systemctl reload php8.3-fpm >/dev/null 2>&1 || true
/etc/init.d/php-fpm-83 reload >/dev/null 2>&1 || true
echo ALL_DONE
