#!/usr/bin/env bash
# Magnus 4.0.0's upgrade contract on the Magnus host (no containers are started):
#   - the compatibility preflight (hive_magnus_upgrade_preflight), before anything stops, for an
#     upgrade and a rollback: the running Magnus is at least minUpgradeFrom, and every Magnus
#     environment file reads as Docker Compose reads it and holds what Magnus 4 starts with
#   - the migrate step of an upgrade (magnusRemovedEnvironment, from the signed manifest) removes
#     the settings Magnus 4 dropped, in every form Compose reads, after the pre-change backup:
#     staged, journaled and pinned with the upgrade's other configuration changes, every other line
#     byte for byte, and reported only once the change is in place
set -Eeuo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
temporary=$(mktemp -d)
trap 'rm -rf -- "$temporary"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
die() { printf 'Held: %s\n' "$*" >&2; exit 1; }
source "$ROOT/scripts/suite/env-file-host.sh"
source "$ROOT/scripts/suite/magnus-environment-host.sh"
source "$ROOT/scripts/suite/input-artifacts-host.sh"
source "$ROOT/scripts/suite/initialize-migrations-host.sh"
eval "$(sed -n '/^atomic_json() {/,/^}/p' "$ROOT/scripts/suite/host-runtime.sh")"

plan=$(printf 'b%.0s' {1..64})
removed='["IAM_CORE_URL","IAM_TOKEN_ISSUER","IAM_TOKEN_AUDIENCE","HIVE_ROUTER_ADMIN_URL","HIVE_ROUTER_CA_PATH"]'
names='IAM_CORE_URL|IAM_TOKEN_ISSUER|IAM_TOKEN_AUDIENCE|HIVE_ROUTER_ADMIN_URL|HIVE_ROUTER_CA_PATH'
# What stays: Magnus's own settings, the router aliases Magnus 4 keeps, a comment naming a removed
# setting, and a CRLF line.
kept=$'NODE_ENV=production\nJWT_SECRET=\'obviously-fake-jwt-secret-0123456789abcdef\'\nAPI_SECRET=obviously-fake-api-secret-0123456789abcdef\nOATHWEAVE_ISSUER=https://hive.example.com/api/oathweave\nMAGNUS_ROUTER_URL=https://router.example.com\nHIVE_ROUTER_URL=https://router.example.com\nHIVE_ROUTER_API_KEY=obviously-fake-router-key\n# IAM_CORE_URL=https://old.example.com is only a comment\nMAGNUS_HOME=/data\r\n'
# Every form Compose reads for the removed settings: plain, empty, export, blanks before the name
# and around the =, KEY: VALUE, CRLF, an inline comment, double-quoted with escapes, single-quoted,
# and a key assigned twice. IAM_CORE_URL is empty: a non-empty one is refused, never deleted.
removed_lines=$'IAM_CORE_URL=\nexport IAM_TOKEN_ISSUER="https://identity.example.com/\\"x\\""\n  IAM_TOKEN_AUDIENCE = magnus # the old audience\nIAM_TOKEN_AUDIENCE: magnus-again\r\nHIVE_ROUTER_ADMIN_URL=\'https://router.example.com/admin\'\r\nexport  HIVE_ROUTER_CA_PATH:/config/router-ca.pem\n'
setup() { # DIRECTORY [ENV-FILE-NAME]
  directory=$1; config=$directory/config; env=$config/${2:-magnus.env}
  mkdir -p -m 700 "$config/.initializer" "$(dirname -- "$env")" "$directory/releases/3.17.1"
  { printf '%s' "$kept"; printf '%s' "$removed_lines"; } > "$env"
  printf 'FLEET_GATEWAY_PORT=4310\nIAM_TOKEN_ISSUER=https://identity.example.com\n' > "$config/magnus-gateway.env"
  chmod 600 "$env" "$config/magnus-gateway.env"
  jq -n --arg m "$env" '{schema:1,phase:"complete",files:{($m):"stale"}}' > "$config/.initializer/receipt.json"
  jq -n --arg m "$env" --arg g "$config/magnus-gateway.env" '{services:{magnus:{env_file:[$m]},"magnus-gateway":{env_file:[$g]}}}' > "$directory/candidate.json"
  printf '{"components":{}}\n' > "$directory/manifest.json"
  # The installed release (3.17.1, Magnus 3.7.0) and the one being installed (Magnus 4.0.0).
  printf '{"version":"3.17.1"}\n' > "$directory/receipt.json"
  printf '{"components":{"magnus":{"version":"3.7.0"}}}\n' > "$directory/releases/3.17.1/manifest"
  printf '{"services":{"magnus":{}}}\n' > "$directory/compose.json"
  jq -n --argjson removed "$removed" '{components:{magnus:{version:"4.0.0",upgrade:{minUpgradeFrom:"3.7.0",removedEnvironment:$removed}}}}' > "$directory/manifest.$plan.json"
  pin_deployment_inputs "$directory/candidate.json"
}
repin() { rm "$directory/deployment-inputs.$plan.json"; pin_deployment_inputs "$directory/candidate.json"; }
relink() { ( hive_memory_identity_relink "$directory/candidate.json" "$directory/manifest.json" ) 2> "$directory/relink.log"; }
preflight() { ( hive_magnus_upgrade_preflight "$directory/candidate.json" ) 2> "$directory/preflight.log"; }
sums() { sha256sum "$config/"*.env "$env" "$directory/deployment-inputs.$plan.json" 2>/dev/null; }

