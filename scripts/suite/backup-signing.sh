#!/usr/bin/env bash
# Signed backup exports. An export's manifest.json lists every file's SHA-256, the installation,
# the archive and the time; backups export has Oathweave's key store sign that manifest
# (signature.json beside it), and backups import, rehearse and restore verify the signature with
# openssl against public keys this controller recorded itself, so they need no running Oathweave.
#
# What signs: a named Ed25519 key in Oathweave's key store on the Oathweave host, used through its
# CLI in the container (backup-signing-host.sh). Its private key is sealed in Oathweave's database;
# what opens it stays on that host outside every backup (DIRECTORY/keystore/).
# What is trusted: the controller's own record, backup-signing-keys.json beside exports.jsonl,
# outside every archive: each public key it saw its own Oathweave sign with, by fingerprint, with
# the time it was first seen. A key that arrives inside an export is never trusted for that
# reason. A controller without a record (a new machine) takes the fingerprint from the operator:
# HIVE_BACKUP_TRUST_SIGNER=FINGERPRINT.
# Overrides, in the style of HIVE_BACKUP_ACCEPT_COMPOSE: HIVE_BACKUP_ACCEPT_UNSIGNED=ARCHIVE imports
# an export without a signature (one made before exports were signed) and says what it trusts;
# HIVE_BACKUP_EXPORT_UNSIGNED=ARCHIVE exports without one when Oathweave cannot sign.
# When: only beside an Oathweave that has the key store (hive_oathweave_key_store in controller.sh,
# read from the signed release). Below that, hive_backup_signing_mode answers "pending" and every
# backup command behaves exactly as before signing existed.
# See deployment/BACKUPS.md#signed-exports.

hive_backup_signing_format='oathweave-key-store-signature/v1'
hive_backup_signing_context='hive-backup-export-manifest/v1'
hive_backup_signing_name_pattern='^[a-z][a-z0-9-]{0,62}[a-z0-9]$'

# The host whose Oathweave holds the signing key; empty when this installation places none.
hive_backup_signing_host() { jq -r '.components.oathweave.host // empty' "$HIVE_CONFIG"; }

# Whether this run signs exports and checks signatures:
#   active   the installation places Oathweave and the release pins one with the key store
#   pending  it places Oathweave, but the release pins one without the key store (or there is no
#            release to read): nothing is signed, demanded or checked, as before signing existed
#   none     the installation places no Oathweave, so it has nothing to sign with
hive_backup_signing_mode() {
  if [[ -z $(hive_backup_signing_host) ]]; then printf 'none\n'
  elif hive_oathweave_key_store; then printf 'active\n'
  else printf 'pending\n'; fi
}

# The one sentence for a run that does not sign yet.
hive_backup_signing_pending_notice() {
  local pinned=''
  if [[ -n "${HIVE_MANIFEST:-}" && -f "$HIVE_MANIFEST" ]]; then pinned=$(jq -r '.components.oathweave.version // empty' "$HIVE_MANIFEST" 2>/dev/null) || pinned=''; fi
  printf 'Backups are not signed until the suite pins an Oathweave with the key store (2.10.0 or later); %s.' \
    "$(if [[ -n "$pinned" ]]; then printf 'this release pins Oathweave %s' "$pinned"; else printf 'this run read no signed release'; fi)"
}

# hive-backup-INSTALLATION, or HIVE_BACKUP_SIGNING_KEY for another name (after the first was disabled).
hive_backup_signing_key_name() {
  local name=${HIVE_BACKUP_SIGNING_KEY:-hive-backup-$HIVE_ID}
  [[ "$name" =~ $hive_backup_signing_name_pattern ]] || hive_die "The backup signing key name $name is not valid (lowercase letters, digits and hyphens, 2 to 64 characters); set HIVE_BACKUP_SIGNING_KEY"
  printf '%s\n' "$name"
}

hive_backup_signing_state_file() { printf '%s/hive/%s/backup-signing-keys.json\n' "${XDG_STATE_HOME:-$HOME/.local/state}" "$HIVE_ID"; }

# The record as JSON; an empty one when there is none yet. A file that is not this record stops
# the command: an unreadable record is never taken for "no key".
hive_backup_signing_state() {
  local file
  file=$(hive_backup_signing_state_file)
  if [[ ! -e "$file" && ! -L "$file" ]]; then jq -nc --arg id "$HIVE_ID" '{schema:1,installation:$id,keys:[]}'; return 0; fi
  [[ -f "$file" && ! -L "$file" ]] || hive_die "$file must be a regular file"
  jq -ce --arg id "$HIVE_ID" 'select(.schema==1 and .installation==$id and (.keys|type=="array") and
      all(.keys[]; (.fingerprint|type=="string" and test("^[a-f0-9]{64}$")) and (.publicKeyPem|type=="string") and (.status=="trusted" or .status=="distrusted")))' "$file" 2>/dev/null ||
    hive_die "$file is not this installation's record of trusted backup signing keys; restore it from your own copy, or move it away and name the signer with HIVE_BACKUP_TRUST_SIGNER"
}

