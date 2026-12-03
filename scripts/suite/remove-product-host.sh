#!/usr/bin/env bash
# hive.sh remove PRODUCT, on the console host. Transported after public-runtime.sh,
# initialize-full-host.sh and product-files-host.sh. The inverse of add-product-host.sh, one step
# per action, each repeatable:
#   remove-product-configure  the installed products lose what fresh setup or add gave them for
#                             PRODUCT: Oathweave browser and machine client policies, HiveMem
#                             service links, Magnus links, grants and gateway settings, the ingress
#                             routes, the Magnus agent port and the runtime.json entry. The product's
#                             own configuration and data stay. Each file is copied once, before its
#                             first change, to config/.removals/PRODUCT.
#   remove-product-identity   in the running Oathweave: deletes the product's browser client and its
#                             machine clients, and takes the product's permissions out of SUITE_ADMIN
#   remove-product-purge      deletes the product's data, configuration and generated secrets (after
#                             the operator typed the product name)
# No service is started or restarted here: the controller applies the change as an upgrade.
set +x +v
set -Eeuo pipefail
umask 077
read -r input
die() { printf 'Hive remove: %s\n' "$*" >&2; exit 1; }
directory=$(jq -er .directory <<< "$input")
installation=$(jq -er .installation <<< "$input")
action=$(jq -er .action <<< "$input")
request=$(jq -ce '.uninstall|objects' <<< "$input") || die 'missing request'
product=$(jq -er .product <<< "$request")
[[ "$directory" =~ ^/[A-Za-z0-9_./-]+$ && "$directory" == "$(realpath -m -- "$directory")" && ! -L "$directory" ]] || die 'Installation path must be canonical without symlinks'
mapfile -t components < <(jq -r '.components[]' <<< "$request")
for name in "${components[@]}"; do [[ "$name" =~ ^[a-z][a-z0-9-]{0,47}$ ]] || die 'Invalid component name'; done
case "$product" in
  cindertrace|chattermost|magnus|magnus-gateway|emberfold|ardentstudio|embermend|cindertrace-collector) [[ "${components[0]}" == "$product" ]] || die 'Unexpected component set';;
  *) die "remove does not support $product";;
esac
[[ -f "$directory/installation.json" && ! -L "$directory/installation.json" ]] && jq -e --arg id "$installation" '.installation==$id' "$directory/installation.json" >/dev/null ||
  die "$directory holds no installation $installation; nothing was changed"
[[ ! -L "$directory/controller.lock" ]] || die 'Unsafe controller lock'
exec 9>"$directory/controller.lock"
flock -n 9 || die 'Another controller holds this host; nothing was changed'
if [[ -f "$directory/transaction.json" ]]; then
  phase=$(jq -r '.phase // "none"' "$directory/transaction.json" 2>/dev/null || printf 'unreadable\n')
  [[ "$phase" == complete || "$phase" == aborted ]] || die "The transaction is in phase $phase: finish or recover it first; nothing was changed"
fi
compose="$directory/compose.json"
config="$directory/config"
state="$config/.removals/$product"
# Owned like the configuration they sit in, also when a step runs as root (sudo).
for path in "$config/.removals" "$state"; do
  [[ ! -L "$path" ]] || die 'Unsafe removal directory'
  if [[ ! -d "$path" ]]; then install -d -m 700 -- "$path"; chown --reference="$config" -- "$path"; fi
done
changed=()
placed() { jq -e --arg name "$1" '.placements[$name]!=null' <<< "$input" >/dev/null; }
envfile() { jq -r --arg name "$1" '.placements[$name].envFile // empty' <<< "$input"; }
# The product's Oathweave machine clients, as initialize-full-host.sh declares them.
machine_clients() {
  case "$product" in ardentstudio|embermend|magnus) hive_full_machine_clients "$product" | jq -c 'keys';; *) printf '[]\n';; esac
}

