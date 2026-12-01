#!/usr/bin/env bash
# hive.sh magnus-agent and its host script, with stubbed Node.js, npm, systemd, apt and Docker.
set -Eeuo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
temporary=$(mktemp -d)
trap 'rm -rf -- "$temporary"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
node_secret="obviously-fake-node-manager-secret-$(printf 'n%.0s' {1..20})"
result_secret="obviously-fake-result-signing-secret-$(printf 'r%.0s' {1..20})"
reconcile_secret="obviously-fake-command-reconciliation-secret-$(printf 'c%.0s' {1..20})"
bin="$temporary/bin"; mkdir -p "$bin" "$temporary/log"
log="$temporary/log/calls"
# Every stub records its arguments, so the test can prove no secret was ever an argument.
stub() { printf '#!/usr/bin/env bash\nprintf "%%s %%s\\n" "%s" "$*" >> "%s"\n%s\n' "$1" "$log" "$2" > "$bin/$1"; chmod +x "$bin/$1"; }
stub id 'case "$*" in -u) echo 0;; "-u hive-agent") echo 1234;; "-u terminal-fixture") echo 1235;; "-G terminal-fixture") echo 1235;; "-nG hive-agent") echo hive-agent;; hive-agent) [[ -f "'"$temporary"'/native-user-created" ]];; *) exec /usr/bin/id "$@";; esac'
mkdir -p "$temporary/native-home"
stub useradd 'touch "'"$temporary"'/native-user-created"; mkdir -p "'"$temporary"'/native-home"'
stub userdel 'rm -f "'"$temporary"'/native-user-created"'
stub groupdel 'exit 0'
stub pkill 'exit 0'
# The fixture account's home belongs to its fixture UID.
stub stat 'if [[ "$1 $2" == "-c %u" && "${@: -1}" == "'"$temporary"'/native-home" ]]; then echo 1234; else exec /usr/bin/stat "$@"; fi'
stub getent 'printf "hive-agent:x:1234:1234:Native runtimes:%s:/bin/bash\n" "'"$temporary"'/native-home"'
stub loginctl 'exit 0'
stub systemctl 'case "$1" in is-active) [[ -f "'"$temporary"'/active" ]] && echo active || echo inactive;; restart) touch "'"$temporary"'/active";; disable) rm -f "'"$temporary"'/active";; esac; exit 0'
stub ss 'exit 0'
stub jq 'exec /usr/bin/jq "$@"'
stub openssl 'exec /usr/bin/openssl "$@"'
stub cat 'exec /usr/bin/cat "$@"'
stub grep 'exec /usr/bin/grep "$@"'
stub tailscale 'exit 1'
stub dpkg 'echo amd64'
stub apt-get 'if [[ "$*" == *nodejs* ]]; then echo v24.22.3 > "'"$temporary"'/node-version"; fi'
stub curl 'while (($#)); do [[ "$1" == -o ]] && cp "'"$temporary"'/nodesource.asc" "$2"; shift; done'
stub gpg 'while read -r f; do printf "pub:-:4096:1:K:::::\nfpr:::::::::%s:\nsub:-:4096:1:S:::::\nfpr:::::::::%s:\n" "$f" "${SUB_FPR:-5555555555555555555555555555555555555555}"; done < "'"$temporary"'/fingerprint"'
stub npm 'case "$1" in
  pack) spec=${@: -1}; v=${spec##*@}; name=magnus-agent; [[ "$spec" != @hivemagnus/ardent@* ]] || name=ardent
    cp "'"$temporary"'/fixtures/$name-$v.tgz" "$name-$v.tgz"; echo "$name-$v.tgz";;
  ci) [[ "$*" == *--ignore-scripts* && "$*" == *--registry=https://registry.npmjs.org/* && "$*" == *--omit=dev* ]] || exit 99
    [[ ! -f "'"$temporary"'/fail-ci" ]] || { printf "npm error code EINTEGRITY\nprivate diagnostic must stay private\n" >&2; exit 98; };;
  *) exit 97;;
esac'

# The agent's enroll command, reached through the installer's wrapper: the token arrives on
# standard input; a copy is kept only so the test can search every log and argument for it.
stub node 'if [[ "$1" == --input-type=module && -n "${HIVE_AGENT_ENTRY:-}" ]]; then
  token=$(cat); printf "%s" "$token" > "'"$temporary"'/received-token"; printf "%s %s\n" "$(id -u)" "$AGENT_INSTALL_DIR" > "'"$temporary"'/enroll-context"
  if [[ -f "'"$temporary"'/hold-enroll" ]]; then touch "'"$temporary"'/enroll-reached"; for _ in $(seq 1 300); do [[ -f "'"$temporary"'/release-enroll" ]] && break; sleep 0.1; done; exit 1; fi
  [[ ! -f "'"$temporary"'/fail-enroll" ]] || { echo "magnus-agent: enrollment failed: ENROLLMENT_TOKEN_EXPIRED: The enrollment token has expired" >&2; exit 1; }
  [[ "$token" =~ ^mne_[A-Za-z0-9_-]{43}$ ]] || exit 2
  mkdir -p "$AGENT_INSTALL_DIR/identity"; printf "fixture key\n" > "$AGENT_INSTALL_DIR/identity/node.key"; chmod 600 "$AGENT_INSTALL_DIR/identity/node.key"
  echo "Enrolled as node node-1."; exit; fi
if [[ "$1" == --input-type=module ]]; then cat >/dev/null; [[ ! -f "'"$temporary"'/fail-terminal-preflight" ]]; exit; fi
if [[ "$1" == --version ]]; then [[ -f "'"$temporary"'/node-version" ]] || exit 127; cat "'"$temporary"'/node-version"; exit; fi
case "$2" in
  --help) echo "Usage:"; [[ ! -f "'"$temporary"'/agent-node-credentials" ]] || printf "  magnus-agent enroll --token <token>\n  magnus-agent identity show [--json]\n"
    [[ ! -f "'"$temporary"'/agent-token-file" ]] || printf "  magnus-agent enroll --token-file <path|->\n"
    [[ ! -f "'"$temporary"'/agent-reviewed" ]] || printf "  magnus-agent reviewed-extensions install --file <path> --signature <path> [--allow-rollback]\n";;
  reviewed-extensions) [[ "$3 $4 $6" == "install --file --signature" ]] || exit 2
    printf "%s\n" "${HIVE_TEST_AS:-root}" > "'"$temporary"'/list-context"
    [[ "${HIVE_TEST_AS:-root}" == root ]] || { echo "magnus-agent: reviewed-extensions install must run as root" >&2; exit 1; }
    cp "$5" "'"$temporary"'/received-list"; cp "$7" "'"$temporary"'/received-list.sig"
    [[ ! -f "'"$temporary"'/agent-refuses" ]] || { echo "magnus-agent: reviewed-extension list 5 is lower than the installed 6; pass --allow-rollback to install it" >&2; exit 1; }
    /usr/bin/openssl pkeyutl -verify -pubin -inkey "'"$temporary"'/agent.pub" -rawin -in "$5" -sigfile "$7" >/dev/null 2>&1 || { echo "magnus-agent: the reviewed-extension list signature does not verify with the pinned publisher key" >&2; exit 1; }
    echo "Installed reviewed-extension list.";;
  enroll) [[ "$3 $4" == "--token-file -" ]] || exit 2; token=$(cat); printf "%s" "$token" > "'"$temporary"'/received-token"; printf "%s %s\n" "$(id -u)" "$AGENT_INSTALL_DIR" > "'"$temporary"'/enroll-context"
    [[ "$token" =~ ^mne_[A-Za-z0-9_-]{43}$ ]] || exit 2
    mkdir -p "$AGENT_INSTALL_DIR/identity"; printf "fixture key\n" > "$AGENT_INSTALL_DIR/identity/node.key"; chmod 600 "$AGENT_INSTALL_DIR/identity/node.key"
    echo "Enrolled as node node-1.";;
  identity) if [[ -f "$AGENT_INSTALL_DIR/identity/node.key" ]]; then echo "{\"state\":\"bound\",\"nodeId\":\"node-1\",\"keyFingerprint\":\"SHA256:fixture-node-key\"}"; else echo "{\"state\":\"none\"}"; fi;;
  check) [[ -f "$4" ]];;
  install-service) dir=$4 unit=$6; v=$(jq -r .version "$dir/node_modules/@hivemagnus/magnus-agent/package.json")
    mkdir -p "$dir/versions/$v"; mv "$dir/node_modules" "$dir/versions/$v/"; ln -s "versions/$v" "$dir/current"; ln -s current/node_modules "$dir/node_modules"; printf "[Unit]\n[Service]\nWorkingDirectory=%s\n" "$dir" > "$unit";;
esac'
nodes() { printf '%s\n' "$1" > "$temporary/node-version"; }
export PATH="$bin:$PATH"
agent="$temporary/opt/magnus-agent"
export MAGNUS_AGENT_UNIT="$temporary/magnus-agent.service" MAGNUS_AGENT_HOST_KEY="$temporary/ssh_host_ed25519_key.pub"
ssh-keygen -q -t ed25519 -N '' -f "$temporary/ssh_host_ed25519_key" -C fixture
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 30 -subj /CN=hive.example.com -addext subjectAltName=DNS:hive.example.com \
  -keyout "$temporary/console.key" -out "$temporary/console.crt" 2>/dev/null; chmod 600 "$temporary/console.key"