# SHA-256 of a public key's SubjectPublicKeyInfo (DER): the fingerprint Oathweave reports.
hive_backup_signing_fingerprint() { # PEM_FILE
  local der
  der=$(mktemp) || return 1
  if ! openssl pkey -pubin -in "$1" -outform DER -out "$der" 2>/dev/null; then rm -f -- "$der"; return 1; fi
  sha256sum -- "$der" | cut -d ' ' -f1
  rm -f -- "$der"
}

# The exact bytes a signature covers: the key's name, the context and the manifest's SHA-256.
hive_backup_signing_message() { # KEY_NAME MANIFEST_SHA256
  printf '%s\nkey:%s\ncontext:%s\nsha256:%s\n' "$hive_backup_signing_format" "$1" "$hive_backup_signing_context" "$2"
}

# True when SIGNATURE_BASE64 is KEY_NAME's Ed25519 signature of MANIFEST_SHA256 under PEM_FILE.
hive_backup_signing_valid() ( # PEM_FILE KEY_NAME MANIFEST_SHA256 SIGNATURE_BASE64
  local work
  work=$(mktemp -d) || exit 1
  trap 'rm -rf -- "$work"' EXIT
  [[ "$4" =~ ^[A-Za-z0-9+/]{86}==$ ]] || exit 1
  openssl pkey -pubin -in "$1" -noout -text 2>/dev/null | head -n 1 | grep -qi 'ED25519' || exit 1
  hive_backup_signing_message "$2" "$3" > "$work/message"
  printf '%s' "$4" | base64 -d > "$work/signature" 2>/dev/null || exit 1
  openssl pkeyutl -verify -pubin -inkey "$1" -rawin -in "$work/message" -sigfile "$work/signature" >/dev/null 2>&1
)

