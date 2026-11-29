#!/usr/bin/env bash
# The operator's Embermend grant follows the Embermend that runs next, on the host, after the
# pre-change backup: an upgrade into Embermend 0.7.0 or later (its migrate step) widens a grant that
# is exactly the reviewed one with jobs:recover, staged, journaled, moved and pinned like the other
# identity changes; a rollback to an earlier Embermend narrows it before activation, and refuses
# before anything stops when a hand-written grant still names it; a restore of an archive of such a
# release narrows it so its configuration matches the archive again. Only grants exactly as Hive
# writes them change. No containers are started.
set -Eeuo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
temporary=$(mktemp -d)
trap 'rm -rf -- "$temporary"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
die() { printf 'Held: %s\n' "$*" >&2; exit 1; }
source "$ROOT/scripts/suite/input-artifacts-host.sh"
source "$ROOT/scripts/suite/env-file-host.sh"
source "$ROOT/scripts/suite/initialize-migrations-host.sh"
eval "$(sed -n '/^tree_lines() {/,/^}/p;/^tree_digest() {/p;/^atomic_json() {/,/^}/p' "$ROOT/scripts/suite/host-runtime.sh")"
value() { sed -n "s/^$2=//p" "$1" | tail -1 | sed "s/^'\(.*\)'$/\1/"; }

plan=$(printf 'b%.0s' {1..64}) installation=example-suite
directory="$temporary/host"; config="$directory/config"
earlier='["read","evidence","assess","prepare","propose","publish-explanation","ingest","policy"]'
scope='{"installationId":"example-suite","applicationIds":[],"targetIds":[]}'
grants=$(jq -nc --argjson earlier "$earlier" --argjson scope "$scope" '[
  {subject:"fresh-operator",kind:"operator",permissions:$earlier,scope:$scope},
  {subject:"scoped-operator",kind:"operator",permissions:$earlier,scope:($scope+{applicationIds:["one-app"]})},
  {subject:"hand-operator",kind:"operator",permissions:["read","policy"],scope:$scope},
  {subject:"embermend-coordinator",kind:"coordinator",permissions:["read","evidence","assess","prepare","propose","publish-explanation"],scope:$scope}]')
widened=$(jq -c '.[0].permissions+=["jobs:recover"]' <<< "$grants")
setup() { # GRANTS [VALUE-AS-WRITTEN]
  rm -rf -- "$directory"; mkdir -p -m 700 "$config/.initializer"
  for name in embermend embermend-worker; do printf 'EMBERMEND_PORT=4180\nEMBERMEND_IDENTITY_GRANTS=%s\nEMBERMEND_WORKER_CONCURRENCY=2\n' "${2:-$1}" > "$config/$name.env"; done
  chmod 600 "$config/"*.env
  jq -n --arg c "$config" '{services:{embermend:{env_file:[($c+"/embermend.env")]},"embermend-worker":{env_file:[($c+"/embermend-worker.env")]}}}' > "$directory/candidate.json"
  cp "$directory/candidate.json" "$directory/compose.json"
  jq -n --arg c "$config" '{schema:1,phase:"complete",files:{($c+"/embermend.env"):"stale",($c+"/embermend-worker.env"):"stale"}}' > "$config/.initializer/receipt.json"
  pin_deployment_inputs "$directory/candidate.json"
}
request() { input=$(jq -nc --arg installation "$installation" --argjson want "$1" --arg operation "$2" '{installation:$installation,operation:$operation,placements:{embermend:{},"embermend-worker":{}}}+(if $want then {embermendJobsRecover:true} else {} end)'); }
pinned() { [[ $(deployment_inputs_digest "$directory/candidate.json") == "$(jq -r .sha256 "$directory/deployment-inputs.$plan.json")" ]]; }
recorded() { local file; for file in "$config/embermend.env" "$config/embermend-worker.env"; do jq -e --arg path "$file" --arg sha "$(sha256sum "$file" | cut -d ' ' -f1)" '.files[$path]==$sha' "$config/.initializer/receipt.json" >/dev/null || return 1; done; }

