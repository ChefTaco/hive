#!/usr/bin/env bash
# The operator's Embermend grant for the pinned Embermend, transported verbatim by the controller
# (scripts/suite/embermend-grants.sh). On the Embermend host: an operator grant that is exactly
# the earlier reviewed list gains jobs:recover, or (for an Embermend before 0.7.0) one that is
# exactly the widened list loses it, in embermend.env and embermend-worker.env alike. Other grants
# and settings stay byte for byte; a file is rewritten only when a value changes, and services
# are not restarted: install, upgrade and rollback start them with the new settings.
set -Eeuo pipefail
umask 077
read -r input
directory=$(jq -er .directory <<< "$input")
die() { printf 'Embermend grants: %s\n' "$*" >&2; exit 1; }
[[ "$directory" =~ ^/[A-Za-z0-9_./-]+$ && "$directory" != *'/../'* && "$directory" != */.. && ! -L "$directory" ]] || die 'Invalid installation path'
config="$directory/config"
request=$(jq -ce '.embermendGrants|objects' <<< "$input") || die 'Missing grant request'
jobs_recover=$(jq -r '.jobsRecover==true' <<< "$request")
jq -e '.placements.embermend!=null' <<< "$input" >/dev/null || die 'Embermend is not placed on this host'
[[ ! -L "$directory/controller.lock" ]] || die 'Unsafe controller lock'
exec 9>"$directory/controller.lock"
flock -n 9 || die 'Another controller holds this host'
get() {
  jq -Rrs --arg key "$2" --arg sq "'" 'split("\n")|map(select(startswith($key+"="))|.[($key|length)+1:]|
    if length>1 and ((startswith("\"") and endswith("\"")) or (startswith($sq) and endswith($sq))) then .[1:-1] else . end)|last // empty' "$1"
}
changed=()
earlier='["read","evidence","assess","prepare","propose","publish-explanation","ingest","policy"]'
for name in embermend embermend-worker; do
  file="$config/$name.env"
  [[ -e "$file" ]] || continue
  [[ -f "$file" && ! -L "$file" ]] || die "$name.env is not a regular file"
  (( (8#$(stat -c %a "$file") & 077)==0 )) || die "$name.env must be owner-only"
  current=$(get "$file" EMBERMEND_IDENTITY_GRANTS)
  [[ -n "$current" ]] || continue
  jq -e 'type=="array"' <<< "$current" >/dev/null 2>&1 || die "EMBERMEND_IDENTITY_GRANTS in $name.env is not a JSON array; fix it by hand first"
  next=$(jq -c --argjson earlier "$earlier" --argjson widen "$jobs_recover" '($earlier+["jobs:recover"]) as $widened |
    map(if .kind=="operator" and $widen and .permissions==$earlier then .permissions=$widened
        elif .kind=="operator" and ($widen|not) and .permissions==$widened then .permissions=$earlier else . end)' <<< "$current")
  [[ $(jq -c . <<< "$current") != "$next" ]] || continue
  [[ "$next" != *"'"* ]] || die 'A grant cannot be represented in an environment file'
  temporary=$(mktemp "$config/.embermend-grants.XXXXXX")
  { grep -v '^EMBERMEND_IDENTITY_GRANTS=' -- "$file" || true; printf "EMBERMEND_IDENTITY_GRANTS='%s'\n" "$next"; } > "$temporary"
  chown --reference="$file" -- "$temporary"; chmod 600 -- "$temporary"; sync -f "$temporary"; mv -T -- "$temporary" "$file"
  receipt="$config/.initializer/receipt.json"
  if [[ -f "$receipt" && ! -L "$receipt" ]] && jq -e --arg path "$file" '.files[$path]!=null' "$receipt" >/dev/null; then
    jq --arg path "$file" --arg sha "$(sha256sum -- "$file" | cut -d ' ' -f1)" '.files[$path]=$sha' "$receipt" > "$receipt.new"
    chmod 600 -- "$receipt.new"; mv -T -- "$receipt.new" "$receipt"
  fi
  changed+=("$name.env")
done
jq -nc --argjson jobsRecover "$jobs_recover" '{jobsRecover:$jobsRecover,changed:$ARGS.positional}' --args "${changed[@]}"
