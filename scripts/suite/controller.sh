#!/usr/bin/env bash

hive_die() { printf 'Hive: %s\n' "$*" >&2; exit 1; }
# Set by the withdrawal check (release-launcher.sh) for the release it checked in this process;
# never taken from the environment.
unset HIVE_WITHDRAWN_CHECKED
hive_need() { command -v "$1" >/dev/null || hive_die "Required tool missing: $1"; }
# One yes-or-no question. Only y or yes, in any case, is consent; anything else, or no terminal
# input, declines.
hive_confirm() {
  local answer=''
  read -r -p "$1 [y/N] " answer || true
  [[ "${answer,,}" == y || "${answer,,}" == yes ]]
}
# One signed value of every selected component, as a JSON object: $1 is a jq path in a release component.
hive_release_selected() {
  jq -c --slurpfile config "$HIVE_CONFIG" ".components|with_entries(select(.key as \$name|\$config[0].components[\$name]!=null))|map_values($1)" "$HIVE_MANIFEST"
}
# True when the release pins Magnus 3.0.0 or later. From 3.0.0 Magnus authenticates nodes by
# their own keys only (NODE_AUTH_MODE enforce, its default), so this controller then gives new
# agents no fleet-wide node secrets, generates none for a fresh Magnus, enrolls every agent
# without a key with a one-time token, and its ingress no longer relays x-node-token. A release
# pinning an older Magnus, or none, keeps the earlier behaviour exactly.
hive_magnus_node_keys_only() {
  [[ -n "${HIVE_MANIFEST:-}" && -f "$HIVE_MANIFEST" ]] || return 1
  jq -e '(.components.magnus.version // "") as $v | ($v|type=="string" and test("^[0-9]+\\.[0-9]+\\.[0-9]+$")) and (($v|split(".")|map(tonumber)) >= [3,0,0])' "$HIVE_MANIFEST" >/dev/null 2>&1
}
# True when the release pins Emberpath 2.12.0 or later. Its security exporter reads Oathweave's
# native issuer names from OATHWEAVE_NATIVE_ISSUERS and deprecates HIVE_ROUTER_IAM_ISSUER (it still
# works, with a warning at startup). Older images read only HIVE_ROUTER_IAM_ISSUER, so a release
# pinning one, or no Emberpath, keeps that name. Hosts receive the answer as emberpathNativeIssuers.
hive_emberpath_native_issuers() {
  [[ -n "${HIVE_MANIFEST:-}" && -f "$HIVE_MANIFEST" ]] || return 1
  jq -e '(.components.emberpath.version // "") as $v | ($v|type=="string" and test("^[0-9]+\\.[0-9]+\\.[0-9]+$")) and (($v|split(".")|map(tonumber)) >= [2,12,0])' "$HIVE_MANIFEST" >/dev/null 2>&1
}
# True when the release pins a Magnus later than 3.6.0 (and a fleet gateway as new, when it pins one)
# and a HiveSkills later than 1.11.1. That Magnus accepts Oathweave service tokens on its HiveSkills
# executor routes (link role HIVESKILLS_SERVICE, permission magnus:hiveskills) and refuses the role
# at startup before; that HiveSkills prefers the token and falls back to its static credential.
# Hosts receive the answer as skillsExecutorOathweave (host-request.jq), for an installation whose
# skillsDeployment runs HiveSkills beside Oathweave. A release pinning older ones keeps the static
# executor credential only, exactly as before.
hive_skills_executor_oathweave() {
  [[ -n "${HIVE_MANIFEST:-}" && -f "$HIVE_MANIFEST" ]] || return 1
  jq -e 'def after($component; $floor): ($component.version // "") as $v | ($v|type=="string" and test("^[0-9]+\\.[0-9]+\\.[0-9]+$")) and (($v|split(".")|map(tonumber)) > $floor);
    after(.components.magnus; [3,6,0]) and after(.components.hiveskills; [1,11,1]) and
    (.components["magnus-gateway"]==null or after(.components["magnus-gateway"]; [3,6,0]))' "$HIVE_MANIFEST" >/dev/null 2>&1
}
# True when the release pins Embermend 0.7.0 or later, the first with the operator-only permission
# jobs:recover (read a job's retained outcome without the wider recover); 0.6.1 refuses a grant
# that names it. The HiveXUI Embermend browser client and the operator's Embermend grant then list
# it; a release pinning an older one, or none, keeps the earlier lists exactly. Hosts receive the
# answer as embermendJobsRecover.
hive_embermend_jobs_recover() {
  [[ -n "${HIVE_MANIFEST:-}" && -f "$HIVE_MANIFEST" ]] || return 1
  jq -e '(.components.embermend.version // "") as $v | ($v|type=="string" and test("^[0-9]+\\.[0-9]+\\.[0-9]+$")) and (($v|split(".")|map(tonumber)) >= [0,7,0])' "$HIVE_MANIFEST" >/dev/null 2>&1
}
# True when the release pins Magnus 4.5.0 or later: the first whose Ardent bridge takes the person a
# service acts for from that person's own token (Oathweave token exchange), and which accepts such
# a token nowhere else. An earlier Magnus would take an exchanged token for the person's own sign-in
# on every route, so the suite gives Ardent Project Studio its token-exchange policy only beside
# such a Magnus, or beside a Magnus the suite does not run (the operator upgrades that one first).
# Hosts receive the answer as studioTokenExchange (host-request.jq), for an installation with
# Studio and Oathweave.
hive_magnus_exchange_bridge() {
  [[ -n "${HIVE_MANIFEST:-}" && -f "$HIVE_MANIFEST" ]] || return 1
  jq -e '(.components.magnus.version // "") as $v | ($v|type=="string" and test("^[0-9]+\\.[0-9]+\\.[0-9]+$")) and (($v|split(".")|map(tonumber)) >= [4,5,0])' "$HIVE_MANIFEST" >/dev/null 2>&1
}
# True when the release pins Magnus 4.5.0 or later: the first in which only an administrator may
# reach into the node Magnus itself runs on (commands, files, schedules and the like on the control
# host). A native Magnus recognises its own host; in a container it cannot, and reads the node's
# name from MAGNUS_CONTROL_HOST_NODES. The suite knows that name where Magnus runs on the console
# host: hive.sh magnus-agent install registers the agent there under the console's host name. Hosts
# receive it as magnusControlHostNodes (host-request.jq); a Magnus on another host, an earlier
# Magnus and a Magnus the suite does not run get no such field.
hive_magnus_control_host() {
  [[ -n "${HIVE_MANIFEST:-}" && -f "$HIVE_MANIFEST" ]] || return 1
  jq -e '(.components.magnus.version // "") as $v | ($v|type=="string" and test("^[0-9]+\\.[0-9]+\\.[0-9]+$")) and (($v|split(".")|map(tonumber)) >= [4,5,0])' "$HIVE_MANIFEST" >/dev/null 2>&1
}

