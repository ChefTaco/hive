#!/usr/bin/env bash
# A lifecycle transaction that fails in its read-only checks (stage, compatibility, preflight)
# closes as aborted, and the next plan proceeds. From quiescence on, it stays open for recovery.
set -Eeuo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
temporary=$(mktemp -d)
trap 'rm -rf -- "$temporary"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
directory="$temporary/install"
mkdir -p "$directory" "$temporary/bin"
printf '#!/usr/bin/env bash\nexit 0\n' > "$temporary/bin/docker"; chmod 700 "$temporary/bin/docker"
export PATH="$temporary/bin:$PATH"
printf '{"installation":"example-suite","host":"control","uuid":"fixture"}' > "$directory/installation.json"
script=''
for file in ownership-host.sh public-runtime.sh integrity-host.sh input-artifacts-host.sh native-initialization-host.sh adapters-host.sh inference-registration.sh env-file-host.sh initialize-migrations-host.sh host-runtime.sh; do
  script+=$(cat "$ROOT/scripts/suite/$file")$'\n'
done
host() { # ACTION PLAN [STEP] [OPERATION]
  jq -nc --arg directory "$directory" --arg action "$1" --arg plan "$2" --arg step "${3:-}" --arg operation "${4:-upgrade}" \
    --arg archive "${ARCHIVE:-}" '{directory:$directory,installation:"example-suite",host:"control",action:$action,plan:$plan,version:"0.1.0",archive:$archive,operation:$operation,abortStep:$step,agents:[],inference:[],placements:{}}' |
    bash <(printf '%s\n' "$script") > "$temporary/host.log" 2>&1
}
phase() { jq -r .phase "$directory/transaction.json"; }
id() { printf '%064d' "$1"; }

# An abort in each read-only check closes the transaction, keeps its record, and lets the next plan in.
plan=0
for step in stage compatibility adapters-preflight; do
  plan=$((plan + 1)); previous=$plan
  host prepare "$(id "$plan")" || { cat "$temporary/host.log" >&2; fail 'prepare failed'; }
  [[ $(phase) == prepared ]] || fail 'prepare did not open the transaction'
  host abort "$(id "$plan")" "$step" || { cat "$temporary/host.log" >&2; fail "A failed $step did not abort"; }
  jq -e --arg step "$step" '.phase=="aborted" and .abortedStep==$step and (.abortedAt|test("^[0-9-]+T"))' "$directory/transaction.json" >/dev/null || fail "The $step abort was not recorded"
  jq -e '.phase=="aborted"' "$directory/aborted-transaction.$(id "$plan").json" >/dev/null || fail 'The aborted transaction record was not kept'
  # The same plan may run again, and so may a new one.
  host prepare "$(id "$previous")" && [[ $(phase) == prepared ]] || fail 'The aborted plan could not run again'
  host abort "$(id "$previous")" "$step" || fail 'The repeated plan could not abort again'
done
plan=$((plan + 1))
host prepare "$(id "$plan")" && [[ $(phase) == prepared ]] || fail 'A new plan could not start after an abort'

# Only the read-only checks abort, and only the open plan.
for step in '' activate quiesce migrate; do
  if host abort "$(id "$plan")" "$step"; then fail "A step '$step' aborted the transaction"; fi
done
if host abort "$(id 99)" stage; then fail 'Another plan aborted this transaction'; fi
[[ $(phase) == prepared ]] || fail 'A refused abort changed the transaction'

