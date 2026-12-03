#!/usr/bin/env bash
# hive.sh migrate-native controller paths with fake data and stubbed containers. Nothing is
# started. The real flow is rehearsed by scripts/suite/native-migration-rehearsal.mjs.
set -Eeuo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
source "$ROOT/scripts/suite/test-catalog.sh"
temporary=$(mktemp -d)
trap 'rm -rf -- "$temporary"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
command -v sqlite3 >/dev/null || { printf 'migrate-native tests skipped: sqlite3 is not installed\n'; exit 0; }
user="$(id -u):$(id -g)"
source_root="$temporary/restored/state"
directory="$temporary/suite"
fqdn=hive.example.com
mkdir -m 700 "$temporary/bin" "$temporary/restored" "$temporary/restored/recovery"

# ---- A fake native installation. ----
mkdir -p "$source_root"/{opt/hive-iam/certs,opt/hive-iam/prisma,opt/hive-iam/audit-logs,opt/hive-router/shared/certs,opt/hive-router/shared/data,opt/hivemem/certs,opt/hive-skills/shared/data/archives,var/opt/hivemem/models,var/lib/hive-iam-keyring/releases/r1/previous}
ln -s releases/r1 "$source_root/var/lib/hive-iam-keyring/current"
certificate() { # NAME SAN
  openssl req -x509 -newkey rsa:2048 -nodes -days 30 -subj "/CN=$1" -addext "subjectAltName=$2" -keyout "$3.key" -out "$3.crt" >/dev/null 2>&1
}
certificate "$fqdn" "DNS:$fqdn" "$source_root/opt/hive-router/shared/certs/server"
mkdir -p "$source_root/var/lib/hive-iam-pki"
openssl req -x509 -newkey rsa:2048 -nodes -days 365 -subj '/CN=fake identity authority' -addext 'basicConstraints=critical,CA:TRUE' -keyout "$source_root/var/lib/hive-iam-pki/ca.key" -out "$source_root/var/lib/hive-iam-pki/ca.crt" >/dev/null 2>&1
cp "$source_root/var/lib/hive-iam-pki/ca.crt" "$source_root/opt/hive-iam/certs/ca.crt"
openssl req -new -newkey rsa:2048 -nodes -subj /CN=hive -keyout "$source_root/opt/hive-iam/certs/server.key" -out "$temporary/leaf.csr" >/dev/null 2>&1
printf 'subjectAltName=DNS:hive,DNS:%s,DNS:localhost,IP:127.0.0.1\n' "$fqdn" > "$temporary/leaf.ext"
openssl x509 -req -in "$temporary/leaf.csr" -CA "$source_root/var/lib/hive-iam-pki/ca.crt" -CAkey "$source_root/var/lib/hive-iam-pki/ca.key" -CAcreateserial -days 1 -extfile "$temporary/leaf.ext" -out "$source_root/opt/hive-iam/certs/server.crt" >/dev/null 2>&1
certificate hive 'DNS:hive,DNS:localhost' "$source_root/opt/hivemem/certs/server"
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out "$source_root/var/lib/hive-iam-keyring/current/active-private.pem" >/dev/null 2>&1
openssl pkey -in "$source_root/var/lib/hive-iam-keyring/current/active-private.pem" -pubout -out "$source_root/var/lib/hive-iam-keyring/current/active-public.pem" >/dev/null 2>&1
printf 'JWT_PRIVATE_KEY_PATH=/var/lib/hive-iam-keyring/current/active-private.pem\nJWT_PUBLIC_KEY_PATH=/var/lib/hive-iam-keyring/current/active-public.pem\nJWT_PREVIOUS_PUBLIC_KEY_PATHS=\n' > "$source_root/var/lib/hive-iam-keyring/current/keyring.env"
policies='{"portal":{"audience":"portal","permissions":["portal:read"],"lifetimeSeconds":3600,"rotationOwner":"portal"},"exporter":{"audience":"hive-router","permissions":["iam:audit:read"],"lifetimeSeconds":3600,"rotationOwner":"security-exporter"}}'
cat > "$source_root/opt/hive-iam/.env" <<ENV
DATABASE_URL=file:./prisma/iam.db
REDIS_URL=redis://localhost:6379
REDIS_PREFIX=hive-iam
JWT_ISSUER=hive-iam
COOKIE_SECRET=fake-cookie-secret
IAM_AGENT_SECRET=example-agent-value
TLS_CERT_PATH=certs/server.crt
TLS_KEY_PATH=certs/server.key
PORT=4200
AUDIT_LOG_DIR=./audit-logs
TRUSTED_PROXY_IPS=192.0.2.10
SEED_ADMIN_PASSWORD=fake-seed-password-must-not-copy
IAM_MACHINE_CLIENT_POLICIES='$policies'
ENV
cat > "$source_root/opt/hive-router/shared/.env" <<'ENV'
API_PORT=4020
ADMIN_PORT=443
PUBLIC_API_URL=https://hive:4020
DATABASE_URL=file:/opt/hive-router/shared/data/router.db
TLS_CERT_PATH=/opt/hive-router/shared/certs/server.crt
TLS_KEY_PATH=/opt/hive-router/shared/certs/server.key
HIVE_ROUTER_SECRET=fake-router-secret
HIVE_ROUTER_IAM_ISSUER=hive-iam
HIVE_ROUTER_IAM_CLIENT_ID=hive-router
HIVE_ROUTER_IAM_CLIENT_SECRET=fake-client-secret
HIVE_ROUTER_OS_AUTH_COMMAND=/must/not/copy
HIVE_ROUTER_SECURITY_EXPORT_TOKEN_HASH=$argon2id$v=19$m=65536$fakesalt$fakehash
HIVE_ROUTER_SECURITY_EXPORTER_CLIENT_ID=legacy-exporter-name
ENV
cat > "$source_root/opt/hivemem/.env" <<'ENV'
HIVEMEM_JWT_SECRET=superseded-fake-secret
HIVEMEM_JWT_SECRET=effective-fake-secret
HIVEMEM_WEB_PORT=18443
HIVEMEM_RENEWAL_SECRET=fake-renewal-secret
HIVEMEM_ADMIN_TOKEN=fake-admin-token
HIVEMEM_EMBEDDING_MODEL_PATH=/var/opt/hivemem/models/fake.gguf
HIVEMEM_ADMIN_OS_LOGIN_ENABLED=true
ENV
cat > "$source_root/opt/hive-skills/shared/.env" <<ENV
HIVE_SKILLS_PORT=4030
HIVE_SKILLS_PUBLIC_URL=https://$fqdn:4030
HIVE_SKILLS_DATA_DIR=/opt/hive-skills/shared/data
HIVE_SKILLS_ADMIN_USERS=operator
HIVE_SKILLS_TLS_CERT_FILE=/opt/hive-router/shared/certs/server.crt
HIVE_SKILLS_TLS_KEY_FILE=/opt/hive-router/shared/certs/server.key
HIVE_SKILLS_SESSION_SECRET=fake-skills-secret
ENV
sqlite3 "$source_root/opt/hive-iam/prisma/iam.db" "PRAGMA journal_mode=WAL;
  CREATE TABLE users (id TEXT PRIMARY KEY, username TEXT, email TEXT, active INTEGER, mfaEnabled INTEGER, lastLoginAt TEXT, passwordChangedAt TEXT, lockedUntil TEXT, passwordHash TEXT);
  CREATE TABLE roles (id TEXT PRIMARY KEY, name TEXT); CREATE TABLE user_role_assignments (userId TEXT, roleId TEXT);
  CREATE TABLE webauthn_credentials (userId TEXT); CREATE TABLE password_policies (maxAgeDays INTEGER, isDefault INTEGER);
  INSERT INTO users VALUES ('subject-admin','admin','same@example.com',1,0,'2026-01-01T00:00:00.000+00:00','2020-01-01T00:00:00.000+00:00',NULL,'fake-hash-admin');
  INSERT INTO users VALUES ('subject-other','other','same@example.com',1,0,NULL,'2030-01-01T00:00:00.000+00:00',NULL,'fake-hash-other');
  INSERT INTO roles VALUES ('r1','SUPER_ADMIN'); INSERT INTO user_role_assignments VALUES ('subject-admin','r1'); INSERT INTO password_policies VALUES (90,1);" >/dev/null
sqlite3 "$source_root/opt/hive-router/shared/data/router.db" "CREATE TABLE AdminUser (id TEXT, username TEXT); INSERT INTO AdminUser VALUES ('local-admin','admin');"
sqlite3 "$source_root/opt/hive-skills/shared/data/registry.sqlite" "CREATE TABLE releases (id TEXT);"
machine=$(printf 'fake-machine-id' | sha256sum | cut -d ' ' -f1)
printf '{"schemaVersion":2,"host":"hive","machineId":"fake-machine-id"}\n' > "$temporary/restored/recovery/manifest.json"

# ---- A signed release and an installation configuration. ----
openssl genpkey -algorithm ED25519 -out "$temporary/publisher.key" >/dev/null 2>&1
openssl pkey -in "$temporary/publisher.key" -pubout -out "$temporary/publisher.pub" >/dev/null 2>&1
component() { jq -nc --arg user "$user" --arg kind "$1" --arg image "example.com/$2@sha256:$(printf '%064d' 1)" --arg format "$2-v1" '{image:$image,kind:$kind,storageFormat:$format,service:{user:$user,healthcheck:{test:["CMD","true"]}}}'; }
jq -n --arg user "$user" --argjson app "$(component application fixture)" --argjson data "$(component datastore fixture)" --argjson ui "$(component static-ui ui)" --argjson ingress "$(component ingress ingress)" '
  {schema:1,version:"0.1.0",networks:{"identity-data":{driver:"bridge",internal:true}},profiles:{core:["hive-registry"],full:["hive-registry"]},
   components:{"hive-registry":$app,oathweave:$app,"oathweave-redis":$data,emberpath:$app,hivemem:$app,"hivemem-qdrant":$data,hiveskills:$app,hivexui:$ui,ingress:$ingress}}' > "$temporary/release.json"
