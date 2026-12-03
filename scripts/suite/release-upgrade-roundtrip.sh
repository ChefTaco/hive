#!/usr/bin/env bash
# Real-image upgrade round trip between two signed releases, each run by its own tagged
# controller: install FROM with the core profile, check it, upgrade to TO with
# --allow-migrations, run post-upgrade and doctor, then roll back to FROM (unless --no-rollback or
# the releases cross a storage format that refuses code-only rollback, which
# scripts/release/rollback-crossing.sh decides) and check again. It pulls
# the published images of both releases and needs Docker, jq, openssl, git and an unprivileged
# account that can use Docker; it binds the console to 127.0.0.1 on a free port and removes its
# containers at the end. The workflow release-upgrade.yml runs it.
#   bash scripts/suite/release-upgrade-roundtrip.sh --from X.Y.Z --to X.Y.Z --output NEW_DIRECTORY [--profile core|full|embermend] [--no-rollback] [--keep] [--to-checkout DIRECTORY]
# The full profile adds what the release lists for it: Magnus, Cindertrace and ChatterMost with
# their PostgreSQL and Redis stores, and Emberfold, whose signed schema initializations and
# migrations the install and the upgrade then run. The embermend profile is the full one with
# Embermend, its worker and its PostgreSQL store, and the operator's Embermend grant narrowed by hand
# after the install the way an operator does it: three permissions, written double-quoted and
# escaped (as administrator access publication writes JSON), on a line that is not the last. The
# upgrade, post-upgrade and the rollback must read it and leave that line byte for byte.
# Into a release whose Magnus carries an upgrade contract (Magnus 4.0.0), a profile with Magnus also
# checks that an IAM-mode Magnus is refused before any change, and that the settings the contract
# removed, seeded by hand, are gone after the upgrade while the new Magnus starts. Magnus's
# environment must then be exactly its earlier lines, with the one setting the upgrade itself adds
# from a release that pins Magnus 4.5.0 (MAGNUS_CONTROL_HOST_NODES) and nothing else.
# --to-checkout runs TO from that checkout (a release candidate whose releases/TO.json is signed but
# not yet tagged) instead of the tag; the release workflow never uses it.
set -Eeuo pipefail
umask 077
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
from='' to='' output='' rollback=true keep=false profile=core to_checkout=''
while (($#)); do
  case $1 in
    --from) from=$2; shift 2;;
    --to) to=$2; shift 2;;
    --output) output=$2; shift 2;;
    --no-rollback) rollback=false; shift;;
    --keep) keep=true; shift;;
    --profile) profile=$2; shift 2;;
    --to-checkout) to_checkout=$2; shift 2;;
    *) printf 'Unknown option %s\n' "$1" >&2; exit 2;;
  esac
