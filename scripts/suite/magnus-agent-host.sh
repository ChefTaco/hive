#!/usr/bin/env bash
# The Magnus agent on a fleet host, transported verbatim by the controller (hive.sh magnus-agent).
# Requests arrive as JSON data on standard input; the node credentials either are read here from
# the Magnus host's own configuration, or arrive in that JSON for another host. They are written
# only to the agent's root-only environment file and are never printed or passed as arguments.
#   magnus-agent-preflight  what this host has: Node.js, jq, tailscale, the agent's port, systemd
#   magnus-agent-node       install Node.js 24 from NodeSource's signed apt repository
#   magnus-agent-install    install, repair or upgrade the agent and its service
#   magnus-agent-host-key   this host's SSH host key fingerprint, for the web terminal
#   magnus-agent-reviewed-extensions  hand the release's signed reviewed-extension list to the
#                           installed agent's own `reviewed-extensions install` (also part of install)
#   magnus-agent-local      installed version and service state
#   magnus-agent-remove     stop and remove what this installation's installer set up here: the
#                           agent, its staged packages and the native account, each only where the
#                           ownership record names this installation (see remove_agent)
#   magnus-agent-secrets    (Magnus host) the node credentials, for another host only
#   magnus-agent-heartbeat  (Magnus host) Magnus's record of a node, read inside its container
#   magnus-agent-identity   this host's node key: its state and fingerprint, never the key
#   magnus-agent-node-credential  (Magnus host) whether Magnus has per-node credentials, a node's
#                           key state, or (mode issue) a one-time enrollment token for a new node
#   magnus-agent-node-summary  (Magnus host) the fleet's node-key readiness: mode, blocker codes, counts
#   magnus-agent-ardent-installations  (Magnus host, or the Studio host for an external Magnus) each
#                           Ardent installation's version and the one its node agent stages; read only
#   magnus-agent-ardent-dependencies  (Magnus host, or the Studio host for an external Magnus) the
#                           agent dependencies Magnus resolved: name, status, source and reason; read only
#   magnus-agent-upgrade-readiness  (Magnus host) before an upgrade to Magnus 3 or 4: the active Magnus,
#                           the NODE_AUTH_MODE of its configuration, what its start-up guard would block,
#                           whether JWT_SECRET is set and which removed settings remain (names only)
# A one-time enrollment token arrives like the credentials, in the request's secret on standard
# input, and reaches the agent's own enroll command on its standard input only.
# With nodeKeysOnly (a release pinning Magnus 3.0.0 or later) no fleet-wide node secret is written:
# a new agent must be enrolled with a token, and an existing agent's secret lines stay as they are.
set -Eeuo pipefail
umask 077
read -r input
action=$(jq -er .action <<< "$input")
request=$(jq -c '.magnusAgent // {}' <<< "$input")
root=$(jq -r '.root // "/opt/magnus-agent"' <<< "$request")
package=$(jq -r '.package.name // "@hivemagnus/magnus-agent"' <<< "$request")
port=$(jq -r '.agentPort // 4100' <<< "$request")
keys_only=$(jq -r '.nodeKeysOnly==true' <<< "$request")
# The installation the controller acts for: the native ownership record names it, so removal
# can prove what this installation created. Requests from older controllers carry none.
installation=$(jq -r '.installation // ""' <<< "$input")
die() { printf 'Magnus agent: %s\n' "$*" >&2; exit 1; }
[[ -z "$installation" || "$installation" =~ ^[a-z][a-z0-9-]{0,47}$ ]] || die 'Invalid installation identity'
[[ "$root" =~ ^/[A-Za-z0-9_./-]+$ && "$root" != *'/../'* && "$root" != / ]] || die 'Invalid agent directory'
[[ "$port" =~ ^[0-9]{2,5}$ ]] || die 'Invalid agent port'
NODESOURCE_FINGERPRINT=6F71F525282841EEDAF851B42F59B5F99B1BE0B4
unit=${MAGNUS_AGENT_UNIT:-/etc/systemd/system/magnus-agent.service}
entry() { printf '%s/node_modules/%s/dist/index.js\n' "$root" "$package"; }
# Node.js satisfies the agent's engines: ^24.22.3 || ^26.13.1.
node_ok() {
  local version major minor patch
  version=$(node --version 2>/dev/null) || return 1
  [[ "$version" =~ ^v([0-9]+)\.([0-9]+)\.([0-9]+)$ ]] || return 1
  major=${BASH_REMATCH[1]} minor=${BASH_REMATCH[2]} patch=${BASH_REMATCH[3]}
  case "$major" in
    24) (( minor > 22 || (minor == 22 && patch >= 3) ));;
    26) (( minor > 13 || (minor == 13 && patch >= 1) ));;
    *) return 1;;
  esac
}
installed_version() {
  local file="$root/node_modules/$package/package.json"
  [[ -f "$file" ]] && jq -r .version "$file" || true
}
service_state() { systemctl is-active magnus-agent 2>/dev/null || true; }
need_root() { [[ $(id -u) == 0 ]] || die 'Installing the agent needs root on this host'; }
# The account the agent's service runs as (User= of its unit; root without one), so a node key
# the agent creates belongs to that account, mode 0600, as when the service creates it.
as_service() {
  local user=''
  [[ ! -f "$unit" ]] || user=$(sed -n 's/^User=//p' "$unit" | tail -n 1)
  if [[ -z "$user" || "$user" == root ]]; then (cd "$root" && env AGENT_INSTALL_DIR="$root" "$@")
  else (cd "$root" && runuser -u "$user" -- env AGENT_INSTALL_DIR="$root" "$@"); fi
}
# The installed agent's own commands: per-node credentials need enroll and identity show.
agent_has_node_credentials() {
  local usage
  [[ -f "$(entry)" ]] || return 1
  usage=$(node "$(entry)" --help 2>/dev/null) || return 1
  [[ "$usage" == *'enroll --token'* && "$usage" == *'identity show'* ]]
}
# Agents 2.10.0 and later read the token with enroll --token-file - (standard input).
agent_reads_token_file() {
  local usage
  usage=$(node "$(entry)" --help 2>/dev/null) || return 1
  [[ "$usage" == *'enroll --token-file'* ]]
}
# This node's key as the agent reports it: state, node id and fingerprint, never the key.
identity_state() {
  if ! agent_has_node_credentials; then jq -nc '{state:"unsupported"}'; return; fi
  as_service node "$(entry)" identity show --json 2>/dev/null | jq -ce '{state,nodeId:(.nodeId // null),keyFingerprint:(.keyFingerprint // null)}' ||
    jq -nc '{state:"unknown",nodeId:null,keyFingerprint:null}'
}
# Compose semantics: the last assignment wins; one pair of quotes is removed.
get() {
  jq -Rrs --arg key "$2" --arg sq "'" 'split("\n")|map(select(startswith($key+"="))|.[($key|length)+1:]|
    if length>1 and ((startswith("\"") and endswith("\"")) or (startswith($sq) and endswith($sq))) then .[1:-1] else . end)|last // empty' "$1"
}

preflight() {
  local node=null listener=free state
  if command -v node >/dev/null 2>&1; then node=$(jq -nc --arg version "$(node --version 2>/dev/null || true)" --argjson ok "$(node_ok && echo true || echo false)" '{version:$version,ok:$ok}'); fi
  state=$(service_state)
  if command -v ss >/dev/null 2>&1 && [[ -n $(ss -H -lnt "sport = :$port" 2>/dev/null) ]]; then
    if [[ "$state" == active ]]; then listener=agent; else listener=occupied; fi
  fi
  jq -n --argjson node "$node" --arg listener "$listener" --arg state "$state" --arg version "$(installed_version)" \
    --argjson jq true --argjson tailscale "$(command -v tailscale >/dev/null 2>&1 && echo true || echo false)" \
    --argjson systemd "$([[ -d /run/systemd/system ]] && echo true || echo false)" --argjson root "$([[ $(id -u) == 0 ]] && echo true || echo false)" \
    --argjson apt "$(command -v apt-get >/dev/null 2>&1 && echo true || echo false)" --arg arch "$(uname -m)" \
    --arg magicDns "$(command -v tailscale >/dev/null 2>&1 && tailscale status --json 2>/dev/null | jq -r 'if ((.CertDomains // [])|length)>0 then .Self.DNSName|sub("\\.$";"") else "" end' || true)" \
    '{node:$node,jq:$jq,tailscale:$tailscale,tailnetName:$magicDns,systemd:$systemd,root:$root,apt:$apt,arch:$arch,port:{state:$listener},service:$state,installedVersion:$version}'
}

# apt-get that waits up to 10 minutes for another package manager, such as the unattended upgrades
# of a freshly booted machine, to release apt's locks. install and remove wait through
# DPkg::Lock::Timeout; update does not honour it, so a held lists lock is retried here.
apt_get() {
  local err rc waited=false deadline=$((SECONDS + 600))
  err=$(mktemp)
  while :; do
    rc=0
    apt-get -o DPkg::Lock::Timeout=600 "$@" 2> "$err" || rc=$?
    if ((rc)) && grep -q 'Could not get lock' "$err" && ((SECONDS < deadline)); then
      [[ "$waited" == true ]] || printf 'Waiting for another package manager to release the apt lock\n' >&2
      waited=true; sleep "${HIVE_APT_LOCK_RETRY_SECONDS:-5}"; continue
    fi
    cat -- "$err" >&2; rm -f -- "$err"; return "$rc"
  done
}

install_node() {
  need_root
  command -v apt-get >/dev/null || die 'Installing Node.js here needs apt; install Node.js 24 yourself'
  local key arch
  export DEBIAN_FRONTEND=noninteractive
  command -v gpg >/dev/null 2>&1 && command -v curl >/dev/null 2>&1 || { apt_get update -qq; apt_get install -y --no-install-recommends gpg curl ca-certificates >/dev/null; }
  key=$(mktemp)
  curl -fsSL --proto '=https' --tlsv1.2 https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key -o "$key"
  # The file becomes the repository's Signed-By keyring: it must hold exactly one primary key,
  # the pinned one, so no extra key in the download can sign packages installed as root.
  [[ $(gpg --show-keys --with-colons "$key" 2>/dev/null | awk -F: '$1=="pub" {primary=1; next} $1=="fpr" && primary {print $10; primary=0}') == "$NODESOURCE_FINGERPRINT" ]] ||
    { rm -f -- "$key"; die "NodeSource's signing key did not match fingerprint $NODESOURCE_FINGERPRINT (exactly one key expected); nothing was added"; }
  install -d -m 0755 /etc/apt/keyrings
  install -m 0644 "$key" /etc/apt/keyrings/nodesource.asc; rm -f -- "$key"
  arch=$(dpkg --print-architecture)
  printf 'Types: deb\nURIs: https://deb.nodesource.com/node_24.x\nSuites: nodistro\nComponents: main\nArchitectures: %s\nSigned-By: /etc/apt/keyrings/nodesource.asc\n' "$arch" > /etc/apt/sources.list.d/nodesource.sources
  chmod 0644 /etc/apt/sources.list.d/nodesource.sources
  apt_get update -qq
  apt_get install -y nodejs >/dev/null
  node_ok || die "Node.js $(node --version 2>/dev/null || echo missing) does not satisfy ^24.22.3 || ^26.13.1"
  jq -nc --arg version "$(node --version)" '{node:$version}'
}

