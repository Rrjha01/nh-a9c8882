#!/bin/bash
# NaukriHunter nh14: SEO / Google readiness check + safe improvements.
#  1) verifies robots.txt, sitemap (job URLs), no noindex, canonical, JobPosting JSON-LD on jobs 636 and 637
#  2) IndexNow: writes the key file and pings Bing/Yandex once for all live jobs (if the command exists)
#  3) speed: turns on Laravel config/route/view/event caches (undone automatically if anything breaks or gets slower)
# No database content is changed. Never touches mail, DNS, SSL or nginx. Own files are given back to the php-fpm user.
set -u
D=${NH14_DIR:-/var/www/naukrihunter}
PHP=${NH14_PHP:-/www/server/php/83/bin/php}
SITE=${NH14_SITE:-https://naukrihunter.com}
JOBIDS=${NH14_JOBIDS:-"636 637"}
U=${NH14_USER:-www-data}
cd "$D" || { echo "STOPPED cannot cd $D"; exit 1; }
[ -f artisan ] || { echo "STOPPED artisan missing"; exit 1; }
id "$U" >/dev/null 2>&1 || U=$(stat -c %U storage)
G=$U
FI='Module "fileinfo" is already loaded'
TMP=$(mktemp -d)
NEWKEY=""
fixperms() {
  chown -R "$U:$G" database storage bootstrap/cache 2>/dev/null
  chmod 775 database 2>/dev/null; chmod 664 database/*.sqlite* 2>/dev/null
  chmod -R ug+rwX storage bootstrap/cache 2>/dev/null
  [ -n "$NEWKEY" ] && [ -f "public/$NEWKEY.txt" ] && chown "$U:$G" "public/$NEWKEY.txt" 2>/dev/null
  return 0
}
trap 'fixperms; rm -rf "$TMP"' EXIT
if command -v runuser >/dev/null 2>&1 && runuser -u "$U" -- test -w storage/logs 2>/dev/null; then AS="runuser -u $U --"; else AS=""; fi
flt() { grep -vF "$FI" || true; }
art() { $AS "$PHP" artisan "$@" 2>&1 | flt; }
fixperms
B=storage/app/backups/dec13-seo; mkdir -p "$B"; STAMP=$(date +%Y%m%d-%H%M%S)
tar czf "$B/bootstrap-cache.$STAMP.tgz" bootstrap/cache 2>/dev/null
echo "== nh14 $(date '+%d %b %H:%M') IST | site user: $U | backup: $B =="
OKALL=1
bad() { OKALL=0; echo "  PROBLEM: $*"; }

# ---------- JobPosting validator (Google required + recommended fields) ----------
cat > "$TMP/val.php" << 'NH14VAL'
<?php
$html = file_get_contents($argv[1]);
$own = ['naukrihunter', 'hiredesk', 'galaxyresource', 'optistaff', 'bharthr', 'zeevika'];
preg_match_all('#<script[^>]+application/ld\+json[^>]*>(.*?)<\/script>#s', $html, $m);
$jp = [];
foreach ($m[1] as $b) {
    $j = json_decode($b, true);
    if (! is_array($j)) { echo "INVALID_JSON_LD\n"; exit(1); }
    $items = isset($j['@graph']) ? $j['@graph'] : (isset($j[0]) ? $j : [$j]);
    foreach ($items as $it) { if (($it['@type'] ?? '') === 'JobPosting') { $jp[] = $it; } }
}
if (count($jp) !== 1) { echo 'JobPosting blocks found: '.count($jp)."\n"; exit(1); }
$j = $jp[0]; $p = []; $soft = [];
foreach (['title', 'description', 'datePosted', 'validThrough', 'employmentType', 'identifier', 'directApply'] as $k) { if (! isset($j[$k]) || $j[$k] === '' || $j[$k] === null) { $p[] = "missing $k"; } }
if (strlen(strip_tags((string) ($j['description'] ?? ''))) < 100) { $p[] = 'description too short'; }
if (($j['description'] ?? '') === strip_tags((string) ($j['description'] ?? ''))) { $soft[] = 'description is plain text (HTML preferred)'; }
$o = $j['hiringOrganization'] ?? [];
foreach (['name', 'sameAs', 'logo'] as $k) { if (empty($o[$k])) { $p[] = "hiringOrganization.$k missing"; } }
$n = preg_replace('/[^a-z]/', '', mb_strtolower((string) ($o['name'] ?? '')));
$isown = false; foreach ($own as $f) { if ($n !== '' && str_contains($n, $f)) { $isown = true; } }
if (! $isown) { $p[] = 'hiringOrganization is not one of our own companies: '.($o['name'] ?? '?'); }
$addr = $j['jobLocation']['address'] ?? null;
if (! $addr && ($j['jobLocationType'] ?? '') !== 'TELECOMMUTE') { $p[] = 'no jobLocation'; }
if ($addr) {
    foreach (['addressLocality', 'addressRegion', 'addressCountry'] as $k) { if (empty($addr[$k])) { $p[] = "address.$k missing"; } }
    if (($addr['addressCountry'] ?? '') !== 'IN') { $p[] = 'addressCountry is not IN'; }
    foreach (['streetAddress', 'postalCode'] as $k) { if (empty($addr[$k])) { $soft[] = "address.$k missing (recommended)"; } }
}
$s = $j['baseSalary'] ?? null;
if ($s) {
    if (($s['currency'] ?? '') !== 'INR') { $p[] = 'salary currency is not INR'; }
    if (($s['value']['unitText'] ?? '') === '') { $p[] = 'salary unitText missing'; }
    if (! isset($s['value']['minValue']) && ! isset($s['value']['value'])) { $p[] = 'salary value missing'; }
} else { $soft[] = 'no baseSalary (recommended)'; }
$now = time();
if (strtotime((string) ($j['datePosted'] ?? '')) > $now + 86400) { $p[] = 'datePosted is in the future'; }
if (strtotime((string) ($j['validThrough'] ?? '')) < $now) { $p[] = 'validThrough is in the past'; }
if (preg_match('/Mirzapur Electrical|\bMEI\b/', strip_tags(json_encode($j)))) { $p[] = 'client name found'; }
if ($p) { echo 'PROBLEMS: '.implode('; ', $p).($soft ? ' | notes: '.implode('; ', $soft) : '')."\n"; exit(1); }
echo 'JOBPOSTING_OK org='.$o['name'].' | '.($addr['addressLocality'] ?? 'remote').' | '.($s ? $s['currency'].' '.($s['value']['minValue'] ?? '').'-'.($s['value']['maxValue'] ?? '').' /'.($s['value']['unitText'] ?? '') : 'no salary').($soft ? ' | notes: '.implode('; ', $soft) : '')."\n";
NH14VAL

code() { curl -s -o /dev/null -m 60 -L -w '%{http_code}' "$1" 2>/dev/null; }
ttfb() { for i in 1 2 3; do curl -s -o /dev/null -m 60 -w '%{time_starttransfer}\n' "$1"; done | sort -n | sed -n 2p; }

# ---------- verification (used before and after changes) ----------
verify() {
  local quiet=${1:-}
  OKALL=1
  curl -s -m 30 "$SITE/robots.txt" -o "$TMP/robots.txt"
  grep -qi '^Sitemap:' "$TMP/robots.txt" && ROB="sitemap listed" || { ROB="NO sitemap line"; bad "robots.txt has no Sitemap line"; }
  grep -qiE '^Disallow:\s*/\s*$' "$TMP/robots.txt" && bad "robots.txt blocks the whole site"
  curl -s -m 40 "$SITE/sitemap.xml" -o "$TMP/sitemap.xml"; curl -s -m 60 "$SITE/sitemaps/jobs.xml" -o "$TMP/jobs.xml"
  NJ=$(grep -c '<loc>' "$TMP/jobs.xml")
  [ "$NJ" -gt 0 ] || bad "jobs sitemap is empty"
  [ -n "$quiet" ] || echo "robots.txt: $ROB | sitemap.xml: $(grep -c '<loc>' "$TMP/sitemap.xml") sitemaps | jobs.xml: $NJ job URLs"
  for id in $JOBIDS; do
    U1=$(grep -oE "<loc>[^<]*-$id</loc>" "$TMP/jobs.xml" | sed 's/<[^>]*>//g' | head -1)
    if [ -z "$U1" ]; then bad "job $id is not in the sitemap"; continue; fi
    curl -s -m 60 -L -D "$TMP/h$id.txt" -o "$TMP/p$id.html" "$U1"
    CODE=$(grep -i '^HTTP' "$TMP/h$id.txt" | tail -1 | awk '{print $2}')
    NOIDX=ok
    grep -qiE '<meta[^>]+name="(robots|googlebot)"[^>]+noindex' "$TMP/p$id.html" && { NOIDX="NOINDEX"; bad "job $id has meta noindex"; }
    grep -qi '^x-robots-tag:.*noindex' "$TMP/h$id.txt" && { NOIDX="NOINDEX-HEADER"; bad "job $id has X-Robots-Tag noindex"; }
    CAN=$(grep -oE '<link rel="canonical" href="[^"]+"' "$TMP/p$id.html" | head -1 | sed 's/.*href="//; s/"$//')
    if [ "$CAN" = "$U1" ]; then CANS="canonical ok"; else CANS="canonical differs"; bad "job $id canonical is $CAN"; fi
    [ "$CODE" = "200" ] || bad "job $id returns HTTP $CODE"
    V=$("$PHP" "$TMP/val.php" "$TMP/p$id.html" 2>&1 | flt | tail -1); case "$V" in JOBPOSTING_OK*) ;; *) bad "job $id JSON-LD: $V";; esac
    [ -n "$quiet" ] || { echo "job $id: HTTP $CODE | index: $NOIDX | $CANS | in sitemap: yes"; echo "   $V" | cut -c1-175; }
  done
}

