#!/usr/bin/env bash
# Builds a suite manifest from synthetic pinned digests, signs it with a throwaway key and
# runs the release checks over it, including the controller's own hive_manifest checks.
set -Eeuo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
temporary=$(mktemp -d)
repository=$root
trap 'rm -rf -- "$temporary"' EXIT
# Release builds require committed runtime bytes. Test the current source in a throwaway
# repository so contributors can run this gate before committing their runtime changes.
fixture=$temporary/source
mkdir -p "$fixture"
source "$root/scripts/suite/controller.sh"
while IFS= read -r file; do
  mkdir -p "$fixture/$(dirname -- "$file")"
  cp "$root/$file" "$fixture/$file"
done < <({ hive_runtime_files; printf '%s\n' scripts/release/build-suite-manifest.mjs scripts/release/check-suite-release.sh \
  scripts/suite/release-contracts.mjs scripts/suite/suite-catalog.mjs scripts/suite/suite-catalog.json examples/installation.json; })
# The fixture controller's ingress does not allow the captured-skill review routes: the builder
# ships those only with Magnus 4.5.0 or newer, and most builds below pin an older Magnus on
# purpose. The pairing rule is tested further down by adding the route to this copy.
grep -q '"/api/v1/hermes-registry/held-captures"' "$fixture/deployment/Caddyfile" || { echo 'The ingress no longer names the captured-skill review route; update this fixture' >&2; exit 1; }
sed -i '\#"/api/v1/hermes-registry/held-captures"#d' "$fixture/deployment/Caddyfile"
git -C "$fixture" init -q
git -C "$fixture" add .
git -C "$fixture" -c user.name='Synthetic Test' -c user.email=test@example.com commit -qm 'Synthetic release fixture'
root=$fixture
digest() { printf 'sha256:%064d' "$1"; }
jq -n '{schema:1,version:"9.9.9",user:"1000:1000",products:({
  "hive-registry":"hive-registry","ingress":"hive-ingress","oathweave":"oathweave","emberpath":"emberpath","hivemem":"hivemem",
  "hiveskills":"hiveskills","hivexui":"hivexui","magnus":"magnus-server","magnus-gateway":"magnus-fleet-gateway","cindertrace":"cindertrace",
  "chattermost":"chattermost","chat-migrator":"chattermost-migrator","emberfold":"emberfold"}|with_entries(.value={image:("ghcr.io/example/"+.value+":1.0.0"),version:"1.0.0",platforms:["linux/amd64","linux/arm64"]}))}' > "$temporary/inputs.json"
jq --arg digest "$(digest 7)" '.products|map_values(.image|sub(":[0-9.]+$";"@"+$digest))' "$temporary/inputs.json" > "$temporary/pinned.json"
node "$root/scripts/release/build-suite-manifest.mjs" --version 9.9.9 --inputs "$temporary/inputs.json" --pinned "$temporary/pinned.json" --output "$temporary/release.json" >/dev/null
# The production builder must still refuse uncommitted controller changes.
printf '\n' >> "$root/hive.sh"
if node "$root/scripts/release/build-suite-manifest.mjs" --version 9.9.9 --inputs "$temporary/inputs.json" --pinned "$temporary/pinned.json" --output "$temporary/dirty.json" >/dev/null 2>&1; then echo 'An uncommitted controller was pinned' >&2; exit 1; fi
git -C "$root" checkout -- hive.sh
jq -e '
  .version=="9.9.9" and (.controllerSHA256|test("^[a-f0-9]{64}$")) and
  (.profiles.core|index("hive-registry"))!=null and (.profiles.full|index("hive-registry"))!=null and
  (.profiles.full|index("magnus-gateway"))==null and .components["magnus-gateway"]!=null and
  .components.ardentstudio==null and
  (.profiles.full|length)==18 and (.profiles.core|length)==9 and
  .components.chattermost.initialization.image==("ghcr.io/example/chattermost-migrator@"+("sha256:"+("0"*63)+"7")) and
  .components["magnus-postgres"].version=="17.11" and .components["cindertrace-postgres"].version=="18.6" and
  .components["oathweave-redis"].version=="8.2.10" and .components["hivemem-qdrant"].version=="1.18.3" and
  all(.components[]; .catalog!=null and (.image|test("@sha256:[a-f0-9]{64}$")))
' "$temporary/release.json" >/dev/null || { echo 'Generated manifest misses a reviewed contract' >&2; exit 1; }
openssl genpkey -algorithm ED25519 -out "$temporary/publisher.key" 2>/dev/null
openssl pkey -in "$temporary/publisher.key" -pubout -out "$temporary/publisher.pub"
openssl pkeyutl -sign -inkey "$temporary/publisher.key" -rawin -in "$temporary/release.json" -out "$temporary/release.json.sig"
export HIVE_RELEASE_MANIFEST="$temporary/release.json" HIVE_RELEASE_INPUTS="$temporary/inputs.json" HIVE_RELEASE_TRUST="$temporary/publisher.pub"
"$root/scripts/release/check-suite-release.sh" 9.9.9 >/dev/null
# A hand edit, a wrong key and a changed controller are all refused.
cp "$temporary/release.json" "$temporary/original.json"
jq '.components.emberpath.service.user="0:0"' "$temporary/original.json" > "$temporary/release.json"
openssl pkeyutl -sign -inkey "$temporary/publisher.key" -rawin -in "$temporary/release.json" -out "$temporary/release.json.sig"
if "$root/scripts/release/check-suite-release.sh" 9.9.9 >/dev/null 2>&1; then echo 'A hand-edited manifest passed' >&2; exit 1; fi
cp "$temporary/original.json" "$temporary/release.json"
openssl genpkey -algorithm ED25519 -out "$temporary/other.key" 2>/dev/null
openssl pkeyutl -sign -inkey "$temporary/other.key" -rawin -in "$temporary/release.json" -out "$temporary/release.json.sig"
if "$root/scripts/release/check-suite-release.sh" 9.9.9 >/dev/null 2>&1; then echo 'A foreign signature passed' >&2; exit 1; fi
jq '.controllerSHA256=("0"*64)' "$temporary/original.json" > "$temporary/release.json"
openssl pkeyutl -sign -inkey "$temporary/publisher.key" -rawin -in "$temporary/release.json" -out "$temporary/release.json.sig"
if "$root/scripts/release/check-suite-release.sh" 9.9.9 >/dev/null 2>&1; then echo 'A different controller digest passed' >&2; exit 1; fi
# The Magnus agent package is pinned when the inputs name it, and only as Magnus's own version.
integrity="sha512-$(printf 'A%.0s' {1..86})=="
jq --arg integrity "$integrity" '.magnusAgent={name:"@hivemagnus/magnus-agent",version:"1.0.0",integrity:$integrity}' "$temporary/inputs.json" > "$temporary/agent-inputs.json"
node "$root/scripts/release/build-suite-manifest.mjs" --version 9.9.9 --inputs "$temporary/agent-inputs.json" --pinned "$temporary/pinned.json" --output "$temporary/agent.json" >/dev/null
jq -e --arg integrity "$integrity" '.components.magnus.agentPackage=={name:"@hivemagnus/magnus-agent",version:"1.0.0",integrity:$integrity}' "$temporary/agent.json" >/dev/null || { echo 'The agent package was not pinned' >&2; exit 1; }
for change in '.magnusAgent.version="1.0.1"' '.magnusAgent.name="magnus-agent"' '.magnusAgent.integrity="sha1-abc"' '.magnusAgent.extra=true'; do
  jq "$change" "$temporary/agent-inputs.json" > "$temporary/bad-inputs.json"
  if node "$root/scripts/release/build-suite-manifest.mjs" --version 9.9.9 --inputs "$temporary/bad-inputs.json" --pinned "$temporary/pinned.json" --output "$temporary/bad.json" >/dev/null 2>&1; then echo "An invalid agent pin passed: $change" >&2; exit 1; fi
