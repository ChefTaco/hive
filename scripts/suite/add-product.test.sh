#!/usr/bin/env bash
# hive.sh add and hive.sh remove, for every product add supports, against synthetic installed
# suites. The first part is hive.sh add cindertrace against synthetic installed suites (a fresh installation and one moved
# with migrate-native) and a stubbed Docker. The host step runs for real on this machine; the
# backup and the upgrade that applies the change are recorded instead of run (their lifecycle has
# its own tests, including a component added by upgrade in new-component.test.sh). Checks the
# generated configuration, the edits to existing files, the rewritten installation file, the
# journal, resumption after an interruption at each step, and the refusals.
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
user="$(id -u):$(id -g)"
install="$temporary/install"
configuration="$temporary/operator/hive/installation.json"
mkdir -p "$temporary/bin" "$temporary/operator/hive"

# The release: the installed components and Cindertrace with its datastores, every service as this
# account (a non-root installation), Cindertrace with a signed schema initialization.
openssl genpkey -algorithm ED25519 -out "$temporary/publisher.key" >/dev/null 2>&1
openssl pkey -in "$temporary/publisher.key" -pubout -out "$temporary/publisher.pub" >/dev/null 2>&1
base='["hive-registry","oathweave","oathweave-redis","hivexui","ingress","emberpath","hivemem","hivemem-qdrant","hiveskills"]'
jq -n --argjson base "$base" --arg user "$user" '{schema:1,version:"0.1.0",profiles:{core:$base,full:($base+["cindertrace","cindertrace-postgres","cindertrace-redis","chattermost","chattermost-postgres"])},
  components:(($base+["cindertrace","cindertrace-postgres","cindertrace-redis","cindertrace-collector","chattermost","chattermost-postgres",
    "magnus","magnus-postgres","magnus-redis","magnus-gateway","emberfold","ardentstudio","embermend","embermend-worker","embermend-postgres"])|map({key:.,value:{image:("example.com/"+.+"@sha256:"+("0"*64)),service:{user:$user,healthcheck:{test:["CMD","true"]}}}})|from_entries)} |
  .components["magnus-postgres"].kind="datastore" | .components["magnus-redis"].kind="datastore" | .components["embermend-postgres"].kind="datastore" |
  .components.magnus+={version:"3.6.0",embermendProtocol:1,requiresLocal:["magnus-postgres","magnus-redis"],initialization:{image:("example.com/magnus@sha256:"+("0"*64)),command:["migrate"],verificationCommand:["verify"]}} |
  .components["magnus-gateway"].requiresLocal=["magnus"] | .components["embermend-worker"].image=.components.embermend.image | .components["embermend-worker"].requiresLocal=["embermend-postgres"] |
  .components.embermend+={version:"0.7.0",requiresLocal:["magnus","oathweave","hivexui","embermend-postgres","embermend-worker"],initialization:{image:("example.com/embermend@sha256:"+("0"*64)),command:["migrate"],verificationCommand:["verify"]}} |
  .components.hivexui.kind="static-ui" | .components.ingress.kind="ingress" | .components["cindertrace-postgres"].kind="datastore" | .components["cindertrace-redis"].kind="datastore" | .components["chattermost-postgres"].kind="datastore" | .components["cindertrace-collector"].requiresLocal=["cindertrace"] |
  .components.chattermost.initialization={image:("example.com/chattermost-migrator@sha256:"+("0"*64)),command:["migrate"],verificationCommand:["validate-current"]} |
  .components.cindertrace.initialization={image:("example.com/cindertrace@sha256:"+("0"*64)),command:["node","scripts/apply-migrations.mjs"],verificationCommand:["node","scripts/apply-migrations.mjs","--verify-current"]}' > "$temporary/release.json"
source "$ROOT/scripts/suite/test-catalog.sh"; hive_test_catalog "$temporary/release.json"
openssl pkeyutl -sign -inkey "$temporary/publisher.key" -rawin -in "$temporary/release.json" -out "$temporary/release.json.sig"

# hive.sh with the lifecycle recorded: the online backup and the upgrade that applies the change.
# HIVE_TEST_FAIL_UPGRADE makes the next upgrade fail once, as an interrupted one would.
{
  printf 'HIVE_ROOT=%q\n' "$ROOT"
  grep -vE '^(HIVE_ROOT=|hive_main )' "$ROOT/hive.sh"
  cat <<'SH'
# The Magnus host agent removal remove runs for Magnus with an agent port, recorded.
hive_magnus_agent_target() { HIVE_AGENT_HOST=control; }
hive_magnus_agent_remove_owned() { printf 'agent-removed\n' >> "$HIVE_TEST_LIFECYCLE"; }
hive_lifecycle() {
  printf '%s %s %s %s %s\n' "$1" "$HIVE_OPERATION" "${HIVE_ALLOW_MIGRATIONS:-false}" "${HIVE_ARCHIVE:-none}" "$(jq -c '.components|keys' "$HIVE_CONFIG")" >> "$HIVE_TEST_LIFECYCLE"
  if [[ "$1" == upgrade && -e "$HIVE_TEST_FAIL_UPGRADE" ]]; then rm -f -- "$HIVE_TEST_FAIL_UPGRADE"; hive_die 'Suite held for recovery (test)'; fi
  # Activation runs only what the file names: a removed component no longer runs.
  if [[ "$1" == upgrade ]]; then
    local compose; compose="$(jq -r '.hosts.control.directory' "$HIVE_CONFIG")/compose.json"
    jq --slurpfile config "$HIVE_CONFIG" '.services|=with_entries(select(.key as $name|$config[0].components[$name]!=null))' "$compose" > "$compose.next"; mv -- "$compose.next" "$compose"
  fi
}
hive_main "$@"
SH
} > "$temporary/hive.sh"
chmod 700 "$temporary/hive.sh"
hive() { "$temporary/hive.sh" "$@" --config "$configuration" --manifest "$temporary/release.json" --trust-key "$temporary/publisher.pub" --non-interactive; }

# Docker: the product image hashes the browser password into its /data mount (or fails once with
# HIVE_TEST_FAIL_HASH); the console-clients transaction answers as Oathweave would.
cat > "$temporary/bin/docker" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$HIVE_TEST_DOCKER"
case "$1" in
  info|pull) exit 0;;
  run)
    [[ "$*" == *hash-password.js* ]] || exit 99
    if [[ -e "$HIVE_TEST_FAIL_HASH" ]]; then rm -f -- "$HIVE_TEST_FAIL_HASH"; exit 1; fi
    for argument in "$@"; do
      if [[ "$argument" =~ ^type=bind,source=([^,]+),target=/data$ ]]; then
        printf '{"schema":1,"passwordHash":"$argon2id$v=19$m=65536,t=3,p=4$c2FsdHNhbHQ$aGFzaGhhc2g"}\n' > "${BASH_REMATCH[1]}/browser-admin.json"
      fi
    done;;
  compose)
    # remove: the product's containers stop and go.
    if [[ "$4" == rm ]]; then printf '%s\n' "${@: -1}" >> "$HIVE_TEST_REMOVED"; exit 0; fi
    [[ "$4 $5 $6" == "exec -T oathweave" ]] || exit 99
    # remove's Oathweave step: one JSON argument after the code.
    if [[ "${@: -1}" == '{'* ]]; then
      printf '%s\n' "${@: -1}" > "$HIVE_TEST_IDENTITY"
      jq -c '{removedClients:((.browserClients|map(.id))+.machineClients),keptClients:[],droppedPermissions:.permissions}' <<< "${@: -1}"; exit 0
    fi
    # The last four arguments are the client list, the mode, the owned clients and the console
    # callback: add applies, it never only checks.
    [[ "${@: -3:1}" == apply ]] || exit 98
    printf '%s\n' "${@: -4:1}" > "$HIVE_TEST_CLIENTS"
    printf '{"createdClients":["hivexui-cindertrace"],"addedPermissions":["cindertrace:view"],"existingRecordsUnchanged":true}\n';;
  *) exit 99;;
esac
SH
chmod 700 "$temporary/bin/docker"
export PATH="$temporary/bin:$PATH" HIVE_TEST_LIFECYCLE="$temporary/lifecycle.log" HIVE_TEST_DOCKER="$temporary/docker.log" \
  HIVE_TEST_CLIENTS="$temporary/clients.json" HIVE_TEST_REMOVED="$temporary/removed.log" HIVE_TEST_IDENTITY="$temporary/identity.json" HIVE_TEST_FAIL_UPGRADE="$temporary/fail-upgrade" HIVE_TEST_FAIL_HASH="$temporary/fail-hash"
env_value() { jq -Rrs --arg key "$2" --arg sq "'" 'split("\n")|map(select(startswith($key+"="))|.[($key|length)+1:]|if length>1 and ((startswith("\"") and endswith("\"")) or (startswith($sq) and endswith($sq))) then .[1:-1] else . end)|last // empty' "$1"; }