# ---- The removal: every form, every other line byte for byte, pinned, reported after the commit. ----
input=$(jq -nc --argjson removed "$removed" '{placements:{magnus:{},"magnus-gateway":{}},magnusRemovedEnvironment:$removed}')
setup "$temporary/upgrade"
preflight || { cat "$directory/preflight.log" >&2; fail 'The preflight refused an environment Magnus 4 starts with'; }
gateway=$(sha256sum "$config/magnus-gateway.env")
relink || { cat "$directory/relink.log" >&2; fail 'The removal of the Magnus 4 settings failed'; }
cmp -s <(printf '%s' "$kept") "$env" || { diff <(printf '%s' "$kept") "$env" >&2; fail 'magnus.env is not exactly its other lines'; }
for name in IAM_CORE_URL IAM_TOKEN_ISSUER IAM_TOKEN_AUDIENCE HIVE_ROUTER_ADMIN_URL HIVE_ROUTER_CA_PATH; do
  ! hive_env_has "$env" "$name" || fail "$name stayed in a form Compose reads"
  grep -q "Magnus settings: $name was removed from $env" "$directory/relink.log" || fail "The removal of $name was not reported"
done
[[ $(hive_env_get "$env" HIVE_ROUTER_URL) == https://router.example.com && $(hive_env_get "$env" MAGNUS_HOME) == /data ]] || fail 'A kept setting no longer reads as before'
[[ $(sha256sum "$config/magnus-gateway.env") == "$gateway" ]] || fail 'The gateway environment changed'
[[ $(stat -c %a "$env") == 600 ]] || fail 'magnus.env lost its mode'
[[ $(jq -r --arg path "$env" '.files[$path]' "$config/.initializer/receipt.json") == "$(sha256sum "$env" | cut -d ' ' -f1)" ]] || fail 'The initializer receipt does not record the new magnus.env'
assert_deployment_inputs "$directory/candidate.json" || fail 'The removal is not pinned for activation'
! grep -q 'identity.example.com\|router-ca\|magnus-again\|obviously-fake' "$directory/relink.log" || fail 'A value was printed'
[[ -z $(find "$config" "$directory" -maxdepth 2 -name '*memory-identity*staged*' -o -maxdepth 1 -name "memory-identity.$plan.json") ]] || fail 'The removal left staged files or its journal'
before=$(sums)
relink || fail 'A repeat of the removal failed'
[[ $(sums) == "$before" && ! -s "$directory/relink.log" ]] || fail 'A repeat of the removal changed or reported something'

# A file without a final newline, and an envFile that is not config/magnus.env.
setup "$temporary/no-newline" magnus/server.env
printf 'HIVE_ROUTER_CA_PATH=/config/router-ca.pem\nLAST_LINE=kept' >> "$env"; repin
relink || { cat "$directory/relink.log" >&2; fail 'The removal from a custom envFile without a final newline failed'; }
cmp -s <(printf '%sLAST_LINE=kept' "$kept") "$env" || { diff <(printf '%sLAST_LINE=kept' "$kept") "$env" >&2; fail 'The lines of a file without a final newline changed'; }
grep -q "HIVE_ROUTER_CA_PATH was removed from $env" "$directory/relink.log" || fail 'The custom envFile was not named'

# A crash after the journal, before the move: nothing is reported yet, and a rerun finishes exactly
# that change.
setup "$temporary/resume"
(
  declare -gA hive_identity_staged=()
  hive_magnus_removed_environment_files "$directory/candidate.json"
  hive_identity_resume() { exit 0; }   # the crash: the journal is written, nothing moved
  hive_identity_commit "$directory/candidate.json" "$directory/memory-identity.$plan.json"
) 2> "$directory/crash.log"
hive_env_has "$env" IAM_TOKEN_ISSUER && [[ -f "$directory/memory-identity.$plan.json" ]] || fail 'The crash fixture did not stop before the move'
! grep -q 'was removed' "$directory/crash.log" || fail 'A removal was reported before it was in place'
relink || { cat "$directory/relink.log" >&2; fail 'The rerun after a crash failed'; }
cmp -s <(printf '%s' "$kept") "$env" || fail 'The rerun did not finish the removal'
assert_deployment_inputs "$directory/candidate.json" || fail 'The finished removal is not pinned'
[[ ! -e "$directory/memory-identity.$plan.json" ]] || fail 'The journal stayed after the rerun'

# An edit since the pin still stops it, and nothing changes.
setup "$temporary/edit"
printf 'EXTRA=1\n' >> "$env"
before=$(sha256sum "$env")
if relink; then fail 'An unpinned edit was accepted with the removal'; fi
grep -q 'Pinned deployment inputs changed' "$directory/relink.log" || fail 'The unpinned edit was not named'
[[ $(sha256sum "$env") == "$before" ]] || fail 'A refused removal changed a file'
! grep -q 'was removed' "$directory/relink.log" || fail 'A refused removal was reported'

# A file with a NUL byte, invalid UTF-8 or a line Compose reads differently is never rewritten.
for case in nul utf8 substitution; do
  setup "$temporary/bad-$case"
  case $case in
    nul) printf 'BROKEN=a\0b\n' >> "$env";;
    utf8) printf 'BROKEN=\xff\xfe\n' >> "$env";;
    substitution) printf 'BROKEN=${HOME}\n' >> "$env";;
  esac
  repin; before=$(sha256sum "$env")
  if preflight; then fail "The preflight accepted a file with a $case problem"; fi
  grep -q 'cannot be read as Docker Compose reads it' "$directory/preflight.log" || { cat "$directory/preflight.log" >&2; fail "The $case refusal does not say why"; }
  if relink; then fail "A file with a $case problem was rewritten"; fi
  [[ $(sha256sum "$env") == "$before" ]] || fail "A file with a $case problem changed"
