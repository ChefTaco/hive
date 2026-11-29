#!/usr/bin/env bash
# hive.sh skills-executor: an existing installation's HiveSkills Magnus executor moves from the
# static bearer to its Oathweave client, verified before the bearer is retired. Suite-managed
# Magnus end to end, an idempotent rerun, rollback (also after later edits), Magnus refusing the
# token, Magnus down or unconfigured, a secret HiveSkills could not read, a fallback in
# HiveSkills's log, a busy host, crashes between steps and inside a copy, an external Magnus with
# two registries held until its operator adds the right link, a completed journal the live state
# no longer matches, skills-prepare after the move, and unsupported releases. No container runs:
# docker is skills-executor-fixture.py, which answers as Magnus 4.0.0 does.
set -Eeuo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
export HIVE_ROOT=$ROOT
temporary=$(mktemp -d)
trap 'rm -rf -- "$temporary"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
export FIXTURE=$temporary
mkdir -p "$temporary/bin"
printf '#!/usr/bin/env bash\nexec python3 %q "$@"\n' "$ROOT/scripts/suite/skills-executor-fixture.py" > "$temporary/bin/docker"
chmod 700 "$temporary/bin/docker"
export PATH="$temporary/bin:$PATH"
value() { sed -n "s/^$2=//p" "$1" | tail -n 1 | sed "s/^'\(.*\)'$/\1/"; }
static_token=obviously-fake-static-executor-bearer-0123456789
digest=$(printf '%s' "$static_token" | sha256sum | cut -d ' ' -f1)
plan=$(printf 'd%.0s' {1..64})
journal="$temporary/skills-executor.json"

setup() { # NAME external|suite
  directory="$temporary/$1"; config="$directory/config"; rm -rf -- "$directory" "$temporary/$1.json" "$temporary/skills-executor.json"*
  rm -f "$temporary"/{recreated,magnus-down,magnus-unconfigured,jobs-down,magnus-refuses,crash-in-probe,logs-fail,foreign-owner,hiveskills-targets,hiveskills-log,external-grants.json,external-links.json,lifecycle,magnus-config}
  mkdir -p -m 700 "$config/hiveskills" "$config/oathweave" "$config/.initializer"
  printf '%s\n' "$static_token" > "$config/hiveskills/skills-executor"; chmod 600 "$config/hiveskills/skills-executor"
  printf 'HIVE_SKILLS_PORT=4030\nHIVE_SKILLS_MAGNUS_EXECUTOR_JSON={"url":"https://magnus.example.com:4000","credentialFile":"/config/skills-executor"}\nHIVE_SKILLS_ADMIN_USERS=admin\n' > "$config/hiveskills.env"
  printf "IAM_BROWSER_ISSUER=https://hive.example.com/api/oathweave\nIAM_MACHINE_CLIENT_POLICIES={\"ardentstudio-magnus\":{\"audience\":\"magnus\",\"permissions\":[\"magnus:ardent\"],\"lifetimeSeconds\":300,\"rotationOwner\":\"hive-suite\",\"issuer\":\"browser\"}}\nIAM_MACHINE_CLIENT_SECRETS={\"ardentstudio-magnus\":\"fake-studio-client-secret-0123456789abcdef\"}\nCOOKIE_SECRET=fake-cookie-secret\n" > "$config/oathweave.env"
  local services='{oathweave:{env_file:[($c+"/oathweave.env")]},hiveskills:{env_file:[($c+"/hiveskills.env")]}}' components='{oathweave:{host:"control"},hiveskills:{host:"control"},"hive-registry":{host:"control"}}'
  if [[ "$2" == suite ]]; then
    for name in magnus magnus-gateway; do
      printf 'OATHWEAVE_ISSUER=https://hive.example.com/api/oathweave\nMAGNUS_OATHWEAVE_IDENTITIES_JSON=[{"issuer":"https://hive.example.com/api/oathweave","subject":"operator-subject","localUserId":"magnus-admin","role":"ADMIN"}]\n' > "$config/$name.env"
    done
    printf 'MAGNUS_HIVESKILLS_DEPLOYMENTS_JSON={"example-registry":{"tokenSha256":"%s","targets":{"example-profile":{"nodeId":"node-1","agentTarget":"native-1"}}}}\nAPI_SECRET=fake-magnus-api-secret\n' "$digest" >> "$config/magnus.env"
    services='{oathweave:{env_file:[($c+"/oathweave.env")]},hiveskills:{env_file:[($c+"/hiveskills.env")]},magnus:{env_file:[($c+"/magnus.env")]},"magnus-gateway":{env_file:[($c+"/magnus-gateway.env")]}}'
    components='{oathweave:{host:"control"},hiveskills:{host:"control"},magnus:{host:"control"},"magnus-gateway":{host:"control"},"hive-registry":{host:"control"}}'
  else
    # An external Magnus with two registries; HiveSkills's static bearer is example-registry's.
    jq -n --arg digest "$digest" '{"example-registry":{tokenSha256:$digest,targets:{"example-profile":{nodeId:"node-1",agentTarget:"native-1"}}},
      "other-registry":{tokenSha256:("0"*64),targets:{"other-profile":{nodeId:"node-2",agentTarget:"native-2"}}}}' > "$temporary/external-grants.json"
    printf 'example-profile\n' > "$temporary/hiveskills-targets"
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
# Magnus and its gateway on a second host, "fleet", which sorts after "control".
split_magnus() {
  local sha place
  fleet="$temporary/$1-fleet"; rm -rf -- "$fleet"; mkdir -p -m 700 "$fleet/config"
  mv "$config/magnus.env" "$config/magnus-gateway.env" "$fleet/config/"
  jq -n --arg c "$fleet/config" '{services:{magnus:{env_file:[($c+"/magnus.env")]},"magnus-gateway":{env_file:[($c+"/magnus-gateway.env")]}}}' > "$fleet/compose.json"
  jq '.services|=with_entries(select(.key=="oathweave" or .key=="hiveskills"))' "$directory/compose.json" > "$directory/compose.next"; mv "$directory/compose.next" "$directory/compose.json"
  for place in "$directory" "$fleet"; do
    sha=$(source "$ROOT/scripts/suite/input-artifacts-host.sh"; deployment_inputs_digest "$place/compose.json")
    jq -n --arg plan "$plan" --arg sha "$sha" '{schema:1,plan:$plan,version:"9.9.9",deploymentInputSHA256:$sha}' > "$place/receipt.json"
    jq -n --arg sha "$sha" '{schema:1,sha256:$sha}' > "$place/deployment-inputs.$plan.json"
  done
  jq --arg d "$fleet" '.hosts.fleet={target:"local",directory:$d} | .components.magnus.host="fleet" | .components["magnus-gateway"].host="fleet"' "$HIVE_CONFIG" > "$HIVE_CONFIG.next"; mv "$HIVE_CONFIG.next" "$HIVE_CONFIG"
  printf '%s\n' "$fleet/config" > "$temporary/magnus-config"
}
fleet_snapshot() { (cd "$fleet" && find . -type f ! -path './.skills-executor/*' ! -name controller.lock -print0 | sort -z | xargs -0 sha256sum); }
copies() { printf '%s/.skills-executor/%s/files' "$directory" "$(jq -r .migration "$journal")"; }
# The controller with hive_host run here. HOOK_STEP and HOOK: a shell snippet run right after that
# host step (kill -KILL "$controller_pid" is a crash before the journal records the step).
migrate() { # [COMMAND]
  (
    controller_pid=$BASHPID
    source "$ROOT/scripts/suite/controller.sh"; source "$ROOT/scripts/suite/skills-integration.sh"; source "$ROOT/scripts/suite/skills-executor.sh"
    HIVE_ROOT=$ROOT HIVE_MANIFEST=$temporary/release.json HIVE_ID=example-suite HIVE_VERSION=9.9.9 HIVE_CONFIRMED=true HIVE_OPERATOR_CONFIG=$HIVE_CONFIG
    hive_lifecycle() { printf 'lifecycle %s %s\n' "$1" "$HIVE_ARCHIVE" >> "$temporary/lifecycle"; }
    hive_host() {
      local status=0
      jq -nc --arg host "$1" --argjson request "$HIVE_SKILLS_EXECUTOR_INPUT" --slurpfile c "$HIVE_CONFIG" \
        '{directory:$c[0].hosts[$host].directory,host:$host,installation:$c[0].installation,origin:$c[0].origin,placements:($c[0].components|with_entries(select(.value.host==$host))),skillsExecutor:$request}' |
        bash -c "$2" || status=$?
      if [[ -n "${HOOK_STEP:-}" && $(jq -r .step <<< "$HIVE_SKILLS_EXECUTOR_INPUT") == "$HOOK_STEP" ]]; then eval "$HOOK"; fi
      return "$status"
    }
    hive_skills_executor_command "${1:-migrate}"
  )
}
release 4.0.0 1.12.0