# An installed suite running release 0.1.0. FLAVOR fresh: set up by fresh setup, with its
# initializer record and authority. FLAVOR migrated: moved with migrate-native, with the
# migration's authority, its operator account and a renamed Oathweave environment.
fixture() { # FLAVOR
  local flavor=$1 oath_env authority
  rm -rf -- "$install" "$temporary/operator/hive/additions" "$temporary/operator/hive/removals" "$temporary"/*.log "$HIVE_TEST_CLIENTS" "$HIVE_TEST_IDENTITY"
  mkdir -p "$install/config/ingress" "$install/config/oathweave" "$install/data"
  oath_env="$install/config/oathweave.env"; [[ "$flavor" == fresh ]] || oath_env="$install/config/oathweave-renamed.env"
  jq --arg root "$install" --arg env "$oath_env" --arg flavor "$flavor" '.hosts.control.directory=$root |
    .components|=with_entries(.key as $name|.value=({host:"control"}+(if $name=="hivexui" then {} elif ($name|test("-(redis|postgres|qdrant)$")) then {configDirectory:($root+"/config/"+$name)} else {envFile:($root+"/config/"+$name+".env"),configDirectory:($root+"/config/"+$name)} end))) |
    .components.oathweave.envFile=$env | .console.runtimeFile=($root+"/config/runtime.json") |
    if $flavor=="fresh" then . else del(.bootstrap) | .profile="custom" | .console.networkSubnet="10.240.0.0/24" | .console.nativeListeners=[{port:4200,component:"oathweave"}] |
      .nativeMigration={schema:1,expectedHost:"control-host",machineIdSHA256:("a"*64),source:{root:"/",serviceManager:"systemd"},browserIssuer:"https://hive.example.com/api/oathweave",
        adminAccount:{subject:"cm0migratedoperator",username:"operator",tokenFile:"/secure/hive/reset-token"}} end' "$ROOT/examples/installation.json" > "$configuration"
  chmod 600 "$configuration"
  printf '{"services":{"oathweave":{},"ingress":{},"hivexui":{},"hivemem":{}}}\n' > "$install/compose.json"
  jq -n --arg id "$(jq -r .installation "$configuration")" '{installation:$id,host:"control"}' > "$install/installation.json"
  jq -n --arg digest "$(sha256sum "$temporary/release.json" | cut -d ' ' -f1)" '{schema:1,version:"0.1.0",digest:$digest}' > "$install/receipt.json"
  # Fresh setup records a format for every release component, selected or not.
  printf '{"oathweave":"oathweave-v1","cindertrace":"cindertrace-v0","cindertrace-postgres":"cindertrace-postgres-17"}\n' > "$install/data-formats.json"
  printf 'JWT_ISSUER=oathweave-example\nIAM_BROWSER_ISSUER=https://hive.example.com/api/oathweave\nIAM_BROWSER_CLIENT_POLICIES={"hivexui-oathweave":{"audience":"oathweave","permissions":["iam:users:read"]}}\nCOOKIE_SECRET=0000\n' > "$oath_env"
  printf 'HIVE_CONSOLE_HOST=hive.example.com\nOATHWEAVE_ENDPOINT=https://oathweave:4200\n' > "$install/config/ingress.env"
  printf 'HIVEMEM_TS_CORE_PORT=18790\nQDRANT_API_KEY=0000\n' > "$install/config/hivemem.env"
  chmod 600 "$oath_env" "$install/config/ingress.env" "$install/config/hivemem.env"
  jq -n '{schema:1,mode:"suite",products:{oathweave:"/api/oathweave",hivemem:"/api/hivemem"},identity:{issuer:"https://hive.example.com/api/oathweave",apiPrefix:"/api/oathweave",clients:{oathweave:"hivexui-oathweave",hivemem:"hivexui-hivemem"}}}' > "$install/config/runtime.json"
  chmod 644 "$install/config/runtime.json"
  if [[ "$flavor" == fresh ]]; then
    mkdir -p "$install/config/.initializer/keys" "$install/config/.initializer/certificates" "$install/config/.initializer/secrets"
    authority="$install/config/.initializer/keys/authority.pem"
    openssl rand -hex 32 > "$install/config/.initializer/secrets/identity-id"
    openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out "$authority" >/dev/null 2>&1
    openssl req -new -x509 -key "$authority" -out "$install/config/.initializer/certificates/authority.pem" -days 30 -subj /CN=example-authority -addext 'basicConstraints=critical,CA:TRUE' -addext 'keyUsage=critical,keyCertSign,cRLSign' >/dev/null 2>&1
    cp "$install/config/.initializer/certificates/authority.pem" "$install/config/ingress/backend-ca.pem"
    jq -n --arg o "$oath_env" --arg i "$install/config/ingress.env" --arg r "$install/config/runtime.json" '{schema:1,phase:"complete",files:{($o):"0",($i):"0",($r):"0"}}' > "$install/config/.initializer/receipt.json"
  else
    mkdir -p "$install/config/.migration/secrets"
    openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out "$install/config/.migration/ca.key" >/dev/null 2>&1
    openssl req -new -x509 -key "$install/config/.migration/ca.key" -out "$install/config/.migration/ca.pem" -days 30 -subj /CN=example-authority -addext 'basicConstraints=critical,CA:TRUE' -addext 'keyUsage=critical,keyCertSign,cRLSign' >/dev/null 2>&1
    cp "$install/config/.migration/ca.pem" "$install/config/ingress/backend-ca.pem"
  fi
  cp "$configuration" "$temporary/original.json"
}
state() { printf '%s/config/.additions/cindertrace\n' "$install"; }
journal="$temporary/operator/hive/additions/cindertrace.json"

# Unattended use needs --yes; an unknown product or a bad request is refused before anything runs.
fixture fresh
refused 'Unattended use needs --yes' hive add cindertrace
refused 'add supports ardentstudio, chattermost, cindertrace' hive add hivemem --yes
refused 'Use: add PRODUCT' hive add --yes
refused 'Use: add PRODUCT' hive add cindertrace magnus --yes
[[ ! -e "$journal" && ! -e "$HIVE_TEST_LIFECYCLE" && ! -d "$(state)" ]] && cmp -s "$configuration" "$temporary/original.json" || fail 'A refused add changed something'

# A fresh installation.
before_inode=$(stat -c %i "$install/config/runtime.json")
hive add cindertrace --yes > "$temporary/add.log" 2>&1 || { cat "$temporary/add.log" >&2; fail 'add failed'; }
mapfile -t calls < "$HIVE_TEST_LIFECYCLE"
((${#calls[@]} == 2)) || fail "Expected a backup and an upgrade: ${calls[*]}"
[[ "${calls[0]}" =~ ^backup\ backup\ false\ pre-add-cindertrace-[0-9]{14}-[0-9a-f]{8}\ \[ ]] && [[ "${calls[0]}" != *cindertrace\"* ]] || fail "The backup did not come first, before any change: ${calls[0]}"
[[ "${calls[1]}" == 'upgrade upgrade true none ["cindertrace","cindertrace-postgres","cindertrace-redis",'* ]] || fail "The change was not applied as an upgrade with migrations allowed: ${calls[1]}"
jq -e --arg root "$install" '.components.cindertrace=={host:"control",envFile:($root+"/config/cindertrace.env"),configDirectory:($root+"/config/cindertrace")} and
  .components["cindertrace-postgres"]=={host:"control",configDirectory:($root+"/config/cindertrace-postgres")} and .components["cindertrace-redis"]=={host:"control",configDirectory:($root+"/config/cindertrace-redis")}' "$configuration" >/dev/null || fail 'The installation file did not gain the components'
cmp -s <(jq 'del(.components.cindertrace,.components["cindertrace-postgres"],.components["cindertrace-redis"])' "$configuration") <(jq . "$temporary/original.json") || fail 'The installation file changed otherwise'
[[ $(stat -c %a "$configuration") == 600 ]] && cmp -s "$temporary/operator/hive/additions/cindertrace.installation-before.json" "$temporary/original.json" || fail 'The installation file is not owner-only, or its previous copy is missing'
jq -e '.phase=="complete" and .release=="0.1.0" and (.backup|startswith("pre-add-cindertrace-")) and .operator=="admin" and (.passwordFile|endswith("/secrets/security-admin-password"))' "$journal" >/dev/null || fail 'The journal is incomplete'
[[ $(stat -c %a "$journal") == 600 && $(stat -c %a "$(dirname "$journal")") == 700 ]] || fail 'The journal is not protected'
secrets="$(state)/secrets"
env="$install/config/cindertrace.env"
[[ $(stat -c %a "$env") == 600 && $(stat -c %a "$secrets/security-admin-password") == 600 ]] || fail 'Generated files are not owner-only'
[[ $(env_value "$env" CINDERTRACE_BROWSER_AUTH_ENABLED) == true && $(env_value "$env" DASHBOARD_ADMIN_USERNAME) == admin && $(env_value "$env" DASHBOARD_PUBLIC_ORIGIN) == https://hive.example.com ]] || fail 'Native browser sign-in is not configured'
[[ $(env_value "$env" DASHBOARD_ADMIN_ACCOUNT_ID) == "$(cat "$secrets/security-id")" && $(env_value "$env" DASHBOARD_ADMIN_PASSWORD_HASH) == '$argon2id$'* ]] || fail 'The local administrator is not the generated account'
env_value "$env" CINDERTRACE_OATHWEAVE_IDENTITIES_JSON | jq -e --rawfile subject "$install/config/.initializer/secrets/identity-id" --rawfile id "$secrets/security-id" \
  '.==[{issuer:"https://hive.example.com/api/oathweave",subject:($subject|rtrimstr("\n")),localUserId:($id|rtrimstr("\n")),role:"ADMIN"}]' >/dev/null || fail 'The operator link is not the explicit issuer/subject link'
[[ $(env_value "$env" DATABASE_URL) == "postgresql://cindertrace:$(cat "$secrets/security-db")@cindertrace-postgres:5432/cindertrace" && $(env_value "$env" OATHWEAVE_JWKS_URL) == https://oathweave:4200/api/v1/oauth/jwks ]] || fail 'The datastore or Oathweave settings are wrong'
[[ $(cat "$install/config/cindertrace-postgres/password") == "$(cat "$secrets/security-db")" ]] && grep -qx "requirepass $(cat "$secrets/security-redis")" "$install/config/cindertrace-redis/redis.conf" || fail 'The private datastores are not configured'
openssl verify -CAfile "$install/config/ingress/backend-ca.pem" -verify_hostname cindertrace "$install/config/cindertrace/tls.crt" >/dev/null 2>&1 || fail 'The internal certificate is not trusted by the ingress authority'
cmp -s "$install/config/cindertrace/authority.pem" "$install/config/ingress/backend-ca.pem" || fail 'Cindertrace does not trust the installation authority'
oath="$install/config/oathweave.env"
env_value "$oath" IAM_BROWSER_CLIENT_POLICIES | jq -e '.=={"hivexui-oathweave":{"audience":"oathweave","permissions":["iam:users:read"]},"hivexui-cindertrace":{"audience":"cindertrace","permissions":["cindertrace:view","cindertrace:investigate","cindertrace:admin"]}}' >/dev/null || fail 'The browser policy was not added beside the existing one'
grep -qx 'COOKIE_SECRET=0000' "$oath" && ! grep -q 'hiveskills-magnus-executor' "$oath" || fail 'The HiveSkills executor client stayed after Magnus was removed'
grep -qx 'JWT_ISSUER=oathweave-example' "$oath" && [[ $(stat -c %a "$oath") == 600 ]] || fail 'Other Oathweave settings changed'
[[ $(env_value "$install/config/ingress.env" CINDERTRACE_ENDPOINT) == https://cindertrace:4101 && $(env_value "$install/config/ingress.env" CINDERTRACE_TLS_NAME) == cindertrace ]] && grep -qx 'OATHWEAVE_ENDPOINT=https://oathweave:4200' "$install/config/ingress.env" || fail 'The ingress route is wrong'
jq -e '.products.cindertrace=="/api/cindertrace" and .identity.clients.cindertrace=="hivexui-cindertrace" and .products.hivemem=="/api/hivemem"' "$install/config/runtime.json" >/dev/null || fail 'runtime.json does not list Cindertrace'
[[ $(stat -c %i "$install/config/runtime.json") == "$before_inode" && $(stat -c %a "$install/config/runtime.json") == 644 ]] || fail 'runtime.json was replaced instead of rewritten in place'
for file in "$oath" "$install/config/ingress.env" "$install/config/runtime.json"; do
  jq -e --arg path "$file" --arg sha "$(sha256sum "$file" | cut -d ' ' -f1)" '.files[$path]==$sha' "$install/config/.initializer/receipt.json" >/dev/null || fail "The initializer record of $file was not moved"
done
jq -e '.=={"oathweave":"oathweave-v1"}' "$install/data-formats.json" >/dev/null || fail 'Stale formats of the new components were not removed, or others changed'
jq -e '.staleFormats=={"cindertrace":"cindertrace-v0","cindertrace-postgres":"cindertrace-postgres-17"}' "$(state)/receipt.json" >/dev/null || fail 'The removed formats are not journaled'
jq -e '.[0].id=="hivexui-cindertrace" and .[0].redirectUris==["https://hive.example.com/auth/callback"] and .[0].firstParty==true and length==1' "$HIVE_TEST_CLIENTS" >/dev/null || fail 'The console client was not created'
for name in security-admin-password security-db security-session; do
  ! grep -qF "$(cat "$secrets/$name")" "$temporary/add.log" "$journal" "$HIVE_TEST_DOCKER" || fail "A secret ($name) was printed or journaled"
done
grep -qF "$secrets/security-admin-password" "$temporary/add.log" || fail 'add did not say where the recovery password is'
# Done: a repeat is refused and changes nothing.
snapshot=$(find "$install/config" -type f -exec sha256sum {} + | sort)
refused 'Cindertrace is already installed' hive add cindertrace --yes
[[ $(find "$install/config" -type f -exec sha256sum {} + | sort) == "$snapshot" && $(wc -l < "$HIVE_TEST_LIFECYCLE") == 2 ]] || fail 'A repeated add changed something'

# Interrupted while configuring the host: nothing applied, the backup is not repeated, and the
# secrets already generated are kept.
fixture fresh
touch "$HIVE_TEST_FAIL_HASH"
refused 'could not be configured' hive add cindertrace --yes
jq -e '.phase=="backed-up"' "$journal" >/dev/null && cmp -s "$configuration" "$temporary/original.json" || fail 'A failed host step changed the installation file'
database=$(cat "$(state)/secrets/security-db")
hive add cindertrace --yes > "$temporary/resume.log" 2>&1 || { cat "$temporary/resume.log" >&2; fail 'The interrupted add did not continue'; }
grep -q 'Continue adding Cindertrace' "$temporary/resume.log" || fail 'The continuation was not announced'
[[ $(grep -c '^backup ' "$HIVE_TEST_LIFECYCLE") == 1 && $(grep -c '^upgrade ' "$HIVE_TEST_LIFECYCLE") == 1 ]] || fail 'The continuation repeated the backup'
[[ $(cat "$(state)/secrets/security-db") == "$database" && $(env_value "$install/config/cindertrace.env" DATABASE_URL) == *"$database"* ]] || fail 'The continuation rotated a secret'

# Interrupted while applying: the installation file already names Cindertrace; the repeat applies
# the same upgrade plan again, without a second backup or host step.
fixture fresh
touch "$HIVE_TEST_FAIL_UPGRADE"
refused 'Repeat the same add command' hive add cindertrace --yes
jq -e '.phase=="configured"' "$journal" >/dev/null && jq -e '.components.cindertrace!=null' "$configuration" >/dev/null || fail 'The journal does not record the configured step'
env_before=$(sha256sum "$install/config/cindertrace.env")
hive add cindertrace --yes > "$temporary/resume.log" 2>&1 || { cat "$temporary/resume.log" >&2; fail 'The interrupted upgrade did not continue'; }
[[ $(grep -c '^backup ' "$HIVE_TEST_LIFECYCLE") == 1 && $(grep -c '^upgrade upgrade true ' "$HIVE_TEST_LIFECYCLE") == 2 ]] || fail 'The continuation did not repeat exactly the upgrade'
[[ $(sha256sum "$install/config/cindertrace.env") == "$env_before" ]] && jq -e '.phase=="complete"' "$journal" >/dev/null || fail 'The continuation changed the configuration or did not complete'

# The host refuses an installation that runs another release, a store that already holds data, a
# changed generated file, and an Oathweave or ingress already set up for another Cindertrace.
fixture fresh
jq '.version="0.0.9"' "$install/receipt.json" > "$install/receipt.next"; mv "$install/receipt.next" "$install/receipt.json"
refused 'not 0.1.0' hive add cindertrace --yes
cmp -s "$configuration" "$temporary/original.json" && [[ ! -e "$install/config/cindertrace.env" ]] || fail 'A host on another release was changed'
fixture fresh
mkdir -p "$install/data/cindertrace-postgres"; touch "$install/data/cindertrace-postgres/PG_VERSION"
refused 'already holds data' hive add cindertrace --yes
fixture fresh
printf 'CINDERTRACE_ENDPOINT=https://cindertrace.example.com:4101\n' >> "$install/config/ingress.env"
refused 'routes cindertrace elsewhere' hive add cindertrace --yes
jq -e '.phase=="backed-up"' "$journal" >/dev/null && cmp -s "$configuration" "$temporary/original.json" || fail 'A refused host step was not held before the installation file'
sed -i '/^CINDERTRACE_ENDPOINT=/d' "$install/config/ingress.env"
printf 'tampered\n' >> "$install/config/cindertrace.env"
refused 'changed since an earlier attempt' hive add cindertrace --yes
fixture fresh
jq '.bootstrap.productEndpoints={}' "$configuration" > "$configuration.next"; mv "$configuration.next" "$configuration"; chmod 600 "$configuration"
refused 'istributed' hive add cindertrace --yes
fixture fresh
jq '.components.cindertrace={host:"control"}' "$configuration" > "$configuration.next"; mv "$configuration.next" "$configuration"; chmod 600 "$configuration"
refused 'already installed' hive add cindertrace --yes

# The collector the installation runs: refused until cindertrace-collector add --run prepared it,
# then recorded and applied like any other component, without a schema or console client.
fixture fresh
refused 'needs cindertrace in this installation' hive add cindertrace-collector --yes
hive add cindertrace --yes > /dev/null 2>&1 || fail 'add cindertrace failed before the collector'
jq '.services.cindertrace={}' "$install/compose.json" > "$install/compose.next"; mv "$install/compose.next" "$install/compose.json"
: > "$HIVE_TEST_LIFECYCLE"; rm -f -- "$HIVE_TEST_CLIENTS"
refused 'Prepare the collector first' hive add cindertrace-collector --yes
store="$install/config/.credentials/cindertrace-collectors"
mkdir -p "$store" "$install/config/cindertrace-collector"
cp "$install/config/cindertrace/authority.pem" "$install/config/cindertrace-collector/authority.pem"
printf "SECURITY_FUSION_COLLECTOR_ID='logs'\nLOKI_URL='https://logs.example.com:3443'\n" > "$install/config/cindertrace-collector.env"; chmod 600 "$install/config/cindertrace-collector.env"
printf '{"schema":1,"id":"logs","allowedSources":["unifi_ids"]}\n' > "$store/logs.json"
refused 'Prepare the collector first' hive add cindertrace-collector --yes
printf '{"schema":1,"id":"logs","allowedSources":["unifi_ids"],"runs":true}\n' > "$store/logs.json"
hive add cindertrace-collector --yes > "$temporary/collector.log" 2>&1 || { cat "$temporary/collector.log" >&2; fail 'add cindertrace-collector failed'; }
mapfile -t calls < "$HIVE_TEST_LIFECYCLE"
[[ "${calls[0]}" == 'backup backup false pre-add-cindertrace-collector-'* && "${calls[1]}" == 'upgrade upgrade true none '*'"cindertrace-collector"'* ]] || fail "The collector was not backed up and applied: ${calls[*]}"
jq -e --arg root "$install" '.components["cindertrace-collector"]=={host:"control",envFile:($root+"/config/cindertrace-collector.env"),configDirectory:($root+"/config/cindertrace-collector")}' "$configuration" >/dev/null || fail 'The installation file did not gain the collector'
jq -e '.phase=="complete" and .collector=="logs"' "$temporary/operator/hive/additions/cindertrace-collector.json" >/dev/null && [[ ! -e "$HIVE_TEST_CLIENTS" ]] || fail 'The collector add did not complete without a console client'
grep -q 'logs runs as component cindertrace-collector' "$temporary/collector.log" || fail 'The collector summary is missing'
refused 'Cindertrace collector is already installed' hive add cindertrace-collector --yes

# An installation moved with migrate-native: the migration's authority, the operator account it
# names and its renamed Oathweave environment; no initializer record.
fixture migrated
hive add cindertrace --yes > "$temporary/migrated.log" 2>&1 || { cat "$temporary/migrated.log" >&2; fail 'add failed on a migrated installation'; }
env_value "$install/config/cindertrace.env" CINDERTRACE_OATHWEAVE_IDENTITIES_JSON | jq -e --rawfile id "$(state)/secrets/security-id" \
  '.==[{issuer:"https://hive.example.com/api/oathweave",subject:"cm0migratedoperator",localUserId:($id|rtrimstr("\n")),role:"ADMIN"}]' >/dev/null || fail 'The migrated operator account is not linked'
[[ $(env_value "$install/config/cindertrace.env" DASHBOARD_ADMIN_USERNAME) == operator ]] || fail 'The local administrator is not the migrated operator'
env_value "$install/config/oathweave-renamed.env" IAM_BROWSER_CLIENT_POLICIES | jq -e '.["hivexui-cindertrace"].audience=="cindertrace"' >/dev/null || fail 'The renamed Oathweave environment did not gain the policy'
openssl verify -CAfile "$install/config/.migration/ca.pem" -verify_hostname cindertrace "$install/config/cindertrace/tls.crt" >/dev/null 2>&1 || fail 'The certificate is not from the migration authority'
[[ ! -e "$install/config/.initializer" ]] || fail 'add created an initializer record on a migrated installation'
# ChatterMost: its secrets, internal certificate, private PostgreSQL and environment as fresh setup
# writes them, the operator as its administrator with an Oathweave link, the browser policy, the
# ingress route and the runtime.json entry, then the same upgrade and console client.
fixture fresh
cm_state="$install/config/.additions/chattermost"; cm_journal="$temporary/operator/hive/additions/chattermost.json"
hive add chattermost --yes > "$temporary/chat.log" 2>&1 || { cat "$temporary/chat.log" >&2; fail 'add chattermost failed'; }
mapfile -t calls < "$HIVE_TEST_LIFECYCLE"
[[ "${calls[0]}" == 'backup backup false pre-add-chattermost-'* && "${calls[1]}" == 'upgrade upgrade true none ["chattermost","chattermost-postgres",'* ]] || fail "ChatterMost was not backed up and applied: ${calls[*]}"
jq -e --arg root "$install" '.components.chattermost=={host:"control",envFile:($root+"/config/chattermost.env"),configDirectory:($root+"/config/chattermost")} and .components["chattermost-postgres"]=={host:"control",configDirectory:($root+"/config/chattermost-postgres")}' "$configuration" >/dev/null || fail 'The installation file did not gain ChatterMost'
chat_env="$install/config/chattermost.env"
[[ $(env_value "$chat_env" DATABASE_URL) == "postgresql://chattermost_app:$(cat "$cm_state/secrets/chat-db")@chattermost-postgres:5432/chattermost?schema=public" ]] || fail 'The ChatterMost database setting is wrong'
[[ $(env_value "$chat_env" ADMIN_INITIAL_ID) =~ ^[a-f0-9]{26}$ ]] || fail 'The ChatterMost account ID is not the 26-character ID ChatterMost accepts'
[[ $(env_value "$chat_env" ADMIN_USERNAME) == admin && $(env_value "$chat_env" ADMIN_EMAIL) == admin@example.com && $(env_value "$chat_env" ADMIN_PASSWORD) == "$(cat "$cm_state/secrets/chat-admin-password")" && $(env_value "$chat_env" SERVER_URL) == https://hive.example.com ]] || fail 'The ChatterMost administrator or origin is wrong'
env_value "$chat_env" OATHWEAVE_CHAT_IDENTITIES_JSON | jq -e --rawfile id "$cm_state/secrets/chat-id" --rawfile subject "$install/config/.initializer/secrets/identity-id"   '.==[{issuer:"https://hive.example.com/api/oathweave",subject:($subject|rtrimstr("\n")),localUserId:($id|rtrimstr("\n"))}]' >/dev/null || fail 'The operator account is not linked to ChatterMost'
cmp -s "$chat_env" "$install/config/chattermost/runtime.env" && [[ $(cat "$install/config/chattermost/postgres-password") == "$(cat "$cm_state/secrets/chat-db")" && $(cat "$install/config/chattermost-postgres/password") == "$(cat "$cm_state/secrets/chat-db")" ]] || fail 'The ChatterMost datastore files are wrong'
openssl verify -CAfile "$install/config/ingress/backend-ca.pem" -verify_hostname chattermost "$install/config/chattermost/tls.crt" >/dev/null 2>&1 || fail 'The ChatterMost certificate is not trusted by the ingress authority'
env_value "$install/config/oathweave.env" IAM_BROWSER_CLIENT_POLICIES | jq -e '.["hivexui-chattermost"]=={"audience":"chattermost","permissions":["chattermost:session"]} and .["hivexui-oathweave"]!=null' >/dev/null || fail 'The ChatterMost browser policy was not added'
[[ $(env_value "$install/config/ingress.env" CHATTERMOST_ENDPOINT) == https://chattermost:8065 && $(env_value "$install/config/ingress.env" CHATTERMOST_TLS_NAME) == chattermost ]] || fail 'The ChatterMost ingress route is wrong'
jq -e '.products.chattermost=="/api/chattermost" and .identity.clients.chattermost=="hivexui-chattermost"' "$install/config/runtime.json" >/dev/null || fail 'runtime.json does not list ChatterMost'
jq -e '.[0].id=="hivexui-chattermost" and length==1' "$HIVE_TEST_CLIENTS" >/dev/null || fail 'The ChatterMost console client was not created'
jq -e '.phase=="complete" and (.passwordFile|endswith("/secrets/chat-admin-password"))' "$cm_journal" >/dev/null || fail 'The ChatterMost journal is incomplete'
! grep -q 'cindertrace-collector add' "$temporary/chat.log" || fail 'The ChatterMost summary names the Cindertrace collector'
for secret in chat-db chat-cookie chat-token chat-admin-password chat-bot; do ! grep -q -- "$(cat "$cm_state/secrets/$secret")" "$temporary/chat.log" || fail "add printed $secret"; done
refused 'ChatterMost is already installed' hive add chattermost --yes
# A migrated installation without the operator's email cannot give ChatterMost its administrator.
fixture migrated
refused 'ChatterMost needs the operator email' hive add chattermost --yes
jq '.nativeMigration.adminAccount.email="operator@example.com"' "$configuration" > "$configuration.next"; mv "$configuration.next" "$configuration"; chmod 600 "$configuration"
hive add chattermost --yes > "$temporary/chat-migrated.log" 2>&1 || { cat "$temporary/chat-migrated.log" >&2; fail 'add chattermost failed on a migrated installation'; }
[[ $(env_value "$install/config/chattermost.env" ADMIN_EMAIL) == operator@example.com && $(env_value "$install/config/chattermost.env" ADMIN_USERNAME) == operator ]] || fail 'The migrated operator is not the ChatterMost administrator'


# The products that build on Magnus. ---------------------------------------------------------------
# The upgrade that applies an add is recorded, not run: these mark what it would have started.
running() { local name; for name in "$@"; do jq --arg name "$name" '.services[$name]={}' "$install/compose.json" > "$install/compose.next"; mv "$install/compose.next" "$install/compose.json"; done; }
additions="$temporary/operator/hive/additions"
removals="$temporary/operator/hive/removals"
astate() { printf '%s/config/.additions/%s\n' "$install" "$1"; }
oath="$install/config/oathweave.env" ingress="$install/config/ingress.env" memory="$install/config/hivemem.env" magnus_env="$install/config/magnus.env" gateway_env="$install/config/magnus-gateway.env"
gateway_key="$temporary/fleet-key"
printf -- '-----BEGIN OPENSSH PRIVATE KEY-----\nexample-not-a-real-key\n-----END OPENSSH PRIVATE KEY-----\n' > "$gateway_key"; chmod 600 "$gateway_key"
fixture fresh
refused 'needs magnus in this installation: add it first (./hive.sh add magnus)' hive add ardentstudio --yes
refused 'needs magnus in this installation' hive add embermend --yes
refused 'add magnus-gateway needs --ssh-user NAME and --ssh-key FILE' hive add magnus-gateway --yes
refused 'needs magnus in this installation' hive add magnus-gateway --ssh-user deploy --ssh-key "$gateway_key" --yes
refused '--agent-port applies only to add magnus' hive add cindertrace --agent-port 18443 --yes
refused '--agent-port is a port from 1024' hive add magnus --agent-port 80 --yes
refused '--agent-port applies only to add' hive remove magnus --agent-port 18443 --yes
[[ ! -e "$HIVE_TEST_LIFECYCLE" ]] && cmp -s "$configuration" "$temporary/original.json" || fail 'A refused add changed something'

# Magnus with its datastores and the host agent port: as fresh setup with HiveMem, Emberpath and
# HiveSkills beside it, Magnus 3 (node keys only) gets its HiveMem service identity.
hive add magnus --agent-port 18443 --yes > "$temporary/magnus.log" 2>&1 || { cat "$temporary/magnus.log" >&2; fail 'add magnus failed'; }
mapfile -t calls < "$HIVE_TEST_LIFECYCLE"
[[ "${calls[0]}" == 'backup backup false pre-add-magnus-'* && "${calls[1]}" == 'upgrade upgrade true none '*'"magnus","magnus-postgres","magnus-redis"'* ]] || fail "Magnus was not backed up and applied: ${calls[*]}"
jq -e --arg root "$install" '.components.magnus=={host:"control",envFile:($root+"/config/magnus.env"),configDirectory:($root+"/config/magnus")} and .components["magnus-redis"]=={host:"control",configDirectory:($root+"/config/magnus-redis")} and .console.nativeListeners==[{port:18443,component:"magnus"}]' "$configuration" >/dev/null || fail 'The installation file did not gain Magnus and its agent port'
ms=$(astate magnus)/secrets
[[ $(cat "$ms/magnus-id") =~ ^[a-f0-9]{64}$ ]] || fail 'The Magnus account ID is not generated'
[[ $(env_value "$magnus_env" DATABASE_URL) == "postgresql://magnus:$(cat "$ms/magnus-db")@magnus-postgres:5432/magnus" && $(env_value "$magnus_env" REDIS_URL) == "redis://:$(cat "$ms/magnus-redis")@magnus-redis:6379" ]] || fail 'The Magnus datastores are not configured'
[[ $(cat "$install/config/magnus-postgres/password") == "$(cat "$ms/magnus-db")" ]] && grep -qx "requirepass $(cat "$ms/magnus-redis")" "$install/config/magnus-redis/redis.conf" || fail 'The Magnus datastore files are wrong'
env_value "$magnus_env" MAGNUS_OATHWEAVE_IDENTITIES_JSON | jq -e --rawfile subject "$install/config/.initializer/secrets/identity-id" --rawfile id "$ms/magnus-id" '.==[{issuer:"https://hive.example.com/api/oathweave",subject:($subject|rtrimstr("\n")),localUserId:($id|rtrimstr("\n")),role:"ADMIN"}]' >/dev/null || fail 'The operator is not linked to Magnus'
grep -qx 'RESOURCE_ENROLLMENT_DASHBOARD_PARTICIPANT=absent' "$magnus_env" && ! grep -q 'NODE_MANAGER_SECRET\|FLEET_GATEWAY' "$magnus_env" && [[ ! -e "$ms/magnus-manager" ]] || fail 'Magnus 3 without a gateway is not configured as fresh setup does'
[[ $(env_value "$magnus_env" MAGNUS_ARDENT_EMBERPATH_URL) == https://hive.example.com/v1 && $(env_value "$magnus_env" MAGNUS_ARDENT_HIVESKILLS_URL) == https://hiveskills:4030 && $(env_value "$magnus_env" MAGNUS_ARDENT_HIVEMEM_CLIENT_ID) == magnus-hivemem && $(env_value "$magnus_env" MAGNUS_ARDENT_HIVEMEM_CLIENT_SECRET) == "$(cat "$ms/magnus-hivemem-client")" ]] || fail 'Magnus does not reach its neighbours as fresh setup configures it'
openssl verify -CAfile "$install/config/ingress/backend-ca.pem" -verify_hostname magnus "$install/config/magnus/tls.crt" >/dev/null 2>&1 || fail 'The Magnus certificate is not trusted by the ingress'
env_value "$oath" IAM_BROWSER_CLIENT_POLICIES | jq -e '.["hivexui-magnus"]=={"audience":"magnus","permissions":["magnus:view","magnus:operate","magnus:admin"]}' >/dev/null || fail 'The Magnus browser policy is missing'
env_value "$oath" IAM_MACHINE_CLIENT_POLICIES | jq -e '.=={"magnus-hivemem":{"audience":"hivemem","permissions":["hivemem:admin:agents","hivemem:workspaces:write","hivemem:memories:read","hivemem:memories:write","hivemem:sessions:read","hivemem:sessions:write"],"lifetimeSeconds":300,"rotationOwner":"hive-suite"}}' >/dev/null || fail 'The Magnus HiveMem machine client policy is wrong'
env_value "$oath" IAM_MACHINE_CLIENT_SECRETS | jq -e --rawfile secret "$ms/magnus-hivemem-client" '.=={"magnus-hivemem":($secret|rtrimstr("\n"))}' >/dev/null || fail 'The Magnus HiveMem machine client secret is wrong'
env_value "$memory" HIVEMEM_OATHWEAVE_SERVICES_JSON | jq -e '.==[{issuer:"oathweave-example",clientId:"magnus-hivemem",localId:"magnus-ardent",scopes:["admin:agents","workspaces:write","memories:read","memories:write","sessions:read","sessions:write"]}]' >/dev/null || fail 'HiveMem does not link the Magnus service identity'
grep -qx 'QDRANT_API_KEY=0000' "$memory" || fail 'Other HiveMem settings changed'
[[ $(env_value "$ingress" MAGNUS_ENDPOINT) == https://magnus:4000 && $(env_value "$ingress" MAGNUS_TLS_NAME) == magnus ]] || fail 'The Magnus ingress route is wrong'
grep -q '^:18443 {$' "$install/config/ingress/native-listeners-magnus-agents.caddy" && grep -q 'import magnus_agent_listener' "$install/config/ingress/native-listeners-magnus-agents.caddy" || fail 'The Magnus agent port is not served'
jq -e '.products.magnus=="/api/magnus" and .identity.clients.magnus=="hivexui-magnus"' "$install/config/runtime.json" >/dev/null || fail 'runtime.json does not list Magnus'
jq -e '.[0].id=="hivexui-magnus" and .[0].permissions==["magnus:view","magnus:operate","magnus:admin"]' "$HIVE_TEST_CLIENTS" >/dev/null || fail 'The Magnus console client was not created'
grep -q 'magnus-agent install' "$temporary/magnus.log" && ! grep -q 'Recovery:' "$temporary/magnus.log" || fail 'The Magnus summary is wrong'
for secret in magnus-db magnus-api magnus-jwt magnus-hivemem-client; do ! grep -qF -- "$(cat "$ms/$secret")" "$temporary/magnus.log" "$additions/magnus.json" "$HIVE_TEST_DOCKER" || fail "add printed $secret"; done
running magnus magnus-postgres magnus-redis

# The fleet gateway: the SSH account given, the links Magnus holds, Magnus's drain participant, and
# the web terminal for the operator when asked.
: > "$HIVE_TEST_LIFECYCLE"; rm -f -- "$HIVE_TEST_CLIENTS"
hive add magnus-gateway --ssh-user deploy --ssh-key "$gateway_key" --grant-terminal --yes > "$temporary/gateway.log" 2>&1 || { cat "$temporary/gateway.log" >&2; fail 'add magnus-gateway failed'; }
grep -q 'upgrade upgrade true none .*"magnus-gateway"' "$HIVE_TEST_LIFECYCLE" || fail 'The gateway was not applied'
gs=$(astate magnus-gateway)/secrets
jq -e --arg key "$gateway_key" '.bootstrap.magnusGateway=={sshUsername:"deploy",sshPrivateKeyFile:$key,grantTerminalToInitialOperator:true}' "$configuration" >/dev/null || fail 'The installation file did not record the gateway settings'
[[ $(env_value "$gateway_env" MAGNUS_OATHWEAVE_IDENTITIES_JSON) == "$(env_value "$magnus_env" MAGNUS_OATHWEAVE_IDENTITIES_JSON)" && $(env_value "$gateway_env" FLEET_GATEWAY_SSH_USERNAME) == deploy && $(env_value "$gateway_env" FLEET_GATEWAY_API_TOKEN) == "$(cat "$gs/magnus-gateway-api")" ]] || fail 'The gateway does not hold the Magnus links or its account'
cmp -s "$install/config/magnus-gateway/ssh-key" "$gateway_key" || fail 'The gateway SSH key was not copied'
[[ $(env_value "$magnus_env" FLEET_GATEWAY_URL) == https://magnus-gateway:4310 && $(env_value "$magnus_env" FLEET_GATEWAY_TOKEN_SHA256) == "$(printf '%s' "$(cat "$gs/magnus-gateway-api")" | sha256sum | cut -d ' ' -f1)" && $(env_value "$magnus_env" RESOURCE_ENROLLMENT_DASHBOARD_SECRET) == "$(cat "$gs/magnus-gateway-drain")" ]] || fail 'Magnus does not send drain challenges to the gateway'
! grep -q '^RESOURCE_ENROLLMENT_DASHBOARD_PARTICIPANT=' "$magnus_env" || fail 'Magnus still says it has no drain participant'
[[ $(env_value "$ingress" MAGNUS_GATEWAY_ENDPOINT) == https://magnus-gateway:4310 && $(env_value "$ingress" MAGNUS_GATEWAY_TLS_NAME) == magnus-gateway ]] || fail 'The gateway ingress route is wrong'
env_value "$oath" IAM_BROWSER_CLIENT_POLICIES | jq -e '.["hivexui-magnus"].permissions==["magnus:view","magnus:operate","magnus:admin","magnus:terminal"]' >/dev/null || fail 'The terminal permission was not granted'
jq -e '.[0].id=="hivexui-magnus" and (.[0].permissions|index("magnus:terminal"))' "$HIVE_TEST_CLIENTS" >/dev/null || fail 'SUITE_ADMIN was not given the terminal'
running magnus-gateway

# Ardent Project Studio: its machine clients, its links in Magnus, the gateway and HiveMem.
rm -f -- "$HIVE_TEST_CLIENTS"
# A token-exchange policy the operator wrote for another client stays beside Studio's.
own_exchange='{"fake-portal":{"subjectAudiences":["fake-portal"],"audiences":{"fake-archive":{"permissions":["fake-archive:read"],"lifetimeSeconds":60}}}}'
{ cat "$oath"; printf "IAM_TOKEN_EXCHANGE_POLICIES='%s'\n" "$own_exchange"; } > "$oath.next"; chmod 600 "$oath.next"; mv "$oath.next" "$oath"
hive add ardentstudio --yes > "$temporary/studio.log" 2>&1 || { cat "$temporary/studio.log" >&2; fail 'add ardentstudio failed'; }
# This release pins a Magnus that would take an exchanged token for the person's own sign-in, so
# Studio gets no token-exchange policy beside it (it does beside an external Magnus, below).
env_value "$oath" IAM_TOKEN_EXCHANGE_POLICIES | jq -e --argjson own "$own_exchange" '.==$own' >/dev/null || fail 'Studio got a token-exchange policy beside a Magnus that does not confine exchanged tokens, or a policy of another client changed'
[[ $(grep -c '^IAM_TOKEN_EXCHANGE_POLICIES=' "$oath") == 1 ]] || fail 'The token-exchange policies are assigned more than once'
ss_=$(astate ardentstudio)/secrets; studio_env="$install/config/ardentstudio.env"
[[ $(env_value "$studio_env" ARDENT_STUDIO_MAGNUS_URL) == https://magnus:4000 && $(env_value "$studio_env" ARDENT_STUDIO_MAGNUS_CLIENT_SECRET) == "$(cat "$ss_/studio-magnus-client")" && $(env_value "$studio_env" ARDENT_STUDIO_INSTANCE_ID) == "$(jq -r .installation "$configuration")" ]] || fail 'Studio is not configured as fresh setup does'
cmp -s "$install/config/ardentstudio/authority.pem" "$install/config/ingress/backend-ca.pem" && [[ ! -e "$install/config/ardentstudio/tls.key" ]] || fail 'Studio got the wrong certificate files'
env_value "$oath" IAM_MACHINE_CLIENT_POLICIES | jq -e '.["magnus-hivemem"]!=null and .["ardentstudio-magnus"].issuer=="browser" and .["ardentstudio-hivemem"].audience=="hivemem"' >/dev/null || fail 'Studio machine client policies are missing'
env_value "$oath" IAM_MACHINE_CLIENT_SECRETS | jq -e --rawfile magnus "$ss_/studio-magnus-client" '.["ardentstudio-magnus"]==($magnus|rtrimstr("\n")) and .["magnus-hivemem"]!=null' >/dev/null || fail 'Studio machine client secrets are missing'
env_value "$memory" HIVEMEM_OATHWEAVE_SERVICES_JSON | jq -e 'map(.clientId)==["magnus-hivemem","ardentstudio-hivemem"]' >/dev/null || fail 'HiveMem does not link Studio'
for file in "$magnus_env" "$gateway_env"; do
  env_value "$file" MAGNUS_OATHWEAVE_IDENTITIES_JSON | jq -e 'length==2 and .[1]=={issuer:"https://hive.example.com/api/oathweave",subject:"ardentstudio-magnus",localUserId:"ardentstudio",role:"ARDENT_SERVICE"}' >/dev/null || fail "$file does not link Studio"
done
[[ $(env_value "$ingress" ARDENTSTUDIO_ENDPOINT) == http://ardentstudio:8097 ]] && jq -e '.products.ardentstudio=="/api/ardentstudio" and .identity.clients.ardentstudio=="hivexui-ardentstudio"' "$install/config/runtime.json" >/dev/null || fail 'Studio is not routed or in the console'
jq -e '.[0].id=="hivexui-ardentstudio"' "$HIVE_TEST_CLIENTS" >/dev/null || fail 'The Studio console client was not created'
running ardentstudio

# Embermend: its grant in Magnus and its machine clients; then Emberfold, with nothing else to change.
hive add embermend --yes > "$temporary/embermend.log" 2>&1 || { cat "$temporary/embermend.log" >&2; fail 'add embermend failed'; }
es=$(astate embermend)/secrets
# Embermend 0.7.0: the console client and the operator's grant list jobs:recover, as fresh setup's do.
env_value "$oath" IAM_BROWSER_CLIENT_POLICIES | jq -e '.["hivexui-embermend"].permissions|index("embermend:jobs:recover")!=null' >/dev/null || fail 'add embermend did not give its console client jobs:recover'
env_value "$install/config/embermend.env" EMBERMEND_IDENTITY_GRANTS | jq -e 'map(select(.kind=="operator"))|length==1 and (.[0].permissions|index("jobs:recover")!=null)' >/dev/null || fail 'add embermend did not give the operator jobs:recover'
env_value "$install/config/embermend.env" EMBERMEND_IDENTITY_GRANTS | jq -e 'map(select(.kind!="operator"))|all(.permissions|index("jobs:recover")==null)' >/dev/null || fail 'A service grant got jobs:recover'
cmp -s "$install/config/embermend.env" "$install/config/embermend-worker.env" && [[ $(cat "$install/config/embermend-postgres/password") == "$(cat "$es/embermend-db")" && $(env_value "$install/config/embermend.env" MAGNUS_EMBERMEND_TOKEN) == "$(cat "$es/embermend-magnus")" ]] || fail 'Embermend is not configured as fresh setup does'
env_value "$magnus_env" MAGNUS_EMBERMEND_GRANTS_JSON | jq -e --arg token "$(printf '%s' "$(cat "$es/embermend-magnus")" | sha256sum | cut -d ' ' -f1)" '.embermend.tokenSha256==$token and .embermend.targets=={}' >/dev/null || fail 'Magnus has no Embermend grant'
env_value "$oath" IAM_MACHINE_CLIENT_POLICIES | jq -e '(keys|sort)==["ardentstudio-hivemem","ardentstudio-magnus","embermend-coordinator","embermend-verifier","magnus-hivemem"]' >/dev/null || fail 'Embermend machine clients are missing'
[[ $(env_value "$ingress" EMBERMEND_ENDPOINT) == http://embermend:4180 ]] && jq -e '.identity.clients.embermend=="hivexui-embermend"' "$install/config/runtime.json" >/dev/null || fail 'Embermend is not routed or in the console'
running embermend embermend-worker embermend-postgres
rm -f -- "$HIVE_TEST_CLIENTS"
hive add emberfold --yes > "$temporary/emberfold.log" 2>&1 || { cat "$temporary/emberfold.log" >&2; fail 'add emberfold failed'; }
[[ $(env_value "$install/config/emberfold.env" EMBERFOLD_API_TOKEN) == "$(cat "$(astate emberfold)/secrets/context-api")" ]] && jq -e '.port==8096' "$install/config/emberfold/service.json" >/dev/null && [[ ! -e "$HIVE_TEST_CLIENTS" ]] || fail 'Emberfold is not configured as fresh setup does'
grep -q '/api/emberfold/' "$temporary/emberfold.log" || fail 'The Emberfold summary does not say where its API is'
running emberfold

# remove: a product others need is refused; the others go in turn, each taking out exactly what add
# put into the other products, and apply as an upgrade. Data stays unless --purge.
refused 'magnus-gateway, ardentstudio, embermend need Magnus: remove them first' hive remove magnus --yes
refused 'Unattended use needs --yes' hive remove embermend
[[ ! -e "$removals" ]] || fail 'A refused remove started a journal'
: > "$HIVE_TEST_LIFECYCLE"; : > "$HIVE_TEST_REMOVED"
oath_before=$(cat "$oath")
hive remove embermend --yes > "$temporary/remove-embermend.log" 2>&1 || { cat "$temporary/remove-embermend.log" >&2; fail 'remove embermend failed'; }
mapfile -t calls < "$HIVE_TEST_LIFECYCLE"
[[ "${calls[0]}" == 'backup backup false pre-remove-embermend-'* && "${calls[1]}" == 'upgrade upgrade false none '* && "${calls[1]}" != *embermend* ]] || fail "The removal was not backed up and applied: ${calls[*]}"
[[ $(sort "$HIVE_TEST_REMOVED" | paste -sd ' ') == 'embermend embermend-postgres embermend-worker' ]] || fail 'The Embermend containers were not removed'
jq -e '.browserClients==[{id:"hivexui-embermend",description:"HiveXUI embermend browser client",callback:"https://hive.example.com/auth/callback"}] and .machineClients==["embermend-coordinator","embermend-verifier"] and (.permissions|index("embermend:policy"))' "$HIVE_TEST_IDENTITY" >/dev/null || fail 'Oathweave was not asked to delete the Embermend clients'
env_value "$oath" IAM_BROWSER_CLIENT_POLICIES | jq -e '.["hivexui-embermend"]==null and .["hivexui-magnus"]!=null' >/dev/null || fail 'The Embermend browser policy stayed'
env_value "$oath" IAM_MACHINE_CLIENT_POLICIES | jq -e '(keys|sort)==["ardentstudio-hivemem","ardentstudio-magnus","magnus-hivemem"]' >/dev/null && env_value "$oath" IAM_MACHINE_CLIENT_SECRETS | jq -e '(keys|sort)==["ardentstudio-hivemem","ardentstudio-magnus","magnus-hivemem"]' >/dev/null || fail 'The Embermend machine clients stayed'
! grep -q '^MAGNUS_EMBERMEND_GRANTS_JSON=' "$magnus_env" && ! grep -q '^EMBERMEND_ENDPOINT=' "$ingress" && jq -e '.products.embermend==null and .identity.clients.embermend==null' "$install/config/runtime.json" >/dev/null || fail 'Embermend left its grant, route or console entry'
jq -e '.components.embermend==null and .components["embermend-worker"]==null and .components["embermend-postgres"]==null and .components.magnus!=null' "$configuration" >/dev/null || fail 'The installation file still names Embermend'
[[ -f "$install/config/embermend.env" && -d "$(astate embermend)" ]] && cmp -s "$(printf '%s\n' "$install/config/.removals/embermend"/pre-remove-embermend-*/oathweave.env.before)" <(printf '%s\n' "$oath_before") || fail 'remove without --purge did not keep the data and a copy of what it changed'
jq -e '.phase=="complete" and .purge==false and (.backup|startswith("pre-remove-embermend-"))' "$removals/embermend.json" >/dev/null && cmp -s "$removals/embermend.installation-before.json" <(jq . "$removals/embermend.installation-before.json") || fail 'The removal journal is incomplete'
for secret in embermend-coordinator embermend-verifier; do ! grep -qF -- "$(cat "$es/$secret")" "$temporary/remove-embermend.log" "$removals/embermend.json" "$HIVE_TEST_DOCKER" || fail "remove printed $secret"; done
refused 'Embermend is not in this installation' hive remove embermend --yes
# Adding it again needs its data gone: add never adopts a store.
refused 'was removed with its data and configuration kept' hive add embermend --yes
mkdir -p "$install/data/embermend-postgres"; touch "$install/data/embermend-postgres/PG_VERSION"
refused 'remove --purge' hive add embermend --yes
# remove --purge later deletes what that removal kept, after the typed name, and add starts afresh.
refused 'The product name was not typed' hive remove embermend --purge --yes < /dev/null
[[ -d "$install/data/embermend-postgres" ]] || fail 'An unconfirmed purge deleted data'
hive remove embermend --purge --yes <<< embermend > "$temporary/purge-kept.log" 2>&1 || { cat "$temporary/purge-kept.log" >&2; fail 'remove --purge after a kept removal failed'; }
[[ ! -e "$install/data/embermend-postgres" && ! -e "$install/config/embermend.env" && ! -e "$install/config/embermend-worker.env" && ! -e "$(astate embermend)" && ! -e "$install/config/.removals/embermend" ]] || fail 'The kept Embermend data, or the copies its removal kept, were not deleted'
jq -e '.purge==true and .phase=="complete"' "$removals/embermend.json" >/dev/null || fail 'The purge is not journaled'
pre_add=$(cat "$configuration")
hive add embermend --yes > "$temporary/readd-embermend.log" 2>&1 || { cat "$temporary/readd-embermend.log" >&2; fail 'Embermend could not be added again after the purge'; }
# Each add and each removal keeps the file from right before it; the earlier copies are kept aside.
cmp -s "$additions/embermend.installation-before.json" <(printf '%s\n' "$pre_add") && compgen -G "$additions/embermend.installation-before.json.complete-*" >/dev/null || fail 'The second add did not take its own previous file'
pre_remove=$(cat "$configuration") pre_remove_oath=$(cat "$oath")
hive remove embermend --yes > /dev/null 2>&1 || fail 'remove embermend failed again'
cmp -s "$removals/embermend.installation-before.json" <(printf '%s\n' "$pre_remove") && compgen -G "$removals/embermend.installation-before.json.complete-*" >/dev/null || fail 'The second removal did not take its own previous file'
[[ $(compgen -G "$install/config/.removals/embermend/pre-remove-embermend-*" | wc -l) == 1 ]] && cmp -s "$(printf '%s\n' "$install/config/.removals/embermend"/pre-remove-embermend-*/oathweave.env.before)" <(printf '%s\n' "$pre_remove_oath") || fail 'The second removal did not copy the files as they were right before it'

