#!/usr/bin/env bash
set -Eeuo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
temporary=$(mktemp -d)
trap 'rm -rf -- "$temporary"' EXIT
export HIVE_ROOT=$ROOT
source "$ROOT/scripts/suite/controller.sh"
source "$ROOT/scripts/suite/test-catalog.sh"
cp "$ROOT/examples/installation.json" "$temporary/installation.json"
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
reject() { if ( "$@" ) > "$temporary/result" 2>&1; then fail 'Unsafe input was accepted'; fi; }
"$ROOT/hive.sh" plan --config "$temporary/installation.json" > "$temporary/plan"
jq -e '.components.emberpath.environmentConfigured and (.components.emberpath|has("envFile")|not)' "$temporary/plan" >/dev/null
# A withdrawn release (releases/ withdraws 3.17.0 with refuse and 3.14.0 with a warning) is refused
# on every path to it: the installation file's release, and a custom manifest without --release.
# Use a checkout without a matching signed controller digest to select the configuration's
# release. A release checkout intentionally prefers its own version to a stale configuration.
fallback="$temporary/config-release"
mkdir -p "$fallback"
cp -a "$ROOT"/{hive.sh,scripts,releases,trust,deployment,examples} "$fallback/"
printf '\n# Unreleased controller fixture.\n' >> "$fallback/hive.sh"
jq '.release="3.17.0"' "$temporary/installation.json" > "$temporary/withdrawn.json"
for command in plan upgrade rollback install; do
  reject "$fallback/hive.sh" "$command" --config "$temporary/withdrawn.json" --non-interactive --yes
  grep -q 'Release 3.17.0 was withdrawn: .* Use 3.17.1 instead' "$temporary/result" || { cat "$temporary/result" >&2; fail "$command ran the withdrawn release of the installation file"; }
done
HIVE_ALLOW_WITHDRAWN_RELEASE=3.17.0 "$fallback/hive.sh" plan --config "$temporary/withdrawn.json" > /dev/null 2> "$temporary/result" || { cat "$temporary/result" >&2; fail 'The override did not plan the withdrawn release'; }
grep -q 'warning: release 3.17.0 was withdrawn' "$temporary/result" || fail 'The override did not warn'
HIVE_WITHDRAWN_CHECKED=3.17.0 reject "$fallback/hive.sh" plan --config "$temporary/withdrawn.json"
jq '.release="3.14.0"' "$temporary/installation.json" > "$temporary/warned.json"
"$fallback/hive.sh" plan --config "$temporary/warned.json" > /dev/null 2> "$temporary/result" || fail 'A warned release was refused'
[[ $(grep -c 'warning: release 3.14.0 was withdrawn' "$temporary/result") == 1 ]] || fail 'A warned release did not warn exactly once'
"$ROOT/hive.sh" plan --config "$temporary/warned.json" --release 3.14.0 > /dev/null 2> "$temporary/result" || fail 'A warned --release was refused'
[[ $(grep -c 'warning: release 3.14.0 was withdrawn' "$temporary/result") == 1 ]] || fail 'The launcher and the controller both warned'
reject "$ROOT/hive.sh" install --config "$temporary/installation.json" --non-interactive
reject "$ROOT/hive.sh" install --config "$temporary/installation.json" --non-interactive --yes
reject "$ROOT/hive.sh" plan --non-interactive
reject "$ROOT/hive.sh" plan --config
jq '.hosts.control.target="-oProxyCommand=example"' "$temporary/installation.json" > "$temporary/bad.json"
reject "$ROOT/hive.sh" plan --config "$temporary/bad.json"
jq '.hosts.control.directory="/opt/../../"' "$temporary/installation.json" > "$temporary/bad.json"
reject "$ROOT/hive.sh" plan --config "$temporary/bad.json"
openssl genpkey -algorithm ED25519 -out "$temporary/private" >/dev/null 2>&1
openssl pkey -in "$temporary/private" -pubout -out "$temporary/public" >/dev/null 2>&1
jq -n --slurpfile c "$temporary/installation.json" '{schema:1,version:"0.1.0",profiles:{core:($c[0].components|keys),full:($c[0].components|keys)},components:($c[0].components|map_values({image:("example.com/synthetic@sha256:"+("0"*64)),service:{user:"1000:1000",healthcheck:{test:["CMD","true"]}}}))} | .components.hivexui.kind="static-ui" | .components.ingress.kind="ingress"' > "$temporary/release.json"
hive_test_catalog "$temporary/release.json"
openssl pkeyutl -sign -inkey "$temporary/private" -rawin -in "$temporary/release.json" -out "$temporary/release.sig"
# A custom signed manifest without --release names its release itself; a withdrawn one is refused.
jq '.version="3.17.0"' "$temporary/release.json" > "$temporary/withdrawn-release.json"
openssl pkeyutl -sign -inkey "$temporary/private" -rawin -in "$temporary/withdrawn-release.json" -out "$temporary/withdrawn-release.sig"
for command in plan upgrade rollback; do
  reject "$ROOT/hive.sh" "$command" --config "$temporary/installation.json" --manifest "$temporary/withdrawn-release.json" --signature "$temporary/withdrawn-release.sig" --trust-key "$temporary/public" --non-interactive --yes
  grep -q 'Release 3.17.0 was withdrawn' "$temporary/result" || { cat "$temporary/result" >&2; fail "$command ran a withdrawn custom manifest without --release"; }
