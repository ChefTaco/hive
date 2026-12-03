#!/usr/bin/env bash
# hive.sh add, on the host that runs the console and Oathweave. Transported after public-runtime.sh,
# initialize-full-host.sh, whose product configuration it reuses, and product-files-host.sh: one
# product, with its private datastores, joins an existing installation. It generates the product's
# secrets, internal certificate and environment exactly as fresh setup does, links the operator's
# existing Oathweave account to a new product account, and gives the installed products what fresh
# setup would have given them with this product selected: Oathweave's browser and machine client
# policies, HiveMem's service links, Magnus's links, grants and gateway settings, the ingress
# routes and the console's runtime.json. Every step is journaled in config/.additions/PRODUCT and
# idempotent: an interrupted run continues, a file it wrote is never overwritten with other bytes,
# and a secret is never printed. No service is started or restarted here: the controller applies
# the change as an upgrade to the installed release.
# Even an explicitly traced invocation must stop tracing before reading credentials.
set +x +v
set -Eeuo pipefail
umask 077
read -r input
directory=$(jq -er .directory <<< "$input")
installation=$(jq -er .installation <<< "$input")
host=$(jq -er .host <<< "$input")
origin=$(jq -er .origin <<< "$input")
version=$(jq -er .version <<< "$input")
request=$(jq -ce '.addProduct|objects' <<< "$input") || { printf 'Hive add: missing request\n' >&2; exit 1; }
product=$(jq -er .product <<< "$request")
die() { printf 'Hive add: %s\n' "$*" >&2; exit 1; }
# As fresh setup decides them (host-request.jq): Magnus's HiveMem service identity, where Oathweave,
# HiveMem and Magnus run together, and node keys only for Magnus 3.0.0 or later.
magnus_memory=$(jq -r '.magnusMemoryIdentity==true' <<< "$input")
magnus_node_keys_only=$(jq -r '.magnusNodeKeysOnly==true' <<< "$input")
[[ "$directory" =~ ^/[A-Za-z0-9_./-]+$ && "$directory" == "$(realpath -m -- "$directory")" && ! -L "$directory" ]] || die 'Installation path must be canonical without symlinks'
# One product at a time: one whose configuration initialize-full-host.sh owns, or the Cindertrace
# collector, whose settings hive.sh cindertrace-collector add --run writes.
mapfile -t components < <(jq -r '.components[]' <<< "$request")
case "$product" in
  cindertrace) expected="cindertrace cindertrace-postgres cindertrace-redis";;
  chattermost) expected="chattermost chattermost-postgres";;
  magnus) expected="magnus magnus-postgres magnus-redis";;
  magnus-gateway|emberfold|ardentstudio|cindertrace-collector) expected=$product;;
  embermend) expected="embermend embermend-worker embermend-postgres";;
  *) die "add does not support $product";;
esac
[[ "${components[*]}" == "$expected" ]] || die 'Unexpected component set'
for tool in openssl jq docker flock sha256sum cmp stat find; do command -v "$tool" >/dev/null || die "Required tool missing on this host: $tool"; done
docker info >/dev/null 2>&1 || die "Docker is not reachable by $(id -un) on this host"
config="$directory/config"
state="$config/.additions/$product"
journal="$state/receipt.json"
# As initialize-full-host.sh asks: has_component is what this run configures, selected is in the
# installation once it is added, and co_located runs on this host.
has_component() { local name; for name in "${components[@]}"; do [[ "$name" != "$1" ]] || return 0; done; return 1; }
selected() { jq -e --arg name "$1" '.bootstrapServiceUsers[$name]!=null' <<< "$input" >/dev/null; }
placed() { jq -e --arg name "$1" '.placements[$name]!=null' <<< "$input" >/dev/null; }
co_located() { placed "$1"; }
running() { placed "$1" && jq -e --arg name "$1" '.services[$name]!=null' "$directory/compose.json" >/dev/null; }
for name in oathweave ingress hivexui "${components[@]}"; do placed "$name" || die "$name is not placed on this host"; done
[[ $(jq -r '.bootstrap.productEndpoints // empty' <<< "$input") == '' ]] || die 'A distributed installation is not supported by add'

# The installation is complete, runs the selected release, and has none of these components yet.
[[ -f "$directory/compose.json" && -f "$directory/receipt.json" ]] || die 'This host has no installed suite; install it first'
jq -e --arg version "$version" --arg digest "$(jq -er .digest <<< "$input")" '.version==$version and .digest==$digest' "$directory/receipt.json" >/dev/null ||
  die "This host runs release $(jq -r .version "$directory/receipt.json"), not $version: add a product with the installed release, or upgrade first"
