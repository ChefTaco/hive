#!/usr/bin/env bash
# hive.sh skills-executor: an existing installation's HiveSkills Magnus executor moves from the
# static bearer to its Oathweave client, verified before the bearer is retired. Suite-managed
# Magnus end to end, an idempotent rerun, rollback when Magnus refuses the token, a crash between
# steps, an external Magnus held until its operator adds the link, and an unsupported release.
# No container runs: docker is a fixture that plays Compose and the probe, deciding as Magnus 4.0.0
# does (the credential first: an accepted one gets the same answer as the static bearer).
set -Eeuo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
export HIVE_ROOT=$ROOT
temporary=$(mktemp -d)
trap 'rm -rf -- "$temporary"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
export FIXTURE=$temporary
mkdir -p "$temporary/bin"
cat > "$temporary/bin/docker" <<'DOCKER'
#!/usr/bin/env bash
set -euo pipefail
value() { sed -n "s/^$2=//p" "$1" | tail -n 1 | sed "s/^'\(.*\)'$/\1/"; }
case "$1" in
  inspect) printf 'healthy\n'; exit 0;;
  compose) ;;
  *) exit 9;;
esac
compose=$3; directory=$(dirname -- "$compose"); config="$directory/config"; shift 3
case "$1" in
  up) printf '%s\n' "${!#}" >> "$FIXTURE/recreated"; exit 0;;
  ps) printf 'container-%s\n' "${!#}"; exit 0;;
  exec) ;;
  *) exit 9;;