done
"$ROOT/hive.sh" plan --config "$temporary/installation.json" --manifest "$temporary/release.json" --signature "$temporary/release.sig" --trust-key "$temporary/public" > /dev/null 2> "$temporary/result" || { cat "$temporary/result" >&2; fail 'A custom manifest of a release that is not withdrawn was refused'; }
HIVE_CONFIG=$temporary/installation.json HIVE_VERSION=0.1.0
HIVE_MANIFEST=$temporary/release.json HIVE_SIGNATURE=$temporary/release.sig HIVE_TRUST_KEY=$temporary/public
hive_validate
hive_manifest
hive_render control > "$temporary/compose.json"
jq -e '.services.emberpath.env_file[0]=="/opt/hive/config/emberpath.env" and .services.emberpath.cap_drop==["ALL"] and (.services.emberpath|has("privileged")|not)' "$temporary/compose.json" >/dev/null
# Every rendered service, datastores and the static UI included, has a bounded log.
jq -e '(.services|length)>0 and all(.services[]; .logging=={driver:"json-file",options:{"max-size":"10m","max-file":"3"}})' "$temporary/compose.json" >/dev/null || fail 'A rendered service has no bounded container log'
jq '.containerLogs={maxSize:"50m",maxFiles:5}' "$temporary/installation.json" > "$temporary/logs.json"
( HIVE_CONFIG=$temporary/logs.json; hive_validate; hive_render control ) > "$temporary/logs.compose.json" || fail 'Configured container logs were refused'
jq -e 'all(.services[]; .logging=={driver:"json-file",options:{"max-size":"50m","max-file":"5"}})' "$temporary/logs.compose.json" >/dev/null || fail 'The configured container log bounds were not rendered'
[[ $(jq -Sc 'del(.services[].logging)' "$temporary/compose.json") == "$(jq -Sc 'del(.services[].logging)' "$temporary/logs.compose.json")" ]] || fail 'Container log settings changed more than the logging of each service'
for patch in '.containerLogs={maxSize:"0m"}' '.containerLogs={maxSize:"10"}' '.containerLogs={maxSize:"1g"}' '.containerLogs={maxSize:10}' '.containerLogs={maxFiles:0}' '.containerLogs={maxFiles:21}' '.containerLogs={maxFiles:2.5}' '.containerLogs={maxFiles:"3"}' '.containerLogs={driver:"none"}' '.containerLogs="10m"'; do
  jq "$patch" "$temporary/installation.json" > "$temporary/bad-logs.json"
  if ( HIVE_CONFIG=$temporary/bad-logs.json; hive_validate ) > "$temporary/result" 2>&1; then fail "Invalid container log settings were accepted: $patch"; fi
  grep -q 'containerLogs is' "$temporary/result" || fail "Invalid container log settings were not explained: $patch"
done
# Every container gets a process limit; the installation file adds memory and CPU ceilings,
# per component over "*", and overrides the signed manifest's own values.
jq -e 'all(.services[]; .pids_limit==4096 and (has("mem_limit")|not) and (has("cpus")|not))' "$temporary/compose.json" >/dev/null || fail 'A rendered service has no default process limit'
jq '.containerLimits={"*":{memory:"2g",pids:2048},emberpath:{memory:"512m",cpus:1.5}}' "$temporary/installation.json" > "$temporary/limits.json"
( HIVE_CONFIG=$temporary/limits.json; hive_validate; hive_render control ) > "$temporary/limits.compose.json" || fail 'Configured container limits were refused'
jq -e '.services.emberpath|.mem_limit=="512m" and .cpus==1.5 and .pids_limit==2048' "$temporary/limits.compose.json" >/dev/null || fail 'Component limits did not override "*"'
jq -e '[.services|to_entries[]|select(.key!="emberpath")|.value|.mem_limit=="2g" and .pids_limit==2048 and (has("cpus")|not)]|all' "$temporary/limits.compose.json" >/dev/null || fail 'The "*" limits were not rendered'
[[ $(jq -Sc 'del(.services[].mem_limit,.services[].cpus,.services[].pids_limit)' "$temporary/compose.json") == "$(jq -Sc 'del(.services[].mem_limit,.services[].cpus,.services[].pids_limit)' "$temporary/limits.compose.json")" ]] || fail 'Container limits changed more than the limits'
jq '.components.emberpath.service+={mem_limit:"1g",cpus:2,pids_limit:512}' "$temporary/release.json" > "$temporary/limits-release.json"
openssl pkeyutl -sign -inkey "$temporary/private" -rawin -in "$temporary/limits-release.json" -out "$temporary/limits-release.sig"
( HIVE_MANIFEST=$temporary/limits-release.json HIVE_SIGNATURE=$temporary/limits-release.sig; hive_manifest; hive_render control ) > "$temporary/manifest-limits.compose.json" || fail 'Manifest limits were refused'
jq -e '.services.emberpath|.mem_limit=="1g" and .cpus==2 and .pids_limit==512' "$temporary/manifest-limits.compose.json" >/dev/null || fail 'The manifest limits were not rendered'
( HIVE_CONFIG=$temporary/limits.json HIVE_MANIFEST=$temporary/limits-release.json HIVE_SIGNATURE=$temporary/limits-release.sig; hive_validate; hive_manifest; hive_render control ) > "$temporary/both.compose.json"
jq -e '.services.emberpath|.mem_limit=="512m" and .cpus==1.5 and .pids_limit==2048' "$temporary/both.compose.json" >/dev/null || fail 'The installation file did not override the manifest limits'
for patch in '.containerLimits={unknown:{pids:100}}' '.containerLimits={"*":{}}' '.containerLimits={"*":{memory:"2G"}}' '.containerLimits={"*":{memory:"0m"}}' '.containerLimits={"*":{cpus:0}}' '.containerLimits={"*":{pids:10}}' '.containerLimits={"*":{pids:2.5}}' '.containerLimits={"*":{swap:"1g"}}' '.containerLimits=[]'; do
  jq "$patch" "$temporary/installation.json" > "$temporary/bad-limits.json"
  if ( HIVE_CONFIG=$temporary/bad-limits.json; hive_validate ) > "$temporary/result" 2>&1; then fail "Invalid container limits were accepted: $patch"; fi
  grep -q 'containerLimits maps' "$temporary/result" || fail "Invalid container limits were not explained: $patch"
done
for change in '.components.emberpath.service.pids_limit=1' '.components.emberpath.service.mem_limit="lots"' '.components.emberpath.service.cpus="2"'; do
  jq "$change" "$temporary/release.json" > "$temporary/bad-release.json"
  openssl pkeyutl -sign -inkey "$temporary/private" -rawin -in "$temporary/bad-release.json" -out "$temporary/bad-release.sig"
  if ( HIVE_MANIFEST=$temporary/bad-release.json HIVE_SIGNATURE=$temporary/bad-release.sig; hive_manifest ) >/dev/null 2>&1; then fail "An invalid manifest limit was accepted: $change"; fi
done
cp "$temporary/release.json" "$temporary/valid.json"
printf '\n' >> "$temporary/release.json"
reject hive_manifest
# A correctly signed manifest cannot smuggle a Docker socket or host networking.
jq '.components.emberpath.service.volumes=["/var/run/docker.sock:/var/run/docker.sock"]' "$temporary/release.json" > "$temporary/unsafe.json"
mv "$temporary/unsafe.json" "$temporary/release.json"
openssl pkeyutl -sign -inkey "$temporary/private" -rawin -in "$temporary/release.json" -out "$temporary/release.sig"
reject hive_manifest
for patch in '.controllerSHA256=("0"*64)' '.components.emberpath.service.user="0:0"' '.components.emberpath.service.cap_add=["SYS_ADMIN"]' '.components.emberpath.service.healthcheck=null' '.components.emberpath.service.post_start=[{command:"true",user:"root",privileged:true}]' '.components.emberpath.service.healthcheck.disable=true' '.components.emberpath.service.tmpfs=["/etc"]' '.components.emberpath.service.tmpfs=["/run/docker.sock:rw"]' '.components.emberpath.service.tmpfs=["/var/run/../secrets"]' '.components.emberpath.service.tmpfs=["/run/product","/run/product"]' '.networks={unsafe:{driver:"host"}}' '.components.emberpath.initialization={image:"example.com/migrator:latest",command:["apply"],verificationCommand:["verify"]}' '.components.emberpath.initialization={image:("example.com/migrator@sha256:"+("0"*64)),command:["apply"]}' '.components.emberpath.initialization={image:("example.com/migrator@sha256:"+("0"*64)),command:["apply"],verificationCommand:[]}'; do
  jq "$patch" "$temporary/valid.json" > "$temporary/release.json"
  openssl pkeyutl -sign -inkey "$temporary/private" -rawin -in "$temporary/release.json" -out "$temporary/release.sig"
  reject hive_manifest