# The verified package tarball: its sha512 must equal the release's pinned integrity.
fetch_package() {
  local work=$1 version integrity file actual
  version=$(jq -er .package.version <<< "$request"); integrity=$(jq -er .package.integrity <<< "$request")
  [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$integrity" =~ ^sha512-[A-Za-z0-9+/]{86}==$ ]] || die 'The release pins no valid agent package'
  (cd "$work" && npm pack --silent --ignore-scripts --registry=https://registry.npmjs.org/ "$package@$version" > "$work/pack.out" 2>"$work/pack.err") || die "npm could not download $package@$version"
  file="$work/$(tail -n 1 "$work/pack.out")"
  [[ -f "$file" && ! -L "$file" ]] || die 'npm did not produce the package tarball'
  actual="sha512-$(openssl dgst -sha512 -binary "$file" | base64 -w0)"
  [[ "$actual" == "$integrity" ]] || die "The $package@$version tarball does not match the integrity this release pins; nothing was installed"
  printf '%s\n' "$file"
}

# The signed tarball must carry a complete standalone shrinkwrap, not only semver ranges.
# Resolve only its locked registry URLs and integrities, and never execute dependency scripts.
install_locked_package() {
  local prefix=$1 tarball=$2 work=$3 member candidate target failure
  candidate="$work/package"
  while IFS= read -r member; do
    [[ "$member" == package/* && "$member" != *'/../'* && "$member" != */.. && "$member" != *'/./'* ]] || die 'Unsafe path in the agent archive'
  done < <(tar -tzf "$tarball")
  tar -tvzf "$tarball" | awk 'substr($0,1,1)!="-" && substr($0,1,1)!="d" {bad=1} END {exit bad}' || die 'The agent archive contains links or special files'
  mkdir -p "$candidate"
  tar --extract --gzip --file "$tarball" --directory "$candidate" --strip-components=1 --no-same-owner --no-same-permissions
  [[ -f "$candidate/npm-shrinkwrap.json" && -f "$candidate/package.json" ]] || die 'The agent package has no locked dependency graph; use a release with npm-shrinkwrap.json'
  jq -e --slurpfile package "$candidate/package.json" --arg name "$package" --arg version "$(jq -r .package.version <<< "$request")" '
    .lockfileVersion==3 and .name==$name and .version==$version and
    $package[0].name==$name and $package[0].version==$version and
    .packages[""].dependencies==$package[0].dependencies and
    (.packages|to_entries|all(.key=="" or
      ((.key|startswith("node_modules/")) and (.value.version|type=="string") and
       (.value.resolved|type=="string" and startswith("https://registry.npmjs.org/")) and
       (.value.integrity|type=="string" and test("^sha512-[A-Za-z0-9+/]{86}==$")) and
       (.value.link // false | not))))' "$candidate/npm-shrinkwrap.json" >/dev/null || die 'The agent shrinkwrap is incomplete or does not match the signed package'
  : > "$work/user.npmrc"; : > "$work/global.npmrc"
  npm ci --prefix "$candidate" --omit=dev --ignore-scripts --no-audit --no-fund --loglevel=error \
    --registry=https://registry.npmjs.org/ --userconfig="$work/user.npmrc" --globalconfig="$work/global.npmrc" --cache="$work/npm-cache" > "$work/install.log" 2>&1 || {
    # npm diagnostics can contain credentials or private registry configuration. Expose only
    # its bounded machine error code, so integrity and transport refusals are distinguishable.
    failure=$(sed -nE 's/^npm (error|ERR!) code ([A-Z][A-Z0-9_]{0,63})$/\2/p' "$work/install.log" | head -n 1)
    die "The locked agent dependencies could not be installed (npm ${failure:-failure}); the previous agent was retained"
  }
  # Check the staged runtime before replacing any installed package or switching current.
  node "$candidate/dist/index.js" check --env-file "$root/.env" >/dev/null 2> "$work/check.log" || die 'The staged agent check failed; the previous agent was retained'
  target="$prefix/node_modules/$package"
  [[ ! -L "$prefix" && ! -L "$prefix/node_modules" && ! -L "$prefix/node_modules/@hivemagnus" && ! -L "$target" ]] || die 'Unsafe agent package destination'
  install -d -m 0755 "$prefix/node_modules/@hivemagnus"
  [[ ! -e "$target" ]] || mv -T -- "$target" "$work/previous-package"
  mv -T -- "$candidate" "$target"
}

write_environment() {
  local environment="$root/.env" temporary secret_source control fqdn certificate key renewal reconciliation='' staged_path='' supervisor='' terminal_user='' owned
  control=$(jq -er .controlApiUrl <<< "$request"); fqdn=$(jq -er .hostFqdn <<< "$request")
  certificate=$(jq -er .certificate.certificate <<< "$request"); key=$(jq -er .certificate.key <<< "$request")
  renewal=$(jq -r '.certificate.renewal // ""' <<< "$request")
  [[ "$control" =~ ^https://[A-Za-z0-9.-]+:[0-9]+$ && "$fqdn" =~ ^[A-Za-z0-9.-]+$ ]] || die 'Invalid control API URL or host name'
  temporary=$(mktemp "$root/.env.XXXXXX")
  if [[ -f "$environment" ]]; then staged_path=$(get "$environment" ARDENT_STAGED_PACKAGE); fi
  if [[ -f "$environment" ]]; then supervisor=$(get "$environment" MAGNUS_EXECUTION_SUPERVISOR_ENABLED); fi
  supervisor=${supervisor:-true}
  if jq -e '.enableSupervisor==true' <<< "$request" >/dev/null; then supervisor=true; fi
  terminal_user=$(jq -r '.terminalUser // ""' <<< "$request")
  if [[ -z "$terminal_user" && -f "$environment" ]]; then terminal_user=$(get "$environment" MAGNUS_AGENT_MANAGED_TERMINAL_USER); fi
  if [[ "$supervisor" != true ]]; then terminal_user=''; fi
  if [[ -n "$terminal_user" ]]; then
    [[ "$terminal_user" =~ ^[a-z_][a-z0-9_-]{0,31}$ && $(id -u "$terminal_user") != 0 && $(id -G "$terminal_user" | wc -w) == 1 ]] || die 'Managed terminal needs a dedicated non-root account without supplementary groups'
  fi
  if [[ -z "$staged_path" || "$staged_path" == "$root-artifacts/"* ]]; then staged_path=${native_stage_path:-$staged_path}; fi
  {
    # Retain operator settings for native runtimes when repairing or upgrading the host agent.
    # Only the connection, credentials and certificate settings below are installer-owned. With
    # node keys only, the fleet-wide secrets are no longer installer-owned: lines an existing agent
    # has stay exactly as they are (its records MACed with them must stay readable).
    owned='CONTROL_API_URL|HOST_FQDN|NODE_ENV|MAGNUS_AGENT_PRIVILEGED|NODE_MANAGER_PORT|TLS_CERT_PATH|TLS_KEY_PATH|LOG_LEVEL|MAGNUS_AGENT_TLS_RENEWAL|NODE_MANAGER_SECRET|RESULT_SIGNING_SECRET|COMMAND_RECONCILIATION_SECRET|ARDENT_OWNER_USER|ARDENT_STAGED_PACKAGE|MAGNUS_EXECUTION_SUPERVISOR_ENABLED|MAGNUS_AGENT_MANAGED_TERMINAL_USER'
    [[ "$keys_only" != true ]] || owned='CONTROL_API_URL|HOST_FQDN|NODE_ENV|MAGNUS_AGENT_PRIVILEGED|NODE_MANAGER_PORT|TLS_CERT_PATH|TLS_KEY_PATH|LOG_LEVEL|MAGNUS_AGENT_TLS_RENEWAL|ARDENT_OWNER_USER|ARDENT_STAGED_PACKAGE|MAGNUS_EXECUTION_SUPERVISOR_ENABLED|MAGNUS_AGENT_MANAGED_TERMINAL_USER'
    if [[ -f "$environment" ]]; then
      awk -v owned="^($owned)=" '$0 !~ owned' "$environment"
    fi
    printf 'ARDENT_OWNER_USER=%s\n' "$native_owner"
    printf 'MAGNUS_EXECUTION_SUPERVISOR_ENABLED=%s\n' "$supervisor"
    [[ -z "$terminal_user" ]] || printf 'MAGNUS_AGENT_MANAGED_TERMINAL_USER=%s\n' "$terminal_user"
    [[ -z "$staged_path" ]] || printf 'ARDENT_STAGED_PACKAGE=%s\n' "$staged_path"
    printf 'CONTROL_API_URL=%s\nHOST_FQDN=%s\nNODE_ENV=production\nMAGNUS_AGENT_PRIVILEGED=true\nNODE_MANAGER_PORT=%s\n' "$control" "$fqdn" "$port"
    printf 'TLS_CERT_PATH=%s\nTLS_KEY_PATH=%s\nLOG_LEVEL=info\n' "$certificate" "$key"
    [[ "$renewal" != tailscale ]] || printf 'MAGNUS_AGENT_TLS_RENEWAL=tailscale\n'
    # The credentials: from the Magnus host's configuration on that host, or from the request.
    # Before Magnus 3.0.0 they are written for agents enrolled with a node key too: mixed fleets
    # need them. With node keys only none is written, whatever the request carries.
    secret_source=$(jq -r '.magnusEnvironment // ""' <<< "$request")
    if [[ "$keys_only" == true ]]; then :
    elif [[ -n "$secret_source" ]]; then
      [[ -f "$secret_source" && ! -L "$secret_source" ]] || die 'The Magnus configuration is missing on this host'
      printf 'NODE_MANAGER_SECRET=%s\nRESULT_SIGNING_SECRET=%s\n' "$(get "$secret_source" NODE_MANAGER_SECRET)" "$(get "$secret_source" RESULT_SIGNING_SECRET)"
      reconciliation=$(get "$secret_source" COMMAND_RECONCILIATION_SECRET)
    else
      printf 'NODE_MANAGER_SECRET=%s\nRESULT_SIGNING_SECRET=%s\n' "$(jq -r '.secret.NODE_MANAGER_SECRET // ""' <<< "$input")" "$(jq -r '.secret.RESULT_SIGNING_SECRET // ""' <<< "$input")"
      reconciliation=$(jq -r '.secret.COMMAND_RECONCILIATION_SECRET // ""' <<< "$input")
    fi
    # The server's reconciliation key, when it has one: the same value on the server and every agent.
    [[ -z "$reconciliation" ]] || printf 'COMMAND_RECONCILIATION_SECRET=%s\n' "$reconciliation"
  } > "$temporary"
  [[ "$keys_only" == true ]] || { grep -qE '^NODE_MANAGER_SECRET=.{32,}$' "$temporary" && grep -qE '^RESULT_SIGNING_SECRET=.{32,}$' "$temporary"; } || { rm -f -- "$temporary"; die 'The Magnus node credentials are missing'; }
  [[ -z "$reconciliation" || ${#reconciliation} -ge 32 ]] || { rm -f -- "$temporary"; die 'COMMAND_RECONCILIATION_SECRET on the Magnus host is shorter than 32 characters'; }
  chmod 600 "$temporary"
  if [[ -f "$environment" ]] && cmp -s "$temporary" "$environment"; then rm -f -- "$temporary"; return 1; fi
  mv -T -- "$temporary" "$environment"
}

# The signed agent package's shrinkwrap pins its Ardent dependency. Stage those exact
# public bytes for the browser's Install package action, without installing a runtime.
stage_ardent_package() {
  local lock="$root/node_modules/$package/npm-shrinkwrap.json" version integrity base work archive actual target digest
  version=$(jq -r '.packages["node_modules/@hivemagnus/ardent"].version // empty' "$lock")
  [[ -n "$version" ]] || return 0
  integrity=$(jq -er '.packages["node_modules/@hivemagnus/ardent"].integrity' "$lock")
  [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$integrity" =~ ^sha512-[A-Za-z0-9+/]{86}==$ ]] || die 'The signed agent has no valid Ardent dependency pin'
  base="$root-artifacts"
  [[ ! -L "$base" ]] || die 'Native package staging cannot be a symlink'
  install -d -m 0755 "$base"
  # Integrity identifies the immutable directory, even if a registry tag were replaced.
  target="$base/$version-$(printf '%s' "$integrity" | sha256sum | cut -c1-16)"
  if [[ -e "$target" || -L "$target" ]]; then
    [[ -d "$target" && ! -L "$target" && -f "$target/ardent-package.tgz" && ! -L "$target/ardent-package.tgz" ]] || die 'Unsafe native package staging directory'
    actual="sha512-$(openssl dgst -sha512 -binary "$target/ardent-package.tgz" | base64 -w0)"
    [[ "$actual" == "$integrity" ]] || die 'The staged Ardent package changed; preserve and review it before retrying'
  else
    work=$(mktemp -d "$base/.stage-XXXXXX")
    if ! (cd "$work" && npm pack --silent --ignore-scripts --registry=https://registry.npmjs.org/ "@hivemagnus/ardent@$version" > pack.out 2> pack.err); then rm -rf -- "$work"; die 'Could not stage the pinned Ardent package'; fi
    archive="$work/$(tail -n 1 "$work/pack.out")"
    [[ -f "$archive" && ! -L "$archive" ]] || { rm -rf -- "$work"; die 'npm did not return an Ardent archive'; }
    actual="sha512-$(openssl dgst -sha512 -binary "$archive" | base64 -w0)"
    [[ "$actual" == "$integrity" ]] || { rm -rf -- "$work"; die 'Ardent archive differs from the signed agent dependency; nothing was staged'; }
    mv -- "$archive" "$work/ardent-package.tgz"
    digest=$(sha256sum "$work/ardent-package.tgz" | cut -d ' ' -f1)
    jq -nc --arg version "$version" --arg sha256 "$digest" '{name:"@hivemagnus/ardent",version:$version,sha256:$sha256}' > "$work/ardent-package.json"
    jq -nc --arg archive "$digest" --arg sidecar "$(sha256sum "$work/ardent-package.json" | cut -d ' ' -f1)" \
      '{component:"agent",files:[{path:"ardent-package.tgz",sha256:$archive},{path:"ardent-package.json",sha256:$sidecar}]}' > "$work/component-manifest.json"
    rm -- "$work/pack.out" "$work/pack.err"
    chmod 0755 "$work"; chmod 0644 "$work/ardent-package.tgz" "$work/ardent-package.json" "$work/component-manifest.json"
    mv -T -- "$work" "$target"
  fi
  native_stage_path="$target/ardent-package.tgz"
}

# Native profiles run as an unprivileged account, never as the root management daemon.
# Existing explicit ownership is retained. A new account is installation-owned and marked,
# so a same-named unrelated account cannot silently become the runtime owner. The record names
# the installation that created the account, and (agentRoot) the agent directory it created, so
# removal deletes exactly those and nothing a fleet tool or another installation set up.
prepare_native_owner() {
  # Keep the ownership record beside the agent directory: removing the management
  # daemon must not orphan the account that still owns native profiles.
  local environment="$root/.env" marker="$root.native-owner.json" home uid recorded_uid recorded temporary
  [[ ! -L "$environment" && ! -L "$marker" ]] || die 'Native owner configuration cannot be a symlink'
  native_owner=''
  if [[ -f "$environment" ]]; then
    native_owner=$(get "$environment" ARDENT_OWNER_USER)
    [[ -n "$native_owner" ]] || native_owner=$(get "$environment" HERMES_USER)
  fi
  if [[ -z "$native_owner" && -f "$marker" ]]; then
    native_owner=$(jq -er .username "$marker")
    # An account another installation created stays that installation's.
    recorded=$(jq -r '.installation // ""' "$marker")
    [[ -z "$recorded" || -z "$installation" || "$recorded" == "$installation" ]] ||
      die "The $native_owner account on this host belongs to Hive installation $recorded ($marker); uninstall that installation first, or set ARDENT_OWNER_USER explicitly"
  fi
  if [[ -z "$native_owner" ]]; then
    native_owner=hive-agent
    if id "$native_owner" >/dev/null 2>&1; then die 'The hive-agent account already exists without an ownership record; set ARDENT_OWNER_USER explicitly before installing'; fi
    (set -o noclobber; jq -nc --arg username "$native_owner" --arg installation "$installation" \
      '{schema:1,username:$username,phase:"preparing"}+(if $installation!="" then {installation:$installation} else {} end)' > "$marker")
    chmod 600 "$marker"
    sync -f "$marker"
  fi
  [[ "$native_owner" =~ ^[a-z_][a-z0-9_-]*[$]?$ ]] || die 'Invalid native runtime owner'
  if ! id "$native_owner" >/dev/null 2>&1; then
    [[ -f "$marker" ]] && jq -e --arg name "$native_owner" '.username==$name and .phase=="preparing"' "$marker" >/dev/null ||
      die "The native owner account $native_owner is missing. If an earlier uninstall left its ownership record $marker, review and remove it (deployment/README.md#uninstalling) before installing"
    useradd --create-home --user-group --shell /bin/bash --comment 'Hive agent runtimes' "$native_owner"
  fi
  uid=$(id -u "$native_owner")
  [[ "$uid" != 0 ]] || die 'Native agent profiles must have a non-root owner'
  home=$(getent passwd "$native_owner" | cut -d: -f6)
  [[ "$home" == /* && "$home" != / && -d "$home" && ! -L "$home" ]] || die 'Native runtime owner needs a regular home directory'
  if [[ -f "$marker" && $(jq -r .username "$marker") == "$native_owner" ]]; then
    recorded_uid=$(jq -r '.uid // empty' "$marker")
    [[ -z "$recorded_uid" || "$recorded_uid" == "$uid" ]] || die 'The native owner UID changed; review account ownership before retrying'
    [[ $(id -nG "$native_owner") == "$native_owner" ]] || die 'The dedicated native account has additional groups; review its privileges before retrying'
    if [[ -z "$recorded_uid" ]]; then
      temporary=$(mktemp "$marker.XXXXXX")
      jq --argjson uid "$uid" --arg home "$home" '.phase="complete" | .uid=$uid | if has("installation") then .home=$home else . end' "$marker" > "$temporary"
      sync -f "$temporary"; mv -T -- "$temporary" "$marker"
    fi
  fi
  loginctl enable-linger "$native_owner"
  systemctl start "user@$uid.service"
}

# Only an agent directory the installer itself makes is recorded as this installation's. A
# directory that already exists stays the operator's, empty or not, whatever it holds: removal
# must never delete files the installer did not put there. The creation note beside it
# (ROOT.hive-creating.json) names the installation and, once made, the directory's device, inode
# and creation time; it is dropped once the ownership record claims the directory. A rerun after
# an interrupted install (which may already have put the listener certificate in it) trusts the
# note only for that very directory, not for one made again in its place.
creation_note="$root.hive-creating.json"
# A directory's identity: its device and inode, and its creation (birth) time. A file system
# reuses the inode of a deleted directory for the next one made, often at once, so the inode
# alone does not tell the directory created from one made again after it was deleted. The birth
# time, to the nanosecond, does; it is empty where the file system does not record it.
directory_inode() { stat -c %d:%i -- "$1"; }
directory_birth() {
  local birth
  birth=$(stat -c %.9W -- "$1" 2>/dev/null) || birth=''
  [[ "$birth" =~ ^[1-9][0-9]*\.[0-9]{9}$ ]] || birth=''
  printf '%s' "$birth"
}
agent_root_is_ours_to_create() {
  [[ -n "$installation" && ! -L "$creation_note" ]] || return 1
  if [[ ! -e "$root" && ! -L "$root" ]]; then return 0; fi
  [[ -d "$root" && ! -L "$root" && -f "$creation_note" && -O "$creation_note" ]] &&
    jq -e --arg id "$installation" --arg root "$root" --arg inode "$(directory_inode "$root")" --arg birth "$(directory_birth "$root")" \
      '.installation==$id and .root==$root and .inode==$inode and (.birth // "")==$birth' "$creation_note" >/dev/null 2>&1
}
write_creation_note() { # [INODE BIRTH]
  local temporary
  install -d -m 0755 "$(dirname -- "$root")"
  temporary=$(mktemp "$creation_note.XXXXXX")
  jq -n --arg id "$installation" --arg root "$root" --arg inode "${1:-}" --arg birth "${2:-}" \
    '{schema:1,installation:$id,root:$root}+(if $inode!="" then {inode:$inode,birth:$birth} else {} end)' > "$temporary"
  sync -f "$temporary"; mv -T -- "$temporary" "$creation_note"
}
# agentRootCreated marks a claim made under that rule; a record that names agentRoot without it
# comes from a release that also claimed directories it found, so removal does not trust it. The
# claim also records the directory's device and inode (agentRootInode) and its birth time
# (agentRootBirth, empty where the file system keeps none): removal deletes only that very
# directory, never one made again at the same path after the install, even on a reused inode.
claim_agent_root() {
  local marker="$root.native-owner.json" temporary
  [[ -n "$installation" && -f "$marker" && ! -L "$marker" && -d "$root" && ! -L "$root" ]] || return 0
  jq -e --arg id "$installation" --arg name "$native_owner" '.installation==$id and .username==$name' "$marker" >/dev/null || return 0
  temporary=$(mktemp "$marker.XXXXXX")
  jq --arg root "$root" --arg inode "$(directory_inode "$root")" --arg birth "$(directory_birth "$root")" \
    '.agentRoot=$root | .agentRootCreated=true | .agentRootInode=$inode | .agentRootBirth=$birth | del(.agentRemovedAt)' "$marker" > "$temporary"
  sync -f "$temporary"; mv -T -- "$temporary" "$marker"
}

prepare_certificate() {
  local certificate key fqdn
  certificate=$(jq -er .certificate.certificate <<< "$request"); key=$(jq -er .certificate.key <<< "$request"); fqdn=$(jq -er .hostFqdn <<< "$request")
  if [[ $(jq -r '.certificate.renewal // ""' <<< "$request") == tailscale ]]; then
    command -v tailscale >/dev/null || die 'tailscale is needed to issue this host certificate'
    install -d -m 0700 "$(dirname -- "$certificate")"
    if [[ ! -f "$certificate" ]] || ! openssl x509 -in "$certificate" -noout -checkend 86400 >/dev/null 2>&1; then
      tailscale cert --cert-file "$certificate" --key-file "$key" "$fqdn" >/dev/null 2>&1 || die "tailscale cert failed for $fqdn"
      chmod 600 "$key"; chmod 644 "$certificate"
    fi
  fi
  [[ -f "$certificate" && -f "$key" ]] || die 'The agent certificate or key is missing'
  openssl verify -partial_chain -no_check_time -trusted "$certificate" -verify_hostname "$fqdn" "$certificate" >/dev/null 2>&1 || die "The agent certificate is not valid for $fqdn"
}

install_agent() {
  need_root
  node_ok || die "Node.js $(node --version 2>/dev/null || echo 'is missing and') does not satisfy ^24.22.3 || ^26.13.1"
  local wanted current work tarball changed=false fresh=false enroll=false
  wanted=$(jq -er .package.version <<< "$request")
  if jq -e '.nodeCredentials=="token"' <<< "$request" >/dev/null; then
    jq -e '.secret.enrollmentToken|type=="string" and test("^mne_[A-Za-z0-9_-]{43}$")' <<< "$input" >/dev/null || die 'The one-time enrollment token is missing or malformed; nothing was changed'
    enroll=true
  fi
  # Node keys only: an agent without a key can join only by token enrollment, and gets no shared secret.
  if [[ "$keys_only" == true && "$enroll" != true && ! -f "$root/identity/node.key" ]]; then
    die 'The Magnus of this release accepts node keys only: an agent without a node key needs a one-time enrollment token, and none was given; nothing was changed'
  fi
  [[ ! -L "$root" ]] || die 'The agent directory cannot be a symlink'
  [[ ! -L "$creation_note" ]] || die 'The agent creation note cannot be a symlink'
  local created=false
  if agent_root_is_ours_to_create; then
    created=true
    # Noted before the directory exists, then pinned to the directory made.
    [[ -e "$root" ]] || write_creation_note
    install -d -m 0700 "$root"
    write_creation_note "$(directory_inode "$root")" "$(directory_birth "$root")"
  fi
  install -d -m 0700 "$root"
  prepare_certificate
  prepare_native_owner
  # Recorded before anything is installed in it, so even an interrupted install can be removed.
  if [[ "$created" == true ]]; then claim_agent_root; rm -f -- "$creation_note"; fi
  if write_environment; then changed=true; fi
  current=$(installed_version)
  if [[ "$current" != "$wanted" ]]; then
    work=$(mktemp -d)
    trap 'rm -rf -- "${work:-}"' EXIT
    tarball=$(fetch_package "$work") || { rm -rf -- "$work"; exit 1; }
    if [[ -L "$root/current" ]]; then
      # An upgrade in the agent's own versioned layout, as its self-upgrade does it.
      install -d -m 0755 "$root/versions/$wanted"
      install_locked_package "$root/versions/$wanted" "$tarball" "$work"
      ln -sfn "versions/$wanted" "$root/current.new" && mv -T -- "$root/current.new" "$root/current"
    else
      install_locked_package "$root" "$tarball" "$work"
      fresh=true
    fi
    rm -rf -- "$work"
    changed=true
  fi
  stage_ardent_package
  if write_environment; then changed=true; fi
  node "$(entry)" check --env-file "$root/.env" >/dev/null 2>"$root/check.log" || { cat -- "$root/check.log" >&2; die 'magnus-agent check failed; the service was not started'; }
  # A new node gets its own key before its service first starts, so its first heartbeat is
  # signed and it never binds a key by the automatic upgrade of existing nodes.
  if [[ "$enroll" == true ]]; then enroll_node; fi
  if [[ "$fresh" == true || ! -f "$unit" ]]; then
    # The agent's own service setup: versioned layout, upgrade launcher and unit.
    AGENT_INSTALL_DIR=$root node "$(entry)" install-service --dir "$root" --unit "$unit" >/dev/null
  fi
  # After the service setup, so the list belongs to the account the agent runs as.
  install_reviewed_extensions
  systemctl daemon-reload
  systemctl enable magnus-agent >/dev/null 2>&1
  if [[ "$changed" == true || $(service_state) != active ]]; then systemctl restart magnus-agent; fi
  jq -nc --arg version "$(installed_version)" --arg state "$(service_state)" --argjson changed "$changed" --argjson credential "$(identity_state)" --argjson reviewed "$reviewed_extensions_result" \
    '{version:$version,service:$state,changed:$changed,nodeCredential:$credential}+(if $reviewed!=null then {reviewedExtensions:$reviewed} else {} end)'
}

# The release's signed reviewed-extension list (reviewedExtensions in the request: version, sha256
# and the list and its detached signature, base64) goes to the installed agent's own
# `magnus-agent reviewed-extensions install --file F --signature S`. That command needs root (it
# writes the agent's root-owned reviewed-extension state), so it runs as root from this already-root
# helper, whatever account the agent's service uses; the service's account and environment are not
# changed. The agent verifies the signature with the publisher key it pins and refuses a lower list version
# than its own, so nothing here decides what the agent trusts; this only checks the bytes arrived
# intact. An agent without that command (an older Magnus) is skipped: it keeps its built-in list.
# Sets reviewed_extensions_result to {state:installed|skipped|refused,version,agentVersion,message}.
reviewed_extensions_result=null
install_reviewed_extensions() {
  local version usage work state message
  jq -e '.reviewedExtensions|type=="object"' <<< "$request" >/dev/null || return 0
  version=$(jq -er '.reviewedExtensions|select((.version|type=="number") and (.sha256|test("^[a-f0-9]{64}$")) and (.list|type=="string") and (.signature|type=="string"))|.version' <<< "$request") ||
    die 'Invalid reviewed-extension list request'
  [[ -f "$(entry)" ]] || die 'No Magnus agent is installed here; hive.sh magnus-agent install installs it with the list'
  usage=$(node "$(entry)" --help 2>/dev/null) || usage=''
  if [[ "$usage" != *'reviewed-extensions install'* ]]; then
    reviewed_extensions_result=$(jq -nc --argjson version "$version" --arg agent "$(installed_version)" '{state:"skipped",version:$version,agentVersion:$agent}')
    return 0
  fi
  work=$(mktemp -d)
  jq -r .reviewedExtensions.list <<< "$request" | base64 -d > "$work/reviewed-extensions.json" 2>/dev/null &&
    jq -r .reviewedExtensions.signature <<< "$request" | base64 -d > "$work/reviewed-extensions.json.sig" 2>/dev/null &&
    [[ $(sha256sum "$work/reviewed-extensions.json" | cut -d' ' -f1) == $(jq -r .reviewedExtensions.sha256 <<< "$request") ]] ||
    { rm -rf -- "$work"; die 'The reviewed-extension list changed in transit; nothing was installed'; }
  chmod 0644 "$work/reviewed-extensions.json" "$work/reviewed-extensions.json.sig"
  if (cd "$root" && env AGENT_INSTALL_DIR="$root" node "$(entry)" reviewed-extensions install --file "$work/reviewed-extensions.json" --signature "$work/reviewed-extensions.json.sig") > "$work/log" 2>&1; then
    state=installed
  else
    state=refused
  fi
  message=$(tail -n 3 -- "$work/log" | tr '\n' ' ' | cut -c1-300)
  rm -rf -- "$work"
  reviewed_extensions_result=$(jq -nc --arg state "$state" --argjson version "$version" --arg agent "$(installed_version)" --arg message "$message" \
    '{state:$state,version:$version,agentVersion:$agent}+(if $message!="" then {message:$message} else {} end)')
}

# The agent's own enroll command, run as its service account, with the token on standard input
# only: `magnus-agent enroll --token-file -` where the agent has it (2.10.0 and later). For an agent
# with only `enroll --token`, whose command line would expose the token in the process table, a
# small wrapper reads the token from standard input and hands it to the agent's command in memory.
# No process has the token as an argument.
ENROLL_WRAPPER='import { readFileSync } from "node:fs";
import { pathToFileURL } from "node:url";
const entry = process.env.HIVE_AGENT_ENTRY;
const token = readFileSync(0, "utf8").trim();
process.argv = [process.argv[0], entry, "enroll", "--token", token];
await import(pathToFileURL(entry).href);'
enroll_node() {
  local log="$root/enroll.log"
  if ! agent_has_node_credentials; then
    [[ "$keys_only" != true ]] || die 'This agent version cannot enroll with a token, and the Magnus of this release accepts node keys only; the service was not started'
    printf 'This agent version cannot enroll with a token; it keeps the shared node secret.\n' >&2
    return 0
  fi
  local -a enroll_command=(env HIVE_AGENT_ENTRY="$(entry)" node --input-type=module -e "$ENROLL_WRAPPER")
  if agent_reads_token_file; then enroll_command=(node "$(entry)" enroll --token-file -); fi
  if ! jq -j '.secret.enrollmentToken' <<< "$input" | as_service "${enroll_command[@]}" > "$log" 2>&1; then
    cat -- "$log" >&2; rm -f -- "$log"
    die 'Enrollment with the one-time token failed; the service was not started. Rerun the install to issue a new token'
  fi
  rm -f -- "$log"
}

identity() {
  need_root
  local unit_present=false
  [[ ! -f "$unit" ]] || unit_present=true
  local state='{"state":"none","nodeId":null,"keyFingerprint":null}'
  if agent_has_node_credentials; then state=$(identity_state)
  elif [[ -e "$root/identity/node.key" ]]; then state='{"state":"unknown","nodeId":null,"keyFingerprint":null}'; fi
  jq -nc --arg version "$(installed_version)" --argjson unit "$unit_present" --argjson identity "$state" '{installedVersion:$version,unit:$unit,identity:$identity}'
}

host_key() {
  local file=${MAGNUS_AGENT_HOST_KEY:-/etc/ssh/ssh_host_ed25519_key.pub}
  [[ -f "$file" ]] || die 'This host has no ed25519 SSH host key'
  ssh-keygen -lf "$file" | awk '{print $2}' | jq -Rc '{fingerprint:.}'
}

# The agent's Magnus command units. Its execution supervisor runs each Magnus command in a transient
# unit, magnus-exec-HASH.service, whose worker runs from ROOT/.magnus/execution-supervisor/HASH and
# which stays loaded after the command ends (RemainAfterExit). A new agent's enrollment drain counts
# every loaded magnus-exec unit it does not own as unfinished work, and holds the enrollment
# (DRAIN_EVIDENCE_UNAVAILABLE supervisor-unverified). So the agent's removal stops and unloads its
# own units: only one whose name, description and worker path are this agent's. Any other unit,
# such as one of another agent on this host, is left as it is and reported.
command_units() { # Prints "ours NAME" or "other NAME" for each loaded magnus-exec unit; fails when systemctl cannot say.
  local supervisor listing name rest hash properties description start
  # The agent resolves its directory (Node's path.resolve: no ., .. or repeated slashes, symbolic
  # links kept), so its units name that path.
  supervisor="$(realpath -m -s -- "$root")/.magnus/execution-supervisor"
  # A listing systemctl could not give is not an empty one: it fails, so removal stops.
  listing=$(systemctl list-units --all --plain --no-legend --no-pager 'magnus-exec-*.service' 2>/dev/null) || return 1
  while read -r name rest; do
    [[ "$name" == magnus-exec-*.service ]] || continue
    if [[ "$name" =~ ^magnus-exec-([0-9a-f]{64})\.service$ ]]; then
      hash=${BASH_REMATCH[1]}
      properties=$(systemctl show --property=Description --property=ExecStart -- "$name" 2>/dev/null) || return 1
      description=$(sed -n 's/^Description=//p' <<< "$properties")
      start=$(sed -n 's/^ExecStart=//p' <<< "$properties")
      if [[ "$description" == 'Magnus execution '* && "$start" == *"argv[]="*" $supervisor/$hash/execution-supervisor-worker.js $supervisor/$hash ;"* ]]; then
        printf 'ours %s\n' "$name"; continue
      fi
    fi
    printf 'other %s\n' "$name"
  done <<< "$listing"
}
# Stops and unloads this agent's command units. When systemctl cannot list them, or one of them is
# still loaded afterwards, the removal stops before anything is deleted (removal_held): deleting the
# agent directory and the ownership record would leave no proof to retry it with.
stop_command_units() {
  local kind name listing stopped=0 others=0
  local -a left=()
  listing=$(command_units) || removal_held 'systemctl could not list the Magnus command units (magnus-exec-*.service) on this host, so Hive cannot tell whether any of this agent'"'"'s still run' \
    "Check them with systemctl list-units --all 'magnus-exec-*.service', stop this agent's, then repeat the removal."
  while read -r kind name; do
    [[ -n "$kind" ]] || continue
    if [[ "$kind" == ours ]]; then
      systemctl stop -- "$name" >/dev/null 2>&1 || true
      # A command that failed leaves its unit loaded as failed until this.
      systemctl reset-failed -- "$name" >/dev/null 2>&1 || true
      stopped=$((stopped + 1))
    else others=$((others + 1)); fi
  done <<< "$listing"
  listing=$(command_units) || removal_held "systemctl could not list the Magnus command units again after Hive stopped $stopped of this agent's, so Hive cannot tell whether they stopped" \
    "Check them with systemctl list-units --all 'magnus-exec-*.service', stop this agent's, then repeat the removal."
  while read -r kind name; do [[ "$kind" != ours ]] || left+=("$name"); done <<< "$listing"
  ((${#left[@]} == 0)) || removal_held "${#left[@]} Magnus command units of this agent are still loaded after systemctl stop and reset-failed (${left[*]})" \
    "Stop them (systemctl stop ${left[*]}; systemctl reset-failed ${left[*]}), then repeat the removal."
  ((stopped == 0)) || removed_item "$stopped Magnus command units of this agent (magnus-exec-*.service)"
  if ((others)); then
    kept_item other-command-units "$others other loaded Magnus command units (magnus-exec-*.service)" "their worker does not run from this agent's directory $root, so they are not this agent's"
  fi
}
# Stops the removal before anything is deleted, with exit status 75: the controller then knows the
# same command can repeat it, because the agent directory, its unit and the ownership record stay.
removal_held() { # PROBLEM HOW
  printf 'Magnus agent: %s; nothing was deleted. The agent service is stopped; its unit, %s and the ownership record %s were kept, so the removal can be repeated. %s\n' \
    "$1" "$root" "$root.native-owner.json" "$2" >&2
  exit 75
}

# Removes what this installation's installer set up on this host, and nothing else. The ownership
# record beside the agent directory (ROOT.native-owner.json) must name this installation:
# - the agent (its service, unit and directory) and its staged Ardent packages (ROOT-artifacts)
#   go when the record says this installation created that directory (agentRoot);
# - the native account and its home go when the record says this installation created the
#   account, its UID, home and groups are still the recorded ones, no other agent on this host
#   names it, no agent stays behind using it, and it holds no Ardent profile, unless the request
#   deletes profiles (deleteProfiles: uninstall --purge --delete-agent-profiles, after the typed
#   installation name);
# - the record goes once nothing it describes is left.
# A fleet agent installed by other tooling (no record), a record from a release before
# installation records, or one naming another installation keeps everything. Each item kept is
# reported with its reason; the output is one JSON document {removed:[...], kept:[...]}.
remove_agent() {
  need_root
  local marker="$root.native-owner.json" artifacts="$root-artifacts" record='' owned=false agent=false present=false why='' root_inode='' root_birth=''
  local owner='' uid='' home='' profile_root='' profiles=0 account=keep account_reason='' delete_profiles entry other name
  local -a removed=() kept=()
  delete_profiles=$(jq -r '.deleteProfiles==true' <<< "$request")
  removed_item() { removed+=("$(jq -nc --arg what "$1" '$what')"); }
  kept_item() { kept+=("$(jq -nc --arg code "$1" --arg what "$2" --arg reason "$3" '{code:$code,what:$what,reason:$reason}')"); }
  [[ ! -L "$root" && ! -L "$marker" && ! -L "$artifacts" ]] || die 'The agent directory, its ownership record or its staged packages is a symbolic link; nothing was removed'
  if [[ -e "$marker" ]]; then
    [[ -f "$marker" && -O "$marker" ]] && record=$(jq -ce 'select(.schema==1 and (.username|type=="string"))' "$marker" 2>/dev/null) ||
      die "The ownership record $marker is unreadable or not root's; nothing was removed"
  fi
  if [[ -n "$record" && -n "$installation" ]] && jq -e --arg id "$installation" '.installation==$id' <<< "$record" >/dev/null; then owned=true; fi
  # The directory must be the very one the claim recorded (device, inode and, where the claim
  # recorded one, birth time), not a replacement.
  if [[ -e "$root" ]]; then root_inode=$(directory_inode "$root"); root_birth=$(directory_birth "$root"); fi
  if [[ "$owned" == true ]] && jq -e --arg root "$root" --arg inode "$root_inode" --arg birth "$root_birth" \
    '.agentRoot==$root and .agentRootCreated==true and (.agentRootInode|type=="string")
      and ($inode=="" or (.agentRootInode==$inode and ((.agentRootBirth // "")=="" or .agentRootBirth==$birth)))' <<< "$record" >/dev/null; then agent=true; fi
  if [[ -z "$record" ]]; then why="no ownership record $marker shows that the Hive installer set it up"
  elif [[ "$owned" != true ]] && jq -e 'has("installation")' <<< "$record" >/dev/null; then why="the ownership record $marker names Hive installation $(jq -r .installation <<< "$record"), not ${installation:-this one}"
  elif [[ "$owned" != true ]]; then why="the ownership record $marker names no installation (an earlier release wrote it), so Hive cannot prove which installation created it"
  elif jq -e --arg root "$root" '.agentRoot==$root and .agentRootCreated!=true' <<< "$record" >/dev/null; then
    why="the ownership record $marker comes from a Hive release (3.15.2 or earlier) that could also claim a directory that already held files, so Hive cannot prove it created $root; check what is in it and remove it by hand"
  elif jq -e --arg root "$root" '.agentRoot==$root and (.agentRootInode|type!="string")' <<< "$record" >/dev/null; then
    why="the ownership record $marker does not record which directory (device and inode) this installation created at $root; check what is in it and remove it by hand"
  elif jq -e --arg root "$root" '.agentRoot==$root' <<< "$record" >/dev/null; then
    why="$root is not the directory this installation created (its device, inode or creation time is not the one $marker recorded), so it was replaced after the install; check what is in it and remove it by hand"
  else why="the ownership record $marker does not show that this installation created $root"; fi
  [[ -e "$root" || -f "$unit" ]] && present=true
  # The service must be the one the installer set up for this directory.
  if [[ "$agent" == true && -f "$unit" ]] && ! grep -qxF -- "WorkingDirectory=$root" "$unit"; then
    agent=false; why="the unit $unit runs another agent directory"
  fi

  # Decide everything before changing anything. The account's profiles are counted from the
  # agent's own settings, read before its directory goes.
  if [[ "$owned" == true ]]; then
    owner=$(jq -r .username <<< "$record")
    [[ "$owner" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || die 'Invalid native owner in the ownership record; nothing was removed'
    if ! id "$owner" >/dev/null 2>&1; then account=absent
    else
      uid=$(id -u "$owner"); home=$(getent passwd "$owner" | cut -d: -f6)
      if [[ "$present" == true && "$agent" != true ]]; then account_reason="the Magnus agent at $root, which this installation did not create, still uses it"
      elif [[ "$uid" == 0 || "$uid" != "$(jq -r '.uid // ""' <<< "$record")" ]]; then account_reason="its UID is not the recorded $(jq -r '.uid // "none"' <<< "$record")"
      elif [[ $(id -nG "$owner") != "$owner" ]]; then account_reason='it has groups besides its own'
      elif [[ "$home" != /* || "$home" == / || "$home" =~ (^|/)\.\.?(/|$) || ! -d "$home" || -L "$home" ]]; then account_reason="its home $home is not a plain directory"
      elif [[ -n $(jq -r '.home // ""' <<< "$record") && $(jq -r .home <<< "$record") != "$home" ]]; then account_reason="its home is no longer the recorded $(jq -r .home <<< "$record")"
      elif [[ $(stat -c %u -- "$home") != "$uid" ]]; then account_reason="its home $home belongs to another account"
      else
        for other in "$(dirname -- "$root")"/*.native-owner.json "$(dirname -- "$root")"/*/.env; do
          [[ -f "$other" && "$other" != "$marker" && "$other" != "$root/.env" ]] || continue
          if [[ "$other" == *.native-owner.json ]]; then name=$(jq -r '.username // ""' "$other" 2>/dev/null || true)
          else name=$(get "$other" ARDENT_OWNER_USER); fi
          if [[ "$name" == "$owner" ]]; then account_reason="$other names it too"; break; fi
        done
      fi
      if [[ -z "$account_reason" ]]; then
        [[ ! -f "$root/.env" ]] || profile_root=$(get "$root/.env" ARDENT_HOME)
        profile_root=${profile_root:-$home/.ardent}
        if [[ -d "$profile_root/profiles" ]]; then profiles=$(find "$profile_root/profiles" -mindepth 1 -maxdepth 1 | wc -l); fi
        if [[ -d "$home/.config/systemd/user" ]]; then profiles=$((profiles + $(find "$home/.config/systemd/user" -maxdepth 1 -name 'ardent@*.service' | wc -l))); fi
        if ((profiles > 0)) && [[ "$delete_profiles" != true ]]; then account=profiles; else account=delete; fi
      fi
    fi
  fi

  # The agent: its service, its Magnus command units, its unit and its directory.
  if [[ "$present" == true && "$agent" == true ]]; then
    systemctl disable --now magnus-agent >/dev/null 2>&1 || true
    stop_command_units
    rm -f -- "$unit"
    systemctl daemon-reload
    rm -rf --one-file-system -- "$root"
    [[ ! -e "$root" ]] || die "$root could not be deleted completely; review it"
    removed_item "the Magnus agent service and $root"
  elif [[ "$present" == true ]]; then
    kept_item agent "the Magnus agent at $root" "$why"
  fi
  # A creation note an install of this installation left (it stopped before claiming the
  # directory): it proves nothing once that directory is gone, so it goes with the agent.
  if [[ -f "$creation_note" && ! -L "$creation_note" && ! -e "$root" ]] &&
    jq -e --arg id "$installation" '.installation==$id' "$creation_note" >/dev/null 2>&1; then rm -f -- "$creation_note"; fi
  # Its staged Ardent packages: only the directories the installer stages, and its own staging.
  if [[ "$agent" == true && -d "$artifacts" ]]; then
    for entry in "$artifacts"/* "$artifacts"/.stage-*; do
      [[ -e "$entry" || -L "$entry" ]] || continue
      if [[ -d "$entry" && ! -L "$entry" && $(basename -- "$entry") =~ ^([0-9]+\.[0-9]+\.[0-9]+-[0-9a-f]{16}|\.stage-[A-Za-z0-9]{6})$ ]]; then rm -rf --one-file-system -- "$entry"; fi
    done
    if rmdir -- "$artifacts" 2>/dev/null; then removed_item "the staged Ardent packages in $artifacts"
    else kept_item artifacts "$artifacts" 'it holds files the installer did not stage'; fi
  elif [[ -d "$artifacts" ]]; then
    kept_item artifacts "$artifacts" "it goes only with an agent this installation created, and $why"
  fi
  # The account and its home, with every Ardent profile in it.
  if [[ "$owned" == true ]]; then
    case "$account" in
      delete)
        loginctl disable-linger "$owner" >/dev/null 2>&1 || true
        systemctl stop "user@$uid.service" >/dev/null 2>&1 || true
        loginctl terminate-user "$owner" >/dev/null 2>&1 || true
        pkill -KILL -u "$uid" >/dev/null 2>&1 || true
        if userdel "$owner"; then
          if getent group "$owner" >/dev/null 2>&1; then groupdel "$owner" >/dev/null 2>&1 || true; fi
          rm -rf --one-file-system -- "$home"
          if ((profiles > 0)); then removed_item "the $owner account and its home $home with $profiles Ardent profile entries"
          else removed_item "the $owner account and its home $home"; fi
          account=absent
        else kept_item account "the $owner account" 'userdel refused it; see above'; fi;;
      profiles) kept_item profiles "the $owner account and its home $home" "it holds $profiles Ardent profile entries; --delete-agent-profiles deletes them";;
      keep) kept_item account "the $owner account" "$account_reason";;
    esac
    if [[ "$account" == absent && ! -e "$root" && ! -e "$artifacts" ]]; then rm -f -- "$marker"; removed_item "the ownership record $marker"
    elif [[ "$agent" == true ]]; then
      # The account stays with its profiles: the record keeps guarding it, and notes that the agent is gone.
      entry=$(mktemp "$marker.XXXXXX")
      jq --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '.agentRemovedAt=$at' "$marker" > "$entry"
      sync -f "$entry"; mv -T -- "$entry" "$marker"
      kept_item record-guard "the ownership record $marker" 'it guards the account that stays'
    else
      kept_item record "the ownership record $marker" 'what it describes is still on this host'
    fi
  elif [[ -n "$record" ]]; then
    kept_item record "the ownership record $marker and the $(jq -r .username <<< "$record") account it names" "$why"
  fi
  jq -n --argjson removed "$(printf '%s\n' "${removed[@]}" | jq -sc .)" --argjson kept "$(printf '%s\n' "${kept[@]}" | jq -sc .)" '{removed:$removed,kept:$kept}'
}

# The fleet-wide secrets, copied to every agent of a release pinning Magnus before 3.0.0: mixed
# fleets need them. A release pinning Magnus 3.0.0 or later never asks for them.
magnus_secrets() {
  local file
  file=$(jq -er .magnusEnvironment <<< "$request")
  [[ -f "$file" && ! -L "$file" ]] || die 'The Magnus configuration is missing on this host'
  # Parsed inside jq from the file itself, so no value is ever an argument.
  jq -Rs --arg sq "'" 'split("\n") as $lines | def value($key): ($lines|map(select(startswith($key+"="))|.[($key|length)+1:]|
      if length>1 and ((startswith("\"") and endswith("\"")) or (startswith($sq) and endswith($sq))) then .[1:-1] else . end)|last // "");
    {NODE_MANAGER_SECRET:value("NODE_MANAGER_SECRET"),RESULT_SIGNING_SECRET:value("RESULT_SIGNING_SECRET"),COMMAND_RECONCILIATION_SECRET:value("COMMAND_RECONCILIATION_SECRET")}' "$file"
}

# Magnus's own record of the node, read through its API inside its container with the
# container's administrator secret, which never leaves it.
heartbeat() {
  local compose fqdn
  compose=$(jq -er .compose <<< "$request"); fqdn=$(jq -er .hostFqdn <<< "$request")
  [[ "$fqdn" =~ ^[A-Za-z0-9.-]+$ ]] || die 'Invalid host name'
  docker compose -f "$compose" exec -T -e "HIVE_NODE_FQDN=$fqdn" magnus node --input-type=module -e '
    const fqdn = process.env.HIVE_NODE_FQDN;
    const response = await fetch("https://localhost:" + (process.env.CONTROL_API_PORT || "4000") + "/api/v1/nodes?pageSize=100&query=" + encodeURIComponent(fqdn), { headers: { "x-api-secret": process.env.API_SECRET } });
    const body = await response.json();
    const node = (body.data || []).find((item) => item.hostname === fqdn || item.name === fqdn);
    console.log(JSON.stringify(node ? { id: node.id, name: node.name, status: node.status, lastHeartbeatAt: node.lastHeartbeatAt, agentVersion: node.agent?.version ?? null, nodeCredential: node.nodeCredential ?? null } : null));'
}

# Per-node credentials, through Magnus's API inside its container with the container's
# administrator secret. Support is what the running Magnus serves: GET
# /api/v1/node-enrollment/server-key exists exactly when it has per-node credentials (404 before).
# Mode inspect reports support and the node's key state. Mode issue registers the node when Magnus
# has no record of it yet (address 0.0.0.0, which its first heartbeat replaces, as for nodes that
# register themselves) and prints a one-time enrollment token. Stdout then carries a secret: the
# controller writes it to an owner-only file. Errors name only the HTTP status and error code.
NODE_CREDENTIAL_SCRIPT='const fqdn = process.env.HIVE_NODE_FQDN, mode = process.env.HIVE_NODE_CREDENTIAL_MODE;
const base = "https://localhost:" + (process.env.CONTROL_API_PORT || "4000") + "/api/v1";
const headers = { "x-api-secret": process.env.API_SECRET, "content-type": "application/json" };
async function call(path, body) {
  const response = await fetch(base + path, body === undefined ? { headers } : { method: "POST", headers, body: JSON.stringify(body) });
  const reply = await response.json().catch(() => ({}));
  return { status: response.status, reply };
}
function refused(what, result) {
  console.error("Magnus refused " + what + ": HTTP " + result.status + " " + (result.reply?.error?.code ?? ""));
  process.exit(1);
}
const key = await call("/node-enrollment/server-key");
if (key.status === 404) { console.log(JSON.stringify({ supported: false })); process.exit(0); }
if (key.status !== 200 || !Array.isArray(key.reply?.data?.keys)) refused("the server key request", key);
const list = await call("/nodes?pageSize=100&query=" + encodeURIComponent(fqdn));
if (list.status !== 200) refused("the node list", list);
const node = (list.reply.data || []).find((item) => item.hostname === fqdn || item.name === fqdn) ?? null;
const credential = node?.nodeCredential ?? { state: "none" };
if (mode === "inspect") {
  console.log(JSON.stringify({ supported: true, mode: key.reply.data.mode ?? null, node: node ? { id: node.id, name: node.name } : null,
    credential: { state: credential.state, origin: credential.origin ?? null, keyFingerprint: credential.keyFingerprint ?? null } }));
  process.exit(0);
}
let nodeId = node?.id;
if (!nodeId) {
  const registered = await call("/nodes/register", { name: fqdn, hostname: fqdn, ipAddress: "0.0.0.0", port: Number(process.env.HIVE_AGENT_PORT || "4100"),
    ...(process.env.HIVE_AGENT_VERSION ? { agentVersion: process.env.HIVE_AGENT_VERSION } : {}) });
  if (registered.status !== 201 || typeof registered.reply?.data?.nodeId !== "string") refused("the node registration", registered);
  nodeId = registered.reply.data.nodeId;
}
// A short-lived token; issuing it withdraws the one that the registration returned.
const issued = await call("/nodes/" + encodeURIComponent(nodeId) + "/enrollment-token", { ttlSeconds: 900 });
if (issued.status !== 201 || typeof issued.reply?.data?.token !== "string") refused("the enrollment token", issued);
console.log(JSON.stringify({ nodeId, registered: !node, enrollmentToken: issued.reply.data.token, expiresAt: issued.reply.data.expiresAt }));'
node_credential() {
  local compose fqdn mode version
  compose=$(jq -er .compose <<< "$request"); fqdn=$(jq -er .hostFqdn <<< "$request"); mode=$(jq -er .mode <<< "$request")
  version=$(jq -r '.agentVersion // ""' <<< "$request")
  [[ "$fqdn" =~ ^[A-Za-z0-9.-]+$ ]] || die 'Invalid host name'
  [[ "$mode" == inspect || "$mode" == issue ]] || die 'Unknown node credential mode'
  [[ -z "$version" || "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die 'Invalid agent version'
  docker compose -f "$compose" exec -T -e "HIVE_NODE_FQDN=$fqdn" -e "HIVE_NODE_CREDENTIAL_MODE=$mode" -e "HIVE_AGENT_PORT=$port" -e "HIVE_AGENT_VERSION=$version" \
    magnus node --input-type=module -e "$NODE_CREDENTIAL_SCRIPT"
}

# The fleet summary of per-node credentials, read like the node record. Only the mode, whether it
# is deprecated, and the blocker codes with their counts leave the container: no node names.
NODE_SUMMARY_SCRIPT='const response = await fetch("https://localhost:" + (process.env.CONTROL_API_PORT || "4000") + "/api/v1/node-credentials/summary", { headers: { "x-api-secret": process.env.API_SECRET } });
if (response.status === 404) { console.log(JSON.stringify({ supported: false })); process.exit(0); }
const body = await response.json().catch(() => ({}));
const data = body?.data;
if (response.status !== 200 || typeof data?.enforceReady !== "boolean" || !Array.isArray(data.blockers)) {
  console.error("Magnus refused the node credential summary: HTTP " + response.status + " " + (body?.error?.code ?? ""));
  process.exit(1);
}
console.log(JSON.stringify({ supported: true, mode: data.mode ?? null, modeDeprecated: data.modeDeprecated === true, enforceReady: data.enforceReady,
  blockers: data.blockers.map(item => ({ code: String(item.code), count: Number(item.count) || 0 })) }));'
node_summary() {
  local compose
  compose=$(jq -er .compose <<< "$request")
  docker compose -f "$compose" exec -T magnus node --input-type=module -e "$NODE_SUMMARY_SCRIPT"
}

# How a read-only Ardent request reaches Magnus: inside the Magnus container with its API secret,
# or, for an external Magnus, inside the Ardent Project Studio container as Studio's own service
# identity. It sets base (the Magnus origin) and headers; no credential leaves the container.
MAGNUS_ARDENT_CLIENT='const environment = process.env;
let base, headers;
if (environment.HIVE_ARDENT_SOURCE === "magnus") {
  base = "https://localhost:" + (environment.CONTROL_API_PORT || "4000");
  headers = { "x-api-secret": environment.API_SECRET };
} else {
  for (const name of ["ARDENT_STUDIO_MAGNUS_URL", "ARDENT_STUDIO_OATHWEAVE_TOKEN_URL", "ARDENT_STUDIO_MAGNUS_CLIENT_ID", "ARDENT_STUDIO_MAGNUS_CLIENT_SECRET"])
    if (!environment[name]) { console.error("Ardent Project Studio has no " + name); process.exit(1); }
  const form = new URLSearchParams({ grant_type: "client_credentials", client_id: environment.ARDENT_STUDIO_MAGNUS_CLIENT_ID, client_secret: environment.ARDENT_STUDIO_MAGNUS_CLIENT_SECRET });
  if (environment.ARDENT_STUDIO_MAGNUS_SCOPE) form.set("scope", environment.ARDENT_STUDIO_MAGNUS_SCOPE);
  const issued = await fetch(environment.ARDENT_STUDIO_OATHWEAVE_TOKEN_URL, { method: "POST", redirect: "error", signal: AbortSignal.timeout(10000),
    headers: { "content-type": "application/x-www-form-urlencoded", accept: "application/json" }, body: form.toString() });
  const token = (await issued.json().catch(() => ({})))?.access_token;
  if (issued.status !== 200 || typeof token !== "string") { console.error("Oathweave refused the Studio service token: HTTP " + issued.status); process.exit(1); }
  base = environment.ARDENT_STUDIO_MAGNUS_URL.replace(/\/+$/, "");
  headers = { authorization: "Bearer " + token };
}
'

# The Ardent installations as Magnus lists them for Magnus > Ardent > Installations (GET
# /api/v1/ardent/installations), read only, which Magnus allows Studio's identity too. Only each
# node's name, its installed Ardent version, the version its node agent stages (what Update package
# installs), whether that staged package failed its check, and whether the node answered.
ARDENT_INSTALLATIONS_SCRIPT=$MAGNUS_ARDENT_CLIENT'const response = await fetch(base + "/api/v1/ardent/installations", { headers, redirect: "error", signal: AbortSignal.timeout(60000) });
if (response.status === 404) { console.log(JSON.stringify({ supported: false })); process.exit(0); }
const body = await response.json().catch(() => ({}));
if (response.status !== 200 || !Array.isArray(body?.data)) {
  console.error("Magnus refused the Ardent installations: HTTP " + response.status + " " + (body?.error?.code ?? ""));
  process.exit(1);
}
console.log(JSON.stringify({ supported: true, installations: body.data.filter(item => item?.installed === true || typeof item?.version === "string").map(item => ({
  name: String(item.nodeName ?? item.nodeId ?? "unknown").slice(0, 128), version: typeof item.version === "string" ? item.version : null,
  staged: typeof item.stagedPackage?.version === "string" ? item.stagedPackage.version : null,
  stagedError: Boolean(item.stagedPackageError), reachable: item.reachable === true })) }));'
# The agent dependencies Magnus resolved for Ardent (GET /api/v1/ardent/dependencies, Magnus 3.3.0):
# per dependency its name, status, source (an explicit override, the Hive Registry or none), the
# endpoint it uses, the service capabilities it found and why it is not usable. A Magnus without
# the route (404 or 405) is reported as {"supported":false}. Unknown statuses and sources are kept
# as "unknown"; text fields are bounded and stripped of control characters. It asks for a fresh
# report (refresh=true): Magnus keeps its last one for five minutes, so right after an upgrade
# restarts the ingress it would still name the endpoints that did not answer during the restart.
ARDENT_DEPENDENCIES_SCRIPT=$MAGNUS_ARDENT_CLIENT'let response;
try { response = await fetch(base + "/api/v1/ardent/dependencies?refresh=true", { headers: { ...headers, accept: "application/json" }, redirect: "error", signal: AbortSignal.timeout(60000) }); }
catch { console.error("Magnus did not answer the agent dependencies request"); process.exit(1); }
if (response.status === 404 || response.status === 405) { console.log(JSON.stringify({ supported: false })); process.exit(0); }
const body = await response.json().catch(() => ({}));
const list = Array.isArray(body?.data) ? body.data : Array.isArray(body) ? body : null;
if (response.status !== 200 || list === null) {
  console.error("Magnus refused the agent dependencies: HTTP " + response.status + " " + String(body?.error?.code ?? "").replace(/[^A-Z0-9_]/g, "").slice(0, 64));
  process.exit(1);
}
const text = (value, limit) => typeof value === "string" ? value.replace(/[\u0000-\u001f\u007f]+/g, " ").trim().slice(0, limit) : null;
const one = (value, allowed) => allowed.includes(value) ? value : "unknown";
console.log(JSON.stringify({ supported: true, dependencies: list.slice(0, 64).map(item => ({
  name: /^[a-z][a-z0-9._-]{0,63}$/.test(item?.name ?? "") ? item.name : "unknown",
  status: one(item?.status, ["usable", "missing", "unsupported", "awaiting_configuration"]),
  source: one(item?.source, ["override", "registry", "none"]),
  endpoint: text(item?.endpoint, 2048),
  capabilities: Array.isArray(item?.capabilities) ? item.capabilities.filter(name => typeof name === "string" && /^[a-z0-9.-]{1,64}$/.test(name)).slice(0, 32) : [],
  reason: text(item?.reason, 300) || null })) }));'
# Runs one read-only Ardent request (SCRIPT) in the Magnus or Studio container the request names.
ardent_read() { # SCRIPT
  local compose service
  compose=$(jq -er .compose <<< "$request"); service=$(jq -er .service <<< "$request")
  [[ "$service" == magnus || "$service" == ardentstudio ]] || die 'Unknown source of an Ardent read'
  docker compose -f "$compose" exec -T -e "HIVE_ARDENT_SOURCE=$service" "$service" node --input-type=module -e "$1"
}
ardent_installations() { ardent_read "$ARDENT_INSTALLATIONS_SCRIPT"; }
ardent_dependencies() { ardent_read "$ARDENT_DEPENDENCIES_SCRIPT"; }

# What Magnus 3's start-up guard (services/node-auth-startup-guard.ts) would find, read on the
# running Magnus before an upgrade moves it from 2.x: the version it runs and the blockers that
# would keep a server with NODE_AUTH_MODE unset from starting. Magnus 2.10 serves no
# AGENTS_NEED_UPGRADE and counts the internal __control-api__ and __dashboard__ log sources in its
# summary, so the per-node blockers are counted here from the node list (which leaves those out),
# exactly as Magnus 3 counts them: real, not decommissioned nodes without an active key, whose keys
# were all revoked, whose agent does not sign evidence, or which run agent 2.10.0 or 2.10.1 with a
# key. The summary gives the server key's availability and the blockers that only warn. Only codes
# and counts leave the container: no node names.
UPGRADE_READINESS_SCRIPT='const base = "https://localhost:" + (process.env.CONTROL_API_PORT || "4000") + "/api/v1";
const headers = { "x-api-secret": process.env.API_SECRET };
async function call(path) {
  const response = await fetch(base + path, { headers });
  return { status: response.status, reply: await response.json().catch(() => ({})) };
}
function refused(what, result) {
  console.error("Magnus refused " + what + ": HTTP " + result.status + " " + (result.reply?.error?.code ?? ""));
  process.exit(1);
}
const version = await call("/self-update/version");
if (version.status !== 200 || typeof version.reply?.data?.controlApiVersion !== "string") refused("its version", version);
const running = version.reply.data.controlApiVersion;
const summary = await call("/node-credentials/summary");
if (summary.status === 404) { console.log(JSON.stringify({ version: running, supported: false })); process.exit(0); }
if (summary.status !== 200 || !Array.isArray(summary.reply?.data?.blockers)) refused("the node credential summary", summary);
const nodes = [];
for (let page = 1; ; page++) {
  const list = await call("/nodes?pageSize=100&page=" + page);
  if (list.status !== 200 || !Array.isArray(list.reply?.data)) refused("the node list", list);
  nodes.push(...list.reply.data);
  if (list.reply.meta?.hasMore !== true || list.reply.data.length === 0 || page >= 1000) break;
}
const internal = new Set(["__control-api__", "__dashboard__"]);
const real = nodes.filter((node) => !internal.has(node.id) && node.status !== "DECOMMISSIONED");
const state = (node) => node.nodeCredential?.state ?? "none";
const active = real.filter((node) => state(node) === "active");
const counts = [
  ["SERVER_KEY_UNAVAILABLE", summary.reply.data.blockers.some((item) => item?.code === "SERVER_KEY_UNAVAILABLE") ? 1 : 0],
  ["NODES_WITHOUT_KEY", real.filter((node) => state(node) === "none").length],
  ["NODES_REVOKED", real.filter((node) => state(node) === "revoked").length],
  ["NODES_NOT_SIGNING_EVIDENCE", active.filter((node) => node.nodeCredential.evidenceSigning !== true).length],
  ["AGENTS_NEED_UPGRADE", active.filter((node) => /^2\.10\.[01](?:[-+][0-9A-Za-z.+-]*)?$/.test(String(node.agent?.version ?? ""))).length],
];
const startup = new Set(counts.map(([code]) => code));
console.log(JSON.stringify({ version: running, supported: true, mode: summary.reply.data.mode ?? null, nodes: real.length,
  blockers: counts.filter(([, count]) => count > 0).map(([code, count]) => ({ code, count })),
  warnings: summary.reply.data.blockers.filter((item) => !startup.has(String(item?.code))).map((item) => ({ code: String(item.code), count: Number(item.count) || 0 })) }));'
# The SHA-256 of the JWT_SECRET the running Magnus container holds, never the value itself.
JWT_DIGEST_SCRIPT='import { createHash } from "node:crypto"; process.stdout.write(createHash("sha256").update(process.env.JWT_SECRET ?? "").digest("hex"));'
# The Magnus host's side of the check before an upgrade to a Magnus 3 release: the active suite
# release and the Magnus it pins, whether that Magnus runs here, the NODE_AUTH_MODE its
# configuration sets (the value, which is no secret, parsed from the file), and the fleet as above
# when the active Magnus is older than 3.0.0. For Magnus 4 (hive_magnus_environment_state) it also
# reports whether the configured environment file reads as Compose reads it, the state of
# JWT_SECRET, IAM_CORE_URL and OATHWEAVE_ISSUER, which of the settings named in removedEnvironment
# it assigns, and with magnusStart whether the running container holds the file's JWT_SECRET: names
# and states only, never a value. A fleet that cannot be read is reported, not fatal: the
# controller decides.
upgrade_readiness() {
  local directory environment version='' pinned='' running=false mode fleet=null error='' errors settings removed name value digest running_jwt
  directory=$(jq -er .directory <<< "$request"); environment=$(jq -er .magnusEnvironment <<< "$request")
  [[ "$directory" =~ ^/[A-Za-z0-9_./-]+$ && "$directory" != *'/../'* ]] || die 'Invalid installation directory'
  if [[ -f "$directory/receipt.json" && ! -L "$directory/receipt.json" ]]; then
    version=$(jq -r '.version // ""' "$directory/receipt.json")
    [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[A-Za-z0-9.-]+)?$ ]] || die 'The active release receipt is unreadable'
    if [[ -f "$directory/releases/$version/manifest" && ! -L "$directory/releases/$version/manifest" ]]; then
      pinned=$(jq -r '.components.magnus.version // ""' "$directory/releases/$version/manifest")
    fi
  fi
  if [[ -f "$directory/compose.json" ]] && jq -e '.services.magnus!=null' "$directory/compose.json" >/dev/null 2>&1; then running=true; fi
  [[ "$environment" =~ ^/[A-Za-z0-9_./-]+$ && "$environment" != *'/../'* ]] || die 'Invalid Magnus environment file'
  # Every value is read as Docker Compose reads it (env-file-host.sh); only names and states leave.
  mode='{"set":false,"value":""}'
  if [[ -f "$environment" && ! -L "$environment" ]] && hive_env_has "$environment" NODE_AUTH_MODE; then
    if value=$(hive_env_get "$environment" NODE_AUTH_MODE 2>/dev/null); then
      mode=$(jq -nc --arg value "$value" '{set:true,value:($value|gsub("^\\s+|\\s+$";""))}')
    else mode='{"set":true,"value":"unreadable"}'; fi
  fi
  removed=$(jq -c '.removedEnvironment // []' <<< "$request")
  jq -e 'type=="array" and length<=64 and all(.[];type=="string" and test("^[A-Z][A-Z0-9_]*$"))' <<< "$removed" >/dev/null || die 'Invalid removed setting names'
  settings='{"present":false,"readable":false,"removed":[]}'
  if [[ -f "$environment" && ! -L "$environment" ]]; then
    settings=$(hive_magnus_environment_state "$environment" | jq -c '.+{present:true,removed:[]}')
    while IFS= read -r name; do
      if hive_env_has "$environment" "$name"; then settings=$(jq -c --arg name "$name" '.removed+=[$name]' <<< "$settings"); fi
    done < <(jq -r '.[]' <<< "$removed")
    # A Magnus 4 start reads the environment the container gets at its next start, so the file must
    # match what runs now: a JWT_SECRET edited but not applied yet would change at the upgrade.
    if [[ $(jq -r '.magnusStart==true' <<< "$request") == true && "$running" == true ]] && jq -e '.readable' <<< "$settings" >/dev/null; then
      running_jwt=unavailable
      if digest=$(docker compose -f "$directory/compose.json" exec -T magnus node --input-type=module -e "$JWT_DIGEST_SCRIPT" 2>/dev/null) && [[ "$digest" =~ ^[a-f0-9]{64}$ ]]; then
        value=$(hive_env_get "$environment" JWT_SECRET)
        if [[ "$digest" == "$(printf '%s' "$value" | sha256sum | cut -d ' ' -f1)" ]]; then running_jwt=match; else running_jwt=differs; fi
      fi
      settings=$(jq -c --arg state "$running_jwt" '.runningJwtSecret=$state' <<< "$settings")
    fi
  fi
  if [[ "$running" == true && ( -z "$pinned" || ! "$pinned" =~ ^([3-9]|[1-9][0-9]+)\. ) ]]; then
    errors=$(mktemp)
    if ! fleet=$(docker compose -f "$directory/compose.json" exec -T magnus node --input-type=module -e "$UPGRADE_READINESS_SCRIPT" 2> "$errors") ||
      ! jq -e 'type=="object" and (.version|type=="string")' <<< "$fleet" >/dev/null 2>&1; then
      fleet=null; error=$(grep -m1 '^Magnus refused' "$errors" || printf 'Magnus did not answer')
    fi
    rm -f -- "$errors"
  fi
  jq -nc --arg release "$version" --arg pinned "$pinned" --argjson running "$running" --argjson mode "$mode" --argjson fleet "$fleet" --arg error "$error" --argjson settings "$settings" \
    '{installed:($release!=""),release:(if $release=="" then null else $release end),pinned:(if $pinned=="" then null else $pinned end),running:$running,mode:$mode,fleet:$fleet,environment:$settings,error:(if $error=="" then null else $error end)}'
}

# Docker health checks briefly add a process outside the application tree. Wait
# only for two identical read-only snapshots; the review still checks both exact
# names and their parent relationship and never approves an extra descendant.
gateway_processes() {
  local container=$1 previous='' snapshot attempt
  for attempt in {1..24}; do
    snapshot=$(docker top "$container" -eo pid,ppid,comm |
      awk '$1 ~ /^[0-9]+$/ {print $1, $2, $3}' | jq -Rsc 'split("\n")|map(select(length>0)|split(" ")|{pid:(.[0]|tonumber),ppid:(.[1]|tonumber),name:.[2]})') || return 1
    if jq -e 'length==2' <<< "$snapshot" >/dev/null && [[ "$snapshot" == "$previous" ]]; then
      printf '%s\n' "$snapshot"; return 0
    fi
    previous=$snapshot
    if (( attempt < 24 )); then sleep 0.25; fi
  done
  die 'Gateway processes did not settle; pause unrelated work and retry the enrollment review'
}

# Attest only the controller's exact retention entry after a separate privileged
# read. The agent inventory independently hashes all users' entries and counts
# duplicates, so an extra copy or any other cron entry still blocks enrollment.
retention_schedule_proof() {
  local username line current digest
  jq -e '.retentionSchedule!=null' <<< "$request" >/dev/null || { printf '[]\n'; return; }
  username=$(jq -er '.retentionSchedule.username|select(type=="string" and test("^[a-z_][a-z0-9_-]*[$]?$"))' <<< "$request") || die 'Invalid retention schedule owner'
  line=$(jq -er '.retentionSchedule.line|select(type=="string" and length>0 and length<=8192 and (test("[\\r\\n]")|not))' <<< "$request") || die 'Invalid retention schedule entry'
  current=$(crontab -u "$username" -l) || die 'The installer retention crontab could not be reviewed'
  [[ $(grep -cxF -- "$line" <<< "$current") == 1 ]] || die 'The installer retention schedule changed; review it again'
  digest=$(printf 'magnus.scheduler-content.v2\0%s' "$line" | sha256sum | cut -d ' ' -f1)
  jq -nc --arg sha "$digest" '[{identityVersion:2,kind:"LEGACY_OR_UNSUPPORTED_CRONTAB",sourceSha256:$sha,count:1}]'
}

ardent_review() {
  need_root
  local owner uid home native_home profiles processes gateway=null config code mode proof initializer container maintenance=""
  [[ -f "$root.native-owner.json" && ! -L "$root.native-owner.json" ]] || die 'This host has no installer-owned native account; use the independent Magnus review workflow'
  owner=$(get "$root/.env" ARDENT_OWNER_USER)
  [[ "$owner" == "$(jq -er .username "$root.native-owner.json")" ]] || die 'Native owner differs from its installation record'
  uid=$(id -u "$owner"); [[ "$uid" != 0 ]] || die 'Native owner must be non-root'
  jq -e --argjson uid "$uid" '.phase=="complete" and .uid==$uid' "$root.native-owner.json" >/dev/null || die 'Native owner identity differs from its completed installation record'
  home=$(getent passwd "$owner" | cut -d: -f6)
  native_home=$(get "$root/.env" ARDENT_HOME); native_home=${native_home:-$home/.ardent}
  [[ "$native_home" == "$home/"* && ! -L "$native_home" && ! -L "$native_home/profiles" ]] || die 'Native profile path needs independent review'
  profiles=0
  if [[ -d "$native_home/profiles" ]]; then profiles=$(find "$native_home/profiles" -mindepth 1 -maxdepth 1 | wc -l); fi
  processes=$(ps -o comm= -u "$uid" | jq -Rsc 'split("\n")|map(gsub("^ +| +$";""))|map(select(length>0))')
  config=$(jq -er .configurationDirectory <<< "$request")
  # A migrated installation's baseline (source migrate-native) is no fresh initialization.
  initializer="$config/.initializer/receipt.json"
  [[ -f "$initializer" && ! -L "$initializer" ]] && jq -e '.phase=="complete" and .source==null' "$initializer" >/dev/null || die 'A completed fresh initializer is required'
  if jq -e '.gatewaySelected==true' <<< "$request" >/dev/null; then
    container=$(docker compose -f "$(jq -er .compose <<< "$request")" ps -q magnus-gateway)
    [[ -n "$container" ]] || die 'The selected web terminal gateway is not running'
    gateway=$(gateway_processes "$container") || return 1
  fi
  mode=$(jq -er .mode <<< "$request")
  proof=$(jq -nc --arg mode "$mode" --arg fqdn "$(jq -er .hostFqdn <<< "$request")" --arg owner "$owner" --argjson uid "$uid" \
    --argjson profiles "$profiles" --argjson processes "$processes" --argjson gateway "$gateway" \
    --arg initializer "$(sha256sum "$initializer" | cut -d ' ' -f1)" --arg review "$(jq -r '.reviewSHA256 // ""' <<< "$request")" \
    '{mode:$mode,hostFqdn:$fqdn,freshInstallation:true,initializerSHA256:$initializer,reviewSHA256:$review,owner:{username:$owner,uid:$uid,profileCount:$profiles,processes:$processes},gatewayProcesses:$gateway}')
  if [[ -f "$root/enrollment-maintenance.json" && ! -L "$root/enrollment-maintenance.json" ]]; then
    maintenance=$(jq -er '.releaseId // ""' "$root/enrollment-maintenance.json")
  fi
  proof=$(jq -c --arg id "$maintenance" --arg version "$(installed_version)" \
    --arg supervisor "$(get "$root/.env" MAGNUS_EXECUTION_SUPERVISOR_ENABLED)" --arg terminal "$(get "$root/.env" MAGNUS_AGENT_MANAGED_TERMINAL_USER)" \
    '.maintenanceId=$id | .agentRuntime={version:$version,supervisor:($supervisor=="true"),terminalUser:$terminal}' <<< "$proof")
  if [[ "$mode" == inspect || "$mode" == apply ]]; then
    proof=$(jq -c --argjson sources "$(retention_schedule_proof)" '.installerSchedulerSources=$sources' <<< "$proof")
  fi
  # Node keys only: the review signs its requests to the agent with the server key (node-enrollment.mjs).
  if [[ "$keys_only" == true ]]; then proof=$(jq -c '.nodeKeysOnly=true' <<< "$proof"); fi
  code=$(jq -er .reviewScript <<< "$request")
  printf '%s' "$code" | base64 -d | docker compose -f "$(jq -er .compose <<< "$request")" exec -T \
    -e "HIVE_ARDENT_REVIEW=$proof" magnus node --input-type=module
}

ardent_setup() {
  local compose code setup
  compose=$(jq -er .compose <<< "$request")
  code=$(jq -er .setupScript <<< "$request")
  setup=$(jq -ce .setup <<< "$request")
  # The API secret and its trusted localhost TLS connection stay inside Magnus.
  { printf '%s' "$code" | base64 -d; printf '\nawait ardentSetupCLI();\n'; } |
    docker compose -f "$compose" exec -T -e "HIVE_ARDENT_SETUP=$setup" magnus node --input-type=module
}

terminal_authority_preflight() {
  need_root
  jq -er '.terminalRouteScript' <<< "$request" | base64 -d |
    HIVE_TERMINAL_PREFLIGHT_ROOT="$root" HIVE_TERMINAL_PREFLIGHT_NODE_KEYS_ONLY="$keys_only" node --input-type=module || die 'Managed terminal authority preflight failed before pausing profiles'
}

node_maintenance() {
  need_root
  local owner uid home receipt="$root/enrollment-maintenance.json" mode profile service units temporary
  mode=$(jq -er .mode <<< "$request")
  [[ -f "$root.native-owner.json" && ! -L "$root.native-owner.json" ]] || die 'Installer-owned native account required'
  owner=$(get "$root/.env" ARDENT_OWNER_USER); uid=$(id -u "$owner"); home=$(getent passwd "$owner" | cut -d: -f6)
  jq -e --arg owner "$owner" --argjson uid "$uid" '.phase=="complete" and .username==$owner and .uid==$uid and .uid>0' "$root.native-owner.json" >/dev/null || die 'Native ownership record differs'
  local native_home
  native_home=$(get "$root/.env" ARDENT_HOME); native_home=${native_home:-$home/.ardent}
  [[ "$native_home" == "$home/"* && ! -L "$native_home" && ! -L "$native_home/profiles" ]] || die 'Unsafe native profile location'
  if [[ -e "$receipt" ]]; then
    [[ -f "$receipt" && ! -L "$receipt" && $(stat -c %u "$receipt") == 0 && $(stat -c %a "$receipt") == 600 ]] || die 'Unsafe maintenance receipt'
    jq -e --arg owner "$owner" --argjson uid "$uid" '.version==1 and .owner==$owner and .uid==$uid and (.units|type=="array") and all(.units[];test("^ardent@[A-Za-z0-9_-]+\\.service$"))' "$receipt" >/dev/null || die 'Maintenance receipt differs'
  fi
  user_service() { runuser -u "$owner" -- env XDG_RUNTIME_DIR="/run/user/$uid" DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" /usr/bin/systemctl --user "$@"; }
  if [[ "$mode" == resume ]]; then
    [[ -f "$receipt" ]] || return 0
    [[ $(jq -r .phase "$receipt") != resumed ]] || return 0
    while IFS= read -r service; do user_service start "$service"; done < <(jq -r '.units[]' "$receipt")
    temporary=$(mktemp "$root/.maintenance.XXXXXX"); jq '.phase="resumed"' "$receipt" > "$temporary"; sync -f "$temporary"; mv -T "$temporary" "$receipt"
    printf '{"profilesResumed":true}\n'; return
  fi
  [[ "$mode" == pause ]] || die 'Unknown native maintenance mode'
  # These are prerequisites of the selected full-node capability, not controller-only installs.
  if ! command -v crontab >/dev/null || ! command -v script >/dev/null; then
    command -v apt-get >/dev/null || die 'Install cron and util-linux before full-node enrollment'
    apt_get update -qq >&2; DEBIAN_FRONTEND=noninteractive apt_get install -y --no-install-recommends cron util-linux >&2
  fi
  systemctl enable --now cron >/dev/null 2>&1
  if [[ ! -f "$receipt" || $(jq -r .phase "$receipt") == resumed ]]; then
    units='[]'
    if [[ -d "$native_home/profiles" ]]; then
      while IFS= read -r profile; do
        [[ "$profile" =~ ^[A-Za-z0-9_-]+$ && -d "$native_home/profiles/$profile" && ! -L "$native_home/profiles/$profile" ]] || die 'Unknown native profile entry requires independent review'
        service="ardent@$profile.service"
        if user_service is-active --quiet "$service"; then units=$(jq -c --arg unit "$service" '.+[$unit]' <<< "$units"); fi
      done < <(find "$native_home/profiles" -mindepth 1 -maxdepth 1 -printf '%f\n' | sort)
    fi
    temporary=$(mktemp "$root/.maintenance.XXXXXX")
    jq -nc --arg owner "$owner" --argjson uid "$uid" --argjson units "$units" --arg id "$(cat /proc/sys/kernel/random/uuid)" '{version:1,owner:$owner,uid:$uid,releaseId:$id,phase:"pausing",units:$units}' > "$temporary"
    sync -f "$temporary"; mv -T "$temporary" "$receipt"
  fi
  while IFS= read -r service; do user_service stop "$service"; done < <(jq -r '.units[]' "$receipt")
  temporary=$(mktemp "$root/.maintenance.XXXXXX"); jq '.phase="paused"' "$receipt" > "$temporary"; sync -f "$temporary"; mv -T "$temporary" "$receipt"
  jq '{phase,units}' "$receipt"
}

case "$action" in
  magnus-agent-preflight) preflight;;
  magnus-agent-node) install_node;;
  magnus-agent-install) install_agent;;
  magnus-agent-host-key) host_key;;
  magnus-agent-reviewed-extensions) need_root; install_reviewed_extensions; jq -nc --argjson reviewed "$reviewed_extensions_result" '{reviewedExtensions:$reviewed}';;
  magnus-agent-local) jq -nc --arg version "$(installed_version)" --arg state "$(service_state)" '{version:$version,service:$state}';;
  magnus-agent-remove) remove_agent;;
  magnus-agent-secrets) magnus_secrets;;
  magnus-agent-heartbeat) heartbeat;;
  magnus-agent-identity) identity;;
  magnus-agent-node-credential) node_credential;;
  magnus-agent-node-summary) node_summary;;
  magnus-agent-ardent-installations) ardent_installations;;
  magnus-agent-ardent-dependencies) ardent_dependencies;;
  magnus-agent-ardent-setup) ardent_setup;;
  magnus-agent-upgrade-readiness) upgrade_readiness;;
  magnus-agent-ardent-review) ardent_review;;
  magnus-agent-node-maintenance) node_maintenance;;
  magnus-agent-terminal-preflight) terminal_authority_preflight;;
  *) die 'Unknown magnus-agent action';;
esac
