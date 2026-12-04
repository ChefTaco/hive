#!/usr/bin/env bash
# Off-host backup copies and scheduled backups: export to a directory and over SSH, the manifest,
# owner-only files, refusal of unverified backups, import with every check before any change,
# unsafe archive members, the age requirement, scheduled-backup retention and the scheduled
# backup step. No containers are started.
set -Eeuo pipefail
umask 077
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
temporary=$(mktemp -d)
trap 'rm -rf -- "$temporary"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
export XDG_STATE_HOME="$temporary/state"
mkdir -p "$temporary/bin" "$temporary/out"
# An ssh that runs the fixed remote command here, as the retention schedule test does.
cat > "$temporary/bin/ssh" <<SSH
#!/usr/bin/env bash
set -euo pipefail
command=\${!#}
printf '%s\n' "\$command" >> '$temporary/ssh.log'
[[ "\$*" != *down.example.com* ]] || exit 255
eval "\$command"
# A destination that changes what it was given.
if [[ -n "\${FAKE_CORRUPT:-}" && "\$command" == *"cat > "* ]]; then file=\${command##*cat > \'}; printf x >> "\${file%\'}"; fi
# A connection that drops right after the rename ran there.
if [[ -n "\${FAKE_DROP_AFTER_RENAME:-}" && "\$command" == *"mv -T --"* ]]; then exit 255; fi
SSH
chmod 700 "$temporary/bin/ssh"
# An install that changes a file it copies into a partial export, on request.
cat > "$temporary/bin/install" <<INSTALL
#!/usr/bin/env bash
/usr/bin/install "\$@"
if [[ -n "\${FAKE_CORRUPT_LOCAL:-}" && "\${!#}" == *.partial/* ]]; then printf x >> "\${!#}"; fi
INSTALL
chmod 700 "$temporary/bin/install"
# A sha256sum that, on request, lets the file at the export change right after it was hashed there
# or copied from there: FAKE_SWAP_AFTER_HASH names the file, and FILE.next replaces it.
cat > "$temporary/bin/sha256sum" <<'SUM'
#!/usr/bin/env bash
/usr/bin/sha256sum "$@"; status=$?
if [[ -n "${FAKE_SWAP_AFTER_HASH:-}" && -f "$FAKE_SWAP_AFTER_HASH.next" ]] && { [[ "${!#}" == "$FAKE_SWAP_AFTER_HASH" ]] || { [[ "${!#}" == */incoming ]] && cmp -s -- "${!#}" "$FAKE_SWAP_AFTER_HASH"; }; }; then mv -f -- "$FAKE_SWAP_AFTER_HASH.next" "$FAKE_SWAP_AFTER_HASH"; fi
exit "$status"
SUM
chmod 700 "$temporary/bin/sha256sum"
export PATH="$temporary/bin:$PATH"

compose_fixture='{"name":"example-suite","services":{"example":{"image":"registry.example.com/example@sha256:1111111111111111111111111111111111111111111111111111111111111111"}}}'
ago() { date -d "@$(( $(date +%s) - $1 * 86400 - 600 ))" '+%Y-%m-%d %H:%M:%S'; }
backup() { # HOST NAME DAYS
  local base="$temporary/$1"
  mkdir -p "$base/backups/$2" "$temporary/members"
  # A real archive: the Compose definition the host runs, and a member that tells archives apart.
  printf '%s\n' "$compose_fixture" > "$temporary/members/compose.json"
  printf 'synthetic archive %s %s\n' "$1" "$2" > "$temporary/members/receipt.json"
  tar -C "$temporary/members" --mtime=@0 --owner=0 --group=0 --numeric-owner -cf - compose.json receipt.json | gzip -n > "$base/backups/$2/state.tar.gz"
  jq -n --arg host "$1" --arg sha "$(sha256sum "$base/backups/$2/state.tar.gz" | cut -d ' ' -f1)" '{schema:1,uuid:"fixture-uuid",installation:"example-suite",host:$host,sha256:$sha,verified:true}' > "$base/backups/$2/receipt.json"
  touch -d "$(ago "$3")" "$base/backups/$2/receipt.json"
}
setup() {
  rm -rf -- "$temporary/a" "$temporary/b"
  for host in a b; do
    mkdir -p "$temporary/$host"
    jq -nc --arg host "$host" '{installation:"example-suite",host:$host,uuid:"fixture-uuid"}' > "$temporary/$host/installation.json"
    printf '{"version":"0.1.0"}\n' > "$temporary/$host/receipt.json"
    printf '%s\n' "$compose_fixture" > "$temporary/$host/compose.json"
    printf '{"phase":"complete"}\n' > "$temporary/$host/transaction.json"
    backup "$host" manual-one 3
  done
}
jq -nc --arg base "$temporary" '{installation:"example-suite",release:"0.1.0",origin:"https://hive.example.com",hosts:{a:{target:"local",directory:($base+"/a")},b:{target:"local",directory:($base+"/b")}},components:{},agents:[],inference:[]}' > "$temporary/config.json"

