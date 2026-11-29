#!/usr/bin/env bash
# product-files-host.sh: fresh setup's receipt keeps its owner and mode when add or remove
# rewrites it, also as root (sudo), since the initializer and tls-refresh accept only a receipt
# owned by the account that runs them; edited environment files keep owner, mode and other lines.
set -Eeuo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
temporary=$(mktemp -d)
trap 'rm -rf -- "$temporary"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
(
  set -Eeuo pipefail
  source "$ROOT/scripts/suite/env-file-host.sh"; source "$ROOT/scripts/suite/product-files-host.sh"
  die() { printf 'die: %s\n' "$*" >&2; exit 1; }
  config="$temporary/config" state="$temporary/state" changed=()
  mkdir -p "$config/.initializer" "$state"
  printf 'A=1\nB=2\n' > "$config/one.env"; chmod 640 "$config/one.env"
  printf 'C=3\n' > "$config/two.env"
  jq -n --arg one "$config/one.env" --arg two "$config/two.env" '{schema:1,files:{($one):"0",($two):"0"}}' > "$config/.initializer/receipt.json"
  chmod 600 "$config/.initializer/receipt.json"
  # Every rewrite goes through chown --reference to the file it replaces: as root, that keeps the
  # operator's ownership instead of leaving root:root.
  chown_log="$temporary/chown.log"
  chown() { printf '%s\n' "$*" >> "$chown_log"; command chown "$@"; }
  update "$config/one.env" '{"B":"9","D":"x"}'
  [[ $(stat -c %a "$config/one.env") == 640 ]] && grep -qx 'A=1' "$config/one.env" && grep -qx "B='9'" "$config/one.env" && grep -qx "D='x'" "$config/one.env" || fail 'update changed the mode or other lines'
  update "$config/one.env" '{"D":null}'
  ! grep -q '^D=' "$config/one.env" || fail 'update did not remove an entry'
  jq -e --arg one "$config/one.env" --arg sha "$(sha256sum "$config/one.env" | cut -d ' ' -f1)" '.files[$one]==$sha' "$config/.initializer/receipt.json" >/dev/null || fail 'rerecord did not follow the edit'
  unrecord "$config/two.env"
  jq -e --arg two "$config/two.env" '.files[$two]==null and (.files|length)==1' "$config/.initializer/receipt.json" >/dev/null || fail 'unrecord did not drop the record'
  [[ $(stat -c '%u:%g %a' "$config/.initializer/receipt.json") == "$(id -u):$(id -g) 600" ]] || fail 'The receipt changed owner or mode'
  [[ $(grep -c -- "--reference=$config/.initializer/receipt.json" "$temporary/chown.log") == 3 ]] || fail 'A receipt rewrite does not keep its owner'
  [[ -z $(find "$config/.initializer" -name '.receipt.*') ]] || fail 'A pending receipt was left behind'
) || exit 1
printf 'Passed: the initializer receipt keeps owner and mode through every rewrite; env edits keep owner, mode and other lines.\n'
