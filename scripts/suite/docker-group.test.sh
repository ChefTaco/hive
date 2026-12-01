#!/usr/bin/env bash
# A local step explains a docker group this shell has not picked up yet, instead of Docker's bare
# "permission denied"; nothing is refused when the group is active, absent or the account is root.
set -Eeuo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
source "$ROOT/scripts/suite/controller.sh"
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
hive_die() { printf '%s\n' "$*" >&2; return 1; }
uid=1000 groups='deploy adm' docker_members='alice,deploy'
id() { case "$1" in -u) printf '%s\n' "$uid";; -nG) printf '%s\n' "$groups";; -un) printf 'deploy\n';; esac; }
getent() { printf 'docker:x:988:%s\n' "$docker_members"; }
if message=$(hive_local_docker_group 2>&1); then fail 'A stale docker group was not explained'; fi
[[ $message == *'deploy is in the docker group, but this shell started before it joined'*'newgrp docker'* ]] || fail "Unclear message: $message"
groups='deploy adm docker'; hive_local_docker_group || fail 'An active docker group was refused'
groups='deploy adm' docker_members='alice'; hive_local_docker_group || fail 'An account outside the docker group was refused'
docker_members='alice,deploy' uid=0; hive_local_docker_group || fail 'root was refused'
printf 'Passed: a docker group this shell has not picked up is explained before a local step runs.\n'