# ---- Suite-managed Magnus, end to end ----
setup suite suite
chmod 400 "$config/hiveskills/skills-executor"
before=$(snapshot)
migrate > "$temporary/suite.log" 2>&1 || { cat "$temporary/suite.log" >&2; fail 'The suite migration failed'; }
jq -e '.phase=="complete" and .registry=="example-registry" and .target=="example-profile" and (.backup|startswith("pre-skills-executor-")) and (.switchedAt|type=="string")' "$journal" >/dev/null || fail 'The journal is not complete'
grep -q '^lifecycle backup pre-skills-executor-' "$temporary/lifecycle" || fail 'No backup was taken first'
secret=$(cat "$config/.credentials/hiveskills-magnus-executor")
[[ "$secret" =~ ^[0-9a-f]{64}$ && $(stat -c %a "$config/.credentials/hiveskills-magnus-executor") == 600 ]] || fail 'The client secret is not a protected generated value'
value "$config/oathweave.env" IAM_MACHINE_CLIENT_POLICIES | jq -e '."hiveskills-magnus-executor"=={audience:"magnus",permissions:["magnus:hiveskills"],lifetimeSeconds:300,rotationOwner:"hive-suite",issuer:"browser"} and ."ardentstudio-magnus"!=null' >/dev/null || fail 'Oathweave lacks the reviewed client policy, or lost another'
value "$config/oathweave.env" IAM_MACHINE_CLIENT_SECRETS | jq -e --arg secret "$secret" '."hiveskills-magnus-executor"==$secret and ."ardentstudio-magnus"=="fake-studio-client-secret-0123456789abcdef"' >/dev/null || fail 'Oathweave lacks the client secret, or lost another'
# The copy HiveSkills reads takes the static credential's owner and mode (400 here).
cmp -s <(printf '%s\n' "$secret") "$config/hiveskills/skills-executor-client-secret" && [[ $(stat -c %a "$config/hiveskills/skills-executor-client-secret") == 400 ]] || fail 'HiveSkills lacks its copy of the secret, protected like its static credential'
for name in magnus magnus-gateway; do
  value "$config/$name.env" MAGNUS_OATHWEAVE_IDENTITIES_JSON | jq -e '.[1]=={issuer:"https://hive.example.com/api/oathweave",subject:"hiveskills-magnus-executor",localUserId:"example-registry",role:"HIVESKILLS_SERVICE"} and .[0].role=="ADMIN" and length==2' >/dev/null || fail "$name lacks the link"