case "$action" in
  remove-product-configure)
    # A copy of FILE before this removal first changed it, for review; never overwritten. Each
    # removal (named by the backup it took) keeps its own copies.
    removal=$(jq -r '.removal // empty' <<< "$request")
    [[ "$removal" =~ ^pre-remove-[a-z0-9-]{1,128}$ ]] || die 'Invalid removal name'
    copies="$state/$removal"
    [[ ! -L "$copies" ]] || die 'Unsafe removal directory'
    if [[ ! -d "$copies" ]]; then install -d -m 700 -- "$copies"; chown --reference="$config" -- "$copies"; fi
    keep_copy() {
      local copy
      copy="$copies/$(basename -- "$1").before"
      [[ -e "$copy" || -L "$copy" ]] || { cp -p -- "$1" "$copy.pending"; chmod 600 -- "$copy.pending"; mv -T -- "$copy.pending" "$copy"; }
    }
    edit() { # FILE JSON-OBJECT
      [[ -f "$1" && ! -L "$1" ]] || die "$1 is missing"
      keep_copy "$1"; update "$1" "$2"
    }
    # A JSON object or array entry without the given keys or the elements that match FILTER; the
    # entry goes when nothing is left.
    shrink() { # FILE KEY DEFAULT TYPE JQ-FILTER [JQ ARGUMENTS...]
      local file=$1 key=$2 default=$3 type=$4 filter=$5 value next
      shift 5
      [[ -n "$file" && -f "$file" ]] || return 0
      grep -qE "^$key=" -- "$file" || return 0
      value=$(json_entry "$file" "$key" "$default" "$type")
      next=$(jq -c "$@" "$filter" <<< "$value")
      [[ "$next" != "$value" ]] || return 0
      # The value (client secrets included) travels on standard input, never in a command line.
      if [[ "$next" == '{}' || "$next" == '[]' ]]; then edit "$file" "$(jq -nc --arg key "$key" '{($key):null}')"
      else edit "$file" "$(printf '%s' "$next" | jq -Rsc --arg key "$key" '{($key):.}')"; fi
    }
    oathweave=$(envfile oathweave); ingress=$(envfile ingress); memory=$(envfile hivemem); magnus=$(envfile magnus); gateway=$(envfile magnus-gateway)
    runtime=$(jq -r '.console.runtimeFile // empty' <<< "$input")
    client=$(jq -r '.browserClient.id // empty' <<< "$request")
    if [[ -n "$client" ]]; then shrink "$oathweave" IAM_BROWSER_CLIENT_POLICIES '{}' object 'del(.[$id])' --arg id "$client"; fi
    clients=$(machine_clients)
    if [[ "$clients" != '[]' ]]; then
      shrink "$oathweave" IAM_MACHINE_CLIENT_POLICIES '{}' object 'with_entries(select(.key as $key|$clients|index($key)|not))' --argjson clients "$clients"
      shrink "$oathweave" IAM_MACHINE_CLIENT_SECRETS '{}' object 'with_entries(select(.key as $key|$clients|index($key)|not))' --argjson clients "$clients"
      # A removed client may no longer exchange tokens either; other clients' policies stay.
      shrink "$oathweave" IAM_TOKEN_EXCHANGE_POLICIES '{}' object 'with_entries(select(.key as $key|$clients|index($key)|not))' --argjson clients "$clients"
      shrink "$memory" HIVEMEM_OATHWEAVE_SERVICES_JSON '[]' array 'map(select(.clientId as $id|$clients|index($id)|not))' --argjson clients "$clients"
    fi
    case "$product" in
      ardentstudio)
        for file in "$magnus" "$gateway"; do
          shrink "$file" MAGNUS_OATHWEAVE_IDENTITIES_JSON '[]' array 'map(select(.subject!=$studio))' --arg studio "$studio_magnus_client"
        done;;
      embermend) shrink "$magnus" MAGNUS_EMBERMEND_GRANTS_JSON '{}' object 'del(.embermend)';;
      magnus)
        # Cindertrace's Magnus inventory (security-inventory.sh), when it reads this Magnus with the
        # bearer Hive generated: settings made by hand are kept. The bearer file stays, so an add of
        # Magnus later reuses it.
        cinder=$(envfile cindertrace) bearer="$config/.credentials/cindertrace-magnus-inventory"
        if [[ -n "$cinder" && -f "$cinder" && -f "$bearer" && ! -L "$bearer" ]] && grep -qE '^MAGNUS_INVENTORY_TOKEN=' -- "$cinder" &&
           [[ "$(get "$cinder" MAGNUS_INVENTORY_TOKEN)" == "$(tr -d '\n' < "$bearer")" ]]; then
          edit "$cinder" '{"MAGNUS_INVENTORY_URL":null,"MAGNUS_INVENTORY_TOKEN":null}'
        fi
        # The HiveSkills registry's Magnus executor client (skills-integration-host.sh): its policy and
        # secret in Oathweave, and HiveSkills's copy of the secret, so a later skills-prepare proposes
        # no client Oathweave no longer has.
        shrink "$oathweave" IAM_MACHINE_CLIENT_POLICIES '{}' object 'del(.["hiveskills-magnus-executor"])'
        shrink "$oathweave" IAM_MACHINE_CLIENT_SECRETS '{}' object 'del(.["hiveskills-magnus-executor"])'
        executor="$config/hiveskills/skills-executor-client-secret"
        if [[ -f "$executor" && ! -L "$executor" && ! -L "$config/hiveskills" ]]; then
          keep_copy "$executor"; rm -f -- "$executor"; unrecord "$executor"; changed+=("${executor#"$config"/}")
        fi;;
      magnus-gateway)
        # As fresh setup writes Magnus without a gateway; the web terminal permission goes too.
        if [[ -n "$magnus" && -f "$magnus" ]]; then edit "$magnus" '{"FLEET_GATEWAY_URL":null,"FLEET_GATEWAY_TOKEN_SHA256":null,"RESOURCE_ENROLLMENT_DASHBOARD_SECRET":null,"RESOURCE_ENROLLMENT_DASHBOARD_PARTICIPANT":"absent"}'; fi
        shrink "$oathweave" IAM_BROWSER_CLIENT_POLICIES '{}' object 'if .["hivexui-magnus"] then .["hivexui-magnus"].permissions-=["magnus:terminal"] else . end';;
    esac
    route=''
    case "$product" in
      cindertrace) route=CINDERTRACE;; chattermost) route=CHATTERMOST;; magnus) route=MAGNUS;; magnus-gateway) route=MAGNUS_GATEWAY;;
      ardentstudio) route=ARDENTSTUDIO;; embermend) route=EMBERMEND;;
    esac
    if [[ -n "$route" && -n "$ingress" && -f "$ingress" ]]; then edit "$ingress" "$(jq -nc --arg label "$route" '{($label+"_ENDPOINT"):null,($label+"_TLS_NAME"):null}')"; fi
    # The Magnus host agent port goes with Magnus.
    listener="$config/ingress/native-listeners-magnus-agents.caddy"
    if [[ "$product" == magnus && -f "$listener" && ! -L "$listener" ]]; then
      keep_copy "$listener"; rm -f -- "$listener"; unrecord "$listener"; changed+=("${listener#"$config"/}")
    fi
    if [[ -n "$client" && -n "$runtime" && -f "$runtime" ]] && jq -e '.runtime==true' <<< "$request" >/dev/null; then
      keep_copy "$runtime"; runtime_entry "$runtime" "$product"
    fi
    # add refuses to start over on the configuration and data this removal keeps.
    if [[ ! -e "$state/kept.json" ]]; then
      jq -n --arg product "$product" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '{schema:1,product:$product,removedAt:$at,dataKept:true}' > "$state/kept.json.pending"
      chmod 600 "$state/kept.json.pending"; mv -T -- "$state/kept.json.pending" "$state/kept.json"
    fi
    jq -nc --arg product "$product" '{product:$product,configured:true,changed:$ARGS.positional}' --args "${changed[@]}"
    ;;
  remove-product-identity)
    placed oathweave || die 'Oathweave is not placed on this host'
    [[ -f "$compose" ]] && jq -e '.services.oathweave!=null' "$compose" >/dev/null || die 'Oathweave does not run on this host'
    # Hive's own console client only: public, with the description console-clients add and
    # Oathweave's seed give it, and this console's callback.
    identity=$(jq -c --argjson machine "$(machine_clients)" --arg callback "$(jq -er .origin <<< "$input")/auth/callback" \
      '{browserClients:(if .browserClient then [{id:.browserClient.id,description:("HiveXUI "+.browserClient.audience+" browser client"),callback:$callback}] else [] end),machineClients:$machine,permissions:(.permissions // [])}' <<< "$request")
    jq -e 'all(.browserClients[]; .id|test("^hivexui-[a-z][a-z0-9-]{0,47}$")) and all(.machineClients[]; test("^[a-z][a-z0-9-]{0,63}$")) and all(.permissions[]; test("^[a-z][a-z0-9-]*:[a-z][a-z0-9:-]*$"))' <<< "$identity" >/dev/null || die 'Invalid identity request'
    # shellcheck disable=SC2016
    code='import {prisma} from "/app/apps/iam-core/dist/db/client.js";
