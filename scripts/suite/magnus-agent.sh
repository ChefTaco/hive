#!/usr/bin/env bash
# hive.sh magnus-agent install|status|remove: the Magnus agent on a fleet host, through the
# controller's normal transport. The default host is the Magnus host; --host names an inventory
# host or an SSH target (user@host, with --ssh-config and --sudo-password-file as needed).
# The agent version and its tarball integrity come from the signed release; the node credentials
# move from the Magnus host's configuration to the agent's root-only environment without being
# printed, passed as arguments or written anywhere else.
# With a Magnus that has per-node credentials, a new agent also gets its own node key: Magnus
# issues a one-time enrollment token on its host, the token travels like the credentials, and the
# agent's own enroll command binds the key before its service first starts. Existing agents bind
# their keys by Magnus's automatic upgrade; an agent that has a key keeps it.
# A release pinning Magnus 3.0.0 or later (hive_magnus_node_keys_only) copies no fleet-wide node
# secret at all: Magnus authenticates nodes by their keys only and has closed the automatic
# upgrade, so every agent without a key is enrolled with a token, and the token is required. An
# existing agent's environment keeps the secret lines it has; they are never removed here.

# The release's signed reviewed-extension list (components.magnus.reviewedExtensions pins its
# version and SHA-256), from beside the manifest: releases/X.Y.Z.reviewed-extensions.json and its
# detached signature. It is verified here with the release's publisher key before it leaves this
# controller, and again by the agent with the key it pins. Prints the request fragment
# {version,sha256,list,signature} (the files base64-encoded), or nothing when the release pins none.
hive_magnus_reviewed_extensions() {
  local pin list
  pin=$(jq -c '.components.magnus.reviewedExtensions // empty' "$HIVE_MANIFEST") || hive_die 'The release manifest could not be read'
  [[ -n "$pin" ]] || return 0
  jq -e '(.version|type=="number" and .>0 and floor==.) and (.sha256|type=="string" and test("^[a-f0-9]{64}$"))' <<< "$pin" >/dev/null || hive_die 'The release pins an invalid reviewed-extension list'
  list="${HIVE_MANIFEST%.json}.reviewed-extensions.json"
  [[ -f "$list" && ! -L "$list" && -f "$list.sig" && ! -L "$list.sig" ]] ||
    hive_die "Release $HIVE_VERSION pins signed reviewed-extension list $(jq -r .version <<< "$pin"), but $list or its signature $list.sig is missing; nothing was changed"
  [[ $(sha256sum "$list" | cut -d' ' -f1) == $(jq -r .sha256 <<< "$pin") ]] || hive_die "$list differs from the list release $HIVE_VERSION pins; nothing was changed"
  openssl pkeyutl -verify -pubin -inkey "${HIVE_TRUST_KEY:-$HIVE_ROOT/trust/publisher.pub}" -rawin -in "$list" -sigfile "$list.sig" >/dev/null 2>&1 ||
    hive_die "The signature of $list does not verify with the publisher key; nothing was changed"
  jq -e --argjson pin "$pin" '.schema==1 and .version==$pin.version' "$list" >/dev/null 2>&1 || hive_die "$list is not reviewed-extension list $(jq -r .version <<< "$pin"); nothing was changed"
  jq -nc --argjson pin "$pin" --arg list "$(base64 -w0 "$list")" --arg signature "$(base64 -w0 "$list.sig")" '{version:$pin.version,sha256:$pin.sha256,list:$list,signature:$signature}'
}

# What the agent host reported for the list (RESULT: {state,version,agentVersion,message} or null).
# Fails when the agent refused the list: it then keeps the pins it had (fail closed).
hive_magnus_reviewed_extensions_report() { # RESULT
  local result=$1
  case $(jq -r '.state // empty' <<< "$result" 2>/dev/null) in
    installed) printf 'Signed reviewed-extension list %s on %s: installed; the agent verified its signature.\n' "$(jq -r .version <<< "$result")" "$HIVE_AGENT_HOST";;
    skipped) printf 'Note: the Magnus agent %s on %s has no reviewed-extensions install command, so the signed reviewed-extension list %s of this release was not installed. The agent keeps the reviewed list built into it; a Magnus agent that has the command installs the list when it is installed or updated.\n' \
      "$(jq -r '.agentVersion // "of this host"' <<< "$result")" "$HIVE_AGENT_HOST" "$(jq -r .version <<< "$result")";;
    refused) printf 'Error: the Magnus agent on %s refused the signed reviewed-extension list %s and keeps the reviewed pins it had (it refuses a signature that does not verify with its pinned key, and a lower version than its own unless an operator passes --allow-rollback): %s\n' \
      "$HIVE_AGENT_HOST" "$(jq -r .version <<< "$result")" "$(jq -r '.message // ""' <<< "$result")" >&2; return 1;;
  esac
}

hive_magnus_agent_release() {
  jq -ce '.components.magnus.agentPackage|select(.name=="@hivemagnus/magnus-agent" and (.version|test("^[0-9]+\\.[0-9]+\\.[0-9]+$")) and (.integrity|test("^sha512-[A-Za-z0-9+/]{86}==$")))' "$HIVE_MANIFEST" 2>/dev/null ||
    hive_die "Release $HIVE_VERSION pins no Magnus agent package. Use the checkout of a release that does (2.0.4 or later)"
}

# The host to run on: an inventory host, or a fleet host given as an SSH target, added to a
# private copy of the configuration that only this command uses.
hive_magnus_agent_target() {
  local target=$1 magnus_host console_host
  magnus_host=$(jq -r .components.magnus.host "$HIVE_CONFIG")
  if [[ -z "$target" ]]; then HIVE_AGENT_HOST=$magnus_host
  elif jq -e --arg host "$target" '.hosts[$host]!=null' "$HIVE_CONFIG" >/dev/null; then HIVE_AGENT_HOST=$target
  else
    [[ "$target" =~ ^[A-Za-z0-9._-]+@[A-Za-z0-9.-]+$ ]] || hive_die '--host is an inventory host ID or an SSH target such as deploy@node-1.example.com'
    HIVE_AGENT_CONFIG_DIRECTORY=$(mktemp -d)
    jq --arg target "$target" --arg ssh "$HIVE_AGENT_SSH_CONFIG" --arg sudo "$HIVE_AGENT_SUDO_FILE" \
      '.hosts["fleet-agent"]={target:$target,directory:"/opt/magnus-agent"}+(if $ssh!="" then {sshConfig:$ssh} else {} end)+(if $sudo!="" then {sudoPasswordFile:$sudo} else {} end)' \
      "$HIVE_CONFIG" > "$HIVE_AGENT_CONFIG_DIRECTORY/installation.json"
    chmod 600 "$HIVE_AGENT_CONFIG_DIRECTORY/installation.json"
    trap hive_cleanup EXIT
    HIVE_AGENT_HOST=fleet-agent HIVE_AGENT_BASE_CONFIG=$HIVE_CONFIG HIVE_CONFIG=$HIVE_AGENT_CONFIG_DIRECTORY/installation.json
  fi
  HIVE_MAGNUS_HOST=$magnus_host
  console_host=$(jq -r .console.host "$HIVE_CONFIG")
  [[ "$HIVE_AGENT_HOST" == "$console_host" ]] && HIVE_AGENT_ON_CONSOLE=true || HIVE_AGENT_ON_CONSOLE=false
}

# Runs one host action. On the local host it runs as root through sudo when this account is not
# root; the request still travels on standard input only.
hive_magnus_agent_action() {
  local host=$1 action=$2 request=$3 root=${4:-false} target
  local HIVE_HOST_SUDO_FILE=${HIVE_HOST_SUDO_FILE:-}
  if [[ "$host" == "${HIVE_AGENT_HOST:-}" && -n "${HIVE_AGENT_SUDO_FILE:-}" ]]; then HIVE_HOST_SUDO_FILE=$HIVE_AGENT_SUDO_FILE; fi
  target=$(jq -r --arg host "$host" '.hosts[$host].target' "$HIVE_CONFIG")
  if [[ "$root" == true && "$target" == local && $(id -u) != 0 ]]; then
    HIVE_HOST_LOCAL_SUDO=true HIVE_HOST_ACTION=$action HIVE_MAGNUS_AGENT_INPUT=$request hive_host "$host" "$(cat "$HIVE_ROOT/scripts/suite/env-file-host.sh" "$HIVE_ROOT/scripts/suite/magnus-environment-host.sh" "$HIVE_ROOT/scripts/suite/magnus-agent-host.sh")"
  else
    HIVE_HOST_ACTION=$action HIVE_MAGNUS_AGENT_INPUT=$request hive_host "$host" "$(cat "$HIVE_ROOT/scripts/suite/env-file-host.sh" "$HIVE_ROOT/scripts/suite/magnus-environment-host.sh" "$HIVE_ROOT/scripts/suite/magnus-agent-host.sh")"
  fi
}