done
value "$config/hiveskills.env" HIVE_SKILLS_MAGNUS_EXECUTOR_JSON | jq -e '.==({url:"https://magnus.example.com:4000",oathweave:{tokenUrl:"https://oathweave:4200/api/v1/oauth/token",clientId:"hiveskills-magnus-executor",clientSecretFile:"/config/skills-executor-client-secret",audience:"magnus",scope:"magnus:hiveskills"}})' >/dev/null || fail 'HiveSkills does not use the client alone'
[[ ! -e "$config/hiveskills/skills-executor" ]] || fail 'The static bearer file stayed'
grep -rlqF "$static_token" "$(copies)" || fail 'The static bearer was not kept with the copies'
value "$config/magnus.env" MAGNUS_HIVESKILLS_DEPLOYMENTS_JSON | jq -e '."example-registry"|((has("tokenSha256")|not) and .targets["example-profile"].nodeId=="node-1")' >/dev/null || fail 'The grant kept the static digest, or lost its targets'
grep -qx 'HIVE_SKILLS_PORT=4030' "$config/hiveskills.env" && grep -qx 'API_SECRET=fake-magnus-api-secret' "$config/magnus.env" && grep -qx 'COOKIE_SECRET=fake-cookie-secret' "$config/oathweave.env" || fail 'Another setting changed'
[[ $(sed -n 2p "$config/hiveskills.env") == HIVE_SKILLS_MAGNUS_EXECUTOR_JSON=* ]] || fail 'The executor line moved'
for file in oathweave.env hiveskills.env; do
  jq -e --arg path "$config/$file" --arg sha "$(sha256sum "$config/$file" | cut -d ' ' -f1)" '.files[$path]==$sha' "$config/.initializer/receipt.json" >/dev/null || fail "The initializer record of $file did not follow"
done
now=$(source "$ROOT/scripts/suite/input-artifacts-host.sh"; directory=$directory deployment_inputs_digest "$directory/compose.json")
[[ $(jq -r .deploymentInputSHA256 "$directory/receipt.json") == "$now" && $(jq -r .sha256 "$directory/deployment-inputs.$plan.json") == "$now" ]] || fail 'The active plan pin did not follow'
[[ $(sort -u "$temporary/recreated" | paste -sd ' ') == 'hiveskills magnus magnus-gateway oathweave' ]] || fail "The changed services were not recreated: $(sort -u "$temporary/recreated" | paste -sd ' ')"
if grep -qF "$secret" "$temporary/suite.log" || grep -qF "$static_token" "$temporary/suite.log"; then fail 'A secret was printed'; fi
grep -q 'the static bearer is retired' "$temporary/suite.log" && grep -q 'Oathweave is now required' "$temporary/suite.log" || fail 'The result was not reported'
# A rerun changes nothing.
after=$(snapshot); : > "$temporary/recreated"
migrate > "$temporary/rerun.log" 2>&1 || fail 'A rerun failed'
grep -q 'already reaches Magnus with its Oathweave client' "$temporary/rerun.log" && [[ $(snapshot) == "$after" && ! -s "$temporary/recreated" ]] || fail 'A rerun changed something'
# The explicit rollback puts every file back as it was.
migrate rollback > "$temporary/rollback.log" 2>&1 || { cat "$temporary/rollback.log" >&2; fail 'The rollback failed'; }
[[ $(snapshot) == "$before" ]] || { diff <(printf '%s\n' "$before") <(snapshot) >&2; fail 'The rollback did not restore every file'; }
jq -e '.phase=="rolled-back"' "$journal" >/dev/null || fail 'The rollback was not journaled'

# ---- Rollback after later edits: only what the migration wrote goes back ----
setup later suite
before_oathweave=$(cat "$config/oathweave.env")
migrate > "$temporary/later.log" 2>&1 || { cat "$temporary/later.log" >&2; fail 'The migration before the later edit failed'; }
printf 'LATER_SETTING=kept\n' >> "$config/oathweave.env"
migrate rollback > "$temporary/later-rollback.log" 2>&1 || { cat "$temporary/later-rollback.log" >&2; fail 'The rollback after a later edit failed'; }
[[ $(cat "$config/oathweave.env") == "$before_oathweave"$'\n'"LATER_SETTING=kept" ]] || { cat "$config/oathweave.env" >&2; fail 'The rollback lost the later edit, or kept the client'; }
jq -e --arg path "$config/oathweave.env" --arg sha "$(sha256sum "$config/oathweave.env" | cut -d ' ' -f1)" '.files[$path]==$sha' "$config/.initializer/receipt.json" >/dev/null || fail 'The initializer record did not follow the partial restore'
value "$config/hiveskills.env" HIVE_SKILLS_MAGNUS_EXECUTOR_JSON | jq -e '.credentialFile=="/config/skills-executor" and (has("oathweave")|not)' >/dev/null && [[ -f "$config/hiveskills/skills-executor" ]] || fail 'HiveSkills did not get the static bearer back'
# A setting the migration wrote and someone changed since is refused, never overwritten.
setup edited suite
migrate > /dev/null 2>&1 || fail 'The migration before the conflicting edit failed'
sed -i 's/^IAM_MACHINE_CLIENT_SECRETS=.*/IAM_MACHINE_CLIENT_SECRETS={"hand-edited":"fake-hand-edited-secret-0123456789"}/' "$config/oathweave.env"
edited=$(cat "$config/oathweave.env")
if migrate rollback > "$temporary/edited.log" 2>&1; then fail 'A rollback overwrote a setting changed since'; fi
grep -q 'and so did IAM_MACHINE_CLIENT_SECRETS, which it wrote; restore that setting by hand' "$temporary/edited.log" && [[ $(cat "$config/oathweave.env") == "$edited" ]] || { cat "$temporary/edited.log" >&2; fail 'The conflicting edit was not refused clearly'; }