# Adds one public key to the record, under a lock, written whole and renamed. ENTRY is the key as
# JSON (fingerprint, name, version, publicKeyPem, source and an optional note).
hive_backup_signing_record() ( # ENTRY_JSON
  local file directory state next
  file=$(hive_backup_signing_state_file); directory=$(dirname -- "$file")
  install -d -m 700 -- "$directory" || hive_die "$directory could not be created"
  [[ ! -L "$directory/backup-signing-keys.lock" ]] || hive_die 'Unsafe lock beside the trusted signing keys'
  exec 8>"$directory/backup-signing-keys.lock"
  flock 8 || hive_die 'The record of trusted signing keys is locked'
  state=$(hive_backup_signing_state) || exit 1
  next=$(jq -c --argjson entry "$1" --arg at "$(date -u +%FT%TZ)" '
    if any(.keys[]; .fingerprint==$entry.fingerprint) then .
    else .keys += [{fingerprint:$entry.fingerprint,name:$entry.name,version:$entry.version,algorithm:"Ed25519",publicKeyPem:$entry.publicKeyPem,
      firstSeen:$at,source:$entry.source,status:"trusted"} + (if $entry.note then {note:$entry.note} else {} end)] end' <<< "$state") || hive_die 'The trusted signing key could not be recorded'
  ( umask 077; jq . <<< "$next" > "$file.tmp" ) || hive_die "$file could not be written"
  chmod 600 -- "$file.tmp" && mv -T -- "$file.tmp" "$file" || hive_die "$file could not be written"
)

hive_backup_signing_action() { # ACTION INPUT_JSON [HOST]
  local host=${3:-} sudo=false
  [[ -n "$host" ]] || host=$(hive_backup_signing_host)
  [[ -n "$host" ]] || hive_die 'This installation places no Oathweave, which holds the backup signing key'
  # The same account as the backup actions on this host, so backups and the key file share an owner.
  if [[ $(id -u) != 0 ]] && jq -e --arg host "$host" '.hosts[$host].target=="local" and .components.magnus.host==$host' "$HIVE_CONFIG" >/dev/null; then sudo=true; fi
  HIVE_HOST_LOCAL_SUDO=$sudo HIVE_HOST_ACTION=$1 HIVE_BACKUP_TRANSFER_INPUT=$2 HIVE_HOST_STDIN_FILE='' \
    hive_host "$host" "$(cat "$HIVE_ROOT/scripts/suite/backup-signing-host.sh")"
}

# One public key Oathweave answered with: checked (the fingerprint is computed here from the key
# itself, never taken as reported) and recorded when new. Prints the fingerprint.
hive_backup_signing_take() ( # KEY_JSON{name,version,fingerprint,publicKeyPem} SOURCE [NOTE]
  local work fingerprint status state
  work=$(mktemp -d) || exit 1
  trap 'rm -rf -- "$work"' EXIT
  jq -e --arg pattern "$hive_backup_signing_name_pattern" '(.name|type=="string" and test($pattern)) and (.version|type=="number" and .>=1 and floor==.) and
    (.fingerprint|type=="string" and test("^[a-f0-9]{64}$")) and (.publicKeyPem|type=="string" and length<600 and startswith("-----BEGIN PUBLIC KEY-----"))' <<< "$1" >/dev/null ||
    hive_die 'Oathweave answered with a key this controller cannot read; nothing was recorded'
  jq -r .publicKeyPem <<< "$1" > "$work/key.pem"
  fingerprint=$(hive_backup_signing_fingerprint "$work/key.pem") || hive_die 'Oathweave answered with an invalid public key; nothing was recorded'
  [[ "$fingerprint" == "$(jq -r .fingerprint <<< "$1")" ]] || hive_die 'The public key Oathweave answered with does not have the fingerprint it reported; nothing was recorded'
  state=$(hive_backup_signing_state) || exit 1
  status=$(jq -r --arg fingerprint "$fingerprint" '[.keys[]|select(.fingerprint==$fingerprint)|.status][0] // "new"' <<< "$state")
  [[ "$status" != distrusted ]] || hive_die "Oathweave signs with a key this installation distrusted ($fingerprint). Rotate it: ./hive.sh backups signing rotate"
  if [[ "$status" == new ]]; then
    hive_backup_signing_record "$(jq -c --arg source "$2" --arg note "${3:-}" '{fingerprint,name,version,publicKeyPem,source:$source} + (if $note=="" then {} else {note:$note} end)' <<< "$1")" || exit 1
    printf 'Hive: now trusting backup signing key %s version %s, fingerprint %s (%s). Recorded in %s. Keep this fingerprint with your own records: a new controller machine needs it to verify an export.\n' \
      "$(jq -r .name <<< "$1")" "$(jq -r .version <<< "$1")" "$fingerprint" "$2" "$(hive_backup_signing_state_file)" >&2
  fi
  printf '%s\n' "$fingerprint"
)

hive_backup_signing_host_notices() { # HOST_ANSWER_JSON
  if jq -e '.kekGenerated==true' <<< "$1" >/dev/null; then
    printf 'Hive: created the key-encryption key of the backup signing key on host %s: %s. It is not part of any backup, on purpose; without it a restored signing key cannot be opened and the next export rotates to a new one.\n' \
      "$(jq -r .host <<< "$1")" "$(jq -r .kekFile <<< "$1")" >&2
  fi
}

# Has Oathweave sign MANIFEST_FILE and writes SIGNATURE_FILE (signature.json of the export). The
# signature is verified here before it is written, and its public key is recorded when new.
hive_backup_signing_sign() ( # MANIFEST_FILE SIGNATURE_FILE
  local manifest=$1 output=$2 name sha answer result work fingerprint source note=''
  name=$(hive_backup_signing_key_name) || exit 1
  sha=$(sha256sum -- "$manifest" | cut -d ' ' -f1)
  answer=$(hive_backup_signing_action backup-signing-sign "$(jq -nc --arg key "$name" --arg context "$hive_backup_signing_context" --arg digest "$sha" '{signing:{key:$key,context:$context,digest:$digest}}')" | tail -n 1) ||
    { printf 'Hive: Oathweave did not sign the export; see above\n' >&2; exit 1; }
  jq -e 'type=="object" and (.result|type=="object")' <<< "$answer" >/dev/null 2>&1 || { printf 'Hive: the signing answer could not be read\n' >&2; exit 1; }
  # The running Oathweave has no key store at all, whatever the release says of it: status 3, and
  # the export goes unsigned as before signing existed. Every other failure stops the export.
  if jq -e '.result.error.code=="NO_KEY_STORE"' <<< "$answer" >/dev/null; then exit 3; fi
  hive_backup_signing_host_notices "$answer"
  if jq -e '.result.error' <<< "$answer" >/dev/null; then
    printf 'Hive: Oathweave refused to sign with key %s: %s (%s)\n' "$name" "$(jq -r '.result.error.message' <<< "$answer")" "$(jq -r '.result.error.code' <<< "$answer")" >&2
    if jq -e '.result.error.code=="KEY_DISABLED"' <<< "$answer" >/dev/null; then
      printf 'Hive: a disabled key stays disabled. Choose another key name for this installation with HIVE_BACKUP_SIGNING_KEY=NAME on every export.\n' >&2
    fi
    exit 1
  fi
  result=$(jq -ce '.result.signature' <<< "$answer") || { printf 'Hive: the signing answer holds no signature\n' >&2; exit 1; }
  jq -e --arg name "$name" --arg context "$hive_backup_signing_context" --arg format "$hive_backup_signing_format" --arg sha "$sha" \
    '.name==$name and .context==$context and .format==$format and .digestSha256==$sha and .algorithm=="Ed25519" and (.signature|type=="string")' <<< "$result" >/dev/null ||
    { printf 'Hive: Oathweave signed something other than this manifest; nothing was exported\n' >&2; exit 1; }
  if jq -e '.rotated==true' <<< "$result" >/dev/null; then
    source=rotated; note=$(jq -r '.rotationReason // "rotated"' <<< "$result")
    printf 'Hive: THE BACKUP SIGNING KEY WAS ROTATED. Oathweave could not open the private key of %s with the key file on host %s (%s), as after a restore onto a host without the original keystore/ directory, so it made version %s. Exports signed by earlier versions still verify with the public keys this controller recorded.\n' \
      "$name" "$(jq -r .host <<< "$answer")" "$note" "$(jq -r .version <<< "$result")" >&2
  elif jq -e '.created==true' <<< "$result" >/dev/null; then source=created
  else source=signed; fi
  # Verified before the key is recorded or anything is written: a key is trusted only for a
  # signature it really made.
  work=$(mktemp -d) || exit 1
  trap 'rm -rf -- "$work"' EXIT
  jq -r '.publicKeyPem // empty' <<< "$result" > "$work/key.pem"
  hive_backup_signing_valid "$work/key.pem" "$name" "$sha" "$(jq -r .signature <<< "$result")" ||
    { printf 'Hive: the signature Oathweave returned does not verify against its own public key; nothing was exported\n' >&2; exit 1; }
  fingerprint=$(hive_backup_signing_take "$result" "$source" "$note") || exit 1
  jq -n --argjson result "$result" --arg fingerprint "$fingerprint" --arg sha "$sha" \
    '{schema:1,kind:"hive-backup-export-signature",algorithm:"Ed25519",format:$result.format,context:$result.context,key:$result.name,keyVersion:$result.version,
      fingerprint:$fingerprint,publicKeyPem:$result.publicKeyPem,manifestSHA256:$sha,signature:$result.signature,signedAt:$result.signedAt}' > "$output" ||
    { printf 'Hive: the signature could not be written\n' >&2; exit 1; }
  printf 'Signed by backup signing key %s version %s, fingerprint %s.\n' "$name" "$(jq -r .version <<< "$result")" "$fingerprint"
)

