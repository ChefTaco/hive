#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
source "$ROOT/scripts/suite/controller.sh"
temporary=$(mktemp -d)
trap 'rm -rf -- "$temporary"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
export HOST_TRANSPORT_FIXTURE="$temporary"
mkdir -p "$temporary/bin" "$temporary/scripts/suite"
cat > "$temporary/bin/sudo" <<'SUDO'
#!/usr/bin/env bash
set -Eeuo pipefail
printf '%s\n' "$@" >> "$HOST_TRANSPORT_FIXTURE/arguments"
case $1 in
  -v) exit 0;;
  -n) shift;;
  -k)
    [[ "$1 $2 $3" == '-k -S -p' && "$4" == '' ]]
    IFS= read -r password
    [[ "$password" == obviously-fake-sudo-password ]]
    shift 4;;
  *) exit 1;;
esac
exec "$@"
SUDO
cat > "$temporary/bin/ssh" <<'SSH'
#!/usr/bin/env bash
set -Eeuo pipefail
printf '%s\n' "$@" >> "$HOST_TRANSPORT_FIXTURE/arguments"
if [[ ${CORRUPT_HOST_FRAME:-false} == true ]]; then
  { IFS= read -r discarded; printf '*invalid-base64*\n'; cat; } | bash -c "${@: -1}"
else exec bash -c "${@: -1}"; fi
SSH
chmod 700 "$temporary/bin/ssh" "$temporary/bin/sudo"
export PATH="$temporary/bin:$PATH"
printf 'obviously-fake-sudo-password\n' > "$temporary/password"
printf 'obviously-fake-sudo-password' > "$temporary/password-no-newline"
printf '{"token":"obviously-fake-token"}\n' > "$temporary/secret.json"
printf 'export {};\n' > "$temporary/scripts/suite/check-data.mjs"
cp "$ROOT/scripts/suite/host-request.jq" "$temporary/scripts/suite/host-request.jq"
HIVE_ROOT=$temporary HIVE_CONFIG=$temporary/config.json HIVE_VERSION=0.1.0 HIVE_ID=example-suite
HIVE_HOST_SECRET_FILE=$temporary/secret.json
script=$(printf '# HOST_CODE_MUST_STAY_ON_STDIN\n#'; head -c 524288 /dev/zero | tr '\0' x; printf '\nIFS= read -r packet\njq -e '\''.secret.token=="obviously-fake-token" and .installation=="example-suite"'\'' <<< "$packet" >/dev/null\nprintf "LARGE_HOST_OK\\n"\n')
for mode in local local-password local-password-no-newline local-cached remote remote-password remote-password-no-newline; do
  target=local; password=''; HIVE_HOST_LOCAL_SUDO=false
  case $mode in
    local-password*) HIVE_HOST_LOCAL_SUDO=true; password=$temporary/password;;
    local-cached) HIVE_HOST_LOCAL_SUDO=true;;
    remote) target=deploy@node.example.com;;
    remote-password*) target=deploy@node.example.com; password=$temporary/password;;
  esac
  [[ "$mode" != *-no-newline ]] || password=$temporary/password-no-newline
  jq -nc --arg target "$target" --arg password "$password" '{origin:"https://hive.example.com",hosts:{control:({target:$target,directory:"/opt/example"}+(if $password=="" then {} else {sudoPasswordFile:$password} end))},components:{},agents:[],inference:[]}' > "$HIVE_CONFIG"
  hive_host control "$script" > "$temporary/result" || fail "Large program failed: $mode"
  grep -qx LARGE_HOST_OK "$temporary/result" || fail "JSON input was lost: $mode"
done
! grep -Eq 'HOST_CODE_MUST_STAY_ON_STDIN|obviously-fake-(sudo-password|token)' "$temporary/arguments" || fail 'Program or secret appeared in process arguments'
[[ $(wc -L < "$temporary/arguments") -lt 4096 ]] || fail 'Transport still places a large value in argv'
# The password boundary must not consume or add any transferred bytes, including
# a binary file that has no final newline.
printf '\000protected fixture\377' > "$temporary/payload"
for password in "$temporary/password" "$temporary/password-no-newline"; do
  jq --arg password "$password" --arg directory "$temporary" '.hosts.control.sudoPasswordFile=$password | .hosts.control.directory=$directory' "$HIVE_CONFIG" > "$temporary/next.json"
  mv "$temporary/next.json" "$HIVE_CONFIG"
  hive_transfer control "$temporary/payload" transferred || fail 'Password framing broke a transfer'
  cmp -s "$temporary/payload" "$temporary/transferred" || fail 'Transfer bytes changed at the password boundary'
