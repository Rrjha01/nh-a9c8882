#!/bin/bash
# NaukriHunter nh9: add ONE job (Sr. Accountant / Finance Manager, Mirzapur, 1 opening, 60-80k/month).
# Idempotent: if the job already exists it prints ALREADY_EXISTS and changes nothing.
# Backs up the DB first. Only touches the one job (+ its location/skills). Never runs migrations.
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

B=storage/app/backups/dec9-mirzapur-job
mkdir -p "$B" || { echo STOPPED; exit 1; }
STAMP=$(date +%Y%m%d-%H%M%S)
cp -p database/database.sqlite "$B/database.sqlite.$STAMP" || { echo STOPPED backup failed; exit 1; }
echo "Backup $B/database.sqlite.$STAMP"

TMP=$(mktemp -d) || { echo STOPPED; exit 1; }
cat > "$TMP/nh9-add.php" << 'NH9PHP'
<?php
use App\Models\Category;
use App\Models\City;
use App\Models\Company;
use App\Models\JobPost;
use App\Models\Skill;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

$SLUG = 'sr-accountant-finance-manager-job-mirzapur';
$TITLE = 'Sr. Accountant / Finance Manager - Mirzapur (Allahabad Region), UP | 10-20 Yrs | 60-80k/month';
$HOST = 'https://naukrihunter.com';
$urlFile = getenv('NH9_URLFILE');

// The JobPost saving hook regenerates slug from the title, so match on title (slug kept as fallback).
$existing = JobPost::withoutGlobalScopes()->where(function ($q) use ($TITLE, $SLUG) {
    $q->where('title', $TITLE)->orWhere('slug', $SLUG)->orWhere('slug', \Illuminate\Support\Str::slug(\Illuminate\Support\Str::limit($TITLE, 70, '')));
})->orderBy('id')->first();
if ($existing) {
    $existing->load('locations.city');
    $path = parse_url($existing->url(), PHP_URL_PATH);
    echo "ALREADY_EXISTS (job id {$existing->id})\n";
    file_put_contents($urlFile, $HOST.$path);
    exit(0);
}

$company = Company::query()->where('name', 'NaukriHunter')->orWhereIn('slug', ['naukri-hunter', 'naukrihunter'])->first()
    ?: Company::query()->where('name', 'Galaxy Resource Private Limited')->first();
if (! $company) {
    fwrite(STDERR, "STOPPED no NaukriHunter company found\n");
    exit(1);
}
$status = is_object($company->verification_status) ? $company->verification_status->value : (string) $company->verification_status;
if ($status !== 'verified') {
    fwrite(STDERR, "STOPPED company {$company->name} is not verified (status {$status})\n");
    exit(1);
}
echo "Employer company: {$company->name} (id {$company->id})\n";

$city = City::where('slug', 'mirzapur')->first() ?: City::where('name', 'Mirzapur')->first();
$cityCreated = false;
if (! $city) {
    $city = new City;
    $city->name = 'Mirzapur';
    $city->slug = 'mirzapur';
    $city->state = 'Uttar Pradesh';
    $city->state_code = 'UP';
    $city->is_popular = false;
    $city->sort = 100;
    $city->save();
    $cityCreated = true;
}
echo 'City: '.$city->name.', '.$city->state.($cityCreated ? ' (new city added to the city list)' : '')."\n";

$cat = Category::where('slug', 'accounting-finance')->first()
    ?: Category::where('name', 'like', '%Account%')->first()
    ?: Category::where('name', 'like', '%Finance%')->first();
if (! $cat) {
    fwrite(STDERR, "STOPPED no Accounts/Finance category found\n");
    exit(1);
}
echo "Category: {$cat->name}\n";