[[ ! -f "$directory/transaction.json" ]] || jq -e '.phase=="complete" or .phase=="aborted"' "$directory/transaction.json" >/dev/null || die 'A suite transaction is open on this host; repeat the command that opened it first'
for name in "${components[@]}"; do
  ! jq -e --arg name "$name" '.services[$name]!=null' "$directory/compose.json" >/dev/null || die "$name already runs in this installation"
  [[ ! -e "$directory/data/$name" ]] || [[ -d "$directory/data/$name" && ! -L "$directory/data/$name" && -z $(find "$directory/data/$name" -mindepth 1 -print -quit) ]] ||
    die "data/$name already holds data; add never adopts an existing store (after remove, restore the backup it took, or delete the data with remove --purge)"
done
# A product removed without --purge left its configuration, secrets and data: add never builds on them.
[[ ! -e "$config/.removals/$product/kept.json" ]] ||
  die "$product was removed with its data and configuration kept: restore the backup that removal took (./hive.sh restore), or delete them first with ./hive.sh remove $product --purge"
while IFS= read -r user; do
  [[ $(id -u) == 0 || "$(id -u):$(id -g)" == "$user" ]] || die 'Run add as the configured service owner or with sudo; application containers stay non-root'
done < <(jq -r --argjson names "$(jq -c .components <<< "$request")" '.bootstrapServiceUsers|to_entries[]|select(.key as $name|$names|index($name))|.value' <<< "$input")
# Holds the host lock for the rest of the run and creates the journal directories.
lock_and_journal() {
  [[ ! -L "$directory/controller.lock" ]] || die 'Unsafe controller lock'
  exec 9>"$directory/controller.lock"
  flock -n 9 || die 'Another controller holds this host'
  for path in "$config/.additions" "$state" "$state/secrets" "$state/keys" "$state/certificates"; do
    [[ ! -L "$path" ]] || die 'Unsafe journal directory'
    install -d -m 700 -- "$path"
  done
}
changed=()
# A fresh installation records a storage format for every component of its release, selected or
# not, and a later release may have renamed those formats. None of these components has a store
# here (checked above), so such an entry describes no data: removing it lets the upgrade treat
# them as new, start them at the release's formats and initialize their schema, instead of asking
# for a migration of data that does not exist. The removed entries are kept in the journal.
drop_stale_formats() {
  local formats="$directory/data-formats.json" temporary names
  names=$(jq -c .components <<< "$request")
  if [[ -f "$formats" && ! -L "$formats" ]] && jq -e --argjson names "$names" 'any(keys[]; . as $key|$names|index($key))' "$formats" >/dev/null; then
    jq --argjson names "$names" --slurpfile formats "$formats" '.staleFormats=((.staleFormats // {})+($formats[0]|with_entries(select(.key as $key|$names|index($key)))))' "$journal" | atomic_receipt
    temporary=$(mktemp "$directory/.data-formats.XXXXXX")
    jq --argjson names "$names" 'with_entries(select(.key as $key|$names|index($key)|not))' "$formats" > "$temporary"
    chown --reference="$formats" -- "$temporary"; chmod --reference="$formats" -- "$temporary"; sync -f "$temporary"; mv -T -- "$temporary" "$formats"
    changed+=(data-formats.json)
  fi
}
atomic_receipt() { local pending; pending=$(mktemp "$state/receipt.XXXXXX"); cat > "$pending"; chmod 600 "$pending"; sync -f "$pending"; mv -T -- "$pending" "$journal"; sync -f "$state"; }
begin_journal() { # INPUTS-JSON
  if [[ -e "$journal" || -L "$journal" ]]; then
    [[ -f "$journal" && ! -L "$journal" && $(stat -c %u "$journal") == "$(id -u)" ]] || die 'Unsafe journal'
    jq -e --arg id "$installation" --arg host "$host" --arg product "$product" --argjson inputs "$1" '.schema==1 and .installation==$id and .host==$host and .product==$product and .inputs==$inputs' "$journal" >/dev/null ||
      die "An earlier add of $product used other inputs (operator account, release or image); its journal $journal is kept"
  else
    jq -n --arg id "$installation" --arg host "$host" --arg product "$product" --argjson inputs "$1" '{schema:1,installation:$id,host:$host,product:$product,inputs:$inputs,phase:"preparing",files:{}}' | atomic_receipt
  fi
}