done
# The signed reviewed-extension list: written beside the manifest, pinned by SHA-256 and version,
# signed separately with the same (throwaway) publisher key, and checked as the agent would.
lucent_integrity="sha512-$(printf 'L%.0s' {1..86})=="
entry() { jq -nc --arg integrity "$lucent_integrity" --arg version "${1:-0.2.3}" '{name:"@hivemagnus/lucent",version:$version,core:"3.8.3",integrity:$integrity,packageTreeSha256:("ab"*32)}'; }
jq --argjson entry "$(entry)" '.reviewedExtensions={version:3,issued:"2026-12-01T00:00:00Z",entries:[$entry]}' "$temporary/agent-inputs.json" > "$temporary/list-inputs.json"
node "$root/scripts/release/build-suite-manifest.mjs" --version 9.9.9 --inputs "$temporary/list-inputs.json" --pinned "$temporary/pinned.json" --output "$temporary/list.json" >/dev/null
list=$temporary/list.reviewed-extensions.json
jq -e --argjson entry "$(entry)" '.=={schema:1,version:3,issued:"2026-12-01T00:00:00Z",entries:[$entry]}' "$list" >/dev/null || { echo 'The reviewed-extension list was not written as the contract says' >&2; exit 1; }
jq -e --arg sha "$(sha256sum "$list" | cut -d' ' -f1)" '.components.magnus.reviewedExtensions=={version:3,sha256:$sha}' "$temporary/list.json" >/dev/null || { echo 'The manifest does not pin the list' >&2; exit 1; }
diff <(jq -S 'del(.components.magnus.reviewedExtensions)' "$temporary/list.json") <(jq -S . "$temporary/agent.json") >&2 || { echo 'The list changed more of the manifest than its pin' >&2; exit 1; }
# Inputs naming a path take the list's exact bytes.
cp "$list" "$temporary/given-list.json"
jq '.reviewedExtensions="given-list.json"' "$temporary/agent-inputs.json" > "$temporary/path-inputs.json"
node "$root/scripts/release/build-suite-manifest.mjs" --version 9.9.9 --inputs "$temporary/path-inputs.json" --pinned "$temporary/pinned.json" --output "$temporary/path.json" >/dev/null
cmp "$temporary/path.json" "$temporary/list.json" && cmp "$temporary/path.reviewed-extensions.json" "$list" || { echo 'A list given by path was not pinned byte for byte' >&2; exit 1; }
sign() { openssl pkeyutl -sign -inkey "${2:-$temporary/publisher.key}" -rawin -in "$1" -out "$1.sig"; }
sign "$temporary/list.json"; sign "$list"
list_check() { HIVE_RELEASE_MANIFEST="$temporary/list.json" HIVE_RELEASE_INPUTS="$temporary/list-inputs.json" "$root/scripts/release/check-suite-release.sh" 9.9.9 "$@"; }
list_check > "$temporary/list-check.log" || { cat "$temporary/list-check.log" >&2; echo 'A signed and pinned list was refused' >&2; exit 1; }
grep -q 'reviewed extensions: list 3 (1 entries) signed and pinned' "$temporary/list-check.log" || { echo 'The list check was not reported' >&2; exit 1; }
# Tampering, a foreign or missing signature and a list the manifest does not pin are refused.
cp "$list" "$temporary/list.original"; cp "$list.sig" "$temporary/list.sig.original"
jq '.entries[0].version="0.2.4"' "$temporary/list.original" > "$list"
if list_check >/dev/null 2>&1; then echo 'A tampered list passed' >&2; exit 1; fi
sign "$list"
if list_check > "$temporary/list-check.log" 2>&1; then echo 'A re-signed list that the manifest does not pin passed' >&2; exit 1; fi
grep -q 'differ' "$temporary/list-check.log" || { cat "$temporary/list-check.log" >&2; echo 'The pin mismatch was not named' >&2; exit 1; }
cp "$temporary/list.original" "$list"; sign "$list" "$temporary/other.key"
if list_check > "$temporary/list-check.log" 2>&1; then echo 'A list signed by another key passed' >&2; exit 1; fi
grep -q 'Reviewed-extension list signature verification failed' "$temporary/list-check.log" || { echo 'The list signature failure was not named' >&2; exit 1; }
rm "$list.sig"
if list_check >/dev/null 2>&1; then echo 'A list without a signature passed' >&2; exit 1; fi
cp "$temporary/list.sig.original" "$list.sig"
# A manifest whose pinned SHA-256 differs from the list (signed after a hand edit) is refused by the rebuild.
jq '.components.magnus.reviewedExtensions.sha256=("0"*64)' "$temporary/list.json" > "$temporary/list-edited.json"
cp "$temporary/list.json" "$temporary/list.json.original"; mv "$temporary/list-edited.json" "$temporary/list.json"; sign "$temporary/list.json"
if list_check >/dev/null 2>&1; then echo 'A manifest pinning other list bytes passed' >&2; exit 1; fi
mv "$temporary/list.json.original" "$temporary/list.json"; sign "$temporary/list.json"
list_check >/dev/null || { echo 'The restored list release was refused' >&2; exit 1; }
# A list without the manifest pin is refused, and so is a release without the list it pins.
mv "$list" "$temporary/list.hidden"
if list_check >/dev/null 2>&1; then echo 'A release without its pinned list passed' >&2; exit 1; fi
mv "$temporary/list.hidden" "$list"
cp "$list" "$temporary/release.reviewed-extensions.json"
if "$root/scripts/release/check-suite-release.sh" 9.9.9 >/dev/null 2>&1; then echo 'An unpinned list beside a manifest passed' >&2; exit 1; fi
rm "$temporary/release.reviewed-extensions.json"
# --registry compares every entry's integrity with the npm registry (registry and npm stubbed).
mkdir -p "$temporary/npm-bin"
printf '#!/usr/bin/env bash\n[[ "$*" == *"view --registry=https://registry.npmjs.org/ @hivemagnus/lucent@0.2.3 dist.integrity"* ]] || exit 1\nprintf "%%s\\n" "${NPM_INTEGRITY:?}"\n' > "$temporary/npm-bin/npm"
cat > "$temporary/npm-bin/docker" <<'STUB'
#!/usr/bin/env bash
digest=sha256:$(printf '%064d' 7)
case "$*" in
  'buildx version') exit 0;;
  *'{{json .Manifest.Digest}}'*) printf '"%s"\n' "$digest";;
  *'{{json .Manifest}}'*) printf '{"digest":"%s","manifests":[{"platform":{"os":"linux","architecture":"amd64"}},{"platform":{"os":"linux","architecture":"arm64"}}]}\n' "$digest";;
  *) exit 1;;
esac
STUB
chmod +x "$temporary/npm-bin/npm" "$temporary/npm-bin/docker"
PATH="$temporary/npm-bin:$PATH" NPM_INTEGRITY=$lucent_integrity list_check --registry > "$temporary/npm.log" 2>&1 || { cat "$temporary/npm.log" >&2; echo 'A published integrity was refused' >&2; exit 1; }
grep -q 'npm: @hivemagnus/lucent@0.2.3' "$temporary/npm.log" || { cat "$temporary/npm.log" >&2; echo 'The npm integrity check did not run' >&2; exit 1; }
if PATH="$temporary/npm-bin:$PATH" NPM_INTEGRITY="sha512-$(printf 'X%.0s' {1..86})==" list_check --registry > "$temporary/npm.log" 2>&1; then echo 'A different npm integrity passed' >&2; exit 1; fi
grep -q 'the npm registry integrity differs' "$temporary/npm.log" || { cat "$temporary/npm.log" >&2; echo 'The npm integrity mismatch was not named' >&2; exit 1; }
# Invalid lists and inputs are refused before anything is written.
for change in '.reviewedExtensions.version=0' '.reviewedExtensions.version=1.5' '.reviewedExtensions.entries=[]' '.reviewedExtensions.issued="2026-12-01 00:00"' \
  '.reviewedExtensions.entries[0].integrity="sha1-abc"' '.reviewedExtensions.entries[0].packageTreeSha256="AB"' '.reviewedExtensions.entries[0].name="lucent"' \
  '.reviewedExtensions.entries[0].core="3.8"' '.reviewedExtensions.entries[0].extra=1' '.reviewedExtensions.entries+=[.reviewedExtensions.entries[0]]' '.reviewedExtensions.extra=1' 'del(.magnusAgent)'; do
  jq "$change" "$temporary/list-inputs.json" > "$temporary/bad-inputs.json"
  if node "$root/scripts/release/build-suite-manifest.mjs" --version 9.9.9 --inputs "$temporary/bad-inputs.json" --pinned "$temporary/pinned.json" --output "$temporary/bad.json" >/dev/null 2>&1; then echo "An invalid reviewed-extension list passed: $change" >&2; exit 1; fi
