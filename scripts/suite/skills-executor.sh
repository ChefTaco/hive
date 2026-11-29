#!/usr/bin/env bash
# hive.sh skills-executor migrate|status|rollback: moves an existing installation's HiveSkills
# Magnus executor from the static bearer onto the registry's own Oathweave client,
# hiveskills-magnus-executor, as fresh setup configures it from suite 3.17.0 (deployment/
# SKILLS_DEPLOYMENT.md#moving-an-existing-installation). Magnus (from the release after 3.6.0)
# accepts both credentials side by side and HiveSkills (after 1.11.1) prefers the token and falls
# back to the static bearer, so nothing stops while it moves:
#   1. the static bearer, read as HiveSkills reads it, must reach Magnus for a real target, and
#      Magnus names the registry it takes it for; then an online backup
#   2. identity: the Oathweave machine client, a generated secret and HiveSkills's copy of it
#   3. link: the HIVESKILLS_SERVICE link in Magnus and its gateway; for an external Magnus, the
#      exact entry the operator adds there, then the command waits (exit status 2) until it is
#   4. a token fetched inside HiveSkills must reach Magnus for the same registry and target
#   5. switch: HiveSkills's executor gains its oathweave settings, the static credential stays
#   6. the same check through HiveSkills's own settings, and no fallback in HiveSkills's log
#   7. retire: the static credentialFile and its file go from HiveSkills, and tokenSha256 from
#      Magnus's grant (an external Magnus: the operator removes it), then the token alone must work
# Magnus accepted a credential only when it answers as Magnus 4.0.0 does after authorize()
# (routes/hiveskills.ts): the target's registry, a job that was never admitted, or a target outside
# or unavailable in that registry's grant. A 5xx, HIVESKILLS_UNCONFIGURED or an answer without a
# Magnus error code is never acceptance. The journal beside the installation file names the step
# reached; a repeat continues from it, and every step only completes what is not yet as wanted. A
# failed step puts every changed file back on every host (rollback), so the static bearer works as
# before. A held external link is not a failure, nor is a busy host (exit status 75 from the host
# step): the command stops and is repeated.

