#!/usr/bin/env bash
# hive.sh uninstall [--purge] and hive.sh remove PRODUCT. Both show their plan and change nothing
# without --yes or an interactive yes. Data, configuration and backups are kept unless uninstall is
# given --purge and the operator types the installation name, which --yes never replaces.
# See deployment/README.md#uninstalling.

# Root is needed to delete DIRECTORY on this machine when a file in it belongs to another account
# (a product's service user), or when its parent is not writable: setup creates /opt/ID with sudo,
# so the operator owns everything inside it but cannot remove the directory itself.
hive_uninstall_needs_sudo() { # DIRECTORY
  local directory=$1
  [[ $(id -u) != 0 && -e "$directory" ]] || return 1
  [[ -n $(find "$directory" ! -user "$(id -u)" -print -quit 2>/dev/null) || ! -w "$(dirname -- "$directory")" ]]
}

hive_uninstall_action() { # HOST ACTION [REQUEST] [SUDO]
  local sudo=${4:-false} remote_sudo=false
  # Deleting an installation needs root for files the products own; on this machine only when
  # such a file exists.
  if [[ "$sudo" == true ]]; then
    if jq -e --arg host "$1" '.hosts[$host].target=="local"' "$HIVE_CONFIG" >/dev/null; then
      local directory
      directory=$(jq -r --arg host "$1" '.hosts[$host].directory' "$HIVE_CONFIG")
      hive_uninstall_needs_sudo "$directory" || sudo=false
    else sudo=false; remote_sudo=true; fi
  fi
  HIVE_HOST_LOCAL_SUDO=$sudo HIVE_HOST_REMOTE_SUDO=$remote_sudo HIVE_HOST_ACTION=$2 HIVE_UNINSTALL_INPUT=${3:-null} \
    hive_host "$1" "$(cat "$HIVE_ROOT/scripts/suite/uninstall-host.sh")"
}

# The console certificate renewal service on this machine, when it renews this installation.
hive_uninstall_certificate_service() {
  local directory=${HIVE_SYSTEMD_DIRECTORY:-/etc/systemd/system} service
  service=$directory/hive-console-certificate.service
  [[ -f "$service" && ! -L "$service" ]] || return 1
  jq -e '.console.host as $host | .hosts[$host].target=="local"' "$HIVE_CONFIG" >/dev/null || return 1
  grep -Eq "^ExecStart=[^ ]+ renew --config ${HIVE_OPERATOR_CONFIG//./\\.}( |$)" "$service"
}

hive_uninstall_has_schedule() {
  local current entries
  command -v crontab >/dev/null || return 1
  current=$(mktemp)
  hive_retention_crontab_read "$current" 2>/dev/null || { rm -f -- "$current"; return 1; }
  entries=$(hive_retention_crontab_entries "$current" "$HIVE_OPERATOR_CONFIG"); rm -f -- "$current"
  [[ -n "$entries" ]]
}