# An upgrade into Embermend 0.7.0: migrate widens the reviewed grant only, API and worker alike.
setup "$grants"; request true upgrade
(hive_memory_identity_relink "$directory/candidate.json" "$temporary/manifest.json") 2> "$temporary/log" || { cat "$temporary/log" >&2; fail 'The upgrade alignment failed'; }
for name in embermend embermend-worker; do [[ $(value "$config/$name.env" EMBERMEND_IDENTITY_GRANTS) == "$widened" ]] || fail "$name.env was not widened exactly"; done
grep -qx 'EMBERMEND_PORT=4180' "$config/embermend.env" && pinned && recorded || fail 'The widened files were not pinned and recorded, or another setting changed'
# The line is replaced where it is, unquoted as fresh setup wrote it, before the setting after it.
[[ $(sed -n 2p "$config/embermend.env") == "EMBERMEND_IDENTITY_GRANTS=$widened" && $(sed -n 3p "$config/embermend.env") == EMBERMEND_WORKER_CONCURRENCY=2 ]] || { cat "$config/embermend.env" >&2; fail 'The grant line moved or changed its quoting'; }
# Widening and then narrowing gives back exactly the bytes fresh setup wrote.
original=$(printf 'EMBERMEND_PORT=4180\nEMBERMEND_IDENTITY_GRANTS=%s\nEMBERMEND_WORKER_CONCURRENCY=2\n' "$grants" | sha256sum)
request false rollback
(hive_embermend_grant_rollback "$directory/candidate.json") 2>/dev/null || fail 'The narrowing after a widening failed'
for name in embermend embermend-worker; do [[ $(sha256sum < "$config/$name.env") == "$original" ]] || { cat "$config/$name.env" >&2; fail "$name.env is not byte for byte as fresh setup wrote it after a round trip"; }; done
request true upgrade
(hive_memory_identity_relink "$directory/candidate.json" "$temporary/manifest.json") 2>/dev/null || fail 'The second widening failed'
[[ ! -e "$directory/memory-identity.$plan.json" && -z $(find "$config" -name '*.memory-identity-staged*') ]] || fail 'Staged files or the journal were left'
grep -q 'now includes jobs:recover' "$temporary/log" || fail 'The change was not reported'
sums=$(sha256sum "$config/"*.env "$directory/deployment-inputs.$plan.json")
(hive_memory_identity_relink "$directory/candidate.json" "$temporary/manifest.json") 2>/dev/null || fail 'A repeat failed'
[[ $(sha256sum "$config/"*.env "$directory/deployment-inputs.$plan.json") == "$sums" ]] || fail 'A repeat changed something'
# An upgrade within Embermend before 0.7.0 changes nothing.
setup "$grants"; request false upgrade
(hive_memory_identity_relink "$directory/candidate.json" "$temporary/manifest.json") 2>/dev/null || fail 'An older Embermend failed'
[[ $(value "$config/embermend.env" EMBERMEND_IDENTITY_GRANTS) == "$grants" ]] || fail 'An older Embermend changed the grants'
# An edited input since staging stops the change instead of overwriting it.
setup "$grants"; request true upgrade; printf 'EXTRA=1\n' >> "$config/embermend.env"
if (hive_memory_identity_relink "$directory/candidate.json" "$temporary/manifest.json") 2>/dev/null; then fail 'A changed pinned input was overwritten'; fi

