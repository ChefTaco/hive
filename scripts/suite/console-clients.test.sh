#!/usr/bin/env bash
# hive.sh console-clients: the transaction it runs in the Oathweave container, against an
# in-memory stand-in for Oathweave's store. It creates only the missing reviewed public clients,
# adds only their permissions to SUITE_ADMIN, repeats as a no-op that needs no --yes, and refuses without the
# running policy, without SUITE_ADMIN or with a conflicting client. No containers are started.
set -Eeuo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
temporary=$(mktemp -d)
trap 'rm -rf -- "$temporary"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
refused() { # MESSAGE COMMAND...
  local message=$1; shift
  if "$@" > "$temporary/result" 2>&1; then fail "Accepted: $*"; fi
  grep -q -- "$message" "$temporary/result" || { cat "$temporary/result" >&2; fail "Expected refusal '$message'"; }
}
directory="$temporary/install"
mkdir -p "$directory/config" "$temporary/bin"
jq -n --arg directory "$directory" '{services:{oathweave:{env_file:[($directory+"/config/oathweave.env")]},hivexui:{}}}' > "$directory/compose.json"
printf '{"schema":1}\n' > "$directory/receipt.json"
jq -n '{schema:1,mode:"suite",products:{oathweave:"/api/oathweave"},identity:{issuer:"https://console.example.com/api/oathweave",apiPrefix:"/api/oathweave",clients:{oathweave:"hivexui-oathweave"}}}' > "$directory/config/runtime.json"
# Oathweave's Prisma client, in memory, saved to a file between runs; a failed transaction is not saved.
cat > "$temporary/prisma.mjs" <<'JS'
import { readFileSync, writeFileSync } from 'node:fs';
const file = process.env.HIVE_TEST_STORE;
let state = JSON.parse(readFileSync(file, 'utf8'));
const table = (name, key = 'id') => ({
  findMany: async () => structuredClone(state[name]),
  findUnique: async ({ where }) => structuredClone(state[name].find((row) => Object.entries(where).every(([k, v]) => row[k] === v)) ?? null),
  create: async ({ data }) => { state[name].push(structuredClone(data)); return data; },
  update: async ({ where, data }) => { const row = state[name].find((item) => item[key] === where[key]); Object.assign(row, data); return row; },
});
const client = () => ({ user: table('users'), role: table('roles'), client: table('clients'), userRoleAssignment: table('assignments') });
export const prisma = {
  ...client(),
  $transaction: async (work) => { const saved = structuredClone(state); try { const result = await work(client()); writeFileSync(file, JSON.stringify(state)); return result; } catch (error) { state = saved; throw error; } },
  $disconnect: async () => {},
};
JS
# docker compose exec runs the transaction locally, against the stand-in, with the container's policies.
cat > "$temporary/bin/docker" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$1 $2 $3 $4 $5 $6 $7" >> "$HIVE_TEST_DOCKER_LOG"
[[ "$1 $2 $4 $5 $6 $7 $8" == "compose -f exec -T oathweave node --input-type=module" && "$9" == -e ]] || exit 99
code=${10//\/app\/apps\/iam-core\/dist\/db\/client.js/$HIVE_TEST_PRISMA}
IAM_BROWSER_CLIENT_POLICIES=$HIVE_TEST_POLICIES exec node --input-type=module -e "$code" "${@:11}"
SH
chmod 700 "$temporary/bin/docker"
export PATH="$temporary/bin:$PATH" HIVE_TEST_PRISMA="$temporary/prisma.mjs" HIVE_TEST_STORE="$temporary/store.json" HIVE_TEST_DOCKER_LOG="$temporary/docker.log"
magnus='{"audience":"magnus","permissions":["magnus:view","magnus:operate","magnus:admin"]}'
studio='{"audience":"ardentstudio","permissions":["ardentstudio:projects:read","ardentstudio:projects:write","ardentstudio:templates:read","ardentstudio:templates:write","ardentstudio:review:write","ardentstudio:agents:admin"]}'
export HIVE_TEST_POLICIES="{\"hivexui-oathweave\":{\"audience\":\"oathweave\",\"permissions\":[\"iam:users:read\"]},\"hivexui-magnus\":$magnus,\"hivexui-ardentstudio\":$studio}"
store() {
  jq -n '{users:[{id:"operator",username:"admin"},{id:"other",username:"alice"}],
    roles:[{id:"r1",name:"SUPER_ADMIN",permissions:"[]"},{id:"r2",name:"SUITE_ADMIN",permissions:"[\"iam:users:read\"]"}],
    clients:[{id:"hivexui-oathweave",name:"hivexui-oathweave",clientType:"public",redirectUris:"[\"https://console.example.com/auth/callback\"]"}],
    assignments:[{userId:"operator",roleId:"r1"},{userId:"operator",roleId:"r2"}]}' > "$HIVE_TEST_STORE"
}
# An existing installation with an external Magnus and Ardent Project Studio.
jq -n --arg directory "$directory" '{schema:1,installation:"example-suite",release:"0.1.0",profile:"custom",origin:"https://console.example.com",
  hosts:{control:{target:"local",directory:$directory}},
  components:{"hive-registry":{host:"control",envFile:($directory+"/config/hive-registry.env"),configDirectory:($directory+"/config/hive-registry")},oathweave:{host:"control",envFile:($directory+"/config/oathweave.env"),configDirectory:($directory+"/config/oathweave")},"oathweave-redis":{host:"control",configDirectory:($directory+"/config/oathweave-redis")},hivexui:{host:"control"},ingress:{host:"control",envFile:($directory+"/config/ingress.env"),configDirectory:($directory+"/config/ingress")},
    hivemem:{host:"control",envFile:($directory+"/config/hivemem.env"),configDirectory:($directory+"/config/hivemem")},"hivemem-qdrant":{host:"control",configDirectory:($directory+"/config/hivemem-qdrant")},ardentstudio:{host:"control",envFile:($directory+"/config/ardentstudio.env"),configDirectory:($directory+"/config/ardentstudio")}},
  console:{host:"control",bindAddress:"127.0.0.1",httpsPort:8443,runtimeFile:($directory+"/config/runtime.json")},agents:[],inference:[],external:{magnus:{url:"https://magnus.example.com:4000"}}}' > "$temporary/config.json"