# The pre-change archive an open transaction took stays named through its later phases, so a rerun
# after a hold continues from it; another plan, operation or a closed transaction names none.
cp "$directory/transaction.json" "$temporary/transaction.before"
jq '.archive="pre-upgrade-20261128000000-0123abcd"' "$directory/transaction.json" > "$temporary/next" && mv "$temporary/next" "$directory/transaction.json"
host hold "$(id "$plan")" || { cat "$temporary/host.log" >&2; fail 'hold failed'; }
jq -e '.phase=="recovery-required" and .archive=="pre-upgrade-20261128000000-0123abcd"' "$directory/transaction.json" >/dev/null || fail 'A later phase lost the archive'
host transaction-archive "$(id "$plan")" && [[ $(tail -n 1 "$temporary/host.log") == pre-upgrade-20261128000000-0123abcd ]] || fail 'The open transaction does not name its archive'
host transaction-archive "$(id 98)" && [[ ! -s "$temporary/host.log" ]] || fail 'Another plan was given the archive'
host transaction-archive "$(id "$plan")" '' rollback && [[ ! -s "$temporary/host.log" ]] || fail 'Another operation was given the archive'
# The archive it recorded is gone: backup refuses instead of retaking it from the changed state.
if ARCHIVE=pre-upgrade-20261128000000-0123abcd host backup "$(id "$plan")"; then fail 'A missing recorded archive was taken again'; fi
grep -q 'that this transaction took is missing' "$temporary/host.log" && [[ ! -e "$directory/backups/pre-upgrade-20261128000000-0123abcd" ]] || { cat "$temporary/host.log" >&2; fail 'The missing archive was not refused clearly'; }
(
  source "$ROOT/scripts/suite/lifecycle.sh"
  hive_die() { printf 'Hive: %s\n' "$*" >&2; exit 1; }
  printf '{"hosts":{"control":{"target":"local","directory":"/opt/hive"}}}\n' > "$temporary/config.json"
  HIVE_CONFIG=$temporary/config.json HIVE_ARCHIVE='' HIVE_ROOT=$ROOT
  for stub in hive_registry_provision hive_memory_credential_provision hive_audit_collection_provision hive_security_inventory_provision hive_registry_refresh_ingress hive_doctor hive_stage hive_native_begin_all hive_registry_begin hive_registry_complete hive_checklist_report hive_install_summary hive_initialize; do eval "$stub() { :; }"; done
  hive_all() { printf '%s %s\n' "$1" "$HIVE_ARCHIVE" >> "$temporary/calls"; }
  hive_transaction_archive() { printf 'pre-upgrade-20261128000000-0123abcd\n'; }
  : > "$temporary/calls"; (HIVE_OPERATION=upgrade hive_lifecycle upgrade) > /dev/null 2>&1 || exit 1
  grep -qx 'backup pre-upgrade-20261128000000-0123abcd' "$temporary/calls" || exit 2
  # Nothing to continue: a new archive.
  hive_transaction_archive() { :; }
  : > "$temporary/calls"; (HIVE_OPERATION=upgrade hive_lifecycle upgrade) > /dev/null 2>&1 || exit 3
  grep -Eqx 'backup pre-upgrade-[0-9]{14}-[0-9a-f]{8}' "$temporary/calls" && ! grep -qx 'backup pre-upgrade-20261128000000-0123abcd' "$temporary/calls" || exit 4
  # An archive of another operation is not continued.
  hive_transaction_archive() { printf 'pre-rollback-20261128000000-0123abcd\n'; }
  : > "$temporary/calls"; (HIVE_OPERATION=upgrade hive_lifecycle upgrade) > /dev/null 2>&1 || exit 5
  ! grep -q 'pre-rollback' "$temporary/calls" || exit 6
) || fail "A rerun after a hold did not continue from its first archive (status $?)"
cp "$temporary/transaction.before" "$directory/transaction.json"

# Anything that changed the host keeps the transaction open for recovery.
touch "$directory/bootstrap.$(id "$plan").json"
if host abort "$(id "$plan")" stage; then fail 'A plan that initialized data aborted'; fi
rm "$directory/bootstrap.$(id "$plan").json"
mkdir -p "$directory/agents/agent-1"; touch "$directory/agents/agent-1/run.$(id "$plan").new"
if host abort "$(id "$plan")" stage; then fail 'A plan that staged an agent aborted'; fi
rm -r "$directory/agents"
printf '{"version":"0.1.0","plan":"%s"}' "$(id "$plan")" > "$directory/receipt.json"
if host abort "$(id "$plan")" stage; then fail 'An active plan aborted'; fi
rm "$directory/receipt.json"

