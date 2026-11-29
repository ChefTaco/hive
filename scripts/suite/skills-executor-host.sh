#!/usr/bin/env bash
# hive.sh skills-executor, one step on one host. Transported verbatim after env-file-host.sh,
# ownership-host.sh and input-artifacts-host.sh (scripts/suite/skills-executor.sh). It moves an
# existing installation's HiveSkills Magnus executor from the static bearer to the registry's own
# Oathweave client, hiveskills-magnus-executor, as fresh setup configures it (deployment/
# SKILLS_DEPLOYMENT.md). Steps (skillsExecutor.step):
#   inspect   read only: what each placed product has now
#   identity  Oathweave host (which also runs HiveSkills): the machine client, its secret generated
#             once, and HiveSkills's owner-only copy of the secret
#   link      Magnus host: the HIVESKILLS_SERVICE link in Magnus and the fleet gateway
#   switch    HiveSkills host: the executor's oathweave settings beside its static credentialFile
#   verify    HiveSkills host: a client-credentials token fetched inside the running HiveSkills, and
#             the static bearer, each sent to Magnus's executor routes; prints only the answers
#   retire    HiveSkills host: the executor's credentialFile and the static credential file go;
#             Magnus host: the registry grant's tokenSha256 goes
#   restore   any host: every file this migration changed or created, back as it was
# Every file is copied once, before its first change, to $directory/.skills-executor/MIGRATION/
# (outside config/, owner-only), so restore can put it back. A step changes only what is not
# already as wanted, so a repeat after a crash finishes it; a value someone set otherwise is never
# overwritten. Changed environment files follow the initializer's record and, when nothing else
# changed since they were taken, the active plan's pinned deployment inputs, and only the services
# whose files changed are recreated. No secret is printed or passed in a command line.
set +x +v
set -Eeuo pipefail
umask 077
read -r input
directory=$(jq -er .directory <<< "$input")
host=$(jq -er .host <<< "$input")
die() { printf 'Skills executor: %s\n' "$*" >&2; exit 1; }
trap restore_installation_owner EXIT
[[ "$directory" =~ ^/[A-Za-z0-9_./-]+$ && "$directory" != *'/../'* && "$directory" != */.. && ! -L "$directory" ]] || die 'Invalid installation path'
request=$(jq -ce '.skillsExecutor|objects' <<< "$input") || die 'Missing request'
step=$(jq -er .step <<< "$request")
migration=$(jq -r '.migration // ""' <<< "$request")
[[ "$step" == inspect || "$migration" =~ ^[0-9]{8}T[0-9]{6}Z-[0-9a-f]{8}$ ]] || die 'Invalid migration ID'
config="$directory/config"
compose="$directory/compose.json"
client=hiveskills-magnus-executor
copies="$directory/.skills-executor/$migration"
[[ -f "$compose" && ! -L "$compose" && -f "$directory/receipt.json" ]] || die "The suite is not active on $host"
if [[ "$step" != inspect && -f "$directory/transaction.json" ]]; then
  jq -e '.phase=="complete" or .phase=="aborted"' "$directory/transaction.json" >/dev/null || die "A suite transaction is open on $host; repeat the command that opened it first"
