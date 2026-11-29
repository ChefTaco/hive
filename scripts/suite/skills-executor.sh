#!/usr/bin/env bash
# hive.sh skills-executor migrate|status|rollback: moves an existing installation's HiveSkills
# Magnus executor from the static bearer onto the registry's own Oathweave client,
# hiveskills-magnus-executor, as fresh setup configures it from suite 3.17.0 (deployment/
# SKILLS_DEPLOYMENT.md#moving-an-existing-installation). Magnus (from the release after 3.6.0)
# accepts both credentials side by side and HiveSkills (after 1.11.1) prefers the token and falls
# back to the static bearer, so nothing stops while it moves:
#   1. an online backup
#   2. identity: the Oathweave machine client, a generated secret and HiveSkills's copy of it
#   3. link: the HIVESKILLS_SERVICE link in Magnus and its gateway; for an external Magnus, the
#      exact entry the operator adds there, then the command waits (exit status 2) until it is
#   4. a token fetched inside HiveSkills must reach Magnus exactly as the static bearer does
#   5. switch: HiveSkills's executor gains its oathweave settings, the static credential stays
#   6. the same check through HiveSkills's own settings
#   7. retire: the static credentialFile and its file go from HiveSkills, and tokenSha256 from
#      Magnus's grant (an external Magnus: the operator removes it), then the token alone must work
# The journal beside the installation file names the step reached; a repeat continues from it,
# and every step only completes what is not yet as wanted. A failed step puts every changed file
# back on every host (rollback), so the static bearer works as before. A held external link is
# not a failure: the static bearer keeps working while the operator adds it.

hive_skills_executor_client=hiveskills-magnus-executor
hive_skills_executor_usage='Use: skills-executor migrate [--registry-id ID] [--yes] | status | rollback [--yes]'