done
die() { printf 'release-upgrade-roundtrip: %s\n' "$*" >&2; exit 1; }
[[ "$from" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$to" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die 'Use --from X.Y.Z --to X.Y.Z --output NEW_DIRECTORY'
[[ "$profile" == core || "$profile" == full || "$profile" == embermend ]] || die '--profile is core, full or embermend'
[[ -n "$output" && ! -e "$output" ]] || die 'Choose a new --output directory; existing evidence is never overwritten'
[[ $(id -u) != 0 ]] || die 'Run as an unprivileged account with Docker access'
for tool in docker jq openssl git; do command -v "$tool" >/dev/null || die "$tool is required"; done
mkdir -p -- "$output"; output=$(realpath -e -- "$output")
id="rt-$(openssl rand -hex 3)"
log="$output/steps.log"
step() { printf '%s %s\n' "$(date -u +%FT%TZ)" "$*" | tee -a "$log"; }

# Each release's own tagged controller, as a clean checkout.
checkout() { # VERSION
  local directory="$output/v$1"
  git -C "$ROOT" rev-parse --verify --quiet "refs/tags/v$1^{commit}" >/dev/null || die "Tag v$1 is not in this clone; fetch tags first"
  git clone --quiet --shared --no-checkout -- "$ROOT" "$directory"
  git -C "$directory" checkout --quiet --detach "v$1"
  [[ -f "$directory/releases/$1.json" ]] || die "v$1 has no signed manifest releases/$1.json"
  printf '%s\n' "$directory"
}
old=$(checkout "$from")
if [[ -n "$to_checkout" ]]; then
  new=$(realpath -e -- "$to_checkout") && [[ -f "$new/releases/$to.json" && -f "$new/releases/$to.json.sig" ]] || die "--to-checkout has no signed releases/$to.json"
else new=$(checkout "$to"); fi

# A core (or full) installation on this machine, as unattended setup takes it.
installation="$output/installation"
port=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()' 2>/dev/null || shuf -i 20000-60000 -n 1)
name="$id.localhost"
mkdir -m 700 "$output/tls"
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 7 -subj "/CN=$name" -addext "subjectAltName=DNS:$name" \
  -keyout "$output/tls/console.key" -out "$output/tls/console.crt" >/dev/null 2>&1
chmod 600 "$output/tls/console.key" "$output/tls/console.crt"
config="$output/config/$id/installation.json"
mkdir -p -m 700 "$(dirname -- "$config")"
jq --arg id "$id" --arg release "$from" --arg profile "$profile" --slurpfile release_manifest "$old/releases/$from.json" --arg base "$installation" --arg origin "https://$name:$port" --argjson port "$port" \
  --arg certificate "$output/tls/console.crt" --arg key "$output/tls/console.key" '
  .installation=$id | .release=$release | .profile=$profile | .origin=$origin | .hosts.control.directory=$base |
  # The full profile: every component the release lists for it, placed as guided setup places them.
  (if $profile!="core" then .components += ($release_manifest[0].profiles.full + (if $profile=="embermend" then ["embermend","embermend-worker","embermend-postgres"] else [] end) - (.components|keys)
    | map({key:., value:({host:"control",configDirectory:("/opt/hive/config/"+.)} + (if test("-(postgres|redis|qdrant)$") then {} else {envFile:("/opt/hive/config/"+.+".env")} end))}) | from_entries) else . end) |
  (if $profile=="embermend" then .profile="custom" else . end) |
  .components|=with_entries(.value|=(if .envFile then .envFile=($base+"/config/"+(.envFile|split("/")[-1])) else . end |
    if .configDirectory then .configDirectory=($base+"/config/"+(.configDirectory|split("/")[-1])) else . end)) |
  .console.bindAddress="127.0.0.1" | .console.httpsPort=$port | .console.runtimeFile=($base+"/config/runtime.json") |
  .bootstrap={adminUsername:"admin",adminEmail:"admin@example.com",certificateFile:$certificate,privateKeyFile:$key}' \
  "$old/examples/installation.json" > "$config"
chmod 600 "$config"

cleanup() {
  local status=$?
  if [[ "$keep" != true ]]; then
    local compose
    for compose in "$installation/compose.json" "$installation"/candidate.*.json "$installation"/rehearsals/*/isolated.json; do
      [[ -f "$compose" ]] && docker compose -f "$compose" down --volumes --remove-orphans >/dev/null 2>&1 || true
    done
    # Containers of this run that a definition above no longer names.
    docker ps -aq --filter "name=$id" | xargs -r docker rm -f >/dev/null 2>&1 || true
  fi
  if ((status == 0)); then step "PASSED $from -> $to"; else step "FAILED $from -> $to (exit $status); evidence in $output"; fi
}
trap cleanup EXIT

run() { # CONTROLLER COMMAND [ARGUMENTS...]
  local controller=$1; shift
  step "$(basename -- "$controller") $*"
  HIVE_SETUP_LOCAL=no "$controller/hive.sh" "$@" --config "$config" --non-interactive < /dev/null 2>&1 | tee -a "$output/$1.log"
}
run "$old" init --release "$from" --yes
run "$old" install --release "$from" --yes
run "$old" doctor --release "$from"
run "$old" status --release "$from" > /dev/null
# The embermend profile: the operator grant narrowed by hand, double-quoted and escaped, first in the
# file. Every other grant and line stays as setup wrote it.
grant_lines() { local name; for name in embermend embermend-worker; do grep -n '^EMBERMEND_IDENTITY_GRANTS=' "$installation/config/$name.env"; done | sha256sum | cut -d ' ' -f1; }
if [[ "$profile" == embermend && ! -f "$new/scripts/suite/env-file-host.sh" ]]; then
  # A controller before 3.17.1 cannot read that form: the round trip keeps the grant as setup wrote it.
  step "embermend: $to predates the Compose environment reader; the grant stays as setup wrote it"
  profile=embermend-plain
fi
if [[ "$profile" == embermend ]]; then
  for name in embermend embermend-worker; do
    file="$installation/config/$name.env"
    grants=$(source "$ROOT/scripts/suite/env-file-host.sh" && hive_env_get "$file" EMBERMEND_IDENTITY_GRANTS) || die "The $name grant could not be read"
    narrowed=$(jq -cS 'map(if .kind=="operator" then .permissions=["read","evidence","assess"] else . end)' <<< "$grants") || die 'The grant is not JSON'
    { printf 'EMBERMEND_IDENTITY_GRANTS=%s\n' "$(jq -Rr '@json' <<< "$narrowed")"; grep -v '^EMBERMEND_IDENTITY_GRANTS=' "$file"; } > "$file.next"
    chmod --reference="$file" -- "$file.next"; mv -T -- "$file.next" "$file"
  done
  grep -q '^EMBERMEND_IDENTITY_GRANTS="\[{\\"' "$installation/config/embermend.env" && (( $(wc -l < "$installation/config/embermend.env") > 1 )) || die 'The grant fixture is not double-quoted and escaped on a line that is not the last'
  grants_before=$(grant_lines)
  step "embermend: the operator grant is narrowed by hand to read, evidence and assess, double-quoted and escaped"
fi
check_grants() { # STEP
  [[ "$profile" != embermend ]] && return 0
  [[ $(grant_lines) == "$grants_before" ]] || die "$1 changed the hand-narrowed Embermend grant line"
  step "embermend: the hand-narrowed grant line is byte for byte as written after $1"
}
# A release whose Magnus carries an upgrade contract (Magnus 4.0.0: minUpgradeFrom and the settings
# it removed), on a profile with Magnus: a non-empty IAM_CORE_URL (the external IAM mode) is refused
# before anything changes; then the removed settings, seeded by hand in forms Docker Compose reads,
# are gone after the upgrade, every other line is as it was, and the new Magnus starts. The
# rollback starts the earlier Magnus on that file. Only digests of the file are kept.
# From a release that pins Magnus 4.5.0 the upgrade also writes one setting by itself, where the
# suite runs Magnus on the console host and the file has none: MAGNUS_CONTROL_HOST_NODES, the
# console's host name (scripts/release/upgrade-control-host.sh has the controller's conditions).
# The file after the upgrade must then be its earlier lines and exactly that line, and without
# those conditions exactly its earlier lines (scripts/release/environment-added.sh).
magnus_env=$(jq -r '.components.magnus.envFile // empty' "$config")
magnus_contract=false
if [[ -n "$magnus_env" ]] && jq -e '(.components.magnus.upgrade.removedEnvironment // [])|length>0' "$new/releases/$to.json" >/dev/null 2>&1; then magnus_contract=true; fi
magnus_added=''
magnus_digest() { sha256sum -- "$magnus_env" | cut -d ' ' -f1; }
magnus_healthy() { # VERSION-PREFIX
  local attempt state version
  for attempt in $(seq 1 90); do
    state=$(docker compose -f "$installation/compose.json" ps --format '{{.Health}}' magnus 2>/dev/null || true)
    if [[ "$state" == healthy ]]; then
      version=$(docker compose -f "$installation/compose.json" exec -T magnus node -p "require('/opt/magnus-server/node_modules/@hivemagnus/magnus-server/package.json').version" 2>/dev/null || true)
      [[ "$version" == "$1"* ]] && { step "magnus: $version is healthy"; return 0; }
    fi
    sleep 5
  done
  return 1
}
if [[ "$magnus_contract" == true ]]; then
  magnus_before=$(magnus_digest)
  if ! (source "$new/scripts/suite/env-file-host.sh" && hive_env_has "$magnus_env" MAGNUS_CONTROL_HOST_NODES); then
    magnus_added=$(bash "$ROOT/scripts/release/upgrade-control-host.sh" "$new/releases/$to.json" "$config")
  fi
  printf 'IAM_CORE_URL=https://identity.example.com\n' >> "$magnus_env"
  if run "$new" upgrade --release "$to" --yes --allow-migrations; then die 'The upgrade moved a Magnus in external IAM mode to Magnus 4'; fi
  grep -q 'IAM_CORE_URL is set in' "$output/upgrade.log" || die 'The refusal of IAM_CORE_URL does not name it'
  [[ $(jq -r .version "$installation/receipt.json") == "$from" ]] || die 'The refused upgrade changed the installed release'
  sed -i '$d' "$magnus_env"
  [[ $(magnus_digest) == "$magnus_before" ]] || die 'The refused upgrade changed the Magnus environment'
  step "magnus: an upgrade with IAM_CORE_URL set was refused before any change"
  printf 'IAM_CORE_URL=\nexport IAM_TOKEN_ISSUER="https://identity.example.com/"\n  IAM_TOKEN_AUDIENCE = magnus # old\nHIVE_ROUTER_ADMIN_URL: https://router.example.com/admin\r\nHIVE_ROUTER_CA_PATH=\n' >> "$magnus_env"
  step "magnus: the five settings Magnus 4 removed are seeded by hand"
fi
run "$new" upgrade --release "$to" --yes --allow-migrations
check_grants upgrade
if [[ "$magnus_contract" == true ]]; then
  if [[ -n "$magnus_added" ]]; then
    bash "$ROOT/scripts/release/environment-added.sh" "$new/scripts/suite/env-file-host.sh" "$magnus_env" "$magnus_before" MAGNUS_CONTROL_HOST_NODES "$magnus_added" ||
      die 'After the upgrade the Magnus environment is not exactly its other lines and the control host setting'
    step "magnus: the upgrade added MAGNUS_CONTROL_HOST_NODES=$magnus_added and changed no other line"
  else
    [[ $(magnus_digest) == "$magnus_before" ]] || die 'After the upgrade the Magnus environment is not exactly its other lines'
  fi
  ( source "$new/scripts/suite/env-file-host.sh"
    for name in $(jq -r '.components.magnus.upgrade.removedEnvironment[]' "$new/releases/$to.json"); do ! hive_env_has "$magnus_env" "$name" || exit 1; done ) || die 'A removed Magnus setting stayed'
  magnus_healthy "$(jq -r .components.magnus.version "$new/releases/$to.json")" || die 'The new Magnus did not start after the removal'
fi
run "$new" post-upgrade --release "$to" --yes
check_grants post-upgrade
run "$new" doctor --release "$to"
# A code-only rollback is refused across a storage format the older release cannot read; the way
# back from such an upgrade is its pre-upgrade backup, so the round trip ends after the upgrade.
crossing=$(bash "$ROOT/scripts/release/rollback-crossing.sh" "$old/releases/$from.json" "$new/releases/$to.json" "$config" | tr '\n' ' ')
if [[ "$rollback" == true && -n "$crossing" ]]; then
  step "rollback skipped: $from cannot read the storage format of ${crossing% } after $to"
  rollback=false
fi
# A controller before 3.17.1 runs the rollback to its release and cannot read the double-quoted
# grant the embermend profile wrote (3.17.0 stops with "is not a JSON array" after the services
# stopped), so that rollback is not offered; UPGRADING 3.17.1 sends such installations to a restore.
if [[ "$rollback" == true && "$profile" == embermend && ! -f "$old/scripts/suite/env-file-host.sh" ]]; then
  step "rollback skipped: the $from controller cannot read the double-quoted Embermend grant"
  rollback=false
fi
# post-upgrade can add settings (from 3.15.1, the browser sign-in settings), which changes the
# deployment inputs FROM's plan pinned. A rollback to that plan then stops with "Deployment input
# artifacts changed for this plan" until the configuration has a new revision, as UPGRADING.md
# tells operators; the round trip does the same.
# The embermend profile's hand edit of the grant changes them the same way, and so does a setting
# the upgrade itself added to Magnus's environment.
if [[ "$rollback" == true ]] && { grep -q '^Added in ' "$output/post-upgrade.log" || [[ "$profile" == embermend || -n "$magnus_added" ]]; }; then
  revision=$(jq -r '.configurationRevision // "1"' "$config")
  jq --arg revision "$revision-rollback" '.configurationRevision=$revision' "$config" > "$config.next" && mv -- "$config.next" "$config"
  step "the configuration changed after the install: configurationRevision $revision -> $revision-rollback before the rollback"
fi
if [[ "$rollback" == true ]]; then
  run "$old" rollback --release "$from" --yes
  check_grants rollback
  if [[ "$magnus_contract" == true ]]; then
    magnus_healthy "$(jq -r .components.magnus.version "$old/releases/$from.json")" || die 'The earlier Magnus did not start after the rollback'
  fi
  run "$old" doctor --release "$from"
fi
