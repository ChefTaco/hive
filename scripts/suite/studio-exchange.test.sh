#!/usr/bin/env bash
# Ardent Project Studio's Oathweave token-exchange policy on an installation that already runs
# Studio: an upgrade (its migrate step, after the pre-change backup) merges the entry of Studio's
# Magnus client into IAM_TOKEN_EXCHANGE_POLICIES on the host that runs Oathweave, staged, journaled,
# moved and pinned like the other identity changes. Only where the controller says so
# (studioTokenExchange) and for the client the suite declared; entries of other clients and an
# entry written by hand stay as they are, and a repeat changes nothing. The entry is the one fresh
# setup writes. No containers are started.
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

plan=$(printf 'c%.0s' {1..64}) installation=example-suite
directory="$temporary/host"; config="$directory/config"; oath="$config/oathweave.env"
machine='{"ardentstudio-magnus":{"audience":"magnus","permissions":["magnus:ardent"],"lifetimeSeconds":300,"rotationOwner":"hive-suite","issuer":"browser"},"ardentstudio-hivemem":{"audience":"hivemem","permissions":["hivemem:workspaces:write","hivemem:memories:write"],"lifetimeSeconds":300,"rotationOwner":"hive-suite"}}'
wanted='{"ardentstudio-magnus":{"subjectAudiences":["ardentstudio"],"audiences":{"magnus":{"permissions":["magnus:view","magnus:operate","magnus:admin"],"lifetimeSeconds":120}}}}'
own='{"fake-portal":{"subjectAudiences":["fake-portal"],"audiences":{"fake-archive":{"permissions":["fake-archive:read"],"lifetimeSeconds":60}}}}'
setup() { # [LINES BETWEEN THE MACHINE CLIENTS AND THE LAST SETTING] [MACHINE CLIENT POLICIES]
  rm -rf -- "$directory"; mkdir -p -m 700 "$config/.initializer"
  printf "JWT_ISSUER='fake-native-issuer'\nIAM_MACHINE_CLIENT_POLICIES='%s'\n%sIAM_PUBLIC_URL='https://oathweave:4200'\n" "${2:-$machine}" "${1:-}" > "$oath"
  printf 'ARDENT_STUDIO_PORT=8097\n' > "$config/ardentstudio.env"
  chmod 600 "$config/"*.env
  jq -n --arg c "$config" '{services:{oathweave:{env_file:[($c+"/oathweave.env")]},ardentstudio:{env_file:[($c+"/ardentstudio.env")]}}}' > "$directory/candidate.json"
  cp "$directory/candidate.json" "$directory/compose.json"
  jq -n --arg c "$config" '{schema:1,phase:"complete",files:{($c+"/oathweave.env"):"stale",($c+"/ardentstudio.env"):"stale"}}' > "$config/.initializer/receipt.json"
  pin_deployment_inputs "$directory/candidate.json"
}
# What the controller sends: the flag, and whether this host runs Oathweave.
request() { input=$(jq -nc --arg installation "$installation" --argjson want "$1" --argjson here "${2:-true}" '{installation:$installation,operation:"upgrade",placements:(if $here then {oathweave:{},ardentstudio:{}} else {ardentstudio:{}} end)}+(if $want then {studioTokenExchange:true} else {} end)'); }
upgrade() { (hive_memory_identity_relink "$directory/candidate.json" "$temporary/manifest.json") 2> "$temporary/log"; }
pinned() { [[ $(deployment_inputs_digest "$directory/candidate.json") == "$(jq -r .sha256 "$directory/deployment-inputs.$plan.json")" ]]; }
recorded() { jq -e --arg path "$oath" --arg sha "$(sha256sum "$oath" | cut -d ' ' -f1)" '.files[$path]==$sha' "$config/.initializer/receipt.json" >/dev/null; }
sums() { sha256sum "$config/"*.env "$directory/deployment-inputs.$plan.json" "$config/.initializer/receipt.json"; }
clean() { [[ ! -e "$directory/memory-identity.$plan.json" && -z $(find "$config" -name '*.memory-identity-staged*') ]]; }

# An installation that runs Studio and has no policy yet gets exactly the entry, and nothing else changes.
setup; request true
upgrade || { cat "$temporary/log" >&2; fail 'The upgrade failed'; }
[[ $(value "$oath" IAM_TOKEN_EXCHANGE_POLICIES) == "$wanted" ]] || { cat "$oath" >&2; fail 'Oathweave did not get the Studio token-exchange entry'; }
[[ $(grep -c '^IAM_TOKEN_EXCHANGE_POLICIES=' "$oath") == 1 && $(grep -c '' "$oath") == 4 ]] || fail 'The setting is not one new line'
grep -qxF "JWT_ISSUER='fake-native-issuer'" "$oath" && grep -qxF "IAM_MACHINE_CLIENT_POLICIES='$machine'" "$oath" && grep -qxF "IAM_PUBLIC_URL='https://oathweave:4200'" "$oath" || fail 'Another Oathweave setting changed'
[[ $(stat -c %a "$oath") == 600 ]] || fail 'oathweave.env lost its mode'
pinned && recorded && clean || fail 'The change was not pinned and recorded, or staged files were left'
grep -q 'now has the ardentstudio-magnus entry of IAM_TOKEN_EXCHANGE_POLICIES' "$temporary/log" || fail 'The change was not reported'
# The value says nothing a delegated token must not carry: the three role permissions, no terminal.
value "$oath" IAM_TOKEN_EXCHANGE_POLICIES | jq -e '."ardentstudio-magnus".audiences|keys==["magnus"] and (.magnus.permissions|index("magnus:terminal")|not)' >/dev/null || fail 'The entry grants more than the reviewed permissions'
# A repeat, and the next upgrade, change nothing.
before=$(sums)
upgrade || fail 'A repeat failed'
[[ $(sums) == "$before" ]] && ! grep -q 'Studio token exchange' "$temporary/log" || fail 'A repeat changed or reported something'