fi
placed() { jq -e --arg name "$1" '.placements[$name]!=null' <<< "$input" >/dev/null; }
get() { hive_env_get "$1" "$2" || die "$2 in $1 cannot be read as Docker Compose reads it; fix it by hand first"; }
# The one environment file the active Compose definition gives SERVICE, in this configuration.
service_env() {
  local name=$1 files file
  files=$(jq -c --arg name "$name" '.services[$name].env_file // null' "$compose")
  [[ "$files" != null ]] || die "$name is not in the active Compose definition on $host"
  jq -e 'type=="array" and length==1' <<< "$files" >/dev/null || die "$name does not read exactly one environment file"
  file=$(jq -r '.[0]|if type=="string" then . else .path end' <<< "$files")
  [[ "$file" == "$config/"* && "$file" != *'/../'* && "$file" =~ ^/[A-Za-z0-9_./-]+$ && -f "$file" && ! -L "$file" ]] || die "The $name environment $file is not a file in this installation's configuration"
  (( (8#$(stat -c %a "$file") & 077)==0 )) || die "The $name environment $file must be owner-only"
  printf '%s\n' "$file"
}
# The executor settings HiveSkills reads (HIVE_SKILLS_MAGNUS_EXECUTOR_JSON), or null.
executor_settings() { # FILE
  local value
  value=$(get "$1" HIVE_SKILLS_MAGNUS_EXECUTOR_JSON)
  if [[ -z "$value" ]]; then printf 'null\n'; return 0; fi
  jq -ce 'select(type=="object" and (.url|type)=="string")' <<< "$value" 2>/dev/null || die "HIVE_SKILLS_MAGNUS_EXECUTOR_JSON in $1 is not an executor setting with a url"
}
# The host path of a file HiveSkills reads under /config, its configuration directory.
hiveskills_path() { # CONTAINER-PATH
  [[ "$1" =~ ^/config/[A-Za-z0-9._-]+$ ]] || return 1
  printf '%s/hiveskills/%s\n' "$config" "${1#/config/}"
}

lock() {
  [[ ! -L "$directory/controller.lock" ]] || die 'Unsafe controller lock'
  exec 9>"$directory/controller.lock"
  flock -n 9 || die "Another controller holds $host"
}
# Copies, changes and what they touch.
changed_services=() changed_files=()
prepare_copies() {
  [[ ! -L "$directory/.skills-executor" && ! -L "$copies" ]] || die 'Unsafe copy directory'
  install -d -m 700 -- "$directory/.skills-executor" "$copies" "$copies/files"
}
keep_copy() { # FILE: once per migration, before its first change
  local name
  prepare_copies
  name=$(printf '%s' "$1" | sha256sum | cut -d ' ' -f1)
  [[ -e "$copies/files/$name" ]] && return 0
  cp -p -- "$1" "$copies/files/$name.pending"; printf '%s' "$1" > "$copies/files/$name.path"
  mv -T -- "$copies/files/$name.pending" "$copies/files/$name"
}
record_created() { # FILE: created by this migration; restore deletes it
  prepare_copies
  touch -- "$copies/created"
  grep -qxF -- "$1" "$copies/created" || printf '%s\n' "$1" >> "$copies/created"
}
initializer_record() { # FILE: fresh setup's record follows the new bytes
  local receipt="$config/.initializer/receipt.json" pending
  [[ -f "$receipt" && ! -L "$receipt" ]] && jq -e --arg path "$1" '.files[$path]!=null' "$receipt" >/dev/null || return 0
  keep_copy "$receipt"
  pending=$(mktemp "$config/.initializer/.receipt.XXXXXX")
  jq --arg path "$1" --arg sha "$(sha256sum -- "$1" | cut -d ' ' -f1)" '.files[$path]=$sha' "$receipt" > "$pending"
  chown --reference="$receipt" -- "$pending"; chmod 600 -- "$pending"; sync -f "$pending"; mv -T -- "$pending" "$receipt"
}
replace_file() { # FILE NEW-CONTENT-FILE SERVICE: same owner and mode, atomically
  local file=$1 next=$2
  if cmp -s -- "$next" "$file"; then rm -f -- "$next"; return 0; fi
  keep_copy "$file"
  chown --reference="$file" -- "$next"; chmod --reference="$file" -- "$next"; sync -f "$next"; mv -T -- "$next" "$file"
  initializer_record "$file"
  changed_files+=("$file")
  [[ " ${changed_services[*]} " == *" $3 "* ]] || changed_services+=("$3")
}
set_value() { # SERVICE FILE KEY: the value on standard input
  local next value
  value=$(cat)
  next=$(mktemp "$(dirname -- "$2")/.skills-executor.XXXXXX")
  hive_env_render_set "$2" "$3" <(printf '%s' "$value") > "$next" || { rm -f -- "$next"; die "$3 cannot be written to $2"; }
  replace_file "$2" "$next" "$1"
}
# The active plan's pin and receipt move with this change only when nothing else changed since.
definition=''
repin=false
pin_baseline() {
  local plan before receipt="$directory/receipt.json"
  plan=$(jq -r '.plan // empty' "$receipt")
  definition="$directory/candidate.$plan.json"; [[ -n "$plan" && -f "$definition" ]] || definition=$compose
  pin="$directory/deployment-inputs.$plan.json"
  before=$(deployment_inputs_digest "$definition") || die 'The deployment inputs cannot be read safely'
  repin=false
  if [[ -n "$plan" && -f "$pin" && ! -L "$pin" && $(jq -r .sha256 "$pin") == "$before" && $(jq -r '.deploymentInputSHA256 // empty' "$receipt") == "$before" ]]; then repin=true; fi
}
replace_json() { # FILE (JSON on standard input)
  local temporary; temporary=$(mktemp "$(dirname -- "$1")/.skills-executor.XXXXXX")
  cat > "$temporary"; chown --reference="$1" -- "$temporary"; chmod --reference="$1" -- "$temporary"; sync -f "$temporary"; mv -T -- "$temporary" "$1"
}
finish() {
  local after service container receipt="$directory/receipt.json"
  if (( ${#changed_files[@]} )) && [[ "$repin" == true ]]; then
    after=$(deployment_inputs_digest "$definition") || die 'The deployment inputs cannot be read after the change'
    jq --arg sha "$after" '.sha256=$sha' "$pin" | replace_json "$pin"
    jq --arg sha "$after" '.deploymentInputSHA256=$sha' "$receipt" | replace_json "$receipt"
  fi
  for service in "${changed_services[@]}"; do
    jq -e --arg name "$service" '.services[$name]!=null' "$compose" >/dev/null || continue
    docker compose -f "$compose" up -d --no-deps --force-recreate "$service" >/dev/null 2>&1 || die "$service did not start again with the changed settings"
    container=$(docker compose -f "$compose" ps -q "$service")
    for _ in $(seq 1 90); do
      [[ $(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{end}}' "$container" 2>/dev/null) == healthy ]] && break
      sleep 2
    done
    [[ $(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{end}}' "$container" 2>/dev/null) == healthy ]] || die "$service did not become healthy with the changed settings"
  done
  jq -nc --arg host "$host" '{host:$host,changed:$ARGS.positional}' --args "${changed_services[@]}"
}

# ---- inspect ----
inspect() {
  local result='{}' file settings path secret value grants links
  if placed hiveskills; then
    file=$(service_env hiveskills); settings=$(executor_settings "$file")
    result=$(jq -c --argjson settings "$settings" '.hiveskills={executor:$settings}' <<< "$result")
    if [[ "$settings" != null ]] && path=$(hiveskills_path "$(jq -r '.credentialFile // ""' <<< "$settings")"); then
      if [[ -f "$path" && ! -L "$path" ]]; then
        result=$(jq -c --arg sha "$(tr -d '\n' < "$path" | sha256sum | cut -d ' ' -f1)" '.hiveskills.staticSha256=$sha' <<< "$result")
      fi
    fi
    secret="$config/hiveskills/skills-executor-client-secret"
    result=$(jq -c --argjson present "$([[ -f "$secret" ]] && printf true || printf false)" '.hiveskills.clientSecretPresent=$present' <<< "$result")
  fi
  if placed oathweave; then
    file=$(service_env oathweave)
    value=$(get "$file" IAM_MACHINE_CLIENT_POLICIES); [[ -n "$value" ]] || value='{}'
    result=$(jq -c --argjson policies "$value" --arg client "$client" --arg issuer "$(get "$file" IAM_BROWSER_ISSUER)" \
      '.oathweave={browserIssuer:(if $issuer=="" then null else $issuer end),clientPolicy:($policies[$client] // null)}' <<< "$result") || die 'IAM_MACHINE_CLIENT_POLICIES is not JSON'
  fi
  if placed magnus; then
    file=$(service_env magnus)
    grants=$(get "$file" MAGNUS_HIVESKILLS_DEPLOYMENTS_JSON); [[ -n "$grants" ]] || grants='{}'
    links=$(get "$file" MAGNUS_OATHWEAVE_IDENTITIES_JSON); [[ -n "$links" ]] || links='[]'
    result=$(printf '%s\n%s\n' "$grants" "$links" | jq -cs --argjson result "$result" --arg client "$client" --arg issuer "$(get "$file" OATHWEAVE_ISSUER)" '
      .[0] as $grants | .[1] as $links |
      $result + {magnus:{issuer:(if $issuer=="" then null else $issuer end),
        registries:($grants|with_entries(.value={staticSha256:(.value.tokenSha256 // null),targets:((.value.targets // {})|keys)})),
        links:[$links[]|select(.subject==$client)]}}') || die 'The Magnus executor grants or links are not JSON'
  fi
  if placed magnus-gateway; then
    file=$(service_env magnus-gateway)
    links=$(get "$file" MAGNUS_OATHWEAVE_IDENTITIES_JSON); [[ -n "$links" ]] || links='[]'
    result=$(printf '%s\n' "$links" | jq -c --argjson result "$result" --arg client "$client" '$result + {gateway:{links:[.[]|select(.subject==$client)]}}') || die 'The gateway links are not JSON'
  fi
  jq -c --arg host "$host" '.host=$host' <<< "$result"
}

# ---- identity ----
identity() {
  local oath secret source policies secrets wanted published="$config/hiveskills/skills-executor-client-secret" temporary
  placed oathweave && placed hiveskills || die 'Oathweave and HiveSkills must run on this host: the client secret never leaves it'
  oath=$(service_env oathweave)
  # Fresh setup's secret when it generated one; otherwise one generated here, once.
  source="$config/.initializer/secrets/hiveskills-magnus-client"
  if [[ ! -f "$source" ]]; then
    [[ ! -L "$config/.credentials" ]] || die 'Unsafe credential directory'
    install -d -m 700 -- "$config/.credentials"
    source="$config/.credentials/$client"
    [[ ! -L "$source" && ! -L "$source.pending" ]] || die 'Unsafe credential path'
    if [[ ! -f "$source" ]]; then
      [[ -f "$source.pending" ]] || openssl rand -hex 32 > "$source.pending"
      sync -f "$source.pending"; mv -T -- "$source.pending" "$source"; record_created "$source"
    fi
  fi
  [[ -f "$source" && ! -L "$source" ]] || die 'Unsafe client secret file'
  secret=$(tr -d '\n' < "$source")
  [[ "$secret" =~ ^[0-9a-f]{64}$ ]] || die "Invalid protected client secret $source; recover it or remove it to generate a new one"
  policies=$(get "$oath" IAM_MACHINE_CLIENT_POLICIES); [[ -n "$policies" ]] || policies='{}'
  secrets=$(get "$oath" IAM_MACHINE_CLIENT_SECRETS); [[ -n "$secrets" ]] || secrets='{}'
  jq -e 'type=="object"' <<< "$policies" >/dev/null 2>&1 || die 'IAM_MACHINE_CLIENT_POLICIES is not a JSON object'
  printf '%s' "$secrets" | jq -e 'type=="object"' >/dev/null 2>&1 || die 'IAM_MACHINE_CLIENT_SECRETS is not a JSON object'
  wanted='{"audience":"magnus","permissions":["magnus:hiveskills"],"lifetimeSeconds":300,"rotationOwner":"hive-suite","issuer":"browser"}'
  jq -e --arg client "$client" --argjson wanted "$wanted" '.[$client]==null or .[$client]==$wanted' <<< "$policies" >/dev/null ||
    die "Oathweave already declares $client with another policy; reconcile it by hand first"
  printf '%s\n%s\n' "$secrets" "$secret" | jq -Rse --arg client "$client" 'split("\n") as $in | ($in[0]|fromjson) as $secrets | $secrets[$client]==null or $secrets[$client]==$in[1]' >/dev/null ||
    die "Oathweave already holds another secret for $client; reconcile it by hand first"
  pin_baseline
  set_value oathweave "$oath" IAM_MACHINE_CLIENT_POLICIES < <(jq -c --arg client "$client" --argjson wanted "$wanted" '.[$client]=$wanted' <<< "$policies")
  set_value oathweave "$oath" IAM_MACHINE_CLIENT_SECRETS < <(printf '%s\n%s\n' "$secrets" "$secret" | jq -Rsc --arg client "$client" 'split("\n") as $in | ($in[0]|fromjson) + {($client):$in[1]}')
  # HiveSkills reads the secret as /config/skills-executor-client-secret, owned like its configuration.
  [[ -d "$config/hiveskills" && ! -L "$config/hiveskills" && ! -L "$published" ]] || die 'The HiveSkills configuration directory is missing or unsafe'
  if [[ -e "$published" ]]; then
    [[ -f "$published" && $(tr -d '\n' < "$published") == "$secret" ]] || die "$published holds another secret; reconcile it by hand first"
  else
    temporary=$(mktemp "$config/hiveskills/.skills-executor.XXXXXX")
    printf '%s\n' "$secret" > "$temporary"
    chown --reference="$config/hiveskills" -- "$temporary"; chmod 600 -- "$temporary"; sync -f "$temporary"; mv -T -- "$temporary" "$published"
    record_created "$published"
    [[ " ${changed_services[*]} " == *" hiveskills "* ]] || changed_services+=(hiveskills)
  fi
  finish
}

# ---- link ----
link() {
  local registry service file links issuer grants entry
  registry=$(jq -er .registry <<< "$request")
  [[ "$registry" =~ ^[a-z0-9][a-z0-9-]{1,62}$ ]] || die 'Invalid registry ID'
  placed magnus || die 'Magnus is not placed on this host'
  file=$(service_env magnus)
  issuer=$(get "$file" OATHWEAVE_ISSUER)
  [[ -n "$issuer" ]] || die "Magnus verifies no Oathweave issuer (OATHWEAVE_ISSUER in $file)"
  grants=$(get "$file" MAGNUS_HIVESKILLS_DEPLOYMENTS_JSON)
  jq -e --arg registry "$registry" 'type=="object" and has($registry)' <<< "${grants:-null}" >/dev/null 2>&1 || die "Magnus has no executor grant for registry $registry (MAGNUS_HIVESKILLS_DEPLOYMENTS_JSON)"
  entry=$(jq -nc --arg issuer "$issuer" --arg client "$client" --arg registry "$registry" '{issuer:$issuer,subject:$client,localUserId:$registry,role:"HIVESKILLS_SERVICE"}')
  pin_baseline
  # The gateway and the server must hold the same links.
  for service in magnus magnus-gateway; do
    placed "$service" || continue
    file=$(service_env "$service")
    links=$(get "$file" MAGNUS_OATHWEAVE_IDENTITIES_JSON); [[ -n "$links" ]] || links='[]'
    jq -e 'type=="array"' <<< "$links" >/dev/null 2>&1 || die "MAGNUS_OATHWEAVE_IDENTITIES_JSON in $file is not a JSON array"
    jq -e --argjson entry "$entry" 'all(.[]; (.issuer==$entry.issuer and .subject==$entry.subject)|not) or any(.[]; .==$entry)' <<< "$links" >/dev/null ||
      die "$service already links $client differently in $file; reconcile it by hand first"
    jq -e --argjson entry "$entry" 'any(.[]; .==$entry)' <<< "$links" >/dev/null && continue
    set_value "$service" "$file" MAGNUS_OATHWEAVE_IDENTITIES_JSON < <(jq -c --argjson entry "$entry" '.+[$entry]' <<< "$links")
  done
  finish
}

# ---- switch ----
switch() {
  local file settings wanted
  placed hiveskills || die 'HiveSkills is not placed on this host'
  file=$(service_env hiveskills); settings=$(executor_settings "$file")
  [[ "$settings" != null ]] || die "HiveSkills has no Magnus executor (HIVE_SKILLS_MAGNUS_EXECUTOR_JSON in $file)"
  wanted=$(jq -ce '.oathweave|select(type=="object")' <<< "$request") || die 'Missing oathweave settings'
  jq -e --argjson wanted "$wanted" '.oathweave==null or .oathweave==$wanted' <<< "$settings" >/dev/null || die "HiveSkills already has other oathweave executor settings in $file; reconcile them by hand first"
  pin_baseline
  set_value hiveskills "$file" HIVE_SKILLS_MAGNUS_EXECUTOR_JSON < <(jq -c --argjson wanted "$wanted" '.oathweave=$wanted' <<< "$settings")
  finish
}

# ---- verify ----
# The probe runs in the HiveSkills container: its network, its trust and its files. It fetches a
# client-credentials token as HiveSkills does and sends it, and the static bearer when HiveSkills
# still has one, to GET /api/v1/hiveskills/jobs/JOB?target=TARGET. Magnus decides the credential
# before it looks at the job, so the two answers are the same exactly when it accepts both. Only
# status codes and Magnus's error code and message are printed.
# shellcheck disable=SC2016
probe_code='import {readFileSync} from "node:fs"; import https from "node:https"; import {randomUUID} from "node:crypto";
const input=JSON.parse(readFileSync(0,"utf8")), executor=input.executor, ca=executor.caFile?readFileSync(executor.caFile):undefined;
const call=(url,options,body,trust)=>new Promise(resolve=>{const request=https.request(url,{...options,...(trust?{ca:trust}:{}),timeout:20000},response=>{let data="";
  response.on("data",chunk=>{if(data.length<65536)data+=chunk});response.on("end",()=>resolve({status:response.statusCode,data}))});
  request.on("timeout",()=>request.destroy(new Error("timeout")));request.on("error",()=>resolve({status:0,data:""}));if(body)request.write(body);request.end()});
const answer=reply=>{let error={};try{error=JSON.parse(reply.data).error||{}}catch{}return {status:reply.status,code:typeof error.code==="string"?error.code:null,message:typeof error.message==="string"?error.message.slice(0,200):null}};
const target=encodeURIComponent(input.target), url=executor.url.replace(/\/+$/,"")+"/api/v1/hiveskills/jobs/"+randomUUID()+"?target="+target;
const ask=token=>call(url,{method:"GET",headers:{authorization:"Bearer "+token,accept:"application/json"}},null,ca).then(answer);
const result={token:false,oathweave:null,static:null};
if(input.oathweave){try{const s=input.oathweave,secret=readFileSync(s.clientSecretFile,"utf8").trim();
  const form=new URLSearchParams({grant_type:"client_credentials",client_id:s.clientId,client_secret:secret,audience:s.audience,...(s.scope?{scope:s.scope}:{})}).toString();
  const reply=await call(s.tokenUrl,{method:"POST",headers:{"content-type":"application/x-www-form-urlencoded",accept:"application/json"}},form);
  let token=null;try{token=JSON.parse(reply.data).access_token}catch{}
  if(reply.status===200&&typeof token==="string"&&token.length>=32){result.token=true;result.oathweave=await ask(token)}else result.tokenStatus=reply.status}catch{result.tokenStatus=0}}
if(executor.credentialFile){try{result.static=await ask(readFileSync(executor.credentialFile,"utf8").trim())}catch{result.static={status:0,code:null,message:null}}}
process.stdout.write(JSON.stringify(result)+"\n");'
verify() {
  local file settings oathweave probe
  placed hiveskills || die 'HiveSkills is not placed on this host'
  file=$(service_env hiveskills); settings=$(executor_settings "$file")
  [[ "$settings" != null ]] || die "HiveSkills has no Magnus executor (HIVE_SKILLS_MAGNUS_EXECUTOR_JSON in $file)"
  # Before the switch the settings it will get; after it, its own.
  oathweave=$(jq -c --argjson settings "$settings" '.oathweave // $settings.oathweave // null' <<< "$request")
  probe=$(jq -nc --argjson settings "$settings" --argjson oathweave "$oathweave" --arg target "$(jq -er .target <<< "$request")" \
    '{executor:($settings|{url,caFile,credentialFile}),oathweave:(if $oathweave!=null and $oathweave.clientSecretFile then $oathweave else null end),target:$target}')
  printf '%s\n' "$probe" | docker compose -f "$compose" exec -T hiveskills node --input-type=module -e "$probe_code" 2>/dev/null | tail -n 1 | jq -ce 'select(type=="object")' ||
    die 'The executor probe could not run in the HiveSkills container; is it running?'
}

# ---- retire ----
retire_static() {
  local file settings path
  placed hiveskills || die 'HiveSkills is not placed on this host'
  file=$(service_env hiveskills); settings=$(executor_settings "$file")
  [[ "$settings" != null ]] && jq -e '.oathweave!=null' <<< "$settings" >/dev/null || die 'HiveSkills has no oathweave executor settings; the static credential stays'
  pin_baseline
  if jq -e '.credentialFile!=null' <<< "$settings" >/dev/null; then
    path=$(hiveskills_path "$(jq -r .credentialFile <<< "$settings")") || path=''
    set_value hiveskills "$file" HIVE_SKILLS_MAGNUS_EXECUTOR_JSON < <(jq -c 'del(.credentialFile)' <<< "$settings")
    # The static bearer itself: kept with the migration's copies, then removed.
    if [[ -n "$path" && -f "$path" && ! -L "$path" ]]; then keep_copy "$path"; rm -f -- "$path"; changed_files+=("$path"); fi
  fi
  finish
}
retire_grant() {
  local registry file grants
  registry=$(jq -er .registry <<< "$request")
  placed magnus || die 'Magnus is not placed on this host'
  file=$(service_env magnus)
  grants=$(get "$file" MAGNUS_HIVESKILLS_DEPLOYMENTS_JSON)
  jq -e --arg registry "$registry" 'type=="object" and has($registry)' <<< "${grants:-null}" >/dev/null 2>&1 || die "Magnus has no executor grant for registry $registry"
  pin_baseline
  if jq -e --arg registry "$registry" '.[$registry].tokenSha256!=null' <<< "$grants" >/dev/null; then
    set_value magnus "$file" MAGNUS_HIVESKILLS_DEPLOYMENTS_JSON < <(jq -c --arg registry "$registry" 'del(.[$registry].tokenSha256)' <<< "$grants")
  fi
  finish
}

# ---- restore ----
restore() {
  local record path name service next
  [[ -d "$copies" && ! -L "$copies" ]] || { jq -nc --arg host "$host" '{host:$host,changed:[]}'; return 0; }
  pin_baseline
  for record in "$copies"/files/*.path; do
    [[ -f "$record" ]] || continue
    path=$(cat -- "$record"); name=${record%.path}
    [[ "$path" == "$config/"* && "$path" != *'/../'* && -f "$name" && ! -L "$name" ]] || die "Unsafe saved copy for $path"
    service=$(jq -r --arg path "$path" '.services|to_entries[]|select(any(.value.env_file[]?; (if type=="string" then . else .path end)==$path))|.key' "$compose" | head -n 1)
    [[ -n "$service" ]] || { [[ "$path" == "$config/hiveskills/"* ]] && service=hiveskills; } || service=''
    if [[ -e "$path" ]]; then
      [[ -f "$path" && ! -L "$path" ]] || die "Unsafe file $path"
      cmp -s -- "$name" "$path" && continue
    fi
    next=$(mktemp "$(dirname -- "$path")/.skills-executor.XXXXXX")
    # The initializer's record comes back from its own copy, like every other file.
    cp -p -- "$name" "$next"; sync -f "$next"; mv -T -- "$next" "$path"
    changed_files+=("$path")
    [[ -z "$service" || " ${changed_services[*]} " == *" $service "* ]] || changed_services+=("$service")
  done
  if [[ -f "$copies/created" ]]; then
    while IFS= read -r path; do
      [[ "$path" == "$config/"* && "$path" != *'/../'* ]] || continue
      [[ -e "$path" ]] || continue
      [[ -f "$path" && ! -L "$path" ]] || die "Unsafe file $path"
      rm -f -- "$path"; changed_files+=("$path")
      [[ "$path" != "$config/hiveskills/"* || " ${changed_services[*]} " == *" hiveskills "* ]] || changed_services+=(hiveskills)
    done < "$copies/created"
  fi
  finish
}

case "$step" in
  inspect) inspect;;
  identity) lock; identity;;
  link) lock; link;;
  switch) lock; switch;;
  verify) verify;;
  retire-static) lock; retire_static;;
  retire-grant) lock; retire_grant;;
  restore) lock; restore;;
  *) die 'Unknown step';;
esac
