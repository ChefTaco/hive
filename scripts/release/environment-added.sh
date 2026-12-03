#!/usr/bin/env bash
# Whether an environment file is exactly what it was before a change (the SHA-256 of those bytes)
# followed by one line that sets KEY, once, to VALUE as Docker Compose reads it. Anything else
# fails: a changed or missing earlier line, a second new line, another setting or another value.
# The upgrade round trip checks a product's environment with it after an upgrade that adds a
# setting by itself. READER is the env-file-host.sh of the controller that wrote the file. Nothing
# of the file is printed.
#   environment-added.sh READER FILE BEFORE_SHA256 KEY VALUE
set -euo pipefail
[[ $# == 5 && -f "$1" && -f "$2" && "$3" =~ ^[a-f0-9]{64}$ && "$4" =~ ^[A-Z_][A-Z0-9_]*$ && -n "$5" ]] || { printf 'Use: environment-added.sh READER FILE BEFORE_SHA256 KEY VALUE\n' >&2; exit 2; }
file=$2 before=$3 key=$4 value=$5
fail() { printf 'environment-added: %s %s\n' "$file" "$*" >&2; exit 1; }
[[ -s "$file" && $(tail -c 1 -- "$file" | wc -l) == 1 ]] || fail 'does not end with a complete line'
[[ $(head -n -1 -- "$file" | sha256sum | cut -d ' ' -f1) == "$before" ]] || fail 'is not exactly its earlier lines and one more'
[[ $(tail -n 1 -- "$file") == "$key="* ]] || fail "does not set $key on its last line"
source "$1"
[[ $(hive_env_numbers "$file" "$key" | wc -l) == 1 ]] || fail "sets $key more than once"
found=$(hive_env_get "$file" "$key") || fail "has a $key that cannot be read"
[[ "$found" == "$value" ]] || fail "does not set $key to $value"