done
# --check never rewrites the list: a different list than the inputs describe is refused.
jq --argjson entry "$(entry 0.2.4)" '.reviewedExtensions.entries=[$entry]' "$temporary/list-inputs.json" > "$temporary/bad-inputs.json"
if node "$root/scripts/release/build-suite-manifest.mjs" --version 9.9.9 --check --inputs "$temporary/bad-inputs.json" --output "$temporary/list.json" >/dev/null 2>&1; then echo 'A list that differs from the inputs passed --check' >&2; exit 1; fi
cmp "$list" "$temporary/list.original" || { echo '--check rewrote the list' >&2; exit 1; }
# Manifests without the field (3.20.x and earlier) are checked as before.
[[ ! -e "$temporary/release.reviewed-extensions.json" ]] && jq -e '.components.magnus.reviewedExtensions==null' "$temporary/original.json" >/dev/null || { echo 'A release without a list gained one' >&2; exit 1; }
# Withdrawn releases are carried, sorted, by the signed manifest; invalid lists are refused.
mkdir -p "$root/releases"
for version in 3.2.1 3.12.8 3.12.9; do printf '{"version":"%s"}\n' "$version" > "$root/releases/$version.json"; done
git -C "$root" add releases && git -C "$root" -c user.name='Synthetic Test' -c user.email=test@example.com commit -qm 'Synthetic releases'
jq '.withdrawn=[{version:"3.12.8",action:"refuse",reason:"Signed but never published",replacement:"3.12.9"},{version:"3.2.1",action:"warn",reason:"Failed its release scan"}]' "$temporary/inputs.json" > "$temporary/withdrawn-inputs.json"
node "$root/scripts/release/build-suite-manifest.mjs" --version 9.9.9 --inputs "$temporary/withdrawn-inputs.json" --pinned "$temporary/pinned.json" --output "$temporary/withdrawn.json" >/dev/null
jq -e '.withdrawn==[{version:"3.2.1",action:"warn",reason:"Failed its release scan"},{version:"3.12.8",action:"refuse",reason:"Signed but never published",replacement:"3.12.9"}]' "$temporary/withdrawn.json" >/dev/null || { echo 'The withdrawn releases were not carried' >&2; exit 1; }
diff <(jq -S 'del(.withdrawn)' "$temporary/withdrawn.json") <(jq -S . "$temporary/original.json") >&2 || { echo 'withdrawn changed more than the list' >&2; exit 1; }
for change in '.withdrawn=[]' '.withdrawn=[{version:"9.9.9",action:"refuse",reason:"x"}]' '.withdrawn=[{version:"1.9.9",action:"refuse",reason:"x"}]' '.withdrawn=[{version:"3.12.8",action:"delete",reason:"x"}]' '.withdrawn=[{version:"3.12.8",action:"refuse",reason:""}]' '.withdrawn=[{version:"3.12.8",action:"refuse",reason:"x",extra:1}]' '.withdrawn=[{version:"3.12.8",action:"refuse",reason:"x",replacement:"3.12.7"}]' '.withdrawn=[{version:"3.12.8",action:"refuse",reason:"x"},{version:"3.12.8",action:"warn",reason:"y"}]'; do
  jq "$change" "$temporary/inputs.json" > "$temporary/bad-inputs.json"
  if node "$root/scripts/release/build-suite-manifest.mjs" --version 9.9.9 --inputs "$temporary/bad-inputs.json" --pinned "$temporary/pinned.json" --output "$temporary/bad.json" >/dev/null 2>&1; then echo "An invalid withdrawn list passed: $change" >&2; exit 1; fi
done
# The list is cumulative: a later release must keep every entry of the newest earlier manifest.
printf '{"version":"9.9.8","withdrawn":[{"version":"3.12.8","action":"refuse","reason":"x"}]}\n' > "$root/releases/9.9.8.json"
git -C "$root" add releases && git -C "$root" -c user.name='Synthetic Test' -c user.email=test@example.com commit -qm 'Synthetic withdrawal'
if node "$root/scripts/release/build-suite-manifest.mjs" --version 9.9.9 --inputs "$temporary/inputs.json" --pinned "$temporary/pinned.json" --output "$temporary/bad.json" >/dev/null 2>&1; then echo 'A withdrawal was dropped' >&2; exit 1; fi
node "$root/scripts/release/build-suite-manifest.mjs" --version 9.9.9 --inputs "$temporary/withdrawn-inputs.json" --pinned "$temporary/pinned.json" --output "$temporary/withdrawn.json" >/dev/null
git -C "$root" rm -q releases/9.9.8.json && git -C "$root" -c user.name='Synthetic Test' -c user.email=test@example.com commit -qm 'Drop synthetic withdrawal'
# List versions only grow from one release to the next; the same version keeps the same bytes.
jq -n --arg sha "$(sha256sum "$list" | cut -d' ' -f1)" '{version:"9.9.8",components:{magnus:{reviewedExtensions:{version:3,sha256:$sha}}}}' > "$root/releases/9.9.8.json"
git -C "$root" add releases && git -C "$root" -c user.name='Synthetic Test' -c user.email=test@example.com commit -qm 'Synthetic list release'
node "$root/scripts/release/build-suite-manifest.mjs" --version 9.9.9 --inputs "$temporary/list-inputs.json" --pinned "$temporary/pinned.json" --output "$temporary/same.json" >/dev/null || { echo 'The same list in the next release was refused' >&2; exit 1; }
jq '.reviewedExtensions.version=2' "$temporary/list-inputs.json" > "$temporary/bad-inputs.json"
if node "$root/scripts/release/build-suite-manifest.mjs" --version 9.9.9 --inputs "$temporary/bad-inputs.json" --pinned "$temporary/pinned.json" --output "$temporary/bad.json" > /dev/null 2> "$temporary/bad.log"; then echo 'A lower list version passed' >&2; exit 1; fi
grep -q 'is lower than 3 in 9.9.8' "$temporary/bad.log" || { cat "$temporary/bad.log" >&2; echo 'The lower list version was not named' >&2; exit 1; }
jq --argjson entry "$(entry 0.2.4)" '.reviewedExtensions.entries=[$entry]' "$temporary/list-inputs.json" > "$temporary/bad-inputs.json"
if node "$root/scripts/release/build-suite-manifest.mjs" --version 9.9.9 --inputs "$temporary/bad-inputs.json" --pinned "$temporary/pinned.json" --output "$temporary/bad.json" >/dev/null 2>&1; then echo 'Other bytes under the same list version passed' >&2; exit 1; fi
jq --argjson entry "$(entry 0.2.4)" '.reviewedExtensions.version=4 | .reviewedExtensions.entries+=[$entry]' "$temporary/list-inputs.json" > "$temporary/next-inputs.json"
node "$root/scripts/release/build-suite-manifest.mjs" --version 9.9.9 --inputs "$temporary/next-inputs.json" --pinned "$temporary/pinned.json" --output "$temporary/next.json" >/dev/null || { echo 'A higher list version was refused' >&2; exit 1; }
git -C "$root" rm -q releases/9.9.8.json && git -C "$root" -c user.name='Synthetic Test' -c user.email=test@example.com commit -qm 'Drop synthetic list release'
# Ardent Project Studio is offered when the inputs name its image, and no profile selects it.
jq '.products.ardentstudio={image:"ghcr.io/example/ardent-studio:0.1.0",version:"0.1.0",platforms:["linux/amd64","linux/arm64"]}' "$temporary/inputs.json" > "$temporary/studio-inputs.json"
jq --arg digest "$(digest 7)" '.ardentstudio=("ghcr.io/example/ardent-studio@"+$digest)' "$temporary/pinned.json" > "$temporary/studio-pinned.json"
node "$root/scripts/release/build-suite-manifest.mjs" --version 9.9.9 --inputs "$temporary/studio-inputs.json" --pinned "$temporary/studio-pinned.json" --output "$temporary/studio.json" >/dev/null
jq -e '
  .components.ardentstudio as $studio |
  $studio.kind=="application" and $studio.storageFormat=="ardentstudio-v1" and $studio.version=="0.1.0" and
  $studio.image==("ghcr.io/example/ardent-studio@sha256:"+("0"*63)+"7") and $studio.service.user=="1000:1000" and
  $studio.service.healthcheck.test==["CMD","node","/app/healthcheck.mjs"] and ($studio|has("requiresLocal")|not) and
  $studio.catalog.consoleSection=="studio" and $studio.catalog.connection.consolePath=="/studio" and
  $studio.catalog.connection.browserPrefix=="/api/ardentstudio" and $studio.catalog.dependencies==["magnus","oathweave","hivemem"] and
  all(.profiles[]; index("ardentstudio")==null) and (.profiles.full|length)==18
