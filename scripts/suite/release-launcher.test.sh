#!/usr/bin/env bash
# Offline bootstrap contracts with real Git checkouts and Ed25519 signatures.
set -Eeuo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
temporary=$(mktemp -d)
trap 'rm -rf -- "$temporary"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
reject() {
  rm -f "$TEST_RESULT"
  if "$@" > "$temporary/output" 2> "$temporary/error"; then fail 'Unsafe launch was accepted'; fi
  [[ ! -e "$TEST_RESULT" ]] || fail 'Rejected launch executed the controller'
}
export REAL_GIT TEST_REMOTE TEST_RESULT TEST_API TEST_LOG XDG_DATA_HOME TEST_ROOT
REAL_GIT=$(command -v git)
TEST_REMOTE=$temporary/remote TEST_ROOT=$temporary/launcher
TEST_RESULT=$temporary/result TEST_API=$temporary/api TEST_LOG=$temporary/log
XDG_DATA_HOME=$temporary/data
mkdir -p "$TEST_REMOTE/releases" "$TEST_REMOTE/trust" "$TEST_REMOTE/scripts/suite" "$TEST_ROOT/scripts/suite" "$TEST_ROOT/trust" "$temporary/bin" "$temporary/work dir"
openssl genpkey -algorithm ED25519 -out "$temporary/key" >/dev/null 2>&1
openssl pkey -in "$temporary/key" -pubout -out "$TEST_REMOTE/trust/publisher.pub" >/dev/null 2>&1
cp "$TEST_REMOTE/trust/publisher.pub" "$TEST_ROOT/trust/publisher.pub"
cp "$ROOT/scripts/suite/release-launcher.sh" "$TEST_ROOT/scripts/suite/"
cat > "$TEST_ROOT/hive.sh" <<'SH'
#!/usr/bin/env bash
set -Eeuo pipefail
HIVE_ROOT=$TEST_ROOT
hive_die() { printf '%s\n' "$*" >&2; exit 1; }
hive_need() { command -v "$1" >/dev/null || hive_die "Missing $1"; }
hive_controller_digest() { printf '%064d\n' 1; }
source "$HIVE_ROOT/scripts/suite/release-launcher.sh"
hive_release_launch "$@"
printf 'local\n' > "$TEST_RESULT"
SH
cat > "$TEST_REMOTE/hive.sh" <<'SH'
#!/usr/bin/env bash
set -Eeuo pipefail
jq -n --arg cwd "$PWD" --args '{cwd:$cwd,args:$ARGS.positional}' -- "$@" > "$TEST_RESULT"
if [[ ${TEST_READ_STDIN:-false} == true ]]; then IFS= read -r answer; printf '%s\n' "$answer" > "$TEST_RESULT.stdin"; fi
exit "${TEST_EXIT:-0}"
SH
cat > "$TEST_REMOTE/scripts/suite/controller.sh" <<'SH'
hive_runtime_files() {
  printf '%s\n' hive.sh \
    scripts/suite/controller.sh
}
SH
digest=$( (cd "$TEST_REMOTE"; sha256sum --zero hive.sh scripts/suite/controller.sh) | sha256sum | cut -d ' ' -f1)
"$REAL_GIT" -C "$TEST_REMOTE" init -q
"$REAL_GIT" -C "$TEST_REMOTE" config user.name 'Synthetic Test'
"$REAL_GIT" -C "$TEST_REMOTE" config user.email 'test@example.com'
for version in 2.0.4 2.0.5; do
  jq -n --arg version "$version" --arg digest "$digest" '{schema:1,version:$version,controllerSHA256:$digest}' > "$TEST_REMOTE/releases/$version.json"
  openssl pkeyutl -sign -inkey "$temporary/key" -rawin -in "$TEST_REMOTE/releases/$version.json" -out "$TEST_REMOTE/releases/$version.json.sig"
  "$REAL_GIT" -C "$TEST_REMOTE" add .
  "$REAL_GIT" -C "$TEST_REMOTE" commit -qm "Synthetic $version"
  "$REAL_GIT" -C "$TEST_REMOTE" tag "v$version"