(
  source "$ROOT/scripts/suite/controller.sh"; source "$ROOT/scripts/suite/retention.sh"; source "$ROOT/scripts/suite/retention-schedule.sh"; source "$ROOT/scripts/suite/backup-transfer.sh"
  HIVE_CONFIG=$temporary/config.json HIVE_ROOT=$ROOT HIVE_VERSION=0.1.0 HIVE_ID=example-suite
  setup
  # Export to a local directory: one owner-only file per host and a manifest of their digests.
  HIVE_BACKUP_TO=$temporary/out hive_backups_export manual-one > "$temporary/export" 2> "$temporary/export.err" || { cat "$temporary/export.err" >&2; exit 1; }
  export_dir=$temporary/out/hive-backup-example-suite-manual-one
  [[ $(stat -c %a "$export_dir") == 700 && $(stat -c %a "$export_dir/a.tar") == 600 && $(stat -c %a "$export_dir/manifest.json") == 600 ]] || exit 2
  jq -e --arg sha "$(sha256sum "$export_dir/b.tar" | cut -d ' ' -f1)" '.kind=="hive-backup-export" and .archive=="manual-one" and .encrypted==false and .hosts.b.sha256==$sha and .hosts.a.file=="a.tar"' "$export_dir/manifest.json" >/dev/null || exit 3
  grep -qx 'manual-one/state.tar.gz' <(tar -tf "$export_dir/a.tar") || exit 4
  grep -q 'not encrypted and holds product secrets' "$temporary/export.err" || exit 5
  jq -e '.archive=="manual-one" and .encrypted==false' "$XDG_STATE_HOME/hive/example-suite/exports.jsonl" >/dev/null || exit 6
  if (HIVE_BACKUP_TO=$temporary/out hive_backups_export manual-one) > /dev/null 2>&1; then exit 7; fi
  # An export over SSH: fixed remote commands, every file on standard input.
  mkdir -p "$temporary/remote"
  HIVE_BACKUP_TO="deploy@backup.example.com:$temporary/remote/hive" hive_backups_export manual-one > /dev/null 2>&1 || exit 8
  cmp -s "$export_dir/a.tar" "$temporary/remote/hive/hive-backup-example-suite-manual-one/a.tar" || exit 9
  if (HIVE_BACKUP_TO="deploy@backup.example.com:$temporary/remote/../x" hive_backups_export manual-one) > /dev/null 2>&1; then exit 10; fi
  # A backup whose archive no longer matches its receipt is not exported anywhere.
  printf 'tampered\n' >> "$temporary/b/backups/manual-one/state.tar.gz"
  mkdir -p "$temporary/out2"
  if (HIVE_BACKUP_TO=$temporary/out2 hive_backups_export manual-one) > /dev/null 2> "$temporary/tampered"; then exit 11; fi
  grep -q 'does not verify against its receipt' "$temporary/tampered" && [[ -z $(ls -A "$temporary/out2") ]] || exit 12
  # Encryption needs age; without it nothing is exported.
  if ! command -v age >/dev/null; then
    if (HIVE_BACKUP_TO=$temporary/out2 HIVE_BACKUP_ENCRYPT=age1qyqszqgpqyqszqgpqyqszqgpqyqszqgpqyqszqgpqyqszqgpqyqs3290gq hive_backups_export manual-one) > /dev/null 2> "$temporary/age"; then exit 13; fi
    grep -q 'needs the age tool' "$temporary/age" || exit 14
  fi
  if (HIVE_BACKUP_TO=$temporary/out2 HIVE_BACKUP_ENCRYPT='not a recipient' hive_backups_export manual-one) > /dev/null 2>&1; then exit 15; fi
  # Import: the hosts lost the backup; every file is checked, then each host takes it back.
  setup; cp -a "$temporary/a/backups/manual-one" "$temporary/original-a"
  rm -rf -- "$temporary/a/backups/manual-one" "$temporary/b/backups/manual-one"
  HIVE_BACKUP_FROM=$export_dir hive_backups_import > "$temporary/import" 2>&1 || { cat "$temporary/import" >&2; exit 16; }
  cmp -s "$temporary/original-a/state.tar.gz" "$temporary/a/backups/manual-one/state.tar.gz" && [[ -f "$temporary/b/backups/manual-one/receipt.json" ]] || exit 17
  [[ $(stat -c %a "$temporary/a/backups/manual-one") == 700 ]] || exit 18
  jq -e '.imported=="manual-one"' "$temporary/a"/retention/import-*.json >/dev/null || exit 19
  grep -q 'rehearse --archive manual-one' "$temporary/import" || exit 20
  # Repeating it is harmless: every host already holds the same verified archive.
  HIVE_BACKUP_FROM=$export_dir hive_backups_import > /dev/null 2>&1 || exit 21
  # Another backup of the same name is never replaced.
  printf 'tampered\n' >> "$temporary/b/backups/manual-one/state.tar.gz"
  if (HIVE_BACKUP_FROM=$export_dir hive_backups_import) > /dev/null 2> "$temporary/exists"; then exit 22; fi
  grep -q 'already exists on this host and is not the imported one' "$temporary/exists" || exit 22
  # A later host that fails (here locked by another controller) leaves the restore point
  # incomplete; the same import repeated completes every host.
  rm -rf -- "$temporary/a/backups/manual-one" "$temporary/b/backups/manual-one"
  (exec 8>"$temporary/b/controller.lock"; flock -x 8; touch "$temporary/locked"; while [[ ! -f "$temporary/unlock" ]]; do sleep 0.05; done) &
  locker=$!
  for _ in {1..100}; do [[ ! -f "$temporary/locked" ]] || break; sleep 0.05; done
  if (HIVE_BACKUP_FROM=$export_dir hive_backups_import) > /dev/null 2> "$temporary/partial"; then touch "$temporary/unlock"; exit 23; fi
  touch "$temporary/unlock"; wait "$locker" || true
  grep -q 'imported on 1 host(s) before host b refused it' "$temporary/partial" && [[ -d "$temporary/a/backups/manual-one" && ! -e "$temporary/b/backups/manual-one" ]] || { cat "$temporary/partial" >&2; exit 23; }
  HIVE_BACKUP_FROM=$export_dir hive_backups_import > "$temporary/retry" 2>&1 || { cat "$temporary/retry" >&2; exit 23; }
  cmp -s "$temporary/original-a/state.tar.gz" "$temporary/a/backups/manual-one/state.tar.gz" && [[ -f "$temporary/b/backups/manual-one/state.tar.gz" ]] || exit 23
  grep -q 'Imported backup manual-one on 2 host(s)' "$temporary/retry" || exit 23
  # A changed file is refused before any host is contacted.
  cp -a "$export_dir" "$temporary/changed"; printf 'x' >> "$temporary/changed/b.tar"
  rm -rf -- "$temporary/a/backups/manual-one" "$temporary/b/backups/manual-one"
  if (HIVE_BACKUP_FROM=$temporary/changed hive_backups_import) > /dev/null 2> "$temporary/changed.err"; then exit 23; fi
  grep -q 'does not match the export manifest' "$temporary/changed.err" && [[ ! -e "$temporary/a/backups/manual-one" ]] || exit 24
  # A file replaced where the export lies after it was checked (a share another account can
  # write) is not what gets imported: the bytes that were checked are the bytes that are used.
  cp -a "$export_dir" "$temporary/raced"; mkdir -p "$temporary/swap/manual-one" "$temporary/swap-members"
  printf '%s\n' "$compose_fixture" > "$temporary/swap-members/compose.json"; printf 'replaced after the check\n' > "$temporary/swap-members/receipt.json"
  tar -C "$temporary/swap-members" -czf "$temporary/swap/manual-one/state.tar.gz" compose.json receipt.json
  jq -n --arg sha "$(sha256sum "$temporary/swap/manual-one/state.tar.gz" | cut -d ' ' -f1)" '{schema:1,uuid:"fixture-uuid",installation:"example-suite",host:"b",sha256:$sha,verified:true}' > "$temporary/swap/manual-one/receipt.json"
  tar -C "$temporary/swap" -cf "$temporary/raced/b.tar.next" manual-one
  rm -rf -- "$temporary/a/backups/manual-one" "$temporary/b/backups/manual-one"
  FAKE_SWAP_AFTER_HASH=$temporary/raced/b.tar HIVE_BACKUP_FROM=$temporary/raced hive_backups_import > /dev/null 2>&1 || exit 24
  [[ ! -e "$temporary/raced/b.tar.next" ]] && ! cmp -s "$temporary/raced/b.tar" "$export_dir/b.tar" || exit 24
  tar -xOf "$export_dir/b.tar" manual-one/state.tar.gz | cmp -s - "$temporary/b/backups/manual-one/state.tar.gz" || exit 24
  rm -rf -- "$temporary/a/backups/manual-one" "$temporary/b/backups/manual-one"
  # Another installation's export, or one of other hosts, is refused.
  jq '.installation="other-suite"' "$export_dir/manifest.json" > "$temporary/changed/manifest.json"
  if (HIVE_BACKUP_FROM=$temporary/changed hive_backups_import) > /dev/null 2>&1; then exit 25; fi
  # Unsafe members never reach backups/: a path outside the backup, and a symbolic link.
  mkdir -p "$temporary/evil/manual-one"; ln -s /etc/passwd "$temporary/evil/manual-one/receipt.json"
  tar -C "$temporary/evil" -cf "$temporary/link.tar" manual-one
  if (hive_backup_transfer_action a backup-import manual-one "$temporary/link.tar") > /dev/null 2> "$temporary/link.err"; then exit 26; fi
  grep -q 'not a regular file or directory' "$temporary/link.err" || { cat "$temporary/link.err" >&2; exit 27; }
  mkdir -p "$temporary/evil2/other"; printf x > "$temporary/evil2/other/file"
  tar -C "$temporary/evil2" -cf "$temporary/outside.tar" other
  if (hive_backup_transfer_action a backup-import manual-one "$temporary/outside.tar") > /dev/null 2> "$temporary/outside.err"; then exit 28; fi
  grep -q 'member outside its backup' "$temporary/outside.err" && [[ ! -e "$temporary/a/backups/manual-one" && ! -e "$temporary/a/backups/other" ]] || exit 29
  ! compgen -G "$temporary/a/backups/.importing-*" >/dev/null || exit 30
  # A backup of another host does not verify here.
  setup; tar -C "$temporary/b/backups" -cf "$temporary/b.tar" manual-one; rm -rf -- "$temporary/a/backups/manual-one"
  if (hive_backup_transfer_action a backup-import manual-one "$temporary/b.tar") > /dev/null 2> "$temporary/host.err"; then exit 31; fi
  grep -q 'is not a verified backup of installation example-suite on host a' "$temporary/host.err" || exit 32
  # An export changed where it was kept: another Compose definition with the receipt, checksum
  # and manifest recomputed around it. Every earlier check passes; the host refuses it because it
  # never ran that definition, and nothing is imported.
  setup
  forge() { # EXPORT_DIRECTORY COMPOSE_JSON: rebuild every host's archive around COMPOSE_JSON
    local directory=$1 host work
    for host in a b; do
      work=$(mktemp -d "$temporary/forge.XXXXXX")
      tar -C "$work" -xf "$directory/$host.tar"
      mkdir "$work/members"; tar -C "$work/members" -xzf "$work/manual-one/state.tar.gz"
      printf '%s\n' "$2" > "$work/members/compose.json"
      tar -C "$work/members" -czf "$work/manual-one/state.tar.gz" compose.json receipt.json
      jq --arg sha "$(sha256sum "$work/manual-one/state.tar.gz" | cut -d ' ' -f1)" '.sha256=$sha' "$work/manual-one/receipt.json" > "$work/receipt.json" && mv "$work/receipt.json" "$work/manual-one/receipt.json"
      tar -C "$work" -cf "$directory/$host.tar" manual-one
      jq --arg host "$host" --arg sha "$(sha256sum "$directory/$host.tar" | cut -d ' ' -f1)" '.hosts[$host].sha256=$sha' "$directory/manifest.json" > "$work/manifest.json" && mv "$work/manifest.json" "$directory/manifest.json"
    done
  }
  cp -a "$export_dir" "$temporary/forged"
  other_compose='{"name":"example-suite","services":{"example":{"image":"registry.example.com/other@sha256:2222222222222222222222222222222222222222222222222222222222222222","privileged":true}}}'
  forge "$temporary/forged" "$other_compose"
  other_sha=$(printf '%s\n' "$other_compose" | sha256sum | cut -d ' ' -f1)
  rm -rf -- "$temporary/a/backups/manual-one" "$temporary/b/backups/manual-one" "$temporary/a/retention" "$temporary/b/retention"
  if (HIVE_BACKUP_FROM=$temporary/forged hive_backups_import) > /dev/null 2> "$temporary/forged.err"; then exit 33; fi
  grep -q "The Compose definition in the imported backup manual-one is not one host a has run (SHA-256 $other_sha); nothing was imported" "$temporary/forged.err" || { cat "$temporary/forged.err" >&2; exit 34; }
  [[ ! -e "$temporary/a/backups/manual-one" && ! -e "$temporary/b/backups/manual-one" ]] && ! compgen -G "$temporary/a/retention/import-*" >/dev/null || exit 35
  # A definition kept with a release this host activated is known too, as for a pre-upgrade backup.
  for host in a b; do mkdir -p "$temporary/$host/releases/0.0.9"; printf '%s\n' "$other_compose" > "$temporary/$host/releases/0.0.9/compose.json"; done
  HIVE_BACKUP_FROM=$temporary/forged hive_backups_import > /dev/null 2>&1 || exit 36
  jq -e --arg sha "$other_sha" '.composeSHA256==$sha and .composeRunHere==true' "$temporary/a"/retention/import-*.json >/dev/null || exit 37
  # A reviewed definition the host never ran is imported only by naming its SHA-256, for every host.
  rm -rf -- "$temporary"/{a,b}/backups/manual-one "$temporary"/{a,b}/retention "$temporary"/{a,b}/releases
  if (HIVE_BACKUP_ACCEPT_COMPOSE=$(printf '%064d' 3) HIVE_BACKUP_FROM=$temporary/forged hive_backups_import) > /dev/null 2>&1; then exit 38; fi
  if (HIVE_BACKUP_ACCEPT_COMPOSE='not-a-digest' HIVE_BACKUP_FROM=$temporary/forged hive_backups_import) > /dev/null 2> "$temporary/accept.err"; then exit 39; fi
  grep -q 'HIVE_BACKUP_ACCEPT_COMPOSE takes the SHA-256' "$temporary/accept.err" && [[ ! -e "$temporary/a/backups/manual-one" ]] || exit 40
  HIVE_BACKUP_ACCEPT_COMPOSE="$(printf '%064d' 3) $other_sha" HIVE_BACKUP_FROM=$temporary/forged hive_backups_import > /dev/null 2>&1 || exit 41
  jq -e '.composeRunHere==false' "$temporary/b"/retention/import-*.json >/dev/null && [[ -f "$temporary/b/backups/manual-one/state.tar.gz" ]] || exit 42
  # An archive without a Compose definition is no backup of an installation.
  setup; rm -rf -- "$temporary/a/backups/manual-one"; mkdir -p "$temporary/empty/manual-one"
  printf 'x\n' > "$temporary/members/receipt.json"; tar -C "$temporary/members" -czf "$temporary/empty/manual-one/state.tar.gz" receipt.json
  jq -n --arg sha "$(sha256sum "$temporary/empty/manual-one/state.tar.gz" | cut -d ' ' -f1)" '{schema:1,uuid:"fixture-uuid",installation:"example-suite",host:"a",sha256:$sha,verified:true}' > "$temporary/empty/manual-one/receipt.json"
  tar -C "$temporary/empty" -cf "$temporary/empty.tar" manual-one
  if (hive_backup_transfer_action a backup-import manual-one "$temporary/empty.tar") > /dev/null 2> "$temporary/empty.err"; then exit 43; fi
  grep -q 'holds no Compose definition' "$temporary/empty.err" && [[ ! -e "$temporary/a/backups/manual-one" ]] || exit 44
  # An installation that encrypts its off-host copies takes back encrypted exports only, unless
  # the plain export of exactly that archive is accepted on purpose.
  setup; rm -rf -- "$temporary/a/backups/manual-one" "$temporary/b/backups/manual-one"
  jq '.retention={backup:{keep:3,copy:{to:"/mnt/backup",encrypt:"age1qyqszqgpqyqszqgpqyqszqgpqyqszqgpqyqszqgpqyqszqgpqyqs3290gq"}}}' "$temporary/config.json" > "$temporary/encrypting.json"
  if (HIVE_CONFIG=$temporary/encrypting.json HIVE_BACKUP_FROM=$export_dir hive_backups_import) > /dev/null 2> "$temporary/plain.err"; then exit 45; fi
  grep -q 'this export of manual-one is not encrypted; nothing was imported' "$temporary/plain.err" && [[ ! -e "$temporary/a/backups/manual-one" && ! -e "$temporary/b/backups/manual-one" ]] || { cat "$temporary/plain.err" >&2; exit 46; }
  # A manifest that only claims encryption does not pass plain files.
  cp -a "$export_dir" "$temporary/claimed"; jq '.encrypted=true' "$export_dir/manifest.json" > "$temporary/claimed/manifest.json"
  if (HIVE_CONFIG=$temporary/encrypting.json HIVE_BACKUP_FROM=$temporary/claimed hive_backups_import) > /dev/null 2> "$temporary/claimed.err"; then exit 47; fi
  grep -q 'is not encrypted; nothing was imported' "$temporary/claimed.err" && [[ ! -e "$temporary/a/backups/manual-one" ]] || exit 48
  if (HIVE_CONFIG=$temporary/encrypting.json HIVE_BACKUP_ACCEPT_PLAINTEXT=another-archive HIVE_BACKUP_FROM=$export_dir hive_backups_import) > /dev/null 2>&1; then exit 49; fi
  (HIVE_CONFIG=$temporary/encrypting.json HIVE_BACKUP_ACCEPT_PLAINTEXT=manual-one HIVE_BACKUP_FROM=$export_dir hive_backups_import) > /dev/null 2>&1 || exit 50
  [[ -f "$temporary/a/backups/manual-one/state.tar.gz" && -f "$temporary/b/backups/manual-one/state.tar.gz" ]] || exit 51
) || fail "Backup export or import failed (status $?)"