$description = \App\Support\Html::clean(base64_decode(<<<'B64'
PHA+TG9va2luZyBmb3IgPHN0cm9uZz5zZW5pb3IgYWNjb3VudGFudCBqb2JzIGluIE1pcnphcHVy
PC9zdHJvbmc+IG9yIDxzdHJvbmc+ZmluYW5jZSBtYW5hZ2VyIGpvYnM8L3N0cm9uZz4gaW4gdGhl
IFByYXlhZ3JhaiAoQWxsYWhhYmFkKSByZWdpb24/IDxzdHJvbmc+TmF1a3JpSHVudGVyPC9zdHJv
bmc+IGhhcyBsaXN0ZWQgYSBmdWxsLXRpbWUsIG9uLXNpdGUgPHN0cm9uZz5Tci4gQWNjb3VudGFu
dCAvIEZpbmFuY2UgTWFuYWdlcjwvc3Ryb25nPiBwb3NpdGlvbiB3aXRoIDxzdHJvbmc+JiM4Mzc3
OzYwLDAwMCAtICYjODM3Nzs4MCwwMDAgcGVyIG1vbnRoPC9zdHJvbmc+IHNhbGFyeSBmb3IgcHJv
ZmVzc2lvbmFscyB3aXRoIDEwLTIwIHllYXJzIG9mIGFjY291bnRpbmcgZXhwZXJpZW5jZS48L3A+
CjxoMz5Db3JlIHNraWxscyByZXF1aXJlZDwvaDM+Cjx1bD4KPGxpPlRhbGx5IChhY2NvdW50cywg
R1NULCBURFMpPC9saT4KPGxpPkdTVCByZXR1cm4gZmlsaW5nIGFuZCBURFMgY29tcGxpYW5jZTwv
bGk+CjxsaT5CYW5raW5nOiB0ZXJtIGxvYW5zLCBMQywgYmFuayBndWFyYW50ZWVzLCBleHBvcnQg
ZmluYW5jZTwvbGk+CjxsaT5NSVMgcmVwb3J0aW5nIGFuZCByZWNvbmNpbGlhdGlvbjwvbGk+Cjxs
aT5CYWxhbmNlIFNoZWV0IGFuZCBQJmFtcDtMIGZpbmFsaXNhdGlvbjwvbGk+CjxsaT5FLVdheSBi
aWxsIHByb2Nlc3Npbmc8L2xpPgo8bGk+QnVkZ2V0aW5nIGFuZCB2YXJpYW5jZSBhbmFseXNpczwv
bGk+CjxsaT5BdWRpdCBjb29yZGluYXRpb248L2xpPgo8L3VsPgo8aDM+Sm9iIGluZm9ybWF0aW9u
PC9oMz4KPHRhYmxlPgo8dGJvZHk+Cjx0cj48dGQ+PHN0cm9uZz5UaXRsZTwvc3Ryb25nPjwvdGQ+
PHRkPlNyLiBBY2NvdW50YW50IC8gRmluYW5jZSBNYW5hZ2VyPC90ZD48L3RyPgo8dHI+PHRkPjxz
dHJvbmc+Q2l0eTwvc3Ryb25nPjwvdGQ+PHRkPk1pcnphcHVyLCBVdHRhciBQcmFkZXNoPC90ZD48
L3RyPgo8dHI+PHRkPjxzdHJvbmc+U2FsYXJ5PC9zdHJvbmc+PC90ZD48dGQ+JiM4Mzc3OzYwLDAw
MCAtICYjODM3Nzs4MCwwMDAgcGVyIG1vbnRoPC90ZD48L3RyPgo8dHI+PHRkPjxzdHJvbmc+RXhw
ZXJpZW5jZTwvc3Ryb25nPjwvdGQ+PHRkPjEwLTIwIHllYXJzPC90ZD48L3RyPgo8dHI+PHRkPjxz
dHJvbmc+UXVhbGlmaWNhdGlvbjwvc3Ryb25nPjwvdGQ+PHRkPk1CQSAvIFBHREJNIChGaW5hbmNl
ICZhbXA7IEFjY291bnRpbmcpLCBNLkNvbSBvciBCLkNvbTwvdGQ+PC90cj4KPHRyPjx0ZD48c3Ry
b25nPlByZWZlcmVuY2U8L3N0cm9uZz48L3RkPjx0ZD5NaXJ6YXB1ciAvIEVhc3Rlcm4gVVAgY2Fu
ZGlkYXRlczwvdGQ+PC90cj4KPHRyPjx0ZD48c3Ryb25nPkpvYiB0eXBlPC9zdHJvbmc+PC90ZD48
dGQ+RnVsbC10aW1lPC90ZD48L3RyPgo8L3Rib2R5Pgo8L3RhYmxlPgoKPGgzPlJlc3BvbnNpYmls
aXRpZXM8L2gzPgo8dWw+CjxsaT5UYWxseSBhY2NvdW50aW5nIHdpdGggR1NUIHJldHVybiBhbmQg
VERTIGNvbXBsaWFuY2U8L2xpPgo8bGk+RnVuZGluZyB0aHJvdWdoIHRlcm0gbG9hbnMsIExDLCBi
YW5rIGd1YXJhbnRlZXMgYW5kIGV4cG9ydCBmaW5hbmNlIGZhY2lsaXRpZXM8L2xpPgo8bGk+TUlT
IHByZXBhcmF0aW9uIGFuZCB1cGtlZXA8L2xpPgo8bGk+Um91dGluZSBiYW5rIHRyYW5zYWN0aW9u
cyBhbmQgZm9sbG93LXVwczwvbGk+CjxsaT5BY2NvdW50aW5nIGRhdGEgZW50cnkgYW5kIHJlY29u
Y2lsaWF0aW9uIHN0YXRlbWVudHM8L2xpPgo8bGk+Qm9va3Mgb2YgYWNjb3VudHMgYW5kIGNhc2gg
bWFuYWdlbWVudDwvbGk+CjxsaT5UYXggcmV0dXJuIHByZXBhcmF0aW9uIGFuZCBmaWxpbmc8L2xp
Pgo8bGk+RmluYWwgYWNjb3VudHM6IEJhbGFuY2UgU2hlZXQgYW5kIFByb2ZpdCAmYW1wOyBMb3Nz
PC9saT4KPGxpPkUtV2F5IGJpbGwgZ2VuZXJhdGlvbiBhbmQgcHJvY2Vzc2luZzwvbGk+CjxsaT5C
dWRnZXRpbmcgYW5kIGJ1ZGdldCB2cyBhY3R1YWwgY29tcGFyaXNvbjwvbGk+CjxsaT5BY2NvdW50
aW5nIGRhdGEgYW5hbHlzaXMgYW5kIGZpbmFuY2lhbCByZXBvcnRpbmc8L2xpPgo8bGk+QW5udWFs
IGF1ZGl0IGNvb3JkaW5hdGlvbiBhbmQgY29tcGxldGlvbjwvbGk+CjwvdWw+CjxoMz5LUkEgKEtl
eSBSZXN1bHQgQXJlYXMpPC9oMz4KPHVsPgo8bGk+PHN0cm9uZz5UYXhhdGlvbjo8L3N0cm9uZz4g
b24tdGltZSBHU1QsIFREUyBhbmQgdGF4IHJldHVybiBmaWxpbmc8L2xpPgo8bGk+PHN0cm9uZz5G
aW5hbmNlIGFycmFuZ2VtZW50Ojwvc3Ryb25nPiB0aW1lbHkgc2FuY3Rpb24vcmVuZXdhbCBvZiB0
ZXJtIGxvYW4sIExDIGFuZCBCRyBsaW1pdHM8L2xpPgo8bGk+PHN0cm9uZz5SZXBvcnRpbmc6PC9z
dHJvbmc+IG1vbnRobHkgTUlTIGFuZCBmaW5hbmNpYWwgcmVwb3J0cyBkZWxpdmVyZWQgb24gdGlt
ZTwvbGk+CjxsaT48c3Ryb25nPkFjY3VyYWN5Ojwvc3Ryb25nPiByZWNvbmNpbGVkIGJvb2tzLCBj
YXNoIGFuZCBiYW5rIHN0YXRlbWVudHM8L2xpPgo8bGk+PHN0cm9uZz5GaW5hbGlzYXRpb246PC9z
dHJvbmc+IEJhbGFuY2UgU2hlZXQgYW5kIFAmYW1wO0wgcmVhZHkgYmVmb3JlIGF1ZGl0PC9saT4K
PGxpPjxzdHJvbmc+QXVkaXQgJmFtcDsgYnVkZ2V0Ojwvc3Ryb25nPiBhbm51YWwgYXVkaXQgY29t
cGxldGVkIG9uIHNjaGVkdWxlOyBidWRnZXQgdnMgYWN0dWFsIG1vbml0b3JlZDwvbGk+CjwvdWw+
CjxoMz5BYm91dCB0aGUgY29tcGFueTwvaDM+CjxwPk91ciBjbGllbnQgaXMgYSByZXB1dGVkIHRy
YW5zZm9ybWVyIG1hbnVmYWN0dXJpbmcgY29tcGFueSBpbiBNaXJ6YXB1ciwgVXR0YXIgUHJhZGVz
aCwgZXN0YWJsaXNoZWQgaW4gMTk2Ni4gSXQgbWFudWZhY3R1cmVzIGFuZCBzdXBwbGllcyBwb3dl
ciBhbmQgZGlzdHJpYnV0aW9uIHRyYW5zZm9ybWVycyBhbmQgcmVsYXRlZCBlbGVjdHJpY2FsIHBy
b2R1Y3RzIHRvIHRoZSBpbmR1c3RyaWFsIGFuZCBwb3dlciBzZWN0b3JzLjwvcD4KPGgzPkVsaWdp
YmlsaXR5PC9oMz4KPHVsPgo8bGk+TUJBIC8gUEdEQk0gKEZpbmFuY2UgJmFtcDsgQWNjb3VudGlu
ZyksIE0uQ29tIG9yIEIuQ29tPC9saT4KPGxpPjEwLTIwIHllYXJzIG9mIGFjY291bnRpbmcgZXhw
ZXJpZW5jZTwvbGk+CjxsaT5DYW5kaWRhdGVzIGZyb20gTWlyemFwdXIgLyBFYXN0ZXJuIFVQIHBy
ZWZlcnJlZDwvbGk+CjwvdWw+CjxoMz5Ib3cgdG8gYXBwbHk8L2gzPgo8cD48c3Ryb25nPkFwcGx5
IE5vdzo8L3N0cm9uZz4gY2FsbCBvciBXaGF0c0FwcCA4MTg4OTk4ODY2IHwgODE4ODk5ODg5OSwg
b3IgZW1haWwgSW5mb0BnYWxheHlyZXNvdXJjZS5pbiB3aXRoIHlvdXIgdXBkYXRlZCByZXN1bWUu
PGJyPldhbGstaW4gcmVnaXN0cmF0aW9uOiAyOTMgJmFtcDsgMjk0LCBTYWhhcmEgU2hvcHBpbmcg
Q2VudHJlLCBGaXJzdCBGbG9vciwgbmVhciBMZWtocmFqIE1hcmtldCBNZXRybyBTdGF0aW9uIEdh
dGUgTm8uIDMsIEx1Y2tub3csIFVQIDIyNjAxNiAoOTowMCBBTSB0byAxMDowMCBQTSk8L3A+Cjxw
PjxzdHJvbmc+Tm8gY2hhcmdlcyBmb3IgY2FuZGlkYXRlcy48L3N0cm9uZz4gRW1wbG95ZXI6IE5h
dWtyaUh1bnRlci48L3A+CjxwPkxhc3QgZGF0ZSB0byBhcHBseTogOSBNYXJjaCAyMDI3LjwvcD4K
B64));
if (mb_strlen(strip_tags($description)) < 200) {
    fwrite(STDERR, "STOPPED description looks empty\n");
    exit(1);
}
foreach (['Mirzapur Electrical', 'MEI'] as $bad) {
    if (stripos(strip_tags($description).' '.$TITLE, $bad) !== false && preg_match('/\b'.preg_quote($bad, '/').'\b/', strip_tags($description).' '.$TITLE)) {
        fwrite(STDERR, "STOPPED client name found in content\n");
        exit(1);
    }
}

