#!/usr/bin/env bash
# Cindertrace's Magnus inventory, transported verbatim by the controller
# (scripts/suite/security-inventory.sh).
#   Magnus host:       check, then SECURITY_INVENTORY_TOKEN_SHA256 in magnus.env
#   Cindertrace host:  the bearer, generated once into an owner-only file, and MAGNUS_INVENTORY_URL
#                      and MAGNUS_INVENTORY_TOKEN in cindertrace.env
#   identity host:     for an external Magnus, the digest in config/.initializer/external-magnus.env
# The bearer is never printed; only its SHA-256 leaves Cindertrace's host. Every step is
# idempotent, a file is rewritten only when a value changes, and services are not restarted:
# install and upgrade start them with the new settings.
set -Eeuo pipefail
umask 077
read -r input
directory=$(jq -er .directory <<< "$input")
action=$(jq -er .action <<< "$input")
die() { printf 'Cindertrace inventory: %s\n' "$*" >&2; exit 1; }
[[ "$directory" =~ ^/[A-Za-z0-9_./-]+$ && "$directory" != *'/../'* && "$directory" != */.. && ! -L "$directory" ]] || die 'Invalid installation path'
config="$directory/config"
request=$(jq -ce '.securityInventory|objects' <<< "$input") || die 'Missing inventory request'
placed() { jq -e --arg name "$1" '.placements[$name]!=null' <<< "$input" >/dev/null; }
lock() {
  [[ ! -L "$directory/controller.lock" ]] || die 'Unsafe controller lock'
  exec 9>"$directory/controller.lock"
  flock -n 9 || die 'Another controller holds this host'
}
env_file() {
  local file=$1
  [[ -f "$file" && ! -L "$file" ]] || die "${file##*/} is missing; configure the installation first"
  (( (8#$(stat -c %a "$file") & 077)==0 )) || die "${file##*/} must be owner-only"
  printf '%s\n' "$file"
}
# Compose and systemd semantics: the last assignment wins; one pair of quotes is removed.
get() {
  jq -Rrs --arg key "$2" --arg sq "'" 'split("\n")|map(select(startswith($key+"="))|.[($key|length)+1:]|
    if length>1 and ((startswith("\"") and endswith("\"")) or (startswith($sq) and endswith($sq))) then .[1:-1] else . end)|last // empty' "$1"
}
# Replaces or appends KEY='VALUE' lines for the changed keys only, keeping every other line, the
# owner and the mode, and the initializer's record of the file.
# The initializer's record of FILE follows its content, when it records FILE at all. Only bytes this
# step wrote are recorded: before it moves a file into place it notes the new file's SHA-256 in a
# pending marker, and an interrupted run's next attempt records the file only while it still has
# exactly those bytes. A hand edit is never recorded, so the fingerprint checks still see it.
# Kept outside config/, so a leftover one never changes the configuration a restore compares.
pending_marker() { printf '%s/.pending-records/%s\n' "$directory" "$(printf '%s' "$1" | sha256sum | cut -c1-32)"; }
record_receipt() {
  local file=$1 receipt="$config/.initializer/receipt.json" sha
  [[ -f "$receipt" && ! -L "$receipt" ]] || return 0
  sha=$(sha256sum -- "$file" | cut -d ' ' -f1)
  jq -e --arg path "$file" --arg sha "$sha" '.files[$path]!=null and .files[$path]!=$sha' "$receipt" >/dev/null || return 0
  jq --arg path "$file" --arg sha "$sha" '.files[$path]=$sha' "$receipt" > "$receipt.new"
  chmod 600 -- "$receipt.new"; mv -T -- "$receipt.new" "$receipt"
}
resume_receipt() { # FILE
  local marker
  marker=$(pending_marker "$1")
  [[ -e "$marker" || -L "$marker" ]] || return 0
  [[ -f "$marker" && ! -L "$marker" ]] || die 'Unsafe pending record marker'
  if [[ -f "$1" && $(sha256sum -- "$1" | cut -d ' ' -f1) == "$(cat -- "$marker")" ]]; then record_receipt "$1"; fi
  rm -f -- "$marker"
}
changed=()
update() {
  local file=$1 wanted=$2 current changes keys temporary
  resume_receipt "$file"
  # Current and wanted values travel on standard input, never in a command line, where any
  # account could read the bearer.
  current=$(printf '%s' "$wanted" | jq -c --rawfile env "$file" --arg sq "'" '
    ($env|split("\n")) as $lines | with_entries(.key as $key | .value=([$lines[]|select(startswith($key+"="))|.[($key|length)+1:]|
      if length>1 and ((startswith("\"") and endswith("\"")) or (startswith($sq) and endswith($sq))) then .[1:-1] else . end]|last // ""))')
  changes=$(printf '%s\n%s\n' "$wanted" "$current" | jq -cs '.[1] as $current | .[0]|with_entries(select(.value!=$current[.key]))')
  [[ "$changes" != '{}' ]] || return 0
  jq -e --arg sq "'" 'all(to_entries[]; (.key|test("^[A-Z][A-Z0-9_]*$")) and (.value|type)=="string" and (.value|contains($sq)|not) and (.value|test("[\n\r]")|not))' <<< "$changes" >/dev/null || die 'A value cannot be represented in an environment file'
  keys=$(jq -r 'keys|join("|")' <<< "$changes")
  temporary=$(mktemp "${file%/*}/.security-inventory.XXXXXX")
  { grep -vE "^($keys)=" -- "$file" || true; jq -r --arg sq "'" 'to_entries[]|.key+"="+$sq+.value+$sq' <<< "$changes"; } > "$temporary"
  chown --reference="$file" -- "$temporary"; chmod 600 -- "$temporary"; sync -f "$temporary"
  if [[ -f "$config/.initializer/receipt.json" ]]; then
    [[ ! -L "$directory/.pending-records" ]] || die 'Unsafe pending record directory'
    install -d -m 700 -- "$directory/.pending-records"
    sha256sum -- "$temporary" | cut -d ' ' -f1 > "$(pending_marker "$file")"
  fi
  mv -T -- "$temporary" "$file"
  record_receipt "$file"; rm -f -- "$(pending_marker "$file")"
  changed+=("${file#"$config"/}")
}
digest() { jq -er '.sha256|select(type=="string" and test("^[0-9a-f]{64}$"))' <<< "$request" || die 'Invalid inventory bearer digest'; }

# What Magnus accepts now: nothing, or the digest of a bearer.
magnus_check() {
  placed magnus || die 'Magnus is not placed on this host'
  jq -nc --arg sha "$(get "$(env_file "$config/magnus.env")" SECURITY_INVENTORY_TOKEN_SHA256)" '{sha256:$sha}'
}
magnus() {
  placed magnus || die 'Magnus is not placed on this host'
  local file current
  file=$(env_file "$config/magnus.env")
  current=$(get "$file" SECURITY_INVENTORY_TOKEN_SHA256)
  [[ -z "$current" || "$current" == "$(digest)" ]] || die 'Magnus accepts another inventory bearer; it was not replaced'
  update "$file" "$(jq -nc --arg sha "$(digest)" '{SECURITY_INVENTORY_TOKEN_SHA256:$sha}')"
  jq -nc '{changed:$ARGS.positional}' --args "${changed[@]}"
}
cindertrace() {
  placed cindertrace || die 'Cindertrace is not placed on this host'
  local file url token current accepted secret="$config/.credentials/cindertrace-magnus-inventory"
  url=$(jq -er .url <<< "$request")
  [[ "$url" =~ ^https://[A-Za-z0-9.-]+(:[0-9]+)?/api/v1/security-integration/inventory$ ]] || die 'The inventory URL must be Magnus'"'"'s HTTPS inventory route'
  accepted=$(jq -r '.magnusSha256 // ""' <<< "$request")
  file=$(env_file "$config/cindertrace.env")
  current=$(get "$file" MAGNUS_INVENTORY_TOKEN)
  [[ ! -L "$config/.credentials" && ! -L "$secret" && ! -L "$secret.pending" ]] || die 'Unsafe credential path'
  # A bearer that is not the one generated here is the operator's.
  if [[ -n "$current" && ( ! -f "$secret" || "$current" != "$(cat -- "$secret")" ) ]]; then
    jq -nc '{kept:"Cindertrace already reads the Magnus inventory with a bearer configured by hand (MAGNUS_INVENTORY_TOKEN); it was kept."}'; return 0
  fi
  if [[ -n "$accepted" && ( ! -f "$secret" || "$accepted" != "$(tr -d '\n' < "$secret" | sha256sum | cut -d ' ' -f1)" ) ]]; then
    jq -nc '{kept:"Magnus already accepts another inventory bearer (SECURITY_INVENTORY_TOKEN_SHA256), so Cindertrace'"'"'s Magnus inventory was not configured; see deployment/FULL.md#cindertraces-magnus-inventory."}'; return 0
  fi
  install -d -m 700 -- "$config/.credentials"
  if [[ ! -f "$secret" ]]; then
    [[ -f "$secret.pending" ]] || openssl rand -hex 32 > "$secret.pending"
    sync -f "$secret.pending"; mv -T -- "$secret.pending" "$secret"
  fi
  [[ $(stat -c %a "$secret") == 600 ]] || chmod 600 -- "$secret"
  token=$(cat -- "$secret")
  [[ "$token" =~ ^[0-9a-f]{64}$ ]] || die 'Invalid protected inventory bearer; recover it or remove it to generate a new one'
  # The bearer is read from its file, never passed in a command line.
  update "$file" "$(jq -Rsc --arg url "$url" '{MAGNUS_INVENTORY_URL:$url,MAGNUS_INVENTORY_TOKEN:rtrimstr("\n")}' < "$secret")"
  jq -nc --arg sha "$(printf '%s' "$token" | sha256sum | cut -d ' ' -f1)" '{sha256:$sha,changed:$ARGS.positional}' --args "${changed[@]}"
}
# The entries the operator adds to an external Magnus, beside the links fresh setup wrote there.
external() {
  local file="$config/.initializer/external-magnus.env"
  [[ -f "$file" ]] || { jq -nc '{changed:[],missing:true}'; return 0; }
  file=$(env_file "$file")
  update "$file" "$(jq -nc --arg sha "$(digest)" '{SECURITY_INVENTORY_TOKEN_SHA256:$sha}')"
  jq -nc '{changed:$ARGS.positional}' --args "${changed[@]}"
}
lock
case "$action" in
  security-inventory-magnus-check) magnus_check;;
  security-inventory-magnus) magnus;;
  security-inventory-cindertrace) cindertrace;;
  security-inventory-external) external;;
  *) die 'Unknown inventory action';;
esac