done

# Nothing to remove, no contract (a release pinning Magnus 3), or Magnus on another host: unchanged.
for case in "$(jq -nc '{placements:{magnus:{}}}')" "$(jq -nc '{placements:{magnus:{}},magnusRemovedEnvironment:[]}')" "$(jq -nc --argjson removed "$removed" '{placements:{hivemem:{}},magnusRemovedEnvironment:$removed}')"; do
  input=$case
  setup "$temporary/kept-$(sha256sum <<< "$case" | cut -c1-8)"
  before=$(sums)
  relink || { cat "$directory/relink.log" >&2; fail "The relink failed for $case"; }
  [[ $(sums) == "$before" ]] || fail "Magnus's environment changed for $case"
done
input=$(jq -nc --argjson removed "$removed" '{placements:{magnus:{}},magnusRemovedEnvironment:$removed}')
setup "$temporary/clean"
printf '%s' "$kept" > "$env"; repin; before=$(sums)
relink || { cat "$directory/relink.log" >&2; fail 'A clean environment failed'; }
[[ $(sums) == "$before" && ! -s "$directory/relink.log" ]] || fail 'A clean environment changed or was reported'
input=$(jq -nc '{placements:{magnus:{}},magnusRemovedEnvironment:["bad-name"]}')
setup "$temporary/bad-name"
if relink; then fail 'An invalid setting name was accepted'; fi
printf 'Passed: the upgrade removes the settings Magnus 4 dropped in every form Compose reads, journaled and pinned, and reports them once in place.\n'

