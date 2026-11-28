#!/usr/bin/env bash
# Off-host copies of backups. backups export ARCHIVE --to DESTINATION [--encrypt RECIPIENT] copies
# one verified backup from every host into a new directory, hive-backup-INSTALLATION-ARCHIVE, in a
# local directory or over SSH (user@host:/path), with a manifest of each file's SHA-256; with
# --encrypt each host's file is encrypted to an age recipient first. backups import --from
# DIRECTORY [--identity FILE] puts such a copy back on every host, where each host checks it
# before it becomes a backup again. Archives hold product secrets, keys and certificates: the files
# are owner-only, and an export without --encrypt says so. See deployment/BACKUPS.md#off-host-copies.

hive_backup_transfer_action() { # HOST ACTION ARCHIVE [STDIN_FILE]
  local sudo=false
  # The host that places Magnus keeps root-owned backups, as the lifecycle writes them there.
  if [[ $(id -u) != 0 ]] && jq -e --arg host "$1" '.hosts[$host].target=="local" and .components.magnus.host==$host' "$HIVE_CONFIG" >/dev/null; then sudo=true; fi
  HIVE_HOST_LOCAL_SUDO=$sudo HIVE_HOST_ACTION=$2 HIVE_BACKUP_TRANSFER_INPUT=$(jq -nc --arg archive "$3" '{archive:$archive}') HIVE_HOST_STDIN_FILE=${4:-} \
    hive_host "$1" "$(cat "$HIVE_ROOT/scripts/suite/backup-transfer-host.sh")"
}

# The controller's record of exports, beside the daily prune's log.
hive_backup_exports_file() { printf '%s/hive/%s/exports.jsonl\n' "${XDG_STATE_HOME:-$HOME/.local/state}" "$HIVE_ID"; }

hive_backup_recipient_valid() { [[ $1 =~ ^age1[0-9a-z]{58}$ || $1 =~ ^ssh-(ed25519|rsa)\ [A-Za-z0-9+/=]{20,}$ ]]; }

