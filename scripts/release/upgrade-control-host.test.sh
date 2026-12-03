#!/usr/bin/env bash
# upgrade-control-host.sh: the node name an upgrade writes as MAGNUS_CONTROL_HOST_NODES, on the
# signed releases where the answer is known and on placements the controller treats differently.
# Its version floor is checked against the controller's own function.
set -euo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
temporary=$(mktemp -d)
trap 'rm -rf -- "$temporary"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
name() { bash "$ROOT/scripts/release/upgrade-control-host.sh" "$@"; }
# An installation whose Magnus the suite runs on the console host, as the round trip writes it.
jq '.origin="https://Console.Example.com:8443" | .components.magnus={host:"control",envFile:"/opt/hive/config/magnus.env"}' "$ROOT/examples/installation.json" > "$temporary/console.json"
jq -e '.console.host=="control"' "$temporary/console.json" >/dev/null || fail 'The example installation no longer names its console host; update this fixture'
# 3.22.2 pins Magnus 4.4.1, which reads no such setting; 3.23.0 pins Magnus 4.5.0.
[[ -z $(name "$ROOT/releases/3.22.2.json" "$temporary/console.json") ]] || fail 'A release with Magnus 4.4.1 writes no control host'
[[ $(name "$ROOT/releases/3.23.0.json" "$temporary/console.json") == console.example.com ]] || fail 'A release with Magnus 4.5.0 writes the console host name, in lower case and without the port'
# The same answer as the controller's own floor, for both releases.
for release in 3.22.2 3.23.0; do
  if (HIVE_MANIFEST="$ROOT/releases/$release.json"; source "$ROOT/scripts/suite/controller.sh"; hive_magnus_control_host); then wanted=yes; else wanted=no; fi
  if [[ -n $(name "$ROOT/releases/$release.json" "$temporary/console.json") ]]; then found=yes; else found=no; fi
  [[ "$wanted" == "$found" ]] || fail "The controller and this helper disagree about release $release"
done
# The placement conditions of scripts/suite/host-request.jq, which this helper repeats.
grep -qF '$magnusControlHost==true and .components.magnus!=null and .console.host!=null and' "$ROOT/scripts/suite/host-request.jq" &&
  grep -qF '.components.magnus.host==.console.host and ($name|test("^[a-z0-9]([a-z0-9.-]{0,251}[a-z0-9])?$"))' "$ROOT/scripts/suite/host-request.jq" ||
  fail 'The controller decides the control host differently now; update upgrade-control-host.sh with it'
# No Magnus, a Magnus on another host than the console, and a name that is not a host name: nothing.
jq 'del(.components.magnus)' "$temporary/console.json" > "$temporary/none.json"
jq '.hosts.fleet={target:"deploy@fleet.example.com",directory:"/opt/hive"} | .components.magnus.host="fleet"' "$temporary/console.json" > "$temporary/elsewhere.json"
jq '.origin="https://console_1.example.com"' "$temporary/console.json" > "$temporary/unnamed.json"
for case in none elsewhere unnamed; do
  [[ -z $(name "$ROOT/releases/3.23.0.json" "$temporary/$case.json") ]] || fail "A control host was named for the $case installation"
done
# A pre-release Magnus version is not a release the controller writes for, and arguments are checked.
jq '.components.magnus.version="4.5.0-rc.1"' "$ROOT/releases/3.23.0.json" > "$temporary/candidate.json"
[[ -z $(name "$temporary/candidate.json" "$temporary/console.json") ]] || fail 'A pre-release Magnus version was taken for 4.5.0'
if name "$ROOT/releases/3.23.0.json" 2>/dev/null; then fail 'A missing installation file was accepted'; fi
printf 'Passed: the control host name an upgrade writes, by release and by placement, agrees with the controller.\n'
