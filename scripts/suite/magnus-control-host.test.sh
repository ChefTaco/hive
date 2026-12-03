#!/usr/bin/env bash
# MAGNUS_CONTROL_HOST_NODES on an installation whose Magnus the suite already runs: an upgrade (its
# migrate step, after the pre-change backup) names the node Magnus itself runs on, on the Magnus
# host, staged, journaled, moved and pinned like the other identity changes. Only where the
# controller knows the name (magnusControlHostNodes) and while the setting is absent: a value
# already there is the operator's and is kept, and a repeat changes nothing. No containers are
# started.
set -Eeuo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
temporary=$(mktemp -d)
trap 'rm -rf -- "$temporary"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
die() { printf 'Held: %s\n' "$*" >&2; exit 1; }
source "$ROOT/scripts/suite/input-artifacts-host.sh"
source "$ROOT/scripts/suite/env-file-host.sh"
source "$ROOT/scripts/suite/initialize-migrations-host.sh"
eval "$(sed -n '/^tree_lines() {/,/^}/p;/^tree_digest() {/p;/^atomic_json() {/,/^}/p' "$ROOT/scripts/suite/host-runtime.sh")"
value() { sed -n "s/^$2=//p" "$1" | tail -1 | sed "s/^'\(.*\)'$/\1/"; }

plan=$(printf 'd%.0s' {1..64}) installation=example-suite
directory="$temporary/host"; config="$directory/config"; magnus="$config/magnus.env"
setup() { # [LINES BEFORE THE LAST SETTING]
  rm -rf -- "$directory"; mkdir -p -m 700 "$config/.initializer"
  printf "MAGNUS_HOME=/data\nOATHWEAVE_ISSUER='https://console.example.com/api/oathweave'\n%sCONTROL_API_PORT=4000\n" "${1:-}" > "$magnus"
  printf "JWT_ISSUER='fake-native-issuer'\n" > "$config/oathweave.env"
  chmod 600 "$config/"*.env
  jq -n --arg c "$config" '{services:{magnus:{env_file:[($c+"/magnus.env")]},oathweave:{env_file:[($c+"/oathweave.env")]}}}' > "$directory/candidate.json"
  cp "$directory/candidate.json" "$directory/compose.json"
  jq -n --arg c "$config" '{schema:1,phase:"complete",files:{($c+"/magnus.env"):"stale",($c+"/oathweave.env"):"stale"}}' > "$config/.initializer/receipt.json"
  pin_deployment_inputs "$directory/candidate.json"
}
# What the controller sends: the node's name where it knows it, and whether this host runs Magnus.
request() { input=$(jq -nc --arg installation "$installation" --argjson nodes "$1" --argjson here "${2:-true}" '{installation:$installation,operation:"upgrade",placements:(if $here then {magnus:{},oathweave:{}} else {oathweave:{}} end)}+(if $nodes!=null then {magnusControlHostNodes:$nodes} else {} end)'); }
upgrade() { (hive_memory_identity_relink "$directory/candidate.json" "$temporary/manifest.json") 2> "$temporary/log"; }
pinned() { [[ $(deployment_inputs_digest "$directory/candidate.json") == "$(jq -r .sha256 "$directory/deployment-inputs.$plan.json")" ]]; }
recorded() { jq -e --arg path "$magnus" --arg sha "$(sha256sum "$magnus" | cut -d ' ' -f1)" '.files[$path]==$sha' "$config/.initializer/receipt.json" >/dev/null; }
sums() { sha256sum "$config/"*.env "$directory/deployment-inputs.$plan.json" "$config/.initializer/receipt.json"; }
clean() { [[ ! -e "$directory/memory-identity.$plan.json" && -z $(find "$config" -name '*.memory-identity-staged*') ]]; }

# A Magnus without the setting gets exactly the node's name, as one new line; nothing else changes.
setup; request '["console.example.com"]'
upgrade || { cat "$temporary/log" >&2; fail 'The upgrade failed'; }
[[ $(value "$magnus" MAGNUS_CONTROL_HOST_NODES) == console.example.com ]] || { cat "$magnus" >&2; fail 'Magnus was not told which node is its own host'; }
[[ $(grep -c '^MAGNUS_CONTROL_HOST_NODES=' "$magnus") == 1 && $(grep -c '' "$magnus") == 4 ]] || fail 'The setting is not one new line'
grep -qxF 'MAGNUS_HOME=/data' "$magnus" && grep -qxF "OATHWEAVE_ISSUER='https://console.example.com/api/oathweave'" "$magnus" && grep -qxF 'CONTROL_API_PORT=4000' "$magnus" || fail 'Another Magnus setting changed'
[[ $(stat -c %a "$magnus") == 600 ]] || fail 'magnus.env lost its mode'
pinned && recorded && clean || fail 'The change was not pinned and recorded, or staged files were left'
grep -q 'now names console.example.com in MAGNUS_CONTROL_HOST_NODES' "$temporary/log" || fail 'The change was not reported'
# A repeat, and the next upgrade, change nothing.
before=$(sums)
upgrade || fail 'A repeat failed'
[[ $(sums) == "$before" ]] && ! grep -q 'Magnus control host' "$temporary/log" || fail 'A repeat changed or reported something'

