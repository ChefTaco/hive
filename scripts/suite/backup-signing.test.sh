#!/usr/bin/env bash
# Signed backup exports, beside a release that pins an Oathweave with the key store (2.10.0 or
# later) and beside one that does not. With the key store: the first export creates the installation's signing key in Oathweave's
# key store and records its public key on the controller; an import verifies the signature with
# openssl against that record, with Oathweave down; a changed, re-signed, unsigned or replayed
# export is refused or named; rotation, a lost key file (a restore onto a new host), a lost
# controller record and the overrides behave as documented; and an export of a real backup holds
# Oathweave's sealed key but not the key-encryption key that opens it. Without the key store (an
# earlier Oathweave pinned, or no release read): export, import, rehearse and restore are exactly
# what they were before signing, with no signature written, demanded or read. No container is started:
# docker is a fixture that answers the Oathweave CLI's keys commands with keys made here.
set -Eeuo pipefail
umask 077
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
temporary=$(mktemp -d)
trap 'rm -rf -- "$temporary"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
export XDG_STATE_HOME="$temporary/state"
mkdir -p "$temporary/bin" "$temporary/out"

# The Oathweave CLI in its container: docker compose -f COMPOSE exec -T oathweave node dist/cli.js
# keys ... Keys live beside the installation's Oathweave data, each private key sealed under the
# key-encryption key read from standard input, as in the product. Every call is logged.
cat > "$temporary/bin/docker" <<'DOCKER'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "$HIVE_TEST_DOCKER_LOG"
[[ "$1 $2 $4 $5 $6 $7 $8 $9" == 'compose -f exec -T oathweave node dist/cli.js keys' ]] || exit 99
[[ -z "${FAKE_OATHWEAVE_DOWN:-}" ]] || { printf 'service "oathweave" is not running\n' >&2; exit 1; }
[[ -z "${FAKE_OATHWEAVE_OLD:-}" ]] || { printf 'hive-iam-server: unknown command keys. Run `hive-iam-server --help` for usage.\n' >&2; exit 2; }
base=$(dirname -- "$3")/data/oathweave/iam/key-store
action=${10}; shift 10
name='' context='' digest='' stdin=false create=false rotate=false
while (($#)); do
  case $1 in
    --name) name=$2; shift 2;; --context) context=$2; shift 2;; --digest-sha256) digest=$2; shift 2;; --description) shift 2;;
    --kek-stdin) stdin=true; shift;; --create-if-missing) create=true; shift;; --rotate-if-sealed) rotate=true; shift;;
    *) printf 'unknown option %s\n' "$1" >&2; exit 2;;
  esac