# The browser sign-in settings are already complete here (browser-signin.test.sh covers them), so
# only the clients step acts. The running Oathweave's policies are HIVE_TEST_POLICIES.
settings() { # CONFIG
  local policies
  policies=$(HIVE_CONFIG=$1 bash -c 'source "$0/scripts/suite/console-clients.sh"; hive_console_clients_reviewed' "$ROOT" | jq -c 'map({key:.id,value:{audience,permissions}})|from_entries')
  { printf "IAM_BROWSER_ISSUER='https://console.example.com/api/oathweave'\nIAM_BROWSER_AUTHORIZATION_URL='https://console.example.com/auth/authorize'\n"
    printf "IAM_BROWSER_API_BASE_URL='https://console.example.com/api/oathweave'\nIAM_BROWSER_CLIENT_POLICIES='%s'\n" "$policies"; } > "$directory/config/oathweave.env"
  chmod 600 "$directory/config/oathweave.env"
}
settings "$temporary/config.json"
run() { "$ROOT/hive.sh" console-clients add --config "$temporary/config.json" --non-interactive "$@"; }

store
refused 'Unattended use needs --yes' run
jq -e '.clients|length==1' "$HIVE_TEST_STORE" >/dev/null || fail 'An unconfirmed run changed the store'
grep -q 'To create: hivexui-magnus, hivexui-ardentstudio. To add to SUITE_ADMIN: magnus:view' "$temporary/result" || { cat "$temporary/result" >&2; fail 'An unconfirmed run did not name what is missing'; }
run --yes > "$temporary/first.log" 2>&1 || { cat "$temporary/first.log" >&2; fail 'console-clients failed'; }
grep -q 'Created clients: hivexui-magnus, hivexui-ardentstudio' "$temporary/first.log" || { cat "$temporary/first.log" >&2; fail 'The run does not name the created clients'; }
# The Hive Registry inventory client is optional: an Oathweave without its policy skips it by name.
grep -q 'Skipped hivexui-hivemem, hivexui-registry: the running Oathweave has no browser policy for it' "$temporary/first.log" || { cat "$temporary/first.log" >&2; fail 'The registry client was not named as skipped'; }
grep -q 'Left as it is: hivexui-oathweave, whose browser policy in the running Oathweave differs' "$temporary/first.log" || { cat "$temporary/first.log" >&2; fail 'A core client with another policy was not named'; }
jq -e 'all(.clients[];.id!="hivexui-registry" and .id!="hivexui-hivemem")' "$HIVE_TEST_STORE" >/dev/null || fail 'A client without a policy was created'
jq -e '[.clients[]|select(.id=="hivexui-magnus" or .id=="hivexui-ardentstudio")|.clientType=="public" and .firstParty==true and .grantTypes=="[\"authorization_code\"]" and .redirectUris=="[\"https://console.example.com/auth/callback\"]" and .name==.id]|length==2 and all' "$HIVE_TEST_STORE" >/dev/null || fail 'The clients are not the reviewed public clients'
jq -e --argjson magnus "$magnus" --argjson studio "$studio" '(.roles[]|select(.name=="SUITE_ADMIN")|.permissions|fromjson)==(["iam:users:read"]+$magnus.permissions+$studio.permissions)' "$HIVE_TEST_STORE" >/dev/null || fail 'SUITE_ADMIN did not gain exactly the client permissions'
jq -e '(.users|length)==2 and (.assignments|length)==2 and (.roles[]|select(.name=="SUITE_ADMIN").id)=="r2" and (.roles[]|select(.name=="SUPER_ADMIN").permissions)=="[]"' "$HIVE_TEST_STORE" >/dev/null || fail 'Other identity records changed'
cp "$HIVE_TEST_STORE" "$temporary/after-magnus.json"
run --yes > "$temporary/second.log" 2>&1 || fail 'A repeated run failed'
grep -q 'Nothing to add: every client exists and SUITE_ADMIN has their permissions' "$temporary/second.log" || { cat "$temporary/second.log" >&2; fail 'A repeated run was not a no-op'; }
cmp -s <(jq -S . "$HIVE_TEST_STORE") <(jq -S . "$temporary/after-magnus.json") || fail 'A repeated run changed the store'
# With nothing missing, an unattended run without --yes succeeds: post-upgrade runs it that way
# and records the checklist item as done. The optional client is still named as skipped.
run > "$temporary/unattended.log" 2>&1 || { cat "$temporary/unattended.log" >&2; fail 'An unattended run with nothing to add failed'; }
grep -q 'Nothing to add' "$temporary/unattended.log" || { cat "$temporary/unattended.log" >&2; fail 'An unattended run did not report nothing to add'; }
grep -q 'Skipped hivexui-hivemem, hivexui-registry' "$temporary/unattended.log" || { cat "$temporary/unattended.log" >&2; fail 'An unattended run did not name the skipped client'; }
! grep -q 'Created clients' "$temporary/unattended.log" || fail 'An unattended run with nothing to add applied a change'
cmp -s <(jq -S . "$HIVE_TEST_STORE") <(jq -S . "$temporary/after-magnus.json") || fail 'An unattended run changed the store'
# A permission removed from SUITE_ADMIN is missing again: named, and not applied without --yes.
jq '.roles|=map(if .name=="SUITE_ADMIN" then .permissions=(.permissions|fromjson|map(select(.!="magnus:admin"))|tojson) else . end)' "$HIVE_TEST_STORE" > "$temporary/next.json"; mv "$temporary/next.json" "$HIVE_TEST_STORE"
cp "$HIVE_TEST_STORE" "$temporary/missing-permission.json"
refused 'Unattended use needs --yes' run
grep -q 'To create: none. To add to SUITE_ADMIN: magnus:admin.' "$temporary/result" || { cat "$temporary/result" >&2; fail 'The missing permission was not named before confirmation'; }
cmp -s "$HIVE_TEST_STORE" "$temporary/missing-permission.json" || fail 'An unconfirmed run changed the store'
run --yes > "$temporary/permission.log" 2>&1 || { cat "$temporary/permission.log" >&2; fail 'Restoring the permission failed'; }
grep -q 'Created clients: none. Added to SUITE_ADMIN: magnus:admin' "$temporary/permission.log" || { cat "$temporary/permission.log" >&2; fail 'The permission was not added back'; }
# With its policy in the running Oathweave, the registry client is created like the others.
registry='{"audience":"hive-registry","permissions":["registry:inventory"]}'
HIVE_TEST_POLICIES=$(jq -c --argjson registry "$registry" '.+{"hivexui-registry":$registry}' <<< "$HIVE_TEST_POLICIES") run --yes > "$temporary/registry.log" 2>&1 || { cat "$temporary/registry.log" >&2; fail 'The registry client run failed'; }
grep -q 'Created clients: hivexui-registry. Added to SUITE_ADMIN: registry:inventory' "$temporary/registry.log" || { cat "$temporary/registry.log" >&2; fail 'The registry client was not created'; }
grep -q 'Skipped hivexui-hivemem: ' "$temporary/registry.log" || fail 'A client with a policy was skipped'
jq -e '[.clients[]|select(.id=="hivexui-registry")|.clientType=="public" and .redirectUris=="[\"https://console.example.com/auth/callback\"]"]==[true]' "$HIVE_TEST_STORE" >/dev/null || fail 'The registry client is not the reviewed public client'
cp "$HIVE_TEST_STORE" "$temporary/after-first.json"
# Without the external Magnus or Studio, only the optional registry client is wanted.
jq 'del(.external,.components.ardentstudio)' "$temporary/config.json" > "$temporary/none.json"
"$ROOT/hive.sh" console-clients add --config "$temporary/none.json" --non-interactive --yes > "$temporary/none.log" 2>&1 || { cat "$temporary/none.log" >&2; fail 'A core installation run failed'; }
grep -q 'Nothing to add' "$temporary/none.log" || { cat "$temporary/none.log" >&2; fail 'A core installation run changed clients'; }
# An installation that grants the web terminal: hivexui-magnus stays with fresh setup, the rest are added.
store
jq --arg directory "$directory" 'del(.external)|.components+={magnus:{host:"control",envFile:($directory+"/config/magnus.env"),configDirectory:($directory+"/config/magnus")},"magnus-postgres":{host:"control",configDirectory:($directory+"/config/magnus-postgres")},"magnus-redis":{host:"control",configDirectory:($directory+"/config/magnus-redis")},"magnus-gateway":{host:"control",envFile:($directory+"/config/magnus-gateway.env"),configDirectory:($directory+"/config/magnus-gateway")}}|.bootstrap={adminUsername:"admin",adminEmail:"admin@example.com",certificateFile:($directory+"/console.crt"),privateKeyFile:($directory+"/console.key"),magnusGateway:{sshUsername:"deploy",sshPrivateKeyFile:($directory+"/gateway.key"),grantTerminalToInitialOperator:true}}' "$temporary/config.json" > "$temporary/terminal.json"
settings "$temporary/terminal.json"
HIVE_TEST_POLICIES=$(jq -c --argjson registry "$registry" '.+{"hivexui-registry":$registry}' <<< "$HIVE_TEST_POLICIES") "$ROOT/hive.sh" console-clients add --config "$temporary/terminal.json" --non-interactive --yes > "$temporary/terminal.log" 2>&1 || { cat "$temporary/terminal.log" >&2; fail 'A terminal-granting installation run failed'; }
grep -q 'fresh setup manages hivexui-magnus' "$temporary/terminal.log" || { cat "$temporary/terminal.log" >&2; fail 'The Magnus client was not named as left to fresh setup'; }
grep -q 'Created clients: hivexui-ardentstudio, hivexui-registry' "$temporary/terminal.log" || { cat "$temporary/terminal.log" >&2; fail 'The other clients were not created'; }
jq -e 'all(.clients[];.id!="hivexui-magnus")' "$HIVE_TEST_STORE" >/dev/null || fail 'The Magnus client was created on a terminal-granting installation'
# Oathweave still running without the new policy: refused, nothing changed.
store
HIVE_TEST_POLICIES='{}' refused 'Oathweave runs without the reviewed browser policy for hivexui-magnus' run --yes
jq -e '.clients|length==1' "$HIVE_TEST_STORE" >/dev/null || fail 'A refused run changed the store'
# A store without SUITE_ADMIN, or a conflicting client, is refused and left as it was.
jq '.roles|=map(select(.name!="SUITE_ADMIN"))|.assignments|=map(select(.roleId!="r2"))' "$HIVE_TEST_STORE" > "$temporary/next.json"; mv "$temporary/next.json" "$HIVE_TEST_STORE"
refused 'no SUITE_ADMIN role' run --yes
store
jq '.clients+=[{id:"hivexui-magnus",name:"hivexui-magnus",clientType:"confidential",redirectUris:"[]"}]' "$HIVE_TEST_STORE" > "$temporary/next.json"; mv "$temporary/next.json" "$HIVE_TEST_STORE"
cp "$HIVE_TEST_STORE" "$temporary/conflict.json"
refused 'hivexui-magnus exists and is not a public client' run
refused 'hivexui-magnus exists and is not a public client' run --yes
cmp -s "$HIVE_TEST_STORE" "$temporary/conflict.json" || fail 'A refused run changed the store'
# Suite clients from before are marked first-party, so Oathweave asks no consent: only owned
# public clients with this console callback, and nothing else about them changes.
store
jq '.clients=[{id:"hivexui-oathweave",name:"hivexui-oathweave",clientType:"public",firstParty:false,redirectUris:"[\"https://console.example.com/auth/callback\"]",description:"kept"},
  {id:"hivexui-hivemem",name:"hivexui-hivemem",clientType:"public",firstParty:false,redirectUris:"[\"https://elsewhere.example.com/auth/callback\"]"},
  {id:"hivexui-partner",name:"hivexui-partner",clientType:"public",firstParty:false,redirectUris:"[\"https://console.example.com/auth/callback\"]"},
  {id:"partner-app",name:"partner-app",clientType:"public",firstParty:false,redirectUris:"[\"https://console.example.com/auth/callback\"]"}]' "$HIVE_TEST_STORE" > "$temporary/next.json"; mv "$temporary/next.json" "$HIVE_TEST_STORE"
