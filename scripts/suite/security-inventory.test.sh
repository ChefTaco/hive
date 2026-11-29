#!/usr/bin/env bash
# Cindertrace's Magnus inventory: which placements the controller configures, what the host steps
# write on install and upgrade (Cindertrace's URL and bearer, Magnus's digest, the external Magnus
# entries), that a repeat changes nothing and never rotates the bearer, that a bearer configured
# by hand is kept, and that the bearer is never printed. No containers are started.
set -Eeuo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
export HIVE_ROOT=$ROOT
temporary=$(mktemp -d)
trap 'rm -rf -- "$temporary"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
hive_die() { printf 'Hive: %s\n' "$*" >&2; exit 1; }
source "$ROOT/scripts/suite/security-inventory.sh"
value() { sed -n "s/^$2=//p" "$1" | tail -1 | sed "s/^'\(.*\)'$/\1/"; }
sha() { printf '%s' "$1" | sha256sum | cut -d ' ' -f1; }

# ---- The plan. ----
directory="$temporary/hosts/control"
config="$temporary/installation.json"
jq --arg d "$directory" '.profile="full" | .hosts.control.directory=$d | .bootstrap={} |
  .components |= with_entries(if .value.envFile then .value.envFile=($d+"/config/"+.key+".env") else . end) |
  .components += {cindertrace:{host:"control",envFile:($d+"/config/cindertrace.env")},magnus:{host:"control",envFile:($d+"/config/magnus.env")}}' \
  "$ROOT/examples/installation.json" > "$config"
export HIVE_CONFIG=$config HIVE_ID=example-suite
plan() { hive_security_inventory_plan; }
jq -e '.cindertraceHost=="control" and .magnusHost=="control" and .url=="https://magnus:4000/api/v1/security-integration/inventory" and .notes==[]' <<< "$(plan)" >/dev/null || fail "Unexpected plan: $(plan)"
jq 'del(.components.cindertrace)' "$config" > "$temporary/none.json"
jq -e '.==({notes:[]})' <<< "$(HIVE_CONFIG=$temporary/none.json plan)" >/dev/null || fail 'Configured without Cindertrace'
jq 'del(.components.magnus)' "$config" > "$temporary/none.json"
jq -e '.==({notes:[]})' <<< "$(HIVE_CONFIG=$temporary/none.json plan)" >/dev/null || fail 'Configured without Magnus'
# Across hosts, Magnus is reached on its distributed HTTPS endpoint; without one it is not configured.
jq '.hosts.fleet={target:"deploy@fleet.example.com",directory:"/opt/hive"} | .components.magnus={host:"fleet",envFile:"/opt/hive/config/magnus.env"}' "$config" > "$temporary/split.json"
jq -e '(.cindertraceHost|not) and (.notes[0]|test("another host"))' <<< "$(HIVE_CONFIG=$temporary/split.json plan)" >/dev/null || fail 'An unreachable Magnus is configured'
jq '.bootstrap.productEndpoints.magnus.origin="https://fleet.example.com:4000"' "$temporary/split.json" > "$temporary/distributed.json"
jq -e '.magnusHost=="fleet" and .url=="https://fleet.example.com:4000/api/v1/security-integration/inventory"' <<< "$(HIVE_CONFIG=$temporary/distributed.json plan)" >/dev/null || fail 'The distributed Magnus endpoint is not used'
# An environment file Hive does not own is left to the operator.
jq '.components.cindertrace.envFile="/etc/cindertrace.env"' "$config" > "$temporary/outside.json"
jq -e '(.cindertraceHost|not) and (.notes[0]|test("outside"))' <<< "$(HIVE_CONFIG=$temporary/outside.json plan)" >/dev/null || fail 'An outside environment is configured'
# An external Magnus: its side goes into the entries file on the identity host.
jq 'del(.components.magnus) | .external={magnus:{url:"https://magnus.example.com:4000/"}}' "$config" > "$temporary/external.json"
jq -e '.externalHost=="control" and (.magnusHost|not) and .url=="https://magnus.example.com:4000/api/v1/security-integration/inventory"' <<< "$(HIVE_CONFIG=$temporary/external.json plan)" >/dev/null || fail 'The external Magnus is not planned'