done
jq '.components.emberpath.service.tmpfs=["/var/run/product"]' "$temporary/valid.json" > "$temporary/release.json"
openssl pkeyutl -sign -inkey "$temporary/private" -rawin -in "$temporary/release.json" -out "$temporary/release.sig"
hive_manifest
hive_render control > "$temporary/tmpfs.compose.json"
jq -e '.services.emberpath.tmpfs==["/tmp:mode=1777","/var/run/product:uid=1000,gid=1000,mode=700"]' "$temporary/tmpfs.compose.json" >/dev/null
# Relaxed authentication limits are an explicit, digest-bound plan change.
reject "$ROOT/hive.sh" plan --config "$temporary/installation.json" --relax-auth-limits --unknown
for command in status doctor rollback backup adopt restore rehearse agents-accept skills-prepare init; do
  if "$ROOT/hive.sh" "$command" --config "$temporary/installation.json" --relax-auth-limits --non-interactive > "$temporary/result" 2>&1; then fail "--relax-auth-limits was accepted by $command"; fi
  grep -q 'applies only to plan, install and upgrade' "$temporary/result" || fail "--relax-auth-limits was not refused first by $command"
done
jq 'del(.components.oathweave,.components["oathweave-redis"])' "$temporary/installation.json" > "$temporary/none.json"
if "$ROOT/hive.sh" plan --config "$temporary/none.json" --relax-auth-limits > "$temporary/result" 2>&1; then fail 'A plan with no limited product accepted --relax-auth-limits'; fi
jq '.profile="custom"|.components+={cindertrace:{host:"control",envFile:"/opt/hive/config/cindertrace.env",configDirectory:"/opt/hive/config/cindertrace"},chattermost:{host:"control",envFile:"/opt/hive/config/chattermost.env",configDirectory:"/opt/hive/config/chattermost"}}' "$temporary/installation.json" > "$temporary/suite.json"
jq --slurpfile c "$temporary/suite.json" '{schema:1,version:"0.1.0",profiles:{core:["hive-registry"],full:["hive-registry"]},components:($c[0].components|map_values({image:("example.com/synthetic@sha256:"+("0"*64)),service:{user:"1000:1000",healthcheck:{test:["CMD","true"]},environment:{SYNTHETIC:"kept"}}}))} | .components.hivexui.kind="static-ui" | .components.ingress.kind="ingress" | .components["oathweave-redis"].kind="datastore"|.components["hivemem-qdrant"].kind="datastore"|.components.hivexui.service.environment={}' -n > "$temporary/suite-release.json"
hive_test_catalog "$temporary/suite-release.json"
openssl pkeyutl -sign -inkey "$temporary/private" -rawin -in "$temporary/suite-release.json" -out "$temporary/suite-release.sig"
suite_arguments=(--config "$temporary/suite.json" --release 0.1.0 --manifest "$temporary/suite-release.json" --signature "$temporary/suite-release.sig" --trust-key "$temporary/public")
"$ROOT/hive.sh" plan "${suite_arguments[@]}" > "$temporary/default.plan" 2> "$temporary/default.warning"
"$ROOT/hive.sh" plan "${suite_arguments[@]}" --relax-auth-limits > "$temporary/relaxed.plan" 2> "$temporary/relaxed.warning"
"$ROOT/hive.sh" plan "${suite_arguments[@]}" --relax-auth-limits > "$temporary/relaxed-again.plan" 2>/dev/null
jq -e '.authLimits=={relaxed:false,products:[]}' "$temporary/default.plan" >/dev/null || fail 'Default plan claimed relaxed limits'
jq -e '.authLimits=={relaxed:true,products:["chattermost","cindertrace","oathweave"]}' "$temporary/relaxed.plan" >/dev/null || fail 'Relaxed plan did not report its products'
[[ ! -s "$temporary/default.warning" ]] || fail 'Default plan printed a warning'
grep -q 'WARNING: this plan relaxes' "$temporary/relaxed.warning" || fail 'Relaxed plan did not warn'
default_digest=$(jq -er .planDigest "$temporary/default.plan")
relaxed_digest=$(jq -er .planDigest "$temporary/relaxed.plan")
[[ "$default_digest" =~ ^[a-f0-9]{64}$ && "$relaxed_digest" =~ ^[a-f0-9]{64}$ && "$default_digest" != "$relaxed_digest" ]] || fail 'Toggling relaxed limits did not change the plan digest'
[[ "$relaxed_digest" == "$(jq -er .planDigest "$temporary/relaxed-again.plan")" ]] || fail 'Relaxed plan digest is not stable'
expected_default=$( { sha256sum "$temporary/suite.json" | cut -d ' ' -f1; printf '%s\n' "$(jq -er .manifestDigest "$temporary/default.plan")" "$(jq -er .controllerSourceSHA256 "$temporary/default.plan")"; } | sha256sum | cut -d ' ' -f1)
[[ "$default_digest" == "$expected_default" ]] || fail 'Omitting the flag changed the existing plan digest'
# Permission to mutate a pending schema is visible and bound to its exact plan.
"$ROOT/hive.sh" plan "${suite_arguments[@]}" --allow-migrations > "$temporary/schema-approved.plan"
jq -e '.upgradeSchemaMigrations.writesAllowed==true and .upgradeSchemaMigrations.products==[]' "$temporary/schema-approved.plan" >/dev/null || fail 'Schema approval was absent from the plan'
[[ $(jq -er .planDigest "$temporary/schema-approved.plan") != "$default_digest" ]] || fail 'Schema migration consent did not change the plan digest'
# Applying displays the same plan before asking for confirmation.
if "$ROOT/hive.sh" upgrade "${suite_arguments[@]}" --relax-auth-limits --non-interactive > "$temporary/upgrade.plan" 2>/dev/null; then fail 'Upgrade applied without confirmation'; fi
[[ $(jq -er .planDigest "$temporary/upgrade.plan") == "$relaxed_digest" ]] || fail 'Upgrade displayed a different relaxed plan'
jq -e '.authLimits.relaxed==true' "$temporary/upgrade.plan" >/dev/null || fail 'Upgrade plan did not say limits are relaxed'
HIVE_CONFIG=$temporary/suite.json HIVE_MANIFEST=$temporary/suite-release.json HIVE_SIGNATURE=$temporary/suite-release.sig
hive_validate
hive_manifest
hive_render control > "$temporary/suite-default.compose.json"
HIVE_RELAX_AUTH_LIMITS=true hive_render control > "$temporary/suite-relaxed.compose.json"
jq -e 'all(.services[]; ((.environment // {})|has("RELAX_AUTH_LIMITS") or has("RATE_LIMIT_LOGIN_SOURCE_MAX") or has("RATE_LIMIT_LOGIN_ACCOUNT_MAX"))|not)' "$temporary/suite-default.compose.json" >/dev/null || fail 'Default render relaxed limits'
jq -e '
  (.services.oathweave.environment|.RELAX_AUTH_LIMITS=="true" and .SYNTHETIC=="kept") and
  (.services.cindertrace.environment|.RELAX_AUTH_LIMITS=="true" and .SYNTHETIC=="kept") and
  (.services.chattermost.environment|.RELAX_AUTH_LIMITS=="true" and .RATE_LIMIT_LOGIN_SOURCE_MAX=="10000" and .RATE_LIMIT_LOGIN_ACCOUNT_MAX=="10000" and .SYNTHETIC=="kept") and
  (.services.emberpath.environment|has("RELAX_AUTH_LIMITS")|not)
