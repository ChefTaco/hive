#!/usr/bin/env bash
# Host side of backup export signing, transported verbatim by the controller
# (scripts/suite/backup-signing.sh). On the host that runs Oathweave it runs the key store's CLI
# in the Oathweave container, as the reset-token path does, so the controller needs no network
# credential:
#   backup-signing-sign    signs a SHA-256 digest with the installation's backup signing key
#   backup-signing-key     ensure | rotate | list that key
# The key-encryption key that opens the signing key lives in DIRECTORY/keystore/oathweave.kek on
# this host. A backup holds data/, config/, releases/ and a fixed list of files, never keystore/:
# an archive holds Oathweave's database with the sealed signing key, and must not hold what opens
# it. The key-encryption key reaches the CLI on standard input only: never an argument, an
# environment variable, a file in the container or a log line.
#   backup-signing-evidence  on any host: what the import recorded about a backup's export
#                            (its signed manifest and signature), for the check before a restore.
# The request arrives in the backupTransfer field of the host request (host-request.jq):
# {signing:{key,context,digest}} or {signing:{key,operation}} or {archive}.
set -Eeuo pipefail
umask 077
read -r input
die() { printf 'Hive host: %s\n' "$*" >&2; exit 1; }
directory=$(jq -er .directory <<< "$input")
installation=$(jq -er .installation <<< "$input")
host=$(jq -er .host <<< "$input")
action=$(jq -er .action <<< "$input")
[[ "$directory" =~ ^/[A-Za-z0-9_./-]+$ && "$directory" != *'/../'* && "$directory" != */.. && ${#directory} -gt 4 && ! -L "$directory" ]] || die 'Invalid installation path'
[[ "$installation" =~ ^[a-z][a-z0-9-]{0,47}$ && "$host" =~ ^[a-z][a-z0-9-]{0,47}$ ]] || die 'Invalid installation identity'
[[ -f "$directory/installation.json" && ! -L "$directory/installation.json" ]] || die 'Installation is not initialized'
jq -e --arg id "$installation" --arg host "$host" '.installation==$id and .host==$host' "$directory/installation.json" >/dev/null || die 'Installation or host ownership differs'
digest() { sha256sum -- "$1" | cut -d ' ' -f1; }

if [[ "$action" == backup-signing-evidence ]]; then
  archive=$(jq -er '.backupTransfer.archive // empty' <<< "$input") || die 'Missing archive'
  [[ "$archive" =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]{0,95}$ ]] || die 'Invalid archive ID'
  backup="$directory/backups/$archive"
  # Absent here: the restore's own archive check says so.
  if [[ ! -d "$backup" || -L "$backup" || ! -f "$backup/state.tar.gz" || -L "$backup/state.tar.gz" ]]; then
    jq -nc --arg host "$host" --arg archive "$archive" '{host:$host,archive:$archive,present:false,imported:false}'; exit 0
  fi
  sha=$(digest "$backup/state.tar.gz")
  # The import record of exactly these archive bytes: the newest that holds a verified signature,
  # else the newest; none for a backup made on this host. A backup of this name that was imported
  # with other bytes is reported as changed.
  record=null; signed=null; other=false
  if [[ -d "$directory/retention" && ! -L "$directory/retention" ]]; then
    while IFS= read -r file; do
      [[ -f "$file" && ! -L "$file" ]] || continue
      candidate=$(jq -c --arg archive "$archive" 'select(.imported==$archive)' "$file" 2>/dev/null) || continue
      [[ -n "$candidate" ]] || continue
      if ! jq -e --arg sha "$sha" '.sha256==$sha' <<< "$candidate" >/dev/null; then other=true; continue; fi
      record=$candidate
      if jq -e '.export.status=="verified"' <<< "$candidate" >/dev/null; then signed=$candidate; fi
    done < <(find "$directory/retention" -maxdepth 1 -type f -name 'import-*.json' | LC_ALL=C sort)
  fi
  [[ "$signed" == null ]] || record=$signed
  jq -nc --arg host "$host" --arg archive "$archive" --arg sha "$sha" --argjson record "$record" --argjson other "$other" \
    '{host:$host,archive:$archive,present:true,sha256:$sha,imported:($record!=null or $other),changed:($record==null and $other)} +
      (if $record==null then {} else {importedAt:$record.at,export:($record.export // null)} end)'
  exit 0
fi

# Only beside an Oathweave with the key store, as the controller read it from the signed release
# (hive_oathweave_key_store): a request without that answer is not one to sign.
jq -e '.backupSigning==true' <<< "$input" >/dev/null || die 'This release does not sign backups: it pins an Oathweave without the key store'
signing=$(jq -ce '.backupTransfer.signing | select(type=="object")' <<< "$input") || die 'Missing signing request'
key=$(jq -er '.key' <<< "$signing")
[[ "$key" =~ ^[a-z][a-z0-9-]{0,62}[a-z0-9]$ ]] || die 'Invalid signing key name'
[[ -f "$directory/compose.json" && ! -L "$directory/compose.json" ]] && jq -e '.services.oathweave!=null' "$directory/compose.json" >/dev/null ||
  die 'Oathweave is not deployed on this host; the backup signing key lives in its key store'

keystore="$directory/keystore"
kek="$keystore/oathweave.kek"
kek_generated=false
# The key-encryption key: 32 random bytes as 64 hexadecimal characters, owner-only, created once.
ensure_kek() {
  local partial
  [[ ! -L "$keystore" && ! -L "$kek" ]] || die 'Unsafe key store path on this host'
  if [[ ! -e "$kek" ]]; then
    install -d -m 700 "$keystore"
    partial=$(mktemp "$keystore/.kek.XXXXXXXX")
    openssl rand -hex 32 > "$partial"
    chmod 600 "$partial"
    # Never replaces a key another run placed meanwhile.
    if mv -n -T -- "$partial" "$kek" && [[ ! -e "$partial" ]]; then kek_generated=true; else rm -f -- "$partial"; fi
    if [[ ! -e "$keystore/README" ]]; then
      printf '%s\n' 'oathweave.kek is the key-encryption key of this installation'"'"'s Oathweave key store.' \
        'It opens the backup signing key, which is stored sealed in the Oathweave database.' \
        'Backups never include this directory: an archive must not hold what opens its own signing key.' \
        'Without this file the signing key cannot be opened; the next export then rotates to a new one.' > "$keystore/README"
    fi
  fi
  [[ -f "$kek" && ! -L "$kek" ]] || die "The key-encryption key $kek is not a regular file"
  (( (8#$(stat -c %a -- "$kek") & 077) == 0 )) || die "The key-encryption key $kek must be owner-only (chmod 600)"
  grep -Eqx '[a-f0-9]{64}' -- "$kek" && [[ $(wc -l < "$kek") == 1 ]] || die "The key-encryption key $kek is not 64 hexadecimal characters; restore it, or move it away so that a new one is created and the signing key rotates"
}
# One keys command in the Oathweave container; its single JSON line. KEK on standard input when asked.
keys() { # yes|no ARGUMENTS...
  local with_kek=$1 output status=0 errors line
  shift
  errors=$(mktemp)
  if [[ "$with_kek" == yes ]]; then
    output=$(docker compose -f "$directory/compose.json" exec -T oathweave node dist/cli.js keys "$@" --kek-stdin < "$kek" 2> "$errors") || status=$?
  else
    output=$(docker compose -f "$directory/compose.json" exec -T oathweave node dist/cli.js keys "$@" < /dev/null 2> "$errors") || status=$?
  fi
  line=$(grep '^{' <<< "$output" | tail -n 1) || line=''
  if [[ -z "$line" ]] || ! jq -e 'type=="object"' <<< "$line" >/dev/null 2>&1; then
    # An Oathweave from before the key store does not know the command at all: its CLI says so and
    # exits 2. That is an answer, not a failure: the controller then exports as before signing.
    if ((status == 2)) && grep -q 'unknown command keys' -- "$errors"; then
      rm -f -- "$errors"
      printf '%s\n' '{"error":{"code":"NO_KEY_STORE","message":"The Oathweave running on this host has no key store (its CLI does not know keys)"}}'
      return 0
    fi
    cat -- "$errors" >&2; rm -f -- "$errors"
    die 'Oathweave did not answer the key store command; it must be running and healthy on this host to sign (./hive.sh status)'
  fi
  rm -f -- "$errors"
  printf '%s\n' "$line"
}
# Asked before anything is created here: an Oathweave without the key store leaves this host as it was.
no_key_store() { jq -e '.error.code=="NO_KEY_STORE"' <<< "$1" >/dev/null; }
respond() { # CLI_JSON
  jq -nc --arg host "$host" --arg kek "$kek" --argjson generated "$kek_generated" --argjson result "$1" '{host:$host,kekFile:$kek,kekGenerated:$generated,result:$result}'
}

case "$action" in
  backup-signing-sign)
    context=$(jq -er '.context' <<< "$signing"); sha=$(jq -er '.digest' <<< "$signing")
    [[ "$context" =~ ^[a-z][a-z0-9./-]{0,63}$ && "$sha" =~ ^[a-f0-9]{64}$ ]] || die 'Invalid signing request'
    listed=$(keys no list --name "$key")
    if no_key_store "$listed"; then respond "$listed"; exit 0; fi
    ensure_kek
    # The first export creates the key. A key sealed under another key-encryption key (a restore
    # onto a host without the original keystore/) is rotated, and the answer says so.
    respond "$(keys yes sign --name "$key" --context "$context" --digest-sha256 "$sha" --create-if-missing --rotate-if-sealed)"
    ;;
  backup-signing-key)
    case "$(jq -r '.operation // empty' <<< "$signing")" in
      list) respond "$(keys no list --name "$key")";;
      rotate)
        listed=$(keys no list --name "$key")
        if no_key_store "$listed"; then respond "$listed"; exit 0; fi
        ensure_kek; respond "$(keys yes rotate --name "$key")";;
      ensure)
        listed=$(keys no list --name "$key")
        if no_key_store "$listed"; then respond "$listed"; exit 0; fi
        ensure_kek
        if jq -e '(.keys // [])|length==0' <<< "$listed" >/dev/null; then
          created=$(keys yes create --name "$key" --description "Backup export signatures of installation $installation")
          # Created by another run meanwhile: use what is there.
          if jq -e '.error.code=="KEY_EXISTS"' <<< "$created" >/dev/null; then respond "$(keys no list --name "$key")"
          else respond "$(jq -c 'if .key then {keys:[.key],created:true} else . end' <<< "$created")"; fi
        else respond "$listed"; fi
        ;;
      *) die 'Unknown signing key operation';;
    esac
    ;;
  *) die 'Unknown backup signing action';;
esac
