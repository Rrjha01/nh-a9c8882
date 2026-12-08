#!/bin/bash
# NaukriHunter nh7: add ONE job (AI Data Annotation Specialist, Lucknow, 200 openings).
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

B=storage/app/backups/dec8-ai-job
mkdir -p "$B" || { echo STOPPED; exit 1; }
STAMP=$(date +%Y%m%d-%H%M%S)
cp -p database/database.sqlite "$B/database.sqlite.$STAMP" || { echo STOPPED backup failed; exit 1; }
echo "Backup $B/database.sqlite.$STAMP"

TMP=$(mktemp -d) || { echo STOPPED; exit 1; }
cat > "$TMP/nh7-add.php" << 'NH7PHP'
<?php
use App\Models\Category;
use App\Models\City;
use App\Models\Company;
use App\Models\JobPost;
use App\Models\Skill;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

$SLUG = 'ai-data-annotation-specialist-speech-text-job';
$TITLE = 'AI Data Annotation Specialist (Speech & Text) – Lucknow';
$HOST = 'https://naukrihunter.com';
$urlFile = getenv('NH7_URLFILE');

$existing = JobPost::withoutGlobalScopes()->where('slug', $SLUG)->first();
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

$city = City::where('slug', 'lucknow')->first();
if (! $city) {
    fwrite(STDERR, "STOPPED Lucknow city missing\n");
    exit(1);
}
$cat = Category::where('slug', 'it-software')->first() ?: Category::where('name', 'like', '%IT%')->first() ?: Category::where('name', 'like', '%BPO%')->first();
if (! $cat) {
    fwrite(STDERR, "STOPPED no category found\n");
    exit(1);
}
echo "Category: {$cat->name}\n";