esac
[[ "$2 $3 $4" == '-T hiveskills node' ]] || exit 9
[[ ! -e "$FIXTURE/crash-in-probe" ]] || exit 1
probe=$(cat)
inside() { [[ "$1" == /config/* ]] && printf '%s/hiveskills/%s' "$config" "${1#/config/}"; }
target_answer='{"status":403,"code":"FORBIDDEN","message":"Target is outside this registry executor grant"}'
refused='{"status":403,"code":"FORBIDDEN","message":"This service identity has no HiveSkills executor link or permission"}'
unauthorized='{"status":401,"code":"UNAUTHORIZED","message":"Endpoint-scoped Skills credential required"}'
result='{"token":false,"oathweave":null,"static":null}'
# The static bearer: Magnus holds its digest (suite) or accepts it until its operator removes it.
static_file=$(jq -r '.executor.credentialFile // empty' <<< "$probe")
if [[ -n "$static_file" ]]; then
  file=$(inside "$static_file")
  answer=$unauthorized
  if [[ -f "$file" ]]; then
    digest=$(tr -d '\n' < "$file" | sha256sum | cut -d ' ' -f1)
    if [[ -f "$config/magnus.env" ]]; then
      [[ $(value "$config/magnus.env" MAGNUS_HIVESKILLS_DEPLOYMENTS_JSON | jq -r '."example-registry".tokenSha256 // empty') != "$digest" ]] || answer=$target_answer
    elif [[ ! -e "$FIXTURE/external-static-removed" ]]; then answer=$target_answer; fi
  fi
  result=$(jq -c --argjson answer "$answer" '.static=$answer' <<< "$result")
fi
# The token: Oathweave issues one when it declares the client with the secret HiveSkills reads.
if jq -e '.oathweave!=null' <<< "$probe" >/dev/null; then
  secret_file=$(inside "$(jq -r .oathweave.clientSecretFile <<< "$probe")")
  declared=$(value "$config/oathweave.env" IAM_MACHINE_CLIENT_SECRETS | jq -r '."hiveskills-magnus-executor" // empty')
  if [[ -f "$secret_file" && -n "$declared" && $(tr -d '\n' < "$secret_file") == "$declared" ]] && value "$config/oathweave.env" IAM_MACHINE_CLIENT_POLICIES | jq -e '."hiveskills-magnus-executor".issuer=="browser"' >/dev/null; then
    linked=false
    if [[ -f "$config/magnus.env" ]]; then
      for env in magnus magnus-gateway; do
        value "$config/$env.env" MAGNUS_OATHWEAVE_IDENTITIES_JSON | jq -e 'any(.[]; .subject=="hiveskills-magnus-executor" and .role=="HIVESKILLS_SERVICE" and .localUserId=="example-registry")' >/dev/null || continue 2
      done
      linked=true
    elif [[ -e "$FIXTURE/external-linked" ]]; then linked=true; fi
    answer=$refused
    if [[ "$linked" == true && ! -e "$FIXTURE/magnus-refuses" ]]; then answer=$target_answer; fi
    result=$(jq -c --argjson answer "$answer" '.token=true|.oathweave=$answer' <<< "$result")
  else result=$(jq -c '.tokenStatus=401' <<< "$result"); fi
fi
printf '%s\n' "$result"
DOCKER
chmod 700 "$temporary/bin/docker"
export PATH="$temporary/bin:$PATH"
hive_die() { printf 'Hive: %s\n' "$*" >&2; exit 1; }
value() { sed -n "s/^$2=//p" "$1" | tail -n 1 | sed "s/^'\(.*\)'$/\1/"; }
static_token=obviously-fake-static-executor-bearer-0123456789
plan=$(printf 'd%.0s' {1..64})

setup() { # NAME external|suite
  directory="$temporary/$1"; config="$directory/config"; rm -rf -- "$directory" "$temporary/$1.json" "$temporary/skills-executor.json"*
  rm -f "$temporary/recreated" "$temporary/external-linked" "$temporary/magnus-refuses" "$temporary/external-static-removed" "$temporary/crash-in-probe"
  mkdir -p -m 700 "$config/hiveskills" "$config/oathweave" "$config/.initializer"
  printf '%s\n' "$static_token" > "$config/hiveskills/skills-executor"; chmod 600 "$config/hiveskills/skills-executor"
  printf 'HIVE_SKILLS_PORT=4030\nHIVE_SKILLS_MAGNUS_EXECUTOR_JSON={"url":"https://magnus.example.com:4000","credentialFile":"/config/skills-executor"}\nHIVE_SKILLS_ADMIN_USERS=admin\n' > "$config/hiveskills.env"
  printf "IAM_BROWSER_ISSUER=https://hive.example.com/api/oathweave\nIAM_MACHINE_CLIENT_POLICIES={\"ardentstudio-magnus\":{\"audience\":\"magnus\",\"permissions\":[\"magnus:ardent\"],\"lifetimeSeconds\":300,\"rotationOwner\":\"hive-suite\",\"issuer\":\"browser\"}}\nIAM_MACHINE_CLIENT_SECRETS={\"ardentstudio-magnus\":\"fake-studio-client-secret-0123456789abcdef\"}\nCOOKIE_SECRET=fake-cookie-secret\n" > "$config/oathweave.env"
  local services='{oathweave:{env_file:[($c+"/oathweave.env")]},hiveskills:{env_file:[($c+"/hiveskills.env")]}}' components='{oathweave:{host:"control"},hiveskills:{host:"control"},"hive-registry":{host:"control"}}'
  if [[ "$2" == suite ]]; then
    digest=$(printf '%s' "$static_token" | sha256sum | cut -d ' ' -f1)
    for name in magnus magnus-gateway; do
      printf 'OATHWEAVE_ISSUER=https://hive.example.com/api/oathweave\nMAGNUS_OATHWEAVE_IDENTITIES_JSON=[{"issuer":"https://hive.example.com/api/oathweave","subject":"operator-subject","localUserId":"magnus-admin","role":"ADMIN"}]\n' > "$config/$name.env"
    done
    printf 'MAGNUS_HIVESKILLS_DEPLOYMENTS_JSON={"example-registry":{"tokenSha256":"%s","targets":{"example-profile":{"nodeId":"node-1","agentTarget":"native-1"}}}}\nAPI_SECRET=fake-magnus-api-secret\n' "$digest" >> "$config/magnus.env"
    services='{oathweave:{env_file:[($c+"/oathweave.env")]},hiveskills:{env_file:[($c+"/hiveskills.env")]},magnus:{env_file:[($c+"/magnus.env")]},"magnus-gateway":{env_file:[($c+"/magnus-gateway.env")]}}'
    components='{oathweave:{host:"control"},hiveskills:{host:"control"},magnus:{host:"control"},"magnus-gateway":{host:"control"},"hive-registry":{host:"control"}}'
  fi
  chmod 600 "$config/"*.env
  jq -n --arg c "$config" "{services:$services}" > "$directory/compose.json"
  jq -n --arg d "$directory" --argjson components "$(jq -n "$components")" --arg external "$2" '{schema:1,installation:"example-suite",release:"9.9.9",origin:"https://hive.example.com",
    hosts:{control:{target:"local",directory:$d}},components:$components,agents:[],inference:[]}
    + (if $external=="external" then {external:{magnus:{url:"https://magnus.example.com:4000"}}} else {} end)' > "$temporary/$1.json"
  jq -n --arg c "$config" '{schema:1,phase:"complete",files:{($c+"/oathweave.env"):"x",($c+"/hiveskills.env"):"x"}}' > "$config/.initializer/receipt.json"
  local sha
  sha=$(source "$ROOT/scripts/suite/input-artifacts-host.sh"; deployment_inputs_digest "$directory/compose.json")
  jq -n --arg plan "$plan" --arg sha "$sha" '{schema:1,plan:$plan,version:"9.9.9",deploymentInputSHA256:$sha}' > "$directory/receipt.json"
  jq -n --arg sha "$sha" '{schema:1,sha256:$sha}' > "$directory/deployment-inputs.$plan.json"
  HIVE_CONFIG="$temporary/$1.json"
}
release() { jq -n --arg magnus "$1" --arg skills "$2" '{components:{magnus:{version:$magnus},"magnus-gateway":{version:$magnus},hiveskills:{version:$skills}}}' > "$temporary/release.json"; }
snapshot() { (cd "$directory" && find . -type f ! -path './.skills-executor/*' ! -name controller.lock -print0 | sort -z | xargs -0 sha256sum); }
migrate() { # [COMMAND]
  (
    controller_pid=$BASHPID
    source "$ROOT/scripts/suite/controller.sh"; source "$ROOT/scripts/suite/skills-executor.sh"
    HIVE_ROOT=$ROOT HIVE_MANIFEST=$temporary/release.json HIVE_ID=example-suite HIVE_VERSION=9.9.9 HIVE_CONFIRMED=true HIVE_OPERATOR_CONFIG=$HIVE_CONFIG
    hive_lifecycle() { printf 'lifecycle %s %s\n' "$1" "$HIVE_ARCHIVE" >> "$temporary/lifecycle"; }
    # The host request as hive_host sends it, run here.
    hive_host() {
      jq -nc --arg host "$1" --argjson request "$HIVE_SKILLS_EXECUTOR_INPUT" --slurpfile c "$HIVE_CONFIG" \
        '{directory:$c[0].hosts[$host].directory,host:$host,installation:$c[0].installation,origin:$c[0].origin,placements:($c[0].components|with_entries(select(.value.host==$host))),skillsExecutor:$request}' |
        bash -c "$2"
      # Crash injection: the controller dies right after a step, before its journal records it.
      if [[ -n "${CRASH_AFTER:-}" && $(jq -r .step <<< "$HIVE_SKILLS_EXECUTOR_INPUT") == "$CRASH_AFTER" ]]; then kill -KILL "$controller_pid"; fi
    }
    hive_skills_executor_command "${1:-migrate}"
  )
}
release 4.0.0 1.12.0

# ---- Suite-managed Magnus, end to end ----
setup suite suite
before=$(snapshot)
migrate > "$temporary/suite.log" 2>&1 || { cat "$temporary/suite.log" >&2; fail 'The suite migration failed'; }
journal="$temporary/skills-executor.json"
jq -e '.phase=="complete" and .registry=="example-registry" and .target=="example-profile" and (.backup|startswith("pre-skills-executor-"))' "$journal" >/dev/null || fail 'The journal is not complete'
grep -q '^lifecycle backup pre-skills-executor-' "$temporary/lifecycle" || fail 'No backup was taken first'
secret=$(cat "$config/.credentials/hiveskills-magnus-executor")
[[ "$secret" =~ ^[0-9a-f]{64}$ && $(stat -c %a "$config/.credentials/hiveskills-magnus-executor") == 600 ]] || fail 'The client secret is not a protected generated value'
value "$config/oathweave.env" IAM_MACHINE_CLIENT_POLICIES | jq -e '."hiveskills-magnus-executor"=={audience:"magnus",permissions:["magnus:hiveskills"],lifetimeSeconds:300,rotationOwner:"hive-suite",issuer:"browser"} and ."ardentstudio-magnus"!=null' >/dev/null || fail 'Oathweave lacks the reviewed client policy, or lost another'
value "$config/oathweave.env" IAM_MACHINE_CLIENT_SECRETS | jq -e --arg secret "$secret" '."hiveskills-magnus-executor"==$secret and ."ardentstudio-magnus"=="fake-studio-client-secret-0123456789abcdef"' >/dev/null || fail 'Oathweave lacks the client secret, or lost another'
cmp -s <(printf '%s\n' "$secret") "$config/hiveskills/skills-executor-client-secret" && [[ $(stat -c %a "$config/hiveskills/skills-executor-client-secret") == 600 ]] || fail 'HiveSkills lacks its owner-only copy of the secret'
for name in magnus magnus-gateway; do
  value "$config/$name.env" MAGNUS_OATHWEAVE_IDENTITIES_JSON | jq -e '.[1]=={issuer:"https://hive.example.com/api/oathweave",subject:"hiveskills-magnus-executor",localUserId:"example-registry",role:"HIVESKILLS_SERVICE"} and .[0].role=="ADMIN" and length==2' >/dev/null || fail "$name lacks the link"
done
value "$config/hiveskills.env" HIVE_SKILLS_MAGNUS_EXECUTOR_JSON | jq -e '.==({url:"https://magnus.example.com:4000",oathweave:{tokenUrl:"https://oathweave:4200/api/v1/oauth/token",clientId:"hiveskills-magnus-executor",clientSecretFile:"/config/skills-executor-client-secret",audience:"magnus",scope:"magnus:hiveskills"}})' >/dev/null || fail 'HiveSkills does not use the client alone'
[[ ! -e "$config/hiveskills/skills-executor" ]] || fail 'The static bearer file stayed'
grep -rlqF "$static_token" "$directory/.skills-executor/$(jq -r .migration "$journal")/files" || fail 'The static bearer was not kept with the copies'
value "$config/magnus.env" MAGNUS_HIVESKILLS_DEPLOYMENTS_JSON | jq -e '."example-registry"|((has("tokenSha256")|not) and .targets["example-profile"].nodeId=="node-1")' >/dev/null || fail 'The grant kept the static digest, or lost its targets'
grep -qx 'HIVE_SKILLS_PORT=4030' "$config/hiveskills.env" && grep -qx 'API_SECRET=fake-magnus-api-secret' "$config/magnus.env" && grep -qx 'COOKIE_SECRET=fake-cookie-secret' "$config/oathweave.env" || fail 'Another setting changed'
[[ $(sed -n 2p "$config/hiveskills.env") == HIVE_SKILLS_MAGNUS_EXECUTOR_JSON=* ]] || fail 'The executor line moved'
for file in oathweave.env hiveskills.env; do
  jq -e --arg path "$config/$file" --arg sha "$(sha256sum "$config/$file" | cut -d ' ' -f1)" '.files[$path]==$sha' "$config/.initializer/receipt.json" >/dev/null || fail "The initializer record of $file did not follow"
done
now=$(source "$ROOT/scripts/suite/input-artifacts-host.sh"; directory=$directory deployment_inputs_digest "$directory/compose.json")
[[ $(jq -r .deploymentInputSHA256 "$directory/receipt.json") == "$now" && $(jq -r .sha256 "$directory/deployment-inputs.$plan.json") == "$now" ]] || { echo "now=$now receipt=$(jq -r .deploymentInputSHA256 "$directory/receipt.json") pin=$(jq -r .sha256 "$directory/deployment-inputs.$plan.json")" >&2; fail "The active plan pin did not follow"; }
[[ $(sort -u "$temporary/recreated" | paste -sd ' ') == 'hiveskills magnus magnus-gateway oathweave' ]] || fail "The changed services were not recreated: $(sort -u "$temporary/recreated" | paste -sd ' ')"
if grep -qF "$secret" "$temporary/suite.log" || grep -qF "$static_token" "$temporary/suite.log"; then fail 'A secret was printed'; fi
grep -q 'the static bearer is retired' "$temporary/suite.log" || fail 'The result was not reported'
# A rerun changes nothing.
after=$(snapshot); : > "$temporary/recreated"
migrate > "$temporary/rerun.log" 2>&1 || fail 'A rerun failed'
grep -q 'already reaches Magnus with its Oathweave client' "$temporary/rerun.log" && [[ $(snapshot) == "$after" && ! -s "$temporary/recreated" ]] || fail 'A rerun changed something'
# The explicit rollback puts every file back as it was.
migrate rollback > "$temporary/rollback.log" 2>&1 || { cat "$temporary/rollback.log" >&2; fail 'The rollback failed'; }
[[ $(snapshot) == "$before" ]] || { diff <(printf '%s\n' "$before") <(snapshot) >&2; fail 'The rollback did not restore every file'; }
jq -e '.phase=="rolled-back"' "$journal" >/dev/null || fail 'The rollback was not journaled'

# ---- Magnus refuses the token: everything goes back, the static bearer works ----
setup refused suite
before=$(snapshot); touch "$temporary/magnus-refuses"
if migrate > "$temporary/refused.log" 2>&1; then fail 'A refused token was accepted'; fi
grep -q 'Rolling back to the static executor credential: Magnus refused the Oathweave token' "$temporary/refused.log" || { cat "$temporary/refused.log" >&2; fail 'The refusal was not reported'; }
[[ $(snapshot) == "$before" ]] || { diff <(printf '%s\n' "$before") <(snapshot) >&2; fail 'A refused token left a change'; }
jq -e '.phase=="rolled-back"' "$journal" >/dev/null || fail 'The rollback was not journaled'
# A later attempt starts afresh and succeeds once Magnus accepts the token.
rm -f "$temporary/magnus-refuses"
migrate > "$temporary/retry.log" 2>&1 || { cat "$temporary/retry.log" >&2; fail 'The retry after a rollback failed'; }
jq -e '.phase=="complete"' "$journal" >/dev/null && compgen -G "$temporary/skills-executor.json.rolled-back-*" >/dev/null || fail 'The retry did not complete, or the rolled-back journal was not kept'

# ---- A crash between steps: the rerun finishes exactly the change ----
setup crash suite
for crash in identity link switch retire-static; do
  if CRASH_AFTER=$crash migrate > "$temporary/crash.log" 2>&1; then fail "The crash after $crash did not interrupt"; fi
done
migrate > "$temporary/crash-rerun.log" 2>&1 || { cat "$temporary/crash-rerun.log" >&2; fail 'The rerun after crashes failed'; }
jq -e '.phase=="complete"' "$journal" >/dev/null || fail 'The rerun after crashes did not complete'
for name in magnus magnus-gateway; do
  [[ $(value "$config/$name.env" MAGNUS_OATHWEAVE_IDENTITIES_JSON | jq '[.[]|select(.subject=="hiveskills-magnus-executor")]|length') == 1 ]] || fail "$name holds the link more than once after crashes"
done
[[ $(value "$config/oathweave.env" IAM_MACHINE_CLIENT_SECRETS | jq -r '."hiveskills-magnus-executor"') == "$(cat "$config/.credentials/hiveskills-magnus-executor")" ]] || fail 'The crashes rotated the client secret'
value "$config/hiveskills.env" HIVE_SKILLS_MAGNUS_EXECUTOR_JSON | jq -e '(has("credentialFile")|not) and .oathweave.clientId=="hiveskills-magnus-executor"' >/dev/null || fail 'The crashes left HiveSkills half moved'

# ---- An external Magnus: held until its operator adds the link ----
setup external external
# Hive cannot read an external Magnus's grants: the registry ID is named.
if migrate > "$temporary/external.log" 2>&1; then fail 'An external Magnus without a registry ID was accepted'; fi
grep -q -- '--registry-id ID' "$temporary/external.log" && [[ ! -e "$journal" ]] || fail 'The missing registry ID was not asked for'
export HIVE_SKILLS_EXECUTOR_REGISTRY=example-registry
status=0; migrate > "$temporary/external.log" 2>&1 || status=$?
[[ "$status" == 2 ]] || { cat "$temporary/external.log" >&2; fail "An external Magnus without the link did not hold (status $status)"; }
grep -qF '{"issuer":"https://hive.example.com/api/oathweave","subject":"hiveskills-magnus-executor","localUserId":"example-registry","role":"HIVESKILLS_SERVICE"}' "$temporary/external.log" || fail 'The operator was not given the exact link'
grep -q 'needs Magnus later than 3.6.0' "$temporary/external.log" || fail 'The Magnus version needed was not named'
jq -e '.phase=="link-pending" and .external==true' "$journal" >/dev/null || fail 'The hold was not journaled'
value "$config/hiveskills.env" HIVE_SKILLS_MAGNUS_EXECUTOR_JSON | jq -e '(has("oathweave")|not) and .credentialFile=="/config/skills-executor"' >/dev/null || fail 'HiveSkills changed before the link worked'
# A repeat before the link is in place holds again, changing nothing.
held=$(snapshot); status=0; migrate > /dev/null 2>&1 || status=$?
[[ "$status" == 2 && $(snapshot) == "$held" ]] || fail 'A repeat while held changed something'
touch "$temporary/external-linked"
migrate > "$temporary/external-done.log" 2>&1 || { cat "$temporary/external-done.log" >&2; fail 'The external migration did not complete once linked'; }
jq -e '.phase=="complete"' "$journal" >/dev/null || fail 'The external migration was not journaled complete'
grep -q 'Remove "tokenSha256" from registry example-registry' "$temporary/external-done.log" || fail 'The operator was not told to retire the static digest there'
value "$config/hiveskills.env" HIVE_SKILLS_MAGNUS_EXECUTOR_JSON | jq -e '(has("credentialFile")|not) and .oathweave!=null' >/dev/null && [[ ! -e "$config/hiveskills/skills-executor" ]] || fail 'HiveSkills kept the static bearer'
[[ ! -e "$config/magnus.env" ]] || fail 'A local Magnus environment was written for an external Magnus'

unset HIVE_SKILLS_EXECUTOR_REGISTRY

# ---- Refusals ----
release 3.6.0 1.12.0; setup old suite
if migrate > "$temporary/old.log" 2>&1; then fail 'Magnus 3.6.0 was accepted'; fi
grep -q 'needs a release that pins a Magnus later than 3.6.0 and a HiveSkills later than 1.11.1' "$temporary/old.log" && [[ ! -e "$journal" ]] || fail 'The unsupported release was not refused clearly'
release 4.0.0 1.11.1
if migrate > "$temporary/old.log" 2>&1; then fail 'HiveSkills 1.11.1 was accepted'; fi
release 4.0.0 1.12.0
# Magnus does not accept the static bearer now: nothing is changed.
setup broken suite; before=$(snapshot); printf 'another-fake-static-bearer-0123456789abc\n' > "$config/hiveskills/skills-executor"; before=$(snapshot)
if migrate > "$temporary/broken.log" 2>&1; then fail 'A broken static bearer was accepted'; fi
grep -q 'does not accept HiveSkills'"'"'s static bearer now' "$temporary/broken.log" && [[ $(snapshot) == "$before" && ! -e "$journal" ]] || { cat "$temporary/broken.log" >&2; fail 'A broken static bearer was not refused before any change'; }
# HiveSkills and Oathweave on different hosts keep the static bearer.
setup split suite
jq '.hosts.other={target:"local",directory:"/opt/other"} | .components.oathweave.host="other"' "$HIVE_CONFIG" > "$temporary/split2.json"; HIVE_CONFIG=$temporary/split2.json
if migrate > "$temporary/split.log" 2>&1; then fail 'A split HiveSkills and Oathweave were accepted'; fi
grep -q 'run on different hosts' "$temporary/split.log" || fail 'The split placement was not refused clearly'
# Wired into the controller.
grep -q 'skills-executor) hive_need openssl' "$ROOT/scripts/suite/controller.sh" && grep -q 'skillsExecutor:\$skillsExecutor' "$ROOT/scripts/suite/host-request.jq" &&
  grep -q 'scripts/suite/skills-executor-host.sh' <(sed -n '/^hive_runtime_files() {$/,/^}$/p' "$ROOT/scripts/suite/controller.sh") || fail 'The command is not wired'
printf 'Passed: the HiveSkills executor moves to its Oathweave client with a suite or an external Magnus, verified before the static bearer is retired, rolls back when Magnus refuses the token, finishes after a crash, reruns as a no-op and refuses unsupported releases.\n'