# --purge deletes only after the typed product name; --yes is not enough.
# Studio's token-exchange entry, as an upgrade into a later Magnus merges it, goes with Studio.
next=$(env_value "$oath" IAM_TOKEN_EXCHANGE_POLICIES | jq -c '.+{"ardentstudio-magnus":{subjectAudiences:["ardentstudio"],audiences:{magnus:{permissions:["magnus:view","magnus:operate","magnus:admin"],lifetimeSeconds:120}}}}')
{ grep -v '^IAM_TOKEN_EXCHANGE_POLICIES=' "$oath" || true; printf "IAM_TOKEN_EXCHANGE_POLICIES='%s'\n" "$next"; } > "$oath.next"; chmod 600 "$oath.next"; mv "$oath.next" "$oath"
refused 'The product name was not typed' hive remove ardentstudio --purge --yes < /dev/null
[[ ! -e "$removals/ardentstudio.json" && -f "$install/config/ardentstudio.env" ]] || fail 'An unconfirmed purge changed something'
mkdir -p "$install/data/ardentstudio"; printf 'project\n' > "$install/data/ardentstudio/store"
hive remove ardentstudio --purge --yes <<< ardentstudio > "$temporary/remove-studio.log" 2>&1 || { cat "$temporary/remove-studio.log" >&2; fail 'remove ardentstudio --purge failed'; }
for file in "$magnus_env" "$gateway_env"; do env_value "$file" MAGNUS_OATHWEAVE_IDENTITIES_JSON | jq -e 'length==1 and .[0].role=="ADMIN"' >/dev/null || fail "$file still links Studio"; done
env_value "$memory" HIVEMEM_OATHWEAVE_SERVICES_JSON | jq -e 'map(.clientId)==["magnus-hivemem"]' >/dev/null || fail 'HiveMem still links Studio'
env_value "$oath" IAM_TOKEN_EXCHANGE_POLICIES | jq -e --argjson own "$own_exchange" '.==$own' >/dev/null || fail 'Studio may still exchange tokens after its removal, or a policy of another client went with it'
[[ ! -e "$install/config/ardentstudio.env" && ! -e "$install/config/ardentstudio" && ! -e "$install/data/ardentstudio" && ! -e "$(astate ardentstudio)" ]] || fail '--purge did not delete the Studio data, configuration and secrets'
[[ -f "$install/config/magnus.env" && -f "$install/config/magnus-gateway.env" && -f "$install/config/emberfold.env" ]] || fail '--purge deleted another product'
grep -q 'Data:      deleted' "$temporary/remove-studio.log" || fail 'The purge summary is wrong'

