#!/usr/bin/env bash
# Optional host preparation for a person running a fresh, local installation.
# Saved configurations, planning and unattended commands never enter this path.

hive_setup_ask() { hive_confirm "$1"; }

# Set only by the checks below, in this process; never taken from the environment.
unset HIVE_SETUP_RELEASE_VERIFIED HIVE_SETUP_UNVERIFIED_NOTED HIVE_SETUP_DEFERRED

# True when this checkout is the controller of a signed release: a manifest in releases/ pins
# exactly these controller files, and its signature verifies with this checkout's publisher key.
# It needs only sha256sum, grep and openssl, so it also works before setup has installed jq.
hive_setup_release_verified() {
  [[ ${HIVE_SETUP_RELEASE_VERIFIED:-} != yes ]] || return 0
  local digest manifest
  command -v openssl >/dev/null 2>&1 && command -v sha256sum >/dev/null 2>&1 && command -v grep >/dev/null 2>&1 || return 1
  digest=$( (hive_controller_digest) 2>/dev/null ) || return 1
  [[ $digest =~ ^[a-f0-9]{64}$ ]] || return 1
  for manifest in "$HIVE_ROOT"/releases/*.json; do
    [[ $manifest != *.inputs.json && -f $manifest && ! -L $manifest && -f $manifest.sig && ! -L $manifest.sig ]] || continue
    grep -Eq "\"controllerSHA256\"[[:space:]]*:[[:space:]]*\"$digest\"" "$manifest" || continue
    openssl pkeyutl -verify -pubin -inkey "$HIVE_ROOT/trust/publisher.pub" -rawin -in "$manifest" -sigfile "$manifest.sig" >/dev/null 2>&1 || continue
    HIVE_SETUP_RELEASE_VERIFIED=yes
    return 0
  done
  return 1
}

# Guided preparation runs this checkout's helper scripts with sudo before the controller has
# checked its own source against a signed manifest, so it runs them only from the controller of a
# signed release. Anywhere else the offer is skipped and setup asks for what it would have prepared.
hive_setup_privileged() {
  if hive_setup_release_verified; then return 0; fi
  if [[ ${HIVE_SETUP_UNVERIFIED_NOTED:-} != yes ]]; then
    HIVE_SETUP_UNVERIFIED_NOTED=yes
    printf 'Hive: this checkout is not the controller of a signed release, so setup runs none of its preparation steps with sudo.\n' >&2
  fi
  return 1
}

# Prerequisites are missing and this checkout may not install them. With --release the launcher
# verifies that release and continues setup in its signed controller, which then offers the same
# preparation; the launcher's own tools must already be here for that.
hive_setup_defer() { # RELEASE_GIVEN
  local entry tool package
  local -a tools=() packages=()
  local reason='This checkout is not the controller of a signed release, so guided setup will not prepare this machine from it with sudo.'
  [[ $1 == true ]] || hive_die "$reason Run ./hive.sh --release latest instead: the launcher verifies the release and continues setup from its signed controller. Or review and run scripts/install-prerequisites.sh yourself."
  for entry in 'curl curl' 'git git' 'jq jq' 'openssl openssl' 'flock util-linux' 'cmp diffutils' 'sed sed' 'sha256sum coreutils'; do
    read -r tool package <<< "$entry"
    command -v "$tool" >/dev/null 2>&1 && continue
    tools+=("$tool")
    [[ " ${packages[*]} " == *" $package "* ]] || packages+=("$package")
  done
  ((${#tools[@]} == 0)) || hive_die "$reason The release launcher needs these tools to verify a release first: ${tools[*]}. Install them (on Debian or Ubuntu: sudo apt-get install -y ${packages[*]}), then run this again."
  HIVE_SETUP_DEFERRED=yes
}

# After the launcher: it hands a deferred setup to the signed controller of the selected release
# and does not return. When it does return, this checkout was selected and stays unverified.
hive_setup_continue() {
  [[ ${HIVE_SETUP_DEFERRED:-} == yes ]] || return 0
  hive_die 'This checkout is not the controller of a signed release, and the selected release runs from it, so guided setup will not prepare this machine. Use a checkout of the release tag, or run ./hive.sh --release latest.'
}

hive_setup_sudo() {
  if [[ $(id -u) == 0 ]]; then "$@"; else sudo -- "$@"; fi
}

# Refresh Docker membership, then restore the operator's primary group. The signed
# service owner remains uid:original-gid even when Docker was just added.
hive_setup_refresh_groups() {
  local invocation restored
  # The login shell keeps its old groups after setup ends; the closing summary says so.
  printf -v invocation '%q ' env HIVE_SETUP_DOCKER_GROUP_ADDED=yes bash "$HIVE_ROOT/hive.sh" "${HIVE_SETUP_ARGUMENTS[@]}"
  printf -v restored '%q ' sg "$(id -gn)" -c "$invocation"
  exec sg docker -c "$restored"
}

hive_setup_start() {
  HIVE_GUIDED_SETUP=false
  local command=install option release=false
  HIVE_SETUP_ARGUMENTS=("$@")
  [[ -t 0 ]] || return 0
  if (($#)) && [[ $1 != --* ]]; then command=$1; shift; fi
  [[ "$command" == install ]] || return 0
  while (($#)); do
    option=$1; shift
    case "$option" in
      --config|--non-interactive|--help|-h|--manifest|--signature|--trust-key) return 0;;
      --release) (($#)) || return 0; shift; release=true;;
      --yes|--relax-auth-limits) ;;
      *) return 0;;
    esac
  done
  HIVE_GUIDED_SETUP=true
  if [[ ${HIVE_SETUP_LOCAL:-} != yes && ${HIVE_SETUP_LOCAL:-} != no ]]; then
    printf 'Hive can prepare this machine with Docker and the required tools. Remote installations need only the controller tools here.\n'
    if hive_setup_ask 'Install Hive on this machine and prepare it as needed?'; then HIVE_SETUP_LOCAL=yes
    else HIVE_SETUP_LOCAL=no; fi
    export HIVE_SETUP_LOCAL
  fi
  local -a preparation=()
  if [[ "$HIVE_SETUP_LOCAL" == no ]]; then preparation+=(--controller); fi
  local planned
  if ! bash "$HIVE_ROOT/scripts/install-prerequisites.sh" --check "${preparation[@]}" >/dev/null 2>&1; then
    if ! hive_setup_release_verified; then hive_setup_defer "$release"; return 0; fi
    planned=$(bash "$HIVE_ROOT/scripts/install-prerequisites.sh" --dry-run --guided "${preparation[@]}") || { printf '%s\n' "$planned"; return 1; }
    # Nothing to change: the check failed only because this shell has not picked up an earlier
    # docker group membership yet, which the group refresh below handles without sudo.
    if [[ "$planned" == 'Nothing to change on '* && "$planned" != *$'\n'* ]]; then :
    elif printf '%s\n' "$planned" && hive_setup_ask 'Apply these prerequisite changes with sudo?'; then
      hive_setup_sudo bash "$HIVE_ROOT/scripts/install-prerequisites.sh" --yes --guided "${preparation[@]}"
    else
      printf 'Prerequisites were not changed. Prepare them manually before continuing.\n' >&2
      return 1
    fi
    # New group membership takes effect in this child shell, without a logout.
    if [[ "$HIVE_SETUP_LOCAL" == yes && $(id -u) != 0 ]] && ! docker info >/dev/null 2>&1; then
      if id -nG "$(id -un)" | tr ' ' '\n' | grep -qx docker; then
        printf 'Continuing setup in a shell with the new Docker group membership.\n'
        hive_setup_refresh_groups
      fi
      hive_die 'Docker is not reachable after preparation; run scripts/install-prerequisites.sh --check'
    fi
  fi
}

hive_setup_directory() {
  local directory=$1
  [[ ${HIVE_GUIDED_SETUP:-false} == true && ${HIVE_SETUP_LOCAL:-no} == yes ]] || return 0
  if ! hive_writable_directory "$directory"; then
    [[ "$directory" == /* && "$directory" != / && "$directory" == "$(realpath -m -- "$directory")" ]] || return 0
    hive_setup_privileged || return 0
    if hive_setup_ask "Create $directory for $(id -un) with sudo?"; then
      hive_setup_sudo bash "$HIVE_ROOT/scripts/install-prerequisites.sh" --yes --guided --directory "$directory"
    fi
  fi
}

hive_setup_origin() {
  HIVE_SETUP_ORIGIN=''
  [[ ${HIVE_GUIDED_SETUP:-false} == true && ${HIVE_SETUP_LOCAL:-no} == yes ]] || return 0
  command -v tailscale >/dev/null || return 0
  local name
  name=$(tailscale status --json 2>/dev/null | jq -er 'select((.CertDomains // [])|length>0)|.Self.DNSName|sub("\\.$";"")') || return 0
  [[ "$name" =~ ^[A-Za-z0-9.-]+$ ]] || return 0
  HIVE_SETUP_ORIGIN="https://$name"
}

hive_setup_uses_tailscale() {
  local authority=${1#https://}
  [[ -n ${HIVE_SETUP_ORIGIN:-} && "$authority" != "$1" &&
     "$HIVE_SETUP_ORIGIN" == "https://${authority%%:*}" &&
     ( "$authority" != *:* || "${authority#*:}" =~ ^[0-9]+$ ) ]]
}

hive_setup_certificate() {
  HIVE_SETUP_CERTIFICATE='' HIVE_SETUP_PRIVATE_KEY='' HIVE_SETUP_TAILSCALE=false
  [[ ${HIVE_GUIDED_SETUP:-false} == true ]] && hive_setup_uses_tailscale "$1" || return 0
  local name=${HIVE_SETUP_ORIGIN#https://}
  if ! bash "$HIVE_ROOT/scripts/console-certificate.sh" check --cert /etc/hive/tls/console.crt --key /etc/hive/tls/console.key --name "$name" >/dev/null 2>&1; then
    hive_setup_privileged || return 0
    printf 'Tailscale can obtain a trusted HTTPS certificate for this console. Its name will appear in public Certificate Transparency logs.\n'
    hive_setup_ask 'Obtain the console certificate with sudo?' || return 0
    printf 'Requesting the certificate from Let'"'"'s Encrypt through Tailscale. This usually takes one to two minutes.\n'
    hive_setup_sudo bash "$HIVE_ROOT/scripts/console-certificate.sh" tailscale --guided --owner "$(id -un)" --name "$name"
  fi
  HIVE_SETUP_CERTIFICATE=/etc/hive/tls/console.crt HIVE_SETUP_PRIVATE_KEY=/etc/hive/tls/console.key HIVE_SETUP_TAILSCALE=true
}

# A retry with the saved configuration does not revisit the certificate prompts.
hive_setup_resume() {
  HIVE_SETUP_TAILSCALE=false
  [[ ${HIVE_GUIDED_SETUP:-false} == true && ${HIVE_SETUP_LOCAL:-no} == yes ]] || return 0
  jq -e '.hosts[.console.host].target=="local" and
    .bootstrap.certificateFile=="/etc/hive/tls/console.crt" and
    .bootstrap.privateKeyFile=="/etc/hive/tls/console.key"' "$1" >/dev/null || return 0
  hive_setup_origin
  if hive_setup_uses_tailscale "$(jq -r .origin "$1")"; then HIVE_SETUP_TAILSCALE=true; fi
}

hive_setup_terminal() {
  HIVE_SETUP_TERMINAL_USER='' HIVE_SETUP_TERMINAL_KEY=''
  [[ ${HIVE_GUIDED_SETUP:-false} == true && ${HIVE_SETUP_LOCAL:-no} == yes ]] || return 0
  hive_setup_privileged || return 0
  printf 'The local web terminal uses a dedicated account without sudo and its own SSH key.\n'
  if hive_setup_ask 'Prepare that account and key on this machine with sudo?'; then
    hive_setup_sudo bash "$HIVE_ROOT/scripts/prepare-terminal.sh" --owner "$(id -un)"
    HIVE_SETUP_TERMINAL_USER=hive-terminal HIVE_SETUP_TERMINAL_KEY=/etc/hive/fleet/gateway-key
  fi
}

# Record a preparation step only after its helper succeeds. The initial registry
# sync precedes these offers, so leaving that checklist untouched asks a person
# to repeat work the guided installer just completed.
hive_setup_record_done() {
  local recorded
  hive_checklist_supported || return 0
  if ! recorded=$(hive_checklist_recorded) || ! hive_checklist_settle "$recorded" "$1" done; then
    printf 'Hive: setup completed %s, but its checklist could not be updated. Run ./hive.sh post-upgrade to check and record it.\n' "$1" >&2
  fi
}

hive_setup_finish() {
  [[ ${HIVE_GUIDED_SETUP:-false} == true && ${HIVE_SETUP_LOCAL:-no} == yes ]] || return 0
  local -a release_arguments=(--release "$HIVE_VERSION" --manifest "$HIVE_MANIFEST" --signature "$HIVE_SIGNATURE" --trust-key "$HIVE_TRUST_KEY")
  if [[ ${HIVE_SETUP_TAILSCALE:-false} == true ]] && hive_setup_ask 'Keep the HTTPS certificate current with a weekly renewal timer?'; then
    hive_setup_sudo bash "$HIVE_ROOT/scripts/console-certificate.sh" schedule --config "$HIVE_CONFIG"
    hive_setup_record_done certificate-renewal
  fi
  if jq -e '.components.magnus!=null and any(.console.nativeListeners[]?; .component=="magnus")' "$HIVE_CONFIG" >/dev/null &&
      hive_setup_ask 'Install the Magnus host agent here, so this machine can run agents?'; then
    bash "$HIVE_ROOT/hive.sh" magnus-agent install --config "$HIVE_CONFIG" "${release_arguments[@]}" --install-node --trust --yes
    hive_setup_record_done magnus-agent-enrolled
    if hive_setup_ask 'Enroll this host as a full Magnus node, with commands, managed cron and web terminals? Hive updates the pinned host agent and supervisor, enables cron and briefly pauses owned Ardent profiles, then shows the review for your approval.'; then
      HIVE_SETUP_ENROLL_CONFIRMED=true bash "$HIVE_ROOT/hive.sh" magnus-agent enroll --config "$HIVE_CONFIG" "${release_arguments[@]}"
      if jq -e '.components.hivemem!=null and .components.oathweave!=null' "$HIVE_CONFIG" >/dev/null &&
          hive_setup_ask 'Set up Ardent and create its default assistant profile?'; then
        bash "$HIVE_ROOT/hive.sh" ardent setup --config "$HIVE_CONFIG" "${release_arguments[@]}"
      fi
    fi
  fi
  local recorded
  if hive_checklist_supported && recorded=$(hive_checklist_recorded); then
    hive_checklist_print_pending "$recorded"
  fi
  hive_setup_next_steps
}

# Close guided setup with what a person needs next: the shell that started setup, the
# controller later commands must run from, and the optional Lucent extension.
hive_setup_next_steps() {
  local entry=${HOME:?HOME is required}/.local/bin/hive
  printf '\nNext steps:\n'
  if [[ ${HIVE_SETUP_DOCKER_GROUP_ADDED:-} == yes ]]; then
    printf '  - Setup ran in a shell with your new docker group, but the shell you started it from does not\n'
    printf '    have it yet: log out and back in (or run: newgrp docker) before running other Hive commands.\n'
  fi
  if [[ ! -x "$entry" ]] && hive_setup_ask "Install the hive command in ~/.local/bin, so later commands run this release's controller from any directory?"; then
    bash "$HIVE_ROOT/hive.sh" entry-point install || true
  fi
  if [[ -x "$entry" ]]; then
    printf '  - Run later commands as hive COMMAND (for example: hive status). Open a new login shell if hive is not found.\n'
  else
    printf '  - Run later commands from this release'"'"'s checkout: cd %q && ./hive.sh status\n' "$HIVE_ROOT"
  fi
  local origin directory
  origin=$(jq -r '.origin // empty' "$HIVE_CONFIG")
  directory=$(jq -r '(.console.host // "control") as $host | .hosts[$host].directory? // empty' "$HIVE_CONFIG")
  if [[ -n "$origin" && -n "$directory" ]]; then
    printf '  - Sign in at %s with SEED_ADMIN_USERNAME and SEED_ADMIN_PASSWORD from %s/config/initial-credentials.env.\n' "$origin" "$directory"
  fi
  if jq -e '.components.magnus!=null and .components.ardentstudio!=null' "$HIVE_CONFIG" >/dev/null; then
    printf '  - Optional: the Lucent extension lets an agent study its own behaviour. Create an agent with\n'
    printf '    Magnus > Ardent > New Agent and select Lucent, then choose its mode in Studio'"'"'s Cognitive Lab.\n'
    printf '    See deployment/FULL.md#lucent-optional.\n'
  fi
}

# Rebind an existing local renewal service after a successful upgrade.
# This does not create a timer, enable a disabled one, or change renewal options.
hive_setup_refresh_certificate() {
  local config=${HIVE_REGISTRY_ORIGINAL_CONFIG:-$HIVE_CONFIG} unit=${1:-/etc/systemd/system/hive-console-certificate.service} planned status overrides sudo_file=''
  [[ -e "$unit" || -L "$unit" ]] || return 0
  jq -e '.bootstrap!=null and .console!=null and .hosts[.console.host].target=="local"' "$config" >/dev/null || return 0
  if [[ $(hive_checkout_release) != "$HIVE_VERSION" ]]; then
    printf 'Hive: Certificate renewal needs the selected release checkout; its service was retained for review.\n' >&2
    return 0
  fi
  source "$HIVE_ROOT/scripts/suite/console-certificate-service.sh"
  if ! overrides=$(systemctl show hive-console-certificate.service --property=DropInPaths --value 2>/dev/null); then
    printf 'Hive: Could not inspect certificate renewal overrides; its service was retained for review.\n' >&2
    return 0
  fi
  if [[ -n "$overrides" ]]; then
    printf 'Hive: Certificate renewal has custom systemd overrides; its controller path was retained for review.\n' >&2
    return 0
  fi
  if planned=$(hive_certificate_service_plan "$unit" "$(realpath -- "$config")" "$(realpath -- "$HIVE_ROOT")"); then
    cmp -s "$unit" <(printf '%s\n' "$planned") && return 0
    if [[ $(id -u) != 0 ]]; then sudo_file=$(hive_sudo_file "$(jq -r .console.host "$config")") || return 1; fi
    if [[ -n "$sudo_file" ]]; then
      hive_sudo_password "$sudo_file" | sudo -k -S -p '' bash "$HIVE_ROOT/scripts/console-certificate.sh" schedule --config "$config" --hive "$HIVE_ROOT" --refresh-existing
    else
      hive_setup_sudo bash "$HIVE_ROOT/scripts/console-certificate.sh" schedule --config "$config" --hive "$HIVE_ROOT" --refresh-existing
    fi
  else
    status=$?
    [[ "$status" == 10 ]] || printf 'Hive: Existing certificate renewal service is customized or unsafe; it was retained. Review its controller path before the next renewal.\n' >&2
  fi
}