# Policies of other clients stay, byte for byte in meaning, and the line stays where it is.
setup "IAM_TOKEN_EXCHANGE_POLICIES='$own'
"; request true
upgrade || { cat "$temporary/log" >&2; fail 'The upgrade beside another policy failed'; }
value "$oath" IAM_TOKEN_EXCHANGE_POLICIES | jq -e --argjson own "$own" --argjson wanted "$wanted" '.==($own+$wanted)' >/dev/null || fail 'A policy of another client was lost or changed'
[[ $(grep -c '^IAM_TOKEN_EXCHANGE_POLICIES=' "$oath") == 1 && $(sed -n 3p "$oath") == IAM_TOKEN_EXCHANGE_POLICIES=* && $(sed -n 4p "$oath") == "IAM_PUBLIC_URL='https://oathweave:4200'" ]] || { cat "$oath" >&2; fail 'The policy line moved or was duplicated'; }
pinned && recorded && clean || fail 'The merged file was not pinned and recorded'

# The entry already there, as fresh setup or add wrote it: nothing changes.
setup "IAM_TOKEN_EXCHANGE_POLICIES='$(jq -c --argjson own "$own" '$own + .' <<< "$wanted")'
"; request true
before=$(sums)
upgrade || fail 'The upgrade with the entry in place failed'
[[ $(sums) == "$before" ]] && ! grep -q 'Studio token exchange' "$temporary/log" || fail 'An entry already in place was rewritten or reported'
# An entry under Studio's client that differs was written by hand: kept, and said so.
hand=$(jq -c '."ardentstudio-magnus".audiences.magnus.permissions=["magnus:view"]' <<< "$wanted")
setup "IAM_TOKEN_EXCHANGE_POLICIES='$hand'
"; request true
before=$(sums)
upgrade || fail 'The upgrade with a hand-written entry failed'
[[ $(sums) == "$before" ]] || fail 'A hand-written Studio entry was overwritten'
grep -q 'differs from the one Hive writes and was kept' "$temporary/log" || fail 'The kept hand-written entry was not reported'

# Not where the controller does not say so: a suite Magnus that would take an exchanged token for a
# sign-in, or an installation without Studio (no flag); Oathweave on another host; and a Studio
# client this suite did not declare.
for case in 'false true' 'true false'; do
  read -r want here <<< "$case"
  setup; request "$want" "$here"; before=$(sums)
  upgrade || fail "The upgrade failed for $case"
  [[ $(sums) == "$before" ]] && ! grep -q '^IAM_TOKEN_EXCHANGE_POLICIES=' "$oath" || fail "A policy was written for flag=$want, Oathweave here=$here"
done
setup '' '{"ardentstudio-hivemem":{"audience":"hivemem","permissions":["hivemem:memories:write"],"lifetimeSeconds":300,"rotationOwner":"hive-suite"}}'; request true; before=$(sums)
upgrade || fail 'The upgrade without a declared Studio Magnus client failed'
[[ $(sums) == "$before" ]] || fail 'A policy was written for a client the suite did not declare'
setup "IAM_MACHINE_CLIENT_POLICIES=
"; request true; before=$(sums)
upgrade || fail 'The upgrade without machine clients failed'
[[ $(sums) == "$before" ]] || fail 'A policy was written without machine client policies'

# A value that is no JSON object, and an input edited since the pin, stop the step with nothing changed.
setup "IAM_TOKEN_EXCHANGE_POLICIES='[]'
"; request true; before=$(sums)
if upgrade; then fail 'A policy setting that is no object was rewritten'; fi
grep -q 'is not a JSON object; fix it by hand first' "$temporary/log" && [[ $(sums) == "$before" ]] && clean || { cat "$temporary/log" >&2; fail 'The refusal changed something or does not say what to fix'; }
setup; request true; printf 'EXTRA=1\n' >> "$oath"; before=$(sha256sum "$oath")
if upgrade; then fail 'A changed pinned input was overwritten'; fi
[[ $(sha256sum "$oath") == "$before" ]] || fail 'The refused step changed oathweave.env'

# One entry, written in two files that never travel together: fresh setup and add
# (initialize-full-host.sh), and the upgrade. Both only where the controller says so.
(
  source "$ROOT/scripts/suite/initialize-full-host.sh"
  input='{"studioTokenExchange":true}'
  [[ $(hive_full_exchange_policies ardentstudio | jq -cS .) == "$(hive_studio_exchange_policy | jq -cS .)" && $(hive_studio_exchange_policy | jq -cS .) == "$(jq -cS . <<< "$wanted")" ]] || fail 'Fresh setup and the upgrade write different Studio entries'
  input='{}'
  [[ $(hive_full_exchange_policies ardentstudio) == '{}' && $(hive_full_exchange_policies magnus) == '{}' ]] || fail 'Fresh setup writes a policy without the controller saying so'
) || exit 1

# Wired into the upgrade's migrate step, transported, and read before anything stops.
grep -q '^  hive_studio_exchange_stage "\$1"$' <(sed -n '/^hive_memory_identity_relink() {/,/^}/p' "$ROOT/scripts/suite/initialize-migrations-host.sh") &&
  grep -q 'studioTokenExchange:true' "$ROOT/scripts/suite/host-request.jq" &&
  grep -q 'IAM_TOKEN_EXCHANGE_POLICIES:"object"' <(sed -n '/^hive_env_preflight_keys() {/,/^}/p' "$ROOT/scripts/suite/initialize-migrations-host.sh") || fail 'The upgrade step is not wired'
printf 'studio-exchange: ok\n'