refused 'Unattended use needs --yes' run
grep -q 'To mark first-party, so that Oathweave asks no consent for them: hivexui-oathweave.' "$temporary/result" || { cat "$temporary/result" >&2; fail 'The client to mark first-party was not named'; }
jq -e '.clients[0].firstParty==false' "$HIVE_TEST_STORE" >/dev/null || fail 'An unconfirmed run marked a client'
run --yes > "$temporary/first-party.log" 2>&1 || { cat "$temporary/first-party.log" >&2; fail 'Marking first-party failed'; }
grep -q 'Marked first-party: hivexui-oathweave' "$temporary/first-party.log" || { cat "$temporary/first-party.log" >&2; fail 'The marked client was not named'; }
jq -e '(.clients[]|select(.id=="hivexui-oathweave")|.firstParty==true and .description=="kept") and (.clients[]|select(.id=="hivexui-hivemem")|.firstParty==false) and (.clients[]|select(.id=="hivexui-partner" or .id=="partner-app")|.firstParty==false)' "$HIVE_TEST_STORE" >/dev/null ||
  fail 'A client the suite does not own, or one with another callback, was marked, or the owned client changed otherwise'
cp "$HIVE_TEST_STORE" "$temporary/first-party.json"
run > "$temporary/first-party-again.log" 2>&1 || { cat "$temporary/first-party-again.log" >&2; fail 'A repeat after marking needed confirmation'; }
grep -q 'Nothing to add' "$temporary/first-party-again.log" && cmp -s <(jq -S . "$HIVE_TEST_STORE") <(jq -S . "$temporary/first-party.json") || fail 'The repeat was not a no-op'
# hive.sh console-clients reads the signed release: with Embermend 0.7.0 the reviewed
# hivexui-embermend policy carries embermend:jobs:recover, so check names the earlier policy Hive
# wrote as one to widen, and accepts the widened one, as post-upgrade (which reads it too) does.
openssl genpkey -algorithm ED25519 -out "$temporary/publisher.key" >/dev/null 2>&1
openssl pkey -in "$temporary/publisher.key" -pubout -out "$temporary/publisher.pub" >/dev/null 2>&1
jq --arg directory "$directory" '.components+={embermend:{host:"control",envFile:($directory+"/config/embermend.env"),configDirectory:($directory+"/config/embermend")},"embermend-worker":{host:"control",envFile:($directory+"/config/embermend-worker.env"),configDirectory:($directory+"/config/embermend-worker")},"embermend-postgres":{host:"control",configDirectory:($directory+"/config/embermend-postgres")}}' "$temporary/config.json" > "$temporary/embermend.json"
jq -n --arg user "$(id -u):$(id -g)" --argjson names "$(jq -c '.components|keys' "$temporary/embermend.json")" '{schema:1,version:"0.1.0",profiles:{core:$names,full:$names},
  components:($names|map({key:.,value:{image:("example.com/"+.+"@sha256:"+("0"*64)),service:{user:$user,healthcheck:{test:["CMD","true"]}}}})|from_entries)} |
  .components.hivexui.kind="static-ui" | .components.ingress.kind="ingress" | .components["oathweave-redis"].kind="datastore" | .components["hivemem-qdrant"].kind="datastore" | .components["embermend-postgres"].kind="datastore" |
  .components["embermend-worker"].image=.components.embermend.image | .components.embermend.version="0.7.0" |
  .components.magnus={image:("example.com/magnus@sha256:"+("0"*64)),version:"3.7.0",embermendProtocol:1,service:{user:$user,healthcheck:{test:["CMD","true"]}}}' > "$temporary/release.json"