# The collector Cindertrace runs beside it: its settings were written by
# hive.sh cindertrace-collector add ID --sources ... --run. Nothing else changes here.
if [[ "$product" == cindertrace-collector ]]; then
  placed cindertrace && jq -e '.services.cindertrace!=null' "$directory/compose.json" >/dev/null || die 'Cindertrace must run on this host first: ./hive.sh add cindertrace'
  collector_env="$config/cindertrace-collector.env" store="$config/.credentials/cindertrace-collectors"
  prepare='Prepare the collector first: ./hive.sh cindertrace-collector add ID --sources SOURCE[,SOURCE] --run (deployment/FULL.md#events-from-a-separate-logging-host)'
  [[ -f "$collector_env" && ! -L "$collector_env" && -f "$config/cindertrace-collector/authority.pem" && ! -L "$config/cindertrace-collector" ]] || die "$prepare"
  (( (8#$(stat -c %a "$collector_env") & 077)==0 )) || die "$collector_env must be owner-only"
  collector=$(get "$collector_env" SECURITY_FUSION_COLLECTOR_ID)
  [[ "$collector" =~ ^[a-z][a-z0-9-]{0,47}$ && -f "$store/$collector.json" ]] && jq -e '.runs==true' "$store/$collector.json" >/dev/null || die "$prepare"
  lock_and_journal
  begin_journal "$(jq -nc --arg image "$(jq -er '.bootstrapImages["cindertrace-collector"]' <<< "$input")" --arg version "$version" '{image:$image,release:$version}')"
  drop_stale_formats
  jq --arg collector "$collector" '.phase="complete" | .collector=$collector' "$journal" | atomic_receipt
  jq -nc --arg collector "$collector" '{phase:"complete",changed:$ARGS.positional,collector:$collector}' --args "${changed[@]}"
  exit 0
fi

# The operator account fresh setup linked, or the one a migration names.
oathweave_environment=$(jq -er .placements.oathweave.envFile <<< "$input")
ingress_environment=$(jq -er .placements.ingress.envFile <<< "$input")
runtime=$(jq -er .console.runtimeFile <<< "$input")
for file in "$oathweave_environment" "$ingress_environment"; do
  [[ -f "$file" && ! -L "$file" ]] || die "$file is missing"
  (( (8#$(stat -c %a "$file") & 077)==0 )) || die "$file must be owner-only"
done
[[ -f "$runtime" && ! -L "$runtime" ]] || die 'The console runtime.json is missing'
issuer=$(get "$oathweave_environment" IAM_BROWSER_ISSUER)
[[ "$issuer" =~ ^https://[A-Za-z0-9.-]+(:[0-9]+)?(/[A-Za-z0-9._/-]*)?$ ]] || die 'Oathweave has no HTTPS IAM_BROWSER_ISSUER'
# A Magnus outside this installation (deployment/FULL.md#external-magnus).
external_magnus=$(jq -r '.external.magnus.url // empty' <<< "$input")
# What differs per product: its account ID secret and its length, its administrator password
# secret, whether it serves HTTPS with an internal certificate, and its ingress route.
account_id_name=''
id_length=64
recovery_password_name=''
tls=false
route_label=''
route_endpoint=''
case "$product" in
  cindertrace) account_id_name=security-id recovery_password_name=security-admin-password tls=true route_label=CINDERTRACE route_endpoint=https://cindertrace:4101;;
  # ChatterMost account IDs are 26 characters, as fresh setup generates them.
  chattermost) account_id_name=chat-id id_length=26 recovery_password_name=chat-admin-password tls=true route_label=CHATTERMOST route_endpoint=https://chattermost:8065;;
  magnus) account_id_name=magnus-id tls=true route_label=MAGNUS route_endpoint=https://magnus:4000;;
  magnus-gateway) tls=true route_label=MAGNUS_GATEWAY route_endpoint=https://magnus-gateway:4310;;
  # Studio and Embermend are plain HTTP on this host's private network.
  ardentstudio) route_label=ARDENTSTUDIO route_endpoint=http://ardentstudio:8097;;
  embermend) route_label=EMBERMEND route_endpoint=http://embermend:4180;;
esac
# What this product needs of the products already running here.
magnus_environment=''
if placed magnus && ! has_component magnus; then magnus_environment=$(jq -er .placements.magnus.envFile <<< "$input"); fi
memory_environment=''
if placed hivemem; then memory_environment=$(jq -er .placements.hivemem.envFile <<< "$input"); fi
case "$product" in
  magnus) [[ -z "$external_magnus" ]] || die 'This installation uses an external Magnus (external.magnus); it cannot run its own';;
  magnus-gateway|ardentstudio|embermend)
    if [[ "$product" == magnus-gateway || -z "$external_magnus" ]]; then
      running magnus || die "Magnus must run on this host first: ./hive.sh add magnus"
      [[ -f "$magnus_environment" && ! -L "$magnus_environment" ]] || die "$magnus_environment is missing"
    fi;;
esac
if [[ "$product" == ardentstudio ]]; then
  running hivemem || die 'Ardent Project Studio needs HiveMem running on this host'
