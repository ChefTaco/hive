#!/usr/bin/env bash
set -Eeuo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/bin"
cat > "$work/bin/docker" <<'STUB'
#!/usr/bin/env bash
set -eu
printf '%s\n' "$*" >> "$SCAN_CALLS"
if [[ " $* " == *' --download-db-only '* ]]; then
  [[ ${SCAN_DB_FAIL:-false} != true ]] || exit 1
  cache=$(printf '%s\n' "$@" | sed -n 's#^\(.*\):/root/.cache/trivy$#\1#p')
  mkdir -p "$cache/db"; : > "$cache/db/trivy.db"
  printf '{"Version":2,"UpdatedAt":"%s","DownloadedAt":"%s"}' "$(date -u -d "-${SCAN_DB_AGE_HOURS:-2} hours" +%Y-%m-%dT%H:%M:%S.123456789Z)" "$(date -u +%Y-%m-%dT%H:%M:%S.5Z)" > "$cache/db/metadata.json"
  exit 0
fi
[[ " $* " == *' --skip-db-update '* ]] || { echo 'A scan updated the database itself' >&2; exit 24; }
if [[ ${SCAN_MALFORMED:-false} == true ]]; then printf '{}'; exit 0; fi
if [[ ${SCAN_FAIL:-false} == true ]]; then exit 23; fi
if [[ " $* " == *' --ignore-unfixed '* ]]; then
 printf '{"SchemaVersion":2,"Results":[{"Vulnerabilities":[]}]}'
else
 printf '{"SchemaVersion":2,"Results":[{"Vulnerabilities":[{"VulnerabilityID":"CVE-2099-12345","PkgName":"fixture","Severity":"HIGH","FixedVersion":""}]}]}'