' "$temporary/studio.json" >/dev/null || { echo 'The Ardent Project Studio contract is not the reviewed one' >&2; exit 1; }
diff <(jq 'del(.components.ardentstudio)' "$temporary/studio.json") <(jq . "$temporary/original.json") >/dev/null || { echo 'Offering Ardent Project Studio changed another component' >&2; exit 1; }
jq '.products["unreviewed-product"]=.products.ardentstudio' "$temporary/studio-inputs.json" > "$temporary/bad-inputs.json"
jq '.["unreviewed-product"]=.ardentstudio' "$temporary/studio-pinned.json" > "$temporary/bad-pinned.json"
if node "$root/scripts/release/build-suite-manifest.mjs" --version 9.9.9 --inputs "$temporary/bad-inputs.json" --pinned "$temporary/bad-pinned.json" --output "$temporary/bad.json" >/dev/null 2>&1; then echo 'An unknown product image passed' >&2; exit 1; fi
# Crossing Studio schema 17 must rehearse a migration and roll back via the backup.
jq '.products.ardentstudio |= (.version="0.12.0" | .image="ghcr.io/example/ardent-studio:0.12.0")' "$temporary/studio-inputs.json" > "$temporary/studio-upgrade-inputs.json"
node "$root/scripts/release/build-suite-manifest.mjs" --version 9.9.9 --inputs "$temporary/studio-upgrade-inputs.json" --pinned "$temporary/studio-pinned.json" --output "$temporary/studio-upgrade.json" >/dev/null
jq -e '.components.ardentstudio | .storageFormat=="ardentstudio-schema-17" and
  .readableFormats==[.storageFormat] and .migration=={from:"ardentstudio-v1",command:["migrate","--backup-dir","/data/migration-backups"]}' "$temporary/studio-upgrade.json" >/dev/null
[[ $(bash "$repository/scripts/release/rollback-crossing.sh" "$temporary/studio.json" "$temporary/studio-upgrade.json") == ardentstudio ]] || { echo 'Studio rollback must restore the pre-migration data' >&2; exit 1; }
# Explicit hardened datastore selection preserves historical defaults and declares each
# collation transition. Test input failures before any network or host mutation.
jq '.datastoreProfile="runtime-2026-11" | .version="3.2.1"' "$temporary/inputs.json" > "$temporary/runtime-inputs.json"
jq --arg redis "ghcr.io/cheftaco/hive-redis@$(digest 8)" --arg qdrant "ghcr.io/cheftaco/hive-qdrant@$(digest 9)" \
  --arg pg17 "ghcr.io/cheftaco/hive-postgres@$(digest 10)" --arg pg18 "ghcr.io/cheftaco/hive-postgres@$(digest 11)" \
  '.+{"datastore:redis":$redis,"datastore:qdrant":$qdrant,"datastore:postgres17":$pg17,"datastore:postgres18":$pg18}' \
  "$temporary/pinned.json" > "$temporary/runtime-pinned.json"
