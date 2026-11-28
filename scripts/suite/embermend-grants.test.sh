#!/usr/bin/env bash
# The operator's Embermend grant follows the pinned Embermend: install and upgrade into Embermend
# 0.7.0 or later widen a grant that is exactly the earlier reviewed list with jobs:recover, in the
# API and worker environments alike; a rollback to an earlier Embermend narrows it back; any other
# grant, and every other setting, stays byte for byte. No containers are started.
set -Eeuo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
export HIVE_ROOT=$ROOT
temporary=$(mktemp -d)
trap 'rm -rf -- "$temporary"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
hive_die() { printf 'Hive: %s\n' "$*" >&2; exit 1; }
source "$ROOT/scripts/suite/embermend-grants.sh"
value() { sed -n "s/^$2=//p" "$1" | tail -1 | sed "s/^'\(.*\)'$/\1/"; }
directory="$temporary/hosts/control"; cfg="$directory/config"
mkdir -p -m 700 "$cfg/.initializer"
jq -n --arg d "$directory" '{installation:"example-suite",hosts:{control:{target:"local",directory:$d}},components:{embermend:{host:"control"},"embermend-worker":{host:"control"}},agents:[],inference:[]}' > "$temporary/installation.json"
export HIVE_CONFIG=$temporary/installation.json HIVE_ID=example-suite
hive_host() {
  jq -c --arg host "$1" --arg action "$HIVE_HOST_ACTION" --argjson embermendGrants "${HIVE_EMBERMEND_GRANTS_INPUT:-null}" \
    '{directory:.hosts[$host].directory,host:$host,action:$action,embermendGrants:$embermendGrants,placements:(.components|with_entries(select(.value.host==$host)))}' "$HIVE_CONFIG" | bash -c "$2"
}
earlier='["read","evidence","assess","prepare","propose","publish-explanation","ingest","policy"]'
scope='{"installationId":"example-suite","applicationIds":[],"targetIds":[]}'
grants=$(jq -nc --argjson earlier "$earlier" --argjson scope "$scope" '[
  {subject:"fresh-operator",kind:"operator",permissions:$earlier,scope:$scope},
  {subject:"hand-operator",kind:"operator",permissions:["read","policy"],scope:$scope},
  {subject:"embermend-coordinator",kind:"coordinator",permissions:["read","evidence","assess","prepare","propose","publish-explanation"],scope:$scope}]')
for name in embermend embermend-worker; do printf "EMBERMEND_PORT=4180\nEMBERMEND_IDENTITY_GRANTS='%s'\n" "$grants" > "$cfg/$name.env"; done
chmod 600 "$cfg/"*.env
jq -n --arg d "$cfg" '{schema:1,phase:"complete",files:{($d+"/embermend.env"):"stale",($d+"/embermend-worker.env"):"stale"}}' > "$cfg/.initializer/receipt.json"
release() { jq -n --arg v "$1" '{components:{embermend:{version:$v}}}' > "$temporary/release.json"; export HIVE_MANIFEST=$temporary/release.json; }
# The controller's own gate decides; load it once.
unset -f hive_embermend_jobs_recover
eval "$(sed -n '/^hive_embermend_jobs_recover() {$/,/^}$/p' "$ROOT/scripts/suite/controller.sh")"
for version in 0.6.1 0.6.9; do
  release "$version"
  ! hive_embermend_jobs_recover || fail "Embermend $version was taken for jobs:recover"
  hive_embermend_grants_provision 2> "$temporary/log" || { cat "$temporary/log" >&2; fail 'An Embermend before 0.7.0 failed'; }
  [[ $(value "$cfg/embermend.env" EMBERMEND_IDENTITY_GRANTS) == "$grants" ]] || fail "Embermend $version changed the grants"
done
release 0.7.0
hive_embermend_grants_provision 2> "$temporary/log" || { cat "$temporary/log" >&2; fail 'Widening failed'; }
grep -q 'now include embermend jobs:recover (embermend.env, embermend-worker.env)' "$temporary/log" || fail 'The change was not reported'
for name in embermend embermend-worker; do
  value "$cfg/$name.env" EMBERMEND_IDENTITY_GRANTS | jq -e --argjson earlier "$earlier" --argjson before "$grants" '
    .[0].permissions==($earlier+["jobs:recover"]) and .[1:]==$before[1:]' >/dev/null || fail "$name.env was not widened exactly"
  grep -qx 'EMBERMEND_PORT=4180' "$cfg/$name.env" && [[ $(stat -c %a "$cfg/$name.env") == 600 ]] || fail "$name.env lost a setting or its mode"
  jq -e --arg path "$cfg/$name.env" --arg sha "$(sha256sum "$cfg/$name.env" | cut -d ' ' -f1)" '.files[$path]==$sha' "$cfg/.initializer/receipt.json" >/dev/null || fail "The receipt does not follow $name.env"
done
cmp -s "$cfg/embermend.env" "$cfg/embermend-worker.env" || fail 'The API and worker grants differ'
cp "$cfg/embermend.env" "$temporary/widened.env"
release 1.0.0
hive_embermend_grants_provision 2> "$temporary/log" || fail 'A repeat failed'
cmp -s "$cfg/embermend.env" "$temporary/widened.env" && [[ ! -s "$temporary/log" ]] || fail 'A repeat changed the grants'
# A rollback to an Embermend that refuses the permission narrows it back.
release 0.6.1
hive_embermend_grants_provision 2> "$temporary/log" || fail 'Narrowing failed'
for name in embermend embermend-worker; do [[ $(value "$cfg/$name.env" EMBERMEND_IDENTITY_GRANTS) == "$grants" ]] || fail "$name.env was not narrowed back"; done
grep -q 'no longer include' "$temporary/log" || fail 'The narrowing was not reported'
# Wired into install, upgrade and rollback.
grep -q 'install|upgrade|rollback) hive_embermend_grants_provision' "$ROOT/scripts/suite/lifecycle.sh" && grep -q 'embermendGrants:\$embermendGrants' "$ROOT/scripts/suite/host-request.jq" &&
  grep -q 'source "$HIVE_ROOT/scripts/suite/embermend-grants.sh"' "$ROOT/hive.sh" || fail 'The step is not wired'
# Without Embermend nothing runs.
jq 'del(.components.embermend,.components["embermend-worker"])' "$temporary/installation.json" > "$temporary/none.json"
HIVE_CONFIG=$temporary/none.json hive_embermend_grants_provision || fail 'An installation without Embermend failed'
printf 'Passed: the operator Embermend grant gains jobs:recover from Embermend 0.7.0 and loses it on a rollback, exactly the reviewed lists only, API and worker alike.\n'