# A rollback to an earlier Embermend: refused before anything stops while a hand grant names it,
# then narrowed before activation.
setup "$(jq -c '.[2].permissions+=["jobs:recover"]' <<< "$widened")"; request false rollback
if (hive_embermend_grant_rollback_check "$directory/candidate.json") 2> "$temporary/log"; then fail 'A rollback with a hand grant naming jobs:recover was not stopped'; fi
grep -q 'hand-operator' "$temporary/log" && grep -q 'nothing was stopped' "$temporary/log" || { cat "$temporary/log" >&2; fail 'The refusal does not name the grant'; }
setup "$widened"; request false rollback
(hive_embermend_grant_rollback_check "$directory/candidate.json") || fail 'A rollback with only the reviewed grant was stopped'
(hive_embermend_grant_rollback "$directory/candidate.json") 2>/dev/null || fail 'The rollback alignment failed'
for name in embermend embermend-worker; do [[ $(value "$config/$name.env" EMBERMEND_IDENTITY_GRANTS) == "$grants" ]] || fail "$name.env was not narrowed exactly"; done
pinned && recorded || fail 'The narrowed files were not pinned and recorded'
# A rollback between releases that both know it changes nothing.
setup "$widened"; request true rollback
(hive_embermend_grant_rollback_check "$directory/candidate.json" && hive_embermend_grant_rollback "$directory/candidate.json") 2>/dev/null || fail 'A rollback to 0.7.0 failed'
[[ $(value "$config/embermend.env" EMBERMEND_IDENTITY_GRANTS) == "$widened" ]] || fail 'A rollback to 0.7.0 narrowed the grant'
# A crash after the first file moved: the rerun finishes exactly that change.
setup "$widened"; request false rollback
mkdir -p "$temporary/bin"; printf '#!/usr/bin/env bash\n/bin/mv "$@" || exit\nif [[ -e %q && "${!#}" == */config/embermend.env ]]; then rm -f -- %q; kill -KILL "$PPID"; fi\n' "$temporary/crash" "$temporary/crash" > "$temporary/bin/mv"; chmod +x "$temporary/bin/mv"
touch "$temporary/crash"
if (PATH="$temporary/bin:$PATH"; hive_embermend_grant_rollback "$directory/candidate.json") 2>/dev/null; then fail 'The crash fixture did not interrupt'; fi
[[ -f "$directory/memory-identity.$plan.json" ]] || fail 'The interrupted change left no journal'
(hive_embermend_grant_rollback "$directory/candidate.json") 2>/dev/null || fail 'The rerun did not finish the change'
for name in embermend embermend-worker; do [[ $(value "$config/$name.env" EMBERMEND_IDENTITY_GRANTS) == "$grants" ]] || fail "$name.env was not finished after the crash"; done
pinned && recorded && [[ ! -e "$directory/memory-identity.$plan.json" ]] || fail 'The rerun left the pin, the record or the journal behind'

# A restore of an archive of a release whose Embermend does not know jobs:recover.
setup "$grants"; request false restore
mkdir -p "$directory/releases/1.0.0" "$directory/backups/pre-upgrade"
jq -n '{components:{embermend:{version:"0.6.1"}}}' > "$directory/releases/1.0.0/manifest"
for name in embermend embermend-worker; do hive_identity_receipt_update "$config/$name.env"; done
backup="$directory/backups/pre-upgrade"
jq -n --arg sha "$(tree_digest "$config")" '{configSHA256:$sha,release:{version:"1.0.0"}}' > "$backup/receipt.json"
# The upgrade then widened the grant (as its migration step does) and recorded it.
request true upgrade; pin_deployment_inputs "$directory/candidate.json"
(hive_memory_identity_relink "$directory/candidate.json" "$temporary/manifest.json") 2>/dev/null || fail 'The fixture upgrade failed'
request false restore
[[ $(tree_digest "$config") != "$(jq -r .configSHA256 "$backup/receipt.json")" ]] || fail 'The fixture did not change the configuration'
(hive_embermend_grant_restore 1.0.0) 2> "$temporary/log" || { cat "$temporary/log" >&2; fail 'The restore alignment failed'; }
[[ $(tree_digest "$config") == "$(jq -r .configSHA256 "$backup/receipt.json")" ]] || fail 'The narrowed configuration does not match the archive'
[[ ! -e "$directory/restore-grants.$plan" ]] || fail 'The saved copies were left'
# An interrupted narrowing left its saved copies: the next run puts them back first, then narrows.
narrowed=$(cd "$config" && find . -type f -exec sha256sum {} + | sort)
saved="$directory/restore-grants.$plan"; mkdir -p -m 700 "$saved"
for name in embermend embermend-worker; do
  file="$config/$name.env"; key=$(printf '%s' "$file" | sha256sum | cut -d ' ' -f1)
  sed "s|^EMBERMEND_IDENTITY_GRANTS=.*|EMBERMEND_IDENTITY_GRANTS=$widened|" "$file" > "$saved/$key"; printf '%s' "$file" > "$saved/$key.path"