# The gateway's audit records of an approval go to an owner-only log beside the installation
# file, not to the terminal.
hive_magnus_agent_trust() {
  local log
  log="$(dirname -- "${HIVE_AGENT_BASE_CONFIG:-$HIVE_CONFIG}")/magnus-trust.log"
  (umask 077; touch "$log")
  HIVE_CONFIG=${HIVE_AGENT_BASE_CONFIG:-$HIVE_CONFIG} hive_magnus_trust "$@" >> "$log" 2>&1 || { tail -n 5 -- "$log" >&2; return 1; }
}

hive_magnus_agent_confirm() { # FLAG QUESTION
  [[ "$1" != true ]] || return 0
  [[ -t 0 ]] || return 1
  hive_confirm "$2"
}

# The setup checklist's agent item is the agent on the Magnus host at the release's pin. Once an
# install leaves exactly that version running and Magnus has accepted its heartbeat, the item is
# recorded as done, as post-upgrade and guided setup record it; an agent on a fleet host never
# settles it. Without a recorded checklist (a registry before 1.3.0) nothing is recorded.
hive_magnus_agent_settle_checklist() { # INSTALLED_VERSION PINNED_VERSION
  local checklist
  [[ "$HIVE_AGENT_HOST" == "$HIVE_MAGNUS_HOST" && -n "$1" && "$1" == "$2" ]] || return 0
  if checklist=$(hive_checklist_recorded 2>/dev/null); then hive_checklist_settle "$checklist" magnus-agent-enrolled done || true; fi
}

hive_magnus_agent_node_record() { # FQDN
  local directory
  directory=$(jq -r --arg host "$HIVE_MAGNUS_HOST" '.hosts[$host].directory' "${HIVE_AGENT_BASE_CONFIG:-$HIVE_CONFIG}")
  HIVE_CONFIG=${HIVE_AGENT_BASE_CONFIG:-$HIVE_CONFIG} hive_magnus_agent_action "$HIVE_MAGNUS_HOST" magnus-agent-heartbeat \
    "$(jq -nc --arg compose "$directory/compose.json" --arg fqdn "$1" '{compose:$compose,hostFqdn:$fqdn}')"
}

# Per-node credentials on the Magnus host (MODE inspect or issue). An issue prints a one-time
# token: its caller sends the output straight to an owner-only file.
hive_magnus_agent_node_credential() { # MODE FQDN [AGENT_VERSION]
  local directory
  directory=$(jq -r --arg host "$HIVE_MAGNUS_HOST" '.hosts[$host].directory' "${HIVE_AGENT_BASE_CONFIG:-$HIVE_CONFIG}")
  HIVE_CONFIG=${HIVE_AGENT_BASE_CONFIG:-$HIVE_CONFIG} hive_magnus_agent_action "$HIVE_MAGNUS_HOST" magnus-agent-node-credential \
    "$(jq -nc --arg compose "$directory/compose.json" --arg fqdn "$2" --arg mode "$1" --arg version "${3:-}" '{compose:$compose,hostFqdn:$fqdn,mode:$mode,agentVersion:$version}')"
}

# How this install gives the agent its node key, printed before the confirmation: legacy (a
# Magnus without per-node credentials: the shared secret only, as before), keep (the agent has a
# key), automatic (an existing agent binds its key itself) or token (a new agent).
hive_magnus_agent_credential_plan() { # INSPECT IDENTITY
  local inspect=$1 identity=$2 server_key
  server_key=$(jq -r 'if .credential.state=="active" then .credential.keyFingerprint // "" else "" end' <<< "$inspect")
  if [[ $(jq -r .identity.state <<< "$identity") != none ]]; then
    HIVE_AGENT_CREDENTIALS=keep
    printf 'Node key: %s (%s); it is kept, no new enrollment.\n' "$(jq -r '.identity.keyFingerprint // "fingerprint unknown"' <<< "$identity")" "$(jq -r .identity.state <<< "$identity")"
    [[ $(jq -r .identity.state <<< "$identity") != unbound ]] || printf 'Magnus has not bound this key yet. If it refuses it, re-enroll the node as the Magnus node credentials guide describes.\n'
  elif [[ $(jq -r .unit <<< "$identity") == true && "${HIVE_AGENT_KEYS_ONLY:-false}" == true ]]; then
    HIVE_AGENT_CREDENTIALS=token
    printf 'Node key: none yet. The Magnus of this release no longer binds keys automatically, so this existing agent is enrolled with a one-time token that Magnus issues on its host; the token is never shown.\n'
    [[ -z "$server_key" ]] || printf 'Magnus holds key %s for this node but the agent has none; the enrollment replaces it.\n' "$server_key"
  elif [[ $(jq -r .unit <<< "$identity") == true ]]; then
    HIVE_AGENT_CREDENTIALS=automatic
    printf 'Node key: none yet. This existing agent binds its own key after the update (Magnus automatic upgrade); no token is issued.\n'
    [[ -z "$server_key" ]] || printf 'Warning: Magnus holds key %s for this node but the agent has none, so Magnus refuses it. Reset or re-enroll the node as the Magnus node credentials guide describes.\n' "$server_key" >&2
  else
    HIVE_AGENT_CREDENTIALS=token
    printf 'Node key: the new agent is enrolled with a one-time token that Magnus issues on its host; the token is never shown.\n'
    [[ -z "$server_key" ]] || printf 'Magnus holds key %s for this node from an earlier agent; the enrollment replaces it.\n' "$server_key"
  fi
}

hive_magnus_agent_prepare_ardent() {
  local request=$1 review
  [[ "$HIVE_AGENT_HOST" == "$HIVE_MAGNUS_HOST" && "$HIVE_AGENT_ON_CONSOLE" == true ]] || hive_die 'Fresh Ardent preparation is for the single-host installation; other nodes use Magnus independent enrollment review'
  jq -e '.bootstrap!=null and (.hosts|length)==1' "$HIVE_CONFIG" >/dev/null || hive_die 'Fresh Ardent preparation requires a single-host fresh installation'
  review=$(hive_magnus_agent_action "$HIVE_AGENT_HOST" magnus-agent-ardent-review "$request" true) || hive_die 'Fresh Ardent review did not pass; no scope was granted'
  jq . <<< "$review"
  [[ $(jq -r .state <<< "$review") != active ]] || return 0
  hive_magnus_agent_confirm "${HIVE_CONFIRMED:-false}" 'Approve this fresh-node review and enable only managed Ardent actions? Web terminals, node-wide commands and cron remain unavailable on this node.' || hive_die 'Review was not approved; nothing was enrolled'
  request=$(jq -c --arg sha "$(jq -er .reviewSHA256 <<< "$review")" '.mode="apply" | .reviewSHA256=$sha' <<< "$request")
  hive_magnus_agent_action "$HIVE_AGENT_HOST" magnus-agent-ardent-review "$request" true || hive_die 'Enrollment held: retain its current drain and inspect the reported proof failure before retrying'
}

# Reuse the signed native installer for required runtime upgrades and explicit full-node posture.
hive_magnus_agent_enrollment_runtime() {
  local release_arguments=(--release "$HIVE_VERSION" --manifest "$HIVE_MANIFEST" --signature "$HIVE_SIGNATURE" --trust-key "$HIVE_TRUST_KEY")
  [[ -z "${HIVE_AGENT_SUDO_FILE:-}" ]] || release_arguments+=(--sudo-password-file "$HIVE_AGENT_SUDO_FILE")
  HIVE_FULL_NODE_ENROLLMENT=true HIVE_MAGNUS_AGENT_ROOT="${HIVE_MAGNUS_AGENT_ROOT:-/opt/magnus-agent}" \
    bash "$HIVE_ROOT/hive.sh" magnus-agent install --config "$HIVE_CONFIG" "${release_arguments[@]}" --install-node --yes
}

hive_magnus_agent_terminal_routes() {
  local request=$1
  if jq -e '.gatewaySelected==true' <<< "$request" >/dev/null; then
    hive_magnus_agent_action "$HIVE_AGENT_HOST" magnus-agent-terminal-preflight "$request" true || hive_die 'Managed terminal routes are unavailable; repair the native ingress before enrollment'
  fi
}