node "$root/scripts/release/build-suite-manifest.mjs" --version 3.2.1 --inputs "$temporary/runtime-inputs.json" --pinned "$temporary/runtime-pinned.json" --output "$temporary/runtime.json" >/dev/null
jq -e --slurpfile old "$temporary/original.json" --slurpfile pinned "$temporary/runtime-pinned.json" '
  (.components as $components | all(["magnus-postgres","chattermost-postgres","cindertrace-postgres"][]; . as $name |
    $components[$name].storageFormat==($old[0].components[$name].storageFormat+"-runtime2") and
    $components[$name].readableFormats==[$components[$name].storageFormat] and
    $components[$name].migration=={from:$old[0].components[$name].storageFormat,command:["hive-pg-reconcile"]} and
    (($old[0].components[$name].readableFormats // [])|index($components[$name].storageFormat))==null)) and
  .components["magnus-postgres"].image==$pinned[0]["datastore:postgres17"] and
  .components["chattermost-postgres"].image==$pinned[0]["datastore:postgres17"] and
  .components["cindertrace-postgres"].image==$pinned[0]["datastore:postgres18"] and
  all(.components|to_entries[]|select(.key|endswith("-redis")); .value.image==$pinned[0]["datastore:redis"] and .value.storageFormat=="redis-aof-v1") and
  .components["hivemem-qdrant"].image==$pinned[0]["datastore:qdrant"] and
  .components["hivemem-qdrant"].storageFormat=="qdrant-v1.18.1" and
  .components["magnus-postgres"].version=="17.11" and .components["cindertrace-postgres"].version=="18.6"
' "$temporary/runtime.json" >/dev/null || { echo 'The hardened datastore migration contract is incomplete' >&2; exit 1; }
node "$root/scripts/release/build-suite-manifest.mjs" --version 3.2.1 --check --inputs "$temporary/runtime-inputs.json" --output "$temporary/runtime.json" >/dev/null
# A patched library selects new immutable images without rewriting historical tags or
# changing the already reviewed collation/storage transition.
node --input-type=module - "$root/scripts/suite/release-contracts.mjs" <<'NODE'
import assert from 'node:assert/strict';
import { pathToFileURL } from 'node:url';
const { datastoreProfileReferences: references } = await import(pathToFileURL(process.argv[2]));
const old = references('runtime-2026-11'), patched = references('runtime-2026-11-xslt');
assert.equal(old['datastore:postgres17'].image, 'ghcr.io/cheftaco/hive-postgres:17.11-3');
assert.equal(old['datastore:postgres18'].image, 'ghcr.io/cheftaco/hive-postgres:18.6-3');
assert.equal(patched['datastore:postgres17'].image, 'ghcr.io/cheftaco/hive-postgres:17.11-4');
assert.equal(patched['datastore:postgres18'].image, 'ghcr.io/cheftaco/hive-postgres:18.6-4');
assert.deepEqual(patched['datastore:redis'], old['datastore:redis']);
assert.deepEqual(patched['datastore:qdrant'], old['datastore:qdrant']);
NODE
jq '.datastoreProfile="runtime-2026-11-xslt"' "$temporary/runtime-inputs.json" > "$temporary/patched-inputs.json"
node "$root/scripts/release/build-suite-manifest.mjs" --version 3.2.1 --inputs "$temporary/patched-inputs.json" --pinned "$temporary/runtime-pinned.json" --output "$temporary/patched.json" >/dev/null
cmp "$temporary/runtime.json" "$temporary/patched.json" || { echo 'The library patch changed the storage or product contract' >&2; exit 1; }
# A PostgreSQL security minor release selects new immutable images for the same majors.
# Only the datastore image and recorded minor version change: the storage format, readable
# formats and explicit reconciliation stay exactly the xslt profile's, so an upgrade from it
# needs no storage transition. Superseded profiles are refused for later suite releases.
node --input-type=module - "$root/scripts/suite/release-contracts.mjs" <<'NODE'
import assert from 'node:assert/strict';
import { pathToFileURL } from 'node:url';
const { datastoreProfileReferences: references, assertDatastoreProfileCurrent: current } = await import(pathToFileURL(process.argv[2]));
const xslt = references('runtime-2026-11-xslt'), minor = references('runtime-2026-11-pg1712');
assert.equal(xslt['datastore:postgres17'].image, 'ghcr.io/cheftaco/hive-postgres:17.11-4');
assert.equal(xslt['datastore:postgres18'].image, 'ghcr.io/cheftaco/hive-postgres:18.6-4');
assert.equal(minor['datastore:postgres17'].image, 'ghcr.io/cheftaco/hive-postgres:17.12-1');
assert.equal(minor['datastore:postgres18'].image, 'ghcr.io/cheftaco/hive-postgres:18.7-1');
assert.equal(minor['datastore:postgres17'].version, '17.12');
assert.equal(minor['datastore:postgres18'].version, '18.7');
assert.deepEqual(minor['datastore:redis'], xslt['datastore:redis']);
assert.deepEqual(minor['datastore:qdrant'], xslt['datastore:qdrant']);
for (const version of ['3.2.1', '3.6.1']) current(version, 'runtime-2026-11-xslt');
current('3.2.1', 'runtime-2026-11');
for (const version of ['3.6.2', '3.7.0', '4.0.0']) assert.throws(() => current(version, 'runtime-2026-11-xslt'), /superseded/);
assert.throws(() => current('3.3.0', 'runtime-2026-11'), /superseded/);
current('3.7.0', 'runtime-2026-11-pg1712');
assert.throws(() => current('3.8.0', 'runtime-2026-11-pg1712'), /superseded/);
// The libxslt patch of the same minor releases: new immutable PostgreSQL tags only.
const patch = references('runtime-2026-11-pg1712-xslt');
assert.equal(patch['datastore:postgres17'].image, 'ghcr.io/cheftaco/hive-postgres:17.12-2');
assert.equal(patch['datastore:postgres18'].image, 'ghcr.io/cheftaco/hive-postgres:18.7-2');
assert.equal(patch['datastore:postgres17'].version, minor['datastore:postgres17'].version);
assert.equal(patch['datastore:postgres18'].version, minor['datastore:postgres18'].version);
assert.deepEqual(patch['datastore:redis'], minor['datastore:redis']);
assert.deepEqual(patch['datastore:qdrant'], minor['datastore:qdrant']);
current('3.14.0', 'runtime-2026-11-pg1712-xslt');
assert.throws(() => current('3.14.1', 'runtime-2026-11-pg1712-xslt'), /superseded/);
// The Zstandard patch of the same minor releases: new immutable PostgreSQL tags only.
const zstd = references('runtime-2026-11-pg1712-zstd');
assert.equal(zstd['datastore:postgres17'].image, 'ghcr.io/cheftaco/hive-postgres:17.12-3');
assert.equal(zstd['datastore:postgres18'].image, 'ghcr.io/cheftaco/hive-postgres:18.7-3');
assert.equal(zstd['datastore:postgres17'].version, patch['datastore:postgres17'].version);
assert.equal(zstd['datastore:postgres18'].version, patch['datastore:postgres18'].version);
assert.deepEqual(zstd['datastore:redis'], patch['datastore:redis']);
assert.deepEqual(zstd['datastore:qdrant'], patch['datastore:qdrant']);
current('3.14.3', 'runtime-2026-11-pg1712-zstd');
assert.throws(() => current('3.15.0', 'runtime-2026-11-pg1712-zstd'), /superseded/);
// The OpenSSL patch of the Redis image: a new immutable Redis tag only.
const openssl = references('runtime-2026-11-pg1712-zstd-openssl');
assert.equal(openssl['datastore:redis'].image, 'ghcr.io/cheftaco/hive-redis:8.2.10-3');
assert.equal(openssl['datastore:redis'].version, zstd['datastore:redis'].version);
assert.deepEqual(openssl['datastore:qdrant'], zstd['datastore:qdrant']);
assert.deepEqual(openssl['datastore:postgres17'], zstd['datastore:postgres17']);
assert.deepEqual(openssl['datastore:postgres18'], zstd['datastore:postgres18']);
current('3.21.2', 'runtime-2026-11-pg1712-zstd-openssl');
assert.throws(() => current('3.21.3', 'runtime-2026-11-pg1712-zstd-openssl'), /superseded/);
// OpenSSL 3.5.10 in the Redis image: a new immutable Redis tag only.
const openssl3510 = references('runtime-2026-11-pg1712-zstd-openssl3510');
assert.equal(openssl3510['datastore:redis'].image, 'ghcr.io/cheftaco/hive-redis:8.2.10-4');
assert.equal(openssl3510['datastore:redis'].version, openssl['datastore:redis'].version);
assert.deepEqual(openssl3510['datastore:qdrant'], openssl['datastore:qdrant']);
assert.deepEqual(openssl3510['datastore:postgres17'], openssl['datastore:postgres17']);
assert.deepEqual(openssl3510['datastore:postgres18'], openssl['datastore:postgres18']);
current('3.21.2', 'runtime-2026-11-pg1712-zstd-openssl3510');
assert.throws(() => current('3.21.3', 'runtime-2026-11-pg1712-zstd-openssl3510'), /superseded/);
// OpenSSL 4.0.4 in the PostgreSQL and Qdrant images: new immutable tags of the same versions.
const openssl404 = references('runtime-2026-12-openssl404');
assert.deepEqual(openssl404['datastore:redis'], openssl3510['datastore:redis']);
assert.equal(openssl404['datastore:qdrant'].image, 'ghcr.io/cheftaco/hive-qdrant:1.18.3-4');
assert.equal(openssl404['datastore:qdrant'].version, openssl3510['datastore:qdrant'].version);
assert.equal(openssl404['datastore:postgres17'].image, 'ghcr.io/cheftaco/hive-postgres:17.12-4');
assert.equal(openssl404['datastore:postgres17'].version, openssl3510['datastore:postgres17'].version);
assert.equal(openssl404['datastore:postgres18'].image, 'ghcr.io/cheftaco/hive-postgres:18.7-4');
assert.equal(openssl404['datastore:postgres18'].version, openssl3510['datastore:postgres18'].version);
current('9.9.9', 'runtime-2026-12-openssl404');
const organization = references('runtime-2026-12-openssl404-hivemagnus');
for (const [name, spec] of Object.entries(openssl404)) {
  assert.deepEqual(organization[name], { ...spec, image: spec.image.replace('ghcr.io/cheftaco/', 'ghcr.io/hivemagnus/') });
}
current('9.9.9', 'runtime-2026-12-openssl404-hivemagnus');
NODE
jq '.datastoreProfile="runtime-2026-11-xslt"' "$temporary/inputs.json" > "$temporary/xslt-inputs.json"
jq '.datastoreProfile="runtime-2026-11-pg1712"' "$temporary/inputs.json" > "$temporary/minor-inputs.json"
jq --arg pg17 "ghcr.io/cheftaco/hive-postgres@$(digest 12)" --arg pg18 "ghcr.io/cheftaco/hive-postgres@$(digest 13)" \
  '.+{"datastore:postgres17":$pg17,"datastore:postgres18":$pg18}' "$temporary/runtime-pinned.json" > "$temporary/minor-pinned.json"
if node "$root/scripts/release/build-suite-manifest.mjs" --version 9.9.9 --inputs "$temporary/xslt-inputs.json" --pinned "$temporary/runtime-pinned.json" --output "$temporary/bad.json" >/dev/null 2>&1; then echo 'A superseded datastore profile passed for a later release' >&2; exit 1; fi
jq '.version="3.6.1"' "$temporary/xslt-inputs.json" > "$temporary/xslt-historical.json"
jq '.version="3.6.1"' "$temporary/minor-inputs.json" > "$temporary/minor-historical.json"
node "$root/scripts/release/build-suite-manifest.mjs" --version 3.6.1 --inputs "$temporary/xslt-historical.json" --pinned "$temporary/runtime-pinned.json" --output "$temporary/xslt.json" >/dev/null
node "$root/scripts/release/build-suite-manifest.mjs" --version 3.6.1 --inputs "$temporary/minor-historical.json" --pinned "$temporary/minor-pinned.json" --output "$temporary/minor-same.json" >/dev/null
jq '.version="3.7.0"' "$temporary/minor-inputs.json" > "$temporary/minor-370.json"
node "$root/scripts/release/build-suite-manifest.mjs" --version 3.7.0 --inputs "$temporary/minor-370.json" --pinned "$temporary/minor-pinned.json" --output "$temporary/minor.json" >/dev/null
jq -e --slurpfile pinned "$temporary/minor-pinned.json" '
  .components["magnus-postgres"].image==$pinned[0]["datastore:postgres17"] and .components["chattermost-postgres"].image==$pinned[0]["datastore:postgres17"] and
  .components["cindertrace-postgres"].image==$pinned[0]["datastore:postgres18"] and
  .components["magnus-postgres"].version=="17.12" and .components["chattermost-postgres"].version=="17.12" and .components["cindertrace-postgres"].version=="18.7"
' "$temporary/minor.json" >/dev/null || { echo 'The PostgreSQL minor profile did not select its images' >&2; exit 1; }
strip='del(.components[]|select(.kind=="datastore" and (.image|startswith("ghcr.io/cheftaco/hive-postgres@")))|.image,.version)'
cmp <(jq -S "$strip" "$temporary/xslt.json") <(jq -S "$strip" "$temporary/minor-same.json") || { echo 'The PostgreSQL minor release changed a storage or product contract' >&2; exit 1; }
jq '.datastoreProfile="runtime-2026-11-pg1712-xslt" | .version="3.6.1"' "$temporary/inputs.json" > "$temporary/patch-inputs.json"
jq --arg pg17 "ghcr.io/cheftaco/hive-postgres@$(digest 14)" --arg pg18 "ghcr.io/cheftaco/hive-postgres@$(digest 15)" \
  '.+{"datastore:postgres17":$pg17,"datastore:postgres18":$pg18}' "$temporary/runtime-pinned.json" > "$temporary/patch-pinned.json"
node "$root/scripts/release/build-suite-manifest.mjs" --version 3.6.1 --inputs "$temporary/patch-inputs.json" --pinned "$temporary/patch-pinned.json" --output "$temporary/patch-same.json" >/dev/null
cmp <(jq -S "$strip" "$temporary/minor-same.json") <(jq -S "$strip" "$temporary/patch-same.json") || { echo 'The PostgreSQL library patch changed a storage or product contract' >&2; exit 1; }
if node "$root/scripts/release/build-suite-manifest.mjs" --version 9.9.9 --inputs "$temporary/minor-inputs.json" --pinned "$temporary/minor-pinned.json" --output "$temporary/bad.json" >/dev/null 2>&1; then echo 'The superseded PostgreSQL minor profile passed for a later release' >&2; exit 1; fi
for profile in unknown legacy null; do
  jq --arg profile "$profile" '.datastoreProfile=(if $profile=="null" then null else $profile end)' "$temporary/runtime-inputs.json" > "$temporary/bad-inputs.json"
  if node "$root/scripts/release/build-suite-manifest.mjs" --version 3.2.1 --inputs "$temporary/bad-inputs.json" --pinned "$temporary/runtime-pinned.json" --output "$temporary/bad.json" >/dev/null 2>&1; then echo 'An unknown datastore profile passed' >&2; exit 1; fi
done
for mutation in 'del(.["datastore:postgres17"])' '.["datastore:redis"]="ghcr.io/example/other@sha256:"+("a"*64)'; do
  jq "$mutation" "$temporary/runtime-pinned.json" > "$temporary/bad-pinned.json"
  if node "$root/scripts/release/build-suite-manifest.mjs" --version 3.2.1 --inputs "$temporary/runtime-inputs.json" --pinned "$temporary/bad-pinned.json" --output "$temporary/bad.json" >/dev/null 2>&1; then echo 'An incomplete or foreign datastore pin passed' >&2; exit 1; fi
done
# Emberpath 2.2.0 and HiveSkills 1.5.0 change their product data formats. Their upgrade is an
# explicit storage transition running each product's own migrate; older pins stay unchanged.
jq -e '.components.emberpath.storageFormat=="emberpath-v1" and .components.hiveskills.storageFormat=="hiveskills-v1" and
  (.components.emberpath|has("migration") or has("readableFormats")|not) and (.components.hiveskills|has("migration") or has("readableFormats")|not)' \
  "$temporary/original.json" >/dev/null || { echo 'Older product pins gained a data format transition' >&2; exit 1; }
# Emberpath 2.6.0's managed-format-3 migrates from managed-format-2.
for versions in '2.1.0 1.4.0 emberpath-v1 hiveskills-v1' '2.2.0 1.4.0 emberpath-managed-format-2 hiveskills-v1' '2.1.0 1.5.0 emberpath-v1 hiveskills-managed-format-3' '2.3.1 1.5.0 emberpath-managed-format-2 hiveskills-managed-format-3' '2.5.4 1.9.0 emberpath-managed-format-2 hiveskills-managed-format-3' '2.6.0 1.9.0 emberpath-managed-format-3 hiveskills-managed-format-3' '2.7.1 1.9.0 emberpath-managed-format-3 hiveskills-managed-format-3'; do
  read -r router skills router_format skills_format <<< "$versions"
  router_from=emberpath-v1; [[ "$router_format" != emberpath-managed-format-3 ]] || router_from=emberpath-managed-format-2
  jq --arg router "$router" --arg skills "$skills" '.products.emberpath.version=$router | .products.hiveskills.version=$skills' "$temporary/inputs.json" > "$temporary/format-inputs.json"
  node "$root/scripts/release/build-suite-manifest.mjs" --version 9.9.9 --inputs "$temporary/format-inputs.json" --pinned "$temporary/pinned.json" --output "$temporary/format.json" >/dev/null
  jq -e --arg router "$router_format" --arg skills "$skills_format" --arg router_from "$router_from" '
    def transition($name; $format; $from):
      .components[$name] as $c | $c.storageFormat==$format and
      (if $format==$from then ($c|has("migration") or has("readableFormats")|not)
       else $c.readableFormats==[$format] and $c.migration=={from:$from,command:["migrate","--backup-dir","/data/migration-backups"]} end);
    transition("emberpath"; $router; $router_from) and transition("hiveskills"; $skills; "hiveskills-v1")
  ' "$temporary/format.json" >/dev/null || { echo "The product data format contract is wrong for $versions" >&2; exit 1; }
  diff <(jq 'del(.components.emberpath, .components.hiveskills)' "$temporary/format.json") <(jq 'del(.components.emberpath, .components.hiveskills)' "$temporary/original.json") >/dev/null || { echo 'A product data format changed another component' >&2; exit 1; }
done
# HiveSkills 1.10.0 moves from managed-format-3 to -5, and Oathweave 2.5.0 from oathweave-v1 to
# managed-format-2, each with its own migrate; earlier pins keep their formats. Oathweave 2.10.0
# (the key store migration) moves from managed-format-2 to -3; 2.9.3 stays on -2.
compact_verifier_pins='
  .products["hive-registry"].version="1.8.2" |
  .products.emberpath.version="2.14.1" |
  .products.hivemem.version="1.15.2" |
  .products.hiveskills.version="1.13.1" |
  .products.magnus.version="4.5.2" |
  .products["magnus-gateway"].version="4.5.2" |
  .products.cindertrace.version="0.13.1" |
  .products.chattermost.version="0.13.2" |
  .products.emberfold.version="0.8.1"'
for versions in '1.9.1 2.4.0 hiveskills-managed-format-3 oathweave-v1' '1.10.0 2.4.0 hiveskills-managed-format-5 oathweave-v1' '1.11.1 2.5.0 hiveskills-managed-format-5 oathweave-managed-format-2' '1.11.1 2.6.0 hiveskills-managed-format-5 oathweave-managed-format-2' '1.12.0 2.6.0 hiveskills-managed-format-6 oathweave-managed-format-2' '2.0.0 2.6.0 hiveskills-managed-format-6 oathweave-managed-format-2' \
  '1.12.1 2.9.3 hiveskills-managed-format-6 oathweave-managed-format-2' '1.12.2 2.10.0 hiveskills-managed-format-6 oathweave-managed-format-3' '1.13.1 2.11.4 hiveskills-managed-format-6 oathweave-managed-format-3' '1.13.2 3.0.0 hiveskills-managed-format-6 oathweave-managed-format-3'; do
  read -r skills identity skills_format identity_format <<< "$versions"
  case "$skills_format" in hiveskills-managed-format-5) skills_from=hiveskills-managed-format-3;; hiveskills-managed-format-6) skills_from=hiveskills-managed-format-5;; *) skills_from=hiveskills-v1;; esac
  identity_from=oathweave-v1; [[ "$identity_format" != oathweave-managed-format-3 ]] || identity_from=oathweave-managed-format-2
  format_inputs='.products.emberpath.version="2.6.0"'
  if [[ "$identity" == 2.11.4 || "$identity" == 3.0.0 ]]; then format_inputs=$compact_verifier_pins; fi
  jq --arg skills "$skills" --arg identity "$identity" "$format_inputs"' | .products.hiveskills.version=$skills | .products.oathweave.version=$identity' "$temporary/inputs.json" > "$temporary/format-inputs.json"
  node "$root/scripts/release/build-suite-manifest.mjs" --version 9.9.9 --inputs "$temporary/format-inputs.json" --pinned "$temporary/pinned.json" --output "$temporary/format.json" >/dev/null
  jq -e --arg skills "$skills_format" --arg skills_from "$skills_from" --arg identity "$identity_format" --arg identity_from "$identity_from" '
    .components.hiveskills as $h | .components.oathweave as $o |
    $h.storageFormat==$skills and $h.readableFormats==[$skills] and $h.migration=={from:$skills_from,command:["migrate","--backup-dir","/data/migration-backups"]} and
    $o.storageFormat==$identity and
    (if $identity=="oathweave-v1" then ($o|has("migration") or has("readableFormats")|not)
     else $o.readableFormats==[$identity] and $o.migration=={from:$identity_from,command:["migrate","--backup-dir","/data/migration-backups"]} end)
  ' "$temporary/format.json" >/dev/null || { echo "The HiveSkills or Oathweave data format contract is wrong for $versions" >&2; exit 1; }
  cp "$temporary/format.json" "$temporary/format-$skills.json"
done
# Oathweave 2.9.3 and older refuse a database that has the key store migration: a code-only rollback
# from a release pinning 2.10.0 to one pinning 2.9.3 crosses it, and one between two releases on
# managed-format-3 does not. The upgrade the other way is the declared migration.
[[ $(bash "$repository/scripts/release/rollback-crossing.sh" "$temporary/format-1.12.1.json" "$temporary/format-1.12.2.json") == oathweave ]] || { echo 'A rollback across Oathweave managed-format-3 is not refused' >&2; exit 1; }
[[ -z $(bash "$repository/scripts/release/rollback-crossing.sh" "$temporary/format-1.12.2.json" "$temporary/format-1.13.1.json") ]] || { echo 'A rollback within Oathweave managed-format-3 is refused' >&2; exit 1; }
jq -e '.components.oathweave.migration.from=="oathweave-managed-format-2"' "$temporary/format-1.12.2.json" >/dev/null || { echo 'Oathweave managed-format-3 does not migrate from managed-format-2' >&2; exit 1; }
# HiveSkills 1.12.0 refuses a downgrade across managed-format-6: a code-only rollback to a release
# pinning 1.11.1 crosses it, and one between two releases on format-6 does not.
[[ $(bash "$repository/scripts/release/rollback-crossing.sh" "$temporary/format-1.11.1.json" "$temporary/format-1.12.0.json") == hiveskills ]] || { echo 'A rollback across HiveSkills managed-format-6 is not refused' >&2; exit 1; }
[[ -z $(bash "$repository/scripts/release/rollback-crossing.sh" "$temporary/format-1.12.0.json" "$temporary/format-2.0.0.json") ]] || { echo 'A rollback within HiveSkills managed-format-6 is refused' >&2; exit 1; }
jq 'del(.products.oathweave.version)' "$temporary/inputs.json" > "$temporary/bad-inputs.json"
if node "$root/scripts/release/build-suite-manifest.mjs" --version 9.9.9 --inputs "$temporary/bad-inputs.json" --pinned "$temporary/pinned.json" --output "$temporary/bad.json" >/dev/null 2>&1; then echo 'An Oathweave pin without an exact version skipped its data format review' >&2; exit 1; fi
jq 'del(.products.emberpath.version)' "$temporary/inputs.json" > "$temporary/bad-inputs.json"
if node "$root/scripts/release/build-suite-manifest.mjs" --version 9.9.9 --inputs "$temporary/bad-inputs.json" --pinned "$temporary/pinned.json" --output "$temporary/bad.json" >/dev/null 2>&1; then echo 'A product without an exact version skipped its data format review' >&2; exit 1; fi
# HiveMem 1.9.0 moves Emberpath's former memory principal, hive-router, to emberpath as its signed
# initialization; older HiveMem pins have none and stay byte for byte.
jq -e '.components.hivemem|has("initialization")|not' "$temporary/original.json" >/dev/null || { echo 'An older HiveMem gained an initialization' >&2; exit 1; }
for version in 1.9.0 1.10.2 2.0.0; do
  jq --arg version "$version" '.products.hivemem.version=$version' "$temporary/inputs.json" > "$temporary/memory-inputs.json"
  node "$root/scripts/release/build-suite-manifest.mjs" --version 9.9.9 --inputs "$temporary/memory-inputs.json" --pinned "$temporary/pinned.json" --output "$temporary/memory.json" >/dev/null
  jq -e '.components.hivemem as $memory | $memory.initialization=={image:$memory.image,
      command:["rename-agent","--from","hive-router","--to","emberpath"],
      verificationCommand:["rename-agent","--from","hive-router","--to","emberpath","--verify"]}' "$temporary/memory.json" >/dev/null || { echo "HiveMem $version lacks the reviewed memory identity rename" >&2; exit 1; }
  diff <(jq 'del(.components.hivemem)' "$temporary/memory.json") <(jq 'del(.components.hivemem)' "$temporary/original.json") >/dev/null || { echo 'The memory identity rename changed another component' >&2; exit 1; }
