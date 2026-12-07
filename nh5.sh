#!/bin/bash
# NaukriHunter nh5: move 30 TutorPapa jobs to NaukriHunter company;
# give 33 exact-title Medical Representative jobs unique honest titles.
# Does not change slugs/URLs or the TutorPapa company row. Never cp -a onto the site root.
set -u
D=/var/www/naukrihunter
PHP=/www/server/php/83/bin/php
cd "$D" || { echo STOPPED; exit 1; }
[ -f artisan ] || { echo STOPPED; exit 1; }
[ -f database/database.sqlite ] || { echo STOPPED missing sqlite; exit 1; }

U=$(ps -eo user:20,args 2>/dev/null | grep '[p]hp-fpm' | awk '$1!="root"{print $1; exit}')
[ -n "$U" ] && id "$U" >/dev/null 2>&1 || U=www-data
fixperms() { chown -R "$U:$U" database storage bootstrap/cache 2>/dev/null || true; }
TMP=
cleanup() { fixperms; [ -n "$TMP" ] && rm -rf "$TMP"; }
trap cleanup EXIT
echo "php-fpm user: $U"
fixperms

B=storage/app/backups/dec8-titles
mkdir -p "$B" || { echo STOPPED; exit 1; }
STAMP=$(date +%Y%m%d-%H%M%S)
cp -p database/database.sqlite "$B/database.sqlite.$STAMP" || { echo STOPPED backup failed; exit 1; }
echo "Backup $B/database.sqlite.$STAMP"

TMP=$(mktemp -d) || { echo STOPPED; exit 1; }
cat > "$TMP/nh5-update.php" << 'NH5PHP'
<?php
use App\Models\City;
use App\Models\Company;
use App\Models\JobPost;
use Illuminate\Support\Facades\DB;

$tp = JobPost::with(['company', 'locations.city'])->whereHas('company', fn ($q) => $q->where('name', 'TutorPapa'))->get();
$mr = JobPost::with(['locations.city'])->where('title', 'Medical Representative')->get();
echo "TutorPapa jobs: {$tp->count()}\n";
echo "Medical Representative titles: {$mr->count()}\n";
if ($tp->count() !== 30 || $mr->count() !== 33) {
    fwrite(STDERR, "STOPPED expected 30 TutorPapa jobs and 33 Medical Representative titles, got {$tp->count()} and {$mr->count()}\n");
    exit(1);
}

$makeTitle = function (JobPost $job): string {
    $cities = $job->locations->map(fn ($l) => $l->city?->name)->filter()->unique()->values();
    $place = match (true) {
        $cities->isEmpty() => 'India',
        $cities->count() === 1 => $cities[0],
        $cities->count() === 2 => $cities[0].' & '.$cities[1],
        default => $cities->slice(0, -1)->implode(', ').' & '.$cities->last(),
    };
    $min = (int) $job->experience_min;
    $max = (int) $job->experience_max;
    $exp = match (true) {
        $max === 0 && $min === 0 => 'Fresher',
        $min === $max => $min.' '.($min === 1 ? 'Yr' : 'Yrs'),
        default => $min.'–'.$max.' Yrs',
    };

    return "Medical Representative (Pharma Sales) – {$place}, {$exp}";
};

$byTitle = [];
$byId = [];
foreach ($mr as $job) {
    $t = $makeTitle($job);
    if (isset($byTitle[$t])) {
        fwrite(STDERR, "STOPPED title collision: {$t}\n");
        exit(1);
    }
    $byTitle[$t] = $job->id;
    $byId[$job->id] = $t;
}

$now = now();
$urls = [];

