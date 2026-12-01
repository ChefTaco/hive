#!/usr/bin/env bash
set -Eeuo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
temporary=$(mktemp -d)
trap 'rm -rf -- "$temporary"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
mkdir -p "$temporary/bin"
printf '#!/bin/sh\nexit 0\n' > "$temporary/bin/compose"
cat > "$temporary/bin/docker" <<'DOCKER'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$HIVE_MOCK_CALLS"
case $1 in
  info) printf '%s\n' "$HIVE_MOCK_COMPOSE";;
  image) exit 1;;
  build) context=${@: -1}; cp "$context/Dockerfile" "$HIVE_CAPTURE_DOCKERFILE"; cp "$context/ci-apt-install.sh" "$HIVE_CAPTURE_DOCKERFILE.installer"; exit 97;;
  pull) [[ ${HIVE_MOCK_PULL:-fail} == ok ]] || exit 1;;
  tag) exit 0;;
  run) exit 0;;
  *) exit 98;;
esac
DOCKER
chmod +x "$temporary/bin/docker" "$temporary/bin/compose"
host() { PATH="$temporary/bin:$PATH" HIVE_MOCK_COMPOSE="$temporary/bin/compose" HIVE_CAPTURE_DOCKERFILE="$temporary/Dockerfile" HIVE_MOCK_CALLS="$temporary/calls" \
  bash "$root/scripts/suite/sudo-host.sh" --scratch "$temporary/scratch" -- true > "$temporary/output" 2>&1; }
recipe=$(bash "$root/scripts/ci-image/sudo-host-image.sh" recipe)
# The committed pin always names the current recipe; its image may be null until it is published.
[[ $(jq -r .recipe "$root/scripts/ci-image/sudo-host.json") == "$recipe" ]] || fail 'scripts/ci-image/sudo-host.json names another recipe: set it to the current recipe and image null (see .github/workflows/ci-images.yml)'
status=0
HIVE_SUDO_HOST_PIN=$temporary/no-pin.json host || status=$?
[[ $status != 0 && -s "$temporary/Dockerfile" ]] || fail 'The disposable host build was not captured before execution'
grep -qF 'could not be built (status 97)' "$temporary/output" || fail 'The failed build was not reported'
grep -q '^build --progress=plain --tag hive-sudo-host:'"${recipe:0:16}" "$temporary/calls" || fail 'The local build is not named by its recipe'
! grep -q '^run' "$temporary/calls" || fail 'A command ran after a failed build'
cmp -s "$temporary/Dockerfile.installer" "$root/scripts/ci-apt-install.sh" || fail 'The build context lacks the bounded apt installer'
grep -q 'HIVE_CI_APT_DISPOSABLE=image-build .*HIVE_CI_APT_UPDATE_SECONDS=[0-9]* HIVE_CI_APT_INSTALL_SECONDS=[0-9]*' "$temporary/Dockerfile" || fail 'The image build does not bound its apt attempts'
! grep -Eq '(^|&& )apt-get (update|install)' "$temporary/Dockerfile" || fail 'The image build runs apt-get without a time limit'
# A pin for this recipe is pulled by digest and nothing is built; a failed pull falls back to the build.
digest=sha256:$(printf 'fixture' | sha256sum | cut -d' ' -f1)
jq -n --arg recipe "$recipe" --arg image "ghcr.io/example/hive-ci-sudo-host@$digest" '{recipe:$recipe,image:$image}' > "$temporary/pin.json"
: > "$temporary/calls"
HIVE_SUDO_HOST_PIN=$temporary/pin.json HIVE_MOCK_PULL=ok host || { cat "$temporary/output" >&2; fail 'The pinned image was not used'; }
grep -qx "pull --quiet ghcr.io/example/hive-ci-sudo-host@$digest" "$temporary/calls" && grep -qx "tag ghcr.io/example/hive-ci-sudo-host@$digest hive-sudo-host:${recipe:0:16}" "$temporary/calls" || fail 'The pinned image was not pulled by digest'
! grep -q '^build' "$temporary/calls" || fail 'Built although the pinned image was pulled'
: > "$temporary/calls"; rm -f "$temporary/Dockerfile"
HIVE_SUDO_HOST_PIN=$temporary/pin.json host || true
grep -qF 'could not be pulled; building it here' "$temporary/output" && [[ -s "$temporary/Dockerfile" ]] || fail 'A failed pull did not fall back to the local build'
# A pin for another recipe, or one that is not pinned by digest, is never pulled.
jq '.recipe="0"' "$temporary/pin.json" > "$temporary/other.json"; : > "$temporary/calls"
HIVE_SUDO_HOST_PIN=$temporary/other.json HIVE_MOCK_PULL=ok host || true
! grep -q '^pull' "$temporary/calls" || fail 'A pin for another recipe was pulled'
jq '.image="ghcr.io/example/hive-ci-sudo-host:latest"' "$temporary/pin.json" > "$temporary/tag.json"; : > "$temporary/calls"
if HIVE_SUDO_HOST_PIN=$temporary/tag.json HIVE_MOCK_PULL=ok host; then fail 'A pin without a digest was accepted'; fi
! grep -q '^pull' "$temporary/calls" || fail 'A pin without a digest was pulled'
# Extract and exercise the real generated mirror configuration, including APT's required tab delimiter.
line=$(sed -n "/printf 'https:\/\/mirrors.kernel.org\/ubuntu/p" "$temporary/Dockerfile")
printf_command=${line#*&& }; printf_command=${printf_command% > *}
[[ $printf_command == "printf 'https://mirrors.kernel.org/ubuntu"* ]] || fail 'Expected the reviewed mirror command'
bash -c "$printf_command" > "$temporary/mirrors"
grep -qxF $'https://mirrors.kernel.org/ubuntu\tpriority:0' "$temporary/mirrors" || fail 'The independent mirror metadata is malformed'
grep -qxF $'https://archive.ubuntu.com/ubuntu\tpriority:1' "$temporary/mirrors" || fail 'The original archive fallback was removed'
grep -qxF $'https://security.ubuntu.com/ubuntu\tpriority:2' "$temporary/mirrors" || fail 'The security archive fallback was removed'
line=$(sed -n "/printf 'https:\/\/mirrors.mit.edu\/ubuntu-ports/p" "$temporary/Dockerfile")
printf_command=${line#*&& }; printf_command=${printf_command% > *}
[[ $printf_command == "printf 'https://mirrors.mit.edu/ubuntu-ports"* ]] || fail 'Expected the reviewed ports mirror command'
bash -c "$printf_command" > "$temporary/ports"
grep -qxF $'https://mirrors.mit.edu/ubuntu-ports\tpriority:0' "$temporary/ports" || fail 'The ports mirror metadata is malformed'
grep -qxF $'https://ports.ubuntu.com/ubuntu-ports\tpriority:1' "$temporary/ports" || fail 'The original ports fallback was removed'
grep -qF 'COPY --from=node /node-roots.pem /etc/ssl/certs/ca-certificates.crt' "$temporary/Dockerfile" || fail 'The pinned TLS bootstrap was removed'
! grep -Ei 'AllowInsecure|Verify-Peer|Verify-Host|trusted=yes|AllowUnauthenticated' "$temporary/Dockerfile" || fail 'Package or TLS authentication was weakened'
printf 'Passed: disposable recovery host pulls its digest-pinned image or builds it with bounded apt attempts, uses tab-delimited HTTPS mirrors, retained upstream fallbacks and the pinned CA bootstrap before running any command.\n'
