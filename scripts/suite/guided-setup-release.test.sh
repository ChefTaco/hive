#!/usr/bin/env bash
# Guided setup runs preparation with sudo only from the controller of a signed release. Real
# hive.sh, launcher and Ed25519 signatures in synthetic checkouts; sudo, git, curl and the
# prerequisite helper are stand-ins, so no host is changed.
set -Eeuo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
temporary=$(mktemp -d)
trap 'rm -rf -- "$temporary"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
REAL_GIT=$(command -v git)
export REAL_GIT TEST_REMOTE=$temporary/remote TEST_RESULT=$temporary/result TEST_API=$temporary/api
export TEST_CALLS=$temporary/helper.calls TEST_SUDO=$temporary/sudo.calls XDG_DATA_HOME=$temporary/data
release=$temporary/release launcher=$temporary/launcher
mkdir -p "$release/releases" "$release/trust" "$launcher/scripts/suite" "$launcher/trust" "$temporary/bin" \
  "$TEST_REMOTE/releases" "$TEST_REMOTE/trust" "$TEST_REMOTE/scripts/suite"
openssl genpkey -algorithm ED25519 -out "$temporary/key" >/dev/null 2>&1
openssl genpkey -algorithm ED25519 -out "$temporary/other.key" >/dev/null 2>&1
for checkout in "$release" "$launcher" "$TEST_REMOTE"; do
  openssl pkey -in "$temporary/key" -pubout -out "$checkout/trust/publisher.pub" >/dev/null 2>&1
done
cat > "$temporary/prerequisites.sh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$TEST_CALLS"
case " $* " in
  *' --check '*) exit 1;;
  *' --dry-run '*) printf 'Planned changes on Example OS (amd64):\n  - Install packages: jq\n';;
esac
SH

# ---- A complete controller that a signed manifest pins. ----
while IFS= read -r file; do
  mkdir -p "$release/$(dirname -- "$file")"
  cp "$ROOT/$file" "$release/$file"
done < <(HIVE_ROOT=$ROOT bash -c 'source "$HIVE_ROOT/scripts/suite/controller.sh"; hive_runtime_files')
cp "$temporary/prerequisites.sh" "$release/scripts/install-prerequisites.sh"
check() { # ROOT [ENV...]: the real check, in a fresh shell with no jq.
  local root=$1; shift
  env "$@" HIVE_ROOT="$root" bash -c 'set -Eeuo pipefail; source "$HIVE_ROOT/scripts/suite/controller.sh"; source "$HIVE_ROOT/scripts/suite/guided-setup.sh"
    jq() { return 127; }; hive_setup_release_verified'
}
digest=$(HIVE_ROOT=$release bash -c 'source "$HIVE_ROOT/scripts/suite/controller.sh"; hive_controller_digest')
sign() { openssl pkeyutl -sign -inkey "${2:-$temporary/key}" -rawin -in "$1" -out "$1.sig"; }
manifest=$release/releases/9.9.9.json
! check "$release" || fail 'A checkout without a signed manifest was accepted'
! check "$release" HIVE_SETUP_RELEASE_VERIFIED=yes || fail 'The result was taken from the environment'
jq -n --arg digest "$digest" '{schema:1,version:"9.9.9",controllerSHA256:$digest}' > "$manifest"; sign "$manifest"
check "$release" || fail 'The controller of a signed release was refused'
jq -c . "$manifest" > "$manifest.next" && mv "$manifest.next" "$manifest"; sign "$manifest"
check "$release" || fail 'A compact signed manifest was refused'
printf '\n' >> "$release/scripts/suite/lifecycle.sh"
! check "$release" || fail 'Changed controller source was accepted'
cp "$ROOT/scripts/suite/lifecycle.sh" "$release/scripts/suite/lifecycle.sh"
sign "$manifest" "$temporary/other.key"
! check "$release" || fail 'A manifest signed by another key was accepted'
sign "$manifest"; mv "$manifest.sig" "$temporary/signature"; ln -s "$temporary/signature" "$manifest.sig"
! check "$release" || fail 'A linked signature was accepted'
rm -f -- "$manifest.sig"
jq -n '{schema:1,version:"9.9.9",controllerSHA256:("0"*64)}' > "$manifest"; sign "$manifest"
! check "$release" || fail 'A manifest for other controller source was accepted'
jq -n --arg digest "$digest" '{schema:1,version:"9.9.9",controllerSHA256:$digest}' > "$manifest"; sign "$manifest"
check "$release" || fail 'The restored release was refused'