printf 'NODE_ENV=production\nNODE_MANAGER_SECRET=%s\nRESULT_SIGNING_SECRET=%s\nCOMMAND_RECONCILIATION_SECRET=%s\n' "$node_secret" "$result_secret" "$reconcile_secret" > "$temporary/magnus.env"; chmod 600 "$temporary/magnus.env"
# Real archives exercise extraction and lock validation; only the npm transport is stubbed.
mkdir -p "$temporary/fixtures"
mkdir -p "$temporary/ardent-fixture/package"
printf '{"name":"@hivemagnus/ardent","version":"1.0.0"}\n' > "$temporary/ardent-fixture/package/package.json"
tar -czf "$temporary/fixtures/ardent-1.0.0.tgz" -C "$temporary/ardent-fixture" package
ardent_integrity="sha512-$(openssl dgst -sha512 -binary "$temporary/fixtures/ardent-1.0.0.tgz" | base64 -w0)"
for version in 2.1.1 2.1.2 2.1.3; do
  mkdir -p "$temporary/fixture/package/dist"
  jq -n --arg version "$version" '{name:"@hivemagnus/magnus-agent",version:$version,dependencies:{"fixture-dependency":"1.0.0","@hivemagnus/ardent":"1.0.0"}}' > "$temporary/fixture/package/package.json"
  jq -n --arg ardentIntegrity "$ardent_integrity" --slurpfile package "$temporary/fixture/package/package.json" '{name:$package[0].name,version:$package[0].version,lockfileVersion:3,packages:{"":$package[0],"node_modules/fixture-dependency":{version:"1.0.0",resolved:"https://registry.npmjs.org/fixture-dependency/-/fixture-dependency-1.0.0.tgz",integrity:("sha512-"+("A"*86)+"==")},"node_modules/@hivemagnus/ardent":{version:"1.0.0",resolved:"https://registry.npmjs.org/@hivemagnus/ardent/-/ardent-1.0.0.tgz",integrity:$ardentIntegrity}}}' > "$temporary/fixture/package/npm-shrinkwrap.json"
  touch "$temporary/fixture/package/dist/index.js"
  tar -czf "$temporary/fixtures/magnus-agent-$version.tgz" -C "$temporary/fixture" package
done
integrity() { printf 'sha512-%s' "$(openssl dgst -sha512 -binary "$temporary/fixtures/magnus-agent-$1.tgz" | base64 -w0)"; }
host() { # ACTION REQUEST
  jq -nc --arg action "$1" --argjson request "$2" '{action:$action,installation:"example-suite",magnusAgent:$request}' |
    bash "$ROOT/scripts/suite/magnus-agent-host.sh" > "$temporary/out" 2> "$temporary/err"
}
request() { # VERSION [INTEGRITY]
  jq -nc --arg root "$agent" --arg version "$1" --arg integrity "${2:-$(integrity "$1")}" --arg env "$temporary/magnus.env" --arg cert "$temporary/console.crt" --arg key "$temporary/console.key" \
    '{root:$root,package:{name:"@hivemagnus/magnus-agent",version:$version,integrity:$integrity},controlApiUrl:"https://hive.example.com:4000",hostFqdn:"hive.example.com",
      certificate:{certificate:$cert,key:$key,renewal:"console"},magnusEnvironment:$env}'
}
no_secret() { if /usr/bin/grep -nF -e "$node_secret" -e "$result_secret" -e "$reconcile_secret" "$@" | cut -c1-300 >&2; then fail "A secret appeared in $*"; fi; }

# Node.js: the engines range ^24.22.3 || ^26.13.1.
for case in 'none false' 'v22.12.0 false' 'v24.21.9 false' 'v24.22.1 false' 'v24.22.2 false' 'v24.22.3 true' 'v24.30.0 true' 'v25.0.0 false' 'v26.13.0 false' 'v26.13.1 true' 'v26.12.9 false'; do
  read -r version expected <<< "$case"
  if [[ "$version" == none ]]; then rm -f "$temporary/node-version"; else nodes "$version"; fi
  host magnus-agent-preflight '{}' || fail 'preflight failed'
  [[ $(jq -r '.node.ok // false' "$temporary/out") == "$expected" ]] || fail "Node $version: expected ok=$expected"
done
nodes v22.12.0
if host magnus-agent-install "$(request 2.1.1)"; then fail 'Installed with an old Node.js'; fi
grep -q 'does not satisfy' "$temporary/err" || fail 'The Node.js refusal is unclear'

# Installing Node.js checks NodeSource's key fingerprint.
printf 'KEY\n' > "$temporary/nodesource.asc"
printf '0000000000000000000000000000000000000000\n' > "$temporary/fingerprint"
if host magnus-agent-node '{}'; then fail 'Installed Node.js with a foreign key'; fi
grep -q 'did not match fingerprint' "$temporary/err" || fail 'The key refusal is unclear'
# The pinned key plus another key in the same file is refused: apt would trust both.
printf '6F71F525282841EEDAF851B42F59B5F99B1BE0B4\n1111111111111111111111111111111111111111\n' > "$temporary/fingerprint"
if host magnus-agent-node '{}'; then fail 'Installed Node.js from a keyring with an extra key'; fi
grep -q 'exactly one key expected' "$temporary/err" || fail 'The extra-key refusal is unclear'
# A foreign primary key whose subkey has the pinned fingerprint is refused too.
printf '0000000000000000000000000000000000000000\n' > "$temporary/fingerprint"
pinned=6F71F525282841EEDAF851B42F59B5F99B1BE0B4
if SUB_FPR=$pinned host magnus-agent-node '{}'; then fail 'Accepted the pinned fingerprint as a subkey'; fi
printf '6F71F525282841EEDAF851B42F59B5F99B1BE0B4\n' > "$temporary/fingerprint"
# Another package manager holding apt's lists lock (unattended upgrades after a fresh boot) is
# waited for, not reported as a failed Node.js installation. Every apt call goes through apt_get.
! grep -nE '(^|[;{&|] *)(DEBIAN_FRONTEND=[a-z]+ )?apt-get (update|install|remove)' "$ROOT/scripts/suite/magnus-agent-host.sh" || fail 'An apt call does not wait for the apt lock'
printf '1\n' > "$temporary/apt-locked"
stub apt-get 'while [[ "$1" == -o ]]; do shift 2; done
if [[ "$1" == update && $(cat "'"$temporary"'/apt-locked") -gt 0 ]]; then echo 0 > "'"$temporary"'/apt-locked"; echo "E: Could not get lock /var/lib/apt/lists/lock. It is held by process 42 (unattended-upgr)" >&2; exit 100; fi
if [[ "$1" == update && -f "'"$temporary"'/apt-broken" ]]; then echo "E: The repository is not signed." >&2; exit 100; fi'
(eval "$(sed -n '/^apt_get() {/,/^}/p' "$ROOT/scripts/suite/magnus-agent-host.sh")"
  HIVE_APT_LOCK_RETRY_SECONDS=0 apt_get update -qq) 2> "$temporary/err" || { cat "$temporary/err" >&2; fail 'apt update did not wait for the lock'; }
grep -q 'Waiting for another package manager' "$temporary/err" || fail 'The apt lock wait was not explained'
! grep -q 'Could not get lock' "$temporary/err" || fail 'Printed a lock error it recovered from'
[[ $(grep -c '^apt-get -o DPkg::Lock::Timeout=600 update -qq$' "$log") == 2 ]] || fail 'apt update was not retried once'
touch "$temporary/apt-broken"
if (eval "$(sed -n '/^apt_get() {/,/^}/p' "$ROOT/scripts/suite/magnus-agent-host.sh")"
  HIVE_APT_LOCK_RETRY_SECONDS=0 apt_get update -qq) 2> "$temporary/err"; then fail 'Ignored a failed apt update'; fi
grep -q 'not signed' "$temporary/err" || fail 'Hid the apt update failure'
[[ $(grep -c '^apt-get -o DPkg::Lock::Timeout=600 update -qq$' "$log") == 3 ]] || fail 'Retried an update that failed for another reason'
stub apt-get 'if [[ "$*" == *nodejs* ]]; then echo v24.22.3 > "'"$temporary"'/node-version"; fi'
nodes v22.12.0

# The package must match the pinned integrity.
nodes v24.22.3
if host magnus-agent-install "$(request 2.1.1 "sha512-$(printf 'B%.0s' {1..86})==")"; then fail 'Installed a tarball with another integrity'; fi
grep -q 'does not match the integrity' "$temporary/err" || fail 'The integrity refusal is unclear'
[[ ! -e "$agent/node_modules" ]] || fail 'A refused package was installed'

# A correctly signed top-level package without a shrinkwrap is still refused.
cp "$temporary/fixtures/magnus-agent-2.1.1.tgz" "$temporary/original.tgz"
rm -f "$temporary/fixture/package/npm-shrinkwrap.json"
jq '.version="2.1.1"' "$temporary/fixture/package/package.json" > "$temporary/manifest.json"; mv "$temporary/manifest.json" "$temporary/fixture/package/package.json"
tar -czf "$temporary/fixtures/magnus-agent-2.1.1.tgz" -C "$temporary/fixture" package
if host magnus-agent-install "$(request 2.1.1)"; then fail 'Installed an unlocked agent'; fi
grep -q 'no locked dependency graph' "$temporary/err" || fail 'The missing shrinkwrap refusal is unclear'
[[ ! -e "$agent/node_modules" ]] || fail 'An unlocked package replaced the agent'
cp "$temporary/original.tgz" "$temporary/fixtures/magnus-agent-2.1.1.tgz"
# A complete-looking lock must match the signed package dependencies.
tar -xzf "$temporary/original.tgz" -C "$temporary/fixture"
jq '.packages[""].dependencies={}' "$temporary/fixture/package/npm-shrinkwrap.json" > "$temporary/lock.json"; mv "$temporary/lock.json" "$temporary/fixture/package/npm-shrinkwrap.json"
tar -czf "$temporary/fixtures/magnus-agent-2.1.1.tgz" -C "$temporary/fixture" package
if host magnus-agent-install "$(request 2.1.1)"; then fail 'Installed a mismatched shrinkwrap'; fi
grep -q 'incomplete or does not match' "$temporary/err" || fail 'The lock mismatch refusal is unclear'
cp "$temporary/original.tgz" "$temporary/fixtures/magnus-agent-2.1.1.tgz"