# Scheduled backups have their own count; every other backup without a rehearsal stays.
(
  source "$ROOT/scripts/suite/controller.sh"; source "$ROOT/scripts/suite/retention.sh"
  HIVE_CONFIG=$temporary/config.json HIVE_ROOT=$ROOT HIVE_VERSION=0.1.0 HIVE_ID=example-suite
  setup
  for host in a b; do
    backup "$host" scheduled-20260101000000-0001 5; backup "$host" scheduled-20260102000000-0002 4; backup "$host" scheduled-20260103000000-0003 1
  done
  # Without retention.backup every backup without a rehearsal is kept.
  plans=$(hive_retention_plans "$(hive_retention_input 2 0)")
  [[ $(jq '[.[].entries[]|select(.remove)]|length' <<< "$plans") == 0 ]] || exit 1
  jq '.retention={backup:{keep:2},multiHost:true}' "$temporary/config.json" > "$temporary/scheduled.json"
  HIVE_CONFIG=$temporary/scheduled.json
  hive_retention_validate
  plans=$(hive_retention_plans "$(hive_retention_input 2 14)")
  jq -e 'all(.[]; [.entries[]|select(.remove)|.name]==["scheduled-20260101000000-0001"])' <<< "$plans" >/dev/null || { jq . <<< "$plans" >&2; exit 2; }
  jq -e 'all(.[]; (.entries[]|select(.name=="scheduled-20260103000000-0003")|.reasons)==["one of the newest 2 scheduled backups"])' <<< "$plans" >/dev/null || exit 3
  HIVE_RETENTION_APPLY=true hive_backups_command prune > "$temporary/prune" 2>&1 || { cat "$temporary/prune" >&2; exit 4; }
  for host in a b; do
    [[ ! -e "$temporary/$host/backups/scheduled-20260101000000-0001" && -d "$temporary/$host/backups/scheduled-20260102000000-0002" && -d "$temporary/$host/backups/manual-one" ]] || exit 5
  done
  for invalid in '{backup:{keep:0}}' '{backup:{keep:400}}' '{backup:{keep:2,extra:1}}' '{backup:true}'; do
    jq --argjson retention "$(jq -nc "$invalid")" '.retention=$retention' "$temporary/config.json" > "$temporary/invalid.json"
    if (HIVE_CONFIG=$temporary/invalid.json; hive_retention_validate) 2>/dev/null; then printf 'Accepted %s\n' "$invalid" >&2; exit 6; fi
  done
) || fail "Scheduled backups were not kept by their own count (status $?)"