hive_test_catalog "$temporary/release.json"
openssl pkeyutl -sign -inkey "$temporary/publisher.key" -rawin -in "$temporary/release.json" -out "$temporary/release.json.sig"
printf '{"schema":1,"installation":"primary","links":[{"product":"emberpath","subject":"subject-admin","localId":"local-admin","approved":true}],"grants":[{"subject":"subject-admin","role":"SUITE_ADMIN","approved":true}]}\n' > "$temporary/links.json"
chmod 600 "$temporary/links.json"
jq -n --arg base "$directory" --arg root "$source_root" --arg control "$temporary/bin/native-control" --arg machine "$machine" --arg links "$temporary/links.json" --arg token "$temporary/admin-token" --arg origin "https://$fqdn" '
  def placed($name): {host:"control",envFile:($base+"/config/"+$name+".env"),configDirectory:($base+"/config/"+$name)};
  {schema:1,installation:"primary",release:"0.1.0",profile:"custom",origin:$origin,hosts:{control:{target:"local",directory:$base,minimumFreeMiB:0}},
   components:{"hive-registry":placed("hive-registry"),oathweave:placed("oathweave"),"oathweave-redis":{host:"control",configDirectory:($base+"/config/oathweave-redis")},emberpath:placed("emberpath"),hivemem:placed("hivemem"),"hivemem-qdrant":{host:"control",configDirectory:($base+"/config/hivemem-qdrant")},hiveskills:placed("hiveskills"),hivexui:{host:"control"},ingress:placed("ingress")},
   agents:[],inference:[],
   console:{host:"control",bindAddress:"0.0.0.0",httpsPort:443,runtimeFile:($base+"/config/runtime.json"),nativeListeners:[{port:4020,component:"emberpath"},{port:4200,component:"oathweave"},{port:18443,component:"hivemem"},{port:4030,component:"hiveskills"}],networkSubnet:"10.200.0.0/24"},
   nativeMigration:{schema:1,rehearsal:true,expectedHost:"hive",machineIdSHA256:$machine,browserIssuer:($origin+"/api/oathweave"),reviewedLinksFile:$links,dataAliases:{hiveskills:"/opt/hive-skills/shared/data"},
     adminAccount:{subject:"subject-admin",username:"admin",tokenFile:$token},
     source:{root:$root,serviceManager:"command",controlCommand:$control,qdrantUrl:"http://192.0.2.1:6333",redisUrl:"redis://192.0.2.1:6379",dataNetwork:"fake"}}}' > "$temporary/config.json"
chmod 600 "$temporary/config.json"
# Records every call. Native control is a stub; nothing ever really starts or stops.
cat > "$temporary/bin/docker" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$temporary/docker.calls"
case "\$1 \$2" in 'compose -f') if [[ "\$*" == *issue-reset-token* ]]; then printf '{"account":"subject-admin","expiresAt":"2030-01-01T00:00:00.000Z"}\n'; fi;; esac
exit 0
STUB
cat > "$temporary/bin/native-control" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$temporary/native.calls"
[[ "\$1" != is-active ]] || [[ -f "$temporary/native-running" ]]
STUB
chmod 700 "$temporary/bin/docker" "$temporary/bin/native-control"
touch "$temporary/native-running"
hive() {
  local subcommand=$1 config=$2; shift 2
  PATH="$temporary/bin:$PATH" "$ROOT/hive.sh" migrate-native "$subcommand" --config "$config" --manifest "$temporary/release.json" --trust-key "$temporary/publisher.pub" --non-interactive "$@"
}
refused() { # MESSAGE COMMAND...
  local message=$1; shift
  if "$@" > "$temporary/result" 2>&1; then fail "Accepted: $*"; fi
  grep -q -- "$message" "$temporary/result" || { cat "$temporary/result" >&2; fail "Expected refusal '$message'"; }
}

# ---- Configuration validation and installation binding. ----
variant() { jq "$1" "$temporary/config.json" > "$temporary/variant.json"; chmod 600 "$temporary/variant.json"; }
variant '.nativeMigration.source.serviceManager="command"|.nativeMigration.rehearsal=false'
refused 'Invalid nativeMigration' hive plan "$temporary/variant.json"
variant '.nativeMigration.browserIssuer="http://insecure.example.com"'
refused 'Invalid nativeMigration' hive plan "$temporary/variant.json"
variant '.bootstrap={adminUsername:"a"}'
refused 'Invalid' hive plan "$temporary/variant.json"
variant '.nativeMigration.expectedHost="other"'
refused 'independent installations are never mixed' hive plan "$temporary/variant.json"
variant '.nativeMigration.machineIdSHA256=("0"*64)'
refused 'independent installations are never mixed' hive plan "$temporary/variant.json"
printf '{"schema":1,"installation":"secondary","links":[],"grants":[]}\n' > "$temporary/other-links.json"; chmod 600 "$temporary/other-links.json"
jq --arg links "$temporary/other-links.json" '.nativeMigration.reviewedLinksFile=$links' "$temporary/config.json" > "$temporary/variant.json"; chmod 600 "$temporary/variant.json"
refused 'belongs to another installation' hive plan "$temporary/variant.json"
tar -C "$temporary/restored" -czf "$temporary/this.tar.gz" recovery
mkdir -p "$temporary/other/recovery"; printf '{"schemaVersion":2,"host":"secondary","machineId":"other"}\n' > "$temporary/other/recovery/manifest.json"
tar -C "$temporary/other" -czf "$temporary/other.tar.gz" recovery
jq --arg archive "$temporary/other.tar.gz" '.nativeMigration.source.archive=$archive' "$temporary/config.json" > "$temporary/variant.json"; chmod 600 "$temporary/variant.json"
refused 'This archive belongs to another installation' hive plan "$temporary/variant.json"
jq --arg archive "$temporary/this.tar.gz" '.nativeMigration.source.archive=$archive' "$temporary/config.json" > "$temporary/variant.json"; chmod 600 "$temporary/variant.json"
hive plan "$temporary/variant.json" > /dev/null || fail 'The right archive was refused'

# ---- plan reads only. ----
hive plan "$temporary/config.json" > "$temporary/plan.json"
[[ ! -e "$directory" ]] || fail 'plan created the installation directory'
[[ ! -s "$temporary/native.calls" ]] || ! grep -qE '^(stop|start) ' "$temporary/native.calls" || fail 'plan controlled a native service'
jq -e '.bindingVerified==true and .modelFilesCopied==false and ([.nativeListeners[].port]|sort)==[443,4020,4030,4200,18443]' "$temporary/plan.json" >/dev/null || fail 'plan inventory'
jq -e '.administrator.found==true and (.administrator.candidates|length)==2 and (.administrator.candidates[]|select(.username=="admin")|.passwordExpired==true and .roles=="SUPER_ADMIN")' "$temporary/plan.json" >/dev/null || fail 'plan administrator candidates'
# Same email on two accounts links nothing: only the reviewed entry applies.
jq -e '.identity.links.applied==[{product:"emberpath",subject:"subject-admin",localId:"local-admin"}] and .identity.links.grants==[{subject:"subject-admin",role:"SUITE_ADMIN"}]' "$temporary/plan.json" >/dev/null || fail 'plan links'
jq -e '[.decisions[]]|any(test("hivemem")) and any(test("hiveskills"))' "$temporary/plan.json" >/dev/null || fail 'plan must list missing links'
variant '.nativeMigration.adminAccount=null'
hive plan "$temporary/variant.json" | jq -e '[.decisions[]]|any(test("Confirm the administrator"))' >/dev/null || fail 'An unconfirmed administrator must be a decision, never a guess'

# Links are never guessed: an unknown subject or local account is refused, an unapproved one stays pending.
printf '{"schema":1,"installation":"primary","links":[{"product":"emberpath","subject":"subject-from-other-installation","localId":"local-admin","approved":true},{"product":"emberpath","subject":"subject-admin","localId":"no-such-account","approved":true},{"product":"hivemem","subject":"subject-admin","localId":"agent-one","approved":false}],"grants":[]}\n' > "$temporary/bad-links.json"; chmod 600 "$temporary/bad-links.json"
jq --arg links "$temporary/bad-links.json" '.nativeMigration.reviewedLinksFile=$links' "$temporary/config.json" > "$temporary/variant.json"; chmod 600 "$temporary/variant.json"
hive plan "$temporary/variant.json" > "$temporary/bad-plan.json"
jq -e '(.identity.links.applied|length)==0 and (.identity.links.refused|length)==2 and (.identity.links.pending|length)==1' "$temporary/bad-plan.json" >/dev/null || fail 'Link review'