# A refusal anywhere restores nothing anywhere: the static bearer file and HiveSkills's settings stay
# migrated while Magnus's grant (edited by hand since) would refuse; first on one host, then with
# Magnus on a second host decided after HiveSkills's.
setup grant suite
migrate > /dev/null 2>&1 || fail 'The migration before the grant edit failed'
sed -i 's/^MAGNUS_HIVESKILLS_DEPLOYMENTS_JSON=.*/MAGNUS_HIVESKILLS_DEPLOYMENTS_JSON={"example-registry":{"targets":{"example-profile":{"nodeId":"node-1","agentTarget":"native-1"}}},"hand-added":{"targets":{}}}/' "$config/magnus.env"
held=$(snapshot); : > "$temporary/recreated"
if migrate rollback > "$temporary/grant.log" 2>&1; then fail 'A rollback ran over a hand-edited grant'; fi
grep -q 'and so did MAGNUS_HIVESKILLS_DEPLOYMENTS_JSON' "$temporary/grant.log" && grep -q 'before anything was restored on any host' "$temporary/grant.log" || { cat "$temporary/grant.log" >&2; fail 'The refused rollback was not reported'; }
[[ $(snapshot) == "$held" && ! -s "$temporary/recreated" && ! -e "$config/hiveskills/skills-executor" ]] && jq -e '.phase=="complete"' "$journal" >/dev/null || { diff <(printf '%s\n' "$held") <(snapshot) >&2; fail 'A refused rollback restored something'; }
setup hosts suite; split_magnus hosts
migrate > "$temporary/hosts.log" 2>&1 || { cat "$temporary/hosts.log" >&2; fail 'The migration with Magnus on its own host failed'; }
value "$fleet/config/magnus-gateway.env" MAGNUS_OATHWEAVE_IDENTITIES_JSON | jq -e 'any(.[]; .subject=="hiveskills-magnus-executor")' >/dev/null || fail 'The gateway on the second host was not linked'
sed -i 's/^MAGNUS_HIVESKILLS_DEPLOYMENTS_JSON=.*/MAGNUS_HIVESKILLS_DEPLOYMENTS_JSON={"example-registry":{"targets":{}}}/' "$fleet/config/magnus.env"
held=$(snapshot); held_fleet=$(fleet_snapshot); : > "$temporary/recreated"
if migrate rollback > "$temporary/hosts-rollback.log" 2>&1; then fail 'A rollback ran over a grant edited on the Magnus host'; fi
grep -q "The rollback was refused on fleet before anything was restored on any host" "$temporary/hosts-rollback.log" || { cat "$temporary/hosts-rollback.log" >&2; fail 'The refusal on the Magnus host was not reported'; }
[[ $(snapshot) == "$held" && $(fleet_snapshot) == "$held_fleet" && ! -s "$temporary/recreated" ]] || fail 'The HiveSkills host was restored although the Magnus host refused'
# Put back as the migration wrote it, the rollback then goes through on both hosts.
sed -i 's/^MAGNUS_HIVESKILLS_DEPLOYMENTS_JSON=.*/MAGNUS_HIVESKILLS_DEPLOYMENTS_JSON={"example-registry":{"targets":{"example-profile":{"nodeId":"node-1","agentTarget":"native-1"}}}}/' "$fleet/config/magnus.env"
migrate rollback > "$temporary/hosts-rollback.log" 2>&1 || { cat "$temporary/hosts-rollback.log" >&2; fail 'The rollback across two hosts failed'; }
value "$fleet/config/magnus.env" MAGNUS_HIVESKILLS_DEPLOYMENTS_JSON | jq -e --arg digest "$digest" '."example-registry".tokenSha256==$digest' >/dev/null && [[ -f "$config/hiveskills/skills-executor" ]] || fail 'The rollback across two hosts did not restore the static bearer on both'
rm -f "$temporary/magnus-config"

# ---- Magnus refuses the token: everything goes back, the static bearer works ----
setup refused suite
before=$(snapshot); touch "$temporary/magnus-refuses"
if migrate > "$temporary/refused.log" 2>&1; then fail 'A refused token was accepted'; fi
grep -q 'Rolling back to the static executor credential: Magnus did not accept the Oathweave token: Magnus refused the credential (403 FORBIDDEN This service identity has no HiveSkills executor link or permission)' "$temporary/refused.log" || { cat "$temporary/refused.log" >&2; fail 'The refusal was not reported'; }
[[ $(snapshot) == "$before" ]] || { diff <(printf '%s\n' "$before") <(snapshot) >&2; fail 'A refused token left a change'; }
jq -e '.phase=="rolled-back"' "$journal" >/dev/null || fail 'The rollback was not journaled'
rm -f "$temporary/magnus-refuses"
migrate > "$temporary/retry.log" 2>&1 || { cat "$temporary/retry.log" >&2; fail 'The retry after a rollback failed'; }
jq -e '.phase=="complete"' "$journal" >/dev/null && compgen -G "$temporary/skills-executor.json.rolled-back-*" >/dev/null || fail 'The retry did not complete, or the rolled-back journal was not kept'

