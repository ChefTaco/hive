#!/usr/bin/env bash
# CI runners and the disposable CI image build only: apt-get update and install with a wall-clock
# bound on each attempt. APT's own timeouts only cover an inactive connection, so a mirror that
# stalls part-way through can hold a step until the job's timeout. Each attempt is cut off and
# retried instead, and before a retry the mirror tried first moves to the end of its mirror list,
# so the next attempt starts on another mirror. Packages that are all installed already are not
# downloaded again: hosted runners ship most of the tools the jobs name.
#   sudo env GITHUB_ACTIONS=true bash scripts/ci-apt-install.sh PACKAGE...
# The CI image build (scripts/ci-image/sudo-host.Dockerfile) runs it as root with
# HIVE_CI_APT_DISPOSABLE=image-build instead of GITHUB_ACTIONS=true.
# HIVE_CI_APT_GET, HIVE_CI_DPKG_QUERY, HIVE_CI_APT_ATTEMPTS, HIVE_CI_APT_UPDATE_SECONDS,
# HIVE_CI_APT_INSTALL_SECONDS and HIVE_CI_APT_MIRROR_LISTS (space-separated mirror+file lists) are
# for isolated tests and the image build.
set -Eeuo pipefail
die() { printf 'ci-apt-install: %s\n' "$*" >&2; exit 1; }
apt_get=${HIVE_CI_APT_GET:-apt-get}
dpkg_query=${HIVE_CI_DPKG_QUERY:-dpkg-query}
attempts=${HIVE_CI_APT_ATTEMPTS:-3}
update_seconds=${HIVE_CI_APT_UPDATE_SECONDS:-180}
install_seconds=${HIVE_CI_APT_INSTALL_SECONDS:-300}
mirror_lists=${HIVE_CI_APT_MIRROR_LISTS:-/etc/apt/apt-mirrors.txt /etc/apt/hive-ci-mirrors.txt /etc/apt/hive-ci-ports-mirrors.txt}
if [[ "$apt_get" == apt-get ]]; then
  [[ $(id -u) == 0 && ( ${GITHUB_ACTIONS:-} == true || ${HIVE_CI_APT_DISPOSABLE:-} == image-build ) ]] ||
    die 'System changes require a root GitHub Actions runner or the disposable CI image build'
fi
for value in "$attempts" "$update_seconds" "$install_seconds"; do [[ "$value" =~ ^[1-9][0-9]{0,3}$ ]] || die 'Attempts and timeouts must be positive integers'; done
(( $# > 0 )) || die 'Name at least one package'
for package in "$@"; do [[ "$package" =~ ^[a-z0-9][a-z0-9.+-]*$ ]] || die "Invalid package name: $package"; done

missing=()
for package in "$@"; do
  status=$("$dpkg_query" -W -f='${db:Status-Abbrev}' "$package" 2>/dev/null || true)
  [[ "$status" == 'ii'* ]] || missing+=("$package")
done
if (( ${#missing[@]} == 0 )); then
  printf 'ci-apt-install: already installed, nothing downloaded: %s\n' "$*"
  exit 0
fi

if [[ "$apt_get" == apt-get ]]; then
  apt-config shell retries Acquire::Retries http Acquire::http::Timeout https Acquire::https::Timeout | sed 's/^/ci-apt-install: effective /'
fi

# Moves the entry APT tries first (the lowest priority:N) behind every other entry of each mirror
# list. Entries without a priority, comments and the file's other settings stay as they are.
rotate_mirrors() {
  local list rotated
  for list in $mirror_lists; do
    [[ -f "$list" && ! -L "$list" ]] || continue
    rotated=$(awk '
      { lines[NR] = $0 }
      match($0, /(^|[ \t])priority:[0-9]+([ \t]|$)/) {
        value = substr($0, RSTART, RLENGTH); gsub(/[^0-9]/, "", value); value += 0
        if (first == "" || value < low) { low = value; first = NR }
        if (high == "" || value > high) high = value
        count++
      }
      END {
        for (i = 1; i <= NR; i++) {
          line = lines[i]
          if (i == first && count > 1) sub(/priority:[0-9]+/, "priority:" (high + 1), line)
          print line
        }
      }' "$list") || continue
    if [[ "$rotated" != "$(cat -- "$list")" ]]; then
      printf '%s\n' "$rotated" > "$list"
      printf 'ci-apt-install: %s now tries %s first\n' "$list" "$(awk 'match($0, /priority:[0-9]+/) { v = substr($0, RSTART + 9, RLENGTH - 9) + 0; if (best == "" || v < best) { best = v; url = $1 } } END { print url }' "$list")" >&2
    fi
  done
}

for (( attempt = 1; attempt <= attempts; attempt++ )); do
  if timeout --kill-after=15 "$update_seconds" "$apt_get" update &&
     timeout --kill-after=15 "$install_seconds" "$apt_get" install -y "${missing[@]}"; then
    exit 0
  fi
  printf 'ci-apt-install: attempt %d of %d failed or exceeded its time limit\n' "$attempt" "$attempts" >&2
  (( attempt == attempts )) || rotate_mirrors
done
die "Package installation failed after $attempts attempts"