# The daily run takes the backup through this controller's own backup command first.
(
  source "$ROOT/scripts/suite/controller.sh"; source "$ROOT/scripts/suite/retention.sh"; source "$ROOT/scripts/suite/retention-schedule.sh"
  fake=$temporary/fake-root; mkdir -p "$fake"
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> %q\n[[ -z "${FAKE_BACKUP_FAIL:-}" ]]\n' "$temporary/backup.calls" > "$fake/hive.sh"; chmod 700 "$fake/hive.sh"
  HIVE_ROOT=$fake
  hive_retention_schedule_backup "$temporary/scheduled.json" > "$temporary/scheduled.log" 2>&1 || exit 1
  grep -Eq "^backup --config $temporary/scheduled.json --archive scheduled-[0-9]{14}-[0-9a-f]{8} --yes --non-interactive$" "$temporary/backup.calls" || { cat "$temporary/backup.calls" >&2; exit 2; }
  grep -q 'scheduled backup end: scheduled-.* verified' "$temporary/scheduled.log" || exit 3
  if FAKE_BACKUP_FAIL=1 hive_retention_schedule_backup "$temporary/scheduled.json" > "$temporary/scheduled.log" 2>&1; then exit 4; fi
  grep -q 'scheduled backup end: failed' "$temporary/scheduled.log" || exit 5
) || fail "The scheduled backup step did not run the backup command (status $?)"
# Copies are read back after they are written, and go only to safe destinations.
(
  source "$ROOT/scripts/suite/controller.sh"; source "$ROOT/scripts/suite/retention.sh"; source "$ROOT/scripts/suite/retention-schedule.sh"; source "$ROOT/scripts/suite/backup-transfer.sh"
  HIVE_CONFIG=$temporary/config.json HIVE_ROOT=$ROOT HIVE_VERSION=0.1.0 HIVE_ID=example-suite
  setup
  mkdir -p "$temporary/verify-remote"
  if (FAKE_CORRUPT=1 HIVE_BACKUP_TO="deploy@backup.example.com:$temporary/verify-remote" hive_backups_export manual-one) > /dev/null 2> "$temporary/corrupt"; then exit 1; fi
  grep -q 'did not read back as written and was removed' "$temporary/corrupt" || { cat "$temporary/corrupt" >&2; exit 2; }
  grep -q "cd -- '$temporary/verify-remote/hive-backup-example-suite-manual-one.partial' && sha256sum -- 'a.tar' 'b.tar' 'manifest.json'" "$temporary/ssh.log" || exit 3
  # The failed copy left nothing behind: no partial and no finished-looking directory.
  [[ -z $(ls -A "$temporary/verify-remote") ]] || { ls -A "$temporary/verify-remote" >&2; exit 3; }
  grep -q 'ConnectTimeout=20' "$ROOT/scripts/suite/backup-transfer.sh" && grep -q 'ServerAliveInterval=15' "$ROOT/scripts/suite/backup-transfer.sh" || exit 3
  # The same locally: the partial copy is removed and nothing named like the export remains.
  mkdir -p "$temporary/verify-local"
  if (FAKE_CORRUPT_LOCAL=1 HIVE_BACKUP_TO=$temporary/verify-local hive_backups_export manual-one) > /dev/null 2> "$temporary/corrupt"; then exit 3; fi
  grep -q 'did not read back as written and was removed' "$temporary/corrupt" && [[ -z $(ls -A "$temporary/verify-local") ]] || { cat "$temporary/corrupt" >&2; ls -A "$temporary/verify-local" >&2; exit 3; }
  # A partial copy already there (another export in progress) is never written into.
  mkdir -p "$temporary/verify-local/hive-backup-example-suite-manual-one.partial"
  if (HIVE_BACKUP_TO=$temporary/verify-local hive_backups_export manual-one) > /dev/null 2> "$temporary/busy"; then exit 3; fi
  grep -q 'could not be created (or it exists)' "$temporary/busy" && [[ -z $(ls -A "$temporary/verify-local/hive-backup-example-suite-manual-one.partial") ]] || exit 3
  mkdir -p "$temporary/safe"
  HIVE_BACKUP_TO=$temporary/safe hive_backups_export manual-one > "$temporary/safe.out" 2>/dev/null || exit 4
  grep -q 'verified after the copy' "$temporary/safe.out" && tail -1 "$XDG_STATE_HOME/hive/example-suite/exports.jsonl" | jq -e '.verified==true' >/dev/null || exit 5
  mkdir -p "$temporary/open" "$temporary/sticky" "$temporary/target"; chmod 777 "$temporary/open"; chmod 1777 "$temporary/sticky"; ln -s "$temporary/target" "$temporary/link"
  for unsafe in / /etc /usr/local /tmp "$temporary/a" "$temporary/a/backups" "$temporary/a/../a/backups" "$temporary/open" "$temporary/sticky" "$temporary/link" relative/path \
    deploy@backup.example.com:/ deploy@backup.example.com:/etc/hive deploy@backup.example.com:/srv/./hive deploy@backup.example.com:/srv//hive; do
    if (HIVE_BACKUP_TO=$unsafe hive_backups_export manual-one) > /dev/null 2> "$temporary/unsafe"; then printf 'Exported to %s\n' "$unsafe" >&2; exit 7; fi
    grep -q 'Nothing was exported\|is not a writable directory' "$temporary/unsafe" || { cat "$temporary/unsafe" >&2; exit 8; }
  done
  [[ -z $(ls -A "$temporary/target") && ! -e "$temporary/a/backups/hive-backup-example-suite-manual-one" ]] || exit 9
) || fail "Exports were not verified or went to an unsafe destination (status $?)"