$data = [
    'title' => $TITLE,
    'slug' => $SLUG,
    'description' => $description,
    'category_id' => $cat->id,
    'work_mode' => 'onsite',
    'employment_type' => 'full_time',
    'experience_min' => 10,
    'experience_max' => 20,
    'salary_min' => 60000,
    'salary_max' => 80000,
    'salary_period' => 'month',
    'hide_salary' => false,
    'vacancies' => 1,
    'education' => 'graduate',
    'expires_on' => '2027-03-09',
    'seo_title' => 'Senior Accountant Finance Manager Job Mirzapur Allahabad Region UP',
    'meta_description' => 'Sr. Accountant / Finance Manager job in Mirzapur (Allahabad region), UP. Salary 60,000-80,000 per month, 10-20 yrs accounting. Call/WhatsApp 8188998866. Posted by NaukriHunter.',
    'focus_keyword' => 'senior accountant job in Mirzapur',
    'og_image_alt' => 'Senior accountant reviewing financial statements - Sr. Accountant / Finance Manager job in Mirzapur, UP - NaukriHunter',
    'industry' => 'Transformer Manufacturing',
    'occupational_category' => 'Senior Accountant / Finance Manager',
];
$table = (new JobPost)->getTable();
foreach (['seo_title', 'meta_description', 'focus_keyword', 'og_image_alt', 'industry', 'occupational_category'] as $col) {
    if (! Schema::hasColumn($table, $col)) {
        unset($data[$col]);
    }
}