hive_skills_executor_client=hiveskills-magnus-executor
hive_skills_executor_usage='Use: skills-executor migrate [--registry-id ID] [--target TARGET] [--yes] | status | rollback [--yes]'
# Magnus 4.0.0's answers once authorize() accepted the credential, and how to name any answer.
hive_skills_executor_defs='
  def authorized: (.status==404 and .code=="NOT_FOUND" and .message=="Job has not been admitted") or
    (.status==403 and .code=="FORBIDDEN" and .message=="Target is outside this registry executor grant") or
    (.status==409 and (.code=="TARGET_UNAVAILABLE" or .code=="JOB_BINDING_CONFLICT"));
  def names($target): .status==200 and (.registryId|type=="string") and .target==$target;
  def unreachable: .status==0 or .status>=500 or (.status!=200 and .code==null);
  def describe: if .status==0 then "no answer" else ([(.status|tostring), .code, .message]|map(select(.!=null))|join(" ")) end;
  def why: [.[]|.target,.job] as $all |
    if ($all|length)==0 then "no target was asked"
    elif any($all[]; .code=="HIVESKILLS_UNCONFIGURED") then "Magnus has no valid HiveSkills executor configuration (HIVESKILLS_UNCONFIGURED)"
    elif any($all[]; unreachable) then "Magnus did not answer as Magnus does (" + (first($all[]|select(unreachable))|describe) + ")"
    elif any($all[]; .status==401 or (.status==403 and (.message // ""|test("executor link or permission|no HiveSkills executor grant")))) then
      "Magnus refused the credential (" + (first($all[]|select(.status==401 or .status==403))|describe) + ")"
    else "no target answered for a registry (" + ([$all[]|describe]|unique|join("; ")) + ")" end;'

hive_skills_executor_action() { # HOST REQUEST
  local result status=0
  result=$(HIVE_HOST_ACTION=skills-executor HIVE_SKILLS_EXECUTOR_INPUT=$2 hive_host "$1" "$(cat "$HIVE_ROOT/scripts/suite/env-file-host.sh" "$HIVE_ROOT/scripts/suite/ownership-host.sh" "$HIVE_ROOT/scripts/suite/input-artifacts-host.sh" "$HIVE_ROOT/scripts/suite/skills-executor-host.sh")") || status=$?
  ((status == 0)) || return "$status"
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
# Whether Magnus took the token for REGISTRY and TARGET, as it took the static bearer; with LOGS,
# also that HiveSkills logged no fallback to the static bearer since its switch.
hive_skills_executor_accepted() { # PROBE REGISTRY TARGET [logs]
  jq -e --arg registry "$2" --arg target "$3" --arg logs "${4:-}" "$hive_skills_executor_defs"'
    .token!=null and .token.error==null and (.token.answers[$target] // null) as $answer | $answer!=null and
    ($answer.target|names($target) and .registryId==$registry) and ($answer.job|authorized) and ($logs=="" or .fallbacks==0)' <<< "$1" >/dev/null
}
hive_skills_executor_refusal() { # PROBE REGISTRY TARGET
  jq -r --arg registry "$2" --arg target "$3" "$hive_skills_executor_defs"'
    (.token.answers[$target] // null) as $answer |
    if .token==null then "no token was asked for"
    elif .token.error!=null then .token.error
    elif $answer==null then "Magnus was not asked about target " + $target
    elif ($answer.target|names($target)) and $answer.target.registryId!=$registry then
      "Magnus took the token for registry " + $answer.target.registryId + ", not " + $registry + ": the link'"'"'s localUserId must be " + $registry
    elif $answer.target.status==403 and $answer.target.message=="Target is outside this registry executor grant" then
      "Magnus took the token for a registry other than " + $registry + ", whose grant lacks target " + $target + ": the link'"'"'s localUserId must be " + $registry
    elif ($answer.target|names($target)) and ($answer.job|authorized) then
      (if .fallbacks==null then "HiveSkills'"'"'s log could not be read to confirm that it uses the token"
       else "HiveSkills fell back to the static bearer \(.fallbacks) time(s) since it was switched" end)
    else {($target):$answer}|why end' <<< "$1"
}
# A busy host refused the step (exit status 75) and changed nothing: stop without a rollback.
# Any other failure rolls everything back to the static bearer.
hive_skills_executor_failed() { # STATUS REASON
  if (($1 == 75)); then hive_die 'Another controller command or an open suite transaction holds a host; this step changed nothing. Repeat ./hive.sh skills-executor migrate once it is done'; fi
  hive_skills_executor_rollback_all "$2"
  hive_die 'Nothing was moved; the static executor credential works as before. See deployment/SKILLS_DEPLOYMENT.md#moving-an-existing-installation'
}

# Every host decides first (restore-check, which writes nothing); only when every file on every
# host can come back is anything restored, so a refusal never leaves HiveSkills on the static
# bearer while Magnus has already lost its digest.
hive_skills_executor_rollback_all() { # REASON
  local journal host result status request
  journal=$(hive_skills_executor_journal)
  printf 'Rolling back to the static executor credential: %s\n' "$1" >&2
  while IFS= read -r host; do
    status=0
    result=$(hive_skills_executor_action "$host" "$(jq -nc --arg migration "$(jq -r .migration "$journal")" '{step:"restore-check",migration:$migration}')") || status=$?
    ((status != 75)) || hive_die "The rollback could not start: another controller command or an open suite transaction holds $host. Nothing was restored on any host; repeat ./hive.sh skills-executor rollback --yes once it is done"
    ((status == 0)) || hive_die "The rollback was refused on $host before anything was restored on any host (see above); the move stays at step \"$(jq -r .phase "$journal")\". Put that setting back as the migration wrote it, or restore it by hand from the copy named, then repeat ./hive.sh skills-executor rollback --yes"
  done < <(hive_skills_executor_hosts)
  while IFS= read -r host; do
    status=0
    request=$(jq -nc --arg migration "$(jq -r .migration "$journal")" '{step:"restore",migration:$migration}')
    result=$(hive_skills_executor_action "$host" "$request") || status=$?
    ((status == 0)) || hive_die "The rollback stopped on $host$([[ $status != 75 ]] || printf ' (busy: another controller command)'); every changed file is kept in .skills-executor/$(jq -r .migration "$journal") there. Repeat: ./hive.sh skills-executor rollback --yes"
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
# The static bearer's source: skills-prepare copied skillsDeployment.executor.credentialFile into
# HiveSkills, so it is still a working bearer wherever Magnus keeps its digest.
hive_skills_executor_source_steps() {
  local source
  source=$(jq -r '.skillsDeployment.executor.credentialFile // empty' "$HIVE_CONFIG")
  [[ -n "$source" ]] || return 0
  printf 'Remove "credentialFile" from skillsDeployment.executor in %s, and delete (or rotate) its source token %s on host %s: skills-prepare refuses while the installation file still names it.\n' \
    "${HIVE_OPERATOR_CONFIG:-$HIVE_CONFIG}" "$source" "$(jq -r .components.hiveskills.host "$HIVE_CONFIG")"
}
# Whether the live state is the completed move: HiveSkills on its client alone and, with a
# suite-managed Magnus, the link in place and no static digest in the registry's grant.
hive_skills_executor_live_complete() { # SKILLS MAGNUS REGISTRY
  jq -e '.hiveskills.executor as $e | $e!=null and $e.oathweave!=null and $e.credentialFile==null' <<< "$1" >/dev/null || return 1
  [[ "$2" == null ]] || jq -e --arg registry "$3" '(.magnus.links|length)>0 and (.gateway==null or (.gateway.links|length)>0) and (.magnus.registries[$registry].staticSha256==null)' <<< "$2" >/dev/null
}
hive_skills_executor_describe() { # SKILLS
  jq -r '.hiveskills.executor as $e | if $e==null then "not configured" elif $e.oathweave and $e.credentialFile then "Oathweave client, static bearer as fallback" elif $e.oathweave then "Oathweave client only" else "static bearer only" end' <<< "$1"
}

hive_skills_executor_migrate() {
  local journal phase migration registry requested external skills_host magnus_host target settings probe chosen archive issuer skills magnus status candidates discover since reason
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

  # What runs now, read only.
  skills=$(hive_skills_executor_action "$skills_host" '{"step":"inspect"}') || hive_die "The HiveSkills executor on $skills_host could not be read; nothing was changed"
  magnus='null'
  if [[ "$external" != true ]]; then
    magnus=$(hive_skills_executor_action "$magnus_host" '{"step":"inspect"}') || hive_die "Magnus on $magnus_host could not be read; nothing was changed"
  fi
  if [[ "$phase" == complete ]]; then
    if hive_skills_executor_live_complete "$skills" "$magnus" "$(jq -r .registry "$journal")"; then
      printf 'HiveSkills already reaches Magnus with its Oathweave client (moved %s). ./hive.sh skills-executor status checks it.\n' "$(jq -r '.completedAt // "?"' "$journal")"
      hive_skills_executor_source_steps
      return 0
    fi
    # A restore or a hand edit since: the live state decides, and the move starts again from it.
    printf 'The journal says the move completed, but HiveSkills now uses: %s. Starting again from what runs now.\n' "$(hive_skills_executor_describe "$skills")" >&2
    mv -T -- "$journal" "$journal.stale-$(date -u +%Y%m%d%H%M%S)"; phase=none
  fi
  if [[ "$phase" == rolled-back ]]; then
    mv -T -- "$journal" "$journal.rolled-back-$(date -u +%Y%m%d%H%M%S)"; phase=none
  fi
  jq -e '.hiveskills.executor!=null' <<< "$skills" >/dev/null || hive_die 'HiveSkills has no Magnus executor (HIVE_SKILLS_MAGNUS_EXECUTOR_JSON); there is nothing to move. Configure deployments first (deployment/SKILLS_DEPLOYMENT.md)'
  settings=$(hive_skills_executor_settings)
  if [[ "$phase" == none ]]; then
    jq -e '.hiveskills.executor.credentialFile!=null' <<< "$skills" >/dev/null || hive_die 'HiveSkills has no static executor credential to move from'
    jq -e '.hiveskills.staticSha256!=null' <<< "$skills" >/dev/null || hive_die "HiveSkills's static executor credentialFile ($(jq -r .hiveskills.executor.credentialFile <<< "$skills")) is not a regular file under its /config; move it there first: nothing was changed"
    jq -e --argjson settings "$settings" '.hiveskills.executor.oathweave==null or .hiveskills.executor.oathweave==$settings' <<< "$skills" >/dev/null ||
      hive_die 'HiveSkills already has other oathweave executor settings than this command writes; reconcile them by hand'
    requested=${HIVE_SKILLS_EXECUTOR_REGISTRY:-$(jq -r '.skillsDeployment.registryId // empty' "$HIVE_CONFIG")}
    [[ -z "$requested" || "$requested" =~ ^[a-z0-9][a-z0-9-]{1,62}$ ]] || hive_die "Invalid registry ID $requested"
    # Real targets to ask Magnus about: the one named, else the installation file's, a suite
    # Magnus's grants and the enabled targets of HiveSkills's own store.
    if [[ -n "${HIVE_SKILLS_EXECUTOR_TARGET:-}" ]]; then
      [[ "$HIVE_SKILLS_EXECUTOR_TARGET" =~ ^[a-z0-9][a-z0-9-]{1,62}$ ]] || hive_die "Invalid target $HIVE_SKILLS_EXECUTOR_TARGET"
      candidates=$(jq -nc --arg target "$HIVE_SKILLS_EXECUTOR_TARGET" '[$target]'); discover=false
    else
      candidates=$(jq -c --argjson magnus "$magnus" --arg registry "$requested" '[(.skillsDeployment.targets // [])[].target] +
        (if $magnus==null then [] else [$magnus.magnus.registries|to_entries[]|select($registry=="" or .key==$registry)|.value.targets[]] end)|unique' "$HIVE_CONFIG")
      discover=true
    fi
    migration="$(date -u +%Y%m%dT%H%M%SZ)-$(openssl rand -hex 4)"
    # The static bearer must work now, and Magnus names the registry it takes it for.
    status=0
    probe=$(hive_skills_executor_action "$skills_host" "$(jq -nc --arg migration "$migration" --argjson targets "$candidates" --argjson discover "$discover" '{step:"verify",migration:$migration,useStatic:true,useToken:false,targets:$targets,discover:$discover}')") || status=$?
    ((status != 75)) || hive_die 'Another controller command or an open suite transaction holds the HiveSkills host; nothing was changed. Repeat the command once it is done'
    ((status == 0)) || hive_die 'Magnus could not be asked through HiveSkills; nothing was changed'
    jq -e '.static!=null and .static.error==null' <<< "$probe" >/dev/null || hive_die "HiveSkills cannot read its static credential as it reads it ($(jq -r '.static.error // "not asked"' <<< "$probe")); nothing was changed"
    [[ $(jq '.targets|length' <<< "$probe") != 0 ]] || hive_die 'No target to ask Magnus about: name one of the registry'"'"'s targets with --target TARGET (a key of its MAGNUS_HIVESKILLS_DEPLOYMENTS_JSON targets); nothing was changed'
    chosen=$(jq -c "$hive_skills_executor_defs"'[.static.answers|to_entries[]|select(.key as $t|(.value.target|names($t)) and (.value.job|authorized))|{target:.key,registry:.value.target.registryId}]|first // empty' <<< "$probe")
    if [[ -z "$chosen" ]]; then
      reason=$(jq -r "$hive_skills_executor_defs"'.static.answers|why' <<< "$probe")
      [[ "$reason" != 'no target answered'* ]] || hive_die "Magnus names no registry for HiveSkills's static bearer with any of $(jq -r '.targets|join(", ")' <<< "$probe"): $reason. Name an available target of the registry with --target TARGET; nothing was changed"
      hive_die "Magnus does not accept HiveSkills's static bearer now for any of $(jq -r '.targets|join(", ")' <<< "$probe"): $reason. Fix the executor first; nothing was changed"
    fi
    registry=$(jq -r .registry <<< "$chosen"); target=$(jq -r .target <<< "$chosen")
    [[ "$registry" =~ ^[a-z0-9][a-z0-9-]{1,62}$ ]] || hive_die 'Magnus named an invalid registry ID; nothing was changed'
    [[ -z "$requested" || "$requested" == "$registry" ]] || hive_die "Magnus takes HiveSkills's static bearer for registry $registry, not $requested; nothing was changed"
    if [[ "$magnus" != null ]]; then
      jq -e --arg registry "$registry" '.magnus.registries|has($registry)' <<< "$magnus" >/dev/null || hive_die "Magnus on $magnus_host has no executor grant for registry $registry; is the installation's Magnus the one HiveSkills reaches? Nothing was changed"
      issuer=$(jq -r '.magnus.issuer // empty' <<< "$magnus")
    else
      issuer=$(jq -r '.nativeMigration.browserIssuer // (.origin+"/api/oathweave")' "$HIVE_CONFIG")
    fi
    [[ -n "$issuer" ]] || hive_die 'Magnus verifies no Oathweave issuer (OATHWEAVE_ISSUER); this installation cannot use an Oathweave executor client'
  else
    migration=$(jq -r .migration "$journal"); registry=$(jq -r .registry "$journal"); issuer=$(jq -r .issuer "$journal"); target=$(jq -r .target "$journal")
  fi

  printf 'Move the HiveSkills Magnus executor of installation %s (registry %s, checked with target %s) from the static bearer to its Oathweave client %s:\n' "$HIVE_ID" "$registry" "$target" "$hive_skills_executor_client"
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
    install -d -m 700 -- "$(dirname -- "$journal")"
    hive_skills_executor_record '{schema:1,installation:$id,release:$release,migration:$migration,registry:$registry,issuer:$issuer,target:$target,external:$external,phase:"started",startedAt:$now}' \
      --arg id "$HIVE_ID" --arg release "$HIVE_VERSION" --arg migration "$migration" --arg registry "$registry" --arg issuer "$issuer" --arg target "$target" \
      --argjson external "$external" --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    phase=started
  fi
  step() { # HOST STEP [EXTRA-JSON]
    local extra=${3:-'{}'}
    jq -nc --arg migration "$migration" --arg step "$2" --arg registry "$registry" --arg target "$target" --argjson extra "$extra" \
      '{step:$step,migration:$migration,registry:$registry,target:$target,targets:[$target]}+$extra' | { read -r request; hive_skills_executor_action "$1" "$request"; }
  }
  if [[ "$phase" == started ]]; then
    archive="pre-skills-executor-$(date -u +%Y%m%d%H%M%S)-$(openssl rand -hex 4)"
    ( HIVE_OPERATION=backup HIVE_ARCHIVE=$archive; hive_lifecycle backup ) || hive_die 'The backup before the move failed; nothing was changed. Repeat the command to continue'
    hive_skills_executor_record '.phase="backed-up" | .backup=$archive' --arg archive "$archive"
    phase=backed-up
  fi
  if [[ "$phase" == backed-up ]]; then
    step "$skills_host" identity >/dev/null || hive_skills_executor_failed $? 'the Oathweave client could not be created'
    hive_skills_executor_record '.phase="identity"'
    phase=identity
  fi
  if [[ "$phase" == identity || "$phase" == link-pending ]]; then
    if [[ "$external" != true ]]; then
      step "$magnus_host" link >/dev/null || hive_skills_executor_failed $? 'the Magnus link could not be added'
    fi
    status=0; probe=$(step "$skills_host" verify "$(jq -nc --argjson settings "$settings" '{oathweave:$settings}')") || status=$?
    ((status != 75)) || hive_skills_executor_failed 75 busy
    ((status == 0)) || probe='{"token":{"error":"the probe could not run in the HiveSkills container"}}'
    if ! hive_skills_executor_accepted "$probe" "$registry" "$target"; then
      if [[ "$external" == true ]]; then
        hive_skills_executor_record '.phase="link-pending" | .heldBecause=$reason' --arg reason "$(hive_skills_executor_refusal "$probe" "$registry" "$target")"
        printf 'Not yet: %s.\n' "$(hive_skills_executor_refusal "$probe" "$registry" "$target")" >&2
        hive_skills_executor_external_steps "$registry" "$issuer" link
        printf 'Held: HiveSkills keeps using the static bearer until the link works. ./hive.sh skills-executor rollback --yes abandons the move.\n' >&2
        return 2
      fi
      hive_skills_executor_failed 1 "Magnus did not accept the Oathweave token: $(hive_skills_executor_refusal "$probe" "$registry" "$target")"
    fi
    hive_skills_executor_record '.phase="linked" | del(.heldBecause)'
    phase=linked
  fi
  if [[ "$phase" == linked ]]; then
    jq -e '.switchedAt!=null' "$journal" >/dev/null || hive_skills_executor_record '.switchedAt=$now' --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    since=$(jq -r .switchedAt "$journal")
    step "$skills_host" switch "$(jq -nc --argjson settings "$settings" '{oathweave:$settings}')" >/dev/null || hive_skills_executor_failed $? 'HiveSkills could not be switched to its Oathweave client'
    status=0; probe=$(step "$skills_host" verify "$(jq -nc --arg since "$since" '{logsSince:$since}')") || status=$?
    ((status == 0)) || hive_skills_executor_failed "$status" 'the token check after the switch could not run'
    hive_skills_executor_accepted "$probe" "$registry" "$target" logs ||
      hive_skills_executor_failed 1 "the token HiveSkills now sends was not proven: $(hive_skills_executor_refusal "$probe" "$registry" "$target")"
    hive_skills_executor_record '.phase="switched"'
    phase=switched
  fi
  if [[ "$phase" == switched ]]; then
    since=$(jq -r .switchedAt "$journal")
    step "$skills_host" retire-static >/dev/null || hive_skills_executor_failed $? 'the static credential could not be retired from HiveSkills'
    if [[ "$external" != true ]]; then
      step "$magnus_host" retire-grant >/dev/null || hive_skills_executor_failed $? "the static bearer could not be retired from Magnus's grant"
    fi
    status=0; probe=$(step "$skills_host" verify "$(jq -nc --arg since "$since" '{logsSince:$since}')") || status=$?
    ((status == 0)) || hive_skills_executor_failed "$status" 'the token check after the retirement could not run'
    hive_skills_executor_accepted "$probe" "$registry" "$target" logs ||
      hive_skills_executor_failed 1 "Magnus did not accept the token once the static bearer was retired: $(hive_skills_executor_refusal "$probe" "$registry" "$target")"
    hive_skills_executor_record '.phase="complete" | .completedAt=$now' --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    phase=complete
  fi
  printf '\nHiveSkills reaches Magnus with its Oathweave client %s; the static bearer is retired.\n' "$hive_skills_executor_client"
  printf '  Copies:  every changed file, the static bearer included, is in .skills-executor/%s on each changed host\n' "$migration"
  printf '  Backup:  %s was taken before any change\n' "$(jq -r '.backup // "?"' "$journal")"
  printf '  Oathweave is now required: while it is down, HiveSkills cannot deploy skills, with no fallback.\n'
  if [[ "$external" == true ]]; then hive_skills_executor_external_steps "$registry" "$issuer" retire; fi
  hive_skills_executor_source_steps
}

hive_skills_executor_status() {
  local journal skills magnus=null magnus_host phase=none
  journal=$(hive_skills_executor_journal)
  printf 'Installation %s\n' "$HIVE_ID"
  if [[ -f "$journal" ]]; then
    phase=$(jq -r .phase "$journal")
    printf 'Migration: %s, step "%s" (registry %s, target %s%s)\n' "$(jq -r .migration "$journal")" "$phase" "$(jq -r .registry "$journal")" "$(jq -r .target "$journal")" "$(jq -r 'if .external then ", external Magnus" else "" end' "$journal")"
  else printf 'Migration: not started\n'; fi
  jq -e '.components.hiveskills!=null' "$HIVE_CONFIG" >/dev/null || return 0
  skills=$(hive_skills_executor_action "$(jq -r .components.hiveskills.host "$HIVE_CONFIG")" '{"step":"inspect"}') || hive_die 'HiveSkills could not be read'
  printf 'HiveSkills executor: %s\n' "$(hive_skills_executor_describe "$skills")"
  magnus_host=$(jq -r '.components.magnus.host // empty' "$HIVE_CONFIG")
  if [[ -n "$magnus_host" ]]; then
    magnus=$(hive_skills_executor_action "$magnus_host" '{"step":"inspect"}') || hive_die 'Magnus could not be read'
    jq -r '"Magnus link: " + (if (.magnus.links|length)>0 then "present" else "absent" end) + "; grants with a static bearer: " + ([.magnus.registries|to_entries[]|select(.value.staticSha256!=null)|.key]|if length==0 then "none" else join(", ") end)' <<< "$magnus"
  fi
  case "$phase" in
    complete)
      if hive_skills_executor_live_complete "$skills" "$magnus" "$(jq -r .registry "$journal")"; then
        if jq -e '.external==true' "$journal" >/dev/null; then
          printf 'Pending on the external Magnus, unless done: '; hive_skills_executor_external_steps "$(jq -r .registry "$journal")" "$(jq -r .issuer "$journal")" retire
        fi
        if jq -e '.skillsDeployment.executor.credentialFile!=null' "$HIVE_CONFIG" >/dev/null; then printf 'Pending: '; hive_skills_executor_source_steps; fi
      else
        printf 'The live state differs from the completed journal (a restore or a hand edit since): ./hive.sh skills-executor migrate starts again from what runs now.\n'
      fi;;
    link-pending)
      printf 'Held: %s.\n' "$(jq -r '.heldBecause // "the token was not accepted yet"' "$journal")"
      hive_skills_executor_external_steps "$(jq -r .registry "$journal")" "$(jq -r .issuer "$journal")" link;;
    none|rolled-back) ;;
    *) printf 'Unfinished: ./hive.sh skills-executor migrate continues it; rollback --yes undoes it.\n';;
  esac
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