# The gateway: Magnus says again it has no drain participant, and the terminal permission goes.
hive remove magnus-gateway --yes > "$temporary/remove-gateway.log" 2>&1 || { cat "$temporary/remove-gateway.log" >&2; fail 'remove magnus-gateway failed'; }
grep -qx "RESOURCE_ENROLLMENT_DASHBOARD_PARTICIPANT='absent'" "$magnus_env" && ! grep -q '^FLEET_GATEWAY\|^RESOURCE_ENROLLMENT_DASHBOARD_SECRET=' "$magnus_env" || fail 'Magnus still sends drain challenges to a removed gateway'
env_value "$oath" IAM_BROWSER_CLIENT_POLICIES | jq -e '.["hivexui-magnus"].permissions==["magnus:view","magnus:operate","magnus:admin"]' >/dev/null || fail 'The terminal permission stayed in the Magnus policy'
jq -e '.browserClients==[] and .permissions==["magnus:terminal"]' "$HIVE_TEST_IDENTITY" >/dev/null || fail 'SUITE_ADMIN kept the terminal permission'
jq -e '.bootstrap.magnusGateway==null and .components["magnus-gateway"]==null' "$configuration" >/dev/null && ! grep -q '^MAGNUS_GATEWAY_' "$ingress" || fail 'The gateway stayed in the installation file or the ingress'
hive remove emberfold --yes > /dev/null 2>&1 || fail 'remove emberfold failed'