# A repeated install of the same file and release has the plan of the install before it, whose
# initialization receipt, staged agent files and activation receipt are still on the host (after
# uninstall without --purge, say). A failed read-only check of the repeat still aborts; only what
# this transaction wrote or changed keeps it open.
host abort "$(id "$plan")" stage || { cat "$temporary/host.log" >&2; fail 'The open plan could not abort before its repeat'; }
repeat=$(id "$plan")
printf '{"schema":1,"plan":"%s","phase":"ready"}\n' "$repeat" > "$directory/bootstrap.$repeat.json"
mkdir -p "$directory/agents/agent-1"; printf 'run\n' > "$directory/agents/agent-1/run.$repeat"; printf 'ok\n' > "$directory/agents/agent-1/preflight.$repeat.log"
printf '{"version":"0.1.0","plan":"%s"}' "$repeat" > "$directory/receipt.json"
host prepare "$repeat" "" install || { cat "$temporary/host.log" >&2; fail 'A repeated install could not start'; }
jq -e '.earlierPlanFiles|map(.path)|sort==(["agents/agent-1/preflight.'"$repeat"'.log","agents/agent-1/run.'"$repeat"'","bootstrap.'"$repeat"'.json","receipt.json"]|sort)' "$directory/transaction.json" >/dev/null ||
  { cat "$directory/transaction.json" >&2; fail 'The repeated install did not record what the install before it left'; }
host abort "$repeat" stage install || { cat "$temporary/host.log" >&2; fail 'A repeated install was held for files the install before it left'; }
[[ $(phase) == aborted ]] || fail 'The repeated install did not abort'
# What the open transaction itself changed or added still holds it.
host prepare "$repeat" "" install || fail 'The repeated install could not start again'
printf '{"schema":1,"plan":"%s","phase":"started"}\n' "$repeat" > "$directory/bootstrap.$repeat.json"
if host abort "$repeat" stage install; then fail 'A repeat that changed the initialization receipt aborted'; fi
grep -q 'This plan initialized data' "$temporary/host.log" || fail 'The changed initialization receipt was not the reason'
printf '{"schema":1,"plan":"%s","phase":"ready"}\n' "$repeat" > "$directory/bootstrap.$repeat.json"
touch "$directory/agents/agent-1/candidate.$repeat.json"
if host abort "$repeat" stage install; then fail 'A repeat that staged a new agent file aborted'; fi
rm "$directory/agents/agent-1/candidate.$repeat.json"
printf 'changed\n' > "$directory/agents/agent-1/run.$repeat"
if host abort "$repeat" stage install; then fail 'A repeat that changed a staged agent file aborted'; fi
printf 'run\n' > "$directory/agents/agent-1/run.$repeat"
printf '{"version":"0.1.0","plan":"%s","changed":true}' "$repeat" > "$directory/receipt.json"
if host abort "$repeat" stage install; then fail 'A repeat that rewrote the activation receipt aborted'; fi
printf '{"version":"0.1.0","plan":"%s"}' "$repeat" > "$directory/receipt.json"
host abort "$repeat" stage install || { cat "$temporary/host.log" >&2; fail 'Restored earlier files still held the repeat'; }
# A transaction recorded before this check (no earlierPlanFiles) keeps the strict refusal.
host prepare "$repeat" "" install || fail 'The repeated install could not start a third time'
jq 'del(.earlierPlanFiles)' "$directory/transaction.json" > "$temporary/next.json"; mv "$temporary/next.json" "$directory/transaction.json"
if host abort "$repeat" stage install; then fail 'A transaction without its earlier files record aborted over them'; fi
jq '.phase="aborted"' "$directory/transaction.json" > "$temporary/next.json"; mv "$temporary/next.json" "$directory/transaction.json"
rm -rf "$directory/agents" "$directory/bootstrap.$repeat.json" "$directory/receipt.json"
host prepare "$(id "$plan")" && [[ $(phase) == prepared ]] || fail 'The plan could not start after the repeat'

