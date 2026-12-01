#!/usr/bin/env bash
# The disposable sudo host image (scripts/suite/sudo-host.sh) and its recipe:
#   sudo-host-image.sh recipe        the SHA-256 of the recipe (the Dockerfile and the apt installer)
#   sudo-host-image.sh context DIR   writes the build context to the empty directory DIR
#   sudo-host-image.sh pinned        the prebuilt image@digest pinned for this recipe in
#                                    sudo-host.json, or nothing when the pin is for another recipe
set -Eeuo pipefail
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
root=$(cd -- "$here/../.." && pwd)
dockerfile=$here/sudo-host.Dockerfile installer=$root/scripts/ci-apt-install.sh
pin=${HIVE_SUDO_HOST_PIN:-$here/sudo-host.json}
die() { printf 'sudo-host-image: %s\n' "$*" >&2; exit 1; }
recipe() { { printf 'Dockerfile\n'; cat -- "$dockerfile"; printf '\nci-apt-install.sh\n'; cat -- "$installer"; } | sha256sum | cut -d' ' -f1; }
case ${1:-} in
  recipe) recipe;;
  context)
    [[ -n "${2:-}" && -d "$2" && -z "$(ls -A -- "$2")" ]] || die 'context needs an empty directory'
    cp -- "$dockerfile" "$2/Dockerfile"; cp -- "$installer" "$2/ci-apt-install.sh";;
  pinned)
    [[ -f "$pin" ]] || exit 0
    jq -er --arg recipe "$(recipe)" '
      if .recipe==$recipe and .image!=null then
        .image|if test("^[a-z0-9.-]+(/[a-z0-9._-]+)+@sha256:[a-f0-9]{64}$") then . else error("The pinned image must be NAME@sha256:DIGEST") end
      else empty end' "$pin" || { [[ $? == 4 ]] || die "Invalid pin in $pin"; };;
  *) die 'Use: sudo-host-image.sh recipe|context DIR|pinned';;
esac