# Verifies SIGNATURE_JSON (the text of a signature.json) over the manifest in MANIFEST_FILE with a
# public key this controller trusts, and prints the evidence an import records. The public key
# inside the signature is used only when the operator named its fingerprint
# (HIVE_BACKUP_TRUST_SIGNER); it is then recorded. Refusals say what to run. REFUSAL is what did
# not happen ("nothing was imported") and RETRY the command to repeat, for the messages.
hive_backup_signing_verify() ( # SIGNATURE_JSON MANIFEST_FILE ARCHIVE [REFUSAL] [RETRY]
  local signature=$1 manifest=$2 archive=$3 refusal=${4:-nothing was imported} retry=${5:-the same command} sha fingerprint name state entry work supplied=${HIVE_BACKUP_TRUST_SIGNER:-} embedded
  work=$(mktemp -d) || exit 1
  trap 'rm -rf -- "$work"' EXIT
  jq -e --arg pattern "$hive_backup_signing_name_pattern" --arg format "$hive_backup_signing_format" --arg context "$hive_backup_signing_context" '
    type=="object" and .schema==1 and .kind=="hive-backup-export-signature" and .algorithm=="Ed25519" and .format==$format and .context==$context and
    (.key|type=="string" and test($pattern)) and (.keyVersion|type=="number") and (.fingerprint|type=="string" and test("^[a-f0-9]{64}$")) and
    (.manifestSHA256|type=="string" and test("^[a-f0-9]{64}$")) and (.signature|type=="string" and test("^[A-Za-z0-9+/]{86}==$")) and
    (.publicKeyPem|type=="string" and length<600)' <<< "$signature" >/dev/null 2>&1 || hive_die "The signature of this export of $archive is not one this controller can read; $refusal"
  [[ -z "$supplied" || "$supplied" =~ ^[a-f0-9]{64}$ ]] || hive_die 'HIVE_BACKUP_TRUST_SIGNER takes the 64-character fingerprint of the signing key, as ./hive.sh backups signing status prints it where the export was made'
  sha=$(sha256sum -- "$manifest" | cut -d ' ' -f1)
  fingerprint=$(jq -r .fingerprint <<< "$signature"); name=$(jq -r .key <<< "$signature")
  [[ "$sha" == "$(jq -r .manifestSHA256 <<< "$signature")" ]] || hive_die "The manifest of this export of $archive was changed after it was signed (its SHA-256 is not the signed one); $refusal"
  state=$(hive_backup_signing_state) || exit 1
  entry=$(jq -c --arg fingerprint "$fingerprint" '[.keys[]|select(.fingerprint==$fingerprint)][0] // null' <<< "$state")
  if [[ "$entry" != null ]]; then
    [[ $(jq -r .status <<< "$entry") == trusted ]] ||
      hive_die "This export of $archive is signed by key $name with fingerprint $fingerprint, which this installation distrusted on $(jq -r '.distrustedAt // "an earlier day"' <<< "$entry"); $refusal"
    jq -r .publicKeyPem <<< "$entry" > "$work/key.pem"
    # The record itself must still be the key it names.
    [[ $(hive_backup_signing_fingerprint "$work/key.pem") == "$fingerprint" ]] || hive_die "$(hive_backup_signing_state_file) holds a public key that does not have its recorded fingerprint; restore the file from your own copy"
  else
    jq -r .publicKeyPem <<< "$signature" > "$work/key.pem"
    embedded=$(hive_backup_signing_fingerprint "$work/key.pem") || embedded=''
    if [[ -z "$supplied" || "$supplied" != "$fingerprint" || "$embedded" != "$fingerprint" ]]; then
      hive_die "This export of $archive is signed by key $name version $(jq -r .keyVersion <<< "$signature") with fingerprint $fingerprint, and this controller has no record of that key ($(hive_backup_signing_state_file) holds $(jq '.keys|length' <<< "$state")); $refusal. A key that comes with an export proves nothing: whoever changed an export can sign it again. Compare the fingerprint with the one this installation printed when it created or rotated its backup signing key (your own record, or ./hive.sh backups signing status on the machine that made the export). If it is the same, run: HIVE_BACKUP_TRUST_SIGNER=$fingerprint $retry"
    fi
  fi
  hive_backup_signing_valid "$work/key.pem" "$name" "$sha" "$(jq -r .signature <<< "$signature")" ||
    hive_die "The signature of this export of $archive does not verify with key $name ($fingerprint): the export was changed after it was signed, or was not signed by that key; $refusal"
  if [[ "$entry" == null ]]; then
    hive_backup_signing_record "$(jq -c '{fingerprint,name:.key,version:.keyVersion,publicKeyPem,source:"operator"}' <<< "$signature")" || exit 1
    printf 'Hive: now trusting backup signing key %s version %s, fingerprint %s, as named with HIVE_BACKUP_TRUST_SIGNER. Recorded in %s.\n' "$name" "$(jq -r .keyVersion <<< "$signature")" "$fingerprint" "$(hive_backup_signing_state_file)" >&2
    entry=$(jq -nc --arg at "$(date -u +%FT%TZ)" '{firstSeen:$at,source:"operator"}')
  fi
  jq -nc --arg manifest "$(base64 -w0 -- "$manifest")" --argjson signature "$signature" --argjson entry "$entry" --arg at "$(date -u +%FT%TZ)" \
    '{status:"verified",verifiedAt:$at,manifest:$manifest,signature:$signature,trustedSince:$entry.firstSeen,trustSource:$entry.source}'
)