# ---- Install and upgrade: the host steps, through the controller, on one host. ----
hive_host() { # HOST SCRIPT, as the controller sends it: the program, and the JSON request on stdin
  jq -c --arg host "$1" --arg action "$HIVE_HOST_ACTION" --argjson securityInventory "${HIVE_SECURITY_INVENTORY_INPUT:-null}" \
    '{directory:.hosts[$host].directory,host:$host,installation:.installation,action:$action,securityInventory:$securityInventory,placements:(.components|with_entries(select(.value.host==$host)))}' "$HIVE_CONFIG" |
    bash -c "$2"
}
cfg="$directory/config"
mkdir -p -m 700 "$cfg/.initializer"
printf 'SECURITY_INGEST_ENABLED=false\nSECURITY_DISPATCH_ENABLED=false\n' > "$cfg/cindertrace.env"
printf 'SECURITY_FUSION_MODE=off\nAPI_SECRET=fake-unchanged-magnus-secret\n' > "$cfg/magnus.env"
chmod 600 "$cfg/"*.env
jq -n --arg d "$cfg" '{schema:1,phase:"complete",files:{($d+"/cindertrace.env"):"stale",($d+"/magnus.env"):"stale"}}' > "$cfg/.initializer/receipt.json"
# Every jq and openssl command line is recorded: the bearer must never appear in one (/proc/PID/cmdline).
mkdir -p "$temporary/bin"
for tool in jq openssl sha256sum cat; do
  printf '#!/usr/bin/env bash\nprintf "%%s\\0" "$0" "$@" >> %q\nexec %q "$@"\n' "$temporary/argv.log" "$(command -v "$tool")" > "$temporary/bin/$tool"
  chmod 700 "$temporary/bin/$tool"
