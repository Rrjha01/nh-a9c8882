#!/bin/bash
# NaukriHunter nh12: find out why naukrihunter.com returns HTTP 500, apply the safest fixes one by one
# (re-checking after each, undoing any that do not help), then verify the two new jobs.
# Never touches mail, DNS, SSL, nginx config or the database contents. Full report: /root/nh12-report.txt
set -u
D=/var/www/naukrihunter
PHP=/www/server/php/83/bin/php
SITE=https://naukrihunter.com
HOSTN=naukrihunter.com
cd "$D" || { echo "STOPPED cannot cd $D"; exit 1; }
[ -f artisan ] || { echo "STOPPED artisan missing"; exit 1; }
RPT=/root/nh12-report.txt
: > "$RPT" 2>/dev/null || RPT=/tmp/nh12-report.txt
FI='Module "fileinfo" is already loaded'
say() { printf '%s\n' "$*" | cut -c1-175 | tee -a "$RPT"; }
full() { printf '%s\n' "$*" >> "$RPT"; }
flt() { grep -vF "$FI" || true; }

U=$(ps -eo user:20,args 2>/dev/null | grep '[p]hp-fpm' | awk '$1!="root"{print $1; exit}')
OWN=$(stat -c %U storage 2>/dev/null)
[ -n "$U" ] && id "$U" >/dev/null 2>&1 || U=${OWN:-www-data}
POOLU=$(grep -hE '^\s*user\s*=' /www/server/php/83/etc/php-fpm.d/*.conf /www/server/php/83/etc/php-fpm.conf 2>/dev/null | head -1 | tr -d ' ')
fixperms() { chown -R "$U:$U" storage bootstrap/cache 2>/dev/null; chmod -R ug+rwX storage bootstrap/cache 2>/dev/null; return 0; }
# run a command as the php-fpm user when possible (so no root-owned files appear), else as root
if command -v runuser >/dev/null 2>&1 && runuser -u "$U" -- test -w storage/logs 2>/dev/null; then AS="runuser -u $U --"; else AS=""; fi
TMP=$(mktemp -d) || exit 1
trap 'fixperms; rm -rf "$TMP"' EXIT

code() { curl -s -o /dev/null -m 30 -L -w '%{http_code}' "$SITE$1" 2>/dev/null; }
site_ok() { local a b; a=$(code /); b=$(code /jobs); echo "  check: / = $a, /jobs = $b" | tee -a "$RPT"; [ "$a" = "200" ] && [ "$b" = "200" ]; }

say "== nh12 $(date '+%d %b %H:%M') IST =="
say "php-fpm user: $U | storage owner: ${OWN:-?} | pool conf: ${POOLU:-?}"

# ---------------- backups ----------------
B=storage/app/backups/dec13-site-fix; mkdir -p "$B"
STAMP=$(date +%Y%m%d-%H%M%S)
tar czf "$B/bootstrap-cache.$STAMP.tgz" bootstrap/cache 2>/dev/null
tar czf "$B/resources-views.$STAMP.tgz" resources/views 2>/dev/null
cp -p database/database.sqlite "$B/database.sqlite.$STAMP" 2>/dev/null
[ -f .env ] && { cp -p .env "$B/env.$STAMP"; chmod 600 "$B/env.$STAMP"; }
say "backup: $B (cache, views, db, env)"

# ---------------- diagnostics (read-only) ----------------
VH=$(ls /www/server/panel/vhost/nginx/*naukrihunter*.conf 2>/dev/null | head -1)
if [ -n "$VH" ]; then
  say "vhost: $(basename "$VH") | $(grep -hoE 'enable-php[-0-9a-z]*|fastcgi_pass [^;]*' "$VH" | tr '\n' ' ')"
fi
LASTC=""
for s in http https; do
  C=$(curl -sk -o /dev/null -m 15 -w '%{http_code}' -H "Host: $HOSTN" "$s://127.0.0.1/" 2>/dev/null)
  if [ "$s" = "http" ]; then LASTC=$C; else say "nginx local test: http=$LASTC https=$C"; fi
done
EL=""
[ -n "$VH" ] && EL=$(grep -hE '^\s*error_log' "$VH" | awk '{print $2}' | tr -d ';' | head -1)
for f in $EL /www/wwwlogs/*naukrihunter*error*.log /www/wwwlogs/nginx_error.log /var/log/nginx/error.log; do
  [ -f "$f" ] || continue
  say "nginx err $(basename "$f"): $(grep -ai 'naukrihunter\|fastcgi\|php' "$f" | tail -2 | cut -c1-150 | tr '\n' '~')"
  full "$(tail -15 "$f" | cut -c1-300)"; break
done
FL=/www/server/php/83/var/log/php-fpm.log
[ -f "$FL" ] && { say "php-fpm log: $(tail -2 "$FL" | cut -c1-120 | tr '\n' '~')"; full "$(tail -20 "$FL" | cut -c1-300)"; }
LL=$(ls -t storage/logs/*.log 2>/dev/null | head -1)
if [ -n "$LL" ]; then
  say "laravel log: $(basename "$LL") modified $(date -r "$LL" '+%d %b %H:%M') | files: $(ls storage/logs | wc -l)"
  say "  last errors: $(grep -a '\.ERROR\|\.CRITICAL' "$LL" | tail -2 | cut -c1-140 | tr '\n' '~')"
fi
$AS "$PHP" artisan about 2>&1 | flt > "$TMP/about.txt"; full "$(cat "$TMP/about.txt")"
say "env: $(grep -hE 'Environment|Debug Mode|Cache|Session|Logs|Maintenance|Views|Config|Routes' "$TMP/about.txt" | sed 's/\.\.*//; s/\x1b\[[0-9;]*m//g' | tr -s ' ' | tr '\n' ';' | cut -c1-165)"

cat > "$TMP/probe.php" << 'NH12PROBE'
<?php
chdir(getenv('NH_D')); require 'vendor/autoload.php';
$path = $argv[1]; $root = getenv('NH_D').'/';
register_shutdown_function(function () use ($path, $root) {
    $e = error_get_last();
    if ($e && in_array($e['type'], [E_ERROR, E_PARSE, E_CORE_ERROR, E_COMPILE_ERROR], true)) {
        $f = $e['file']; $src = '';
        if (preg_match('#storage/framework/views/#', $f) && is_file($f) && preg_match('#PATH (\S+) ENDPATH#', (string) substr((string) file_get_contents($f), -400), $m)) { $src = ' [view '.str_replace($root, '', $m[1]).']'; }
        echo "$path -> FATAL ".substr($e['message'], 0, 110).' @ '.str_replace($root, '', $f).':'.$e['line'].$src."\n";
    }
});
$app = require 'bootstrap/app.php';
$k = $app->make(Illuminate\Contracts\Http\Kernel::class);
$req = Illuminate\Http\Request::create($path, 'GET', [], [], [], ['HTTP_HOST' => getenv('NH_HOST'), 'SERVER_NAME' => getenv('NH_HOST'), 'HTTPS' => 'on', 'HTTP_USER_AGENT' => 'nh12-probe']);
$res = $k->handle($req);
$x = $res->exception ?? null;
echo "$path -> ".$res->getStatusCode();
if ($x) {
    echo ' | '.get_class($x).': '.substr(preg_replace('/\s+/', ' ', $x->getMessage()), 0, 140).' @ '.str_replace($root, '', $x->getFile()).':'.$x->getLine();
    $n = 0; foreach ($x->getTrace() as $t) { if (isset($t['file']) && strpos($t['file'], '/vendor/') === false && $n++ < 2) { echo ' < '.str_replace($root, '', $t['file']).':'.($t['line'] ?? 0); } }
}
echo "\n";
NH12PROBE
probe() { for p in / /up /login /jobs; do NH_D="$D" NH_HOST="$HOSTN" timeout 90 $AS "$PHP" -d memory_limit=128M "$TMP/probe.php" "$p" 2>&1 | flt | grep -a -- '->' | head -2; done; }
LSZ=$(stat -c %s "${LL:-/dev/null}" 2>/dev/null || echo 0)
say "inside-app test (same code, run from the terminal):"
probe | tee -a "$RPT" | cut -c1-175
[ -n "$LL" ] && { NEWERR=$(tail -c +"$((LSZ+1))" "$LL" 2>/dev/null | grep -a '\.ERROR\|\.CRITICAL' | head -3 | cut -c1-160); [ -n "$NEWERR" ] && say "new log lines: $NEWERR"; }
fixperms

# ---------------- fixes, one at a time ----------------
FIXED=""
if site_ok; then FIXED="nothing needed (site already healthy)"; fi

if [ -z "$FIXED" ]; then
  say "FIX 1: clear view/config/route caches"
  $AS "$PHP" artisan view:clear 2>&1 | flt >> "$RPT"; $AS "$PHP" artisan config:clear 2>&1 | flt >> "$RPT"; $AS "$PHP" artisan route:clear 2>&1 | flt >> "$RPT"; $AS "$PHP" artisan event:clear 2>&1 | flt >> "$RPT"
  fixperms; sleep 2
  if site_ok; then FIXED="caches cleared"; else
    say "  no change -> restoring the old bootstrap/cache"; rm -rf bootstrap/cache/*; tar xzf "$B/bootstrap-cache.$STAMP.tgz" 2>/dev/null; fixperms; fi
fi

if [ -z "$FIXED" ]; then
  say "FIX 2: file ownership/permissions -> $U"
  fixperms; sleep 2
  if site_ok; then FIXED="permissions repaired"; fi
fi

if [ -z "$FIXED" ]; then
  say "FIX 3: clear application cache (cached values)"
  $AS "$PHP" artisan cache:clear 2>&1 | flt >> "$RPT"; fixperms; sleep 2
  if site_ok; then FIXED="application cache cleared"; fi
fi

# FIX 4: a broken view -> put back a version that compiles
blobsha() { { printf 'blob %s\0' "$(stat -c %s "$1")"; cat "$1"; } | sha1sum | awk '{print $1}'; }
cat > "$TMP/chk.php" << 'NH12CHK'
<?php
chdir(getenv('NH_D')); require 'vendor/autoload.php';
$app = require 'bootstrap/app.php';
$app->make(Illuminate\Contracts\Console\Kernel::class)->bootstrap();
try { $php = app('blade.compiler')->compileString(file_get_contents($argv[1])); token_get_all($php, TOKEN_PARSE); }
catch (Throwable $e) { echo 'BAD '.substr($e->getMessage(), 0, 100)."\n"; exit(2); }
echo "OK\n";
NH12CHK
vchk() { NH_D="$D" timeout 40 "$PHP" -d memory_limit=128M "$TMP/chk.php" "$1" 2>&1 | flt | tail -1; }
KNOWNBAD="80a60c4f4f009a9c4c2ca7c3fb68431454f888ba 2171589c44f6a3ed5664c8a1cc1b5b21f7b79bd8"
HOMEF=resources/views/public/home.blade.php
if [ -z "$FIXED" ]; then
  say "FIX 4: check every view file"
  base64 -d > "$TMP/home-good.blade.php" << 'NH12HOME'
QGV4dGVuZHMoJ2xheW91dHMuYXBwJykKQHNlY3Rpb24oJ2NvbnRlbnQnKQpAcGhwKCRTID0gXEFw
cFxTdXBwb3J0XFNpdGU6OmNsYXNzKQp7ey0tIEhFUk8gLS19fQo8c2VjdGlvbiBjbGFzcz0icmVs
YXRpdmUgb3ZlcmZsb3ctaGlkZGVuIGJnLXBhcGVyIj4KICAgIDxkaXYgY2xhc3M9ImdyYWluIGFi
c29sdXRlIGluc2V0LTAgb3BhY2l0eS02MCIgYXJpYS1oaWRkZW49InRydWUiPjwvZGl2PgogICAg
PGRpdiBjbGFzcz0iYWJzb2x1dGUgLXJpZ2h0LTI0IC10b3AtMjQgc2l6ZS1bMjZyZW1dIHJvdW5k
ZWQtZnVsbCBiZy1icmFuZC0xMDAiIGFyaWEtaGlkZGVuPSJ0cnVlIj48L2Rpdj4KICAgIDxkaXYg
Y2xhc3M9ImFic29sdXRlIC1yaWdodC0xMCB0b3AtNDAgc2l6ZS00OCByb3VuZGVkLWZ1bGwgYmct
YnJhbmQtMjAwLzUwIiBhcmlhLWhpZGRlbj0idHJ1ZSI+PC9kaXY+CiAgICA8ZGl2IGNsYXNzPSJj
b250YWluZXIteCByZWxhdGl2ZSBncmlkIGdhcC0xMCBwYi0xNCBwdC0xMCBzbTpwdC0xNiBsZzpn
cmlkLWNvbHMtMTIgbGc6cGItMjAiPgogICAgICAgIDxkaXYgY2xhc3M9ImxnOmNvbC1zcGFuLTci
PgogICAgICAgICAgICA8cCBjbGFzcz0iaW5saW5lLWZsZXggaXRlbXMtY2VudGVyIGdhcC0yIHJv
dW5kZWQtZnVsbCBib3JkZXIgYm9yZGVyLWluay8xNSBiZy13aGl0ZS83MCBweC0zIHB5LTEgdGV4
dC14cyBmb250LXNlbWlib2xkIHRleHQtYnJhbmQtODAwIj48eC1pY28gbmFtZT0ic2hpZWxkIiBj
bGFzcz0ic2l6ZS0zLjUiIC8+IEV2ZXJ5IGVtcGxveWVyIHZlcmlmaWVkIGJ5IG91ciB0ZWFtPC9w
PgogICAgICAgICAgICA8aDEgY2xhc3M9Im10LTUgdGV4dC1bMi42cmVtXSBsZWFkaW5nLVsxLjAy
XSB0ZXh0LWluayBzbTp0ZXh0LTZ4bCBsZzp0ZXh0LTd4bCI+e3sgJFM6OmdldCgnaG9tZV9oZWFk
aW5nJykgfX08YnI+PHNwYW4gY2xhc3M9InRleHQtYnJhbmQtNjAwIj57eyAkUzo6Z2V0KCdob21l
X2hpZ2hsaWdodCcpIH19PC9zcGFuPjwvaDE+CiAgICAgICAgICAgIDxwIGNsYXNzPSJtdC01IG1h
eC13LXhsIHRleHQtYmFzZSBsZWFkaW5nLXJlbGF4ZWQgdGV4dC1tdXRlZCBzbTp0ZXh0LWxnIj57
eyAkUzo6Z2V0KCdob21lX3N1YmhlYWRpbmcnKSB9fTwvcD4KCiAgICAgICAgICAgIDxmb3JtIGFj
dGlvbj0ie3sgcm91dGUoJ2pvYnMuaW5kZXgnKSB9fSIgbWV0aG9kPSJHRVQiIHJvbGU9InNlYXJj
aCIgY2xhc3M9Im10LTcgcm91bmRlZC1bMS42cmVtXSBib3JkZXIgYm9yZGVyLWluay8xMCBiZy13
aGl0ZSBwLTIgc2hhZG93LVswXzI0cHhfNjBweF8tMzBweF9yZ2IoMTVfMTU3XzEzOC8wLjM1KV0g
c206ZmxleCBzbTppdGVtcy1jZW50ZXIgc206Z2FwLTIiPgogICAgICAgICAgICAgICAgPGxhYmVs
IGNsYXNzPSJmbGV4IGZsZXgtMSBpdGVtcy1jZW50ZXIgZ2FwLTIgcHgtMyI+CiAgICAgICAgICAg
ICAgICAgICAgPHgtaWNvIG5hbWU9InNlYXJjaCIgY2xhc3M9InNpemUtNSB0ZXh0LWJyYW5kLTcw
MCIgLz4KICAgICAgICAgICAgICAgICAgICA8c3BhbiBjbGFzcz0ic3Itb25seSI+Sm9iIHRpdGxl
LCBza2lsbCBvciBjb21wYW55PC9zcGFuPgogICAgICAgICAgICAgICAgICAgIDxpbnB1dCBuYW1l
PSJxIiB0eXBlPSJzZWFyY2giIHBsYWNlaG9sZGVyPSJKb2IgdGl0bGUsIHNraWxsIG9yIGNvbXBh
bnkiIGNsYXNzPSJoLTEyIHctZnVsbCBiZy10cmFuc3BhcmVudCB0ZXh0LWJhc2Ugb3V0bGluZS1u
b25lIHBsYWNlaG9sZGVyOnRleHQtZ3JheS01MDAiIGF1dG9jb21wbGV0ZT0ib2ZmIj4KICAgICAg
ICAgICAgICAgIDwvbGFiZWw+CiAgICAgICAgICAgICAgICA8c3BhbiBjbGFzcz0iaGlkZGVuIGgt
OCB3LXB4IGJnLWluay8xMCBzbTpibG9jayIgYXJpYS1oaWRkZW49InRydWUiPjwvc3Bhbj4KICAg
ICAgICAgICAgICAgIDxsYWJlbCBjbGFzcz0iZmxleCBpdGVtcy1jZW50ZXIgZ2FwLTIgYm9yZGVy
LXQgYm9yZGVyLWluay8xMCBweC0zIHNtOnctNTIgc206Ym9yZGVyLTAiPgogICAgICAgICAgICAg
ICAgICAgIDx4LWljbyBuYW1lPSJwaW4iIGNsYXNzPSJzaXplLTUgdGV4dC1icmFuZC03MDAiIC8+
CiAgICAgICAgICAgICAgICAgICAgPHNwYW4gY2xhc3M9InNyLW9ubHkiPkNpdHk8L3NwYW4+CiAg
ICAgICAgICAgICAgICAgICAgPHNlbGVjdCBuYW1lPSJjaXR5IiBjbGFzcz0iaC0xMiB3LWZ1bGwg
YmctdHJhbnNwYXJlbnQgdGV4dC1iYXNlIG91dGxpbmUtbm9uZSI+CiAgICAgICAgICAgICAgICAg
ICAgICAgIDxvcHRpb24gdmFsdWU9IiI+QW55IGNpdHk8L29wdGlvbj4KICAgICAgICAgICAgICAg
ICAgICAgICAgQGZvcmVhY2ggKCRjaXRpZXMgYXMgJGMpPG9wdGlvbiB2YWx1ZT0ie3sgJGMtPnNs
dWcgfX0iPnt7ICRjLT5uYW1lIH19PC9vcHRpb24+QGVuZGZvcmVhY2gKICAgICAgICAgICAgICAg
ICAgICA8L3NlbGVjdD4KICAgICAgICAgICAgICAgIDwvbGFiZWw+CiAgICAgICAgICAgICAgICA8
YnV0dG9uIGNsYXNzPSJidG4tcHJpbWFyeSBtdC0yIHctZnVsbCAhcm91bmRlZC1bMS4ycmVtXSAh
cHktMyB0ZXh0LWJhc2Ugc206bXQtMCBzbTp3LWF1dG8gc206cHgtNyIgdHlwZT0ic3VibWl0Ij5I
dW50IGpvYnM8L2J1dHRvbj4KICAgICAgICAgICAgPC9mb3JtPgogICAgICAgICAgICA8ZGl2IGNs
YXNzPSJtdC00IGZsZXggZmxleC13cmFwIGl0ZW1zLWNlbnRlciBnYXAtMiB0ZXh0LXNtIj4KICAg
ICAgICAgICAgICAgIDxzcGFuIGNsYXNzPSJ0ZXh0LW11dGVkIj5Qb3B1bGFyOjwvc3Bhbj4KICAg
ICAgICAgICAgICAgIEBmb3JlYWNoIChhcnJheV9maWx0ZXIoYXJyYXlfbWFwKCd0cmltJywgZXhw
bG9kZSgnLCcsICRTOjpnZXQoJ2hvbWVfcG9wdWxhcicpKSkpIGFzICRwKQogICAgICAgICAgICAg
ICAgICAgIDxhIGhyZWY9Int7IHJvdXRlKCdqb2JzLmluZGV4JywgWydxJyA9PiAkcF0pIH19IiBj
bGFzcz0icm91bmRlZC1mdWxsIGJnLXdoaXRlIHB4LTMgcHktMS41IGZvbnQtbWVkaXVtIHRleHQt
aW5rIHJpbmctMSByaW5nLWluay8xMCBob3ZlcjpyaW5nLWJyYW5kLTcwMCI+e3sgJHAgfX08L2E+
CiAgICAgICAgICAgICAgICBAZW5kZm9yZWFjaAogICAgICAgICAgICA8L2Rpdj4KICAgICAgICA8
L2Rpdj4KICAgICAgICA8ZGl2IGNsYXNzPSJoaWRkZW4gbGc6Y29sLXNwYW4tNSBsZzpibG9jayIg
YXJpYS1oaWRkZW49InRydWUiPgogICAgICAgICAgICA8ZGl2IGNsYXNzPSJyZWxhdGl2ZSBteC1h
dXRvIG10LTYgbWF4LXctc20iPgogICAgICAgICAgICAgICAgPGRpdiBjbGFzcz0iYWJzb2x1dGUg
LWxlZnQtNiB0b3AtMTAgaC02NCB3LWZ1bGwgcm90YXRlLVstNmRlZ10gcm91bmRlZC1bMnJlbV0g
YmctYnJhbmQtMjAwIj48L2Rpdj4KICAgICAgICAgICAgICAgIDxkaXYgY2xhc3M9InJlbGF0aXZl
IHJvdGF0ZS1bM2RlZ10gcm91bmRlZC1bMnJlbV0gYm9yZGVyIGJvcmRlci1pbmsvMTAgYmctd2hp
dGUgcC02IHNoYWRvdy0yeGwiPgogICAgICAgICAgICAgICAgICAgIDxwIGNsYXNzPSJleWVicm93
Ij5Ub2RheeKAmXMgaHVudDwvcD4KICAgICAgICAgICAgICAgICAgICA8cCBjbGFzcz0ibXQtMiBm
b250LWRpc3BsYXkgdGV4dC01eGwgdGV4dC1pbmsiPnt7IG51bWJlcl9mb3JtYXQoJHN0YXRzWydq
b2JzJ10pIH19PC9wPgogICAgICAgICAgICAgICAgICAgIDxwIGNsYXNzPSJ0ZXh0LXNtIHRleHQt
bXV0ZWQiPmxpdmUgam9icyBmcm9tIHt7ICRzdGF0c1snY29tcGFuaWVzJ10gfX0gdmVyaWZpZWQg
Y29tcGFuaWVzPC9wPgogICAgICAgICAgICAgICAgICAgIDxkaXYgY2xhc3M9Im10LTUgc3BhY2Ut
eS0yLjUiPgogICAgICAgICAgICAgICAgICAgICAgICBAZm9yZWFjaCAoJGpvYnMtPnRha2UoMykg
YXMgJGopCiAgICAgICAgICAgICAgICAgICAgICAgICAgICA8ZGl2IGNsYXNzPSJmbGV4IGl0ZW1z
LWNlbnRlciBnYXAtMyByb3VuZGVkLTJ4bCBiZy1wYXBlciBweC0zIHB5LTIuNSI+CiAgICAgICAg
ICAgICAgICAgICAgICAgICAgICAgICAgQGlmICgkai0+Y29tcGFueS0+bG9nb1VybCgpKQogICAg
ICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICA8aW1nIHNyYz0ie3sgJGotPmNvbXBhbnkt
PmxvZ29VcmwoKSB9fSIgYWx0PSIiIGNsYXNzPSJzaXplLTkgc2hyaW5rLTAgcm91bmRlZC1sZyBv
YmplY3QtY292ZXIiIHdpZHRoPSIzNiIgaGVpZ2h0PSIzNiIgbG9hZGluZz0ibGF6eSI+CiAgICAg
ICAgICAgICAgICAgICAgICAgICAgICAgICAgQGVsc2UKICAgICAgICAgICAgICAgICAgICAgICAg
ICAgICAgICAgICAgPHNwYW4gY2xhc3M9ImdyaWQgc2l6ZS05IHNocmluay0wIHBsYWNlLWl0ZW1z
LWNlbnRlciByb3VuZGVkLWxnIGZvbnQtZGlzcGxheSB0ZXh0LXNtIHt7ICRqLT5jb21wYW55LT50
b25lKCkgfX0iIGFyaWEtaGlkZGVuPSJ0cnVlIj57eyAkai0+Y29tcGFueS0+aW5pdGlhbHMoKSB9
fTwvc3Bhbj4KICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgICBAZW5kaWYKICAgICAgICAg
ICAgICAgICAgICAgICAgICAgICAgICA8ZGl2IGNsYXNzPSJtaW4tdy0wIj48cCBjbGFzcz0idHJ1
bmNhdGUgdGV4dC1zbSBmb250LWJvbGQiPnt7ICRqLT50aXRsZSB9fTwvcD48cCBjbGFzcz0idHJ1
bmNhdGUgdGV4dC14cyB0ZXh0LW11dGVkIj57eyAkai0+bG9jYXRpb25MYWJlbCgpIH19PC9wPjwv
ZGl2PgogICAgICAgICAgICAgICAgICAgICAgICAgICAgPC9kaXY+CiAgICAgICAgICAgICAgICAg
ICAgICAgIEBlbmRmb3JlYWNoCiAgICAgICAgICAgICAgICAgICAgPC9kaXY+CiAgICAgICAgICAg
ICAgICAgICAgPGRpdiBjbGFzcz0iYWJzb2x1dGUgLWJvdHRvbS01IC1yaWdodC00IHJvdGF0ZS1b
OGRlZ10gcm91bmRlZC1mdWxsIGJnLWJyYW5kLTYwMCBweC00IHB5LTIgdGV4dC14cyBmb250LWV4
dHJhYm9sZCB1cHBlcmNhc2UgdHJhY2tpbmctd2lkZXIgdGV4dC13aGl0ZSBzaGFkb3ctbGciPkZy
ZWUgZm9yIGpvYiBzZWVrZXJzPC9kaXY+CiAgICAgICAgICAgICAgICA8L2Rpdj4KICAgICAgICAg
ICAgPC9kaXY+CiAgICAgICAgPC9kaXY+CiAgICA8L2Rpdj4KPC9zZWN0aW9uPgoKe3stLSBTVEFU
UyAtLX19CjxzZWN0aW9uIGNsYXNzPSJib3JkZXIteSBib3JkZXItaW5rLzggYmctd2hpdGUiPgog
ICAgPGRpdiBjbGFzcz0iY29udGFpbmVyLXggZ3JpZCBncmlkLWNvbHMtMiBnYXAtNiBweS02IHRl
eHQtY2VudGVyIHNtOmdyaWQtY29scy00Ij4KICAgICAgICA8ZGl2PjxwIGNsYXNzPSJmb250LWRp
c3BsYXkgdGV4dC0zeGwgZm9udC1ib2xkIHRleHQtYnJhbmQtNjAwIj57eyBudW1iZXJfZm9ybWF0
KCRzdGF0c1snam9icyddKSB9fTwvcD48cCBjbGFzcz0idGV4dC14cyBmb250LXNlbWlib2xkIHVw
cGVyY2FzZSB0cmFja2luZy13aWRlIHRleHQtbXV0ZWQiPkxpdmUgam9iczwvcD48L2Rpdj4KICAg
ICAgICA8ZGl2PjxwIGNsYXNzPSJmb250LWRpc3BsYXkgdGV4dC0zeGwgZm9udC1ib2xkIHRleHQt
YnJhbmQtNjAwIj57eyAkc3RhdHNbJ2NvbXBhbmllcyddIH19PC9wPjxwIGNsYXNzPSJ0ZXh0LXhz
IGZvbnQtc2VtaWJvbGQgdXBwZXJjYXNlIHRyYWNraW5nLXdpZGUgdGV4dC1tdXRlZCI+VmVyaWZp
ZWQgZW1wbG95ZXJzPC9wPjwvZGl2PgogICAgICAgIDxkaXY+PHAgY2xhc3M9ImZvbnQtZGlzcGxh
eSB0ZXh0LTN4bCBmb250LWJvbGQgdGV4dC1icmFuZC02MDAiPnt7ICRzdGF0c1snY2l0aWVzJ10g
fX08L3A+PHAgY2xhc3M9InRleHQteHMgZm9udC1zZW1pYm9sZCB1cHBlcmNhc2UgdHJhY2tpbmct
d2lkZSB0ZXh0LW11dGVkIj5DaXRpZXMgaGlyaW5nPC9wPjwvZGl2PgogICAgICAgIDxkaXY+PHAg
Y2xhc3M9ImZvbnQtZGlzcGxheSB0ZXh0LTN4bCBmb250LWJvbGQgdGV4dC1icmFuZC02MDAiPuKC
uTA8L3A+PHAgY2xhc3M9InRleHQteHMgZm9udC1zZW1pYm9sZCB1cHBlcmNhc2UgdHJhY2tpbmct
d2lkZSB0ZXh0LW11dGVkIj5Db3N0IHRvIGFwcGx5PC9wPjwvZGl2PgogICAgPC9kaXY+Cjwvc2Vj
dGlvbj4KCnt7LS0gQ0lUSUVTIC0tfX0KPHNlY3Rpb24gY2xhc3M9ImNvbnRhaW5lci14IG10LTE2
Ij4KICAgIDxkaXYgY2xhc3M9ImZsZXggaXRlbXMtZW5kIGp1c3RpZnktYmV0d2VlbiBnYXAtNCI+
CiAgICAgICAgPGRpdj48cCBjbGFzcz0iZXllYnJvdyI+SHVudCBieSBjaXR5PC9wPjxoMiBjbGFz
cz0ibXQtMiB0ZXh0LTN4bCBzbTp0ZXh0LTR4bCI+V29yayBjbG9zZSB0byBob21lPC9oMj48L2Rp
dj4KICAgICAgICA8YSBocmVmPSJ7eyByb3V0ZSgnam9icy5pbmRleCcpIH19IiBjbGFzcz0ibGlu
ayBoaWRkZW4gdGV4dC1zbSBzbTppbmxpbmUiPkFsbCBsb2NhdGlvbnM8L2E+CiAgICA8L2Rpdj4K
ICAgIDxkaXYgY2xhc3M9Im10LTYgZ3JpZCBncmlkLWNvbHMtMiBnYXAtMyBzbTpncmlkLWNvbHMt
MyBsZzpncmlkLWNvbHMtNiI+CiAgICAgICAgQGZvcmVhY2ggKCRjaXRpZXMgYXMgJGkgPT4gJGMp
CiAgICAgICAgICAgIDxhIGhyZWY9Int7ICRjLT5saXZlID8gdXJsKCcvam9icy1pbi0nLiRjLT5z
bHVnKSA6IHJvdXRlKCdqb2JzLmluZGV4JywgWydjaXR5JyA9PiAkYy0+c2x1Z10pIH19IgogICAg
ICAgICAgICAgICBjbGFzcz0iZ3JvdXAgcm91bmRlZC0yeGwgYm9yZGVyIGJvcmRlci1pbmsvOCBw
LTQgdHJhbnNpdGlvbiBob3ZlcjotdHJhbnNsYXRlLXktMC41IHt7ICRpID09PSAwID8gJ2NvbC1z
cGFuLTIgYmctYnJhbmQtNjAwIHRleHQtd2hpdGUgc206Y29sLXNwYW4tMScgOiAnYmctd2hpdGUn
IH19Ij4KICAgICAgICAgICAgICAgIDxwIGNsYXNzPSJmb250LWRpc3BsYXkgdGV4dC14bCI+e3sg
JGMtPm5hbWUgfX08L3A+CiAgICAgICAgICAgICAgICA8cCBjbGFzcz0ibXQtMSB0ZXh0LXhzIHt7
ICRpID09PSAwID8gJ3RleHQtd2hpdGUnIDogJ3RleHQtbXV0ZWQnIH19Ij57eyAkYy0+bGl2ZSB9
fSB7eyBcSWxsdW1pbmF0ZVxTdXBwb3J0XFN0cjo6cGx1cmFsKCdqb2InLCAkYy0+bGl2ZSkgfX0g
wrcge3sgJGMtPnN0YXRlIH19PC9wPgogICAgICAgICAgICA8L2E+CiAgICAgICAgQGVuZGZvcmVh
Y2gKICAgIDwvZGl2Pgo8L3NlY3Rpb24+Cgp7ey0tIEZSRVNIIEpPQlMgLS19fQo8c2VjdGlvbiBj
bGFzcz0iY29udGFpbmVyLXggbXQtMTYiPgogICAgPGRpdiBjbGFzcz0iZmxleCBpdGVtcy1lbmQg
anVzdGlmeS1iZXR3ZWVuIGdhcC00Ij4KICAgICAgICA8ZGl2PjxwIGNsYXNzPSJleWVicm93Ij5G
cmVzaCB0b2RheTwvcD48aDIgY2xhc3M9Im10LTIgdGV4dC0zeGwgc206dGV4dC00eGwiPkpvYnMg
d29ydGggYSBsb29rPC9oMj48L2Rpdj4KICAgICAgICA8YSBocmVmPSJ7eyByb3V0ZSgnam9icy5p
bmRleCcsIFsnc29ydCcgPT4gJ25ld2VzdCddKSB9fSIgY2xhc3M9ImxpbmsgdGV4dC1zbSI+U2Vl
IGFsbCBqb2JzPC9hPgogICAgPC9kaXY+CiAgICA8ZGl2IGNsYXNzPSJtdC02IGdyaWQgZ2FwLTQg
c206Z3JpZC1jb2xzLTIgbGc6Z3JpZC1jb2xzLTMiPgogICAgICAgIEBmb3JlYWNoICgkam9icyBh
cyAkam9iKSBAaW5jbHVkZSgncGFydGlhbHMuam9iLWNhcmQnKSBAZW5kZm9yZWFjaAogICAgPC9k
aXY+CiAgICBAaW5jbHVkZSgncGFydGlhbHMuYWQtc2xvdCcsIFsnc2xvdCcgPT4gJ2JhbmQnLCAn
cGFnZScgPT4gJ2hvbWUnXSkKPC9zZWN0aW9uPgoKe3stLSBDQVRFR09SSUVTIC0tfX0KPHNlY3Rp
b24gY2xhc3M9ImNvbnRhaW5lci14IG10LTE2Ij4KICAgIDxwIGNsYXNzPSJleWVicm93Ij5IdW50
IGJ5IGZpZWxkPC9wPjxoMiBjbGFzcz0ibXQtMiB0ZXh0LTN4bCBzbTp0ZXh0LTR4bCI+V2hhdCBr
aW5kIG9mIHdvcms/PC9oMj4KICAgIDxkaXYgY2xhc3M9Im10LTYgZ3JpZCBncmlkLWNvbHMtMiBn
YXAtMyBtZDpncmlkLWNvbHMtNCI+CiAgICAgICAgQGZvcmVhY2ggKCRjYXRlZ29yaWVzIGFzICRj
YXQpCiAgICAgICAgICAgIDxhIGhyZWY9Int7ICRjYXQtPmxpdmUgPyB1cmwoJy8nLiRjYXQtPnNs
dWcuJy1qb2JzJykgOiByb3V0ZSgnam9icy5pbmRleCcsIFsnY2F0ZWdvcnknID0+ICRjYXQtPnNs
dWddKSB9fSIgY2xhc3M9ImZsZXggaXRlbXMtY2VudGVyIGp1c3RpZnktYmV0d2VlbiBnYXAtMiBy
b3VuZGVkLTJ4bCBiZy1wYXBlci0yIHB4LTQgcHktNCB0cmFuc2l0aW9uIGhvdmVyOmJnLWJyYW5k
LTEwMCI+CiAgICAgICAgICAgICAgICA8c3BhbiBjbGFzcz0idGV4dC1zbSBmb250LWJvbGQgdGV4
dC1pbmsiPnt7ICRjYXQtPm5hbWUgfX08L3NwYW4+CiAgICAgICAgICAgICAgICA8c3BhbiBjbGFz
cz0icm91bmRlZC1mdWxsIGJnLXdoaXRlIHB4LTIgcHktMC41IHRleHQteHMgZm9udC1ib2xkIHRl
eHQtYnJhbmQtODAwIj57eyAkY2F0LT5saXZlIH19PC9zcGFuPgogICAgICAgICAgICA8L2E+CiAg
ICAgICAgQGVuZGZvcmVhY2gKICAgIDwvZGl2Pgo8L3NlY3Rpb24+Cgo8ZGl2IGNsYXNzPSJjb250
YWluZXIteCI+QGluY2x1ZGUoJ3BhcnRpYWxzLmFkLXNsb3QnLCBbJ3Nsb3QnID0+ICdyYWlsJywg
J3BhZ2UnID0+ICdob21lJ10pPC9kaXY+Cgp7ey0tIFBST01JU0VTIC0tfX0KPHNlY3Rpb24gY2xh
c3M9ImNvbnRhaW5lci14IG10LTIwIj4KICAgIDxkaXYgY2xhc3M9ImdyaWQgZ2FwLTQgbWQ6Z3Jp
ZC1jb2xzLTMiPgogICAgICAgIEBmb3JlYWNoIChbWydzaGllbGQnLCAnVmVyaWZpZWQsIG9yIG5v
dCBsaXN0ZWQnLCAnT3VyIHRlYW0gY2hlY2tzIGVhY2ggY29tcGFueeKAmXMgR1NUTiBhbmQgZG9j
dW1lbnRzIGJlZm9yZSBpdHMgZmlyc3Qgam9iIGdvZXMgbGl2ZS4gU3VzcGVuZGVkIGNvbXBhbmll
cyB2YW5pc2ggaW5zdGFudGx5LiddLAogICAgICAgICAgICAgICAgICAgWydydXBlZScsICdTYWxh
cnkgdXAgZnJvbnQnLCAnTW9zdCBqb2JzIHNob3cgYSByZWFsIHBheSByYW5nZS4gWW91IG5ldmVy
IHBheSBhIHJ1cGVlIHRvIHNlYXJjaCwgYXBwbHkgb3IgZ2V0IGhpcmVkLiddLAogICAgICAgICAg
ICAgICAgICAgWydkb2MnLCAnWW91ciByZXN1bWUgc3RheXMgcHJpdmF0ZScsICdPbmx5IGVtcGxv
eWVycyB5b3UgYXBwbHkgdG8gY2FuIG9wZW4gaXQsIHRocm91Z2ggYSBzaG9ydC1saXZlZCBzZWN1
cmUgbGluay4gRG93bmxvYWQgb3IgZGVsZXRlIHlvdXIgZGF0YSBhbnkgdGltZS4nXV0gYXMgWyRp
YywgJHQsICRkXSkKICAgICAgICAgICAgPGRpdiBjbGFzcz0icm91bmRlZC1bMS41cmVtXSBib3Jk
ZXIgYm9yZGVyLWluay84IGJnLXdoaXRlIHAtNiI+CiAgICAgICAgICAgICAgICA8c3BhbiBjbGFz
cz0iZ3JpZCBzaXplLTExIHBsYWNlLWl0ZW1zLWNlbnRlciByb3VuZGVkLXhsIGJnLWJyYW5kLTEw
MCB0ZXh0LWJyYW5kLTcwMCI+PHgtaWNvIDpuYW1lPSIkaWMiIGNsYXNzPSJzaXplLTUiIC8+PC9z
cGFuPgogICAgICAgICAgICAgICAgPGgzIGNsYXNzPSJtdC00IHRleHQteGwiPnt7ICR0IH19PC9o
Mz4KICAgICAgICAgICAgICAgIDxwIGNsYXNzPSJtdC0yIHRleHQtc20gbGVhZGluZy1yZWxheGVk
IHRleHQtbXV0ZWQiPnt7ICRkIH19PC9wPgogICAgICAgICAgICA8L2Rpdj4KICAgICAgICBAZW5k
Zm9yZWFjaAogICAgPC9kaXY+Cjwvc2VjdGlvbj4KCnt7LS0gSElSRURFU0sgLS19fQo8c2VjdGlv
biBjbGFzcz0iY29udGFpbmVyLXggbXQtMjAiPgogICAgPGRpdiBjbGFzcz0icmVsYXRpdmUgb3Zl
cmZsb3ctaGlkZGVuIHJvdW5kZWQtWzJyZW1dIGJvcmRlciBib3JkZXItYnJhbmQtMjAwIGJnLWJy
YW5kLTEwMCBweC02IHB5LTEwIHNtOnB4LTEyIHNtOnB5LTE0Ij4KICAgICAgICA8ZGl2IGNsYXNz
PSJhYnNvbHV0ZSAtcmlnaHQtMTYgLXRvcC0xNiBzaXplLTcyIHJvdW5kZWQtZnVsbCBib3JkZXIt
WzI4cHhdIGJvcmRlci1icmFuZC01MDAvMTAiIGFyaWEtaGlkZGVuPSJ0cnVlIj48L2Rpdj4KICAg
ICAgICA8ZGl2IGNsYXNzPSJyZWxhdGl2ZSBncmlkIGdhcC04IGxnOmdyaWQtY29scy0yIGxnOml0
ZW1zLWNlbnRlciI+CiAgICAgICAgICAgIDxkaXY+CiAgICAgICAgICAgICAgICA8cCBjbGFzcz0i
ZXllYnJvdyI+Rm9yIGVtcGxveWVycyDCtyBIaXJlRGVzazwvcD4KICAgICAgICAgICAgICAgIDxo
MiBjbGFzcz0ibXQtMyB0ZXh0LTN4bCBzbTp0ZXh0LTV4bCI+e3sgJFM6OmdldCgnaG9tZV9lbXBs
b3llcl9oZWFkaW5nJykgfX08L2gyPgogICAgICAgICAgICAgICAgPHAgY2xhc3M9Im10LTQgbWF4
LXctbWQgdGV4dC1pbmsvODAiPnt7ICRTOjpnZXQoJ2hvbWVfZW1wbG95ZXJfdGV4dCcpIH19PC9w
PgogICAgICAgICAgICAgICAgPGRpdiBjbGFzcz0ibXQtNiBmbGV4IGZsZXgtd3JhcCBnYXAtMyI+
CiAgICAgICAgICAgICAgICAgICAgPGEgaHJlZj0ie3sgcm91dGUoJ2VtcGxveWVyLnJlZ2lzdGVy
JykgfX0iIGNsYXNzPSJidG4tcHJpbWFyeSI+UmVnaXN0ZXIgeW91ciBjb21wYW55PC9hPgogICAg
ICAgICAgICAgICAgICAgIDxhIGhyZWY9Int7IHJvdXRlKCdwcmljaW5nJykgfX0iIGNsYXNzPSJi
dG4tYWNjZW50Ij5TZWUgSGlyZURlc2sgcGxhbnM8L2E+CiAgICAgICAgICAgICAgICA8L2Rpdj4K
ICAgICAgICAgICAgPC9kaXY+CiAgICAgICAgICAgIDx1bCBjbGFzcz0iZ3JpZCBnYXAtMyBzbTpn
cmlkLWNvbHMtMiI+CiAgICAgICAgICAgICAgICBAZm9yZWFjaCAoWydQb3N0IHRvIHZlcmlmaWVk
IGpvYiBzZWVrZXJzJywgJ0FwcGxpY2FudCBwaXBlbGluZSBmcm9tIEFwcGxpZWQgdG8gSGlyZWQn
LCAnU2NoZWR1bGUgaW50ZXJ2aWV3cywgbm90aWZ5IGluc3RhbnRseScsICdUZWFtIHNlYXRzIHdp
dGggcm9sZXMnXSBhcyAkZikKICAgICAgICAgICAgICAgICAgICA8bGkgY2xhc3M9ImZsZXggaXRl
bXMtc3RhcnQgZ2FwLTIgcm91bmRlZC0yeGwgYmctd2hpdGUgcC00IHRleHQtc20gZm9udC1tZWRp
dW0gdGV4dC1pbmsgcmluZy0xIHJpbmctYnJhbmQtNTAwLzIwIj48eC1pY28gbmFtZT0iY2hlY2si
IGNsYXNzPSJtdC0wLjUgc2l6ZS00IHNocmluay0wIHRleHQtYnJhbmQtNjAwIiAvPnt7ICRmIH19
PC9saT4KICAgICAgICAgICAgICAgIEBlbmRmb3JlYWNoCiAgICAgICAgICAgIDwvdWw+CiAgICAg
ICAgPC9kaXY+CiAgICA8L2Rpdj4KPC9zZWN0aW9uPgoKe3stLSBDT01QQU5JRVMgLS19fQpAaWYg
KCRjb21wYW5pZXMtPmlzTm90RW1wdHkoKSkKPHNlY3Rpb24gY2xhc3M9Im10LTIwIiBhcmlhLWxh
YmVsbGVkYnk9InZlcmlmaWVkLWNvbXBhbmllcyI+CiAgICA8ZGl2IGNsYXNzPSJjb250YWluZXIt
eCBmbGV4IGl0ZW1zLWVuZCBqdXN0aWZ5LWJldHdlZW4gZ2FwLTQiPgogICAgICAgIDxkaXY+PHAg
Y2xhc3M9ImV5ZWJyb3ciPkhpcmluZyBub3c8L3A+PGgyIGlkPSJ2ZXJpZmllZC1jb21wYW5pZXMi
IGNsYXNzPSJtdC0yIHRleHQtM3hsIHNtOnRleHQtNHhsIj5WZXJpZmllZCBjb21wYW5pZXM8L2gy
PjwvZGl2PgogICAgICAgIDxhIGhyZWY9Int7IHJvdXRlKCdjb21wYW5pZXMuaW5kZXgnKSB9fSIg
Y2xhc3M9ImxpbmsgdGV4dC1zbSI+QWxsIGNvbXBhbmllczwvYT4KICAgIDwvZGl2PgogICAgPGRp
diBjbGFzcz0ibG9nby1tYXJxdWVlIG10LTYiPgogICAgICAgIDxkaXYgY2xhc3M9ImxvZ28tdHJh
Y2siPgogICAgICAgICAgICBAZm9yZWFjaCAoW2ZhbHNlLCB0cnVlXSBhcyAkY29weSkKICAgICAg
ICAgICAgICAgIDxkaXYgY2xhc3M9ImxvZ28tc2V0IiBAaWYgKCRjb3B5KSBhcmlhLWhpZGRlbj0i
dHJ1ZSIgQGVuZGlmPgogICAgICAgICAgICAgICAgICAgIEBmb3JlYWNoICgkY29tcGFuaWVzIGFz
ICRjKQogICAgICAgICAgICAgICAgICAgICAgICA8YSBocmVmPSJ7eyAkYy0+dXJsKCkgfX0iIGNs
YXNzPSJsb2dvLXRpbGUiIEBpZiAoJGNvcHkpIHRhYmluZGV4PSItMSIgQGVuZGlmPgogICAgICAg
ICAgICAgICAgICAgICAgICAgICAgQGlmICgkYy0+bG9nb1VybCgpKQogICAgICAgICAgICAgICAg
ICAgICAgICAgICAgICAgIDxpbWcgc3JjPSJ7eyAkYy0+bG9nb1VybCgpIH19IiBhbHQ9Int7ICRj
b3B5ID8gJycgOiAkYy0+bmFtZSB9fSIgY2xhc3M9InNpemUtMTIgc2hyaW5rLTAgcm91bmRlZC14
bCBvYmplY3QtY29udGFpbiIgd2lkdGg9IjQ4IiBoZWlnaHQ9IjQ4IiBsb2FkaW5nPSJsYXp5IiBk
ZWNvZGluZz0iYXN5bmMiPgogICAgICAgICAgICAgICAgICAgICAgICAgICAgQGVsc2UKICAgICAg
ICAgICAgICAgICAgICAgICAgICAgICAgICA8c3BhbiBjbGFzcz0iZ3JpZCBzaXplLTEyIHNocmlu
ay0wIHBsYWNlLWl0ZW1zLWNlbnRlciByb3VuZGVkLXhsIGZvbnQtZGlzcGxheSB0ZXh0LWxnIHt7
ICRjLT50b25lKCkgfX0iIGFyaWEtaGlkZGVuPSJ0cnVlIj57eyAkYy0+aW5pdGlhbHMoKSB9fTwv
c3Bhbj4KICAgICAgICAgICAgICAgICAgICAgICAgICAgIEBlbmRpZgogICAgICAgICAgICAgICAg
ICAgICAgICAgICAgPHNwYW4gY2xhc3M9ImxpbmUtY2xhbXAtMiBweC0zIHRleHQtc20gZm9udC1i
b2xkIj57eyAkYy0+bmFtZSB9fTwvc3Bhbj4KICAgICAgICAgICAgICAgICAgICAgICAgPC9hPgog
ICAgICAgICAgICAgICAgICAgIEBlbmRmb3JlYWNoCiAgICAgICAgICAgICAgICA8L2Rpdj4KICAg
ICAgICAgICAgQGVuZGZvcmVhY2gKICAgICAgICA8L2Rpdj4KICAgIDwvZGl2Pgo8L3NlY3Rpb24+
CkBlbmRpZgoKe3stLSBDQVJFRVIgQURWSUNFIC0tfX0KQGlmICgkcG9zdHMtPmlzTm90RW1wdHko
KSkKPHNlY3Rpb24gY2xhc3M9ImNvbnRhaW5lci14IG10LTIwIj4KICAgIDxkaXYgY2xhc3M9ImZs
ZXggaXRlbXMtZW5kIGp1c3RpZnktYmV0d2VlbiBnYXAtNCI+CiAgICAgICAgPGRpdj48cCBjbGFz
cz0iZXllYnJvdyI+Q2FyZWVyIGFkdmljZTwvcD48aDIgY2xhc3M9Im10LTIgdGV4dC0zeGwgc206
dGV4dC00eGwiPkdldCBoaXJlZCwgZmFzdGVyPC9oMj48L2Rpdj4KICAgICAgICA8YSBocmVmPSJ7
eyByb3V0ZSgncG9zdHMuaW5kZXgnKSB9fSIgY2xhc3M9ImxpbmsgdGV4dC1zbSI+QWxsIGFydGlj
bGVzPC9hPgogICAgPC9kaXY+CiAgICA8ZGl2IGNsYXNzPSJtdC02IGdyaWQgZ2FwLTQgbWQ6Z3Jp
ZC1jb2xzLTMiPgogICAgICAgIEBmb3JlYWNoICgkcG9zdHMgYXMgJHBvc3QpIEBpbmNsdWRlKCdw
dWJsaWMucG9zdHMuY2FyZCcpIEBlbmRmb3JlYWNoCiAgICA8L2Rpdj4KPC9zZWN0aW9uPgpAZW5k
aWYKQGVuZHNlY3Rpb24K
NH12HOME
  BADLIST=""
  HH=$(blobsha "$HOMEF" 2>/dev/null)
  case " $KNOWNBAD " in *" $HH "*) BADLIST="$HOMEF"; say "  home.blade.php is the known BROKEN GitHub-main version";; esac
  while IFS= read -r f; do
    [ "$f" = "$HOMEF" ] && [ -n "$BADLIST" ] && continue
    r=$(vchk "$f"); case "$r" in OK) ;; *) BADLIST="$BADLIST $f"; say "  broken view: $f ($r)";; esac
  done < <(find resources/views -name '*.blade.php' | sort)
  if [ -z "$BADLIST" ]; then say "  all views compile fine"; else
    for f in $BADLIST; do
      [ -n "$FIXED" ] && break
      ORIG="$B/$(echo "$f" | tr '/' '_').bad.$STAMP"
      cp -p "$f" "$ORIG"
      cands="$TMP/cands"; : > "$cands"
      [ "$f" = "$HOMEF" ] && echo "$TMP/home-good.blade.php" >> "$cands"
      git show "HEAD:$f" > "$TMP/c1" 2>/dev/null && echo "$TMP/c1" >> "$cands"
      find storage/app/backups -type f -name "$(basename "$f")*" ! -name '*.bad.*' 2>/dev/null | xargs -r ls -t 2>/dev/null | head -4 >> "$cands"
      while IFS= read -r c; do
        [ -s "$c" ] || continue
        h=$(blobsha "$c")
        [ "$h" = "$(blobsha "$ORIG")" ] && continue
        case " $KNOWNBAD " in *" $h "*) continue;; esac
        [ "$(vchk "$c")" = "OK" ] || continue
        say "  trying an older copy of $f"
        cp "$c" "$f"; chown "$U:$U" "$f" 2>/dev/null
        $AS "$PHP" artisan view:clear 2>&1 | flt >> "$RPT"; fixperms; sleep 2
        if site_ok; then FIXED="view restored: $f"; break; fi
        cp -p "$ORIG" "$f"; say "  did not help -> put back"
      done < "$cands"
    done
    if [ -z "$FIXED" ]; then $AS "$PHP" artisan view:clear 2>&1 | flt >> "$RPT"; fixperms; say "  no view fix worked; view files are as before"; fi
  fi
fi

if [ -z "$FIXED" ] && [ -x /etc/init.d/php-fpm-83 ]; then
  say "FIX 5: graceful reload of php-fpm 8.3"
  /etc/init.d/php-fpm-83 reload >/dev/null 2>&1; sleep 4
  if site_ok; then FIXED="php-fpm reloaded"; fi
fi

# ---------------- verify the two new jobs ----------------
cat > "$TMP/jobs.php" << 'NH12JOBS'
<?php
chdir(getenv('NH_D')); require 'vendor/autoload.php';
$app = require 'bootstrap/app.php';
$app->make(Illuminate\Contracts\Console\Kernel::class)->bootstrap();
$own = ['naukrihunter', 'hiredesk', 'galaxyresource', 'optistaff', 'bharthr', 'zeevika'];
foreach (['Receptionist - Panki, Kanpur%', 'Management Trainee - Sales & Marketing, Delhi%'] as $t) {
    $j = \App\Models\JobPost::withoutGlobalScopes()->with('company')->where('title', 'like', $t)->orderByDesc('id')->first();
    if (! $j) { echo "NOJOB|$t\n"; continue; }
    $n = preg_replace('/[^a-z]/', '', mb_strtolower((string) optional($j->company)->name));
    $isown = false; foreach ($own as $f) { if (str_contains($n, $f)) { $isown = true; } }
    $txt = strip_tags($j->title.' '.$j->description);
    $client = preg_match('/Mirzapur Electrical|\bMEI\b/', $txt) ? 'CLIENT-NAME-FOUND' : 'none';
    echo $j->id.'|'.parse_url($j->url(), PHP_URL_PATH).'|'.optional($j->company)->name.'|'.($isown ? 'own' : 'NOT-OWN').'|'.$client."\n";
}
NH12JOBS
VERIFY_OK=1
say "== jobs =="
NH_D="$D" $AS "$PHP" "$TMP/jobs.php" 2>&1 | flt > "$TMP/jobs.txt"
while IFS='|' read -r id path comp own cl; do
  [ -n "$id" ] || continue
  if [ "$id" = "NOJOB" ]; then say "  job not found: $path"; VERIFY_OK=0; continue; fi
  c=$(curl -s -o "$TMP/jp.html" -m 30 -L -w '%{http_code}' "$SITE$path")
  pg=none; grep -qE 'Mirzapur Electrical|\bMEI\b' "$TMP/jp.html" 2>/dev/null && pg=CLIENT-NAME-FOUND
  say "  job $id: HTTP $c | employer: $comp ($own) | client name in text: $cl, on page: $pg"
  [ "$c" = "200" ] && [ "$own" = "own" ] && [ "$cl" = "none" ] && [ "$pg" = "none" ] || VERIFY_OK=0
done < "$TMP/jobs.txt"

# ---------------- result ----------------
if [ -n "$FIXED" ] && site_ok; then
  say "FIXED BY: $FIXED"
  [ "$VERIFY_OK" = "1" ] && say "JOBS_VERIFIED" || say "JOBS_CHECK_FAILED (see lines above)"
  say "SITE_FIXED"
else
  say "== STILL DOWN. Key errors: =="
  probe | cut -c1-175 | tee -a "$RPT"
  [ -n "$LL" ] && grep -a '\.ERROR\|\.CRITICAL' "$LL" | tail -2 | cut -c1-175
  say "Fixes that did not help were undone. Report: $RPT"
  say "STILL_DOWN"
fi