$skills = ['Tally', 'GST Returns', 'TDS', 'MIS Reporting', 'Bank Reconciliation', 'Balance Sheet', 'Profit & Loss', 'Budgeting', 'E-Way Bill', 'Bank Finance', 'Letter of Credit', 'Bank Guarantee', 'Audit'];

$job = null;
try {
    DB::transaction(function () use (&$job, $data, $company, $city, $skills) {
        $job = new JobPost;
        $job->company_id = $company->id;
        $job->fill($data);
        $job->status = 'live';
        $job->is_hidden_by_admin = false;
        $job->published_at = now();
        $job->save();
        $job->locations()->create([
            'city_id' => $city->id,
            'locality' => null,
            'street_address' => null,
            'postal_code' => '231001',
        ]);
        $job->skills()->sync(Skill::idsFor($skills));
    });
} catch (Throwable $e) {
    fwrite(STDERR, 'STOPPED '.$e->getMessage()."\n");
    exit(1);
}

$job = JobPost::withoutGlobalScopes()->with('locations.city')->find($job->id);
$path = parse_url($job->url(), PHP_URL_PATH);
file_put_contents($urlFile, $HOST.$path);
echo "Created job id {$job->id}: {$job->title}\n";
echo 'Salary: '.$job->salary_min.'-'.$job->salary_max.' '.$job->salary_period.($job->hide_salary ? ' (hidden)' : ' (shown)')."\n";