done
cp "$config/.initializer/receipt.json" "$saved/receipt.json"
(hive_embermend_grant_restore 1.0.0) 2> "$temporary/log" || { cat "$temporary/log" >&2; fail 'An interrupted narrowing was not resumed'; }
grep -q 'interrupted restore left' "$temporary/log" && [[ ! -e "$saved" && $(cd "$config" && find . -type f -exec sha256sum {} + | sort) == "$narrowed" ]] || fail 'The interrupted narrowing did not end as a complete one'
# An archive taken once the grant had changed (it holds the widened grant): the configuration check
# passes as it is, and after the restore the grant is narrowed for the restored release.
request true upgrade
for name in embermend embermend-worker; do sed -i "s|^EMBERMEND_IDENTITY_GRANTS=.*|EMBERMEND_IDENTITY_GRANTS=$widened|" "$config/$name.env"; hive_identity_receipt_update "$config/$name.env"; done
jq --arg sha "$(tree_digest "$config")" '.configSHA256=$sha' "$backup/receipt.json" > "$temporary/receipt" && mv "$temporary/receipt" "$backup/receipt.json"
request false restore
(hive_embermend_grant_restore 1.0.0 compare) 2>/dev/null && [[ $(tree_digest "$config") == "$(jq -r .configSHA256 "$backup/receipt.json")" ]] || fail 'A matching widened configuration was changed before the check'
# The restored receipt and its plan's pin name the deployment inputs as they were in the archive.
restored_plan=$(printf 'c%.0s' {1..64})
jq -n --arg plan "$restored_plan" --arg sha "$(deployment_inputs_digest "$directory/compose.json")" '{schema:1,version:"1.0.0",plan:$plan,deploymentInputSHA256:$sha}' > "$directory/receipt.json"
jq -n --arg sha "$(deployment_inputs_digest "$directory/compose.json")" '{schema:1,sha256:$sha}' > "$directory/deployment-inputs.$restored_plan.json"
(hive_embermend_grant_restore 1.0.0 after) 2>/dev/null && [[ $(value "$config/embermend.env" EMBERMEND_IDENTITY_GRANTS) == "$grants" && $(value "$config/embermend-worker.env" EMBERMEND_IDENTITY_GRANTS) == "$grants" ]] && recorded || fail 'The restored release did not get the narrow grant'
# They follow the narrowing, so admin-access and doctor see unchanged active inputs.
now=$(deployment_inputs_digest "$directory/compose.json")
[[ $(jq -r .deploymentInputSHA256 "$directory/receipt.json") == "$now" && $(jq -r .sha256 "$directory/deployment-inputs.$restored_plan.json") == "$now" ]] || fail 'The restored receipt or pin does not name the narrowed inputs'
rm -f "$directory/receipt.json" "$directory/deployment-inputs.$restored_plan.json"
grep -q 'hive_embermend_grant_restore "$(jq -r '"'"'.release.version // empty'"'"' "$backup/receipt.json")" after' "$ROOT/scripts/suite/host-runtime.sh" || fail 'Restore does not narrow after placing the archive'
jq -n --arg sha "$(tree_digest "$config")" '{configSHA256:$sha,release:{version:"1.0.0"}}' > "$backup/receipt.json"
# Configuration that differs otherwise is put back exactly, and restore refuses as before.
for name in embermend embermend-worker; do sed -i "s|^EMBERMEND_IDENTITY_GRANTS=.*|EMBERMEND_IDENTITY_GRANTS=$widened|" "$config/$name.env"; hive_identity_receipt_update "$config/$name.env"; done
printf 'other\n' > "$config/other.txt"
before=$(cd "$config" && find . -type f -exec sha256sum {} + | sort)
(hive_embermend_grant_restore 1.0.0) 2>/dev/null || fail 'The restore alignment failed on other changes'
[[ $(cd "$config" && find . -type f -exec sha256sum {} + | sort) == "$before" && ! -e "$directory/restore-grants.$plan" ]] || fail 'Other changes did not put every file back'
# An archive of a release that knows jobs:recover is left alone.
jq -n '{components:{embermend:{version:"0.7.0"}}}' > "$directory/releases/1.0.0/manifest"; rm "$config/other.txt"
(hive_embermend_grant_restore 1.0.0) 2>/dev/null && [[ $(value "$config/embermend.env" EMBERMEND_IDENTITY_GRANTS) == "$widened" ]] || fail 'A restore to 0.7.0 narrowed the grant'

