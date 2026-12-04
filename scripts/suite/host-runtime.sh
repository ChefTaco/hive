#!/usr/bin/env bash
# Transported verbatim by the controller. Only JSON data crosses the SSH boundary.
set -Eeuo pipefail
umask 077
read -r input
directory=$(jq -er .directory <<< "$input")
installation=$(jq -er .installation <<< "$input")
host=$(jq -er .host <<< "$input")
action=$(jq -er .action <<< "$input")
plan=$(jq -er .plan <<< "$input")
version=$(jq -er .version <<< "$input")
archive=$(jq -r '.archive // empty' <<< "$input")
die() { printf 'Hive host: %s\n' "$*" >&2; exit 1; }
# As root on an installation an ordinary account owns, leave what this action wrote to it.
trap 'if declare -F restore_installation_owner >/dev/null; then restore_installation_owner; fi' EXIT
digest() { sha256sum -- "$1" | cut -d ' ' -f1; }
# Every file's SHA-256, as "HASH  ./PATH" records in sorted path order. Files are hashed in
# parallel, since a datastore's preallocated sparse files can reach many times its real size.
# Each parallel job writes its own file: concurrent writers to one pipe can interleave.
tree_lines() {
  local line path work status=0
  local -A sums=()
  work=$(mktemp -d)
  (cd "$1" && find . -type f -print0 | xargs -0 -r -P "$(nproc)" -n 64 sh -c 'sha256sum --zero -- "$@" > "$(mktemp "$0/sums.XXXXXX")"' "$work") || status=1
  if ((status == 0)); then
    while IFS= read -r -d '' line; do sums[${line:66}]=${line:0:64}; done < <(find "$work" -type f -name 'sums.*' -exec cat -- {} +)
  fi
  rm -rf -- "$work"
  ((status == 0)) || return 1
  while IFS= read -r -d '' path; do printf '%s  %s\0' "${sums[$path]:?}" "$path"; done < <(cd "$1" && find . -type f -print0 | sort -z)
}
tree_digest() { tree_lines "$1" | sha256sum | cut -d ' ' -f1; }
recovery_image='ghcr.io/cheftaco/hive-node-runtime:26.13.1-2@sha256:af8ed6db09326ad4126e3df777c35b528c916ba1b1c1c7cdeed79fb3f7de39df'
atomic_json() {
  jq . > "$1.tmp" || return 1
  chmod 600 "$1.tmp" || return 1
  sync -f "$1.tmp" || return 1
  mv -T -- "$1.tmp" "$1" || return 1
  sync -f "$(dirname -- "$1")"
}
prepare_data_directories() {
  local candidate=$1 service uid gid path
    while read -r service uid gid; do
      path="$directory/data/$service"
      [[ ! -L "$path" ]] || die 'Data directory cannot be a symlink'
      if [[ -d "$path" ]]; then
        [[ $(stat -c %u "$path") == "$uid" && $(stat -c %g "$path") == "$gid" ]] || die 'Data ownership differs'
      else install -d -m 700 -o "$uid" -g "$gid" "$path" || die 'Data directory could not be prepared'; fi
      # The approved host-key store. The gateway refuses every connection without this private directory.
      if [[ "$service" == magnus-gateway && ! -d "$path/known-hosts" ]]; then install -d -m 700 -o "$uid" -g "$gid" "$path/known-hosts" || die 'Gateway trust directory could not be prepared'; fi
    done < <(jq -r '.services|to_entries[]|select(any(.value.volumes[]?; .target=="/data"))|[.key,(.value.user|split(":")[])]|@tsv' "$candidate")
}
save_release_artifacts() {
  local candidate=$1 file source
    install -d -m 700 "$directory/releases/$version"
    for file in manifest signature trust; do
      case "$file" in manifest) source="manifest.$plan.json";; signature) source="signature.$plan";; trust) source="trust.$plan.pub";; esac
      cp -- "$directory/$source" "$directory/releases/$version/$file"
    done
    cp -- "$candidate" "$directory/releases/$version/compose.json"
    cp -- "$directory/controller.$plan.tar.gz" "$directory/releases/$version/controller.tar.gz"
    cp -- "$directory/deployment-inputs.$plan.json" "$directory/releases/$version/configuration-inputs.json"
}
compose() { docker compose -f "$directory/compose.json" "$@"; }
# A release that adds the mandatory Hive Registry to an existing installation starts it
# empty. That is a new store, not a migration of existing data.
registry_is_new() { [[ "$1" == hive-registry && "$2" == unversioned ]]; }
# A component this change adds to an existing deployment: no storage format recorded, not in the
# active Compose definition, and no data. A store that does not exist yet has nothing to migrate,
# so it starts at the release's format, as on a fresh install. Data without a recorded format is
# a real transition, and that is never skipped. $3 is the installation tree (a rehearsal's copy).
component_is_new() {
  local component=$1 current=$2 tree=${3:-$directory} data
  [[ "$current" == unversioned && -f "$tree/compose.json" ]] || return 1
  ! jq -e --arg name "$component" '.services[$name]!=null' "$tree/compose.json" >/dev/null || return 1
  data="$tree/data/$component"
  [[ ! -e "$data" && ! -L "$data" ]] || [[ -d "$data" && ! -L "$data" && -z $(find "$data" -mindepth 1 -print -quit) ]]
}
# GNU version sorting puts a stable version before its suffixed candidates.
# Preserve the existing ordering otherwise, but allow a candidate to promote to stable.
upgrade_version_allowed() {
  local from=$1 to=$2
  if [[ "${from%%-*}" == "${to%%-*}" && "$from" != "$to" ]]; then
    [[ "$to" == *-* ]] || return 0
    [[ "$from" == *-* ]] || return 1
  fi
  [[ $(printf '%s\n%s\n' "$from" "$to" | sort -V | tail -1) == "$to" ]]
}
# A product's own storage migration may need the private datastores its manifest entry requires
# (Oathweave's migrate reaches its Redis): start them, run the migration without its other
# dependencies, then stop them again, as before the migration.
product_migration() { # COMPOSE MANIFEST COMPONENT ARGUMENTS...
  local file=$1 manifest=$2 component=$3 status=0
  local -a stores
  shift 3
  mapfile -t stores < <(jq -r --arg name "$component" '.components as $c | ($c[$name].requiresLocal // [])[] | select($c[.].kind=="datastore")' "$manifest")
  if ((${#stores[@]})); then docker compose -f "$file" up -d --wait --wait-timeout 180 "${stores[@]}" < /dev/null || return 1; fi
  docker compose -f "$file" run --no-deps --rm -T "$component" "$@" < /dev/null || status=$?
  if ((${#stores[@]})); then docker compose -f "$file" stop --timeout 45 "${stores[@]}" < /dev/null || status=1; fi
  return "$status"
}
recorded_format() { jq -r --arg name "$2" '.[$name] // "unversioned"' "$1/data-formats.json" 2>/dev/null || printf 'unversioned\n'; }
[[ "$directory" =~ ^/[A-Za-z0-9_./-]+$ && "$directory" != *'/../'* && "$directory" != */.. && ${#directory} -gt 4 ]] || die 'Invalid installation path'
[[ "$installation" =~ ^[a-z][a-z0-9-]{0,47}$ && "$host" =~ ^[a-z][a-z0-9-]{0,47}$ && "$plan" =~ ^[a-f0-9]{64}$ ]] || die 'Invalid installation identity'
[[ ! -L "$directory" ]] || die 'Installation root cannot be a symlink'
# Legacy draft inference resources are never taken into lifecycle custody. This
# guard is read-only and runs before creating receipts, stopping or archiving.
if [[ -f "$directory/compose.json" ]] && jq -e '.services|to_entries|any(.[]; (.key+" "+(.value.image // ""))|test("(^inference-|(^|[/ :_-])(ollama|llama[.-]?cpp|vllm)([/ :@_-]|$))";"i"))' "$directory/compose.json" >/dev/null; then
  die 'Obsolete managed-inference Compose project: preserve all existing services, volumes and model files. Separate inference into operator-owned external services and review the suite resource inventory before retrying; no host changes were made.'
fi
if [[ -d "$directory/data" ]] && [[ -n $(find "$directory/data" -mindepth 1 -maxdepth 1 -name 'inference-*' -print -quit) ]]; then
  die 'Obsolete managed-inference data: keep existing model files in place. Review their external ownership and prepare a suite-only data directory before running lifecycle or rehearsal commands; no model files were changed.'
fi
if [[ -d "$directory/data" ]] && [[ -n $(find "$directory/data" -type f \( -iname '*.gguf' -o -iname '*.ggml' -o -iname '*.safetensors' -o -iname '*.pt' -o -iname '*.pth' \) -print -quit) ]]; then
  die 'Obsolete managed-inference model assets: preserve existing files in place and prepare a reviewed suite-only data inventory. Hive will not adopt or archive model weights; no host changes were made.'
fi
if [[ "$action" == prepare ]]; then
  install -d -m 700 "$directory" "$directory/releases" "$directory/data" "$directory/config" "$directory/backups" "$directory/rehearsals"
fi
[[ -d "$directory" && ! -L "$directory/controller.lock" ]] || die 'Installation is not initialized'
exec 9>"$directory/controller.lock"
flock -n 9 || die 'Another controller holds this host'
if [[ -e "$directory/installation.json" ]]; then
  jq -e --arg id "$installation" --arg host "$host" '.installation==$id and .host==$host' "$directory/installation.json" >/dev/null || die 'Installation or host ownership differs'
elif [[ "$action" == prepare ]]; then
  [[ ! -e "$directory/compose.json" || $(jq -r .operation <<< "$input") == adopt ]] || die 'Existing Compose requires explicit adoption'
  jq -n --arg id "$installation" --arg host "$host" --arg uuid "$(openssl rand -hex 24)" \
    '{schema:1,installation:$id,host:$host,uuid:$uuid}' | atomic_json "$directory/installation.json"
elif [[ "$action" != adopt-check ]]; then die 'Installation ownership record is missing'; fi
identity=$(jq -er .uuid "$directory/installation.json" 2>/dev/null || true)
transaction="$directory/transaction.json"
phase() { jq -r '.phase // "none"' "$transaction" 2>/dev/null || printf 'none\n'; }
# A complete transaction, or one aborted before it changed anything, lets the next plan start.
closed() { [[ $(phase) == complete || $(phase) == aborted ]]; }
record() {
  local taken=null
  # The pre-change archive an open transaction of this plan took stays named through its phases,
  # so that a rerun after a hold continues from it (transaction-archive) instead of archiving what
  # the first attempt already changed.
  if [[ -f "$transaction" ]] && ! closed; then
    taken=$(jq -c --arg plan "$plan" 'if .plan==$plan and (.archive|type)=="string" then .archive else null end' "$transaction" 2>/dev/null) || taken=null
  fi
  jq -n --arg plan "$plan" --arg phase "$1" --arg version "$version" --arg operation "$(jq -r '.operation' <<< "$input")" --argjson archive "${taken:-null}" \
    '{schema:1,plan:$plan,phase:$phase,version:$version,operation:$operation}+(if $archive then {archive:$archive} else {} end)' | atomic_json "$transaction"
}
# What a plan leaves on this host that an abort must not close over: its data initialization
# receipt, its staged native agent files and an activation receipt. Plans are content digests, so a
# repeated install of the same file and release (after uninstall, say) has the plan of the install
# before it, whose files are still here. A new transaction records the ones that already exist,
# with their digests, and its abort tells those, unchanged, from what it wrote itself.
plan_evidence() {
  local file
  {
    [[ ! -f "$directory/bootstrap.$plan.json" || -L "$directory/bootstrap.$plan.json" ]] || printf 'bootstrap.%s.json\n' "$plan"
    find "$directory/agents" -mindepth 2 -maxdepth 2 -type f \( -name "candidate.$plan.json" -o -name "run.$plan*" -o -name "preflight.$plan.log" \) -printf 'agents/%P\n' 2>/dev/null || true
    if [[ -f "$directory/receipt.json" && ! -L "$directory/receipt.json" && $(jq -r .plan "$directory/receipt.json" 2>/dev/null) == "$plan" ]]; then printf 'receipt.json\n'; fi
  } | LC_ALL=C sort | while IFS= read -r file; do
    jq -nc --arg path "$file" --arg sha "$(digest "$directory/$file")" '{path:$path,sha256:$sha}'
  done | jq -sc .
}
# True when RELATIVE_PATH was on this host, unchanged, before the open transaction began.
plan_evidence_earlier() {
  [[ -f "$directory/$1" && ! -L "$directory/$1" ]] || return 1
  jq -e --arg path "$1" --arg sha "$(digest "$directory/$1")" '(.earlierPlanFiles // []) | any(.path==$path and .sha256==$sha)' "$transaction" >/dev/null 2>&1
}
assert_transaction() {
  jq -e --arg plan "$plan" --arg operation "$(jq -r .operation <<< "$input")" '.plan==$plan and .operation==$operation' "$transaction" >/dev/null || die 'A different transaction requires recovery'
}
assert_stopped() {
  [[ -z $(compose ps --status running -q) ]] || die 'All installation containers must be stopped'
}
verify_archive() {
  [[ "$archive" =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]{0,95}$ ]] || die 'Archive must be a backup ID from this installation'
  backup="$directory/backups/$archive"
  [[ -d "$backup" && ! -L "$backup" && ! -L "$backup/state.tar.gz" && ! -L "$backup/receipt.json" ]] || die 'Backup is missing'
  jq -e --arg uuid "$identity" --arg id "$installation" --arg host "$host" \
    '.uuid==$uuid and .installation==$id and .host==$host and .verified==true' "$backup/receipt.json" >/dev/null || die 'Backup belongs to another installation or is unverified'
  [[ $(digest "$backup/state.tar.gz") == "$(jq -er .sha256 "$backup/receipt.json")" ]] || die 'Backup checksum differs'
  tar -xOzf "$backup/state.tar.gz" compose.json | jq -e '.services|to_entries|all(.[]; ((.key+" "+(.value.image // ""))|test("(^inference-|(^|[/ :_-])(ollama|llama[.-]?cpp|vllm)([/ :@_-]|$))";"i")|not))' >/dev/null || die 'Obsolete managed-inference archive: retain the original archive and prepare a reviewed suite-only recovery export; external model resources must not be restored or launched by Hive'
  # Archives are produced without symlinks, hard links or special files. Reject any
  # such member before extraction, including an otherwise correctly checksummed upload.
  tar -tvzf "$backup/state.tar.gz" | awk 'substr($0,1,1)!="-" && substr($0,1,1)!="d" {bad=1} END {exit bad}' || die 'Unsafe archive member type'
  if tar -tzf "$backup/state.tar.gz" | awk 'tolower($0) ~ /\.(gguf|ggml|safetensors|pt|pth)$/ {found=1} END {exit !found}'; then
    die 'Obsolete managed-inference archive: preserve the original archive and prepare a reviewed suite-only recovery export without model assets; Hive will not extract or store model weights'
  fi
  while IFS= read -r member; do
    [[ "$member" =~ ^(data|config|releases|agents|agent-profiles|native-profiles)(/|$)|^(compose.json|receipt.json|installation.json|data-formats.json)$ ]] || die 'Unexpected archive member'
    [[ "$member" != /* && "$member" != *'..'* && "$member" != *\\* ]] || die 'Unsafe archive path'
  done < <(tar -tzf "$backup/state.tar.gz")
}
check_reconciliation() {
  jq -e --arg host "$host" --arg uuid "$identity" --arg sha "$(digest "$backup/state.tar.gz")" \
    '.hosts[$host] | .installationUUID==$uuid and .archiveSHA256==$sha and .subsequentWritesReconciled==true and (.currentDataSHA256|test("^[a-f0-9]{64}$"))' \
    "$directory/reconciliation.$plan.json" >/dev/null || die 'Restore requires installation-bound write reconciliation'
}
# A native bundle is verified offline by its owning product before a rehearsal can
# start any restored service. Old archives have no native bundle and keep working.
verify_native_archive() (
  local target="$directory/native-check.$plan" result
  if ! tar -tzf "$backup/state.tar.gz" | awk '$0 ~ /^native-profiles\// {found=1} END {exit !found}'; then return 0; fi
  declare -F native_backup_verify >/dev/null || die 'This archive requires native profile recovery support'
  [[ ! -e "$target" && ! -L "$target" ]] || die 'An interrupted native archive check needs inspection'
  install -d -m 700 "$target"
  trap 'rm -rf -- "$target"' EXIT
  tar -xzf "$backup/state.tar.gz" -C "$target" --same-owner --same-permissions --wildcards 'native-profiles/*'
  result=$(native_backup_verify "$target/native-profiles") || die 'Native profile archive verification failed'
  if [[ "$action" == restore-check ]]; then
    jq -e --arg host "$host" --arg manifest "$(jq -er .manifestSHA256 <<< "$result")" '
      .hosts[$host].nativeProfiles | .archiveManifestSHA256==$manifest and
      (.currentInventorySHA256|type=="string" and test("^[a-f0-9]{64}$"))
    ' "$directory/reconciliation.$plan.json" >/dev/null || die 'Restore requires native profile inventory reconciliation for this exact bundle'
  fi
  rm -rf -- "$target"
  printf '%s\n' "$result"
)
# Rehearsal resources are disposable; their bind-mounted files and evidence are retained.
hive_release_rehearsal_resources() (
  local restored=$1 name spec result backup_receipt archive_sha running path diagnostics
  name=${restored##*/}; spec="$restored/isolated.json"; result="$restored/result.json"
  backup_receipt="$directory/backups/$name/receipt.json"
  [[ "$name" =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]{0,95}$ && "$restored" == "$directory/rehearsals/$name" ]] || return 1
  for path in "$restored" "$spec" "$result" "$backup_receipt" "$directory/backups/$name/state.tar.gz"; do
    [[ -e "$path" && ! -L "$path" ]] || return 1
  done
  jq -e --arg uuid "$identity" --arg id "$installation" --arg host "$host" \
    '.uuid==$uuid and .installation==$id and .host==$host and .verified==true' "$backup_receipt" >/dev/null || return 1
  archive_sha=$(digest "$directory/backups/$name/state.tar.gz") || return 1
  jq -e --arg sha "$archive_sha" '.sha256==$sha' "$backup_receipt" >/dev/null || return 1
  jq -e --arg uuid "$identity" --arg sha "$archive_sha" \
    '.schema==1 and .installationUUID==$uuid and .archiveSHA256==$sha and .isolated==true and .portsPublished==false and
     (.result=="passed" or .result=="failed") and (.candidatePlan|test("^[a-f0-9]{64}$"))' "$result" >/dev/null || return 1
  jq -e --arg name "rehearsal-$installation-$host-$name" --arg base "$restored/" '
    .name==$name and .include==null and (.services|type=="object" and length>0) and
    (.services|all(.ports==null and .network_mode==null and .external_links==null and .links==null and .container_name==null and .extends==null and
      .environment.HIVE_REHEARSAL=="true" and
      all(.volumes[]?; .type=="bind" and (.source|startswith($base) and (split("/")|index("..")==null))) and
      all(.env_file[]?; type=="string" and startswith($base) and (split("/")|index("..")==null)))) and
    ((.volumes // {})|length==0) and (.networks|type=="object" and length>0 and
      all((keys|sort)==["driver","internal"] and .internal==true and .driver=="bridge"))' "$spec" >/dev/null || return 1
  [[ ! -L "$restored/resources-released.json" && ! -L "$restored/resources-released.json.tmp" ]] || return 1
  if [[ -f "$restored/resources-released.json" && ! -L "$restored/resources-released.json" ]]; then
    jq -e --arg sha "$archive_sha" --arg uuid "$identity" --arg spec "$(digest "$spec")" \
      '.archiveSHA256==$sha and .installationUUID==$uuid and .composeSHA256==$spec and .resourcesReleased==true' \
      "$restored/resources-released.json" >/dev/null || return 1
    return 0
  fi
  running=$(docker compose -f "$spec" ps --status running -q) || return 1
  [[ -z "$running" ]] || return 1
  # Preserve diagnostics before removing stopped containers. Never remove volumes, images or files.
  diagnostics=$(mktemp -d "$restored/resource-evidence.XXXXXX") || return 1
  docker compose -f "$spec" logs --no-color > "$diagnostics/container-output.log" 2>&1 || return 1
  docker compose -f "$spec" ps --all --format json > "$diagnostics/container-state.json" || return 1
  docker compose -f "$spec" down --timeout 45 > "$diagnostics/resource-cleanup.log" 2>&1 || return 1
  jq -n --arg sha "$archive_sha" --arg uuid "$identity" --arg spec "$(digest "$spec")" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg evidence "${diagnostics##*/}" \
    '{schema:1,installationUUID:$uuid,archiveSHA256:$sha,composeSHA256:$spec,resourcesReleased:true,releasedAt:$at,evidenceDirectory:$evidence}' |
    atomic_json "$restored/resources-released.json" || return 1
)
hive_cleanup_completed_rehearsals() {
  local restored
  for restored in "$directory/rehearsals/"*; do
    [[ -d "$restored" && ! -L "$restored" && -f "$restored/result.json" && ! -L "$restored/result.json" ]] || continue
    hive_release_rehearsal_resources "$restored" || die 'Completed rehearsal resources could not be released; preserved evidence requires review before another upgrade'
  done
}
hive_archive_rehearsal_attempt() {
  local restored=$1 history saved name=${1##*/}
  hive_release_rehearsal_resources "$restored" || return 1
  history="$directory/rehearsal-history/$name"
  [[ ! -L "$directory/rehearsal-history" && ! -L "$history" ]] || return 1
  install -d -m 700 "$history" || return 1
  saved=$(mktemp -d "$history/attempt.XXXXXX") || return 1
  # Retry only on a fresh copy of the immutable archive; never replay writes in an old test store.
  mv -T -- "$restored" "$saved" || return 1
}
# End rehearsal resources.
# A newer signed upgrade may replace a failed isolated rehearsal only when the
# original live state is still exactly its verified pre-upgrade archive. Never
# infer completion of a claimed/live migration or take custody of staged agents.
hive_unchanged_failed_rehearsal() (
  local previous restored archive backup file mode owner size day clock member metadata
  local -a expected_paths=()
  [[ $(jq -r .operation <<< "$input") == upgrade && $(phase) == recovery-required ]] || return 1
  jq -e '.operation=="upgrade" and (.plan|test("^[a-f0-9]{64}$"))' "$transaction" >/dev/null || return 1
  previous=$(jq -r .plan "$transaction")
  [[ "$previous" != "$plan" ]] || return 1
  [[ ! -e "$directory/schema-upgrade.$previous.json" && ! -L "$directory/schema-upgrade.$previous.json" ]] || return 1
  upgrade_version_allowed "$(jq -r .version "$transaction")" "$version" || return 1
  assert_stopped || return 1
  [[ -z $(find "$directory/agents" "$directory/agent-profiles" -type f -print -quit 2>/dev/null) ]] || return 1
  for restored in "$directory/rehearsals/"*; do
    [[ -d "$restored" && ! -L "$restored" && -f "$restored/result.json" && ! -L "$restored/result.json" ]] || continue
    archive=${restored##*/}
    backup="$directory/backups/$archive"
    [[ -f "$backup/receipt.json" && ! -L "$backup/receipt.json" ]] || continue
    jq -e --arg plan "$previous" --arg uuid "$identity" --arg sha "$(jq -r .sha256 "$backup/receipt.json")" \
      '.schema==1 and .result=="failed" and .isolated==true and .portsPublished==false and .candidatePlan==$plan and .installationUUID==$uuid and .archiveSHA256==$sha' "$restored/result.json" >/dev/null || continue
    verify_archive || return 1
    [[ $(tree_digest "$directory/data") == "$(jq -er .dataSHA256 "$backup/receipt.json")" && $(tree_digest "$directory/config") == "$(jq -er .configSHA256 "$backup/receipt.json")" ]] || return 1
    for file in compose.json receipt.json data-formats.json; do
      [[ -f "$directory/$file" && ! -L "$directory/$file" ]] || return 1
      [[ $(digest "$directory/$file") == "$(tar -xOzf "$backup/state.tar.gz" "$file" | sha256sum | cut -d ' ' -f1)" ]] || return 1
    done
    # Compare archive modes/owners as well as bytes, allowing harmless rewrites
    # of identical protected configuration without trusting modification times.
    metadata=$(tar --numeric-owner -tvzf "$backup/state.tar.gz") || return 1
    while read -r mode owner size day clock member; do
      [[ "$member" != agents* && "$member" != agent-profiles* ]] || return 1
      [[ $(stat -c '%A %u/%g' -- "$directory/$member") == "$mode $owner" ]] || return 1
      case ${member%/} in data|data/*|config|config/*) expected_paths+=("${member%/}");; esac
    done <<< "$metadata"
    cmp -s <(printf '%s\0' "${expected_paths[@]}" | sort -z) <(cd "$directory" && find data config -print0 | sort -z) || return 1
    jq -n --arg previous "$previous" --arg next "$plan" --arg archive "$archive" --arg sha "$(digest "$backup/state.tar.gz")" \
      '{schema:1,previousPlan:$previous,nextPlan:$next,archive:$archive,archiveSHA256:$sha,liveStateUnchanged:true,failedIsolatedRehearsal:true}'
    return 0
  done
  return 1
)
RESTORE_RECOVERY_MODE=''
case "$action" in
  restore-recovery-check)
    (restore_recovery_preflight "$(jq -ce .nativeRecovery <<< "$input")") || die 'Restore continuation preflight refused; original state remains held'
    printf '{"verified":true,"prePromotion":true}\n'; exit 0;;
  restore-recovery-apply)
    restore_recovery_apply "$(jq -ce .nativeRecovery <<< "$input")" || die 'Restore continuation refused; retain its protected evidence'
    RESTORE_RECOVERY_MODE=apply; action=restore; input=$(jq -c '.action="restore"' <<< "$input");;
  restore-recovery-resume)
    restore_recovery_resume "$(jq -ce .nativeRecovery <<< "$input")" || die 'Restore continuation activation refused; retain its protected evidence'
    RESTORE_RECOVERY_MODE=resume; action=resume-current; input=$(jq -c '.action="resume-current"' <<< "$input");;
esac
case "$action" in
  adapters-preflight) assert_transaction; adapter_preflight;;
  adapters-stage) assert_transaction; adapter_stage_agents;;
  adapters-accept) assert_transaction; adapter_inference_probe; adapter_register_inference; adapter_agents_service start; adapter_accept_agents;;
  agents-accept)
    [[ $(jq -er .digest "$directory/receipt.json") == "$(jq -er .digest <<< "$input")" ]] || die 'Native acceptance requires the active signed release manifest'
    adapter_accept_agents true;;
  prepare)
    if [[ -f "$transaction" ]] && ! closed; then
      if [[ $(jq -r .operation <<< "$input") == restore ]]; then
        # Restore is the way back from a held upgrade. Its preview (--prepare-reconciliation) only
        # holds services and prints the approval template, so it needs no approval yet; the
        # restore itself checks the reviewed reconciliation here and again before replacing data.
        verify_archive
        [[ $(jq -r '.prepareReconciliation==true' <<< "$input") == true ]] || check_reconciliation
        cp -- "$transaction" "$directory/recovery-transaction.$(date -u +%Y%m%d%H%M%S).json"
        record prepared
      elif recovery_proof=$(hive_unchanged_failed_rehearsal); then
        previous_plan=$(jq -er .previousPlan <<< "$recovery_proof")
        previous_record="$directory/recovery-transaction.$previous_plan.json"
        [[ ! -L "$previous_record" ]] || die 'Previous recovery record cannot be a symlink'
        if [[ -e "$previous_record" ]]; then
          cmp -s -- "$transaction" "$previous_record" || die 'Previous recovery record differs'
        else cp -p -- "$transaction" "$previous_record" || die 'Previous recovery transaction could not be retained'; fi
        atomic_json "$directory/recovery-supersession.$plan.json" <<< "$recovery_proof" || die 'Recovery handoff proof could not be recorded'
        record prepared
        printf 'Hive host: unchanged live stores verified; retained failed rehearsal and continuing the newer signed upgrade\n'
      else assert_transaction; fi
    fi
    if [[ -f "$directory/receipt.json" && $(jq -r .version "$directory/receipt.json") != "$version" ]]; then
      [[ $(jq -r .operation <<< "$input") =~ ^(upgrade|rollback|restore|rehearse)$ ]] || die 'Use upgrade or rollback for a different release'
    fi
    if [[ ! -f "$transaction" ]] || closed; then
      earlier=$(plan_evidence)
      record prepared
      jq --argjson earlier "$earlier" '.earlierPlanFiles=$earlier' "$transaction" | atomic_json "$transaction"
    fi
    ;;
  transaction-archive)
    # The pre-change archive the open transaction of this plan and operation took, if any.
    if [[ -f "$transaction" ]] && ! closed && jq -e --arg plan "$plan" --arg operation "$(jq -r .operation <<< "$input")" '.plan==$plan and .operation==$operation' "$transaction" >/dev/null 2>&1; then
      jq -r '.archive // empty' "$transaction"
    fi
    ;;
  compatibility)
    assert_transaction
    [[ $(phase) != migration-started ]] || die 'A previous migration needs recovery'
    operation=$(jq -r .operation <<< "$input")
    if [[ -f "$directory/receipt.json" ]]; then
      previous=$(jq -r .version "$directory/receipt.json")
      if [[ "$previous" == "$version" ]]; then
        [[ $(jq -r .digest "$directory/receipt.json") == "$(jq -r .digest <<< "$input")" ]] || die 'Published release bytes changed'
      elif [[ "$operation" == upgrade ]]; then
        upgrade_version_allowed "$previous" "$version" || die 'Use rollback for an older version'
      fi
    fi
    while IFS= read -r component; do
      current=$(jq -r --arg name "$component" '.[$name] // "unversioned"' "$directory/data-formats.json" 2>/dev/null || printf 'unversioned\n')
      target=$(jq -r --arg name "$component" '.components[$name].storageFormat // "unversioned"' "$directory/manifest.$plan.json")
      if [[ "$operation" == install && ! -f "$directory/receipt.json" ]]; then continue; fi
      # Adoption verifies the exact running images, so their data is this release's format.
      if [[ "$operation" == adopt && ! -f "$directory/receipt.json" ]]; then continue; fi
      if registry_is_new "$component" "$current"; then continue; fi
      if component_is_new "$component" "$current"; then continue; fi
      if [[ "$current" != "$target" ]]; then
        if [[ "$operation" == rollback ]]; then
          jq -e --arg name "$component" --arg current "$current" '.components[$name].readableFormats | index($current)!=null' "$directory/manifest.$plan.json" >/dev/null || die 'Binary rollback cannot read the current storage format; use rehearsed restore'
        else
          [[ $(jq -r .allowMigrations <<< "$input") == true ]] || die 'Storage transition needs --allow-migrations'
          jq -e --arg name "$component" --arg current "$current" '.components[$name].migration | .from==$current and (.command|type=="array" and length>0 and all(.[];type=="string"))' "$directory/manifest.$plan.json" >/dev/null || die 'No exact migration from the current storage format'
        fi
      fi
    done < <(jq -r '.services|keys[]' "$directory/candidate.$plan.json")
    if [[ "$operation" == upgrade && $(jq -r .allowMigrations <<< "$input") != true ]]; then
      hive_schema_upgrade_preflight "$directory/candidate.$plan.json" "$directory/manifest.$plan.json"
    fi
    if [[ "$operation" == upgrade || "$operation" == rollback ]] && declare -F hive_env_preflight >/dev/null; then hive_env_preflight "$directory/candidate.$plan.json"; fi
    if [[ "$operation" == upgrade || "$operation" == rollback ]] && declare -F hive_magnus_upgrade_preflight >/dev/null; then hive_magnus_upgrade_preflight "$directory/candidate.$plan.json"; fi
    if [[ "$operation" == rollback ]] && declare -F hive_embermend_grant_rollback_check >/dev/null; then hive_embermend_grant_rollback_check "$directory/candidate.$plan.json"; fi
    ;;
  stage)
    assert_transaction
    candidate="$directory/candidate.$plan.json"
    [[ $(digest "$directory/manifest.$plan.json") == "$(jq -er .digest <<< "$input")" ]] || die 'Release digest differs'
    openssl pkeyutl -verify -pubin -inkey "$directory/trust.$plan.pub" -rawin -in "$directory/manifest.$plan.json" -sigfile "$directory/signature.$plan" >/dev/null 2>&1 || die 'Release signature differs'
    [[ $(digest "$directory/controller.$plan.tar.gz") == "$(jq -er .controllerArchiveSHA256 <<< "$input")" ]] || die 'Controller recovery artifact digest differs'
    hive_cleanup_completed_rehearsals
    docker compose -f "$candidate" config --quiet
    while IFS= read -r path; do
      [[ "$path" == "$directory/config/"* && -f "$path" && ! -L "$path" ]] || die 'Environment files must be regular files in the protected config directory'
      permissions=$(stat -c %a "$path")
      (( (8#$permissions & 077) == 0 )) || die 'Environment files must be owner-only'
    done < <(jq -r '.services[].env_file[]? | if type=="string" then . else .path end' "$candidate")
    while IFS= read -r path; do
      [[ "$path" == "$directory/config/"* && -d "$path" && ! -L "$path" ]] || die 'Configuration mounts must be owned config directories'
      [[ -z $(find "$path" -type l -print -quit) ]] || die 'Configuration cannot contain symlinks'
    done < <(jq -r '.services[].volumes[]? | select(.target=="/config") | .source' "$candidate")
    while IFS= read -r path; do
      [[ "$path" == "$directory/config/"* && -f "$path" && ! -L "$path" ]] || die 'Static runtime must be a regular public configuration file in the installation config tree'
      hive_check_public_runtime "$path" || die 'Public static runtime contains unsupported fields, credentials or incomplete product identity configuration'
    done < <(jq -r '.services[].volumes[]? | select(.target=="/usr/share/nginx/html/runtime.json") | .source' "$candidate")
    pin_deployment_inputs "$candidate"
    docker compose -f "$candidate" pull --quiet
    if [[ $(jq -r .operation <<< "$input") == install && $(jq -r '.bootstrap!=null' <<< "$input") == true ]]; then
      while IFS= read -r image; do docker pull --quiet "$image" >/dev/null; done < <(jq -r --slurpfile candidate "$candidate" '.components|to_entries[]|select(.value.initialization!=null and $candidate[0].services[.key]!=null)|.value.initialization.image' "$directory/manifest.$plan.json")
    fi
    docker pull --quiet "$recovery_image" >/dev/null
    ;;
  quiesce)
    assert_transaction
    [[ $(phase) != migration-started ]] || die 'An uncertain migration requires recovery'
    adapter_agents_service stop
    if [[ -f "$directory/compose.json" ]]; then compose stop --timeout 45; assert_stopped; fi
    record quiesced
    ;;
  native-backup-begin)
    assert_transaction
    if [[ $(jq -r .operation <<< "$input") == restore ]] && tar -tzf "$directory/backups/$archive/state.tar.gz" | awk '$0 ~ /^native-profiles\// {found=1} END {exit !found}'; then
      native_backup_begin true
    else native_backup_begin; fi
    # A stopped backup cannot call its coordinator after Magnus stops. Capture
    # and verify the frozen native bundle now; the backup action only archives it.
    if [[ $(jq -r .operation <<< "$input") != restore ]]; then
      native_capture="$directory/native-capture.$plan.$archive"
      [[ ! -L "$native_capture" ]] || die 'Native capture staging cannot be a symlink'
      install -d -m 700 "$native_capture"
      native_backup_capture "$native_capture/native-profiles"
    fi
    ;;
  native-backup-recover)
    native_backup_recover "$(jq -ce '.nativeRecovery|select(type=="object")' <<< "$input")"
    ;;
  backup)
    assert_transaction
    assert_stopped
    [[ "$archive" =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]{0,95}$ ]] || die 'A backup ID is required'
    backup="$directory/backups/$archive"
    if [[ -e "$backup" ]]; then verify_archive; exit 0; fi
    # This transaction already took this archive: retaking it now would archive what the first
    # attempt changed since, beside the earlier release.
    if jq -e --arg plan "$plan" --arg archive "$archive" '.plan==$plan and .archive==$archive' "$transaction" >/dev/null 2>&1; then
      die "The pre-change backup $archive that this transaction took is missing from $directory/backups. Restore it there (backups import), or review the held change before starting another; it is not taken again from the changed state"
    fi
    adapter_snapshot_profiles
    native_capture="$directory/native-capture.$plan.$archive"
    native_members=()
    if declare -F native_backup_capture >/dev/null; then
      [[ ! -L "$native_capture" ]] || die 'Native capture staging cannot be a symlink'
      install -d -m 700 "$native_capture"
      native_backup_capture "$native_capture/native-profiles"
      [[ ! -d "$native_capture/native-profiles" ]] || native_members=(-C "$native_capture" native-profiles)
    fi
    [[ -z $(find "$directory/data" "$directory/config" "$directory/releases" ! -type f ! -type d -print -quit) ]] || die 'Backup tree contains unsupported links or special files'
    install -d -m 700 "$backup"
    members=(data config releases compose.json receipt.json installation.json)
    [[ ! -d "$directory/agents" ]] || members+=(agents)
    [[ ! -d "$directory/agent-profiles" ]] || members+=(agent-profiles)
    [[ ! -f "$directory/data-formats.json" ]] || members+=(data-formats.json)
    # Preserve sparse datastore/WAL extents; expanding them during recovery can
    # consume far more disk than the live store or its compressed archive.
    tar --sparse --hard-dereference -czf "$backup/state.tar.gz.partial" -C "$directory" "${members[@]}" "${native_members[@]}"
    gzip -t "$backup/state.tar.gz.partial"
    mv "$backup/state.tar.gz.partial" "$backup/state.tar.gz"
    native_coverage=null
    if declare -F native_backup_coverage >/dev/null; then native_coverage=$(native_backup_coverage) || die 'Native profile coverage could not be established'; fi
    jq -n --arg uuid "$identity" --arg id "$installation" --arg host "$host" --arg sha "$(digest "$backup/state.tar.gz")" \
      --arg dataSHA "$(tree_digest "$directory/data")" --arg configSHA "$(tree_digest "$directory/config")" --argjson native "$native_coverage" \
      --slurpfile release "$directory/receipt.json" '{schema:1,uuid:$uuid,installation:$id,host:$host,sha256:$sha,dataSHA256:$dataSHA,configSHA256:$configSHA,verified:true,release:$release[0]} + (if $native==null then {} else {nativeProfiles:$native} end)' | atomic_json "$backup/receipt.json"
    verify_archive
    [[ ! -d "$native_capture" ]] || rm -rf -- "$native_capture"
    record backed-up
    jq --arg archive "$archive" '.archive=$archive' "$transaction" | atomic_json "$transaction"
    ;;
  # The default backup: every store is captured while the suite serves (snapshot-host.sh).
  snapshot) snapshot_online;;
  migrate)
    assert_transaction
    assert_deployment_inputs "$directory/candidate.$plan.json"
    [[ $(phase) != migration-started ]] || die 'Migration outcome is unknown; never replay it'
    manifest="$directory/manifest.$plan.json"
    # Each migration is claimed durably before execution. A failure holds the suite
    # stopped; the controller cannot infer whether a partially executed step committed.
    while IFS= read -r component; do
      format=$(jq -r --arg component "$component" '.components[$component].storageFormat // "unversioned"' "$manifest")
      current=$(jq -r --arg component "$component" '.[$component] // "unversioned"' "$directory/data-formats.json" 2>/dev/null || printf 'unversioned\n')
      # Record a proven empty addition before schema initialization starts its datastore.
      # Once initialization writes data it is no longer "new" at activation time.
      if component_is_new "$component" "$current"; then
        jq -n --arg name "$component" --arg format "$format" --slurpfile previous "$directory/data-formats.json" '$previous[0]+{($name):$format}' | atomic_json "$directory/data-formats.json"
        continue
      fi
      if [[ "$current" != "$format" ]] && ! registry_is_new "$component" "$current"; then
        jq -e --arg name "$component" --arg from "$current" '.components[$name].migration | .from==$from and (.command|type=="array" and length>0 and all(.[];type=="string"))' "$manifest" >/dev/null || die 'An explicit migration is required'
        [[ $(jq -r .allowMigrations <<< "$input") == true ]] || die 'Migration execution requires --allow-migrations'
        record migration-started
        mapfile -t arguments < <(jq -r --arg name "$component" '.components[$name].migration.command[]' "$manifest")
        product_migration "$directory/candidate.$plan.json" "$manifest" "$component" "${arguments[@]}"
        jq -n --arg name "$component" --arg format "$format" --slurpfile previous "$directory/data-formats.json" '$previous[0]+{($name):$format}' | atomic_json "$directory/data-formats.json"
        record migrated
      fi
    done < <(jq -r '.services|keys[]' "$directory/candidate.$plan.json")
    if [[ $(jq -r .operation <<< "$input") == upgrade ]]; then
      hive_upgrade_schema_migrations "$directory/candidate.$plan.json" "$manifest" "$directory" "$(jq -r .allowMigrations <<< "$input")"
      # Before any service starts: the memory credential follows a verified HiveMem rename, Emberpath's
      # issuer setting takes its pinned image's name, and the settings a pinned Magnus 4 removed go.
      hive_memory_identity_relink "$directory/candidate.$plan.json" "$manifest"
    fi
    ;;
  initialize-data)
    assert_transaction
    assert_deployment_inputs "$directory/candidate.$plan.json"
    [[ $(jq -r .operation <<< "$input") == install && $(jq -r '.bootstrap!=null' <<< "$input") == true ]] || die 'Data initialization is restricted to explicit fresh installs'
    # A repeat install already has product-owned initialized data. Never reseed it.
    if [[ -f "$directory/receipt.json" ]]; then exit 0; fi
    candidate="$directory/candidate.$plan.json"
    initial_receipt="$directory/bootstrap.$plan.json"
    if [[ -f "$initial_receipt" ]]; then
      jq -e --arg plan "$plan" --arg digest "$(jq -er .digest <<< "$input")" '.schema==1 and .plan==$plan and .manifestDigest==$digest' "$initial_receipt" >/dev/null || die 'Fresh initialization receipt differs from the exact candidate'
      if [[ $(jq -r .phase "$initial_receipt") == ready ]]; then exit 0; fi
    else
      [[ -z $(find "$directory/data" -type f -print -quit) && -z $(docker compose -f "$candidate" ps -aq) ]] || die 'Fresh initialization cannot take custody of existing data or containers'
      jq -n --arg plan "$plan" --arg digest "$(jq -er .digest <<< "$input")" '{schema:1,plan:$plan,manifestDigest:$digest,phase:"started"}' | atomic_json "$initial_receipt"
    fi
    prepare_data_directories "$candidate"
    bootstrap_compose="$directory/bootstrap.$plan.compose.json"
    jq --slurpfile release "$directory/manifest.$plan.json" '
      .services |= with_entries(select(.key as $name|($release[0].components[$name].kind // "application")|IN("application","datastore")) |
        .value |= (del(.ports,.restart) | .environment=((.environment // {}) + {
          HIVE_AUTO_MIGRATE:"true",HIVE_AUTO_UPGRADE:"false",HIVE_UPDATE_CHECK:"false",
          HIVEMEM_WORKER_ENABLED:"false",HIVE_SKILLS_DEPLOYMENT_WORKER_ENABLED:"false",
          SECURITY_FUSION_DISPATCH_ENABLED:"false",SECURITY_FUSION_COLLECTOR_ENABLED:"false"
          ,SECURITY_DISPATCH_ENABLED:"false",SECURITY_INGEST_ENABLED:"false",SECURITY_RETENTION_ENABLED:"false",SECURITY_NOTIFICATIONS_ENABLED:"false"
        })))
    ' "$candidate" > "$bootstrap_compose"
    if jq -e '.services|length==0' "$bootstrap_compose" >/dev/null; then
      # An ingress/static-only host has no product data to seed. Retain its
      # explicit initialization receipt without launching a frontend early.
      jq '.phase="ready"' "$initial_receipt" | atomic_json "$initial_receipt"
      exit 0
    fi
    docker compose -f "$bootstrap_compose" config --quiet
    mapfile -t datastores < <(jq -r --slurpfile release "$directory/manifest.$plan.json" '.services|keys[]|. as $name|select($release[0].components[$name].kind=="datastore")' "$bootstrap_compose")
    if ((${#datastores[@]})); then docker compose -f "$bootstrap_compose" up -d --wait --wait-timeout 180 "${datastores[@]}"; fi
    hive_initialization_migrations "$candidate" "$bootstrap_compose" "$initial_receipt"
    # Only private backends/datastores start. Ingress, UI and native agents wait
    # until initialized data is ready with automatic migrations disabled again.
    docker compose -f "$bootstrap_compose" up -d --wait --wait-timeout 180
    docker compose -f "$bootstrap_compose" stop --timeout 45
    jq '.phase="ready"' "$initial_receipt" | atomic_json "$initial_receipt"
    ;;
  activate)
    assert_transaction
    # A rollback's Embermend reads the operator grant its release knows (after the pre-change backup).
    if [[ $(jq -r .operation <<< "$input") == rollback ]] && declare -F hive_embermend_grant_rollback >/dev/null; then hive_embermend_grant_rollback "$directory/candidate.$plan.json"; fi
    assert_deployment_inputs "$directory/candidate.$plan.json"
    [[ $(phase) != migration-started ]] || die 'Migration outcome is unknown'
    candidate="$directory/candidate.$plan.json"
    if [[ ! -f "$directory/data-formats.json" ]]; then
      jq '.components|map_values(.storageFormat // "unversioned")' "$directory/manifest.$plan.json" | atomic_json "$directory/data-formats.json"
    fi
    if jq -e --slurpfile formats "$directory/data-formats.json" '.services["hive-registry"]!=null and $formats[0]["hive-registry"]==null' "$candidate" >/dev/null; then
      jq --slurpfile release "$directory/manifest.$plan.json" '.+{"hive-registry":$release[0].components["hive-registry"].storageFormat}' "$directory/data-formats.json" | atomic_json "$directory/data-formats.json"
    fi
    # A component this change adds starts at the release's format, before its store exists.
    while IFS= read -r component; do
      if component_is_new "$component" "$(recorded_format "$directory" "$component")"; then
        jq --arg name "$component" --slurpfile release "$directory/manifest.$plan.json" '.+{($name):($release[0].components[$name].storageFormat // "unversioned")}' "$directory/data-formats.json" | atomic_json "$directory/data-formats.json"
      fi
    done < <(jq -r '.services|keys[]' "$candidate")
    prepare_data_directories "$candidate"
    record activating
    docker compose -f "$candidate" up -d --wait --wait-timeout 180
    save_release_artifacts "$candidate"
    mv -T -- "$candidate" "$directory/compose.json"
    jq --slurpfile inputs "$directory/deployment-inputs.$plan.json" '{schema:1,installation,host,version,digest,plan,controllerSourceSHA256,controllerArchiveSHA256,deploymentInputSHA256:$inputs[0].sha256}' <<< "$input" | atomic_json "$directory/receipt.json"
    record ready
    ;;
  complete)
    assert_transaction
    if declare -F native_backup_finish >/dev/null; then native_backup_finish; fi
    record complete
    ;;
  abort)
    # Only a transaction that failed in its read-only checks (stage, compatibility, preflight)
    # closes as aborted. Those steps verify, pull images and pin this plan's inputs; nothing has
    # quiesced, stopped, paused, initialized, staged or activated, and this proves it. Anything
    # further keeps the transaction open for recovery.
    assert_transaction
    step=$(jq -r '.abortStep // ""' <<< "$input")
    [[ "$step" =~ ^(stage|compatibility|adapters-preflight|native-backup-begin)$ ]] || die 'Only a failed stage, compatibility check, preflight or native preparation can abort a transaction'
    [[ $(phase) == prepared ]] || die "The transaction is in phase $(phase), past its read-only checks; it needs recovery: repeat the same command"
    # Native preparation aborts only before it wrote its session record, that is before any
    # admission was reserved or native service stopped. After that it holds for recovery.
    if [[ "$step" == native-backup-begin ]]; then
      declare -F native_backup_context >/dev/null && native_backup_context || die 'Native preparation cannot be checked; it needs recovery: repeat the same command'
      [[ ! -e "$NATIVE_BACKUP_META" && ! -L "$NATIVE_BACKUP_META" && ! -e "$NATIVE_BACKUP_SESSION" && ! -L "$NATIVE_BACKUP_SESSION" ]] || die "Native preparation reserved its session; it needs recovery: $NATIVE_BACKUP_SESSION"
      [[ ! -e "$directory/native-capture.$plan.$archive" && ! -L "$directory/native-capture.$plan.$archive" ]] || die 'Native preparation staged a capture; it needs recovery: repeat the same command'
    fi
    # What an earlier, closed transaction of this same plan left, unchanged, is not this one's.
    [[ ! -e "$directory/bootstrap.$plan.json" ]] || plan_evidence_earlier "bootstrap.$plan.json" || die 'This plan initialized data; it needs recovery: repeat the same command'
    while IFS= read -r staged; do
      plan_evidence_earlier "agents/$staged" || die 'This plan staged native agents; it needs recovery: repeat the same command'
    done < <(find "$directory/agents" -mindepth 2 -maxdepth 2 \( -name "candidate.$plan.json" -o -name "run.$plan*" -o -name "preflight.$plan.log" \) -printf '%P\n' 2>/dev/null || true)
    [[ ! -f "$directory/receipt.json" || $(jq -r .plan "$directory/receipt.json") != "$plan" ]] || plan_evidence_earlier receipt.json || die 'This plan is already active; it needs recovery: repeat the same command'
    jq --arg step "$step" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '.phase="aborted" | .abortedStep=$step | .abortedAt=$at' "$transaction" | atomic_json "$transaction"
    cp -p -- "$transaction" "$directory/aborted-transaction.$plan.json"
    ;;
  hold)
    assert_transaction
    # Readiness failure on a later host must not leave earlier suite writers active.
    adapter_agents_service stop
    [[ ! -f "$directory/compose.json" ]] || compose stop --timeout 45
    [[ ! -f "$directory/candidate.$plan.json" ]] || docker compose -f "$directory/candidate.$plan.json" stop --timeout 45
    [[ $(phase) == migration-started ]] || record recovery-required
    ;;
  resume-current)
    assert_transaction
    compose up -d --wait --wait-timeout 180
    adapter_agents_service start
    if declare -F native_backup_finish >/dev/null; then native_backup_finish; fi
    record complete
    ;;
  rehearse)
    verify_archive
    rehearsal="$directory/rehearsals/$archive"
    if [[ -e "$rehearsal" || -L "$rehearsal" ]]; then
      hive_archive_rehearsal_attempt "$rehearsal" || die 'Existing rehearsal is incomplete or unverified; retain it for independent recovery'
    fi
    # Before this copy is extracted, so the disk never holds both: earlier passed rehearsals give
    # up their restored copies and keep their evidence, leaving this one as the full copy. Their
    # backups stay restorable. Best effort: a failure is reported and never fails this step.
    if declare -F hive_release_rehearsal_copies >/dev/null; then
      if copies=$(hive_release_rehearsal_copies 0 rehearse true); then :; else printf 'Hive host: an earlier restored copy could not be released; it is kept, and backups prune retries it\n' >&2; fi
      [[ -n "$copies" ]] || copies='[]'
      jq -r '[.[]|select(.status=="released")] | select(length>0) | "Hive host: released \(length) earlier restored rehearsal copies, freeing \((map(.releasedKiB)|add)/1024|floor) MiB; their evidence is kept and their backups stay restorable"' <<< "$copies" >&2 || true
      jq -r '.[]|select(.status=="refused" or .status=="failed" or .status=="kept")|"Hive host: kept the restored copy of \(.path // "earlier rehearsals"): \(.reason)"' <<< "$copies" >&2 || true
    fi
    install -d -m 700 "$rehearsal"
    tar --extract --gzip --file "$backup/state.tar.gz" --directory "$rehearsal" --same-owner --same-permissions
    native_result=null
    if [[ -d "$rehearsal/native-profiles" ]]; then
      native_result=$(native_backup_verify "$rehearsal/native-profiles") || die 'Native profile rehearsal verification failed; no restored service was started'
    fi
    candidate="$directory/candidate.$plan.json"
    [[ -f "$candidate" ]] || candidate="$rehearsal/compose.json"
    # An archive from before the mandatory Hive Registry has nothing of it to restore.
    registry_restored=false
    [[ ! -f "$rehearsal/config/hive-registry.env" || ! -d "$rehearsal/data/hive-registry" ]] || registry_restored=true
    # No production env, network, port, external volume, dispatcher or collector is
    # reachable. The original protected files stay byte-exact in the restored tree.
    jq --arg base "$directory" --arg restored "$rehearsal" --arg name "rehearsal-$installation-$host-$archive" --argjson registryRestored "$registry_restored" '
      (if $registryRestored then . else del(.services["hive-registry"]) end) |
      (.services|keys|map(select(test("collector|dispatcher|agent")|not))) as $selected |
      .name=$name | .services |= with_entries(
        select((.key|test("collector|dispatcher|agent"))|not) |
        .value |= (del(.ports,.network_mode,.external_links,.links,.restart) |
          # A Compose file from before bounded logs still gets them in the restored copy.
          (if has("logging") then . else .logging={driver:"json-file",options:{"max-size":"10m","max-file":"3"}} end) |
          (if has("depends_on") then .depends_on |= (if type=="array" then map(select(. as $name|$selected|index($name)!=null)) else with_entries(select(.key as $name|$selected|index($name)!=null)) end) else . end) |
          .environment=((.environment // {}) + {HIVE_REHEARSAL:"true",SECURITY_FUSION_DISPATCH_ENABLED:"false",SECURITY_FUSION_COLLECTOR_ENABLED:"false",SECURITY_DISPATCH_ENABLED:"false",SECURITY_INGEST_ENABLED:"false",SECURITY_RETENTION_ENABLED:"false",SECURITY_NOTIFICATIONS_ENABLED:"false",SECURITY_WRITES_ENABLED:"false",MAGNUS_AUTO_MIGRATE:"false"}) |
          .volumes |= map(if .source|startswith($base+"/") then .source=($restored+.source[($base|length):]) else error("Unowned restore mount") end) |
          if has("env_file") then .env_file |= map(if type=="string" and startswith($base+"/") then $restored+.[($base|length):] else error("Unowned restore environment") end) else . end)) |
      # Read-only in rehearsals, at the mount as well as in the service.
      (if .services["hive-registry"] then .services["hive-registry"].volumes |= map(if .target=="/data" then .read_only=true else . end) else . end) |
      .networks=((.networks // {default:{}})|map_values({internal:true,driver:"bridge"}))' "$candidate" > "$rehearsal/isolated.json"
    docker compose -f "$rehearsal/isolated.json" config --quiet
    [[ $(tree_digest "$rehearsal/data") == "$(jq -er .dataSHA256 "$backup/receipt.json")" ]] || die 'Restored data differs from the backup receipt'
    # Restore ownership only inside this disposable tree, before the non-root services run.
    # A component this change adds has no store in the archive yet: it gets an empty one here.
    while read -r service uid gid; do
      if [[ ! -e "$rehearsal/data/$service" ]] && component_is_new "$service" "$(recorded_format "$rehearsal" "$service")" "$rehearsal"; then install -d -m 700 -o "$uid" -g "$gid" "$rehearsal/data/$service"
      else chown -R -- "$uid:$gid" "$rehearsal/data/$service"; fi
    done < <(jq -r '.services|to_entries[]|select(any(.value.volumes[]?; .target=="/data"))|[.key,(.value.user|split(":")[])]|@tsv' "$rehearsal/isolated.json")
    result=passed
    if ! check_data "$rehearsal" "$rehearsal/isolated.json"; then result=failed; fi
    if [[ "$result" == passed && -f "$directory/manifest.$plan.json" ]]; then
      while IFS= read -r component; do
        from=$(jq -r --arg name "$component" '.[$name] // "unversioned"' "$rehearsal/data-formats.json" 2>/dev/null || printf 'unversioned\n')
        target=$(jq -r --arg name "$component" '.components[$name].storageFormat // "unversioned"' "$directory/manifest.$plan.json")
        if registry_is_new "$component" "$from"; then continue; fi
        if component_is_new "$component" "$from" "$rehearsal"; then continue; fi
        if [[ "$from" != "$target" && $(jq -r .operation <<< "$input") != rollback ]]; then
          mapfile -t arguments < <(jq -r --arg name "$component" '.components[$name].migration.command[]' "$directory/manifest.$plan.json")
          if ((${#arguments[@]}==0)) || ! product_migration "$rehearsal/isolated.json" "$directory/manifest.$plan.json" "$component" "${arguments[@]}"; then result=failed; break; fi
        fi
      done < <(jq -r '.services|keys[]' "$rehearsal/isolated.json")
    fi
    if [[ "$result" == passed && $(jq -r .operation <<< "$input") == upgrade ]]; then
      if ! hive_upgrade_schema_migrations "$rehearsal/isolated.json" "$directory/manifest.$plan.json" "$rehearsal" "$(jq -r .allowMigrations <<< "$input")"; then result=failed; fi
    fi
    if [[ "$result" == passed ]] && ! docker compose -f "$rehearsal/isolated.json" up -d --wait --wait-timeout 180; then result=failed; fi
    docker compose -f "$rehearsal/isolated.json" stop --timeout 45
    if ! check_data "$rehearsal" "$rehearsal/isolated.json"; then result=failed; fi
    jq -n --arg result "$result" --arg sha "$(digest "$backup/state.tar.gz")" --arg uuid "$identity" --arg plan "$plan" --argjson native "$native_result" '{schema:1,result:$result,archiveSHA256:$sha,installationUUID:$uuid,candidatePlan:$plan,isolated:true,portsPublished:false,nativeProfiles:$native}' | atomic_json "$rehearsal/result.json"
    hive_release_rehearsal_resources "$rehearsal" || die 'Rehearsal resource cleanup failed; protected files and evidence retained'
    [[ "$result" == passed ]] || die 'Rehearsal readiness failed; isolated state and evidence retained'
    ;;
  restore-check|restore-preview-check)
    verify_archive
    [[ "$action" != restore-check ]] || check_reconciliation
    native_result=$(verify_native_archive)
    if [[ -z "$native_result" ]] && declare -F native_backup_discover >/dev/null; then
      native_current=$(native_backup_discover) || die 'Current native recovery coverage could not be established'
      if declare -F native_backup_notice >/dev/null; then native_backup_notice "$native_current"; fi
      if jq -e '.present==true' <<< "$native_current" >/dev/null; then
        die 'This archive predates native profile capture; restoring its suite data would orphan current native profiles. Keep it and use a rehearsed archive with matching native coverage'
      fi
    fi
    jq -e --arg sha "$(digest "$backup/state.tar.gz")" '.result=="passed" and .isolated==true and .archiveSHA256==$sha' "$directory/rehearsals/$archive/result.json" >/dev/null || die 'Restore needs a successful rehearsal of these exact archive bytes'
    ;;
  restore-preview)
    assert_transaction
    assert_stopped
    verify_archive
    native_result=$(verify_native_archive)
    native_reconciliation=null
    if [[ -n "$native_result" ]]; then
      native_reconciliation=$(native_backup_reconciliation "$(jq -er .manifestSHA256 <<< "$native_result")")
    fi
    profile_digests=$(while IFS= read -r item; do
      id=$(jq -er .id <<< "$item")
      jq -nc --arg id "$id" --arg sha "$(adapter_profile_digest "$(jq -er .profileDirectory <<< "$item")")" '{($id):$sha}'
    done < <(jq -c '.agents[]' <<< "$input") | jq -s 'add // {}')
    jq -n --arg host "$host" --arg uuid "$identity" --arg sha "$(digest "$backup/state.tar.gz")" \
      --arg data "$(tree_digest "$directory/data")" --argjson profiles "$profile_digests" --argjson native "$native_reconciliation" \
      '{hosts:{($host):({installationUUID:$uuid,archiveSHA256:$sha,currentDataSHA256:$data,subsequentWritesReconciled:false,currentProfileSHA256:$profiles} +
        (if $native==null then {} else {nativeProfiles:$native} end))}}'
    ;;
  restore)
    assert_transaction
    assert_stopped
    verify_archive
    check_reconciliation
    [[ $(tree_digest "$directory/data") == "$(jq -er --arg host "$host" '.hosts[$host].currentDataSHA256' "$directory/reconciliation.$plan.json")" ]] || die 'Data changed after write reconciliation'
    # An archive of a release whose Embermend does not know jobs:recover: its operator grant again.
    if declare -F hive_embermend_grant_restore >/dev/null; then hive_embermend_grant_restore "$(jq -r '.release.version // empty' "$backup/receipt.json")"; fi
    [[ $(tree_digest "$directory/config") == "$(jq -er .configSHA256 "$backup/receipt.json")" ]] || die 'Secrets/configuration changed since backup; reconcile them before restoring'
    restored="$directory/restore.$plan"
    [[ ! -e "$restored" ]] || die 'An interrupted restore needs manual reconciliation'
    install -d -m 700 "$restored"
    tar -xzf "$backup/state.tar.gz" -C "$restored" --same-owner --same-permissions
    [[ $(tree_digest "$restored/data") == "$(jq -er .dataSHA256 "$backup/receipt.json")" ]] || die 'Restored data verification failed'
    record restoring
    if declare -F native_backup_restore >/dev/null; then native_backup_restore "$restored"; fi
    adapter_restore_profiles "$restored"
    # Each original is retained. A crash after the first rename is a held restore,
    # never a reason to start a partly replaced installation automatically.
    mv -T "$directory/data" "$directory/pre-restore-data.$plan"
    mv -T "$restored/data" "$directory/data"
    if [[ -d "$restored/agents" ]]; then
      [[ ! -d "$directory/agents" ]] || mv -T "$directory/agents" "$directory/pre-restore-agents.$plan"
      mv -T "$restored/agents" "$directory/agents"
    fi
    for file in compose.json receipt.json data-formats.json; do
      [[ ! -f "$directory/$file" ]] || cp -- "$directory/$file" "$directory/pre-restore-$plan.$file"
      [[ ! -f "$restored/$file" ]] || mv -T -- "$restored/$file" "$directory/$file"
    done
    # An archive taken after the grant changed holds it widened: the restored release still needs it
    # narrow before it starts (resume-current).
    if declare -F hive_embermend_grant_restore >/dev/null; then hive_embermend_grant_restore "$(jq -r '.release.version // empty' "$backup/receipt.json")" after; fi
    record restored
    ;;
  adopt-check)
    [[ -f "$directory/compose.json" && -f "$directory/adoption.$plan.json" ]] || die 'Explicit existing and expected Compose definitions are required'
    # The mandatory Hive Registry joins an adopted project, so it and its start ordering
    # are the only difference allowed from the reviewed existing definition.
    # The log settings are not a resource; a project from before bounded logs gets them at its next upgrade.
    without_registry='del(.services["hive-registry"]) | .services |= map_values(del(.logging)) | .services |= map_values(if .depends_on then (.depends_on |= del(.["hive-registry"])) | (if .depends_on=={} then del(.depends_on) else . end) else . end)'
    [[ $(jq -Sc "$without_registry" "$directory/compose.json") == "$(jq -Sc "$without_registry" "$directory/adoption.$plan.json")" ]] || die 'Existing Compose differs from the reviewed deployment plan'
    expected=$(jq -r '.services|keys[]' "$directory/compose.json" | sort)
    [[ $(compose ps --status running --services | sort) == "$expected" ]] || die 'Every adopted service must already be running'
    while IFS= read -r component; do
      image=$(jq -r --arg name "$component" '.services[$name].image' "$directory/compose.json")
      container=$(compose ps -q "$component")
      [[ $(docker inspect -f '{{.Image}}' "$container") == "$(docker image inspect -f '{{.Id}}' "$image")" ]] || die 'Actual adopted image differs'
      [[ $(docker inspect -f '{{.HostConfig.ReadonlyRootfs}} {{.HostConfig.Privileged}}' "$container") == 'true false' ]] || die 'Adopted container hardening differs'
    done <<< "$expected"
    ;;
  adopt)
    assert_transaction
    save_release_artifacts "$directory/candidate.$plan.json"
    cp -- "$directory/candidate.$plan.json" "$directory/compose.json"
    jq --slurpfile inputs "$directory/deployment-inputs.$plan.json" '{schema:1,installation,host,version,digest,plan,controllerSourceSHA256,controllerArchiveSHA256,deploymentInputSHA256:$inputs[0].sha256}' <<< "$input" | atomic_json "$directory/receipt.json"
    jq '.components|map_values(.storageFormat // "unversioned")' "$directory/manifest.$plan.json" | atomic_json "$directory/data-formats.json"
    record ready
    ;;
  *) die 'Unknown host action';;
esac
if [[ "$RESTORE_RECOVERY_MODE" == apply ]]; then restore_recovery_record_restored || die 'Restored state requires continuation receipt recovery'; fi
if [[ "$RESTORE_RECOVERY_MODE" == resume ]]; then restore_recovery_record_complete || die 'Completed restore requires continuation receipt recovery'; fi