# True when the release pins Oathweave 2.10.0 or later: the first with the key store, whose CLI
# signs with a key the installation alone holds (keys sign). Backup exports are signed, and
# imports, rehearsals and restores check signatures, only beside such an Oathweave; a release
# pinning an older one, or none, or a run without a release, keeps backups exactly as they were
# before signing. 2.10.0 is the release the key store is expected in: if it ships under another
# number, this is the one place to change (and deployment/BACKUPS.md names it). Too high a number
# only delays signing; too low a one is caught at the first export, which finds no key store in
# the running Oathweave and exports unsigned (backup-signing.sh). Hosts receive the answer as
# backupSigning (host-request.jq).
hive_oathweave_key_store() {
  [[ -n "${HIVE_MANIFEST:-}" && -f "$HIVE_MANIFEST" ]] || return 1
  jq -e '(.components.oathweave.version // "") as $v | ($v|type=="string" and test("^[0-9]+\\.[0-9]+\\.[0-9]+$")) and (($v|split(".")|map(tonumber)) >= [2,10,0])' "$HIVE_MANIFEST" >/dev/null 2>&1
}
# The settings the release's Magnus removed (components.magnus.upgrade.removedEnvironment, from the
# reviewed upgrade contract in release-contracts.mjs), as a JSON array; [] for a release without
# one, or without a release. Hosts receive a non-empty list as magnusRemovedEnvironment, and an
# upgrade takes those settings out of Magnus's environment after its pre-change backup.
hive_magnus_removed_environment() {
  [[ -n "${HIVE_MANIFEST:-}" && -f "$HIVE_MANIFEST" ]] || { printf '[]\n'; return 0; }
  jq -c '[(.components.magnus.upgrade.removedEnvironment // [])[]|select(type=="string" and test("^[A-Z][A-Z0-9_]*$"))]' "$HIVE_MANIFEST" 2>/dev/null || printf '[]\n'
}
# The release's ingress configuration, base64-encoded for the host actions that install it:
# deployment/Caddyfile as it is, except that with Magnus 3.0.0 or later the agent port no longer
# relays the shared node secret (x-node-token) to Magnus. Its signature headers, the token
# enrollment and the server key routes stay; the shared-secret legacy upgrade is never routed.
hive_ingress_template() {
  local caddyfile=$HIVE_ROOT/deployment/Caddyfile line=$'\t\t\theader_up X-Node-Token {http.request.header.X-Node-Token}'
  if ! hive_magnus_node_keys_only; then base64 -w0 "$caddyfile"; return; fi
  [[ $(grep -cxF -- "$line" "$caddyfile") == 1 ]] || hive_die 'deployment/Caddyfile does not relay x-node-token on the Magnus agent port exactly once; this controller cannot adapt it for Magnus 3'
  grep -vxF -- "$line" "$caddyfile" | base64 -w0
}
# Temporary files of this run. Removed on every exit, including an interrupt at a prompt.
hive_cleanup() {
  [[ -z "${HIVE_REGISTRY_TEMPORARY:-}" ]] || rm -f -- "$HIVE_REGISTRY_TEMPORARY"
  [[ -z "${HIVE_AGENT_CONFIG_DIRECTORY:-}" ]] || rm -rf -- "$HIVE_AGENT_CONFIG_DIRECTORY"
  [[ -z "${HIVE_AGENT_SECRETS:-}" ]] || rm -f -- "$HIVE_AGENT_SECRETS"
  [[ -z "${HIVE_AGENT_ENROLLMENT:-}" ]] || rm -f -- "$HIVE_AGENT_ENROLLMENT"
  [[ -z "${HIVE_ADD_TEMPORARY:-}" ]] || rm -f -- "$HIVE_ADD_TEMPORARY"
}
# Keep this a literal printf list: the launcher parses it without executing downloaded code.
hive_runtime_files() {
  printf '%s\n' LICENSE hive.sh deployment/Caddyfile \
    scripts/suite/controller.sh scripts/suite/host-request.jq scripts/suite/entry-point.sh scripts/suite/hive-entry.sh scripts/suite/release-launcher.sh scripts/suite/lifecycle.sh scripts/suite/host-runtime.sh \
    scripts/suite/guided-setup.sh scripts/suite/console-certificate-service.sh scripts/install-prerequisites.sh scripts/console-certificate.sh scripts/prepare-terminal.sh \
    scripts/suite/skills-integration.sh scripts/suite/skills-integration-host.sh scripts/suite/skills-preparation-host.sh scripts/suite/skills-executor.sh scripts/suite/skills-executor-host.sh \
    scripts/suite/adapters.sh scripts/suite/native-initialization-host.sh scripts/suite/adapters-host.sh scripts/suite/inference-registration.sh \
    scripts/suite/public-runtime.sh scripts/suite/preflight-host.sh scripts/suite/initialize.sh \
    scripts/suite/initialize-host.sh scripts/suite/initialize-full-host.sh scripts/suite/env-file-host.sh scripts/suite/magnus-environment-host.sh scripts/suite/initialize-migrations-host.sh scripts/suite/integrity-host.sh scripts/suite/input-artifacts-host.sh scripts/suite/check-data.mjs \
    scripts/suite/snapshot-host.sh scripts/suite/snapshot-data.mjs scripts/suite/native-backup-host.sh scripts/suite/native-backup-coordinator.mjs scripts/suite/restore-recovery-host.sh \
    scripts/suite/registry.sh scripts/suite/registry-host.sh \
    scripts/suite/memory-credential.sh scripts/suite/memory-credential-host.sh \
    scripts/suite/audit-collection.sh scripts/suite/audit-collection-host.sh \
    scripts/suite/security-inventory.sh scripts/suite/security-inventory-host.sh \
    scripts/suite/magnus-gateway.sh scripts/suite/magnus-gateway-host.sh \
    scripts/suite/migrate-native.sh scripts/suite/migrate-native-host.sh scripts/suite/migrate-native-data.mjs scripts/suite/set-admin-password.sh \
    scripts/suite/cindertrace.sh scripts/suite/cindertrace-host.sh scripts/suite/ownership-host.sh \
    scripts/suite/magnus-agent.sh scripts/suite/magnus-agent-host.sh scripts/suite/ardent-setup.sh scripts/suite/ardent-setup.mjs scripts/suite/ardent-enrollment.mjs scripts/suite/node-enrollment.mjs scripts/suite/terminal-authority.mjs \
    scripts/suite/console-clients.sh scripts/suite/console-clients-host.sh scripts/suite/browser-signin-host.sh \
    scripts/suite/admin-access.sh scripts/suite/admin-access-host.sh scripts/suite/admin-access-files-host.sh scripts/suite/admin-access-data.mjs scripts/suite/admin-access-identity.mjs scripts/suite/admin-access-native.mjs \
    scripts/suite/post-upgrade.sh scripts/suite/setup-checklist.sh \
    scripts/suite/retention.sh scripts/suite/retention-host.sh scripts/suite/retention-schedule.sh scripts/suite/rehearsal-copy-host.sh \
    scripts/suite/add-product.sh scripts/suite/add-product-host.sh scripts/suite/product-files-host.sh scripts/suite/remove-product-host.sh \
    scripts/suite/diagnostics.sh scripts/suite/diagnostics-host.sh \
    scripts/suite/backup-transfer.sh scripts/suite/backup-transfer-host.sh scripts/suite/backup-signing.sh scripts/suite/backup-signing-host.sh \
    scripts/suite/uninstall.sh scripts/suite/uninstall-host.sh
}
hive_controller_digest() {
  local file
  while IFS= read -r file; do [[ -f "$HIVE_ROOT/$file" && ! -L "$HIVE_ROOT/$file" ]] || hive_die 'Controller runtime must contain regular bundled source files'; done < <(hive_runtime_files)
  (cd "$HIVE_ROOT"; hive_runtime_files | while IFS= read -r file; do sha256sum --zero -- "$file"; done) | sha256sum | cut -d ' ' -f1
}
# The sole release that pins this controller, or a unique matching exact checkout tag.
# Product-only releases can share runtime bytes. In that case a unique matching tag
# identifies the intended release; an untagged or multiply tagged checkout stays ambiguous.
hive_checkout_release() {
  local digest file tag version versions=() tagged=()
  digest=$(hive_controller_digest)
  for file in "$HIVE_ROOT"/releases/*.json; do
    [[ -f "$file" ]] || continue
    if jq -e --arg digest "$digest" '.controllerSHA256==$digest' "$file" >/dev/null 2>&1; then versions+=("$(jq -r .version "$file")"); fi
  done
  if ((${#versions[@]} == 1)); then printf '%s\n' "${versions[0]}"; return; fi
  if ((${#versions[@]} > 1)) && command -v git >/dev/null && [[ $(git -C "$HIVE_ROOT" rev-parse --show-toplevel 2>/dev/null) == "$HIVE_ROOT" ]]; then
    while IFS= read -r tag; do
      [[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || continue
      for version in "${versions[@]}"; do
        if [[ "$tag" == "v$version" ]]; then tagged+=("$version"); break; fi
      done
    done < <(git -C "$HIVE_ROOT" tag --points-at HEAD 2>/dev/null)
    if ((${#tagged[@]} == 1)); then printf '%s\n' "${tagged[0]}"; fi
  fi
}
# The release a command uses when --release is not given. The installation file records the
# release it was set up with, and an upgrade does not rewrite that file. A checkout's own signed
# release is the default when the file names a release this controller cannot use, or, except for
# rollback, an older one: consecutive releases can share a controller, and post-upgrade,
# magnus-agent, doctor and backup must then follow the release now installed, not the one the file
# was written for. A rollback keeps the file's release as its default target. A given --manifest
# names its own version. The choice is reported; the file is never changed.
hive_default_release() {
  local configured own manifest
  configured=$(jq -r '.release' "$HIVE_CONFIG")
  if [[ -n "${HIVE_MANIFEST:-}" ]]; then
    manifest=$(jq -r '.version // empty' "$HIVE_MANIFEST" 2>/dev/null || true)
    if [[ -n "$manifest" && "$manifest" != "$configured" ]]; then
      printf 'Hive: using release %s from %s; the installation file names %s\n' "$manifest" "$HIVE_MANIFEST" "$configured" >&2
      printf '%s\n' "$manifest"; return
    fi
    printf '%s\n' "$configured"; return
  fi
  # Outside a complete checkout there is no own release, and the file's release stands.
  own=$( (hive_checkout_release) 2>/dev/null ) || own=''
  if [[ -n "$own" && "$own" != "$configured" ]] && { [[ "${HIVE_OPERATION:-}" != rollback && $(printf '%s\n%s\n' "$configured" "$own" | sort -V | tail -n 1) == "$own" ]] ||
    ! jq -e --arg digest "$( (hive_controller_digest) 2>/dev/null || true)" '.controllerSHA256==$digest' "${HIVE_ROOT:-}/releases/$configured.json" >/dev/null 2>&1; }; then
    printf 'Hive: using release %s, which this checkout'"'"'s controller installs; the installation file names %s. Pass --release to choose another\n' "$own" "$configured" >&2
    printf '%s\n' "$own"; return
  fi
  printf '%s\n' "$configured"
}
# After interactive setup and before the plan of an install or init: reach every SSH host and
# check its installation directory. Planning alone never contacts a host.
hive_setup_hosts_ready() {
  local remote
  # hive_validate sets it for every other command; the transport payload names the installation.
  HIVE_ID=$(jq -r .installation "$HIVE_CONFIG")
  while IFS= read -r remote; do
    if ! hive_host "$remote" "$(declare -f hive_writable_directory)"'
      set -euo pipefail; read -r input; directory=$(jq -r .directory <<< "$input")
      hive_writable_directory "$directory" || { printf "%s on %s cannot be created or written by %s. Create it there first: sudo install -d -m 0750 -o %s -g %s %s\n" "$directory" "$(hostname)" "$(id -un)" "$(id -un)" "$(id -gn)" "$directory" >&2; exit 1; }'; then
      hive_die "Host $remote is not ready: see above. If SSH failed, make this work without a prompt first: ssh -o BatchMode=yes -o StrictHostKeyChecking=yes $(jq -r --arg host "$remote" '.hosts[$host].target' "$HIVE_CONFIG") true. Then continue with: ./hive.sh install --config $HIVE_CONFIG --release $HIVE_VERSION"
    fi
  done < <(jq -r '.hosts|to_entries[]|select(.value.target!="local")|.key' "$HIVE_CONFIG")
}

hive_usage() {
  cat <<'EOF'
Usage: hive.sh [init|plan|install|status|doctor|logs|support-bundle|upgrade|post-upgrade|setup|rollback|backup|backups|adopt|restore|rehearse|add|remove|uninstall|agents-accept|skills-prepare|skills-executor|registry|magnus-trust|migrate-native|tls-refresh|cindertrace-collector|magnus-agent|ardent|console-clients|admin-access|entry-point]
  --config FILE          Installation JSON. Commands other than install, init and plan find
                         it themselves when there is exactly one under ~/.config/hive (or
                         $XDG_CONFIG_HOME/hive), or when HIVE_INSTALLATION names it
  --release VERSION      Exact release version, or latest for guided setup (no command, install
                         or init), plan, upgrade and admin-access. A withdrawn release is
                         refused for install, init, plan, upgrade and rollback
  --manifest FILE        Signed release manifest (default releases/VERSION.json)
  --signature FILE       Detached manifest signature (default MANIFEST.sig)
  --trust-key FILE       Publisher public key (default trust/publisher.pub)
  --non-interactive      Never prompt; fail when required input is missing
  --yes                  Apply the displayed plan without an interactive prompt
  --archive ID           Protected installation backup ID
  --stopped              backup only: stop every service while the archive is written, instead
                         of the default online backup that keeps the suite serving
  --allow-migrations     Allow pending signed product schema and storage migrations after rehearsal
  --relax-auth-limits    Testing only (plan, install, upgrade): greatly relax sign-in and
                         password attempt limits in Oathweave, Cindertrace and ChatterMost.
                         Part of the plan digest; omitting it on a later upgrade restores
                         normal limits. plan and status report the state as authLimits.
  --reconciliation FILE  Protected acknowledgement of writes before restore
  --prepare-reconciliation  Hold services and print a restore approval template; restore only
  --native-recovery FILE  Explicit approved recovery: a pre-capture backup shutdown,
                         or a single-host restore before any promotion
  --keep N               backups prune: keep the newest N restorable pairs (default 5)
  --keep-days D          backups prune: keep everything newer than D days (default 14)
  --keep-full N          backups prune: the newest N passed rehearsals keep their full restored
                         copy (default 1); the others keep only their evidence
  --apply                backups prune: remove what the dry run lists
  --purge                uninstall: also delete every host's installation directory and the
                         installation file, after you type the installation name; remove: also
                         delete the product's data, configuration and secrets, after you type
                         the product name
  --agent-port PORT      add magnus: publish the Magnus host agent port on the console
  --ssh-user NAME, --ssh-key FILE  add magnus-gateway: the restricted fleet account and its
                         unencrypted private key on the console host
  --grant-terminal       add magnus-gateway: give the initial operator the web terminal
  --delete-agent-profiles  uninstall --purge and magnus-agent remove: also delete the native
                         account the installer created with every Ardent profile in it
  --at HH:MM             backups schedule enable: the daily prune's local time (default
                         retention.schedule, else 03:40)
  --file FILE            Entry for registry add/update; entries never contain credentials
  --json                 status and doctor: print one JSON document for monitoring
  --since DURATION|TIME  logs and support-bundle: only log lines since 30m, 2h, 1d or an ISO date
  --tail N|all           logs and support-bundle: the last N lines of each log (default 200)
  --output FILE          support-bundle: where to write the bundle (default ./hive-support-ID-TIME.tar.gz)
  --to DESTINATION       backups export: a directory, or USER@HOST:/PATH over SSH
  --encrypt RECIPIENT    backups export: encrypt each host's file to an age recipient
  --from DIRECTORY       backups import: an export directory on this machine
  --identity FILE        backups import: the age identity of an encrypted export
  --help                 Show this help

init prepares protected configuration for an explicitly fresh installation.
add PRODUCT [--yes] adds a product to an existing installation, on the console host, as fresh
setup configures it: magnus [--agent-port PORT], magnus-gateway --ssh-user NAME --ssh-key FILE
[--grant-terminal] (needs magnus), cindertrace, chattermost, emberfold, ardentstudio (needs magnus
or an external Magnus, and HiveMem), embermend (needs magnus or an external Magnus) or
cindertrace-collector (prepared by cindertrace-collector add --run). With its private datastores,
secrets, Oathweave link and clients, the other products' links, grants and routes, console entry
and console client. An installation with an external Magnus cannot add magnus.
It backs up first, adds the product to the installation file and applies it as an upgrade to the
installed release (rehearsal and schema migration included). Each step is journaled beside the
installation file; repeat the command to continue an interrupted add.
See deployment/FULL.md#adding-a-product-to-an-existing-installation.
remove PRODUCT [--purge] [--yes] takes out a product add can add, unless another installed product
needs it: it backs up, stops and removes the product's containers, takes its Oathweave clients,
links, grants, routes and console entry out of the other products, removes its components from the
installation file (keeping the previous file) and applies that as an upgrade, which updates the
Hive Registry. Its data, configuration and backups stay; --purge also deletes its data,
configuration and secrets, only after you type the product name (--yes never does). Journaled like
add. See deployment/FULL.md#removing-a-product.
uninstall [--purge] [--yes] stops and removes every host's containers, the installer's Magnus host
agent, the daily prune crontab line, this machine's console certificate renewal service when it
renews this installation, and the hive command's record. Data, configuration and backups stay;
--purge also deletes them, only after you type the installation name (--yes never does).
The agent, its staged packages and its native account go only where the host's ownership record
names this installation; the account stays while it holds Ardent profiles, unless --purge comes
with --delete-agent-profiles. See deployment/README.md#uninstalling.
magnus-agent install|status|remove [--host TARGET] [--install-node] [--trust] runs the Magnus agent on a
fleet host (default: the Magnus host): Node.js check (and NodeSource install with consent), the
release's verified agent package, its root-only environment and service, a new agent's own node
key through a one-time Magnus enrollment token (with a Magnus that has per-node credentials), the
first accepted heartbeat, and the web terminal approval. magnus-agent enroll reviews the installer-owned
single-host node and, with approval, enables commands, managed cron and selected restricted
web terminals. It retains completed Ardent history and restores paused profile units.
magnus-agent prepare-ardent remains available for deliberately limited Ardent-only nodes.
A release that pins a signed reviewed-extension list (releases/X.Y.Z.reviewed-extensions.json)
installs it with the agent; magnus-agent reviewed-extensions [--host TARGET] installs only the list
on an agent that is current. The agent verifies its signature and keeps a higher list version.
See deployment/FULL.md.
ardent setup installs the host agent's verified staged Ardent package and creates the default
assistant profile through Magnus, including its identity, HiveMem, model connection and readiness.
It asks for an OpenAI-compatible model API URL and model name; --model-url URL --model NAME
supplies them unattended. --profile NAME chooses another new profile. Existing profiles are
preserved. Repeating setup follows its retained operation; uncertain requests are never repeated.
A setup Magnus refused before the profile was requested (such as on a node not yet enrolled) runs
again by itself; --retry-install repeats a package installation that returned no result, once
Magnus holds no command on the node.
ardent status shows the profile, retained setup and the agent dependencies Magnus resolved, check
tests its real model connection, and resume OPERATION_ID explicitly resumes a reviewed failed
operation without repeating completed steps. doctor lists the same agent dependencies.
The setup needs Magnus, HiveMem and Oathweave, an enrolled host agent and a model endpoint that
does not require a separate API key. API keys and authenticated model endpoints are not accepted
by this guided path.
cindertrace-collector provisions the credential a Cindertrace collector signs events with:
cindertrace-collector add ID --sources SOURCE[,SOURCE] [--run]|list|remove ID. The credential is
generated on the Cindertrace host into an owner-only file and never printed; Cindertrace ingests
while a collector exists. --run makes ID the collector the installation runs (component
cindertrace-collector, started by add cindertrace-collector) with the source settings in its
owner-only ID.sources.env beside the credential. See deployment/FULL.md.
console-clients add [--yes] gives an existing installation the console's browser sign-in, as fresh
setup configures it: Oathweave's browser issuer, discovery URLs and a reviewed policy for every HiveXUI
browser client in the environment file its Compose service reads, EMBERPATH_PASSWORD_RELAY=false for
Emberpath (recreating either when it changed), then the missing public clients in Oathweave's store,
with their permissions in the SUITE_ADMIN role. Only missing settings are added; keys you set are kept.
It reads first and asks for confirmation only when something is missing. console-clients check only
reads, and fails while something is missing. See deployment/FULL.md, "Browser sign-in settings".
admin-access setup [USERNAME] guides access for an existing active Oathweave administrator.
It uses sudo, creates separate product identities, preserves existing grants and reconnects only
changed services. admin-access list shows candidates; status USERNAME reads its retained receipt.
Run setup without a username to choose interactively, or use --yes after reviewing the exact account.
On an installation moved with migrate-native before its cutover recorded a configuration baseline,
admin-access adopt-baseline first shows the product environment files and records them as that
baseline (it changes no file and restarts nothing); setup needs it.
tls-refresh installs a renewed console certificate into a fresh installation: it checks the files at
bootstrap.certificateFile and privateKeyFile, copies them into the ingress, records them and
restarts only the ingress. Without --release it uses this checkout's own release. A migrated
installation uses migrate-native tls-refresh.
skills-prepare stages only an explicit immutable Skills client and writes protected owner proposals; it never activates mappings.
skills-executor migrate [--registry-id ID] [--target TARGET] moves an existing installation's HiveSkills Magnus executor from the static bearer to its Oathweave client, verified before the bearer is retired (status, rollback).
agents-accept verifies manually started agents without restarting suite services.
registry looks up and edits this installation's Hive Registry (the install catalog; HiveSkills
is the separate skills registry): registry list|installed|summary|history|get ID|connection ID|
add ID --file F|update ID --file F|remove ID. The installer records release products itself.
magnus-trust approves SSH host keys for the optional Magnus fleet gateway, with a fingerprint read
on the node itself: magnus-trust list|scan|add|rotate|extra|remove. See deployment/FULL.md.
migrate-native moves one existing native (systemd) installation onto the suite on the same
ports: migrate-native plan|prepare|cutover|verify|rollback|status|issue-admin-token|
set-admin-password|tls-refresh|refresh-memory-token. plan reads only, prepare stops nothing, and cutover and rollback
act only when named. --hold-on-failure keeps a failed cutover running for inspection.
See deployment/MIGRATE_NATIVE.md.
post-upgrade [--yes] finishes an upgrade: it upgrades Magnus host agents that run an older version
than the release, adds missing browser sign-in settings and HiveXUI browser clients
(console-clients add), and lists the remaining
steps, such as updating Ardent packages in HiveXUI. Each change is shown and confirmed first. It
marks the setup checklist items it finishes as done.
backups list shows each host's backups and restore rehearsals and what retention decides for them.
backups prune [--keep N] [--keep-days D] [--keep-full N] [--apply] is a dry run by default: it lists
the backup and rehearsal pairs it would remove, together, and the space that frees. It keeps the
newest N restorable pairs, everything newer than D days, the installed release's upgrade archive,
anything a transaction, receipt or recovery record names, and backups never rehearsed. --apply
removes them; with several hosts, in steps under each host's lock: every host sets aside what it
still finds removable, records the decision, then removes, and a pair goes only when every host
holding it set it aside; the next --apply finishes an interrupted prune. It also lists the restored copies it would
release ("release copy"): a passed rehearsal is a full restored copy of the installation, and only
the newest --keep-full (default 1) keep theirs. The others keep their evidence (result, isolated
Compose definition, container logs), and their backups stay restorable; ./hive.sh rehearse
--archive ID rebuilds a full copy for inspection. Each rehearse step, including the one in every
upgrade and rollback, releases the earlier copies first.
Automatic pruning after a successful upgrade is off by default: an installation turns it on with
installation.json "retention" ({"keep":5,"keepDays":14,"auto":true}), and with several hosts
also "multiHost":true, which the daily prune there needs too. Retention protects only archives that state files name: keep any archive you plan to restore later outside
the installation directory before --apply. See deployment/BACKUPS.md#retention.
backups schedule enable [--at HH:MM] | disable | status runs backups prune --apply every day,
with the installation file's settings, from one marked line in the crontab
of the user who runs the controller; other crontab lines are kept unchanged. Each run takes the host
lock, refuses while a transaction is open or another controller runs, removes nothing unless the
installation runs that line's controller, and is logged under ~/.local/state/hive/INSTALLATION/.
upgrade, rollback and adopt point the line at the controller they ran; install creates it when
installation.json sets "retention": {"schedule":"HH:MM"}. Before rolling back to a controller older
than 3.9.4, run backups schedule disable and remove retention.schedule from the file.
See deployment/BACKUPS.md#daily-pruning.
status prints one JSON report per host and lists pending setup items; status --json prints one
document with every host and the pending items. doctor checks every host and the Hive Registry;
doctor --json reports the same checks as one JSON document ("ok" false, exit status 1, on a failure).
logs COMPONENT [--since D] [--tail N|all] prints one component's container log from its host.
support-bundle [--since D] [--tail N|all] [--output FILE] writes an owner-only archive for an issue
report: status, doctor, each host's transaction and receipt phases, compose ps and log tails, with
credentials, tokens and private keys redacted. Host names, paths and the origin are kept: review
it before sharing. See deployment/README.md#diagnostics.
backups export ARCHIVE --to DIRECTORY|USER@HOST:/PATH [--encrypt AGE_RECIPIENT] copies one verified
backup of every host into a new owner-only directory with a SHA-256 manifest; backups import --from
DIRECTORY [--identity FILE] puts it back on every host, which checks it first. With "retention":
{"backup":{"keep":7}} the daily schedule takes an online backup (backups/scheduled-*) before it
prunes, and keeps the newest 7. See deployment/BACKUPS.md#off-host-copies.
From a release that pins Oathweave 2.10.0 or later (the first with the key store), an export is
signed with the installation's key in that key store, and import, rehearse and restore verify it
against the public keys this machine recorded, without Oathweave; before, backups work as they
always did and are not signed. backups signing
status | init | rotate | distrust FINGERPRINT shows, creates, rotates and stops trusting that key.
HIVE_BACKUP_TRUST_SIGNER=FINGERPRINT names the signer on a machine without a record;
HIVE_BACKUP_ACCEPT_UNSIGNED=ARCHIVE imports an export made before exports were signed. See
deployment/BACKUPS.md#signed-exports.
setup [list] | setup done ID | setup skip ID shows and settles the setup checklist: the steps after an
install or upgrade that still need a person, recorded in the Hive Registry (1.3.0 and later) and shown
in HiveXUI. status lists the pending ones. See deployment/FULL.md#setup-checklist.
No arguments starts interactive configuration. Planning does not contact hosts.
Secrets belong in protected environment/configuration files, never CLI arguments.
EOF
}

# The directory is canonical and either exists and is writable, or can be created in its nearest
# existing ancestor.
hive_writable_directory() {
  local path=$1 parent
  [[ "$path" == /* && "$path" != / && "$path" == "$(realpath -m -- "$path")" ]] || return 1
  parent=$path
  while [[ ! -e "$parent" && "$parent" != / ]]; do parent=$(dirname -- "$parent"); done
  [[ -d "$parent" && -w "$parent" ]]
}

hive_prompt() {
  local variable=$1 label=$2 fallback=${3:-} answer=''
  # End of input (Ctrl-D, a closed terminal or an exhausted answer file) stops with a message
  # instead of exiting silently or taking the default.
  if ! read -r -p "$label${fallback:+ [$fallback]}: " answer && [[ -z "$answer" ]]; then
    printf '\n' >&2
    hive_die "Input ended at \"$label\"; stopping. Run the command again to continue."
  fi
  printf -v "$variable" '%s' "${answer:-$fallback}"
}

# Ask until the answer passes CHECK (a command given the answer), explaining each refusal, so a
# typo costs one question instead of the whole guided setup.
#   hive_prompt_valid VARIABLE LABEL FALLBACK MESSAGE CHECK [ARGUMENT...]
hive_prompt_valid() {
  local variable=$1 label=$2 fallback=$3 message=$4
  shift 4
  while :; do
    hive_prompt "$variable" "$label" "$fallback"
    "$@" "${!variable}" && return 0
    printf '%s\n' "$message" >&2
  done
}
hive_valid_id() { [[ $1 =~ ^[a-z][a-z0-9-]{0,47}$ ]]; }
hive_valid_choice() { local value=${*: -1} choice; for choice in "${@:1:$#-1}"; do [[ $value == "$choice" ]] && return 0; done; return 1; }
hive_valid_directory() { [[ $1 =~ ^/[A-Za-z0-9_./-]+$ && ${#1} -gt 4 && /$1/ != *'/../'* ]]; }
hive_valid_target() { [[ $1 == local || $1 =~ ^[a-zA-Z_][a-zA-Z0-9_-]*@[a-zA-Z0-9][a-zA-Z0-9.-]*$ ]]; }
hive_valid_origin() { [[ $1 =~ ^https://[A-Za-z0-9.-]+(:[1-9][0-9]{0,4})?$ ]]; }
# Blank, or the shape hive_adapter_validate accepts for an inference endpoint.
hive_valid_inference_endpoint() { [[ -z $1 || ( $1 =~ ^https://[A-Za-z0-9.-]+(:[0-9]{1,5})?(/[A-Za-z0-9._:/@-]+)?$ && /$1/ != *'/../'* ) ]]; }
hive_valid_port() { [[ $1 =~ ^[1-9][0-9]{0,4}$ ]] && (($1 <= 65535)); }
hive_valid_username() { [[ $1 =~ ^[a-zA-Z_][a-zA-Z0-9_.-]{0,63}$ ]]; }
hive_valid_email() { [[ ${#1} -le 254 && $1 =~ ^[A-Za-z0-9._+%-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$ ]]; }
hive_valid_bind_answer() { [[ $1 == tailscale && -n ${tailnet_bind:-} ]] || hive_valid_bind "$1"; }
hive_valid_bind() {
  local octet
  [[ $1 == :: || $1 == ::1 ]] && return 0
  [[ $1 =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$ ]] || return 1
  for octet in "${BASH_REMATCH[@]:1}"; do ((10#$octet <= 255)) || return 1; done
}

hive_configure() {
  [[ -t 0 ]] || hive_die 'Interactive setup requires a terminal; use --config FILE --non-interactive'
  hive_need openssl; hive_need sha256sum
  local resume control_ssh='' existing id directory origin profile output endpoint model credential engine protocol target bind port architecture selected mode certificate private_key username email
  local default_port=443 tailnet_bind='' default_bind=127.0.0.1
  local inference='[]' agents='[]' temporary config selected_json runtime version agent_id agent_profile agent_environment agent_service authorized
  local external_ca enrollment_endpoint enrollment_prefix enrollment_credential enrollment_ca provider_slug provider_aliases
  local product product_host product_origin product_bind product_certificate product_key product_inference trust_bundle ssh_config magnus_console
  local gateway_deploy='' gateway_username='' gateway_key='' gateway_grant=no agent_port='' external_magnus='' embermend_deploy='' studio_deploy='' prune_schedule=''
  if [[ -z "$HIVE_VERSION" ]]; then hive_prompt HIVE_VERSION 'Exact suite release version'; fi
  if [[ -z "$HIVE_MANIFEST" ]]; then
    HIVE_MANIFEST="$HIVE_ROOT/releases/$HIVE_VERSION.json"
    [[ -f "$HIVE_MANIFEST" ]] || hive_prompt HIVE_MANIFEST 'Signed release manifest file'
  fi
  HIVE_SIGNATURE=${HIVE_SIGNATURE:-$HIVE_MANIFEST.sig}
  if [[ -z "$HIVE_TRUST_KEY" ]]; then
    HIVE_TRUST_KEY="$HIVE_ROOT/trust/publisher.pub"
    [[ -f "$HIVE_TRUST_KEY" ]] || hive_prompt HIVE_TRUST_KEY 'Publisher public trust key file'
  fi
  [[ -f "$HIVE_MANIFEST" && -f "$HIVE_SIGNATURE" && -f "$HIVE_TRUST_KEY" ]] || hive_die 'A signed release and publisher key are required before setup'
  openssl pkeyutl -verify -pubin -inkey "$HIVE_TRUST_KEY" -rawin -in "$HIVE_MANIFEST" -sigfile "$HIVE_SIGNATURE" >/dev/null 2>&1 || hive_die 'Release signature verification failed'
  jq -e '.components["hive-registry"]!=null' "$HIVE_MANIFEST" >/dev/null || hive_die 'This release has no Hive Registry. The registry is mandatory: use a release whose signed manifest includes hive-registry.'
  jq -e --arg version "$HIVE_VERSION" '.schema==1 and .version==$version and (.components|keys|all(.[];test("^[a-z][a-z0-9-]{0,47}$")))' "$HIVE_MANIFEST" >/dev/null || hive_die 'Release metadata does not match the requested version'
  hive_prompt_valid id 'Installation name' hive 'An installation name starts with a lowercase letter and has only lowercase letters, digits and hyphens (at most 48).' hive_valid_id
  # A setup that stopped after writing its configuration continues from that file.
  existing="${XDG_CONFIG_HOME:-${HOME:-$PWD}/.config}/hive/$id/installation.json"
  if [[ -e "$existing" || -L "$existing" ]]; then
    printf 'Installation %s already has a configuration: %s\n' "$id" "$existing"
    hive_prompt resume 'Continue with it instead of answering the setup questions again (yes/no)' yes
    [[ "$resume" == yes ]] || hive_die "Choose another installation name, or move $existing away first"
    printf 'Continuing with it. The same step unattended: ./hive.sh install --config %s --release %s\n' "$existing" "$HIVE_VERSION"
    HIVE_CONFIG=$existing
    hive_setup_resume "$existing"
    return 0
  fi
  hive_prompt_valid directory 'Installation directory on the selected host (absolute)' "/opt/$id" 'The installation directory is an absolute path of letters, digits and ._/- without "..", such as /opt/hive.' hive_valid_directory
  if [[ ${HIVE_GUIDED_SETUP:-false} == true && ${HIVE_SETUP_LOCAL:-no} == yes ]]; then
    target=local
  else
    hive_prompt_valid target 'Host SSH target (local or deploy@host)' local 'Enter local, or USER@HOST such as deploy@hive.example.com.' hive_valid_target
  fi
  if [[ "$target" == local ]]; then
    hive_setup_directory "$directory"
    # Checked now, not after the plan: fresh setup creates this directory as the current account.
    while ! hive_writable_directory "$directory"; do
      printf '%s must be a canonical absolute path that %s can create or write. To use it, create it in another terminal with:\n  sudo install -d -m 0750 -o %s -g %s %s\n' "$directory" "$(id -un)" "$(id -un)" "$(id -gn)" "$directory"
      hive_prompt_valid directory 'Installation directory on the selected host (absolute)' "$directory" 'The installation directory is an absolute path of letters, digits and ._/- without "..", such as /opt/hive.' hive_valid_directory
    done
  else
    hive_prompt control_ssh 'Protected SSH configuration for the selected host (blank for your default SSH settings)'
  fi
  architecture=$(uname -m); case "$architecture" in x86_64) architecture=amd64;; aarch64) architecture=arm64;; esac
  if [[ ${HIVE_GUIDED_SETUP:-false} != true || ${HIVE_SETUP_LOCAL:-no} != yes || ( "$architecture" != amd64 && "$architecture" != arm64 ) ]]; then
    hive_prompt_valid architecture 'Host architecture (amd64/arm64)' "$architecture" 'The host architecture is amd64 or arm64.' hive_valid_choice amd64 arm64
  fi
  if [[ "$target" == local ]]; then hive_setup_origin; else HIVE_SETUP_ORIGIN=''; fi
  hive_prompt_valid origin 'Console HTTPS origin' "${HIVE_SETUP_ORIGIN:-}" 'The console origin is https://HOST or https://HOST:PORT, with no path, such as https://hive.example.com.' hive_valid_origin
  jq -r 'select((.profiles.core|type)=="array" and (.profiles.full|type)=="array") | .profiles.core as $core |
    "Products: core installs \($core|join(", ")). full adds \((.profiles.full-$core)|join(", ")). custom lets you list them. Every choice includes sign-in (Oathweave), the console (HiveXUI), the HTTPS ingress and the Hive Registry."' "$HIVE_MANIFEST"
  hive_prompt_valid profile 'Product profile (core/full/custom)' core 'The product profile is core, full or custom.' hive_valid_choice core full custom
  if [[ "$profile" == custom ]]; then
    printf 'Available components: %s\n' "$(jq -r '.components|keys|join(",")' "$HIVE_MANIFEST")"
    hive_prompt selected 'Selected component names (comma-separated)'
    selected_json=$(jq -nc --arg selected "$selected" '$selected|split(",")|map(gsub("^ +| +$";""))|unique')
  else selected_json=$(jq -ce --arg profile "$profile" '.profiles[$profile]|select(type=="array" and length>0)' "$HIVE_MANIFEST") || hive_die 'Selected profile is unavailable'; fi
  selected_json=$(jq -nc --argjson selected "$selected_json" --slurpfile release "$HIVE_MANIFEST" '
    def dependencies: . as $before | ((. + [ .[] as $name|$release[0].components[$name].requiresLocal[]? ])|unique) as $after | if $after==$before then . else $after|dependencies end;
    $selected|dependencies')
  # Mandatory in every selection, including a prepared custom one.
  selected_json=$(jq -nc --argjson selected "$selected_json" '$selected+["hive-registry"]|unique')
  jq -e --argjson selected "$selected_json" '.components as $components|all($selected[];$components[.]!=null)' "$HIVE_MANIFEST" >/dev/null || hive_die 'Unknown selected component'
  default_bind=127.0.0.1
  if hive_setup_uses_tailscale "$origin" && tailnet_bind=$(tailscale ip -4 2>/dev/null) &&
      [[ "$tailnet_bind" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]]; then
    # The origin is this host's tailnet name, which resolves to the tailnet address: listening
    # only on loopback would leave the console unreachable at its own name.
    default_bind=tailscale
    printf 'The console listens on this address. The default, "tailscale", binds to the tailnet address (%s), where the console name points. 127.0.0.1 accepts connections from this host only (for an SSH tunnel or a local reverse proxy); 0.0.0.0, or one of this host'"'"'s addresses, serves the network.\n' "$tailnet_bind"
  else
    tailnet_bind=''
    printf 'The console listens on this address. The default, 127.0.0.1, accepts connections from this host only (for an SSH tunnel or a local reverse proxy); 0.0.0.0, or one of this host'"'"'s addresses, serves the network.\n'
  fi
  hive_prompt_valid bind 'HTTPS bind address' "$default_bind" "The bind address is an IPv4 address such as 127.0.0.1 or 0.0.0.0, :: or ::1${tailnet_bind:+, or tailscale}." hive_valid_bind_answer
  if [[ "$bind" == tailscale && -n "$tailnet_bind" ]]; then bind=$tailnet_bind; fi
  if [[ "$origin" =~ ^https://[A-Za-z0-9.-]+:([1-9][0-9]{0,4})$ ]]; then default_port=${BASH_REMATCH[1]}; fi
  hive_prompt_valid port 'HTTPS listener port' "$default_port" 'The HTTPS listener port is a number from 1 to 65535.' hive_valid_port
  printf 'Configuration: fresh creates every product'"'"'s configuration, accounts and secrets on this installation (the usual choice). distributed does the same but places some products on other hosts, each with its own HTTPS endpoint. prepared uses product configuration you already made with each product'"'"'s own setup tools.\n'
  hive_prompt_valid mode 'Configuration mode (fresh/distributed/prepared)' fresh 'The configuration mode is fresh, distributed or prepared.' hive_valid_choice fresh distributed prepared
  if [[ "$mode" == fresh || "$mode" == distributed ]]; then
    hive_prompt_valid username 'Initial operator username' admin 'The username starts with a letter or underscore and has at most 64 letters, digits and ._- characters.' hive_valid_username
    hive_prompt_valid email 'Initial operator email for identity recovery' '' 'Enter an email address such as alice@example.com; identity recovery sends to it.' hive_valid_email
    if [[ "$target" == local ]]; then
      hive_setup_certificate "$origin"
      certificate=$HIVE_SETUP_CERTIFICATE private_key=$HIVE_SETUP_PRIVATE_KEY
    fi
    if [[ -z ${certificate:-} || -z ${private_key:-} ]]; then
      hive_prompt certificate 'Existing console certificate file on the selected host (absolute)'
      hive_prompt private_key 'Protected console private key file on the selected host (absolute)'
    fi
  elif [[ "$mode" != prepared ]]; then hive_die 'Choose fresh, distributed or prepared configuration'; fi
  if [[ "$mode" == fresh || "$mode" == distributed ]]; then
    selected_json=$(jq -nc --argjson selected "$selected_json" '$selected+["oathweave","oathweave-redis","hivexui","ingress"]|unique')
    # The web terminal is new authority over every fleet node, so no profile selects it.
    if jq -e '.components["magnus-gateway"]!=null' "$HIVE_MANIFEST" >/dev/null && jq -ne --argjson selected "$selected_json" '$selected|index("magnus")!=null' >/dev/null; then
      if jq -ne --argjson selected "$selected_json" '$selected|index("magnus-gateway")!=null' >/dev/null; then gateway_deploy=yes
      else hive_prompt gateway_deploy 'Deploy the Magnus web terminal gateway (yes/no)' no; fi
      if [[ "$gateway_deploy" == yes ]]; then
        selected_json=$(jq -nc --argjson selected "$selected_json" '$selected+["magnus-gateway"]|unique')
        if [[ "$target" == local ]]; then
          hive_setup_terminal
          gateway_username=$HIVE_SETUP_TERMINAL_USER gateway_key=$HIVE_SETUP_TERMINAL_KEY
        fi
        if [[ -z "$gateway_username" || -z "$gateway_key" ]]; then
          hive_prompt gateway_username 'Restricted SSH account on fleet nodes for the gateway'
          hive_prompt gateway_key 'Protected SSH private key file on the Magnus host (absolute)'
        fi
        hive_prompt gateway_grant 'Grant magnus:terminal to the initial operator (yes/no)' no
      elif [[ "$gateway_deploy" != no ]]; then hive_die 'Answer yes or no'; fi
      [[ "$gateway_grant" == yes || "$gateway_grant" == no ]] || hive_die 'Answer yes or no'
    fi
    # Without the magnus component, the console and Studio can use a Magnus that runs outside
    # this installation, on its own host with a publicly trusted certificate.
    if jq -e '.components.magnus!=null' "$HIVE_MANIFEST" >/dev/null && jq -ne --argjson selected "$selected_json" '$selected|index("magnus")==null' >/dev/null; then
      hive_prompt external_magnus 'External Magnus HTTPS URL, managed outside this installation (blank for none)'
    fi
    # Ardent Project Studio is offered when the release has it; no profile selects it, so an
    # installation without it, and its upgrade, is unchanged. The full profile suggests it.
    if jq -e '.components.ardentstudio!=null' "$HIVE_MANIFEST" >/dev/null && jq -ne --argjson selected "$selected_json" --arg external "$external_magnus" '($selected|index("magnus")!=null or $external!="") and ($selected|index("hivemem")!=null)' >/dev/null; then
      if jq -ne --argjson selected "$selected_json" '$selected|index("ardentstudio")!=null' >/dev/null; then studio_deploy=yes
      else hive_prompt studio_deploy 'Deploy Ardent Project Studio, team projects for Ardent agents (yes/no)' "$([[ "$profile" == full ]] && printf yes || printf no)"; fi
      if [[ "$studio_deploy" == yes ]]; then selected_json=$(jq -nc --argjson selected "$selected_json" '$selected+["ardentstudio"]|unique')
      elif [[ "$studio_deploy" != no ]]; then hive_die 'Answer yes or no'; fi
    fi
    # A signed protocol declaration is required: a Magnus version alone does not
    # establish the optional managed remediation bridge. New installs opt in.
    if jq -e '.components.embermend!=null and .components.magnus.embermendProtocol==1' "$HIVE_MANIFEST" >/dev/null && jq -ne --argjson selected "$selected_json" --arg external "$external_magnus" '($selected|index("magnus")!=null) or $external!=""' >/dev/null; then
      if jq -ne --argjson selected "$selected_json" '$selected|index("embermend")!=null' >/dev/null; then embermend_deploy=yes
      else hive_prompt embermend_deploy 'Deploy Embermend security assessment and remediation (yes/no)' no; fi
      if [[ "$embermend_deploy" == yes ]]; then
        selected_json=$(jq -nc --argjson selected "$selected_json" --arg external "$external_magnus" --slurpfile release "$HIVE_MANIFEST" '
          def dependencies: . as $before | ((. + [ .[] as $name|$release[0].components[$name].requiresLocal[]? | select(.!="magnus" or $external=="") ])|unique) as $after | if $after==$before then . else $after|dependencies end;
          ($selected+["embermend"])|dependencies')
      elif [[ "$embermend_deploy" != no ]]; then hive_die 'Answer yes or no'; fi
    fi
    # Host agents reach Magnus on its own published port; a distributed Magnus has its endpoint.
    if [[ "$mode" == fresh ]] && jq -ne --argjson selected "$selected_json" '$selected|index("magnus")!=null' >/dev/null; then
      printf 'Magnus host agents need to reach its agent API. Hive can publish it on its own port at %s, where only the agent routes and credentials pass. Without this port no host, this one included, can join the Magnus fleet or run Ardent agents, and it cannot be added to this Magnus later.\n' "$bind"
      if [[ ${HIVE_GUIDED_SETUP:-false} == true && ${HIVE_SETUP_LOCAL:-no} == yes ]]; then
        hive_prompt agent_port 'Port for Magnus host agents ("none" for none)' 4000
        [[ "$agent_port" != none ]] || agent_port=''
      else
        hive_prompt agent_port 'Port for Magnus host agents, for example 4000 (blank for none)'
      fi
      [[ -z "$agent_port" || ( "$agent_port" =~ ^[0-9]{4,5}$ && "$agent_port" -ge 1024 && "$agent_port" -le 65535 && "$agent_port" != "$port" ) ]] || hive_die 'Choose a port from 1024 to 65535 other than the console port, or leave it blank'
    fi
  fi
  printf 'Inference services remain external. Hive verifies their APIs and registers providers only with an explicit Emberpath credential reference. A model server without HTTPS, such as llama.cpp on a private network, can still serve Ardent agents: give its URL when Ardent setup or New Agent asks, or add it later in Emberpath > Providers.\n'
  # Checked here, with the reason, so an http:// URL costs one question instead of the whole setup.
  hive_prompt_valid endpoint 'Existing external inference HTTPS endpoint (blank to skip)' '' \
    'Hive verifies only https:// endpoints, such as https://models.example.com/v1. Leave this blank for a model server without HTTPS and give its URL to Ardent setup or New Agent instead.' \
    hive_valid_inference_endpoint
  if [[ -n "$endpoint" ]]; then
    hive_prompt_valid engine 'External provider engine (openai/ollama/llamacpp)' openai 'The engine is openai, ollama or llamacpp.' hive_valid_choice openai ollama llamacpp
    # llama.cpp and OpenAI-compatible servers speak only the OpenAI protocol; Ollama has both.
    protocol=openai
    if [[ "$engine" == ollama ]]; then
      hive_prompt_valid protocol 'Ollama API protocol (openai for its /v1 API, ollama for its native API)' openai 'The protocol is openai or ollama.' hive_valid_choice openai ollama
    fi
    hive_prompt model 'Existing model identifier' "$(hive_ardent_advertised_model "$endpoint" 2>/dev/null || true)"
    hive_prompt credential 'Protected Authorization header file on the selected host (blank for no authentication)'
    inference=$(jq -nc --arg endpoint "$endpoint" --arg engine "$engine" --arg protocol "$protocol" --arg model "$model" --arg credential "$credential" '[{id:"external-provider",host:"control",engine:$engine,protocol:$protocol,endpoint:$endpoint,model:{id:$model}} + (if $credential!="" then {authHeaderFile:$credential} else {} end)]')
    hive_prompt external_ca 'Protected external endpoint CA file (blank for system trust)'
    if [[ -n "$external_ca" ]]; then inference=$(jq --arg ca "$external_ca" '.[0].caFile=$ca' <<< "$inference"); fi
    printf 'Hive checks this endpoint during install. It can also register it as a provider in an Emberpath that is already running, with a provider-enrollment credential. For the Emberpath this setup installs, leave this blank and add the provider afterwards in Emberpath > Providers.\n'
    hive_prompt enrollment_endpoint 'Emberpath enrollment HTTPS origin (blank for verification only)'
    if [[ -n "$enrollment_endpoint" ]]; then
      hive_prompt enrollment_prefix 'Emberpath API prefix (/api or suite ingress prefix)' /api/emberpath
      hive_prompt enrollment_credential 'Protected Emberpath enrollment Authorization header file'
      hive_prompt enrollment_ca 'Protected Emberpath CA file (blank for system trust)'
      hive_prompt provider_slug 'Provider slug in Emberpath' external-provider
      hive_prompt provider_aliases 'Provider aliases (comma separated; blank for none)'
      inference=$(jq --arg endpoint "$enrollment_endpoint" --arg prefix "$enrollment_prefix" --arg credential "$enrollment_credential" --arg ca "$enrollment_ca" --arg slug "$provider_slug" --arg aliases "$provider_aliases" '.[0].registration={endpoint:$endpoint,apiPrefix:$prefix,credentialFile:$credential,providerSlug:$slug,aliases:($aliases|split(",")|map(gsub("^ +| +$";"")|select(length>0)))} | if $ca!="" then .[0].registration.caFile=$ca else . end' <<< "$inference")
    else printf 'Endpoint verification only; Emberpath registration is not selected.\n'; fi
  fi
  runtime=''
  if jq -e 'any((.agentArtifacts // {})[]; length>0)' "$HIVE_MANIFEST" >/dev/null; then
    hive_prompt runtime 'Opt-in native agent runtime (magnus/ardent/hermes/codex; blank to skip)'
  fi
  while [[ -n "$runtime" ]]; do
    printf 'Released versions: %s\n' "$(jq -r --arg runtime "$runtime" '(.agentArtifacts[$runtime] // {})|keys|join(",")' "$HIVE_MANIFEST")"
    hive_prompt agent_id 'Unique agent installation ID' "$runtime"
    hive_prompt version 'Exact agent version'
    hive_prompt agent_profile 'Existing agent profile directory on the selected host (absolute)'
    hive_prompt agent_environment 'Protected agent environment file on the selected host (absolute)'
    hive_prompt agent_service 'Service mode (user/none)' user
    hive_prompt authorized 'Provider authorization already completed (yes/no)' no
    [[ "$authorized" == yes || "$authorized" == no ]] || hive_die 'Provider authorization state must be yes or no'
    agents=$(jq -nc --argjson agents "$agents" --arg id "$agent_id" --arg runtime "$runtime" --arg version "$version" --arg profile "$agent_profile" --arg environment "$agent_environment" --arg service "$agent_service" --arg authorized "$authorized" '$agents+[{id:$id,host:"control",runtime:$runtime,version:$version,profileDirectory:$profile,environmentFile:$environment,service:$service,authorized:($authorized=="yes")}]')
    hive_prompt runtime 'Another opt-in agent runtime (blank to finish)'
  done
  temporary=$(mktemp -d)
  config="$temporary/installation.json"
  jq -n --arg id "$id" --arg directory "$directory" --arg target "$target" --arg ssh "$control_ssh" --arg architecture "$architecture" --arg origin "$origin" --arg profile "$profile" --arg version "$HIVE_VERSION" --arg bind "$bind" --arg port "$port" --arg mode "$mode" --arg username "${username:-}" --arg email "${email:-}" --arg certificate "${certificate:-}" --arg key "${private_key:-}" --arg gatewayUsername "$gateway_username" --arg gatewayKey "$gateway_key" --arg gatewayGrant "$gateway_grant" --arg agentPort "$agent_port" --arg externalMagnus "$external_magnus" --argjson selected "$selected_json" --argjson agents "$agents" --argjson inference "$inference" --slurpfile release "$HIVE_MANIFEST" '
    {schema:1,installation:$id,release:$version,profile:$profile,origin:$origin,hosts:{control:({target:$target,directory:$directory,architecture:$architecture}+(if $ssh!="" then {sshConfig:$ssh} else {} end))},components:($selected|map(. as $name|{key:$name,value:({host:"control"}+(if $release[0].components[$name].kind=="static-ui" then {} elif $release[0].components[$name].kind=="datastore" then {configDirectory:($directory+"/config/"+$name)} else {envFile:($directory+"/config/"+$name+".env"),configDirectory:($directory+"/config/"+$name)} end))})|from_entries),agents:$agents,inference:$inference} +
    (if $externalMagnus!="" then {external:{magnus:{url:$externalMagnus}}} else {} end) +
    (if ($selected|index("hivexui"))!=null or ($selected|index("ingress"))!=null then {console:({host:"control",bindAddress:$bind,httpsPort:($port|tonumber),runtimeFile:($directory+"/config/runtime.json")}+(if $agentPort!="" then {nativeListeners:[{port:($agentPort|tonumber),component:"magnus"}]} else {} end))} else {} end) +
    (if $mode=="fresh" or $mode=="distributed" then {bootstrap:({adminUsername:$username,adminEmail:$email,certificateFile:$certificate,privateKeyFile:$key} + (if ($selected|index("magnus-gateway"))!=null then {magnusGateway:{sshUsername:$gatewayUsername,sshPrivateKeyFile:$gatewayKey,grantTerminalToInitialOperator:($gatewayGrant=="yes")}} else {} end))} else {} end)' > "$config"
  if [[ "$mode" == distributed ]]; then
    printf 'Place products within this installation. Each product keeps its private datastore on its selected host. Every host must trust the explicit HTTPS certificate bundle.\n'
    hive_prompt trust_bundle 'Product trust bundle file available on every host (absolute)'
    jq --arg trust "$trust_bundle" '.bootstrap.trustBundleFile=$trust | .bootstrap.productEndpoints={}' "$config" > "$temporary/next.json"; mv "$temporary/next.json" "$config"
    for product in oathweave emberpath hivemem hiveskills magnus magnus-gateway cindertrace chattermost; do
      jq -e --arg name "$product" '.components[$name]!=null' "$config" >/dev/null || continue
      hive_prompt product_host "Inventory host for $product (existing or new host ID)" control
      [[ "$product_host" =~ ^[a-z][a-z0-9-]{0,47}$ ]] || { rm -rf -- "$temporary"; hive_die 'Invalid inventory host ID'; }
      if ! jq -e --arg host "$product_host" '.hosts[$host]!=null' "$config" >/dev/null; then
        hive_prompt target "SSH target for $product_host (local or deploy@host)"
        hive_prompt directory "Installation directory on $product_host (absolute)"
        hive_prompt architecture "Architecture for $product_host (amd64/arm64)" amd64
        hive_prompt ssh_config "Protected SSH configuration for $product_host (blank for default trust)"
        jq --arg host "$product_host" --arg target "$target" --arg directory "$directory" --arg architecture "$architecture" --arg ssh "$ssh_config" '.hosts[$host]={target:$target,directory:$directory,architecture:$architecture} + (if $ssh!="" then {sshConfig:$ssh} else {} end)' "$config" > "$temporary/next.json"; mv "$temporary/next.json" "$config"
      fi
      jq --arg host "$product_host" --arg product "$product" '
        .hosts[$host].directory as $directory |
        ([$product] + (if $product=="oathweave" then ["oathweave-redis"] elif $product=="hivemem" then ["hivemem-qdrant"] elif ($product|IN("magnus","cindertrace")) then [$product+"-postgres",$product+"-redis"] elif $product=="chattermost" then ["chattermost-postgres"] else [] end)) as $names |
        reduce $names[] as $name (.; .components[$name].host=$host | .components[$name].configDirectory=($directory+"/config/"+$name) | if .components[$name].envFile then .components[$name].envFile=($directory+"/config/"+$name+".env") else . end)' "$config" > "$temporary/next.json"; mv "$temporary/next.json" "$config"
      hive_prompt product_origin "Verified HTTPS origin for $product"
      hive_prompt product_bind "HTTPS bind address for $product" 127.0.0.1
      hive_prompt product_certificate "Certificate file on the $product host (absolute)"
      hive_prompt product_key "Protected private key file on the $product host (absolute)"
      product_inference=''
      if [[ "$product" == emberpath ]]; then hive_prompt product_inference 'Distinct native model API HTTPS origin for Emberpath'; fi
      jq --arg product "$product" --arg origin "$product_origin" --arg bind "$product_bind" --arg certificate "$product_certificate" --arg key "$product_key" --arg inference "$product_inference" '.bootstrap.productEndpoints[$product]={origin:$origin,bindAddress:$bind,certificateFile:$certificate,privateKeyFile:$key} + (if $product=="emberpath" then {inferenceOrigin:$inference} else {} end)' "$config" > "$temporary/next.json"; mv "$temporary/next.json" "$config"
    done
  fi
  # A single-host installation can prune old backup and rehearsal pairs every day; install
  # writes the crontab line from retention.schedule.
  if [[ $(jq '.hosts|length' "$config") == 1 ]]; then
    printf 'Each upgrade keeps a backup and a full restored copy of the installation, which add up. Hive can remove old ones every day at %s, local time on this machine, from a line in your crontab: it keeps the newest 5 restorable pairs, everything from the last 14 days, and anything a recovery needs.\n' "${hive_retention_default_schedule:-03:40}"
    hive_prompt prune_schedule 'Prune old backups and rehearsals daily (yes/no, or another time such as 04:15)' yes
    case "$prune_schedule" in
      yes) prune_schedule=${hive_retention_default_schedule:-03:40};;
      no) prune_schedule='';;
      *) [[ "$prune_schedule" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]] || { rm -rf -- "$temporary"; hive_die 'Answer yes, no or a 24-hour time such as 04:15'; };;
    esac
    if [[ -n "$prune_schedule" ]]; then
      jq --arg time "$prune_schedule" '.retention={schedule:$time}' "$config" > "$temporary/next.json"; mv "$temporary/next.json" "$config"
    fi
  fi
  HIVE_CONFIG=$config
  if ! (hive_validate; hive_manifest); then rm -rf -- "$temporary"; hive_die 'Setup values do not match the release; no configuration or host changes were applied'; fi
  hive_prompt output 'Write protected installation configuration to' "${XDG_CONFIG_HOME:-${HOME:-$PWD}/.config}/hive/$id/installation.json"
  [[ ! -e "$output" && ! -L "$output" ]] || { rm -rf -- "$temporary"; hive_die 'Configuration already exists; it will not be overwritten'; }
  if [[ ! -d $(dirname "$output") ]]; then install -d -m 700 "$(dirname "$output")"; fi
  (set -o noclobber; cat "$config" > "$output") || { rm -rf -- "$temporary"; hive_die 'Could not create configuration'; }
  chmod 600 "$output"
  rm -rf -- "$temporary"
  HIVE_CONFIG=$output
  printf 'Configuration written. The same file supports unattended installation; provider login remains an explicit operator step.\n'
}

hive_validate() {
  [[ -f "$HIVE_CONFIG" && ! -L "$HIVE_CONFIG" ]] || hive_die 'Configuration must be a regular file'
  if declare -F hive_external_inference_config >/dev/null; then hive_external_inference_config; fi
  jq -e '
    def id: type=="string" and test("^[a-z][a-z0-9-]{0,47}$");
    def path: type=="string" and startswith("/") and test("^/[A-Za-z0-9_./-]+$") and (split("/") | all(. != ".."));
    (keys-["schema","installation","release","configurationRevision","profile","origin","hosts","components","console","bootstrap","agents","inference","skillsDeployment","nativeMigration","external","retention","containerLogs","containerLimits"]|length==0) and
    ((.configurationRevision // "1")|type=="string" and test("^[A-Za-z0-9][A-Za-z0-9._-]{0,95}$")) and
    .schema==1 and (.installation|id) and (.profile|IN("core","full","custom")) and
    (.origin|type=="string" and test("^https://[A-Za-z0-9.-]+(:[0-9]+)?$")) and
    (.hosts|type=="object" and length>0 and all(to_entries[];
      (.key|id) and (.value.directory|path) and (.value.directory|length>4) and
      (.value|keys-["target","directory","architecture","minimumFreeMiB","sshConfig","sudoPasswordFile"]|length==0) and
      ((.value.sudoPasswordFile // "/dev/null")|path) and
      ((.value.sshConfig // "/dev/null")|path) and
      ((.value.architecture // "amd64")|IN("amd64","arm64")) and
      ((.value.minimumFreeMiB // 2048)|type=="number" and floor==. and .>=0) and
      (.value.target|.=="local" or test("^[a-zA-Z_][a-zA-Z0-9_-]*@[a-zA-Z0-9][a-zA-Z0-9.-]*$")))) and
    (. as $c | .components|type=="object" and all(to_entries[];
      (.key|id) and ($c.hosts[.value.host] != null) and
      (.value|keys-["host","envFile","configDirectory"]|length==0) and
      ((.value.envFile // "/dev/null")|path) and
      ((.value.configDirectory // "/dev/null")|path))) and
    (.agents|type=="array") and (.inference|type=="array")
  ' "$HIVE_CONFIG" >/dev/null || hive_die 'Invalid installation configuration'
  if jq -e 'has("containerLogs")' "$HIVE_CONFIG" >/dev/null; then
    jq -e '
      .containerLogs|type=="object" and (keys-["maxSize","maxFiles"]|length==0) and
      ((.maxSize // "10m")|type=="string" and test("^[1-9][0-9]{0,3}m$")) and
      ((.maxFiles // 3)|type=="number" and floor==. and .>=1 and .<=20)
    ' "$HIVE_CONFIG" >/dev/null || hive_die 'containerLogs is {"maxSize":"NNm","maxFiles":N}: the size at which Docker rotates each container log, in megabytes from "1m" to "9999m" (default "10m"), and the number of log files kept per container, from 1 to 20 (default 3). See deployment/README.md#container-logs'
  fi
  if jq -e 'has("containerLimits")' "$HIVE_CONFIG" >/dev/null; then
    jq -e '
      . as $c | .containerLimits|type=="object" and all(to_entries[];
        (.key=="*" or $c.components[.key]!=null) and
        (.value|type=="object" and length>0 and (keys-["memory","cpus","pids"]|length==0) and
          ((.memory // "1g")|type=="string" and test("^[1-9][0-9]{0,6}[mg]$")) and
          ((.cpus // 1)|type=="number" and .>0 and .<=1024) and
          ((.pids // 4096)|type=="number" and floor==. and .>=64 and .<=1048576)))
    ' "$HIVE_CONFIG" >/dev/null || hive_die 'containerLimits maps "*" (every container) or a selected component to {"memory":"NNNm"|"NNg","cpus":N,"pids":N}: a memory ceiling, a CPU share above 0, and a process limit from 64 (default 4096). A component entry overrides "*". See deployment/README.md#container-resource-limits'
  fi
  HIVE_ID=$(jq -r '.installation' "$HIVE_CONFIG")
  if [[ -z "${HIVE_VERSION:-}" ]]; then HIVE_VERSION=$(hive_default_release); fi
  if jq -e 'has("bootstrap")' "$HIVE_CONFIG" >/dev/null; then
    if jq -e '.bootstrap|type=="object" and has("magnusConsoleOrigin")' "$HIVE_CONFIG" >/dev/null; then
      hive_die 'bootstrap.magnusConsoleOrigin is no longer supported: HiveXUI now provides the Magnus console through /api/magnus. Remove this field from the installation configuration and run the command again; review the new plan before applying it.'
    fi
    jq -e '
      def path: type=="string" and test("^/[A-Za-z0-9_./-]+$") and (split("/")|all(.!=".."));
      .bootstrap|type=="object" and (keys-["adminUsername","adminEmail","certificateFile","privateKeyFile","productEndpoints","trustBundleFile","magnusGateway"]|length==0) and
      (.adminUsername|type=="string" and test("^[a-zA-Z_][a-zA-Z0-9_.-]{0,63}$")) and
      (.adminEmail|type=="string" and length<=254 and test("^[A-Za-z0-9._+%-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}$")) and
      (.certificateFile|path) and (.privateKeyFile|path)
    ' "$HIVE_CONFIG" >/dev/null || hive_die 'Invalid fresh-install bootstrap configuration; provide initial operator labels and protected console certificate/key references'
    if declare -F hive_bootstrap_validate >/dev/null; then hive_bootstrap_validate; fi
  fi
  if jq -e 'has("console")' "$HIVE_CONFIG" >/dev/null; then
    jq -e '
      def path: type=="string" and test("^/[A-Za-z0-9_./-]+$") and (split("/")|all(.!=".."));
      . as $c | .console as $ui |
      ($ui|type=="object" and (keys-["host","bindAddress","httpsPort","runtimeFile","nativeListeners","networkSubnet","edgeSubnet","trustedProxies"]|length==0)) and
      (($ui.trustedProxies // [])|type=="array" and length<=16 and all(.[]; type=="string" and test("^(([0-9]{1,3}\\.){3}[0-9]{1,3}(/([0-9]|[12][0-9]|3[0-2]))?|[0-9A-Fa-f:]*:[0-9A-Fa-f:]*(/([0-9]{1,2}|1[01][0-9]|12[0-8]))?)$"))) and
      ($c.hosts[$ui.host]!=null) and $c.components.hivexui.host==$ui.host and $c.components.ingress.host==$ui.host and
      ($c.components.hivexui|has("envFile") or has("configDirectory")|not) and
      ($c.components.ingress.envFile|path) and ($c.components.ingress.configDirectory|path) and
      ($ui.runtimeFile|path) and ($ui.runtimeFile|startswith($c.hosts[$ui.host].directory+"/config/")) and
      ($ui.httpsPort|type=="number" and floor==. and .>=1 and .<=65535) and
      ($ui.bindAddress|type=="string" and
        (.=="::" or .=="::1" or (split(".")|length==4 and all(.[];test("^[0-9]{1,3}$") and (tonumber<=255)))))
    ' "$HIVE_CONFIG" >/dev/null || hive_die 'Invalid console placement: co-locate ingress and HiveXUI, supply an explicit listener and a public runtime file inside the protected installation config tree; HiveXUI cannot receive an environment file or backend configuration; console.trustedProxies lists at most 16 IP addresses or CIDR ranges'
  fi
  # A fresh installation may publish one more port on the console bind address: the Magnus
  # control API for host agents. Migrated installations keep their own native listeners.
  if jq -e '.nativeMigration==null and (.console.nativeListeners // [] | length>0)' "$HIVE_CONFIG" >/dev/null; then
    jq -e '
      . as $c | .console.nativeListeners as $listeners |
      $c.bootstrap!=null and ($listeners|type=="array" and length==1) and
      ($listeners[0]|type=="object" and (keys|sort)==["component","port"] and .component=="magnus" and
        (.port|type=="number" and floor==. and .>=1024 and .<=65535) and .port!=$c.console.httpsPort) and
      $c.components.magnus.host==$c.console.host
    ' "$HIVE_CONFIG" >/dev/null || hive_die 'console.nativeListeners on a fresh installation is one {"port":N,"component":"magnus"}: a port from 1024 to 65535, not the console port, with Magnus on the console host. It publishes the Magnus agent API; see deployment/FULL.md#magnus-host-agents'
  fi
  hive_external_validate
  if declare -F hive_registry_validate >/dev/null; then hive_registry_validate; fi
  if declare -F hive_skills_validate >/dev/null; then hive_skills_validate; fi
  if declare -F hive_adapter_validate >/dev/null; then hive_adapter_validate; fi
  if declare -F hive_native_validate >/dev/null; then hive_native_validate; fi
  if declare -F hive_retention_validate >/dev/null; then hive_retention_validate; fi
}

# Products that run outside this installation and are managed separately. Today only Magnus:
# its control API on another host, with a publicly trusted certificate. It takes the place of
# the magnus component; see deployment/FULL.md#external-magnus.
hive_external_validate() {
  jq -e 'has("external")' "$HIVE_CONFIG" >/dev/null || return 0
  jq -e '
    def dns_label: test("^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$");
    .external|type=="object" and keys==["magnus"] and
    (.magnus|type=="object" and keys==["url"] and (.url|type=="string" and length<=262 and test("^https://[A-Za-z0-9.-]+(:[0-9]{1,5})?$"))) and
    (.magnus.url|capture("^https://(?<host>[^:]+)(:(?<port>[0-9]+))?$") as $url |
      ($url.host|length<=253 and (split(".")|length>=2 and all(.[];dns_label) and (last|test("^[0-9]+$")|not))) and
      (($url.port // "443")|test("^[1-9][0-9]*$") and (tonumber|.<=65535)))
  ' "$HIVE_CONFIG" >/dev/null || hive_die 'external.magnus is {"url":"https://HOST[:PORT]"}: HTTPS with a fully qualified DNS host name (not an IP address) whose certificate is publicly trusted, an optional port, and no path, query or credentials. See deployment/FULL.md#external-magnus'
  jq -e '
    def endpoint: ascii_downcase|capture("^https://(?<host>[^:]+)(:(?<port>[0-9]+))?$")|.host+":"+(.port // "443");
    (.components|has("magnus") or has("magnus-gateway") or has("magnus-postgres") or has("magnus-redis")|not) and
    .console!=null and (.external.magnus.url|endpoint)!=(.origin|endpoint) and
    # Host agents connect to an external Magnus directly: no console port is published for them.
    ([.console.nativeListeners // [] | .[] | select(.component=="magnus")]|length==0)
  ' "$HIVE_CONFIG" >/dev/null || hive_die 'An external Magnus takes the place of the magnus component: remove magnus, magnus-postgres, magnus-redis and magnus-gateway from components, and any console.nativeListeners entry for magnus (host agents connect to the external Magnus directly). It needs the console (HiveXUI and the ingress) and a URL other than the console origin. See deployment/FULL.md#external-magnus'
}

hive_manifest() {
  [[ "$HIVE_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[A-Za-z0-9.-]+)?$ ]] || hive_die 'An exact release version is required'
  HIVE_MANIFEST=${HIVE_MANIFEST:-$HIVE_ROOT/releases/$HIVE_VERSION.json}
  HIVE_SIGNATURE=${HIVE_SIGNATURE:-$HIVE_MANIFEST.sig}
  HIVE_TRUST_KEY=${HIVE_TRUST_KEY:-$HIVE_ROOT/trust/publisher.pub}
  [[ -f "$HIVE_MANIFEST" && -f "$HIVE_SIGNATURE" && -f "$HIVE_TRUST_KEY" ]] || hive_die 'Signed release manifest, signature and publisher key are required'
  openssl pkeyutl -verify -pubin -inkey "$HIVE_TRUST_KEY" -rawin -in "$HIVE_MANIFEST" -sigfile "$HIVE_SIGNATURE" >/dev/null 2>&1 || hive_die 'Release signature verification failed'
  if declare -F hive_registry_release >/dev/null; then hive_registry_release; fi
  if declare -F hive_magnus_gateway_release >/dev/null; then hive_magnus_gateway_release; fi
  if declare -F hive_skills_manifest >/dev/null; then hive_skills_manifest; fi
  if declare -F hive_adapter_manifest >/dev/null; then hive_adapter_manifest; fi
  jq -e --arg version "$HIVE_VERSION" '
    .schema==1 and .version==$version and
    (.components|type=="object" and length>0 and all(to_entries[];
      (.key|test("^[a-z][a-z0-9-]{0,47}$")) and
      ((.value.kind // "application")|IN("application","datastore","static-ui","ingress")) and
      (if .value.kind=="static-ui" then .key=="hivexui" and ((.value.service.environment // {})|length==0) else true end) and
      (if .value.kind=="ingress" then .key=="ingress" else true end) and
      (.value.image|test("^[a-zA-Z0-9./:_-]+@sha256:[a-f0-9]{64}$")) and
      (.value.service|type=="object" and (keys-["user","command","entrypoint","healthcheck","environment","depends_on","networks","expose","working_dir","labels","mem_limit","cpus","pids_limit","ulimits","tmpfs"]|length==0)) and
      ((.value.service.mem_limit // "1g")|type=="string" and test("^[1-9][0-9]{0,6}[mg]$")) and
      ((.value.service.cpus // 1)|type=="number" and .>0 and .<=1024) and
      ((.value.service.pids_limit // 4096)|type=="number" and floor==. and .>=64 and .<=1048576) and
      ((.value.service.environment // {})|type=="object" and all(to_entries[];(.key|test("^[A-Z][A-Z0-9_]*$")) and (.value|type=="string"))) and
      (.value.service.user|type=="string" and test("^[1-9][0-9]*:[1-9][0-9]*$")) and
      (.value.service.healthcheck.test|type=="array" and length>0) and
      (.value.service.healthcheck.disable != true) and
      ((.value.service.tmpfs // [])|type=="array" and length<=8 and (unique|length)==length and all(.[];type=="string" and length<=256 and test("^/(var/)?run/[A-Za-z0-9_-]+(/[A-Za-z0-9_-]+)*$"))) and
      (if .value.initialization!=null then .value.initialization|
        type=="object" and (keys-["image","command","entrypoint","verificationCommand","workingDirectory"]|length==0) and
        (.image|test("^[a-zA-Z0-9./:_-]+@sha256:[a-f0-9]{64}$")) and
        all([.command,.verificationCommand][];type=="array" and length>0 and all(.[];type=="string" and length>0 and (contains("\u0000")|not))) and
        (if has("entrypoint") then .entrypoint|type=="array" and length>0 and all(.[];type=="string" and length>0) else true end) and
        (if has("workingDirectory") then .workingDirectory|type=="string" and test("^/[A-Za-z0-9_./-]+$") and (split("/")|all(.!="..")) else true end)
       else true end) and
      (.value.service|has("cap_add") or has("pid") or has("ipc") or has("uts") or has("cgroup") or has("volumes_from") or has("external_links")|not) and
      (.value.service|has("image")|not) and
      (.value.service|has("build") or has("privileged") or has("network_mode") or has("devices") or has("volumes") or has("ports") or has("env_file")|not))) and
    # A Magnus upgrade contract (release-contracts.mjs): the oldest Magnus it upgrades from and the
    # settings it removed, by name only.
    ((.components.magnus.upgrade // null) as $upgrade | $upgrade==null or ($upgrade|type=="object" and
      (keys-["minUpgradeFrom","removedEnvironment"]|length==0) and (.minUpgradeFrom|type=="string" and test("^[0-9]+\\.[0-9]+\\.[0-9]+$")) and
      (.removedEnvironment|type=="array" and all(.[];type=="string" and test("^[A-Z][A-Z0-9_]*$"))))) and
    (.profiles.core|type=="array") and (.profiles.full|type=="array") and
    ((.networks // {})|type=="object" and all(.[]; .driver=="bridge" and (has("external")|not) and (keys-["driver","internal"]|length==0)))
  ' "$HIVE_MANIFEST" >/dev/null || hive_die 'Invalid release manifest or unpinned image'
  if jq -e '.components.embermend!=null' "$HIVE_CONFIG" >/dev/null; then
    jq -e '.components.magnus.version as $v | ($v|type=="string" and test("^[0-9]+\\.[0-9]+\\.[0-9]+$")) and (($v|split(".")|map(tonumber)) >= [2,5,0]) and .components.magnus.embermendProtocol==1 and .components.embermend.image==.components["embermend-worker"].image' "$HIVE_MANIFEST" >/dev/null || hive_die 'Embermend needs a compatible Magnus release declaring embermendProtocol 1 and matching API/worker images'
  fi
  # Reject hidden privileged mounts and unsupported release/config mismatches.
  jq -e --slurpfile config "$HIVE_CONFIG" '
    . as $r | $config[0] as $c |
    ($c.components|keys) as $selected |
    (if $c.console then $r.components.hivexui.kind=="static-ui" and $r.components.ingress.kind=="ingress" else all($selected[]; ($r.components[.].kind // "application")|IN("application","datastore")) end) and
    all($selected[]; $r.components[.] != null) and
    all($selected[]; . as $name | all(($r.components[$name].requiresLocal // [])[]; . as $dependency |
      if $name=="embermend" and $dependency=="magnus" and $c.external.magnus!=null then true
      else $c.components[$dependency].host==$c.components[$name].host end)) and
    (if $c.profile=="custom" then true else all($r.profiles[$c.profile][]; . as $name | $selected|index($name)!=null) end)
  ' "$HIVE_MANIFEST" >/dev/null || hive_die 'Selected components do not match the release/profile'
  # The registry records an external Magnus against the release catalog, and the console uses
  # the release's Magnus browser routes, so the release must offer Magnus.
  if jq -e '.external.magnus!=null' "$HIVE_CONFIG" >/dev/null; then
    jq -e '.components.magnus.catalog.connection.browserPrefix=="/api/magnus"' "$HIVE_MANIFEST" >/dev/null || hive_die 'An external Magnus needs a release that offers Magnus: this release has no magnus component with a catalog entry'
  fi
  HIVE_MANIFEST_DIGEST=$(sha256sum "$HIVE_MANIFEST" | cut -d ' ' -f1)
  HIVE_CONTROLLER_DIGEST=$(hive_controller_digest)
  HIVE_RELEASE_SUMMARY=$(jq -c --slurpfile config "$HIVE_CONFIG" '.components|with_entries(select(.key as $name|$config[0].components[$name]!=null))|map_values({image,productVersion:.version,storageFormat}|with_entries(select(.value!=null)))' "$HIVE_MANIFEST")
  if jq -e 'has("controllerSHA256")' "$HIVE_MANIFEST" >/dev/null; then
    [[ $(jq -er .controllerSHA256 "$HIVE_MANIFEST") == "$HIVE_CONTROLLER_DIGEST" ]] || hive_die 'Signed release requires different controller source; use its original verified installer bundle'
  fi
  # Rendering depends on the relaxed limits choice, so it must select a distinct plan. Plans without it keep their digest.
  HIVE_PLAN_DIGEST=$( { sha256sum "$HIVE_CONFIG" | cut -d ' ' -f1; printf '%s\n' "$HIVE_MANIFEST_DIGEST" "$HIVE_CONTROLLER_DIGEST"; if [[ "${HIVE_ALLOW_MIGRATIONS:-false}" == true ]]; then printf 'allow-migrations\n'; fi; if [[ "${HIVE_RELAX_AUTH_LIMITS:-false}" == true ]]; then printf 'relax-auth-limits\n'; fi; } | sha256sum | cut -d ' ' -f1)
}

hive_plan() {
  local released=${HIVE_RELEASE_SUMMARY:-'{}'} schema
  schema='[]'
  if [[ -n "${HIVE_MANIFEST:-}" && -f "$HIVE_MANIFEST" ]]; then
    schema=$(jq -c --slurpfile config "$HIVE_CONFIG" '[.components|to_entries[]|select(.value.initialization!=null and $config[0].components[.key]!=null)|{component:.key,specification:.value.initialization}]' "$HIVE_MANIFEST")
  fi
  jq --argjson schema "$schema" --argjson allow "${HIVE_ALLOW_MIGRATIONS:-false}" --arg version "$HIVE_VERSION" --arg digest "${HIVE_MANIFEST_DIGEST:-}" --arg controller "${HIVE_CONTROLLER_DIGEST:-}" --arg plan "${HIVE_PLAN_DIGEST:-}" --argjson released "$released" --argjson relax "${HIVE_RELAX_AUTH_LIMITS:-false}" '{schema,installation,release:$version,configurationRevision:(.configurationRevision // "1"),planDigest:$plan,manifestDigest:$digest,controllerSourceSHA256:$controller,profile,origin,
    upgradeSchemaMigrations:{writesAllowed:$allow,products:$schema},
    authLimits:{relaxed:$relax,products:(if $relax then [.components|keys[]|select(IN("oathweave","cindertrace","chattermost"))] else [] end)},
    magnusTerminal:{gatewaySelected:(.components["magnus-gateway"]!=null),grantedToInitialOperator:(.bootstrap.magnusGateway.grantTerminalToInitialOperator==true)},
    hosts:(.hosts|map_values({target,directory})),
    console:(if .console then {host:.console.host,bindAddress:.console.bindAddress,httpsPort:.console.httpsPort,publicRuntimeConfigured:true} + (if .nativeMigration==null and .console.nativeListeners then {magnusAgentPort:.console.nativeListeners[0].port} else {} end) else null end),
    components:(.components|with_entries(.key as $name|.value=({host:.value.host,environmentConfigured:(.value|has("envFile")),configurationMounted:(.value|has("configDirectory"))}+($released[$name] // {})))),
    productEndpoints:((.bootstrap.productEndpoints // {})|map_values({origin,inferenceOrigin,bindAddress,certificateConfigured:true}|with_entries(select(.value!=null)))),
    agents:(.agents|map({host,runtime})),inference:(.inference|map({host,engine,protocol:(.protocol // "openai"),endpoint,model,credentialConfigured:has("authHeaderFile"),registrationConfigured:has("registration")}))} +
    # Products managed outside this installation; absent from plans that have none.
    (if .external then {external:(.external|map_values({url}))} else {} end)' "$HIVE_CONFIG"
}

# The guided install's plan in a few lines. The exact JSON plan is written beside the configuration.
hive_plan_summary() {
  local plan file
  plan=$(hive_plan)
  file="$(dirname -- "$HIVE_CONFIG")/plan-$HIVE_VERSION.json"
  (umask 077; printf '%s\n' "$plan" > "$file")
  jq -r --arg file "$file" '
    "Installation plan: \(.installation), release \(.release), \(.profile) profile",
    "  Console:   \(.origin)" + (if .console then " (listens on \(.console.bindAddress):\(.console.httpsPort))" else "" end),
    (.hosts|to_entries[]|"  Host:      \(.key): \(.value.target), \(.value.directory)"),
    "  Products:  \(.components|to_entries|map(.key + (if .value.productVersion then " " + .value.productVersion else "" end))|join(", "))",
    (if .console.magnusAgentPort then "  Magnus host agents: port \(.console.magnusAgentPort)" else empty end),
    (if .magnusTerminal.gatewaySelected then "  Web terminal: on" + (if .magnusTerminal.grantedToInitialOperator then ", granted to the initial operator" else "" end) else empty end),
    (if (.inference|length)>0 then "  Inference: " + (.inference|map("\(.engine) \(.model.id) at \(.endpoint)")|join("; ")) else empty end),
    "  Exact plan (image digests, migrations): \($file)"' <<< "$plan"
}

# Arguments are transported as JSON over stdin. No configuration is sourced as shell.
hive_host() {
  local host=$1 script=$2 target payload bootstrap_users sudo_file
  local -a ssh_options
  hive_ssh_options "$host"
  bootstrap_users=${HIVE_BOOTSTRAP_USERS:-'{}'}
  local bootstrap_images=${HIVE_BOOTSTRAP_IMAGES:-'{}'}
  target=$(jq -r --arg host "$host" '.hosts[$host].target' "$HIVE_CONFIG")
  payload=$(jq -c \
    --arg host "$host" \
    --arg installation "$HIVE_ID" \
    --arg version "$HIVE_VERSION" \
    --arg digest "${HIVE_MANIFEST_DIGEST:-}" \
    --arg plan "${HIVE_PLAN_DIGEST:-}" \
    --arg action "${HIVE_HOST_ACTION:-}" \
    --arg operation "${HIVE_OPERATION:-}" \
    --arg archive "${HIVE_ARCHIVE:-}" \
    --argjson allowMigrations "${HIVE_ALLOW_MIGRATIONS:-false}" \
    --argjson prepareReconciliation "${HIVE_PREPARE_RECONCILIATION:-false}" \
    --argjson serviceUsers "$bootstrap_users" \
    --argjson images "$bootstrap_images" \
    --argjson identityIds "${HIVE_BOOTSTRAP_IDENTITIES:-null}" \
    --rawfile ingressTemplate <(printf '%s' "${HIVE_BOOTSTRAP_INGRESS:-}") \
    --argjson magnusNodeKeysOnly "${HIVE_MAGNUS_NODE_KEYS_ONLY:-false}" \
    --argjson emberpathNativeIssuers "$(if hive_emberpath_native_issuers; then printf true; else printf false; fi)" \
    --argjson magnusRemovedEnvironment "$(hive_magnus_removed_environment)" \
    --argjson skillsExecutorOathweave "$(if hive_skills_executor_oathweave; then printf true; else printf false; fi)" \
    --rawfile integrityScript <(base64 -w0 "$HIVE_ROOT/scripts/suite/check-data.mjs") \
    --rawfile snapshotTool <(printf '%s' "${HIVE_SNAPSHOT_TOOL:-}") \
    --rawfile skillsManifest <(printf '%s' "${HIVE_SKILLS_MANIFEST:-}") \
    --rawfile skillsSignature <(printf '%s' "${HIVE_SKILLS_SIGNATURE:-}") \
    --rawfile skillsTrust <(printf '%s' "${HIVE_SKILLS_TRUST:-}") \
    --arg skillsTokenSHA "${HIVE_SKILLS_TOKEN_SHA:-}" \
    --arg controller "${HIVE_CONTROLLER_DIGEST:-}" \
    --arg controllerArchive "${HIVE_CONTROLLER_ARCHIVE_DIGEST:-}" \
    --slurpfile registry <(printf '%s' "${HIVE_REGISTRY_INPUT:-null}") \
    --argjson memoryCredential "${HIVE_MEMORY_CREDENTIAL_INPUT:-null}" \
    --argjson auditCollection "${HIVE_AUDIT_COLLECTION_INPUT:-null}" \
    --argjson securityInventory "${HIVE_SECURITY_INVENTORY_INPUT:-null}" \
    --argjson embermendJobsRecover "$(if hive_embermend_jobs_recover; then printf true; else printf false; fi)" \
    --argjson magnusExchangeBridge "$(if hive_magnus_exchange_bridge; then printf true; else printf false; fi)" \
    --argjson magnusControlHost "$(if hive_magnus_control_host; then printf true; else printf false; fi)" \
    --argjson backupSigning "$(if hive_oathweave_key_store; then printf true; else printf false; fi)" \
    --argjson magnusTrust "${HIVE_MAGNUS_TRUST_INPUT:-null}" \
    --argjson cindertrace "${HIVE_CINDERTRACE_INPUT:-null}" \
    --argjson magnusAgent "${HIVE_MAGNUS_AGENT_INPUT:-null}" \
    --argjson consoleClients "${HIVE_CONSOLE_CLIENTS_INPUT:-null}" \
    --argjson skillsExecutor "${HIVE_SKILLS_EXECUTOR_INPUT:-null}" \
    --argjson browserSignin "${HIVE_BROWSER_SIGNIN_INPUT:-null}" \
    --argjson adminAccess "${HIVE_ADMIN_ACCESS_INPUT:-null}" \
    --argjson retention "${HIVE_RETENTION_INPUT:-null}" \
    --argjson addProduct "${HIVE_ADD_INPUT:-null}" \
    --argjson diagnostics "${HIVE_DIAGNOSTICS_INPUT:-null}" \
    --argjson backupTransfer "${HIVE_BACKUP_TRANSFER_INPUT:-null}" \
    --argjson uninstall "${HIVE_UNINSTALL_INPUT:-null}" \
    --arg abortStep "${HIVE_ABORT_STEP:-}" \
    --rawfile nativeBackupTool <(printf '%s' "${HIVE_NATIVE_BACKUP_TOOL:-}") \
    --argjson nativeRecovery "${HIVE_NATIVE_RECOVERY_INPUT:-null}" \
    --arg recoveryConfig "${HIVE_NATIVE_RECOVERY_CONFIGURATION_SHA:-}" \
    --arg recoverySemantic "${HIVE_NATIVE_RECOVERY_MANIFEST_SEMANTIC_SHA:-}" \
    --rawfile dataTool <(printf '%s' "${HIVE_NATIVE_DATA_TOOL:-}") \
    --rawfile adminScript <(printf '%s' "${HIVE_NATIVE_ADMIN_SCRIPT:-}") \
    --argjson reviewedLinks "${HIVE_NATIVE_LINKS:-null}" \
    --arg tokenDigest "${HIVE_NATIVE_TOKEN_DIGEST:-}" \
    --argjson tokenTtlSeconds "${HIVE_NATIVE_TOKEN_TTL:-null}" \
    --from-file "$HIVE_ROOT/scripts/suite/host-request.jq" "$HIVE_CONFIG") ||
    hive_die "The request for host $host could not be prepared"
  # A secret travels only in the payload, on standard input: it is read here from an owner-only
  # file, never placed in an argument.
  if [[ -n "${HIVE_HOST_SECRET_FILE:-}" ]]; then
    payload=$(jq -c --slurpfile secret "$HIVE_HOST_SECRET_FILE" '.secret=$secret[0]' <<< "$payload") || hive_die 'The secret could not be prepared'
  fi
  # A refused password file stops here in every calling context: never continue without sudo.
  sudo_file=$(hive_sudo_file "$host") || exit 1
  # Frame the trusted program separately from its JSON input. Neither belongs
  # in argv: Linux limits a single argument even when total ARG_MAX is larger.
  local encoded launcher='set -euo pipefail
IFS= read -r hive_program
hive_program=$(printf "%s" "$hive_program" | base64 -d)
source <(printf "%s\n" "$hive_program")'
  encoded=$(printf '%s' "$script" | base64 -w0)
  # HIVE_HOST_STDIN_FILE: bytes the host program reads after its JSON input, such as an archive.
  hive_host_frame() { printf '%s\n%s\n' "$encoded" "$payload"; [[ -z "${HIVE_HOST_STDIN_FILE:-}" ]] || cat -- "$HIVE_HOST_STDIN_FILE"; }
  if [[ "$target" == local && "${HIVE_HOST_LOCAL_SUDO:-false}" == true ]]; then
    # Root on this host, as the sudo password prompt allows; the payload follows on stdin.
    if [[ -n "$sudo_file" ]]; then
      { hive_sudo_password "$sudo_file"; hive_host_frame; } | sudo -k -S -p '' bash -c "$launcher"
    else
      sudo -v || hive_die 'This step needs root through sudo; use --sudo-password-file for unattended agent commands'
      hive_host_frame | sudo -n bash -c "$launcher"
    fi
  elif [[ "$target" == local ]]; then
    hive_local_docker_group
    hive_host_frame | bash -c "$launcher"
  else
    # The remote command is fixed; the program and JSON travel only on stdin.
    if [[ -n "$sudo_file" ]]; then
      # sudo reads exactly its password line from standard input; the payload follows it.
      { hive_sudo_password "$sudo_file"; hive_host_frame; } | ssh "${ssh_options[@]}" -- "$target" "sudo -k -S -p '' bash -c '$launcher'"
    elif [[ "${HIVE_HOST_REMOTE_SUDO:-false}" == true ]]; then
      hive_host_frame | ssh "${ssh_options[@]}" -- "$target" "sudo -n bash -c '$launcher'"
    else
      hive_host_frame | ssh "${ssh_options[@]}" -- "$target" "bash -c '$launcher'"
    fi
  fi
}

# Docker reports only "permission denied" when this account joined the docker group after the
# shell started (guided setup adds it). Say what to do instead, before any step runs.
hive_local_docker_group() {
  local user members
  [[ $(id -u) != 0 ]] || return 0
  id -nG 2>/dev/null | tr ' ' '\n' | grep -qx docker && return 0
  user=$(id -un) || return 0
  members=$(getent group docker 2>/dev/null | cut -d: -f4) || return 0
  [[ ",$members," == *",$user,"* ]] || return 0
  hive_die "$user is in the docker group, but this shell started before it joined, so Docker refuses it. Log out and back in (or run: newgrp docker), then run the command again"
}

# A protected file on the controller, never a command-line value. Hosts without it use
# the SSH account directly.
hive_sudo_file() {
  local file
  file=${HIVE_HOST_SUDO_FILE:-}
  [[ -n "$file" ]] || file=$(jq -r --arg host "$1" '.hosts[$host].sudoPasswordFile // empty' "$HIVE_CONFIG")
  [[ -n "$file" ]] || return 0
  [[ -f "$file" && ! -L "$file" && -r "$file" && $(stat -c %u "$file") == "$(id -u)" ]] || hive_die 'The sudo password file must be an operator-owned regular file'
  (( (8#$(stat -c %a "$file") & 077)==0 )) || hive_die 'The sudo password file must be owner-only'
  awk 'NR!=1 || length($0)==0 {exit 1} END {if (NR!=1) exit 1}' "$file" || hive_die 'The sudo password file must contain exactly one non-empty line'
  printf '%s\n' "$file"
}

# sudo consumes one line before the host program or transferred bytes. Editors and
# secret managers do not always end files with a newline; emit exactly one here.
hive_sudo_password() {
  local password=''
  IFS= read -r password < "$1" || [[ -n "$password" ]]
  printf '%s\n' "$password"
}

hive_ssh_options() {
  local host=$1 configuration permissions
  ssh_options=(-o BatchMode=yes -o StrictHostKeyChecking=yes)
  configuration=$(jq -r --arg host "$host" '.hosts[$host].sshConfig // empty' "$HIVE_CONFIG")
  if [[ -n "$configuration" ]]; then
    [[ -f "$configuration" && ! -L "$configuration" && -r "$configuration" && $(stat -c %u "$configuration") == "$(id -u)" ]] || hive_die 'SSH configuration must be an operator-owned regular file'
    permissions=$(stat -c %a "$configuration"); (( (8#$permissions & 077)==0 )) || hive_die 'SSH configuration must be owner-only'
    ssh_options=(-F "$configuration" "${ssh_options[@]}")
  fi
}

hive_doctor() {
  local host
  while IFS= read -r host; do
    hive_host "$host" "$(cat "$HIVE_ROOT/scripts/suite/env-file-host.sh" "$HIVE_ROOT/scripts/suite/public-runtime.sh" "$HIVE_ROOT/scripts/suite/preflight-host.sh")" || hive_die "Host preflight failed: $host"
    printf 'Host %s: preflight passed\n' "$host"
  done < <(jq -r '.hosts|keys[]' "$HIVE_CONFIG")
  if jq -e '.external.magnus!=null' "$HIVE_CONFIG" >/dev/null; then
    printf 'External Magnus: %s, managed outside this installation (deployment/FULL.md#external-magnus)\n' "$(jq -r .external.magnus.url "$HIVE_CONFIG")"
  fi
}

hive_render() {
  local host=$1
  jq -n --slurpfile config "$HIVE_CONFIG" --slurpfile release "$HIVE_MANIFEST" --arg host "$host" --argjson relax "${HIVE_RELAX_AUTH_LIMITS:-false}" '
    $config[0] as $c | $release[0] as $r |
    # ChatterMost already has login limit settings. Every product carries the marker status reads.
    {oathweave:{RELAX_AUTH_LIMITS:"true"},cindertrace:{RELAX_AUTH_LIMITS:"true"},chattermost:{RELAX_AUTH_LIMITS:"true",RATE_LIMIT_LOGIN_SOURCE_MAX:"10000",RATE_LIMIT_LOGIN_ACCOUNT_MAX:"10000"}} as $relaxedEnvironment |
    # Every container log is bounded: Docker'"'"'s json-file driver otherwise grows without limit.
    {driver:"json-file",options:{"max-size":($c.containerLogs.maxSize // "10m"),"max-file":(($c.containerLogs.maxFiles // 3)|tostring)}} as $logging |
    # Resource limits: the installation file (containerLimits.COMPONENT, then containerLimits["*"])
    # over the signed manifest, and a process limit on every container by default.
    def limits($name): ($c.containerLimits // {}) as $l | (($l["*"] // {}) + ($l[$name] // {})) as $o |
      {pids_limit:($o.pids // $r.components[$name].service.pids_limit // 4096)} +
      (($o.memory // $r.components[$name].service.mem_limit) as $m | if $m then {mem_limit:$m} else {} end) +
      (($o.cpus // $r.components[$name].service.cpus) as $u | if $u then {cpus:$u} else {} end);
    # ChatterMost limits sign-ins, sign-ups and WebSocket upgrades per client address, which it
    # takes from X-Forwarded-For only when the connecting peer is in TRUSTED_PROXIES. Behind the
    # ingress on its own host, with no published port, only suite containers can reach it: trust
    # the pinned suite network, or the private ranges Docker assigns when none is pinned.
    (if $c.components.chattermost.host!=null and $c.components.ingress.host==$c.components.chattermost.host and $c.bootstrap.productEndpoints.chattermost==null
      then {TRUSTED_PROXIES:($c.console.networkSubnet // "10.0.0.0/8,172.16.0.0/12,192.168.0.0/16,fc00::/7")} else null end) as $chatProxies |
    # HiveSkills 1.10.0 and later throttle sign-ins by the client address the same way
    # (HIVE_SKILLS_TRUSTED_PROXIES, which accepts CIDR ranges from 1.10.0). Older images accept only
    # single addresses, so they get nothing.
    (($r.components.hiveskills.version // "0.0.0")|split("-")[0]|split(".")|map(tonumber? // 0)) as $skillsVersion |
    (if $c.components.hiveskills.host!=null and $c.components.ingress.host==$c.components.hiveskills.host and $c.bootstrap.productEndpoints.hiveskills==null and $skillsVersion>=[1,10,0]
      then {HIVE_SKILLS_TRUSTED_PROXIES:($c.console.networkSubnet // "10.0.0.0/8,172.16.0.0/12,192.168.0.0/16,fc00::/7")} else null end) as $skillsProxies |
    # Emberpath (EMBERPATH_TRUSTED_PROXIES, default loopback) takes the sign-in throttle address and
    # the X-Forwarded-For it sends to Oathweave and HiveMem from the ingress the same way. Older
    # images ignore the setting.
    (if $c.components.emberpath.host!=null and $c.components.ingress.host==$c.components.emberpath.host and $c.bootstrap.productEndpoints.emberpath==null
      then {EMBERPATH_TRUSTED_PROXIES:($c.console.networkSubnet // "10.0.0.0/8,172.16.0.0/12,192.168.0.0/16,fc00::/7")} else null end) as $modelProxies |
    # Oathweave limits sign-ins and audits by client address in the same way (TRUSTED_PROXY_IPS).
    # With a pinned suite network, setup and migrate-native write that list to oathweave.env, so it
    # is left alone. Without one, the same conditions as above let it trust Docker'"'"'s private ranges.
    (if $c.components.oathweave.host!=null and $c.components.ingress.host==$c.components.oathweave.host and $c.bootstrap.productEndpoints.oathweave==null and $c.console.networkSubnet==null
      then {TRUSTED_PROXY_IPS:"10.0.0.0/8,172.16.0.0/12,192.168.0.0/16,fc00::/7"} else null end) as $identityProxies |
    # Cindertrace (0.9.0 and later) keys sign-in throttling and its API rate limits on the address
    # in X-Forwarded-For only from CINDERTRACE_TRUSTED_PROXIES, which accepts host names and looks
    # them up again when the address changes: trust exactly the ingress container under the same
    # conditions. Its default, loopback, would key every browser on the ingress address.
    (if $c.components.cindertrace.host!=null and $c.components.ingress.host==$c.components.cindertrace.host and $c.bootstrap.productEndpoints.cindertrace==null
      then {CINDERTRACE_TRUSTED_PROXIES:"ingress"} else null end) as $traceProxies |
    {name:($c.installation+"-"+$host),services:($c.components|to_entries|map(select(.value.host==$host)|
      .key as $name | .value as $placement |
      ($r.components[$name].kind // "application") as $kind |
      {key:$name,value:($r.components[$name].service + {
        image:$r.components[$name].image, restart:"unless-stopped",
        security_opt:["no-new-privileges:true"],cap_drop:["ALL"],read_only:true,init:true,stop_grace_period:"45s",logging:$logging,tmpfs:(["/tmp:mode=1777"] + (($r.components[$name].service.tmpfs // []) | map(. as $path | ($r.components[$name].service.user|split(":")) as $owner | $path+":uid="+$owner[0]+",gid="+$owner[1]+",mode=700")) + (if $kind=="static-ui" then ($r.components[$name].service.user|split(":")) as $user | ["/var/cache/nginx:uid="+$user[0]+",gid="+$user[1]+",mode=700","/var/run:uid="+$user[0]+",gid="+$user[1]+",mode=700"] else [] end)),
        volumes:((if $kind=="static-ui" then [{type:"bind",source:$c.console.runtimeFile,target:"/usr/share/nginx/html/runtime.json",read_only:true}] else [{type:"bind",source:($c.hosts[$host].directory+"/data/"+$name),target:"/data"}] end) +
          (if $placement.configDirectory then [{type:"bind",source:$placement.configDirectory,target:"/config",read_only:true}] else [] end))
      } + (if $placement.envFile then {env_file:[$placement.envFile]} else {} end) +
        (if $c.nativeMigration.dataAliases[$name] then {volumes:((if $kind=="static-ui" then [] else [{type:"bind",source:($c.hosts[$host].directory+"/data/"+$name),target:"/data"}] end)+[{type:"bind",source:($c.hosts[$host].directory+"/data/"+$name),target:$c.nativeMigration.dataAliases[$name]}]+(if $placement.configDirectory then [{type:"bind",source:$placement.configDirectory,target:"/config",read_only:true}] else [] end))} else {} end) +
        (if $kind=="application" then {environment:(($r.components[$name].service.environment // {})+{HIVE_AUTO_MIGRATE:"false",HIVE_AUTO_UPGRADE:"false",HIVE_UPDATE_CHECK:"false",HIVE_UI_UPGRADE:"false"} + (if $name=="magnus" then {MAGNUS_AUTO_MIGRATE:"false"} else {} end) + (if $relax then ($relaxedEnvironment[$name] // {}) else {} end) + (if $name=="chattermost" then ($chatProxies // {}) elif $name=="oathweave" then ($identityProxies // {}) elif $name=="hiveskills" then ($skillsProxies // {}) elif $name=="emberpath" then ($modelProxies // {}) elif $name=="cindertrace" then ($traceProxies // {}) else {} end))} else {} end) +
        (if $kind=="ingress" then {ports:([{target:8443,published:($c.console.httpsPort|tostring),host_ip:$c.console.bindAddress,protocol:"tcp"}]+(($c.console.nativeListeners // [])|map({target:.port,published:(.port|tostring),host_ip:$c.console.bindAddress,protocol:"tcp"})))} + (if $c.nativeMigration.rehearsal==true then {networks:["default","edge"]} else {} end)
         elif $c.bootstrap.productEndpoints[$name] then $c.bootstrap.productEndpoints[$name] as $endpoint |
          {ports:([{target:({oathweave:4200,emberpath:9443,hivemem:18790,hiveskills:4030,magnus:4000,"magnus-gateway":4310,cindertrace:4101,chattermost:8065}[$name]),published:($endpoint.origin|capture("^https://[^:]+(?::(?<port>[0-9]+))?$")|.port // "443"),host_ip:$endpoint.bindAddress,protocol:"tcp"}] +
            (if $name=="emberpath" then [{target:4020,published:($endpoint.inferenceOrigin|capture("^https://[^:]+(?::(?<port>[0-9]+))?$")|.port // "443"),host_ip:$endpoint.bindAddress,protocol:"tcp"}] else [] end))}
         else {} end) +
        # The registry starts first on its host, before the products it records.
        (if $name!="hive-registry" and $kind!="datastore" and $c.components["hive-registry"].host==$host then {depends_on:((($r.components[$name].service.depends_on // {})|if type=="array" then map({key:.,value:{condition:"service_started"}})|from_entries else . end)+{"hive-registry":{condition:"service_healthy"}})} else {} end))})|from_entries),networks:({default:({driver:"bridge"}+(if $c.console.networkSubnet then {ipam:{config:[{subnet:$c.console.networkSubnet}]}} else {} end)+(if $c.nativeMigration.rehearsal==true then {internal:true} else {} end))}+($r.networks // {})+(if $c.nativeMigration.rehearsal==true then {edge:{driver:"bridge",ipam:{config:[{subnet:$c.console.edgeSubnet}]}}} else {} end))} |
    # An explicit address plan for hosts whose Docker address pools are limited.
    reduce (($c.nativeMigration.networkSubnets // {})|to_entries[]) as $net (.; if .networks[$net.key] then .networks[$net.key].ipam={config:[{subnet:$net.value}]} else . end) |
    .services|=with_entries(.value+=limits(.key))'
}

hive_transfer() {
  local host=$1 file=$2 relative=$3 target directory
  local -a ssh_options
  hive_ssh_options "$host"
  target=$(jq -r --arg host "$host" '.hosts[$host].target' "$HIVE_CONFIG")
  directory=$(jq -r --arg host "$host" '.hosts[$host].directory' "$HIVE_CONFIG")
  local sudo_file
  sudo_file=$(hive_sudo_file "$host") || exit 1
  if [[ "$target" == local ]]; then
    install -m 600 -- "$file" "$directory/$relative"
  elif [[ -n "$sudo_file" ]]; then
    { hive_sudo_password "$sudo_file"; cat -- "$file"; } | ssh "${ssh_options[@]}" -- "$target" "sudo -k -S -p '' sh -c 'umask 077; cat > \"$directory/$relative\"'"
  else
    scp -q -p "${ssh_options[@]}" -- "$file" "$target:$directory/$relative"
  fi
}


# The installation file of a command that acts on an existing installation, when --config is not
# given: HIVE_INSTALLATION names it, or the only one under the configuration directory is used.
# Several prompt for a choice in a terminal. Setup commands (install, init and plan) ask their
# setup questions instead, as before.
hive_discover_config() {
  local interactive=$1 base choice index=1 candidate
  local -a found=()
  if [[ -n "${HIVE_INSTALLATION:-}" ]]; then
    # An installation name (as the hive command takes) stands for its configuration file.
    if [[ ! -e "$HIVE_INSTALLATION" && "$HIVE_INSTALLATION" =~ ^[a-z][a-z0-9-]{0,47}$ ]]; then
      HIVE_INSTALLATION="${XDG_CONFIG_HOME:-${HOME:-$PWD}/.config}/hive/$HIVE_INSTALLATION/installation.json"
    fi
    [[ -f "$HIVE_INSTALLATION" && ! -L "$HIVE_INSTALLATION" ]] || hive_die "HIVE_INSTALLATION names $HIVE_INSTALLATION, which is not a regular file"
    HIVE_CONFIG=$HIVE_INSTALLATION
    printf 'Hive: using %s from HIVE_INSTALLATION\n' "$HIVE_CONFIG" >&2
    return 0
  fi
  base="${XDG_CONFIG_HOME:-${HOME:-$PWD}/.config}/hive"
  for candidate in "$base"/*/installation.json; do
    [[ -f "$candidate" && ! -L "$candidate" ]] && found+=("$candidate")
  done
  case ${#found[@]} in
    0)
      hive_die "No installation configuration under $base. Pass --config FILE, or run ./hive.sh to set up an installation";;
    1) HIVE_CONFIG=${found[0]};;
    *)
      if [[ "$interactive" != true || ! -t 0 ]]; then
        hive_die "Several installations under $base; choose one with --config: $(printf '%s ' "${found[@]}")"
      fi
      printf 'Installations under %s:\n' "$base" >&2
      for candidate in "${found[@]}"; do printf '  %d) %s\n' "$index" "$(basename -- "$(dirname -- "$candidate")")" >&2; index=$((index+1)); done
      read -r -p 'Installation number: ' choice
      [[ "$choice" =~ ^[1-9][0-9]*$ ]] && ((choice <= ${#found[@]})) || hive_die 'No installation chosen'
      HIVE_CONFIG=${found[choice-1]};;
  esac
  printf 'Hive: using %s (pass --config to choose another)\n' "$HIVE_CONFIG" >&2
}

# hive.sh status: one JSON report per host, read on the host after it proves it holds this
# installation. REGISTRY_REPORT (hive_registry_report) is added to the registry host's report.
hive_status_hosts() { # REGISTRY_REPORT
  local host registry_report=$1 registry_host
  registry_host=$(hive_registry_host)
  while IFS= read -r host; do
    { hive_host "$host" 'set -euo pipefail; read -r input; directory=$(jq -r .directory <<< "$input");
      test -f "$directory/installation.json";
      test "$(jq -r .installation "$directory/installation.json")" = "$(jq -r .installation <<< "$input")";
      test "$(jq -r .host "$directory/installation.json")" = "$(jq -r .host <<< "$input")";
      containers=$(docker compose -f "$directory/compose.json" ps --format json | jq -s flatten);
      agents=$(while IFS= read -r id; do
        receipt="$directory/agents/$id/receipt.json";
        service=$(jq -r --arg id "$id" ".agents[]|select(.id==\$id)|.service" <<< "$input");
        service_state=manual;
        if [[ "$service" == user ]]; then
          service_state=unavailable;
          unit="hive-$(jq -r .installation <<< "$input")-$id.service";
          if command -v systemctl >/dev/null 2>&1; then
            posture=$(systemctl --user show "$unit" --property=LoadState --property=ActiveState 2>/dev/null) || posture="";
            if [[ "$posture" == *"LoadState=loaded"* ]]; then
              case "$posture" in *"ActiveState=active"*) service_state=active;; *"ActiveState=inactive"*|*"ActiveState=deactivating"*) service_state=inactive;; *"ActiveState=failed"*) service_state=failed;; esac;
            fi;
          fi;
        fi;
        if [[ -f "$receipt" && ! -L "$receipt" ]]; then jq --arg id "$id" --arg serviceState "$service_state" "{id:\$id,runtime,version,installed:(.installed // false),preflightPassed:(.preflightPassed // false),accepted:(.accepted // false),operatorAuthorized:(.operatorAuthorized // false),acceptedAt,serviceState:\$serviceState}" "$receipt";
        else jq -n --arg id "$id" --arg serviceState "$service_state" "{id:\$id,installed:false,accepted:false,serviceState:\$serviceState}"; fi;
      done < <(jq -r ".agents[].id" <<< "$input") | jq -s .);
      authLimits="{\"relaxed\":false,\"products\":[]}";
      if [[ -f "$directory/compose.json" ]]; then authLimits=$(jq -c "[.services|to_entries[]|select(.value.environment.RELAX_AUTH_LIMITS==\"true\")|.key]|sort|{relaxed:(length>0),products:.}" "$directory/compose.json"); fi;
      jq -n --arg host "$(jq -r .host <<< "$input")" --slurpfile containers <(printf "%s" "$containers") --slurpfile agents <(printf "%s" "$agents") --argjson authLimits "$authLimits" "{schema:1,host:\$host,authLimits:\$authLimits,containers:\$containers[0],nativeAgents:\$agents[0]}"'; } |
      if [[ "$host" == "$registry_host" ]]; then jq --slurpfile registry <(printf '%s' "$registry_report") '.registry=$registry[0]'; else cat; fi
  done < <(jq -r '.hosts|keys[]' "$HIVE_CONFIG")
}