try {
    DB::transaction(function () use ($tp, $mr, $byId, $now, &$urls) {
        $nh = Company::query()
            ->where('name', 'NaukriHunter')
            ->orWhereIn('slug', ['naukri-hunter', 'naukrihunter'])
            ->first();

        if (! $nh) {
            $lucknow = City::where('slug', 'lucknow')->value('id');
            $id = DB::table('companies')->insertGetId([
                'name' => 'NaukriHunter',
                'slug' => 'naukri-hunter',
                'legal_name' => 'NAUKRI HUNTER',
                'website' => 'https://naukrihunter.com',
                'address' => '293 & 294, Sahara Shopping Centre, First Floor, near Lekhraj Market Metro Station Gate No. 3, Lucknow, Uttar Pradesh',
                'city_id' => $lucknow,
                'pincode' => '226016',
                'about' => 'NaukriHunter is a job portal connecting job seekers with verified employers across India.',
                'contact_email' => 'naukritou@gmail.com',
                'contact_phone' => '8188998899',
                'verification_status' => 'verified',
                'verification_reason' => 'House company for NaukriHunter-posted jobs',
                'verification_changed_at' => $now,
                'verified_at' => $now,
                'is_sample' => 0,
                'created_at' => $now,
                'updated_at' => $now,
            ]);
            $nh = Company::findOrFail($id);
            echo "Created NaukriHunter company id={$nh->id}\n";
        } else {
            $status = is_object($nh->verification_status) ? $nh->verification_status->value : (string) $nh->verification_status;
            if ($status !== 'verified') {
                DB::table('companies')->where('id', $nh->id)->update([
                    'verification_status' => 'verified',
                    'verified_at' => $now,
                    'updated_at' => $now,
                ]);
                echo "Reused NaukriHunter company id={$nh->id} (marked verified)\n";
            } else {
                echo "Reused NaukriHunter company id={$nh->id}\n";
            }
        }

        $n = DB::table('job_posts')->whereIn('id', $tp->pluck('id')->all())->update([
            'company_id' => $nh->id,
            'updated_at' => $now,
        ]);
        echo "Moved {$n} jobs from TutorPapa to NaukriHunter\n";
        foreach ($tp as $job) {
            $urls[] = $job->url();
        }

        foreach ($mr as $job) {
            DB::table('job_posts')->where('id', $job->id)->update([
                'title' => $byId[$job->id],
                'updated_at' => $now,
            ]);
            $urls[] = $job->url();
        }
        echo "Retitled 33 Medical Representative jobs\n";
        $i = 0;
        foreach ($mr as $job) {
            if ($i < 3) {
                echo "  Example: {$byId[$job->id]}\n";
            }
            $i++;
        }
    });
} catch (Throwable $e) {
    fwrite(STDERR, "STOPPED ".$e->getMessage()."\n");
    exit(1);
}

if (class_exists(\App\Support\IndexNow::class)) {
    try {
        $ok = \App\Support\IndexNow::submit(array_values(array_unique($urls)));
        echo $ok ? "IndexNow submitted ".count(array_unique($urls))." URLs\n" : "IndexNow submit failed (non-fatal)\n";
    } catch (Throwable $e) {
        echo "IndexNow skipped: ".$e->getMessage()."\n";
    }
} else {
    echo "IndexNow class not present, skipped\n";
}

NH5PHP

# Boot the app and run the updater as a script (reliable exit codes).
if ! NH5_UPDATE="$TMP/nh5-update.php" "$PHP" -r 'require "vendor/autoload.php"; $app=require "bootstrap/app.php"; $app->make(Illuminate\Contracts\Console\Kernel::class)->bootstrap(); $f=getenv("NH5_UPDATE"); if (!$f || !is_file($f)) { fwrite(STDERR, "STOPPED missing updater".PHP_EOL); exit(1);} require $f;'; then
  echo STOPPED
  exit 1
fi

"$PHP" artisan cache:clear || true
"$PHP" artisan optimize || true

if "$PHP" artisan list --raw 2>/dev/null | grep -q '^indexnow:install-key'; then
  "$PHP" artisan indexnow:install-key --submit-all --host=naukrihunter.com || echo "IndexNow artisan submit skipped (non-fatal)"
fi

fixperms
echo ALL_DONE
