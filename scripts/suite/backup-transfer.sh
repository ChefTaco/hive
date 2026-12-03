#!/usr/bin/env bash
# Off-host copies of backups. backups export ARCHIVE --to DESTINATION [--encrypt RECIPIENT] copies
# one verified backup from every host into a new directory, hive-backup-INSTALLATION-ARCHIVE, in a
# local directory or over SSH (user@host:/path), with a manifest of each file's SHA-256; with
# --encrypt each host's file is encrypted to an age recipient first. backups import --from
# DIRECTORY [--identity FILE] puts such a copy back on every host, where each host checks it
# before it becomes a backup again. Archives hold product secrets, keys and certificates: the files
# are owner-only, and an export without --encrypt says so. See deployment/BACKUPS.md#off-host-copies.
# Beside an Oathweave with the key store (hive_oathweave_key_store) an export is signed by the
# installation's key there, and an import verifies that signature before it reads any file
# (backup-signing.sh, loaded here so that neither works without it); beside an earlier one both
# are what they were before signing. See deployment/BACKUPS.md#signed-exports.
source "$(dirname -- "${BASH_SOURCE[0]}")/backup-signing.sh"

hive_backup_transfer_action() { # HOST ACTION ARCHIVE [STDIN_FILE]
  local sudo=false
  # The host that places Magnus keeps root-owned backups, as the lifecycle writes them there.
  if [[ $(id -u) != 0 ]] && jq -e --arg host "$1" '.hosts[$host].target=="local" and .components.magnus.host==$host' "$HIVE_CONFIG" >/dev/null; then sudo=true; fi
  # HIVE_BACKUP_ACCEPT_COMPOSE: the SHA-256 of each reviewed Compose definition an import may
  # bring that its host has not run, as the refusal prints it; space-separated for several hosts.
  local accept=${HIVE_BACKUP_ACCEPT_COMPOSE:-}
  [[ -z "$accept" || "$accept" =~ ^[a-f0-9]{64}(\ [a-f0-9]{64})*$ ]] || hive_die 'HIVE_BACKUP_ACCEPT_COMPOSE takes the SHA-256 an import refusal printed (several separated by one space)'
  # HIVE_BACKUP_EXPORT_EVIDENCE: what the import's signature check found (hive_backup_signing_import_check),
  # which the host records with the backup.
  HIVE_HOST_LOCAL_SUDO=$sudo HIVE_HOST_ACTION=$2 HIVE_BACKUP_TRANSFER_INPUT=$(jq -nc --arg archive "$3" --arg accept "$accept" --argjson export "${HIVE_BACKUP_EXPORT_EVIDENCE:-null}" \
    '{archive:$archive} + (if $accept=="" then {} else {acceptCompose:($accept|split(" "))} end) + (if $export==null then {} else {export:$export} end)') HIVE_HOST_STDIN_FILE=${4:-} \
    hive_host "$1" "$(cat "$HIVE_ROOT/scripts/suite/backup-transfer-host.sh")"
}

# The controller's record of exports, beside the daily prune's log.
hive_backup_exports_file() { printf '%s/hive/%s/exports.jsonl\n' "${XDG_STATE_HOME:-$HOME/.local/state}" "$HIVE_ID"; }

hive_backup_recipient_valid() { [[ $1 =~ ^age1[0-9a-z]{58}$ || $1 =~ ^ssh-(ed25519|rsa)\ [A-Za-z0-9+/=]{20,}$ ]]; }

# SSH to a backup destination: the controller account's own keys and known hosts, no prompt, and
# bounded waits, so a destination that stops answering fails the copy instead of hanging the run.
hive_backup_ssh_options=(-o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=20 -o ServerAliveInterval=15 -o ServerAliveCountMax=4)
# Paths a fixed remote command may name: plain characters only, never quoted or expanded.
hive_backup_path_pattern='^/[A-Za-z0-9._/-]+$'

