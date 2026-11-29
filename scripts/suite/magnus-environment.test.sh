#!/usr/bin/env bash
# An upgrade into a release whose Magnus removed settings (Magnus 4.0.0: magnusRemovedEnvironment,
# from the signed manifest's upgrade contract) takes them out of Magnus's environment in its migrate
# step, after the pre-change backup: staged, journaled and pinned with the upgrade's other
# configuration changes, every other line byte for byte. No containers are started.
set -Eeuo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
temporary=$(mktemp -d)
trap 'rm -rf -- "$temporary"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
die() { printf 'Held: %s\n' "$*" >&2; exit 1; }
source "$ROOT/scripts/suite/input-artifacts-host.sh"
source "$ROOT/scripts/suite/initialize-migrations-host.sh"
eval "$(sed -n '/^atomic_json() {/,/^}/p' "$ROOT/scripts/suite/host-runtime.sh")"

plan=$(printf 'b%.0s' {1..64})
removed='["IAM_CORE_URL","IAM_TOKEN_ISSUER","IAM_TOKEN_AUDIENCE","HIVE_ROUTER_ADMIN_URL","HIVE_ROUTER_CA_PATH"]'
kept=$'NODE_ENV=production\nJWT_SECRET=\'obviously-fake-jwt-secret-0123456789abcdef\'\nOATHWEAVE_ISSUER=https://hive.example.com/api/oathweave\nMAGNUS_ROUTER_URL=https://router.example.com\nHIVE_ROUTER_URL=https://router.example.com\nHIVE_ROUTER_API_KEY=obviously-fake-router-key\n# IAM_CORE_URL=https://old.example.com is only a comment\n'
setup() { # DIRECTORY
  directory=$1; config=$directory/config
  mkdir -p -m 700 "$config/.initializer"
  { printf '%s' "$kept"
    printf 'IAM_CORE_URL=https://identity.example.com\nIAM_TOKEN_ISSUER="https://identity.example.com"\nIAM_TOKEN_AUDIENCE=magnus\nIAM_TOKEN_AUDIENCE=magnus-again\nHIVE_ROUTER_ADMIN_URL=\nHIVE_ROUTER_CA_PATH=/config/router-ca.pem\n'
  } > "$config/magnus.env"
  printf 'FLEET_GATEWAY_PORT=4310\nIAM_TOKEN_ISSUER=https://identity.example.com\n' > "$config/magnus-gateway.env"
  chmod 600 "$config/"*.env
  jq -n --arg m "$config/magnus.env" '{schema:1,phase:"complete",files:{($m):"stale"}}' > "$config/.initializer/receipt.json"
  jq -n --arg m "$config/magnus.env" --arg g "$config/magnus-gateway.env" '{services:{magnus:{env_file:[$m]},"magnus-gateway":{env_file:[$g]}}}' > "$directory/candidate.json"
  printf '{"components":{}}\n' > "$directory/manifest.json"
  pin_deployment_inputs "$directory/candidate.json"
}
relink() { ( hive_memory_identity_relink "$directory/candidate.json" "$directory/manifest.json" ) 2> "$directory/relink.log"; }