# The signature step of backups import, before any file is read: prints the evidence each host
# records with the backup, or stops. EXPORT_DIRECTORY holds manifest.json and, when signed,
# signature.json; SOURCE is the export as the operator named it, for the command a refusal prints.
hive_backup_signing_import_check() ( # EXPORT_DIRECTORY ARCHIVE [SOURCE]
  local source=$1 archive=$2 file="$1/signature.json" signature evidence manifest retry
  # Beside an Oathweave without the key store an import is what it was before signing: no
  # signature is demanded, and one that came with the export is not read.
  if [[ $(hive_backup_signing_mode) == pending ]]; then
    if [[ -n "${3:-}" ]] && [[ -e "$3/signature.json" || -L "$3/signature.json" ]]; then
      printf 'Hive: this export carries a signature, which is not checked. %s\n' "$(hive_backup_signing_pending_notice)" >&2
    fi
    printf 'null\n'; exit 0
  fi
  retry="./hive.sh backups import --from ${3:-EXPORT_DIRECTORY}${HIVE_BACKUP_IDENTITY:+ --identity $HIVE_BACKUP_IDENTITY} --config ${HIVE_OPERATOR_CONFIG:-$HIVE_CONFIG}"
  manifest=$(jq -c . "$source/manifest.json")
  if [[ -e "$file" || -L "$file" ]]; then
    [[ -f "$file" && ! -L "$file" && $(stat -c %s -- "$file") -le 8192 ]] || hive_die "$file is not a signature file; nothing was imported"
    signature=$(jq -c . "$file" 2>/dev/null) || hive_die "$file is not a signature file; nothing was imported"
    evidence=$(hive_backup_signing_verify "$signature" "$source/manifest.json" "$archive" 'nothing was imported' "$retry") || exit 1
    printf 'Hive: signature verified. Backup %s of installation %s, exported %s%s, signed by key %s version %s (fingerprint %s, trusted by this controller since %s).\n' \
      "$archive" "$(jq -r .installation <<< "$manifest")" "$(jq -r .exportedAt <<< "$manifest")" \
      "$(jq -r '[.hosts[]|.release // empty]|unique|if length>0 then " from release " + join(", ") else "" end' <<< "$manifest")" \
      "$(jq -r .signature.key <<< "$evidence")" "$(jq -r .signature.keyVersion <<< "$evidence")" "$(jq -r .signature.fingerprint <<< "$evidence")" "$(jq -r .trustedSince <<< "$evidence")" >&2
    printf '%s\n' "$evidence"; exit 0
  fi
  if [[ "${HIVE_BACKUP_ACCEPT_UNSIGNED:-}" == "$archive" ]]; then
    printf 'Hive: importing backup %s WITHOUT a signature, because HIVE_BACKUP_ACCEPT_UNSIGNED names it. Nothing shows who wrote these files or that they are unchanged. Trusted as they are: manifest.json SHA-256 %s; %s.\n' \
      "$archive" "$(sha256sum -- "$source/manifest.json" | cut -d ' ' -f1)" "$(jq -r '[.hosts|to_entries[]|"host \(.key) \(.value.file) SHA-256 \(.value.sha256)"]|join("; ")' <<< "$manifest")" >&2
    jq -nc --arg manifest "$(base64 -w0 -- "$source/manifest.json")" --arg at "$(date -u +%FT%TZ)" '{status:"unsigned",acceptedAt:$at,acceptedWith:"HIVE_BACKUP_ACCEPT_UNSIGNED",manifest:$manifest}'
    exit 0
  fi
  if [[ -z $(hive_backup_signing_host) ]]; then
    printf 'Hive: this export is not signed, and this installation places no Oathweave to sign with; it is imported as before, on its checksums alone.\n' >&2
    jq -nc --arg at "$(date -u +%FT%TZ)" '{status:"unsigned",acceptedAt:$at,acceptedWith:"no signing key in this installation"}'
    exit 0
  fi
  hive_die "This export of $archive is not signed (it has no signature.json); nothing was imported. Exports made by this release are signed, and this controller $(hive_backup_signing_state | jq -r 'if (.keys|length)>0 then "has recorded \(.keys|length) signing key(s) of this installation" else "has no signing key recorded yet" end'). An export without a signature can be changed by whoever can write where it is kept. If it is one you made before exports were signed, or with HIVE_BACKUP_EXPORT_UNSIGNED, and you trust where it was kept, run: HIVE_BACKUP_ACCEPT_UNSIGNED=$archive $retry"
)