# Full-node enrollment deliberately includes the scheduler and retains its external OS boundary.
hive_magnus_agent_enroll() (
  local request=$1 review status runtime_ready=false terminal_user wanted
  [[ "$HIVE_AGENT_HOST" == "$HIVE_MAGNUS_HOST" && "$HIVE_AGENT_ON_CONSOLE" == true ]] || hive_die 'Installer enrollment requires its single-host node; use Magnus independent review for other nodes'
  jq -e '.bootstrap!=null and (.hosts|length)==1' "$HIVE_CONFIG" >/dev/null || hive_die 'Installer-owned single-host configuration required'
  request=$(jq -c --argjson retention "$(hive_retention_schedule_review)" '.retentionSchedule=$retention' <<< "$request")
  status=$(hive_magnus_agent_action "$HIVE_AGENT_HOST" magnus-agent-ardent-review "$(jq -c '.mode="status"' <<< "$request")" true)
  wanted=$(hive_magnus_agent_release | jq -er .version)
  terminal_user=$(jq -r '.bootstrap.magnusGateway.sshUsername // ""' "$HIVE_CONFIG")
  if jq -e --arg version "$wanted" --arg terminal "$terminal_user" '.agentRuntime.version==$version and .agentRuntime.supervisor==true and .agentRuntime.terminalUser==$terminal' <<< "$status" >/dev/null; then runtime_ready=true; fi
  if [[ $(jq -r .state <<< "$status") != enrolled || "$runtime_ready" != true ]]; then
    # Guided setup asked this already, in one question with the same explanation.
    [[ ${HIVE_SETUP_ENROLL_CONFIRMED:-false} == true ]] ||
      hive_magnus_agent_confirm "${HIVE_CONFIRMED:-false}" 'Prepare full-node enrollment? This updates the pinned host agent and supervisor, enables cron, temporarily pauses owned Ardent profiles, and reviews commands, schedules and web terminals.' || hive_die 'Full-node review was not started'
    [[ "$runtime_ready" == true ]] || hive_magnus_agent_enrollment_runtime
  fi
  if [[ $(jq -r .state <<< "$status") == enrolled ]]; then
    hive_magnus_agent_action "$HIVE_AGENT_HOST" magnus-agent-ardent-review "$(jq -c '.mode="release"' <<< "$request")" true
    hive_magnus_agent_action "$HIVE_AGENT_HOST" magnus-agent-node-maintenance "$(jq -c '.mode="resume"' <<< "$request")" true
    hive_magnus_agent_terminal_routes "$request"
    status=$(hive_magnus_agent_action "$HIVE_AGENT_HOST" magnus-agent-ardent-review "$(jq -c '.mode="status"' <<< "$request")" true) || hive_die 'Full-node status could not be read after runtime preparation'
    jq -e --arg version "$wanted" --arg terminal "$terminal_user" '.state=="enrolled" and .agentRuntime.version==$version and .agentRuntime.supervisor==true and .agentRuntime.terminalUser==$terminal' <<< "$status" >/dev/null || hive_die 'Full-node runtime preparation needs review; the pinned runtime was not verified'
    printf '%s\n' "$status"; return; fi
  hive_magnus_agent_terminal_routes "$request"
  trap 'hive_magnus_agent_action "$HIVE_AGENT_HOST" magnus-agent-ardent-review "$(jq -c '\''.mode="release"'\'' <<< "$request")" true || printf "Admission remains held for independent review.\n" >&2; hive_magnus_agent_action "$HIVE_AGENT_HOST" magnus-agent-node-maintenance "$(jq -c '\''.mode="resume"'\'' <<< "$request")" true || printf "Owned profiles need resume: rerun magnus-agent enroll to recover its maintenance receipt.\n" >&2' EXIT
  hive_magnus_agent_action "$HIVE_AGENT_HOST" magnus-agent-node-maintenance "$(jq -c '.mode="pause"' <<< "$request")" true >/dev/null
  # Source discovery may socket-activate an otherwise idle user D-Bus helper. Prepare
  # discovery before capturing what the operator approves; never relax the apply digest.
  hive_magnus_agent_action "$HIVE_AGENT_HOST" magnus-agent-ardent-review "$request" true >/dev/null || hive_die 'Full-node discovery is incomplete; enrollment remains held'
  review=$(hive_magnus_agent_action "$HIVE_AGENT_HOST" magnus-agent-ardent-review "$request" true) || hive_die 'Full-node evidence is incomplete; enrollment remains held'
  hive_magnus_agent_review_summary "$review"
  hive_magnus_agent_confirm "${HIVE_CONFIRMED:-false}" 'Approve this exact full-node review? Magnus commands, managed cron and restricted web terminals will be enabled; observed OS and verified Hive maintenance schedules remain outside Magnus.' || hive_die 'Full-node review was not approved'
  request=$(jq -c --arg sha "$(jq -er .reviewSHA256 <<< "$review")" '.mode="apply" | .reviewSHA256=$sha' <<< "$request")
  hive_magnus_agent_action "$HIVE_AGENT_HOST" magnus-agent-ardent-review "$request" true >/dev/null || hive_die 'Enrollment held; retain evidence and retry after resolving the reported blocker'
  hive_magnus_agent_action "$HIVE_AGENT_HOST" magnus-agent-ardent-review "$(jq -c '.mode="release"' <<< "$request")" true >/dev/null || hive_die 'Enrollment completed but admission remains held; rerun enrollment to recover'
  hive_magnus_agent_action "$HIVE_AGENT_HOST" magnus-agent-node-maintenance "$(jq -c '.mode="resume"' <<< "$request")" true >/dev/null || hive_die 'Enrollment completed but owned profiles need resume; rerun enrollment to recover'
  trap - EXIT
  printf 'Full-node enrollment is complete: %s is a full Magnus node, and owned Ardent profiles were resumed.\n' "$(jq -r '.evidence.nodeFqdn // .evidence.nodeId // "this node"' <<< "$review")"
)