fi
for file in "$magnus_environment" "$memory_environment"; do
  [[ -z "$file" || ! -e "$file" ]] || { [[ -f "$file" && ! -L "$file" ]] && (( (8#$(stat -c %a "$file") & 077)==0 )); } || die "$file must be an owner-only regular file"
done
if [[ "$product" == magnus-gateway ]]; then
  # The operator's restricted key, as fresh setup takes it. Hive copies it into the gateway's
  # protected config and never creates a fleet key itself.
  gateway_ssh_key=$(jq -er .bootstrap.magnusGateway.sshPrivateKeyFile <<< "$input")
  [[ -f "$gateway_ssh_key" && ! -L "$gateway_ssh_key" && -r "$gateway_ssh_key" && "$gateway_ssh_key" == "$(realpath -m -- "$gateway_ssh_key")" ]] || die 'Fleet gateway SSH key reference is invalid'
  (( (8#$(stat -c %a "$gateway_ssh_key") & 077)==0 )) || die 'Fleet gateway SSH private key must be owner-only'
  head -n 1 -- "$gateway_ssh_key" | grep -Eq '^-----BEGIN (OPENSSH|RSA|EC) PRIVATE KEY-----$' || die 'Fleet gateway SSH key must be an unencrypted private key file'
  ! grep -q ENCRYPTED "$gateway_ssh_key" || die 'Fleet gateway SSH key must be an unencrypted private key file'
fi
agent_port=$(jq -r '.options.agentPort // empty' <<< "$request")
if [[ -n "$agent_port" ]]; then
  [[ "$product" == magnus && "$agent_port" =~ ^[1-9][0-9]{3,4}$ ]] || die 'Invalid Magnus agent port'
  command -v ss >/dev/null || die 'Required tool missing on this host: ss (iproute2)'
  [[ -f "$config/ingress/native-listeners-magnus-agents.caddy" || -z $(ss -H -lnt "sport = :$agent_port") ]] || die "Port $agent_port is already in use on this host"
fi
email=''
if jq -e '.bootstrap!=null' <<< "$input" >/dev/null; then
  username=$(jq -er .bootstrap.adminUsername <<< "$input")
  email=$(jq -r '.bootstrap.adminEmail // empty' <<< "$input")
  [[ -f "$config/.initializer/secrets/identity-id" ]] || die 'The fresh setup record of the operator account is missing'
  subject=$(cat "$config/.initializer/secrets/identity-id")
elif jq -e '.nativeMigration.adminAccount!=null' <<< "$input" >/dev/null; then
  username=$(jq -er .nativeMigration.adminAccount.username <<< "$input")
  subject=$(jq -er .nativeMigration.adminAccount.subject <<< "$input")
  email=$(jq -r '.nativeMigration.adminAccount.email // empty' <<< "$input")
  [[ "$issuer" == "$(jq -er .nativeMigration.browserIssuer <<< "$input")" ]] || die 'Oathweave browser issuer differs from nativeMigration.browserIssuer'
else die 'The installation names no operator account: a fresh installation has bootstrap, a migrated one nativeMigration.adminAccount'; fi
[[ "$subject" =~ ^[A-Za-z0-9._:@-]{1,128}$ && "$username" =~ ^[a-zA-Z_][a-zA-Z0-9_.-]{0,63}$ ]] || die 'Invalid operator account'
# ChatterMost creates its administrator with the operator's email address.
[[ "$product" != chattermost || ( ${#email} -le 254 && "$email" =~ ^[A-Za-z0-9._+%-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$ ) ]] ||
  die 'ChatterMost needs the operator email: bootstrap.adminEmail, or nativeMigration.adminAccount.email on a migrated installation'
# Oathweave signs client_credentials tokens with its native issuer, on which HiveMem links services.
native_issuer=$(get "$oathweave_environment" JWT_ISSUER)
if [[ "$product" == ardentstudio || ( "$product" == magnus && "$magnus_memory" == true ) ]]; then
  [[ "$native_issuer" =~ ^[A-Za-z0-9._:/-]{1,256}$ ]] || die 'Oathweave has no JWT_ISSUER for its service tokens'
  [[ -f "$memory_environment" && ! -L "$memory_environment" ]] || die "$memory_environment is missing"
fi

# The installation's internal authority: the one the ingress verifies products with.
if [[ -f "$config/.initializer/keys/authority.pem" ]]; then ca_key="$config/.initializer/keys/authority.pem"; ca="$config/.initializer/certificates/authority.pem"
elif [[ -f "$config/.migration/ca.key" ]]; then ca_key="$config/.migration/ca.key"; ca="$config/.migration/ca.pem"
else die 'This installation has no internal certificate authority (a distributed installation uses its own trust bundle)'; fi
for path in "$ca_key" "$ca"; do [[ -f "$path" && ! -L "$path" ]] || die 'Unsafe internal authority'; done
cmp -s "$ca" "$config/ingress/backend-ca.pem" || die 'The internal authority is not the one the ingress trusts'

lock_and_journal
image=$(jq -er --arg name "$product" '.bootstrapImages[$name]' <<< "$input")
# The choices add was given (the Magnus agent port, the gateway's SSH account) are inputs too.
inputs=$(jq -nc --arg issuer "$issuer" --arg subject "$subject" --arg username "$username" --arg image "$image" --arg version "$version" --argjson options "$(jq -c '.options // {}' <<< "$request")" \
  '{issuer:$issuer,subject:$subject,username:$username,image:$image,release:$version} + (if $options=={} then {} else {options:$options} end)')
summary='{phase,changed:[],username:.inputs.username} + ({passwordFile,externalFile}|with_entries(select(.value!=null)))'
if [[ -e "$journal" || -L "$journal" ]]; then
  [[ -f "$journal" && ! -L "$journal" && $(stat -c %u "$journal") == "$(id -u)" ]] || die 'Unsafe journal'
  jq -e --arg id "$installation" --arg host "$host" --arg product "$product" --argjson inputs "$inputs" '.schema==1 and .installation==$id and .host==$host and .product==$product and .inputs==$inputs' "$journal" >/dev/null ||
    die "An earlier add of $product used other inputs (operator account, release, image or options); its journal $journal is kept"
  if [[ $(jq -r .phase "$journal") == complete ]]; then
    jq -c "$summary" "$journal"
    exit 0
  fi
  while IFS=$'\t' read -r path sha; do
    [[ "$path" == "$config/"* && -f "$path" && ! -L "$path" && $(sha256sum "$path" | cut -d ' ' -f1) == "$sha" ]] || die "$path changed since an earlier attempt wrote it; nothing is overwritten"
  done < <(jq -r '.files|to_entries[]|[.key,.value]|@tsv' "$journal")
else
  jq -n --arg id "$installation" --arg host "$host" --arg product "$product" --argjson inputs "$inputs" '{schema:1,installation:$id,host:$host,product:$product,inputs:$inputs,phase:"preparing",files:{}}' | atomic_receipt
fi
record_file() {
  local path=$1 sha
  sha=$(sha256sum "$path" | cut -d ' ' -f1)
  jq --arg path "$path" --arg sha "$sha" '.files[$path]=$sha' "$journal" | atomic_receipt
}
# As the fresh initializer: generated once through a pending file, never rotated by a repeat.
ensure_secret() { # NAME [LENGTH]
  local path="$state/secrets/$1" pending="$state/secrets/$1.pending" length=${2:-64} value
  [[ ! -L "$path" && ! -L "$pending" ]] || die 'Unsafe secret path'
  if [[ ! -e "$path" ]]; then
    if [[ ! -e "$pending" ]]; then openssl rand -hex "$((length/2))" > "$pending"; sync -f "$pending"; fi
    value=$(cat "$pending"); [[ "$value" =~ ^[a-f0-9]+$ && ${#value} == "$length" ]] || die 'Interrupted entropy generation needs recovery; existing bytes are retained'
    mv -T -- "$pending" "$path"
  fi
  value=$(cat "$path"); [[ "$value" =~ ^[a-f0-9]+$ && ${#value} == "$length" ]] || die "Invalid protected secret $1"
  record_file "$path"
}
secret() { cat "$state/secrets/$1"; }
if [[ -n "$account_id_name" ]]; then ensure_secret "$account_id_name" "$id_length"; fi
while IFS= read -r name; do ensure_secret "$name"; done < <(hive_full_secret_names "$product")
if [[ "$product" == magnus && "$magnus_memory" == true ]]; then ensure_secret magnus-hivemem-client; fi

# Fresh setup's helpers, for initialize-full-host.sh.
publish_file() {
  local component=$1 path=$2 mode=${3:-600} temporary user uid gid
  user=$(jq -er --arg name "$component" '.bootstrapServiceUsers[$name]' <<< "$input"); uid=${user%:*}; gid=${user#*:}
  if [[ $(dirname "$path") == "$config" ]]; then
    [[ -d "$config" && ! -L "$config" ]] || die 'Configuration root changed'
  else install -d -m 700 -o "$uid" -g "$gid" "$(dirname "$path")"; fi
  temporary=$(mktemp "$state/publish.XXXXXX"); cat > "$temporary"; chmod "$mode" "$temporary"
  if [[ -e "$path" || -L "$path" ]]; then
    [[ -f "$path" && ! -L "$path" ]] && cmp -s "$temporary" "$path" || die "$path exists with other content; it will not be overwritten"
    rm -- "$temporary"
  else chown "$uid:$gid" "$temporary"; sync -f "$temporary"; mv -T -- "$temporary" "$path"; fi
  record_file "$path"
}
line() { printf '%s=%s\n' "$1" "$2"; }
common_environment() {
  line NODE_ENV production; line HIVE_HOME /data; line HIVE_AUTO_MIGRATE false; line HIVE_AUTO_UPGRADE false; line HIVE_UPDATE_CHECK false; line NODE_EXTRA_CA_CERTS /config/authority.pem
}
product_endpoint() { printf '%s\n' "$2"; }
resource_identity() {
  line OATHWEAVE_ISSUER "$issuer"; line OATHWEAVE_JWKS_URL https://oathweave:4200/api/v1/oauth/jwks; line OATHWEAVE_USERINFO_URL https://oathweave:4200/api/v1/oauth/userinfo
}

if [[ "$tls" == true ]]; then
  # The product's internal certificate, from the installation authority, as fresh setup issues it.
  key="$state/keys/$product.pem" leaf="$state/certificates/$product.pem"
  [[ ! -L "$key" && ! -L "$key.pending" && ! -L "$leaf" && ! -L "$leaf.pending" ]] || die 'Unsafe certificate path'
  if [[ ! -e "$key" ]]; then
    [[ -e "$key.pending" ]] || openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:3072 -out "$key.pending" >/dev/null 2>&1
    openssl pkey -in "$key.pending" -noout >/dev/null 2>&1 || die 'Incomplete private key retained for recovery'
    sync -f "$key.pending"; mv -T -- "$key.pending" "$key"
  fi
  openssl pkey -in "$key" -noout >/dev/null 2>&1 || die 'Invalid product private key'
  record_file "$key"
  if [[ ! -e "$leaf" ]]; then
    printf 'subjectAltName=DNS:%s,DNS:localhost\nbasicConstraints=critical,CA:FALSE\nextendedKeyUsage=serverAuth\nkeyUsage=critical,digitalSignature,keyEncipherment\n' "$product" > "$state/$product.extensions"
    openssl req -new -key "$key" -out "$state/$product.csr" -subj "/CN=$product" >/dev/null 2>&1
    openssl x509 -req -in "$state/$product.csr" -CA "$ca" -CAkey "$ca_key" -set_serial "0x$(openssl rand -hex 16)" -days 825 -extfile "$state/$product.extensions" -out "$leaf.pending" >/dev/null 2>&1
    sync -f "$leaf.pending"; mv -T -- "$leaf.pending" "$leaf"
  fi
  openssl verify -CAfile "$ca" -verify_hostname "$product" "$leaf" >/dev/null || die 'Product certificate verification failed'
  record_file "$leaf"
  publish_file "$product" "$config/$product/tls.key" < "$key"
  publish_file "$product" "$config/$product/tls.crt" < "$leaf"
  publish_file "$product" "$config/$product/authority.pem" < "$ca"
else
  # HTTP services still need the authority named by their outbound TLS configuration.
  for name in "${components[@]}"; do
    [[ "$name" =~ -(postgres|redis|qdrant)$ ]] || publish_file "$name" "$config/$name/authority.pem" < "$ca"
  done
fi
# The gateway holds the links its Magnus holds.
if [[ "$product" == magnus-gateway ]]; then magnus_identities_override=$(json_entry "$magnus_environment" MAGNUS_OATHWEAVE_IDENTITIES_JSON '[]' array); fi
hive_full_configuration

# Existing files gain only their new entries (product-files-host.sh).
oathweave_update='{}'
client=$(jq -c '.browserClient // null' <<< "$request")
if [[ "$client" != null ]]; then
  client_id=$(jq -er .id <<< "$client")
  policies=$(json_entry "$oathweave_environment" IAM_BROWSER_CLIENT_POLICIES '{}' object)
  if jq -e '.extendsPolicy==true' <<< "$request" >/dev/null; then
    # The gateway's terminal permission joins the existing Magnus console policy.
    jq -e --arg id "$client_id" --argjson client "$client" '.[$id]!=null and .[$id].audience==$client.audience and ((.[$id].permissions-$client.permissions)|length==0)' <<< "$policies" >/dev/null ||
      die "Oathweave's policy for $client_id is not the one fresh setup writes"
  else
    jq -e --arg id "$client_id" --argjson client "$client" '.[$id]==null or .[$id]=={audience:$client.audience,permissions:$client.permissions}' <<< "$policies" >/dev/null ||
      die "Oathweave already has another policy for $client_id"
  fi
  oathweave_update=$(jq -c --argjson policies "$policies" --arg id "$client_id" --argjson client "$client" '.+{IAM_BROWSER_CLIENT_POLICIES:($policies+{($id):{audience:$client.audience,permissions:$client.permissions}}|tojson)}' <<< "$oathweave_update")
fi
# Oathweave machine clients: Studio's and Embermend's service identities, Magnus's HiveMem identity.
machine_product=''
case "$product" in ardentstudio|embermend) machine_product=$product;; magnus) [[ "$magnus_memory" != true ]] || machine_product=magnus;; esac
if [[ -n "$machine_product" ]]; then
  clients=$(hive_full_machine_clients "$machine_product")
  machine_policies=$(json_entry "$oathweave_environment" IAM_MACHINE_CLIENT_POLICIES '{}' object)
  machine_secrets=$(json_entry "$oathweave_environment" IAM_MACHINE_CLIENT_SECRETS '{}' object)
  wanted_secrets=$(hive_full_machine_secrets "$clients" '{}')
  while IFS= read -r id; do
    jq -e --arg id "$id" --argjson clients "$clients" '.[$id]==null or .[$id]==$clients[$id].policy' <<< "$machine_policies" >/dev/null || die "Oathweave already has another machine client policy for $id"
    jq -e --arg id "$id" --argjson wanted "$wanted_secrets" '.[$id]==null or .[$id]==$wanted[$id]' <<< "$machine_secrets" >/dev/null || die "Oathweave already holds another secret for machine client $id"
  done < <(jq -r 'keys[]' <<< "$clients")
  oathweave_update=$(jq -c --argjson policies "$machine_policies" --argjson secrets "$machine_secrets" --argjson clients "$clients" --argjson wanted "$wanted_secrets" \
    '.+{IAM_MACHINE_CLIENT_POLICIES:($policies+($clients|map_values(.policy))|tojson),IAM_MACHINE_CLIENT_SECRETS:($secrets+$wanted|tojson)}' <<< "$oathweave_update")
fi
# Oathweave token-exchange policies: whom the product may act for (hive_full_exchange_policies).
# Entries of other clients, which an operator or another product wrote, stay as they are.
exchange=$(hive_full_exchange_policies "$product")
if [[ "$exchange" != '{}' ]]; then
  exchange_policies=$(json_entry "$oathweave_environment" IAM_TOKEN_EXCHANGE_POLICIES '{}' object)
  while IFS= read -r id; do
    jq -e --arg id "$id" --argjson wanted "$exchange" '.[$id]==null or .[$id]==$wanted[$id]' <<< "$exchange_policies" >/dev/null || die "Oathweave already has another token-exchange policy for $id"
  done < <(jq -r 'keys[]' <<< "$exchange")
  oathweave_update=$(jq -c --argjson policies "$exchange_policies" --argjson wanted "$exchange" '.+{IAM_TOKEN_EXCHANGE_POLICIES:($policies+$wanted|tojson)}' <<< "$oathweave_update")
fi
[[ "$oathweave_update" == '{}' ]] || update "$oathweave_environment" "$oathweave_update"
# HiveMem's service link for Studio, and for Magnus's own identity.
if [[ "$product" == ardentstudio || ( "$product" == magnus && "$magnus_memory" == true ) ]]; then
  link=$(hive_full_memory_service "$product" "$native_issuer")
  services=$(json_entry "$memory_environment" HIVEMEM_OATHWEAVE_SERVICES_JSON '[]' array)
  jq -e --argjson link "$link" 'all(.[]; .clientId!=$link.clientId or .==$link)' <<< "$services" >/dev/null || die "HiveMem already links another service as $(jq -r .clientId <<< "$link")"
  update "$memory_environment" "$(jq -nc --argjson services "$services" --argjson link "$link" '{HIVEMEM_OATHWEAVE_SERVICES_JSON:(if $services|index($link) then $services else $services+[$link] end|tojson)}')"
fi
# Magnus: Studio's service link, on the server and its gateway alike; Embermend's grant; the gateway.
if [[ -n "$magnus_environment" && -z "$external_magnus" ]]; then
  case "$product" in
    ardentstudio)
      link=$(hive_full_studio_magnus_link "$issuer")
      for file in "$magnus_environment" "$(jq -r '.placements["magnus-gateway"].envFile // empty' <<< "$input")"; do
        [[ -n "$file" ]] || continue
        [[ -f "$file" && ! -L "$file" ]] || die "$file is missing"
        identities=$(json_entry "$file" MAGNUS_OATHWEAVE_IDENTITIES_JSON '[]' array)
        jq -e --argjson link "$link" 'all(.[]; .subject!=$link.subject or .==$link)' <<< "$identities" >/dev/null || die "Magnus already links $studio_magnus_client otherwise"
        update "$file" "$(jq -nc --argjson identities "$identities" --argjson link "$link" '{MAGNUS_OATHWEAVE_IDENTITIES_JSON:(if $identities|index($link) then $identities else $identities+[$link] end|tojson)}')"
      done;;
    embermend)
      grant=$(hive_full_embermend_grant embermend)
      grants=$(json_entry "$magnus_environment" MAGNUS_EMBERMEND_GRANTS_JSON '{}' object)
      jq -e --argjson grant "$grant" '.embermend==null or .embermend==$grant.embermend' <<< "$grants" >/dev/null || die 'Magnus already holds another Embermend grant'
      update "$magnus_environment" "$(jq -nc --argjson grants "$grants" --argjson grant "$grant" '{MAGNUS_EMBERMEND_GRANTS_JSON:($grants+$grant|tojson)}')";;
    magnus-gateway)
      # As fresh setup writes them for Magnus with a gateway: drain challenges go to the gateway.
      current=$(get "$magnus_environment" FLEET_GATEWAY_URL)
      [[ -z "$current" || "$current" == https://magnus-gateway:4310 ]] || die 'Magnus already uses another fleet gateway'
      update "$magnus_environment" "$(jq -nc --arg token "$(printf '%s' "$(secret magnus-gateway-api)" | sha256sum | cut -d ' ' -f1)" --arg drain "$(secret magnus-gateway-drain)" \
        '{FLEET_GATEWAY_URL:"https://magnus-gateway:4310",FLEET_GATEWAY_TOKEN_SHA256:$token,RESOURCE_ENROLLMENT_DASHBOARD_SECRET:$drain,RESOURCE_ENROLLMENT_DASHBOARD_PARTICIPANT:null}')";;
  esac
fi
# The internal endpoint, as fresh setup writes it for a product on the console host.
if [[ -n "$route_label" ]]; then
  if [[ "$tls" == true ]]; then
    wanted=$(jq -nc --arg label "$route_label" --arg endpoint "$route_endpoint" '{($label+"_ENDPOINT"):$endpoint,($label+"_TLS_NAME"):($endpoint|ltrimstr("https://")|split(":")[0])}')
  else wanted=$(jq -nc --arg label "$route_label" --arg endpoint "$route_endpoint" '{($label+"_ENDPOINT"):$endpoint}'); fi
  while IFS=$'\t' read -r name value; do
    current=$(get "$ingress_environment" "$name")
    [[ -z "$current" || "$current" == "$value" ]] || die "The ingress already routes $product elsewhere ($name)"
  done < <(jq -r 'to_entries[]|[.key,.value]|@tsv' <<< "$wanted")
  update "$ingress_environment" "$wanted"
fi
# The Magnus host agent port: the Caddyfile's agent-only route set, served with the console
# certificate, as fresh setup writes it.
if [[ -n "$agent_port" ]]; then
  printf '# Generated by hive.sh: the port Magnus host agents use.\n:%s {\n\ttls /config/console.crt /config/console.key\n\timport magnus_agent_listener\n}\n' "$agent_port" |
    publish_file ingress "$config/ingress/native-listeners-magnus-agents.caddy"
fi
if jq -e '.runtime==true' <<< "$request" >/dev/null; then runtime_entry "$runtime" "$product" "$client_id"; fi
# Hive does not run an external Magnus: what it needs for this product waits in a protected file.
external_file=''
if [[ -n "$external_magnus" && ( "$product" == ardentstudio || "$product" == embermend ) ]]; then
  external_file="$state/external-magnus.env"
  {
    printf '# Generated by hive.sh add %s for installation %s. Add these entries to the environment of\n' "$product" "$installation"
    printf '# the Magnus at %s and restart it; see deployment/FULL.md#external-magnus.\n' "$external_magnus"
    if [[ "$product" == ardentstudio ]]; then
      printf '# Merge this link into the MAGNUS_OATHWEAVE_IDENTITIES_JSON that Magnus already has; keep its other links.\n'
      line MAGNUS_OATHWEAVE_IDENTITIES_JSON "'$(jq -nc --argjson link "$(hive_full_studio_magnus_link "$issuer")" '[$link]')'"
    else
      printf '# Embermend requires the external Magnus 2.5+ bridge. Merge this named grant with existing\n'
      printf '# MAGNUS_EMBERMEND_GRANTS_JSON entries; never replace unrelated grants. Target and application\n'
      printf '# access remain empty until reviewed setup; this fragment grants no fleet action.\n'
      line MAGNUS_EMBERMEND_GRANTS_JSON "'$(hive_full_embermend_grant "embermend-$installation")'"
    fi
  } > "$state/external-magnus.pending"
  chmod 600 "$state/external-magnus.pending"
  if [[ -e "$external_file" || -L "$external_file" ]]; then
    [[ -f "$external_file" && ! -L "$external_file" ]] && cmp -s "$state/external-magnus.pending" "$external_file" || die "$external_file exists with other content; it will not be overwritten"
    rm -- "$state/external-magnus.pending"
  else sync -f "$state/external-magnus.pending"; mv -T -- "$state/external-magnus.pending" "$external_file"; fi
  record_file "$external_file"
fi
drop_stale_formats
password_file=''; [[ -z "$recovery_password_name" ]] || password_file="$state/secrets/$recovery_password_name"
jq --arg password "$password_file" --arg external "$external_file" '.phase="complete" | (if $password!="" then .passwordFile=$password else . end) | (if $external!="" then .externalFile=$external else . end)' "$journal" | atomic_receipt
printf '%s configuration prepared on %s; secrets stay in %s.\n' "$product" "$host" "$state/secrets" >&2
jq -nc --arg username "$username" --arg password "$password_file" --arg external "$external_file" '{phase:"complete",changed:$ARGS.positional,username:$username} + (if $password!="" then {passwordFile:$password} else {} end) + (if $external!="" then {externalFile:$external} else {} end)' --args "${changed[@]}"