# An SSH failure after the rename ran: the finished copy reads back as sent and is recorded;
# stale partial copies of this installation older than a day go with the next export.
(
  source "$ROOT/scripts/suite/controller.sh"; source "$ROOT/scripts/suite/retention.sh"; source "$ROOT/scripts/suite/retention-schedule.sh"; source "$ROOT/scripts/suite/backup-transfer.sh"
  HIVE_CONFIG=$temporary/config.json HIVE_ROOT=$ROOT HIVE_VERSION=0.1.0 HIVE_ID=example-suite
  setup
  mkdir -p "$temporary/dropped"
  FAKE_DROP_AFTER_RENAME=1 HIVE_BACKUP_TO="deploy@backup.example.com:$temporary/dropped" hive_backups_export manual-one > "$temporary/dropped.out" 2> "$temporary/dropped.err" || { cat "$temporary/dropped.err" >&2; exit 1; }
  [[ -d "$temporary/dropped/hive-backup-example-suite-manual-one" && ! -e "$temporary/dropped/hive-backup-example-suite-manual-one.partial" ]] || exit 2
  grep -q 'reads back as sent; it is recorded as this export' "$temporary/dropped.err" && ! grep -q 'was removed' "$temporary/dropped.err" || { cat "$temporary/dropped.err" >&2; exit 3; }
  tail -1 "$XDG_STATE_HOME/hive/example-suite/exports.jsonl" | jq -e --arg d "deploy@backup.example.com:$temporary/dropped/hive-backup-example-suite-manual-one" '.destination==$d and .verified==true' >/dev/null || exit 4
  for place in local remote; do
    destination=$temporary/stale-$place; mkdir -p "$destination"
    # Ours (old and fresh), one of the installation "example-suite-two", whose name our prefix
    # matches, and an old one without an owner marker.
    for name in example-suite-old example-suite-fresh example-suite-two-old example-suite-unmarked other-suite-old; do mkdir -p "$destination/hive-backup-$name.partial"; done
    for name in example-suite-old example-suite-fresh; do printf 'example-suite\n' > "$destination/hive-backup-$name.partial/.hive-export-owner"; done
    printf 'example-suite-two\n' > "$destination/hive-backup-example-suite-two-old.partial/.hive-export-owner"
    printf 'other-suite\n' > "$destination/hive-backup-other-suite-old.partial/.hive-export-owner"
    printf 'x\n' > "$destination/hive-backup-example-suite-old.partial/a.tar"
    for name in example-suite-old example-suite-two-old example-suite-unmarked other-suite-old; do touch -d '2 days ago' "$destination/hive-backup-$name.partial"; done
    to=$destination; [[ $place == local ]] || to="deploy@backup.example.com:$destination"
    HIVE_BACKUP_TO=$to hive_backups_export manual-one > /dev/null 2> "$temporary/stale.err" || { cat "$temporary/stale.err" >&2; exit 5; }
    [[ ! -e "$destination/hive-backup-example-suite-old.partial" && -d "$destination/hive-backup-example-suite-fresh.partial" && -d "$destination/hive-backup-example-suite-two-old.partial" && -d "$destination/hive-backup-example-suite-unmarked.partial" && -d "$destination/hive-backup-other-suite-old.partial" && -d "$destination/hive-backup-example-suite-manual-one" ]] || { ls -A "$destination" >&2; exit 6; }
    # A finished copy carries no owner marker.
    [[ ! -e "$destination/hive-backup-example-suite-manual-one/.hive-export-owner" ]] || exit 6
    grep -q 'removed stale partial copies' "$temporary/stale.err" || exit 7
  done
  # A remote path is checked as the destination host sees it: this machine's links mean nothing there.
  ln -s /etc "$temporary/etc-link"
  hive_backup_destination "deploy@backup.example.com:$temporary/etc-link/hive" > /dev/null || exit 8
  ! hive_backup_destination "deploy@backup.example.com:/etc/hive" > /dev/null 2>&1 || exit 9
  if hive_backup_destination "$temporary/etc-link" > /dev/null 2>&1; then exit 10; fi
) || fail "An uncertain rename, stale partial copies or a remote path check went wrong (status $?)"