# ---- The double-quoted, escaped form administrator access publication writes ("[{\"kind\":...}]"),
# on a line that is not the last. ----
escaped() { jq -Rr '@json' <<< "$1"; }
sums() { sha256sum "$config/embermend.env" "$config/embermend-worker.env"; }
# A grant narrowed by hand to three permissions: the upgrade reads it and leaves it byte for byte.
narrow=$(jq -nc --argjson scope "$scope" '[{kind:"operator",permissions:["read","evidence","assess"],scope:$scope,subject:"fake-operator"}]')
setup "$narrow" "$(escaped "$narrow")"; request true upgrade
grep -q '^EMBERMEND_IDENTITY_GRANTS="\[{\\"kind\\":\\"operator\\"' "$config/embermend.env" || fail 'The fixture is not the escaped double-quoted form'
before=$(sums)
(hive_memory_identity_relink "$directory/candidate.json" "$temporary/manifest.json") 2> "$temporary/log" || { cat "$temporary/log" >&2; fail 'The upgrade refused a double-quoted grant'; }
[[ $(sums) == "$before" ]] && ! grep -q 'now includes' "$temporary/log" && pinned || fail 'The upgrade changed a hand-narrowed double-quoted grant'
# The reviewed grant written that way widens in its own quoting, and narrows back byte for byte.
setup "$grants" "$(escaped "$grants")"; request true upgrade
before=$(sums)
(hive_memory_identity_relink "$directory/candidate.json" "$temporary/manifest.json") 2>/dev/null || fail 'The double-quoted reviewed grant was not widened'
[[ $(sed -n 2p "$config/embermend.env") == "EMBERMEND_IDENTITY_GRANTS=$(escaped "$widened")" && $(sed -n 3p "$config/embermend.env") == EMBERMEND_WORKER_CONCURRENCY=2 ]] || { cat "$config/embermend.env" >&2; fail 'The widened grant lost its double quotes or moved'; }
pinned && recorded || fail 'The widened double-quoted files were not pinned and recorded'
request false rollback
(hive_embermend_grant_rollback_check "$directory/candidate.json" && hive_embermend_grant_rollback "$directory/candidate.json") 2>/dev/null || fail 'The double-quoted grant was not narrowed for the rollback'
[[ $(sums) == "$before" ]] || { cat "$config/embermend.env" >&2; fail 'Widen then narrow of a double-quoted grant is not byte-exact'; }
# The rollback check reads it: a hand grant there that names jobs:recover stops the rollback.
hand=$(jq -c '.[2].permissions+=["jobs:recover"]' <<< "$widened")
setup "$hand" "$(escaped "$hand")"; request false rollback
if (hive_embermend_grant_rollback_check "$directory/candidate.json") 2> "$temporary/log"; then fail 'A double-quoted hand grant naming jobs:recover did not stop the rollback'; fi
grep -q 'hand-operator' "$temporary/log" || { cat "$temporary/log" >&2; fail 'The refusal does not name the double-quoted grant'; }
# Restore narrowing: an archive with the double-quoted reviewed grant matches again after the upgrade
# widened it.
setup "$grants" "$(escaped "$grants")"; request false restore
mkdir -p "$directory/releases/1.0.0" "$directory/backups/pre-upgrade"
jq -n '{components:{embermend:{version:"0.6.1"}}}' > "$directory/releases/1.0.0/manifest"
for name in embermend embermend-worker; do hive_identity_receipt_update "$config/$name.env"; done
backup="$directory/backups/pre-upgrade"
jq -n --arg sha "$(tree_digest "$config")" '{configSHA256:$sha,release:{version:"1.0.0"}}' > "$backup/receipt.json"
request true upgrade; pin_deployment_inputs "$directory/candidate.json"
(hive_memory_identity_relink "$directory/candidate.json" "$temporary/manifest.json") 2>/dev/null || fail 'The double-quoted fixture upgrade failed'
request false restore
[[ $(tree_digest "$config") != "$(jq -r .configSHA256 "$backup/receipt.json")" ]] || fail 'The double-quoted fixture did not change the configuration'
(hive_embermend_grant_restore 1.0.0) 2> "$temporary/log" || { cat "$temporary/log" >&2; fail 'The restore narrowing refused a double-quoted grant'; }
[[ $(tree_digest "$config") == "$(jq -r .configSHA256 "$backup/receipt.json")" ]] || fail 'The narrowed double-quoted configuration does not match the archive'
# A hand-narrowed double-quoted grant in a restored configuration is left alone.
setup "$narrow" "$(escaped "$narrow")"; request false restore
mkdir -p "$directory/releases/1.0.0" "$directory/backups/pre-upgrade"
jq -n '{components:{embermend:{version:"0.6.1"}}}' > "$directory/releases/1.0.0/manifest"
before=$(sums)
(hive_embermend_grant_restore 1.0.0 after) 2>/dev/null && [[ $(sums) == "$before" ]] || fail 'The restore changed a hand-narrowed double-quoted grant'

