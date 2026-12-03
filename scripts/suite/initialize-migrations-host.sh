#!/usr/bin/env bash
# Functions are transported before host-runtime.sh; all values remain JSON data.
hive_initialization_migrations() {
  local candidate=$1 bootstrap=$2 receipt=$3 mode=${4:-apply} allow=${5:-true} component state specification temporary
  [[ "$mode" == apply || "$mode" == verify-first ]] || die 'Unknown product migration mode'
  local manifest="$directory/manifest.$plan.json"
  local -a arguments
  while IFS= read -r component; do
    specification=$(jq -c --arg name "$component" '.components[$name].initialization' "$manifest") || die 'Signed schema specification could not be read'
    state=$(jq -r --arg name "$component" '.initializations[$name].phase // "new"' "$receipt") || die 'Schema journal could not be read'
    temporary="$directory/bootstrap.$plan.$component.compose.json"
    jq --arg name "$component" --argjson specification "$specification" '
      .services[$name].image=$specification.image |
      .services[$name] |= (del(.ports,.restart,.depends_on) |
        if $specification.entrypoint then .entrypoint=$specification.entrypoint else . end) |
      (if $specification.workingDirectory then .services[$name].working_dir=$specification.workingDirectory else . end) |
      .services[$name].command=$specification.verificationCommand
    ' "$bootstrap" > "$temporary" || die 'Schema migration composition could not be prepared'
    chmod 600 "$temporary" || die 'Schema migration composition could not be protected'
    docker compose -f "$temporary" config --quiet || die 'Schema migration composition is invalid'
    if [[ "$state" != new ]]; then
      jq -e --arg name "$component" --argjson specification "$specification" '.initializations[$name] | (.phase|IN("claimed","verified")) and .specification==$specification' "$receipt" >/dev/null || die 'Initial migration journal differs from the exact signed product specification'
      # A claimed migration has an uncertain outcome. Only its owning product's
      # exact completion verifier can reconcile it; never execute it again here.
      if ! docker compose -f "$temporary" run --no-deps --rm -T "$component" < /dev/null > "$directory/bootstrap.$plan.$component.verify.log" 2>&1; then
        die 'Initial migration outcome needs product-owned recovery; the exact completion verifier did not pass and no migration was replayed'
      fi
    elif [[ "$mode" == verify-first ]] && docker compose -f "$temporary" run --no-deps --rm -T "$component" < /dev/null > "$directory/bootstrap.$plan.$component.verify.log" 2>&1; then
      # A current schema needs no mutation, even when only the suite version changed.
      jq --arg name "$component" --argjson specification "$specification" '.initializations[$name]={phase:"verified",specification:$specification}' "$receipt" | atomic_json "$receipt" || die 'Schema migration journal could not be saved; no further migration was started'
    else
      [[ "$allow" == true ]] || die 'Pending product schema changes require --allow-migrations; no schema migration was started'
      jq --arg name "$component" --argjson specification "$specification" '.initializations[$name]={phase:"claimed",specification:$specification}' "$receipt" | atomic_json "$receipt" || die 'Schema migration journal could not be saved; no further migration was started'
      mapfile -t arguments < <(jq -r '.command[]' <<< "$specification")
      ((${#arguments[@]})) || die 'Signed schema migration command is missing'
      if ! docker compose -f "$temporary" run --no-deps --rm -T "$component" "${arguments[@]}" < /dev/null > "$directory/bootstrap.$plan.$component.apply.log" 2>&1; then
        die 'Initial product migration failed or has an unknown outcome; preserve its protected journal and use the owning product recovery procedure'
      fi
      if ! docker compose -f "$temporary" run --no-deps --rm -T "$component" < /dev/null > "$directory/bootstrap.$plan.$component.verify.log" 2>&1; then
        die 'Initial product migration did not pass its exact completion verifier; application activation remains held'
      fi
    fi
    jq --arg name "$component" '.initializations[$name].phase="verified"' "$receipt" | atomic_json "$receipt" || die 'Schema migration journal could not be saved; no further migration was started'
  done < <(jq -r --slurpfile candidate "$candidate" '.components|to_entries[]|select(.value.initialization!=null and $candidate[0].services[.key]!=null)|.key' "$manifest")
  jq -e --slurpfile manifest "$manifest" --slurpfile candidate "$candidate" '
    . as $receipt | all($manifest[0].components|to_entries[]|select(.value.initialization!=null and $candidate[0].services[.key]!=null); .key as $name | $receipt.initializations[$name].phase=="verified")
  ' "$receipt" >/dev/null || die 'Not every selected product migration has an exact verified completion receipt; activation remains held'
}

# Schema migrations can change without a storage-format change. Verify the exact signed
# product in restored copies and again on the stopped live stores. Only private datastores
# start; application listeners and workers remain stopped until all verifiers pass.
hive_upgrade_schema_migrations() (
  local candidate=$1 manifest=$2 directory=$3 allow=$4 journal bootstrap component
  local -a datastores
  [[ $(jq '[.components[]|select(.initialization!=null)]|length' "$manifest") != 0 ]] || return 0
  if [[ "$manifest" != "$directory/manifest.$plan.json" ]]; then cp -- "$manifest" "$directory/manifest.$plan.json" || die 'Schema manifest could not be staged'; fi
  journal="$directory/schema-upgrade.$plan.json"
  bootstrap="$directory/schema-upgrade.$plan.compose.json"
  if [[ -f "$journal" ]]; then
    jq -e --arg plan "$plan" --arg sha "$(sha256sum "$manifest" | cut -d ' ' -f1)" '.schema==1 and .plan==$plan and .manifestSHA256==$sha' "$journal" >/dev/null || die 'Schema migration journal differs from the exact signed candidate'
  else
    jq -n --arg plan "$plan" --arg sha "$(sha256sum "$manifest" | cut -d ' ' -f1)" '{schema:1,plan:$plan,manifestSHA256:$sha,phase:"started"}' | atomic_json "$journal" || die 'Schema upgrade journal could not be saved'
  fi
  prepare_data_directories "$candidate"
  jq '.services|=map_values(del(.ports,.restart) | .environment=((.environment // {}) + {
    HIVE_AUTO_MIGRATE:"false",HIVE_AUTO_UPGRADE:"false",HIVE_UPDATE_CHECK:"false",MAGNUS_AUTO_MIGRATE:"false",
    HIVEMEM_WORKER_ENABLED:"false",HIVE_SKILLS_DEPLOYMENT_WORKER_ENABLED:"false",
    SECURITY_FUSION_DISPATCH_ENABLED:"false",SECURITY_FUSION_COLLECTOR_ENABLED:"false",
    SECURITY_DISPATCH_ENABLED:"false",SECURITY_INGEST_ENABLED:"false",SECURITY_RETENTION_ENABLED:"false",SECURITY_NOTIFICATIONS_ENABLED:"false"
  }))' "$candidate" > "$bootstrap" || die 'Schema upgrade composition could not be rendered'
  chmod 600 "$bootstrap" || die 'Schema upgrade composition could not be protected'
  docker compose -f "$bootstrap" config --quiet || die 'Schema upgrade composition is invalid'
  mapfile -t datastores < <(jq -r --slurpfile release "$manifest" '.services|keys[]|. as $name|select($release[0].components[$name].kind=="datastore")' "$bootstrap")
  if ((${#datastores[@]})); then docker compose -f "$bootstrap" up -d --wait --wait-timeout 180 "${datastores[@]}" || die 'Schema migration datastores are not ready'; fi
  hive_initialization_migrations "$candidate" "$bootstrap" "$journal" verify-first "$allow"
  docker compose -f "$bootstrap" stop --timeout 45 || die 'Schema migration datastores did not stop'
  jq '.phase="ready"' "$journal" | atomic_json "$journal" || die 'Schema upgrade journal could not be saved'
)

# Read-only preflight before quiescence: a missing approval must not take the suite down.
hive_schema_upgrade_preflight() {
  local candidate=$1 manifest=$2 component specification temporary
  while IFS= read -r component; do
    specification=$(jq -c --arg name "$component" '.components[$name].initialization' "$manifest") || die 'Schema verifier specification could not be read'
    temporary="$directory/schema-preflight.$plan.$component.compose.json"
    jq --arg name "$component" --argjson specification "$specification" '
      .services[$name].image=$specification.image |
      .services[$name] |= (del(.ports,.restart,.depends_on) |
        .environment=((.environment // {}) + {MAGNUS_AUTO_MIGRATE:"false",HIVE_AUTO_MIGRATE:"false",HIVE_AUTO_UPGRADE:"false",HIVE_UPDATE_CHECK:"false"}) |
        if $specification.entrypoint then .entrypoint=$specification.entrypoint else . end) |
      (if $specification.workingDirectory then .services[$name].working_dir=$specification.workingDirectory else . end) |
      .services[$name].command=$specification.verificationCommand
    ' "$candidate" > "$temporary" || die 'Schema verifier composition could not be prepared'
    chmod 600 "$temporary" || die 'Schema verifier composition could not be protected'
    docker compose -f "$temporary" config --quiet || die 'Schema verifier composition is invalid'
    if ! docker compose -f "$temporary" run --no-deps --rm -T "$component" < /dev/null > "$directory/schema-preflight.$plan.$component.log" 2>&1; then
      die 'Pending or unverified product schema needs --allow-migrations; no schema migration was started'
    fi
  done < <(jq -r --slurpfile candidate "$candidate" '.components|to_entries[]|select(.value.initialization!=null and $candidate[0].services[.key]!=null)|.key' "$manifest")
}

# Environment files are read and changed with env-file-host.sh (transported before this file), as
# Docker Compose reads them: the last assignment wins, and unquoted, single-quoted and
# double-quoted (escaped) values all mean what Compose makes of them. A value Compose would read
# differently stops the step instead of being guessed.
hive_identity_env_get() {
  hive_env_get "$1" "$2" || die "$2 in $1 cannot be read; fix it by hand first"
}
# Stages one KEY=VALUE replacement of an environment file next to it, keeping every other line,
# the owner and the mode. The line that applies (the last KEY= line) is replaced where it is, in its
# own quoting (hive_env_set), so a change and its reverse give back the same bytes; earlier KEY=
# lines go, and a new key is appended single-quoted. An unquoted value stays unquoted only while it
# needs no quotes (no whitespace, $, # or leading quote); otherwise it is single-quoted. The value
# never reaches a command line. Nothing live changes until hive_identity_commit moves the staged
# files.
hive_identity_env_stage() {
  local file=$1 key=$2 value=$3 source staged="$1.memory-identity-staged"
  [[ "$key" =~ ^[A-Z][A-Z0-9_]*$ && "$value" != *$'\n'* && "$value" != *$'\r'* ]] || die 'A value cannot be represented in an environment file'
  [[ ! -L "$staged" ]] || die 'Unsafe staged environment file'
  source=${hive_identity_staged[$file]:-$file}
  hive_env_render_set "$source" "$key" <(printf '%s' "$value") > "$staged.next" &&
    chown --reference="$file" -- "$staged.next" && chmod 600 -- "$staged.next" && sync -f "$staged.next" && mv -T -- "$staged.next" "$staged" ||
    { rm -f -- "$staged.next"; die 'The environment file could not be staged'; }
  hive_identity_staged[$file]=$staged
}
# Stages the removal of every KEY= line of an environment file in the same way.
hive_identity_env_unset_stage() {
  local file=$1 key=$2 source staged="$1.memory-identity-staged"
  [[ "$key" =~ ^[A-Z][A-Z0-9_]*$ ]] || die 'A setting name cannot be represented in an environment file'
  [[ ! -L "$staged" ]] || die 'Unsafe staged environment file'
  source=${hive_identity_staged[$file]:-$file}
  hive_env_render_unset "$source" "$key" > "$staged.next" &&
    chown --reference="$file" -- "$staged.next" && chmod 600 -- "$staged.next" && sync -f "$staged.next" && mv -T -- "$staged.next" "$staged" ||
    { rm -f -- "$staged.next"; die 'The environment file could not be staged'; }
  hive_identity_staged[$file]=$staged
}
# The initializer's record of a replaced file follows its new content.
hive_identity_receipt_update() {
  local file=$1 receipt="$directory/config/.initializer/receipt.json"
  if [[ -f "$receipt" && ! -L "$receipt" ]] && jq -e --arg path "$file" '.files[$path]!=null' "$receipt" >/dev/null; then
    jq --arg path "$file" --arg sha "$(sha256sum -- "$file" | cut -d ' ' -f1)" '.files[$path]=$sha' "$receipt" > "$receipt.new" && chmod 600 -- "$receipt.new" && mv -T -- "$receipt.new" "$receipt" || die 'The initializer receipt could not be updated'
  fi
}
hive_identity_jwt_claims() { jq -Rr 'split(".")[1] // ""|gsub("-";"+")|gsub("_";"/")|.+("="*((4-length%4)%4))|@base64d|fromjson?|objects' <<< "$1" 2>/dev/null || true; }

# HiveMem's signed initialization can rename an agent ID (release-contracts.mjs,
# MEMORY_IDENTITY_RENAME: Emberpath's former memory principal hive-router becomes emberpath).
# Once that rename is verified on the stopped live store, and before any service starts, the
# credentials on this host follow the data:
#   - config/.memory-identity-renames.json records it; memory-credential-host.sh maps a link
#     request for the old ID through it, also when Emberpath's record lives on another host
#   - every HIVEMEM_OATHWEAVE_SERVICES_JSON link to the old ID names the new one
#   - HiveMem's own static HIVEMEM_ADMIN_TOKEN for the old ID is re-issued for the new one
#   - with Emberpath on this host: its credential record names the new ID, and its static
#     fallback HIVE_ROUTER_MEMORY_PROXY_TOKEN for the old ID is re-issued by HiveMem for the new
#     one with the same role, scope and remaining lifetime (an expired one is left as it is)
# Every step is idempotent. Old-ID tokens left anywhere are refused: the rename disables it.
# The environment files are deployment inputs pinned for this plan: they are checked unchanged
# first, every change is staged beside them until nothing can fail any more, and the change is then
# journaled, moved into place and pinned (hive_identity_commit). A rerun after any failure finishes
# or repeats exactly this change, so activation still refuses any other edit.
hive_memory_identity_relink() {
  local journal="$directory/memory-identity.$plan.json"
  [[ ! -L "$journal" ]] || die 'Unsafe memory identity journal'
  [[ ! -f "$journal" ]] || hive_identity_resume "$1" "$journal"
  declare -gA hive_identity_staged=()
  hive_memory_identity_relink_files "$@"
  hive_emberpath_issuer_files "$@"
  hive_magnus_removed_environment_files "$@"
  hive_embermend_grant_stage "$1" "$(jq -r '.embermendJobsRecover==true' <<< "$input")"
  hive_studio_exchange_stage "$1"
  hive_magnus_control_host_stage "$1"
  (( ${#hive_identity_staged[@]} == 0 )) || hive_identity_commit "$1" "$journal"
  # Reported once the change is in place and pinned, not when it is staged.
  if (( ${#hive_magnus_removed_notes[@]} )); then printf '%s\n' "${hive_magnus_removed_notes[@]}" >&2; fi
}
# Emberpath 2.12.0 and later read Oathweave's native issuer names for the security exporter from
# OATHWEAVE_NATIVE_ISSUERS and deprecate HIVE_ROUTER_IAM_ISSUER: it still works while the new name
# is unset, with a warning at startup. Older images read only the old name. So only an upgrade
# into a release that pins such an Emberpath (emberpathNativeIssuers, set by the controller from the
# signed manifest) moves the setting, after the pre-change backup, which keeps the old file, and
# with the memory identity change above (staged, journaled and pinned the same way):
#   - a native name (no URL scheme) becomes OATHWEAVE_NATIVE_ISSUERS, unless that is already set,
#     in which case the new image ignores the old name anyway; the old name is removed
#   - an https value is left as it is: the suite sets OATHWEAVE_ISSUER beside it, which wins
# The new image accepts exactly the issuers it accepted before, and no longer warns.
hive_emberpath_issuer_files() {
  local candidate=$1 file source legacy native
  jq -e '.placements.emberpath!=null and .emberpathNativeIssuers==true' <<< "$input" >/dev/null || return 0
  while IFS= read -r file; do
    [[ -n "$file" && -f "$file" && ! -L "$file" ]] || continue
    source=${hive_identity_staged[$file]:-$file}
    grep -qE '^HIVE_ROUTER_IAM_ISSUER=' -- "$source" || continue
    legacy=$(hive_identity_env_get "$source" HIVE_ROUTER_IAM_ISSUER | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
    [[ -n "$legacy" ]] || continue
    if [[ "$legacy" =~ ^[A-Za-z][A-Za-z0-9+.-]*: ]]; then
      printf 'Emberpath issuer: HIVE_ROUTER_IAM_ISSUER in %s is a URL and was left as it is; Emberpath uses it only while OATHWEAVE_ISSUER is unset\n' "$file" >&2
      continue
    fi
    assert_deployment_inputs "$candidate"
    native=$(hive_identity_env_get "$source" OATHWEAVE_NATIVE_ISSUERS | tr -d '[:space:],')
    if [[ -z "$native" ]]; then
      hive_identity_env_stage "$file" OATHWEAVE_NATIVE_ISSUERS "$legacy"
      printf 'Emberpath issuer: HIVE_ROUTER_IAM_ISSUER in %s is now OATHWEAVE_NATIVE_ISSUERS\n' "$file" >&2
    else
      printf 'Emberpath issuer: HIVE_ROUTER_IAM_ISSUER was removed from %s; its OATHWEAVE_NATIVE_ISSUERS already applies\n' "$file" >&2
    fi
    hive_identity_env_unset_stage "$file" HIVE_ROUTER_IAM_ISSUER
  done < <(jq -r '.services.emberpath.env_file[]? | if type=="string" then . else .path end' "$candidate")
}
# Before anything stops (the compatibility step of an upgrade or a rollback): every environment
# value that the migrate and activate steps, and the post-upgrade steps after them, read or change
# must be one Hive reads exactly as Docker Compose does, with the JSON type they need, in a file
# without a NUL byte, in valid UTF-8 and with every line one Hive reads as Compose does. Those steps
# run after one-way migrations, so a value they cannot read is refused here, while every service
# still runs and nothing was changed. Read-only; no value is printed. A step that starts reading or
# changing another setting adds it to hive_env_preflight_keys.
hive_env_preflight_keys() {
  jq -nr '{
    emberpath:{HIVE_ROUTER_IAM_ISSUER:"string",OATHWEAVE_NATIVE_ISSUERS:"string",HIVE_ROUTER_MEMORY_PROXY_TOKEN:"string",EMBERPATH_HIVEMEM_CLIENT_ID:"string"},
    hivemem:{HIVEMEM_OATHWEAVE_SERVICES_JSON:"array",HIVEMEM_ADMIN_TOKEN:"string",OATHWEAVE_JWKS_URL:"string"},
    embermend:{EMBERMEND_IDENTITY_GRANTS:"array",OATHWEAVE_NATIVE_ISSUERS:"string"},
    "embermend-worker":{EMBERMEND_IDENTITY_GRANTS:"array",OATHWEAVE_NATIVE_ISSUERS:"string"},
    hiveskills:{OATHWEAVE_NATIVE_ISSUERS:"string"},
    ardentstudio:{OATHWEAVE_NATIVE_ISSUERS:"string"},
    oathweave:{JWT_ISSUER:"string",IAM_BROWSER_ISSUER:"string",IAM_BROWSER_CLIENT_POLICIES:"object",IAM_MACHINE_CLIENT_POLICIES:"object",IAM_MACHINE_CLIENT_SECRETS:"object",IAM_TOKEN_EXCHANGE_POLICIES:"object"},
    magnus:{MAGNUS_CONTROL_HOST_NODES:"string"}
  }|to_entries[]|.key as $component|.value|to_entries[]|[$component,.key,.value]|@tsv'
}
hive_env_preflight() { # CANDIDATE
  local candidate=$1 component file key type value failed=false
  local -A keys=()
  while IFS=$'\t' read -r component key type; do keys[$component]+="$key:$type "; done < <(hive_env_preflight_keys)
  while IFS=$'\t' read -r component file; do
    [[ -n "${keys[$component]:-}" && -f "$file" && ! -L "$file" ]] || continue
    # The whole file: these steps rewrite it in place, so every line must read as Compose reads it.
    hive_env_check_file "$file" || { failed=true; continue; }
    for key in ${keys[$component]}; do
      type=${key#*:}; key=${key%%:*}
      if ! value=$(hive_env_get "$file" "$key"); then failed=true; continue; fi
      if [[ -n "$value" && "$type" != string ]] && ! jq -e --arg type "$type" 'type==$type' <<< "$value" >/dev/null 2>&1; then
        printf 'Hive host: %s in %s is not a JSON %s\n' "$key" "$file" "$type" >&2; failed=true
      fi
    done
  done < <(jq -r '.services|to_entries[]|.key as $component|.value.env_file[]?|[$component,(if type=="string" then . else .path end)]|@tsv' "$candidate")
  [[ "$failed" != true ]] || die 'Environment values above cannot be read as Docker Compose reads them; fix them by hand, then repeat. Nothing was stopped or changed'
}
# Magnus 4.0.0 removed settings (magnusRemovedEnvironment, which the controller takes from the
# signed manifest's Magnus upgrade contract, release-contracts.mjs): the server's IAM_CORE_URL,
# IAM_TOKEN_ISSUER and IAM_TOKEN_AUDIENCE, and the console's HIVE_ROUTER_ADMIN_URL and
# HIVE_ROUTER_CA_PATH. That Magnus refuses to start with IAM_CORE_URL set and ignores or warns about
# the others; the suite never wrote any of them, so only a hand edit leaves one. A non-empty
# IAM_CORE_URL (a Magnus in external IAM mode) never reaches this step: the controller's check and
# hive_magnus_upgrade_preflight refuse it before anything stops, so only an empty assignment of it
# is removed here. An upgrade into such a release removes every line that assigns one of them, in
# any form Docker Compose reads (export, blanks, KEY: VALUE), from Magnus's environment files,
# after the pre-change backup, which keeps the old files, and with the memory identity change above
# (staged, journaled and pinned the same way). Every other line stays byte for byte. A rollback
# needs nothing back: the Magnus before (3.7.0) runs without them. Releases without the contract
# change nothing.
hive_magnus_removed_environment_files() {
  local candidate=$1 file source name checked=false
  local -a names
  declare -ga hive_magnus_removed_notes=()
  jq -e '.placements.magnus!=null and (.magnusRemovedEnvironment|type=="array" and length>0)' <<< "$input" >/dev/null 2>&1 || return 0
  mapfile -t names < <(jq -r '.magnusRemovedEnvironment[]' <<< "$input")
  while IFS= read -r file; do
    [[ -n "$file" && -f "$file" && ! -L "$file" ]] || continue
    for name in "${names[@]}"; do
      [[ "$name" =~ ^[A-Z][A-Z0-9_]*$ ]] || die 'A removed Magnus setting name is invalid'
      source=${hive_identity_staged[$file]:-$file}
      hive_env_has "$source" "$name" || continue
      if [[ "$checked" != true ]]; then assert_deployment_inputs "$candidate"; hive_env_check_file "$file" || die "$file cannot be rewritten safely; nothing was changed"; checked=true; fi
      hive_identity_env_unset_stage "$file" "$name"
      hive_magnus_removed_notes+=("Magnus settings: $name was removed from $file; the pinned Magnus no longer reads it")
    done
  done < <(jq -r '.services.magnus.env_file[]? | if type=="string" then . else .path end' "$candidate" | sort -u)
}
# Before anything stops (the compatibility step of an upgrade or a rollback into a release whose
# Magnus carries an upgrade contract), on the Magnus host: the Magnus this installation runs now,
# as the active release's manifest pins it, is at least the contract's minUpgradeFrom (a
# prerelease of it is not), and every Magnus environment file reads as Compose reads it, holds a
# JWT_SECRET of 32 or more characters distinct from the other purpose secrets, no IAM_CORE_URL
# and an OATHWEAVE_ISSUER. The controller checks the same before the plan; this also covers a
# rollback and any way past that check. Read-only; no value is printed.
hive_magnus_upgrade_preflight() { # CANDIDATE
  local candidate=$1 manifest="$directory/manifest.$plan.json" contract floor previous pinned file state target
  contract=$(jq -c '.components.magnus.upgrade // empty' "$manifest" 2>/dev/null) || die 'The release manifest cannot be read'
  [[ -n "$contract" ]] || return 0
  jq -e '.placements.magnus!=null' <<< "$input" >/dev/null && jq -e '.services.magnus!=null' "$candidate" >/dev/null || return 0
  declare -F hive_magnus_environment_state >/dev/null || die 'This controller bundle lacks the Magnus environment check (magnus-environment-host.sh); nothing was stopped or changed'
  # A fresh installation, or Magnus added by this change: no running Magnus to move.
  [[ -f "$directory/receipt.json" && -f "$directory/compose.json" ]] && jq -e '.services.magnus!=null' "$directory/compose.json" >/dev/null 2>&1 || return 0
  floor=$(jq -r .minUpgradeFrom <<< "$contract"); target=$(jq -r '.components.magnus.version // "this release"' "$manifest")
  previous=$(jq -r '.version // ""' "$directory/receipt.json")
  pinned=''
  if [[ "$previous" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[A-Za-z0-9.-]+)?$ && -f "$directory/releases/$previous/manifest" && ! -L "$directory/releases/$previous/manifest" ]]; then
    pinned=$(jq -r '.components.magnus.version // ""' "$directory/releases/$previous/manifest")
  fi
  [[ -n "$pinned" ]] || die "The Magnus this installation runs could not be identified, and Magnus $target moves from Magnus $floor or later only; nothing was stopped or changed"
  hive_magnus_floor_met "$pinned" "$floor" || die "Magnus $pinned cannot move to $target directly: Magnus $target moves from Magnus $floor or later only. Nothing was stopped or changed"
  while IFS= read -r file; do
    [[ -n "$file" && -f "$file" && ! -L "$file" ]] || continue
    state=$(hive_magnus_environment_state "$file")
    jq -e '.readable' <<< "$state" >/dev/null || { hive_env_check_file "$file" || true; die "$file cannot be read as Docker Compose reads it; fix it by hand, then repeat. Nothing was stopped or changed"; }
    [[ $(jq -r .iamCoreUrl <<< "$state") != set ]] || die "IAM_CORE_URL is set in $file: Magnus $target no longer has the external IAM mode and refuses to start. Move Magnus to Oathweave mode and remove IAM_CORE_URL first. Nothing was stopped or changed"
    [[ $(jq -r .oathweaveIssuer <<< "$state") == set ]] || die "OATHWEAVE_ISSUER is not set in $file, so Magnus does not run in Oathweave mode, the only mode Magnus $target has. Nothing was stopped or changed"
    case $(jq -r .jwtSecret <<< "$state") in
      set) ;;
      reused) die "JWT_SECRET in $file has the value of another Magnus secret; Magnus $target requires it distinct. Nothing was stopped or changed";;
      *) die "Magnus $target always requires a JWT_SECRET of at least 32 characters in $file. Nothing was stopped or changed";;
    esac
  done < <(jq -r '.services.magnus.env_file[]? | if type=="string" then . else .path end' "$candidate" | sort -u)
}
# The operator's Embermend grant for the Embermend that runs next. Embermend 0.7.0 adds the
# operator-only permission jobs:recover (embermendJobsRecover, from the signed manifest), and an
# earlier Embermend refuses at startup a grant naming a permission it does not know. Only a grant
# exactly as fresh setup or admin-access writes it changes: kind operator, the reviewed
# permissions, and this installation's scope with no applications or targets. Anything else was
# written by hand and is kept.
hive_embermend_grant_env_files() { # DEFINITION
  jq -r '[.services.embermend, .services["embermend-worker"]]|map(select(.!=null))|.[].env_file[]? | if type=="string" then . else .path end' "$1" | sort -u
}
hive_embermend_grant_aligned() { # GRANTS WANT: the grants with the reviewed operator grant aligned
  jq -c --argjson want "$2" --arg installation "$installation" '
    ["read","evidence","assess","prepare","propose","publish-explanation","ingest","policy"] as $earlier |
    ($earlier+["jobs:recover"]) as $widened |
    {installationId:$installation,applicationIds:[],targetIds:[]} as $scope |
    map(if type=="object" and .kind=="operator" and .scope==$scope and ((keys|sort)==["kind","permissions","scope","subject"]) then
          (if $want and .permissions==$earlier then .permissions=$widened
           elif ($want|not) and .permissions==$widened then .permissions=$earlier else . end)
        else . end)' <<< "$1"
}
# Stages the aligned grants of each Embermend environment file (hive_identity_commit moves them into
# place and pins them), after the pre-change backup.
hive_embermend_grant_stage() { # DEFINITION WANT
  local definition=$1 want=$2 file source current next checked=false
  jq -e '.placements.embermend!=null' <<< "$input" >/dev/null || return 0
  while IFS= read -r file; do
    [[ -n "$file" && -f "$file" && ! -L "$file" ]] || continue
    source=${hive_identity_staged[$file]:-$file}
    current=$(hive_identity_env_get "$source" EMBERMEND_IDENTITY_GRANTS) || exit 1
    [[ -n "$current" ]] || continue
    jq -e 'type=="array"' <<< "$current" >/dev/null 2>&1 || die "EMBERMEND_IDENTITY_GRANTS in $file is not a JSON array; fix it by hand first"
    next=$(hive_embermend_grant_aligned "$current" "$want")
    [[ "$next" != "$(jq -c . <<< "$current")" ]] || continue
    if [[ "$checked" != true ]]; then assert_deployment_inputs "$definition"; checked=true; fi
    hive_identity_env_stage "$file" EMBERMEND_IDENTITY_GRANTS "$next"
    printf 'Embermend grants: the operator grant in %s %s jobs:recover\n' "$file" "$([[ "$want" == true ]] && printf 'now includes' || printf 'no longer includes')" >&2
  done < <(hive_embermend_grant_env_files "$definition")
}
# Ardent Project Studio acts for a signed-in person in Magnus through Oathweave token exchange, as
# its Magnus client. Fresh setup and add write that client's IAM_TOKEN_EXCHANGE_POLICIES entry
# (hive_full_exchange_policies in initialize-full-host.sh, which does not travel with an upgrade,
# so the entry is repeated here; studio-exchange.test.sh holds the two equal). An upgrade gives an
# installation that already runs Studio the same entry, on the host that runs Oathweave, after the
# pre-change backup and with the memory identity change above (staged, journaled and pinned the
# same way). Only where the controller says so (studioTokenExchange: Studio and Oathweave are in
# the installation, and its Magnus is one the suite does not run or one that accepts an exchanged
# token on its Ardent bridge alone), and only for the client the suite declared
# (IAM_MACHINE_CLIENT_POLICIES names it). Entries of other clients stay as they are; an entry
# under Studio's client that differs was written by hand and is kept. A repeat changes nothing.
# A rollback leaves the entry: an Oathweave that cannot use it ignores it.
hive_studio_exchange_policy() {
  jq -nc '{"ardentstudio-magnus":{subjectAudiences:["ardentstudio"],audiences:{magnus:{permissions:["magnus:view","magnus:operate","magnus:admin"],lifetimeSeconds:120}}}}'
}
hive_studio_exchange_stage() { # DEFINITION
  local definition=$1 file source current clients wanted client
  jq -e '.placements.oathweave!=null and .studioTokenExchange==true' <<< "$input" >/dev/null || return 0
  wanted=$(hive_studio_exchange_policy); client=$(jq -r 'keys[0]' <<< "$wanted")
  while IFS= read -r file; do
    [[ -n "$file" && -f "$file" && ! -L "$file" ]] || continue
    source=${hive_identity_staged[$file]:-$file}
    clients=$(hive_identity_env_get "$source" IAM_MACHINE_CLIENT_POLICIES) || exit 1
    [[ -n "$clients" ]] && jq -e --arg id "$client" 'type=="object" and has($id)' <<< "$clients" >/dev/null 2>&1 || continue
    current=$(hive_identity_env_get "$source" IAM_TOKEN_EXCHANGE_POLICIES) || exit 1
    [[ -n "$current" ]] || current='{}'
    jq -e 'type=="object"' <<< "$current" >/dev/null 2>&1 || die "IAM_TOKEN_EXCHANGE_POLICIES in $file is not a JSON object; fix it by hand first"
    if jq -e --arg id "$client" 'has($id)' <<< "$current" >/dev/null; then
      jq -e --arg id "$client" --argjson wanted "$wanted" '.[$id]==$wanted[$id]' <<< "$current" >/dev/null ||
        printf 'Studio token exchange: the %s entry of IAM_TOKEN_EXCHANGE_POLICIES in %s differs from the one Hive writes and was kept\n' "$client" "$file" >&2
      continue
    fi
    assert_deployment_inputs "$definition"
    hive_identity_env_stage "$file" IAM_TOKEN_EXCHANGE_POLICIES "$(jq -c --argjson wanted "$wanted" '. + $wanted' <<< "$current")"
    printf 'Studio token exchange: %s now has the %s entry of IAM_TOKEN_EXCHANGE_POLICIES\n' "$file" "$client" >&2
  done < <(jq -r '.services.oathweave.env_file[]? | if type=="string" then . else .path end' "$definition")
}
# From Magnus 4.5.0 only an administrator may reach into the node Magnus itself runs on. A native
# Magnus recognises its own host; in a container it cannot, and reads the node's id, name or host
# name from MAGNUS_CONTROL_HOST_NODES (comma-separated, compared without regard to case; a name
# no node has is ignored). Fresh setup writes the setting (initialize-full-host.sh); an upgrade
# gives an installation whose Magnus the suite already runs the same one, on the Magnus host, after
# the pre-change backup and with the memory identity change above (staged, journaled and pinned the
# same way). Only where the controller knows the name (magnusControlHostNodes: Magnus runs on the
# console host, whose agent registers under the console's host name), and only while the setting
# is absent: a value already there, also an empty one, was chosen by the operator and is kept, with
# a note when it does not name that node. A repeat changes nothing. A rollback leaves the setting:
# an earlier Magnus does not read it.
hive_magnus_control_host_stage() { # DEFINITION
  local definition=$1 file source wanted current last=''
  jq -e '.placements.magnus!=null and (.magnusControlHostNodes|type=="array" and length>0)' <<< "$input" >/dev/null 2>&1 || return 0
  wanted=$(jq -r '.magnusControlHostNodes|join(",")' <<< "$input")
  [[ "$wanted" =~ ^[a-z0-9.-]+(,[a-z0-9.-]+)*$ ]] || die 'A control host node name is invalid'
  while IFS= read -r file; do
    [[ -n "$file" && -f "$file" && ! -L "$file" ]] || continue
    source=${hive_identity_staged[$file]:-$file}
    if hive_env_has "$source" MAGNUS_CONTROL_HOST_NODES; then
      current=$(hive_identity_env_get "$source" MAGNUS_CONTROL_HOST_NODES) || exit 1
      [[ ",${current,,}," == *",$wanted,"* ]] ||
        printf 'Magnus control host: MAGNUS_CONTROL_HOST_NODES in %s was kept; it does not name %s, the node Hive registers for this host\n' "$file" "$wanted" >&2
      return 0
    fi
    last=$file
  done < <(jq -r '.services.magnus.env_file[]? | if type=="string" then . else .path end' "$definition")
  [[ -n "$last" ]] || return 0
  assert_deployment_inputs "$definition"
  hive_env_check_file "$last" || die "$last cannot be rewritten safely; nothing was changed"
  hive_identity_env_stage "$last" MAGNUS_CONTROL_HOST_NODES "$wanted"
  printf 'Magnus control host: %s now names %s in MAGNUS_CONTROL_HOST_NODES; only an administrator may reach into that node\n' "$last" "$wanted" >&2
}
# Before a rollback activates: the grants the target Embermend reads, staged, journaled, moved and
# pinned as an upgrade's identity change is (a rerun finishes exactly this change).
hive_embermend_grant_rollback() { # CANDIDATE
  local journal="$directory/memory-identity.$plan.json"
  [[ ! -L "$journal" ]] || die 'Unsafe memory identity journal'
  [[ ! -f "$journal" ]] || hive_identity_resume "$1" "$journal"
  declare -gA hive_identity_staged=()
  hive_embermend_grant_stage "$1" "$(jq -r '.embermendJobsRecover==true' <<< "$input")"
  (( ${#hive_identity_staged[@]} == 0 )) || hive_identity_commit "$1" "$journal"
}
# Before anything stops for a rollback to an Embermend without jobs:recover: a grant that would
# still name it after alignment (one written by hand) would stop that Embermend from starting.
hive_embermend_grant_rollback_check() { # DEFINITION
  local file current left
  jq -e '.placements.embermend!=null and .embermendJobsRecover!=true' <<< "$input" >/dev/null || return 0
  while IFS= read -r file; do
    [[ -n "$file" && -f "$file" && ! -L "$file" ]] || continue
    current=$(hive_identity_env_get "$file" EMBERMEND_IDENTITY_GRANTS) || exit 1
    [[ -n "$current" ]] && jq -e 'type=="array"' <<< "$current" >/dev/null 2>&1 || continue
    left=$(hive_embermend_grant_aligned "$current" false | jq -r '[.[]|select(type=="object" and (.permissions|type=="array") and (.permissions|index("jobs:recover")!=null))|.subject]|join(", ")')
    [[ -z "$left" ]] || die "The target release's Embermend refuses the jobs:recover permission, which the grant of $left in $file still names (changed by hand, so Hive does not narrow it). Remove jobs:recover from that grant, then repeat the rollback; nothing was stopped"
  done < <(hive_embermend_grant_env_files "$1")
}
# A restore of an archive whose release pins an Embermend without jobs:recover. Before the
# configuration check (MODE compare), the reviewed grant is narrowed, so a configuration that differs
# from the archive's only by it matches again; when it still differs, every file is put back and
# restore refuses as before. After the check passed (MODE after), a grant that is still widened
# (an archive taken once the grant had changed) is narrowed too, so that Embermend can start. Each
# file is saved, with its path, outside the configuration first; copies left by an interrupted run
# are put back before anything else.
hive_embermend_grant_restore_saved() { # SAVED: puts every saved file back, then removes SAVED
  local saved=$1 record
  [[ -d "$saved" && ! -L "$saved" ]] || return 0
  for record in "$saved"/*.path; do
    [[ -f "$record" ]] || continue
    [[ -f "${record%.path}" && ! -L "${record%.path}" ]] || die "The saved copy for $(cat -- "$record") in $saved is missing; put it back by hand"
    mv -T -- "${record%.path}" "$(cat -- "$record")"; rm -f -- "$record"
  done
  if [[ -f "$saved/receipt.json" ]]; then mv -T -- "$saved/receipt.json" "$directory/config/.initializer/receipt.json"; fi
  rmdir -- "$saved" || die "$saved holds other files; review it by hand, then repeat the restore"
}
# After the narrowing of a restored release: its receipt (and its plan's pin) named the deployment
# inputs as they were, so they follow, as console-clients does, when they named exactly those.
hive_embermend_grant_repin() { # DIGEST_BEFORE
  local before=$1 after receipt="$directory/receipt.json" pin
  [[ -n "$before" && -f "$receipt" && ! -L "$receipt" ]] || return 0
  after=$(deployment_inputs_digest "$directory/compose.json") || die 'The deployment inputs cannot be read after the narrowing'
  if [[ $(jq -r '.deploymentInputSHA256 // empty' "$receipt") == "$before" ]]; then
    jq --arg sha "$after" '.deploymentInputSHA256=$sha' "$receipt" | atomic_json "$receipt" || die 'The restored receipt could not follow the narrowed grant'
  fi
  pin="$directory/deployment-inputs.$(jq -r '.plan // empty' "$receipt").json"
  if [[ -f "$pin" && ! -L "$pin" && $(jq -r '.sha256 // empty' "$pin") == "$before" ]]; then
    jq --arg sha "$after" '.sha256=$sha' "$pin" | atomic_json "$pin" || die 'The restored plan pin could not follow the narrowed grant'
  fi
}
hive_embermend_grant_restore() { # ARCHIVED_RELEASE_VERSION [compare|after]
  local release=$1 mode=${2:-compare} manifest want file current next name saved="$directory/restore-grants.$plan" changed=()
  local receipt="$directory/config/.initializer/receipt.json"
  jq -e '.placements.embermend!=null' <<< "$input" >/dev/null || return 0
  [[ -f "$directory/compose.json" ]] || return 0
  [[ ! -L "$saved" ]] || die "Unsafe saved grant directory $saved"
  if [[ -e "$saved" ]]; then
    printf 'Embermend grants: an interrupted restore left %s; its files are put back first\n' "$saved" >&2
    hive_embermend_grant_restore_saved "$saved"
  fi
  manifest="$directory/releases/$release/manifest"
  [[ "$release" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && -f "$manifest" && ! -L "$manifest" ]] || return 0
  want=$(jq -r '(.components.embermend.version // "") as $v | ($v|test("^[0-9]+\\.[0-9]+\\.[0-9]+$")) and (($v|split(".")|map(tonumber)) >= [0,7,0])' "$manifest")
  [[ "$want" == false ]] || return 0
  local inputs_before=''
  if [[ "$mode" == after ]]; then inputs_before=$(deployment_inputs_digest "$directory/compose.json") || inputs_before=''; fi
  while IFS= read -r file; do
    [[ -n "$file" && -f "$file" && ! -L "$file" ]] || continue
    current=$(hive_identity_env_get "$file" EMBERMEND_IDENTITY_GRANTS) || exit 1
    [[ -n "$current" ]] && jq -e 'type=="array"' <<< "$current" >/dev/null 2>&1 || continue
    next=$(hive_embermend_grant_aligned "$current" false)
    [[ "$next" != "$(jq -c . <<< "$current")" ]] || continue
    install -d -m 700 -- "$saved"
    if [[ ! -e "$saved/receipt.json" && -f "$receipt" && ! -L "$receipt" ]]; then cp -p -- "$receipt" "$saved/receipt.json"; fi
    name=$(printf '%s' "$file" | sha256sum | cut -d ' ' -f1)
    cp -p -- "$file" "$saved/$name"; printf '%s' "$file" > "$saved/$name.path"
    declare -gA hive_identity_staged=(); hive_identity_env_stage "$file" EMBERMEND_IDENTITY_GRANTS "$next"
    mv -T -- "$file.memory-identity-staged" "$file"
    hive_identity_receipt_update "$file"
    changed+=("$file")
  done < <(hive_embermend_grant_env_files "$directory/compose.json")
  (( ${#changed[@]} )) || return 0
  if [[ "$mode" == after ]]; then hive_embermend_grant_repin "$inputs_before"; fi
  if [[ "$mode" == compare && $(tree_digest "$directory/config") != "$(jq -er .configSHA256 "$backup/receipt.json")" ]]; then
    hive_embermend_grant_restore_saved "$saved"
    return 0
  fi
  for file in "${changed[@]}"; do printf 'Embermend grants: the operator grant in %s no longer includes jobs:recover, as release %s expects\n' "$file" "$release" >&2; done
  rm -rf -- "${saved:?}"
}
# Every fallible step, token issuance included, ran while only staged files changed. The journal
# records the pinned digest before and the digest with the staged files in place (computed before
# anything moves), so a rerun after a crash can finish exactly this change and nothing else.
hive_identity_commit() {
  local candidate=$1 journal=$2 before after file files='[]'
  before=$(jq -er .sha256 "$directory/deployment-inputs.$plan.json") || die 'The pinned deployment inputs cannot be read'
  HIVE_INPUT_OVERRIDES=()
  for file in "${!hive_identity_staged[@]}"; do
    HIVE_INPUT_OVERRIDES[$file]=${hive_identity_staged[$file]}
    files=$(jq -c --arg path "$file" --arg staged "${hive_identity_staged[$file]}" --arg original "$(sha256sum -- "$file" | cut -d ' ' -f1)" --arg sha "$(sha256sum -- "${hive_identity_staged[$file]}" | cut -d ' ' -f1)" '.+[{path:$path,staged:$staged,original:$original,sha256:$sha}]' <<< "$files")
  done
  after=$(deployment_inputs_digest "$candidate") || { HIVE_INPUT_OVERRIDES=(); die 'Deployment input artifacts cannot be read safely'; }
  HIVE_INPUT_OVERRIDES=()
  jq -n --arg plan "$plan" --arg before "$before" --arg after "$after" --argjson files "$files" '{schema:1,plan:$plan,before:$before,after:$after,files:$files}' |
    atomic_json "$journal" || die 'The memory identity change could not be journaled'
  hive_identity_resume "$candidate" "$journal"
}
# Finishes a journaled change: each file holds either its old content with the staged copy beside
# it, or the staged content already. Anything else, or any other changed input, stops it.
hive_identity_resume() {
  local candidate=$1 journal=$2 pinned before after count index path staged sha original live current
  jq -e --arg plan "$plan" '.schema==1 and .plan==$plan and (.before|type=="string") and (.after|type=="string") and (.files|type=="array")' "$journal" >/dev/null 2>&1 ||
    die 'The memory identity journal is unreadable'
  pinned=$(jq -er .sha256 "$directory/deployment-inputs.$plan.json") || die 'The pinned deployment inputs cannot be read'
  before=$(jq -r .before "$journal"); after=$(jq -r .after "$journal")
  if [[ "$pinned" != "$after" ]]; then
    [[ "$pinned" == "$before" ]] || die 'The memory identity journal does not match the pinned deployment inputs'
    count=$(jq '.files|length' "$journal")
    for (( index = 0; index < count; index++ )); do
      path=$(jq -r ".files[$index].path" "$journal"); staged=$(jq -r ".files[$index].staged" "$journal")
      sha=$(jq -r ".files[$index].sha256" "$journal"); original=$(jq -r ".files[$index].original" "$journal")
      [[ "$staged" == "$path.memory-identity-staged" && -f "$path" && ! -L "$path" && ! -L "$staged" ]] || die 'Unsafe memory identity journal entry'
      live=$(sha256sum -- "$path" | cut -d ' ' -f1)
      [[ "$live" == "$sha" ]] && continue
      [[ "$live" == "$original" && -f "$staged" && $(sha256sum -- "$staged" | cut -d ' ' -f1) == "$sha" ]] ||
        die 'A memory identity input changed outside this controller; restore it or review a new configurationRevision'
      mv -T -- "$staged" "$path" || die 'The environment file could not be replaced'
    done
    current=$(deployment_inputs_digest "$candidate") || die 'Deployment input artifacts cannot be read safely'
    [[ "$current" == "$after" ]] || die 'Pinned deployment inputs changed; no further migrations or activation will run'
    jq -n --arg sha "$after" '{schema:1,sha256:$sha}' | atomic_json "$directory/deployment-inputs.$plan.json" || die 'The changed memory credential could not be pinned'
  fi
  count=$(jq '.files|length' "$journal")
  for (( index = 0; index < count; index++ )); do
    path=$(jq -r ".files[$index].path" "$journal")
    hive_identity_receipt_update "$path"
    rm -f -- "$path.memory-identity-staged"
  done
  rm -f -- "$journal"
}
hive_memory_identity_relink_files() {
  local candidate=$1 manifest=$2 spec from to config="$directory/config" memory ember services renames record
  jq -e '.placements.hivemem!=null' <<< "$input" >/dev/null || return 0
  spec=$(jq -c '.components.hivemem.initialization // empty' "$manifest") || die 'The HiveMem specification could not be read'
  [[ -n "$spec" ]] && jq -e '.command|length==5 and .[0]=="rename-agent" and .[1]=="--from" and .[3]=="--to"' <<< "$spec" >/dev/null || return 0
  from=$(jq -r '.command[2]' <<< "$spec"); to=$(jq -r '.command[4]' <<< "$spec")
  [[ "$from" =~ ^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$ && "$to" =~ ^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$ ]] || die 'Unsupported memory identity rename'
  jq -e --argjson spec "$spec" '.initializations.hivemem.phase=="verified" and .initializations.hivemem.specification==$spec' "$directory/schema-upgrade.$plan.json" >/dev/null 2>&1 ||
    die 'The HiveMem identity rename has no verified completion receipt; its credentials were not re-linked'
  [[ ! -L "$config" && ! -L "$config/.credentials" ]] || die 'Unsafe configuration path'
  assert_deployment_inputs "$candidate"
  renames="$config/.memory-identity-renames.json"
  [[ ! -L "$renames" ]] || die 'Unsafe memory identity record'
  if [[ ! -f "$renames" ]] || ! jq -e --arg from "$from" --arg to "$to" '.schema==1 and .renames[$from]==$to' "$renames" >/dev/null 2>&1; then
    { if [[ -f "$renames" ]]; then cat -- "$renames"; else printf '{"schema":1,"renames":{}}\n'; fi; } |
      jq --arg from "$from" --arg to "$to" '.schema=1|.renames[$from]=$to' | atomic_json "$renames" || die 'The memory identity record could not be saved'
  fi
  memory="$config/hivemem.env"
  if [[ -f "$memory" && ! -L "$memory" ]]; then
    services=$(hive_identity_env_get "$memory" HIVEMEM_OATHWEAVE_SERVICES_JSON) || exit 1
    if [[ -n "$services" ]] && jq -e --arg from "$from" 'type=="array" and any(.[]; .localId==$from)' <<< "$services" >/dev/null 2>&1; then
      hive_identity_env_stage "$memory" HIVEMEM_OATHWEAVE_SERVICES_JSON "$(jq -c --arg from "$from" --arg to "$to" 'map(if .localId==$from then .localId=$to else . end)' <<< "$services")"
      printf 'Memory identity: HiveMem service links now act as %s\n' "$to" >&2
    fi
    # HiveMem's own operator token (scripts, stats checks) follows the data too.
    hive_identity_reissue "$candidate" "$memory" HIVEMEM_ADMIN_TOKEN "$from" "$to" 'issue a new one with hivemem-server issue-token when needed'
  fi
  ember="$config/emberpath.env"
  if ! jq -e '.placements.emberpath!=null' <<< "$input" >/dev/null || [[ ! -f "$ember" || -L "$ember" ]]; then
    printf 'Memory identity: HiveMem data moved from %s to %s. Emberpath runs on another host: a HIVE_ROUTER_MEMORY_PROXY_TOKEN issued for %s is now refused; re-issue it with hivemem-server issue-token --subject %s --role admin\n' "$from" "$to" "$from" "$to" >&2
    return 0
  fi
  record="$config/.credentials/emberpath-hivemem.json"
  if [[ -f "$record" && ! -L "$record" ]] && jq -e --arg from "$from" '.localId==$from' "$record" >/dev/null 2>&1; then
    jq --arg to "$to" '.localId=$to' "$record" | atomic_json "$record" || die 'The memory credential record could not be saved'
  fi
  hive_identity_reissue "$candidate" "$ember" HIVE_ROUTER_MEMORY_PROXY_TOKEN "$from" "$to" 'Emberpath uses its self-renewing credential'
}
# Re-issues one static HiveMem token for the old ID in an environment file (staged), with the same
# role, scope and remaining lifetime (at most 30 days). A token for another subject, or one with
# under two minutes left, is left as it is.
hive_identity_reissue() {
  local candidate=$1 file=$2 key=$3 from=$4 to=$5 expired_note=$6 legacy claims remaining token issued
  legacy=$(hive_identity_env_get "$file" "$key") || exit 1
  [[ -n "$legacy" ]] || return 0
  claims=$(hive_identity_jwt_claims "$legacy")
  jq -e --arg from "$from" '.sub==$from' <<< "${claims:-null}" >/dev/null 2>&1 || return 0
  remaining=$(jq -r '((.exp // 0)|floor) - now|floor' <<< "$claims")
  if (( remaining < 120 )); then
    printf 'Memory identity: the expired %s for %s was left as it is; %s\n' "$key" "$from" "$expired_note" >&2
    return 0
  fi
  (( remaining <= 2592000 )) || remaining=2592000
  local -a arguments=(issue-token --subject "$to" --role "$(jq -r 'if .role=="admin" then "admin" else "agent" end' <<< "$claims")" --ttl "$remaining")
  if jq -e '.scope|type=="string" and length>0' <<< "$claims" >/dev/null; then arguments+=(--scope "$(jq -r .scope <<< "$claims")"); fi
  token=$(docker compose -f "$candidate" run --no-deps --rm -T hivemem "${arguments[@]}" < /dev/null 2>/dev/null) || die "HiveMem could not re-issue $key; the renamed data is complete, rerun the upgrade"
  [[ "$token" =~ ^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$ ]] || die 'HiveMem returned no token'
  issued=$(hive_identity_jwt_claims "$token")
  jq -e --arg to "$to" '.sub==$to' <<< "${issued:-null}" >/dev/null 2>&1 || die "HiveMem re-issued $key for another subject"
  hive_identity_env_stage "$file" "$key" "$token"
  printf 'Memory identity: %s re-issued for %s with its remaining lifetime\n' "$key" "$to" >&2
}