const request=JSON.parse(process.argv[1]);
const managed="Machine client managed by IAM_MACHINE_CLIENT_SECRETS";
const removedClients=[],keptClients=[];let droppedPermissions=[];
await prisma.$transaction(async(tx)=>{
 const remove=async(id,owned,why)=>{const client=await tx.client.findUnique({where:{id}});if(!client)return;
  if(!owned(client)){keptClients.push({id,reason:why});return;}
  if(await tx.serviceAccount.count({where:{clientId:id}})){keptClients.push({id,reason:"service accounts use it"});return;}
  await tx.client.delete({where:{id}});removedClients.push(id);};
 const callbacks=c=>{try{return JSON.parse(c.redirectUris)}catch{return []}};
 for(const b of request.browserClients)await remove(b.id,c=>c.clientType==="public"&&c.description===b.description&&callbacks(c).includes(b.callback),"it is not the console client Hive creates (public, described as \""+b.description+"\", with this console\u0027s callback)");
 for(const id of request.machineClients)await remove(id,c=>c.description===managed,"it is not managed by IAM_MACHINE_CLIENT_SECRETS");
 const role=await tx.role.findUnique({where:{name:"SUITE_ADMIN"}});
 if(role){const current=JSON.parse(role.permissions);droppedPermissions=current.filter(p=>request.permissions.includes(p));
  if(droppedPermissions.length)await tx.role.update({where:{id:role.id},data:{permissions:JSON.stringify(current.filter(p=>!request.permissions.includes(p)))}});}
});
console.log(JSON.stringify({removedClients,keptClients,droppedPermissions}));await prisma.$disconnect();process.exit(0);'
    docker compose -f "$compose" exec -T oathweave node --input-type=module -e "$code" "$identity" | grep '^{' | tail -1
    ;;
  remove-product-purge)
    [[ $(jq -r '.confirmed // ""' <<< "$request") == "$product" ]] || die 'The purge was not confirmed with the product name; nothing was deleted'
    if [[ -f "$compose" ]]; then
      for name in "${components[@]}"; do ! jq -e --arg name "$name" '.services[$name]!=null' "$compose" >/dev/null || die "$name still runs here; finish the removal first"; done
    fi
    deleted=()
    delete() { # PATH
      [[ -e "$1" || -L "$1" ]] || return 0
      [[ "$1" == "$directory/"* && "$1" != *'/../'* ]] || die "Refusing to delete $1"
      if [[ -d "$1" && ! -L "$1" ]]; then while IFS= read -r file; do unrecord "$file"; done < <(find "$1" -type f); else unrecord "$1"; fi
      rm -rf --one-file-system -- "$1"
      [[ ! -e "$1" ]] || die "$1 could not be deleted completely; review it"
      deleted+=("${1#"$directory"/}")
    }
    for name in "${components[@]}"; do
      delete "$directory/data/$name"; delete "$config/$name.env"; delete "$config/$name"
    done
    # The secrets, keys and certificates add generated, and those fresh setup generated for it.
    delete "$config/.additions/$product"
    while IFS= read -r name; do
      [[ -n "$name" ]] || continue
      delete "$config/.initializer/secrets/$name"
    done < <({ hive_full_secret_names "$product" 2>/dev/null || true
      case "$product" in cindertrace) printf 'security-id\n';; chattermost) printf 'chat-id\n';; magnus) printf 'magnus-id\nmagnus-hivemem-client\n';; esac; })
    for name in keys/"$product".pem certificates/"$product".pem "$product".csr "$product".extensions; do delete "$config/.initializer/$name"; done
    [[ "$product" != cindertrace ]] || delete "$config/.initializer/cindertrace-browser"
    # Their data is gone: a later add starts them at the release's formats.
    formats="$directory/data-formats.json"
    if [[ -f "$formats" && ! -L "$formats" ]] && jq -e --argjson names "$(jq -c .components <<< "$request")" 'any(keys[]; . as $key|$names|index($key))' "$formats" >/dev/null; then
      temporary=$(mktemp "$directory/.data-formats.XXXXXX")
      jq --argjson names "$(jq -c .components <<< "$request")" 'with_entries(select(.key as $key|$names|index($key)|not))' "$formats" > "$temporary"
      chown --reference="$formats" -- "$temporary"; chmod --reference="$formats" -- "$temporary"; sync -f "$temporary"; mv -T -- "$temporary" "$formats"
      deleted+=('data-formats.json entries')
    fi
    # The copies the removal kept for review hold the product's secrets (and their neighbours'):
    # they go with it. The backups stay.
    delete "$state"
    jq -nc --arg product "$product" '{product:$product,purged:true,deleted:$ARGS.positional}' --args "${deleted[@]}"
    ;;
  *) die 'Unknown remove action';;
esac