input=$(jq -nc --argjson removed "$removed" '{placements:{magnus:{},"magnus-gateway":{}},magnusRemovedEnvironment:$removed}')
setup "$temporary/upgrade"
gateway=$(sha256sum "$config/magnus-gateway.env")
relink || { cat "$directory/relink.log" >&2; fail 'The removal of the Magnus 4 settings failed'; }
[[ $(cat "$config/magnus.env") == "$(printf '%s' "$kept")" ]] || { diff <(printf '%s' "$kept") "$config/magnus.env" >&2; fail 'magnus.env is not exactly its other lines'; }
! grep -qE '^(IAM_CORE_URL|IAM_TOKEN_ISSUER|IAM_TOKEN_AUDIENCE|HIVE_ROUTER_ADMIN_URL|HIVE_ROUTER_CA_PATH)=' "$config/magnus.env" || fail 'A removed setting stayed'
[[ $(sha256sum "$config/magnus-gateway.env") == "$gateway" ]] || fail 'The gateway environment changed'
[[ $(stat -c %a "$config/magnus.env") == 600 ]] || fail 'magnus.env lost its mode'
[[ $(jq -r --arg path "$config/magnus.env" '.files[$path]' "$config/.initializer/receipt.json") == "$(sha256sum "$config/magnus.env" | cut -d ' ' -f1)" ]] || fail 'The initializer receipt does not record the new magnus.env'
assert_deployment_inputs "$directory/candidate.json" || fail 'The removal is not pinned for activation'
for name in IAM_CORE_URL IAM_TOKEN_ISSUER IAM_TOKEN_AUDIENCE HIVE_ROUTER_ADMIN_URL HIVE_ROUTER_CA_PATH; do
  grep -q "Magnus settings: $name was removed from $config/magnus.env" "$directory/relink.log" || fail "The removal of $name was not reported"
done
! grep -q 'identity.example.com\|router-ca' "$directory/relink.log" || fail 'A removed value was printed'
[[ -z $(find "$config" "$directory" -maxdepth 1 -name '*memory-identity*staged*' -o -maxdepth 1 -name "memory-identity.$plan.json") ]] || fail 'The removal left staged files or its journal'
sums=$(sha256sum "$config/"*.env "$directory/deployment-inputs.$plan.json")
relink || fail 'A repeat of the removal failed'
[[ $(sha256sum "$config/"*.env "$directory/deployment-inputs.$plan.json") == "$sums" ]] || fail 'A repeat of the removal changed something'

# A crash after the journal, before the move: a rerun finishes exactly that change.
setup "$temporary/resume"
declare -gA hive_identity_staged=()
hive_magnus_removed_environment_files "$directory/candidate.json" 2> /dev/null
hive_identity_commit() { # stops after journaling, as a crash would
  local candidate=$1 journal=$2 before after file files='[]'
  before=$(jq -er .sha256 "$directory/deployment-inputs.$plan.json")
  HIVE_INPUT_OVERRIDES=()
  for file in "${!hive_identity_staged[@]}"; do
    HIVE_INPUT_OVERRIDES[$file]=${hive_identity_staged[$file]}
    files=$(jq -c --arg path "$file" --arg staged "${hive_identity_staged[$file]}" --arg original "$(sha256sum -- "$file" | cut -d ' ' -f1)" --arg sha "$(sha256sum -- "${hive_identity_staged[$file]}" | cut -d ' ' -f1)" '.+[{path:$path,staged:$staged,original:$original,sha256:$sha}]' <<< "$files")
  done
  after=$(deployment_inputs_digest "$candidate"); HIVE_INPUT_OVERRIDES=()
  jq -n --arg plan "$plan" --arg before "$before" --arg after "$after" --argjson files "$files" '{schema:1,plan:$plan,before:$before,after:$after,files:$files}' | atomic_json "$journal"
}
hive_identity_commit "$directory/candidate.json" "$directory/memory-identity.$plan.json"
grep -q '^IAM_CORE_URL=' "$config/magnus.env" && [[ -f "$directory/memory-identity.$plan.json" ]] || fail 'The crash fixture did not stop before the move'
source "$ROOT/scripts/suite/initialize-migrations-host.sh"
relink || { cat "$directory/relink.log" >&2; fail 'The rerun after a crash failed'; }
! grep -q '^IAM_CORE_URL=' "$config/magnus.env" && grep -q '^MAGNUS_ROUTER_URL=' "$config/magnus.env" || fail 'The rerun did not finish the removal'
assert_deployment_inputs "$directory/candidate.json" || fail 'The finished removal is not pinned'
[[ ! -e "$directory/memory-identity.$plan.json" ]] || fail 'The journal stayed after the rerun'