done
jq '.products.hivemem.version="1.8.9"' "$temporary/inputs.json" > "$temporary/memory-inputs.json"
node "$root/scripts/release/build-suite-manifest.mjs" --version 9.9.9 --inputs "$temporary/memory-inputs.json" --pinned "$temporary/pinned.json" --output "$temporary/memory.json" >/dev/null
jq -e '.components.hivemem|has("initialization")|not' "$temporary/memory.json" >/dev/null || { echo 'HiveMem 1.8.9 gained an initialization' >&2; exit 1; }
# Embermend requires an explicit reviewed bridge declaration, not a version guess.
jq '.products.embermend={image:"ghcr.io/example/embermend:0.1.0",version:"0.1.0",platforms:["linux/amd64","linux/arm64"]} | .products.magnus.version="2.5.0" | .products.magnus.embermendProtocol=1' "$temporary/inputs.json" > "$temporary/embermend-inputs.json"
jq --arg digest "$(digest 95)" '.+{embermend:("ghcr.io/example/embermend@"+$digest)}' "$temporary/pinned.json" > "$temporary/embermend-pinned.json"
node "$root/scripts/release/build-suite-manifest.mjs" --version 9.9.9 --inputs "$temporary/embermend-inputs.json" --pinned "$temporary/embermend-pinned.json" --output "$temporary/embermend.json" >/dev/null
jq -e '.components.magnus.embermendProtocol==1 and .components.embermend.image==.components["embermend-worker"].image and .components["embermend-worker"].version=="0.1.0"' "$temporary/embermend.json" >/dev/null
for change in 'del(.products.magnus.embermendProtocol)' '.products.magnus.embermendProtocol=2' '.products.magnus.version="2.3.7"' '.products.magnus.version="2.4.3"'; do
  jq "$change" "$temporary/embermend-inputs.json" > "$temporary/embermend-bad.json"
  if node "$root/scripts/release/build-suite-manifest.mjs" --version 9.9.9 --inputs "$temporary/embermend-bad.json" --pinned "$temporary/embermend-pinned.json" --output "$temporary/bad.json" >/dev/null 2>&1; then echo 'An undeclared/incompatible Magnus bridge passed' >&2; exit 1; fi