done
# Invalid file contents must fail before sudo or a host program runs.
for contents in '' $'obviously-fake-sudo-password\nextra-line'; do
  printf '%s' "$contents" > "$temporary/invalid-password"
  jq --arg password "$temporary/invalid-password" '.hosts.control.sudoPasswordFile=$password' "$HIVE_CONFIG" > "$temporary/next.json"
  mv "$temporary/next.json" "$HIVE_CONFIG"
  if ( hive_host control "$script" ) > "$temporary/refused" 2>&1; then fail 'Invalid password lines were accepted'; fi
  grep -q 'exactly one non-empty line' "$temporary/refused" || fail 'The content refusal was unclear'
  ! grep -Eq 'LARGE_HOST_OK|obviously-fake-sudo-password' "$temporary/refused" || fail 'Invalid password contents reached execution or output'
done
# A refused password file stops the action in a conditional context too, where errexit is off:
# it must never continue as the SSH account without sudo.
jq --arg password "$temporary/password" '.hosts.control.sudoPasswordFile=$password' "$HIVE_CONFIG" > "$temporary/exposed.json"; mv "$temporary/exposed.json" "$HIVE_CONFIG"
chmod 644 "$temporary/password"
if ( hive_host control "$script" ) > "$temporary/refused" 2>&1; then fail 'An exposed sudo password file was accepted'; fi
grep -q owner-only "$temporary/refused" || fail 'The password file refusal was unclear'
! grep -q LARGE_HOST_OK "$temporary/refused" || fail 'The host program ran without sudo after its password file was refused'
printf 'payload\n' > "$temporary/payload"
if ( hive_transfer control "$temporary/payload" payload ) > "$temporary/refused" 2>&1; then fail 'A transfer continued after its password file was refused'; fi
chmod 600 "$temporary/password"
# A registry observation first crosses the write wrapper and then the host-request builder.
# Transport the real request through the local host launcher, with only the final writer replaced.
(
  source "$ROOT/scripts/suite/registry.sh"
  jq '.hosts.control |= del(.sudoPasswordFile) | .components["hive-registry"]={host:"control"}' "$HIVE_CONFIG" > "$temporary/large-request.json"
  HIVE_CONFIG=$temporary/large-request.json
  HIVE_HOST_LOCAL_SUDO=false
  cat > "$HIVE_ROOT/scripts/suite/registry-host.sh" <<'HOST'
IFS= read -r packet
jq -ce '.registry | select(.method=="PUT" and .path=="/v1/observations") | .body' <<< "$packet"
HOST
  jq -nc '{schema:1,hosts:[range(40) | {host:("node-"+tostring),catalog:[range(25) | {id:("component-"+tostring),image:("registry.example.com/fixture@sha256:"+("a"*64)),version:"1.0.0",padding:("x"*80)}]}]}' > "$temporary/observations.json"
  [[ $(wc -c < "$temporary/observations.json") -gt 131072 ]]
  hive_registry_write PUT /v1/observations "$(cat "$temporary/observations.json")" > "$temporary/result"
  cmp -s "$temporary/observations.json" "$temporary/result"
) || fail 'Large Registry write was lost before reaching the host'