# Magnus last: its host agent, agent port, policies, machine client and HiveMem link go too; with
# --purge its data, and a later add starts afresh.
mkdir -p "$install/data/magnus-postgres"; printf 'pg\n' > "$install/data/magnus-postgres/PG_VERSION"
# The HiveSkills registry's Magnus executor client, as fresh setup declares it for a skillsDeployment.
for key in IAM_MACHINE_CLIENT_POLICIES IAM_MACHINE_CLIENT_SECRETS; do
  next=$(env_value "$oath" "$key" | jq -c --arg key "$key" '(. // {}) + {"hiveskills-magnus-executor":(if $key=="IAM_MACHINE_CLIENT_SECRETS" then "fake-executor-client-secret" else {audience:"magnus",permissions:["magnus:hiveskills"],lifetimeSeconds:300,rotationOwner:"hive-suite",issuer:"browser"} end)}')
  { grep -v "^$key=" "$oath" || true; printf "%s='%s'\n" "$key" "$next"; } > "$oath.next"; chmod 600 "$oath.next"; mv "$oath.next" "$oath"
done
jq --arg path "$oath" --arg sha "$(sha256sum "$oath" | cut -d ' ' -f1)" '.files[$path]=$sha' "$install/config/.initializer/receipt.json" > "$temporary/receipt.next" && mv "$temporary/receipt.next" "$install/config/.initializer/receipt.json"
: > "$HIVE_TEST_LIFECYCLE"
hive remove magnus --purge --yes <<< magnus > "$temporary/remove-magnus.log" 2>&1 || { cat "$temporary/remove-magnus.log" >&2; fail 'remove magnus --purge failed'; }
grep -qx 'agent-removed' "$HIVE_TEST_LIFECYCLE" || fail 'The installer host agent was not removed with Magnus'
[[ ! -e "$install/config/ingress/native-listeners-magnus-agents.caddy" ]] && jq -e '.console.nativeListeners==null and .components.magnus==null and .components["magnus-redis"]==null' "$configuration" >/dev/null || fail 'The agent port or the components stayed'
env_value "$oath" IAM_BROWSER_CLIENT_POLICIES | jq -e '.["hivexui-magnus"]==null and .["hivexui-oathweave"]!=null' >/dev/null && ! grep -q '^IAM_MACHINE_CLIENT_' "$oath" && ! grep -q '^HIVEMEM_OATHWEAVE_SERVICES_JSON=' "$memory" || fail 'Magnus left Oathweave or HiveMem settings'
grep -qx 'JWT_ISSUER=oathweave-example' "$oath" && grep -qx 'QDRANT_API_KEY=0000' "$memory" || fail 'remove changed unrelated settings'
! grep -q '^MAGNUS_' "$ingress" && jq -e '.products.magnus==null and .products.oathweave=="/api/oathweave"' "$install/config/runtime.json" >/dev/null || fail 'Magnus is still routed or in the console'
[[ ! -e "$magnus_env" && ! -e "$install/data/magnus-postgres" && ! -e "$(astate magnus)" ]] || fail '--purge did not delete the Magnus data'
for file in "$oath" "$ingress" "$install/config/runtime.json"; do
  jq -e --arg path "$file" --arg sha "$(sha256sum "$file" | cut -d ' ' -f1)" '.files[$path]==$sha' "$install/config/.initializer/receipt.json" >/dev/null || fail "The initializer record of $file does not follow the removal"