echo "---- BEFORE ----"
verify
BEFORE_OK=$OKALL
T1=$(ttfb "$SITE/"); T2=$(ttfb "$SITE/jobs")
echo "speed (server response, median of 3): home $T1 s, /jobs $T2 s"

# ---------- IndexNow ----------
echo "---- IndexNow (Bing/Yandex) ----"
if art list --raw | grep -q '^indexnow:install-key'; then
  OUT=$(art indexnow:install-key --submit-all)
  echo "$OUT" | cut -c1-140 | head -6
  NEWKEY=$(echo "$OUT" | grep -oE 'public/[0-9a-f]{32}\.txt' | head -1 | sed 's#public/##; s#\.txt##')
  fixperms
  if [ -n "$NEWKEY" ]; then
    KC=$(curl -s -m 30 "$SITE/$NEWKEY.txt")
    if [ "$KC" = "$NEWKEY" ]; then echo "IndexNow key file served OK ($SITE/$NEWKEY.txt)"; else bad "IndexNow key file is not served at $SITE/$NEWKEY.txt"; fi
  fi
else
  echo "indexnow command not found on this site - skipped"
fi

# ---------- speed: Laravel caches (with automatic undo) ----------
echo "---- speed caches ----"
if grep -rqE '[^_a-zA-Z>:]env\(' app routes resources 2>/dev/null; then
  echo "env() used outside config files -> config cache skipped for safety"; CFG=0