# The signed manifest is sent as unchanged base64 bytes, even after it outgrows one argument.
(
  source "$ROOT/scripts/suite/skills-integration.sh"
  jq '.hosts.control |= del(.sudoPasswordFile) | .components += {hiveskills:{host:"control"},magnus:{host:"control"}} | .skillsDeployment={executor:{credentialFile:"/opt/example/credential"},targets:[{host:"control"}]}' "$HIVE_CONFIG" > "$temporary/large-skills.json"
  HIVE_CONFIG=$temporary/large-skills.json
  HIVE_HOST_LOCAL_SUDO=false
  HIVE_MANIFEST=$temporary/skills-manifest.json HIVE_SIGNATURE=$temporary/skills.sig HIVE_TRUST_KEY=$temporary/skills.pub
  jq -nc '{components:{},fixture:("x"*110000)}' > "$HIVE_MANIFEST"
  printf 'synthetic signature\n' > "$HIVE_SIGNATURE"
  printf 'synthetic trust key\n' > "$HIVE_TRUST_KEY"
  cat > "$HIVE_ROOT/scripts/suite/skills-integration-host.sh" <<'HOST'
IFS= read -r packet
jq -r '.skillsRelease.manifest' <<< "$packet" | base64 -d > "$HOST_TRANSPORT_FIXTURE/received-manifest.json"
jq -r '.skillsRelease.signature' <<< "$packet" | base64 -d > "$HOST_TRANSPORT_FIXTURE/received-signature"
jq -r '.skillsRelease.trust' <<< "$packet" | base64 -d > "$HOST_TRANSPORT_FIXTURE/received-trust"
if [[ $(jq -r .action <<< "$packet") == token ]]; then printf '%064d\n' 0; fi
HOST
  : > "$HIVE_ROOT/scripts/suite/skills-preparation-host.sh"
  hive_skills_prepare > "$temporary/skills-result"
  cmp -s "$HIVE_MANIFEST" "$temporary/received-manifest.json" &&
    cmp -s "$HIVE_SIGNATURE" "$temporary/received-signature" &&
    cmp -s "$HIVE_TRUST_KEY" "$temporary/received-trust"
) || fail 'Large Skills preparation manifest was lost before reaching the host'

# Hosts learn whether the release pins an Emberpath that reads OATHWEAVE_NATIVE_ISSUERS (2.12.0 or
# later); otherwise the request has no such field.
jq 'del(.hosts.control.sudoPasswordFile)' "$HIVE_CONFIG" > "$temporary/plain.json"; mv "$temporary/plain.json" "$HIVE_CONFIG"
request_script=$'IFS= read -r packet\njq -c \'{issuers:(.emberpathNativeIssuers // "absent")}\' <<< "$packet"\n'
for case in '2.12.0 true' '2.13.1 true' '3.0.0 true' '2.11.0 absent' '2.12.0-rc.1 absent' 'none absent'; do
  read -r version expected <<< "$case"
  jq -n --arg version "$version" 'if $version=="none" then {components:{}} else {components:{emberpath:{version:$version}}} end' > "$temporary/release.json"
  [[ $(HIVE_MANIFEST=$temporary/release.json hive_host control "$request_script" | jq -r .issuers) == "$expected" ]] || fail "Emberpath $version did not send emberpathNativeIssuers=$expected"
done
[[ $(env -u HIVE_MANIFEST bash -c 'source "$0"; HIVE_ROOT=$1 HIVE_CONFIG=$2 HIVE_VERSION=0.1.0 HIVE_ID=example-suite; hive_host control "$3"' "$ROOT/scripts/suite/controller.sh" "$temporary" "$HIVE_CONFIG" "$request_script" | jq -r .issuers) == absent ]] || fail 'A run without a release sent emberpathNativeIssuers'
# Hosts learn whether Ardent Project Studio may exchange a person's token for one addressed to
# Magnus: only with Studio and Oathweave in the installation, and beside a suite Magnus of 4.5.0 or
# later (the first that confines an exchanged token to its Ardent bridge) or a Magnus the suite
# does not run. Otherwise the request has no such field.
cp "$HIVE_CONFIG" "$temporary/config.exchange"
request_script=$'IFS= read -r packet\njq -c \'{exchange:(.studioTokenExchange // "absent")}\' <<< "$packet"\n'
for case in '4.5.0 suite true' '4.5.1 suite true' '5.0.0 suite true' '4.4.1 suite absent' '4.5.0-rc.1 suite absent' 'none suite absent' '4.4.1 external true' 'none external true' '4.5.0 no-studio absent' '4.5.0 no-oathweave absent'; do
  read -r version shape expected <<< "$case"
  jq -n --arg version "$version" 'if $version=="none" then {components:{magnus:{}}} else {components:{magnus:{version:$version}}} end' > "$temporary/release.json"
  jq --arg shape "$shape" '.components.oathweave={host:"control"} | .components.ardentstudio={host:"control"} | .components.magnus={host:"control"} |
    if $shape=="external" then del(.components.magnus) | .external={magnus:{url:"https://magnus.example.com:4000"}}
    elif $shape=="no-studio" then del(.components.ardentstudio) elif $shape=="no-oathweave" then del(.components.oathweave) else . end' "$temporary/config.exchange" > "$HIVE_CONFIG"
  [[ $(HIVE_MANIFEST=$temporary/release.json hive_host control "$request_script" | jq -r .exchange) == "$expected" ]] || fail "Magnus $version ($shape) did not send studioTokenExchange=$expected"