# From quiescence on, recovery is unchanged: no abort, and no other plan starts.
host quiesce "$(id "$plan")" || { cat "$temporary/host.log" >&2; fail 'quiesce failed'; }
[[ $(phase) == quiesced ]] || fail 'quiesce did not record its phase'
if host abort "$(id "$plan")" stage; then fail 'A quiesced transaction aborted'; fi
grep -q 'needs recovery' "$temporary/host.log" || fail 'The quiesced refusal does not say recovery is needed'
if host prepare "$(id 98)"; then fail 'A new plan started over a quiesced transaction'; fi
grep -q 'A different transaction requires recovery' "$temporary/host.log" || fail 'The refusal of a new plan changed'
[[ $(phase) == quiesced ]] || fail 'A refused plan changed the transaction'

# The controller aborts every host it prepared, and only those, then fails with the reason.
controller() { # FAILING_STEP
  (
    export HIVE_ROOT=$ROOT
    source "$ROOT/scripts/suite/controller.sh"; source "$ROOT/scripts/suite/lifecycle.sh"
    HIVE_CONFIG=$temporary/config.json HIVE_PLAN_DIGEST=fixture HIVE_MANIFEST=/dev/null HIVE_SIGNATURE=/dev/null HIVE_TRUST_KEY=/dev/null
    hive_render() { printf '{"services":{}}\n'; }
    hive_transfer() { :; }
    docker() { :; }
    hive_action() {
      printf '%s %s %s\n' "$1" "$2" "${HIVE_ABORT_STEP:-}" >> "$actions_log"
      [[ "$2" != "$failing" || "$1" != beta ]]
    }
    failing=$1 actions_log=$temporary/actions.log
    hive_stage
  ) > "$temporary/controller.log" 2>&1
}
jq -n '{hosts:{alpha:{target:"local"},beta:{target:"local"},gamma:{target:"local"}}}' > "$temporary/config.json"
for step in stage compatibility adapters-preflight; do
  : > "$temporary/actions.log"
  if controller "$step"; then fail "hive_stage passed a failed $step"; fi
  grep -q 'closed as aborted' "$temporary/controller.log" || { cat "$temporary/controller.log" >&2; fail "A failed $step did not report the abort"; }
  [[ $(grep -c " abort $step\$" "$temporary/actions.log") == 2 ]] && grep -q "^alpha abort $step\$" "$temporary/actions.log" && grep -q "^beta abort $step\$" "$temporary/actions.log" || { cat "$temporary/actions.log" >&2; fail "The $step abort did not reach exactly the prepared hosts"; }
  ! grep -q '^gamma' "$temporary/actions.log" || fail 'A host that was never prepared was touched'
done
: > "$temporary/actions.log"
if controller prepare; then fail 'hive_stage passed a failed prepare'; fi
! grep -q ' abort ' "$temporary/actions.log" || fail 'A failed prepare aborted a transaction'
# migrate-native prepare's staging keeps its own recovery: nothing is aborted.
: > "$temporary/actions.log"
jq '.nativeMigration={}' "$temporary/config.json" > "$temporary/native.json"; cp "$temporary/config.json" "$temporary/plain.json"; cp "$temporary/native.json" "$temporary/config.json"
if HIVE_NATIVE_STAGING=true HIVE_OPERATION=install controller stage; then fail 'hive_stage passed a failed migration stage'; fi
! grep -q ' abort ' "$temporary/actions.log" || fail 'A native migration transaction was aborted'
grep -q 'HIVE_NATIVE_STAGING=true hive_stage' "$ROOT/scripts/suite/migrate-native.sh" || fail 'migrate-native prepare no longer marks its staging'
# An installation migrated earlier keeps its nativeMigration record; its upgrade aborts like any other.
: > "$temporary/actions.log"
if HIVE_OPERATION=upgrade controller stage; then fail 'hive_stage passed a failed stage of a migrated installation'; fi
cp "$temporary/plain.json" "$temporary/config.json"
grep -q 'closed as aborted' "$temporary/controller.log" || { cat "$temporary/controller.log" >&2; fail 'A migrated installation did not abort its failed stage'; }
grep -q '^alpha abort stage$' "$temporary/actions.log" && grep -q '^beta abort stage$' "$temporary/actions.log" || { cat "$temporary/actions.log" >&2; fail 'A migrated installation left a prepared host open'; }