done
hive add magnus --yes > "$temporary/readd.log" 2>&1 || { cat "$temporary/readd.log" >&2; fail 'Magnus could not be added again after remove --purge'; }

# An external Magnus: add magnus is refused; Embermend and Studio use it, and what it needs
# waits in a protected file.
fixture fresh
jq '.external={magnus:{url:"https://magnus.example.com"}}' "$configuration" > "$configuration.next"; mv "$configuration.next" "$configuration"; chmod 600 "$configuration"
refused 'uses an external Magnus' hive add magnus --yes
hive add embermend --yes > "$temporary/external.log" 2>&1 || { cat "$temporary/external.log" >&2; fail 'add embermend with an external Magnus failed'; }
[[ $(env_value "$install/config/embermend.env" MAGNUS_URL) == https://magnus.example.com ]] || fail 'Embermend does not use the external Magnus'
fragment="$(astate embermend)/external-magnus.env"
[[ $(stat -c %a "$fragment") == 600 ]] && env_value "$fragment" MAGNUS_EMBERMEND_GRANTS_JSON | jq -e --arg name "embermend-$(jq -r .installation "$configuration")" 'keys==[$name]' >/dev/null || fail 'The external Magnus fragment is wrong'
grep -qF "External Magnus: add the entries in $fragment" "$temporary/external.log" || fail 'The external Magnus entries were not pointed out'
hive add ardentstudio --yes > /dev/null 2>&1 || fail 'add ardentstudio with an external Magnus failed'
# Beside an external Magnus, which the operator upgrades first, Studio may exchange a signed-in
# person's token: its Magnus client, people's Studio tokens, the Magnus audience and the three role
# permissions only.
env_value "$oath" IAM_TOKEN_EXCHANGE_POLICIES | jq -e '.=={"ardentstudio-magnus":{subjectAudiences:["ardentstudio"],audiences:{magnus:{permissions:["magnus:view","magnus:operate","magnus:admin"],lifetimeSeconds:120}}}}' >/dev/null || fail 'Studio beside an external Magnus did not get the reviewed token-exchange policy'
[[ $(grep -c '^IAM_TOKEN_EXCHANGE_POLICIES=' "$oath") == 1 ]] || fail 'The token-exchange policies are assigned more than once'
env_value "$(astate ardentstudio)/external-magnus.env" MAGNUS_OATHWEAVE_IDENTITIES_JSON | jq -e '.==[{issuer:"https://hive.example.com/api/oathweave",subject:"ardentstudio-magnus",localUserId:"ardentstudio",role:"ARDENT_SERVICE"}]' >/dev/null || fail 'The external Magnus does not get the Studio link'
running embermend embermend-worker embermend-postgres
hive remove embermend --yes > "$temporary/external-remove.log" 2>&1 || { cat "$temporary/external-remove.log" >&2; fail 'remove embermend with an external Magnus failed'; }
grep -q 'remove the embermend-.* grant from MAGNUS_EMBERMEND_GRANTS_JSON' "$temporary/external-remove.log" || fail 'The external Magnus grant was not pointed out'

# An interrupted removal continues where it stopped, without a second backup, and only the same way.
fixture fresh
hive add emberfold --yes > /dev/null 2>&1 || fail 'add emberfold failed'
: > "$HIVE_TEST_LIFECYCLE"; touch "$HIVE_TEST_FAIL_UPGRADE"
refused 'Repeat the same remove command' hive remove emberfold --yes
jq -e '.phase=="configured"' "$removals/emberfold.json" >/dev/null && jq -e '.components.emberfold==null' "$configuration" >/dev/null || fail 'The interrupted removal is not journaled'
refused 'was started without --purge' hive remove emberfold --purge --yes <<< emberfold
hive remove emberfold --yes > "$temporary/resume-remove.log" 2>&1 || { cat "$temporary/resume-remove.log" >&2; fail 'The interrupted removal did not continue'; }
grep -q 'Continue removing Emberfold' "$temporary/resume-remove.log" && [[ $(grep -c '^backup ' "$HIVE_TEST_LIFECYCLE") == 1 && $(grep -c '^upgrade ' "$HIVE_TEST_LIFECYCLE") == 2 ]] || fail 'The continuation repeated a step'
jq -e '.phase=="complete"' "$removals/emberfold.json" >/dev/null || fail 'The continued removal did not complete'

# A migrated installation: remove takes out only what add put there.
fixture migrated
jq --arg root "$install" '.components.emberfold={host:"control",envFile:($root+"/config/emberfold.env"),configDirectory:($root+"/config/emberfold")}' "$configuration" > "$configuration.next"; mv "$configuration.next" "$configuration"; chmod 600 "$configuration"
refused 'came with migrate-native' hive remove emberfold --yes
hive add cindertrace --yes > /dev/null 2>&1 || fail 'add cindertrace failed on a migrated installation'
running cindertrace cindertrace-postgres cindertrace-redis
hive remove cindertrace --yes > /dev/null 2>&1 || fail 'remove cindertrace failed on a migrated installation'
env_value "$install/config/oathweave-renamed.env" IAM_BROWSER_CLIENT_POLICIES | jq -e '.["hivexui-cindertrace"]==null and .["hivexui-oathweave"]!=null' >/dev/null && ! grep -q '^CINDERTRACE_' "$ingress" || fail 'remove cindertrace left its policy or route'

printf 'Passed: add backs up first, configures each product (Cindertrace, ChatterMost, the collector, Magnus with its agent port, the fleet gateway, Studio, Embermend, Emberfold) as fresh setup does, gives the installed products their links, clients, grants and routes, records the components and applies them as an upgrade, resumes after interruptions, refuses unsafe states and missing dependencies, and works on fresh, migrated and external-Magnus installations; remove refuses a product others need, takes out exactly what add put in, applies it as an upgrade, keeps data unless --purge after the typed name, and allows a fresh add afterwards.\n'