# ---- The preflight before anything stops, for an upgrade and a rollback. ----
input=$(jq -nc --argjson removed "$removed" '{placements:{magnus:{}},magnusRemovedEnvironment:$removed}')
for pinned in 3.7.0 3.7.1 3.9.0 4.0.0 4.1.2; do
  setup "$temporary/floor-$pinned"
  printf '{"components":{"magnus":{"version":"%s"}}}\n' "$pinned" > "$directory/releases/3.17.1/manifest"
  preflight || { cat "$directory/preflight.log" >&2; fail "Magnus $pinned was refused"; }
done
for pinned in 3.6.0 3.1.5 2.10.2 3.7.0-rc.1 garbage ''; do
  setup "$temporary/below-$pinned"
  jq -n --arg v "$pinned" 'if $v=="" then {components:{}} else {components:{magnus:{version:$v}}} end' > "$directory/releases/3.17.1/manifest"
  before=$(sums)
  if preflight; then fail "Magnus '$pinned' passed the 3.7.0 floor"; fi
  grep -qE "moves from Magnus 3.7.0 or later only|could not be identified" "$directory/preflight.log" || { cat "$directory/preflight.log" >&2; fail "The refusal of '$pinned' does not name the floor"; }
  [[ $(sums) == "$before" ]] || fail "The refused preflight for '$pinned' changed something"
done
# What Magnus 4 starts with: no IAM_CORE_URL, an OATHWEAVE_ISSUER, a distinct JWT_SECRET of 32+.
check_env() { # SED-EXPRESSION EXPECTED-REFUSAL
  setup "$temporary/env-$(sha256sum <<< "$1" | cut -c1-8)"
  sed -i "$1" "$env"; repin
  if preflight; then fail "The preflight accepted: $1"; fi
  grep -q "$2" "$directory/preflight.log" || { cat "$directory/preflight.log" >&2; fail "The refusal of '$1' does not say: $2"; }
  ! grep -q 'obviously-fake\|identity.example.com' "$directory/preflight.log" || fail 'A value was printed'
}
check_env 's|^IAM_CORE_URL=$|export IAM_CORE_URL = https://identity.example.com|' 'IAM_CORE_URL is set'
check_env 's|^IAM_CORE_URL=$|IAM_CORE_URL: "https://identity.example.com"|' 'IAM_CORE_URL is set'
check_env '/^OATHWEAVE_ISSUER=/d' 'OATHWEAVE_ISSUER is not set'
check_env 's|^OATHWEAVE_ISSUER=.*|OATHWEAVE_ISSUER=""|' 'OATHWEAVE_ISSUER is not set'
check_env "/^JWT_SECRET=/d" 'always requires a JWT_SECRET of at least 32 characters'
check_env "s|^JWT_SECRET=.*|JWT_SECRET=too-short-fake|" 'always requires a JWT_SECRET of at least 32 characters'
check_env "s|^JWT_SECRET=.*|JWT_SECRET=obviously-fake-api-secret-0123456789abcdef|" 'has the value of another Magnus secret'
# The last assignment wins, as for Compose: a later valid JWT_SECRET passes.
setup "$temporary/env-last"
printf "export JWT_SECRET = \"obviously-fake-jwt-secret-later-0123456789\" # rotated\n" >> "$env"; repin
preflight || { cat "$directory/preflight.log" >&2; fail 'A later valid JWT_SECRET was refused'; }
# A rollback into a Magnus 4 release checks the same; a rollback into one without the contract, a
# fresh installation, Magnus added by this change or Magnus on another host checks nothing.
setup "$temporary/rollback-below"
printf '{"components":{"magnus":{"version":"3.6.0"}}}\n' > "$directory/releases/3.17.1/manifest"
if preflight; then fail 'A rollback into Magnus 4 from Magnus 3.6.0 passed'; fi
setup "$temporary/rollback-old"
printf '{"components":{"magnus":{"version":"3.7.0"}}}\n' > "$directory/manifest.$plan.json"
printf '{"components":{"magnus":{"version":"4.0.0"}}}\n' > "$directory/releases/3.17.1/manifest"
sed -i '/^JWT_SECRET=/d' "$env"
preflight || { cat "$directory/preflight.log" >&2; fail 'A rollback to a Magnus 3 release was checked against the contract'; }
for change in 'rm "$directory/receipt.json"' 'printf "{\"services\":{}}\n" > "$directory/compose.json"' 'input={"placements":{"hivemem":{}}}'; do
  setup "$temporary/skip-$(sha256sum <<< "$change" | cut -c1-8)"
  sed -i '/^JWT_SECRET=/d' "$env"
  eval "$change"
  preflight || { cat "$directory/preflight.log" >&2; fail "The preflight checked a Magnus it must not: $change"; }
  input=$(jq -nc --argjson removed "$removed" '{placements:{magnus:{}},magnusRemovedEnvironment:$removed}')
