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
#   verify    HiveSkills host: a client-credentials token fetched inside the running HiveSkills, and/or
#             the static bearer, each read as HiveSkills reads it and sent to Magnus's executor
#             routes for real targets; prints only the answers, and HiveSkills's fallback warnings
#   retire    HiveSkills host: the executor's credentialFile and the static credential file go;
#             Magnus host: the registry grant's tokenSha256 goes
#   restore   any host: every file this migration changed or created, back as it was
#   restore-check  any host: how restore would bring each file back, or its refusal; writes nothing
# Every file is copied once, before its first change, to $directory/.skills-executor/MIGRATION/
# (outside config/, owner-only), with the digest of what this migration wrote and the settings it
# wrote, so restore puts it back whole only while nobody changed it since, and otherwise only those
# settings (or refuses). A step changes only what is not
# already as wanted, so a repeat after a crash finishes it; a value someone set otherwise is never
# overwritten. A busy controller lock or an open suite transaction exits 75: nothing was changed,
# and the controller stops without a rollback. Changed environment files follow the initializer's record and, when nothing else
# changed since they were taken, the active plan's pinned deployment inputs, and only the services
# whose files changed are recreated. No secret is printed or passed in a command line.
set +x +v
set -Eeuo pipefail
umask 077
read -r input
directory=$(jq -er .directory <<< "$input")
host=$(jq -er .host <<< "$input")
die() { printf 'Skills executor: %s\n' "$*" >&2; exit 1; }
busy() { printf 'Skills executor: %s\n' "$*" >&2; exit 75; }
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
  jq -e '.phase=="complete" or .phase=="aborted"' "$directory/transaction.json" >/dev/null || busy "A suite transaction is open on $host; repeat the command that opened it first"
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
# The static credential file HiveSkills reads now: a regular owner-only file, as HiveSkills's own
# reader requires, so its owner and mode are the ones HiveSkills accepts.
static_credential() { # SETTINGS
  local path
  path=$(hiveskills_path "$(jq -r '.credentialFile // ""' <<< "$1")") || die 'The static executor credentialFile is not a file under /config of HiveSkills; move it there first'
  [[ -f "$path" && ! -L "$path" ]] || die "The static executor credential $path is missing or not a regular file"
  (( (8#$(stat -c %a "$path") & 077)==0 )) || die "The static executor credential $path must be owner-only"
  printf '%s\n' "$path"
}
# Whether FILE is protected as HiveSkills reads it: regular, owner-only, owned like REFERENCE.
protected_like() { # FILE REFERENCE
  [[ -f "$1" && ! -L "$1" ]] && (( (8#$(stat -c %a "$1") & 077)==0 )) && [[ $(stat -c %u -- "$1") == "$(stat -c %u -- "$2")" ]]
}

lock() {
  [[ ! -L "$directory/controller.lock" ]] || die 'Unsafe controller lock'
  exec 9>"$directory/controller.lock"
  flock -n 9 || busy "Another controller command holds $host"
}
# Copies, changes and what they touch.
changed_services=() changed_files=()
prepare_copies() {
  [[ ! -L "$directory/.skills-executor" && ! -L "$copies" ]] || die 'Unsafe copy directory'
  install -d -m 700 -- "$directory/.skills-executor" "$copies" "$copies/files"
}
copy_name() { printf '%s/files/%s' "$copies" "$(printf '%s' "$1" | sha256sum | cut -d ' ' -f1)"; }
# The .path record comes first and the copy last: a record without its copy means the file was not
# changed yet, and restore skips it.
keep_copy() { # FILE: once per migration, before its first change
  local name
  prepare_copies
  name=$(copy_name "$1")
  [[ -e "$name" ]] && return 0
  printf '%s' "$1" > "$name.path"; cp -p -- "$1" "$name.pending"; sync -f "$name.pending"
  mv -T -- "$name.pending" "$name"
}
# What this migration last wrote to FILE: its digest, or - once it removed it.
record_after() { # FILE
  local name; name=$(copy_name "$1")
  [[ -e "$name" ]] || return 0
  if [[ -e "$1" ]]; then sha256sum < "$1" | cut -d ' ' -f1 > "$name.after"; else printf -- '-\n' > "$name.after"; fi
}
# The settings this migration wrote to FILE, each with the digest of the value it wrote.
record_key() { # FILE KEY (the value on standard input)
  local name digest; name=$(copy_name "$1")
  [[ -e "$name" ]] || return 0
  digest=$(sha256sum | cut -d ' ' -f1)
  { [[ ! -f "$name.keys" ]] || awk -F '\t' -v key="$2" '$1!=key' "$name.keys"; printf '%s\t%s\n' "$2" "$digest"; } > "$name.keys.pending"
  mv -T -- "$name.keys.pending" "$name.keys"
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
  record_after "$receipt"
}
replace_file() { # FILE NEW-CONTENT-FILE SERVICE: same owner and mode, atomically
  local file=$1 next=$2
  if cmp -s -- "$next" "$file"; then rm -f -- "$next"; return 0; fi
  keep_copy "$file"
  chown --reference="$file" -- "$next"; chmod --reference="$file" -- "$next"; sync -f "$next"; mv -T -- "$next" "$file"
  record_after "$file"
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
  # Also when the value was already there from an interrupted run of this migration.
  record_key "$2" "$3" < <(printf '%s' "$value")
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
  local oath secret source policies secrets wanted published="$config/hiveskills/skills-executor-client-secret" temporary static settings
  placed oathweave && placed hiveskills || die 'Oathweave and HiveSkills must run on this host: the client secret never leaves it'
  oath=$(service_env oathweave)
  settings=$(executor_settings "$(service_env hiveskills)")
  [[ "$settings" != null ]] || die 'HiveSkills has no Magnus executor'
  static=$(static_credential "$settings")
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
  # HiveSkills reads the secret as /config/skills-executor-client-secret with the reader it uses for
  # the static credential, so the copy takes that file's owner and mode.
  [[ -d "$config/hiveskills" && ! -L "$config/hiveskills" && ! -L "$published" ]] || die 'The HiveSkills configuration directory is missing or unsafe'
  if [[ -e "$published" ]]; then
    [[ -f "$published" && $(tr -d '\n' < "$published") == "$secret" ]] || die "$published holds another secret; reconcile it by hand first"
    if ! protected_like "$published" "$static"; then
      [[ -f "$copies/created" ]] && grep -qxF -- "$published" "$copies/created" || die "$published is not owned and protected like the static credential $static; HiveSkills could not read it. Fix it by hand first"
      chown --reference="$static" -- "$published"; chmod --reference="$static" -- "$published"
    fi
  else
    temporary=$(mktemp "$config/hiveskills/.skills-executor.XXXXXX")
    printf '%s\n' "$secret" > "$temporary"
    chown --reference="$static" -- "$temporary"; chmod --reference="$static" -- "$temporary"; sync -f "$temporary"
    record_created "$published"
    mv -T -- "$temporary" "$published"
    [[ " ${changed_services[*]} " == *" hiveskills "* ]] || changed_services+=(hiveskills)
  fi
  protected_like "$published" "$static" || die "$published could not be given the static credential's owner and mode"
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
# The probe runs in the HiveSkills container: its user, network, trust and files. It reads each
# credential as HiveSkills's own reader does (a regular file of this user, closed to everyone
# else, one line), gets the token from HiveSkills's own provider (createServiceTokenProvider of
# its @hivemagnus/hive-common, with the options HiveSkills gives it), and asks Magnus with the
# token and/or the static bearer, for each target, GET /api/v1/hiveskills/targets/TARGET (which
# names the registry Magnus took the credential for) and GET /api/v1/hiveskills/jobs/RANDOM?target=
# TARGET. The targets are the request's and, with discover, the enabled targets of HiveSkills's
# own store, at most eight. Only status codes, Magnus's error code and message, and the registry
# and target it named are printed; never a credential.
# shellcheck disable=SC2016
probe_code='import {readFileSync,lstatSync} from "node:fs"; import https from "node:https"; import {randomUUID} from "node:crypto";
const input=JSON.parse(readFileSync(0,"utf8")), executor=input.executor, ca=executor.caFile?readFileSync(executor.caFile):undefined;
const secretFile=(file,minimum)=>{const stat=lstatSync(file);
  if(!stat.isFile()||stat.isSymbolicLink()||(stat.mode&0o077)!==0||stat.uid!==process.getuid())throw new Error("not a regular owner-only file of the HiveSkills user");
  const value=readFileSync(file,"utf8").trim();if(value.length<minimum||/[\r\n]/.test(value))throw new Error("not one credential line");return value};
const call=(url,options,body)=>new Promise(resolve=>{const request=https.request(url,{...options,...(ca?{ca}:{}),timeout:20000},response=>{let data="";
  response.on("data",chunk=>{if(data.length<65536)data+=chunk});response.on("end",()=>resolve({status:response.statusCode,data}))});
  request.on("timeout",()=>request.destroy(new Error("timeout")));request.on("error",()=>resolve({status:0,data:""}));if(body)request.write(body);request.end()});
const text=(value,length)=>typeof value==="string"?value.slice(0,length):null;
const answer=reply=>{let body=null;try{body=JSON.parse(reply.data)}catch{}const error=body&&typeof body.error==="object"&&body.error?body.error:{};
  return {status:reply.status,code:text(error.code,64),message:text(error.message,200),...(reply.status===200&&body&&typeof body.registryId==="string"?{registryId:text(body.registryId,64),target:text(body.target,64)}:{})}};
let targets=[...input.targets];
if(input.discover){try{const {DatabaseSync}=await import("node:sqlite");const db=new DatabaseSync((process.env.HIVE_SKILLS_DATA_DIR||"./data").replace(/\/+$/,"")+"/registry.sqlite",{readOnly:true});
  for(const row of db.prepare("SELECT name FROM deployment_targets WHERE enabled=1 ORDER BY name").all())if(typeof row.name==="string"&&!targets.includes(row.name))targets.push(row.name);db.close()}catch{}}
targets=targets.filter(target=>/^[a-z0-9][a-z0-9-]{1,62}$/.test(target)).slice(0,8);
const base=executor.url.replace(/\/+$/,"")+"/api/v1/hiveskills";
const ask=async bearer=>{const answers={},headers={authorization:"Bearer "+bearer,accept:"application/json"};
  for(const target of targets)answers[target]={target:answer(await call(base+"/targets/"+encodeURIComponent(target),{method:"GET",headers})),
    job:answer(await call(base+"/jobs/"+randomUUID()+"?target="+encodeURIComponent(target),{method:"GET",headers}))};return answers};
const result={targets,static:null,token:null};
if(input.useStatic){try{result.static={answers:await ask(secretFile(executor.credentialFile,32))}}catch(error){result.static={error:error.message}}}
if(input.oathweave){const s=input.oathweave;let secret=null;
  try{secret=secretFile(s.clientSecretFile,16)}catch(error){result.token={error:"client secret "+error.message}}
  let provider=null;
  if(secret!==null){try{({createServiceTokenProvider:provider}=await import("@hivemagnus/hive-common/oathweave"))}catch{result.token={error:"HiveSkills'"'"'s Oathweave token provider could not be loaded"}}}
  if(typeof provider==="function"){let token=null;
    try{token=await provider({tokenUrl:s.tokenUrl,clientId:s.clientId,clientSecret:secret,audience:s.audience,...(s.scope?{scope:s.scope}:{})}).token()}
    catch(error){result.token={error:"Oathweave issued no token ("+(error&&typeof error.reason==="string"?error.reason+(Number.isInteger(error.upstreamStatus)?" "+error.upstreamStatus:""):"error")+")"}}
    if(typeof token==="string"&&token.length>=32)result.token={answers:await ask(token)};else if(token!==null)result.token={error:"Oathweave issued no usable token"}}}
process.stdout.write(JSON.stringify(result)+"\n");'
verify() {
  local file settings oathweave probe since fallbacks=null logs
  placed hiveskills || die 'HiveSkills is not placed on this host'
  file=$(service_env hiveskills); settings=$(executor_settings "$file")
  [[ "$settings" != null ]] || die "HiveSkills has no Magnus executor (HIVE_SKILLS_MAGNUS_EXECUTOR_JSON in $file)"
  # Before the switch the settings it will get; after it, its own.
  oathweave=$(jq -c --argjson settings "$settings" 'if .useToken==false then null else (.oathweave // $settings.oathweave // null) end' <<< "$request")
  jq -e '.useStatic!=true' <<< "$request" >/dev/null || jq -e '.credentialFile!=null' <<< "$settings" >/dev/null || die 'HiveSkills has no static executor credential'
  probe=$(jq -nc --argjson settings "$settings" --argjson oathweave "$oathweave" --argjson request "$request" \
    '{executor:($settings|{url,caFile,credentialFile}),oathweave:$oathweave,useStatic:($request.useStatic==true),targets:($request.targets // []),discover:($request.discover==true)}')
  probe=$(printf '%s\n' "$probe" | docker compose -f "$compose" exec -T hiveskills node --input-type=module -e "$probe_code" 2>/dev/null | tail -n 1 | jq -ce 'select(type=="object")') ||
    die 'The executor probe could not run in the HiveSkills container; is it running?'
  # HiveSkills's own word since it was switched: each fallback to the static bearer is logged.
  since=$(jq -r '.logsSince // empty' <<< "$request")
  if [[ -n "$since" ]]; then
    [[ "$since" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || die 'Invalid log time'
    if logs=$(docker compose -f "$compose" logs --no-color --since "$since" hiveskills 2>/dev/null); then
      fallbacks=$(grep -c 'magnus executor: .*using the static credential file' <<< "$logs" || true)
    fi
  fi
  jq -c --argjson fallbacks "$fallbacks" '.fallbacks=$fallbacks' <<< "$probe"
}

# ---- retire ----
retire_static() {
  local file settings path secret
  placed hiveskills || die 'HiveSkills is not placed on this host'
  file=$(service_env hiveskills); settings=$(executor_settings "$file")
  [[ "$settings" != null ]] && jq -e '.oathweave!=null' <<< "$settings" >/dev/null || die 'HiveSkills has no oathweave executor settings; the static credential stays'
  pin_baseline
  if jq -e '.credentialFile!=null' <<< "$settings" >/dev/null; then
    path=$(static_credential "$settings")
    # The token is then HiveSkills's only credential: its secret must be readable as HiveSkills reads it.
    secret=$(hiveskills_path "$(jq -r .oathweave.clientSecretFile <<< "$settings")") && protected_like "$secret" "$path" ||
      die "The client secret HiveSkills reads is not a regular owner-only file owned like its static credential $path; the static credential stays"
    set_value hiveskills "$file" HIVE_SKILLS_MAGNUS_EXECUTOR_JSON < <(jq -c 'del(.credentialFile)' <<< "$settings")
    # The static bearer itself: kept with the migration's copies, then removed.
    keep_copy "$path"; rm -f -- "$path"; record_after "$path"; changed_files+=("$path")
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
# Each changed file comes back whole while it is exactly what this migration wrote. A file changed
# since gets back only the settings this migration wrote, each while it still holds the value
# written; anything else is refused, naming the copy to restore by hand. Fresh setup's record
# follows the restored bytes. restore-check decides every file the same way and writes nothing:
# the controller runs it on every host first, so a refusal anywhere leaves everything as it is.
restored_whole=() restored_keys=() planned=()
# How FILE comes back: same (already as before), whole or keys; refuses otherwise. Writes nothing.
restore_decision() { # PATH COPY
  local path=$1 copy=$2 after='' live=- key wrote value
  [[ ! -f "$copy.after" ]] || after=$(cat -- "$copy.after")
  if [[ -e "$path" || -L "$path" ]]; then
    [[ -f "$path" && ! -L "$path" ]] || die "Unsafe file $path"
    if cmp -s -- "$copy" "$path"; then printf 'same\n'; return 0; fi
    live=$(sha256sum < "$path" | cut -d ' ' -f1)
  fi
  if [[ -z "$after" || "$live" == "$after" ]]; then printf 'whole\n'; return 0; fi
  [[ "$live" != - && -f "$copy.keys" ]] || die "$path changed after this migration wrote it; restore it by hand from $copy"
  while IFS=$'\t' read -r key wrote; do
    value=$(hive_env_get "$path" "$key") || die "$key in $path cannot be read"
    [[ $(printf '%s' "$value" | sha256sum | cut -d ' ' -f1) == "$wrote" ]] ||
      die "$path changed after this migration, and so did $key, which it wrote; restore that setting by hand from $copy"
    hive_env_has "$copy" "$key" && { hive_env_get "$copy" "$key" >/dev/null || die "$key in $copy cannot be read"; }
  done < "$copy.keys"
  printf 'keys\n'
}
restore_file() { # PATH COPY DECISION
  local path=$1 copy=$2 next key wrote value service
  case "$3" in
    same) restored_whole+=("$path"); return 0;;
    whole) next=$(mktemp "$(dirname -- "$path")/.skills-executor.XXXXXX"); cp -p -- "$copy" "$next"; restored_whole+=("$path");;
    keys)
      next=$(mktemp "$(dirname -- "$path")/.skills-executor.XXXXXX"); cp -p -- "$path" "$next"
      while IFS=$'\t' read -r key wrote; do
        if hive_env_has "$copy" "$key"; then
          value=$(hive_env_get "$copy" "$key") || { rm -f -- "$next"; die "$key in $copy cannot be read"; }
          hive_env_render_set "$next" "$key" <(printf '%s' "$value") > "$next.set" || { rm -f -- "$next" "$next.set"; die "$key cannot be restored in $path"; }
        else
          hive_env_render_unset "$next" "$key" > "$next.set" || { rm -f -- "$next" "$next.set"; die "$key cannot be removed from $path"; }
        fi
        cat -- "$next.set" > "$next"; rm -f -- "$next.set"
      done < "$copy.keys"
      restored_keys+=("$path");;
    *) die "Unknown restore decision for $path";;
  esac
  sync -f "$next"; mv -T -- "$next" "$path"
  changed_files+=("$path")
  service=$(jq -r --arg path "$path" '.services|to_entries[]|select(any(.value.env_file[]?; (if type=="string" then . else .path end)==$path))|.key' "$compose" | head -n 1)
  [[ -n "$service" || "$path" != "$config/hiveskills/"* ]] || service=hiveskills
  [[ -z "$service" || " ${changed_services[*]} " == *" $service "* ]] || changed_services+=("$service")
}
restore() { # [check]
  local record path name receipt="$config/.initializer/receipt.json" receipt_copy='' base after live next decision check=${1:-}
  local -a records=() decisions=()
  [[ -d "$copies" && ! -L "$copies" ]] || { jq -nc --arg host "$host" '{host:$host,changed:[],plan:[]}'; return 0; }
  # Every file is decided before any is written.
  for record in "$copies"/files/*.path; do
    [[ -f "$record" ]] || continue
    path=$(cat -- "$record"); name=${record%.path}
    [[ "$path" == "$config/"* && "$path" != *'/../'* ]] || die "Unsafe saved copy for $path"
    # Interrupted before its copy was complete: the file was not changed after the record.
    if [[ ! -e "$name" && ! -L "$name" ]]; then
      [[ -n "$check" ]] || rm -f -- "$name.pending" "$record"
      continue
    fi
    [[ -f "$name" && ! -L "$name" ]] || die "Unsafe saved copy for $path"
    if [[ "$path" == "$receipt" ]]; then receipt_copy=$name; continue; fi
    decision=$(restore_decision "$path" "$name")
    records+=("$record"); decisions+=("$decision"); planned+=("$path=$decision")
  done
  if [[ -f "$copies/created" ]]; then
    while IFS= read -r path; do
      [[ "$path" == "$config/"* && "$path" != *'/../'* && -e "$path" ]] || continue
      [[ -f "$path" && ! -L "$path" ]] || die "Unsafe file $path"
      planned+=("$path=remove")
    done < "$copies/created"
  fi
  if [[ -n "$check" ]]; then
    jq -nc --arg host "$host" '{host:$host,changed:[],plan:$ARGS.positional}' --args "${planned[@]}"
    return 0
  fi
  pin_baseline
  for i in "${!records[@]}"; do
    restore_file "$(cat -- "${records[$i]}")" "${records[$i]%.path}" "${decisions[$i]}"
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
  # Fresh setup's record: its copy while nobody changed it since, else as it is now; either way
  # each restored file's entry is the copy's (a file back whole) or the file's new digest.
  if [[ -n "$receipt_copy" && -f "$receipt" && ! -L "$receipt" ]]; then
    after=''; [[ ! -f "$receipt_copy.after" ]] || after=$(cat -- "$receipt_copy.after")
    live=$(sha256sum < "$receipt" | cut -d ' ' -f1)
    base=$receipt; [[ -n "$after" && "$live" != "$after" ]] || base=$receipt_copy
    next=$(mktemp "$config/.initializer/.receipt.XXXXXX")
    jq --slurpfile original "$receipt_copy" --argjson whole "$(jq -nc '$ARGS.positional' --args "${restored_whole[@]}")" \
      --argjson keys "$(for path in "${restored_keys[@]}"; do jq -nc --arg path "$path" --arg sha "$(sha256sum < "$path" | cut -d ' ' -f1)" '{($path):$sha}'; done | jq -sc 'add // {}')" '
      reduce $whole[] as $path (.; if .files[$path]==null then . elif $original[0].files[$path]!=null then .files[$path]=$original[0].files[$path] else del(.files[$path]) end) |
      reduce ($keys|to_entries[]) as $entry (.; if .files[$entry.key]!=null then .files[$entry.key]=$entry.value else . end)' "$base" > "$next"
    # Back whole as its copy's bytes when that is what it amounts to.
    if [[ "$base" == "$receipt_copy" ]] && jq -e --slurpfile next "$next" '.==$next[0]' "$receipt_copy" >/dev/null; then cp -p -- "$receipt_copy" "$next"; fi
    if cmp -s -- "$next" "$receipt"; then rm -f -- "$next"
    else chown --reference="$receipt" -- "$next"; chmod --reference="$receipt" -- "$next"; sync -f "$next"; mv -T -- "$next" "$receipt"; fi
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
  restore-check) lock; restore check;;
  *) die 'Unknown step';;
esac