# An edit since the pin still stops it, and nothing changes.
setup "$temporary/edit"
printf 'EXTRA=1\n' >> "$config/magnus.env"
sums=$(sha256sum "$config/"*.env)
if relink; then fail 'An unpinned edit was accepted with the removal'; fi
grep -q 'Pinned deployment inputs changed' "$directory/relink.log" || fail 'The unpinned edit was not named'
[[ $(sha256sum "$config/"*.env) == "$sums" ]] || fail 'A refused removal changed a file'

# Nothing to remove, no contract (a release pinning Magnus 3), or Magnus on another host: unchanged.
for case in "$(jq -nc '{placements:{magnus:{}}}')" "$(jq -nc '{placements:{magnus:{}},magnusRemovedEnvironment:[]}')" "$(jq -nc --argjson removed "$removed" '{placements:{hivemem:{}},magnusRemovedEnvironment:$removed}')"; do
  input=$case
  setup "$temporary/kept-$(sha256sum <<< "$case" | cut -c1-8)"
  sums=$(sha256sum "$config/"*.env "$directory/deployment-inputs.$plan.json")
  relink || { cat "$directory/relink.log" >&2; fail "The relink failed for $case"; }
  [[ $(sha256sum "$config/"*.env "$directory/deployment-inputs.$plan.json") == "$sums" ]] || fail "Magnus's environment changed for $case"
done
input=$(jq -nc --argjson removed "$removed" '{placements:{magnus:{}},magnusRemovedEnvironment:$removed}')
setup "$temporary/clean"
printf '%s' "$kept" > "$config/magnus.env"; rm "$directory/deployment-inputs.$plan.json"; pin_deployment_inputs "$directory/candidate.json"
sums=$(sha256sum "$config/"*.env "$directory/deployment-inputs.$plan.json")
relink || { cat "$directory/relink.log" >&2; fail 'A clean environment failed'; }
[[ $(sha256sum "$config/"*.env "$directory/deployment-inputs.$plan.json") == "$sums" && ! -s "$directory/relink.log" ]] || fail 'A clean environment changed or was reported'
input=$(jq -nc '{placements:{magnus:{}},magnusRemovedEnvironment:["bad-name"]}')
setup "$temporary/bad"
printf 'bad-name=1\n' >> "$config/magnus.env"; rm "$directory/deployment-inputs.$plan.json"; pin_deployment_inputs "$directory/candidate.json"
if relink; then fail 'An invalid setting name was accepted'; fi

# ---- The controller sends the names from the signed manifest, and the upgrade runs the removal. ----
source "$ROOT/scripts/suite/controller.sh"
HIVE_MANIFEST=$temporary/release.json
jq -n --argjson removed "$removed" '{components:{magnus:{version:"4.0.0",upgrade:{minUpgradeFrom:"3.7.0",removedEnvironment:$removed}}}}' > "$HIVE_MANIFEST"
[[ $(hive_magnus_removed_environment) == "$(jq -c . <<< "$removed")" ]] || fail 'The controller did not read the removed settings'
jq -n '{components:{magnus:{version:"3.7.0"}}}' > "$HIVE_MANIFEST"
[[ $(hive_magnus_removed_environment) == '[]' ]] || fail 'A Magnus 3 release named removed settings'
[[ $(HIVE_MANIFEST='' hive_magnus_removed_environment) == '[]' ]] || fail 'A run without a release named removed settings'
grep -q 'magnusRemovedEnvironment:\$magnusRemovedEnvironment' "$ROOT/scripts/suite/host-request.jq" || fail 'The removed settings are not transported'
grep -q '^  hive_magnus_removed_environment_files "\$@"$' "$ROOT/scripts/suite/initialize-migrations-host.sh" || fail 'The upgrade does not remove the settings'
printf 'Magnus environment tests passed\n'