# ---- Magnus down or unconfigured: a 5xx is never acceptance ----
setup down suite
before=$(snapshot); touch "$temporary/magnus-down"
if migrate > "$temporary/down.log" 2>&1; then fail 'A Magnus answering 502 was accepted'; fi
grep -q 'Magnus did not answer as Magnus does (502)' "$temporary/down.log" && [[ $(snapshot) == "$before" && ! -e "$journal" ]] || { cat "$temporary/down.log" >&2; fail 'A Magnus answering 502 was not refused before any change'; }
rm -f "$temporary/magnus-down"; touch "$temporary/magnus-unconfigured"
if migrate > "$temporary/unconfigured.log" 2>&1; then fail 'HIVESKILLS_UNCONFIGURED was accepted'; fi
grep -q 'HIVESKILLS_UNCONFIGURED' "$temporary/unconfigured.log" && [[ $(snapshot) == "$before" && ! -e "$journal" ]] || { cat "$temporary/unconfigured.log" >&2; fail 'HIVESKILLS_UNCONFIGURED was not refused before any change'; }
rm -f "$temporary/magnus-unconfigured"; touch "$temporary/jobs-down"
if migrate > "$temporary/jobs-down.log" 2>&1; then fail 'A 500 from the jobs route was accepted'; fi
grep -q 'Magnus did not answer as Magnus does (500 INTERNAL_ERROR' "$temporary/jobs-down.log" && [[ $(snapshot) == "$before" && ! -e "$journal" ]] || { cat "$temporary/jobs-down.log" >&2; fail 'A 500 from the jobs route was not refused before any change'; }
rm -f "$temporary/jobs-down"
# Down once the link is in place: the token check fails and everything goes back.
if HOOK_STEP=link HOOK='touch "$FIXTURE/magnus-down"' migrate > "$temporary/down-later.log" 2>&1; then fail 'A token check against a Magnus answering 502 passed'; fi
grep -q 'Magnus did not accept the Oathweave token: Magnus did not answer as Magnus does (502)' "$temporary/down-later.log" && [[ $(snapshot) == "$before" ]] && jq -e '.phase=="rolled-back"' "$journal" >/dev/null || { cat "$temporary/down-later.log" >&2; fail 'A Magnus down after the link did not roll back'; }
rm -f "$temporary/magnus-down"

# ---- HiveSkills could not read the secret, or fell back: the static bearer is never retired ----
setup owner suite
before=$(snapshot)
if HOOK_STEP=switch HOOK='printf "%s\n" "$config/hiveskills/skills-executor-client-secret" > "$FIXTURE/foreign-owner"' migrate > "$temporary/owner.log" 2>&1; then fail 'A secret of another owner was accepted'; fi
grep -q 'not proven: client secret not a regular owner-only file of the HiveSkills user' "$temporary/owner.log" && [[ $(snapshot) == "$before" ]] || { cat "$temporary/owner.log" >&2; fail 'A secret of another owner did not stop the retirement'; }
rm -f "$temporary/foreign-owner"
setup fallback suite
before=$(snapshot)
if HOOK_STEP=switch HOOK='printf "magnus executor: Magnus refused the Oathweave token (403); using the static credential file\n" > "$FIXTURE/hiveskills-log"' migrate > "$temporary/fallback.log" 2>&1; then fail 'A fallback in HiveSkills'"'"'s log was accepted'; fi
grep -q 'HiveSkills fell back to the static bearer 1 time(s) since it was switched' "$temporary/fallback.log" && [[ $(snapshot) == "$before" ]] || { cat "$temporary/fallback.log" >&2; fail 'A fallback in HiveSkills'"'"'s log did not stop the retirement'; }
rm -f "$temporary/hiveskills-log"
setup nolog suite; touch "$temporary/logs-fail"
if migrate > "$temporary/nolog.log" 2>&1; then fail 'An unreadable HiveSkills log was accepted'; fi
grep -q "log could not be read" "$temporary/nolog.log" || { cat "$temporary/nolog.log" >&2; fail 'An unreadable HiveSkills log was not reported'; }
rm -f "$temporary/logs-fail"

# ---- A busy host stops the step without a rollback; the repeat finishes ----
setup busy suite
exec 8> "$directory/controller.lock"; flock 8
status=0; migrate > "$temporary/busy.log" 2>&1 || status=$?
grep -q 'Repeat ./hive.sh skills-executor migrate once it is done' "$temporary/busy.log" && ! grep -q 'Rolling back' "$temporary/busy.log" && jq -e '.phase=="backed-up"' "$journal" >/dev/null || { cat "$temporary/busy.log" >&2; fail 'A busy host was rolled back, or not reported'; }
exec 8>&-
migrate > "$temporary/busy-rerun.log" 2>&1 && jq -e '.phase=="complete"' "$journal" >/dev/null || { cat "$temporary/busy-rerun.log" >&2; fail 'The repeat after a busy host did not finish'; }

# ---- A crash between steps: the rerun finishes exactly the change ----
setup crash suite
for crash in identity link switch retire-static; do
  if HOOK_STEP=$crash HOOK='kill -KILL "$controller_pid"' migrate > "$temporary/crash.log" 2>&1; then fail "The crash after $crash did not interrupt"; fi
done
migrate > "$temporary/crash-rerun.log" 2>&1 || { cat "$temporary/crash-rerun.log" >&2; fail 'The rerun after crashes failed'; }
jq -e '.phase=="complete"' "$journal" >/dev/null || fail 'The rerun after crashes did not complete'
for name in magnus magnus-gateway; do
  [[ $(value "$config/$name.env" MAGNUS_OATHWEAVE_IDENTITIES_JSON | jq '[.[]|select(.subject=="hiveskills-magnus-executor")]|length') == 1 ]] || fail "$name holds the link more than once after crashes"
done
[[ $(value "$config/oathweave.env" IAM_MACHINE_CLIENT_SECRETS | jq -r '."hiveskills-magnus-executor"') == "$(cat "$config/.credentials/hiveskills-magnus-executor")" ]] || fail 'The crashes rotated the client secret'
value "$config/hiveskills.env" HIVE_SKILLS_MAGNUS_EXECUTOR_JSON | jq -e '(has("credentialFile")|not) and .oathweave.clientId=="hiveskills-magnus-executor"' >/dev/null || fail 'The crashes left HiveSkills half moved'
# A copy interrupted after its record and before its bytes: the file was not changed, restore skips it.
setup copy suite
before=$(snapshot)
if HOOK_STEP=identity HOOK='kill -KILL "$controller_pid"' migrate > /dev/null 2>&1; then fail 'The crash after identity did not interrupt'; fi
name="$(copies)/$(printf '%s' "$config/hiveskills.env" | sha256sum | cut -d ' ' -f1)"
printf '%s' "$config/hiveskills.env" > "$name.path"; printf 'partial' > "$name.pending"
migrate rollback > "$temporary/copy.log" 2>&1 || { cat "$temporary/copy.log" >&2; fail 'An interrupted copy stopped the rollback'; }
[[ $(snapshot) == "$before" ]] || { diff <(printf '%s\n' "$before") <(snapshot) >&2; fail 'The rollback after an interrupted copy did not restore every file'; }