hive_skills_executor_action() { # HOST REQUEST
  local result
  result=$(HIVE_HOST_ACTION=skills-executor HIVE_SKILLS_EXECUTOR_INPUT=$2 hive_host "$1" "$(cat "$HIVE_ROOT/scripts/suite/env-file-host.sh" "$HIVE_ROOT/scripts/suite/ownership-host.sh" "$HIVE_ROOT/scripts/suite/input-artifacts-host.sh" "$HIVE_ROOT/scripts/suite/skills-executor-host.sh")") || return 1
  tail -n 1 <<< "$result" | jq -ce 'select(type=="object")'
}
hive_skills_executor_journal() { printf '%s/skills-executor.json\n' "$(dirname -- "${HIVE_OPERATOR_CONFIG:-$HIVE_CONFIG}")"; }
hive_skills_executor_record() { # FILTER [JQ ARGUMENTS...]
  local journal pending filter=$1
  shift
  journal=$(hive_skills_executor_journal)
  pending=$(mktemp "$(dirname -- "$journal")/.skills-executor.XXXXXX")
  if [[ -f "$journal" ]]; then jq "$@" "$filter" "$journal" > "$pending"; else jq -n "$@" "$filter" > "$pending"; fi
  chmod 600 "$pending"; mv -T -- "$pending" "$journal"
}
# The hosts that run what this migration changes, each once.
hive_skills_executor_hosts() {
  jq -r '[.components.hiveskills.host, .components.oathweave.host, .components.magnus.host, .components["magnus-gateway"].host]|map(select(.!=null))|unique[]' "$HIVE_CONFIG"
}
# HiveSkills's oathweave executor settings: the token endpoint as HiveSkills reaches it.
hive_skills_executor_settings() {
  jq -c --arg client "$hive_skills_executor_client" '{tokenUrl:((.bootstrap.productEndpoints.oathweave.origin // "https://oathweave:4200")+"/api/v1/oauth/token"),
    clientId:$client,clientSecretFile:"/config/skills-executor-client-secret",audience:"magnus",scope:"magnus:hiveskills"}' "$HIVE_CONFIG"
}
# Whether Magnus accepted the token: its answer equals the static bearer's (Magnus decides the
# credential before anything else), or, once the static bearer is retired, the answer the static
# bearer had. A 401, or a refusal naming the link or permission, is never acceptance.
hive_skills_executor_accepted() { # PROBE EXPECTED
  jq -e --argjson expected "$2" '
    .token==true and .oathweave!=null and .oathweave.status!=401 and .oathweave.status!=0 and
    ((.oathweave.message // "")|test("executor link or permission|no HiveSkills executor grant")|not) and
    (if .static!=null then .oathweave==.static else .oathweave==$expected end)' <<< "$1" >/dev/null
}

hive_skills_executor_rollback_all() { # REASON
  local journal host result
  journal=$(hive_skills_executor_journal)
  printf 'Rolling back to the static executor credential: %s\n' "$1" >&2
  while IFS= read -r host; do
    result=$(hive_skills_executor_action "$host" "$(jq -nc --arg migration "$(jq -r .migration "$journal")" '{step:"restore",migration:$migration}')") ||
      hive_die "The rollback stopped on $host; every changed file is kept in .skills-executor/$(jq -r .migration "$journal") there. Repeat: ./hive.sh skills-executor rollback --yes"
    [[ $(jq -r '.changed|length' <<< "$result") == 0 ]] || printf '  %s: restored and restarted %s\n' "$host" "$(jq -r '.changed|join(", ")' <<< "$result")"
  done < <(hive_skills_executor_hosts)
  hive_skills_executor_record '.phase="rolled-back" | .rolledBackAt=$now | .reason=$reason' --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg reason "$1"
}

hive_skills_executor_external_steps() { # REGISTRY ISSUER STAGE
  local link
  link=$(jq -nc --arg issuer "$2" --arg client "$hive_skills_executor_client" --arg registry "$1" '{issuer:$issuer,subject:$client,localUserId:$registry,role:"HIVESKILLS_SERVICE"}')
  if [[ "$3" == link ]]; then
    printf 'External Magnus at %s: add this link to MAGNUS_OATHWEAVE_IDENTITIES_JSON on the Magnus server and on its fleet gateway, keep every other entry, and restart both:\n  %s\n' "$(jq -r .external.magnus.url "$HIVE_CONFIG")" "$link"
    printf 'It needs Magnus later than 3.6.0 on both (an earlier one refuses the role at startup), and registry %s in MAGNUS_HIVESKILLS_DEPLOYMENTS_JSON, which it already has for the static bearer. Then repeat ./hive.sh skills-executor migrate --yes: it checks the link before HiveSkills uses it. See deployment/FULL.md#hiveskills-executor-on-an-external-magnus\n' "$1"
  else
    printf 'External Magnus at %s: HiveSkills no longer sends the static bearer. Remove "tokenSha256" from registry %s in MAGNUS_HIVESKILLS_DEPLOYMENTS_JSON on the Magnus server and restart it, so the retired bearer is accepted nowhere.\n' "$(jq -r .external.magnus.url "$HIVE_CONFIG")" "$1"
  fi
}

hive_skills_executor_migrate() {
  local journal phase migration registry external skills_host magnus_host target inspect settings probe expected result archive issuer skills magnus
  hive_skills_executor_oathweave || hive_die "skills-executor needs a release that pins a Magnus later than 3.6.0 and a HiveSkills later than 1.11.1; this one pins Magnus $(jq -r '.components.magnus.version // "none"' "$HIVE_MANIFEST") and HiveSkills $(jq -r '.components.hiveskills.version // "none"' "$HIVE_MANIFEST"). Upgrade first"
  jq -e '.components.hiveskills!=null and .components.oathweave!=null' "$HIVE_CONFIG" >/dev/null || hive_die 'skills-executor needs HiveSkills and Oathweave in this installation'
  jq -e '.components.hiveskills.host==.components.oathweave.host' "$HIVE_CONFIG" >/dev/null || hive_die 'HiveSkills and Oathweave run on different hosts, so the client secret cannot stay with Oathweave; this installation keeps the static executor credential'
  external=$(jq -r '.components.magnus==null and .external.magnus!=null' "$HIVE_CONFIG")
  [[ "$external" == true ]] || jq -e '.components.magnus!=null' "$HIVE_CONFIG" >/dev/null || hive_die 'skills-executor needs Magnus, as the magnus component or an external Magnus'
  skills_host=$(jq -r .components.hiveskills.host "$HIVE_CONFIG")
  magnus_host=$(jq -r '.components.magnus.host // empty' "$HIVE_CONFIG")
  journal=$(hive_skills_executor_journal)
  phase=none
  if [[ -e "$journal" || -L "$journal" ]]; then
    [[ -f "$journal" && ! -L "$journal" ]] || hive_die "Unsafe journal $journal"
    jq -e --arg id "$HIVE_ID" '.schema==1 and .installation==$id' "$journal" >/dev/null || hive_die "$journal belongs to another installation"
    phase=$(jq -r .phase "$journal")
  fi
  if [[ "$phase" == complete ]]; then
    printf 'HiveSkills already reaches Magnus with its Oathweave client (moved %s). ./hive.sh skills-executor status checks it.\n' "$(jq -r '.completedAt // "?"' "$journal")"
    return 0
  fi
  if [[ "$phase" == rolled-back ]]; then
    mv -T -- "$journal" "$journal.rolled-back-$(date -u +%Y%m%d%H%M%S)"; phase=none
  fi

  # What runs now, read only.
  skills=$(hive_skills_executor_action "$skills_host" '{"step":"inspect"}') || hive_die "The HiveSkills executor on $skills_host could not be read; nothing was changed"
  jq -e '.hiveskills.executor!=null' <<< "$skills" >/dev/null || hive_die 'HiveSkills has no Magnus executor (HIVE_SKILLS_MAGNUS_EXECUTOR_JSON); there is nothing to move. Configure deployments first (deployment/SKILLS_DEPLOYMENT.md)'
  magnus='null'
  if [[ "$external" != true ]]; then
    magnus=$(hive_skills_executor_action "$magnus_host" '{"step":"inspect"}') || hive_die "Magnus on $magnus_host could not be read; nothing was changed"
  fi
  if [[ "$phase" == none ]]; then
    jq -e '.hiveskills.executor.credentialFile!=null' <<< "$skills" >/dev/null || hive_die 'HiveSkills has no static executor credential to move from'
    ! jq -e '.hiveskills.executor.oathweave!=null' <<< "$skills" >/dev/null || hive_die 'HiveSkills already has oathweave executor settings that this command did not write; reconcile them by hand'
    # The registry Magnus knows HiveSkills as: given, from skillsDeployment, or the one grant whose
    # static bearer is HiveSkills's.
    registry=${HIVE_SKILLS_EXECUTOR_REGISTRY:-$(jq -r '.skillsDeployment.registryId // empty' "$HIVE_CONFIG")}
    if [[ -z "$registry" && "$magnus" != null ]]; then
      registry=$(jq -r --argjson skills "$skills" '[.magnus.registries|to_entries[]|select(.value.staticSha256!=null and .value.staticSha256==$skills.hiveskills.staticSha256)|.key] as $bearer |
        if ($bearer|length)==1 then $bearer[0] elif (.magnus.registries|length)==1 then (.magnus.registries|keys[0]) else empty end' <<< "$magnus")
    fi
    [[ "$registry" =~ ^[a-z0-9][a-z0-9-]{1,62}$ ]] || hive_die 'Name the registry ID Magnus knows this HiveSkills by: skills-executor migrate --registry-id ID (a key of MAGNUS_HIVESKILLS_DEPLOYMENTS_JSON)'
    if [[ "$magnus" != null ]]; then
      jq -e --arg registry "$registry" '.magnus.registries|has($registry)' <<< "$magnus" >/dev/null || hive_die "Magnus has no executor grant for registry $registry"
      issuer=$(jq -r '.magnus.issuer // empty' <<< "$magnus")
    else
      issuer=$(jq -r '.nativeMigration.browserIssuer // (.origin+"/api/oathweave")' "$HIVE_CONFIG")
    fi
    [[ -n "$issuer" ]] || hive_die 'Magnus verifies no Oathweave issuer (OATHWEAVE_ISSUER); this installation cannot use an Oathweave executor client'
    # A real target of the grant when one is known, so Magnus answers about it; else a name no grant has.
    target=$(jq -r '.skillsDeployment.targets[0].target // empty' "$HIVE_CONFIG")
    [[ -n "$target" || "$magnus" == null ]] || target=$(jq -r --arg registry "$registry" '.magnus.registries[$registry].targets[0] // empty' <<< "$magnus")
    target=${target:-hive-executor-probe}
  else
    registry=$(jq -r .registry "$journal"); issuer=$(jq -r .issuer "$journal"); target=$(jq -r .target "$journal")
  fi
  settings=$(hive_skills_executor_settings)

  printf 'Move the HiveSkills Magnus executor of installation %s (registry %s) from the static bearer to its Oathweave client %s:\n' "$HIVE_ID" "$registry" "$hive_skills_executor_client"
  printf '  1. Online backup of the installation; no service stops\n'
  printf '  2. On %s: the client and a generated secret in Oathweave, HiveSkills'"'"'s owner-only copy of it (Oathweave restarts)\n' "$skills_host"
  if [[ "$external" == true ]]; then printf '  3. The HIVESKILLS_SERVICE link: you add it to the external Magnus, then this command checks it\n'
  else printf '  3. On %s: the HIVESKILLS_SERVICE link in Magnus and its gateway (they restart)\n' "$magnus_host"; fi
  printf '  4. HiveSkills uses the client, keeping the static bearer as its fallback (HiveSkills restarts); Magnus must accept the token\n'
  printf '  5. The static bearer is retired: kept with the migration copies, then removed from HiveSkills%s\n' "$([[ "$external" == true ]] && printf '; you remove its digest from the external Magnus' || printf ' and from Magnus'"'"'s grant')"
  printf 'Every changed file is copied first; a failed step puts them all back. Journal: %s\n' "$journal"
  if [[ "$phase" != none ]]; then printf 'Continuing after step "%s".\n' "$phase"; fi
  if [[ "${HIVE_CONFIRMED:-false}" != true ]]; then
    [[ -t 0 ]] && hive_confirm 'Move the executor?' || hive_die 'Cancelled; nothing was changed. Unattended use needs --yes'
  fi

  if [[ "$phase" == none ]]; then
    migration="$(date -u +%Y%m%dT%H%M%SZ)-$(openssl rand -hex 4)"
    # The static bearer must work now: its answer is what the token must match.
    probe=$(hive_skills_executor_action "$skills_host" "$(jq -nc --arg migration "$migration" --arg target "$target" '{step:"verify",migration:$migration,target:$target}')") ||
      hive_die 'Magnus could not be asked through HiveSkills; nothing was changed'
    jq -e '.static!=null and .static.status!=401 and .static.status!=0' <<< "$probe" >/dev/null || hive_die "Magnus does not accept HiveSkills's static bearer now ($(jq -r '.static.status // "no answer"' <<< "$probe")); fix the executor first: nothing was changed"
    expected=$(jq -c .static <<< "$probe")
    install -d -m 700 -- "$(dirname -- "$journal")"
    hive_skills_executor_record '{schema:1,installation:$id,release:$release,migration:$migration,registry:$registry,issuer:$issuer,target:$target,external:$external,expected:$expected,phase:"started",startedAt:$now}' \
      --arg id "$HIVE_ID" --arg release "$HIVE_VERSION" --arg migration "$migration" --arg registry "$registry" --arg issuer "$issuer" --arg target "$target" \
      --argjson external "$external" --argjson expected "$expected" --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    phase=started
  fi
  migration=$(jq -r .migration "$journal"); expected=$(jq -c .expected "$journal")
  step() { # HOST STEP [EXTRA-JSON]
    local extra=${3:-'{}'}
    jq -nc --arg migration "$migration" --arg step "$2" --arg registry "$registry" --arg target "$target" --argjson extra "$extra" \
      '{step:$step,migration:$migration,registry:$registry,target:$target}+$extra' | { read -r request; hive_skills_executor_action "$1" "$request"; }
  }
  if [[ "$phase" == started ]]; then
    archive="pre-skills-executor-$(date -u +%Y%m%d%H%M%S)-$(openssl rand -hex 4)"
    ( HIVE_OPERATION=backup HIVE_ARCHIVE=$archive; hive_lifecycle backup ) || hive_die 'The backup before the move failed; nothing was changed. Repeat the command to continue'
    hive_skills_executor_record '.phase="backed-up" | .backup=$archive' --arg archive "$archive"
    phase=backed-up
  fi
  if [[ "$phase" == backed-up ]]; then
    step "$skills_host" identity >/dev/null || { hive_skills_executor_rollback_all 'the Oathweave client could not be created'; hive_die 'Nothing was moved; the static executor credential works as before'; }
    hive_skills_executor_record '.phase="identity"'
    phase=identity
  fi
  if [[ "$phase" == identity || "$phase" == link-pending ]]; then
    if [[ "$external" != true ]]; then
      step "$magnus_host" link >/dev/null || { hive_skills_executor_rollback_all 'the Magnus link could not be added'; hive_die 'Nothing was moved; the static executor credential works as before'; }
    fi
    probe=$(step "$skills_host" verify "$(jq -nc --argjson settings "$settings" '{oathweave:$settings}')") || probe='{}'
    if ! hive_skills_executor_accepted "$probe" "$expected"; then
      if [[ "$external" == true ]]; then
        hive_skills_executor_record '.phase="link-pending"'
        hive_skills_executor_external_steps "$registry" "$issuer" link
        printf 'Held: HiveSkills keeps using the static bearer until the link works. ./hive.sh skills-executor rollback --yes abandons the move.\n' >&2
        return 2
      fi
      hive_skills_executor_rollback_all "Magnus refused the Oathweave token ($(jq -r '[.oathweave.status // .tokenStatus // "no token", .oathweave.message // empty]|map(tostring)|join(": ")' <<< "$probe"))"
      hive_die 'Nothing was moved; the static executor credential works as before. See deployment/SKILLS_DEPLOYMENT.md#moving-an-existing-installation'
    fi
    hive_skills_executor_record '.phase="linked"'
    phase=linked
  fi
  if [[ "$phase" == linked ]]; then
    step "$skills_host" switch "$(jq -nc --argjson settings "$settings" '{oathweave:$settings}')" >/dev/null ||
      { hive_skills_executor_rollback_all 'HiveSkills could not be switched to its Oathweave client'; hive_die 'Nothing was moved; the static executor credential works as before'; }
    probe=$(step "$skills_host" verify) || probe='{}'
    hive_skills_executor_accepted "$probe" "$expected" ||
      { hive_skills_executor_rollback_all 'Magnus refused the token HiveSkills now sends'; hive_die 'Nothing was moved; the static executor credential works as before'; }
    hive_skills_executor_record '.phase="switched"'
    phase=switched
  fi
  if [[ "$phase" == switched ]]; then
    step "$skills_host" retire-static >/dev/null || { hive_skills_executor_rollback_all 'the static credential could not be retired from HiveSkills'; hive_die 'Nothing was moved; the static executor credential works as before'; }
    if [[ "$external" != true ]]; then
      step "$magnus_host" retire-grant >/dev/null || { hive_skills_executor_rollback_all "the static bearer could not be retired from Magnus's grant"; hive_die 'Nothing was moved; the static executor credential works as before'; }
    fi
    probe=$(step "$skills_host" verify) || probe='{}'
    hive_skills_executor_accepted "$probe" "$expected" ||
      { hive_skills_executor_rollback_all 'Magnus refused the token once the static bearer was retired'; hive_die 'Nothing was moved; the static executor credential works as before'; }
    hive_skills_executor_record '.phase="complete" | .completedAt=$now' --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    phase=complete
  fi
  printf '\nHiveSkills reaches Magnus with its Oathweave client %s; the static bearer is retired.\n' "$hive_skills_executor_client"
  printf '  Copies:  every changed file, the static bearer included, is in .skills-executor/%s on each changed host\n' "$migration"
  printf '  Backup:  %s was taken before any change\n' "$(jq -r '.backup // "?"' "$journal")"
  if [[ "$external" == true ]]; then hive_skills_executor_external_steps "$registry" "$issuer" retire; fi
}

hive_skills_executor_status() {
  local journal skills magnus_host
  journal=$(hive_skills_executor_journal)
  printf 'Installation %s\n' "$HIVE_ID"
  if [[ -f "$journal" ]]; then
    printf 'Migration: %s, step "%s" (registry %s%s)\n' "$(jq -r .migration "$journal")" "$(jq -r .phase "$journal")" "$(jq -r .registry "$journal")" "$(jq -r 'if .external then ", external Magnus" else "" end' "$journal")"
  else printf 'Migration: not started\n'; fi
  jq -e '.components.hiveskills!=null' "$HIVE_CONFIG" >/dev/null || return 0
  skills=$(hive_skills_executor_action "$(jq -r .components.hiveskills.host "$HIVE_CONFIG")" '{"step":"inspect"}') || hive_die 'HiveSkills could not be read'
  printf 'HiveSkills executor: %s\n' "$(jq -r '.hiveskills.executor as $e | if $e==null then "not configured" elif $e.oathweave and $e.credentialFile then "Oathweave client, static bearer as fallback" elif $e.oathweave then "Oathweave client only" else "static bearer only" end' <<< "$skills")"
  magnus_host=$(jq -r '.components.magnus.host // empty' "$HIVE_CONFIG")
  if [[ -n "$magnus_host" ]]; then
    hive_skills_executor_action "$magnus_host" '{"step":"inspect"}' | jq -r --arg client "$hive_skills_executor_client" '"Magnus link: " + (if (.magnus.links|length)>0 then "present" else "absent" end) + "; grants with a static bearer: " + ([.magnus.registries|to_entries[]|select(.value.staticSha256!=null)|.key]|if length==0 then "none" else join(", ") end)'
  fi
}

hive_skills_executor_rollback() {
  local journal
  journal=$(hive_skills_executor_journal)
  [[ -f "$journal" && ! -L "$journal" ]] || hive_die 'No executor migration was started for this installation'
  [[ $(jq -r .phase "$journal") != rolled-back ]] || { printf 'The executor migration was already rolled back.\n'; return 0; }
  if [[ "${HIVE_CONFIRMED:-false}" != true ]]; then
    [[ -t 0 ]] && hive_confirm 'Put every file the executor migration changed back?' || hive_die 'Cancelled; nothing was changed. Unattended use needs --yes'
  fi
  hive_skills_executor_rollback_all 'requested'
  printf 'HiveSkills uses the static executor credential again.\n'
  if jq -e '.external==true' "$journal" >/dev/null; then
    printf 'External Magnus: you may remove the %s link from MAGNUS_OATHWEAVE_IDENTITIES_JSON there; restore its tokenSha256 if you removed it.\n' "$hive_skills_executor_client"
  fi
}

hive_skills_executor_command() {
  case "${1:-}" in
    migrate) (($# == 1)) || hive_die "$hive_skills_executor_usage"; hive_skills_executor_migrate;;
    status) (($# == 1)) || hive_die "$hive_skills_executor_usage"; hive_skills_executor_status;;
    rollback) (($# == 1)) || hive_die "$hive_skills_executor_usage"; hive_skills_executor_rollback;;
    *) hive_die "$hive_skills_executor_usage";;
  esac
}