# A fresh install: root-only environment with the credentials, the agent's own service setup.
: > "$log"
host magnus-agent-install "$(request 2.1.1)" || { cat "$temporary/err" >&2; fail 'install failed'; }
jq -e '.version=="2.1.1" and .service=="active" and .changed==true' "$temporary/out" >/dev/null || fail 'install did not report the running version'
[[ $(stat -c %a "$agent/.env") == 600 ]] || fail 'The agent environment is not owner-only'
/usr/bin/grep -qx "NODE_MANAGER_SECRET=$node_secret" "$agent/.env" && /usr/bin/grep -qx "RESULT_SIGNING_SECRET=$result_secret" "$agent/.env" || fail 'The credentials did not reach the agent environment'
/usr/bin/grep -qx "COMMAND_RECONCILIATION_SECRET=$reconcile_secret" "$agent/.env" || fail 'The command reconciliation key did not reach the agent environment'
grep -qx 'CONTROL_API_URL=https://hive.example.com:4000' "$agent/.env" && grep -qx "TLS_CERT_PATH=$temporary/console.crt" "$agent/.env" || fail 'The agent environment is wrong'
! grep -q MAGNUS_AGENT_TLS_RENEWAL "$agent/.env" || fail 'The console certificate was given to the agent to renew'
[[ -L "$agent/current" && -f "$MAGNUS_AGENT_UNIT" ]] || fail 'install-service did not set up the service'
/usr/bin/grep -q 'install-service --dir' "$log" && /usr/bin/grep -q 'check --env-file' "$log" || fail 'The agent was not checked and set up with its own commands'
no_secret "$log" "$temporary/out" "$temporary/err"
grep -qx 'ARDENT_OWNER_USER=hive-agent' "$agent/.env" || fail 'Native runtimes have no non-root owner'
/usr/bin/grep -q 'loginctl enable-linger hive-agent' "$log" && /usr/bin/grep -q 'systemctl start user@1234.service' "$log" || fail 'The native owner user service was not enabled'
[[ -f "$agent.native-owner.json" ]] || fail 'The native owner has no installation ownership record'
staged=$(sed -n 's/^ARDENT_STAGED_PACKAGE=//p' "$agent/.env")
[[ -f "$staged" && $(stat -c %a "$staged") == 644 && $(stat -c %a "$(dirname "$staged")") == 755 ]] || fail 'The native owner cannot read the staged runtime package'
cmp -s "$staged" "$temporary/fixtures/ardent-1.0.0.tgz" || fail 'The staged runtime differs from the signed dependency'
jq -e '.name=="@hivemagnus/ardent" and .version=="1.0.0"' "$(dirname "$staged")/ardent-package.json" >/dev/null || fail 'Native package metadata is missing'
printf 'ARDENT_HOME=%s\n' "$temporary/native-home/.ardent-custom" >> "$agent/.env"
host magnus-agent-install "$(request 2.1.1)" || fail 'repair with native settings failed'

# A failed native terminal authority check neither pauses profiles nor prints credentials.
: > "$log"; touch "$temporary/fail-terminal-preflight"
terminal_request=$(request 2.1.1 | jq --arg script "$(base64 -w0 "$ROOT/scripts/suite/terminal-authority.mjs")" '.terminalRouteScript=$script')
if host magnus-agent-terminal-preflight "$terminal_request"; then fail 'Unavailable terminal authority was accepted'; fi
grep -q 'terminal authority preflight failed' "$temporary/err" || fail 'Terminal route refusal is unclear'
[[ ! -e "$agent/enrollment-maintenance.json" ]] || fail 'The preflight changed profile maintenance state'
! /usr/bin/grep -q '^systemctl .*stop' "$log" || fail 'The failed preflight stopped a profile'
no_secret "$log" "$temporary/out" "$temporary/err"
rm "$temporary/fail-terminal-preflight"

# Repeating changes nothing; a new version upgrades in place; a lost service is repaired.
: > "$log"
host magnus-agent-install "$(request 2.1.1)" || fail 'repeat failed'
jq -e '.changed==false' "$temporary/out" >/dev/null || fail 'A repeat reported a change'
grep -qx "ARDENT_HOME=$temporary/native-home/.ardent-custom" "$agent/.env" || fail 'A repair discarded the native runtime configuration'
! /usr/bin/grep -q '^npm ' "$log" && ! /usr/bin/grep -q 'install-service' "$log" && ! /usr/bin/grep -q 'systemctl restart' "$log" || fail 'A repeat reinstalled or restarted'
cp "$agent/.env" "$temporary/environment.before"
sed -i 's/^ARDENT_OWNER_USER=.*/ARDENT_OWNER_USER=root/' "$agent/.env"
if host magnus-agent-install "$(request 2.1.1)"; then fail 'Accepted root as the native runtime owner'; fi
grep -q 'non-root owner' "$temporary/err" || fail 'Root runtime ownership refusal is unclear'
cp "$temporary/environment.before" "$agent/.env"
cp "$agent.native-owner.json" "$temporary/owner.before"
jq '.uid=9876' "$temporary/owner.before" > "$agent.native-owner.json"
if host magnus-agent-install "$(request 2.1.1)"; then fail 'Accepted a replaced native owner identity'; fi
grep -q 'owner UID changed' "$temporary/err" || fail 'Replaced native owner identity refusal is unclear'
if host magnus-agent-ardent-review "$(request 2.1.1)"; then fail 'Reviewed a replaced native owner identity'; fi
grep -q 'identity differs from its completed installation record' "$temporary/err" || fail 'Enrollment owner identity refusal is unclear'
cp "$temporary/owner.before" "$agent.native-owner.json"
printf 'changed\n' > "$staged"
if host magnus-agent-install "$(request 2.1.1)"; then fail 'Accepted a changed staged runtime'; fi
grep -q 'staged Ardent package changed' "$temporary/err" || fail 'Changed native artifact refusal is unclear'
cp "$temporary/fixtures/ardent-1.0.0.tgz" "$staged"
touch "$temporary/fail-ci"
if host magnus-agent-install "$(request 2.1.2)"; then fail 'Accepted a failed locked install'; fi
grep -q 'npm EINTEGRITY' "$temporary/err" || fail 'The dependency error code was hidden'
! grep -q 'private diagnostic' "$temporary/err" || fail 'Raw npm diagnostics were exposed'
[[ $(readlink "$agent/current") == versions/2.1.1 ]] || fail 'A failed locked install switched the active agent'
rm "$temporary/fail-ci"
# Exercise the post-upgrade selector with the real host installer, including --yes.
# Only package/network/systemd transports use the existing fixture; enrollment is forbidden.
post_upgrade_host() (
  source "$ROOT/scripts/suite/post-upgrade.sh"
  local fixture_target_version=$1
  jq -n '{components:{magnus:{host:"control"}},console:{host:"control"},bootstrap:{},hosts:{control:{target:"local"}}}' > "$temporary/post-upgrade.json"
  HIVE_CONFIG=$temporary/post-upgrade.json HIVE_CONFIRMED=true
  hive_magnus_agent_release() { jq -nc --arg version "$fixture_target_version" '{version:$version}'; }
  hive_magnus_node_keys_only() { return 1; }
  hive_post_upgrade_run() {
    [[ "$HIVE_CONFIRMED" == true ]] || fail 'The fixture lost --yes'
    case "$*" in
      'magnus-agent status') jq -nc --arg version "$(jq -r .version "$agent/node_modules/@hivemagnus/magnus-agent/package.json")" '{installedVersion:$version}';;
      'magnus-agent install') host magnus-agent-install "$(request "$fixture_target_version")";;
      *) touch "$temporary/unexpected-enrollment"; fail "Package maintenance requested enrollment authority: $*";;
    esac
  }
  hive_post_upgrade_agent
)
# A deliberately LIMITED existing agent keeps disabled supervision during an actual upgrade.
printf 'MAGNUS_EXECUTION_SUPERVISOR_ENABLED=false\nMAGNUS_CRON_ENABLED=false\n' >> "$agent/.env"
post_upgrade_host 2.1.2 || { cat "$temporary/err" >&2; fail 'Limited post-upgrade failed'; }
[[ ! -e "$temporary/unexpected-enrollment" && $(readlink "$agent/current") == versions/2.1.2 ]] || fail 'Limited update attempted enrollment or failed to upgrade'
grep -qx 'MAGNUS_EXECUTION_SUPERVISOR_ENABLED=false' "$agent/.env" || fail 'Post-upgrade elevated a LIMITED node'
grep -qx 'MAGNUS_CRON_ENABLED=false' "$agent/.env" || fail 'Post-upgrade enabled LIMITED node cron'
! grep -q '^MAGNUS_AGENT_MANAGED_TERMINAL_USER=' "$agent/.env" || fail 'Post-upgrade enabled a LIMITED node terminal'
host magnus-agent-install "$(request 2.1.2)" || { cat "$temporary/err" >&2; fail 'upgrade failed'; }
[[ $(readlink "$agent/current") == versions/2.1.2 && $(jq -r .version "$temporary/out") == 2.1.2 ]] || fail 'The upgrade did not switch versions'
rm -f "$temporary/active"; : > "$log"
host magnus-agent-install "$(request 2.1.2)" || fail 'repair failed'
/usr/bin/grep -q 'systemctl restart' "$log" || fail 'A stopped service was not restarted'