done
jq '.components.oathweave={host:"control"} | .components.ardentstudio={host:"control"} | .components.magnus={host:"control"}' "$temporary/config.exchange" > "$HIVE_CONFIG"
[[ $(env -u HIVE_MANIFEST bash -c 'source "$0"; HIVE_ROOT=$1 HIVE_CONFIG=$2 HIVE_VERSION=0.1.0 HIVE_ID=example-suite; hive_host control "$3"' "$ROOT/scripts/suite/controller.sh" "$temporary" "$HIVE_CONFIG" "$request_script" | jq -r .exchange) == absent ]] || fail 'A run without a release sent studioTokenExchange beside a suite Magnus'
cp "$temporary/config.exchange" "$HIVE_CONFIG"
# Hosts learn the name of the node a suite Magnus itself runs on, for MAGNUS_CONTROL_HOST_NODES:
# the console's host name, lower case, with Magnus 4.5.0 or later on the console host. A Magnus on
# another host, an earlier or external Magnus, and a console name that is no host name get no field.
cp "$HIVE_CONFIG" "$temporary/config.reach"
request_script=$'IFS= read -r packet\njq -c \'{nodes:(.magnusControlHostNodes // "absent")}\' <<< "$packet"\n'
for case in '4.5.0 console ["console.example.com"]' '4.5.1 console ["console.example.com"]' '5.0.0 console ["console.example.com"]' '4.4.1 console "absent"' '4.5.0-rc.1 console "absent"' \
  'none console "absent"' '4.5.0 elsewhere "absent"' '4.5.0 external "absent"' '4.5.0 no-console "absent"' '4.5.0 address "absent"' '4.5.0 port ["console.example.com"]'; do
  read -r version shape expected <<< "$case"
  jq -n --arg version "$version" 'if $version=="none" then {components:{magnus:{}}} else {components:{magnus:{version:$version}}} end' > "$temporary/release.json"
  jq --arg shape "$shape" '.origin="https://Console.Example.com" | .console={host:"control"} | .components.magnus={host:"control"} |
    if $shape=="elsewhere" then .components.magnus.host="worker"
    elif $shape=="external" then del(.components.magnus) | .external={magnus:{url:"https://magnus.example.com:4000"}}
    elif $shape=="no-console" then del(.console)
    elif $shape=="address" then .origin="https://[2001:db8::1]:8443"
    elif $shape=="port" then .origin="https://console.example.com:8443" else . end' "$temporary/config.reach" > "$HIVE_CONFIG"
  [[ $(HIVE_MANIFEST=$temporary/release.json hive_host control "$request_script" | jq -c .nodes) == "$expected" ]] || fail "Magnus $version ($shape) did not send magnusControlHostNodes=$expected"
