#!/usr/bin/env bash
# Runs a developer rehearsal the way a production host runs hive.sh's host side: as root, through
# sudo -S, over SSH, while the suite's services run as their own non-root users.
#
#   scripts/suite/sudo-host.sh --scratch DIR [--mount DIR]... [--own DIR]... [--name NAME] -- COMMAND [ARGUMENTS...]
#
# COMMAND runs as root in a disposable container on the host network, with the host's Docker
# daemon and the repository, DIR and every --mount at their own paths, so every bind mount the
# host side asks the daemon for means the same path. It provides an unprivileged account,
# deploy, whose sudo needs a password; the rehearsal drivers (scripts/suite/sudo-target.mjs)
# start an sshd for it and give the controller sshConfig and sudoPasswordFile, as production
# installations have. Services run as HIVE_SERVICE_USER, the invoking operator's uid:gid.
# Afterwards DIR and every --own directory (this run's evidence, inside a mount) are given back
# to the invoking operator. Mounts are never changed: another run may be using them as root.
set -Eeuo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
die() { printf 'sudo-host: %s\n' "$*" >&2; exit 1; }
scratch='' mounts=() owned=() name=''
while (($#)); do
  case $1 in
    --scratch) scratch=$2; shift 2;;
    --mount) mounts+=("$2"); shift 2;;
    --name) name=$2; shift 2;;
    --own) owned+=("$2"); shift 2;;
    --) shift; break;;
    *) die "Unknown option: $1";;
  esac
done
(($#)) || die 'A command is required'
[[ "$scratch" == /* ]] || die '--scratch needs an absolute directory'
for path in "${mounts[@]}"; do [[ "$path" == /* && -d "$path" ]] || die "--mount needs an existing absolute directory: $path"; done
[[ $(id -u) != 0 ]] || die 'Run as the unprivileged operator; the container provides root'
mkdir -p "$scratch/tmp" "$scratch/home"

# The host's own Docker client and Compose plugin, so the container speaks the daemon's version.
docker_cli=$(readlink -f "$(command -v docker)")
compose=$(docker info --format '{{range .ClientInfo.Plugins}}{{if eq .Name "compose"}}{{.Path}}{{end}}{{end}}' 2>/dev/null)
[[ -x "$docker_cli" && -x "$compose" ]] || die 'The Docker client and its Compose plugin are required'

# The image: the prebuilt one pinned by digest for this recipe (scripts/ci-image/sudo-host.json),
# otherwise built here from scripts/ci-image/sudo-host.Dockerfile with time-limited apt attempts.
# Its output contains only public packages; credentials are generated after the image exists.
recipe=$(bash "$root/scripts/ci-image/sudo-host-image.sh" recipe)
image="hive-sudo-host:${recipe:0:16}"
if ! docker image inspect "$image" >/dev/null 2>&1; then
  prebuilt=$(bash "$root/scripts/ci-image/sudo-host-image.sh" pinned)
  if [[ -n "$prebuilt" ]] && timeout --kill-after=10 "${HIVE_SUDO_HOST_PULL_SECONDS:-300}" docker pull --quiet "$prebuilt" >/dev/null; then
    docker tag "$prebuilt" "$image"
  else
    if [[ -n "$prebuilt" ]]; then printf 'sudo-host: the prebuilt image %s could not be pulled; building it here\n' "$prebuilt" >&2; fi
    context=$(mktemp -d)
    bash "$root/scripts/ci-image/sudo-host-image.sh" context "$context"
    # Keep diagnostics visible if a package download fails; the whole build is bounded too.
    build_status=0
    timeout --kill-after=30 "${HIVE_SUDO_HOST_BUILD_SECONDS:-1200}" docker build --progress=plain --tag "$image" "$context" >/dev/null || build_status=$?
    rm -rf -- "$context"
    ((build_status == 0)) || die "The disposable host image could not be built (status $build_status)"
  fi
fi

# --name lets a companion process reach the root side with docker exec, for files only root can read.
[[ -n "$name" ]] || name="hive-sudo-host-$(od -An -N5 -tx1 /dev/urandom | tr -d ' \n')"
[[ "$name" =~ ^hive-sudo-host-[a-z0-9-]{1,40}$ ]] || die '--name must be hive-sudo-host-<lowercase id>'
volumes=(-v /var/run/docker.sock:/var/run/docker.sock -v "$docker_cli:/usr/bin/docker:ro" -v "$compose:/usr/libexec/docker/cli-plugins/docker-compose:ro"
  -v "$root:$root" -v "$scratch:$scratch")
for path in "${mounts[@]}"; do volumes+=(-v "$path:$path"); done
give_back() {
  # Everything the root side wrote becomes the operator's again, so it can be read and removed.
  local path
  for path in "$scratch" "${owned[@]}"; do
    [[ -d "$path" ]] || continue
    docker run --rm -v "$path:$path" --entrypoint chown "$image" -R "$(id -u):$(id -g)" "$path" >/dev/null 2>&1 || true
  done
}
trap give_back EXIT
# The sudo password exists only in this container: a random value, readable by root alone.
status=0
docker run --rm --name "$name" --network host "${volumes[@]}" -w "$PWD" \
  -e HIVE_SUDO_HOST=1 -e "HIVE_SERVICE_USER=$(id -u):$(id -g)" -e "TMPDIR=$scratch/tmp" -e "HOME=$scratch/home" \
  ${HIVE_SUDO_HOST_ENV:+-e "$HIVE_SUDO_HOST_ENV"} \
  --entrypoint bash "$image" -c '
    set -Eeuo pipefail
    umask 077
    password=$(head -c 24 /dev/urandom | base64 | tr -d "/+=" | head -c 24)
    printf "deploy:%s\n" "$password" | chpasswd
    printf "%s\n" "$password" > /run/hive-sudo-password; chmod 600 /run/hive-sudo-password
    unset password
    umask 022
    export HIVE_SUDO_PASSWORD_FILE=/run/hive-sudo-password
    exec "$@"' sudo-host "$@" || status=$?
exit "$status"