# Full enrollment explicitly repairs disabled supervision and configures its selected terminal
# identity; an ordinary repair preserves an operator's disabled supervisor.
printf 'MAGNUS_EXECUTION_SUPERVISOR_ENABLED=false\n' >> "$agent/.env"
host magnus-agent-install "$(request 2.1.2 | jq -c '.terminalUser="terminal-fixture"')" || fail 'ordinary repair failed'
grep -qx 'MAGNUS_EXECUTION_SUPERVISOR_ENABLED=false' "$agent/.env" || fail 'Ordinary repair enabled disabled supervision'
! grep -q '^MAGNUS_AGENT_MANAGED_TERMINAL_USER=' "$agent/.env" || fail 'Disabled supervision configured a terminal'
host magnus-agent-install "$(request 2.1.2 | jq -c '.terminalUser="terminal-fixture" | .enableSupervisor=true')" || fail 'Full enrollment runtime setup failed'
grep -qx 'MAGNUS_EXECUTION_SUPERVISOR_ENABLED=true' "$agent/.env" || fail 'Full enrollment did not enable supervision'
grep -qx 'MAGNUS_AGENT_MANAGED_TERMINAL_USER=terminal-fixture' "$agent/.env" || fail 'Full enrollment did not configure its terminal identity'
host magnus-agent-install "$(request 2.1.2)" || fail 'Managed terminal repair failed'
grep -qx 'MAGNUS_AGENT_MANAGED_TERMINAL_USER=terminal-fixture' "$agent/.env" || fail 'A repair discarded the managed terminal identity'
# A fully enrolled agent also uses package maintenance. Its supervisor and terminal identity
# remain enabled; existing cron service configuration is never reinstalled or reconfigured.
sed -i 's/^MAGNUS_CRON_ENABLED=false$/MAGNUS_CRON_ENABLED=true/' "$agent/.env"
: > "$log"
post_upgrade_host 2.1.3 || { cat "$temporary/err" >&2; fail 'Full-node post-upgrade failed'; }
[[ $(readlink "$agent/current") == versions/2.1.3 ]] || fail 'Full-node package was not upgraded'
grep -qx 'MAGNUS_EXECUTION_SUPERVISOR_ENABLED=true' "$agent/.env" || fail 'Full-node post-upgrade disabled supervision'
grep -qx 'MAGNUS_CRON_ENABLED=true' "$agent/.env" || fail 'Full-node post-upgrade disabled cron'
grep -qx 'MAGNUS_AGENT_MANAGED_TERMINAL_USER=terminal-fixture' "$agent/.env" || fail 'Full-node post-upgrade lost the terminal identity'
! grep -Eq '^(apt-get|crontab) |^systemctl (enable|start|restart).*cron|^docker .*trust add ' "$log" || fail 'Package maintenance changed full-node policy'

# Credentials for another host arrive in the request, never as an argument.
host magnus-agent-install "$(request 2.1.2 | jq -c 'del(.magnusEnvironment)')" && fail 'Installed without credentials' || true
grep -q 'credentials are missing' "$temporary/err" || fail 'Missing credentials were not refused'
/usr/bin/jq -nc --arg action magnus-agent-install --argjson request "$(request 2.1.2 | jq -c 'del(.magnusEnvironment)')" --arg node "${node_secret}x" --arg result "${result_secret}x" \
  '{action:$action,installation:"example-suite",magnusAgent:$request,secret:{NODE_MANAGER_SECRET:$node,RESULT_SIGNING_SECRET:$result}}' | bash "$ROOT/scripts/suite/magnus-agent-host.sh" > "$temporary/out" 2>&1 || fail 'A remote-style install failed'
/usr/bin/grep -qx "NODE_MANAGER_SECRET=${node_secret}x" "$agent/.env" || fail 'Credentials from the request were not written'
# A Magnus host without a reconciliation key (an older installation) gives the agent none.
! /usr/bin/grep -q '^COMMAND_RECONCILIATION_SECRET=' "$agent/.env" || fail 'An absent reconciliation key was written'
/usr/bin/jq -nc --arg action magnus-agent-install --argjson request "$(request 2.1.2 | jq -c 'del(.magnusEnvironment)')" --arg node "$node_secret" --arg result "$result_secret" --arg reconcile "$reconcile_secret" \
  '{action:$action,installation:"example-suite",magnusAgent:$request,secret:{NODE_MANAGER_SECRET:$node,RESULT_SIGNING_SECRET:$result,COMMAND_RECONCILIATION_SECRET:$reconcile}}' | bash "$ROOT/scripts/suite/magnus-agent-host.sh" > "$temporary/out" 2>&1 || fail 'A remote-style install with a reconciliation key failed'
/usr/bin/grep -qx "COMMAND_RECONCILIATION_SECRET=$reconcile_secret" "$agent/.env" || fail 'The reconciliation key from the request was not written'
if /usr/bin/jq -nc --arg action magnus-agent-install --argjson request "$(request 2.1.2 | jq -c 'del(.magnusEnvironment)')" --arg node "$node_secret" --arg result "$result_secret" \
  '{action:$action,installation:"example-suite",magnusAgent:$request,secret:{NODE_MANAGER_SECRET:$node,RESULT_SIGNING_SECRET:$result,COMMAND_RECONCILIATION_SECRET:"too-short"}}' | bash "$ROOT/scripts/suite/magnus-agent-host.sh" > "$temporary/out" 2>&1; then fail 'A short reconciliation key was accepted'; fi
grep -q 'shorter than 32 characters' "$temporary/out" || fail 'The short reconciliation key refusal is unclear'
/usr/bin/grep -qx "COMMAND_RECONCILIATION_SECRET=$reconcile_secret" "$agent/.env" || fail 'A refused key replaced the agent environment'
# The Magnus host hands over all three node credentials for an agent on another host.
host magnus-agent-secrets "$(jq -nc --arg env "$temporary/magnus.env" '{magnusEnvironment:$env}')" || fail 'Reading the node credentials failed'
/usr/bin/jq -e --arg node "$node_secret" --arg result "$result_secret" --arg reconcile "$reconcile_secret" '.=={NODE_MANAGER_SECRET:$node,RESULT_SIGNING_SECRET:$result,COMMAND_RECONCILIATION_SECRET:$reconcile}' "$temporary/out" >/dev/null || fail 'The node credentials are incomplete'
: > "$temporary/out"
no_secret "$temporary/out"

host magnus-agent-host-key '{}' && [[ $(jq -r .fingerprint "$temporary/out") == SHA256:* ]] || fail 'The host key fingerprint was not read'
mkdir -p "$temporary/native-home/.ardent-custom/profiles/assistant"
host magnus-agent-remove "$(jq -nc --arg root "$agent" '{root:$root}')" || fail 'remove failed'
[[ ! -e "$agent" && ! -e "$MAGNUS_AGENT_UNIT" && ! -e "$agent-artifacts" ]] || fail 'remove left the agent or its staged packages behind'
[[ -f "$agent.native-owner.json" && -f "$temporary/native-user-created" && -d "$temporary/native-home/.ardent-custom/profiles/assistant" ]] || fail 'Removal orphaned or deleted the account that owns native profiles'
jq -e '.agentRemovedAt|type=="string"' "$agent.native-owner.json" >/dev/null || fail 'The kept ownership record does not say the agent was removed'
jq -e 'any(.kept[]; .code=="profiles")' "$temporary/out" >/dev/null || fail 'The kept profiles were not reported'
/usr/bin/grep -q 'systemctl disable --now magnus-agent' "$log" || fail 'remove did not stop the service'
rm -rf "$temporary/native-home/.ardent-custom"

# The controller: no agent port, no install; Node.js without consent, no install.
jq -n --arg dir "$temporary/install" '{schema:1,installation:"example-suite",origin:"https://hive.example.com",hosts:{control:{target:"local",directory:$dir}},
  components:{magnus:{host:"control"}},agents:[],inference:[],console:{host:"control"},bootstrap:{certificateFile:"/etc/hive/tls/console.crt",privateKeyFile:"/etc/hive/tls/console.key"}}' > "$temporary/config.json"
