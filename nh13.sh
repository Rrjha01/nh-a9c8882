#!/bin/bash
# NaukriHunter nh13: fix "attempt to write a readonly database" (HTTP 500).
# Makes the database folder/files writable by the php-fpm user that serves naukrihunter.com.
# Backs up owners/modes first; restores them if the site does not come back.
# Never touches mail, DNS, SSL, nginx config or database contents.
set -u
D=/var/www/naukrihunter
PHP=/www/server/php/83/bin/php
SITE=https://naukrihunter.com
cd "$D" || { echo "STOPPED cannot cd $D"; exit 1; }
[ -f database/database.sqlite ] || { echo "STOPPED database missing"; exit 1; }
FI='Module "fileinfo" is already loaded'
TMP=$(mktemp -d)

# ---------- 1. which user serves naukrihunter? ----------
VH=$(ls /www/server/panel/vhost/nginx/*naukrihunter*.conf 2>/dev/null | head -1)
FP=$( [ -n "$VH" ] && grep -hE '^\s*fastcgi_pass' "$VH" | head -1 | awk '{print $2}' | tr -d ';' )
SOCK=""; PORT=""
case "$FP" in
  unix:*) SOCK=${FP#unix:} ;;
  /*) SOCK=$FP ;;
  include) SOCK="" ;;
  *:*) PORT=${FP##*:} ;;
esac
# aaPanel style: include enable-php-83.conf -> fastcgi_pass unix:/tmp/php-cgi-83.sock
if [ -z "$SOCK" ] && [ -z "$PORT" ] && [ -n "$VH" ]; then
  EN=$(grep -hoE 'enable-php[-0-9a-z]*\.conf' "$VH" | head -1)
  if [ -n "$EN" ] && [ -f "/www/server/nginx/conf/$EN" ]; then
    FP2=$(grep -hE '^\s*fastcgi_pass' "/www/server/nginx/conf/$EN" | head -1 | awk '{print $2}' | tr -d ';')
    case "$FP2" in unix:*) SOCK=${FP2#unix:};; /*) SOCK=$FP2;; *:*) PORT=${FP2##*:};; esac
  fi
fi
POOL=""; HOW=""
for c in /www/server/php/*/etc/php-fpm.d/*.conf /www/server/php/*/etc/php-fpm.conf /etc/php/*/fpm/pool.d/*.conf; do
  [ -f "$c" ] || continue
  L=$(grep -hE '^\s*listen\s*=' "$c" | head -1 | sed 's/^\s*listen\s*=\s*//' | tr -d ' ;')
  [ -n "$L" ] || continue
  L=${L#unix:}
  if { [ -n "$SOCK" ] && [ "$L" = "$SOCK" ]; } || { [ -n "$PORT" ] && [ "${L##*:}" = "$PORT" ]; }; then POOL=$c; HOW="vhost socket"; break; fi
done
U=""; G=""
if [ -n "$POOL" ]; then
  U=$(grep -hE '^\s*user\s*=' "$POOL" | head -1 | sed 's/.*=\s*//' | tr -d ' ')
  G=$(grep -hE '^\s*group\s*=' "$POOL" | head -1 | sed 's/.*=\s*//' | tr -d ' ')
fi
if [ -z "$U" ]; then
  U=$(ps -eo user:20,args 2>/dev/null | grep '[p]hp-fpm: pool' | awk '$1!="root"{print $1; exit}')
  [ -n "$U" ] && HOW="ps workers"
fi
if [ -z "$U" ]; then U=$(stat -c %U storage 2>/dev/null); HOW="owner of storage"; fi
# if the socket itself is owned by someone else and readable by its owner only, workers still run as pool user
[ -n "$U" ] && id "$U" >/dev/null 2>&1 || { echo "STOPPED could not detect php-fpm user"; rm -rf "$TMP"; exit 1; }
[ -n "$G" ] && getent group "$G" >/dev/null 2>&1 || G=$(id -gn "$U")
echo "php-fpm pool: ${POOL:-?} (${HOW:-?}) | site runs as: $U:$G"
echo "before: $(stat -c '%A %U:%G %n' database database/database.sqlite database/*-wal database/*-shm database/*-journal 2>/dev/null | tr '\n' ' ')"

# ---------- 2. backup owners/modes ----------
B=storage/app/backups/dec13-db-perms; mkdir -p "$B"
STAMP=$(date +%Y%m%d-%H%M%S)
PERM="$B/perms.$STAMP.txt"
find database storage bootstrap/cache -maxdepth 1 \( -path database -o -path 'database/*' \) -printf '%U:%G %m %p\n' > "$PERM" 2>/dev/null
stat -c '%U:%G %a %n' storage bootstrap/cache >> "$PERM" 2>/dev/null
echo "backup of owners/modes: $PERM"
cp -p database/database.sqlite "$B/database.sqlite.$STAMP" 2>/dev/null

restore() {
  while read -r og m p; do [ -e "$p" ] || continue; chown "$og" "$p" 2>/dev/null; chmod "$m" "$p" 2>/dev/null; done < "$PERM"
}

# ---------- 3. fix ----------
chown "$U:$G" database
chmod 775 database
for f in database/*.sqlite database/*.sqlite-* database/*.sqlite3 database/*.db database/*-wal database/*-shm database/*-journal; do
  [ -f "$f" ] && { chown "$U:$G" "$f"; chmod 664 "$f"; }
done
chown -R "$U:$G" storage bootstrap/cache 2>/dev/null
chmod -R ug+rwX storage bootstrap/cache 2>/dev/null
# also: files created by root in database/ (e.g. -wal/-shm) are handled above
echo "after:  $(stat -c '%A %U:%G %n' database database/database.sqlite database/*-wal database/*-shm database/*-journal 2>/dev/null | tr '\n' ' ')"

# can that user actually write the database folder?
if command -v runuser >/dev/null 2>&1; then
  if runuser -u "$U" -- test -w database && runuser -u "$U" -- test -w database/database.sqlite; then echo "write test as $U: OK"; else echo "write test as $U: NOT WRITABLE"; fi
fi

# ---------- 4. check ----------
sleep 2
code() { local c; c=$(curl -s -o /dev/null -m 30 -L -w '%{http_code}' "$1" 2>/dev/null); echo "${c:-000}"; }
OK=1
for p in / /jobs; do c=$(code "$SITE$p"); echo "  $p -> $c"; [ "$c" = "200" ] || OK=0; done

# job URLs 636 / 637 (read-only lookup)
cat > "$TMP/u.php" << 'NH13PHP'
<?php
$p = new PDO('sqlite:file:'.getcwd().'/database/database.sqlite?mode=ro');
foreach ([636, 637] as $id) {
    $s = $p->prepare('select slug from job_posts where id = ?'); $s->execute([$id]); $slug = $s->fetchColumn();
    if (! $slug) { continue; }
    $city = '';
    try { $q = $p->prepare('select c.slug from job_post_locations l join cities c on c.id = l.city_id where l.job_post_id = ? limit 1'); $q->execute([$id]); $city = (string) $q->fetchColumn(); } catch (Throwable $e) {}
    echo $id.'|/jobs/'.$slug.($city !== '' ? '-'.$city : '').'-'.$id."\n";
}
NH13PHP
JU=$("$PHP" "$TMP/u.php" 2>/dev/null | grep -E '^63[67]\|')
# fix ownership of anything the root-run PHP may have created
for f in database/*.sqlite-* database/*-wal database/*-shm database/*-journal; do [ -f "$f" ] && chown "$U:$G" "$f" && chmod 664 "$f"; done
chown -R "$U:$G" storage bootstrap/cache 2>/dev/null

JOBURLS=""
while IFS='|' read -r id path; do
  [ -n "$id" ] || continue
  c=$(code "$SITE$path")
  echo "  job $id: $SITE$path -> $c"
  JOBURLS="$JOBURLS $SITE$path"
  [ "$c" = "200" ] || OK=0
done <<< "$JU"

# if guessed path failed, try to find the real link from the jobs listing
if [ "$OK" != "1" ]; then
  L=$(curl -s -m 30 -L "$SITE/jobs" 2>/dev/null | grep -oE 'href="[^"]*/jobs/[^"]*-63[67]"' | sed -E 's/^href="//; s/"$//' | sort -u)
  if [ -n "$L" ]; then
    OK=1
    for p in / /jobs; do c=$(code "$SITE$p"); [ "$c" = "200" ] || OK=0; done
    for u in $L; do case "$u" in http*) ;; *) u="$SITE$u";; esac; c=$(code "$u"); echo "  $u -> $c"; [ "$c" = "200" ] || OK=0; done
  fi
fi

if [ "$OK" = "1" ]; then
  echo "SITE_FIXED"
else
  echo "not fixed -> restoring previous owners/modes"
  restore
  echo "pool user: $U:$G"
  ls -la database | head -12
  LL=$(ls -t storage/logs/*.log 2>/dev/null | head -1)
  [ -n "$LL" ] && grep -a '\.ERROR' "$LL" | tail -1 | cut -c1-170 | grep -vF "$FI"
  echo "STILL_DOWN"
fi
rm -rf "$TMP"