# Before a rehearsal or restore of ARCHIVE: a backup that came in through backups import is checked
# again against what the import recorded, with the keys trusted now. A backup made on its host
# never left it and has nothing to check. Needs no Oathweave.
hive_backup_signing_restore_check() ( # ARCHIVE
  local archive=$1 host answer export work manifest signature
  [[ "$archive" =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]{0,95}$ ]] || exit 0
  # Beside an Oathweave without the key store a rehearsal or restore is what it was before signing.
  [[ $(hive_backup_signing_mode) != pending ]] || exit 0
  work=$(mktemp -d) || exit 1
  trap 'rm -rf -- "$work"' EXIT
  while IFS= read -r host; do
    answer=$(hive_backup_signing_action backup-signing-evidence "$(jq -nc --arg archive "$archive" '{archive:$archive}')" "$host" | tail -n 1) ||
      hive_die "Host $host could not say where backup $archive came from; it is not rehearsed or restored"
    jq -e 'type=="object" and (.imported|type=="boolean")' <<< "$answer" >/dev/null 2>&1 || hive_die "Host $host could not say where backup $archive came from; it is not rehearsed or restored"
    # Made on this host (or absent, which the restore's own archive check reports): nothing to verify.
    jq -e '.imported==true' <<< "$answer" >/dev/null || continue
    ! jq -e '.changed==true' <<< "$answer" >/dev/null ||
      hive_die "Backup $archive on host $host is not the one that was imported there under that name: its state.tar.gz has another SHA-256 ($(jq -r .sha256 <<< "$answer")). It is not rehearsed or restored; remove it and import the export again"
    export=$(jq -c '.export // null' <<< "$answer")
    case "$(jq -r '.status // "none"' <<< "$export")" in
      verified)
        jq -r .manifest <<< "$export" | base64 -d > "$work/manifest.json" 2>/dev/null || hive_die "Host $host holds an unreadable import record for backup $archive"
        manifest=$(jq -c . "$work/manifest.json" 2>/dev/null) || hive_die "Host $host holds an unreadable import record for backup $archive"
        signature=$(jq -c '.signature' <<< "$export")
        hive_backup_signing_verify "$signature" "$work/manifest.json" "$archive" 'nothing was rehearsed or restored' 'the same rehearse or restore command' > /dev/null ||
          hive_die "Backup $archive on host $host was imported from a signed export whose signature does not verify with the keys this controller trusts; it is not rehearsed or restored. See above"
        jq -e --arg id "$HIVE_ID" --arg archive "$archive" --arg host "$host" --arg sha "$(jq -r .sha256 <<< "$answer")" \
          '.installation==$id and .archive==$archive and .hosts[$host].backupSHA256==$sha' <<< "$manifest" >/dev/null ||
          hive_die "Backup $archive on host $host is not the one its signed export names (installation, archive or the SHA-256 of state.tar.gz differs); it is not rehearsed or restored"
        printf 'Hive: backup %s on host %s matches its signed export of %s (key %s, fingerprint %s).\n' "$archive" "$host" "$(jq -r .exportedAt <<< "$manifest")" "$(jq -r .key <<< "$signature")" "$(jq -r .fingerprint <<< "$signature")" >&2
        ;;
      unsigned)
        printf 'Hive: backup %s on host %s was imported without a signature on %s (%s). Nothing shows that it is unchanged since it was made.\n' "$archive" "$host" "$(jq -r '.acceptedAt // "an earlier day"' <<< "$export")" "$(jq -r '.acceptedWith // "accepted"' <<< "$export")" >&2
        ;;
      *)
        printf 'Hive: backup %s on host %s was imported on %s without a signature check, by a release from before exports were signed. Nothing shows that it is unchanged since it was made.\n' "$archive" "$host" "$(jq -r '.importedAt // "an earlier day"' <<< "$answer")" >&2
        ;;
    esac
  done < <(jq -r '.hosts|keys[]' "$HIVE_CONFIG")
)