# Wired after the pre-change backup: migrate (upgrade), activate (rollback), compatibility (the check
# before quiesce) and restore; the controller no longer changes the grant before quiescing.
grep -q 'hive_embermend_grant_stage "$1"' "$ROOT/scripts/suite/initialize-migrations-host.sh" &&
  grep -q 'then hive_embermend_grant_rollback "$directory/candidate.$plan.json"' "$ROOT/scripts/suite/host-runtime.sh" &&
  grep -q 'then hive_embermend_grant_rollback_check "$directory/candidate.$plan.json"' "$ROOT/scripts/suite/host-runtime.sh" &&
  grep -q 'then hive_embermend_grant_restore "$(jq' "$ROOT/scripts/suite/host-runtime.sh" &&
  grep -q 'initialize-migrations-host.sh' <(sed -n '/^hive_action() {/,/^}/p' "$ROOT/scripts/suite/lifecycle.sh") || fail 'The host steps are not wired'
! grep -q 'embermend_grants_provision' "$ROOT/scripts/suite/lifecycle.sh" || fail 'The controller still changes the grant before the pre-change backup'
printf 'Passed: the operator Embermend grant gains jobs:recover after the pre-change backup of an upgrade into Embermend 0.7.0, loses it before a rollback or restore to an earlier one, refuses a rollback a hand grant would break, survives a crash mid-change, and only the exact reviewed grant changes, in the quoting of its line, double-quoted escaped grants included.\n'