done
# Product versions that work only together are refused apart: Emberpath's operator token exchange
# and Studio's exchanged tokens need Oathweave 2.10.0, Studio's also Magnus 4.5.0, and that Magnus
# needs a Studio that exchanges. Each pair passes together, and earlier pins are unaffected.
compatible() { # NAME INPUTS-FILTER [PINNED]: builds, or fails naming the pair
  jq "$2" "$temporary/studio-inputs.json" > "$temporary/pair-inputs.json"
  node "$root/scripts/release/build-suite-manifest.mjs" --version 9.9.9 --inputs "$temporary/pair-inputs.json" --pinned "$temporary/${3:-studio-pinned.json}" --output "$temporary/pair.json" > /dev/null 2> "$temporary/pair.err"
}
studio_at() { printf '.products.ardentstudio |= (.version="%s" | .image="ghcr.io/example/ardent-studio:%s")' "$1" "$1"; }
compatible together "$(studio_at 0.13.0) | .products.oathweave.version=\"2.10.0\" | .products.magnus.version=\"4.5.0\" | .products.emberpath.version=\"2.14.0\"" || { cat "$temporary/pair.err" >&2; echo 'A compatible set of products was refused' >&2; exit 1; }
compatible earlier "$(studio_at 0.12.0) | .products.oathweave.version=\"2.9.3\" | .products.magnus.version=\"4.4.1\" | .products.emberpath.version=\"2.13.2\"" || { cat "$temporary/pair.err" >&2; echo 'The earlier set of products was refused' >&2; exit 1; }
compatible no-studio 'del(.products.ardentstudio) | .products.oathweave.version="2.10.0" | .products.magnus.version="4.5.0"' pinned.json || { cat "$temporary/pair.err" >&2; echo 'Magnus 4.5.0 without Studio was refused' >&2; exit 1; }
for pair in \
  ".products.emberpath.version=\"2.13.3\" | .products.oathweave.version=\"2.9.3\"#Emberpath after 2.13.2 requires Oathweave 2.10.0" \
  "$(studio_at 0.12.1) | .products.oathweave.version=\"2.9.3\" | .products.magnus.version=\"4.5.0\"#Studio after 0.12.0 requires Oathweave 2.10.0" \
  "$(studio_at 0.13.0) | .products.oathweave.version=\"2.10.0\" | .products.magnus.version=\"4.4.1\"#Studio after 0.12.0 requires Magnus 4.5.0" \
  "$(studio_at 0.12.0) | .products.oathweave.version=\"2.10.0\" | .products.magnus.version=\"4.5.0\"#Magnus 4.5.0 or newer requires an Ardent Project Studio after 0.12.0"; do
  if compatible refused "${pair%%#*}"; then echo "A broken product combination was built: ${pair##*#}" >&2; exit 1; fi
  grep -q "${pair##*#}" "$temporary/pair.err" || { cat "$temporary/pair.err" >&2; echo "The refusal does not name the pair: ${pair##*#}" >&2; exit 1; }