mkdir -p "$temporary/controller-tmp"
controller() { (
  printf '%s\n' "$BASHPID" > "$temporary/controller.pid"
  export TMPDIR=$temporary/controller-tmp
  export HIVE_ROOT=$ROOT; source "$ROOT/scripts/suite/controller.sh"; source "$ROOT/scripts/suite/magnus-gateway.sh"; source "$ROOT/scripts/suite/magnus-agent.sh"
  HIVE_CONFIG=$temporary/config.json HIVE_MANIFEST=$temporary/release.json HIVE_VERSION=9.9.9 HIVE_ID=example-suite
  HIVE_AGENT_TARGET=${HIVE_AGENT_TARGET:-} HIVE_AGENT_SSH_CONFIG='' HIVE_AGENT_SUDO_FILE='' HIVE_AGENT_INSTALL_NODE=false HIVE_AGENT_TRUST=${HIVE_AGENT_TRUST:-false} HIVE_CONFIRMED=true
  if [[ -n "${CHECKLIST_CALLS:-}" ]]; then
    source "$ROOT/scripts/suite/setup-checklist.sh"
    hive_checklist_recorded() { printf '%s\n' '[{"id":"magnus-agent-enrolled","status":"pending"}]'; }
    hive_registry_write() { printf '%s %s\n' "$1" "$2" >> "$CHECKLIST_CALLS"; }
  fi
  hive_magnus_agent "$@"
) < /dev/null > "$temporary/controller.log" 2>&1; }
jq -n '{components:{magnus:{agentPackage:{name:"@hivemagnus/magnus-agent",version:"2.1.1",integrity:("sha512-"+("A"*86)+"==")}}}}' > "$temporary/release.json"
if controller install; then fail 'Installed without an agent port'; fi
grep -q 'publishes no Magnus agent port' "$temporary/controller.log" || fail 'The missing agent port refusal is unclear'
jq '.console.nativeListeners=[{port:4000,component:"magnus"}]' "$temporary/config.json" > "$temporary/next.json"; mv "$temporary/next.json" "$temporary/config.json"
rm -f "$temporary/node-version"
if controller install; then fail 'Installed without Node.js'; fi
grep -q "Node.js was not installed. Install it yourself" "$temporary/controller.log" && grep -q 6F71F525282841EEDAF851B42F59B5F99B1BE0B4 "$temporary/controller.log" || { cat "$temporary/controller.log" >&2; fail "No manual alternative without consent"; }
jq 'del(.components.magnus.agentPackage)' "$temporary/release.json" > "$temporary/next.json"; mv "$temporary/next.json" "$temporary/release.json"; nodes v24.22.3
if controller install; then fail 'Installed from a release with no pinned package'; fi
grep -q 'pins no Magnus agent package' "$temporary/controller.log" || fail 'The missing pin refusal is unclear'
no_secret "$log" "$temporary/controller.log"
# A fleet host over SSH: the credentials stream from the Magnus host through an owner-only file
# and standard input only, then Magnus accepts the heartbeat and the node is reported.
stub ssh 'exec bash -c "${@: -1}"'
# Magnus without per-node credentials unless a test writes its answers: today's flow.
credential_answers='if [[ "$*" == *HIVE_NODE_CREDENTIAL_MODE=inspect* ]]; then cat "'"$temporary"'/credential-inspect" 2>/dev/null || echo "{\"supported\":false}"; exit; fi
if [[ "$*" == *HIVE_NODE_CREDENTIAL_MODE=issue* ]]; then [[ -f "'"$temporary"'/credential-issue" ]] || exit 1; cat "'"$temporary"'/credential-issue"; exit; fi
'
stub docker "$credential_answers"'printf "{\"id\":\"node-1\",\"name\":\"node-1.example.com\",\"status\":\"ONLINE\",\"lastHeartbeatAt\":\"%s\"}\n" "$(date -u +%Y-%m-%dT%H:%M:%S.000Z)"'
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 30 -subj /CN=node-1.example.com -addext subjectAltName=DNS:node-1.example.com \
  -keyout "$temporary/node.key" -out "$temporary/node.crt" 2>/dev/null
stub tailscale 'case "$1" in status) echo "{\"Self\":{\"DNSName\":\"node-1.example.com.\"},\"CertDomains\":[\"node-1.example.com\"]}";;
  cert) shift; while (($# > 1)); do case "$1" in --cert-file) cp "'"$temporary"'/node.crt" "$2"; shift;; --key-file) cp "'"$temporary"'/node.key" "$2"; shift;; esac; shift; done;; esac'
mkdir -p "$temporary/install/config"; cp "$temporary/magnus.env" "$temporary/install/config/magnus.env"
jq '.hosts.fleet={target:"deploy@node-1.example.com",directory:"/opt/magnus-agent"}' "$temporary/config.json" > "$temporary/next.json"; mv "$temporary/next.json" "$temporary/config.json"
jq --arg i "$(integrity 2.1.1)" '.components.magnus.agentPackage={name:"@hivemagnus/magnus-agent",version:"2.1.1",integrity:$i}' "$temporary/release.json" > "$temporary/next.json"; mv "$temporary/next.json" "$temporary/release.json"
rm -f "$temporary/active"; : > "$log"
CHECKLIST_CALLS=$temporary/checklist-calls HIVE_MAGNUS_AGENT_ROOT=$agent HIVE_AGENT_TARGET=fleet controller install || { cat "$temporary/controller.log" >&2; fail 'A fleet host install failed'; }
[[ ! -s "$temporary/checklist-calls" ]] || fail 'An agent on a fleet host settled the Magnus host checklist item'
grep -q 'Magnus accepted the heartbeat: node node-1 (node-1.example.com), ONLINE' "$temporary/controller.log" || { cat "$temporary/controller.log" >&2; fail 'The accepted heartbeat was not reported'; }
/usr/bin/grep -qx "NODE_MANAGER_SECRET=$node_secret" "$agent/.env" && grep -qx 'MAGNUS_AGENT_TLS_RENEWAL=tailscale' "$agent/.env" && grep -qx 'HOST_FQDN=node-1.example.com' "$agent/.env" || fail 'The fleet host environment is wrong'
[[ $(stat -c %a "$agent/certs/agent.key") == 600 ]] || fail 'The tailscale key is not owner-only'
no_secret "$log" "$temporary/controller.log"
# A Magnus without per-node credentials: today's flow exactly, with no token and no node key.
! /usr/bin/grep -q 'HIVE_NODE_CREDENTIAL_MODE=issue' "$log" && [[ ! -e "$agent/identity" ]] || fail 'A Magnus without node credentials was asked for a token'
! /usr/bin/grep -q 'Node key' "$temporary/controller.log" && ! /usr/bin/grep -q 'HIVE_AGENT_ENTRY\|identity show' "$log" || { cat "$temporary/controller.log" >&2; fail 'The legacy flow changed'; }
# With the web terminal gateway, the host key read on the host is approved; the gateway's audit
# record goes to an owner-only log, not the terminal, and remove --trust revokes it.
jq -n '{services:{"magnus-gateway":{}}}' > "$temporary/install/compose.json"
jq '.components["magnus-gateway"]={host:"control"}' "$temporary/config.json" > "$temporary/next.json"; mv "$temporary/next.json" "$temporary/config.json"
: > "$log"
HIVE_MAGNUS_AGENT_ROOT=$agent HIVE_AGENT_TARGET=fleet HIVE_AGENT_TRUST=true controller install || { cat "$temporary/controller.log" >&2; fail 'An install with approval failed'; }
/usr/bin/grep -q 'trust add --node-id node-1 --host node-1.example.com --fingerprint SHA256:.* --approved-by .* --approval-ref magnus-agent-install' "$log" || fail 'The host key was not approved with the gateway CLI'
/usr/bin/grep -q 'The web terminal can open sessions on this node' "$temporary/controller.log" || fail 'The approval was not reported'
fingerprint=$(sed -n 's/^Host key read on fleet: //p' "$temporary/controller.log")
! /usr/bin/grep -q '^{' "$temporary/controller.log" || fail 'A raw audit record reached the terminal'
[[ $(stat -c %a "$temporary/magnus-trust.log") == 600 ]] && /usr/bin/grep -q '^{' "$temporary/magnus-trust.log" || fail 'The audit record was not kept in the owner-only log'
# status is one JSON document, with the node's web terminal approval in it.
stub docker "$credential_answers"'case "$*" in *"trust list"*) echo "{\"nodeId\":\"node-1\",\"host\":\"node-1.example.com\",\"port\":22,\"fingerprints\":[\"SHA256:example\"]}";;
  *) printf "{\"id\":\"node-1\",\"name\":\"node-1.example.com\",\"status\":\"ONLINE\",\"lastHeartbeatAt\":\"%s\"}\n" "$(date -u +%Y-%m-%dT%H:%M:%S.000Z)";; esac'
HIVE_MAGNUS_AGENT_ROOT=$agent HIVE_AGENT_TARGET=fleet controller status || { cat "$temporary/controller.log" >&2; fail 'status failed'; }
/usr/bin/jq -e '.service=="active" and .node.status=="ONLINE" and .webTerminalApproval.nodeId=="node-1"' "$temporary/controller.log" >/dev/null || { cat "$temporary/controller.log" >&2; fail 'status is not one JSON document with the approval'; }
# Run again unattended: nothing changes, the service keeps running, the approval is not repeated.
stub docker "$credential_answers"'case "$*" in *"trust list"*) echo "{\"nodeId\":\"node-1\",\"host\":\"node-1.example.com\",\"port\":22,\"fingerprints\":[\"'"$fingerprint"'\"]}";;
  *) printf "{\"id\":\"node-1\",\"name\":\"node-1.example.com\",\"status\":\"ONLINE\",\"lastHeartbeatAt\":\"%s\"}\n" "$(date -u +%Y-%m-%dT%H:%M:%S.000Z)";; esac'
: > "$log"
HIVE_MAGNUS_AGENT_ROOT=$agent HIVE_AGENT_TARGET=fleet controller install || { cat "$temporary/controller.log" >&2; fail 'A repeated install failed'; }
! /usr/bin/grep -q 'systemctl restart\|trust add' "$log" || fail 'A repeated install restarted the service or approved again'
/usr/bin/grep -q 'already up to date and left running' "$temporary/controller.log" && /usr/bin/grep -q 'approval of this host key is already in place' "$temporary/controller.log" || { cat "$temporary/controller.log" >&2; fail 'A repeated install did not say nothing changed'; }
: > "$log"
HIVE_MAGNUS_AGENT_ROOT=$agent HIVE_AGENT_TARGET=fleet HIVE_AGENT_TRUST=true controller remove || { cat "$temporary/controller.log" >&2; fail 'remove with --trust failed'; }
/usr/bin/grep -q 'trust remove --node-id node-1 --approved-by .* --approval-ref magnus-agent-remove' "$log" || fail 'The approval was not revoked with the gateway CLI arguments'
[[ ! -e "$agent" ]] || fail 'remove kept the agent'