fi
STUB
chmod +x "$work/bin/docker"
export PATH="$work/bin:$PATH" SCAN_CALLS="$work/calls" TRIVY_CACHE_DIR="$work/cache"
printf '{"components":{"fixture":{"image":"example.com/fixture@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}}}' > "$work/manifest.json"
HIVE_IMAGE_SECURITY_MODE=fixable bash "$root/scripts/release/scan-suite-images.sh" "$work/manifest.json" "$work/fixable" > "$work/fixable.log"
[[ $(find "$work/fixable/raw" -type f | wc -l) == 2 ]]
for file in "$work/fixable/raw/"*.json; do jq -e '.Results[0].Vulnerabilities[0].VulnerabilityID=="CVE-2099-12345"' "$file" >/dev/null; done
if HIVE_IMAGE_SECURITY_MODE=all bash "$root/scripts/release/scan-suite-images.sh" "$work/manifest.json" "$work/all" > "$work/all.log" 2>&1; then echo 'Unfixed finding was accepted by all policy' >&2; exit 1; fi
[[ $(find "$work/all/raw" -type f | wc -l) == 2 ]]
for file in "$work/all/"*.json; do jq -e '.Results[0].Vulnerabilities|length==1' "$file" >/dev/null; done
before=$(wc -l < "$SCAN_CALLS")
if HIVE_IMAGE_SECURITY_MODE=unknown bash "$root/scripts/release/scan-suite-images.sh" "$work/manifest.json" "$work/invalid" > "$work/invalid.log" 2>&1; then echo 'Unknown policy was accepted' >&2; exit 1; fi
[[ $(wc -l < "$SCAN_CALLS") == "$before" ]]
if SCAN_FAIL=true HIVE_IMAGE_SECURITY_MODE=all bash "$root/scripts/release/scan-suite-images.sh" "$work/manifest.json" "$work/error" > "$work/error.log" 2>&1; then echo 'Scanner failure was accepted' >&2; exit 1; fi
printf '{"components":{}}' > "$work/empty.json"
if bash "$root/scripts/release/scan-suite-images.sh" "$work/empty.json" "$work/empty" > "$work/empty.log" 2>&1; then echo 'Empty manifest was accepted' >&2; exit 1; fi
if SCAN_MALFORMED=true bash "$root/scripts/release/scan-suite-images.sh" "$work/manifest.json" "$work/malformed" > "$work/malformed.log" 2>&1; then echo 'Malformed scanner report was accepted' >&2; exit 1; fi
# The database: downloaded once a day and reused by every scan of both architectures.
db_downloads() { grep -c -- '--download-db-only' "$SCAN_CALLS" || true; }
rm -rf "$work/cache"; : > "$SCAN_CALLS"
bash "$root/scripts/release/scan-suite-images.sh" "$work/manifest.json" "$work/day1" > "$work/day1.log"
[[ $(db_downloads) == 1 && $(grep -c -- '--skip-db-update' "$SCAN_CALLS") == 4 ]] || { cat "$SCAN_CALLS" >&2; echo 'The database was not downloaded once and reused by every scan' >&2; exit 1; }
grep -q 'Trivy vulnerability database built .* reused for every scan' "$work/day1.log" || { echo 'The database age was not reported' >&2; exit 1; }
bash "$root/scripts/release/scan-suite-images.sh" "$work/manifest.json" "$work/again" > /dev/null
[[ $(db_downloads) == 1 ]] || { echo 'A repeated scan the same day downloaded the database again' >&2; exit 1; }
# Downloaded on an earlier day: downloaded again.
jq --arg at "$(date -u -d '-1 day' +%Y-%m-%dT%H:%M:%SZ)" '.DownloadedAt=$at' "$work/cache/db/metadata.json" > "$work/meta" && mv "$work/meta" "$work/cache/db/metadata.json"
bash "$root/scripts/release/scan-suite-images.sh" "$work/manifest.json" "$work/day2" > /dev/null
[[ $(db_downloads) == 2 ]] || { echo 'A database from an earlier day was reused' >&2; exit 1; }
# Built more than 48 hours ago, even after a fresh download: fail closed, scan nothing.
rm -rf "$work/cache"; : > "$SCAN_CALLS"
if SCAN_DB_AGE_HOURS=50 bash "$root/scripts/release/scan-suite-images.sh" "$work/manifest.json" "$work/stale" > "$work/stale.log" 2>&1; then echo 'A stale database was used' >&2; exit 1; fi
grep -q 'built more than 48 hours ago is never used, so no image was scanned' "$work/stale.log" || { cat "$work/stale.log" >&2; echo 'The stale database refusal is unclear' >&2; exit 1; }
! grep -q -- '--skip-db-update' "$SCAN_CALLS" || { echo 'An image was scanned with a stale database' >&2; exit 1; }
# A cached database that went stale today is replaced before any scan.
SCAN_DB_AGE_HOURS=2 bash "$root/scripts/release/scan-suite-images.sh" "$work/manifest.json" "$work/fresh" > /dev/null
jq --arg at "$(date -u -d '-25 hours' +%Y-%m-%dT%H:%M:%SZ)" '.UpdatedAt=$at' "$work/cache/db/metadata.json" > "$work/meta" && mv "$work/meta" "$work/cache/db/metadata.json"
: > "$SCAN_CALLS"
bash "$root/scripts/release/scan-suite-images.sh" "$work/manifest.json" "$work/refreshed" > /dev/null
[[ $(head -n 1 "$SCAN_CALLS") == *--download-db-only* ]] || { echo 'A stale cached database was not replaced first' >&2; exit 1; }
# A day-old build (Trivy publishes daily) downloaded now is used, and downloaded again next run.
rm -rf "$work/cache"; : > "$SCAN_CALLS"
SCAN_DB_AGE_HOURS=30 bash "$root/scripts/release/scan-suite-images.sh" "$work/manifest.json" "$work/late" > /dev/null || { echo 'A day-old upstream build was refused' >&2; exit 1; }
# Downloaded more than 24 hours ago is never scanned with, even when the new download fails.
jq --arg at "$(date -u -d '-25 hours' +%Y-%m-%dT%H:%M:%SZ)" '.DownloadedAt=$at' "$work/cache/db/metadata.json" > "$work/meta" && mv "$work/meta" "$work/cache/db/metadata.json"
if SCAN_DB_FAIL=true bash "$root/scripts/release/scan-suite-images.sh" "$work/manifest.json" "$work/old" > /dev/null 2>&1; then echo 'Scanned with an old download' >&2; exit 1; fi
rm -rf "$work/cache"
if SCAN_DB_FAIL=true bash "$root/scripts/release/scan-suite-images.sh" "$work/manifest.json" "$work/nodb" > "$work/nodb.log" 2>&1; then echo 'Scanned without a database' >&2; exit 1; fi
grep -q 'could not be downloaded' "$work/nodb.log" || { echo 'The download failure is unclear' >&2; exit 1; }
printf 'PASS: database downloaded once a day, reused across architectures and scans, never downloaded over 24 h or built over 48 h ago; retained full reports, unfixed finding refusal, both architectures, invalid policy, empty manifest, malformed report and scanner failure\n'