source "$ROOT/scripts/suite/test-catalog.sh"; hive_test_catalog "$temporary/release.json"
openssl pkeyutl -sign -inkey "$temporary/publisher.key" -rawin -in "$temporary/release.json" -out "$temporary/release.json.sig"
settings "$temporary/embermend.json"
earlier=$(sed -n "s/^IAM_BROWSER_CLIENT_POLICIES='\(.*\)'$/\1/p" "$directory/config/oathweave.env")
jq -e '."hivexui-embermend".permissions|index("embermend:jobs:recover")|not' <<< "$earlier" >/dev/null || fail 'Without a release the Embermend policy lists embermend:jobs:recover'
# A checkout holding that release as the installation's, run without --manifest, as an operator
# runs it from the retained release checkout.
mkdir -p "$temporary/checkout/releases" "$temporary/checkout/trust"
cp "$ROOT/hive.sh" "$ROOT/LICENSE" "$temporary/checkout/"; cp -R "$ROOT/scripts" "$ROOT/deployment" "$temporary/checkout/"
for entry in "$ROOT"/*; do [[ -e "$temporary/checkout/${entry##*/}" ]] || ln -s "$entry" "$temporary/checkout/${entry##*/}"; done
cp "$temporary/release.json" "$temporary/checkout/releases/0.1.0.json"; cp "$temporary/release.json.sig" "$temporary/checkout/releases/0.1.0.json.sig"
cp "$temporary/publisher.pub" "$temporary/checkout/trust/publisher.pub"
released() { "$temporary/checkout/hive.sh" console-clients check --config "$temporary/embermend.json" --non-interactive; }
HIVE_TEST_POLICIES=$earlier released > "$temporary/jobs-check.log" 2>&1 || true
grep -q 'To add in .*oathweave.env on control: IAM_BROWSER_CLIENT_POLICIES (policies hivexui-embermend)' "$temporary/jobs-check.log" || { cat "$temporary/jobs-check.log" >&2; fail 'console-clients check did not read the release: the earlier Embermend policy is not named for widening'; }
widened=$(jq -c '."hivexui-embermend".permissions+=["embermend:jobs:recover"]' <<< "$earlier")
sed -i "s#^IAM_BROWSER_CLIENT_POLICIES=.*#IAM_BROWSER_CLIENT_POLICIES='$widened'#" "$directory/config/oathweave.env"
HIVE_TEST_POLICIES=$widened released > "$temporary/jobs-widened.log" 2>&1 || true
grep -q 'Browser sign-in settings: nothing to add' "$temporary/jobs-widened.log" && ! grep -q 'hivexui-embermend policy .* is kept' "$temporary/jobs-widened.log" && ! grep -q 'runs without the reviewed browser policy' "$temporary/jobs-widened.log" ||
  { cat "$temporary/jobs-widened.log" >&2; fail 'console-clients check refused the widened Embermend policy of a release with Embermend 0.7.0'; }
# Unknown subcommands are refused before any host is contacted.
: > "$HIVE_TEST_DOCKER_LOG"
refused 'Use: console-clients add' "$ROOT/hive.sh" console-clients remove --config "$temporary/config.json" --non-interactive --yes
[[ ! -s "$HIVE_TEST_DOCKER_LOG" ]] || fail 'A refused subcommand reached the host'
printf 'Passed: console clients created once with the reviewed grants, SUITE_ADMIN extended by exactly their permissions, a no-op repeat that needs no confirmation, and refusals that leave the store unchanged.\n'