# A value the operator set is kept as it is: one that names the node (in any case, among others)
# silently, and one that does not, or an empty one, with a note.
for kept in "MAGNUS_CONTROL_HOST_NODES='node-1,Console.Example.COM'" 'MAGNUS_CONTROL_HOST_NODES=console.example.com'; do
  setup "$kept
"; request '["console.example.com"]'; before=$(sums)
  upgrade || fail "The upgrade failed beside $kept"
  [[ $(sums) == "$before" ]] && ! grep -q 'Magnus control host' "$temporary/log" || { cat "$temporary/log" >&2; fail "A setting that names the node was changed or reported: $kept"; }
done
for kept in "MAGNUS_CONTROL_HOST_NODES='node-1,other.example.com'" 'MAGNUS_CONTROL_HOST_NODES=' 'MAGNUS_CONTROL_HOST_NODES=console.example.com.example.net'; do
  setup "$kept
"; request '["console.example.com"]'; before=$(sums)
  upgrade || fail "The upgrade failed beside $kept"
  [[ $(sums) == "$before" ]] || fail "The operator's setting was overwritten: $kept"
  grep -q 'was kept; it does not name console.example.com' "$temporary/log" || { cat "$temporary/log" >&2; fail "A kept setting that does not name the node was not reported: $kept"; }
done

# Not where the controller does not know the name (a Magnus on another host, an earlier Magnus:
# no field, or an empty list), and not on a host that does not run Magnus.
for case in 'null true' '[] true' '["console.example.com"] false'; do
  read -r nodes here <<< "$case"
  setup; request "$nodes" "$here"; before=$(sums)
  upgrade || fail "The upgrade failed for $case"
  [[ $(sums) == "$before" ]] && ! grep -q '^MAGNUS_CONTROL_HOST_NODES=' "$magnus" || fail "The setting was written for nodes=$nodes, Magnus here=$here"
done

# A name that is no host name, and an input edited since the pin, stop the step with nothing changed.
for bad in '["console.example.com,*"]' '["Console.Example.com"]' '["a b"]'; do
  setup; request "$bad"; before=$(sums)
  if upgrade; then fail "An invalid node name was written: $bad"; fi
  grep -q 'A control host node name is invalid' "$temporary/log" && [[ $(sums) == "$before" ]] && clean || { cat "$temporary/log" >&2; fail "The refusal of $bad changed something"; }
done
setup; request '["console.example.com"]'; printf 'EXTRA=1\n' >> "$magnus"; before=$(sha256sum "$magnus")
if upgrade; then fail 'A changed pinned input was overwritten'; fi
[[ $(sha256sum "$magnus") == "$before" ]] || fail 'The refused step changed magnus.env'

# Neither path writes a deprecated compatibility setting, and nothing in the controller names one.
! grep -rn 'MAGNUS_ARDENT_ACTING_SUBJECT_HEADER\|IAM_LEGACY_ROUTER_OPERATOR_HEADER' "$ROOT/hive.sh" "$ROOT/scripts" --include='*.sh' --include='*.jq' --include='*.mjs' | grep -v '\.test\.' | grep -q . || fail 'The controller names a deprecated compatibility setting'

# Wired into the upgrade's migrate step, transported, read before anything stops, and written by
# fresh setup from the same field.
grep -q '^  hive_magnus_control_host_stage "\$1"$' <(sed -n '/^hive_memory_identity_relink() {/,/^}/p' "$ROOT/scripts/suite/initialize-migrations-host.sh") &&
  grep -q '{magnusControlHostNodes:\[\$name\]}' "$ROOT/scripts/suite/host-request.jq" &&
  grep -q 'magnus:{MAGNUS_CONTROL_HOST_NODES:"string"}' <(sed -n '/^hive_env_preflight_keys() {/,/^}/p' "$ROOT/scripts/suite/initialize-migrations-host.sh") &&
  grep -q 'line MAGNUS_CONTROL_HOST_NODES "$(jq -r '"'"'.magnusControlHostNodes|join(",")'"'"' <<< "$input")"' "$ROOT/scripts/suite/initialize-full-host.sh" || fail 'The setting is not wired on both paths'
printf 'magnus-control-host: ok\n'