done
jq '.origin="https://console.example.com" | .console={host:"control"} | .components.magnus={host:"control"}' "$temporary/config.reach" > "$HIVE_CONFIG"
[[ $(env -u HIVE_MANIFEST bash -c 'source "$0"; HIVE_ROOT=$1 HIVE_CONFIG=$2 HIVE_VERSION=0.1.0 HIVE_ID=example-suite; hive_host control "$3"' "$ROOT/scripts/suite/controller.sh" "$temporary" "$HIVE_CONFIG" "$request_script" | jq -r .nodes) == absent ]] || fail 'A run without a release sent magnusControlHostNodes'
cp "$temporary/config.reach" "$HIVE_CONFIG"
# Hosts learn the settings the release's Magnus removed (its upgrade contract), names only;
# otherwise the request has no such field.
request_script=$'IFS= read -r packet\njq -c \'{removed:(.magnusRemovedEnvironment // "absent")}\' <<< "$packet"\n'
jq -n '{components:{magnus:{version:"4.0.0",upgrade:{minUpgradeFrom:"3.7.0",removedEnvironment:["IAM_CORE_URL","HIVE_ROUTER_CA_PATH"]}}}}' > "$temporary/release.json"
[[ $(HIVE_MANIFEST=$temporary/release.json hive_host control "$request_script" | jq -c .removed) == '["IAM_CORE_URL","HIVE_ROUTER_CA_PATH"]' ]] || fail 'The removed Magnus settings were not sent'
# A Magnus on another host: that host's request places Magnus there (so its migrate step removes
# the settings), and the control host's does not.
cp "$HIVE_CONFIG" "$temporary/config.saved"
jq --arg directory "$temporary/fleet" '.hosts.fleet={target:"local",directory:$directory} | .components.magnus={host:"fleet"}' "$temporary/config.saved" > "$HIVE_CONFIG"
request_script=$'IFS= read -r packet\njq -c \'{magnus:(.placements.magnus!=null),removed:(.magnusRemovedEnvironment // "absent")}\' <<< "$packet"\n'
[[ $(HIVE_MANIFEST=$temporary/release.json hive_host fleet "$request_script") == '{"magnus":true,"removed":["IAM_CORE_URL","HIVE_ROUTER_CA_PATH"]}' ]] || fail 'The Magnus host was not told to remove the settings'
[[ $(HIVE_MANIFEST=$temporary/release.json hive_host control "$request_script" | jq -c .magnus) == false ]] || fail 'Magnus was placed on the control host'
cp "$temporary/config.saved" "$HIVE_CONFIG"
request_script=$'IFS= read -r packet\njq -c \'{removed:(.magnusRemovedEnvironment // "absent")}\' <<< "$packet"\n'
for release in '{components:{magnus:{version:"3.7.0"}}}' '{components:{}}' '{components:{magnus:{version:"4.0.0",upgrade:{minUpgradeFrom:"3.7.0",removedEnvironment:[]}}}}'; do
  jq -n "$release" > "$temporary/release.json"
  [[ $(HIVE_MANIFEST=$temporary/release.json hive_host control "$request_script" | jq -r .removed) == absent ]] || fail "Removed Magnus settings were sent for $release"
done
# A host can report container references whose combined JSON exceeds one Linux argument.
mkdir -p "$temporary/large-observation/releases/0.1.0"
cat > "$temporary/bin/docker" <<'DOCKER'
#!/usr/bin/env bash
exit 0
DOCKER
chmod 700 "$temporary/bin/docker"
jq -n '{services:[range(256)|{key:("fixture-"+tostring),value:{image:("example.com/"+("p"*410)+"@sha256:"+("a"*64))}}]|from_entries}' > "$temporary/large-observation/compose.json"
jq '{components:(.services|map_values(.+{version:"1.0.0",storageFormat:"fixture-v1"}))}' "$temporary/large-observation/compose.json" > "$temporary/large-observation/releases/0.1.0/manifest"
printf '{"version":"0.1.0","digest":"synthetic","plan":"synthetic"}\n' > "$temporary/large-observation/receipt.json"
jq -nc --arg directory "$temporary/large-observation" '{directory:$directory,host:"control",action:"registry-observe"}' |
  bash "$ROOT/scripts/suite/registry-host.sh" > "$temporary/observation.json"
(( $(wc -c < "$temporary/observation.json") > 131072 )) || fail 'Large host observation did not cross the argument limit'
jq -e '.active and (.services|length==256 and all(.[];.state=="missing")) and (.catalog|length==256)' "$temporary/observation.json" >/dev/null ||
  fail 'Registry observation lost services or signed pins'

export CORRUPT_HOST_FRAME=true
jq 'del(.hosts.control.sudoPasswordFile)' "$HIVE_CONFIG" > "$temporary/plain.json"; mv "$temporary/plain.json" "$HIVE_CONFIG"
if hive_host control "$script" > "$temporary/corruption" 2>&1; then fail 'Corrupt transport frame was accepted'; fi
! grep -q LARGE_HOST_OK "$temporary/corruption" || fail 'Corrupt program executed'
printf 'Passed: large host programs and JSON stream through local/SSH and protected/cached sudo without argv exposure; corrupted frames fail closed.\n'
