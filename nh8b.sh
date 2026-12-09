#!/bin/bash
# NaukriHunter nh8 (v2): job cards show only the employer logo (contained, white background,
# NaukriHunter icon when a company has no logo) + trimmed OptiStaff logo (same file path).
# v2: the home page "Today's hunt" list is handled for ANY live version of home.blade.php:
#   known old -> the logo-only change is applied, known new / already logo-only -> skipped,
#   anything else -> targeted in-place patch of only the Today's hunt logo markup.
#   If that markup is not recognised, home is left untouched ("home: skipped (unknown version)").
# Copies/patches individual files only. Idempotent: safe to run twice.
# Never touches the DB, mail, DNS or SSL.
set -u
D=/var/www/naukrihunter
PHP=/www/server/php/83/bin/php
SITE=${NH_SITE_URL:-https://naukrihunter.com}
[ -n "${NH_SITE_URL:-}" ] && SITE="$NH_SITE_URL"
cd "$D" || { echo "STOPPED cannot cd $D"; exit 1; }
[ -f artisan ] || { echo "STOPPED artisan missing"; exit 1; }

U=$(ps -eo user:20,args 2>/dev/null | grep '[p]hp-fpm' | awk '$1!="root"{print $1; exit}')
[ -n "$U" ] && id "$U" >/dev/null 2>&1 || U=www-data
TMP=
LOGO=storage/app/public/logos/aAe2kvH0pw6gVRa0PuDiP6f6gTG6b088QyOe8fQb-256.webp
fixperms() {
  for f in resources/views/partials/job-card.blade.php resources/views/public/home.blade.php "$LOGO"; do
    [ -e "$f" ] && chown "$U:$U" "$f" 2>/dev/null
  done
  chown -R "$U:$U" storage/app/backups/dec9-card-logo storage/framework/views 2>/dev/null || true
  return 0
}
cleanup() { fixperms; [ -n "${TMP:-}" ] && rm -rf "$TMP"; }
trap cleanup EXIT
echo "php-fpm user: $U"

CARD=resources/views/partials/job-card.blade.php
HOME_=resources/views/public/home.blade.php
LOGON=aAe2kvH0pw6gVRa0PuDiP6f6gTG6b088QyOe8fQb-256.webp
# Use the file the web server actually serves at /storage/logos/... (public/storage may be a symlink or a real copy).
for cand in "public/storage/logos/$LOGON" "storage/app/public/logos/$LOGON"; do
  if [ -f "$cand" ]; then LOGO="$cand"; break; fi
done
CARD_OLD=9b1f90aa2fa96e36b80bcf26878bafa89a167f80; CARD_NEW=a18c55dc7856e2b5813f9f5bccdf5f1ee442b083
# home known versions:
#   80a60c4f = GitHub main (broken by commit bcac6c6: spaces before $ removed, file cut off in the companies section)
#   2171589c = branch job-card-logo-only (same broken file + logo-only change)
#   ba9c7573 = parent of bcac6c6 (66a9fcc), complete file
#   3958d214 = ba9c7573 with the logo-only change
HOME_OLDS="80a60c4f4f009a9c4c2ca7c3fb68431454f888ba ba9c7573201b26bce06bd7b679c9159cb0b5ac26"
HOME_NEWS="2171589c44f6a3ed5664c8a1cc1b5b21f7b79bd8 3958d2144da1ba1b4221b70dc83b6e59b1c18567"
LOGO_OLD=711aadb95efbcc4bd85fb73c4dfb3cfa1155e2b7; LOGO_NEW=4d79d20b469bc3fc116510d20878ce573935be25

in_list() { local x=$1; shift; for y in "$@"; do [ "$x" = "$y" ] && return 0; done; return 1; }
hobj() { git hash-object "$1" 2>/dev/null || sha1sum "$1" 2>/dev/null | awk '{print $1}'; }
state() { # file old new -> old|new|other
  if [ ! -f "$1" ]; then echo missing; return; fi
  h=$(hobj "$1")
  if [ "$h" = "$3" ]; then echo new; elif [ "$h" = "$2" ]; then echo old; else echo other; fi
}
home_state() {
  if [ ! -f "$HOME_" ]; then echo missing; return; fi
  h=$(hobj "$HOME_")
  if in_list "$h" $HOME_NEWS; then echo new; elif in_list "$h" $HOME_OLDS; then echo old; else echo other; fi
}
S_CARD=$(state "$CARD" $CARD_OLD $CARD_NEW)
S_HOME=$(home_state)
S_LOGO=$(state "$LOGO" $LOGO_OLD $LOGO_NEW)
echo "job-card: $S_CARD | home: $S_HOME | optistaff logo: $S_LOGO"
# job-card and the logo must be a known version; home may be any version (handled below).
for s in "$S_CARD" "$S_LOGO"; do
  if [ "$s" = other ] || [ "$s" = missing ]; then
    echo "STOPPED job-card or the OptiStaff logo is missing or differs from both the known old and new versions (see above)"
    exit 1
  fi
done
if [ "$S_HOME" = missing ]; then
  echo "STOPPED $HOME_ is missing"
  exit 1
fi

B=storage/app/backups/dec9-card-logo
RUN="$B/run-$(date +%Y%m%d-%H%M%S)-$$"
mkdir -p "$RUN/resources/views/partials" "$RUN/resources/views/public" "$RUN/logos" || { echo "STOPPED backup dir"; exit 1; }
# Per-run copies of the files exactly as they were before THIS run (used for rollback).
cp -p "$CARD" "$RUN/$CARD" || { echo "STOPPED backup failed $CARD"; exit 1; }
cp -p "$HOME_" "$RUN/$HOME_" || { echo "STOPPED backup failed $HOME_"; exit 1; }
cp -p "$LOGO" "$RUN/logos/$LOGON" || { echo "STOPPED backup failed $LOGO"; exit 1; }
for other in "public/storage/logos/$LOGON" "storage/app/public/logos/$LOGON"; do
  if [ -f "$other" ] && [ ! "$other" -ef "$LOGO" ]; then cp -p "$other" "$RUN/logos/other-$LOGON"; fi
done
# Keep the first-ever copy too (never overwritten).
mkdir -p "$B/resources/views/partials" "$B/resources/views/public" "$B/logos"
[ -f "$B/$CARD" ] || cp -p "$CARD" "$B/$CARD"
[ -f "$B/$HOME_" ] || cp -p "$HOME_" "$B/$HOME_"
[ -f "$B/logos/$LOGON" ] || cp -p "$LOGO" "$B/logos/$LOGON"
echo "Backup folder: $B (this run: $RUN)"

CARD_CHANGED=0; HOME_CHANGED=0; LOGO_CHANGED=0; HOME_SKIPPED=0
restore() {
  if [ "$CARD_CHANGED$HOME_CHANGED$LOGO_CHANGED" = "000" ]; then
    echo "STOPPED $1 (nothing was changed in this run)"
    exit 1
  fi
  [ "$CARD_CHANGED" = 1 ] && cp -p "$RUN/$CARD" "$CARD"
  [ "$HOME_CHANGED" = 1 ] && cp -p "$RUN/$HOME_" "$HOME_"
  [ "$LOGO_CHANGED" = 1 ] && cp -p "$RUN/logos/$LOGON" "$LOGO"
  if [ "$LOGO_CHANGED" = 1 ] && [ -f "$RUN/logos/other-$LOGON" ]; then
    for other in "public/storage/logos/$LOGON" "storage/app/public/logos/$LOGON"; do
      [ -f "$other" ] && [ ! "$other" -ef "$LOGO" ] && cp -p "$RUN/logos/other-$LOGON" "$other"
    done
  fi
  "$PHP" artisan view:clear >/dev/null 2>&1 || true
  echo "Rolled back the files changed in this run."
  echo "STOPPED $1"
  exit 1
}

http_code() { # url -> code (3 tries)
  local c=000
  for i in 1 2 3; do
    c=$(curl -s -o /dev/null -L -w '%{http_code}' "$1" 2>/dev/null)
    [ "$c" = "200" ] && break
    sleep 3
  done
  echo "$c"
}

TMP=$(mktemp -d) || { echo "STOPPED mktemp"; exit 1; }
HOME_NEW_PAYLOAD=2171589c44f6a3ed5664c8a1cc1b5b21f7b79bd8
if [ "$S_CARD" = new ] && [ "$S_HOME" = new ] && [ "$S_LOGO" = new ]; then
  echo "Already applied earlier, nothing to change."
else
  if ! base64 -d <<'NH_PAYLOAD' | tar -xz -C "$TMP"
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
/QcDIehgAHgAAA==
NH_PAYLOAD
  then
    echo "STOPPED payload could not be unpacked"
    exit 1
  fi
  [ "$(hobj "$TMP/$CARD")" = "$CARD_NEW" ] || { echo "STOPPED payload job-card mismatch"; exit 1; }
  [ "$(hobj "$TMP/$HOME_")" = "$HOME_NEW_PAYLOAD" ] || { echo "STOPPED payload home mismatch"; exit 1; }
  [ "$(hobj "$TMP/logo/optistaff-trimmed-256.webp")" = "$LOGO_NEW" ] || { echo "STOPPED payload logo mismatch"; exit 1; }

  if [ "$S_CARD" = old ]; then
    cp "$TMP/$CARD" "$CARD" || restore "copy job-card failed"
    CARD_CHANGED=1
    echo "job-card: updated"
  else
    echo "job-card: already new"
  fi
  if [ "$S_LOGO" = old ]; then
    cp "$TMP/logo/optistaff-trimmed-256.webp" "$LOGO" || restore "copy logo failed"
    LOGO_CHANGED=1
    echo "optistaff logo: updated"
  else
    echo "optistaff logo: already new"
  fi
  for other in "public/storage/logos/$LOGON" "storage/app/public/logos/$LOGON"; do
    if [ -f "$other" ] && [ ! "$other" -ef "$LOGO" ] && [ "$(hobj "$other")" = "$LOGO_OLD" ]; then
      cp "$TMP/logo/optistaff-trimmed-256.webp" "$other" || restore "copy second logo failed"
      chown "$U:$U" "$other" 2>/dev/null || true
      echo "Also updated separate copy: $other"
    fi
  done

  # ---- home: Today's hunt logo ----
  if [ "$S_HOME" = new ]; then
    echo "home: already new"
  else
    cat > "$TMP/home-hunt-logo.php" <<'NH_PATCH_PHP'
<?php
// nh8 home patch: in resources/views/public/home.blade.php change ONLY the logo/image markup of the
// "Today's hunt" list so it always shows the company logo (contained, white background, ring border,
// NaukriHunter icon when the company has no logo).
// Exit codes: 0 = patched, 10 = already logo-only, 20 = anchor not found / ambiguous (file untouched).
$file = $argv[1] ?? '';
$src = @file_get_contents($file);
if ($src === false) { fwrite(STDERR, "cannot read $file\n"); exit(20); }

$hunt = "Today\xE2\x80\x99s hunt"; // Today's hunt with curly apostrophe
if (substr_count($src, $hunt) === 0) { $hunt = "Today's hunt"; }
$nh = substr_count($src, $hunt);
if ($nh !== 1) { fwrite(STDERR, "anchor 'Today's hunt' found $nh times\n"); exit(20); }
$start = strpos($src, $hunt);
$end = strpos($src, 'Free for job seekers', $start);
if ($end === false) { fwrite(STDERR, "anchor 'Free for job seekers' not found after Today's hunt\n"); exit(20); }
$region = substr($src, $start, $end - $start);

$NEW = '<img src="{{ $j->company->logoUrl() ?: asset(\'images/brand/logo-icon.svg\') }}" alt="" class="size-9 shrink-0 rounded-lg bg-white object-contain ring-1 ring-line" width="36" height="36" loading="lazy" decoding="async">';

if (strpos($region, 'logo-icon.svg') !== false && strpos($region, 'object-contain ring-1 ring-line') !== false) {
    echo "already logo-only\n"; exit(10);
}

// Tag internals that may contain ">" inside quoted Blade expressions such as {{ $j->company->logoUrl() }}.
$TAG = '(?:[^>"\']|"[^"]*"|\'[^\']*\')*';
// Old form A: @if (logo) <img ... object-cover ...> @else <span ... initials ...> @endif
$reA = '/@if\s*\(\s*\$j->company->logoUrl\(\)\s*\)\s*<img\b' . $TAG . '\bclass="size-9 shrink-0 rounded-lg object-cover"' . $TAG . '>\s*@else\s*<span\b' . $TAG . '>\s*\{\{\s*\$j->company->initials\(\)\s*\}\}\s*<\/span>\s*@endif/s';
// Old form B: initials <span> only
$reB = '/<span\b' . $TAG . '\bclass="grid size-9 (?:shrink-0 )?place-items-center rounded-lg font-display text-sm[^"]*"' . $TAG . '>\s*\{\{\s*\$j->company->initials\(\)\s*\}\}\s*<\/span>/s';

$countA = preg_match_all($reA, $region);
$countB = preg_match_all($reB, $region);
$which = null;
if ($countA === 1) { $which = 'A'; }
elseif ($countA === 0 && $countB === 1) { $which = 'B'; }
if ($which === null) { fwrite(STDERR, "logo markup in Today's hunt not recognised (if/else=$countA, initials=$countB)\n"); exit(20); }

$re = $which === 'A' ? $reA : $reB;
$done = 0;
$newRegion = preg_replace_callback($re, function ($m) use ($NEW, &$done) { $done++; return $NEW; }, $region, 1);
if ($done !== 1 || $newRegion === null) { fwrite(STDERR, "replacement failed\n"); exit(20); }

$out = substr($src, 0, $start) . $newRegion . substr($src, $end);

// Safety: outside the Today's hunt region the file is byte-identical; inside it the new logo appears exactly once more.
if (substr($out, 0, $start) !== substr($src, 0, $start) || substr($out, $start + strlen($newRegion)) !== substr($src, $end)) {
    fwrite(STDERR, "unexpected change outside Today's hunt\n"); exit(20);
}
if (substr_count($out, 'object-contain ring-1 ring-line') !== substr_count($src, 'object-contain ring-1 ring-line') + 1) {
    fwrite(STDERR, "unexpected result\n"); exit(20);
}
if (@file_put_contents($file, $out) === false) { fwrite(STDERR, "cannot write $file\n"); exit(20); }
echo "patched (form $which)\n";
exit(0);
NH_PATCH_PHP
    cp -p "$HOME_" "$TMP/home.before"
    "$PHP" "$TMP/home-hunt-logo.php" "$HOME_" > "$TMP/patch.out" 2>&1
    PRC=$?
    if [ "$PRC" = 0 ]; then
      HOME_CHANGED=1
      # Check: only the Today's hunt block changed.
      if diff "$TMP/home.before" "$HOME_" > "$TMP/home.diff"; then
        restore "home patch reported a change but the file is identical"
      fi
      NCHG=$(grep -c '^[0-9]' "$TMP/home.diff")
      HUNTA=$(grep -n 'Today.s hunt' "$TMP/home.before" | head -1 | cut -d: -f1)
      HUNTB=$(grep -n 'Free for job seekers' "$TMP/home.before" | head -1 | cut -d: -f1)
      OUTSIDE=$(awk -v a="$HUNTA" -v b="$HUNTB" '/^[0-9]/{ split($0, r, /[,c]/); if (r[1]+0 < a+0 || r[1]+0 > b+0) print }' "$TMP/home.diff")
      if [ "$NCHG" != 1 ] || [ -n "$OUTSIDE" ]; then
        restore "home patch changed something outside the Today's hunt block"
      fi
      grep -q '^>.*object-contain ring-1 ring-line' "$TMP/home.diff" || restore "home patch did not add the logo-only markup"
      if [ "$S_HOME" = old ]; then echo "home: updated (known old version, Today's hunt logo only)"; else echo "home: patched in place (unknown version, Today's hunt logo only)"; fi
    elif [ "$PRC" = 10 ]; then
      echo "home: already logo-only"
    else
      HOME_SKIPPED=1
      cp -p "$TMP/home.before" "$B/home.blade.php.unknown-$(date +%Y%m%d-%H%M%S)" 2>/dev/null || true
      echo "home: skipped (unknown version)"
      sed 's/^/  reason: /' "$TMP/patch.out"
      echo "  A copy of the live home file was saved in $B"
    fi
  fi
fi

fixperms
chmod 644 "$CARD" "$HOME_" "$LOGO" 2>/dev/null || true

"$PHP" artisan view:clear || restore "view:clear failed"

[ "$(state "$CARD" $CARD_OLD $CARD_NEW)" = new ] || restore "job-card not updated"
[ "$(state "$LOGO" $LOGO_OLD $LOGO_NEW)" = new ] || restore "logo not updated"
if [ "$HOME_SKIPPED" = 0 ]; then
  HS=$(home_state)
  if [ "$HS" != new ]; then
    # patched unknown version: confirm the Today's hunt block now has the logo-only markup
    if ! "$PHP" -r '$s = file_get_contents($argv[1]); $a = strpos($s, "Today"); $b = $a === false ? false : strpos($s, "Free for job seekers", $a); exit(($a !== false && $b !== false && strpos(substr($s, $a, $b - $a), "object-contain ring-1 ring-line") !== false) ? 0 : 1);' "$HOME_"; then
      restore "home Today's hunt is not logo-only after the change"
    fi
  fi
fi

# Compile check of the Blade views (catches a broken home/job-card before visitors see it).
cat > "$TMP/bladechk.php" <<'NH_BLADE_PHP'
<?php
require getcwd().'/vendor/autoload.php';
$app = require getcwd().'/bootstrap/app.php';
$app->make(Illuminate\Contracts\Console\Kernel::class)->bootstrap();
$bad = 0;
foreach (array_slice($argv, 1) as $f) {
    try {
        $php = app('blade.compiler')->compileString(file_get_contents($f));
    } catch (Throwable $e) {
        echo "$f: Blade error: ".$e->getMessage()."\n"; $bad = 1; continue;
    }
    $tmp = tempnam(sys_get_temp_dir(), 'nhbl').'.php';
    file_put_contents($tmp, $php);
    exec(escapeshellarg(PHP_BINARY).' -l '.escapeshellarg($tmp).' 2>&1', $o, $rc);
    @unlink($tmp);
    if ($rc !== 0) { echo "$f: compiled PHP has a syntax error\n"; $bad = 1; }
}
exit($bad);
NH_BLADE_PHP
if [ "$HOME_SKIPPED" = 1 ]; then CHECK_FILES="$CARD"; else CHECK_FILES="$CARD $HOME_"; fi
if ! "$PHP" "$TMP/bladechk.php" $CHECK_FILES > "$TMP/blade.out" 2>&1; then
  # If the file was already broken before this run, do not blame this run; only roll back if we changed it.
  if [ "$HOME_CHANGED" = 1 ] || [ "$CARD_CHANGED" = 1 ]; then
    sed 's/^/  /' "$TMP/blade.out"
    restore "a changed view does not compile"
  fi
  echo "Note: compile check could not confirm the views (see below); continuing to the page checks."
  sed 's/^/  /' "$TMP/blade.out"
else
  echo "Blade compile check: OK"
fi

HOME_CODE=$(http_code "$SITE/")
JOBS_CODE=$(http_code "$SITE/jobs")
echo "/ HTTP: $HOME_CODE"
echo "/jobs HTTP: $JOBS_CODE"
[ "$HOME_CODE" = "200" ] || restore "homepage / did not return 200"
[ "$JOBS_CODE" = "200" ] || restore "jobs page did not return 200"

if [ "$HOME_SKIPPED" = 1 ]; then
  echo "ALL_DONE (home skipped: unknown version, left untouched)"
else
  echo ALL_DONE
fi