done
PATH="$temporary/bin:$PATH" hive_security_inventory_provision > "$temporary/provision.log" 2>&1 || { cat "$temporary/provision.log" >&2; fail 'Provisioning failed'; }
bearer_file="$cfg/.credentials/cindertrace-magnus-inventory"
bearer=$(cat "$bearer_file")
[[ "$bearer" =~ ^[0-9a-f]{64}$ && $(stat -c %a "$bearer_file") == 600 && $(stat -c %a "$cfg/.credentials") == 700 ]] || fail 'The inventory bearer is not a protected strong secret'
[[ $(value "$cfg/cindertrace.env" MAGNUS_INVENTORY_URL) == https://magnus:4000/api/v1/security-integration/inventory && $(value "$cfg/cindertrace.env" MAGNUS_INVENTORY_TOKEN) == "$bearer" ]] || fail 'Cindertrace lacks the inventory URL or bearer'
[[ $(value "$cfg/magnus.env" SECURITY_INVENTORY_TOKEN_SHA256) == "$(sha "$bearer")" ]] || fail 'Magnus lacks the bearer digest'
if grep -qF "$bearer" "$temporary/provision.log" "$cfg/magnus.env"; then fail 'The bearer was printed or reached Magnus'; fi
[[ -s "$temporary/argv.log" ]] || fail 'The command lines were not recorded'
if grep -qaF "$bearer" "$temporary/argv.log"; then fail 'The bearer appeared in a command line'; fi
grep -qx 'API_SECRET=fake-unchanged-magnus-secret' "$cfg/magnus.env" && grep -qx 'SECURITY_DISPATCH_ENABLED=false' "$cfg/cindertrace.env" || fail 'Another setting changed'
for file in cindertrace.env magnus.env; do
  [[ $(stat -c %a "$cfg/$file") == 600 ]] || fail "$file is no longer owner-only"
  jq -e --arg path "$cfg/$file" --arg sha "$(sha256sum "$cfg/$file" | cut -d ' ' -f1)" '.files[$path]==$sha' "$cfg/.initializer/receipt.json" >/dev/null || fail "The receipt does not record $file"
done
# A repeat changes nothing and keeps the bearer.
find "$cfg" -type f -exec sha256sum {} + | sort > "$temporary/before"
hive_security_inventory_provision > /dev/null 2>&1 || fail 'A repeat failed'
find "$cfg" -type f -exec sha256sum {} + | sort > "$temporary/after"
cmp -s "$temporary/before" "$temporary/after" || fail 'A repeat changed a file or rotated the bearer'
# A run interrupted after the file moved but before it was recorded left its pending marker: the
# next run records exactly those bytes. A record that differs without a matching marker is a hand
# edit and stays as it is, so the fingerprint checks still see it.
marker() { mkdir -p -m 700 "$cfg/../.pending-records"; printf '%s/../.pending-records/%s' "$cfg" "$(printf '%s' "$1" | sha256sum | cut -c1-32)"; }
stale() { jq --arg path "$cfg/cindertrace.env" '.files[$path]="stale"' "$cfg/.initializer/receipt.json" > "$temporary/receipt" && mv "$temporary/receipt" "$cfg/.initializer/receipt.json"; }
stale; sha256sum "$cfg/cindertrace.env" | cut -d ' ' -f1 > "$(marker "$cfg/cindertrace.env")"
hive_security_inventory_provision > /dev/null 2>&1 || fail 'The rerun after an interruption failed'
jq -e --arg path "$cfg/cindertrace.env" --arg sha "$(sha256sum "$cfg/cindertrace.env" | cut -d ' ' -f1)" '.files[$path]==$sha' "$cfg/.initializer/receipt.json" >/dev/null && [[ ! -e "$(marker "$cfg/cindertrace.env")" ]] || fail 'The interrupted change was not recorded'
stale; hive_security_inventory_provision > /dev/null 2>&1 || fail 'A run beside a hand edit failed'
jq -e --arg path "$cfg/cindertrace.env" '.files[$path]=="stale"' "$cfg/.initializer/receipt.json" >/dev/null || fail 'A hand edit was recorded'
printf 'x' > "$(marker "$cfg/cindertrace.env")"; hive_security_inventory_provision > /dev/null 2>&1 || fail 'A run with a stale marker failed'
jq -e --arg path "$cfg/cindertrace.env" '.files[$path]=="stale"' "$cfg/.initializer/receipt.json" >/dev/null && [[ ! -e "$(marker "$cfg/cindertrace.env")" ]] || fail 'A marker for other bytes recorded the file'
[[ -z $(find "$cfg" -name '.pending-*' -print -quit) ]] || fail 'A pending marker was written inside config/'
jq --arg path "$cfg/cindertrace.env" --arg sha "$(sha256sum "$cfg/cindertrace.env" | cut -d ' ' -f1)" '.files[$path]=$sha' "$cfg/.initializer/receipt.json" > "$temporary/receipt" && mv "$temporary/receipt" "$cfg/.initializer/receipt.json"
# Lifecycle runs it on install and upgrade.
grep -q 'install|upgrade) hive_security_inventory_provision' "$ROOT/scripts/suite/lifecycle.sh" || fail 'Install and upgrade do not configure the inventory'
grep -q 'source "$HIVE_ROOT/scripts/suite/security-inventory.sh"' "$ROOT/hive.sh" || fail 'hive.sh does not load the step'
grep -q 'securityInventory:\$securityInventory' "$ROOT/scripts/suite/host-request.jq" || fail 'The host request is not transported'

# A bearer configured by hand, in Cindertrace or in Magnus, is kept and nothing changes.
reset() { rm -rf -- "$cfg/.credentials"; printf 'SECURITY_INGEST_ENABLED=false\n' > "$cfg/cindertrace.env"; printf 'SECURITY_FUSION_MODE=off\n' > "$cfg/magnus.env"; chmod 600 "$cfg/"*.env; }
reset; printf "MAGNUS_INVENTORY_URL=https://fleet.example.com/api/v1/security-integration/inventory\nMAGNUS_INVENTORY_TOKEN='fake-operator-inventory-token-0123456789'\n" >> "$cfg/cindertrace.env"
cp "$cfg/cindertrace.env" "$temporary/cindertrace.before"; cp "$cfg/magnus.env" "$temporary/magnus.before"
hive_security_inventory_provision > "$temporary/kept.log" 2>&1 || { cat "$temporary/kept.log" >&2; fail 'A hand-configured Cindertrace failed'; }
grep -q 'configured by hand' "$temporary/kept.log" && cmp -s "$cfg/cindertrace.env" "$temporary/cindertrace.before" && cmp -s "$cfg/magnus.env" "$temporary/magnus.before" && [[ ! -e "$bearer_file" ]] || fail 'A hand-configured Cindertrace bearer was not kept'
reset; printf 'SECURITY_INVENTORY_TOKEN_SHA256=%s\n' "$(sha fake-other-consumer-token)" >> "$cfg/magnus.env"
cp "$cfg/cindertrace.env" "$temporary/cindertrace.before"; cp "$cfg/magnus.env" "$temporary/magnus.before"
hive_security_inventory_provision > "$temporary/kept.log" 2>&1 || { cat "$temporary/kept.log" >&2; fail 'A hand-configured Magnus failed'; }
grep -q 'Magnus already accepts another inventory bearer' "$temporary/kept.log" && cmp -s "$cfg/cindertrace.env" "$temporary/cindertrace.before" && cmp -s "$cfg/magnus.env" "$temporary/magnus.before" || fail 'A hand-configured Magnus digest was not kept'
# The Magnus step itself refuses to replace another digest.
if HIVE_HOST_ACTION=security-inventory-magnus HIVE_SECURITY_INVENTORY_INPUT="{\"sha256\":\"$(sha new)\"}" hive_host control "$(cat "$ROOT/scripts/suite/security-inventory-host.sh")" 2>/dev/null; then fail 'Another Magnus digest was replaced'; fi
if HIVE_HOST_ACTION=security-inventory-cindertrace HIVE_SECURITY_INVENTORY_INPUT='{"url":"https://magnus:4000/api/v1/other"}' hive_host control "$(cat "$ROOT/scripts/suite/security-inventory-host.sh")" 2>/dev/null; then fail 'Another inventory URL was accepted'; fi

# An external Magnus: Cindertrace reads it at its URL, and the digest joins the operator's entries.
reset; rm -f "$cfg/magnus.env"
printf "# Generated by hive.sh\nOATHWEAVE_ISSUER=https://hive.example.com/api/oathweave\nMAGNUS_OATHWEAVE_IDENTITIES_JSON='[]'\n" > "$cfg/.initializer/external-magnus.env"; chmod 600 "$cfg/.initializer/external-magnus.env"
jq --arg d "$cfg" '.files[$d+"/.initializer/external-magnus.env"]="stale"' "$cfg/.initializer/receipt.json" > "$temporary/receipt"; mv "$temporary/receipt" "$cfg/.initializer/receipt.json"
HIVE_CONFIG=$temporary/external.json hive_security_inventory_provision > "$temporary/external.log" 2>&1 || { cat "$temporary/external.log" >&2; fail 'An external Magnus failed'; }
bearer=$(cat "$bearer_file")
[[ $(value "$cfg/cindertrace.env" MAGNUS_INVENTORY_URL) == https://magnus.example.com:4000/api/v1/security-integration/inventory && $(value "$cfg/cindertrace.env" MAGNUS_INVENTORY_TOKEN) == "$bearer" ]] || fail 'Cindertrace does not read the external Magnus'
[[ $(value "$cfg/.initializer/external-magnus.env" SECURITY_INVENTORY_TOKEN_SHA256) == "$(sha "$bearer")" ]] && grep -q '^OATHWEAVE_ISSUER=' "$cfg/.initializer/external-magnus.env" || fail 'The external entries lack the digest'
grep -q 'External Magnus: add SECURITY_INVENTORY_TOKEN_SHA256' "$temporary/external.log" || fail 'The operator is not told to add the digest'
if grep -qF "$bearer" "$temporary/external.log" "$cfg/.initializer/external-magnus.env"; then fail 'The bearer reached the external entries or output'; fi
[[ ! -e "$cfg/magnus.env" ]] || fail 'A local Magnus environment was written for an external Magnus'
HIVE_CONFIG=$temporary/external.json hive_security_inventory_provision > "$temporary/external.log" 2>&1 || fail 'An external repeat failed'
if grep -q 'External Magnus: add' "$temporary/external.log"; then fail 'An unchanged external entry is announced again'; fi
# A migrated installation has no entries file: the digest, and never the bearer, is printed.
rm -f "$cfg/.initializer/external-magnus.env"
HIVE_CONFIG=$temporary/external.json hive_security_inventory_provision > "$temporary/external.log" 2>&1 || fail 'An external Magnus without entries failed'
grep -q "External Magnus: add SECURITY_INVENTORY_TOKEN_SHA256=$(sha "$bearer") " "$temporary/external.log" && ! grep -qF "$bearer" "$temporary/external.log" || fail 'The digest for an external Magnus without entries is not given'
printf 'Passed: Cindertrace reads the Magnus inventory with a bearer generated once on its host, Magnus (or the external Magnus entries) gets only its digest, distributed and outside-the-installation placements, repeats change nothing, and hand-configured bearers are kept.\n'
