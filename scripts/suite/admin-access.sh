#!/usr/bin/env bash
# Guided administrator access. Hosts own durable publication and product-owned account APIs.
hive_admin_access_action() {
  local host=$1 mode=$2 body=${3:-'{}'} target script request
  request=$(jq -c --arg mode "$mode" --arg identityScript "$(base64 -w0 "$HIVE_ROOT/scripts/suite/admin-access-identity.mjs")" \
    --arg dataScript "$(base64 -w0 "$HIVE_ROOT/scripts/suite/admin-access-data.mjs")" --arg nativeScript "$(base64 -w0 "$HIVE_ROOT/scripts/suite/admin-access-native.mjs")" \
    --argjson expected "$(jq -c '.components|map_values(.image)' "$HIVE_MANIFEST")" \
    '.+{mode:$mode,scripts:{identity:$identityScript,data:$dataScript,native:$nativeScript},expectedImages:$expected}' <<< "$body") || hive_die 'Could not prepare the administrator request'
  script=$(cat "$HIVE_ROOT/scripts/suite/ownership-host.sh" "$HIVE_ROOT/scripts/suite/input-artifacts-host.sh" "$HIVE_ROOT/scripts/suite/admin-access-files-host.sh" "$HIVE_ROOT/scripts/suite/admin-access-host.sh")
  target=$(jq -r --arg host "$host" '.hosts[$host].target' "$HIVE_CONFIG")
  local HIVE_HOST_SUDO_FILE=${HIVE_ADMIN_ACCESS_SUDO_FILE:-${HIVE_HOST_SUDO_FILE:-}}
  if [[ "$target" == local && $(id -u) != 0 ]]; then
    HIVE_HOST_LOCAL_SUDO=true HIVE_HOST_ACTION=admin-access HIVE_ADMIN_ACCESS_INPUT=$request hive_host "$host" "$script"
  else
    HIVE_HOST_REMOTE_SUDO=true HIVE_HOST_ACTION=admin-access HIVE_ADMIN_ACCESS_INPUT=$request hive_host "$host" "$script"
  fi
}
hive_admin_access_uuid() {
  local random
  random=$(openssl rand -hex 16)
  printf '%s-%s-4%s-8%s-%s\n' "${random:0:8}" "${random:8:4}" "${random:13:3}" "${random:17:3}" "${random:20:12}"
}
hive_admin_access() (
  set -Eeuo pipefail
  umask 077
  local command=${1:-setup} username=${2:-} identity_host account administrators index=1 choice identity request inspection state environments='{}' host result plan native_receipts='{}' host_identities='{}' component local_ids='{}' operation_id expected_subject terminal_included resolve_mode=resolve initial migrated=false
  local -a hosts=() products=()
  (($#<=2)) || hive_die 'Use: admin-access setup|status USERNAME | list | adopt-baseline'
  case "$command" in setup|status|list) ;; adopt-baseline) (($#==1)) || hive_die 'Use: admin-access adopt-baseline'; hive_admin_access_adopt_baseline; return;; *) hive_die 'Use: admin-access setup|status USERNAME | list | adopt-baseline';; esac
  # A fresh installation has the records of its initializer (bootstrap); one moved with
  # migrate-native has the equivalent baseline its cutover or adopt-baseline recorded.
  jq -e '.components.oathweave!=null and .console!=null and (.bootstrap!=null or .nativeMigration!=null)' "$HIVE_CONFIG" >/dev/null || hive_die 'Guided administrator access needs a suite-managed Oathweave console and its installation records'
  if jq -e '.bootstrap==null' "$HIVE_CONFIG" >/dev/null; then migrated=true; fi
  # The operator account setup created, or the one the migration names, already has its product access.
  initial=$(jq -r '.bootstrap.adminUsername // .nativeMigration.adminAccount.username // ""' "$HIVE_CONFIG")
  jq -e '.external.magnus==null' "$HIVE_CONFIG" >/dev/null || hive_die 'Guided access cannot change an external Magnus without its owning host; use a suite-managed Magnus for this flow'
  identity_host=$(jq -er .components.oathweave.host "$HIVE_CONFIG")
  if [[ "$command" == list || -z "$username" ]]; then
    # Reading the administrators already runs as root on the identity host: say why before sudo asks.
    if [[ "$command" == setup ]]; then
      printf 'Hive reads the administrators from Oathweave on %s, then sets up product access there. Both need sudo; the initial operator does not need this.\n' "$identity_host" >&2
    fi
    administrators=$(hive_admin_access_action "$identity_host" list)
    if [[ "$command" == list ]]; then jq -r '.administrators[]|[.username,.email,.subject]|@tsv' <<< "$administrators"; return; fi
    [[ "$command" == setup && "${HIVE_ADMIN_ACCESS_INTERACTIVE:-true}" == true && -t 0 ]] || hive_die 'Choose an exact account with admin-access setup USERNAME, or list administrators with admin-access list'
    administrators=$(jq -c --arg initial "$initial" '.administrators|map(select(.username!=$initial))' <<< "$administrators")
    [[ $(jq length <<< "$administrators") != 0 ]] || hive_die 'Create your administrator in Oathweave > Users first, then run ./hive.sh admin-access setup'
    printf 'Administrators:\n'
    while IFS= read -r account; do printf '  %d) %s (%s)\n' "$index" "$(jq -r .username <<< "$account")" "$(jq -r .email <<< "$account")"; index=$((index+1)); done < <(jq -c '.[]' <<< "$administrators")
    read -r -p 'Administrator number: ' choice
    [[ "$choice" =~ ^[1-9][0-9]*$ ]] && ((choice<index)) || hive_die 'No administrator selected'
    username=$(jq -er --argjson index "$((choice-1))" '.[$index].username' <<< "$administrators")
  fi
  [[ -z "$initial" || "$username" != "$initial" ]] || hive_die 'The initial operator already has product access. Choose your new administrator'
  request=$(jq -nc --arg username "$username" '{username:$username}')
  [[ "$command" != status ]] || resolve_mode=status
  account=$(hive_admin_access_action "$identity_host" "$resolve_mode" "$request") || hive_die 'The exact administrator account could not be resolved; setup needs an active, unlocked account. Retained receipts are preserved'
  identity=$(jq -ce .identity <<< "$account"); terminal_included=$(jq -r '.terminalPermissionAfterSetup // false' <<< "$account")
  # A migrated installation keeps its native browser issuer; the hosts accept only the console's.
  if [[ "$migrated" == true && $(jq -r .issuer <<< "$identity") != "$(jq -r .origin "$HIVE_CONFIG")/api/oathweave" ]]; then
    hive_die "Guided administrator access signs in with the console's issuer $(jq -r .origin "$HIVE_CONFIG")/api/oathweave, but this installation's browser issuer is $(jq -r .issuer <<< "$identity"); see deployment/MIGRATE_NATIVE.md#administrator-access"
  fi
  request=$(jq -nc --arg username "$username" --argjson identity "$identity" '{username:$username,identity:$identity}')
  mapfile -t products < <(jq -r '.components|keys[]|select(IN("emberpath","hivemem","hiveskills","magnus","magnus-gateway","cindertrace","chattermost","embermend","embermend-worker","ardentstudio"))' "$HIVE_CONFIG")
  ((${#products[@]})) || hive_die 'This installation has no product access to configure'
  mapfile -t hosts < <(jq -r '[.components|to_entries[]|select(.key|IN("oathweave","emberpath","hivemem","hiveskills","magnus","magnus-gateway","cindertrace","chattermost","embermend","embermend-worker","ardentstudio"))|.value.host]|unique[]' "$HIVE_CONFIG")
  inspection=$(hive_admin_access_action "$identity_host" inspect "$request")
  state=$(jq -c .state <<< "$inspection")
  if [[ "$command" == status ]]; then
    jq -n --argjson identity "$identity" --argjson state "$state" --argjson eligible "$(jq -c 'if has("eligible") then .eligible else true end' <<< "$account")" '{identity:$identity,setup:$state,eligible:$eligible}'
    return
  fi
  if [[ "$state" != null ]]; then
    jq -e --argjson identity "$identity" '.identity==$identity' <<< "$state" >/dev/null || hive_die 'The account changed since its retained operation; preserve the receipt and review the identity change'
    request=$(jq -c --argjson state "$state" '.+{state:$state}' <<< "$request")
    printf 'Following retained access operation %s.\n' "$(jq -r .operationId <<< "$state")"
    for host in "${hosts[@]}"; do hive_admin_access_action "$host" recover "$request" >/dev/null; done
  else
    operation_id=$(hive_admin_access_uuid)
    for component in emberpath hivemem hiveskills magnus cindertrace chattermost ardentstudio; do
      if jq -e --arg component "$component" '.components[$component]!=null' "$HIVE_CONFIG" >/dev/null; then local_ids=$(jq -c --arg component "$component" --arg id "$(openssl rand -hex 13)" '.+{($component):$id}' <<< "$local_ids"); fi
    done
    state=$(jq -nc --arg installation "$HIVE_ID" --argjson identity "$identity" --arg operation "$operation_id" --argjson ids "$local_ids" '{schema:1,installation:$installation,identity:$identity,operationId:$operation,localIds:$ids,phase:"planned"}')
    request=$(jq -c --argjson state "$state" '.+{state:$state}' <<< "$request")
  fi
  for host in "${hosts[@]}"; do
    result=$(hive_admin_access_action "$host" inspect "$request")
    if [[ "$migrated" == true ]] && ! jq -e '.initializerReceipt==true' <<< "$result" >/dev/null; then
      hive_die 'This installation was moved with migrate-native and has no configuration baseline yet. Review and record it with ./hive.sh admin-access adopt-baseline, then repeat setup (deployment/MIGRATE_NATIVE.md#administrator-access)'
    fi
    host_identities=$(jq -c --arg host "$host" --arg uuid "$(jq -er .installationUUID <<< "$result")" '.+{($host):$uuid}' <<< "$host_identities")
    environments=$(jq -c --argjson next "$(jq -c .environments <<< "$result")" '.+$next' <<< "$environments")
  done
  if jq -e '.hostIdentities!=null' <<< "$state" >/dev/null; then
    jq -e --argjson hosts "$host_identities" '.hostIdentities==$hosts' <<< "$state" >/dev/null || hive_die 'An installation host identity changed; preserve the retained access operation'
  else state=$(jq -c --argjson hosts "$host_identities" '.hostIdentities=$hosts' <<< "$state"); request=$(jq -c --argjson state "$state" '.state=$state' <<< "$request"); fi
  plan=$(jq -nc --argjson state "$state" --arg installation "$HIVE_ID" --argjson components "$(printf '%s\n' "${products[@]}" | jq -Rsc 'split("\n")[:-1]')" --argjson environments "$environments" \
    --argjson jobsRecover "$(if hive_embermend_jobs_recover; then printf true; else printf false; fi)" \
    '{identity:$state.identity,installation:$installation,localIds:$state.localIds,components:$components,environments:$environments,embermendJobsRecover:$jobsRecover}')
  result=$(hive_admin_access_action "$identity_host" preview "$(jq -c --argjson plan "$plan" '.+{plan:$plan}' <<< "$request")") || hive_die 'Existing product policy conflicts with this administrator; no account or grant was created'
  printf '\nAdministrator: %s (%s)\nIdentity: %s / %s\nProducts: %s\n' "$username" "$(jq -r .email <<< "$identity")" "$(jq -r .issuer <<< "$identity")" "$(jq -r .subject <<< "$identity")" "$(printf '%s ' "${products[@]}")"
  if [[ "$terminal_included" == true ]]; then printf "WEB TERMINAL: this installation's existing administrator roles include terminal access; the Magnus administrator link will enable it for this account, with the usual recent-authentication requirement.\n"; fi
  printf 'Set up separate product accounts and administrator grants, add the Suite Administrator role, and reconnect affected product services. Existing accounts and service scopes are preserved.\n'
  if [[ "${HIVE_CONFIRMED:-false}" != true ]]; then
    [[ "${HIVE_ADMIN_ACCESS_INTERACTIVE:-true}" == true && -t 0 ]] && hive_confirm 'Set up this administrator?' || hive_die 'Cancelled; unattended changes need --yes'
  fi
  state=$(hive_admin_access_action "$identity_host" init "$request")
  request=$(jq -c --argjson state "$state" '.state=$state' <<< "$request")
  printf 'Preparing protected product access...\n'
  for host in "${hosts[@]}"; do hive_admin_access_action "$host" secrets "$request" >/dev/null; done
  for component in hivemem chattermost; do
    jq -e --arg component "$component" '.components[$component]!=null' "$HIVE_CONFIG" >/dev/null || continue
    host=$(jq -er --arg component "$component" '.components[$component].host' "$HIVE_CONFIG")
    server_name=$(jq -r --arg component "$component" '.bootstrap.productEndpoints[$component].origin // ("https://"+$component)' "$HIVE_CONFIG"); server_name=${server_name#https://}; server_name=${server_name%%:*}
    printf 'Setting up the %s account...\n' "$component"
    result=$(hive_admin_access_action "$host" native "$(jq -c --arg component "$component" --arg serverName "$server_name" '.+{component:$component,serverName:$serverName}' <<< "$request")")
    native_receipts=$(jq -c --arg component "$component" --argjson receipt "$(jq -c .normalized <<< "$result")" '.+{($component):$receipt}' <<< "$native_receipts")
  done
  plan=$(jq -c --argjson receipts "$native_receipts" '.nativeReceipts=$receipts' <<< "$plan")
  result=$(hive_admin_access_action "$identity_host" merge "$(jq -c --argjson plan "$plan" '.+{plan:$plan}' <<< "$request")")
  jq -e '.nativeProvisioningVerified==true' <<< "$result" >/dev/null || hive_die 'The native product proof is incomplete'
  request=$(jq -c --argjson plan "$result" '.+{plan:$plan}' <<< "$request")
  printf 'Connecting the administrator to installed products...\n'
  for host in "${hosts[@]}"; do
    account=$(hive_admin_access_action "$identity_host" resolve "$request" | jq -ce .identity)
    [[ "$account" == "$identity" ]] || hive_die 'The administrator changed during setup; the operation is retained for review'
    hive_admin_access_action "$host" apply "$request" >/dev/null
  done
  hive_admin_access_action "$identity_host" grant "$request" >/dev/null
  hive_admin_access_action "$identity_host" complete "$request" >/dev/null
  local checklist
  if hive_checklist_supported; then
    if ! checklist=$(hive_checklist_recorded 2>/dev/null) || ! hive_checklist_settle "$checklist" first-admin done ||
        ! hive_checklist_settle "$checklist" administrator-product-access done; then
      printf 'Hive: the setup checklist could not be updated. Once ./hive.sh setup works, settle it with ./hive.sh setup done first-admin and ./hive.sh setup done administrator-product-access\n' >&2
    fi
  fi
  printf 'Administrator %s is ready. Sign out of HiveXUI and sign in with that account.\n' "$username"
)

# The configuration baseline of an installation moved with migrate-native before its cutover
# recorded one: the host lists the product environment files, the operator reviews them, and the
# host records them only while they are still the files shown (migrate-native-host.sh native-baseline).
hive_admin_access_baseline_action() { # HOST MODE [FILES_SHA256]
  local host=$1 mode=$2 expected=${3:-} target request
  request=$(jq -nc --arg mode "$mode" --arg expected "$expected" '{baseline:({mode:$mode}+(if $expected!="" then {filesSHA256:$expected} else {} end))}')
  target=$(jq -r --arg host "$host" '.hosts[$host].target' "$HIVE_CONFIG")
  local HIVE_HOST_SUDO_FILE=${HIVE_ADMIN_ACCESS_SUDO_FILE:-${HIVE_HOST_SUDO_FILE:-}}
  if [[ "$target" == local && $(id -u) != 0 ]]; then
    HIVE_HOST_LOCAL_SUDO=true HIVE_HOST_ACTION=native-baseline HIVE_ADMIN_ACCESS_INPUT=$request hive_host "$host" "$(cat "$HIVE_ROOT/scripts/suite/migrate-native-host.sh")"
  else
    HIVE_HOST_REMOTE_SUDO=true HIVE_HOST_ACTION=native-baseline HIVE_ADMIN_ACCESS_INPUT=$request hive_host "$host" "$(cat "$HIVE_ROOT/scripts/suite/migrate-native-host.sh")"
  fi
}
hive_admin_access_adopt_baseline() {
  local host preview result
  jq -e '.nativeMigration!=null and .bootstrap==null' "$HIVE_CONFIG" >/dev/null ||
    hive_die 'adopt-baseline is for an installation moved with migrate-native; a fresh installation has its initializer records'
  host=$(hive_native_host)
  preview=$(hive_admin_access_baseline_action "$host" preview) || hive_die 'The configuration baseline could not be read; nothing was recorded'
  if jq -e '.adopted==true' <<< "$preview" >/dev/null; then
    printf 'Installation %s already has its configuration baseline (recorded by %s at %s). Nothing to do; continue with ./hive.sh admin-access setup.\n' \
      "$HIVE_ID" "$(jq -r '.recordedBy // "migrate-native"' <<< "$preview")" "$(jq -r '.recordedAt // "an earlier run"' <<< "$preview")"
    return
  fi
  jq -e '.browserIssuer==.consoleIssuer' <<< "$preview" >/dev/null ||
    hive_die "Guided administrator access signs in with the console's issuer $(jq -r .consoleIssuer <<< "$preview"), but this installation's browser issuer is $(jq -r '.browserIssuer|if .=="" then "unset" else . end' <<< "$preview"); nothing was recorded"
  printf 'Configuration baseline for %s on %s. These environment files become the reviewed state that\n' "$HIVE_ID" "$host"
  printf 'guided administrator access and the other configuration writers check before they change one:\n'
  jq -r '.files|to_entries[]|"  \(.key)  sha256:\(.value)"' <<< "$preview"
  printf 'Nothing else changes: no file is rewritten and no service restarts. Review them first if anyone edited them by hand since cutover.\n'
  if [[ "${HIVE_CONFIRMED:-false}" != true ]]; then
    [[ "${HIVE_ADMIN_ACCESS_INTERACTIVE:-true}" == true && -t 0 ]] && hive_confirm 'Record this configuration baseline?' || hive_die 'Cancelled; unattended changes need --yes'
  fi
  result=$(hive_admin_access_baseline_action "$host" adopt "$(jq -r .filesSHA256 <<< "$preview")") || hive_die 'The configuration baseline was not recorded; see above'
  jq -e '.adopted==true' <<< "$result" >/dev/null || hive_die 'The host did not confirm the configuration baseline'
  printf 'Recorded the configuration baseline of %s. Next: ./hive.sh admin-access setup\n' "$HIVE_ID"
}

# Older entry points already know upgrade --release latest. Offer the new flow from that
# signed controller, so an upgrade can guide access without hand-editing or replacing the launcher.
hive_admin_access_offer() {
  [[ "$1" == true && -t 0 && -t 1 ]] || return 0
  jq -e '.bootstrap!=null and .components.oathweave!=null and .console!=null and .external.magnus==null' "$HIVE_CONFIG" >/dev/null || return 0
  local items
  items=$(hive_checklist_recorded 2>/dev/null) || return 0
  jq -e 'any(.[]; .id=="administrator-product-access" and .status=="pending")' <<< "$items" >/dev/null || return 0
  printf '\nYour administrator may still need product access. Hive can set this up with sudo.\n'
  if hive_confirm 'Set up administrator product access now?'; then
    # The optional follow-up has its own strict shell. Its failure must not turn a completed
    # suite upgrade into an ambiguous lifecycle outcome, or suppress errexit inside the wizard.
    if ! bash "$HIVE_ROOT/hive.sh" admin-access setup --config "$HIVE_OPERATOR_CONFIG" --release "$HIVE_VERSION" \
      --manifest "$HIVE_MANIFEST" --signature "$HIVE_SIGNATURE" --trust-key "$HIVE_TRUST_KEY"; then
      printf 'The suite upgrade completed. Administrator access needs attention; keep its receipts and repeat %s/hive.sh admin-access setup --release %s.\n' "$HIVE_ROOT" "$HIVE_VERSION" >&2
    fi
  fi
}