# ---- An external Magnus with two registries: held until its operator adds the right link ----
setup external external
before=$(snapshot)
# The registry is the one Magnus takes the static bearer for, never a guess.
if HIVE_SKILLS_EXECUTOR_REGISTRY=other-registry migrate > "$temporary/wrong.log" 2>&1; then fail 'A wrong registry ID was accepted'; fi
grep -q "Magnus takes HiveSkills's static bearer for registry example-registry, not other-registry" "$temporary/wrong.log" && [[ $(snapshot) == "$before" && ! -e "$journal" ]] || { cat "$temporary/wrong.log" >&2; fail 'A wrong registry ID was not refused before any change'; }
# Without a target in HiveSkills's store and none named, there is nothing real to ask.
: > "$temporary/hiveskills-targets"
if migrate > "$temporary/notarget.log" 2>&1; then fail 'A migration without a target was accepted'; fi
grep -q 'No target to ask Magnus about: name one' "$temporary/notarget.log" && [[ ! -e "$journal" ]] || { cat "$temporary/notarget.log" >&2; fail 'A missing target was not refused'; }
if HIVE_SKILLS_EXECUTOR_TARGET=other-profile migrate > "$temporary/othertarget.log" 2>&1; then fail 'A target outside the grant was accepted'; fi
grep -q 'Target is outside this registry executor grant' "$temporary/othertarget.log" && [[ ! -e "$journal" ]] || { cat "$temporary/othertarget.log" >&2; fail 'A target outside the grant was not refused'; }
printf 'example-profile\n' > "$temporary/hiveskills-targets"
status=0; migrate > "$temporary/external.log" 2>&1 || status=$?
[[ "$status" == 2 ]] || { cat "$temporary/external.log" >&2; fail "An external Magnus without the link did not hold (status $status)"; }
link='{"issuer":"https://hive.example.com/api/oathweave","subject":"hiveskills-magnus-executor","localUserId":"example-registry","role":"HIVESKILLS_SERVICE"}'
grep -qF "$link" "$temporary/external.log" && grep -q 'needs Magnus later than 3.6.0' "$temporary/external.log" || fail 'The operator was not given the exact link and the Magnus version'
jq -e '.phase=="link-pending" and .external==true and .registry=="example-registry" and .target=="example-profile"' "$journal" >/dev/null || fail 'The hold was not journaled'
value "$config/hiveskills.env" HIVE_SKILLS_MAGNUS_EXECUTOR_JSON | jq -e '(has("oathweave")|not) and .credentialFile=="/config/skills-executor"' >/dev/null || fail 'HiveSkills changed before the link worked'
migrate status > "$temporary/held-status.log" 2>&1 && grep -qF "$link" "$temporary/held-status.log" || fail 'status does not show the held link'
held=$(snapshot); status=0; migrate > /dev/null 2>&1 || status=$?
[[ "$status" == 2 && $(snapshot) == "$held" ]] || fail 'A repeat while held changed something'
# A link to the other registry is caught before HiveSkills relies on it.
jq -c '.localUserId="other-registry"|[.]' <<< "$link" > "$temporary/external-links.json"
status=0; migrate > "$temporary/wronglink.log" 2>&1 || status=$?
[[ "$status" == 2 ]] && grep -q 'Magnus took the token for a registry other than example-registry, whose grant lacks target example-profile' "$temporary/wronglink.log" && [[ $(snapshot) == "$held" ]] || { cat "$temporary/wronglink.log" >&2; fail 'A link to another registry was not held'; }
jq -c '[.]' <<< "$link" > "$temporary/external-links.json"
migrate > "$temporary/external-done.log" 2>&1 || { cat "$temporary/external-done.log" >&2; fail 'The external migration did not complete once linked'; }
jq -e '.phase=="complete"' "$journal" >/dev/null || fail 'The external migration was not journaled complete'
grep -q 'Remove "tokenSha256" from registry example-registry' "$temporary/external-done.log" || fail 'The operator was not told to retire the static digest there'
migrate status > "$temporary/done-status.log" 2>&1 && grep -q 'Pending on the external Magnus, unless done: .*Remove "tokenSha256"' "$temporary/done-status.log" || { cat "$temporary/done-status.log" >&2; fail 'status does not show the pending digest removal'; }
value "$config/hiveskills.env" HIVE_SKILLS_MAGNUS_EXECUTOR_JSON | jq -e '(has("credentialFile")|not) and .oathweave!=null' >/dev/null && [[ ! -e "$config/hiveskills/skills-executor" ]] || fail 'HiveSkills kept the static bearer'
[[ ! -e "$config/magnus.env" ]] || fail 'A local Magnus environment was written for an external Magnus'