# What the operator approves, in a few lines; the exact evidence it is bound to goes to a protected file.
hive_magnus_agent_review_summary() { # REVIEW_JSON
  local file
  file="$(dirname -- "$HIVE_CONFIG")/full-node-review-$(jq -r '(.reviewSHA256 // "unknown")[0:12]' <<< "$1").json"
  (umask 077; jq . <<< "$1" > "$file")
  jq -r --arg file "$file" '(.evidence // {}) as $e | ($e.agentRuntime // {}) as $a | ($e.owner // {}) as $o | ($e.scheduler // {}) as $s |
    "Full-node review of \($e.nodeFqdn // "this node")" + (if $e.nodeId then " (node \($e.nodeId))" else "" end) + ":",
    (if $a.version then "  Agent:        \($a.version)" + (if $a.supervisor then ", with its supervisor" else "" end) + (if ($a.terminalUser // "") != "" then ", web terminal account \($a.terminalUser)" else "" end) else empty end),
    (if $o.username then "  Ardent owner: \($o.username), \($o.profileCount // 0) profile(s)" else empty end),
    "  Schedules:    \($s.activeCount // 0) active and \($s.unknownCount // 0) unknown managed jobs; \(($s.issues // [])|length) issue(s)" + (if (($s.issues // [])|length)>0 then ": " + ($s.issues|map(tostring)|join("; ")) else "" end),
    (if (.capabilities // [])|length>0 then "  Enables:      \(.capabilities|join(", "))" else empty end),
    (if .boundary then "  \(.boundary)" else empty end),
    "  Exact evidence (review \((.reviewSHA256 // "")[0:12])): \($file)"' <<< "$1"
}

# Removes on the agent host what this installation's installer set up there, as the ownership
# record on that host proves it (magnus-agent-host.sh remove_agent): the agent, its staged
# packages, and the native account with its home unless that holds Ardent profiles and
# DELETE_PROFILES is not true. Prints what was removed and what was kept, with the reason. Fails
# when something was kept for any reason but its profiles (or another agent's command units), so
# the operator sees what is left. Status 75: the host stopped the removal before deleting anything
# (the agent's command units could not be listed or stopped), and repeating it can finish it.
hive_magnus_agent_remove_owned() { # DELETE_PROFILES
  local result status
  result=$(hive_magnus_agent_action "$HIVE_AGENT_HOST" magnus-agent-remove \
    "$(jq -nc --arg root "${HIVE_MAGNUS_AGENT_ROOT:-}" --argjson profiles "${1:-false}" '{deleteProfiles:$profiles}+(if $root!="" then {root:$root} else {} end)')" true) || {
    status=$?
    if ((status == 75)); then printf 'Hive: the Magnus agent on %s was not removed; see above.\n' "$HIVE_AGENT_HOST" >&2; return 75; fi
    printf 'Hive: nothing more was removed on %s; see above.\n' "$HIVE_AGENT_HOST" >&2; return 1; }
  jq -e '(.removed|type=="array") and (.kept|type=="array")' <<< "$result" >/dev/null 2>&1 || { printf 'Hive: the agent host returned no removal report.\n' >&2; return 1; }
  if jq -e '(.removed|length)==0 and (.kept|length)==0' <<< "$result" >/dev/null; then
    printf 'No Magnus agent, staged packages or native account of this installation is on %s.\n' "$HIVE_AGENT_HOST"
  fi
  jq -r --arg host "$HIVE_AGENT_HOST" '.removed[] | "Removed \(.) on \($host)."' <<< "$result"
  jq -r --arg host "$HIVE_AGENT_HOST" '.kept[] | "Kept \(.what) on \($host): \(.reason)."' <<< "$result" >&2
  if jq -e '[.kept[]|select(.code|IN("profiles","record-guard","other-command-units")|not)]|length>0' <<< "$result" >/dev/null; then
    printf 'Hive: Hive removes only what the ownership record on %s shows this installation created. Remove what is left with the tooling that installed it, or by hand as deployment/README.md#uninstalling describes.\n' "$HIVE_AGENT_HOST" >&2
    return 1
  fi
}

hive_magnus_agent() {
  local subcommand=${1:-} port origin console_name preflight package fqdn request certificate magnus_directory started record fingerprint result
  jq -e '.components.magnus!=null' "$HIVE_CONFIG" >/dev/null || hive_die 'This installation has no Magnus'
  case "$subcommand" in install|status|remove|prepare-ardent|enroll|reviewed-extensions) ;; *) hive_die 'Use: magnus-agent install|status|remove|prepare-ardent|enroll|reviewed-extensions --config FILE [--host TARGET] [--install-node] [--trust] [--delete-agent-profiles] [--yes]';; esac
  [[ "${HIVE_AGENT_DELETE_PROFILES:-false}" != true || "$subcommand" == remove ]] || hive_die '--delete-agent-profiles applies only to magnus-agent remove'
  port=$(jq -r '[.console.nativeListeners // [] | .[] | select(.component=="magnus") | .port][0] // empty' "$HIVE_CONFIG")
  [[ -n "$port" || "$subcommand" != install ]] || hive_die 'This installation publishes no Magnus agent port, so an agent could not reach Magnus. A fresh installation gets one from the setup question "Port for Magnus host agents" (console.nativeListeners in the installation file); a Magnus added later gets one with hive.sh add magnus --agent-port PORT. Giving a Magnus that already runs a port is not supported: removing and adding it again keeps none of its data, since add refuses a kept store. See deployment/FULL.md#magnus-host-agents'
  origin=$(jq -r .origin "$HIVE_CONFIG"); console_name=${origin#https://}; console_name=${console_name%%:*}
  magnus_directory=$(jq -r --arg host "$(jq -r .components.magnus.host "$HIVE_CONFIG")" '.hosts[$host].directory' "$HIVE_CONFIG")
  hive_magnus_agent_target "$HIVE_AGENT_TARGET"
  preflight=$(hive_magnus_agent_action "$HIVE_AGENT_HOST" magnus-agent-preflight '{}') || hive_die "Host $HIVE_AGENT_HOST could not be checked; see above"
  if [[ "$HIVE_AGENT_ON_CONSOLE" == true ]]; then fqdn=$console_name; else fqdn=$(jq -r .tailnetName <<< "$preflight"); fi

  case "$subcommand" in
    prepare-ardent|enroll)
      local script=ardent-enrollment.mjs
      [[ "$subcommand" != enroll ]] || script=node-enrollment.mjs
      request=$(jq -nc --arg root "${HIVE_MAGNUS_AGENT_ROOT:-/opt/magnus-agent}" --arg compose "$magnus_directory/compose.json" --arg config "$magnus_directory/config" --arg fqdn "$fqdn" \
        --arg script "$(base64 -w0 "$HIVE_ROOT/scripts/suite/$script")" --arg terminalRouteScript "$(base64 -w0 "$HIVE_ROOT/scripts/suite/terminal-authority.mjs")" --argjson gateway "$(jq '.components["magnus-gateway"]!=null' "$HIVE_CONFIG")" \
        '{root:$root,compose:$compose,configurationDirectory:$config,hostFqdn:$fqdn,reviewScript:$script,terminalRouteScript:$terminalRouteScript,gatewaySelected:$gateway,mode:"inspect"}')
      if hive_magnus_node_keys_only; then request=$(jq -c '.nodeKeysOnly=true' <<< "$request"); fi
      if [[ "$subcommand" == enroll ]]; then hive_magnus_agent_enroll "$request"; else hive_magnus_agent_prepare_ardent "$request"; fi; return;;
    status)
      record=$(hive_magnus_agent_node_record "$fqdn" 2>/dev/null || printf 'null\n')
      # The web terminal approval of this node, when the suite has the gateway; one JSON document.
      local approval=null
      if [[ -n "$record" && "$record" != null ]] && jq -e '.components["magnus-gateway"]!=null' "$HIVE_CONFIG" >/dev/null; then
        approval=$(HIVE_CONFIG=${HIVE_AGENT_BASE_CONFIG:-$HIVE_CONFIG} hive_magnus_trust list 2>/dev/null |
          jq -Rc --arg id "$(jq -r .id <<< "$record")" 'fromjson? | select(.nodeId==$id)' | head -n 1)
        approval=${approval:-false}
      fi
      jq -n --arg host "$HIVE_AGENT_HOST" --arg fqdn "$fqdn" --argjson preflight "$preflight" --argjson node "${record:-null}" --argjson approval "$approval" \
        '{host:$host,hostFqdn:$fqdn,installedVersion:(($preflight.installedVersion|if .=="" then null else . end) // $node.agentVersion?),service:$preflight.service,node:$node,webTerminalApproval:$approval}'
      return;;
    reviewed-extensions)
      # Only the release's signed list, on an installed agent; the agent itself is left as it is.
      local reviewed
      reviewed=$(hive_magnus_reviewed_extensions) || exit 1
      if [[ -z "$reviewed" ]]; then printf 'Release %s pins no signed reviewed-extension list; the agents keep the lists they have.\n' "$HIVE_VERSION"; return 0; fi
      result=$(hive_magnus_agent_action "$HIVE_AGENT_HOST" magnus-agent-reviewed-extensions \
        "$(jq -nc --argjson reviewed "$reviewed" --arg root "${HIVE_MAGNUS_AGENT_ROOT:-}" '{reviewedExtensions:$reviewed}+(if $root!="" then {root:$root} else {} end)')" true) ||
        hive_die "The signed reviewed-extension list was not installed on $HIVE_AGENT_HOST; see above"
      hive_magnus_reviewed_extensions_report "$(jq -c '.reviewedExtensions // null' <<< "$result")" || hive_die 'The agent kept its reviewed-extension list'
      return;;
    remove)
      local delete_profiles=${HIVE_AGENT_DELETE_PROFILES:-false} answer='' removal=0
      if [[ "$delete_profiles" == true ]]; then
        hive_magnus_agent_confirm "$HIVE_CONFIRMED" "Stop and remove the Magnus agent on $HIVE_AGENT_HOST, and delete the native account the installer created with its home and every Ardent profile in it?" || hive_die 'Cancelled; nothing was changed'
        # As for uninstall --purge, --yes never answers this.
        read -r -p "Type the installation name, $HIVE_ID, to delete its Ardent profiles: " answer || true
        [[ "$answer" == "$HIVE_ID" ]] || hive_die 'The installation name was not typed; nothing was changed'
      else
        hive_magnus_agent_confirm "$HIVE_CONFIRMED" "Stop and remove the Magnus agent on $HIVE_AGENT_HOST?" || hive_die 'Cancelled; nothing was changed'
      fi
      record=$(hive_magnus_agent_node_record "$fqdn" 2>/dev/null || printf 'null\n')
      hive_magnus_agent_remove_owned "$delete_profiles" || removal=$?
      printf 'Magnus keeps its record of the node.\n'
      if [[ "$HIVE_AGENT_TRUST" == true && -n "$record" && "$record" != null ]] && jq -e '.components["magnus-gateway"]!=null' "$HIVE_CONFIG" >/dev/null; then
        hive_magnus_agent_trust remove --node-id "$(jq -r .id <<< "$record")" --approved-by "${USER:-operator}" --approval-ref magnus-agent-remove &&
          printf 'Revoked the web terminal approval for this node.\n'
      fi
      ((removal == 0)) || hive_die 'Not everything on the host was removed; see above'
      return;;
  esac

  package=$(hive_magnus_agent_release)
  # Verified before anything changes: a release whose pinned list is missing or does not verify
  # installs nothing. The agent installs it after its package, before its service restarts.
  local reviewed
  reviewed=$(hive_magnus_reviewed_extensions) || exit 1
  [[ $(jq -r .systemd <<< "$preflight") == true ]] || hive_die "Host $HIVE_AGENT_HOST has no systemd; the agent runs as a systemd service"
  [[ $(jq -r .port.state <<< "$preflight") != occupied ]] || hive_die "Port 4100 on $HIVE_AGENT_HOST is in use by something other than the Magnus agent"
  [[ -n "$fqdn" ]] || hive_die "Host $HIVE_AGENT_HOST is not the console host and has no Tailscale certificate name; the agent needs a certificate for its listener"
  if [[ $(jq -r '.node.ok // false' <<< "$preflight") != true ]]; then
    printf 'Node.js on %s: %s. The Magnus agent needs ^24.22.3 or ^26.13.1.\n' "$HIVE_AGENT_HOST" "$(jq -r '.node.version // "not installed"' <<< "$preflight")"
    if ! hive_magnus_agent_confirm "$HIVE_AGENT_INSTALL_NODE" "Install Node.js 24 on $HIVE_AGENT_HOST from NodeSource's signed apt repository?"; then
      hive_die "Node.js was not installed. Install it yourself, then run this again: on $HIVE_AGENT_HOST, as root, add https://deb.nodesource.com/node_24.x (suite nodistro, component main) signed by https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key with fingerprint 6F71F525282841EEDAF851B42F59B5F99B1BE0B4, then apt-get install nodejs; or rerun with --install-node"
    fi
    [[ $(jq -r .apt <<< "$preflight") == true ]] || hive_die "Host $HIVE_AGENT_HOST has no apt; install Node.js 24 yourself"
    result=$(hive_magnus_agent_action "$HIVE_AGENT_HOST" magnus-agent-node '{}' true) || hive_die 'Node.js could not be installed; see above'
    printf 'Installed Node.js %s on %s.\n' "$(jq -r .node <<< "$result")" "$HIVE_AGENT_HOST"
  fi

  # The listener certificate: the console's own on the console host, renewed with it;
  # elsewhere a Tailscale certificate the agent renews itself.
  if [[ "$HIVE_AGENT_ON_CONSOLE" == true ]]; then
    certificate=$(jq -c '{certificate:.bootstrap.certificateFile,key:.bootstrap.privateKeyFile,renewal:"console"}' "$HIVE_CONFIG")
  else
    [[ $(jq -r .tailscale <<< "$preflight") == true ]] || hive_die "Host $HIVE_AGENT_HOST has no tailscale for its listener certificate"
    certificate=$(jq -nc --arg root "${HIVE_MAGNUS_AGENT_ROOT:-/opt/magnus-agent}" '{certificate:($root+"/certs/agent.crt"),key:($root+"/certs/agent.key"),renewal:"tailscale"}')
  fi
  request=$(jq -nc --argjson package "$package" --arg control "https://$console_name:$port" --arg fqdn "$fqdn" --argjson certificate "$certificate" \
    --arg root "${HIVE_MAGNUS_AGENT_ROOT:-}" '{package:$package,controlApiUrl:$control,hostFqdn:$fqdn,certificate:$certificate}+(if $root!="" then {root:$root} else {} end)')
  if [[ "$HIVE_AGENT_ON_CONSOLE" == true ]] && jq -e '.components["magnus-gateway"]!=null' "$HIVE_CONFIG" >/dev/null; then
    request=$(jq -c --arg user "$(jq -er .bootstrap.magnusGateway.sshUsername "$HIVE_CONFIG")" '.terminalUser=$user' <<< "$request")
  fi
  if [[ ${HIVE_FULL_NODE_ENROLLMENT:-false} == true ]]; then request=$(jq -c '.enableSupervisor=true' <<< "$request"); fi
  if [[ -n "$reviewed" ]]; then request=$(jq -c --argjson reviewed "$reviewed" '.reviewedExtensions=$reviewed' <<< "$request"); fi
  HIVE_AGENT_KEYS_ONLY=false
  if hive_magnus_node_keys_only; then HIVE_AGENT_KEYS_ONLY=true; request=$(jq -c '.nodeKeysOnly=true' <<< "$request"); fi
  # The node credentials: read on the Magnus host itself when the agent runs there; for another
  # host they stream through this controller in an owner-only file and on standard input only.
  # hive_cleanup removes the file on every exit, so an interrupt at the prompt below leaves nothing.
  # Before Magnus 3.0.0 the fleet-wide secrets are written for every agent, also one that gets a
  # node key: mixed fleets need them. With Magnus 3.0.0 or later none is read or copied.
  local secrets='' inspect identity merged
  if [[ "$HIVE_AGENT_KEYS_ONLY" == true ]]; then :
  elif [[ "$HIVE_AGENT_HOST" == "$HIVE_MAGNUS_HOST" ]]; then
    request=$(jq -c --arg file "$magnus_directory/config/magnus.env" '.magnusEnvironment=$file' <<< "$request")
  else
    secrets=$(mktemp); HIVE_AGENT_SECRETS=$secrets; trap hive_cleanup EXIT; chmod 600 "$secrets"
    HIVE_CONFIG=${HIVE_AGENT_BASE_CONFIG:-$HIVE_CONFIG} hive_magnus_agent_action "$HIVE_MAGNUS_HOST" magnus-agent-secrets \
      "$(jq -nc --arg file "$magnus_directory/config/magnus.env" '{magnusEnvironment:$file}')" > "$secrets" || { rm -f -- "$secrets"; hive_die 'The node credentials could not be read on the Magnus host'; }
  fi
  # Per-node credentials: what the running Magnus serves decides, not a version number, because
  # it is Magnus that issues the token and binds the key.
  HIVE_AGENT_CREDENTIALS=legacy
  inspect=$(hive_magnus_agent_node_credential inspect "$fqdn") && jq -e '.supported|type=="boolean"' <<< "$inspect" >/dev/null ||
    { [[ -z "$secrets" ]] || rm -f -- "$secrets"; hive_die 'Magnus could not be asked whether it has per-node credentials; see above'; }
  if [[ "$HIVE_AGENT_KEYS_ONLY" == true ]] && ! jq -e '.supported' <<< "$inspect" >/dev/null; then
    hive_die "This release pins Magnus $(jq -r .components.magnus.version "$HIVE_MANIFEST"), whose agents authenticate with their own node keys only, but the running Magnus issues no enrollment tokens. Upgrade Magnus to this release first, then run this again; nothing was changed"
  fi
  if jq -e '.supported' <<< "$inspect" >/dev/null; then
    identity=$(hive_magnus_agent_action "$HIVE_AGENT_HOST" magnus-agent-identity "$(jq -nc --arg root "${HIVE_MAGNUS_AGENT_ROOT:-}" 'if $root!="" then {root:$root} else {} end')" true) ||
      { [[ -z "$secrets" ]] || rm -f -- "$secrets"; hive_die "The node key on $HIVE_AGENT_HOST could not be read; see above"; }
    hive_magnus_agent_credential_plan "$inspect" "$identity"
  fi
  hive_magnus_agent_confirm "$HIVE_CONFIRMED" "Install or update the Magnus agent $(jq -r .version <<< "$package") on $HIVE_AGENT_HOST as $fqdn?" || { [[ -z "$secrets" ]] || rm -f -- "$secrets"; [[ -t 0 ]] || hive_die 'Cancelled; nothing was changed. Unattended use needs --yes'; hive_die 'Cancelled; nothing was changed'; }
  if [[ "$HIVE_AGENT_CREDENTIALS" == token ]]; then
    # The token goes from the Magnus host straight into an owner-only file, then into the secret
    # file of the install request; hive_cleanup removes both on every exit, an interrupt included.
    if [[ -z "$secrets" ]]; then secrets=$(mktemp); HIVE_AGENT_SECRETS=$secrets; trap hive_cleanup EXIT; chmod 600 "$secrets"; printf '{}\n' > "$secrets"; fi
    HIVE_AGENT_ENROLLMENT=$(mktemp); trap hive_cleanup EXIT; chmod 600 "$HIVE_AGENT_ENROLLMENT"
    hive_magnus_agent_node_credential issue "$fqdn" "$(jq -r .version <<< "$package")" > "$HIVE_AGENT_ENROLLMENT" ||
      { rm -f -- "$secrets" "$HIVE_AGENT_ENROLLMENT"; hive_die 'Magnus did not issue an enrollment token; nothing was installed'; }
    merged=$(jq -ce --slurpfile issued "$HIVE_AGENT_ENROLLMENT" '$issued[0].enrollmentToken as $token | select($token|type=="string" and test("^mne_[A-Za-z0-9_-]{43}$")) | .enrollmentToken=$token' "$secrets") ||
      { rm -f -- "$secrets" "$HIVE_AGENT_ENROLLMENT"; hive_die 'Magnus returned no valid enrollment token; nothing was installed'; }
    printf '%s\n' "$merged" > "$secrets"; merged=''
    printf 'Magnus issued a one-time enrollment token for node %s%s.\n' "$(jq -r .nodeId "$HIVE_AGENT_ENROLLMENT")" "$(jq -r 'if .registered then ", registered now" else "" end' "$HIVE_AGENT_ENROLLMENT")"
    rm -f -- "$HIVE_AGENT_ENROLLMENT"
    request=$(jq -c '.nodeCredentials="token"' <<< "$request")
  fi
  started=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  result=$(HIVE_HOST_SECRET_FILE=$secrets hive_magnus_agent_action "$HIVE_AGENT_HOST" magnus-agent-install "$request" true) || { [[ -z "$secrets" ]] || rm -f -- "$secrets"; hive_die 'The agent was not installed; see above'; }
  [[ -z "$secrets" ]] || rm -f -- "$secrets"
  printf 'Magnus agent %s on %s: service %s%s.\n' "$(jq -r .version <<< "$result")" "$HIVE_AGENT_HOST" "$(jq -r .service <<< "$result")" \
    "$(jq -r 'if .changed==false then ", already up to date and left running" else "" end' <<< "$result")"
  # A refused list fails the command once the agent itself is settled (heartbeat, approval) below.
  local list_refused=false
  hive_magnus_reviewed_extensions_report "$(jq -c '.reviewedExtensions // null' <<< "$result")" || list_refused=true
  if [[ "$HIVE_AGENT_CREDENTIALS" == token && $(jq -r '.nodeCredential.state // "unsupported"' <<< "$result") == unsupported ]]; then
    printf 'This agent version cannot enroll with a token: it uses the shared node secret, and the unused token expires within 15 minutes.\n'
  fi

  # Bounded wait for Magnus to accept the agent's heartbeat.
  local attempt
  for attempt in $(seq 1 24); do
    record=$(hive_magnus_agent_node_record "$fqdn" 2>/dev/null || true)
    if [[ -n "$record" && "$record" != null ]] && jq -e --arg since "$started" '.lastHeartbeatAt!=null and .lastHeartbeatAt>=$since' <<< "$record" >/dev/null; then break; fi
    record=''; sleep 5
  done
  [[ -n "$record" ]] || hive_die "Magnus has not accepted a heartbeat from $fqdn within 2 minutes. Check: journalctl -u magnus-agent on $HIVE_AGENT_HOST, and ./hive.sh magnus-agent status --config FILE"
  printf 'Magnus accepted the heartbeat: node %s (%s), %s.\n' "$(jq -r .id <<< "$record")" "$fqdn" "$(jq -r .status <<< "$record")"
  hive_magnus_agent_settle_checklist "$(jq -r '.version // empty' <<< "$result")" "$(jq -r .version <<< "$package")"

  if jq -e '.components["magnus-gateway"]!=null' "$HIVE_CONFIG" >/dev/null; then
    fingerprint=$(hive_magnus_agent_action "$HIVE_AGENT_HOST" magnus-agent-host-key '{}' | jq -r .fingerprint) || hive_die 'The host key could not be read'
    printf 'Host key read on %s: %s\n' "$HIVE_AGENT_HOST" "$fingerprint"
    if HIVE_CONFIG=${HIVE_AGENT_BASE_CONFIG:-$HIVE_CONFIG} hive_magnus_trust list 2>/dev/null |
      jq -Re --arg id "$(jq -r .id <<< "$record")" --arg host "$fqdn" --arg fingerprint "$fingerprint" \
        'fromjson? | select(.nodeId==$id and .host==$host and (.fingerprints|index($fingerprint)))' >/dev/null; then
      printf 'The web terminal approval of this host key is already in place.\n'
    elif hive_magnus_agent_confirm "$HIVE_AGENT_TRUST" "Approve this host key for the web terminal?"; then
      hive_magnus_agent_trust add --node-id "$(jq -r .id <<< "$record")" --host "$fqdn" --fingerprint "$fingerprint" \
        --approved-by "${USER:-operator}" --approval-ref magnus-agent-install || hive_die 'The web terminal approval failed; the agent is installed'
      printf 'The web terminal can open sessions on this node. The approval is recorded in %s.\n' "$(dirname -- "${HIVE_AGENT_BASE_CONFIG:-$HIVE_CONFIG}")/magnus-trust.log"
    else
      printf 'Not approved for the web terminal. Later: ./hive.sh magnus-trust add --config FILE --node-id %s --host %s --fingerprint %s --approved-by NAME --approval-ref REF\n' "$(jq -r .id <<< "$record")" "$fqdn" "$fingerprint"
    fi
  fi
  [[ "$HIVE_AGENT_CREDENTIALS" == legacy ]] || hive_magnus_agent_report_key "$result" "$record"
  [[ "$list_refused" != true ]] || hive_die "The Magnus agent $(jq -r .version <<< "$result") on $HIVE_AGENT_HOST is installed, but it refused the signed reviewed-extension list of release $HIVE_VERSION and keeps its previous reviewed pins; see above"
}

# The fleet's node-key readiness, read from Magnus on its host: one JSON line with supported, mode,
# modeDeprecated, enforceReady and the blocker codes with their counts (no node names). Fails when
# the installation runs no Magnus of its own or Magnus does not answer.
hive_magnus_node_summary() {
  local host directory
  host=$(jq -r '.components.magnus.host // empty' "$HIVE_CONFIG")
  [[ -n "$host" ]] || return 1
  directory=$(jq -r --arg host "$host" '.hosts[$host].directory' "$HIVE_CONFIG")
  hive_magnus_agent_action "$host" magnus-agent-node-summary "$(jq -nc --arg compose "$directory/compose.json" '{compose:$compose}')"
}

# The Ardent installations Magnus lists, read only (magnus-agent-ardent-installations): one JSON
# line with supported and, per installation, its node name, installed version, the version its
# node agent stages, a failed staged package and whether the node answered. A suite-managed Magnus
# is read on its host with its API secret; an external Magnus through Ardent Project Studio's own
# service identity, when this installation runs Studio. Fails when neither is there, or on no answer.
hive_magnus_ardent_installations() { hive_magnus_ardent_read magnus-agent-ardent-installations; }

# Runs one read-only Ardent host action (ACTION) where Magnus can be asked: a suite-managed Magnus
# on its host with its API secret, an external Magnus through Studio's service identity on Studio's
# host. Fails (status 1, no action) when neither is there.
hive_magnus_ardent_read() { # ACTION
  local host service
  if jq -e '.components.magnus!=null' "$HIVE_CONFIG" >/dev/null; then host=$(jq -r .components.magnus.host "$HIVE_CONFIG"); service=magnus
  elif jq -e '.external.magnus!=null and .components.ardentstudio!=null' "$HIVE_CONFIG" >/dev/null; then host=$(jq -r .components.ardentstudio.host "$HIVE_CONFIG"); service=ardentstudio
  else return 1; fi
  hive_magnus_agent_action "$host" "$1" \
    "$(jq -nc --arg compose "$(jq -r --arg host "$host" '.hosts[$host].directory' "$HIVE_CONFIG")/compose.json" --arg service "$service" '{compose:$compose,service:$service}')"
}

# The agent dependencies Magnus resolved for Ardent (magnus-agent-ardent-dependencies), read like
# the installations: one JSON line, {"supported":false} from a Magnus before 3.3.0, otherwise
# {"supported":true,"dependencies":[{name,status,source,endpoint,capabilities,reason}]}.
hive_magnus_ardent_dependencies() { hive_magnus_ardent_read magnus-agent-ardent-dependencies; }

# Prints the "Agent dependencies" section for REPORT (hive_magnus_ardent_dependencies output): each
# dependency's name, status and source, and why it is not usable when Magnus says.
hive_agent_dependencies_print() { # REPORT
  printf 'Agent dependencies:\n'
  jq -r '
    if .supported!=true then "  Magnus is too old to report agent dependencies (needs 3.3.0)"
    elif (.dependencies|length)==0 then "  Magnus reports no agent dependencies"
    else .dependencies[]|"  \(.name): \(.status) (source: \(.source))"+(if .reason then " - \(.reason)" else "" end) end' <<< "$1"
}

# hive.sh doctor: the agent dependencies of an installed suite with a Magnus it can ask. A Magnus
# that does not answer is a warning, as for an external Magnus; it never fails doctor.
hive_agent_dependencies_doctor() {
  local report error detail
  [[ "${HIVE_REGISTRY_STATE:-}" == in-sync ]] || return 0
  if jq -e '.components.magnus==null and .external.magnus==null' "$HIVE_CONFIG" >/dev/null; then return 0; fi
  if jq -e '.components.magnus==null and .components.ardentstudio==null' "$HIVE_CONFIG" >/dev/null; then
    printf 'Agent dependencies: not checked; the external Magnus is read through Ardent Project Studio, which this installation does not run\n'
    return 0
  fi
  error=$(mktemp)
  if report=$(hive_magnus_ardent_dependencies 2> "$error") && jq -e 'type=="object" and (.supported==false or (.dependencies|type=="array"))' <<< "$report" >/dev/null 2>&1; then
    hive_agent_dependencies_print "$report"
  else
    detail=$(grep -v '^$' "$error" | tail -n 1 | cut -c1-300 || true)
    printf 'WARNING: Agent dependencies: Magnus did not answer (%s). Check Magnus with ./hive.sh status.\n' "${detail:-no reply}" >&2
  fi
  rm -f -- "$error"
}

# VERSION is X.Y.Z (any suffix ignored) and at least MINIMUM.
hive_magnus_version_at_least() { # VERSION MINIMUM
  [[ "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+ ]] || return 1
  jq -en --arg version "${BASH_REMATCH[0]}" --arg minimum "$2" '($version|split(".")|map(tonumber)) >= ($minimum|split(".")|map(tonumber))' >/dev/null
}

# What each blocker of Magnus 3's start-up guard means, as its refusal words it.
hive_magnus_upgrade_blocker() { # CODE COUNT
  case $1 in
    SERVER_KEY_UNAVAILABLE) printf '  - the server signing key cannot be read\n';;
    NODES_WITHOUT_KEY) printf '  - %s node(s) without a node key (still on the shared node secret)\n' "$2";;
    NODES_REVOKED) printf '  - %s node(s) whose node keys were all revoked\n' "$2";;
    NODES_NOT_SIGNING_EVIDENCE) printf '  - %s node(s) whose agent does not sign its evidence with the node key (an agent older than 2.10.0, or not told yet)\n' "$2";;
    AGENTS_NEED_UPGRADE) printf '  - %s node(s) running agent 2.10.0 or 2.10.1, whose managed requests enforce mode cannot reach\n' "$2";;
    *) printf '  - %s (%s)\n' "$1" "$2";;
  esac
}