# Directories an export never goes into: the system's own trees, and this installation's own
# directories (a copy beside what it protects is lost with it).
hive_backup_destination_unsafe() { # PATH [local]
  local path=$1 system directory
  [[ "$path" != / ]] || return 0
  for system in /proc /sys /dev /run /boot /etc /usr /bin /sbin /lib /lib32 /lib64 /libx32 /var/lib/docker; do
    [[ "$path" != "$system" && "$path" != "$system"/* ]] || return 0
  done
  [[ "${2:-}" == local ]] || return 1
  while IFS= read -r directory; do
    [[ -n "$directory" ]] || continue
    [[ "$path" != "$directory" && "$path" != "$directory"/* ]] || return 0
  done < <(jq -r '.hosts[]|select(.target=="local")|.directory' "$HIVE_CONFIG")
  return 1
}

# The checked destination of an export: "REMOTE<TAB>PATH" (REMOTE empty for a local directory).
# A local destination must be an existing writable directory that is neither a symbolic link nor
# writable by other accounts without the sticky bit, outside the system's trees and this
# installation's directories. Over SSH only the syntax and the same trees can be checked here;
# the controller's own SSH keys and known hosts are used, with no prompt and no other credential.
hive_backup_destination() { # DESTINATION
  local destination=$1 remote path mode
  if [[ "$destination" =~ ^([a-zA-Z_][a-zA-Z0-9_-]*@[a-zA-Z0-9][a-zA-Z0-9.-]*):(/[A-Za-z0-9._/-]+)$ ]]; then
    remote=${BASH_REMATCH[1]} path=${BASH_REMATCH[2]}
    [[ "/$path/" != *'/../'* && "/$path/" != *'/./'* && "$path" != *//* ]] || { printf 'Hive: the export path must be a plain absolute path, without . or ..
' >&2; return 1; }
    path=${path%/}; [[ -n "$path" ]] || path=/
    ! hive_backup_destination_unsafe "$path" || { printf 'Hive: %s is a system directory; export to a dedicated backup directory
' "$path" >&2; return 1; }
    printf '%s	%s
' "$remote" "$path"; return 0
  fi
  [[ "$destination" == /* ]] || { printf 'Hive: the export destination is an absolute directory or USER@HOST:/PATH
' >&2; return 1; }
  [[ -d "$destination" && -w "$destination" ]] || { printf 'Hive: %s is not a writable directory
' "$destination" >&2; return 1; }
  [[ ! -L "${destination%/}" ]] || { printf 'Hive: %s is a symbolic link; name the directory it points to
' "$destination" >&2; return 1; }
  path=$(realpath -e -- "$destination") || return 1
  ! hive_backup_destination_unsafe "$path" local || { printf 'Hive: %s is a system directory or inside this installation; export to a dedicated backup directory off this installation
' "$path" >&2; return 1; }
  mode=$(stat -c %a -- "$path")
  if (( (8#$mode & 8#002) != 0 && (8#$mode & 8#1000) == 0 )); then
    printf 'Hive: %s is writable by every account; export into an owner-only directory there
' "$path" >&2; return 1
  fi
  printf '	%s
' "$path"
}

hive_backups_export() ( # ARCHIVE
  local archive=${1:-} destination=${HIVE_BACKUP_TO:-} recipient=${HIVE_BACKUP_ENCRYPT:-} work name host file remote='' path files='{}' target stamp record checked expected actual
  local -a ssh_options=(-o BatchMode=yes -o StrictHostKeyChecking=yes)
  [[ -n "$archive" && -n "$destination" ]] || hive_die 'Use: backups export ARCHIVE --to DIRECTORY|USER@HOST:/PATH [--encrypt AGE_RECIPIENT]'
  [[ "$archive" =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]{0,95}$ ]] || hive_die 'Archive IDs use letters, digits, dots and hyphens; ./hive.sh backups list shows them'
  if [[ -n "$recipient" ]]; then
    hive_backup_recipient_valid "$recipient" || hive_die '--encrypt takes an age recipient (age1...) or an SSH public key (ssh-ed25519 ...)'
    command -v age >/dev/null || hive_die '--encrypt needs the age tool on this machine (https://age-encryption.org); nothing was exported'
  fi
  name="hive-backup-$HIVE_ID-$archive"
  checked=$(hive_backup_destination "$destination") || hive_die 'Nothing was exported'
  remote=${checked%%$'\t'*} path=${checked#*$'\t'}
  path=${path%/}/$name
  [[ -n "$remote" || ( ! -e "$path" && ! -L "$path" ) ]] || hive_die "$path already exists; nothing was exported"
  work=$(mktemp -d)
  trap 'rm -rf -- "$work"' EXIT
  while IFS= read -r host; do
    file="$host.tar"
    hive_backup_transfer_action "$host" backup-export "$archive" > "$work/$file" || hive_die "Backup $archive could not be read on host $host; nothing was exported. See above"
    if [[ -n "$recipient" ]]; then
      age -r "$recipient" -o "$work/$file.age" -- "$work/$file" || hive_die 'age could not encrypt the export; nothing was exported'
      rm -f -- "$work/$file"; file+=.age
    fi
    files=$(jq -c --arg host "$host" --arg file "$file" --arg sha "$(sha256sum -- "$work/$file" | cut -d ' ' -f1)" --argjson bytes "$(stat -c %s -- "$work/$file")" \
      '.[$host]={file:$file,sha256:$sha,bytes:$bytes}' <<< "$files")
  done < <(jq -r '.hosts|keys[]' "$HIVE_CONFIG")
  stamp=$(date -u +%FT%TZ)
  jq -n --arg installation "$HIVE_ID" --arg archive "$archive" --arg at "$stamp" --arg recipient "$recipient" --argjson hosts "$files" \
    --arg release "$(jq -r .release "$HIVE_CONFIG")" \
    '{schema:1,kind:"hive-backup-export",installation:$installation,archive:$archive,exportedAt:$at,installationRelease:$release,
      encrypted:($recipient!=""),recipient:(if $recipient=="" then null else $recipient end),hosts:$hosts}' > "$work/manifest.json"
  chmod 600 "$work"/*
  if [[ -n "$remote" ]]; then
    target=$remote
    # The remote command is fixed apart from the checked path; every file travels on stdin.
    ssh "${ssh_options[@]}" -- "$target" "umask 077 && test ! -e '$path' && mkdir -p -- '${path%/*}' && mkdir -- '$path'" || hive_die "$path could not be created on $target (or it exists); nothing was exported"
    for file in "$work"/*; do
      ssh "${ssh_options[@]}" -- "$target" "umask 077 && cat > '$path/${file##*/}'" < "$file" || hive_die "Copying ${file##*/} to $target failed; the partial export is in $path there"
    done
  else
    install -d -m 700 -- "$path"
    for file in "$work"/*; do install -m 600 -- "$file" "$path/${file##*/}"; done
  fi
  # Verified after the copy: every file is read back where it landed and compared with the copy
  # this controller made, the manifest included.
  expected=$(cd -- "$work" && sha256sum -- * | LC_ALL=C sort -k2)
  if [[ -n "$remote" ]]; then
    actual=$(ssh "${ssh_options[@]}" -- "$target" "cd -- '$path' && sha256sum -- $(cd -- "$work" && printf "'%s' " *)" | LC_ALL=C sort -k2) || actual=''
  else
    actual=$(cd -- "$path" && sha256sum -- * | LC_ALL=C sort -k2) || actual=''
  fi
  [[ -n "$actual" && "$actual" == "$expected" ]] || hive_die "The copy in ${remote:+$remote:}$path does not read back as written; do not rely on it. Check the destination and export again"
  record=$(hive_backup_exports_file)
  install -d -m 700 -- "$(dirname -- "$record")"
  jq -nc --arg archive "$archive" --arg destination "${remote:+$remote:}$path" --arg at "$stamp" --argjson encrypted "$([[ -n "$recipient" ]] && printf true || printf false)" --argjson hosts "$files" \
    '{archive:$archive,destination:$destination,at:$at,encrypted:$encrypted,verified:true,hosts:$hosts}' >> "$record"
  chmod 600 -- "$record"
  printf 'Exported backup %s of %s host(s) to %s%s, verified after the copy.\n' "$archive" "$(jq length <<< "$files")" "${remote:+$remote:}$path" "$([[ -n "$recipient" ]] && printf ', encrypted to %s' "$recipient")"
  if [[ -z "$recipient" ]]; then
    printf 'Hive: the export is not encrypted and holds product secrets, keys and certificates. Keep it owner-only, or export again with --encrypt AGE_RECIPIENT.\n' >&2
  fi
  printf 'Restore it on a host of this installation with: ./hive.sh backups import --from DIRECTORY%s, then ./hive.sh rehearse --archive %s\n' "$([[ -n "$recipient" ]] && printf ' --identity AGE_IDENTITY_FILE')" "$archive"
)