# ---- Stand-ins for the commands that would change or leave this machine. ----
cat > "$temporary/bin/sudo" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$TEST_SUDO"
[[ $1 != -- ]] || shift
exec "$@"
SH
cat > "$temporary/bin/curl" <<'SH'
#!/usr/bin/env bash
cat "$TEST_API"
SH
cat > "$temporary/bin/git" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
if [[ " $* " == *" clone "* ]]; then
  target=${*: -1}; tag=''
  while (($#)); do if [[ $1 == --branch ]]; then tag=$2; fi; shift; done
  "$REAL_GIT" -c core.hooksPath=/dev/null clone -q --no-hardlinks --branch "$tag" "$TEST_REMOTE" "$target" 2>/dev/null
  "$REAL_GIT" -C "$target" remote set-url origin https://github.com/HiveMagnus/Hive.git
else exec "$REAL_GIT" "$@"; fi
SH
chmod +x "$temporary/bin/"*
export PATH=$temporary/bin:$PATH
interactive() { # NAME EXPECTED-STATUS QUESTIONS-JSON COMMAND...
  local name=$1 expected=$2 questions=$3 status=0; shift 3
  jq -n --arg transcript "$temporary/$name.transcript" --argjson questions "$questions" --args \
    '{command:$ARGS.positional,questions:$questions,transcriptFile:$transcript,timeoutSeconds:30}' -- "$@" > "$temporary/$name.json"
  python3 "$ROOT/scripts/suite/interactive-driver.py" "$temporary/$name.json" > "$temporary/$name.output" 2>&1 || status=$?
  [[ $status == "$expected" ]] || { cat "$temporary/$name.output" "$temporary/$name.transcript" >&2; fail "$name ended with $status, expected $expected"; }
}

# ---- A launcher that is no signed release hands setup over before anything runs with sudo. ----
for file in hive.sh scripts/suite/controller.sh scripts/suite/guided-setup.sh scripts/suite/release-launcher.sh; do cp "$ROOT/$file" "$launcher/$file"; done
mkdir -p "$launcher/scripts"; cp "$temporary/prerequisites.sh" "$launcher/scripts/install-prerequisites.sh"
cat > "$TEST_REMOTE/hive.sh" <<'SH'
#!/usr/bin/env bash
set -Eeuo pipefail
jq -n --arg local "${HIVE_SETUP_LOCAL:-}" --args '{local:$local,args:$ARGS.positional}' -- "$@" > "$TEST_RESULT"
SH
cat > "$TEST_REMOTE/scripts/suite/controller.sh" <<'SH'
hive_runtime_files() {
  printf '%s\n' hive.sh \
    scripts/suite/controller.sh
}
SH
remote_digest=$( (cd "$TEST_REMOTE"; sha256sum --zero hive.sh scripts/suite/controller.sh) | sha256sum | cut -d ' ' -f1)
jq -n --arg digest "$remote_digest" '{schema:1,version:"9.9.9",controllerSHA256:$digest}' > "$TEST_REMOTE/releases/9.9.9.json"; sign "$TEST_REMOTE/releases/9.9.9.json"
"$REAL_GIT" -C "$TEST_REMOTE" init -q
"$REAL_GIT" -C "$TEST_REMOTE" -c user.name='Synthetic Test' -c user.email=test@example.com add .
"$REAL_GIT" -C "$TEST_REMOTE" -c user.name='Synthetic Test' -c user.email=test@example.com commit -qm 'Synthetic 9.9.9'
"$REAL_GIT" -C "$TEST_REMOTE" tag v9.9.9
printf '%s\n' '{"draft":false,"prerelease":false,"tag_name":"v9.9.9"}' > "$TEST_API"
interactive handover 0 '[["Install Hive on this machine","yes"]]' /usr/bin/env -u HIVE_SETUP_LOCAL /bin/bash "$launcher/hive.sh" install --release latest
jq -e '.args==["install","--release","9.9.9"] and .local=="yes"' "$TEST_RESULT" >/dev/null || fail 'Setup did not continue in the verified release controller'
[[ ! -e "$TEST_SUDO" ]] || fail 'An unverified checkout ran a step with sudo'
! grep -q -- '--yes\|--dry-run' "$TEST_CALLS" || fail 'An unverified checkout planned or applied host preparation'
! grep -q 'Apply these prerequisite changes' "$temporary/handover.transcript" || fail 'An unverified checkout offered host preparation'
rm -f -- "$TEST_RESULT" "$TEST_CALLS"
interactive no-release 1 '[["Install Hive on this machine","yes"]]' /usr/bin/env -u HIVE_SETUP_LOCAL /bin/bash "$launcher/hive.sh" install
grep -q 'not the controller of a signed release' "$temporary/no-release.transcript" || fail 'The refusal was not explained'
[[ ! -e "$TEST_SUDO" && ! -e "$TEST_RESULT" ]] || fail 'An unverified checkout without a release went on'
rm -f -- "$TEST_CALLS"

# ---- The controller of a signed release prepares the machine itself, as before. ----
interactive verified 1 '[["Install Hive on this machine","no"],["Apply these prerequisite changes","yes"]]' \
  /usr/bin/env -u HIVE_SETUP_LOCAL /bin/bash "$release/hive.sh" install --release 9.9.9
grep -Fq -- "bash $release/scripts/install-prerequisites.sh --yes --guided --controller" "$TEST_SUDO" || fail 'A signed release controller did not prepare the machine'
# This synthetic release has no products: setup reaches the release it runs and stops there.
grep -q 'This release has no Hive Registry' "$temporary/verified.transcript" || fail 'Setup did not continue in the signed release controller'
printf 'Passed: guided preparation with sudo only from the controller of a signed release, the hand-over from another checkout before any privileged step, and the refusal without a release.\n'