# Per-node credentials: a new agent on a fleet host gets its own key with a one-time token.
token="mne_obviously-fake-enrollment-token-$(printf 'x%.0s' {1..11})"
no_token() { if /usr/bin/grep -rnF -e "$token" "$@" | cut -c1-300 >&2; then fail "The enrollment token appeared in $*"; fi; }
touch "$temporary/agent-node-credentials"
printf '{"supported":true,"mode":"compat","node":null,"credential":{"state":"none","origin":null,"keyFingerprint":null}}\n' > "$temporary/credential-inspect"
jq -n --arg token "$token" '{nodeId:"node-1",registered:true,enrollmentToken:$token,expiresAt:"2030-01-01T00:00:00.000Z"}' > "$temporary/credential-issue"
stub docker "$credential_answers"'printf "{\"id\":\"node-1\",\"name\":\"node-1.example.com\",\"status\":\"ONLINE\",\"lastHeartbeatAt\":\"%s\",\"nodeCredential\":{\"state\":\"active\",\"keyFingerprint\":\"SHA256:fixture-node-key\"}}\n" "$(date -u +%Y-%m-%dT%H:%M:%S.000Z)"'
jq 'del(.components["magnus-gateway"])' "$temporary/config.json" > "$temporary/next.json"; mv "$temporary/next.json" "$temporary/config.json"
rm -f "$temporary/active"; : > "$log"
HIVE_MAGNUS_AGENT_ROOT=$agent HIVE_AGENT_TARGET=fleet controller install || { cat "$temporary/controller.log" >&2; fail 'A new agent was not enrolled with a token'; }
[[ $(cat "$temporary/received-token") == "$token" ]] || fail 'The enroll command did not receive the issued token'
[[ $(cat "$temporary/enroll-context") == "0 $agent" ]] || fail 'The enroll command did not run as the service account in the agent directory'
[[ -f "$agent/identity/node.key" && $(stat -c %a "$agent/identity/node.key") == 600 ]] || fail 'The node key is missing or not owner-only'
/usr/bin/grep -q 'HIVE_NODE_CREDENTIAL_MODE=inspect' "$log" && /usr/bin/grep -q 'HIVE_NODE_CREDENTIAL_MODE=issue' "$log" || fail 'The token was not issued on the Magnus host'
[[ $(/usr/bin/grep -n 'HIVE_AGENT_ENTRY\|--input-type=module -e import' "$log" | head -n 1 | cut -d: -f1) -lt $(/usr/bin/grep -n 'install-service' "$log" | cut -d: -f1) ]] || fail 'The service was set up before the node was enrolled'
/usr/bin/grep -qx "NODE_MANAGER_SECRET=$node_secret" "$agent/.env" && /usr/bin/grep -qx "RESULT_SIGNING_SECRET=$result_secret" "$agent/.env" || fail 'An enrolled agent lost the shared secrets that mixed fleets still need'
/usr/bin/grep -q 'enrolled with a one-time token' "$temporary/controller.log" && /usr/bin/grep -q 'Node key fingerprint: SHA256:fixture-node-key (node node-1)' "$temporary/controller.log" ||
  { cat "$temporary/controller.log" >&2; fail 'The bound key fingerprint was not reported'; }
[[ $(/usr/bin/tail -n 1 "$temporary/controller.log") == 'Node key fingerprint: '* ]] || fail 'The fingerprint is not the last line'
# Never an argument of any process, never in output or a leftover file.
no_token "$log" "$temporary/controller.log" "$temporary/controller-tmp" "$agent"
no_secret "$log" "$temporary/controller.log"
[[ -z $(ls -A "$temporary/controller-tmp") ]] || { ls -la "$temporary/controller-tmp" >&2; fail 'Temporary files were left behind'; }

# Rerun: the node has its key, so nothing is issued or enrolled; the fingerprint is reported.
rm -f "$temporary/received-token"; : > "$log"
HIVE_MAGNUS_AGENT_ROOT=$agent HIVE_AGENT_TARGET=fleet controller install || { cat "$temporary/controller.log" >&2; fail 'A rerun on an enrolled node failed'; }
! /usr/bin/grep -q 'HIVE_NODE_CREDENTIAL_MODE=issue' "$log" && [[ ! -e "$temporary/received-token" ]] || fail 'A rerun issued a token or enrolled again'
/usr/bin/grep -q 'Node key: SHA256:fixture-node-key (bound); it is kept' "$temporary/controller.log" && /usr/bin/grep -q 'Node key fingerprint: SHA256:fixture-node-key' "$temporary/controller.log" ||
  { cat "$temporary/controller.log" >&2; fail 'A rerun did not report the kept key'; }

# An existing agent without a key is left to Magnus's automatic upgrade: no token.
rm -rf "$agent/identity"; : > "$log"
HIVE_MAGNUS_AGENT_ROOT=$agent HIVE_AGENT_TARGET=fleet controller install || { cat "$temporary/controller.log" >&2; fail 'An existing agent update failed'; }
! /usr/bin/grep -q 'HIVE_NODE_CREDENTIAL_MODE=issue' "$log" && [[ ! -e "$temporary/received-token" ]] || fail 'An existing agent was enrolled with a token'
/usr/bin/grep -q 'binds its own key after the update' "$temporary/controller.log" || { cat "$temporary/controller.log" >&2; fail 'The automatic binding was not explained'; }

# A failed enrollment starts no service and leaves the token nowhere; a rerun issues a new one.
host magnus-agent-remove "$(jq -nc --arg root "$agent" '{root:$root}')" || fail 'remove failed'
touch "$temporary/fail-enroll"; : > "$log"
if HIVE_MAGNUS_AGENT_ROOT=$agent HIVE_AGENT_TARGET=fleet controller install; then fail 'A failed enrollment was reported as installed'; fi
/usr/bin/grep -q 'ENROLLMENT_TOKEN_EXPIRED' "$temporary/controller.log" && /usr/bin/grep -q 'the service was not started' "$temporary/controller.log" || { cat "$temporary/controller.log" >&2; fail 'The enrollment failure is unclear'; }
[[ ! -e "$MAGNUS_AGENT_UNIT" && ! -e "$agent/identity/node.key" ]] || fail 'A failed enrollment started a service or left a key'
no_token "$log" "$temporary/controller.log" "$temporary/controller-tmp" "$agent"
[[ -z $(ls -A "$temporary/controller-tmp") ]] || fail 'A failed enrollment left temporary files'
rm "$temporary/fail-enroll"
# An interrupt while the token is on its way: every copy on the controller is removed.
touch "$temporary/hold-enroll"; rm -f "$temporary/enroll-reached"
HIVE_MAGNUS_AGENT_ROOT=$agent HIVE_AGENT_TARGET=fleet controller install & interrupted=$!
for _ in $(seq 1 300); do [[ -f "$temporary/enroll-reached" ]] && break; sleep 0.1; done
[[ -f "$temporary/enroll-reached" ]] || fail 'The interrupt fixture never reached enrollment'
/usr/bin/grep -rlqF -e "$token" "$temporary/controller-tmp" || fail 'The fixture did not hold the token in flight'
{ kill -TERM "$(cat "$temporary/controller.pid")"; wait "$interrupted"; } 2>/dev/null || true
touch "$temporary/release-enroll"; sleep 1
no_token "$temporary/controller-tmp"
[[ -z $(ls -A "$temporary/controller-tmp") ]] || { ls -la "$temporary/controller-tmp" >&2; fail 'An interrupt left temporary files'; }
rm -f "$temporary/hold-enroll" "$temporary/release-enroll"
# The rerun after both enrolls with a new token.
rm -f "$temporary/received-token"; : > "$log"
HIVE_MAGNUS_AGENT_ROOT=$agent HIVE_AGENT_TARGET=fleet controller install || { cat "$temporary/controller.log" >&2; fail 'The rerun after a failed enrollment failed'; }
[[ -f "$temporary/received-token" && -f "$agent/identity/node.key" ]] || fail 'The rerun did not enroll'

# A Magnus with node credentials but an agent version without them: the shared secret, as before.
host magnus-agent-remove "$(jq -nc --arg root "$agent" '{root:$root}')" || fail 'remove failed'
rm -f "$temporary/agent-node-credentials" "$temporary/received-token"; : > "$log"
HIVE_MAGNUS_AGENT_ROOT=$agent HIVE_AGENT_TARGET=fleet controller install || { cat "$temporary/controller.log" >&2; fail 'An agent without node credentials failed'; }
[[ ! -e "$temporary/received-token" && ! -e "$agent/identity" ]] || fail 'An agent without node credentials was enrolled'
/usr/bin/grep -q 'cannot enroll with a token' "$temporary/controller.log" || { cat "$temporary/controller.log" >&2; fail 'The unused token was not explained'; }
no_token "$log" "$temporary/controller.log" "$temporary/controller-tmp"