else CFG=1; fi
HEALTH="/ /jobs /login /robots.txt /sitemap.xml /sitemaps/jobs.xml"
for s in landing companies articles; do
  L=$(curl -s -m 60 "$SITE/sitemaps/$s.xml" | grep -oE '<loc>[^<]*</loc>' | sed 's/<[^>]*>//g' | head -1); [ -n "$L" ] && HEALTH="$HEALTH ${L#$SITE}"
done
for id in $JOBIDS; do U1=$(grep -oE "<loc>[^<]*-$id</loc>" "$TMP/jobs.xml" | sed 's/<[^>]*>//g' | head -1); [ -n "$U1" ] && HEALTH="$HEALTH ${U1#$SITE}"; done
health() { local ok=1 c; for p in $HEALTH; do c=$(code "$SITE$p"); [ "$c" = "200" ] || { echo "  $p -> $c"; ok=0; }; done; [ $ok = 1 ]; }
undo_cache() {
  art config:clear >/dev/null; art route:clear >/dev/null; art view:clear >/dev/null; art event:clear >/dev/null
  rm -rf bootstrap/cache/*; tar xzf "$B/bootstrap-cache.$STAMP.tgz" 2>/dev/null
  fixperms; sleep 2
}
if health; then
  [ "$CFG" = 1 ] && art config:cache | grep -v '^[[:space:]]*$' | tail -1 | cut -c1-120
  art route:cache | grep -v '^[[:space:]]*$' | tail -1 | cut -c1-120
  art view:cache | grep -v '^[[:space:]]*$' | tail -1 | cut -c1-120
  art event:cache | grep -v '^[[:space:]]*$' | tail -1 | cut -c1-120
  fixperms; sleep 2
  if health; then
    verify quiet
    if [ "$OKALL" = 1 ] || [ "$BEFORE_OK" = 0 ]; then
      A1=$(ttfb "$SITE/"); A2=$(ttfb "$SITE/jobs")
      echo "speed after caches: home $A1 s (was $T1), /jobs $A2 s (was $T2)"
      WORSE=$(awk -v a="$A1" -v b="$T1" 'BEGIN{print (a>b*1.6+0.5)?1:0}')
      if [ "$WORSE" = 1 ]; then echo "  slower -> undoing caches"; undo_cache; else echo "caches kept"; fi
    else
      echo "  a check failed after caching -> undoing caches"; undo_cache
    fi
  else
    echo "  pages broke after caching -> undoing caches"; undo_cache; health >/dev/null && echo "  site OK again"
  fi
else
  echo "  site not fully healthy before caching -> skipped"
fi
fixperms

echo "---- AFTER ----"
verify
echo "ownership: $(stat -c '%U:%G' database database/database.sqlite storage bootstrap/cache | tr '\n' ' ')"
if [ "$OKALL" = 1 ] && health; then echo "ALL_DONE"; else echo "NOT_ALL_OK (see PROBLEM lines)"; fi