# ---- The installation file's source token, skills-prepare after the move, and a stale journal ----
setup source suite
jq '.skillsDeployment={registryId:"example-registry",executor:{origin:"https://magnus.example.com:4000",credentialFile:"/opt/hive-secrets/skills-executor-token"},targets:[{target:"example-profile"}]}' "$HIVE_CONFIG" > "$temporary/source2.json"; HIVE_CONFIG=$temporary/source2.json
migrate > "$temporary/source.log" 2>&1 || { cat "$temporary/source.log" >&2; fail 'The migration with a skillsDeployment failed'; }
grep -q 'Remove "credentialFile" from skillsDeployment.executor in .*source2.json, and delete (or rotate) its source token /opt/hive-secrets/skills-executor-token on host control' "$temporary/source.log" || fail 'The source token step was not printed'
if (source "$ROOT/scripts/suite/controller.sh"; source "$ROOT/scripts/suite/skills-integration.sh"; HIVE_ID=example-suite; hive_skills_prepare) > "$temporary/prepare.log" 2>&1; then fail 'skills-prepare ran with the retired static bearer'; fi
grep -q 'remove skillsDeployment.executor.credentialFile from the installation file' "$temporary/prepare.log" || { cat "$temporary/prepare.log" >&2; fail 'skills-prepare did not refuse the retired static bearer clearly'; }
# A backup restore brings the static bearer back: the completed journal no longer decides.
cp -p "$(copies)/$(printf '%s' "$config/hiveskills.env" | sha256sum | cut -d ' ' -f1)" "$config/hiveskills.env"
cp -p "$(copies)/$(printf '%s' "$config/hiveskills/skills-executor" | sha256sum | cut -d ' ' -f1)" "$config/hiveskills/skills-executor"
cp -p "$(copies)/$(printf '%s' "$config/magnus.env" | sha256sum | cut -d ' ' -f1)" "$config/magnus.env"
migrate status > "$temporary/stale-status.log" 2>&1 && grep -q 'The live state differs from the completed journal' "$temporary/stale-status.log" || { cat "$temporary/stale-status.log" >&2; fail 'status did not see the live state differ'; }
migrate > "$temporary/stale.log" 2>&1 || { cat "$temporary/stale.log" >&2; fail 'The migration after a restore failed'; }
grep -q 'The journal says the move completed, but HiveSkills now uses: static bearer only' "$temporary/stale.log" && compgen -G "$temporary/skills-executor.json.stale-*" >/dev/null && jq -e '.phase=="complete"' "$journal" >/dev/null || { cat "$temporary/stale.log" >&2; fail 'The live state did not decide after a restore'; }
value "$config/hiveskills.env" HIVE_SKILLS_MAGNUS_EXECUTOR_JSON | jq -e '(has("credentialFile")|not) and .oathweave!=null' >/dev/null || fail 'The repeat did not move HiveSkills again'

# ---- The probe itself, as it runs in the HiveSkills container ----
# Its credential reader is HiveSkills's (regular, owner-only, one line), and it reads HiveSkills's
# enabled targets from its store, read only. Nothing listens on the URLs: every answer is status 0.
eval "$(sed -n '/^probe_code=/,/^verify() {$/p' "$ROOT/scripts/suite/skills-executor-host.sh" | sed '$d')"
mkdir -p -m 700 "$temporary/probe/data"
printf '%s\n' "$static_token" > "$temporary/probe/static"; chmod 600 "$temporary/probe/static"
printf 'fake-client-secret-0123456789abcdef\n' > "$temporary/probe/secret"; chmod 640 "$temporary/probe/secret"
ln -s "$temporary/probe/static" "$temporary/probe/link"
(cd "$temporary/probe" && node --input-type=module -e 'const {DatabaseSync}=await import("node:sqlite");const db=new DatabaseSync("data/registry.sqlite");
  db.exec("CREATE TABLE deployment_targets(name TEXT PRIMARY KEY,host TEXT,username TEXT,enabled INTEGER); INSERT INTO deployment_targets VALUES (\x27stored-profile\x27,\x27h\x27,\x27u\x27,1),(\x27disabled-profile\x27,\x27h\x27,\x27u\x27,0)")' 2>/dev/null)
# HiveSkills's token provider, as its image ships it: the options it is given go to a log (the
# secret by length only); it issues PROVIDER_TOKEN, or fails as the network provider does.
mkdir -p "$temporary/probe/node_modules/@hivemagnus/hive-common/oathweave"
printf '{"name":"@hivemagnus/hive-common","type":"module","exports":{"./oathweave":"./oathweave/index.js"}}\n' > "$temporary/probe/node_modules/@hivemagnus/hive-common/package.json"
cat > "$temporary/probe/node_modules/@hivemagnus/hive-common/oathweave/index.js" <<'PROVIDER'
import {writeFileSync} from "node:fs";
export function createServiceTokenProvider(options){
  writeFileSync(process.env.PROVIDER_LOG,JSON.stringify({...options,clientSecret:options.clientSecret.length}));
  return {invalidate(){},async token(){if(process.env.PROVIDER_TOKEN)return process.env.PROVIDER_TOKEN;const error=new Error("Service token unavailable");error.reason="network";throw error}};
}
PROVIDER
run_probe() { (cd "${PROBE_CWD:-$temporary/probe}" && PROVIDER_LOG=$temporary/provider.json HIVE_SKILLS_DATA_DIR=$temporary/probe/data node --input-type=module -e "$probe_code" 2>/dev/null); }
jq -nc --arg static "$temporary/probe/static" --arg secret "$temporary/probe/secret" '{executor:{url:"https://127.0.0.1:9",credentialFile:$static},useStatic:true,discover:true,targets:["named-profile"],
  oathweave:{tokenUrl:"https://127.0.0.1:9/token",clientId:"hiveskills-magnus-executor",clientSecretFile:$secret,audience:"magnus"}}' | run_probe > "$temporary/probe.json" || fail 'The probe did not run'
jq -e '.targets==["named-profile","stored-profile"] and .static.answers["stored-profile"].target.status==0 and .static.answers["named-profile"].job.status==0 and
  .token.error=="client secret not a regular owner-only file of the HiveSkills user"' "$temporary/probe.json" >/dev/null || { cat "$temporary/probe.json" >&2; fail 'The probe did not read credentials and targets as HiveSkills does'; }
chmod 600 "$temporary/probe/secret"
jq -nc --arg link "$temporary/probe/link" --arg secret "$temporary/probe/secret" '{executor:{url:"https://127.0.0.1:9",credentialFile:$link},useStatic:true,targets:["named-profile"],
  oathweave:{tokenUrl:"https://127.0.0.1:9/token",clientId:"hiveskills-magnus-executor",clientSecretFile:$secret,audience:"magnus"}}' | run_probe > "$temporary/probe.json" || fail 'The probe did not run'