hive_main() {
  local command=install confirmed=false interactive=true hold_on_failure=false
  HIVE_ADMIN_ACCESS_SUDO_FILE=''
  HIVE_ARDENT_PROFILE=assistant HIVE_ARDENT_MODEL_URL='' HIVE_ARDENT_MODEL='' HIVE_ARDENT_RETRY_INSTALL=false HIVE_SKILLS_EXECUTOR_REGISTRY='' HIVE_SKILLS_EXECUTOR_TARGET=''
  HIVE_RETENTION_KEEP='' HIVE_RETENTION_KEEP_DAYS='' HIVE_RETENTION_KEEP_FULL='' HIVE_RETENTION_APPLY=false HIVE_RETENTION_AT='' HIVE_RETENTION_CONTROLLER='' HIVE_RETENTION_TRIGGER='' HIVE_OPERATOR_CONFIG=''
  HIVE_ARCHIVE='' HIVE_RECONCILIATION='' HIVE_NATIVE_RECOVERY_FILE='' HIVE_NATIVE_RECOVERY_INPUT=null HIVE_NATIVE_RECOVERY_CONFIGURATION_SHA='' HIVE_NATIVE_RECOVERY_MANIFEST_SEMANTIC_SHA='' HIVE_NATIVE_BACKUP_TOOL='' HIVE_ALLOW_MIGRATIONS=false HIVE_RELAX_AUTH_LIMITS=false HIVE_BACKUP_STOPPED=false HIVE_PREPARE_RECONCILIATION=false
  HIVE_CONFIG='' HIVE_VERSION='' HIVE_MANIFEST='' HIVE_SIGNATURE='' HIVE_TRUST_KEY='' HIVE_CINDERTRACE_SOURCES='' HIVE_CINDERTRACE_RUN=false HIVE_AGENT_TARGET='' HIVE_AGENT_SSH_CONFIG='' HIVE_AGENT_SUDO_FILE='' HIVE_AGENT_INSTALL_NODE=false HIVE_AGENT_TRUST=false
  HIVE_CONTROLLER_DIGEST='' HIVE_CONTROLLER_ARCHIVE_DIGEST=''
  HIVE_RELEASE_SUMMARY='' HIVE_REGISTRY_FILE='' HIVE_REGISTRY_ORIGINAL_CONFIG='' HIVE_REGISTRY_TEMPORARY='' HIVE_OPERATION='' HIVE_CHECKLIST=''
  HIVE_AGENT_CONFIG_DIRECTORY='' HIVE_AGENT_SECRETS='' HIVE_AGENT_ENROLLMENT='' HIVE_ADD_TEMPORARY='' HIVE_ADD_INPUT=''
  HIVE_JSON=false HIVE_LOGS_SINCE='' HIVE_LOGS_TAIL='' HIVE_BUNDLE_OUTPUT='' HIVE_DIAGNOSTICS_INPUT=''
  HIVE_BACKUP_TO='' HIVE_BACKUP_ENCRYPT='' HIVE_BACKUP_FROM='' HIVE_BACKUP_IDENTITY='' HIVE_BACKUP_TRANSFER_INPUT=''
  HIVE_UNINSTALL_PURGE=false HIVE_UNINSTALL_INPUT='' HIVE_AGENT_DELETE_PROFILES=false
  HIVE_ADD_AGENT_PORT='' HIVE_ADD_SSH_USER='' HIVE_ADD_SSH_KEY='' HIVE_ADD_GRANT_TERMINAL=false
  local -a registry_arguments=() trust_arguments=()
  if (($#)) && [[ "$1" != --* ]]; then command=$1; shift; fi
  if [[ "$command" == entry-point ]]; then hive_entry_point_command "$@"; return; fi
  while (($#)); do
    case $1 in
      --help|-h) hive_usage; return;;
      --yes) confirmed=true; shift;;
      --allow-migrations) HIVE_ALLOW_MIGRATIONS=true; shift;;
      --relax-auth-limits) HIVE_RELAX_AUTH_LIMITS=true; shift;;
      --non-interactive) interactive=false; shift;;
      --hold-on-failure) hold_on_failure=true; shift;;
      --keep|--keep-days|--keep-full)
        [[ "$command" == backups ]] || hive_die "$1 applies only to backups prune"
        (($#>=2)) && [[ -n $2 && $2 != --* ]] || hive_die "Missing value: $1"
        case "$1" in --keep) HIVE_RETENTION_KEEP=$2;; --keep-days) HIVE_RETENTION_KEEP_DAYS=$2;; *) HIVE_RETENTION_KEEP_FULL=$2;; esac
        shift 2;;
      --at)
        [[ "$command" == backups ]] || hive_die '--at applies only to backups schedule enable'
        (($#>=2)) && [[ -n $2 && $2 != --* ]] || hive_die "Missing value: $1"
        HIVE_RETENTION_AT=$2; shift 2;;
      --to|--encrypt|--from|--identity)
        [[ "$command" == backups ]] || hive_die "$1 applies only to backups export and import"
        (($#>=2)) && [[ -n $2 && $2 != --* ]] || hive_die "Missing value: $1"
        case $1 in --to) HIVE_BACKUP_TO=$2;; --encrypt) HIVE_BACKUP_ENCRYPT=$2;; --from) HIVE_BACKUP_FROM=$2;; --identity) HIVE_BACKUP_IDENTITY=$2;; esac
        shift 2;;
      --purge) [[ "$command" == uninstall || "$command" == remove ]] || hive_die '--purge applies only to uninstall and remove'; HIVE_UNINSTALL_PURGE=true; shift;;
      --agent-port|--ssh-user|--ssh-key)
        [[ "$command" == add ]] || hive_die "$1 applies only to add"
        (($#>=2)) && [[ -n $2 && $2 != --* ]] || hive_die "Missing value: $1"
        case $1 in --agent-port) HIVE_ADD_AGENT_PORT=$2;; --ssh-user) HIVE_ADD_SSH_USER=$2;; --ssh-key) HIVE_ADD_SSH_KEY=$2;; esac
        shift 2;;
      --grant-terminal) [[ "$command" == add ]] || hive_die '--grant-terminal applies only to add magnus-gateway'; HIVE_ADD_GRANT_TERMINAL=true; shift;;
      --delete-agent-profiles)
        [[ "$command" == uninstall || "$command" == magnus-agent ]] || hive_die '--delete-agent-profiles applies only to uninstall --purge and magnus-agent remove'
        HIVE_AGENT_DELETE_PROFILES=true; shift;;
      --apply) [[ "$command" == backups ]] || hive_die '--apply applies only to backups prune'; HIVE_RETENTION_APPLY=true; shift;;
      --json) [[ "$command" == status || "$command" == doctor ]] || hive_die '--json applies only to status and doctor'; HIVE_JSON=true; shift;;
      --since|--tail)
        [[ "$command" == logs || "$command" == support-bundle ]] || hive_die "$1 applies only to logs and support-bundle"
        (($#>=2)) && [[ -n $2 && $2 != --* ]] || hive_die "Missing value: $1"
        if [[ "$1" == --since ]]; then HIVE_LOGS_SINCE=$2; else HIVE_LOGS_TAIL=$2; fi
        shift 2;;
      --output)
        [[ "$command" == support-bundle ]] || hive_die '--output applies only to support-bundle'
        (($#>=2)) && [[ -n $2 && $2 != --* ]] || hive_die "Missing value: $1"
        HIVE_BUNDLE_OUTPUT=$2; shift 2;;
      --stopped) [[ "$command" == backup ]] || hive_die '--stopped applies only to backup'; HIVE_BACKUP_STOPPED=true; shift;;
      --prepare-reconciliation) [[ "$command" == restore ]] || hive_die '--prepare-reconciliation applies only to restore'; HIVE_PREPARE_RECONCILIATION=true; shift;;
      --native-recovery)
        [[ "$command" == backup || "$command" == restore ]] || hive_die '--native-recovery applies only to backup or restore'
        (($#>=2)) && [[ -n $2 && $2 != --* ]] || hive_die 'Missing value: --native-recovery'
        HIVE_NATIVE_RECOVERY_FILE=$2; shift 2;;
      --run) [[ "$command" == cindertrace-collector ]] || hive_die '--run applies only to cindertrace-collector add'; HIVE_CINDERTRACE_RUN=true; shift;;
      --sources)
        [[ "$command" == cindertrace-collector ]] || hive_die '--sources applies only to cindertrace-collector'
        (($#>=2)) && [[ -n $2 && $2 != --* ]] || hive_die "Missing value: $1"
        HIVE_CINDERTRACE_SOURCES=$2; shift 2;;
      --file)
        [[ "$command" == registry ]] || hive_die '--file applies only to registry'
        (($#>=2)) && [[ -n $2 && $2 != --* ]] || hive_die "Missing value: $1"
        HIVE_REGISTRY_FILE=$2; shift 2;;
      --profile|--model-url|--model)
        [[ "$command" == ardent ]] || hive_die "$1 applies only to ardent"
        (($#>=2)) && [[ -n $2 && $2 != --* ]] || hive_die "Missing value: $1"
        case $1 in --profile) HIVE_ARDENT_PROFILE=$2;; --model-url) HIVE_ARDENT_MODEL_URL=$2;; --model) HIVE_ARDENT_MODEL=$2;; esac
        shift 2;;
      --retry-install) [[ "$command" == ardent ]] || hive_die '--retry-install applies only to ardent setup'; HIVE_ARDENT_RETRY_INSTALL=true; shift;;
      --registry-id)
        [[ "$command" == skills-executor ]] || hive_die '--registry-id applies only to skills-executor migrate'
        (($#>=2)) && [[ -n $2 && $2 != --* ]] || hive_die "Missing value: $1"
        HIVE_SKILLS_EXECUTOR_REGISTRY=$2; shift 2;;
      --target)
        [[ "$command" == skills-executor ]] || hive_die '--target applies only to skills-executor migrate'
        (($#>=2)) && [[ -n $2 && $2 != --* ]] || hive_die "Missing value: $1"
        HIVE_SKILLS_EXECUTOR_TARGET=$2; shift 2;;
      --)
        [[ "$command" == admin-access ]] || hive_die 'Unexpected option delimiter'
        shift; registry_arguments+=("$@"); break;;
      --host|--ssh-config|--sudo-password-file)
        if [[ "$command" == admin-access && "$1" == --sudo-password-file ]]; then
          (($#>=2)) && [[ -n $2 && $2 != --* ]] || hive_die "Missing value: $1"
          HIVE_ADMIN_ACCESS_SUDO_FILE=$2; shift 2; continue
        fi
        if [[ "$command" == magnus-agent ]]; then
          (($#>=2)) && [[ -n $2 && $2 != --* ]] || hive_die "Missing value: $1"
          case $1 in --host) HIVE_AGENT_TARGET=$2;; --ssh-config) HIVE_AGENT_SSH_CONFIG=$2;; --sudo-password-file) HIVE_AGENT_SUDO_FILE=$2;; esac
          shift 2; continue
        fi
        [[ "$command" == magnus-trust && "$1" == --host ]] || hive_die 'Unknown option'
        (($#>=2)) && [[ -n $2 && $2 != --* ]] || hive_die "Missing value: $1"
        trust_arguments+=("$1" "$2"); shift 2;;
      --install-node|--trust)
        [[ "$command" == magnus-agent ]] || hive_die "$1 applies only to magnus-agent"
        if [[ "$1" == --install-node ]]; then HIVE_AGENT_INSTALL_NODE=true; else HIVE_AGENT_TRUST=true; fi
        shift;;
      --node-id|--port|--fingerprint|--previous|--approved-by|--approval-ref)
        [[ "$command" == magnus-trust ]] || hive_die 'Unknown option'
        (($#>=2)) && [[ -n $2 && $2 != --* ]] || hive_die "Missing value: $1"
        trust_arguments+=("$1" "$2"); shift 2;;
      --config|--release|--manifest|--signature|--trust-key|--archive|--reconciliation)
        (($#>=2)) && [[ -n $2 && $2 != --* ]] || hive_die "Missing value: $1"
        case $1 in
          --config) HIVE_CONFIG=$2;; --release) HIVE_VERSION=$2;; --manifest) HIVE_MANIFEST=$2;;
          --signature) HIVE_SIGNATURE=$2;; --trust-key) HIVE_TRUST_KEY=$2;; --archive) HIVE_ARCHIVE=$2;; --reconciliation) HIVE_RECONCILIATION=$2;;
        esac; shift 2;;
      *)
        [[ "$1" != --* ]] || hive_die 'Unknown option'
        case "$command" in
          registry|migrate-native|cindertrace-collector|magnus-agent|ardent|console-clients|admin-access|setup|backups|add|logs|remove|skills-executor) registry_arguments+=("$1");;
          magnus-trust) trust_arguments=("$1" "${trust_arguments[@]}");;
          *) hive_die 'Unknown option';;
        esac
        shift;;
    esac
  done
  case "$command" in init|plan|install|status|doctor|logs|support-bundle|upgrade|post-upgrade|setup|rollback|backup|backups|adopt|restore|rehearse|add|remove|uninstall|agents-accept|skills-prepare|skills-executor|registry|magnus-trust|migrate-native|tls-refresh|cindertrace-collector|magnus-agent|ardent|console-clients|admin-access) ;; *) hive_die 'Unknown command';; esac
  [[ "$HIVE_PREPARE_RECONCILIATION" != true || -z "$HIVE_RECONCILIATION" ]] || hive_die 'Choose --prepare-reconciliation or --reconciliation, not both'
  [[ "$command" != uninstall || "$HIVE_AGENT_DELETE_PROFILES" != true || "$HIVE_UNINSTALL_PURGE" == true ]] || hive_die '--delete-agent-profiles needs --purge: uninstall without it keeps all data'
  if [[ "$HIVE_RELAX_AUTH_LIMITS" == true ]]; then
    case "$command" in plan|install|upgrade) ;; *) hive_die '--relax-auth-limits applies only to plan, install and upgrade';; esac
  fi
  hive_need jq
  if [[ -z "$HIVE_CONFIG" ]]; then
    case "$command" in install|init|plan) ;; *) hive_discover_config "$interactive";; esac
  fi
  if [[ -z "$HIVE_CONFIG" ]]; then
    [[ "$interactive" == true ]] || hive_die '--config is required'
    hive_configure
    case "$command" in install|init) hive_setup_hosts_ready;; esac
  fi
  # The file the operator named, before any private copy replaces it: the daily prune refers to it.
  HIVE_OPERATOR_CONFIG=$(realpath -e -- "$HIVE_CONFIG" 2>/dev/null || printf '%s' "$HIVE_CONFIG")
  # A renewal timer outlives the release in the configuration file; it runs this checkout's release.
  if [[ "$command" == tls-refresh && -z "$HIVE_VERSION" && -z "$HIVE_MANIFEST" ]]; then HIVE_VERSION=$(hive_checkout_release); fi
  HIVE_OPERATION=$command
  trap hive_cleanup EXIT
  hive_registry_configuration "$command"
  hive_validate
  # Every path to a release (--release, --manifest without it, the installation file or this
  # checkout's own release) ends in HIVE_VERSION, and hive_manifest requires the signed manifest
  # to name exactly it. A withdrawn release is refused here before anything is planned or changed.
  case "$command" in
    install|init|plan|upgrade|rollback) if declare -F hive_release_check_withdrawn >/dev/null; then hive_need openssl; hive_release_check_withdrawn "$HIVE_VERSION"; fi;;
  esac
  if [[ "$HIVE_RELAX_AUTH_LIMITS" == true ]]; then
    jq -e '.components|has("oathweave") or has("cindertrace") or has("chattermost")' "$HIVE_CONFIG" >/dev/null || hive_die '--relax-auth-limits needs Oathweave, Cindertrace or ChatterMost in this installation'
    printf 'WARNING: this plan relaxes sign-in and password attempt limits. For testing only.\n' >&2
  fi
  case "$command" in
    plan)
      if [[ -n "$HIVE_MANIFEST" || -n "$HIVE_SIGNATURE" || -n "$HIVE_TRUST_KEY" ]]; then hive_need openssl; hive_need sha256sum; hive_manifest; fi
      # A plan never contacts a host, so the running Magnus is checked by the upgrade itself.
      if jq -e '.components.magnus!=null' "$HIVE_CONFIG" >/dev/null && hive_magnus_node_keys_only; then
        printf 'Hive: this release pins Magnus %s (node keys only). An upgrade from Magnus 2.x first checks the running Magnus and stops before any change while a node lacks its key, unless config/magnus.env sets NODE_AUTH_MODE explicitly; see UPGRADING.md, "Magnus 3.0.0: node keys only".\n' "$(jq -r .components.magnus.version "$HIVE_MANIFEST")" >&2
      fi
      if jq -e '.components.magnus!=null' "$HIVE_CONFIG" >/dev/null && [[ -n "${HIVE_MANIFEST:-}" ]] && jq -e '.components.magnus.upgrade!=null' "$HIVE_MANIFEST" >/dev/null 2>&1; then
        printf 'Hive: this release pins Magnus %s, which upgrades from Magnus %s only. An upgrade first checks the running Magnus and its JWT_SECRET and stops before any change otherwise; after the pre-change backup it removes %s from config/magnus.env where set. See UPGRADING.md, "Magnus 4.0.0".\n' \
          "$(jq -r .components.magnus.version "$HIVE_MANIFEST")" "$(jq -r .components.magnus.upgrade.minUpgradeFrom "$HIVE_MANIFEST")" "$(jq -r '.components.magnus.upgrade.removedEnvironment|join(", ")' "$HIVE_MANIFEST")" >&2
      fi
      hive_plan; return;;
    status)
      if [[ "$HIVE_JSON" == true ]]; then hive_status_json; return; fi
      local registry_report
      registry_report=$(hive_registry_report)
      hive_status_hosts "$registry_report"
      # The JSON above stays machine-readable; the pending setup items are for the operator.
      hive_checklist_print_pending "$(jq -c '.setup.items // []' <<< "$registry_report")" >&2
      return;;
    doctor)
      if [[ "$HIVE_JSON" == true ]]; then hive_doctor_json; return; fi
      hive_registry_preflight; hive_registry_doctor; hive_agent_dependencies_doctor; return;;
    logs) hive_logs "${registry_arguments[@]}"; return;;
    support-bundle) hive_support_bundle; return;;
    registry) hive_registry_command "${registry_arguments[@]}"; return;;
    magnus-trust) hive_magnus_trust "${trust_arguments[@]}"; return;;
    migrate-native) hive_native_migrate "${registry_arguments[0]:-}" "$confirmed" "$hold_on_failure"; return;;
    tls-refresh) hive_need openssl; hive_need sha256sum; hive_manifest; hive_tls_refresh; return;;
    cindertrace-collector) hive_need openssl; hive_need sha256sum; hive_manifest; hive_cindertrace_collector "${registry_arguments[@]}"; return;;
    magnus-agent) hive_need openssl; hive_need sha256sum; hive_manifest; HIVE_CONFIRMED=$confirmed hive_magnus_agent "${registry_arguments[@]}"; return;;
    ardent) hive_need openssl; hive_need sha256sum; hive_manifest; HIVE_CONFIRMED=$confirmed HIVE_ARDENT_INTERACTIVE=$interactive hive_ardent "${registry_arguments[@]}"; return;;
    admin-access) hive_need openssl; hive_need sha256sum; hive_manifest; HIVE_CONFIRMED=$confirmed HIVE_ADMIN_ACCESS_INTERACTIVE=$interactive hive_admin_access "${registry_arguments[@]}"; return;;
    # The reviewed browser policies follow the signed release (Embermend 0.7.0 adds
    # embermend:jobs:recover), so read it when there is one: the --manifest given, or the
    # installation's release in this checkout. Without one the earlier reviewed lists apply.
    console-clients)
      if [[ -n "$HIVE_MANIFEST" || -f "$HIVE_ROOT/releases/$HIVE_VERSION.json" ]]; then hive_need openssl; hive_need sha256sum; hive_manifest; fi
      HIVE_CONFIRMED=$confirmed hive_console_clients "${registry_arguments[@]}"; return;;
    setup) hive_checklist_command "${registry_arguments[@]}"; return;;
    # Whether exports are signed and signatures checked follows the signed release
    # (hive_oathweave_key_store), so export, import and signing read it when there is one: the
    # --manifest given, or the installation's release in this checkout. Without one they behave
    # as before signing. list, prune and schedule never read it.
    backups)
      case "${registry_arguments[0]:-}" in
        export|import|signing) if [[ -n "$HIVE_MANIFEST" || -f "$HIVE_ROOT/releases/$HIVE_VERSION.json" ]]; then hive_need openssl; hive_need sha256sum; hive_manifest; fi;;
      esac
      hive_backups_command "${registry_arguments[@]}"; return;;
    post-upgrade) hive_need openssl; hive_need sha256sum; hive_manifest; HIVE_CONFIRMED=$confirmed hive_post_upgrade; return;;
    add) hive_need openssl; hive_need sha256sum; hive_manifest; HIVE_CONFIRMED=$confirmed HIVE_ADD_INTERACTIVE=$interactive hive_add_product "${registry_arguments[@]}"; return;;
    skills-executor) hive_need openssl; hive_need sha256sum; hive_manifest; HIVE_CONFIRMED=$confirmed hive_skills_executor_command "${registry_arguments[@]}"; return;;
    remove) HIVE_CONFIRMED=$confirmed HIVE_REMOVE_INTERACTIVE=$interactive hive_remove_product "${registry_arguments[@]}"; return;;
    uninstall) HIVE_CONFIRMED=$confirmed HIVE_UNINSTALL_INTERACTIVE=$interactive hive_uninstall; return;;
  esac
  hive_need openssl; hive_need sha256sum; hive_manifest
  # Before the plan is confirmed and before anything changes: a Magnus 2.x that the pinned Magnus 3
  # would refuse to start on stops the upgrade here, and a Magnus or an environment that the pinned
  # Magnus 4 cannot start from (its upgrade contract) stops an upgrade or a rollback into it.
  if [[ "$command" == upgrade ]] || { [[ "$command" == rollback ]] && jq -e '.components.magnus.upgrade!=null' "$HIVE_MANIFEST" >/dev/null 2>&1; }; then hive_magnus_upgrade_check; fi
  # A guided first install shows a short summary; the exact plan is kept beside its configuration.
  if [[ "$command" == install && ${HIVE_GUIDED_SETUP:-false} == true && "$confirmed" != true ]]; then
    hive_plan_summary
  else
    hive_plan
  fi
  if [[ "$confirmed" != true ]]; then
    [[ "$interactive" == true && -t 0 ]] || hive_die 'Applying changes requires --yes or interactive confirmation'
    hive_confirm 'Apply this exact installation plan?' || hive_die 'Cancelled'
  fi
  case "$command" in
    backup) if [[ -n "$HIVE_NATIVE_RECOVERY_FILE" ]]; then hive_native_recovery; else hive_lifecycle backup; fi;;
    skills-prepare) hive_skills_prepare;;
    init) hive_initialize;;
    restore) if [[ -n "$HIVE_NATIVE_RECOVERY_FILE" ]]; then hive_restore_native_recovery; else hive_lifecycle restore; fi;;
    install|upgrade|rollback|adopt|rehearse|agents-accept) hive_lifecycle "$command";;
  esac
  if [[ "$command" == install ]]; then hive_setup_finish; fi
  if [[ "$command" == upgrade ]]; then hive_setup_refresh_certificate; hive_admin_access_offer "$interactive"; fi
}