hive_backups_import() (
  local source=${HIVE_BACKUP_FROM:-} identity=${HIVE_BACKUP_IDENTITY:-} manifest archive host file work sha imported=0
  [[ -n "$source" && -d "$source" && -f "$source/manifest.json" && ! -L "$source/manifest.json" ]] || hive_die 'Use: backups import --from EXPORT_DIRECTORY [--identity AGE_IDENTITY_FILE]; copy an export made over SSH to this machine first'
  manifest=$(jq -ce 'select(.schema==1 and .kind=="hive-backup-export")' "$source/manifest.json") || hive_die "$source/manifest.json is not a Hive backup export"
  [[ $(jq -r .installation <<< "$manifest") == "$HIVE_ID" ]] || hive_die "This export belongs to installation $(jq -r .installation <<< "$manifest"), not $HIVE_ID"
  archive=$(jq -r .archive <<< "$manifest")
  [[ "$archive" =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]{0,95}$ ]] || hive_die 'The export names an invalid archive'
  # One restore point is every host's backup: an export of other hosts cannot become one here.
  jq -e --slurpfile config "$HIVE_CONFIG" '(.hosts|keys) == ($config[0].hosts|keys)' <<< "$manifest" >/dev/null ||
    hive_die "The export holds hosts $(jq -r '.hosts|keys|join(", ")' <<< "$manifest"); this installation has $(jq -r '.hosts|keys|join(", ")' "$HIVE_CONFIG")"
  if jq -e '.encrypted' <<< "$manifest" >/dev/null; then
    [[ -n "$identity" && -f "$identity" && ! -L "$identity" ]] || hive_die 'This export is encrypted: pass --identity AGE_IDENTITY_FILE'
    (( (8#$(stat -c %a "$identity") & 077)==0 )) || hive_die 'The age identity file must be owner-only'
    command -v age >/dev/null || hive_die 'Importing an encrypted export needs the age tool on this machine'
  fi
  work=$(mktemp -d)
  trap 'rm -rf -- "$work"' EXIT
  # Every file is checked before any host is changed.
  while IFS= read -r host; do
    file=$(jq -r --arg host "$host" '.hosts[$host].file' <<< "$manifest")
    [[ "$file" =~ ^[a-z][a-z0-9-]{0,47}\.tar(\.age)?$ && -f "$source/$file" && ! -L "$source/$file" ]] || hive_die "The export lacks the file of host $host"
    sha=$(sha256sum -- "$source/$file" | cut -d ' ' -f1)
    [[ "$sha" == "$(jq -r --arg host "$host" '.hosts[$host].sha256' <<< "$manifest")" ]] || hive_die "The file of host $host does not match the export manifest; nothing was imported"
    if [[ "$file" == *.age ]]; then
      age -d -i "$identity" -o "$work/$host.tar" -- "$source/$file" || hive_die "The file of host $host could not be decrypted with $identity; nothing was imported"
    else
      cp -- "$source/$file" "$work/$host.tar"
    fi
  done < <(jq -r '.hosts|keys[]' "$HIVE_CONFIG")
  while IFS= read -r host; do
    if ! hive_backup_transfer_action "$host" backup-import "$archive" "$work/$host.tar" > /dev/null; then
      ((imported == 0)) || printf 'Hive: backup %s was imported on %s host(s) before host %s refused it; it is restorable only once every host has it. Repeat the same import: hosts that already hold this archive accept their verified copy and the rest are imported.\n' "$archive" "$imported" "$host" >&2
      hive_die "Host $host did not import backup $archive; see above"
    fi
    imported=$((imported + 1))
  done < <(jq -r '.hosts|keys[]' "$HIVE_CONFIG")
  printf 'Imported backup %s on %s host(s). Rehearse it before a restore: ./hive.sh rehearse --archive %s\n' "$archive" "$imported" "$archive"
)

# The copies of scheduled backups that retention.backup.copy.keep keeps at the destination: the
# newest KEEP exports of this installation's scheduled backups (hive-backup-ID-scheduled-*). An
# older one goes only when it is a directory whose manifest names this installation and that
# archive, and only the files the manifest lists and then the emptied directory are removed: an
# export holding anything else stays, with a warning. Other exports and files are never touched.
hive_backup_exports_prune() ( # DESTINATION KEEP
  local destination=$1 keep=$2 checked remote path listing name manifest files count=0 removed=0
  local -a ssh_options=(-o BatchMode=yes -o StrictHostKeyChecking=yes)
  [[ "$keep" =~ ^[1-9][0-9]{0,2}$ ]] || { printf 'Hive: invalid number of copies to keep\n' >&2; exit 1; }
  checked=$(hive_backup_destination "$destination") || exit 1
  remote=${checked%%$'\t'*} path=${checked#*$'\t'}
  # Fixed commands with checked paths and names, over SSH or here alike.
  at() { if [[ -n "$remote" ]]; then ssh "${ssh_options[@]}" -- "$remote" "$1" < /dev/null; else bash -c "$1" < /dev/null; fi; }
  listing=$(at "ls -1A -- '$path'") || { printf 'Hive: the copies in %s could not be listed; none was removed\n' "$destination" >&2; exit 1; }
  while IFS= read -r name; do
    count=$((count + 1)); ((count > keep)) || continue
    manifest=$(at "test -d '$path/$name' && test ! -L '$path/$name' && test -f '$path/$name/manifest.json' && test ! -L '$path/$name/manifest.json' && cat -- '$path/$name/manifest.json'") || {
      printf 'Hive: %s in %s is not an export directory with a manifest; it was kept\n' "$name" "$destination" >&2; continue; }
    files=$(jq -r --arg installation "$HIVE_ID" --arg archive "${name#"hive-backup-$HIVE_ID-"}" --arg directory "$path/$name" '
      select(.schema==1 and .kind=="hive-backup-export" and .installation==$installation and .archive==$archive and (.hosts|type=="object" and length>0)) |
      [.hosts[].file] | select(all(.[]; type=="string" and test("^[a-z][a-z0-9-]{0,47}\\.tar(\\.age)?$"))) |
      map("\u0027"+$directory+"/"+.+"\u0027") | join(" ")' <<< "$manifest" 2>/dev/null) || files=''
    if [[ -z "$files" ]]; then printf 'Hive: %s in %s is not a copy of this installation; it was kept\n' "$name" "$destination" >&2; continue; fi
    if at "rm -f -- $files '$path/$name/manifest.json' && rmdir -- '$path/$name'"; then removed=$((removed + 1))
    else printf 'Hive: %s in %s holds other files and was kept; remove it by hand if it is no longer needed\n' "$name" "$destination" >&2; fi
  done < <(grep -E "^hive-backup-$HIVE_ID-scheduled-[0-9]{14}-[0-9a-f]{8}\$" <<< "$listing" | LC_ALL=C sort -r || true)
  printf 'Kept the newest %s scheduled copies in %s; removed %s older.\n' "$keep" "$destination" "$removed"
)

# backups list: what this controller exported, newest last.
hive_backup_exports_print() {
  local record
  record=$(hive_backup_exports_file)
  [[ -f "$record" ]] || return 0
  printf 'Exported from this machine:\n'
  jq -r '"  \(.archive) to \(.destination) at \(.at)" + (if .encrypted then " (encrypted)" else " (not encrypted)" end)' "$record" 2>/dev/null | tail -n 20
}