done
cat > "$temporary/bin/curl" <<'SH'
#!/usr/bin/env bash
printf 'api\n' >> "$TEST_LOG"
[[ ${*: -1} == https://api.github.com/repos/HiveMagnus/Hive/releases/latest ]] || exit 91
[[ ${TEST_API_FAIL:-false} != true ]] || exit 22
cat "$TEST_API"
SH
cat > "$temporary/bin/git" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
if [[ " $* " == *" clone "* ]]; then
  printf 'clone\n' >> "$TEST_LOG"
  [[ ${TEST_CLONE_FAIL:-false} != true ]] || exit 1
  [[ ${*: -2:1} == https://github.com/HiveMagnus/Hive.git ]] || exit 91
  target=${*: -1}
  tag=''
  while (($#)); do if [[ $1 == --branch ]]; then tag=$2; fi; shift; done
  "$REAL_GIT" -c core.hooksPath=/dev/null clone -q --no-hardlinks --branch "$tag" "$TEST_REMOTE" "$target" 2>/dev/null
  "$REAL_GIT" -C "$target" remote set-url origin https://github.com/HiveMagnus/Hive.git
else exec "$REAL_GIT" "$@"; fi
SH
chmod +x "$temporary/bin/"*
export PATH=$temporary/bin:$PATH
cd "$temporary/work dir"
printf '%s\n' '{"draft":false,"prerelease":false,"tag_name":"v2.0.5"}' > "$TEST_API"
bash "$TEST_ROOT/hive.sh" plan --config 'relative config.json' --release latest --non-interactive > "$temporary/output" 2> "$temporary/error"
jq -e '.cwd|endswith("work dir")' "$TEST_RESULT" >/dev/null || fail 'Working directory changed'
jq -e '.args==["plan","--config","relative config.json","--release","2.0.5","--non-interactive"]' "$TEST_RESULT" >/dev/null || fail 'Arguments were not preserved'
grep -q 'latest resolved to 2.0.5' "$temporary/error" || fail 'Resolved version was not reported'
bash "$TEST_ROOT/hive.sh" admin-access setup alice --release latest --yes >/dev/null 2> "$temporary/error"
jq -e '.args==["admin-access","setup","alice","--release","2.0.5","--yes"]' "$TEST_RESULT" >/dev/null || fail 'Guided access did not use the signed latest controller'
bash "$TEST_ROOT/hive.sh" plan --config 'relative config.json' --release latest --non-interactive > "$temporary/output" 2> "$temporary/error"
[[ ! -s "$temporary/output" ]] || fail 'Launcher polluted controller stdout'
[[ $(stat -c %a "$XDG_DATA_HOME/hive/releases") == 700 ]] || fail 'Release directory is not private'
# Exact versions work offline and reuse the release controller.
TEST_API_FAIL=true bash "$TEST_ROOT/hive.sh" --release 2.0.5 2>/dev/null
"$REAL_GIT" -C "$XDG_DATA_HOME/hive/releases/2.0.5" remote set-url origin https://github.com/ChefTaco/hive.git
TEST_API_FAIL=true bash "$TEST_ROOT/hive.sh" --release 2.0.5 2>/dev/null
[[ $(grep -c clone "$TEST_LOG") == 1 ]] || fail 'A cached version was downloaded again'
[[ $(grep -c api "$TEST_LOG") == 3 ]] || fail 'An exact version contacted the API'
bash "$TEST_ROOT/hive.sh" --release 2.0.4 2>/dev/null
jq -e '.args==["--release","2.0.4"]' "$TEST_RESULT" >/dev/null || fail 'Explicit older release was ignored'
# stdin remains the terminal/input stream; exit status belongs to the selected controller.
printf 'synthetic answer\n' | TEST_READ_STDIN=true bash "$TEST_ROOT/hive.sh" --release 2.0.5 2>/dev/null
[[ $(cat "$TEST_RESULT.stdin") == 'synthetic answer' ]] || fail 'Controller lost stdin'
if TEST_EXIT=23 bash "$TEST_ROOT/hive.sh" --release 2.0.5 2>/dev/null; then fail 'Controller failure was swallowed'; else [[ $? == 23 ]] || fail 'Controller exit code changed'; fi
# No implicit online selection; custom signed files and help retain local behavior.
for arguments in '' '--help --release latest' '--release 0.1.0 --manifest synthetic.json' '--config --release'; do
  read -r -a values <<< "$arguments"
  bash "$TEST_ROOT/hive.sh" "${values[@]}"
  [[ $(cat "$TEST_RESULT") == local ]] || fail 'Existing local path changed'
done
reject bash "$TEST_ROOT/hive.sh" --release latest --manifest synthetic.json
reject bash "$TEST_ROOT/hive.sh" backup --release latest
reject bash "$TEST_ROOT/hive.sh" --release latest --release 2.0.5
reject bash "$TEST_ROOT/hive.sh" --release ../bad
reject env TEST_API_FAIL=true bash "$TEST_ROOT/hive.sh" --release latest
for json in '{}' 'not json' '{"draft":true,"prerelease":false,"tag_name":"v2.0.5"}' '{"draft":false,"prerelease":true,"tag_name":"v2.0.6-rc.1"}' '{"draft":false,"prerelease":false,"tag_name":"v1.2.2"}' '{"draft":false,"prerelease":false,"tag_name":"v../../bad"}'; do
  printf '%s\n' "$json" > "$TEST_API"
  reject bash "$TEST_ROOT/hive.sh" --release latest
done
printf '%s\n' '{"draft":false,"prerelease":false,"tag_name":"v2.0.4"}' > "$TEST_API"
bash "$TEST_ROOT/hive.sh" --release latest 2>/dev/null
jq -e '.args==["--release","2.0.4"]' "$TEST_RESULT" >/dev/null || fail 'latest was not resolved anew'
# Changes, wrong tags, missing files and publisher/signature tampering fail before execution.
checkout=$XDG_DATA_HOME/hive/releases/2.0.5
printf '\n' >> "$checkout/hive.sh"
reject bash "$TEST_ROOT/hive.sh" --release 2.0.5
"$REAL_GIT" -C "$checkout" checkout -- hive.sh
"$REAL_GIT" -C "$checkout" checkout -q v2.0.4
reject bash "$TEST_ROOT/hive.sh" --release 2.0.5
"$REAL_GIT" -C "$checkout" checkout -q v2.0.5
cp "$TEST_ROOT/trust/publisher.pub" "$temporary/original.pub"
openssl genpkey -algorithm ED25519 -out "$temporary/other.key" >/dev/null 2>&1
openssl pkey -in "$temporary/other.key" -pubout -out "$TEST_ROOT/trust/publisher.pub" >/dev/null 2>&1
reject bash "$TEST_ROOT/hive.sh" --release 2.0.5
grep -q "publisher key differs" "$temporary/error" || fail "Publisher key change was not checked"
cp "$temporary/original.pub" "$TEST_ROOT/trust/publisher.pub"
# A clean, re-tagged checkout still cannot execute source absent from the signed digest.
original=$("$REAL_GIT" -C "$checkout" rev-parse HEAD)
printf '\n' >> "$checkout/hive.sh"
"$REAL_GIT" -C "$checkout" -c user.name='Synthetic Test' -c user.email=test@example.com commit -qam 'Synthetic source tamper'
"$REAL_GIT" -C "$checkout" tag -f v2.0.5 >/dev/null
reject bash "$TEST_ROOT/hive.sh" --release 2.0.5
grep -q 'source digest does not match' "$temporary/error" || fail 'Controller digest was not checked before execution'
"$REAL_GIT" -C "$checkout" reset --hard -q "$original"
"$REAL_GIT" -C "$checkout" tag -f v2.0.5 >/dev/null
# Commit a corrupt signature so the Git cleanliness check alone cannot reject it.
printf 'invalid' > "$checkout/releases/2.0.5.json.sig"
"$REAL_GIT" -C "$checkout" -c user.name='Synthetic Test' -c user.email=test@example.com commit -qam 'Synthetic tamper'
"$REAL_GIT" -C "$checkout" tag -f v2.0.5 >/dev/null
reject bash "$TEST_ROOT/hive.sh" --release 2.0.5
grep -q 'signature verification failed' "$temporary/error" || fail 'Corrupt signature was not checked'
reject env TEST_CLONE_FAIL=true bash "$TEST_ROOT/hive.sh" --release 2.0.6
[[ -z $(find "$XDG_DATA_HOME/hive/releases" -maxdepth 1 -name '.download-*' -print) ]] || fail 'Failed download left staging files'
# A controller already matching the exact manifest remains local and offline.
mkdir -p "$TEST_ROOT/releases"
jq -n '{controllerSHA256:("0"*63+"1")}' > "$TEST_ROOT/releases/2.0.7.json"
TEST_API_FAIL=true bash "$TEST_ROOT/hive.sh" --release 2.0.7
[[ $(cat "$TEST_RESULT") == local ]] || fail 'Matching local release was replaced'
# Even when the mutable launcher has matching source, latest retains and uses
# the verified tag. The exact-version offline behavior above still applies.
jq -n '{controllerSHA256:("0"*63+"1")}' > "$TEST_ROOT/releases/2.0.4.json"
bash "$TEST_ROOT/hive.sh" --release latest 2>"$temporary/error"
jq -e '.args==["--release","2.0.4"]' "$TEST_RESULT" >/dev/null || fail 'Latest used the mutable launcher'
grep -Fq "running release 2.0.4 from $XDG_DATA_HOME/hive/releases/2.0.4" "$temporary/error" || fail 'Retained controller path was not reported'
# The controller help names every command that accepts --release latest, as the launcher does.
launcher_commands=$(grep -o "latest applies only to [^']*" "$ROOT/scripts/suite/release-launcher.sh" | sed 's/latest applies only to //; s/, and /, /; s/ and /, /' | tr ',' '\n' | sed 's/^ *//; s/ *$//' | sort)
[[ $launcher_commands == $(printf '%s\n' admin-access init install plan upgrade) ]] || fail "Launcher latest commands changed: $launcher_commands"
help_text=$(sed -n '/--release VERSION/,/^  --manifest/p' "$ROOT/scripts/suite/controller.sh")
for command in $launcher_commands; do
  grep -qw -- "$command" <<< "$help_text" || fail "hive.sh --help does not say latest works for $command"
done
# Publisher key rotation: a newer key is trusted only through statements signed by the key
# they retire; a retired key only through the launcher's own history, before its retirement.
openssl genpkey -algorithm ED25519 -out "$temporary/key2" >/dev/null 2>&1
openssl pkey -in "$temporary/key2" -pubout -out "$temporary/key2.pub" >/dev/null 2>&1
cp "$TEST_REMOTE/trust/publisher.pub" "$temporary/key1.pub"
remote_release() { # version signing-key
  jq -n --arg version "$1" --arg digest "$digest" '{schema:1,version:$version,controllerSHA256:$digest}' > "$TEST_REMOTE/releases/$1.json"
  openssl pkeyutl -sign -inkey "$2" -rawin -in "$TEST_REMOTE/releases/$1.json" -out "$TEST_REMOTE/releases/$1.json.sig"
  "$REAL_GIT" -C "$TEST_REMOTE" add -A
  "$REAL_GIT" -C "$TEST_REMOTE" commit -qm "Synthetic $1"
  "$REAL_GIT" -C "$TEST_REMOTE" tag "v$1"
}
HIVE_ROTATION_ROOT=$TEST_REMOTE bash "$ROOT/scripts/release/publisher-key-rotation.sh" create --retired-key "$temporary/key" --next-key "$temporary/key2.pub" --first-release 2.0.6 >/dev/null
cmp -s "$TEST_REMOTE/trust/publisher.pub" "$temporary/key2.pub" || fail 'Rotation did not install the next key'
HIVE_ROTATION_ROOT=$TEST_REMOTE bash "$ROOT/scripts/release/publisher-key-rotation.sh" check >/dev/null || fail 'A valid rotation chain failed its check'
remote_release 2.0.6 "$temporary/key2"
bash "$TEST_ROOT/hive.sh" --release 2.0.6 2>/dev/null || fail 'An old checkout could not launch a release signed by a rotated key'
jq -e '.args==["--release","2.0.6"]' "$TEST_RESULT" >/dev/null || fail 'Rotated release did not run'
# A newer key with no statement, or a statement not signed by the retired key, is refused.
mv "$TEST_REMOTE/trust/rotations/0001.json.sig" "$temporary/0001.sig"
openssl pkeyutl -sign -inkey "$temporary/key2" -rawin -in "$TEST_REMOTE/trust/rotations/0001.json" -out "$TEST_REMOTE/trust/rotations/0001.json.sig"
remote_release 2.0.9 "$temporary/key2"
reject bash "$TEST_ROOT/hive.sh" --release 2.0.9
grep -q 'not signed by the key it retires' "$temporary/error" || fail 'A self-signed rotation was accepted'
"$REAL_GIT" -C "$TEST_REMOTE" rm -rq trust/rotations
remote_release 2.0.10 "$temporary/key2"
reject bash "$TEST_ROOT/hive.sh" --release 2.0.10
grep -q 'no verified key rotation' "$temporary/error" || fail 'An unlinked publisher key was accepted'
# A release older than the new key's firstRelease cannot use the new key.
mkdir -p "$TEST_REMOTE/trust/rotations"
jq '.firstRelease="2.1.0"' <(git -C "$TEST_REMOTE" show v2.0.6:trust/rotations/0001.json) > "$TEST_REMOTE/trust/rotations/0001.json"
openssl pkeyutl -sign -inkey "$temporary/key" -rawin -in "$TEST_REMOTE/trust/rotations/0001.json" -out "$TEST_REMOTE/trust/rotations/0001.json.sig"
remote_release 2.0.11 "$temporary/key2"
reject bash "$TEST_ROOT/hive.sh" --release 2.0.11
grep -q 'predates its publisher key' "$temporary/error" || fail 'A release before the rotation used the new key'
# Rollback from a rotated checkout to a release signed by the retired key.
cp "$temporary/key2.pub" "$TEST_ROOT/trust/publisher.pub"
rm -rf -- "$XDG_DATA_HOME/hive/releases/2.0.5"
reject bash "$TEST_ROOT/hive.sh" --release 2.0.5
grep -q 'no verified key rotation' "$temporary/error" || fail 'A retired key was trusted without the launcher history'
mkdir -p "$TEST_ROOT/trust/rotations"
git -C "$TEST_REMOTE" show v2.0.6:trust/rotations/0001.json > "$TEST_ROOT/trust/rotations/0001.json"
git -C "$TEST_REMOTE" show v2.0.6:trust/rotations/0001.json.sig > "$TEST_ROOT/trust/rotations/0001.json.sig"
bash "$TEST_ROOT/hive.sh" --release 2.0.5 2>/dev/null || fail 'A rotated checkout could not roll back to a release signed by the retired key'
jq -e '.args==["--release","2.0.5"]' "$TEST_RESULT" >/dev/null || fail 'Rollback release did not run'
bash "$TEST_ROOT/hive.sh" --release 2.0.6 2>/dev/null || fail 'The current key stopped working after rotation'
# A retired key cannot sign a release from its retirement onwards, even with a downloaded statement.
cp "$temporary/key1.pub" "$TEST_REMOTE/trust/publisher.pub"
jq '.firstRelease="9.0.0"' "$TEST_ROOT/trust/rotations/0001.json" > "$TEST_REMOTE/trust/rotations/0001.json"
openssl pkeyutl -sign -inkey "$temporary/key" -rawin -in "$TEST_REMOTE/trust/rotations/0001.json" -out "$TEST_REMOTE/trust/rotations/0001.json.sig"
remote_release 2.0.12 "$temporary/key"
reject bash "$TEST_ROOT/hive.sh" --release 2.0.12
grep -q 'retired before 2.0.6' "$temporary/error" || fail 'A retired key signed a later release'
cp "$temporary/key1.pub" "$TEST_ROOT/trust/publisher.pub"; rm -rf -- "$TEST_ROOT/trust/rotations"
# The latest channel never goes back behind the newest signed release of the launcher checkout.
# An unsigned manifest sets no floor, and an exact version still selects an older release.
jq -n '{schema:1,version:"2.0.6"}' > "$TEST_ROOT/releases/2.0.6.json"
openssl pkeyutl -sign -inkey "$temporary/key" -rawin -in "$TEST_ROOT/releases/2.0.6.json" -out "$TEST_ROOT/releases/2.0.6.json.sig"
jq -n '{schema:1,version:"2.0.50"}' > "$TEST_ROOT/releases/2.0.50.json"
printf 'not a signature' > "$TEST_ROOT/releases/2.0.50.json.sig"
printf '%s\n' '{"draft":false,"prerelease":false,"tag_name":"v2.0.5"}' > "$TEST_API"
reject bash "$TEST_ROOT/hive.sh" install --release latest
grep -q 'latest resolved to release 2.0.5, which is older than release 2.0.6' "$temporary/error" || fail 'An older latest was not refused with both versions'
grep -q -- '--release 2.0.5' "$temporary/error" || fail 'The refusal did not name the exact-version alternative'
reject bash "$TEST_ROOT/hive.sh" admin-access setup alice --release latest --yes
bash "$TEST_ROOT/hive.sh" --release 2.0.5 2>/dev/null || fail 'An exact older release was refused'
jq -e '.args==["--release","2.0.5"]' "$TEST_RESULT" >/dev/null || fail 'The exact older release did not run'
printf '%s\n' '{"draft":false,"prerelease":false,"tag_name":"v2.0.6"}' > "$TEST_API"
bash "$TEST_ROOT/hive.sh" --release latest 2>/dev/null || fail 'A latest equal to the newest signed release was refused'
jq -e '.args==["--release","2.0.6"]' "$TEST_RESULT" >/dev/null || fail 'The newest signed release did not run as latest'
rm -f -- "$TEST_ROOT/releases/2.0.6.json" "$TEST_ROOT/releases/2.0.6.json.sig" "$TEST_ROOT/releases/2.0.50.json" "$TEST_ROOT/releases/2.0.50.json.sig"
# Withdrawn releases, from the newest signed manifest of the launcher checkout.
jq -n '{schema:1,version:"2.0.99",withdrawn:[{version:"2.0.5",action:"refuse",reason:"Synthetic defect",replacement:"2.0.6"},{version:"2.0.4",action:"warn",reason:"Synthetic warning"}]}' > "$TEST_ROOT/releases/2.0.99.json"
jq -n '{schema:1,version:"2.0.100",withdrawn:[{version:"2.0.6",action:"refuse",reason:"Unsigned"}]}' > "$TEST_ROOT/releases/2.0.100.json"
printf 'not a signature' > "$TEST_ROOT/releases/2.0.100.json.sig"
openssl pkeyutl -sign -inkey "$temporary/key" -rawin -in "$TEST_ROOT/releases/2.0.99.json" -out "$TEST_ROOT/releases/2.0.99.json.sig"
reject bash "$TEST_ROOT/hive.sh" plan --release 2.0.5
grep -q 'Release 2.0.5 was withdrawn: Synthetic defect. Use 2.0.6 instead.' "$temporary/error" || fail 'A withdrawn release was not refused with its reason'
printf '%s\n' '{"draft":false,"prerelease":false,"tag_name":"v2.0.5"}' > "$TEST_API"
reject bash "$TEST_ROOT/hive.sh" install --release latest
HIVE_ALLOW_WITHDRAWN_RELEASE=2.0.5 bash "$TEST_ROOT/hive.sh" plan --release 2.0.5 2> "$temporary/error" || fail 'The explicit override did not run a withdrawn release'
grep -q 'warning: release 2.0.5 was withdrawn' "$temporary/error" || fail 'The override did not warn'
bash "$TEST_ROOT/hive.sh" upgrade --release 2.0.4 2> "$temporary/error" || fail 'A warned release was refused'
grep -q 'warning: release 2.0.4 was withdrawn: Synthetic warning.' "$temporary/error" || fail 'A warned release did not warn'
bash "$TEST_ROOT/hive.sh" plan --release 2.0.6 2> "$temporary/error" || fail 'An unsigned withdrawal was trusted'
bash "$TEST_ROOT/hive.sh" admin-access setup alice --release 2.0.5 --yes 2>/dev/null || fail 'Withdrawal stopped guided access to an installed release'
# A code-only rollback into a refused release stops before any controller runs, naming the
# replacement. Otherwise the rollback runs in this checkout's controller, as before: the launcher
# never fetches or executes the target release's controller for it.
reject bash "$TEST_ROOT/hive.sh" rollback --config 'relative config.json' --release 2.0.5 --yes
grep -q 'Release 2.0.5 was withdrawn: Synthetic defect. Use 2.0.6 instead.' "$temporary/error" || fail 'A rollback into a withdrawn release was not refused with its reason'
reject bash "$TEST_ROOT/hive.sh" rollback --release latest
grep -q 'names the exact release' "$temporary/error" || fail 'A rollback to latest was not refused'
clones=$(grep -c clone "$TEST_LOG")
for version in 2.0.4 2.0.6 2.0.9; do
  bash "$TEST_ROOT/hive.sh" rollback --config 'relative config.json' --release "$version" --yes 2> "$temporary/error" || fail "A rollback to $version was refused"
  [[ $(cat "$TEST_RESULT") == local ]] || fail "A rollback to $version did not run this checkout's controller"
done
bash "$TEST_ROOT/hive.sh" rollback --release 2.0.4 2> "$temporary/error"
grep -q 'warning: release 2.0.4 was withdrawn' "$temporary/error" || fail 'A rollback to a warned release did not warn'
HIVE_ALLOW_WITHDRAWN_RELEASE=2.0.5 bash "$TEST_ROOT/hive.sh" rollback --config 'relative config.json' --release 2.0.5 --yes 2>/dev/null || fail 'The explicit override did not allow a recovery rollback'
[[ $(cat "$TEST_RESULT") == local ]] || fail 'The override rollback did not run this checkout'"'"'s controller'
[[ $(grep -c clone "$TEST_LOG") == "$clones" ]] || fail 'A rollback downloaded a release controller'
# Custom signed files do not bypass a withdrawal; other commands are not affected by it.
reject bash "$TEST_ROOT/hive.sh" install --release 2.0.5 --manifest synthetic.json
grep -q 'Release 2.0.5 was withdrawn' "$temporary/error" || fail 'A custom manifest bypassed the withdrawal'
bash "$TEST_ROOT/hive.sh" rollback --release 2.0.4 --manifest synthetic.json 2>/dev/null
[[ $(cat "$TEST_RESULT") == local ]] || fail 'A custom manifest for a warned release did not run locally'
bash "$TEST_ROOT/hive.sh" backup --release 2.0.5 2>/dev/null
[[ $(cat "$TEST_RESULT") == local ]] || fail 'A withdrawal stopped a command on the installed release'
rm -f -- "$TEST_ROOT/releases/2.0.99.json" "$TEST_ROOT/releases/2.0.99.json.sig" "$TEST_ROOT/releases/2.0.100.json" "$TEST_ROOT/releases/2.0.100.json.sig"
# Without --release, a command for an installation that another controller installed runs in
# that recorded controller (through the hive command's checks) when this checkout cannot serve
# its release; fresh setup and a checkout that is that controller stay here.
cp "$ROOT/scripts/suite/hive-entry.sh" "$TEST_ROOT/scripts/suite/"
export XDG_STATE_HOME=$temporary/state
recorded=$temporary/recorded
cp -R "$TEST_REMOTE" "$recorded"
mkdir -p "$XDG_STATE_HOME/hive/hive"
jq -n --arg controller "$recorded/hive.sh" --arg digest "$digest" '{installation:"hive",release:"2.1.0",controller:$controller,controllerSHA256:$digest}' > "$XDG_STATE_HOME/hive/hive/controller.json"
chmod 600 "$XDG_STATE_HOME/hive/hive/controller.json"
bash "$TEST_ROOT/hive.sh" admin-access setup 2> "$temporary/error" || { cat "$temporary/error" >&2; fail "The recorded controller was not run"; }

jq -e '.args==["admin-access","setup"]' "$TEST_RESULT" >/dev/null || fail 'The recorded controller did not receive the command unchanged'
grep -Fq "installation hive runs release 2.1.0; using the controller that installed it ($recorded/hive.sh)" "$temporary/error" || fail 'The hand-off was not explained'
for command in install plan; do
  bash "$TEST_ROOT/hive.sh" "$command" 2>/dev/null
  [[ $(cat "$TEST_RESULT") == local ]] || fail "$command was handed to the recorded controller"
done
jq '.controllerSHA256=("0"*63+"1")' "$XDG_STATE_HOME/hive/hive/controller.json" > "$temporary/state.json" && mv "$temporary/state.json" "$XDG_STATE_HOME/hive/hive/controller.json"
chmod 600 "$XDG_STATE_HOME/hive/hive/controller.json"
bash "$TEST_ROOT/hive.sh" admin-access setup 2>/dev/null
[[ $(cat "$TEST_RESULT") == local ]] || fail 'The recorded controller ran although this checkout is that controller'
rm -rf -- "$XDG_STATE_HOME"
unset XDG_STATE_HOME
# The repository's own rotation history is a valid chain ending at trust/publisher.pub.
bash "$ROOT/scripts/release/publisher-key-rotation.sh" check >/dev/null || fail 'The repository publisher key rotation history is invalid'
printf 'Passed: latest and explicit versions, exact forwarding, offline reuse, stdin, exit status, signed checkouts, publisher key rotation, withdrawn releases, the latest floor, the hand-off to the controller that installed an installation, and fail-closed resolution.\n'