done
# The compact-grants issuer ships only with matched bundled verifiers.
compact_pins="$compact_verifier_pins"' | .products.oathweave.version="2.10.1"'
compatible compact "$(studio_at 0.13.1) | $compact_pins" || { cat "$temporary/pair.err" >&2; exit 1; }
if compatible compact "$(studio_at 0.13.1) | $compact_pins | .products[\"hive-registry\"].version=\"1.8.1\""; then
  echo 'Compact grants shipped with an incompatible Registry' >&2
  exit 1
fi
grep -q 'compact grants require hive-registry 1.8.2' "$temporary/pair.err" || { cat "$temporary/pair.err" >&2; exit 1; }
# An ingress that lets the captured-skill review routes through ships only with a Magnus that
# classes them as browser routes.
printf '# synthetic: {path} == "/api/v1/hermes-registry/held-captures"\n' >> "$root/deployment/Caddyfile"
git -C "$root" -c user.name='Synthetic Test' -c user.email=test@example.com commit -qam 'Synthetic review routes'
if compatible review-routes 'del(.products.ardentstudio) | .products.magnus.version="4.4.1"' pinned.json; then echo 'The review routes were shipped with a Magnus that does not class them as browser routes' >&2; exit 1; fi
grep -q 'captured-skill review routes, which requires Magnus 4.5.0' "$temporary/pair.err" || { cat "$temporary/pair.err" >&2; echo 'The review route refusal does not say why' >&2; exit 1; }
compatible review-routes 'del(.products.ardentstudio) | .products.magnus.version="4.5.0"' pinned.json || { cat "$temporary/pair.err" >&2; echo 'The review routes were refused with Magnus 4.5.0' >&2; exit 1; }
git -C "$root" reset -q --hard HEAD~1
# Magnus 4.0.0 carries its upgrade contract: the oldest Magnus it upgrades from and the settings
# it removed. Older Magnus pins stay byte for byte, and only the magnus component changes.
jq -e '.components.magnus|has("upgrade")|not' "$temporary/original.json" >/dev/null || { echo 'An older Magnus gained an upgrade contract' >&2; exit 1; }
for version in 3.7.0 3.9.9; do
  jq --arg version "$version" '.products.magnus.version=$version' "$temporary/inputs.json" > "$temporary/magnus-inputs.json"
  node "$root/scripts/release/build-suite-manifest.mjs" --version 9.9.9 --inputs "$temporary/magnus-inputs.json" --pinned "$temporary/pinned.json" --output "$temporary/magnus.json" >/dev/null
  jq -e '.components.magnus|has("upgrade")|not' "$temporary/magnus.json" >/dev/null || { echo "Magnus $version gained an upgrade contract" >&2; exit 1; }
done
for version in 4.0.0 4.0.1 4.1.0 4.2.1; do
  case "$version" in 4.0.*) floor=3.7.0;; *) floor=4.0.0;; esac
  jq --arg version "$version" --arg integrity "$integrity" '.products.magnus.version=$version | .products["magnus-gateway"].version=$version | .magnusAgent={name:"@hivemagnus/magnus-agent",version:$version,integrity:$integrity}' "$temporary/inputs.json" > "$temporary/magnus-inputs.json"
  node "$root/scripts/release/build-suite-manifest.mjs" --version 9.9.9 --inputs "$temporary/magnus-inputs.json" --pinned "$temporary/pinned.json" --output "$temporary/magnus.json" >/dev/null
  jq -e --arg floor "$floor" '.components.magnus.upgrade=={minUpgradeFrom:$floor,removedEnvironment:["IAM_CORE_URL","IAM_TOKEN_ISSUER","IAM_TOKEN_AUDIENCE","HIVE_ROUTER_ADMIN_URL","HIVE_ROUTER_CA_PATH"]}' "$temporary/magnus.json" >/dev/null || { echo "Magnus $version lacks the reviewed upgrade contract" >&2; exit 1; }
  diff <(jq 'del(.components.magnus, .components["magnus-gateway"])' "$temporary/magnus.json") <(jq 'del(.components.magnus, .components["magnus-gateway"])' "$temporary/original.json") >/dev/null || { echo 'The Magnus upgrade contract changed another component' >&2; exit 1; }
  diff <(jq '.components.magnus|del(.upgrade, .version, .agentPackage, .catalog)' "$temporary/magnus.json") <(jq '.components.magnus|del(.version, .catalog)' "$temporary/original.json") >/dev/null || { echo 'The Magnus upgrade contract changed the Magnus service' >&2; exit 1; }
done
# The controller's own manifest checks accept the contract and refuse a malformed one.
cp "$temporary/magnus.json" "$temporary/release.json"
openssl pkeyutl -sign -inkey "$temporary/publisher.key" -rawin -in "$temporary/release.json" -out "$temporary/release.json.sig"
HIVE_RELEASE_INPUTS="$temporary/magnus-inputs.json" "$root/scripts/release/check-suite-release.sh" 9.9.9 >/dev/null 2> "$temporary/magnus-check.log" || { cat "$temporary/magnus-check.log" >&2; echo 'A release with the Magnus upgrade contract failed its checks' >&2; exit 1; }
manifest_check() { (cd "$root" && HIVE_ROOT=$root HIVE_VERSION=9.9.9 HIVE_MANIFEST="$temporary/release.json" HIVE_TRUST_KEY="$temporary/publisher.pub" HIVE_CONFIG="$root/examples/installation.json" bash -c 'source scripts/suite/controller.sh; hive_manifest' >/dev/null 2>&1); }
manifest_check || { echo 'The controller refused the Magnus upgrade contract' >&2; exit 1; }
for change in '.components.magnus.upgrade.minUpgradeFrom="3.7"' '.components.magnus.upgrade.removedEnvironment=["iam_core_url"]' '.components.magnus.upgrade.extra=true' '.components.magnus.upgrade.removedEnvironment="IAM_CORE_URL"'; do
  jq "$change" "$temporary/magnus.json" > "$temporary/release.json"
  openssl pkeyutl -sign -inkey "$temporary/publisher.key" -rawin -in "$temporary/release.json" -out "$temporary/release.json.sig"
  if manifest_check; then echo "A malformed Magnus upgrade contract passed: $change" >&2; exit 1; fi
done
cp "$temporary/original.json" "$temporary/release.json"
jq 'del(.products.magnus.version)' "$temporary/inputs.json" > "$temporary/bad-inputs.json"
if node "$root/scripts/release/build-suite-manifest.mjs" --version 9.9.9 --inputs "$temporary/bad-inputs.json" --pinned "$temporary/pinned.json" --output "$temporary/bad.json" >/dev/null 2>&1; then echo 'A Magnus pin without an exact version skipped its upgrade contract' >&2; exit 1; fi
echo 'build-suite-manifest: ok'