# The Ardent setup receipts of this installation beside its file (ardent-setup/PROFILE.json, which
# names the installation, and PROFILE.lock), so a later installation of the same name starts its
# setup afresh instead of refusing a receipt for another Magnus node. A lock or staging file
# without any receipt goes too; a receipt of another installation stays with its lock.
hive_uninstall_ardent_receipts() { # DIRECTORY
  local directory=$1 file profile
  [[ -d "$directory" && ! -L "$directory" ]] || return 0
  for file in "$directory"/*.json; do
    [[ -f "$file" && ! -L "$file" ]] || continue
    jq -e --arg id "$HIVE_ID" '.installation==$id' "$file" >/dev/null 2>&1 || continue
    profile=$(basename -- "$file" .json)
    rm -f -- "$file" "$directory/$profile.lock"
  done
  for file in "$directory"/*.lock "$directory"/.receipt.*; do
    [[ -f "$file" && ! -L "$file" ]] || continue
    [[ "$file" == *.lock && -e "${file%.lock}.json" ]] && continue
    rm -f -- "$file"
  done
  if rmdir -- "$directory" 2>/dev/null; then printf 'Deleted the Ardent setup receipts in %s.\n' "$directory"
  else printf 'Hive: kept %s, which holds the Ardent setup receipts of another installation or files Hive did not write.\n' "$directory" >&2; fi
}

hive_uninstall() {
  local purge=${HIVE_UNINSTALL_PURGE:-false} host directory answer step=1 status=0 removal=0 config_directory agent=false schedule=false certificate=false
  local -a hosts=()
  mapfile -t hosts < <(jq -r '.hosts|keys[]' "$HIVE_CONFIG")
  config_directory=$(dirname -- "$HIVE_OPERATOR_CONFIG")
  jq -e '.components.magnus!=null and ([.console.nativeListeners // [] | .[] | select(.component=="magnus")]|length>0)' "$HIVE_CONFIG" >/dev/null && agent=true
  hive_uninstall_has_schedule && schedule=true
  hive_uninstall_certificate_service && certificate=true
  printf 'Uninstall installation %s (release %s):\n' "$HIVE_ID" "$(jq -r .release "$HIVE_CONFIG")"
  for host in "${hosts[@]}"; do
    printf '  %s. On %s: stop and remove the containers (docker compose down)' "$((step++))" "$host"
    if [[ "$purge" == true ]]; then printf '\n'; else printf '; %s stays with its data, configuration and backups\n' "$(jq -r --arg host "$host" '.hosts[$host].directory' "$HIVE_CONFIG")"; fi
  done
  if [[ "$agent" == true ]]; then
    printf '  %s. Remove the Magnus host agent the installer set up, its staged Ardent packages and its native account (magnus-agent remove),\n     only where the ownership record on the Magnus host names %s' "$((step++))" "$HIVE_ID"
    if [[ "${HIVE_AGENT_DELETE_PROFILES:-false}" == true ]]; then printf '; the account goes with its home and every Ardent profile in it\n'
    else printf '; an account that holds Ardent profiles stays with them%s\n' "$([[ "$purge" == true ]] && printf ' (--delete-agent-profiles deletes them)')"; fi
  fi
  [[ "$schedule" != true ]] || printf '  %s. Remove the daily backup prune line from the crontab of %s\n' "$((step++))" "$(id -un)"
  [[ "$certificate" != true ]] || printf '  %s. Stop and remove the console certificate renewal service and timer on this machine (sudo)\n' "$((step++))"
  printf '  %s. Forget the controller the hive command runs for %s\n' "$((step++))" "$HIVE_ID"
  if [[ "$purge" == true ]]; then
    for host in "${hosts[@]}"; do
      printf '  %s. DELETE %s on %s: all data, configuration and backups (sudo)\n' "$((step++))" "$(jq -r --arg host "$host" '.hosts[$host].directory' "$HIVE_CONFIG")" "$host"
    done
    printf '  %s. DELETE the installation file %s and the journals Hive wrote beside it, its Ardent setup receipts among them; %s goes only if nothing else is in it\n' "$((step++))" "$HIVE_OPERATOR_CONFIG" "$config_directory"
    printf 'Nothing deleted can be restored. Copy any backup you want to keep first: ./hive.sh backups export ARCHIVE --to DESTINATION\n'
  else
    printf 'Data, configuration and backups are kept; ./hive.sh install --config %s brings the installation back, and uninstall --purge deletes them.\n' "$HIVE_OPERATOR_CONFIG"
  fi
  if [[ "${HIVE_CONFIRMED:-false}" != true ]]; then
    [[ "${HIVE_UNINSTALL_INTERACTIVE:-true}" == true && -t 0 ]] && hive_confirm "Uninstall $HIVE_ID?" || hive_die 'Cancelled; nothing was changed. Unattended use needs --yes'
  fi
  if [[ "$purge" == true ]]; then
    # --yes never stands in for this answer.
    answer=''
    read -r -p "Type the installation name, $HIVE_ID, to delete its data: " answer || true
    [[ "$answer" == "$HIVE_ID" ]] || hive_die 'The installation name was not typed; nothing was changed'
  fi
  # Containers first, on every host, so nothing keeps writing while the rest is removed.
  for host in "${hosts[@]}"; do
    hive_uninstall_action "$host" uninstall-stop > /dev/null || hive_die "The containers on $host could not be removed; see above. Nothing else was changed; repeat the command"
    printf 'Removed the containers on %s.\n' "$host"
  done
  # Within the typed confirmation above: profiles go only with --purge --delete-agent-profiles.
  if [[ "$agent" == true ]]; then
    if (hive_magnus_agent_target ''; hive_magnus_agent_remove_owned "${HIVE_AGENT_DELETE_PROFILES:-false}"); then :; else
      removal=$?; status=1
      # The agent host stopped the removal before deleting anything, and repeating it can finish
      # it. A purge stops here too: it would delete the installation file the repeat needs.
      if ((removal == 75)) && [[ "$purge" == true ]]; then
        hive_die "The Magnus host agent was not removed, so the purge stopped before deleting any data: the containers are removed and nothing else changed. Do what is shown above, then repeat ./hive.sh uninstall --purge --config $HIVE_OPERATOR_CONFIG"
      elif ((removal == 75)); then printf 'Hive: the Magnus host agent was not removed; do what is shown above, then remove it with ./hive.sh magnus-agent remove --config %s.\n' "$HIVE_OPERATOR_CONFIG" >&2
      elif [[ "$purge" == true ]]; then printf 'Hive: what is left of the Magnus host agent is listed above; the purge continues.\n' >&2
      else printf 'Hive: what is left of the Magnus host agent is listed above; remove it later with ./hive.sh magnus-agent remove.\n' >&2; fi
    fi
  fi
  if [[ "$schedule" == true ]]; then
    # A purge deletes the installation file below, so its retention.schedule is no longer worth a note.
    (HIVE_CONFIG=$HIVE_OPERATOR_CONFIG HIVE_RETENTION_FILE_DELETED=$purge; hive_retention_schedule_disable) || { status=1; printf 'Hive: the daily prune line was not removed; remove it with crontab -e.\n' >&2; }
  fi
  if [[ "$certificate" == true ]]; then
    local systemd=${HIVE_SYSTEMD_DIRECTORY:-/etc/systemd/system}
    if sudo systemctl disable --now hive-console-certificate.timer && sudo rm -f -- "$systemd/hive-console-certificate.service" "$systemd/hive-console-certificate.timer" && sudo systemctl daemon-reload; then
      printf 'Removed the console certificate renewal service.\n'
    else
      status=1; printf 'Hive: the certificate renewal service was not removed; see above.\n' >&2
    fi
  fi
  rm -f -- "$(hive_entry_point_state "$HIVE_ID")"
  if [[ "$purge" == true ]]; then
    for host in "${hosts[@]}"; do
      hive_uninstall_action "$host" uninstall-purge "$(jq -nc --arg id "$HIVE_ID" '{confirmed:$id}')" true > /dev/null ||
        hive_die "$(jq -r --arg host "$host" '.hosts[$host].directory' "$HIVE_CONFIG") on $host could not be deleted; see above. Repeat the command to continue"
      printf 'Deleted the installation directory on %s.\n' "$host"
    done
    # Only what Hive itself wrote beside the installation file: the file, the add and remove
    # journals, and the copies they keep. The directory goes only when nothing else is left in it.
    rm -f -- "$HIVE_OPERATOR_CONFIG" "$HIVE_OPERATOR_CONFIG".before-remove-*
    for journals in "$config_directory/additions" "$config_directory/removals"; do
      [[ -d "$journals" && ! -L "$journals" ]] || continue
      find "$journals" -maxdepth 1 -type f \( -name '*.json' -o -name '*.json.complete-*' \) -delete
      rmdir -- "$journals" 2>/dev/null || printf 'Hive: kept %s, which holds files Hive did not write.\n' "$journals" >&2
    done
    hive_uninstall_ardent_receipts "$config_directory/ardent-setup"
    # The web terminal approval log goes with the last of this installation's files.
    if [[ -f "$config_directory/magnus-trust.log" && ! -L "$config_directory/magnus-trust.log" && -z $(find "$config_directory" -mindepth 1 -maxdepth 1 ! -name magnus-trust.log -print -quit) ]]; then
      rm -f -- "$config_directory/magnus-trust.log"
    fi
    if rmdir -- "$config_directory" 2>/dev/null; then printf 'Deleted %s.\n' "$config_directory"
    else printf 'Deleted %s; %s holds other files and was kept.\n' "$HIVE_OPERATOR_CONFIG" "$config_directory"; fi
    rm -rf -- "$(dirname -- "$(hive_entry_point_state "$HIVE_ID")")"
  fi
  printf 'Installation %s is uninstalled%s%s.\n' "$HIVE_ID" "$([[ "$purge" == true ]] && printf ' and its data deleted' || printf '; its data is kept')" \
    "$( ((status == 0)) || printf ', except for what is reported above')"
  return "$status"
}

# hive.sh remove PRODUCT [--purge]: the inverse of add, for the products add adds. Journaled beside
# the installation file (removals/PRODUCT.json) like add; repeating the command after an
# interruption continues where it stopped:
#   1. an online backup of the installation, before anything changes;
#   2. the product's containers stop and are removed (and, for Magnus, the host agent the installer
#      set up, as uninstall removes it);
#   3. on the console host (remove-product-host.sh): the installed products lose what fresh setup or
#      add gave them for this product (Oathweave policies, HiveMem service links, Magnus links,
#      grants and gateway settings, the ingress routes, the agent port, the runtime.json entry);
#   4. Oathweave deletes the product's browser and machine clients and drops its permissions from
#      SUITE_ADMIN;
#   5. the installation file loses the components (its previous copy is kept), and the change is
#      applied as an upgrade to the installed release, which records the removal in the Hive Registry;
#   6. with --purge, after the operator typed the product name: the product's data, configuration
#      and generated secrets are deleted. Without it they stay, and so do the backups.
# A product another installed product needs is refused.
hive_remove_catalog() {
  hive_add_catalog
}

# The installed products that need PRODUCT (an external Magnus stands in for none here).
hive_remove_dependents() { # PRODUCT
  hive_add_catalog | jq -r --arg product "$1" --slurpfile config "$HIVE_CONFIG" '
    to_entries[]|select((.value.requires|index($product)) and $config[0].components[.key]!=null and
      ($product!="magnus" or .value.externalMagnus!=true or $config[0].external.magnus==null))|.key'
}

hive_remove_record() { hive_add_record "$@"; }

hive_remove_product() {
  local product=${1:-} entry name archive before pending host journal phase purge=${HIVE_UNINSTALL_PURGE:-false} dependents answer result request agent=false sudo_needed earlier=false stamp
  (($# == 1)) || hive_die "Use: remove PRODUCT [--purge] [--yes]; PRODUCT is one of: $(hive_remove_catalog | jq -r 'keys|join(", ")')"
  entry=$(hive_remove_catalog | jq -ce --arg product "$product" '.[$product] // empty') ||
    hive_die "remove supports $(hive_remove_catalog | jq -r 'keys|join(", ")'). See deployment/FULL.md#removing-a-product"
  name=$(jq -r .name <<< "$entry")
  [[ $(realpath -e -- "$HIVE_CONFIG") == "$HIVE_OPERATOR_CONFIG" ]] || hive_die 'remove rewrites the installation file, which must name the hive-registry component itself: run upgrade first'
  journal="$(dirname -- "$HIVE_OPERATOR_CONFIG")/removals/$product.json"
  phase=none
  if [[ -e "$journal" || -L "$journal" ]]; then
    [[ -f "$journal" && ! -L "$journal" ]] || hive_die "Unsafe journal $journal"
    jq -e --arg id "$HIVE_ID" --arg product "$product" '.schema==1 and .installation==$id and .product==$product' "$journal" >/dev/null || hive_die "$journal belongs to another installation or product"
    phase=$(jq -r .phase "$journal")
    if [[ "$phase" == complete && "$purge" == true ]] && jq -e '.purge==false' "$journal" >/dev/null &&
      ! jq -e --argjson entry "$entry" '. as $c | any($entry.components[]; $c.components[.]!=null)' "$HIVE_CONFIG" >/dev/null; then
      hive_remove_purge_kept "$product" "$entry" "$journal"; return
    elif [[ "$phase" == complete ]]; then phase=none earlier=true
    else
      [[ $(jq -r .release "$journal") == "$HIVE_VERSION" ]] || hive_die "The interrupted removal of $name used release $(jq -r .release "$journal"); continue it with --release $(jq -r .release "$journal")"
      [[ $(jq -r .purge "$journal") == "$purge" ]] || hive_die "The interrupted removal of $name was started $([[ $(jq -r .purge "$journal") == true ]] && printf 'with' || printf 'without') --purge; repeat it the same way"
    fi
  fi
  if [[ "$phase" == none ]]; then
    jq -e --argjson entry "$entry" '. as $c | any($entry.components[]; $c.components[.]!=null)' "$HIVE_CONFIG" >/dev/null || hive_die "$name is not in this installation"
    dependents=$(hive_remove_dependents "$product" | paste -sd, - | sed 's/,/, /g')
    [[ -z "$dependents" ]] || hive_die "$dependents $([[ "$dependents" == *,* ]] && printf 'need' || printf 'needs') $name: remove $([[ "$dependents" == *,* ]] && printf 'them' || printf 'it') first (./hive.sh remove ${dependents%%,*})"
    jq -e '.bootstrap.productEndpoints==null' "$HIVE_CONFIG" >/dev/null || hive_die 'remove does not support a distributed installation yet; see deployment/DISTRIBUTED.md'
    # Hive removes only configuration it generated: fresh setup's, or add's.
    if [[ "$product" != cindertrace-collector ]] && ! jq -e '.bootstrap!=null' "$HIVE_CONFIG" >/dev/null; then
      jq -e '.phase=="complete"' "$(dirname -- "$HIVE_OPERATOR_CONFIG")/additions/$product.json" >/dev/null 2>&1 ||
        hive_die "$name came with migrate-native, not from fresh setup or hive.sh add, so Hive does not know what its configuration touches; remove it as deployment/MIGRATE_NATIVE.md describes"
    fi
  fi
  host=$(jq -r --arg name "$product" '.components[$name].host // .console.host' "$HIVE_CONFIG")
  if [[ "$product" == magnus ]] && jq -e '([.console.nativeListeners // [] | .[] | select(.component=="magnus")]|length>0)' "$HIVE_CONFIG" >/dev/null; then agent=true; fi
  hive_need openssl; hive_need sha256sum; hive_manifest
  if [[ "$phase" == none ]]; then printf 'Remove %s from installation %s (release %s):\n' "$name" "$HIVE_ID" "$HIVE_VERSION"
  else printf 'Continue removing %s from installation %s (release %s), after step "%s":\n' "$name" "$HIVE_ID" "$HIVE_VERSION" "$phase"; fi
  printf '  1. Online backup of the installation; no service stops\n'
  printf '  2. On %s: stop and remove the %s containers\n' "$host" "$(jq -r '.components|join(", ")' <<< "$entry")"
  if [[ "$agent" == true ]]; then printf '     and the Magnus host agent the installer set up (magnus-agent remove), only where its ownership record names %s\n' "$HIVE_ID"; fi
  if [[ "$product" != cindertrace-collector && "$product" != emberfold ]]; then
    printf '  3. On %s: the other products lose what they were given for %s (Oathweave policies, links, grants, ingress routes, console entry); each file is copied first\n' "$host" "$name"
  fi
  if jq -e '.browserClient!=null' <<< "$entry" >/dev/null || [[ "$product" == magnus-gateway ]]; then
    printf '  4. Delete %s%s in Oathweave and take %s permissions out of SUITE_ADMIN\n' "$(jq -r '.browserClient.id // "no browser client"' <<< "$entry")" \
      "$(case "$product" in magnus) printf ' and magnus-hivemem';; ardentstudio) printf ' and ardentstudio-magnus, ardentstudio-hivemem';; embermend) printf ' and embermend-coordinator, embermend-verifier';; esac)" \
      "$([[ "$product" == magnus-gateway ]] && printf 'the magnus:terminal' || printf 'its')"
  fi
  printf '  5. The installation file %s loses %s (its previous copy is kept beside the journal), then the change is applied as an upgrade to release %s\n' "$HIVE_OPERATOR_CONFIG" "$(jq -r '.components|join(", ")' <<< "$entry")" "$HIVE_VERSION"
  if [[ "$purge" == true ]]; then
    printf '  6. DELETE the %s data, configuration and generated secrets on %s (sudo where the files belong to the product). Nothing deleted can be restored except from a backup\n' "$name" "$host"
  else
    printf 'The %s data and settings stay on %s, and so do the backups; the backup this takes brings %s back (./hive.sh restore), and remove --purge deletes them.\n' "$name" "$host" "$name"
  fi
  printf 'Journal: %s\n' "$journal"
  if [[ "${HIVE_CONFIRMED:-false}" != true ]]; then
    [[ "${HIVE_REMOVE_INTERACTIVE:-true}" == true && -t 0 ]] && hive_confirm "Remove $name?" || hive_die 'Cancelled; nothing was changed. Unattended use needs --yes'
  fi
  if [[ "$purge" == true ]]; then
    # --yes never stands in for this answer.
    answer=''
    read -r -p "Type the product name, $product, to delete its data: " answer || true
    [[ "$answer" == "$product" ]] || hive_die 'The product name was not typed; nothing was changed'
  fi
  if [[ "$phase" == none ]]; then
    [[ ! -L "$(dirname -- "$journal")" ]] || hive_die 'Unsafe journal directory'
    install -d -m 700 -- "$(dirname -- "$journal")"
    # A completed earlier removal's journal and installation copy are kept beside the new ones, so
    # each removal's previous file is the one from right before it.
    stamp=$(date -u +%Y%m%d%H%M%S)
    [[ "$earlier" != true ]] || mv -T -- "$journal" "$journal.complete-$stamp"
    before="$(dirname -- "$journal")/$product.installation-before.json"
    [[ ! -e "$before" ]] || mv -T -- "$before" "$before.complete-$stamp"
    hive_remove_record "$journal" '{schema:1,installation:$id,product:$product,release:$release,purge:$purge,phase:"started",startedAt:$now}' \
      --arg id "$HIVE_ID" --arg product "$product" --arg release "$HIVE_VERSION" --argjson purge "$purge" --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    phase=started
  fi
  request=$(jq -c --arg product "$product" '{product:$product,components,browserClient,runtime,
    permissions:((.browserClient.permissions // []) + (if $product=="magnus" or $product=="magnus-gateway" then ["magnus:terminal"] else [] end))}' <<< "$entry")
  if [[ "$phase" == started ]]; then
    archive="pre-remove-$product-$(date -u +%Y%m%d%H%M%S)-$(openssl rand -hex 4)"
    ( HIVE_OPERATION=backup HIVE_ARCHIVE=$archive; hive_lifecycle backup ) || hive_die "The backup before removing $name failed; nothing was changed. Repeat the command to continue"
    hive_remove_record "$journal" '.phase="backed-up" | .backup=$archive' --arg archive "$archive"
    phase=backed-up
  fi
  if [[ "$phase" == backed-up ]]; then
    hive_uninstall_action "$host" remove-component "$(jq -c '{components}' <<< "$entry")" > /dev/null ||
      hive_die "The $name containers on $host could not be removed; see above. Nothing else was changed; repeat the command to continue"
    if [[ "$agent" == true ]]; then
      (hive_magnus_agent_target ''; hive_magnus_agent_remove_owned false) ||
        hive_die "The Magnus host agent could not be removed; see above. Repeat the command to continue"
    fi
    hive_remove_record "$journal" '.phase="stopped"'
    phase=stopped
  fi
  if [[ "$phase" == stopped ]]; then
    result=$(hive_remove_action "$host" remove-product-configure "$(jq -c --arg removal "$(jq -r .backup "$journal")" '.removal=$removal' <<< "$request")") ||
      hive_die "The other products' configuration for $name could not be changed on $host; see above. Repeat the command to continue"
    jq -e '.configured==true' <<< "$result" >/dev/null 2>&1 || hive_die "$host did not confirm the configuration change"
    hive_remove_record "$journal" '.phase="unconfigured" | .changedFiles=$result.changed' --argjson result "$result"
    phase=unconfigured
  fi
  if [[ "$phase" == unconfigured ]]; then
    if jq -e '.browserClient!=null or .product=="magnus-gateway" or .product=="embermend" or .product=="ardentstudio"' <<< "$request" >/dev/null; then
      result=$(hive_remove_action "$(jq -r .components.oathweave.host "$HIVE_CONFIG")" remove-product-identity "$request") ||
        hive_die "Oathweave could not delete the $name clients; see above. Repeat the command to continue"
      jq -e '(.removedClients|type=="array") and (.droppedPermissions|type=="array")' <<< "$result" >/dev/null 2>&1 || hive_die 'Oathweave did not confirm the client removal'
      jq -r '.keptClients[]? | "Hive: kept the Oathweave client \(.id): \(.reason)."' <<< "$result" >&2
      hive_remove_record "$journal" '.identity=$result' --argjson result "$result"
    fi
    hive_remove_record "$journal" '.phase="identity-removed"'
    phase=identity-removed
  fi
  if [[ "$phase" == identity-removed ]]; then
    before="$(dirname -- "$journal")/$product.installation-before.json"
    [[ -e "$before" ]] || { cp -- "$HIVE_OPERATOR_CONFIG" "$before"; chmod 600 "$before"; }
    pending=$(mktemp "$(dirname -- "$HIVE_OPERATOR_CONFIG")/.installation.XXXXXX")
    # A profile that names a removed component no longer describes the installation.
    jq --argjson entry "$entry" --slurpfile release "$HIVE_MANIFEST" '
      reduce $entry.components[] as $name (.; del(.components[$name])) |
      if $entry.components[0]=="magnus" and .console.nativeListeners then .console.nativeListeners|=map(select(.component!="magnus")) | if (.console.nativeListeners|length)==0 then del(.console.nativeListeners) else . end else . end |
      if $entry.components[0]=="magnus-gateway" and .bootstrap.magnusGateway then del(.bootstrap.magnusGateway) else . end |
      if .profile!="custom" and any(($release[0].profiles[.profile] // [])[]; . as $name|$entry.components|index($name)) then .profile="custom" else . end' "$HIVE_OPERATOR_CONFIG" > "$pending"
    chmod 600 "$pending"; mv -T -- "$pending" "$HIVE_OPERATOR_CONFIG"
    hive_remove_record "$journal" '.phase="configured" | .previousConfiguration=$before' --arg before "$before"
    phase=configured
    printf '%s removed from %s; the previous file is %s\n' "$(jq -r '.components|join(", ")' <<< "$entry")" "$HIVE_OPERATOR_CONFIG" "$before"
  fi
  if [[ "$phase" == configured ]]; then
    ( HIVE_CONFIG=$HIVE_OPERATOR_CONFIG HIVE_OPERATION=upgrade HIVE_ARCHIVE=''
      hive_validate; hive_manifest; hive_lifecycle upgrade ) ||
      hive_die "Applying the removal stopped; see above. Repeat the same remove command to continue: it repeats the same upgrade plan, which recovers an open transaction"
    hive_remove_record "$journal" '.phase="applied"'
    phase=applied
  fi
  if [[ "$phase" == applied && "$purge" == true ]]; then
    sudo_needed=true
    result=$(hive_remove_action "$host" remove-product-purge "$(jq -c --arg product "$product" '.confirmed=$product' <<< "$request")" "$sudo_needed") ||
      hive_die "The $name data could not be deleted on $host; see above. Repeat the command to continue"
    jq -e '.purged==true' <<< "$result" >/dev/null 2>&1 || hive_die "$host did not confirm the deletion"
    hive_remove_record "$journal" '.deleted=$result.deleted' --argjson result "$result"
  fi
  if [[ "$phase" == applied ]]; then
    hive_remove_record "$journal" '.phase="complete" | .completedAt=$now' --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  fi
  printf '\n%s is removed from %s.\n' "$name" "$HIVE_ID"
  if [[ "$purge" == true ]]; then printf '  Data:      deleted on %s\n' "$host"
  else printf '  Data:      kept on %s; ./hive.sh remove %s --purge deletes it\n' "$host" "$product"; fi
  printf '  Backup:    %s was taken before any change; ./hive.sh restore --archive %s brings %s back\n' "$(jq -r '.backup // "?"' "$journal")" "$(jq -r '.backup // "?"' "$journal")" "$name"
  if jq -e '.browserClient!=null' <<< "$entry" >/dev/null; then printf '  Console:   sign out of %s/ and in again\n' "$(jq -r .origin "$HIVE_CONFIG")"; fi
  if jq -e '.external.magnus!=null' "$HIVE_CONFIG" >/dev/null && [[ "$product" == ardentstudio || "$product" == embermend ]]; then
    printf '  External Magnus: remove the %s from the Magnus at %s yourself (deployment/FULL.md#external-magnus)\n' \
      "$([[ "$product" == ardentstudio ]] && printf 'ardentstudio-magnus link from MAGNUS_OATHWEAVE_IDENTITIES_JSON' || printf "embermend-$HIVE_ID grant from MAGNUS_EMBERMEND_GRANTS_JSON")" "$(jq -r .external.magnus.url "$HIVE_CONFIG")"
  fi
  if [[ "$product" == magnus ]]; then printf '  Agents:    Magnus agents on other hosts lose their Magnus; remove them there with ./hive.sh magnus-agent remove --host TARGET\n'; fi
}

# remove PRODUCT --purge after a removal that kept the data: only the deletion is left to do.
hive_remove_purge_kept() { # PRODUCT ENTRY JOURNAL
  local product=$1 entry=$2 journal=$3 name host answer result
  name=$(jq -r .name <<< "$entry"); host=$(jq -r .console.host "$HIVE_CONFIG")
  [[ $(jq -r .release "$journal") == "$HIVE_VERSION" ]] || hive_die "$name was removed with release $(jq -r .release "$journal"); delete its data with --release $(jq -r .release "$journal")"
  hive_need openssl; hive_need sha256sum; hive_manifest
  printf 'Delete what the removal of %s from installation %s kept: its data, configuration and generated secrets on %s (sudo where the files belong to the product). The backups stay; nothing deleted can be restored except from a backup.\n' "$name" "$HIVE_ID" "$host"
  if [[ "${HIVE_CONFIRMED:-false}" != true ]]; then
    [[ "${HIVE_REMOVE_INTERACTIVE:-true}" == true && -t 0 ]] && hive_confirm "Delete the $name data?" || hive_die 'Cancelled; nothing was changed. Unattended use needs --yes'
  fi
  # --yes never stands in for this answer.
  answer=''
  read -r -p "Type the product name, $product, to delete its data: " answer || true
  [[ "$answer" == "$product" ]] || hive_die 'The product name was not typed; nothing was changed'
  result=$(hive_remove_action "$host" remove-product-purge "$(jq -c --arg product "$product" '{product:$product,components,confirmed:$product}' <<< "$entry")" true) ||
    hive_die "The $name data could not be deleted on $host; see above. Repeat the command to continue"
  jq -e '.purged==true' <<< "$result" >/dev/null 2>&1 || hive_die "$host did not confirm the deletion"
  hive_remove_record "$journal" '.purge=true | .deleted=$result.deleted | .purgedAt=$now' --argjson result "$result" --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  printf 'Deleted the %s data, configuration and secrets on %s; a later add starts afresh.\n' "$name" "$host"
}

# A remove step on HOST: remove-product-host.sh with the request. SUDO: as the uninstall purge, for
# files that belong to the product's service user.
hive_remove_action() { # HOST ACTION REQUEST [SUDO]
  local sudo=${4:-false} remote_sudo=false directory
  if [[ "$sudo" == true ]]; then
    if jq -e --arg host "$1" '.hosts[$host].target=="local"' "$HIVE_CONFIG" >/dev/null; then
      directory=$(jq -r --arg host "$1" '.hosts[$host].directory' "$HIVE_CONFIG")
      [[ $(id -u) != 0 && -n $(find "$directory/data" "$directory/config" ! -user "$(id -u)" -print -quit 2>/dev/null) ]] || sudo=false
    else sudo=false; remote_sudo=true; fi
  fi
  HIVE_HOST_LOCAL_SUDO=$sudo HIVE_HOST_REMOTE_SUDO=$remote_sudo HIVE_HOST_ACTION=$2 HIVE_UNINSTALL_INPUT=$3 \
    hive_host "$1" "$(cat "$HIVE_ROOT/scripts/suite/env-file-host.sh" "$HIVE_ROOT/scripts/suite/public-runtime.sh" "$HIVE_ROOT/scripts/suite/initialize-full-host.sh" "$HIVE_ROOT/scripts/suite/product-files-host.sh" "$HIVE_ROOT/scripts/suite/remove-product-host.sh")"
}
