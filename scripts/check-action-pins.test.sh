#!/usr/bin/env bash
set -Eeuo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
temporary=$(mktemp -d)
trap 'rm -rf -- "$temporary"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
check() { HIVE_ACTION_PINS_ROOT="$temporary" bash "$root/scripts/check-action-pins.sh"; }
mkdir -p "$temporary/.github/workflows"
sha=0123456789abcdef0123456789abcdef01234567
digest=$(printf 'a%.0s' {1..64})
good() {
  cat > "$temporary/.github/workflows/ci.yml" <<YAML
jobs:
  build:
    container:
      image: example/tool@sha256:$digest
    steps:
      - uses: actions/checkout@$sha # v7.0.1
      - uses: "github/codeql-action/init@$sha" # v4.1.0
      - uses: docker://example/tool@sha256:$digest
      - uses: ./.github/actions/local
  call:
    uses: ./.github/workflows/other.yml
YAML
}
good
check > /dev/null || fail 'pinned workflow was rejected'
# The repository's own workflows pass.
bash "$root/scripts/check-action-pins.sh" > /dev/null || fail 'repository workflows are not pinned'
expect_failure() {
  local name=$1 line=$2
  good
  printf '      %s\n' "$line" >> "$temporary/.github/workflows/ci.yml"
  if output=$(check 2>&1); then fail "$name was accepted"; fi
  grep -q 'ci.yml:12:' <<< "$output" || fail "$name was not reported with its line: $output"
}
expect_failure 'a tag reference' '- uses: actions/checkout@v7'
expect_failure 'a branch reference' '- uses: actions/checkout@main'
expect_failure 'a short SHA' '- uses: actions/checkout@0123456'
expect_failure 'an unversioned action' '- uses: actions/checkout'
expect_failure 'a pin without a version comment' "- uses: actions/checkout@$sha"
expect_failure 'a docker tag' '- uses: docker://alpine:3.20'
expect_failure 'a short docker digest' '- uses: docker://alpine@sha256:abc'
good
printf '    services:\n      cache:\n        image: redis:7\n' >> "$temporary/.github/workflows/ci.yml"
if check > /dev/null 2>&1; then fail 'a tag-pinned service image was accepted'; fi
rm "$temporary/.github/workflows/ci.yml"
if check > /dev/null 2>&1; then fail 'an empty workflow directory passed'; fi
echo 'check-action-pins tests passed.'