hive_backup_signing_print() {
  local state
  state=$(hive_backup_signing_state) || return 1
  printf 'Backup signing keys this controller trusts (%s):\n' "$(hive_backup_signing_state_file)"
  if jq -e '.keys|length==0' <<< "$state" >/dev/null; then
    if [[ $(hive_backup_signing_mode) == active ]]; then printf '  none yet. The first backups export creates the key, or: ./hive.sh backups signing init\n'
    else printf '  none\n'; fi
  else
    jq -r '.keys[]|"  \(.name) version \(.version)  \(.fingerprint)  \(.status)\(if .status=="distrusted" then " since \(.distrustedAt)" else "" end)  first seen \(.firstSeen) (\(.source))"' <<< "$state"
  fi
}

# backups signing [status] | init | rotate | distrust FINGERPRINT
hive_backup_signing_command() (
  local subcommand=${1:-status} name answer key state fingerprint file
  local usage='Use: backups signing status | init | rotate | distrust FINGERPRINT'
  case "$subcommand" in status|init|rotate|distrust) ;; *) hive_die "$usage";; esac
  # Beside an Oathweave without the key store there is no key to create, rotate or enforce.
  if [[ $(hive_backup_signing_mode) == pending ]]; then
    if [[ "$subcommand" == status ]]; then
      (($# <= 1)) || hive_die "$usage"
      hive_backup_signing_print || exit 1
      printf '%s Until then export, import, rehearse and restore work as before, and this record is not used.\n' "$(hive_backup_signing_pending_notice)"
      exit 0
    fi
    hive_die "$(hive_backup_signing_pending_notice) backups signing $subcommand has nothing to act on until then; nothing was changed"
  fi
  name=$(hive_backup_signing_key_name) || exit 1
  case "$subcommand" in
    status)
      (($# <= 1)) || hive_die "$usage"
      hive_backup_signing_print || exit 1
      [[ -n $(hive_backup_signing_host) ]] || { printf 'This installation places no Oathweave: exports are not signed.\n'; exit 0; }
      # Best effort: the record above is what verification uses, with or without Oathweave.
      if answer=$(hive_backup_signing_action backup-signing-key "$(jq -nc --arg key "$name" '{signing:{key:$key,operation:"list"}}')" 2>/dev/null | tail -n 1) && jq -e '.result.keys' <<< "$answer" >/dev/null 2>&1; then
        state=$(hive_backup_signing_state) || exit 1
        jq -r --argjson state "$state" --arg name "$name" '
          (.result.keys[0] // null) as $key |
          if $key==null then "Oathweave holds no key \($name) yet."
          else ($key.versions|map(select(.signs))[0] // null) as $current |
            "Oathweave: key \($key.name) is \($key.status), version \($key.currentVersion)" +
            (if $current==null then "; it cannot sign"
             elif any($state.keys[]; .fingerprint==$current.fingerprint and .status=="trusted") then "; signs with \($current.fingerprint), which this controller trusts"
             else "; signs with \($current.fingerprint), which this controller has NOT recorded (the next export records it)" end)
          end' <<< "$answer"
      elif jq -e '.result.error.code=="NO_KEY_STORE"' <<< "${answer:-null}" >/dev/null 2>&1; then
        printf 'The Oathweave running on this installation has no key store, although this release pins one that does: exports go unsigned until it is upgraded.\n'
      else printf 'Oathweave did not answer; the record above still verifies imports.\n'; fi
      ;;
    init|rotate)
      (($# <= 1)) || hive_die "$usage"
      [[ -n $(hive_backup_signing_host) ]] || hive_die 'This installation places no Oathweave, which holds the backup signing key'
      answer=$(hive_backup_signing_action backup-signing-key "$(jq -nc --arg key "$name" --arg operation "$([[ $subcommand == init ]] && printf ensure || printf rotate)" '{signing:{key:$key,operation:$operation}}')" | tail -n 1) ||
        hive_die 'Oathweave did not answer; see above'
      jq -e 'type=="object" and (.result|type=="object")' <<< "$answer" >/dev/null 2>&1 || hive_die 'The answer of the key store could not be read'
      hive_backup_signing_host_notices "$answer"
      if jq -e '.result.error' <<< "$answer" >/dev/null; then
        if [[ "$subcommand" == rotate ]] && jq -e '.result.error.code=="KEY_NOT_FOUND"' <<< "$answer" >/dev/null; then hive_die "There is no key $name to rotate yet; create it with: ./hive.sh backups signing init"; fi
        hive_die "Oathweave refused: $(jq -r '.result.error.message' <<< "$answer") ($(jq -r '.result.error.code' <<< "$answer"))"
      fi
      key=$(jq -ce '(.result.key // .result.keys[0]) | select(.status=="active") | . as $key | (.versions|map(select(.signs))[0]) | select(.!=null) | {name:$key.name,version,fingerprint,publicKeyPem}' <<< "$answer") ||
        hive_die "The key $name cannot sign (it is disabled, or holds no private key). For a new key name set HIVE_BACKUP_SIGNING_KEY=NAME"
      fingerprint=$(hive_backup_signing_take "$key" "$(if [[ $subcommand == rotate ]]; then printf rotated; elif jq -e '.result.created==true' <<< "$answer" >/dev/null; then printf created; else printf seen; fi)") || exit 1
      if [[ "$subcommand" == rotate ]]; then
        printf 'Rotated backup signing key %s to version %s, fingerprint %s. Exports signed by earlier versions still verify. To stop accepting an earlier key: ./hive.sh backups signing distrust FINGERPRINT\n' "$name" "$(jq -r .version <<< "$key")" "$fingerprint"
      else
        printf 'Backup signing key %s is version %s, fingerprint %s.\n' "$name" "$(jq -r .version <<< "$key")" "$fingerprint"
      fi
      ;;
    distrust)
      (($# == 2)) && [[ "$2" =~ ^[a-f0-9]{64}$ ]] || hive_die "$usage (the fingerprint as backups signing status prints it)"
      file=$(hive_backup_signing_state_file)
      [[ ! -L "$(dirname -- "$file")/backup-signing-keys.lock" ]] || hive_die 'Unsafe lock beside the trusted signing keys'
      install -d -m 700 -- "$(dirname -- "$file")"
      exec 8>"$(dirname -- "$file")/backup-signing-keys.lock"
      flock 8 || hive_die 'The record of trusted signing keys is locked'
      state=$(hive_backup_signing_state) || exit 1
      jq -e --arg fingerprint "$2" 'any(.keys[]; .fingerprint==$fingerprint)' <<< "$state" >/dev/null || hive_die "This controller has no record of a key with fingerprint $2"
      ( umask 077; jq --arg fingerprint "$2" --arg at "$(date -u +%FT%TZ)" '.keys |= map(if .fingerprint==$fingerprint and .status=="trusted" then .status="distrusted" | .distrustedAt=$at else . end)' <<< "$state" > "$file.tmp" ) &&
        chmod 600 -- "$file.tmp" && mv -T -- "$file.tmp" "$file" || hive_die "$file could not be written"
      printf 'Distrusted %s: exports signed by it are no longer imported, rehearsed or restored. If Oathweave still signs with it, rotate: ./hive.sh backups signing rotate\n' "$2"
      ;;
    *) hive_die "$usage";;
  esac
)