# ---- Native names map to product names; values stay byte-exact. ----
input() { jq -nc --arg action "$1" --slurpfile c "$temporary/config.json" --slurpfile links "$temporary/links.json" --slurpfile r "$temporary/release.json" --arg template "$(base64 -w0 "$ROOT/deployment/Caddyfile")" --arg script "$(base64 -w0 "$ROOT/scripts/suite/set-admin-password.sh")" --arg tool "$(base64 -w0 "$ROOT/scripts/suite/migrate-native-data.mjs")" '
  $c[0] as $config | {directory:$config.hosts.control.directory,installation:$config.installation,host:"control",action:$action,plan:("a"*64),origin:$config.origin,version:"0.1.0",operation:"install",
  placements:$config.components,console:$config.console,nativeMigration:$config.nativeMigration,reviewedLinks:$links[0],ingressTemplate:$template,adminScript:$script,dataTool:$tool,
  bootstrapServiceUsers:($r[0].components|map_values(.service.user)),bootstrapImages:($r[0].components|map_values(.image))} + (if env.HIVE_TEST_NATIVE_ISSUERS=="true" then {emberpathNativeIssuers:true} else {} end)'; }
host_action() { input "$1" | PATH="$temporary/bin:$PATH" bash "$ROOT/scripts/suite/migrate-native-host.sh"; }
host_action native-configure 2> "$temporary/configure.log" || { cat "$temporary/configure.log" >&2; fail 'configure'; }
env_of() { sed -n "s/^$2='\(.*\)'$/\1/p" "$directory/config/$1.env"; }
[[ $(env_of oathweave IAM_MACHINE_CLIENT_POLICIES) == "$policies" ]] || fail 'The machine-client policy must stay byte-identical'
[[ $(env_of oathweave JWT_ISSUER) == hive-iam ]] || fail 'The native issuer must stay'
[[ $(env_of oathweave COOKIE_SECRET) == fake-cookie-secret ]] || fail 'Native secrets carry over'
[[ $(env_of oathweave TRUSTED_PROXY_IPS) == 192.0.2.10,10.200.0.0/24 ]] || fail 'The ingress subnet must be a trusted proxy, added to the native list'
[[ $(env_of oathweave IAM_BROWSER_ISSUER) == "https://$fqdn/api/oathweave" ]] || fail 'Browser issuer'
! grep -q '^HIVE_INGRESS_TRUSTED_PROXIES=' "$directory/config/ingress.env" || fail 'A migrated ingress trusts a forwarding proxy nobody configured'
! grep -q SEED_ "$directory/config/oathweave.env" || fail 'Seed values must not reach the suite'
[[ $(env_of emberpath HIVE_ROUTER_SECURITY_EXPORT_TOKEN_HASH) == '$argon2id$v=19$m=65536$fakesalt$fakehash' ]] || fail 'A dollar sign must survive literally'
[[ $(env_of emberpath HIVE_ROUTER_SECURITY_EXPORTER_CLIENT_ID) == legacy-exporter-name ]] || fail 'The kept client name must carry over'
! grep -q OS_AUTH_COMMAND "$directory/config/emberpath.env" || fail 'The host authentication helper must not carry over'
# The native security exporter issuer: an Emberpath before 2.12.0 reads only HIVE_ROUTER_IAM_ISSUER;
# from 2.12.0 (emberpathNativeIssuers) the same value goes to OATHWEAVE_NATIVE_ISSUERS instead.
[[ $(env_of emberpath HIVE_ROUTER_IAM_ISSUER) == hive-iam ]] && ! grep -q '^OATHWEAVE_NATIVE_ISSUERS=' "$directory/config/emberpath.env" || fail 'An older Emberpath must keep HIVE_ROUTER_IAM_ISSUER'
HIVE_TEST_NATIVE_ISSUERS=true host_action native-configure 2> "$temporary/configure.log" || { cat "$temporary/configure.log" >&2; fail 'configure for Emberpath 2.12.0'; }
[[ $(env_of emberpath OATHWEAVE_NATIVE_ISSUERS) == hive-iam ]] && ! grep -q '^HIVE_ROUTER_IAM_ISSUER=' "$directory/config/emberpath.env" || fail 'Emberpath 2.12.0 must get OATHWEAVE_NATIVE_ISSUERS in place of HIVE_ROUTER_IAM_ISSUER'
[[ $(env_of emberpath HIVE_ROUTER_IAM_CLIENT_ID) == hive-router && $(env_of emberpath HIVE_ROUTER_SECURITY_EXPORTER_CLIENT_ID) == legacy-exporter-name ]] || fail 'The other native settings must carry over with Emberpath 2.12.0'
sed -i "s|^HIVE_ROUTER_IAM_ISSUER=.*|HIVE_ROUTER_IAM_ISSUER=https://identity.example.com/api/oathweave|" "$source_root/opt/hive-router/shared/.env"
HIVE_TEST_NATIVE_ISSUERS=true host_action native-configure 2> "$temporary/configure.log" || { cat "$temporary/configure.log" >&2; fail 'configure with an https issuer'; }
[[ $(env_of emberpath HIVE_ROUTER_IAM_ISSUER) == https://identity.example.com/api/oathweave ]] && ! grep -q '^OATHWEAVE_NATIVE_ISSUERS=' "$directory/config/emberpath.env" || fail 'An https issuer must stay as it is'
sed -i "s|^HIVE_ROUTER_IAM_ISSUER=.*|HIVE_ROUTER_IAM_ISSUER=hive-iam|" "$source_root/opt/hive-router/shared/.env"
host_action native-configure 2> "$temporary/configure.log" || { cat "$temporary/configure.log" >&2; fail 'configure again'; }
grep -qx "EMBERPATH_PASSWORD_RELAY='false'" "$directory/config/emberpath.env" || fail 'The migrated Emberpath keeps its password relay'
[[ $(env_of emberpath EMBERPATH_OATHWEAVE_IDENTITIES_JSON) == "[{\"issuer\":\"https://$fqdn/api/oathweave\",\"subject\":\"subject-admin\",\"localId\":\"local-admin\"}]" ]] || fail 'Reviewed link'
[[ $(env_of hivemem HIVEMEM_JWT_SECRET) == effective-fake-secret ]] || fail 'The last assignment wins, as in systemd'
[[ $(env_of hivemem HIVEMEM_ADMIN_OS_LOGIN_ENABLED) == false ]] || fail 'Containers have no PAM'
! grep -q MODEL_PATH "$directory/config/hivemem.env" || fail 'No model path carries over'
[[ $(env_of hiveskills HIVE_SKILLS_DATA_DIR) == /opt/hive-skills/shared/data ]] || fail 'Stored archive paths must keep resolving'
[[ $(env_of hiveskills HIVESKILLS_OATHWEAVE_IDENTITIES_JSON) == '[]' ]] || fail 'No unreviewed link'

# ---- Native listeners keep their ports and certificates. ----
config="$directory/config/ingress"
for port in 443 4020 4200 18443 4030; do [[ -f "$config/native/$port.crt" && -f "$config/native/$port.key" ]] || fail "Listener $port has no certificate"; done
cmp -s "$config/native/4200.crt" "$source_root/opt/hive-iam/certs/server.crt" || fail 'The identity port keeps its native certificate'
cmp -s "$config/native/18443.crt" "$source_root/opt/hivemem/certs/server.crt" || fail 'The memory port keeps its native certificate'
cmp -s "$config/console.crt" "$source_root/opt/hive-router/shared/certs/server.crt" || fail 'The console keeps its native certificate'
grep -q '^:4200 {' "$config/native-listeners.caddy" && grep -q 'reverse_proxy https://oathweave:4200' "$config/native-listeners.caddy" || fail 'Identity listener'
grep -q 'reverse_proxy https://hivemem:18790' "$config/native-listeners.caddy" || fail 'Memory listener'
grep -q '^:4030 {' "$config/native-listeners.caddy" || fail 'Skills listener'
! grep -qE '^:(4100|9090) ' "$config/native-listeners.caddy" || fail 'Ports owned by other services are never taken'
# The console port keeps HiveMem's own /v1 routes; the rest of /v1 is the model API, as on a fresh install.
! grep -q 'handle /v1/\*' "$config/native-routes.caddy" || fail 'The overlay must not shadow the model API at /v1'
sed -n '/^handle @native_memory {$/,/^}$/p' "$config/native-routes.caddy" | grep -q 'reverse_proxy {$HIVEMEM_ENDPOINT}' || fail 'HiveMem /v1 routes on the console port reach HiveMem'
sed -n '/^\thandle \/v1\/\* {$/,/^\t}$/p' "$ROOT/deployment/Caddyfile" | grep -q 'reverse_proxy {$EMBERPATH_API_ENDPOINT' || fail 'The base Caddyfile serves the model API at /v1'
# Caddy path patterns here are exact or end in /*, which matches the prefix and anything under it.
memory_route() {
  local line pattern patterns
  while IFS= read -r line; do
    read -r -a patterns <<< "$line"
    for pattern in "${patterns[@]}"; do
      [[ "$1" == "$pattern" || ( "$pattern" == */\* && "$1" == "${pattern%\*}"* ) ]] && return 0
    done
  done < <(sed -n '/^@native_memory {/,/^}/s/^\tpath //p' "$config/native-routes.caddy")
  return 1
}
for path in /v1/memories /v1/memories/search /v1/memories/abc/graph /v1/health/ready /v1/stats /v1/chat /v1/context /v1/embed \
  /v1/sessions/abc/chat /v1/auth/login /v1/agents/register /v1/workspaces/w1/members /v1/peers/p1/card /v1/queue/status \
  /v1/actor-credentials /v1/webhooks/deliveries /v1/admin/audit /v1/episodes/e1/messages; do
  memory_route "$path" || fail "HiveMem route $path on the console port must reach HiveMem"
done
for path in /v1/models /v1/chat/completions /v1/completions /v1/embeddings /v1/responses /v1/traits/fast/responses \
  /v1/traits/fast/chat/completions /v1/audio/transcriptions /v1/images/generations /v1/moderations /v1/unknown; do
  ! memory_route "$path" || fail "Model API route $path on the console port must fall through to Emberpath"
done
# Emberpath's native console routes carry Emberpath's own session only, exactly as its suite
# prefix does, and every prefix the Caddyfile gives to a product is kept away from them.
emberpath_cookies=$(sed -n '/handle_path \/api\/emberpath\/\* {/,/^\t}/s/.*import product_backend {\$EMBERPATH_TLS_NAME[^}]*} //p' "$ROOT/deployment/Caddyfile")
[[ $emberpath_cookies == '"__Host-oathweave_sso|'*'"' ]] || fail 'The Caddyfile no longer names the cookies kept from Emberpath'
for route in '@native_health' '@native_admin'; do
  sed -n "/^handle $route {\$/,/^}\$/p" "$config/native-routes.caddy" | grep -Fq "import product_backend {\$EMBERPATH_TLS_NAME} $emberpath_cookies" || fail "$route forwards other products' session cookies to Emberpath"
done
! grep -q 'import verified_backend' "$config/native-routes.caddy" || fail 'A native console route forwards every cookie'
# The native console paths take the same request body ceilings as the product prefixes.
for pair in '@native_memory:HIVE_INGRESS_MAX_BODY_HIVEMEM:64MiB' '/dashboard:HIVE_INGRESS_MAX_BODY_HIVEMEM:64MiB' '@native_admin:HIVE_INGRESS_MAX_BODY_EMBERPATH:4MiB'; do
  IFS=: read -r route variable size <<< "$pair"
  sed -n "\\|^handle $route {\$|,/^}\$/p" "$config/native-routes.caddy" | grep -Fq "max_size {\$$variable:$size}" || fail "The native route $route has no request body ceiling"
  grep -Fq "{\$$variable:$size}" "$ROOT/deployment/Caddyfile" || fail "The native route $route and the Caddyfile disagree on $variable"
done
native_admin_exclusions=$(sed -n '/^@native_admin {/,/^}/s/^\tnot path //p' "$config/native-routes.caddy")
while IFS= read -r prefix; do
  [[ " $native_admin_exclusions " == *" $prefix "* ]] || fail "The native admin route takes $prefix from its product"
done < <(grep -oP '^\t((handle|handle_path) /api/[a-z0-9/-]+/\*(?= \{$)|\tpath /api/[a-z0-9-]+/\*$)' "$ROOT/deployment/Caddyfile" | awk '{print $2}' | sort -u)
for prefix in '/api/ardentstudio/*' '/api/embermend/*'; do
  [[ " $native_admin_exclusions " == *" $prefix "* ]] || fail "The native admin route takes $prefix"
done
grep -q 'import /config/native-routes\*.caddy' "$ROOT/deployment/Caddyfile" && grep -q 'import /config/native-listeners\*.caddy' "$ROOT/deployment/Caddyfile" || fail 'Fresh installs import nothing extra; migrated ones import these'
[[ $(stat -c %a "$config/native/4200.key") == 600 ]] || fail 'Private keys stay owner-only'
source "$ROOT/scripts/suite/controller.sh"
HIVE_CONFIG="$temporary/config.json" HIVE_MANIFEST="$temporary/release.json" HIVE_RELAX_AUTH_LIMITS=false hive_render control > "$temporary/compose.json"
jq -e '.services.ingress.ports|map(.published)|sort==["18443","4020","4030","4200","443"]' "$temporary/compose.json" >/dev/null || fail 'Renderer ports'
jq -e '.services.ingress.ports|all(.host_ip=="0.0.0.0")' "$temporary/compose.json" >/dev/null || fail 'Listener address'
jq -e '[.services[]|select(has("ports"))]|length==1' "$temporary/compose.json" >/dev/null || fail 'Only the ingress publishes ports'
jq -e '.networks.default.ipam.config[0].subnet=="10.200.0.0/24"' "$temporary/compose.json" >/dev/null || fail 'Known proxy subnet'
jq -e '.services.hiveskills.volumes|any(.target=="/opt/hive-skills/shared/data")' "$temporary/compose.json" >/dev/null || fail 'Skills path alias'

# ---- An external Magnus on a migrated installation: the same files gain its console client,
# its route with system trust and its console entry; the listeners and reviewed links do not change. ----
for file in ingress.env runtime.json; do cp -- "$directory/config/$file" "$temporary/without-external.$file"; done
cp -- "$directory/config/.migration/browser-clients.json" "$temporary/without-external.clients.json" 2>/dev/null || cp -- "$(find "$directory" -name browser-clients.json | head -1)" "$temporary/without-external.clients.json"
cp -- "$config/native-listeners.caddy" "$temporary/without-external.listeners"
input native-configure | jq -c '.external={magnus:{url:"https://magnus.example.com:4000"}}' | PATH="$temporary/bin:$PATH" bash "$ROOT/scripts/suite/migrate-native-host.sh" 2> "$temporary/configure-external.log" || { cat "$temporary/configure-external.log" >&2; fail 'configure with an external Magnus'; }
[[ $(env_of ingress MAGNUS_ENDPOINT) == https://magnus.example.com:4000 && $(env_of ingress MAGNUS_TLS_NAME) == magnus.example.com && $(env_of ingress MAGNUS_TRUST_FILE) == /etc/ssl/certs/ca-certificates.crt ]] || fail 'A migrated ingress does not route to the external Magnus with system trust'
diff <(grep -v '^MAGNUS_' "$directory/config/ingress.env") "$temporary/without-external.ingress.env" >/dev/null || fail 'The external Magnus changed other ingress entries'
jq -e --slurpfile before "$temporary/without-external.runtime.json" '.products.magnus=="/api/magnus" and .identity.clients.magnus=="hivexui-magnus" and (del(.products.magnus,.identity.clients.magnus)==$before[0])' "$directory/config/runtime.json" >/dev/null || fail 'A migrated console does not show the external Magnus, or changed otherwise'
env_of oathweave IAM_BROWSER_CLIENT_POLICIES | jq -e '."hivexui-magnus"=={audience:"magnus",permissions:["magnus:view","magnus:operate","magnus:admin"]}' >/dev/null || fail 'A migrated Oathweave lacks the Magnus browser policy'
clients_file=$(find "$directory" -name browser-clients.json | head -1)
jq -e --slurpfile before "$temporary/without-external.clients.json" '(map(select(.id!="hivexui-magnus"))==$before[0]) and any(.id=="hivexui-magnus" and .firstParty==true)' "$clients_file" >/dev/null || fail 'The migration does not create the Magnus browser client and grant'
cmp -s "$config/native-listeners.caddy" "$temporary/without-external.listeners" || fail 'The external Magnus changed the native listeners'
# Its plan passes; a Magnus agent listener beside an external Magnus does not.
jq '.external={magnus:{url:"https://magnus.example.com:4000"}}' "$temporary/config.json" > "$temporary/variant.json"; chmod 600 "$temporary/variant.json"
jq '.components.magnus=.components.emberpath' "$temporary/release.json" > "$temporary/magnus-release.json"; hive_test_catalog "$temporary/magnus-release.json"
openssl pkeyutl -sign -inkey "$temporary/publisher.key" -rawin -in "$temporary/magnus-release.json" -out "$temporary/magnus-release.json.sig"
PATH="$temporary/bin:$PATH" "$ROOT/hive.sh" plan --config "$temporary/variant.json" --manifest "$temporary/magnus-release.json" --trust-key "$temporary/publisher.pub" --non-interactive > "$temporary/external.plan" 2>&1 || { cat "$temporary/external.plan" >&2; fail 'A migrated installation with an external Magnus was refused'; }
jq -e '.external.magnus.url=="https://magnus.example.com:4000"' "$temporary/external.plan" >/dev/null || fail 'The migrated plan does not show the external Magnus'
jq '.external={magnus:{url:"https://magnus.example.com:4000"}} | .console.nativeListeners+=[{port:4000,component:"magnus"}]' "$temporary/config.json" > "$temporary/variant.json"; chmod 600 "$temporary/variant.json"
if PATH="$temporary/bin:$PATH" "$ROOT/hive.sh" plan --config "$temporary/variant.json" --non-interactive > "$temporary/result" 2>&1; then fail 'A Magnus listener beside an external Magnus was accepted'; fi
grep -q 'console.nativeListeners entry for magnus' "$temporary/result" || { cat "$temporary/result" >&2; fail 'A Magnus listener beside an external Magnus lacks a clear refusal'; }
# Back to the migration without it, for the checks below.
host_action native-configure 2> "$temporary/configure.log" || { cat "$temporary/configure.log" >&2; fail 'configure again without the external Magnus'; }
cmp -s "$directory/config/ingress.env" "$temporary/without-external.ingress.env" && cmp -s "$directory/config/runtime.json" "$temporary/without-external.runtime.json" || fail 'Configuring without the external Magnus did not restore the same files'

# Native secrets and suite credentials never reach a command line on the host.
! grep -nE -- "--arg (redis|qdrant|password|key)\b|apiKey:|--arg token" "$ROOT/scripts/suite/migrate-native-host.sh" || fail 'A credential is passed as a process argument'

# ---- A near-expiry identity leaf is renewed from the native CA for the suite copy only. ----
native_leaf=$(sha256sum "$source_root/opt/hive-iam/certs/server.crt")
touch "$directory/compose.json"
: > "$temporary/docker.calls"
# The ingress is a stub: each port serves what it would load from its files.
mkdir -m 700 "$temporary/tlsbin"
cat > "$temporary/tlsbin/openssl" <<STUB
#!/usr/bin/env bash
if [[ "\$1" == s_client ]]; then
  while [[ \$# -gt 0 && "\$1" != -connect ]]; do shift; done
  if [[ "\${2##*:}" == 443 ]]; then cat "$config/console.crt"; else cat "$config/native/\${2##*:}.crt"; fi
  exit 0
fi
exec $(command -v openssl) "\$@"
STUB
chmod 700 "$temporary/tlsbin/openssl"
input native-tls-refresh | PATH="$temporary/tlsbin:$temporary/bin:$PATH" bash "$ROOT/scripts/suite/migrate-native-host.sh" > "$temporary/tls-refresh.json" 2>/dev/null || fail 'tls-refresh'
jq -e '.source=="native" and .ingressRestarted==true and (.served|length)==5' "$temporary/tls-refresh.json" >/dev/null || fail 'tls-refresh checks every served certificate'
[[ $(sha256sum "$source_root/opt/hive-iam/certs/server.crt") == "$native_leaf" ]] || fail 'The native leaf must stay as it was'
openssl x509 -in "$config/native/4200.crt" -noout -checkend 2000000 >/dev/null || fail 'The suite copy must be renewed'
openssl verify -CAfile "$source_root/var/lib/hive-iam-pki/ca.crt" -verify_hostname "$fqdn" "$config/native/4200.crt" >/dev/null || fail 'The renewed leaf keeps its authority and names'
grep -q 'restart ingress' "$temporary/docker.calls" || fail 'The ingress must load the renewed certificate'
rm -f "$directory/compose.json"

# ---- Systemd mode closes and reopens every native start path, and restores unit bytes. ----
cat > "$temporary/bin/systemctl" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$temporary/systemctl.calls"
case "\$1" in is-active) exit 1;; is-enabled) exit 0;; esac
exit 0
STUB
chmod 700 "$temporary/bin/systemctl"
mkdir -p "$source_root/etc/systemd/system/hive-iam.service.d"
systemd_input() { input "$1" | jq -c '.nativeMigration.source.serviceManager="systemd"|.nativeMigration.source.qdrantContainer="fake-qdrant"|.directory+="-systemd"'; }
mkdir -p "$directory-systemd/migration/steps"
printf '{}' > "$directory-systemd/migration/steps/dry-run.json"; printf '{}' > "$directory-systemd/candidate.$(printf 'a%.0s' {1..64}).json"
systemd_input native-stop | PATH="$temporary/bin:$PATH" bash "$ROOT/scripts/suite/migrate-native-host.sh" 2>"$temporary/stop.log" || { cat "$temporary/stop.log" >&2; fail "Systemd stop"; }
for unit in hive-router hive-iam hivemem hive-skills; do
  grep -q 'ConditionPathExists=!/etc/hive/native-retired-to-suite' "$source_root/etc/systemd/system/$unit.service.d/90-retired-to-suite.conf" || fail "$unit start path stays open"
  grep -q "^disable --quiet $unit" "$temporary/systemctl.calls" || fail "$unit stays enabled"
  grep -q "^stop $unit" "$temporary/systemctl.calls" || fail "$unit stays running"
done
[[ -f "$source_root/etc/hive/native-retired-to-suite" ]] || fail 'Marker'
grep -q '^disable --now --quiet hive-iam-tls.timer' "$temporary/systemctl.calls" || fail 'The renewal timer would restart native IAM'
: > "$temporary/systemctl.calls"
sed -i 's/is-active) exit 1/is-active) exit 0/' "$temporary/bin/systemctl"
curl_stub_dir="$temporary/bin"; printf '#!/usr/bin/env bash\nexit 0\n' > "$curl_stub_dir/curl"; chmod 700 "$curl_stub_dir/curl"
systemd_input native-rollback | PATH="$temporary/bin:$PATH" bash "$ROOT/scripts/suite/migrate-native-host.sh" >/dev/null 2>"$temporary/rollback.log" || { cat "$temporary/rollback.log" >&2; fail 'Systemd rollback'; }
[[ ! -e "$source_root/etc/hive/native-retired-to-suite" ]] || fail 'Marker left behind'
[[ -z $(find "$source_root/etc/systemd/system" -name '90-retired-to-suite.conf') ]] || fail 'Drop-in left behind'
[[ $(grep -E '^start ' "$temporary/systemctl.calls" | cut -d ' ' -f2 | tr '\n' ' ') == 'hivemem hive-iam hive-router hive-skills ' ]] || fail 'Native start order'
grep -q '^enable --now --quiet hive-iam-tls.timer' "$temporary/systemctl.calls" || fail 'The renewal timer must return'
grep -q '^start fake-qdrant' "$temporary/docker.calls" || fail 'The native Qdrant must return'
jq -e '.writesMadeAfterCutover.statement|test("not copied back")' "$directory-systemd/migration/last-rollback.json" >/dev/null || fail 'Rollback must state what happens to later writes'
rm -f "$curl_stub_dir/curl"

# ---- Cutover and rollback refuse the wrong order, and native stores must be untouched. ----
refused 'Prepare has not passed' host_action native-stop
refused 'There is no cutover to roll back' host_action native-rollback
grep -qE '^(stop|start) ' "$temporary/native.calls" 2>/dev/null && fail 'A refused command controlled a native service'
mkdir -p "$directory/migration/steps"; printf '{}' > "$directory/migration/steps/dry-run.json"; printf '{}' > "$directory/candidate.$(printf 'a%.0s' {1..64}).json"
rm -f "$temporary/native-running"
host_action native-stop 2>/dev/null || fail 'Stopping native services'
[[ $(grep -E '^stop ' "$temporary/native.calls" | cut -d ' ' -f2 | tr '\n' ' ') == 'hive-router hive-skills hive-iam hivemem ' ]] || fail 'Native writers stop consumers first'
jq -e 'has("/opt/hive-iam/prisma/iam.db")' "$directory/migration/native-stopped.json" >/dev/null || fail 'Stopped-state hashes'
: > "$temporary/native.calls"
host_action native-stop 2>/dev/null || fail 'A repeated stop must continue'
! grep -qE '^stop ' "$temporary/native.calls" || fail 'A repeated stop must not act again'
sqlite3 "$source_root/opt/hive-iam/prisma/iam.db" "INSERT INTO roles VALUES ('r2','WRITTEN_AFTER_STOP');" >/dev/null
refused 'Native stores changed while the suite was active' host_action native-rollback
grep -qE '^start ' "$temporary/native.calls" && fail 'A refused rollback must start nothing'

# ---- The administrator token: controller side. ----
: > "$temporary/docker.calls"
touch "$directory/compose.json"
hive issue-admin-token "$temporary/config.json" 2> "$temporary/issue.log" || { cat "$temporary/issue.log" >&2; fail 'Token issue'; }
[[ $(stat -c %a "$temporary/admin-token") == 600 ]] || fail 'The token file must be owner-only'
token=$(cat "$temporary/admin-token")
[[ "$token" =~ ^hive-reset\.primary\.[a-f0-9]{64}$ ]] || fail 'Token format'
grep -q "issue-reset-token --account subject-admin --username admin --token-sha256 $(printf '%s' "$token" | sha256sum | cut -d ' ' -f1) --installation primary --ttl-seconds 86400" "$temporary/docker.calls" || fail 'Only the digest crosses to the host'
! grep -q "$token" "$temporary/docker.calls" || fail 'The raw token must never reach the host'
! grep -q "$token" "$temporary/issue.log" || fail 'The raw token must never be printed'
refused 'A token file already exists' hive issue-admin-token "$temporary/config.json"
jq '.nativeMigration.adminAccount=null' "$temporary/config.json" > "$temporary/variant.json"; chmod 600 "$temporary/variant.json"
refused 'Confirm the administrator first' hive issue-admin-token "$temporary/variant.json"

# ---- The password script: secrets never reach an argument or the environment. ----
script_dir="$temporary/owner/bin"; mkdir -p "$script_dir" "$temporary/owner/migration"
cp "$ROOT/scripts/suite/set-admin-password.sh" "$script_dir/set"
jq -n --arg ca "$temporary/owner/ca.pem" '{installation:"primary",username:"admin",url:"https://hive.example.com:4200/api/v1/auth/reset-password",resolve:"hive.example.com:4200:127.0.0.1",caFile:$ca}' > "$temporary/owner/migration/reset-target.json"
cat > "$temporary/bin/curl" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$*" > "$temporary/curl.args"
env > "$temporary/curl.env"
cat > "$temporary/curl.body"
printf '%s' "\${CURL_REPLY:-{\"message\":\"Password has been reset.\"}}"
printf '\n%s' "\${CURL_STATUS:-200}"
STUB
chmod 700 "$temporary/bin/curl"
secret_password='fake-Throwaway-Password-1'
owner() { PATH="$temporary/bin:$PATH" bash "$script_dir/set" "$@"; }
printf '%s\n%s\n%s\n' "$token" "$secret_password" "$secret_password" | owner > "$temporary/owner.out" 2>&1 || { cat "$temporary/owner.out" >&2; fail 'Password script'; }
jq -e --arg token "$token" --arg password "$secret_password" '.token==$token and .newPassword==$password' "$temporary/curl.body" >/dev/null || fail 'The request carries the token and the password'
! grep -qF -e "$secret_password" -e "$token" "$temporary/curl.args" || fail 'A secret reached a command-line argument'
! grep -qF -e "$secret_password" -e "$token" "$temporary/curl.env" || fail 'A secret reached the environment'
! grep -qF -e "$secret_password" -e "$token" "$temporary/owner.out" || fail 'A secret was printed'
grep -q -- '--cacert' "$temporary/curl.args" && ! grep -q -- '--insecure\| -k ' "$temporary/curl.args" || fail 'The identity certificate is verified'
refused 'never command-line values' owner "$token"
refused 'never command-line values' owner --token "$token"
refused 'That is not a reset token' owner <<< $'not-a-token\nx\nx'
refused 'another installation' owner <<< "hive-reset.secondary.$(printf 'a%.0s' {1..64})"$'\nx\nx'
refused 'passwords differ' owner <<< "$token"$'\none\ntwo'
printf '%s\n' "$token" > "$temporary/token-file"; chmod 644 "$temporary/token-file"
refused 'must be owner-only' owner --token-file "$temporary/token-file"
chmod 600 "$temporary/token-file"
printf '%s\n%s\n' "$secret_password" "$secret_password" | owner --token-file "$temporary/token-file" > /dev/null 2>&1 || fail 'A protected token file is accepted'
printf '%s\n%s\n' "$secret_password" "$secret_password" | owner "$temporary/token-file" > "$temporary/owner-positional.out" 2>&1 || fail 'A protected token file is accepted as the only argument'
! grep -qF -e "$secret_password" -e "$token" "$temporary/owner-positional.out" || fail 'A secret was printed'
refused 'never command-line values' owner --token-file
refused 'never command-line values' owner "$temporary/token-file" extra
refused 'never command-line values' owner -f "$temporary/token-file"
CURL_STATUS=429 CURL_REPLY='{}' refused 'Too many attempts' owner <<< "$token"$'\none\none'
export CURL_STATUS=400 CURL_REPLY='{"message":"Invalid or expired reset token"}'
refused 'Invalid or expired' owner <<< "$token"$'\none\none'
unset CURL_STATUS CURL_REPLY

# A production-shaped configuration is bound to the real host and machine.
variant '.nativeMigration.source={root:"/",serviceManager:"systemd"}|.nativeMigration.rehearsal=false|.nativeMigration.expectedHost="not-this-host"'
refused 'independent installations are never mixed' hive plan "$temporary/variant.json"

# ---- sudo credentials travel on standard input from a protected file, never as an argument. ----
printf 'fake-sudo-password\n' > "$temporary/sudo"; chmod 600 "$temporary/sudo"
jq --arg sudo "$temporary/sudo" '.hosts.control.target="deploy@hive.example.com"|.hosts.control.sudoPasswordFile=$sudo' "$temporary/config.json" > "$temporary/remote.json"; chmod 600 "$temporary/remote.json"
cat > "$temporary/bin/ssh" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$*" > "$temporary/ssh.args"
IFS= read -r first; printf '%s\n' "\$first" > "$temporary/ssh.first"
IFS= read -r program; printf '%s' "\$program" | base64 -d > "$temporary/ssh.program" || exit 1
cat > "$temporary/ssh.rest"
exit 0
STUB
chmod 700 "$temporary/bin/ssh"
hive status "$temporary/remote.json" > /dev/null 2>&1 || true
[[ $(cat "$temporary/ssh.first") == fake-sudo-password ]] || fail 'sudo reads its password first'
[[ -s "$temporary/ssh.program" ]] || fail 'The verified program follows the password'
jq -e '.installation=="primary"' "$temporary/ssh.rest" >/dev/null || fail 'The JSON payload follows the program frame'
grep -q "sudo -k -S -p ''" "$temporary/ssh.args" || fail 'The remote command must read the password from standard input'
! grep -q fake-sudo-password "$temporary/ssh.args" || fail 'The sudo password reached a command line'
chmod 644 "$temporary/sudo"
refused 'must be owner-only' hive status "$temporary/remote.json"

# ---- Cutover order: preservation runs before the suite starts, serving checks after. ----
(
  source "$ROOT/scripts/suite/controller.sh"; source "$ROOT/scripts/suite/migrate-native.sh"
  HIVE_CONFIG="$temporary/config.json"
  calls="$temporary/order.calls"
  hive_native_action() { printf '%s\n' "$2" >> "$calls"; [[ "$2" != "${FAIL_AT:-none}" ]] || return 1; [[ "$2" != native-status ]] || printf '{"suiteActive":false}\n'; }
  hive_action() { printf 'host-%s\n' "$2" >> "$calls"; }
  hive_doctor() { :; }; hive_registry_begin() { printf 'registry-begin\n' >> "$calls"; }; hive_registry_complete() { :; }
  hive_native_issue_token() { :; }
  ordered() { tr '\n' ' ' < "$calls"; }
  : > "$calls"; ( hive_native_cutover control false ) >/dev/null 2>&1 || fail 'A passing cutover'
  [[ $(ordered) == 'native-stop native-capture native-migrate native-preserve native-status registry-begin host-activate host-complete native-verify native-baseline ' ]] || fail "Preservation must run before the suite starts, and the baseline is recorded once it serves: $(ordered)"
  : > "$calls"; ( FAIL_AT=native-baseline hive_native_cutover control false ) > "$temporary/order.out" 2>&1 || fail 'A cutover whose baseline could not be recorded must still complete'
  grep -q 'admin-access adopt-baseline' "$temporary/order.out" || fail 'An unrecorded baseline must name adopt-baseline'
  : > "$calls"; if ( FAIL_AT=native-preserve hive_native_cutover control false ) > "$temporary/order.out" 2>&1; then fail 'A preservation failure was accepted'; fi
  [[ $(ordered) == 'native-stop native-capture native-migrate native-preserve native-rollback ' ]] || fail "A preservation failure must roll back without serving: $(ordered)"
  grep -q 'rolled back before any client reached the suite' "$temporary/order.out" || fail 'Preservation failure message'
  : > "$calls"; if ( FAIL_AT=native-preserve hive_native_cutover control true ) >/dev/null 2>&1; then fail 'A held preservation failure was accepted'; fi
  [[ $(ordered) == 'native-stop native-capture native-migrate native-preserve ' ]] || fail "--hold-on-failure must start nothing and roll nothing back: $(ordered)"
  : > "$calls"; if ( FAIL_AT=native-verify hive_native_cutover control false ) >/dev/null 2>&1; then fail 'A serving failure was accepted'; fi
  [[ $(ordered) == *'host-activate host-complete native-verify native-rollback ' ]] || fail "A serving failure must roll back, without a baseline: $(ordered)"
) || exit 1
grep -q 'verify) hive_native_action "$host" native-verify-live;;' "$ROOT/scripts/suite/migrate-native.sh" || fail 'The standalone verify must run the live checks'

# ---- Preservation and serving checks on a fake migrated copy. The data helper really runs. ----
vdir="$temporary/suite-verify"; vbin="$temporary/vbin"; stub="$temporary/vstub"
mkdir -m 700 "$vbin" "$stub"
cat > "$vbin/docker" <<'STUB'
#!/usr/bin/env node
// Runs the pinned data helper locally with its mounts mapped; datastores and compose are canned.
const { spawnSync } = require('node:child_process');
const { appendFileSync, readFileSync } = require('node:fs');
const stub = process.env.VSTUB, args = process.argv.slice(2);
appendFileSync(stub + '/docker.calls', args.join(' ') + '\n');
if (args[0] === 'compose') {
  if (args.includes('ps') && args.includes('--services')) process.stdout.write(readFileSync(stub + '/running', 'utf8'));
  else if (args.includes('ps') && args.includes('-q')) process.stdout.write('fake-container\n');
  process.exit(0);
}
if (args[0] !== 'run') process.exit(0);
const mounts = [];
for (let index = 0; index < args.length; index++) if (args[index] === '--mount') { const fields = Object.fromEntries(args[index + 1].split(',').map((field) => field.split('='))); mounts.push([fields.target, fields.source]); }
const at = args.indexOf('-e'), code = args[at + 1], request = JSON.parse(args[at + 2]);
if (request.command === 'qdrant-inventory') { process.stdout.write(readFileSync(stub + '/qdrant.json', 'utf8')); process.exit(0); }
if (request.command === 'redis-compare') { process.stdout.write(readFileSync(stub + '/redis.json', 'utf8')); process.exit(0); }
mounts.sort((a, b) => b[0].length - a[0].length);
const local = (value) => { for (const [target, source] of mounts) if (value === target || value.startsWith(target + '/')) return source + value.slice(target.length); return value; };
for (const [key, value] of Object.entries(request)) if (typeof value === 'string') request[key] = local(value);
const result = spawnSync(process.execPath, ['--no-warnings', '--input-type=module', '-e', code, JSON.stringify(request)], { stdio: 'inherit' });
process.exit(result.status ?? 1);
STUB
cat > "$vbin/curl" <<'STUB'
#!/usr/bin/env bash
url=${!#}
case "$url" in
  */api/v1/oauth/token) cat > /dev/null; printf '{"access_token":"%s"}' "$(cat "$VSTUB/token")";;
  */v1/models) printf 401;;
  *) printf 200;;
esac
STUB
cat > "$vbin/openssl" <<'STUB'
#!/usr/bin/env bash
if [[ "$1" == s_client ]]; then
  while [[ $# -gt 0 && "$1" != -connect ]]; do shift; done
  cat "$VSTUB/served/${2##*:}.crt"; exit 0
fi
exec /usr/bin/openssl "$@"
STUB
chmod 700 "$vbin/docker" "$vbin/curl" "$vbin/openssl"
export VSTUB="$stub"
v_input() { input "$1" | jq -c --arg d "$vdir" '.directory=$d'; }
v_action() { v_input "$1" | PATH="$vbin:$temporary/bin:$PATH" bash "$ROOT/scripts/suite/migrate-native-host.sh"; }
v_action native-configure 2>/dev/null || fail 'configure the verification fixture'
plan_id=$(printf 'a%.0s' {1..64})
mkdir -p "$vdir/migration/steps"; printf '{}' > "$vdir/migration/steps/dry-run.json"
jq -n '{services:{"oathweave-redis":{},"hivemem-qdrant":{},oathweave:{},emberpath:{},ingress:{ports:[{published:"443"}]}}}' > "$vdir/candidate.$plan_id.json"
rm -f "$temporary/native-running"
v_action native-stop 2>"$temporary/vstop.log" || { cat "$temporary/vstop.log" >&2; fail 'native-stop for the verification fixture'; }
# The migrated copy: the native databases, with an Emberpath API key, and the native keys.
mkdir -p "$vdir/data/oathweave/iam" "$vdir/data/oathweave/keyring/previous" "$vdir/data/emberpath/router" "$vdir/data/hiveskills" "$vdir/migration/baseline"
sqlite3 "$source_root/opt/hive-iam/prisma/iam.db" ".backup '$vdir/data/oathweave/iam/iam.db'"
sqlite3 "$vdir/data/oathweave/iam/iam.db" "PRAGMA journal_mode=DELETE; CREATE TABLE clients (id TEXT PRIMARY KEY, secretHash TEXT, redirectUris TEXT); INSERT INTO clients VALUES ('portal','fake-secret-hash','[]');" >/dev/null
sqlite3 "$source_root/opt/hive-router/shared/data/router.db" ".backup '$vdir/data/emberpath/router/router.db'"
sqlite3 "$vdir/data/emberpath/router/router.db" "CREATE TABLE ClientApiKey (id TEXT PRIMARY KEY, name TEXT, keyPrefix TEXT, keyHash TEXT, enabled INTEGER, metadataJson TEXT, lastUsedAt TEXT, createdAt TEXT, updatedAt TEXT, expiresAt TEXT);
  INSERT INTO ClientApiKey VALUES ('key-1','portal','sk-fake1','fakesalt:fakehash',1,NULL,NULL,'2026-01-01T00:00:00.000+00:00','2026-01-01T00:00:00.000+00:00',NULL);"
sqlite3 "$source_root/opt/hive-skills/shared/data/registry.sqlite" ".backup '$vdir/data/hiveskills/registry.sqlite'"
cp "$source_root/var/lib/hive-iam-keyring/current/"active-*.pem "$vdir/data/oathweave/keyring/"
for db in oathweave:oathweave/iam/iam.db emberpath:emberpath/router/router.db hiveskills:hiveskills/registry.sqlite; do
  node --no-warnings --input-type=module -e "$(cat "$ROOT/scripts/suite/migrate-native-data.mjs")" "$(jq -nc --arg file "$vdir/data/${db#*:}" --arg output "$vdir/migration/baseline/${db%%:*}.json" '{command:"sqlite-state",file:$file,output:$output}')" >/dev/null
done
node --no-warnings --input-type=module -e "$(cat "$ROOT/scripts/suite/migrate-native-data.mjs")" "$(jq -nc --arg file "$vdir/data/oathweave/iam/iam.db" '{command:"accounts",file:$file}')" > "$vdir/migration/baseline/accounts.json"
printf '{"prefix":"hive-iam","records":{}}\n' > "$vdir/migration/baseline/redis.json"
jq -n '{schema:1,step:"captured",detail:{qdrant:{totalCollections:1,totalPoints:2,digest:"captured"},redis:{restored:0,expired:0}}}' > "$vdir/migration/steps/captured.json"
printf '{}' > "$vdir/migration/steps/products-migrated.json"
printf '{"totalCollections":1,"totalPoints":2,"digest":"captured"}\n' > "$stub/qdrant.json"
printf '{"recorded":0,"present":0,"expiredSinceCapture":0,"missing":0,"changed":0,"unexpected":0,"unchanged":true}\n' > "$stub/redis.json"
printf 'hivemem-qdrant\noathweave-redis\n' > "$stub/running"
api_key() { sqlite3 "$vdir/data/emberpath/router/router.db" "UPDATE ClientApiKey SET $1"; }

# Preservation is exact, and refuses to run beside a product.
printf 'emberpath\nhivemem-qdrant\noathweave-redis\n' > "$stub/running"
refused 'Only datastores may run' v_action native-preserve
printf 'hivemem-qdrant\noathweave-redis\n' > "$stub/running"
api_key "lastUsedAt='2026-01-02T00:00:00.000+00:00', updatedAt='2026-01-02T00:00:00.000+00:00'"
refused 'ClientApiKey: 1 existing rows changed or removed' v_action native-preserve
api_key "lastUsedAt=NULL, updatedAt='2026-01-01T00:00:00.000+00:00'"
printf '{"totalCollections":1,"totalPoints":3,"digest":"live"}\n' > "$stub/qdrant.json"
refused 'Vector counts or content differ' v_action native-preserve
printf '{"totalCollections":1,"totalPoints":2,"digest":"captured"}\n' > "$stub/qdrant.json"
printf '{"recorded":2,"present":1,"expiredSinceCapture":0,"missing":1,"changed":0,"unexpected":0,"unchanged":false}\n' > "$stub/redis.json"
refused 'Redis records differ' v_action native-preserve
printf '{"recorded":0,"present":0,"expiredSinceCapture":0,"missing":0,"changed":0,"unexpected":0,"unchanged":true}\n' > "$stub/redis.json"
printf 'changed' >> "$vdir/data/oathweave/keyring/active-public.pem"
refused 'The signing keys differ' v_action native-preserve
cp "$source_root/var/lib/hive-iam-keyring/current/active-public.pem" "$vdir/data/oathweave/keyring/"
sed -i "s/^JWT_ISSUER=.*/JWT_ISSUER='other-issuer'/" "$vdir/config/oathweave.env"
refused 'The issuer differs' v_action native-preserve
sed -i "s/^JWT_ISSUER=.*/JWT_ISSUER='hive-iam'/" "$vdir/config/oathweave.env"
[[ ! -f "$vdir/migration/steps/preserved.json" ]] || fail 'A failed preservation must not be recorded'
v_action native-preserve > "$temporary/preserve.out" 2>/dev/null || { cat "$temporary/preserve.out" >&2; fail 'Preservation of an unchanged copy'; }
jq -e '.passed and .serving==false and .runningServices==["hivemem-qdrant","oathweave-redis"] and .accounts.passwordHashesUnchanged and .keyring.byteIdentical and .issuer.unchanged' "$vdir/migration/preserved.json" >/dev/null || fail 'Preservation receipt'
[[ $(jq -r .detail.receiptSHA256 "$vdir/migration/steps/preserved.json") == $(sha256sum "$vdir/migration/preserved.json" | cut -d ' ' -f1) ]] || fail 'The step binds the receipt'
v_action native-preserve 2>&1 | grep -q 'already verified' || fail 'A repeated preservation continues'
rm "$vdir/migration/steps/preserved.json"; touch "$vdir/compose.json"
refused 'Preservation is checked before the suite starts' v_action native-preserve
rm "$vdir/compose.json"; v_action native-preserve >/dev/null 2>&1 || fail 'Preservation again'

# Serving checks: live clients stamp their key and write memories; credentials stay exact.
touch "$vdir/compose.json"
mkdir -p "$stub/served"; cp "$vdir/config/ingress/native/"*.crt "$stub/served/"
b64url() { base64 -w0 | tr '+/' '-_' | tr -d '='; }
signed="$(printf '{"alg":"RS256","typ":"JWT"}' | b64url).$(printf '{"iss":"hive-iam","aud":"hive-router"}' | b64url)"
printf '%s.%s' "$signed" "$(printf '%s' "$signed" | /usr/bin/openssl dgst -sha256 -sign "$source_root/var/lib/hive-iam-keyring/current/active-private.pem" | b64url)" > "$stub/token"
api_key "lastUsedAt='2026-01-02T00:00:00.000+00:00', updatedAt='2026-01-02T00:00:00.000+00:00'"
printf '{"totalCollections":1,"totalPoints":9,"digest":"live"}\n' > "$stub/qdrant.json"
sqlite3 "$vdir/data/emberpath/router/router.db" "CREATE TABLE IF NOT EXISTS Trace (id TEXT); INSERT INTO Trace VALUES ('live-trace');"
v_action native-verify > "$temporary/verify.out" 2>&1 || { cat "$temporary/verify.out" >&2; fail 'Serving checks must accept live client writes'; }
jq -e '.passed and .mode=="cutover" and .receipt.valid and .invariants.nativeStoresUnchangedSinceStop and (.credentials.emberpath.changed.ClientApiKey==null)' "$vdir/migration/verification.json" >/dev/null || fail 'Serving verification receipt'
[[ -f "$vdir/migration/steps/verified.json" ]] || fail 'The cutover check records its step'
v_action native-verify-live >/dev/null 2>&1 || fail 'The standalone check must accept live client writes'
jq -e '.passed and .mode=="live" and .credentials==null' "$vdir/migration/live-verification.json" >/dev/null || fail 'Standalone verification receipt'
api_key "keyHash='fakesalt:replaced'"
refused 'Credential records changed while serving' v_action native-verify
v_action native-verify-live >/dev/null 2>&1 || fail 'The standalone check accepts an owner rotating a key after cutover'
api_key "keyHash='fakesalt:fakehash'"
sqlite3 "$vdir/data/oathweave/iam/iam.db" "UPDATE users SET passwordHash='fake-reset-hash' WHERE id='subject-admin'"
refused 'Accounts or password hashes changed while serving' v_action native-verify
v_action native-verify-live >/dev/null 2>&1 || fail 'The standalone check accepts the owner resetting a password'
sqlite3 "$vdir/data/oathweave/iam/iam.db" "UPDATE users SET passwordHash='fake-hash-admin' WHERE id='subject-admin'"
sqlite3 "$vdir/data/oathweave/iam/iam.db" "UPDATE clients SET secretHash='rotated'"
refused 'Credential records changed while serving' v_action native-verify
sqlite3 "$vdir/data/oathweave/iam/iam.db" "UPDATE clients SET secretHash='fake-secret-hash'"
cp "$vdir/data/hiveskills/registry.sqlite" "$temporary/skills.keep"; printf 'not a database' > "$vdir/data/hiveskills/registry.sqlite"
refused 'hiveskills.*the store could not be read' v_action native-verify
cp "$temporary/skills.keep" "$vdir/data/hiveskills/registry.sqlite"
printf 'tampered' > "$stub/served/4200.crt"
refused 'port 4200 does not present its native certificate' v_action native-verify-live
cp "$vdir/config/ingress/native/4200.crt" "$stub/served/"
cp "$source_root/opt/hive-skills/shared/data/registry.sqlite" "$temporary/registry.keep"
sqlite3 "$source_root/opt/hive-skills/shared/data/registry.sqlite" "INSERT INTO releases VALUES ('native-write')"
refused 'Native stores changed since cutover stopped them' v_action native-verify-live
cp "$temporary/registry.keep" "$source_root/opt/hive-skills/shared/data/registry.sqlite"
# ---- The owner archives and removes the native files; the native CA directory stays. ----
# verify then checks what the retained record and the running suite prove, instead of refusing.
cp "$vdir/config/ingress/native/4200.crt" "$temporary/identity-1day.crt"
openssl req -new -key "$vdir/config/ingress/native/4200.key" -subj /CN=hive -out "$temporary/leaf30.csr" >/dev/null 2>&1
openssl x509 -req -in "$temporary/leaf30.csr" -CA "$source_root/var/lib/hive-iam-pki/ca.crt" -CAkey "$source_root/var/lib/hive-iam-pki/ca.key" -set_serial 0x4242 -days 30 -extfile "$temporary/leaf.ext" -out "$vdir/config/ingress/native/4200.crt" >/dev/null 2>&1
cp "$vdir/config/ingress/native/4200.crt" "$stub/served/4200.crt"
mkdir -p "$temporary/archived"
for path in opt/hive-router opt/hive-iam opt/hivemem opt/hive-skills var/lib/hive-iam-keyring; do mkdir -p "$temporary/archived/$(dirname "$path")"; mv "$source_root/$path" "$temporary/archived/$path"; done
v_action native-verify-live > "$temporary/verify.out" 2>&1 || { cat "$temporary/verify.out" >&2; fail 'The standalone check on a retired installation'; }
[[ -f "$vdir/migration/native-keyring.json" ]] || fail 'A native check did not record the native keyring digests'
jq -e '.keyring.sha256|keys==["active-private.pem","active-public.pem"]' "$vdir/migration/preserved.json" >/dev/null || fail 'Preservation did not record the native keyring digests'
jq -e '.passed and .mode=="live" and .source=="retired" and .receipt.valid and .nativeToken.signatureVerified and .nativeToken.signatureVerifiedWithNativeKey and .nativeToken.keyComparedWithNative and .nativeToken.key=="migrated" and .nativeToken.issuer=="hive-iam"
  and .invariants.keyring.checked and .invariants.keyring.byteIdentical and .invariants.issuer.unchanged and .invariants.issuer.native=="hive-iam" and .invariants.nativeStoresUnchangedSinceStop==null
  and (.served|map(.port)|sort)==[443,4020,4030,4200,18443] and all(.tls[];.nativeCertificate) and all(.probes[];.ok)' "$vdir/migration/live-verification.json" >/dev/null || { jq . "$vdir/migration/live-verification.json" >&2; fail 'Retired verification receipt'; }
jq -e '.source=="retired" and .passed' <<< "$(tail -n 1 "$temporary/verify.out")" >/dev/null || fail 'The retired check names its source'
sed -i "s/^JWT_ISSUER=.*/JWT_ISSUER='other-issuer'/" "$vdir/config/oathweave.env"
refused 'The issuer differs from the native issuer' v_action native-verify-live
sed -i "s/^JWT_ISSUER=.*/JWT_ISSUER='hive-iam'/" "$vdir/config/oathweave.env"
printf 'tampered' > "$stub/served/18443.crt"
refused 'port 18443 does not present its native certificate' v_action native-verify-live
cp "$vdir/config/ingress/native/18443.crt" "$stub/served/"
cp "$temporary/identity-1day.crt" "$vdir/config/ingress/native/4200.crt"; cp "$temporary/identity-1day.crt" "$stub/served/4200.crt"
refused 'port 4200 presents a certificate that expires within 7 days' v_action native-verify-live
openssl x509 -req -in "$temporary/leaf30.csr" -CA "$source_root/var/lib/hive-iam-pki/ca.crt" -CAkey "$source_root/var/lib/hive-iam-pki/ca.key" -set_serial 0x4243 -days 30 -extfile "$temporary/leaf.ext" -out "$vdir/config/ingress/native/4200.crt" >/dev/null 2>&1
cp "$vdir/config/ingress/native/4200.crt" "$stub/served/4200.crt"
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 2>/dev/null | openssl pkey -pubout -out "$vdir/data/oathweave/keyring/active-public.pem"
refused 'A new token does not verify with the migrated signing key' v_action native-verify-live
grep -q 'The signing keys differ from the native keys recorded at preservation' "$temporary/result" || fail 'A replaced key copy was not compared with the recorded digests'
cp "$temporary/archived/var/lib/hive-iam-keyring/current/active-public.pem" "$vdir/data/oathweave/keyring/"
# A suite that re-signs with a key of its own is not proof of the native key: with digests it fails.
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out "$temporary/own.key" >/dev/null 2>&1
cp "$vdir/data/oathweave/keyring/active-private.pem" "$temporary/copy-private.pem"; cp "$vdir/data/oathweave/keyring/active-public.pem" "$temporary/copy-public.pem"
cp "$temporary/own.key" "$vdir/data/oathweave/keyring/active-private.pem"; openssl pkey -in "$temporary/own.key" -pubout -out "$vdir/data/oathweave/keyring/active-public.pem"
cp "$stub/token" "$temporary/token.keep"
printf '%s.%s' "$signed" "$(printf '%s' "$signed" | /usr/bin/openssl dgst -sha256 -sign "$temporary/own.key" | b64url)" > "$stub/token"
refused 'The signing keys differ from the native keys recorded at preservation' v_action native-verify-live
# Without recorded digests (preserved by an earlier controller) the key is reported as not compared.
cp "$vdir/migration/preserved.json" "$temporary/preserved.keep"; cp "$vdir/migration/steps/preserved.json" "$temporary/preserved-step.keep"
jq 'del(.keyring.sha256)' "$temporary/preserved.keep" > "$vdir/migration/preserved.json"
jq --arg sha "$(sha256sum "$vdir/migration/preserved.json" | cut -d ' ' -f1)" '.detail.receiptSHA256=$sha' "$temporary/preserved-step.keep" > "$vdir/migration/steps/preserved.json"
mv "$vdir/migration/native-keyring.json" "$temporary/native-keyring.keep"
v_action native-verify-live >/dev/null 2>&1 || fail 'The retired check without recorded digests'
jq -e '.passed and .nativeToken.signatureVerified and .nativeToken.signatureVerifiedWithNativeKey==null and .nativeToken.keyComparedWithNative==false and .invariants.keyring.checked==false and .invariants.keyring.byteIdentical==null' "$vdir/migration/live-verification.json" >/dev/null ||
  { jq . "$vdir/migration/live-verification.json" >&2; fail 'An uncompared key was reported as the native key'; }
cp "$temporary/preserved.keep" "$vdir/migration/preserved.json"; cp "$temporary/preserved-step.keep" "$vdir/migration/steps/preserved.json"; mv "$temporary/native-keyring.keep" "$vdir/migration/native-keyring.json"
cp "$temporary/copy-private.pem" "$vdir/data/oathweave/keyring/active-private.pem"; cp "$temporary/copy-public.pem" "$vdir/data/oathweave/keyring/active-public.pem"; cp "$temporary/token.keep" "$stub/token"
# Without the certificate record, the configuration names the listeners.
mv "$vdir/migration/native-tls.json" "$temporary/native-tls.keep"
v_action native-verify-live >/dev/null 2>&1 || fail 'The retired check without the certificate record'
mv "$temporary/native-tls.keep" "$vdir/migration/native-tls.json"
mv "$vdir/config/ingress/native/18443.crt" "$temporary/memory-copy.crt"
refused 'config/ingress/native/18443.crt is missing' v_action native-verify-live
mv "$temporary/memory-copy.crt" "$vdir/config/ingress/native/18443.crt"
# Partly removed native files are refused, as tls-refresh refuses them.
mkdir -p "$source_root/opt/hive-router/shared"; cp "$temporary/archived/opt/hive-router/shared/.env" "$source_root/opt/hive-router/shared/.env"
refused 'Some native files are gone while others remain' v_action native-verify-live
rm -rf "$source_root/opt/hive-router"
# The native files come back for the checks below.
for path in opt/hive-router opt/hive-iam opt/hivemem opt/hive-skills var/lib/hive-iam-keyring; do mv "$temporary/archived/$path" "$source_root/$path"; done
cp "$temporary/identity-1day.crt" "$vdir/config/ingress/native/4200.crt"; cp "$temporary/identity-1day.crt" "$stub/served/4200.crt"
v_action native-verify-live >/dev/null 2>&1 || fail 'The standalone check with the native files back'
jq -e '.source=="native"' "$vdir/migration/live-verification.json" >/dev/null || fail 'The native files decide again'
mv "$vdir/migration/steps/preserved.json" "$temporary/preserved.step"
refused 'No valid preservation receipt' v_action native-verify-live
mv "$temporary/preserved.step" "$vdir/migration/steps/preserved.json"
printf '{"schema":1,"step":"captured","detail":{"qdrant":{}}}\n' > "$vdir/migration/steps/captured.json"
refused 'No valid preservation receipt' v_action native-verify-live
# A suite migrated by an earlier controller passed its exact verification after serving.
rm "$vdir/migration/preserved.json" "$vdir/migration/steps/preserved.json"
jq '.schema=1|.passed=true|.failures=[]' "$vdir/migration/verification.json" > "$temporary/legacy.json"; mv "$temporary/legacy.json" "$vdir/migration/verification.json"
v_action native-verify-live >/dev/null 2>&1 || fail 'The standalone check accepts an exact verification by an earlier cutover'
jq -e '.receipt.kind=="exact-cutover-verification"' "$vdir/migration/live-verification.json" >/dev/null || fail 'Legacy receipt kind'
refused 'No valid preservation receipt' v_action native-verify
# ---- The configuration baseline: an initializer-equivalent record of the environment files. ----
baseline_receipt="$vdir/config/.initializer/receipt.json"
baseline() { v_input native-baseline | jq -c --argjson baseline "$1" 'if $baseline!=null then .adminAccess={baseline:$baseline} else . end' | PATH="$vbin:$temporary/bin:$PATH" bash "$ROOT/scripts/suite/migrate-native-host.sh"; }
# The cutover verification the suite started from passed (the last check above refused one).
jq '.passed=true|.failures=[]' "$vdir/migration/verification.json" > "$temporary/passed.json"; mv "$temporary/passed.json" "$vdir/migration/verification.json"
refused 'The suite is not active here' baseline '{"mode":"preview"}'
jq -n '{version:"0.1.0",plan:("a"*64)}' > "$vdir/receipt.json"; jq -n '{schema:1,phase:"apply"}' > "$vdir/transaction.json"
refused 'A suite transaction is held' baseline '{"mode":"preview"}'
jq -n '{schema:1,phase:"complete"}' > "$vdir/transaction.json"
mv "$vdir/migration/verification.json" "$temporary/verification.keep"
refused 'No passed cutover verification' baseline '{"mode":"preview"}'
mv "$temporary/verification.keep" "$vdir/migration/verification.json"
baseline '{"mode":"preview"}' > "$temporary/baseline.json" 2>"$temporary/baseline.err" || { cat "$temporary/baseline.err" >&2; fail 'The baseline preview'; }
[[ ! -e "$baseline_receipt" ]] || fail 'The preview recorded a baseline'
jq -e --arg c "$vdir/config" '.adopted==false and .installation=="primary" and .host=="control" and .browserIssuer==.consoleIssuer
  and (.files|keys)==([$c+"/emberpath.env",$c+"/hivemem.env",$c+"/hiveskills.env",$c+"/ingress.env",$c+"/oathweave.env"]) and (.filesSHA256|test("^[a-f0-9]{64}$"))' "$temporary/baseline.json" >/dev/null ||
  { cat "$temporary/baseline.json" >&2; fail 'The baseline preview lists the product environment files'; }
refused 'changed since the preview' baseline '{"mode":"adopt","filesSHA256":"0000000000000000000000000000000000000000000000000000000000000000"}'
cp "$vdir/config/oathweave.env" "$temporary/oathweave.keep"
sed -i "s|^IAM_BROWSER_ISSUER=.*|IAM_BROWSER_ISSUER='https://other.example.com/api/oathweave'|" "$vdir/config/oathweave.env"
refused "signs in with the console's issuer" baseline "$(jq -c '{mode:"adopt",filesSHA256}' "$temporary/baseline.json")"
# Cutover completes, but records no baseline that guided access could not use, and says why.
baseline null > "$temporary/issuer.out" 2> "$temporary/issuer.err" || { cat "$temporary/issuer.err" >&2; fail 'Cutover failed on another browser issuer'; }
jq -e '.adopted==false and .reason=="browser-issuer"' "$temporary/issuer.out" >/dev/null && grep -q 'No configuration baseline was recorded' "$temporary/issuer.err" || fail 'Cutover must say why it recorded no baseline'
cp "$temporary/oathweave.keep" "$vdir/config/oathweave.env"
[[ ! -e "$baseline_receipt" ]] || fail 'A refused adoption recorded a baseline'
baseline "$(jq -c '{mode:"adopt",filesSHA256}' "$temporary/baseline.json")" > "$temporary/adopted.json" 2>/dev/null || fail 'Adopting the previewed baseline'
jq -e --slurpfile preview "$temporary/baseline.json" '.schema==1 and .installation=="primary" and .host=="control" and .phase=="complete" and .source=="migrate-native"
  and .recordedBy=="adopt-baseline" and .files==$preview[0].files and (has("inputsSHA256")|not)' "$baseline_receipt" >/dev/null || { cat "$baseline_receipt" >&2; fail 'The adopted baseline is an initializer-equivalent record'; }
[[ $(stat -c %a "$baseline_receipt") == 600 && $(stat -c %a "$vdir/config/.initializer") == 700 ]] || fail 'The baseline is not private'
while IFS=$'\t' read -r path digest; do [[ $(sha256sum "$path" | cut -d ' ' -f1) == "$digest" ]] || fail "The baseline of $path is not its content"; done < <(jq -r '.files|to_entries[]|[.key,.value]|@tsv' "$baseline_receipt")
before=$(sha256sum "$baseline_receipt")
baseline "$(jq -c '{mode:"adopt",filesSHA256}' "$temporary/baseline.json")" 2>/dev/null | jq -e '.adopted and .recordedBy=="adopt-baseline"' >/dev/null || fail 'A repeated adoption'
[[ $(sha256sum "$baseline_receipt") == "$before" ]] || fail 'A repeated adoption rewrote the baseline'
baseline '{"mode":"preview"}' 2>/dev/null | jq -e '.adopted and .recordedBy=="adopt-baseline"' >/dev/null || fail 'The preview reports the adopted baseline'
# Cutover records it again from the files it just verified.
baseline null 2>/dev/null | jq -e '.recordedBy=="cutover"' >/dev/null || fail 'Cutover records the baseline'
# A fresh initializer's receipt is never replaced.
jq 'del(.source)' "$baseline_receipt" > "$temporary/fresh.json"; cp "$baseline_receipt" "$temporary/baseline.keep"; cp "$temporary/fresh.json" "$baseline_receipt"
refused 'that migrate-native did not write' baseline '{"mode":"preview"}'
refused 'that migrate-native did not write' baseline null
cp "$temporary/baseline.keep" "$baseline_receipt"
# The fresh-only paths still refuse a migrated baseline.
grep -q "jq -e '.phase==\"complete\" and .source==null' \"\$initializer\"" "$ROOT/scripts/suite/magnus-agent-host.sh" || fail 'Ardent review must keep requiring a fresh initializer'
grep -q "jq -e '.source==null' \"\$receipt\" >/dev/null || die 'No fresh initialization receipt on this host" "$ROOT/scripts/suite/initialize-host.sh" || fail 'The console certificate refresh must keep refusing a migrated installation'

# ---- refresh-memory-token copies a renewed native value into the suite, never printing it. ----
grep -v '^HIVE_ROUTER_MEMORY_PROXY_TOKEN=' "$vdir/config/emberpath.env" > "$temporary/ember.before"
printf 'HIVE_ROUTER_MEMORY_PROXY_TOKEN=fake-renewed-proxy-token-1\n' >> "$source_root/opt/hive-router/shared/.env"
: > "$stub/docker.calls"
v_action native-refresh-memory-token > "$temporary/refresh.out" 2>&1 || { cat "$temporary/refresh.out" >&2; fail 'refresh-memory-token'; }
[[ $(sed -n "s/^HIVE_ROUTER_MEMORY_PROXY_TOKEN='\(.*\)'$/\1/p" "$vdir/config/emberpath.env") == fake-renewed-proxy-token-1 ]] || fail 'The renewed token reaches the suite'
[[ $(stat -c %a "$vdir/config/emberpath.env") == 600 ]] || fail 'The environment file stays owner-only'
[[ $(jq -r --arg path "$vdir/config/emberpath.env" '.files[$path]' "$baseline_receipt") == $(sha256sum "$vdir/config/emberpath.env" | cut -d ' ' -f1) ]] || fail 'The baseline follows the renewed environment file'
cmp -s "$temporary/ember.before" <(grep -v '^HIVE_ROUTER_MEMORY_PROXY_TOKEN=' "$vdir/config/emberpath.env") || fail 'Only the memory proxy token changes'
grep -q 'compose -f .*compose.json up -d --wait --wait-timeout 180 --no-deps --force-recreate emberpath' "$stub/docker.calls" || fail 'Emberpath must be recreated to read the token'
! grep -q fake-renewed "$temporary/refresh.out" "$stub/docker.calls" || fail 'The token must never be printed or passed'
: > "$stub/docker.calls"
v_action native-refresh-memory-token 2>&1 | grep -q 'already has the current memory proxy token' || fail 'An unchanged token changes nothing'
! grep -q 'force-recreate' "$stub/docker.calls" || fail 'An unchanged token must not restart Emberpath'
rm "$vdir/compose.json"
refused 'The suite is not active here' v_action native-refresh-memory-token
sed -i '/^HIVE_ROUTER_MEMORY_PROXY_TOKEN=/d' "$source_root/opt/hive-router/shared/.env"; touch "$vdir/compose.json"
refused 'has no memory proxy token' v_action native-refresh-memory-token
# Rollback sets the baseline aside with the suite it described.
touch "$temporary/native-running"
v_action native-rollback > "$temporary/vrollback.out" 2>&1 || { cat "$temporary/vrollback.out" >&2; fail 'Rollback of the verification fixture'; }
[[ ! -e "$baseline_receipt" ]] && jq -e '.source=="migrate-native"' "$(jq -r .suiteDataRetainedAt "$vdir/migration/last-rollback.json")/configuration-baseline.json" >/dev/null || fail 'Rollback must set the baseline aside'
unset VSTUB

# The runtime bundle carries everything the host needs.
for file in scripts/suite/migrate-native.sh scripts/suite/migrate-native-host.sh scripts/suite/migrate-native-data.mjs scripts/suite/set-admin-password.sh; do
  grep -q "$file" "$ROOT/scripts/suite/controller.sh" || fail "$file is not bundled"
done
printf 'migrate-native controller checks passed\n'