# Before anything stops, compatibility reads every environment value the later steps (migrate,
# activate, post-upgrade) read: the grant written double-quoted and escaped, as administrator access
# writes it, passes; a value Compose would read differently, or JSON of the wrong type, refuses the
# upgrade and the rollback while the transaction is still only prepared.
reset_transaction() { rm -f "$directory/transaction.json"; }
reset_transaction
env_plan=$(id 77)
mkdir -p -m 700 "$directory/config"
env_grants='[{"kind":"operator","permissions":["read","evidence","assess"],"scope":{"installationId":"example-suite","applicationIds":[],"targetIds":[]},"subject":"fake-operator"}]'
jq -n --arg file "$directory/config/embermend.env" '{services:{embermend:{image:("example.com/embermend@sha256:"+("0"*64)),env_file:[$file]},"embermend-worker":{image:("example.com/embermend@sha256:"+("0"*64)),env_file:[{path:$file}]}}}' > "$directory/candidate.$env_plan.json"
jq -n '{components:{embermend:{},"embermend-worker":{}}}' > "$directory/manifest.$env_plan.json"
grant_line() { printf 'EMBERMEND_PORT=4180\nEMBERMEND_IDENTITY_GRANTS=%s\nEMBERMEND_WORKER_CONCURRENCY=2\n' "$1" > "$directory/config/embermend.env"; chmod 600 "$directory/config/embermend.env"; }
for operation in upgrade rollback; do
  reset_transaction
  host prepare "$env_plan" '' "$operation" || { cat "$temporary/host.log" >&2; fail "prepare failed for the $operation"; }
  grant_line "$(jq -Rr '@json' <<< "$env_grants")"
  host compatibility "$env_plan" '' "$operation" || { cat "$temporary/host.log" >&2; fail "A double-quoted escaped grant stopped the $operation"; }
  grant_line '"[{\"kind\":\"operator\",\"note\":\"a\nb\"}]"'
  if host compatibility "$env_plan" '' "$operation"; then fail "The $operation went on with a grant Hive cannot read as Compose does"; fi
  grep -q '(EMBERMEND_IDENTITY_GRANTS): its double-quoted value has a backslash escape' "$temporary/host.log" && grep -q 'Nothing was stopped or changed' "$temporary/host.log" || { cat "$temporary/host.log" >&2; fail 'The unreadable grant was not named'; }
  grant_line "'{\"kind\":\"operator\"}'"
  if host compatibility "$env_plan" '' "$operation"; then fail "The $operation went on with a grant that is not a JSON array"; fi
  grep -q 'EMBERMEND_IDENTITY_GRANTS in .* is not a JSON array' "$temporary/host.log" || { cat "$temporary/host.log" >&2; fail 'The wrong JSON type was not named'; }
  # The file itself: a byte that is not UTF-8 on another line, or a NUL byte, is refused too.
  grant_line "$(jq -Rr '@json' <<< "$env_grants")"; printf 'SMTP_PASSWORD=caf\xe9\n' >> "$directory/config/embermend.env"
  if host compatibility "$env_plan" '' "$operation"; then fail "The $operation went on with an environment file that is not UTF-8"; fi
  grep -q 'embermend.env is not valid UTF-8' "$temporary/host.log" || { cat "$temporary/host.log" >&2; fail 'The invalid UTF-8 file was not named'; }
  [[ $(phase) == prepared ]] || fail "The refused $operation moved past prepared"
done
host abort "$env_plan" compatibility rollback || { cat "$temporary/host.log" >&2; fail 'The refused compatibility check did not abort'; }
printf 'Passed: read-only-check failures abort and keep their record, the next plan proceeds, a repeated install aborts over the unchanged files of the install before it, host changes or quiescence keep the transaction for recovery, and an environment value the later steps cannot read refuses the upgrade before anything stops.\n'