$description = \App\Support\Html::clean(base64_decode(<<<'B64'
PHA+TmF1a3JpSHVudGVyIGxpc3RzIDIwMCBvcGVuaW5ncyBmb3IgQUkgRGF0YSBBbm5vdGF0aW9u
IFNwZWNpYWxpc3QgKFNwZWVjaCAmIFRleHQpIGluIEx1Y2tub3cuIEZyZXNoZXJzIHdpdGggc3Ry
b25nIGxhbmd1YWdlIHNraWxscyBhcmUgd2VsY29tZS48L3A+CjxwPkhpcmluZyBpcyBoYW5kbGVk
IGJ5IE5hdWtyaUh1bnRlciBvbiBiZWhhbGYgb2YgdGhlIGNsaWVudC48L3A+CjxoMz5BYm91dCB0
aGUgaGlyaW5nIGNvbXBhbnk8L2gzPgo8cD5PdXIgY2xpZW50IGlzIGEgQmVuZ2FsdXJ1LWJhc2Vk
LCBBSS1uYXRpdmUgdm9pY2UgYWdlbnQgcGxhdGZvcm0gZm9yIEluZGlhbiBiYW5rcywgTkJGQ3Mg
YW5kIGluc3VyZXJzLiBJdHMgdm9pY2UgYWdlbnRzIGhhbmRsZSBjb2xsZWN0aW9ucywgaW5zdXJh
bmNlIHNhbGVzLCBsb2FuIGRpc2J1cnNhbCwgS1lDIGFuZCBjdXN0b21lciBzZXJ2aWNlIGluIDEw
KyBJbmRpYW4gbGFuZ3VhZ2VzLCBhY3Jvc3MgbWlsbGlvbnMgb2YgY2FsbHMgYSBtb250aC4gVGhl
IGNvbXBhbnkgYnVpbGRzIGl0cyBvd24gc3BlZWNoLXRvLXRleHQgKFNUVCksIHRleHQtdG8tc3Bl
ZWNoIChUVFMpIGFuZCBmaW5lLXR1bmVkIGxhbmd1YWdlIG1vZGVscywgdHJhaW5lZCBvbiByZWFs
IEJGU0kgY29udmVyc2F0aW9ucy48L3A+CjxoMz5BYm91dCB0aGUgcm9sZTwvaDM+CjxwPkhpZ2gt
cXVhbGl0eSBsYWJlbGVkIGRhdGEgaXMgdGhlIGNvcmUgb2Ygd2hhdCB0aGlzIHRlYW0gYnVpbGRz
LiBXZSBhcmUgbG9va2luZyBmb3Igc2hhcnAsIGRldGFpbC1vcmllbnRlZCBncmFkdWF0ZXMgd2l0
aCBzdHJvbmcgbGFuZ3VhZ2Ugc2tpbGxzIGFuZCBnb29kIHJlYXNvbmluZyBhYmlsaXR5LiBObyBw
cmlvciB0ZWNoIGV4cGVyaWVuY2UgaXMgcmVxdWlyZWQ6IGZ1bGwgdHJhaW5pbmcgb24gdG9vbHMg
YW5kIHByb2Nlc3NlcyBpcyBnaXZlbi48L3A+CjxoMz5Kb2IgZGV0YWlsczwvaDM+Cjx1bD4KPGxp
PjxzdHJvbmc+Sm9iIHRpdGxlOjwvc3Ryb25nPiBBSSBEYXRhIEFubm90YXRpb24gU3BlY2lhbGlz
dCAoU3BlZWNoICZhbXA7IFRleHQpPC9saT4KPGxpPjxzdHJvbmc+TG9jYXRpb246PC9zdHJvbmc+
IEx1Y2tub3csIFV0dGFyIFByYWRlc2ggKG9uLXNpdGUpPC9saT4KPGxpPjxzdHJvbmc+Sm9iIHR5
cGU6PC9zdHJvbmc+IEZ1bGwtdGltZTwvbGk+CjxsaT48c3Ryb25nPkV4cGVyaWVuY2U6PC9zdHJv
bmc+IDAtMiB5ZWFycyAoZnJlc2hlcnMgd2VsY29tZSk8L2xpPgo8bGk+PHN0cm9uZz5PcGVuaW5n
czo8L3N0cm9uZz4gMjAwPC9saT4KPGxpPjxzdHJvbmc+U2FsYXJ5Ojwvc3Ryb25nPiBDb21wZXRp
dGl2ZTwvbGk+CjxsaT48c3Ryb25nPkVkdWNhdGlvbjo8L3N0cm9uZz4gQmFjaGVsb3ImI3gyNztz
IGRlZ3JlZSB3aXRoIGEgc3Ryb25nLCBjb25zaXN0ZW50IGFjYWRlbWljIHJlY29yZDwvbGk+Cjwv
dWw+CjxoMz5XaGF0IHlvdSB3aWxsIGRvPC9oMz4KPGg0PlNwZWVjaCBkYXRhIChTVFQgLyBUVFMp
PC9oND4KPHVsPgo8bGk+TGlzdGVuIHRvIGF1ZGlvIG9mIHJlYWwtd29ybGQgY2FsbHMgYW5kIGNy
ZWF0ZSBhY2N1cmF0ZSB0cmFuc2NyaXB0czwvbGk+CjxsaT5SZXZpZXcgYW5kIGVkaXQgbWFjaGlu
ZS1nZW5lcmF0ZWQgdHJhbnNjcmlwdHMgZm9yIGNvcnJlY3RuZXNzPC9saT4KPGxpPlNjb3JlIGFu
ZCBjb21wYXJlIHRyYW5zY3JpcHRzIGFnYWluc3QgdGhlIGF1ZGlvIChhY2N1cmFjeSBhbmQgcXVh
bGl0eSByYXRpbmdzKTwvbGk+CjxsaT5FdmFsdWF0ZSBUVFMgb3V0cHV0IGZvciBuYXR1cmFsbmVz
cywgcHJvbnVuY2lhdGlvbiBhbmQgY2xhcml0eTwvbGk+CjwvdWw+CjxoND5UZXh0IC8gTExNIGRh
dGE8L2g0Pgo8dWw+CjxsaT5VbmRlcnN0YW5kIGNvbXBsZXggdXNlIGNhc2VzIChmb3IgZXhhbXBs
ZSBkZWJ0IGNvbGxlY3Rpb24gYW5kIHNhbGVzIGNhbGxpbmcpIGFuZCB0aGVpciBidXNpbmVzcyBy
dWxlczwvbGk+CjxsaT5NYW51YWxseSB2ZXJpZnkgY29udmVyc2F0aW9uIHRyYW5zY3JpcHRzIGFu
ZCBtb2RlbCBvdXRwdXRzIGFnYWluc3QgdGhlc2UgcnVsZXM8L2xpPgo8bGk+RmxhZyBlcnJvcnMs
IGVkZ2UgY2FzZXMgYW5kIGluY29uc2lzdGVuY2llcyB3aXRoIGNsZWFyIG5vdGVzPC9saT4KPC91
bD4KPGgzPlJlcXVpcmVtZW50czwvaDM+Cjx1bD4KPGxpPkJhY2hlbG9yJiN4Mjc7cyBkZWdyZWUg
ZnJvbSBhIGdvb2QgY29sbGVnZSB3aXRoIGEgc3Ryb25nLCBjb25zaXN0ZW50IGFjYWRlbWljIHJl
Y29yZCAoQkEgRW5nbGlzaCwgTGluZ3Vpc3RpY3MsIEZvcmVpZ24vSW5kaWFuIExhbmd1YWdlcywg
Sm91cm5hbGlzbSBvciBzaW1pbGFyIHByZWZlcnJlZCk8L2xpPgo8bGk+U3Ryb25nIHByb2JsZW0t
c29sdmluZyBhbmQgbG9naWNhbCByZWFzb25pbmc8L2xpPgo8bGk+UmVhZGluZyBhbmQgd3JpdGlu
ZyBpbiBtdWx0aXBsZSBsYW5ndWFnZXM6IEVuZ2xpc2ggaXMgYSBtdXN0OyBIaW5kaSBhbmQvb3Ig
S2FubmFkYSwgVGFtaWwsIFRlbHVndSwgTWFyYXRoaSwgQmVuZ2FsaSBldGMuIGlzIGEgc3Ryb25n
IHBsdXM8L2xpPgo8bGk+RXhjZWxsZW50IGxpc3RlbmluZyBjb21wcmVoZW5zaW9uLCBpbmNsdWRp
bmcgdmFyaWVkIEluZGlhbiBhY2NlbnRzIGFuZCBjb2RlLW1peGVkIHNwZWVjaCAoSGluZ2xpc2gp
PC9saT4KPGxpPlN0cm9uZyBhdHRlbnRpb24gdG8gZGV0YWlsIGFuZCBwYXRpZW5jZSBmb3IgY2Fy
ZWZ1bCwgcmVwZXRpdGl2ZSB3b3JrPC9saT4KPGxpPkFiaWxpdHkgdG8gcXVpY2tseSB1bmRlcnN0
YW5kIGRldGFpbGVkIGd1aWRlbGluZXMgYW5kIGFwcGx5IHRoZW0gY29uc2lzdGVudGx5PC9saT4K
PGxpPkNvbWZvcnQgd29ya2luZyBpbiBhIGZhc3QtcGFjZWQgc3RhcnR1cCBlbnZpcm9ubWVudDwv
bGk+CjwvdWw+CjxoMz5OaWNlIHRvIGhhdmU8L2gzPgo8dWw+CjxsaT5EZWdyZWVzIG9yIGNvdXJz
ZXdvcmsgaW4gTGluZ3Vpc3RpY3MsIFRyYW5zbGF0aW9uIFN0dWRpZXMgb3IgbXVsdGlwbGUgbGFu
Z3VhZ2VzIChNQSBjYW5kaWRhdGVzIHdlbGNvbWUpPC9saT4KPGxpPlByaW9yIGV4cGVyaWVuY2Ug
aW4gdHJhbnNjcmlwdGlvbiwgdHJhbnNsYXRpb24sIHN1YnRpdGxpbmcsIGVkaXRpbmcsIHByb29m
cmVhZGluZyBvciBRQTwvbGk+CjxsaT5CYXNpYyBjb21mb3J0IHdpdGggc3ByZWFkc2hlZXRzIGFu
ZCB3ZWItYmFzZWQgdG9vbHM8L2xpPgo8L3VsPgo8aDM+V2hhdCB3ZSBvZmZlcjwvaDM+Cjx1bD4K
PGxpPkNvbXBldGl0aXZlIHNhbGFyeTwvbGk+CjxsaT5IYW5kcy1vbiBleHBvc3VyZSB0byBob3cg
QUkgYW5kIHZvaWNlIHByb2R1Y3RzIGFyZSBidWlsdDwvbGk+CjxsaT5Hcm93dGggcGF0aCBpbnRv
IFFBIGxlYWQsIGRhdGEgb3BlcmF0aW9ucyBvciBtb2RlbCBldmFsdWF0aW9uIHJvbGVzPC9saT4K
PGxpPkEgc21hbGwsIGRyaXZlbiB0ZWFtIHdoZXJlIHlvdXIgd29yayBkaXJlY3RseSBpbXBhY3Rz
IHRoZSBwcm9kdWN0PC9saT4KPC91bD4KPGgzPkhvdyB0byBhcHBseTwvaDM+CjxwPjxzdHJvbmc+
QXBwbHkgTm93Ojwvc3Ryb25nPiBjYWxsIG9yIFdoYXRzQXBwIDgxODg5OTg4NjYgfCA4MTg4OTk4
ODk5LCBvciBlbWFpbCBJbmZvQGdhbGF4eXJlc291cmNlLmluIHdpdGggeW91ciByZXN1bWUuPGJy
PldvcmsgbG9jYXRpb24gYW5kIHdhbGstaW4gcmVnaXN0cmF0aW9uOiAyOTMgJmFtcDsgMjk0LCBT
YWhhcmEgU2hvcHBpbmcgQ2VudHJlLCBGaXJzdCBGbG9vciwgbmVhciBMZWtocmFqIE1hcmtldCBN
ZXRybyBTdGF0aW9uIEdhdGUgTm8uIDMsIEx1Y2tub3csIFVQIDIyNjAxNiAoOTowMCBBTSB0byAx
MDowMCBQTSk8L3A+CjxwPjxzdHJvbmc+Tm8gY2hhcmdlcyBmb3IgY2FuZGlkYXRlcy48L3N0cm9u
Zz4gRW1wbG95ZXI6IE5hdWtyaUh1bnRlci48L3A+CjxwPkxhc3QgZGF0ZSB0byBhcHBseTogOCBN
YXJjaCAyMDI3LjwvcD4=
B64));
if (mb_strlen(strip_tags($description)) < 200) {
    fwrite(STDERR, "STOPPED description looks empty\n");
    exit(1);
}