jq -e '.static.error=="not a regular owner-only file of the HiveSkills user" and .token.error=="Oathweave issued no token (network)" and .targets==["named-profile"]' "$temporary/probe.json" >/dev/null || { cat "$temporary/probe.json" >&2; fail 'The probe followed a symbolic link, or did not use the token provider'; }
jq -e '.=={tokenUrl:"https://127.0.0.1:9/token",clientId:"hiveskills-magnus-executor",clientSecret:35,audience:"magnus"}' "$temporary/provider.json" >/dev/null || { cat "$temporary/provider.json" >&2; fail 'The probe did not give the provider the options HiveSkills gives it'; }
jq -nc --arg secret "$temporary/probe/secret" '{executor:{url:"https://127.0.0.1:9"},targets:["named-profile"],
  oathweave:{tokenUrl:"https://127.0.0.1:9/token",clientId:"hiveskills-magnus-executor",clientSecretFile:$secret,audience:"magnus",scope:"magnus:hiveskills"}}' |
  PROVIDER_TOKEN=obviously-fake-provider-token-0123456789abcdef run_probe > "$temporary/probe.json" || fail 'The probe did not run'
jq -e '.token.answers["named-profile"].target.status==0 and .token.answers["named-profile"].job.status==0 and .static==null' "$temporary/probe.json" >/dev/null &&
  jq -e '.scope=="magnus:hiveskills"' "$temporary/provider.json" >/dev/null || { cat "$temporary/probe.json" >&2; fail 'The provider token was not sent to Magnus'; }
# Without HiveSkills's provider there is no token: never one fetched some other way.
mkdir -p "$temporary/probe-bare"
jq -nc --arg secret "$temporary/probe/secret" '{executor:{url:"https://127.0.0.1:9"},targets:["named-profile"],
  oathweave:{tokenUrl:"https://127.0.0.1:9/token",clientId:"hiveskills-magnus-executor",clientSecretFile:$secret,audience:"magnus"}}' |
  PROBE_CWD=$temporary/probe-bare run_probe > "$temporary/probe.json" || fail 'The probe did not run'
jq -e '.token.error=="HiveSkills'"'"'s Oathweave token provider could not be loaded"' "$temporary/probe.json" >/dev/null || { cat "$temporary/probe.json" >&2; fail 'A missing token provider was not reported'; }
if grep -qF "$static_token" "$temporary/probe.json" || grep -qF 'fake-client-secret' "$temporary/probe.json" "$temporary/provider.json" || grep -qF 'fake-provider-token' "$temporary/probe.json"; then fail 'The probe printed a credential'; fi

# ---- Refusals ----
release 3.6.0 1.12.0; setup old suite
if migrate > "$temporary/old.log" 2>&1; then fail 'Magnus 3.6.0 was accepted'; fi
grep -q 'needs a release that pins a Magnus later than 3.6.0 and a HiveSkills later than 1.11.1' "$temporary/old.log" && [[ ! -e "$journal" ]] || fail 'The unsupported release was not refused clearly'
release 4.0.0 1.11.1
if migrate > "$temporary/old.log" 2>&1; then fail 'HiveSkills 1.11.1 was accepted'; fi
release 4.0.0 1.12.0
# Magnus does not accept the static bearer now: nothing is changed.
setup broken suite; printf 'another-fake-static-bearer-0123456789abc\n' > "$config/hiveskills/skills-executor"; before=$(snapshot)
if migrate > "$temporary/broken.log" 2>&1; then fail 'A broken static bearer was accepted'; fi
grep -q "does not accept HiveSkills's static bearer now for any of example-profile: Magnus refused the credential (401" "$temporary/broken.log" && [[ $(snapshot) == "$before" && ! -e "$journal" ]] || { cat "$temporary/broken.log" >&2; fail 'A broken static bearer was not refused before any change'; }
# A static credential outside HiveSkills's /config: its owner cannot be copied, nothing changes.
setup outside suite
sed -i 's|"credentialFile":"/config/skills-executor"|"credentialFile":"/protected/skills-executor"|' "$config/hiveskills.env"; before=$(snapshot)
if migrate > "$temporary/outside.log" 2>&1; then fail 'A static credential outside /config was accepted'; fi
grep -q 'is not a regular file under its /config; move it there first' "$temporary/outside.log" && [[ $(snapshot) == "$before" && ! -e "$journal" ]] || { cat "$temporary/outside.log" >&2; fail 'A static credential outside /config was not refused before any change'; }
# HiveSkills and Oathweave on different hosts keep the static bearer.
setup split suite
jq '.hosts.other={target:"local",directory:"/opt/other"} | .components.oathweave.host="other"' "$HIVE_CONFIG" > "$temporary/split2.json"; HIVE_CONFIG=$temporary/split2.json
if migrate > "$temporary/split.log" 2>&1; then fail 'A split HiveSkills and Oathweave were accepted'; fi
grep -q 'run on different hosts' "$temporary/split.log" || fail 'The split placement was not refused clearly'
# Wired into the controller.
grep -q 'skills-executor) hive_need openssl' "$ROOT/scripts/suite/controller.sh" && grep -q 'skillsExecutor:\$skillsExecutor' "$ROOT/scripts/suite/host-request.jq" &&
  grep -q 'scripts/suite/skills-executor-host.sh' <(sed -n '/^hive_runtime_files() {$/,/^}$/p' "$ROOT/scripts/suite/controller.sh") || fail 'The command is not wired'
printf 'Passed: the HiveSkills executor moves to its Oathweave client with a suite or an external Magnus, only on Magnus answers that prove the registry and target, after HiveSkills itself reads the secret and logs no fallback; it rolls back (also after later edits), stops without a rollback on a busy host, finishes after a crash, reruns as a no-op, follows the live state and refuses unsupported releases.\n'