done
# Without its helper file in the bundle, a contract release refuses instead of skipping the check.
setup "$temporary/no-helper"
if ( unset -f hive_magnus_environment_state; hive_magnus_upgrade_preflight "$directory/candidate.json" ) 2> "$directory/preflight.log"; then fail 'A bundle without the Magnus environment check passed'; fi
grep -q 'lacks the Magnus environment check' "$directory/preflight.log" || fail 'The missing helper was not named'
printf 'Passed: the Magnus host refuses, before anything stops, a Magnus or an environment that Magnus 4 cannot start from.\n'

# ---- Wiring: the controller sends the names, the lifecycle runs both steps and transports the file. ----
source "$ROOT/scripts/suite/controller.sh"
HIVE_MANIFEST=$temporary/release.json
jq -n --argjson removed "$removed" '{components:{magnus:{version:"4.0.0",upgrade:{minUpgradeFrom:"3.7.0",removedEnvironment:$removed}}}}' > "$HIVE_MANIFEST"
[[ $(hive_magnus_removed_environment) == "$(jq -c . <<< "$removed")" ]] || fail 'The controller did not read the removed settings'
jq -n '{components:{magnus:{version:"3.7.0"}}}' > "$HIVE_MANIFEST"
[[ $(hive_magnus_removed_environment) == '[]' ]] || fail 'A Magnus 3 release named removed settings'
[[ $(HIVE_MANIFEST='' hive_magnus_removed_environment) == '[]' ]] || fail 'A run without a release named removed settings'
grep -q 'magnusRemovedEnvironment:\$magnusRemovedEnvironment' "$ROOT/scripts/suite/host-request.jq" || fail 'The removed settings are not transported'
grep -q '^  hive_magnus_removed_environment_files "\$@"$' "$ROOT/scripts/suite/initialize-migrations-host.sh" || fail 'The upgrade does not remove the settings'
grep -q 'operation" == upgrade || "\$operation" == rollback ]] && declare -F hive_magnus_upgrade_preflight' "$ROOT/scripts/suite/host-runtime.sh" || fail 'The compatibility step does not run the Magnus preflight'
grep -q 'magnus-environment-host.sh env-file-host.sh initialize-migrations-host.sh' "$ROOT/scripts/suite/lifecycle.sh" || fail 'The lifecycle bundle lacks the Magnus environment check'
grep -q 'scripts/suite/magnus-environment-host.sh' <(hive_runtime_files) || fail 'magnus-environment-host.sh is not a controller runtime file'
# The removal runs only in an upgrade's migrate step: a rollback or a restore never rewrites the file.
[[ $(grep -c 'hive_memory_identity_relink "\$directory/candidate.\$plan.json" "\$manifest"' "$ROOT/scripts/suite/host-runtime.sh") == 1 ]] &&
  grep -B4 'hive_memory_identity_relink "\$directory/candidate.\$plan.json" "\$manifest"' "$ROOT/scripts/suite/host-runtime.sh" | grep -qF '.operation <<< "$input") == upgrade' || fail 'The removal is not limited to an upgrade'
printf 'Magnus environment tests passed\n'