' "$temporary/suite-relaxed.compose.json" >/dev/null || fail 'Relaxed render did not reach each selected product'
# ChatterMost believes the ingress's X-Forwarded-For: the pinned suite network when there is one,
# otherwise Docker's private ranges, and nothing when its port is published or the ingress is elsewhere.
jq -e '(.services.chattermost.environment.TRUSTED_PROXIES=="10.0.0.0/8,172.16.0.0/12,192.168.0.0/16,fc00::/7") and
  ([.services|to_entries[]|select(.key!="chattermost" and ((.value.environment // {})|has("TRUSTED_PROXIES")))]|length==0)' \
  "$temporary/suite-default.compose.json" >/dev/null || fail 'ChatterMost does not trust the ingress on its host'
jq -e '.services.chattermost.environment|.TRUSTED_PROXIES=="10.0.0.0/8,172.16.0.0/12,192.168.0.0/16,fc00::/7" and .RELAX_AUTH_LIMITS=="true"' \
  "$temporary/suite-relaxed.compose.json" >/dev/null || fail 'Relaxed limits dropped the ChatterMost proxy trust'
jq '.console.networkSubnet="10.200.0.0/24"' "$temporary/suite.json" > "$temporary/suite-subnet.json"
HIVE_CONFIG=$temporary/suite-subnet.json hive_render control | jq -e '.services.chattermost.environment.TRUSTED_PROXIES=="10.200.0.0/24"' >/dev/null ||
  fail 'ChatterMost does not trust exactly the pinned suite network'
# HiveSkills 1.10.0 and later trust the ingress on their host the same way; an older image, which
# accepts only single addresses, gets nothing.
jq -e '.services.hiveskills.environment|has("HIVE_SKILLS_TRUSTED_PROXIES")|not' "$temporary/suite-default.compose.json" >/dev/null || fail 'An older HiveSkills got CIDR proxy trust'
for version in 1.10.0 1.12.3 2.0.0; do
  jq --arg version "$version" '.components.hiveskills.version=$version' "$temporary/suite-release.json" > "$temporary/skills-release.json"
  openssl pkeyutl -sign -inkey "$temporary/private" -rawin -in "$temporary/skills-release.json" -out "$temporary/skills-release.sig"
  ( HIVE_MANIFEST=$temporary/skills-release.json HIVE_SIGNATURE=$temporary/skills-release.sig; hive_manifest; hive_render control ) > "$temporary/skills.compose.json" || fail "HiveSkills $version did not render"
  jq -e '.services.hiveskills.environment.HIVE_SKILLS_TRUSTED_PROXIES=="10.0.0.0/8,172.16.0.0/12,192.168.0.0/16,fc00::/7" and
    ([.services|to_entries[]|select(.key!="hiveskills" and ((.value.environment // {})|has("HIVE_SKILLS_TRUSTED_PROXIES")))]|length==0)' "$temporary/skills.compose.json" >/dev/null || fail "HiveSkills $version does not trust the ingress on its host"
done
( HIVE_CONFIG=$temporary/suite-subnet.json HIVE_MANIFEST=$temporary/skills-release.json HIVE_SIGNATURE=$temporary/skills-release.sig; hive_manifest; hive_render control ) |
  jq -e '.services.hiveskills.environment.HIVE_SKILLS_TRUSTED_PROXIES=="10.200.0.0/24"' >/dev/null || fail 'HiveSkills does not trust exactly the pinned suite network'
jq '.bootstrap.productEndpoints.hiveskills={origin:"https://skills.example.com:4030",bindAddress:"192.0.2.10"}' "$temporary/suite.json" > "$temporary/suite-published-skills.json"
( HIVE_CONFIG=$temporary/suite-published-skills.json HIVE_MANIFEST=$temporary/skills-release.json HIVE_SIGNATURE=$temporary/skills-release.sig; hive_manifest; hive_render control ) |
  jq -e '.services.hiveskills.environment|has("HIVE_SKILLS_TRUSTED_PROXIES")|not' >/dev/null || fail 'A published HiveSkills port trusts forwarded addresses'
# Emberpath trusts the ingress on its host the same way, at any version (older images ignore it).
jq -e '.services.emberpath.environment.EMBERPATH_TRUSTED_PROXIES=="10.0.0.0/8,172.16.0.0/12,192.168.0.0/16,fc00::/7" and
  ([.services|to_entries[]|select(.key!="emberpath" and ((.value.environment // {})|has("EMBERPATH_TRUSTED_PROXIES")))]|length==0)' "$temporary/suite-default.compose.json" >/dev/null || fail 'Emberpath does not trust the ingress on its host'
HIVE_CONFIG=$temporary/suite-subnet.json hive_render control | jq -e '.services.emberpath.environment.EMBERPATH_TRUSTED_PROXIES=="10.200.0.0/24"' >/dev/null || fail 'Emberpath does not trust exactly the pinned suite network'
jq '.bootstrap.productEndpoints.emberpath={origin:"https://models.example.com:9443",bindAddress:"192.0.2.10",certificateFile:"/opt/hive/config/models.crt",privateKeyFile:"/opt/hive/config/models.key",inferenceOrigin:"https://inference.example.com:9444"}' "$temporary/suite.json" > "$temporary/suite-published-models.json"
HIVE_CONFIG=$temporary/suite-published-models.json hive_render control | jq -e '.services.emberpath.environment|has("EMBERPATH_TRUSTED_PROXIES")|not' >/dev/null || fail 'A published Emberpath port trusts forwarded addresses'
# Oathweave gets Docker's private ranges only without a pinned network, whose list setup and
# migrate-native write to oathweave.env and the container environment must not replace.
jq -e '.services.oathweave.environment.TRUSTED_PROXY_IPS=="10.0.0.0/8,172.16.0.0/12,192.168.0.0/16,fc00::/7" and
  ([.services|to_entries[]|select(.key!="oathweave" and ((.value.environment // {})|has("TRUSTED_PROXY_IPS")))]|length==0)' \
  "$temporary/suite-default.compose.json" >/dev/null || fail 'Oathweave does not trust the ingress on its host'
HIVE_CONFIG=$temporary/suite-subnet.json hive_render control | jq -e '.services.oathweave.environment|has("TRUSTED_PROXY_IPS")|not' >/dev/null ||
  fail 'The render replaced the TRUSTED_PROXY_IPS that setup writes for a pinned suite network'
jq '.bootstrap.productEndpoints.oathweave={origin:"https://identity.example.com:4200",bindAddress:"192.0.2.10"}' "$temporary/suite.json" > "$temporary/suite-published-identity.json"
HIVE_CONFIG=$temporary/suite-published-identity.json hive_render control | jq -e '.services.oathweave.environment|has("TRUSTED_PROXY_IPS")|not' >/dev/null ||
  fail 'A published Oathweave port trusts forwarded addresses'
jq '.bootstrap.productEndpoints.chattermost={origin:"https://chat.example.com:8065",bindAddress:"192.0.2.10"}' "$temporary/suite.json" > "$temporary/suite-published-chat.json"
HIVE_CONFIG=$temporary/suite-published-chat.json hive_render control | jq -e '.services.chattermost.environment|has("TRUSTED_PROXIES")|not' >/dev/null ||
  fail 'A published ChatterMost port trusts forwarded addresses'
# Cindertrace trusts exactly the ingress container by name, with or without a pinned network,
# so per-client sign-in throttling works behind the ingress; nothing else gets the setting.
jq -e '.services.cindertrace.environment.CINDERTRACE_TRUSTED_PROXIES=="ingress" and
  ([.services|to_entries[]|select(.key!="cindertrace" and ((.value.environment // {})|has("CINDERTRACE_TRUSTED_PROXIES")))]|length==0)' \
  "$temporary/suite-default.compose.json" >/dev/null || fail 'Cindertrace does not trust the ingress on its host'
jq -e '.services.cindertrace.environment|.CINDERTRACE_TRUSTED_PROXIES=="ingress" and .RELAX_AUTH_LIMITS=="true"' \
  "$temporary/suite-relaxed.compose.json" >/dev/null || fail 'Relaxed limits dropped the Cindertrace proxy trust'
HIVE_CONFIG=$temporary/suite-subnet.json hive_render control | jq -e '.services.cindertrace.environment.CINDERTRACE_TRUSTED_PROXIES=="ingress"' >/dev/null ||
  fail 'A pinned suite network changed the Cindertrace proxy trust'
jq '.bootstrap.productEndpoints.cindertrace={origin:"https://security.example.com:4101",bindAddress:"192.0.2.10"}' "$temporary/suite.json" > "$temporary/suite-published-security.json"
HIVE_CONFIG=$temporary/suite-published-security.json hive_render control | jq -e '.services.cindertrace.environment|has("CINDERTRACE_TRUSTED_PROXIES")|not' >/dev/null ||
  fail 'A published Cindertrace port trusts forwarded addresses'
jq '.components.ingress.host="edge"' "$temporary/suite.json" > "$temporary/suite-remote-ingress.json"
HIVE_CONFIG=$temporary/suite-remote-ingress.json hive_render control | jq -e '(.services.chattermost.environment|has("TRUSTED_PROXIES")|not) and (.services.oathweave.environment|has("TRUSTED_PROXY_IPS")|not) and (.services.cindertrace.environment|has("CINDERTRACE_TRUSTED_PROXIES")|not)' >/dev/null ||
  fail 'ChatterMost, Oathweave or Cindertrace trusts forwarded addresses with the ingress on another host'
# Only the product environment differs: env files and mounted inputs stay pinned as they are.
[[ $(jq -Sc 'del(.services[].environment)' "$temporary/suite-default.compose.json") == "$(jq -Sc 'del(.services[].environment)' "$temporary/suite-relaxed.compose.json")" ]] || fail 'Relaxed limits changed more than the product environment'
# Setup reaches each SSH host before the plan and checks its installation directory.
mkdir -p "$temporary/ssh-bin" "$temporary/remote-parent"
printf '#!/usr/bin/env bash\nexec bash -c "${@: -1}"\n' > "$temporary/ssh-bin/ssh"; chmod 700 "$temporary/ssh-bin/ssh"
jq --arg d "$temporary/remote-parent/hive" '.hosts.control.target="deploy@hive.example.com" | .hosts.control.directory=$d' "$temporary/installation.json" > "$temporary/remote.json"
( set -u; unset HIVE_ID; PATH=$temporary/ssh-bin:$PATH HIVE_CONFIG=$temporary/remote.json hive_setup_hosts_ready ) || fail 'A reachable SSH host with a writable directory was refused'
chmod 500 "$temporary/remote-parent"
if ( set -u; unset HIVE_ID; PATH=$temporary/ssh-bin:$PATH HIVE_CONFIG=$temporary/remote.json hive_setup_hosts_ready ) > "$temporary/ready.log" 2>&1; then
  [[ $(id -u) == 0 ]] || fail 'An unwritable SSH host directory was accepted'
else grep -q "$temporary/remote-parent/hive on .* cannot be created" "$temporary/ready.log" || fail 'The unwritable SSH host directory was not named'; fi
chmod 700 "$temporary/remote-parent"
# A finished install names the console, the initial sign-in file and the next commands.
jq --arg key /opt/certificates/console.key '.bootstrap={adminUsername:"admin",adminEmail:"alice@example.com",certificateFile:"/opt/certificates/console.crt",privateKeyFile:$key}' "$temporary/installation.json" > "$temporary/fresh.json"
summary=$(source "$ROOT/scripts/suite/initialize.sh"; HIVE_CONFIG=$temporary/fresh.json HIVE_ID=example-suite hive_install_summary)
for expected in 'Installed Hive 0.1.0 as installation example-suite' "Console:  $(jq -r .origin "$temporary/fresh.json")/" \
  'SEED_ADMIN_PASSWORD from /opt/hive/config/initial-credentials.env' "./hive.sh status --config $temporary/fresh.json" "./hive.sh tls-refresh --config $temporary/fresh.json"; do
  grep -qF -- "$expected" <<< "$summary" || fail "The install summary lacks: $expected"
done
# tls-refresh without --release runs the one release that pins this exact controller.
checkout=$temporary/checkout
while IFS= read -r file; do mkdir -p "$checkout/$(dirname "$file")"; cp "$ROOT/$file" "$checkout/$file"; done < <(hive_runtime_files)
mkdir -p "$checkout/releases"
digest=$(HIVE_ROOT=$checkout hive_controller_digest)
jq -n --arg digest "$digest" '{version:"9.9.1",controllerSHA256:$digest}' > "$checkout/releases/9.9.1.json"
jq -n '{version:"9.9.0",controllerSHA256:("0"*64)}' > "$checkout/releases/9.9.0.json"
[[ $(HIVE_ROOT=$checkout hive_checkout_release) == 9.9.1 ]] || fail 'The checkout release was not found'
cp "$checkout/releases/9.9.1.json" "$checkout/releases/9.9.2.json"
[[ -z $(HIVE_ROOT=$checkout hive_checkout_release) ]] || fail 'An ambiguous checkout release was chosen'
# A tagged product-only release can share its controller with a prior release. Renewal
# must use the exact tagged release rather than falling back to the old configuration.
jq '.version="9.9.2"' "$checkout/releases/9.9.1.json" > "$checkout/releases/9.9.2.json"
git -C "$checkout" init -q
git -C "$checkout" add .
git -C "$checkout" -c user.name='Synthetic Test' -c user.email=test@example.com commit -qm 'Synthetic shared controller fixture'
git -C "$checkout" tag v9.9.2
[[ $(HIVE_ROOT=$checkout hive_checkout_release) == 9.9.2 ]] || fail 'A tagged shared controller did not select its release for certificate renewal'
git -C "$checkout" tag v9.9.1
[[ -z $(HIVE_ROOT=$checkout hive_checkout_release) ]] || fail 'Multiple matching release tags were silently resolved'
git -C "$checkout" tag -d v9.9.1 v9.9.2 >/dev/null
git -C "$checkout" tag v9.9.0
[[ -z $(HIVE_ROOT=$checkout hive_checkout_release) ]] || fail 'An incompatible tag selected a shared controller release'
git -C "$checkout" tag -d v9.9.0 >/dev/null
[[ -z $(HIVE_ROOT=$checkout hive_checkout_release) ]] || fail 'An untagged shared controller release was chosen'
rm "$checkout/releases/9.9.2.json"
# After an upgrade the installation file still names the earlier release: the checkout's own
# release is used, and said so, without rewriting the file.
jq '.release="9.9.0"' "$temporary/installation.json" > "$temporary/upgraded.json"; before=$(sha256sum "$temporary/upgraded.json")
[[ $(HIVE_ROOT=$checkout HIVE_MANIFEST= HIVE_CONFIG=$temporary/upgraded.json hive_default_release 2> "$temporary/default.log") == 9.9.1 ]] || fail 'The checkout release was not the default after an upgrade'
grep -qF 'using release 9.9.1' "$temporary/default.log" && grep -qF 'names 9.9.0' "$temporary/default.log" || fail 'The release choice was not reported'
[[ $(sha256sum "$temporary/upgraded.json") == "$before" ]] || fail 'The installation file was changed'
# Consecutive releases can share a controller: a file naming an older release with this same
# controller still yields the newer checkout release, and an older checkout keeps the newer file.
# A release checkout is a clone of its tag, which identifies it among releases sharing the controller.
jq '.version="9.9.0"' "$checkout/releases/9.9.1.json" > "$checkout/releases/9.9.0.json"
git -C "$checkout" tag v9.9.1
[[ $(HIVE_ROOT=$checkout HIVE_MANIFEST= HIVE_CONFIG=$temporary/upgraded.json hive_default_release 2>/dev/null) == 9.9.1 ]] || fail 'A shared controller kept the older release named in the file'
[[ $(HIVE_OPERATION=rollback HIVE_ROOT=$checkout HIVE_MANIFEST= HIVE_CONFIG=$temporary/upgraded.json hive_default_release 2>/dev/null) == 9.9.0 ]] || fail 'A rollback lost the release named in the file'
jq '.release="9.9.2"' "$temporary/installation.json" > "$temporary/newer.json"
jq '.version="9.9.2"' "$checkout/releases/9.9.1.json" > "$checkout/releases/9.9.2.json"
[[ $(HIVE_ROOT=$checkout HIVE_MANIFEST= HIVE_CONFIG=$temporary/newer.json hive_default_release 2>/dev/null) == 9.9.2 ]] || fail 'An older checkout replaced a newer release it shares a controller with'
git -C "$checkout" tag -d v9.9.1 >/dev/null
rm "$checkout/releases/9.9.0.json" "$checkout/releases/9.9.2.json"
# A file naming the release this controller pins, an unknown checkout, or an explicit manifest wins.
jq '.release="9.9.1"' "$temporary/installation.json" > "$temporary/current.json"
[[ $(HIVE_ROOT=$checkout HIVE_MANIFEST= HIVE_CONFIG=$temporary/current.json hive_default_release 2>&1) == 9.9.1 ]] || fail 'A matching release was reported or replaced'
[[ $(HIVE_ROOT=$temporary/none HIVE_MANIFEST= HIVE_CONFIG=$temporary/upgraded.json hive_default_release 2>/dev/null) == 9.9.0 ]] || fail 'A release was chosen without a checkout release'
[[ $(HIVE_ROOT=$checkout HIVE_CONFIG=$temporary/upgraded.json HIVE_MANIFEST=$checkout/releases/9.9.1.json hive_default_release 2>/dev/null) == 9.9.1 ]] || fail 'The given manifest did not name its version'
# An external Magnus: an HTTPS URL with a fully qualified DNS name and an optional port, nothing
# else, in place of the magnus component and beside the console. The plan shows it.
external_config() { jq --argjson external "$1" '.external=$external' "$temporary/installation.json" > "$temporary/external.json"; }
for url in https://magnus.example.com https://magnus.example.com:4000 https://Magnus.Example.com:443 https://fleet-1.magnus.example.com:65535; do
  external_config "$(jq -nc --arg url "$url" '{magnus:{url:$url}}')"
  "$ROOT/hive.sh" plan --config "$temporary/external.json" > "$temporary/external.plan" 2> "$temporary/result" || { cat "$temporary/result" >&2; fail "A valid external Magnus was refused: $url"; }
  jq -e --arg url "$url" '.external=={magnus:{url:$url}} and (.components|has("magnus")|not)' "$temporary/external.plan" >/dev/null || fail "The plan does not show the external Magnus $url"
done
"$ROOT/hive.sh" plan --config "$temporary/installation.json" | jq -e 'has("external")|not' >/dev/null || fail 'A plan without an external Magnus names one'
for url in http://magnus.example.com https://magnus.example.com/ https://magnus.example.com/api https://user:fake@magnus.example.com 'https://magnus.example.com?q=1' 'https://magnus.example.com#x' \
  https://magnus.example.com:0 https://magnus.example.com:65536 https://magnus.example.com:04000 https://magnus.example.com: https://203.0.113.10 https://203.0.113.10:4000 'https://[2001:db8::1]:4000' \
  https://magnus https://localhost:4000 https://-magnus.example.com https://magnus-.example.com https://magnus..example.com https://magnus.example.com. https://magnus_1.example.com ' https://magnus.example.com' ''; do
  external_config "$(jq -nc --arg url "$url" '{magnus:{url:$url}}')"
  reject "$ROOT/hive.sh" plan --config "$temporary/external.json"
  grep -q 'external.magnus is {"url":"https://HOST\[:PORT\]"}' "$temporary/result" || fail "An invalid external Magnus URL lacks a clear refusal: '$url'"
done
for external in '{}' '[]' '{"magnus":"https://magnus.example.com"}' '{"magnus":{}}' '{"magnus":{"url":"https://magnus.example.com","caFile":"/opt/ca.pem"}}' \
  '{"magnus":{"url":"https://magnus.example.com"},"emberpath":{"url":"https://models.example.com"}}' '{"cindertrace":{"url":"https://security.example.com"}}'; do
  external_config "$external"
  reject "$ROOT/hive.sh" plan --config "$temporary/external.json"
  grep -q 'external.magnus is' "$temporary/result" || fail "An invalid external configuration lacks a clear refusal: $external"
done
for patch in '.components.magnus={host:"control",envFile:"/opt/hive/config/magnus.env",configDirectory:"/opt/hive/config/magnus"}' \
  '.components["magnus-gateway"]={host:"control",envFile:"/opt/hive/config/magnus-gateway.env",configDirectory:"/opt/hive/config/magnus-gateway"} | .bootstrap.magnusGateway={sshUsername:"deploy",sshPrivateKeyFile:"/opt/credentials/fleet-key"}' \
  '.components["magnus-postgres"]={host:"control",configDirectory:"/opt/hive/config/magnus-postgres"}' \
  'del(.console) | del(.components.hivexui, .components.ingress)' '.external.magnus.url=.origin' '.external.magnus.url=(.origin+":443")' '.external.magnus.url=(.origin|ascii_upcase|sub("^HTTPS";"https"))'; do
  jq --arg patch "$patch" '.external={magnus:{url:"https://magnus.example.com:4000"}}' "$temporary/installation.json" | jq "$patch" > "$temporary/external.json"
  reject "$ROOT/hive.sh" plan --config "$temporary/external.json"
  grep -q 'An external Magnus takes the place of the magnus component' "$temporary/result" || { cat "$temporary/result" >&2; fail "An external Magnus beside $patch lacks a clear refusal"; }
done
# The release must offer Magnus: the registry records the external Magnus against its catalog.
external_config '{"magnus":{"url":"https://magnus.example.com:4000"}}'
(HIVE_CONFIG=$temporary/external.json; hive_validate; hive_manifest) > "$temporary/result" 2>&1 && fail 'An external Magnus was accepted by a release without Magnus'
grep -q 'needs a release that offers Magnus' "$temporary/result" || fail 'A release without Magnus lacks a clear refusal'
# The host request builder stays reviewable: its program lives in host-request.jq, a runtime file,
# one field per line, and hive_host passes one argument per line.
awk '/^hive_host\(\) \{/,/^}/' "$ROOT/scripts/suite/controller.sh" | awk 'length($0) > 240 {exit 1}' || fail 'hive_host has an unreadable line; keep its request program in scripts/suite/host-request.jq'
grep -q 'scripts/suite/host-request.jq' <(sed -n '/^hive_runtime_files() {$/,/^}$/p' "$ROOT/scripts/suite/controller.sh") || fail 'host-request.jq is not a controller runtime file'
awk 'length($0) > 200 {exit 1}' "$ROOT/scripts/suite/host-request.jq" || fail 'host-request.jq has an unreadable line'
printf 'Passed: planning, unattended guards, input injection, signature tampering, pinned rendering, privileged-mount rejection and digest-bound relaxed authentication limits and checkout release lookup.\n'

# Commands other than install, init and plan find the installation file themselves.
discover() { env -u HIVE_INSTALLATION XDG_CONFIG_HOME="$temporary/xdg" "$@"; }
mkdir -p "$temporary/xdg"
if discover "$ROOT/hive.sh" status --non-interactive > "$temporary/result" 2>&1; then fail 'status ran without any installation file'; fi
grep -q 'No installation configuration under' "$temporary/result" || fail 'A missing installation file was not explained'
install -d -m 700 "$temporary/xdg/hive/first"
cp "$temporary/installation.json" "$temporary/xdg/hive/first/installation.json"
# An unknown registry subcommand stops after the installation file was chosen, before any host is contacted.
discover "$ROOT/hive.sh" registry not-a-subcommand --non-interactive > /dev/null 2> "$temporary/result" || true
grep -q "using $temporary/xdg/hive/first/installation.json" "$temporary/result" || { cat "$temporary/result" >&2; fail 'The only installation file was not found and reported'; }
for command in install init plan; do
  if discover "$ROOT/hive.sh" "$command" --non-interactive > "$temporary/result" 2>&1; then fail "$command used a discovered installation file"; fi
  grep -q -- '--config is required' "$temporary/result" || fail "$command without --config did not require it"
done
install -d -m 700 "$temporary/xdg/hive/second"
cp "$temporary/installation.json" "$temporary/xdg/hive/second/installation.json"
if discover "$ROOT/hive.sh" status --non-interactive > "$temporary/result" 2>&1; then fail 'status chose between several installations by itself'; fi
grep -q 'Several installations' "$temporary/result" || fail 'Several installation files were not listed'
HIVE_INSTALLATION=$temporary/xdg/hive/second/installation.json XDG_CONFIG_HOME=$temporary/xdg "$ROOT/hive.sh" registry not-a-subcommand --non-interactive > /dev/null 2> "$temporary/result" || true
grep -q "using $temporary/xdg/hive/second/installation.json" "$temporary/result" || fail 'HIVE_INSTALLATION did not select an installation'
# An installation name, as the hive command takes, stands for its configuration file.
HIVE_INSTALLATION=second XDG_CONFIG_HOME=$temporary/xdg "$ROOT/hive.sh" registry not-a-subcommand --non-interactive > /dev/null 2> "$temporary/result" || true
grep -q "using $temporary/xdg/hive/second/installation.json" "$temporary/result" || fail 'An installation name in HIVE_INSTALLATION did not select it'
if HIVE_INSTALLATION=$temporary/missing.json "$ROOT/hive.sh" status --non-interactive > "$temporary/result" 2>&1; then fail 'A missing HIVE_INSTALLATION file was accepted'; fi
grep -q 'not a regular file' "$temporary/result" || fail 'A missing HIVE_INSTALLATION file was not explained' 
"$ROOT/hive.sh" --help | grep -q 'agents-accept|skills-prepare' || fail 'Usage omits agents-accept'
"$ROOT/hive.sh" --help | grep -q 'post-upgrade \[--yes\]' || fail 'Usage omits post-upgrade'
"$ROOT/hive.sh" --help | grep -q 'refresh-memory-token' || fail 'Usage omits migrate-native refresh-memory-token'
"$ROOT/hive.sh" --help | grep -q 'prepare-reconciliation' || fail 'Usage omits held restore preparation'
"$ROOT/hive.sh" --help | grep -q 'native-recovery' || fail 'Usage omits explicit native shutdown recovery'
if "$ROOT/hive.sh" backup --prepare-reconciliation > "$temporary/result" 2>&1; then fail 'Restore preparation was accepted for backup'; fi
grep -q 'applies only to restore' "$temporary/result" || fail 'Wrong-command restore preparation was not explained'
if "$ROOT/hive.sh" upgrade --native-recovery example.json > "$temporary/result" 2>&1; then fail 'Native recovery was accepted for upgrade'; fi
grep -q 'applies only to backup' "$temporary/result" || fail 'Wrong-command native recovery was not explained'
# One consent rule for every prompt: y or yes in any case; anything else, or no input, declines.
for answer in y Y yes YES; do hive_confirm 'Question?' <<< "$answer" 2>/dev/null || fail "Consent $answer was refused"; done
for answer in '' n no yess 'y es' ja; do if hive_confirm 'Question?' <<< "$answer" 2>/dev/null; then fail "Answer '$answer' was taken as consent"; fi; done
if hive_confirm 'Question?' < /dev/null 2>/dev/null; then fail 'Missing input was taken as consent'; fi
# Temporary files of a run are removed on exit, and nothing else is.
mkdir "$temporary/agent-config"; touch "$temporary/agent-secrets" "$temporary/agent-enrollment" "$temporary/registry-copy" "$temporary/kept"
( HIVE_REGISTRY_TEMPORARY=$temporary/registry-copy HIVE_AGENT_CONFIG_DIRECTORY=$temporary/agent-config HIVE_AGENT_SECRETS=$temporary/agent-secrets HIVE_AGENT_ENROLLMENT=$temporary/agent-enrollment; trap hive_cleanup EXIT; exit 3 ) || true
[[ ! -e "$temporary/agent-config" && ! -e "$temporary/agent-secrets" && ! -e "$temporary/agent-enrollment" && ! -e "$temporary/registry-copy" && -e "$temporary/kept" ]] || fail 'Run cleanup left temporary files or removed another file'
( HIVE_REGISTRY_TEMPORARY='' HIVE_AGENT_CONFIG_DIRECTORY='' HIVE_AGENT_SECRETS='' HIVE_AGENT_ENROLLMENT=''; hive_cleanup ) || fail 'Cleanup failed with nothing to remove'
# Magnus 3.0.0 or later accepts node keys only: the ingress template stops relaying x-node-token on
# the agent port and changes nothing else; a release pinning an older Magnus, or none, gets
# deployment/Caddyfile byte for byte.
ingress_for() { jq -n --arg version "$1" 'if $version=="" then {components:{}} else {components:{magnus:{version:$version}}} end' > "$temporary/ingress-release.json"; ( HIVE_MANIFEST=$temporary/ingress-release.json; hive_ingress_template ) | base64 -d; }
for version in '' 2.10.2 2.99.99 3.0.0-rc.1 x.y.z; do
  ingress_for "$version" | cmp -s - "$ROOT/deployment/Caddyfile" || fail "The ingress for Magnus '$version' differs from deployment/Caddyfile"
  ( HIVE_MANIFEST=$temporary/ingress-release.json; ! hive_magnus_node_keys_only ) || fail "Magnus '$version' was taken for node keys only"
done
( unset HIVE_MANIFEST; ! hive_magnus_node_keys_only ) || fail 'No release was taken for node keys only'
for version in 3.0.0 3.1.0 10.0.0; do
  ingress_for "$version" > "$temporary/Caddyfile.keys"
  ( HIVE_MANIFEST=$temporary/ingress-release.json; hive_magnus_node_keys_only ) || fail "Magnus $version was not taken for node keys only"
  diff "$ROOT/deployment/Caddyfile" "$temporary/Caddyfile.keys" > "$temporary/Caddyfile.diff" || true
  [[ $(grep -c '^[<>]' "$temporary/Caddyfile.diff") == 1 ]] || fail "The Magnus $version ingress changes more than one line"
  grep -qxF $'< \t\t\theader_up X-Node-Token {http.request.header.X-Node-Token}' "$temporary/Caddyfile.diff" || fail "The Magnus $version ingress still relays x-node-token"
  awk '/^\(magnus_agent_listener\) \{/,/^}/' "$temporary/Caddyfile.keys" > "$temporary/agent-listener"
  for kept in '{path} == "/api/v1/node-enrollment/enroll"' '{path} == "/api/v1/node-enrollment/server-key"' 'header_up X-Magnus-Node-Id' 'header_up X-Magnus-Key-Id' 'header_up X-Magnus-Timestamp' 'header_up X-Magnus-Nonce' 'header_up X-Magnus-Signature' 'header_up -*'; do
    grep -qF -- "$kept" "$temporary/agent-listener" || fail "The Magnus $version agent port lost: $kept"
  done
  ! grep -q 'legacy-upgrade\|X-Node-Token' "$temporary/agent-listener" || fail "The Magnus $version agent port routes the shared node secret"
  grep -qxF $'\theader_up -X-Node-Token' "$temporary/Caddyfile.keys" || fail 'The browser routes no longer strip x-node-token'
done
