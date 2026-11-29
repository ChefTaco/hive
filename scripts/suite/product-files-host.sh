#!/usr/bin/env bash
# Shared by add-product-host.sh and remove-product-host.sh, which the controller transports after
# this file: reading and editing an installation's existing configuration in place. The caller
# defines die, $config (the installation's config directory) and the changed array first.

# Compose semantics: the last assignment wins; one pair of quotes is removed.
get() {
  jq -Rrs --arg key "$2" --arg sq "'" 'split("\n")|map(select(startswith($key+"="))|.[($key|length)+1:]|
    if length>1 and ((startswith("\"") and endswith("\"")) or (startswith($sq) and endswith($sq))) then .[1:-1] else . end)|last // empty' "$1"
}

# Fresh setup's record of FILE follows its new bytes, so tls-refresh and the console certificate
# refresh keep accepting it. unrecord drops the record of a file that is deleted. The receipt keeps
# its owner when this runs as root (sudo): the initializer and tls-refresh accept only a receipt
# owned by the account that runs them.
receipt_rewrite() { # JQ-FILTER [JQ ARGUMENTS...]
  local receipt="$config/.initializer/receipt.json" filter=$1 pending
  shift
  pending=$(mktemp "$config/.initializer/.receipt.XXXXXX")
  jq "$@" "$filter" "$receipt" > "$pending"
  chown --reference="$receipt" -- "$pending"; chmod 600 -- "$pending"; sync -f "$pending"; mv -T -- "$pending" "$receipt"
}
rerecord() {
  local receipt="$config/.initializer/receipt.json"
  if [[ -f "$receipt" && ! -L "$receipt" ]] && jq -e --arg path "$1" '.files[$path]!=null' "$receipt" >/dev/null; then
    receipt_rewrite '.files[$path]=$sha' --arg path "$1" --arg sha "$(sha256sum -- "$1" | cut -d ' ' -f1)"
  fi
}
unrecord() {
  local receipt="$config/.initializer/receipt.json"
  if [[ -f "$receipt" && ! -L "$receipt" ]] && jq -e --arg path "$1" '.files[$path]!=null' "$receipt" >/dev/null; then
    receipt_rewrite 'del(.files[$path])' --arg path "$1"
  fi
}

# FILE gains or changes the entries of JSON-OBJECT, and loses those whose value is null. Every other
# line, the owner and the mode stay.
update() { # FILE JSON-OBJECT
  local file=$1 wanted=$2 changes keys temporary key
  changes='{}'
  while IFS= read -r key; do
    if jq -e --arg key "$key" '.[$key]==null' <<< "$wanted" >/dev/null; then
      if grep -qE "^$key=" -- "$file"; then changes=$(jq -c --arg key "$key" '.+{($key):null}' <<< "$changes"); fi
    elif [[ "$(get "$file" "$key")" != "$(jq -r --arg key "$key" '.[$key]' <<< "$wanted")" ]] || ! grep -qE "^$key=" -- "$file"; then
      # Values (secrets included) travel on standard input, never in a command line.
      changes=$(printf '%s\n%s\n' "$changes" "$wanted" | jq -cs --arg key "$key" '.[0]+{($key):.[1][$key]}')
    fi
  done < <(jq -r 'keys[]' <<< "$wanted")
  [[ "$changes" != '{}' ]] || return 0
  jq -e --arg sq "'" 'all(.[]|strings; (contains($sq)|not) and (test("[\n\r]")|not))' <<< "$changes" >/dev/null || die 'A value cannot be represented in an environment file'
  keys=$(jq -r 'keys|join("|")' <<< "$changes")
  temporary=$(mktemp "$config/.edit.XXXXXX")
  { grep -vE "^($keys)=" -- "$file" || true; jq -r --arg sq "'" 'to_entries[]|select(.value!=null)|.key+"="+$sq+.value+$sq' <<< "$changes"; } > "$temporary"
  chown --reference="$file" -- "$temporary"; chmod --reference="$file" -- "$temporary"; sync -f "$temporary"; mv -T -- "$temporary" "$file"
  rerecord "$file"
  changed+=("${file#"$config"/}")
}

# A JSON value in FILE under KEY, or DEFAULT when the key is absent or empty. A value that is not
# JSON of the expected type stops the change.
json_entry() { # FILE KEY DEFAULT TYPE
  local value
  value=$(get "$1" "$2"); [[ -n "$value" ]] || value=$3
  jq -e --arg type "$4" 'type==$type' <<< "$value" >/dev/null 2>&1 || die "$2 in ${1#"$config"/} is not a JSON $4"
  jq -c . <<< "$value"
}

# HiveXUI mounts runtime.json: it is rewritten in place, readable by the console. PRODUCT gains its
# console path and browser client, or loses both when CLIENT is empty.
runtime_entry() { # RUNTIME PRODUCT [CLIENT]
  local runtime=$1 product=$2 client=${3:-} pending
  if [[ -n "$client" ]]; then
    jq -e --arg product "$product" --arg id "$client" '(.products[$product]==null or .products[$product]==("/api/"+$product)) and (.identity.clients[$product]==null or .identity.clients[$product]==$id)' "$runtime" >/dev/null ||
      die "runtime.json already names another $product console path or client"
    jq -e --arg product "$product" --arg id "$client" '.products[$product]==("/api/"+$product) and .identity.clients[$product]==$id' "$runtime" >/dev/null && return 0
    pending=$(jq --arg product "$product" --arg id "$client" '.products[$product]=("/api/"+$product) | .identity.clients[$product]=$id' "$runtime")
  else
    jq -e --arg product "$product" '.products[$product]!=null or .identity.clients[$product]!=null' "$runtime" >/dev/null || return 0
    pending=$(jq --arg product "$product" 'del(.products[$product], .identity.clients[$product])' "$runtime")
  fi
  printf '%s\n' "$pending" > "$state/runtime.json"
  hive_check_public_runtime "$state/runtime.json" || die 'The new runtime.json would not be a valid public console configuration'
  cat -- "$state/runtime.json" > "$runtime"; sync -f "$runtime"; rm -f -- "$state/runtime.json"
  rerecord "$runtime"
  changed+=("${runtime#"$config"/}")
}