# Magnus 3.0.0 pinned: node keys only. No fleet-wide secret reaches an agent, every agent without a
# key is enrolled with a one-time token (read with enroll --token-file -), and an existing agent
# keeps the secret lines it has.
no_secret_in() { if /usr/bin/grep -rlF -e "$node_secret" -e "$result_secret" -e "$reconcile_secret" "$@" >&2; then fail "A secret appeared under $*"; fi; }
secret_lines() { /usr/bin/grep -E '^(NODE_MANAGER_SECRET|RESULT_SIGNING_SECRET|COMMAND_RECONCILIATION_SECRET)=' "$agent/.env" || true; }
host magnus-agent-remove "$(jq -nc --arg root "$agent" '{root:$root}')" || fail 'remove failed'
# The host refuses a new agent without a token, and writes no secret even when a request carries one.
if host magnus-agent-install "$(request 2.1.1 | jq -c '.nodeKeysOnly=true')"; then fail 'A keys-only agent was installed without a token or key'; fi
grep -q 'needs a one-time enrollment token, and none was given' "$temporary/err" || fail 'The missing token refusal is unclear'
[[ ! -e "$agent/.env" && ! -e "$MAGNUS_AGENT_UNIT" ]] || fail 'A refused keys-only install changed the host'
touch "$temporary/agent-node-credentials" "$temporary/agent-token-file"; rm -f "$temporary/received-token"; : > "$log"
/usr/bin/jq -nc --arg action magnus-agent-install --argjson request "$(request 2.1.1 | jq -c '.nodeKeysOnly=true | .nodeCredentials="token"')" --arg node "$node_secret" --arg result "$result_secret" --arg reconcile "$reconcile_secret" --arg token "$token" \
  '{action:$action,installation:"example-suite",magnusAgent:$request,secret:{NODE_MANAGER_SECRET:$node,RESULT_SIGNING_SECRET:$result,COMMAND_RECONCILIATION_SECRET:$reconcile,enrollmentToken:$token}}' |
  bash "$ROOT/scripts/suite/magnus-agent-host.sh" > "$temporary/out" 2> "$temporary/err" || { cat "$temporary/err" >&2; fail 'A keys-only install with a token failed'; }
[[ -z $(secret_lines) ]] || fail 'A keys-only install wrote a fleet-wide node secret'
[[ $(cat "$temporary/received-token") == "$token" && -f "$agent/identity/node.key" ]] || fail 'The keys-only agent was not enrolled'
/usr/bin/grep -q 'enroll --token-file -' "$log" && ! /usr/bin/grep -q 'HIVE_AGENT_ENTRY\|--input-type=module -e import' "$log" || fail 'The enrollment did not use enroll --token-file - without the wrapper'
no_token "$log" "$temporary/out" "$temporary/err" "$agent"; no_secret "$log" "$temporary/out" "$temporary/err"; no_secret_in "$agent"
host magnus-agent-remove "$(jq -nc --arg root "$agent" '{root:$root}')" || fail 'remove failed'
# The controller with a release pinning Magnus 3.0.0: a new fleet agent.
cp "$temporary/release.json" "$temporary/release-2.json"
jq '.components.magnus.version="3.0.0"' "$temporary/release-2.json" > "$temporary/release.json"
rm -f "$temporary/received-token"; : > "$log"
HIVE_MAGNUS_AGENT_ROOT=$agent HIVE_AGENT_TARGET=fleet controller install || { cat "$temporary/controller.log" >&2; fail 'A keys-only fleet agent was not installed'; }
[[ -z $(secret_lines) && $(cat "$temporary/received-token") == "$token" ]] || fail 'The keys-only fleet agent got a secret or no token'
/usr/bin/grep -q 'Node key fingerprint: SHA256:fixture-node-key' "$temporary/controller.log" || { cat "$temporary/controller.log" >&2; fail 'The keys-only key was not reported'; }
no_token "$log" "$temporary/controller.log" "$temporary/controller-tmp" "$agent"; no_secret "$log" "$temporary/controller.log"; no_secret_in "$temporary/controller-tmp" "$agent"
[[ -z $(ls -A "$temporary/controller-tmp") ]] || fail 'A keys-only install left temporary files'
# An existing agent (installed before, with the secrets) without a key: enrolled with a token, its secret lines kept as they are.
printf 'NODE_MANAGER_SECRET=%s\nRESULT_SIGNING_SECRET=%s\nCOMMAND_RECONCILIATION_SECRET=%s\n' "$node_secret" "$result_secret" "$reconcile_secret" >> "$agent/.env"
secret_lines > "$temporary/secret-lines.before"
rm -rf "$agent/identity" "$temporary/received-token"; : > "$log"
HIVE_MAGNUS_AGENT_ROOT=$agent HIVE_AGENT_TARGET=fleet controller install || { cat "$temporary/controller.log" >&2; fail 'A keys-only update of an existing agent failed'; }
/usr/bin/grep -q 'no longer binds keys automatically' "$temporary/controller.log" && /usr/bin/grep -q 'HIVE_NODE_CREDENTIAL_MODE=issue' "$log" && [[ -f "$agent/identity/node.key" ]] || { cat "$temporary/controller.log" >&2; fail 'An existing keyless agent was not enrolled with a token'; }
secret_lines | cmp -s - "$temporary/secret-lines.before" || fail 'A keys-only update changed or removed the existing secret lines'
# A rerun keeps the key and the lines, and issues nothing.
: > "$log"
HIVE_MAGNUS_AGENT_ROOT=$agent HIVE_AGENT_TARGET=fleet controller install || { cat "$temporary/controller.log" >&2; fail 'A keys-only rerun failed'; }
! /usr/bin/grep -q 'HIVE_NODE_CREDENTIAL_MODE=issue' "$log" || fail 'A keys-only rerun issued a token'
secret_lines | cmp -s - "$temporary/secret-lines.before" || fail 'A keys-only rerun changed the existing secret lines'
# A running Magnus without per-node credentials cannot serve a keys-only release.
mv "$temporary/credential-inspect" "$temporary/credential-inspect.saved"; cp "$agent/.env" "$temporary/environment.before"
if HIVE_MAGNUS_AGENT_ROOT=$agent HIVE_AGENT_TARGET=fleet controller install; then fail 'A keys-only release used a Magnus without node credentials'; fi
/usr/bin/grep -q 'issues no enrollment tokens' "$temporary/controller.log" || { cat "$temporary/controller.log" >&2; fail 'The missing token path is unclear'; }
cmp -s "$agent/.env" "$temporary/environment.before" || fail 'The refused keys-only install changed the agent'
mv "$temporary/credential-inspect.saved" "$temporary/credential-inspect"
# An agent version that cannot enroll: refused before its service starts.
host magnus-agent-remove "$(jq -nc --arg root "$agent" '{root:$root}')" || fail 'remove failed'
rm -f "$temporary/agent-node-credentials" "$temporary/agent-token-file"
if HIVE_MAGNUS_AGENT_ROOT=$agent HIVE_AGENT_TARGET=fleet controller install; then fail 'A keys-only release installed an agent that cannot enroll'; fi
/usr/bin/grep -q 'accepts node keys only; the service was not started' "$temporary/controller.log" || { cat "$temporary/controller.log" >&2; fail 'The enroll-less agent refusal is unclear'; }
[[ ! -e "$MAGNUS_AGENT_UNIT" ]] || fail 'An agent that cannot enroll got a service'
no_token "$log" "$temporary/controller.log" "$temporary/controller-tmp"
cp "$temporary/release-2.json" "$temporary/release.json"

# The signed reviewed-extension list (a throwaway key, never the real one): the controller verifies
# it against the manifest pin and the publisher key, the host checks it arrived intact and hands it
# to the agent's own reviewed-extensions install; an agent without that command is skipped.
host magnus-agent-remove "$(jq -nc --arg root "$agent" '{root:$root}')" >/dev/null 2>&1 || true
rm -f "$temporary/received-list" "$temporary/received-list.sig"
openssl genpkey -algorithm ED25519 -out "$temporary/list.key" 2>/dev/null; openssl pkey -in "$temporary/list.key" -pubout -out "$temporary/list.pub"
openssl genpkey -algorithm ED25519 -out "$temporary/other.key" 2>/dev/null
# The publisher key the agent pins: the same throwaway key, until a test replaces it.
cp "$temporary/list.pub" "$temporary/agent.pub"
# runuser switches to the service account; the fixture node sees which account it runs as.
printf '#!/usr/bin/env bash\nprintf "runuser %%s\\n" "$*" >> "%s"\nuser=$2; shift 3; exec env HIVE_TEST_AS="$user" "$@"\n' "$log" > "$bin/runuser"; chmod +x "$bin/runuser"
list=$temporary/release.reviewed-extensions.json
write_list() { # VERSION
  jq -n --argjson version "$1" '{schema:1,version:$version,issued:"2026-12-01T00:00:00Z",entries:[{name:"@hivemagnus/lucent",version:"0.2.3",core:"3.8.3",integrity:("sha512-"+("L"*86)+"=="),packageTreeSha256:("ab"*32)}]}' > "$list"
  openssl pkeyutl -sign -inkey "$temporary/list.key" -rawin -in "$list" -out "$list.sig"
  jq --argjson version "$1" --arg sha "$(sha256sum "$list" | cut -d' ' -f1)" '.components.magnus.reviewedExtensions={version:$version,sha256:$sha}' "$temporary/release-2.json" > "$temporary/release.json"
}
write_list 5
listed() { HIVE_TRUST_KEY=$temporary/list.pub HIVE_MAGNUS_AGENT_ROOT=$agent HIVE_AGENT_TARGET=fleet controller "$@"; }
# An agent without the command: installed as before, the list skipped with a note.
listed install || { cat "$temporary/controller.log" >&2; fail 'An install with a pinned list on an older agent failed'; }
/usr/bin/grep -q 'has no reviewed-extensions install command, so the signed reviewed-extension list 5 of this release was not installed' "$temporary/controller.log" || { cat "$temporary/controller.log" >&2; fail 'The older agent was not skipped with a note'; }
[[ ! -e "$temporary/received-list" ]] || fail 'An agent without the command was given the list'
# An agent with the command: the exact signed bytes reach it, with its signature.
touch "$temporary/agent-reviewed"
listed install || { cat "$temporary/controller.log" >&2; fail 'An install with a pinned list failed'; }
cmp -s "$temporary/received-list" "$list" && cmp -s "$temporary/received-list.sig" "$list.sig" || fail 'The agent did not receive the exact signed list'
/usr/bin/grep -q 'Signed reviewed-extension list 5 on fleet: installed; the agent verified its signature' "$temporary/controller.log" || { cat "$temporary/controller.log" >&2; fail 'The installed list was not reported'; }
/usr/bin/grep -q 'reviewed-extensions install --file .* --signature ' "$log" || fail 'The agent command was not used'
# reviewed-extensions alone, on a current agent, for a newer list.
write_list 6; rm -f "$temporary/received-list"
listed reviewed-extensions || { cat "$temporary/controller.log" >&2; fail 'reviewed-extensions failed'; }
cmp -s "$temporary/received-list" "$list" || fail 'reviewed-extensions did not deliver the newer list'
# The agent's service runs as a non-root account: the list install still runs as root (the agent
# command needs it), and the service account is not used for it.
printf 'User=hive-agent\n' >> "$MAGNUS_AGENT_UNIT"; rm -f "$temporary/received-list" "$temporary/list-context"; : > "$log"
listed reviewed-extensions || { cat "$temporary/controller.log" >&2; fail 'The list was not installed for a non-root agent service'; }
[[ $(cat "$temporary/list-context") == root ]] && cmp -s "$temporary/received-list" "$list" || fail 'The list install did not run as root for a non-root agent service'
! /usr/bin/grep -q '^runuser .*reviewed-extensions' "$log" || fail 'The list install ran as the service account'
listed install || { cat "$temporary/controller.log" >&2; fail 'An install with a non-root agent service failed its list'; }
[[ $(cat "$temporary/list-context") == root ]] && /usr/bin/grep -q '^User=hive-agent$' "$MAGNUS_AGENT_UNIT" || fail 'The non-root install changed the list account or the service account'
# A genuine refusal by the agent (its pinned key does not verify the list, or a lower version):
# both commands fail clearly, after the agent itself is settled, and the agent keeps its pins.
openssl pkey -in "$temporary/other.key" -pubout -out "$temporary/agent.pub"
if listed reviewed-extensions; then fail 'reviewed-extensions accepted a refused list'; fi
/usr/bin/grep -q 'Error: the Magnus agent on fleet refused the signed reviewed-extension list 6 and keeps the reviewed pins it had.*does not verify with the pinned publisher key' "$temporary/controller.log" || { cat "$temporary/controller.log" >&2; fail 'The refused list was not reported'; }
if listed install; then fail 'install succeeded although the agent refused the list'; fi
/usr/bin/grep -q 'Magnus accepted the heartbeat' "$temporary/controller.log" && /usr/bin/grep -q 'is installed, but it refused the signed reviewed-extension list of release 9.9.9 and keeps its previous reviewed pins' "$temporary/controller.log" ||
  { cat "$temporary/controller.log" >&2; fail 'The refused list was not the failing result of install'; }