done
refuse() { jq -nc --arg code "$1" --arg message "$2" '{error:{code:$code,message:$message}}'; exit 1; }
work=$(mktemp -d); trap 'rm -rf -- "$work"' EXIT
kek=''
if [[ "$stdin" == true ]]; then kek=$(cat); [[ "$kek" =~ ^[a-f0-9]{64}$ ]] || refuse KEK_INVALID 'The key-encryption key must be exactly 64 hexadecimal characters'; fi
key="$base/$name"
fingerprint() { openssl pkey -pubin -in "$1" -outform DER | sha256sum | cut -d ' ' -f1; }
current() { cat "$key/current"; }
view() {
  local version status; status=$(cat "$key/status")
  for version in $(seq 1 "$(current)"); do
    jq -nc --argjson version "$version" --arg fingerprint "$(fingerprint "$key/$version.pub.pem")" --rawfile pem "$key/$version.pub.pem" \
      --argjson signs "$([[ $status == active && $version == "$(current)" && -f "$key/$version.sealed" ]] && printf true || printf false)" \
      '{version:$version,fingerprint:$fingerprint,publicKeyPem:$pem,signs:$signs}'
  done | jq -sc --arg name "$name" --arg status "$status" --argjson current "$(current)" '{name:$name,algorithm:"Ed25519",status:$status,currentVersion:$current,versions:.}'
}
add_version() { # VERSION
  [[ -n "$kek" ]] || refuse KEK_MISSING 'No key-encryption key is configured'
  openssl genpkey -algorithm ed25519 -out "$work/new.pem" 2>/dev/null
  openssl pkey -in "$work/new.pem" -pubout -out "$key/$1.pub.pem"
  openssl enc -aes-256-cbc -pbkdf2 -pass "pass:$kek" -in "$work/new.pem" -out "$key/$1.sealed"
  rm -f -- "$work/new.pem" "$key"/*.sealed.retired
  local older; for older in $(seq 1 $(($1 - 1))); do rm -f -- "$key/$older.sealed"; done
  printf '%s\n' "$1" > "$key/current"
}
open_current() {
  [[ -n "$kek" ]] || refuse KEK_MISSING 'No key-encryption key is configured'
  [[ -f "$key/$(current).sealed" ]] && openssl enc -d -aes-256-cbc -pbkdf2 -pass "pass:$kek" -in "$key/$(current).sealed" -out "$work/private.pem" 2>/dev/null && openssl pkey -in "$work/private.pem" -noout 2>/dev/null
}
case "$action" in
  list)
    if [[ -d "$key" ]]; then jq -nc --argjson key "$(view)" '{keys:[$key]}'; else printf '{"keys":[]}\n'; fi;;
  create)
    [[ ! -d "$key" ]] || refuse KEY_EXISTS "A key named $name already exists"
    mkdir -p "$key"; printf 'active\n' > "$key/status"; add_version 1
    jq -nc --argjson key "$(view)" '{key:$key}';;
  rotate)
    [[ -d "$key" ]] || refuse KEY_NOT_FOUND "There is no key named $name"
    [[ $(cat "$key/status") == active ]] || refuse KEY_DISABLED "The key $name is disabled"
    add_version $(($(current) + 1)); jq -nc --argjson key "$(view)" '{key:$key}';;
  disable)
    [[ -d "$key" ]] || refuse KEY_NOT_FOUND "There is no key named $name"
    printf 'disabled\n' > "$key/status"; rm -f -- "$key"/*.sealed; jq -nc --argjson key "$(view)" '{key:$key}';;
  sign)
    created=false rotated=false reason=null
    if [[ ! -d "$key" ]]; then
      [[ "$create" == true ]] || refuse KEY_NOT_FOUND "There is no key named $name"
      mkdir -p "$key"; printf 'active\n' > "$key/status"; add_version 1; created=true
    fi
    [[ $(cat "$key/status") == active ]] || refuse KEY_DISABLED "The key $name is disabled and no longer signs"
    if ! open_current; then
      [[ "$rotate" == true ]] || refuse KEY_SEALED "The private key of $name was sealed under another key-encryption key"
      add_version $(($(current) + 1)); rotated=true; reason='"key-encryption-key-changed"'; open_current
    fi
    printf 'oathweave-key-store-signature/v1\nkey:%s\ncontext:%s\nsha256:%s\n' "$name" "$context" "$digest" > "$work/message"
    openssl pkeyutl -sign -inkey "$work/private.pem" -rawin -in "$work/message" -out "$work/signature"
    version=$(current)
    jq -nc --arg name "$name" --argjson version "$version" --arg context "$context" --arg digest "$digest" --arg fingerprint "$(fingerprint "$key/$version.pub.pem")" \
      --rawfile pem "$key/$version.pub.pem" --arg signature "$(base64 -w0 "$work/signature")" --arg at "$(date -u +%FT%TZ)" --argjson created "$created" --argjson rotated "$rotated" --argjson reason "$reason" \
      '{signature:{name:$name,version:$version,algorithm:"Ed25519",format:"oathweave-key-store-signature/v1",context:$context,digestSha256:$digest,fingerprint:$fingerprint,
        publicKeyPem:$pem,signature:$signature,signedAt:$at,created:$created,rotated:$rotated,rotationReason:$reason}}';;
  *) exit 2;;
esac
DOCKER
chmod 700 "$temporary/bin/docker"
export PATH="$temporary/bin:$PATH" HIVE_TEST_DOCKER_LOG="$temporary/docker.log"
: > "$HIVE_TEST_DOCKER_LOG"

compose_fixture='{"name":"example-suite","services":{"oathweave":{"image":"registry.example.com/oathweave@sha256:1111111111111111111111111111111111111111111111111111111111111111"}}}'
backup() { # HOST NAME
  local base="$temporary/$1"
  mkdir -p "$base/backups/$2" "$temporary/members"
  printf '%s\n' "$compose_fixture" > "$temporary/members/compose.json"
  printf 'synthetic archive %s %s\n' "$1" "$2" > "$temporary/members/receipt.json"
  tar -C "$temporary/members" --mtime=@0 --owner=0 --group=0 --numeric-owner -cf - compose.json receipt.json | gzip -n > "$base/backups/$2/state.tar.gz"
  jq -n --arg host "$1" --arg sha "$(sha256sum "$base/backups/$2/state.tar.gz" | cut -d ' ' -f1)" '{schema:1,uuid:"fixture-uuid",installation:"example-suite",host:$host,sha256:$sha,verified:true,release:{version:"0.1.0"}}' > "$base/backups/$2/receipt.json"
}
setup() { # keeps each host's key store and keystore/ unless asked to forget them
  local host
  for host in a b; do
    rm -rf -- "$temporary/$host/backups" "$temporary/$host/retention"
    mkdir -p "$temporary/$host"
    jq -nc --arg host "$host" '{installation:"example-suite",host:$host,uuid:"fixture-uuid"}' > "$temporary/$host/installation.json"
    printf '{"version":"0.1.0"}\n' > "$temporary/$host/receipt.json"
    printf '%s\n' "$compose_fixture" > "$temporary/$host/compose.json"
    backup "$host" manual-one
  done
}
lose_backups() { rm -rf -- "$temporary/a/backups/$1" "$temporary/b/backups/$1" "$temporary/a/retention" "$temporary/b/retention"; }
jq -nc --arg base "$temporary" '{installation:"example-suite",release:"0.1.0",origin:"https://hive.example.com",hosts:{a:{target:"local",directory:($base+"/a")},b:{target:"local",directory:($base+"/b")}},components:{oathweave:{host:"a"}},agents:[],inference:[]}' > "$temporary/config.json"
state_file=$XDG_STATE_HOME/hive/example-suite/backup-signing-keys.json
kek_file=$temporary/a/keystore/oathweave.kek
# A release manifest as far as the controller reads it for signing: the Oathweave it pins.
release() { # OATHWEAVE_VERSION|none
  local file="$temporary/release-$1.json"
  if [[ "$1" == none ]]; then jq -nc '{schema:1,version:"0.1.0",components:{magnus:{version:"4.5.0"}}}' > "$file"
  else jq -nc --arg version "$1" '{schema:1,version:"0.1.0",components:{oathweave:{version:$version}}}' > "$file"; fi
  printf '%s\n' "$file"
}
# Every block below runs beside a release whose Oathweave has the key store, unless it says otherwise.
load() { source "$ROOT/scripts/suite/controller.sh"; source "$ROOT/scripts/suite/retention.sh"; source "$ROOT/scripts/suite/retention-schedule.sh"; source "$ROOT/scripts/suite/backup-transfer.sh"; HIVE_CONFIG=$temporary/config.json HIVE_ROOT=$ROOT HIVE_VERSION=0.1.0 HIVE_ID=example-suite HIVE_MANIFEST=$(release 2.10.0); }
# The signature of an export, checked here with openssl alone against a PEM file.
openssl_verifies() { # EXPORT_DIRECTORY PEM_FILE
  jq -r .signature "$1/signature.json" | base64 -d > "$temporary/check.sig"
  printf 'oathweave-key-store-signature/v1\nkey:%s\ncontext:hive-backup-export-manifest/v1\nsha256:%s\n' "$(jq -r .key "$1/signature.json")" "$(sha256sum "$1/manifest.json" | cut -d ' ' -f1)" > "$temporary/check.message"
  openssl pkeyutl -verify -pubin -inkey "$2" -rawin -in "$temporary/check.message" -sigfile "$temporary/check.sig" >/dev/null 2>&1
}

# The first export creates the key and its key-encryption key, signs, and records the public key.
(
  load; setup
  [[ ! -e "$state_file" && ! -e "$kek_file" ]] || exit 1
  hive_backup_signing_command status > "$temporary/status0" 2>&1 || { cat "$temporary/status0" >&2; exit 2; }
  grep -q 'none yet' "$temporary/status0" && grep -q 'Oathweave holds no key hive-backup-example-suite yet' "$temporary/status0" || { cat "$temporary/status0" >&2; exit 2; }
  HIVE_BACKUP_TO=$temporary/out hive_backups_export manual-one > "$temporary/export" 2> "$temporary/export.err" || { cat "$temporary/export.err" >&2; exit 3; }
  export_dir=$temporary/out/hive-backup-example-suite-manual-one
  [[ $(stat -c %a "$export_dir/signature.json") == 600 && $(stat -c %a "$export_dir/manifest.json") == 600 ]] || exit 4
  [[ $(ls -A "$export_dir" | LC_ALL=C sort | tr '\n' ' ') == 'a.tar b.tar manifest.json signature.json ' ]] || exit 4
  # The key-encryption key: created on the Oathweave host, owner-only, outside data/ and config/.
  [[ -f "$kek_file" && $(stat -c %a "$kek_file") == 600 && $(stat -c %a "$temporary/a/keystore") == 700 && ! -e "$temporary/b/keystore" ]] || exit 5
  grep -Eqx '[a-f0-9]{64}' "$kek_file" || exit 5
  grep -q "created the key-encryption key of the backup signing key on host a: $kek_file" "$temporary/export.err" || { cat "$temporary/export.err" >&2; exit 6; }
  fingerprint=$(jq -r .fingerprint "$export_dir/signature.json")
  grep -q "now trusting backup signing key hive-backup-example-suite version 1, fingerprint $fingerprint (created)" "$temporary/export.err" || { cat "$temporary/export.err" >&2; exit 7; }
  grep -q "Signed by backup signing key hive-backup-example-suite version 1, fingerprint $fingerprint" "$temporary/export" || exit 8
  grep -q 'The signature shows who made it and that it is unchanged; it hides nothing' "$temporary/export.err" || exit 8
  # The controller's own record: the public key, its fingerprint and when it was first seen.
  [[ $(stat -c %a "$state_file") == 600 ]] || exit 9
  jq -e --arg fingerprint "$fingerprint" '.schema==1 and .installation=="example-suite" and (.keys|length==1) and
    (.keys[0]|.fingerprint==$fingerprint and .name=="hive-backup-example-suite" and .version==1 and .status=="trusted" and .source=="created" and (.firstSeen|test("^[0-9-]+T[0-9:]+Z$")) and (.publicKeyPem|startswith("-----BEGIN PUBLIC KEY-----")))' "$state_file" >/dev/null || { cat "$state_file" >&2; exit 9; }
  jq -r '.keys[0].publicKeyPem' "$state_file" > "$temporary/v1.pem"
  [[ $(openssl pkey -pubin -in "$temporary/v1.pem" -outform DER | sha256sum | cut -d ' ' -f1) == "$fingerprint" ]] || exit 10
  # The signature covers the manifest, which names the installation, the archive, the time, the
  # release and each host's file and backup by SHA-256. openssl verifies it with the recorded key.
  jq -e --arg sha "$(sha256sum "$export_dir/manifest.json" | cut -d ' ' -f1)" '.schema==1 and .kind=="hive-backup-export-signature" and .algorithm=="Ed25519" and .key=="hive-backup-example-suite" and .keyVersion==1 and .manifestSHA256==$sha and .context=="hive-backup-export-manifest/v1"' "$export_dir/signature.json" >/dev/null || exit 11
  jq -e --arg file "$(sha256sum "$export_dir/a.tar" | cut -d ' ' -f1)" --arg state "$(sha256sum "$temporary/a/backups/manual-one/state.tar.gz" | cut -d ' ' -f1)" \
    '.installation=="example-suite" and .archive=="manual-one" and (.exportedAt|test("^[0-9-]+T")) and .installationRelease=="0.1.0" and .hosts.a.sha256==$file and .hosts.a.backupSHA256==$state and .hosts.a.release=="0.1.0" and (.hosts.b.backupSHA256|test("^[a-f0-9]{64}$"))' "$export_dir/manifest.json" >/dev/null || { cat "$export_dir/manifest.json" >&2; exit 12; }
  openssl_verifies "$export_dir" "$temporary/v1.pem" || exit 13
  tail -1 "$XDG_STATE_HOME/hive/example-suite/exports.jsonl" | jq -e --arg fingerprint "$fingerprint" '.signed==true and .verified==true and .signingKey=={key:"hive-backup-example-suite",keyVersion:1,fingerprint:$fingerprint}' >/dev/null || exit 14
  hive_backup_exports_print | grep -q 'manual-one .*(not encrypted, signed by key version 1)' || exit 14
  # The key-encryption key reached the CLI on standard input only: never an argument or the controller's output or record.
  secret=$(cat "$kek_file")
  ! grep -q "$secret" "$HIVE_TEST_DOCKER_LOG" "$temporary/export" "$temporary/export.err" "$state_file" "$XDG_STATE_HOME/hive/example-suite/exports.jsonl" || exit 15
  grep -q 'keys sign --name hive-backup-example-suite --context hive-backup-export-manifest/v1 --digest-sha256 [a-f0-9]\{64\} --create-if-missing --rotate-if-sealed --kek-stdin' "$HIVE_TEST_DOCKER_LOG" || { cat "$HIVE_TEST_DOCKER_LOG" >&2; exit 15; }
  # A second export signs with the same key and records nothing new.
  mkdir -p "$temporary/out-again"
  HIVE_BACKUP_TO=$temporary/out-again hive_backups_export manual-one > /dev/null 2> "$temporary/again.err" || exit 16
  ! grep -q 'now trusting\|created the key-encryption key' "$temporary/again.err" && [[ $(jq '.keys|length' "$state_file") == 1 && $(cat "$kek_file") == "$secret" ]] || exit 16
  hive_backups_command signing status > "$temporary/status1" 2>&1 || exit 17
  grep -q "hive-backup-example-suite version 1  $fingerprint  trusted" "$temporary/status1" && grep -q "signs with $fingerprint, which this controller trusts" "$temporary/status1" || { cat "$temporary/status1" >&2; exit 17; }
  # Over SSH the signature travels and is read back with the other files.
  cat > "$temporary/bin/ssh" <<SSH
#!/usr/bin/env bash
set -euo pipefail
command=\${!#}
printf '%s\n' "\$command" >> '$temporary/ssh.log'
eval "\$command"
SSH
  chmod 700 "$temporary/bin/ssh"; mkdir -p "$temporary/remote"
  HIVE_BACKUP_TO="deploy@backup.example.com:$temporary/remote" hive_backups_export manual-one > /dev/null 2>&1 || exit 18
  cmp -s "$export_dir/a.tar" "$temporary/remote/hive-backup-example-suite-manual-one/a.tar" && openssl_verifies "$temporary/remote/hive-backup-example-suite-manual-one" "$temporary/v1.pem" || exit 18
  grep -q "sha256sum -- 'a.tar' 'b.tar' 'manifest.json' 'signature.json'" "$temporary/ssh.log" || exit 18
) || fail "The first export did not create, use and record the signing key (status $?)"
export_dir=$temporary/out/hive-backup-example-suite-manual-one
fingerprint=$(jq -r .fingerprint "$export_dir/signature.json")

# Import verifies with the controller's record and openssl: Oathweave is down throughout.
(
  load; lose_backups manual-one
  export FAKE_OATHWEAVE_DOWN=1
  calls=$(wc -l < "$HIVE_TEST_DOCKER_LOG")
  HIVE_BACKUP_FROM=$export_dir hive_backups_import > "$temporary/import" 2> "$temporary/import.err" || { cat "$temporary/import.err" >&2; exit 1; }
  [[ $(wc -l < "$HIVE_TEST_DOCKER_LOG") == "$calls" ]] || exit 2
  grep -q "signature verified. Backup manual-one of installation example-suite, exported [0-9TZ:-]* from release 0.1.0, signed by key hive-backup-example-suite version 1 (fingerprint $fingerprint, trusted by this controller since " "$temporary/import.err" || { cat "$temporary/import.err" >&2; exit 3; }
  [[ -f "$temporary/a/backups/manual-one/state.tar.gz" && -f "$temporary/b/backups/manual-one/state.tar.gz" ]] || exit 4
  # Each host keeps what was verified with the backup: the signed manifest and its signature.
  for host in a b; do
    jq -e --arg fingerprint "$fingerprint" '.imported=="manual-one" and .export.status=="verified" and .export.signature.fingerprint==$fingerprint and (.export.manifest|@base64d|fromjson|.archive=="manual-one")' "$temporary/$host"/retention/import-*.json >/dev/null || exit 5
  done
  # A rehearsal or restore checks the imported backup against its signed export again, still without Oathweave.
  hive_backup_signing_restore_check manual-one 2> "$temporary/restore.err" || { cat "$temporary/restore.err" >&2; exit 6; }
  [[ $(grep -c "matches its signed export of .* (key hive-backup-example-suite, fingerprint $fingerprint)" "$temporary/restore.err") == 2 && $(wc -l < "$HIVE_TEST_DOCKER_LOG") == "$calls" ]] || { cat "$temporary/restore.err" >&2; exit 6; }
  # A backup made on its host has no export to check.
  backup a local-only; backup b local-only
  hive_backup_signing_restore_check local-only 2> "$temporary/local.err" && [[ ! -s "$temporary/local.err" ]] || { cat "$temporary/local.err" >&2; exit 7; }
  # The imported backup replaced on the host afterwards, receipt recomputed: not what was imported.
  printf 'changed after import\n' >> "$temporary/b/backups/manual-one/state.tar.gz"
  jq --arg sha "$(sha256sum "$temporary/b/backups/manual-one/state.tar.gz" | cut -d ' ' -f1)" '.sha256=$sha' "$temporary/b/backups/manual-one/receipt.json" > "$temporary/receipt.next" && mv "$temporary/receipt.next" "$temporary/b/backups/manual-one/receipt.json"
  if (hive_backup_signing_restore_check manual-one) 2> "$temporary/replaced.err"; then exit 8; fi
  grep -q 'Backup manual-one on host b is not the one that was imported there under that name' "$temporary/replaced.err" || { cat "$temporary/replaced.err" >&2; exit 8; }
  # ... and with the import record edited to match the replacement: the signed manifest still names the original.
  record=$(ls "$temporary/b"/retention/import-*.json)
  jq --arg sha "$(sha256sum "$temporary/b/backups/manual-one/state.tar.gz" | cut -d ' ' -f1)" '.sha256=$sha' "$record" > "$temporary/record.next" && mv "$temporary/record.next" "$record"
  if (hive_backup_signing_restore_check manual-one) 2> "$temporary/rebound.err"; then exit 8; fi
  grep -q 'Backup manual-one on host b is not the one its signed export names' "$temporary/rebound.err" || { cat "$temporary/rebound.err" >&2; exit 8; }
  # Repeating a verified import is harmless.
  lose_backups manual-one
  HIVE_BACKUP_FROM=$export_dir hive_backups_import > /dev/null 2>&1 && HIVE_BACKUP_FROM=$export_dir hive_backups_import > /dev/null 2>&1 || exit 9
  [[ $(ls "$temporary/a"/retention/import-*.json | wc -l) == 2 ]] && jq -e -s 'any(.[]; .alreadyPresent==true and .export.status=="verified")' "$temporary/a"/retention/import-*.json >/dev/null || exit 9
  # A host takes a backup under a verified export only when it is the one the signed manifest names for it.
  lose_backups manual-one; setup
  tar -C "$temporary/a/backups" -cf "$temporary/a.tar" manual-one; rm -rf -- "$temporary/a/backups/manual-one"
  wrong=$(jq -c '.hosts.a.backupSHA256=("0"*64)' "$export_dir/manifest.json" | base64 -w0)
  if (HIVE_BACKUP_EXPORT_EVIDENCE=$(jq -nc --arg manifest "$wrong" '{status:"verified",manifest:$manifest,signature:{}}') hive_backup_transfer_action a backup-import manual-one "$temporary/a.tar") > /dev/null 2> "$temporary/unbound.err"; then exit 10; fi
  grep -q 'is not the one its signed export names for host a; nothing was imported' "$temporary/unbound.err" && [[ ! -e "$temporary/a/backups/manual-one" ]] || { cat "$temporary/unbound.err" >&2; exit 10; }
) || fail "A signed export was not verified without Oathweave (status $?)"

# A changed export is refused before any file reaches a host, whatever was recomputed around the change.
(
  load
  refused() { # LABEL EXPORT_DIRECTORY PATTERN [VARIABLE=VALUE]
    lose_backups manual-one
    if (if [[ -n "${4:-}" ]]; then export "$4"; fi; HIVE_BACKUP_FROM=$2 hive_backups_import) > /dev/null 2> "$temporary/refused.err"; then printf 'Imported: %s\n' "$1" >&2; return 1; fi
    grep -q "$3" "$temporary/refused.err" || { printf '%s: ' "$1" >&2; cat "$temporary/refused.err" >&2; return 1; }
    [[ ! -e "$temporary/a/backups/manual-one" && ! -e "$temporary/b/backups/manual-one" ]] && ! compgen -G "$temporary/a/retention/import-*" >/dev/null || { printf 'Reached a host: %s\n' "$1" >&2; return 1; }
  }
  copy() { rm -rf -- "$temporary/case"; cp -a "$export_dir" "$temporary/case"; }
  # A host's file changed, with the manifest's SHA-256 for it recomputed, as someone who can write the destination would.
  copy; printf 'x' >> "$temporary/case/b.tar"
  jq --arg sha "$(sha256sum "$temporary/case/b.tar" | cut -d ' ' -f1)" '.hosts.b.sha256=$sha' "$export_dir/manifest.json" > "$temporary/case/manifest.json"
  refused 'recomputed manifest' "$temporary/case" 'was changed after it was signed' || exit 1
  # ... and with the signature's own record of the manifest recomputed too: the signature does not verify.
  jq --arg sha "$(sha256sum "$temporary/case/manifest.json" | cut -d ' ' -f1)" '.manifestSHA256=$sha' "$export_dir/signature.json" > "$temporary/case/signature.json"
  refused 'recomputed signature record' "$temporary/case" 'does not verify with key hive-backup-example-suite' || exit 2
  # A file changed and nothing recomputed.
  copy; printf 'x' >> "$temporary/case/a.tar"
  refused 'changed file' "$temporary/case" 'does not match the export manifest' || exit 3
  # The time or the release changed: an old export presented as a new one.
  copy; jq '.exportedAt="2030-01-01T00:00:00Z"' "$export_dir/manifest.json" > "$temporary/case/manifest.json"
  refused 'changed time' "$temporary/case" 'was changed after it was signed' || exit 4
  # Signed again by someone else: their key comes with the export and proves nothing.
  copy; printf 'x' >> "$temporary/case/b.tar"
  jq --arg sha "$(sha256sum "$temporary/case/b.tar" | cut -d ' ' -f1)" '.hosts.b.sha256=$sha' "$export_dir/manifest.json" > "$temporary/case/manifest.json"
  openssl genpkey -algorithm ed25519 -out "$temporary/other.pem" 2>/dev/null; openssl pkey -in "$temporary/other.pem" -pubout -out "$temporary/other.pub.pem"
  other=$(openssl pkey -pubin -in "$temporary/other.pub.pem" -outform DER | sha256sum | cut -d ' ' -f1)
  resign() { # EXPORT_DIRECTORY FINGERPRINT_TO_CLAIM
    local sha; sha=$(sha256sum "$1/manifest.json" | cut -d ' ' -f1)
    printf 'oathweave-key-store-signature/v1\nkey:hive-backup-example-suite\ncontext:hive-backup-export-manifest/v1\nsha256:%s\n' "$sha" > "$temporary/forge.message"
    openssl pkeyutl -sign -inkey "$temporary/other.pem" -rawin -in "$temporary/forge.message" -out "$temporary/forge.sig"
    jq --arg sha "$sha" --arg fingerprint "$2" --rawfile pem "$temporary/other.pub.pem" --arg signature "$(base64 -w0 "$temporary/forge.sig")" \
      '.manifestSHA256=$sha | .fingerprint=$fingerprint | .publicKeyPem=$pem | .signature=$signature' "$export_dir/signature.json" > "$1/signature.json"
  }
  resign "$temporary/case" "$other"
  refused 'signed by another key' "$temporary/case" "this controller has no record of that key" || exit 5
  grep -q "A key that comes with an export proves nothing" "$temporary/refused.err" && grep -q "run: HIVE_BACKUP_TRUST_SIGNER=$other ./hive.sh backups import --from $temporary/case --config $temporary/config.json" "$temporary/refused.err" || exit 5
  # Naming this installation's real fingerprint does not make the other key trusted, and the
  # other key under the real key's fingerprint is checked against the recorded key, not its own.
  refused 'another key, real fingerprint named' "$temporary/case" 'no record of that key' "HIVE_BACKUP_TRUST_SIGNER=$fingerprint" || exit 6
  resign "$temporary/case" "$fingerprint"
  refused 'another key claiming the recorded fingerprint' "$temporary/case" 'does not verify with key hive-backup-example-suite' || exit 7
  refused 'malformed trust value' "$export_dir" 'HIVE_BACKUP_TRUST_SIGNER takes the 64-character fingerprint' 'HIVE_BACKUP_TRUST_SIGNER=yes' || exit 7
  # The signature removed: an unsigned export is refused, and the override names exactly one archive.
  copy; rm -f -- "$temporary/case/signature.json"
  refused 'signature removed' "$temporary/case" 'is not signed (it has no signature.json); nothing was imported' || exit 8
  grep -q 'has recorded 1 signing key(s) of this installation' "$temporary/refused.err" && grep -q "run: HIVE_BACKUP_ACCEPT_UNSIGNED=manual-one ./hive.sh backups import --from $temporary/case --config $temporary/config.json" "$temporary/refused.err" || exit 8
  refused 'override for another archive' "$temporary/case" 'is not signed' 'HIVE_BACKUP_ACCEPT_UNSIGNED=another-archive' || exit 9
  # A signature that is present and wrong is never waved through as "unsigned".
  copy; jq '.signature=("A"*86)+"=="' "$export_dir/signature.json" > "$temporary/case/signature.json"
  refused 'invalid signature with the unsigned override' "$temporary/case" 'does not verify' 'HIVE_BACKUP_ACCEPT_UNSIGNED=manual-one' || exit 10
  copy; printf 'not json\n' > "$temporary/case/signature.json"
  refused 'unreadable signature' "$temporary/case" 'is not a signature file' 'HIVE_BACKUP_ACCEPT_UNSIGNED=manual-one' || exit 10
  copy; rm -f -- "$temporary/case/signature.json"; ln -s "$export_dir/signature.json" "$temporary/case/signature.json"
  refused 'linked signature' "$temporary/case" 'is not a signature file' || exit 10
  # The whole export rebuilt around another Compose definition, receipts and manifest recomputed
  # (what the Compose check alone used to catch): now refused at the signature.
  copy
  for host in a b; do
    work=$(mktemp -d "$temporary/forge.XXXXXX"); tar -C "$work" -xf "$temporary/case/$host.tar"; mkdir "$work/members"; tar -C "$work/members" -xzf "$work/manual-one/state.tar.gz"
    printf 'forged\n' >> "$work/members/receipt.json"; tar -C "$work/members" -czf "$work/manual-one/state.tar.gz" compose.json receipt.json
    jq --arg sha "$(sha256sum "$work/manual-one/state.tar.gz" | cut -d ' ' -f1)" '.sha256=$sha' "$work/manual-one/receipt.json" > "$work/receipt.json" && mv "$work/receipt.json" "$work/manual-one/receipt.json"
    tar -C "$work" -cf "$temporary/case/$host.tar" manual-one
    jq --arg host "$host" --arg sha "$(sha256sum "$temporary/case/$host.tar" | cut -d ' ' -f1)" --arg state "$(sha256sum "$work/manual-one/state.tar.gz" | cut -d ' ' -f1)" '.hosts[$host].sha256=$sha | .hosts[$host].backupSHA256=$state' "$temporary/case/manifest.json" > "$work/manifest.json" && mv "$work/manifest.json" "$temporary/case/manifest.json"
  done
  refused 'rebuilt export' "$temporary/case" 'was changed after it was signed' || exit 11
  # With the signature removed and the override given, it is imported, and says what it trusts.
  rm -f -- "$temporary/case/signature.json"; lose_backups manual-one
  HIVE_BACKUP_ACCEPT_UNSIGNED=manual-one HIVE_BACKUP_FROM=$temporary/case hive_backups_import > /dev/null 2> "$temporary/unsigned.err" || { cat "$temporary/unsigned.err" >&2; exit 12; }
  grep -q "importing backup manual-one WITHOUT a signature, because HIVE_BACKUP_ACCEPT_UNSIGNED names it" "$temporary/unsigned.err" || exit 12
  grep -q "manifest.json SHA-256 $(sha256sum "$temporary/case/manifest.json" | cut -d ' ' -f1); host a a.tar SHA-256 $(sha256sum "$temporary/case/a.tar" | cut -d ' ' -f1); host b b.tar SHA-256" "$temporary/unsigned.err" || { cat "$temporary/unsigned.err" >&2; exit 12; }
  jq -e '.export.status=="unsigned" and .export.acceptedWith=="HIVE_BACKUP_ACCEPT_UNSIGNED"' "$temporary/a"/retention/import-*.json >/dev/null || exit 13
  hive_backup_signing_restore_check manual-one 2> "$temporary/unsigned-restore.err" || exit 14
  [[ $(grep -c 'was imported without a signature on .* (HIVE_BACKUP_ACCEPT_UNSIGNED). Nothing shows that it is unchanged' "$temporary/unsigned-restore.err") == 2 ]] || { cat "$temporary/unsigned-restore.err" >&2; exit 14; }
  # A backup imported by a controller from before signing has a record without that finding.
  lose_backups manual-one; setup; mkdir -p "$temporary/a/retention"
  jq -n --arg sha "$(sha256sum "$temporary/a/backups/manual-one/state.tar.gz" | cut -d ' ' -f1)" '{schema:1,at:"2026-11-01T00:00:00Z",host:"a",imported:"manual-one",sha256:$sha}' > "$temporary/a/retention/import-20261101T000000Z-00000000.json"
  hive_backup_signing_restore_check manual-one 2> "$temporary/earlier.err" || exit 15
  grep -q 'on host a was imported on 2026-11-01T00:00:00Z without a signature check, by a release from before exports were signed' "$temporary/earlier.err" || { cat "$temporary/earlier.err" >&2; exit 15; }
  # An export of another installation, validly shaped, is still refused by name.
  copy; jq '.installation="other-suite"' "$export_dir/manifest.json" > "$temporary/case/manifest.json"
  refused 'another installation' "$temporary/case" 'belongs to installation other-suite' || exit 16
) || fail "A changed, re-signed or unsigned export was not handled as documented (status $?)"

# Rotation keeps earlier public keys for verification; a distrusted key verifies nothing any more.
(
  load; setup
  cp -a "$temporary/a/data/oathweave/iam/key-store" "$temporary/key-store.before-rotation"
  hive_backups_command signing rotate > "$temporary/rotate" 2> "$temporary/rotate.err" || { cat "$temporary/rotate.err" >&2; exit 1; }
  second=$(jq -r '.keys[1].fingerprint' "$state_file")
  [[ "$second" != "$fingerprint" && $(jq '.keys|length' "$state_file") == 2 ]] && jq -e '.keys[1]|.version==2 and .source=="rotated" and .status=="trusted"' "$state_file" >/dev/null || exit 2
  grep -q "Rotated backup signing key hive-backup-example-suite to version 2, fingerprint $second" "$temporary/rotate" && grep -q "now trusting backup signing key hive-backup-example-suite version 2, fingerprint $second (rotated)" "$temporary/rotate.err" || exit 3
  # An export from before the rotation still imports; a new one is signed by version 2.
  lose_backups manual-one
  HIVE_BACKUP_FROM=$export_dir hive_backups_import > /dev/null 2> "$temporary/old.err" || { cat "$temporary/old.err" >&2; exit 4; }
  grep -q "signed by key hive-backup-example-suite version 1 (fingerprint $fingerprint" "$temporary/old.err" || exit 4
  mkdir -p "$temporary/out2"; HIVE_BACKUP_TO=$temporary/out2 hive_backups_export manual-one > "$temporary/export2" 2>&1 || { cat "$temporary/export2" >&2; exit 5; }
  jq -e --arg fingerprint "$second" '.keyVersion==2 and .fingerprint==$fingerprint' "$temporary/out2/hive-backup-example-suite-manual-one/signature.json" >/dev/null || exit 5
  jq -r '.keys[1].publicKeyPem' "$state_file" > "$temporary/v2.pem"
  openssl_verifies "$temporary/out2/hive-backup-example-suite-manual-one" "$temporary/v2.pem" && ! openssl_verifies "$temporary/out2/hive-backup-example-suite-manual-one" "$temporary/v1.pem" || exit 6
  # init on an installation that has its key creates nothing.
  hive_backup_signing_command init > "$temporary/init" 2>&1 && grep -q "Backup signing key hive-backup-example-suite is version 2, fingerprint $second" "$temporary/init" && [[ $(jq '.keys|length' "$state_file") == 2 ]] || { cat "$temporary/init" >&2; exit 7; }
  # Distrusting version 1: its exports are no longer imported, and a backup imported under it is not restored.
  if hive_backup_signing_command distrust "$(printf '%064d' 7)" > /dev/null 2>&1; then exit 8; fi
  if hive_backup_signing_command distrust not-a-fingerprint > /dev/null 2>&1; then exit 8; fi
  hive_backup_signing_command distrust "$fingerprint" > "$temporary/distrust" 2>&1 || exit 9
  jq -e --arg fingerprint "$fingerprint" '.keys[0]|.fingerprint==$fingerprint and .status=="distrusted" and (.distrustedAt|test("^[0-9-]+T"))' "$state_file" >/dev/null && jq -e '.keys[1].status=="trusted"' "$state_file" >/dev/null || exit 9
  if (hive_backup_signing_restore_check manual-one) 2> "$temporary/distrusted-restore.err"; then exit 10; fi
  grep -q "which this installation distrusted on .*; nothing was rehearsed or restored" "$temporary/distrusted-restore.err" || { cat "$temporary/distrusted-restore.err" >&2; exit 10; }
  lose_backups manual-one
  if (HIVE_BACKUP_FROM=$export_dir hive_backups_import) > /dev/null 2> "$temporary/distrusted.err"; then exit 11; fi
  grep -q "which this installation distrusted on .*; nothing was imported" "$temporary/distrusted.err" && [[ ! -e "$temporary/a/backups/manual-one" ]] || exit 11
  # Naming the distrusted fingerprint by hand does not bring it back.
  if (HIVE_BACKUP_TRUST_SIGNER=$fingerprint HIVE_BACKUP_FROM=$export_dir hive_backups_import) > /dev/null 2>&1; then exit 12; fi
  HIVE_BACKUP_FROM=$temporary/out2/hive-backup-example-suite-manual-one hive_backups_import > /dev/null 2>&1 || exit 13
  hive_backup_signing_command status > "$temporary/status2" 2>&1; grep -q "version 1  $fingerprint  distrusted since " "$temporary/status2" || { cat "$temporary/status2" >&2; exit 14; }
  # A restore on the same host brings back the database from before the rotation: Oathweave signs
  # with version 1 again, which was distrusted since. The export stops; a rotation makes a new
  # version, told apart from the earlier version 2 by its fingerprint.
  cp -a "$temporary/a/data/oathweave/iam/key-store" "$temporary/key-store.current"; cp "$state_file" "$temporary/state.current"
  rm -rf -- "$temporary/a/data/oathweave/iam/key-store"; cp -a "$temporary/key-store.before-rotation" "$temporary/a/data/oathweave/iam/key-store"
  mkdir -p "$temporary/restored"
  if (HIVE_BACKUP_TO=$temporary/restored hive_backups_export manual-one) > /dev/null 2> "$temporary/restored.err"; then exit 17; fi
  grep -q "Oathweave signs with a key this installation distrusted ($fingerprint). Rotate it: ./hive.sh backups signing rotate" "$temporary/restored.err" && [[ -z $(ls -A "$temporary/restored") ]] || { cat "$temporary/restored.err" >&2; exit 17; }
  hive_backup_signing_command rotate > /dev/null 2>&1 || exit 18
  HIVE_BACKUP_TO=$temporary/restored hive_backups_export manual-one > /dev/null 2>&1 || exit 18
  jq -e --arg second "$second" '.keyVersion==2 and .fingerprint!=$second' "$temporary/restored/hive-backup-example-suite-manual-one/signature.json" >/dev/null && [[ $(jq '[.keys[]|select(.version==2)]|length' "$state_file") == 2 ]] || exit 18
  rm -rf -- "$temporary/a/data/oathweave/iam/key-store"; cp -a "$temporary/key-store.current" "$temporary/a/data/oathweave/iam/key-store"; cp "$temporary/state.current" "$state_file"
  # Scheduled copies: an older signed copy goes whole, its signature included.
  mkdir -p "$temporary/copies"
  for name in scheduled-20260101000000-0000000a scheduled-20260102000000-0000000b; do
    for host in a b; do backup "$host" "$name"; done
    HIVE_BACKUP_TO=$temporary/copies hive_backups_export "$name" > /dev/null 2>&1 || exit 15
  done
  [[ -f "$temporary/copies/hive-backup-example-suite-scheduled-20260101000000-0000000a/signature.json" ]] || exit 15
  hive_backup_exports_prune "$temporary/copies" 1 > "$temporary/prune.out" 2> "$temporary/prune.err" || { cat "$temporary/prune.err" >&2; exit 16; }
  [[ ! -e "$temporary/copies/hive-backup-example-suite-scheduled-20260101000000-0000000a" && -f "$temporary/copies/hive-backup-example-suite-scheduled-20260102000000-0000000b/signature.json" ]] && grep -q 'removed 1 older' "$temporary/prune.out" || { cat "$temporary/prune.out" "$temporary/prune.err" >&2; exit 16; }
) || fail "Rotation, distrust or pruning of signed copies went wrong (status $?)"
second=$(jq -r '.keys[1].fingerprint' "$state_file")
second_export=$temporary/out2/hive-backup-example-suite-manual-one

# When Oathweave cannot sign, nothing is exported, unless that archive is named to go unsigned.
(
  load; setup
  mkdir -p "$temporary/down"
  if (FAKE_OATHWEAVE_DOWN=1 HIVE_BACKUP_TO=$temporary/down hive_backups_export manual-one) > /dev/null 2> "$temporary/down.err"; then exit 1; fi
  grep -q 'Oathweave did not answer the key store command; it must be running and healthy' "$temporary/down.err" && grep -q 'could not be signed; nothing was exported' "$temporary/down.err" && grep -q 'HIVE_BACKUP_EXPORT_UNSIGNED=manual-one' "$temporary/down.err" && [[ -z $(ls -A "$temporary/down") ]] || { cat "$temporary/down.err" >&2; exit 1; }
  if (FAKE_OATHWEAVE_DOWN=1 HIVE_BACKUP_EXPORT_UNSIGNED=another HIVE_BACKUP_TO=$temporary/down hive_backups_export manual-one) > /dev/null 2>&1; then exit 3; fi
  FAKE_OATHWEAVE_DOWN=1 HIVE_BACKUP_EXPORT_UNSIGNED=manual-one HIVE_BACKUP_TO=$temporary/down hive_backups_export manual-one > /dev/null 2> "$temporary/unsigned-export.err" || { cat "$temporary/unsigned-export.err" >&2; exit 4; }
  grep -q 'exporting backup manual-one WITHOUT a signature, because HIVE_BACKUP_EXPORT_UNSIGNED names it' "$temporary/unsigned-export.err" && [[ ! -e "$temporary/down/hive-backup-example-suite-manual-one/signature.json" ]] || exit 4
  tail -1 "$XDG_STATE_HOME/hive/example-suite/exports.jsonl" | jq -e '.signed==false and (has("signingKey")|not)' >/dev/null || exit 5
  lose_backups manual-one
  if (HIVE_BACKUP_FROM=$temporary/down/hive-backup-example-suite-manual-one hive_backups_import) > /dev/null 2>&1; then exit 6; fi
  # A disabled key signs nothing; the message says how to continue.
  setup; mkdir -p "$temporary/disabled"
  printf 'disabled\n' > "$temporary/a/data/oathweave/iam/key-store/hive-backup-example-suite/status"
  if (HIVE_BACKUP_TO=$temporary/disabled hive_backups_export manual-one) > /dev/null 2> "$temporary/disabled.err"; then exit 7; fi
  grep -q 'Oathweave refused to sign with key hive-backup-example-suite: .* (KEY_DISABLED)' "$temporary/disabled.err" && grep -q 'HIVE_BACKUP_SIGNING_KEY=NAME' "$temporary/disabled.err" && [[ -z $(ls -A "$temporary/disabled") ]] || { cat "$temporary/disabled.err" >&2; exit 7; }
  HIVE_BACKUP_SIGNING_KEY=hive-backup-example-suite-2 HIVE_BACKUP_TO=$temporary/disabled hive_backups_export manual-one > /dev/null 2> "$temporary/renamed.err" || { cat "$temporary/renamed.err" >&2; exit 8; }
  jq -e '.key=="hive-backup-example-suite-2" and .keyVersion==1' "$temporary/disabled/hive-backup-example-suite-manual-one/signature.json" >/dev/null && jq -e '.keys[2]|.name=="hive-backup-example-suite-2" and .source=="created"' "$state_file" >/dev/null || exit 8
  if (HIVE_BACKUP_SIGNING_KEY='Not Valid' HIVE_BACKUP_TO=$temporary/disabled hive_backups_export manual-one) > /dev/null 2>&1; then exit 9; fi
  printf 'active\n' > "$temporary/a/data/oathweave/iam/key-store/hive-backup-example-suite/status"
  # A key store that answers with a key whose fingerprint is not its own is not recorded or used.
  mv "$temporary/bin/docker" "$temporary/bin/docker.real"
  printf '#!/usr/bin/env bash\n%q "$@" | jq -c %q\n' "$temporary/bin/docker.real" 'if .signature then .signature.fingerprint=("0"*64) else . end' > "$temporary/bin/docker"; chmod 700 "$temporary/bin/docker"
  mkdir -p "$temporary/lying"
  if (HIVE_BACKUP_TO=$temporary/lying hive_backups_export manual-one) > /dev/null 2> "$temporary/lying.err"; then mv "$temporary/bin/docker.real" "$temporary/bin/docker"; exit 10; fi
  mv "$temporary/bin/docker.real" "$temporary/bin/docker"
  grep -q 'does not have the fingerprint it reported' "$temporary/lying.err" && [[ -z $(ls -A "$temporary/lying") ]] || { cat "$temporary/lying.err" >&2; exit 10; }
  # ... and neither is one whose signature does not verify: its key is not recorded either.
  count=$(jq '.keys|length' "$state_file")
  mv "$temporary/a/data/oathweave/iam/key-store" "$temporary/key-store.aside"
  mv "$temporary/bin/docker" "$temporary/bin/docker.real"
  printf '#!/usr/bin/env bash\n%q "$@" | jq -c %q\n' "$temporary/bin/docker.real" 'if .signature then .signature.signature=("A"*86)+"==" else . end' > "$temporary/bin/docker"; chmod 700 "$temporary/bin/docker"
  if (HIVE_BACKUP_TO=$temporary/lying hive_backups_export manual-one) > /dev/null 2> "$temporary/invalid.err"; then mv "$temporary/bin/docker.real" "$temporary/bin/docker"; exit 10; fi
  mv "$temporary/bin/docker.real" "$temporary/bin/docker"
  rm -rf -- "$temporary/a/data/oathweave/iam/key-store"; mv "$temporary/key-store.aside" "$temporary/a/data/oathweave/iam/key-store"
  grep -q 'does not verify against its own public key; nothing was exported' "$temporary/invalid.err" && [[ -z $(ls -A "$temporary/lying") && $(jq '.keys|length' "$state_file") == "$count" ]] || { cat "$temporary/invalid.err" >&2; exit 10; }
  # The record itself: unreadable, or another installation's, stops the command instead of counting as empty.
  cp "$state_file" "$temporary/state.keep"; printf 'not json\n' > "$state_file"
  if (HIVE_BACKUP_FROM=$second_export hive_backups_import) > /dev/null 2> "$temporary/corrupt.err"; then cp "$temporary/state.keep" "$state_file"; exit 11; fi
  cp "$temporary/state.keep" "$state_file"
  grep -q "is not this installation's record of trusted backup signing keys" "$temporary/corrupt.err" || { cat "$temporary/corrupt.err" >&2; exit 11; }
) || fail "An export that could not be signed was not refused, or an override did more than it says (status $?)"

# The one threshold: signing begins with a release that pins Oathweave 2.10.0, and hosts are told.
(
  load
  for version in 2.10.0 2.10.1 2.11.0 3.0.0 10.0.0; do
    HIVE_MANIFEST=$(release "$version"); hive_oathweave_key_store && [[ $(hive_backup_signing_mode) == active ]] || { printf 'Oathweave %s did not sign\n' "$version" >&2; exit 1; }
  done
  # An earlier Oathweave, a candidate or unreadable version, no Oathweave in the release, a
  # missing file and no release at all: no signing, never an error.
  for version in 2.9.3 2.9.99 1.99.0 0.0.0 2.10.0-rc.1 2.10 v2.10.0 latest none; do
    HIVE_MANIFEST=$(release "$version"); ! hive_oathweave_key_store && [[ $(hive_backup_signing_mode) == pending ]] || { printf 'Oathweave %s signed\n' "$version" >&2; exit 2; }
  done
  HIVE_MANIFEST=$temporary/missing.json; ! hive_oathweave_key_store && [[ $(hive_backup_signing_mode) == pending ]] || exit 3
  printf 'not json\n' > "$temporary/broken.json"; HIVE_MANIFEST=$temporary/broken.json; ! hive_oathweave_key_store || exit 3
  unset HIVE_MANIFEST; ! hive_oathweave_key_store && [[ $(hive_backup_signing_mode) == pending ]] || exit 3
  [[ $(grep -c '>= \[2,10,0\]' "$ROOT/scripts/suite/controller.sh") == 1 ]] && ! grep -n '2,10,0\|\[2, *10' "$ROOT/scripts/suite/backup-signing.sh" "$ROOT/scripts/suite/backup-transfer.sh" "$ROOT/scripts/suite/backup-signing-host.sh" "$ROOT/scripts/suite/host-request.jq" || exit 4
  # Hosts receive the answer as backupSigning, only beside such an Oathweave on an installation that places Oathweave.
  request='IFS= read -r packet; jq -c "{signing:(.backupSigning // \"absent\")}" <<< "$packet"'
  [[ $(HIVE_MANIFEST=$(release 2.10.0) hive_host a "$request" | jq -r .signing) == true ]] || exit 5
  [[ $(HIVE_MANIFEST=$(release 2.9.3) hive_host a "$request" | jq -r .signing) == absent && $(hive_host a "$request" | jq -r .signing) == absent ]] || exit 5
  jq '.components={}' "$temporary/config.json" > "$temporary/plain.json"
  [[ $(HIVE_CONFIG=$temporary/plain.json HIVE_MANIFEST=$(release 2.10.0) hive_host a "$request" | jq -r .signing) == absent ]] || exit 5
  [[ $(HIVE_CONFIG=$temporary/plain.json HIVE_MANIFEST=$(release 2.10.0) hive_backup_signing_mode) == none && $(HIVE_CONFIG=$temporary/plain.json hive_backup_signing_mode) == none ]] || exit 6
) || fail "The Oathweave key store threshold is not one number read from the release (status $?)"

# Beside an Oathweave without the key store (the pinned 2.9.3, or no release read) every backup
# command is what it was before signing: nothing is signed, demanded, read or recorded about
# signatures, Oathweave is never asked, and no override is needed.
for before in 2.9.3 no-release; do
(
  load; setup
  if [[ "$before" == no-release ]]; then unset HIVE_MANIFEST; else HIVE_MANIFEST=$(release "$before"); fi
  calls=$(wc -l < "$HIVE_TEST_DOCKER_LOG"); record=$(sha256sum "$state_file" | cut -d ' ' -f1)
  mv "$temporary/a/keystore" "$temporary/keystore.aside"
  mkdir -p "$temporary/before-$before"
  # Oathweave is not asked, so it may as well be down: the scheduled copy keeps working.
  FAKE_OATHWEAVE_DOWN=1 HIVE_BACKUP_TO=$temporary/before-$before hive_backups_export manual-one > "$temporary/before.out" 2> "$temporary/before.err" || { cat "$temporary/before.err" >&2; exit 1; }
  plain=$temporary/before-$before/hive-backup-example-suite-manual-one
  [[ $(ls -A "$plain" | LC_ALL=C sort | tr '\n' ' ') == 'a.tar b.tar manifest.json ' ]] || exit 2
  # The manifest, the controller's record of the export and the output have their earlier shape.
  jq -e '(keys==["archive","encrypted","exportedAt","hosts","installation","installationRelease","kind","recipient","schema"]) and all(.hosts[]; keys==["bytes","file","sha256"])' "$plain/manifest.json" >/dev/null || { cat "$plain/manifest.json" >&2; exit 3; }
  tail -1 "$XDG_STATE_HOME/hive/example-suite/exports.jsonl" | jq -e 'keys==["archive","at","destination","encrypted","hosts","verified"]' >/dev/null || exit 4
  hive_backup_exports_print | tail -1 | grep -q 'manual-one to .* at [0-9TZ:-]* (not encrypted)$' || exit 4
  ! grep -qi 'sign' "$temporary/before.out" || exit 5
  # One plain line says why, and names what the release pins.
  [[ $(grep -c 'Hive: Backups are not signed until the suite pins an Oathweave with the key store (2.10.0 or later)' "$temporary/before.err") == 1 ]] || { cat "$temporary/before.err" >&2; exit 6; }
  if [[ "$before" == no-release ]]; then grep -q 'this run read no signed release' "$temporary/before.err" || exit 6; else grep -q "this release pins Oathweave $before" "$temporary/before.err" || exit 6; fi
  [[ $(grep -c . "$temporary/before.err") == 2 ]] && grep -q 'not encrypted and holds product secrets, keys and certificates. Keep it owner-only, or export again with --encrypt AGE_RECIPIENT.$' "$temporary/before.err" || { cat "$temporary/before.err" >&2; exit 6; }
  # Import of that export: no override, and each host records it as it always did.
  lose_backups manual-one
  HIVE_BACKUP_FROM=$plain hive_backups_import > "$temporary/before-import.out" 2> "$temporary/before-import.err" || { cat "$temporary/before-import.err" >&2; exit 7; }
  [[ ! -s "$temporary/before-import.err" ]] && grep -q 'Imported backup manual-one on 2 host(s)' "$temporary/before-import.out" || { cat "$temporary/before-import.err" >&2; exit 7; }
  jq -e 'keys==["at","composeRunHere","composeSHA256","host","imported","schema","sha256"]' "$temporary/a"/retention/import-*.json >/dev/null || { cat "$temporary/a"/retention/import-*.json >&2; exit 8; }
  # A signed export (here by a key this controller distrusted) imports as before: its signature
  # file is not read, whatever it holds, and one line says it was not checked.
  for variant in signed broken linked; do
    rm -rf -- "$temporary/case"; cp -a "$export_dir" "$temporary/case"; lose_backups manual-one
    case $variant in broken) printf 'not json\n' > "$temporary/case/signature.json";; linked) rm -f -- "$temporary/case/signature.json"; ln -s /etc/passwd "$temporary/case/signature.json";; esac
    HIVE_BACKUP_FROM=$temporary/case hive_backups_import > /dev/null 2> "$temporary/before-signed.err" || { cat "$temporary/before-signed.err" >&2; exit 9; }
    [[ $(grep -c . "$temporary/before-signed.err") == 1 ]] && grep -q 'this export carries a signature, which is not checked. Backups are not signed until' "$temporary/before-signed.err" || { cat "$temporary/before-signed.err" >&2; exit 9; }
    jq -e 'has("export")|not' "$temporary/b"/retention/import-*.json >/dev/null && [[ -f "$temporary/b/backups/manual-one/state.tar.gz" ]] || exit 10
  done
  # The overrides and the signer variable mean nothing here, and change nothing.
  lose_backups manual-one
  HIVE_BACKUP_TRUST_SIGNER=nonsense HIVE_BACKUP_ACCEPT_UNSIGNED=another HIVE_BACKUP_FROM=$plain hive_backups_import > /dev/null 2>&1 || exit 11
  # A rehearsal or restore checks nothing about signatures, even of a backup whose record would stop it otherwise.
  printf 'changed after import\n' >> "$temporary/b/backups/manual-one/state.tar.gz"
  hive_backup_signing_restore_check manual-one > "$temporary/before-restore.out" 2>&1 && [[ ! -s "$temporary/before-restore.out" ]] || { cat "$temporary/before-restore.out" >&2; exit 12; }
  # backups signing answers in one sentence; nothing is created, rotated or distrusted.
  hive_backups_command signing status > "$temporary/before-status" 2>&1 || { cat "$temporary/before-status" >&2; exit 13; }
  grep -q 'Backups are not signed until the suite pins an Oathweave with the key store (2.10.0 or later); .* Until then export, import, rehearse and restore work as before, and this record is not used.' "$temporary/before-status" && ! grep -q 'backups signing init' "$temporary/before-status" || { cat "$temporary/before-status" >&2; exit 13; }
  for subcommand in init rotate "distrust $fingerprint"; do
    # shellcheck disable=SC2086
    if hive_backups_command signing $subcommand > "$temporary/before-command" 2>&1; then exit 14; fi
    grep -q "^Hive: Backups are not signed until the suite pins an Oathweave with the key store (2.10.0 or later); .* backups signing ${subcommand%% *} has nothing to act on until then; nothing was changed$" "$temporary/before-command" || { cat "$temporary/before-command" >&2; exit 14; }
  done
  if hive_backups_command signing unknown > /dev/null 2>&1; then exit 14; fi
  # A host refuses a signing request this release should never send.
  if hive_backup_signing_action backup-signing-sign "$(jq -nc --arg digest "$(printf '%064d' 1)" '{signing:{key:"hive-backup-example-suite",context:"hive-backup-export-manifest/v1",digest:$digest}}')" > /dev/null 2> "$temporary/before-host.err"; then exit 15; fi
  grep -q 'This release does not sign backups: it pins an Oathweave without the key store' "$temporary/before-host.err" || { cat "$temporary/before-host.err" >&2; exit 15; }
  # Copies an earlier, signing release left at the destination are still pruned whole.
  mkdir -p "$temporary/before-copies-$before"
  for name in scheduled-20260301000000-0000000a scheduled-20260302000000-0000000b; do
    for host in a b; do backup "$host" "$name"; done
    HIVE_BACKUP_TO=$temporary/before-copies-$before hive_backups_export "$name" > /dev/null 2>&1 || exit 16
  done
  printf '{}\n' > "$temporary/before-copies-$before/hive-backup-example-suite-scheduled-20260301000000-0000000a/signature.json"
  hive_backup_exports_prune "$temporary/before-copies-$before" 1 > /dev/null 2>&1 && [[ ! -e "$temporary/before-copies-$before/hive-backup-example-suite-scheduled-20260301000000-0000000a" ]] || exit 16
  # Throughout: Oathweave was never asked, no key file was made, and the record of keys is untouched.
  [[ $(wc -l < "$HIVE_TEST_DOCKER_LOG") == "$calls" && ! -e "$temporary/a/keystore" && $(sha256sum "$state_file" | cut -d ' ' -f1) == "$record" ]] || exit 17
  mv "$temporary/keystore.aside" "$temporary/a/keystore"
) || fail "Beside an Oathweave without the key store ($before) backups were not what they were before signing (status $?)"
done

# Across the threshold. An export made below it is unsigned: at or above it, it needs the named
# override like any export from before signing. And a release that pins an Oathweave with the key
# store while the one running has none (not yet upgraded, or the key store shipped under another
# version) exports unsigned as before instead of failing, and says so.
(
  load; setup
  plain=$temporary/before-2.9.3/hive-backup-example-suite-manual-one
  lose_backups manual-one
  if (HIVE_BACKUP_FROM=$plain hive_backups_import) > /dev/null 2> "$temporary/across.err"; then exit 1; fi
  grep -q 'is not signed (it has no signature.json); nothing was imported' "$temporary/across.err" && grep -q "run: HIVE_BACKUP_ACCEPT_UNSIGNED=manual-one ./hive.sh backups import --from $plain" "$temporary/across.err" || { cat "$temporary/across.err" >&2; exit 1; }
  HIVE_BACKUP_ACCEPT_UNSIGNED=manual-one HIVE_BACKUP_FROM=$plain hive_backups_import > /dev/null 2>&1 || exit 2
  # The running Oathweave does not know the keys command.
  setup; mv "$temporary/a/keystore" "$temporary/keystore.aside"; mkdir -p "$temporary/early"
  count=$(jq '.keys|length' "$state_file")
  FAKE_OATHWEAVE_OLD=1 HIVE_BACKUP_TO=$temporary/early hive_backups_export manual-one > "$temporary/early.out" 2> "$temporary/early.err" || { cat "$temporary/early.err" >&2; exit 3; }
  early=$temporary/early/hive-backup-example-suite-manual-one
  [[ $(ls -A "$early" | LC_ALL=C sort | tr '\n' ' ') == 'a.tar b.tar manifest.json ' ]] || exit 4
  grep -q 'the Oathweave running on this installation has no key store, although this release pins one that does; the export is NOT signed' "$temporary/early.err" && ! grep -q 'Signed by' "$temporary/early.out" || { cat "$temporary/early.err" >&2; exit 5; }
  tail -1 "$XDG_STATE_HOME/hive/example-suite/exports.jsonl" | jq -e '.signed==false and .verified==true' >/dev/null || exit 6
  # Nothing was created for a key store that is not there.
  [[ ! -e "$temporary/a/keystore" && $(jq '.keys|length' "$state_file") == "$count" ]] || exit 7
  FAKE_OATHWEAVE_OLD=1 hive_backup_signing_command status > "$temporary/early-status" 2>&1 || exit 8
  grep -q 'The Oathweave running on this installation has no key store, although this release pins one that does' "$temporary/early-status" || { cat "$temporary/early-status" >&2; exit 8; }
  for subcommand in init rotate; do
    if FAKE_OATHWEAVE_OLD=1 hive_backup_signing_command "$subcommand" > "$temporary/early-command" 2>&1; then exit 9; fi
    grep -q 'Oathweave refused: The Oathweave running on this host has no key store .* (NO_KEY_STORE)' "$temporary/early-command" && [[ ! -e "$temporary/a/keystore" ]] || { cat "$temporary/early-command" >&2; exit 9; }
  done
  mv "$temporary/keystore.aside" "$temporary/a/keystore"
  # Its import by this release is refused like any unsigned export, with the override named.
  lose_backups manual-one
  if (HIVE_BACKUP_FROM=$early hive_backups_import) > /dev/null 2>&1; then exit 10; fi
  # Every other failure to sign still stops the export: a usage error of a key store that is there is not "no key store".
  mv "$temporary/bin/docker" "$temporary/bin/docker.real"
  printf '#!/usr/bin/env bash\nprintf "hive-iam-server: keys sign does not take --rotate-if-sealed. Run --help for usage.\\n" >&2\nexit 2\n' > "$temporary/bin/docker"; chmod 700 "$temporary/bin/docker"
  setup; mkdir -p "$temporary/usage"
  if (HIVE_BACKUP_TO=$temporary/usage hive_backups_export manual-one) > /dev/null 2> "$temporary/usage.err"; then mv "$temporary/bin/docker.real" "$temporary/bin/docker"; exit 11; fi
  mv "$temporary/bin/docker.real" "$temporary/bin/docker"
  grep -q 'could not be signed; nothing was exported' "$temporary/usage.err" && [[ -z $(ls -A "$temporary/usage") ]] || { cat "$temporary/usage.err" >&2; exit 11; }
) || fail "An export from before the threshold, or an Oathweave without the key store beside a release that pins one, was not handled as documented (status $?)"

# Through hive.sh itself: export, import and signing read the signed release when there is one
# (the --manifest given, or the installation's release in the checkout), verified like every
# release, and follow the Oathweave it pins; without one they run as before signing.
(
  e2e=$temporary/e2e; mkdir -p "$e2e/install/config" "$e2e/home"
  jq --arg base "$e2e/install" '.hosts.control={target:"local",directory:$base} | .console.runtimeFile=($base+"/config/runtime.json") | .components|=with_entries(.key as $name|if .value.envFile then .value.envFile=($base+"/config/"+$name+".env") else . end|if .value.configDirectory then .value.configDirectory=($base+"/config/"+$name) else . end)' "$ROOT/examples/installation.json" > "$e2e/config.json"
  installation=$(jq -r .installation "$e2e/config.json")
  jq -nc --arg id "$installation" '{installation:$id,host:"control",uuid:"fixture-uuid"}' > "$e2e/install/installation.json"
  printf '%s\n' "$compose_fixture" > "$e2e/install/compose.json"
  openssl genpkey -algorithm ED25519 -out "$e2e/publisher.key" 2>/dev/null; openssl pkey -in "$e2e/publisher.key" -pubout -out "$e2e/publisher.pub"
  source "$ROOT/scripts/suite/test-catalog.sh"
  signed_release() { # OATHWEAVE_VERSION
    jq -n --slurpfile config "$e2e/config.json" --arg user "$(id -u):$(id -g)" --arg oathweave "$1" '$config[0] as $c | {schema:1,version:$c.release,profiles:{core:($c.components|keys),full:($c.components|keys)},
      components:($c.components|keys|map({key:.,value:{image:("example.com/"+.+"@sha256:"+("0"*64)),service:{user:$user,healthcheck:{test:["CMD","true"]}}}})|from_entries)} |
      .components.hivexui.kind="static-ui" | .components.ingress.kind="ingress" | .components.oathweave.version=$oathweave' > "$e2e/release-$1.json"
    hive_test_catalog "$e2e/release-$1.json"
    openssl pkeyutl -sign -inkey "$e2e/publisher.key" -rawin -in "$e2e/release-$1.json" -out "$e2e/release-$1.json.sig"
  }
  signed_release 2.9.3; signed_release 2.10.0
  hive() { HOME=$e2e/home "$ROOT/hive.sh" backups "$@" --config "$e2e/config.json" --non-interactive; }
  hive signing status --manifest "$e2e/release-2.9.3.json" --trust-key "$e2e/publisher.pub" > "$e2e/below" 2>&1 || { cat "$e2e/below" >&2; exit 1; }
  grep -q 'Backups are not signed until the suite pins an Oathweave with the key store (2.10.0 or later); this release pins Oathweave 2.9.3' "$e2e/below" || { cat "$e2e/below" >&2; exit 1; }
  hive signing status --manifest "$e2e/release-2.10.0.json" --trust-key "$e2e/publisher.pub" > "$e2e/above" 2>&1 || { cat "$e2e/above" >&2; exit 2; }
  grep -q "Oathweave holds no key hive-backup-$installation yet" "$e2e/above" && ! grep -q 'not signed until' "$e2e/above" || { cat "$e2e/above" >&2; exit 2; }
  # Without --manifest the controller reads the release it would install: the installation's
  # release in its own checkout. Which releases this repository holds must not decide these
  # cases (a release checkout's controller is its own newest release), so they run from a copy
  # of the controller files with a releases/ directory of their own.
  bare=$e2e/bare
  while IFS= read -r file; do install -D -m "$(stat -c %a "$ROOT/$file")" "$ROOT/$file" "$bare/$file"; done < <(source "$ROOT/scripts/suite/controller.sh"; hive_runtime_files)
  mkdir -p "$bare/releases" "$bare/trust"
  bare_hive() { HOME=$e2e/home "$bare/hive.sh" backups "$@" --config "$e2e/config.json" --non-interactive; }
  version=$(jq -r .release "$e2e/config.json")
  # No release there for this installation's version, and none given: as before signing.
  bare_hive signing status > "$e2e/none" 2>&1 && grep -q 'this run read no signed release' "$e2e/none" || { cat "$e2e/none" >&2; exit 3; }
  if bare_hive signing init > "$e2e/none-init" 2>&1; then exit 4; fi
  grep -q 'backups signing init has nothing to act on until then; nothing was changed' "$e2e/none-init" || { cat "$e2e/none-init" >&2; exit 4; }
  # The installation's release there, signed by the checkout's publisher key: followed, on either side of the threshold.
  cp "$e2e/publisher.pub" "$bare/trust/publisher.pub"
  cp "$e2e/release-2.9.3.json" "$bare/releases/$version.json"; cp "$e2e/release-2.9.3.json.sig" "$bare/releases/$version.json.sig"
  bare_hive signing status > "$e2e/own-below" 2>&1 && grep -q 'this release pins Oathweave 2.9.3' "$e2e/own-below" || { cat "$e2e/own-below" >&2; exit 6; }
  cp "$e2e/release-2.10.0.json" "$bare/releases/$version.json"; cp "$e2e/release-2.10.0.json.sig" "$bare/releases/$version.json.sig"
  bare_hive signing status > "$e2e/own-above" 2>&1 || { cat "$e2e/own-above" >&2; exit 7; }
  grep -q "Oathweave holds no key hive-backup-$installation yet" "$e2e/own-above" && ! grep -q 'not signed until' "$e2e/own-above" || { cat "$e2e/own-above" >&2; exit 7; }
  # ... and not when its signature is another release's.
  cp "$e2e/release-2.9.3.json.sig" "$bare/releases/$version.json.sig"
  if bare_hive signing status > "$e2e/own-forged" 2>&1; then exit 8; fi
  grep -q 'Release signature verification failed' "$e2e/own-forged" || { cat "$e2e/own-forged" >&2; exit 8; }
  # A release is believed only with its publisher's signature.
  jq '.components.oathweave.version="2.10.0"' "$e2e/release-2.9.3.json" > "$e2e/forged.json"; cp "$e2e/release-2.9.3.json.sig" "$e2e/forged.json.sig"
  if hive signing status --manifest "$e2e/forged.json" --trust-key "$e2e/publisher.pub" > "$e2e/forged" 2>&1; then exit 5; fi
  grep -q 'Release signature verification failed' "$e2e/forged" || { cat "$e2e/forged" >&2; exit 5; }
) || fail "hive.sh backups did not follow the signed release for signing (status $?)"

# A new controller machine: no record. The operator names the fingerprint; the export's own key is
# trusted only if it has exactly that fingerprint, and is then recorded.
(
  load; setup; lose_backups manual-one
  mv "$state_file" "$temporary/state.before"
  if (HIVE_BACKUP_FROM=$second_export hive_backups_import) > /dev/null 2> "$temporary/fresh.err"; then exit 1; fi
  grep -q "signed by key hive-backup-example-suite version 2 with fingerprint $second, and this controller has no record of that key" "$temporary/fresh.err" && grep -q "run: HIVE_BACKUP_TRUST_SIGNER=$second ./hive.sh backups import --from $second_export --config $temporary/config.json" "$temporary/fresh.err" || { cat "$temporary/fresh.err" >&2; exit 1; }
  [[ ! -e "$state_file" && ! -e "$temporary/a/backups/manual-one" ]] || exit 2
  if (HIVE_BACKUP_TRUST_SIGNER=$fingerprint HIVE_BACKUP_FROM=$second_export hive_backups_import) > /dev/null 2>&1; then exit 3; fi
  [[ ! -e "$state_file" ]] || exit 3
  # An unsigned export is refused on a machine without a record too.
  cp -a "$second_export" "$temporary/stripped"; rm -f -- "$temporary/stripped/signature.json"
  if (HIVE_BACKUP_FROM=$temporary/stripped hive_backups_import) > /dev/null 2> "$temporary/stripped.err"; then exit 4; fi
  grep -q 'is not signed' "$temporary/stripped.err" && grep -q 'has no signing key recorded yet' "$temporary/stripped.err" || exit 4
  HIVE_BACKUP_TRUST_SIGNER=$second HIVE_BACKUP_FROM=$second_export hive_backups_import > /dev/null 2> "$temporary/named.err" || { cat "$temporary/named.err" >&2; exit 5; }
  grep -q "now trusting backup signing key hive-backup-example-suite version 2, fingerprint $second, as named with HIVE_BACKUP_TRUST_SIGNER" "$temporary/named.err" || exit 5
  jq -e --arg fingerprint "$second" '(.keys|length==1) and (.keys[0]|.fingerprint==$fingerprint and .source=="operator" and .status=="trusted")' "$state_file" >/dev/null || exit 6
  # From then on the record verifies, without the variable.
  lose_backups manual-one
  HIVE_BACKUP_FROM=$second_export hive_backups_import > /dev/null 2>&1 || exit 7
  hive_backup_signing_restore_check manual-one 2> "$temporary/fresh-restore.err" && grep -q 'matches its signed export' "$temporary/fresh-restore.err" || exit 8
  cp "$temporary/state.before" "$state_file"
) || fail "A controller without a record did not take the signer from the operator only (status $?)"

# A restore onto a new host: Oathweave's database (with the sealed key) came back from the archive,
# keystore/ did not. The next export makes a new key-encryption key, rotates the signing key and
# says so; earlier exports still verify with the keys the controller recorded.
(
  load; setup
  before=$(cat "$kek_file"); versions=$(cat "$temporary/a/data/oathweave/iam/key-store/hive-backup-example-suite/current")
  rm -rf -- "$temporary/a/keystore"; mkdir -p "$temporary/new-host"
  HIVE_BACKUP_TO=$temporary/new-host hive_backups_export manual-one > "$temporary/new-host.out" 2> "$temporary/new-host.err" || { cat "$temporary/new-host.err" >&2; exit 1; }
  [[ -f "$kek_file" && $(cat "$kek_file") != "$before" ]] || exit 2
  grep -q 'THE BACKUP SIGNING KEY WAS ROTATED' "$temporary/new-host.err" && grep -q 'key-encryption-key-changed' "$temporary/new-host.err" && grep -q "created the key-encryption key of the backup signing key on host a" "$temporary/new-host.err" || { cat "$temporary/new-host.err" >&2; exit 3; }
  third=$(jq -r .fingerprint "$temporary/new-host/hive-backup-example-suite-manual-one/signature.json")
  [[ $(jq -r .keyVersion "$temporary/new-host/hive-backup-example-suite-manual-one/signature.json") == $((versions + 1)) && "$third" != "$second" ]] || exit 4
  grep -q "now trusting backup signing key hive-backup-example-suite version $((versions + 1)), fingerprint $third (rotated)" "$temporary/new-host.err" || exit 4
  jq -e --arg fingerprint "$third" '.keys[-1]|.fingerprint==$fingerprint and .source=="rotated" and .note=="key-encryption-key-changed"' "$state_file" >/dev/null || { cat "$state_file" >&2; exit 5; }
  lose_backups manual-one
  HIVE_BACKUP_FROM=$temporary/new-host/hive-backup-example-suite-manual-one hive_backups_import > /dev/null 2>&1 || exit 6
  lose_backups manual-one
  HIVE_BACKUP_FROM=$second_export hive_backups_import > /dev/null 2>&1 || exit 7
  # A key file that is not a key is never used or replaced silently.
  printf 'not a key\n' > "$kek_file"; mkdir -p "$temporary/bad-kek"
  if (HIVE_BACKUP_TO=$temporary/bad-kek hive_backups_export manual-one) > /dev/null 2> "$temporary/bad-kek.err"; then exit 8; fi
  grep -q 'is not 64 hexadecimal characters' "$temporary/bad-kek.err" && ! grep -q 'not a key' "$temporary/bad-kek.err" && [[ $(cat "$kek_file") == 'not a key' ]] || { cat "$temporary/bad-kek.err" >&2; exit 8; }
  rm -f -- "$kek_file"
  openssl rand -hex 32 > "$kek_file"; chmod 644 "$kek_file"
  if (HIVE_BACKUP_TO=$temporary/bad-kek hive_backups_export manual-one) > /dev/null 2> "$temporary/open-kek.err"; then exit 9; fi
  grep -q 'must be owner-only' "$temporary/open-kek.err" || exit 9
  chmod 600 "$kek_file"
) || fail "A restore onto a host without the key file did not rotate the signing key visibly (status $?)"

# An installation without Oathweave cannot sign: exports and imports work as before, and say so.
(
  load; setup
  jq '.components={}' "$temporary/config.json" > "$temporary/plain.json"; HIVE_CONFIG=$temporary/plain.json
  mkdir -p "$temporary/plain"
  HIVE_BACKUP_TO=$temporary/plain hive_backups_export manual-one > /dev/null 2> "$temporary/plain.err" || exit 1
  grep -q 'places no Oathweave to sign with; the export is not signed' "$temporary/plain.err" && [[ ! -e "$temporary/plain/hive-backup-example-suite-manual-one/signature.json" ]] || exit 2
  lose_backups manual-one
  HIVE_BACKUP_FROM=$temporary/plain/hive-backup-example-suite-manual-one hive_backups_import > /dev/null 2> "$temporary/plain-import.err" || { cat "$temporary/plain-import.err" >&2; exit 3; }
  grep -q 'this installation places no Oathweave to sign with; it is imported as before' "$temporary/plain-import.err" || exit 4
  hive_backup_signing_command status > "$temporary/status3" 2>&1; grep -q "places no Oathweave: exports are not signed" "$temporary/status3" || exit 5
  if hive_backup_signing_command rotate > /dev/null 2>&1; then exit 6; fi
) || fail "An installation without Oathweave did not export and import unsigned (status $?)"

# What an export holds, from a backup the real host code takes: Oathweave's data with the sealed
# signing key, the configuration and its secrets, and not the key-encryption key or keystore/.
(
  load
  solo=$temporary/solo; mkdir -p "$solo/data/oathweave/iam" "$solo/config/oathweave" "$solo/releases/0.1.0"
  jq -nc '{installation:"example-suite",host:"solo",uuid:"fixture-uuid"}' > "$solo/installation.json"
  printf '{"version":"0.1.0"}\n' > "$solo/receipt.json"
  printf '%s\n' "$compose_fixture" | tee "$solo/compose.json" > "$solo/releases/0.1.0/compose.json"
  printf "COOKIE_SECRET='fixture-cookie-secret-in-the-archive'\n" > "$solo/config/oathweave.env"
  printf 'fixture database\n' > "$solo/data/oathweave/iam/iam.db"
  jq -nc --arg directory "$solo" '{installation:"example-suite",release:"0.1.0",origin:"https://hive.example.com",hosts:{solo:{target:"local",directory:$directory}},components:{oathweave:{host:"solo"}},agents:[],inference:[]}' > "$temporary/solo.json"
  HIVE_CONFIG=$temporary/solo.json
  # The signing key and its key-encryption key exist before the backup is taken.
  hive_backup_signing_command init > /dev/null 2>&1 || exit 1
  secret=$(cat "$solo/keystore/oathweave.kek")
  compgen -G "$solo/data/oathweave/iam/key-store/hive-backup-example-suite/1.sealed" >/dev/null || exit 1
  # The stopped backup, exactly as the lifecycle runs it on a host.
  script=''
  for file in ownership-host.sh public-runtime.sh integrity-host.sh input-artifacts-host.sh native-initialization-host.sh adapters-host.sh inference-registration.sh env-file-host.sh initialize-migrations-host.sh host-runtime.sh; do script+=$(cat "$ROOT/scripts/suite/$file")$'\n'; done
  host_runtime() { # ACTION
    jq -nc --arg directory "$solo" --arg action "$1" --arg plan "$(printf '%064d' 1)" '{directory:$directory,installation:"example-suite",host:"solo",action:$action,plan:$plan,version:"0.1.0",archive:"real-one",operation:"backup",agents:[],inference:[],placements:{}}' |
      PATH="$temporary/quiet:$PATH" bash <(printf '%s\n' "$script") > "$temporary/host.log" 2>&1
  }
  # For the lifecycle's own docker calls (compose ps): nothing is running.
  mkdir -p "$temporary/quiet"; printf '#!/usr/bin/env bash\nexit 0\n' > "$temporary/quiet/docker"; chmod 700 "$temporary/quiet/docker"
  host_runtime prepare || { cat "$temporary/host.log" >&2; exit 2; }
  host_runtime backup || { cat "$temporary/host.log" >&2; exit 2; }
  jq -e '.verified==true' "$solo/backups/real-one/receipt.json" >/dev/null || exit 2
  mkdir -p "$temporary/solo-out"
  HIVE_BACKUP_TO=$temporary/solo-out hive_backups_export real-one > /dev/null 2> "$temporary/solo.err" || { cat "$temporary/solo.err" >&2; exit 3; }
  exported=$temporary/solo-out/hive-backup-example-suite-real-one
  [[ -f "$exported/signature.json" ]] || exit 3
  # Every member of the export, down to the members of the archive inside it.
  mkdir -p "$temporary/opened/outer" "$temporary/opened/inner"
  tar -C "$temporary/opened/outer" -xf "$exported/solo.tar"
  tar -C "$temporary/opened/inner" -xzf "$temporary/opened/outer/real-one/state.tar.gz"
  { tar -tf "$exported/solo.tar"; tar -tzf "$temporary/opened/outer/real-one/state.tar.gz"; ls -A "$exported"; } > "$temporary/members.list"
  # It holds the database, the sealed signing key and the configuration secrets ...
  grep -qx 'data/oathweave/iam/iam.db' "$temporary/members.list" && grep -qx 'data/oathweave/iam/key-store/hive-backup-example-suite/1.sealed' "$temporary/members.list" && grep -qx 'config/oathweave.env' "$temporary/members.list" || { cat "$temporary/members.list" >&2; exit 4; }
  grep -rq 'fixture-cookie-secret-in-the-archive' "$temporary/opened/inner" || exit 4
  # ... and neither keystore/ nor the key-encryption key, anywhere, in any file of the export.
  ! grep -Eqi '(^|/)keystore(/|$)|\.kek$' "$temporary/members.list" || { cat "$temporary/members.list" >&2; exit 5; }
  [[ ! -e "$temporary/opened/inner/keystore" ]] || exit 5
  ! grep -rqF -- "$secret" "$exported" "$temporary/opened" || exit 6
  ! grep -rqF -- "$secret" "$solo/backups" "$XDG_STATE_HOME" "$temporary/solo.err" "$temporary/host.log" || exit 7
  # The file itself is still where the host keeps it, and is what a member list would have to name.
  [[ -f "$solo/keystore/oathweave.kek" ]] && grep -rqF -- "$secret" "$solo/keystore" || exit 8
  # Both backup paths archive a fixed list of members, and a restore refuses any other member.
  grep -q 'members=(data config releases compose.json receipt.json installation.json)' "$ROOT/scripts/suite/host-runtime.sh" || exit 9
  grep -q 'local members=(config releases compose.json receipt.json installation.json)' "$ROOT/scripts/suite/snapshot-host.sh" || exit 9
  ! grep -n 'keystore' "$ROOT/scripts/suite/host-runtime.sh" "$ROOT/scripts/suite/snapshot-host.sh" "$ROOT/scripts/suite/backup-transfer-host.sh" || exit 10
  grep -Fq '^(data|config|releases|agents|agent-profiles|native-profiles)(/|$)|^(compose.json|receipt.json|installation.json|data-formats.json)$' "$ROOT/scripts/suite/host-runtime.sh" || exit 11
) || fail "An export held the key-encryption key, or the inspection could not tell (status $?)"

# The controller files of a signed release cover the signing code.
(
  load
  hive_runtime_files | tr ' ' '\n' | grep -qx 'scripts/suite/backup-signing.sh' && hive_runtime_files | tr ' ' '\n' | grep -qx 'scripts/suite/backup-signing-host.sh' || exit 1
  if hive_backups_command signing unknown > /dev/null 2>&1; then exit 2; fi
  if (HIVE_BACKUP_TO=/tmp hive_backups_command signing status) > /dev/null 2>&1; then exit 3; fi
) || fail "The signing code is not part of the controller runtime, or its command accepts anything (status $?)"
printf 'Passed: the first export creates the signing key and its key file and records the public key; exports are signed and imports verify with openssl and the controller record alone, with Oathweave down; changed, rebuilt, re-signed and unsigned exports are refused, with one named override that prints what it trusts; rotation keeps earlier keys, distrust stops them; a lost key file rotates the key visibly and a lost record takes the fingerprint from the operator only; rehearse and restore check an imported backup against its signed export; an export of a real backup holds the sealed key but not the key-encryption key; and beside an Oathweave without the key store, or with no release read, every backup command is what it was before signing, while an Oathweave that turns out to have no key store beside a release that pins one exports unsigned and says so.\n'