// Targeted cache refresh (plain arrays only; no objects are cached here).
try {
    \App\Services\JobSearch::flushCaches();
} catch (Throwable $e) {
    echo 'flushCaches skipped: '.$e->getMessage()."\n";
}
Cache::forget('sitemap.xml');

if (class_exists(\App\Support\IndexNow::class)) {
    try {
        $ok = \App\Support\IndexNow::submit([$HOST.$path]);
        echo $ok ? "IndexNow submitted\n" : "IndexNow submit failed (non-fatal)\n";
    } catch (Throwable $e) {
        echo 'IndexNow skipped: '.$e->getMessage()."\n";
    }
}
NH9PHP

if ! NH9_ADD="$TMP/nh9-add.php" NH9_URLFILE="$TMP/url.txt" "$PHP" -r 'require "vendor/autoload.php"; $app=require "bootstrap/app.php"; $app->make(Illuminate\Contracts\Console\Kernel::class)->bootstrap(); $f=getenv("NH9_ADD"); if (!$f || !is_file($f)) { fwrite(STDERR, "STOPPED missing script".PHP_EOL); exit(1);} require $f;'; then
  echo STOPPED
  exit 1
fi

fixperms
URL=$(cat "$TMP/url.txt" 2>/dev/null)
[ -n "$URL" ] || { echo STOPPED no url; exit 1; }

CODE=000
for i in 1 2 3; do
  CODE=$(curl -s -o /dev/null -L -w '%{http_code}' "$URL")
  [ "$CODE" = "200" ] && break
  sleep 3
done
echo "Job URL: $URL"
echo "HTTP check: $CODE"
if [ "$CODE" != "200" ]; then
  echo "WARNING job page did not return 200"
  exit 1
fi
echo ALL_DONE