# The newest signed release in this checkout that pins Magnus VERSION and that the release being
# installed does not withdraw (its cumulative withdrawn list); empty when there is none.
hive_magnus_release_pinning() { # VERSION
  local file
  for file in "$HIVE_ROOT"/releases/*.json; do
    [[ "$file" =~ /([0-9]+\.[0-9]+\.[0-9]+)\.json$ && -f "$file" ]] || continue
    jq -e --arg version "$1" '.components.magnus.version==$version' "$file" >/dev/null 2>&1 || continue
    jq -e --arg release "${BASH_REMATCH[1]}" 'any((.withdrawn // [])[]; .version==$release)' "$HIVE_MANIFEST" >/dev/null 2>&1 && continue
    printf '%s\n' "${BASH_REMATCH[1]}"
  done | sort -V | tail -n 1
}

# Before an upgrade to a release that pins Magnus 3.0.0 or later: a suite-managed Magnus that runs
# 2.x is checked the way Magnus 3's own start-up guard checks its fleet, so that the upgrade stops
# before it changes anything instead of activating a Magnus that refuses to start. With
# NODE_AUTH_MODE unset in config/magnus.env (enforce, the 3.0.0 default), every real node needs an
# active key and an agent that signs its evidence, and no agent may run 2.10.0 or 2.10.1. An
# explicit mode is the operator's decision, as for Magnus: compat or warn passes with a deprecation
# note, enforce passes and names what it will refuse. Magnus 3 upgrades from 2.10.2 only. A release
# whose Magnus carries an upgrade contract (Magnus 4.0.0: components.magnus.upgrade) is also checked
# against it: the running Magnus must be at least its minUpgradeFrom, and config/magnus.env must
# hold the JWT_SECRET that Magnus 4 always requires. An external Magnus is upgraded outside this
# installation, so it only gets a warning.
hive_magnus_upgrade_check() {
  local host directory readiness target contract environment
  hive_magnus_node_keys_only || return 0
  target=$(jq -r .components.magnus.version "$HIVE_MANIFEST")
  contract=$(jq -c '.components.magnus.upgrade // empty' "$HIVE_MANIFEST")
  if jq -e '.components.magnus==null' "$HIVE_CONFIG" >/dev/null; then
    if jq -e '.external.magnus!=null' "$HIVE_CONFIG" >/dev/null; then
      printf 'Hive: warning: this release pins Magnus %s, which accepts node keys only (NODE_AUTH_MODE enforce by default). The external Magnus at %s is upgraded outside this installation: before moving it to 3.x, give every node its key until GET /api/v1/node-credentials/summary reports no blockers, or set NODE_AUTH_MODE=compat explicitly in its environment; otherwise it refuses to start. See UPGRADING.md, "Magnus 3.0.0: node keys only".\n' \
        "$target" "$(jq -r .external.magnus.url "$HIVE_CONFIG")" >&2
      if [[ -n "$contract" ]]; then
        printf 'Hive: warning: Magnus %s upgrades from Magnus %s only. Before moving the external Magnus to it: on %s, with its standalone console stopped and as the account the console runs as, make magnus-ui credentials --check pass against the real console state (--reencrypt first if it names legacy values); move its server to Oathweave mode and remove %s from its environment; keep a JWT_SECRET of at least 32 characters there. This installation still works with that Magnus on 3.x. See UPGRADING.md, "Magnus 4.0.0".\n' \
          "$target" "$(jq -r .minUpgradeFrom <<< "$contract")" "$(jq -r .minUpgradeFrom <<< "$contract")" "$(jq -r '.removedEnvironment|join(", ")' <<< "$contract")" >&2
      fi
    fi
    return 0
  fi
  host=$(jq -r .components.magnus.host "$HIVE_CONFIG")
  directory=$(jq -r --arg host "$host" '.hosts[$host].directory' "$HIVE_CONFIG")
  environment=$(jq -r --arg directory "$directory" '.components.magnus.envFile // ($directory+"/config/magnus.env")' "$HIVE_CONFIG")
  readiness=$(hive_magnus_agent_action "$host" magnus-agent-upgrade-readiness "$(jq -nc --arg directory "$directory" --arg file "$environment" --argjson removed "$(hive_magnus_removed_environment)" --argjson start "$([[ -n "$contract" ]] && printf true || printf false)" \
    '{directory:$directory,magnusEnvironment:$file}+(if ($removed|length)>0 then {removedEnvironment:$removed} else {} end)+(if $start then {magnusStart:true} else {} end)')") ||
    hive_die "The running Magnus on $host could not be checked before the upgrade to Magnus $target; nothing was changed"
  HIVE_MAGNUS_ENVIRONMENT_FILE=$environment hive_magnus_upgrade_decide "$readiness"
}

# The release's Magnus upgrade contract (CONTRACT) against the Magnus host's READINESS, before the
# plan is confirmed. The running Magnus is at least minUpgradeFrom (a prerelease of it is not), and
# its environment file reads as Docker Compose reads it and holds what Magnus 4 starts with: a
# JWT_SECRET of 32 or more characters, distinct from the other purpose secrets and the one the
# running container holds (an edit not applied yet would change at the upgrade), an
# OATHWEAVE_ISSUER, and no IAM_CORE_URL (the external IAM mode is gone; Hive does not move an IAM
# Magnus by deleting it). The other removed settings are named: the upgrade removes them after its
# pre-change backup. The Magnus host repeats these checks before anything stops.
hive_magnus_upgrade_contract_decide() { # READINESS CONTRACT CURRENT TARGET
  local readiness=$1 contract=$2 current=$3 target=$4 floor release removed file=${HIVE_MAGNUS_ENVIRONMENT_FILE:-config/magnus.env}
  floor=$(jq -r .minUpgradeFrom <<< "$contract")
  # The same floor rule as the Magnus host's (magnus-environment-host.sh, a controller runtime file).
  declare -F hive_magnus_floor_met >/dev/null || source "$HIVE_ROOT/scripts/suite/magnus-environment-host.sh"
  if [[ -z "$current" ]]; then
    hive_die "The Magnus that runs on this installation could not be identified (its active release names no Magnus version), and Magnus $target moves from Magnus $floor or later only. Repair the active release first; nothing was changed"
  fi
  if ! hive_magnus_floor_met "$current" "$floor"; then
    release=$(hive_magnus_release_pinning "$floor")
    if [[ -n "$release" ]]; then
      hive_die "Magnus $current cannot move to $target directly: Magnus $target moves from Magnus $floor or later only. Upgrade to suite $release first (it pins Magnus $floor), then to $HIVE_VERSION. Nothing was changed"
    fi
    hive_die "Magnus $current cannot move to $target directly: Magnus $target moves from Magnus $floor or later only. Upgrade to a suite release that pins Magnus $floor first, then to $HIVE_VERSION. Nothing was changed"
  fi
  jq -e '.environment.present==true' <<< "$readiness" >/dev/null || hive_die "Magnus's environment file $file is missing on its host; Magnus $target cannot start without it. Nothing was changed"
  jq -e '.environment.readable==true' <<< "$readiness" >/dev/null || hive_die "Magnus's environment file $file cannot be read as Docker Compose reads it (the Magnus host names the lines). Fix it by hand, then repeat. Nothing was changed"
  [[ $(jq -r .environment.iamCoreUrl <<< "$readiness") != set ]] || hive_die "IAM_CORE_URL is set in $file: this Magnus uses the external IAM mode, which Magnus $target removed, and it would refuse to start. Move it to Oathweave mode first (OATHWEAVE_ISSUER, OATHWEAVE_JWKS_URL, OATHWEAVE_USERINFO_URL, MAGNUS_OATHWEAVE_IDENTITIES_JSON), then remove IAM_CORE_URL, restart Magnus on the current release and repeat. Nothing was changed"
  [[ $(jq -r .environment.oathweaveIssuer <<< "$readiness") == set ]] || hive_die "OATHWEAVE_ISSUER is not set in $file, so this Magnus does not run in Oathweave mode, the only sign-in mode Magnus $target has. Set it up (see deployment/FULL.md) and repeat. Nothing was changed"
  case $(jq -r .environment.jwtSecret <<< "$readiness") in
    set) ;;
    reused) hive_die "JWT_SECRET in $file has the same value as another Magnus secret; Magnus $target requires it distinct. Set a dedicated random value (for example openssl rand -hex 32), restart Magnus on the current release, then repeat. Nothing was changed";;
    *) hive_die "Magnus $target always requires a JWT_SECRET of at least 32 characters in $file, which has $([[ $(jq -r .environment.jwtSecret <<< "$readiness") == short ]] && printf 'a shorter one' || printf 'none'). Set a dedicated random value (for example openssl rand -hex 32), restart Magnus on the current release, then repeat. Nothing was changed";;
  esac
  case $(jq -r '.environment.runningJwtSecret // "unavailable"' <<< "$readiness") in
    match) ;;
    differs) hive_die "JWT_SECRET in $file differs from the one the running Magnus holds: it was changed without a restart and would change at the upgrade. Restart Magnus on the current release (or put the running value back), then repeat. Nothing was changed";;
    # A rollback is also the way back from a Magnus that did not start, so it only warns.
    *) if [[ "${HIVE_OPERATION:-upgrade}" == rollback ]]; then
         printf 'Magnus %s: the running Magnus could not be compared with %s; the rollback starts Magnus with the JWT_SECRET in that file.\n' "$target" "$file" >&2
       else hive_die "The running Magnus could not be compared with $file before its move to $target. Start Magnus on the current release, then repeat. Nothing was changed"; fi;;
  esac
  removed=$(jq -r '(.environment.removed // [])|join(", ")' <<< "$readiness")
  if [[ -n "$removed" ]]; then
    printf 'Magnus settings: Magnus %s no longer reads %s; the upgrade removes them from %s after its pre-change backup, which keeps the old file.\n' "$target" "$removed" "$file" >&2
  fi
  printf 'Magnus %s: the running Magnus %s may move to it. This installation runs no standalone Magnus console (HiveXUI is its console), so it holds no control-node credentials for magnus-ui credentials --check; a console you run yourself against this Magnus follows the Magnus %s upgrade notes.\n' "$target" "$current" "$target" >&2
}

# The decision on the Magnus host's READINESS (magnus-agent-upgrade-readiness). Prints its notes on
# standard error; refuses with the blockers and the two ways out.
hive_magnus_upgrade_decide() { # READINESS
  local readiness=$1 target current mode blockers contract
  target=$(jq -r .components.magnus.version "$HIVE_MANIFEST")
  # A new installation, or one that adds Magnus now: no running Magnus to lock out.
  jq -e '.installed==true and .running==true' <<< "$readiness" >/dev/null || return 0
  current=$(jq -r '.fleet.version // .pinned // ""' <<< "$readiness")
  contract=$(jq -c '.components.magnus.upgrade // empty' "$HIVE_MANIFEST")
  if [[ -n "$contract" ]]; then hive_magnus_upgrade_contract_decide "$readiness" "$contract" "$current" "$target"; fi
  if [[ -n "$current" ]] && hive_magnus_version_at_least "$current" 3.0.0; then return 0; fi
  if [[ -n "$current" ]] && ! hive_magnus_version_at_least "$current" 2.10.2; then
    hive_die "Magnus $current cannot move to $target directly: Magnus 3 upgrades from 2.10.2 only. Upgrade to a suite release that pins Magnus 2.10.2 (3.8.1) first, give its nodes their keys, then upgrade to $HIVE_VERSION. Nothing was changed"
  fi
  blockers=$(jq -r '(.fleet.blockers // [])[]|"\(.code) \(.count)"' <<< "$readiness")
  mode=$(jq -r 'if .mode.set==true then .mode.value else "" end' <<< "$readiness")
  case "$mode" in
    compat|warn)
      printf 'Magnus node keys: NODE_AUTH_MODE=%s is set explicitly in config/magnus.env, so Magnus %s starts and keeps accepting the shared node secret. This mode is deprecated and removed in its next major: remove it once GET /api/v1/node-credentials/summary reports no blockers.\n' "$mode" "$target" >&2
      if [[ -n "$blockers" ]]; then printf '  Still blocking enforce mode:\n' >&2; while read -r code count; do hive_magnus_upgrade_blocker "$code" "$count" >&2; done <<< "$blockers"; fi
      return 0;;
    enforce)
      printf 'Magnus node keys: NODE_AUTH_MODE=enforce is set explicitly in config/magnus.env, so Magnus %s starts whatever its fleet looks like.\n' "$target" >&2
      if [[ -n "$blockers" ]]; then printf '  It will refuse:\n' >&2; while read -r code count; do hive_magnus_upgrade_blocker "$code" "$count" >&2; done <<< "$blockers"; fi
      return 0;;
    '') ;;
    *) hive_die "NODE_AUTH_MODE=$mode in config/magnus.env is not compat, warn or enforce, so Magnus $target would not start with it. Fix or remove it; nothing was changed";;
  esac
  if ! jq -e '.fleet.supported==true' <<< "$readiness" >/dev/null; then
    hive_die "$(printf 'The running Magnus could not be checked before its upgrade to %s (%s). With NODE_AUTH_MODE unset, Magnus %s refuses to start while any node lacks its key, so this upgrade does not start blind. Start Magnus on the current release and repeat, or set NODE_AUTH_MODE=compat explicitly in config/magnus.env (deprecated). Nothing was changed' \
      "$target" "$(jq -r '.error // "no node credential summary"' <<< "$readiness")" "$target")"
  fi
  if [[ -n "$blockers" ]]; then
    {
      printf 'Hive: Magnus %s would refuse to start: NODE_AUTH_MODE is not set in config/magnus.env, so it runs in enforce mode (the default since 3.0.0), which accepts node signatures and node-signed evidence only. Enforce mode would lock out:\n' "$target"
      while read -r code count; do hive_magnus_upgrade_blocker "$code" "$count"; done <<< "$blockers"
      printf 'Either:\n'
      printf '  1. enroll or upgrade them first, on the current release: ./hive.sh magnus-agent install --config %s --host HOST upgrades an agent and enrolls one without a key with a one-time token; Magnus lists the nodes in GET /api/v1/node-credentials/summary. Repeat the upgrade once it reports no blockers; or\n' "${HIVE_REGISTRY_ORIGINAL_CONFIG:-$HIVE_CONFIG}"
      printf '  2. set NODE_AUTH_MODE=compat explicitly in config/magnus.env: the shared node secret keeps working for this major (deprecated, removed in the next), and you switch to enforce once the summary is clean.\n'
      printf 'See UPGRADING.md, "Magnus 3.0.0: node keys only". Nothing was changed.\n'
    } >&2
    exit 1
  fi
  printf 'Magnus node keys: ready for Magnus %s; every one of the %s node(s) has an active key and signs its evidence.\n' "$target" "$(jq -r '.fleet.nodes // 0' <<< "$readiness")" >&2
  if jq -e '(.fleet.warnings // [])|length>0' <<< "$readiness" >/dev/null; then
    printf '  Not blocking the start: %s\n' "$(jq -r '[.fleet.warnings[]|"\(.code) (\(.count))"]|join(", ")' <<< "$readiness")" >&2
  fi
}

# The bound node key, last, so the operator can compare it with the Magnus notification.
hive_magnus_agent_report_key() { # INSTALL_RESULT NODE_RECORD
  local agent_key server_key
  agent_key=$(jq -r 'if .nodeCredential.state=="bound" then .nodeCredential.keyFingerprint // "" else "" end' <<< "$1")
  server_key=$(jq -r '.nodeCredential.keyFingerprint // ""' <<< "$2")
  if [[ -z "$agent_key" && "${HIVE_AGENT_KEYS_ONLY:-false}" == true ]]; then
    printf 'Node key: not bound. The Magnus of this release accepts node keys only and binds them only by enrollment with a one-time token: re-enroll the node as the Magnus node credentials guide describes. On the host, magnus-agent identity show prints its state.\n'
  elif [[ -z "$agent_key" ]]; then
    printf 'Node key: not bound yet. Magnus binds the key of an existing agent by itself and notifies you with its fingerprint; on the host, magnus-agent identity show prints it.\n'
  elif [[ -n "$server_key" && "$server_key" != "$agent_key" ]]; then
    printf 'Warning: the agent holds node key %s but Magnus has %s bound for this node. Do not trust this node until they match; see the Magnus node credentials guide.\n' "$agent_key" "$server_key" >&2
  else
    printf 'Node key fingerprint: %s (node %s). Compare it with the fingerprint in the Magnus notification for this binding.\n' "$agent_key" "$(jq -r '.nodeCredential.nodeId // "unknown"' <<< "$1")"
  fi
}
