#!/usr/bin/env bash
# The node name an upgrade to a release writes into a suite Magnus's environment by itself, as
# MAGNUS_CONTROL_HOST_NODES, or nothing. The controller of a release that pins Magnus 4.5.0 or
# later writes it where Magnus runs on the console host: the console's host name
# (hive_magnus_control_host in scripts/suite/controller.sh, magnusControlHostNodes in
# scripts/suite/host-request.jq), and only while the file has no such setting, which the caller
# checks. The upgrade round trip expects exactly that line and no other after its upgrade.
#   upgrade-control-host.sh TO_MANIFEST INSTALLATION_JSON
set -euo pipefail
[[ $# == 2 && -f "$1" && -f "$2" ]] || { printf 'Use: upgrade-control-host.sh TO_MANIFEST INSTALLATION_JSON\n' >&2; exit 2; }
jq -e '(.components.magnus.version // "") as $v | ($v|type=="string" and test("^[0-9]+\\.[0-9]+\\.[0-9]+$")) and (($v|split(".")|map(tonumber)) >= [4,5,0])' "$1" >/dev/null || exit 0
jq -r '((.origin // "")|sub("^https://";"")|split(":")[0] // ""|ascii_downcase) as $name |
  if .components.magnus!=null and .console.host!=null and .components.magnus.host==.console.host and
    ($name|test("^[a-z0-9]([a-z0-9.-]{0,251}[a-z0-9])?$")) then $name else empty end' "$2"