cp "$temporary/list.pub" "$temporary/agent.pub"; touch "$temporary/agent-refuses"
if listed reviewed-extensions; then fail 'reviewed-extensions accepted a lower list version'; fi
/usr/bin/grep -q 'lower than the installed' "$temporary/controller.log" || fail 'The lower version refusal was not passed on'
rm -f "$temporary/agent-refuses"
sed -i '/^User=hive-agent$/d' "$MAGNUS_AGENT_UNIT"
# Nothing unverified leaves the controller: a changed list, a foreign or missing signature, or a
# missing list stop the command before the host changes.
for case in tampered foreign missing-signature missing-list; do
  write_list 6; rm -f "$temporary/received-list"; : > "$log"
  case $case in
    tampered) jq '.entries[0].version="9.9.9"' "$list" > "$list.new" && mv "$list.new" "$list"; openssl pkeyutl -sign -inkey "$temporary/list.key" -rawin -in "$list" -out "$list.sig";;
    foreign) openssl pkeyutl -sign -inkey "$temporary/other.key" -rawin -in "$list" -out "$list.sig";;
    missing-signature) rm "$list.sig";;
    missing-list) rm "$list";;
  esac
  for command in install reviewed-extensions; do
    if listed "$command"; then fail "$command accepted a $case list"; fi
    /usr/bin/grep -q 'nothing was changed' "$temporary/controller.log" || { cat "$temporary/controller.log" >&2; fail "The $case refusal is unclear"; }
  done
  [[ ! -e "$temporary/received-list" ]] && ! /usr/bin/grep -q 'magnus-agent-install\|reviewed-extensions install' "$log" || fail "A $case list reached the host"
done
# The host refuses a list that changed in transit.
write_list 6; rm -f "$temporary/received-list"
reviewed=$(jq -nc --arg list "$(base64 -w0 "$list")" --arg signature "$(base64 -w0 "$list.sig")" '{version:6,sha256:("0"*64),list:$list,signature:$signature}')
if host magnus-agent-reviewed-extensions "$(jq -nc --arg root "$agent" --argjson reviewed "$reviewed" '{root:$root,reviewedExtensions:$reviewed}')"; then fail 'The host accepted a list that changed in transit'; fi
/usr/bin/grep -q 'changed in transit; nothing was installed' "$temporary/err" && [[ ! -e "$temporary/received-list" ]] || fail 'The transit check is unclear'
# A release without a list (3.20.x and earlier) changes nothing here.
cp "$temporary/release-2.json" "$temporary/release.json"; : > "$log"
listed reviewed-extensions || { cat "$temporary/controller.log" >&2; fail 'reviewed-extensions failed without a pinned list'; }
/usr/bin/grep -q 'pins no signed reviewed-extension list' "$temporary/controller.log" && ! /usr/bin/grep -q 'reviewed-extensions install' "$log" || fail 'A release without a list installed one'
listed install || { cat "$temporary/controller.log" >&2; fail 'An install without a list failed'; }
! /usr/bin/grep -q 'reviewed-extension' "$temporary/controller.log" || fail 'An install without a list mentioned one'
# Without an installed agent, the list is not installed anywhere.
write_list 6; host magnus-agent-remove "$(jq -nc --arg root "$agent" '{root:$root}')" >/dev/null 2>&1 || true; : > "$log"
if listed reviewed-extensions; then fail 'reviewed-extensions passed without an agent'; fi
/usr/bin/grep -q 'No Magnus agent is installed here' "$temporary/controller.log" && ! /usr/bin/grep -q 'reviewed-extensions install' "$log" || { cat "$temporary/controller.log" >&2; fail 'The missing agent was not named'; }
cp "$temporary/release-2.json" "$temporary/release.json"
rm -f "$temporary/agent-reviewed" "$list" "$list.sig"

# The checklist item settles only for the Magnus host's agent at the pinned version.
(
  source "$ROOT/scripts/suite/controller.sh"; source "$ROOT/scripts/suite/setup-checklist.sh"; source "$ROOT/scripts/suite/magnus-agent.sh"
  calls=$temporary/settle-calls; : > "$calls"
  hive_checklist_recorded() { printf '%s\n' '[{"id":"magnus-agent-enrolled","status":"pending"},{"id":"first-admin","status":"pending"}]'; }
  hive_registry_write() { printf '%s %s %s\n' "$1" "$2" "$3" >> "$calls"; }
  HIVE_MAGNUS_HOST=control
  HIVE_AGENT_HOST=fleet hive_magnus_agent_settle_checklist 3.2.1 3.2.1; [[ ! -s "$calls" ]] || fail 'A fleet host agent settled the item'
  HIVE_AGENT_HOST=control hive_magnus_agent_settle_checklist 3.2.0 3.2.1; [[ ! -s "$calls" ]] || fail 'An agent behind the pin settled the item'
  HIVE_AGENT_HOST=control hive_magnus_agent_settle_checklist '' 3.2.1; [[ ! -s "$calls" ]] || fail 'An unreported version settled the item'
  HIVE_AGENT_HOST=control hive_magnus_agent_settle_checklist 3.2.1 3.2.1
  [[ $(cat "$calls") == 'PUT /v1/setup/items/magnus-agent-enrolled {"status":"done"}' ]] || { cat "$calls" >&2; fail 'The Magnus host agent at its pin did not settle the item'; }
  : > "$calls"; hive_checklist_recorded() { printf '%s\n' '[{"id":"magnus-agent-enrolled","status":"done"}]'; }
  HIVE_AGENT_HOST=control hive_magnus_agent_settle_checklist 3.2.1 3.2.1; [[ ! -s "$calls" ]] || fail 'A done item was written again'
  hive_checklist_recorded() { return 1; }
  HIVE_AGENT_HOST=control hive_magnus_agent_settle_checklist 3.2.1 3.2.1 || fail 'A missing checklist failed the install'
  hive_checklist_recorded() { printf '%s\n' '[{"id":"magnus-agent-enrolled","status":"pending"}]'; }; hive_registry_write() { return 1; }
  HIVE_AGENT_HOST=control hive_magnus_agent_settle_checklist 3.2.1 3.2.1 2>/dev/null || fail 'A failed checklist write failed the install'
) || exit 1
printf 'Passed: Magnus agent Node.js range and NodeSource key, pinned package integrity, root-only credentials never in arguments or output, idempotent repair and upgrade, removal with revocation, the web terminal approval kept out of the terminal, controller refusals, and one-time token enrollment of new agents (token never an argument or output, removed on failure and interrupt, no re-enrollment on rerun, legacy flow without node credentials); with Magnus 3.0.0 pinned, no fleet-wide secret written, the token required and read with --token-file -, existing secret lines kept; the signed reviewed-extension list verified, copied byte for byte to the agent'"'"'s own install command, skipped on an older agent and never sent unverified.\n'