# Directories an export never goes into: the system's own trees, and this installation's own
# directories (a copy beside what it protects is lost with it). Both sides are canonical.
hive_backup_destination_unsafe() { # PATH [local]
  local path system directory
  # A remote path names the destination host's files: this machine's symbolic links mean nothing there.
  if [[ "${2:-}" == local ]]; then path=$(realpath -m -- "$1"); else path=$(realpath -m -s -- "$1"); fi
  [[ "$path" != / ]] || return 0
  for system in /proc /sys /dev /run /boot /etc /usr /bin /sbin /lib /lib32 /lib64 /libx32 /var/lib/docker; do
    [[ "$path" != "$system" && "$path" != "$system"/* ]] || return 0
  done
  [[ "${2:-}" == local ]] || return 1
  while IFS= read -r directory; do
    [[ -n "$directory" ]] || continue
    directory=$(realpath -m -- "$directory")
    [[ "$path" != "$directory" && "$path" != "$directory"/* ]] || return 0
  done < <(jq -r '.hosts[]|select(.target=="local")|.directory' "$HIVE_CONFIG")
  return 1
}

# The checked destination of an export: "REMOTE<TAB>PATH" (REMOTE empty for a local directory).
# A local destination must be an existing directory, not a symbolic link, owned by this account
# and writable by no other account (the sticky bit is not enough), outside the system's trees and
# this installation's directories, at a canonical path of plain characters. Over SSH only the
# syntax and the same trees can be checked here; the controller's own SSH keys and known hosts are
# used, with no prompt and no other credential.
hive_backup_destination() { # DESTINATION
  local destination=$1 remote path mode
  if [[ "$destination" =~ ^([a-zA-Z_][a-zA-Z0-9_-]*@[a-zA-Z0-9][a-zA-Z0-9.-]*):(/[A-Za-z0-9._/-]+)$ ]]; then
    remote=${BASH_REMATCH[1]} path=${BASH_REMATCH[2]}
    [[ "/$path/" != *'/../'* && "/$path/" != *'/./'* && "$path" != *//* ]] || { printf 'Hive: the export path must be a plain absolute path, without . or ..\n' >&2; return 1; }
    path=${path%/}; [[ -n "$path" ]] || path=/
    ! hive_backup_destination_unsafe "$path" || { printf 'Hive: %s is a system directory; export to a dedicated backup directory\n' "$path" >&2; return 1; }
    printf '%s\t%s\n' "$remote" "$path"; return 0
  fi
  [[ "$destination" == /* ]] || { printf 'Hive: the export destination is an absolute directory or USER@HOST:/PATH\n' >&2; return 1; }
  [[ ! -L "${destination%/}" ]] || { printf 'Hive: %s is a symbolic link; name the directory it points to\n' "$destination" >&2; return 1; }
  [[ -d "$destination" && -w "$destination" ]] || { printf 'Hive: %s is not a writable directory\n' "$destination" >&2; return 1; }
  path=$(realpath -e -- "$destination") || return 1
  [[ "$path" =~ $hive_backup_path_pattern ]] || { printf 'Hive: %s has characters an export path cannot use; use letters, digits and ._/-\n' "$path" >&2; return 1; }
  ! hive_backup_destination_unsafe "$path" local || { printf 'Hive: %s is a system directory or inside this installation; export to a dedicated backup directory off this installation\n' "$path" >&2; return 1; }
  [[ $(stat -c %u -- "$path") == "$(id -u)" ]] || { printf 'Hive: %s belongs to another account; export into a directory this account owns\n' "$path" >&2; return 1; }
  mode=$(stat -c %a -- "$path")
  (( (8#$mode & 8#002) == 0 )) || { printf 'Hive: %s is writable by every account; export into an owner-only directory there\n' "$path" >&2; return 1; }
  printf '\t%s\n' "$path"
}

hive_backups_export() ( # ARCHIVE
  local archive=${1:-} destination=${HIVE_BACKUP_TO:-} recipient=${HIVE_BACKUP_ENCRYPT:-} work name host file remote='' path files='{}' target stamp record checked expected actual partial names made=false bound signer='' signing status=0
  # active, pending or none (hive_backup_signing_mode): beside an Oathweave without the key store
  # an export is exactly what it was before signing, apart from one line that says so.
  signing=$(hive_backup_signing_mode)
  [[ -n "$archive" && -n "$destination" ]] || hive_die 'Use: backups export ARCHIVE --to DIRECTORY|USER@HOST:/PATH [--encrypt AGE_RECIPIENT]'
  [[ "$archive" =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]{0,95}$ ]] || hive_die 'Archive IDs use letters, digits, dots and hyphens; ./hive.sh backups list shows them'
  if [[ -n "$recipient" ]]; then
    hive_backup_recipient_valid "$recipient" || hive_die '--encrypt takes an age recipient (age1...) or an SSH public key (ssh-ed25519 ...)'
    command -v age >/dev/null || hive_die '--encrypt needs the age tool on this machine (https://age-encryption.org); nothing was exported'
  fi
  name="hive-backup-$HIVE_ID-$archive"
  checked=$(hive_backup_destination "$destination") || hive_die 'Nothing was exported'
  remote=${checked%%$'\t'*} path=${checked#*$'\t'}
  partial=${path%/}/$name.partial path=${path%/}/$name
  [[ "$partial" =~ $hive_backup_path_pattern ]] || hive_die 'The export path is invalid; nothing was exported'
  [[ -n "$remote" || ( ! -e "$path" && ! -L "$path" ) ]] || hive_die "$path already exists; nothing was exported"
  work=$(mktemp -d)
  # The copy is written as NAME.partial and becomes NAME only once it reads back as sent. A failed
  # export removes its partial copy, so it is never taken for a finished one.
  hive_backup_partial_cleanup() {
    [[ "$made" == true ]] || return 0
    if [[ -n "$remote" ]]; then
      ssh "${hive_backup_ssh_options[@]}" -- "$remote" "rm -rf -- '${partial:?}'" < /dev/null || printf 'Hive: remove the partial copy %s on %s by hand\n' "$partial" "$remote" >&2
    else rm -rf -- "${partial:?}"; fi
  }
  trap 'hive_backup_partial_cleanup; rm -rf -- "${work:?}"' EXIT
  while IFS= read -r host; do
    file="$host.tar"
    hive_backup_transfer_action "$host" backup-export "$archive" > "$work/$file" || hive_die "Backup $archive could not be read on host $host; nothing was exported. See above"
    # What the manifest, and so the signature, names of this host's backup itself: the SHA-256 of
    # its state.tar.gz and its release, from the backup's own receipt.
    if [[ "$signing" == pending ]]; then bound='{}'; else
      bound=$(tar -xOf "$work/$file" -- "$archive/receipt.json" 2>/dev/null | jq -ce '{backupSHA256:(.sha256|select(type=="string" and test("^[a-f0-9]{64}$")))} + (if (.release.version|type)=="string" then {release:.release.version} else {} end)' 2>/dev/null) ||
        hive_die "Backup $archive of host $host holds no readable receipt; nothing was exported"
    fi
    if [[ -n "$recipient" ]]; then
      age -r "$recipient" -o "$work/$file.age" -- "$work/$file" || hive_die 'age could not encrypt the export; nothing was exported'
      rm -f -- "${work:?}/${file:?}"; file+=.age
    fi
    files=$(jq -c --arg host "$host" --arg file "$file" --arg sha "$(sha256sum -- "$work/$file" | cut -d ' ' -f1)" --argjson bytes "$(stat -c %s -- "$work/$file")" --argjson bound "$bound" \
      '.[$host]=({file:$file,sha256:$sha,bytes:$bytes}+$bound)' <<< "$files")
  done < <(jq -r '.hosts|keys[]' "$HIVE_CONFIG")
  stamp=$(date -u +%FT%TZ)
  jq -n --arg installation "$HIVE_ID" --arg archive "$archive" --arg at "$stamp" --arg recipient "$recipient" --argjson hosts "$files" \
    --arg release "$(jq -r .release "$HIVE_CONFIG")" \
    '{schema:1,kind:"hive-backup-export",installation:$installation,archive:$archive,exportedAt:$at,installationRelease:$release,
      encrypted:($recipient!=""),recipient:(if $recipient=="" then null else $recipient end),hosts:$hosts}' > "$work/manifest.json"
  # The manifest names the installation, the archive, the time and every file's SHA-256: the
  # installation's key signs it (signature.json). Without a signature nothing is exported, unless
  # this archive is named to go unsigned.
  if [[ "$signing" == none ]]; then
    printf 'Hive: this installation places no Oathweave to sign with; the export is not signed.\n' >&2
  elif [[ "$signing" == pending ]]; then
    printf 'Hive: %s\n' "$(hive_backup_signing_pending_notice)" >&2
  elif [[ "${HIVE_BACKUP_EXPORT_UNSIGNED:-}" == "$archive" ]]; then
    printf 'Hive: exporting backup %s WITHOUT a signature, because HIVE_BACKUP_EXPORT_UNSIGNED names it. An import refuses it unless it is given HIVE_BACKUP_ACCEPT_UNSIGNED=%s.\n' "$archive" "$archive" >&2
  else
    signer=$(hive_backup_signing_sign "$work/manifest.json" "$work/signature.json") || status=$?
    if ((status == 3)); then
      # The release pins an Oathweave with the key store, and the one running has none (not yet
      # upgraded, or the key store shipped under another version): the export goes as before signing.
      rm -f -- "$work/signature.json"; signer=''
      printf 'Hive: the Oathweave running on this installation has no key store, although this release pins one that does; the export is NOT signed. An import by this release refuses it unless it is given HIVE_BACKUP_ACCEPT_UNSIGNED=%s.\n' "$archive" >&2
    elif ((status != 0)); then
      hive_die "The export of $archive could not be signed; nothing was exported. See above. Signing needs Oathweave running on its host. To export without a signature meanwhile: HIVE_BACKUP_EXPORT_UNSIGNED=$archive"
    fi
  fi
  chmod 600 "$work"/*
  names=$(cd -- "$work" && printf "'%s' " *)
  expected=$(cd -- "$work" && sha256sum -- * | LC_ALL=C sort -k2)
  if [[ -n "$remote" ]]; then
    target=$remote
    # The remote commands are fixed apart from the checked paths and file names; every file
    # travels on stdin.
    ssh "${hive_backup_ssh_options[@]}" -- "$target" "umask 077 && test ! -e '$path' && test ! -e '$partial' && mkdir -p -- '${path%/*}' && mkdir -m 700 -- '$partial' && printf '%s\n' '$HIVE_ID' > '$partial/.hive-export-owner'" < /dev/null ||
      hive_die "$partial could not be created on $target (or it or $path exists); nothing was exported"
    made=true
    for file in "$work"/*; do
      ssh "${hive_backup_ssh_options[@]}" -- "$target" "umask 077 && cat > '$partial/${file##*/}'" < "$file" || hive_die "Copying ${file##*/} to $target failed; the partial copy was removed"
    done
    actual=$(ssh "${hive_backup_ssh_options[@]}" -- "$target" "cd -- '$partial' && sha256sum -- $names" < /dev/null | LC_ALL=C sort -k2) || actual=''
  else
    # mkdir fails when the path exists, so nothing another process placed there is written into.
    mkdir -m 700 -- "$partial" || hive_die "$partial could not be created (or it exists); nothing was exported"
    made=true
    # Which installation this partial copy belongs to: only its own stale partial copies are removed later.
    printf '%s\n' "$HIVE_ID" > "$partial/.hive-export-owner"
    for file in "$work"/*; do install -m 600 -- "$file" "$partial/${file##*/}"; done
    actual=$(cd -- "$partial" && sha256sum -- * | LC_ALL=C sort -k2) || actual=''
  fi
  # Verified after the copy: every file is read back where it landed and compared with the copy
  # this controller made, the manifest included.
  [[ -n "$actual" && "$actual" == "$expected" ]] || hive_die "The copy in ${remote:+$remote:}$partial did not read back as written and was removed; check the destination and export again"
  if [[ -n "$remote" ]]; then
    if ! ssh "${hive_backup_ssh_options[@]}" -- "$target" "test ! -e '$path' && rm -f -- '$partial/.hive-export-owner' && mv -T -- '$partial' '$path'" < /dev/null; then
      # SSH can fail after the rename ran. A finished copy that reads back as sent, with no partial
      # left, is this export; anything else is not claimed either way.
      actual=$(ssh "${hive_backup_ssh_options[@]}" -- "$target" "test ! -e '$partial' && cd -- '$path' && sha256sum -- $names" < /dev/null | LC_ALL=C sort -k2) || actual=''
      if [[ -n "$actual" && "$actual" == "$expected" ]]; then
        made=false
        printf 'Hive: SSH reported a failure after the rename, but %s on %s reads back as sent; it is recorded as this export\n' "$path" "$target" >&2
      elif ssh "${hive_backup_ssh_options[@]}" -- "$target" "test -d '$partial'" < /dev/null; then
        hive_die "The verified copy could not be renamed to $path on $target (does it exist?); its partial copy was removed"
      else
        made=false
        hive_die "The rename of $partial to $path on $target has an unknown outcome; check both on $target before relying on either, and export again"
      fi
    fi
  else
    { [[ ! -e "$path" && ! -L "$path" ]] && rm -f -- "$partial/.hive-export-owner" && mv -T --no-clobber -- "$partial" "$path" && [[ ! -e "$partial" ]]; } || hive_die "The verified copy could not be renamed to $path (does it exist?); it was removed"
  fi
  made=false
  # Partial copies of this installation older than a day are what an interrupted export left: no
  # export runs that long, so none is still being written. Each carries its installation's ID in
  # .hive-export-owner, so an installation whose ID starts with this one's keeps its own.
  # Removed by a fixed command; others stay.
  local parent=${path%/*} owner=$HIVE_ID
  if [[ -n "$remote" ]]; then
    ssh "${hive_backup_ssh_options[@]}" -- "$target" "for d in '$parent'/hive-backup-'$owner'-*.partial; do test -d \"\$d\" && test ! -L \"\$d\" && test \"\$(cat -- \"\$d/.hive-export-owner\" 2>/dev/null)\" = '$owner' && test -n \"\$(find \"\$d\" -maxdepth 0 -mmin +1440)\" && rm -rf -- \"\$d\" && printf '%s\\n' \"\$d\"; done; true" < /dev/null > "$work/stale" || printf 'Hive: stale partial copies on %s could not be checked\n' "$target" >&2
  else
    local candidate
    for candidate in "$parent"/hive-backup-"$owner"-*.partial; do
      [[ -d "$candidate" && ! -L "$candidate" && -f "$candidate/.hive-export-owner" && $(cat -- "$candidate/.hive-export-owner") == "$owner" && -n $(find "$candidate" -maxdepth 0 -mmin +1440) ]] || continue
      rm -rf -- "${candidate:?}" && printf '%s\n' "$candidate" >> "$work/stale"
    done
  fi
  if [[ -s "$work/stale" ]]; then printf 'Hive: removed stale partial copies: %s\n' "$(tr '\n' ' ' < "$work/stale")" >&2; fi
  record=$(hive_backup_exports_file)
  install -d -m 700 -- "$(dirname -- "$record")"
  jq -nc --arg archive "$archive" --arg destination "${remote:+$remote:}$path" --arg at "$stamp" --argjson encrypted "$([[ -n "$recipient" ]] && printf true || printf false)" --argjson hosts "$files" \
    --argjson signature "$(if [[ -f "$work/signature.json" ]]; then jq -c '{key,keyVersion,fingerprint}' "$work/signature.json"; else printf null; fi)" \
    --argjson pending "$([[ "$signing" == pending ]] && printf true || printf false)" \
    '{archive:$archive,destination:$destination,at:$at,encrypted:$encrypted,verified:true} + (if $pending then {} else {signed:($signature!=null)} end) + {hosts:$hosts} + (if $signature==null then {} else {signingKey:$signature} end)' >> "$record"
  chmod 600 -- "$record"
  printf 'Exported backup %s of %s host(s) to %s%s, verified after the copy.\n' "$archive" "$(jq length <<< "$files")" "${remote:+$remote:}$path" "$([[ -n "$recipient" ]] && printf ', encrypted to %s' "$recipient")"
  [[ -z "$signer" ]] || printf '%s\n' "$signer"
  if [[ -z "$recipient" ]]; then
    printf 'Hive: the export is not encrypted and holds product secrets, keys and certificates. Keep it owner-only, or export again with --encrypt AGE_RECIPIENT.%s\n' "$([[ -z "$signer" ]] || printf ' The signature shows who made it and that it is unchanged; it hides nothing.')" >&2
  fi
  printf 'Restore it on a host of this installation with: ./hive.sh backups import --from DIRECTORY%s, then ./hive.sh rehearse --archive %s\n' "$([[ -n "$recipient" ]] && printf ' --identity AGE_IDENTITY_FILE')" "$archive"
)

hive_backups_import() (
  local source=${HIVE_BACKUP_FROM:-} identity=${HIVE_BACKUP_IDENTITY:-} manifest archive host file work sha imported=0 evidence
  [[ -n "$source" && -d "$source" && -f "$source/manifest.json" && ! -L "$source/manifest.json" ]] || hive_die 'Use: backups import --from EXPORT_DIRECTORY [--identity AGE_IDENTITY_FILE]; copy an export made over SSH to this machine first'
  work=$(mktemp -d)
  trap 'rm -rf -- "$work"' EXIT
  # The manifest and its signature are read once, into a private copy: what is verified is what
  # is used, also when the export sits where another account can write.
  mkdir "$work/export"
  cp -- "$source/manifest.json" "$work/export/manifest.json"
  # Beside an Oathweave without the key store (hive_backup_signing_mode pending) a signature that
  # came with the export is not read at all.
  if [[ $(hive_backup_signing_mode) != pending ]] && [[ -e "$source/signature.json" || -L "$source/signature.json" ]]; then
    [[ -f "$source/signature.json" && ! -L "$source/signature.json" ]] || hive_die "$source/signature.json is not a signature file; nothing was imported"
    cp -- "$source/signature.json" "$work/export/signature.json"
  fi
  manifest=$(jq -ce 'select(.schema==1 and .kind=="hive-backup-export")' "$work/export/manifest.json") || hive_die "$source/manifest.json is not a Hive backup export"
  [[ $(jq -r .installation <<< "$manifest") == "$HIVE_ID" ]] || hive_die "This export belongs to installation $(jq -r .installation <<< "$manifest"), not $HIVE_ID"
  archive=$(jq -r .archive <<< "$manifest")
  [[ "$archive" =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]{0,95}$ ]] || hive_die 'The export names an invalid archive'
  # One restore point is every host's backup: an export of other hosts cannot become one here.
  jq -e --slurpfile config "$HIVE_CONFIG" '(.hosts|keys) == ($config[0].hosts|keys)' <<< "$manifest" >/dev/null ||
    hive_die "The export holds hosts $(jq -r '.hosts|keys|join(", ")' <<< "$manifest"); this installation has $(jq -r '.hosts|keys|join(", ")' "$HIVE_CONFIG")"
  # Before any file is read: the signature over the manifest, verified with a public key this
  # controller recorded (or one the operator names by fingerprint). An unsigned export is refused
  # unless HIVE_BACKUP_ACCEPT_UNSIGNED names this archive. Beside an Oathweave without the key
  # store nothing is checked or demanded, and the hosts record the import as they always did.
  evidence=$(hive_backup_signing_import_check "$work/export" "$archive" "$source") || exit 1
  # An installation that encrypts its off-host copies takes back encrypted exports only: a plain
  # one at that destination is not a copy it made there. HIVE_BACKUP_ACCEPT_PLAINTEXT set to
  # exactly the archive imports a plain export made on purpose (backups export without --encrypt).
  if jq -e '.retention.backup.copy.encrypt // empty' "$HIVE_CONFIG" >/dev/null 2>&1 && [[ "${HIVE_BACKUP_ACCEPT_PLAINTEXT:-}" != "$archive" ]]; then
    jq -e '.encrypted==true and (.hosts|length>0) and all(.hosts[]; .file|type=="string" and endswith(".tar.age"))' <<< "$manifest" >/dev/null ||
      hive_die "This installation encrypts its backup copies (retention.backup.copy.encrypt), and this export of $archive is not encrypted; nothing was imported. If it is an export you made without --encrypt, repeat the import with HIVE_BACKUP_ACCEPT_PLAINTEXT=$archive"
  fi
  if jq -e '.encrypted' <<< "$manifest" >/dev/null; then
    [[ -n "$identity" && -f "$identity" && ! -L "$identity" ]] || hive_die 'This export is encrypted: pass --identity AGE_IDENTITY_FILE'
    (( (8#$(stat -c %a "$identity") & 077)==0 )) || hive_die 'The age identity file must be owner-only'
    command -v age >/dev/null || hive_die 'Importing an encrypted export needs the age tool on this machine'
  fi
  # Every file is checked before any host is changed. Each is copied first and the copy is what
  # is checked and used, so a file changed at the source after its check is never imported.
  while IFS= read -r host; do
    file=$(jq -r --arg host "$host" '.hosts[$host].file' <<< "$manifest")
    [[ "$file" =~ ^[a-z][a-z0-9-]{0,47}\.tar(\.age)?$ && -f "$source/$file" && ! -L "$source/$file" ]] || hive_die "The export lacks the file of host $host"
    cp -- "$source/$file" "$work/incoming"
    sha=$(sha256sum -- "$work/incoming" | cut -d ' ' -f1)
    [[ "$sha" == "$(jq -r --arg host "$host" '.hosts[$host].sha256' <<< "$manifest")" ]] || hive_die "The file of host $host does not match the export manifest; nothing was imported"
    if [[ "$file" == *.age ]]; then
      age -d -i "$identity" -o "$work/$host.tar" -- "$work/incoming" || hive_die "The file of host $host could not be decrypted with $identity; nothing was imported"
      rm -f -- "$work/incoming"
    else
      mv -T -- "$work/incoming" "$work/$host.tar"
    fi
  done < <(jq -r '.hosts|keys[]' "$HIVE_CONFIG")
  while IFS= read -r host; do
    if ! HIVE_BACKUP_EXPORT_EVIDENCE=$evidence hive_backup_transfer_action "$host" backup-import "$archive" "$work/$host.tar" > /dev/null; then
      ((imported == 0)) || printf 'Hive: backup %s was imported on %s host(s) before host %s refused it; it is restorable only once every host has it. Repeat the same import: hosts that already hold this archive accept their verified copy and the rest are imported.\n' "$archive" "$imported" "$host" >&2
      hive_die "Host $host did not import backup $archive; see above"
    fi
    imported=$((imported + 1))
  done < <(jq -r '.hosts|keys[]' "$HIVE_CONFIG")
  printf 'Imported backup %s on %s host(s). Rehearse it before a restore: ./hive.sh rehearse --archive %s\n' "$archive" "$imported" "$archive"
)

# The copies of scheduled backups that retention.backup.copy.keep keeps at the destination: the
# newest KEEP verified exports of this installation's scheduled backups (hive-backup-ID-scheduled-*).
# A copy counts only when its manifest names this installation and that archive and this
# controller recorded it as verified after the copy (exports.jsonl); anything else there, a broken
# or partial copy included, is neither counted nor removed. An older verified copy goes only by the
# files its manifest lists, its signature and then its emptied directory: one holding anything else stays, with a
# warning. Other exports and files are never touched.
hive_backup_exports_prune() ( # DESTINATION KEEP
  local destination=$1 keep=$2 checked remote path listing name manifest count=0 removed=0 record verified
  local -a files
  [[ "$keep" =~ ^[1-9][0-9]{0,2}$ ]] || { printf 'Hive: invalid number of copies to keep\n' >&2; exit 1; }
  checked=$(hive_backup_destination "$destination") || exit 1
  remote=${checked%%$'\t'*} path=${checked#*$'\t'}
  [[ "$path" =~ $hive_backup_path_pattern ]] || exit 1
  record=$(hive_backup_exports_file)
  verified='[]'
  if [[ -f "$record" && ! -L "$record" ]]; then
    verified=$(jq -sc --arg prefix "${remote:+$remote:}$path/" '[.[]|select(.verified==true and (.destination|type=="string") and (.destination|startswith($prefix)))|.destination[($prefix|length):]]' "$record" 2>/dev/null) || verified='[]'
  fi
  # Fixed operations on checked paths and names: argument arrays here, fixed commands over SSH.
  hive_backup_copies_list() {
    if [[ -n "$remote" ]]; then ssh "${hive_backup_ssh_options[@]}" -- "$remote" "ls -1A -- '$path'" < /dev/null; else ls -1A -- "$path"; fi
  }
  hive_backup_copy_manifest() { # NAME
    if [[ -n "$remote" ]]; then
      ssh "${hive_backup_ssh_options[@]}" -- "$remote" "test -d '$path/$1' && test ! -L '$path/$1' && test -f '$path/$1/manifest.json' && test ! -L '$path/$1/manifest.json' && cat -- '$path/$1/manifest.json'" < /dev/null
    else
      [[ -d "$path/$1" && ! -L "$path/$1" && -f "$path/$1/manifest.json" && ! -L "$path/$1/manifest.json" ]] && cat -- "$path/$1/manifest.json"
    fi
  }
  hive_backup_copy_remove() { # NAME FILE...
    local directory="${path:?}/${1:?}" file quoted=''
    local -a targets=()
    shift
    for file in "$@" manifest.json signature.json; do targets+=("$directory/$file"); quoted+=" '$directory/$file'"; done
    if [[ -n "$remote" ]]; then ssh "${hive_backup_ssh_options[@]}" -- "$remote" "rm -f --$quoted && rmdir -- '$directory'" < /dev/null
    else rm -f -- "${targets[@]}" && rmdir -- "$directory"; fi
  }
  listing=$(hive_backup_copies_list) || { printf 'Hive: the copies in %s could not be listed; none was removed\n' "$destination" >&2; exit 1; }
  while IFS= read -r name; do
    manifest=$(hive_backup_copy_manifest "$name") || { printf 'Hive: %s in %s is not an export directory with a manifest; it is not counted and was kept\n' "$name" "$destination" >&2; continue; }
    mapfile -t files < <(jq -r --arg installation "$HIVE_ID" --arg archive "${name#"hive-backup-$HIVE_ID-"}" '
      select(.schema==1 and .kind=="hive-backup-export" and .installation==$installation and .archive==$archive and (.hosts|type=="object" and length>0)) |
      [.hosts[].file] | select(all(.[]; type=="string" and test("^[a-z][a-z0-9-]{0,47}\\.tar(\\.age)?$"))) | .[]' <<< "$manifest" 2>/dev/null)
    if ((${#files[@]} == 0)); then printf 'Hive: %s in %s is not a copy of this installation; it is not counted and was kept\n' "$name" "$destination" >&2; continue; fi
    if ! jq -e --arg name "$name" 'index($name)!=null' <<< "$verified" >/dev/null; then
      printf 'Hive: %s in %s was not recorded as verified by this controller; it is not counted and was kept\n' "$name" "$destination" >&2; continue
    fi
    count=$((count + 1)); ((count > keep)) || continue
    if hive_backup_copy_remove "$name" "${files[@]}"; then removed=$((removed + 1))
    else printf 'Hive: %s in %s holds other files and was kept; remove it by hand if it is no longer needed\n' "$name" "$destination" >&2; fi
  done < <(grep -E "^hive-backup-$HIVE_ID-scheduled-[0-9]{14}-[0-9a-f]{8}\$" <<< "$listing" | LC_ALL=C sort -r || true)
  printf 'Kept the newest %s verified scheduled copies in %s; removed %s older.\n' "$keep" "$destination" "$removed"
)

# backups list: what this controller exported, newest last.
hive_backup_exports_print() {
  local record
  record=$(hive_backup_exports_file)
  [[ -f "$record" ]] || return 0
  printf 'Exported from this machine:\n'
  jq -r '"  \(.archive) to \(.destination) at \(.at)" + (if .encrypted then " (encrypted" else " (not encrypted" end) + (if .signed==true then ", signed by key version \(.signingKey.keyVersion))" elif .signed==false then ", not signed)" else ")" end)' "$record" 2>/dev/null | tail -n 20
}