$data = [
    'title' => $TITLE,
    'slug' => $SLUG,
    'description' => $description,
    'category_id' => $cat->id,
    'work_mode' => 'onsite',
    'employment_type' => 'full_time',
    'experience_min' => 0,
    'experience_max' => 2,
    'salary_min' => null,
    'salary_max' => null,
    'salary_period' => 'month',
    'hide_salary' => true,
    'vacancies' => 200,
    'education' => 'graduate',
    'expires_on' => '2027-03-08',
    'seo_title' => 'AI Data Annotation Specialist (Speech & Text) Job in Lucknow 2026 - 200 Openings',
    'meta_description' => 'Apply for 200 AI Data Annotation Specialist (Speech & Text) jobs in Lucknow. Full-time, freshers welcome. Call/WhatsApp 8188998866. Posted by NaukriHunter.',
    'focus_keyword' => 'AI data annotation jobs in Lucknow',
    'og_image_alt' => 'AI Data Annotation Specialist (Speech & Text) jobs in Lucknow - 200 openings, freshers welcome - NaukriHunter',
    'industry' => 'Information Technology',
    'occupational_category' => 'Data Annotation',
];
$table = (new JobPost)->getTable();
foreach (['seo_title', 'meta_description', 'focus_keyword', 'og_image_alt', 'industry', 'occupational_category'] as $col) {
    if (! Schema::hasColumn($table, $col)) {
        unset($data[$col]);
    }
}

$skills = ['AI Data Annotation', 'Speech Transcription', 'Transcript Review', 'Quality Checking', 'English', 'Hindi', 'Linguistics', 'Proofreading', 'Attention to Detail'];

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
            'locality' => 'Lekhraj Market',
            'street_address' => '293 & 294, Sahara Shopping Centre, First Floor, near Lekhraj Market Metro Station Gate No. 3',
            'postal_code' => '226016',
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
NH7PHP

if ! NH7_ADD="$TMP/nh7-add.php" NH7_URLFILE="$TMP/url.txt" "$PHP" -r 'require "vendor/autoload.php"; $app=require "bootstrap/app.php"; $app->make(Illuminate\Contracts\Console\Kernel::class)->bootstrap(); $f=getenv("NH7_ADD"); if (!$f || !is_file($f)) { fwrite(STDERR, "STOPPED missing script".PHP_EOL); exit(1);} require $f;'; then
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