# Scheduled copies: the daily run exports its backup off the host, and copy.keep keeps the newest there.
(
  source "$ROOT/scripts/suite/controller.sh"; source "$ROOT/scripts/suite/retention.sh"; source "$ROOT/scripts/suite/retention-schedule.sh"; source "$ROOT/scripts/suite/backup-transfer.sh"
  HIVE_CONFIG=$temporary/config.json HIVE_ROOT=$ROOT HIVE_VERSION=0.1.0 HIVE_ID=example-suite
  setup
  for valid in '{backup:{copy:{to:"/srv/hive-copies"}}}' '{backup:{keep:3,copy:{to:"deploy@backup.example.com:/srv/hive",keep:14,encrypt:"age1qyqszqgpqyqszqgpqyqszqgpqyqszqgpqyqszqgpqyqszqgpqyqs3290gq"}}}'; do
    jq --argjson retention "$(jq -nc "$valid")" '.retention=$retention' "$temporary/config.json" > "$temporary/valid.json"
    (HIVE_CONFIG=$temporary/valid.json; hive_retention_validate) || { printf 'Refused %s\n' "$valid" >&2; exit 1; }
  done
  for invalid in '{backup:{copy:{}}}' '{backup:{copy:{to:"relative"}}}' '{backup:{copy:{to:"/srv/../etc"}}}' '{backup:{copy:{to:"/srv/hive",keep:0}}}' \
    '{backup:{copy:{to:"/srv/hive",encrypt:"not-a-recipient"}}}' '{backup:{copy:{to:"/srv/hive",password:"x"}}}' '{backup:{copy:{to:"host:/srv"}}}' '{backup:{copy:"/srv/hive"}}'; do
    jq --argjson retention "$(jq -nc "$invalid")" '.retention=$retention' "$temporary/config.json" > "$temporary/invalid.json"
    if (HIVE_CONFIG=$temporary/invalid.json; hive_retention_validate) 2>/dev/null; then printf 'Accepted %s\n' "$invalid" >&2; exit 2; fi
  done
  # Four scheduled backups exported; keep 2 removes the two oldest copies of this installation only.
  mkdir -p "$temporary/copies"
  for name in scheduled-20260101000000-0000000a scheduled-20260102000000-0000000b scheduled-20260103000000-0000000c scheduled-20260104000000-0000000d; do
    for host in a b; do backup "$host" "$name" 1; done
    HIVE_BACKUP_TO=$temporary/copies hive_backups_export "$name" > /dev/null 2>&1 || exit 3
  done
  HIVE_BACKUP_TO=$temporary/copies hive_backups_export manual-one > /dev/null 2>&1 || exit 4
  printf 'operator notes\n' > "$temporary/copies/hive-backup-example-suite-scheduled-20260102000000-0000000b/notes.txt"
  mkdir -p "$temporary/copies/hive-backup-example-suite-scheduled-20251231000000-00000000" "$temporary/copies/hive-backup-other-suite-scheduled-20200101000000-00000000"
  hive_backup_exports_prune "$temporary/copies" 2 > "$temporary/prune.out" 2> "$temporary/prune.err" || { cat "$temporary/prune.err" >&2; exit 5; }
  [[ ! -e "$temporary/copies/hive-backup-example-suite-scheduled-20260101000000-0000000a" ]] || exit 6
  for kept in scheduled-20260103000000-0000000c scheduled-20260104000000-0000000d manual-one scheduled-20251231000000-00000000; do [[ -d "$temporary/copies/hive-backup-example-suite-$kept" ]] || { printf 'Removed %s\n' "$kept" >&2; exit 7; }; done
  [[ -f "$temporary/copies/hive-backup-example-suite-scheduled-20260102000000-0000000b/notes.txt" && -d "$temporary/copies/hive-backup-other-suite-scheduled-20200101000000-00000000" ]] || exit 8
  grep -q 'holds other files and was kept' "$temporary/prune.err" && grep -q 'not an export directory with a manifest' "$temporary/prune.err" && grep -q 'removed 1 older' "$temporary/prune.out" || { cat "$temporary/prune.out" "$temporary/prune.err" >&2; exit 9; }
  # Over SSH with the same fixed commands.
  mkdir -p "$temporary/remote-copies"
  for name in scheduled-20260103000000-0000000c scheduled-20260104000000-0000000d; do HIVE_BACKUP_TO="deploy@backup.example.com:$temporary/remote-copies" hive_backups_export "$name" > /dev/null 2>&1 || exit 10; done
  hive_backup_exports_prune "deploy@backup.example.com:$temporary/remote-copies" 1 > /dev/null 2>&1 || exit 11
  [[ ! -e "$temporary/remote-copies/hive-backup-example-suite-scheduled-20260103000000-0000000c" && -d "$temporary/remote-copies/hive-backup-example-suite-scheduled-20260104000000-0000000d" ]] || exit 12
  if hive_backup_exports_prune "$temporary/copies" 0 > /dev/null 2>&1; then exit 13; fi
  # Only verified copies count toward keep: with [good, good, broken, broken, good] (newest last)
  # and keep 3 no good copy goes, and broken or unrecorded copies are never removed.
  mkdir -p "$temporary/mixed"
  mixed=(scheduled-20260201000000-0000000a scheduled-20260202000000-0000000b scheduled-20260203000000-0000000c scheduled-20260204000000-0000000d scheduled-20260205000000-0000000e)
  for name in "${mixed[@]}"; do
    for host in a b; do backup "$host" "$name" 1; done
    HIVE_BACKUP_TO=$temporary/mixed hive_backups_export "$name" > /dev/null 2>&1 || exit 13
  done
  dir() { printf '%s/mixed/hive-backup-example-suite-%s\n' "$temporary" "$1"; }
  rm -f -- "$(dir "${mixed[2]}")/manifest.json"; printf 'cut short\n' > "$(dir "${mixed[3]}")/manifest.json"
  # A copy with a valid manifest that this controller never recorded as verified.
  cp -a "$(dir "${mixed[0]}")" "$(dir scheduled-20260101000000-0000000f)"
  jq '.archive="scheduled-20260101000000-0000000f"' "$(dir "${mixed[0]}")/manifest.json" > "$(dir scheduled-20260101000000-0000000f)/manifest.json"
  hive_backup_exports_prune "$temporary/mixed" 3 > "$temporary/mixed.out" 2> "$temporary/mixed.err" || { cat "$temporary/mixed.err" >&2; exit 13; }
  for name in "${mixed[@]}" scheduled-20260101000000-0000000f; do [[ -d "$(dir "$name")" ]] || { printf 'Removed %s\n' "$name" >&2; exit 13; }; done
  grep -q 'removed 0 older' "$temporary/mixed.out" && grep -q 'not recorded as verified' "$temporary/mixed.err" || { cat "$temporary/mixed.out" "$temporary/mixed.err" >&2; exit 13; }
  # keep 2 then removes only the oldest good copy.
  hive_backup_exports_prune "$temporary/mixed" 2 > "$temporary/mixed.out" 2>/dev/null || exit 13
  [[ ! -e "$(dir "${mixed[0]}")" && -d "$(dir "${mixed[1]}")" && -d "$(dir "${mixed[2]}")" && -d "$(dir "${mixed[3]}")" && -d "$(dir "${mixed[4]}")" && -d "$(dir scheduled-20260101000000-0000000f)" ]] || exit 13
  # The daily run's copy step: this controller's own export, then the pruning of older copies.
  fake=$temporary/fake-copy; mkdir -p "$fake"
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> %q\n[[ -z "${FAKE_EXPORT_FAIL:-}" ]]\n' "$temporary/export.calls" > "$fake/hive.sh"; chmod 700 "$fake/hive.sh"
  jq --arg to "$temporary/copies" '.retention={backup:{keep:3,copy:{to:$to,keep:1,encrypt:"age1qyqszqgpqyqszqgpqyqszqgpqyqszqgpqyqszqgpqyqszqgpqyqs3290gq"}}}' "$temporary/config.json" > "$temporary/copy.json"
  HIVE_CONFIG=$temporary/copy.json HIVE_ROOT=$fake
  hive_retention_schedule_copy "$temporary/copy.json" scheduled-20260104000000-0000000d > "$temporary/copy.log" 2>&1 || { cat "$temporary/copy.log" >&2; exit 14; }
  [[ $(cat "$temporary/export.calls") == "backups export scheduled-20260104000000-0000000d --to $temporary/copies --encrypt age1qyqszqgpqyqszqgpqyqszqgpqyqszqgpqyqszqgpqyqszqgpqyqs3290gq --config $temporary/copy.json --non-interactive" ]] || { cat "$temporary/export.calls" >&2; exit 15; }
  grep -q 'scheduled copy end: scheduled-20260104000000-0000000d verified' "$temporary/copy.log" && [[ ! -e "$temporary/copies/hive-backup-example-suite-scheduled-20260103000000-0000000c" && -d "$temporary/copies/hive-backup-example-suite-scheduled-20260104000000-0000000d" ]] || { cat "$temporary/copy.log" >&2; exit 16; }
  if FAKE_EXPORT_FAIL=1 hive_retention_schedule_copy "$temporary/copy.json" scheduled-20260104000000-0000000d > "$temporary/copy.log" 2>&1; then exit 17; fi
  grep -q 'scheduled copy end: failed' "$temporary/copy.log" || exit 18
  hive_retention_schedule_rules | grep -q "copies it to $temporary/copies, encrypted to age1.*, verified after the copy; the newest 1 scheduled copies are kept there" || exit 19
  # Enabling checks the destination: an unsafe directory, or a host that does not answer, is refused.
  jq '.retention={backup:{copy:{to:"deploy@down.example.com:/srv/hive"}}}' "$temporary/config.json" > "$temporary/down.json"
  if (HIVE_CONFIG=$temporary/down.json; hive_retention_schedule_copy_check) 2> "$temporary/down.err"; then exit 20; fi
  grep -q "this account's SSH keys and known hosts" "$temporary/down.err" || exit 21
  jq --arg to "$temporary/a/backups" '.retention={backup:{copy:{to:$to}}}' "$temporary/config.json" > "$temporary/inside.json"
  if (HIVE_CONFIG=$temporary/inside.json; hive_retention_schedule_copy_check) 2>/dev/null; then exit 22; fi
  jq --arg to "deploy@backup.example.com:$temporary/remote-copies" '.retention={backup:{copy:{to:$to}}}' "$temporary/config.json" > "$temporary/up.json"
  (HIVE_CONFIG=$temporary/up.json; hive_retention_schedule_copy_check) || exit 23
) || fail "Scheduled copies were not made, verified or pruned as configured (status $?)"
printf 'Passed: exports are owner-only with a manifest, locally and over SSH, only of verified backups, read back after the copy and only to safe destinations; imports check every file and member before any host changes, take only a Compose definition the host has run or one named as reviewed, and refuse a plain export where copies are encrypted; scheduled backups keep their own count; the daily run backs up first, copies off the host when asked and keeps the newest copies there.\n'
