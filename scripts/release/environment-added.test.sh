#!/usr/bin/env bash
# environment-added.sh: an environment file after a change is its earlier bytes and exactly one
# new setting, and nothing else passes. Fake values only.
set -euo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
temporary=$(mktemp -d)
trap 'rm -rf -- "$temporary"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
file="$temporary/magnus.env"
earlier() { printf "MAGNUS_HOME=/data\nAPI_SECRET='fake-api-secret'\n# a comment\nCONTROL_API_PORT=4000\n"; }
before=$(earlier | sha256sum | cut -d ' ' -f1)
added() { bash "$ROOT/scripts/release/environment-added.sh" "$ROOT/scripts/suite/env-file-host.sh" "$file" "$before" MAGNUS_CONTROL_HOST_NODES console.example.com 2> "$temporary/log"; }
refused() { # REASON MESSAGE
  if added; then fail "$2"; fi
  grep -qF "$1" "$temporary/log" || { cat "$temporary/log" >&2; fail "The refusal does not say: $1"; }
  ! grep -q 'fake-api-secret' "$temporary/log" || fail 'A refusal printed a value of the file'
}
# The line as the controller writes it (env-file-host.sh), and the other forms Compose reads alike.
source "$ROOT/scripts/suite/env-file-host.sh"
earlier > "$file"; hive_env_render_set "$file" MAGNUS_CONTROL_HOST_NODES <(printf console.example.com) > "$file.next"; mv "$file.next" "$file"
added || { cat "$temporary/log" >&2; fail 'The earlier lines and the setting as the controller writes it were refused'; }
for line in 'MAGNUS_CONTROL_HOST_NODES=console.example.com' 'MAGNUS_CONTROL_HOST_NODES="console.example.com"'; do
  { earlier; printf '%s\n' "$line"; } > "$file"
  added || { cat "$temporary/log" >&2; fail "A line Compose reads as the same value was refused: $line"; }
done
# Nothing added, and the setting with another value.
earlier > "$file"; refused 'is not exactly its earlier lines and one more' 'A file without the new setting passed'
{ earlier; printf "MAGNUS_CONTROL_HOST_NODES='other.example.com'\n"; } > "$file"; refused 'does not set MAGNUS_CONTROL_HOST_NODES to console.example.com' 'Another value passed'
{ earlier; printf "MAGNUS_CONTROL_HOST_NODES=''\n"; } > "$file"; refused 'does not set MAGNUS_CONTROL_HOST_NODES to console.example.com' 'An empty value passed'
# A second new line, before or after the setting, and another setting in its place.
{ earlier; printf "MAGNUS_CONTROL_HOST_NODES='console.example.com'\nEXTRA_SETTING=1\n"; } > "$file"; refused 'is not exactly its earlier lines and one more' 'A second new line after the setting passed'
{ earlier; printf "EXTRA_SETTING=1\nMAGNUS_CONTROL_HOST_NODES='console.example.com'\n"; } > "$file"; refused 'is not exactly its earlier lines and one more' 'A second new line before the setting passed'
{ earlier; printf "EXTRA_SETTING=1\n"; } > "$file"; refused 'does not set MAGNUS_CONTROL_HOST_NODES on its last line' 'Another setting passed in place of the expected one'
{ earlier; printf "MAGNUS_CONTROL_HOST_NODES='console.example.com'\n\n"; } > "$file"; refused 'is not exactly its earlier lines and one more' 'A trailing blank line passed'
# An earlier line changed, removed or reordered, also with the setting in place.
{ earlier | sed 's/4000/4001/'; printf "MAGNUS_CONTROL_HOST_NODES='console.example.com'\n"; } > "$file"; refused 'is not exactly its earlier lines and one more' 'A changed earlier line passed'
{ earlier | sed '3d'; printf "MAGNUS_CONTROL_HOST_NODES='console.example.com'\n"; } > "$file"; refused 'is not exactly its earlier lines and one more' 'A removed earlier line passed'
{ earlier | tac; printf "MAGNUS_CONTROL_HOST_NODES='console.example.com'\n"; } > "$file"; refused 'is not exactly its earlier lines and one more' 'Reordered earlier lines passed'
# The setting twice: once among the earlier lines (then they are not the earlier lines), and an
# earlier file that already had it.
{ earlier; printf "MAGNUS_CONTROL_HOST_NODES='console.example.com'\n"; } > "$temporary/had.env"
had=$(sha256sum < "$temporary/had.env" | cut -d ' ' -f1)
{ cat "$temporary/had.env"; printf "MAGNUS_CONTROL_HOST_NODES='console.example.com'\n"; } > "$file"
if bash "$ROOT/scripts/release/environment-added.sh" "$ROOT/scripts/suite/env-file-host.sh" "$file" "$had" MAGNUS_CONTROL_HOST_NODES console.example.com 2> "$temporary/log"; then fail 'The setting written a second time passed'; fi
grep -qF 'sets MAGNUS_CONTROL_HOST_NODES more than once' "$temporary/log" || fail 'The repeated setting was not named'
# A last line without its line break, an empty file and bad arguments.
{ earlier; printf "MAGNUS_CONTROL_HOST_NODES='console.example.com'"; } > "$file"; refused 'does not end with a complete line' 'An unfinished last line passed'
: > "$file"; refused 'does not end with a complete line' 'An empty file passed'
earlier > "$file"
for arguments in "$file $before" "$file not-a-digest MAGNUS_CONTROL_HOST_NODES console.example.com" "$file $before lower_case console.example.com" "$temporary/missing $before MAGNUS_CONTROL_HOST_NODES console.example.com"; do
  # shellcheck disable=SC2086
  status=0; bash "$ROOT/scripts/release/environment-added.sh" "$ROOT/scripts/suite/env-file-host.sh" $arguments 2>/dev/null || status=$?
  [[ "$status" == 2 ]] || fail "Bad arguments were not refused as a usage error: $arguments"
done
printf 'Passed: an environment file with exactly one added setting passes; any other difference fails.\n'
