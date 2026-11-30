#!/usr/bin/env bash
# hive.sh migrate-native tls-refresh, host side, with fake certificates from throwaway authorities:
# a migrated installation whose native files are still on disk, then the same installation after
# its native files were archived and removed (only the native CA directory stays). Docker,
# Tailscale and the served certificates are stubs; nothing listens on a port.
set -Eeuo pipefail
umask 077
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
temporary=$(mktemp -d)
trap 'rm -rf -- "$temporary"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
real_openssl=$(command -v openssl)
user="$(id -u):$(id -g)"
fqdn=hive.example.com
source_root="$temporary/restored/state"
directory="$temporary/suite"
ingress="$directory/config/ingress"
pki="$source_root/var/lib/hive-iam-pki"
mkdir -p "$temporary/bin" "$temporary/public" "$temporary/tailscale" "$temporary/restored/recovery" "$directory/config/.migration" "$directory/migration" \
  "$source_root"/{opt/hive-iam/certs,opt/hive-router/shared/certs,opt/hivemem/certs,opt/hive-skills/shared,var/lib/hive-iam-keyring/current} "$pki"
printf '{"schemaVersion":2,"host":"hive","machineId":"fake-machine-id"}\n' > "$temporary/restored/recovery/manifest.json"
machine=$(printf 'fake-machine-id' | sha256sum | cut -d ' ' -f1)

# ---- Throwaway authorities: a public root with an intermediate, and the native identity CA. ----
authority() { # DIRECTORY NAME
  "$real_openssl" req -x509 -newkey rsa:2048 -nodes -days 365 -subj "/CN=$2" -addext 'basicConstraints=critical,CA:TRUE' -addext 'keyUsage=critical,keyCertSign,cRLSign' \
    -keyout "$1/ca.key" -out "$1/ca.crt" >/dev/null 2>&1
}
authority "$temporary/public" 'Fake Public Root'
"$real_openssl" req -new -newkey rsa:2048 -nodes -subj '/CN=Fake Public Intermediate' -keyout "$temporary/public/intermediate.key" -out "$temporary/public/intermediate.csr" >/dev/null 2>&1
printf 'basicConstraints=critical,CA:TRUE,pathlen:0\nkeyUsage=critical,keyCertSign,cRLSign\n' > "$temporary/public/intermediate.ext"
"$real_openssl" x509 -req -in "$temporary/public/intermediate.csr" -CA "$temporary/public/ca.crt" -CAkey "$temporary/public/ca.key" -set_serial 0x1001 -days 365 \
  -extfile "$temporary/public/intermediate.ext" -out "$temporary/public/intermediate.crt" >/dev/null 2>&1
authority "$pki" 'Fake Identity Authority'
cp "$pki/ca.crt" "$source_root/opt/hive-iam/certs/ca.crt"
# public_pair DAYS PREFIX: a full chain (leaf, intermediate) for the console name, like tailscale cert writes.
public_pair() {
  "$real_openssl" req -new -newkey rsa:2048 -nodes -subj "/CN=$fqdn" -keyout "$2.key" -out "$2.csr" >/dev/null 2>&1
  printf 'subjectAltName=DNS:%s\nextendedKeyUsage=serverAuth\nkeyUsage=critical,digitalSignature,keyEncipherment\n' "$fqdn" > "$2.ext"
  "$real_openssl" x509 -req -in "$2.csr" -CA "$temporary/public/intermediate.crt" -CAkey "$temporary/public/intermediate.key" -set_serial "0x$("$real_openssl" rand -hex 8)" \
    -days "$1" -extfile "$2.ext" -out "$2.leaf" >/dev/null 2>&1
  cat "$2.leaf" "$temporary/public/intermediate.crt" > "$2.crt"; rm -f "$2.csr" "$2.ext" "$2.leaf"
}
# identity_leaf DAYS KEY OUT: the native CA signs a leaf for KEY with the native names.
identity_leaf() {
  "$real_openssl" req -new -key "$2" -subj /CN=hive -out "$temporary/identity.csr" >/dev/null 2>&1
  printf 'subjectAltName=DNS:hive,DNS:%s,DNS:localhost,IP:127.0.0.1\n' "$fqdn" > "$temporary/identity.ext"
  "$real_openssl" x509 -req -in "$temporary/identity.csr" -CA "$pki/ca.crt" -CAkey "$pki/ca.key" -set_serial "0x$("$real_openssl" rand -hex 8)" -days "$1" \
    -extfile "$temporary/identity.ext" -out "$3" >/dev/null 2>&1
}

# ---- A native installation, as migrate-native leaves it after cutover. ----
public_pair 60 "$source_root/opt/hive-router/shared/certs/server"
"$real_openssl" genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out "$source_root/opt/hive-iam/certs/server.key" >/dev/null 2>&1
identity_leaf 3 "$source_root/opt/hive-iam/certs/server.key" "$source_root/opt/hive-iam/certs/server.crt"
"$real_openssl" req -x509 -newkey rsa:2048 -nodes -days 365 -subj /CN=hive -addext 'subjectAltName=DNS:hive,DNS:localhost' \
  -keyout "$source_root/opt/hivemem/certs/server.key" -out "$source_root/opt/hivemem/certs/server.crt" >/dev/null 2>&1
printf 'API_PORT=4020\nADMIN_PORT=443\nTLS_CERT_PATH=/opt/hive-router/shared/certs/server.crt\nTLS_KEY_PATH=/opt/hive-router/shared/certs/server.key\n' > "$source_root/opt/hive-router/shared/.env"
printf 'PORT=4200\nTLS_CERT_PATH=certs/server.crt\nTLS_KEY_PATH=certs/server.key\n' > "$source_root/opt/hive-iam/.env"
printf 'JWT_ISSUER=hive-iam\n' > "$source_root/var/lib/hive-iam-keyring/current/keyring.env"
printf 'HIVEMEM_WEB_PORT=18443\n' > "$source_root/opt/hivemem/.env"
printf 'HIVE_SKILLS_PORT=4030\nHIVE_SKILLS_TLS_CERT_FILE=/opt/hive-router/shared/certs/server.crt\nHIVE_SKILLS_TLS_KEY_FILE=/opt/hive-router/shared/certs/server.key\n' > "$source_root/opt/hive-skills/shared/.env"
printf '{"services":{}}\n' > "$directory/compose.json"

# ---- Stubs. The served certificate is whatever the ingress would load from its files. ----
cat > "$temporary/bin/openssl" <<STUB
#!/usr/bin/env bash
if [[ "\$1" == s_client ]]; then
  while [[ \$# -gt 0 && "\$1" != -connect ]]; do shift; done
  port=\${2##*:}
  if [[ -f "$temporary/serve-\$port" ]]; then cat "$temporary/serve-\$port"
  elif [[ -f "$temporary/stale-\$port" ]]; then cat "$temporary/stale-\$port"
  elif [[ "\$port" == 443 ]]; then cat "$ingress/console.crt"; else cat "$ingress/native/\$port.crt"; fi
  exit 0
fi
# Simulates the identity leaf crossing its 7-day mark during a run: the first check says "not due".
if [[ -e "$temporary/due-late" && "\$*" == "x509 -in $ingress/native/4200.crt -noout -checkend 604800" ]]; then rm -f "$temporary/due-late"; exit 0; fi
exec "$real_openssl" "\$@"
STUB
# Simulates a run killed right after writing one file (named in kill-after-mv).
cat > "$temporary/bin/mv" <<STUB
#!/usr/bin/env bash
/bin/mv "\$@" || exit
if [[ -e "$temporary/kill-after-mv" && "\${!#}" == "\$(cat "$temporary/kill-after-mv")" ]]; then rm -f "$temporary/kill-after-mv"; kill -9 "\$PPID"; fi
STUB
cat > "$temporary/bin/docker" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$temporary/docker.calls"
# What an ingress served before a restart (stale-PORT) ends with the restart.
[[ "\$*" != *'restart ingress'* ]] || rm -f "$temporary"/stale-*
# What an ingress serves only after its next restart (post-restart-PORT).
if [[ "\$*" == *'restart ingress'* ]]; then for file in "$temporary"/post-restart-*; do [[ -f "\$file" ]] && mv "\$file" "$temporary/serve-\${file##*post-restart-}"; done; fi
if [[ "\$*" == *'restart ingress'* && -e "$temporary/kill-at-restart" ]]; then rm -f "$temporary/kill-at-restart"; kill -9 "\$PPID"; fi
[[ "\$*" != *'restart ingress'* || ! -e "$temporary/fail-restart" ]]
STUB
cat > "$temporary/tailscale/tailscale" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$temporary/tailscale.calls"
case "\$1" in
  status) [[ ! -e "$temporary/tailscale/down" ]] || exit 1; printf '{"Self":{"DNSName":"%s."},"CertDomains":["%s"]}\n' "$fqdn" "$fqdn";;
  cert)
    if [[ "\$2" == --help ]]; then
      printf 'USAGE\n  tailscale cert [flags] <domain>\n  --cert-file string\n  --key-file string\n'
      [[ -e "$temporary/tailscale/old" ]] || printf '  --min-validity duration\n'
      exit 0
    fi
    shift
    while [[ \$# -gt 1 ]]; do
      case "\$1" in --cert-file) cp "$temporary/tailscale/next.crt" "\$2"; shift;; --key-file) cp "$temporary/tailscale/next.key" "\$2"; shift;; esac
      shift
    done;;
esac
STUB
chmod 700 "$temporary/bin/openssl" "$temporary/bin/mv" "$temporary/bin/docker" "$temporary/tailscale/tailscale"

jq -n --arg directory "$directory" --arg root "$source_root" --arg machine "$machine" --arg user "$user" --arg trust "$temporary/public/ca.crt" \
  --arg template "$(base64 -w0 "$ROOT/deployment/Caddyfile")" '
  {directory:$directory,installation:"primary",host:"control",action:"native-tls-refresh",plan:("a"*64),origin:"https://hive.example.com",placements:{},
   console:{httpsPort:443,nativeListeners:[{port:4020,component:"emberpath"},{port:4200,component:"oathweave"},{port:18443,component:"hivemem"},{port:4030,component:"hiveskills"}]},
   nativeMigration:{schema:1,rehearsal:true,expectedHost:"hive",machineIdSHA256:$machine,verifyExtraTrustFile:$trust,source:{root:$root,serviceManager:"command",controlCommand:"/bin/true"}},
   bootstrapServiceUsers:{ingress:$user},ingressTemplate:$template}' > "$temporary/input.json"
# refresh [PATH_PREFIX]: one tls-refresh; its JSON result goes to result.json, its log to refresh.log.
refresh() {
  : > "$temporary/docker.calls"
  jq -c . "$temporary/input.json" | PATH="${1:-}$temporary/bin:$PATH" bash "$ROOT/scripts/suite/migrate-native-host.sh" > "$temporary/result.json" 2> "$temporary/refresh.log"
}
refused() { # MESSAGE [PATH_PREFIX]
  if refresh "${2:-}"; then fail "tls-refresh was accepted; expected: $1"; fi
  grep -qF -- "$1" "$temporary/refresh.log" || { cat "$temporary/refresh.log" >&2; fail "Expected refusal: $1"; }
}
restarted() { grep -q 'restart ingress' "$temporary/docker.calls"; }
snapshot() { (cd "$directory/config" && find . -type f ! -path './.migration/secrets/*' -print0 | sort -z | xargs -0 sha256sum); }
fingerprint() { "$real_openssl" x509 -in "$1" -noout -fingerprint -sha256; }
pubkey() { "$real_openssl" x509 -in "$1" -noout -pubkey; }

# ---- Native files present: copies the native certificates, renews the identity leaf, restarts. ----
native_leaf=$(sha256sum < "$source_root/opt/hive-iam/certs/server.crt")
refresh || { cat "$temporary/refresh.log" >&2; fail 'tls-refresh with the native files present'; }
jq -e '.source=="native" and .ingressRestarted==true and (.served|map(.port)|sort)==[443,4020,4030,4200,18443]' "$temporary/result.json" >/dev/null || fail 'Native refresh result'
restarted || fail 'A native refresh restarts the ingress'
for port in 443 4020 4030; do cmp -s "$ingress/native/$port.crt" "$source_root/opt/hive-router/shared/certs/server.crt" || fail "Port $port has the native console pair"; done
cmp -s "$ingress/console.crt" "$source_root/opt/hive-router/shared/certs/server.crt" || fail 'The console certificate is the native one'
[[ $(sha256sum < "$source_root/opt/hive-iam/certs/server.crt") == "$native_leaf" ]] || fail 'Native files are never changed'
"$real_openssl" x509 -in "$ingress/native/4200.crt" -noout -checkend 2000000 >/dev/null || fail 'The identity copy is renewed'
jq -e '.schema==1 and (.nativeFiles|index("/opt/hive-skills/shared/.env")!=null) and (.listeners|map(.port)|sort)==[443,4020,4030,4200,18443]' "$directory/migration/native-tls.json" >/dev/null ||
  fail 'A native refresh records the native files it read'
# A served certificate that is not the installed one fails the check, and so does an expiring one.
cp "$ingress/console.crt" "$temporary/serve-18443"
refused 'port 18443 presents another certificate'
public_pair 3 "$temporary/expiring"; cp "$temporary/expiring.crt" "$temporary/serve-4020"; rm -f "$temporary/serve-18443"
refused 'port 4020 presents a certificate that expires within 7 days'
rm -f "$temporary/serve-4020"
"$real_openssl" x509 -in "$ingress/native/4030.crt" -out "$temporary/serve-4030"
refused 'port 4030 presents a chain that does not verify to a trusted root'
! grep -q 'port 4030 presents another certificate' "$temporary/refresh.log" || fail 'The leaf without its intermediate is still the installed certificate'
rm -f "$temporary/serve-4030"
refresh || { cat "$temporary/refresh.log" >&2; fail 'The served check passes again'; }

# Both states refuse beside another controller command or a held transaction.
printf '{"phase":"activating"}\n' > "$directory/transaction.json"
refused 'A suite transaction is held; recover it first'
printf '{"phase":"complete"}\n' > "$directory/transaction.json"
exec 8> "$directory/controller.lock"; flock 8
refused 'Another controller holds this host'
exec 8>&-

# What a native refresh generates, for the retired regeneration below.
cp "$ingress/native-routes.caddy" "$temporary/routes.native"; cp "$ingress/native-listeners.caddy" "$temporary/listeners.native"
grep -q '^:4200 {' "$temporary/listeners.native" && ! grep -q '^:443 {' "$temporary/listeners.native" || fail 'The native listener file'

# ---- The owner archives and removes the native files; the CA directory stays. ----
mkdir "$temporary/archived"
for path in opt/hive-router opt/hive-iam opt/hivemem opt/hive-skills var/lib/hive-iam-keyring; do mkdir -p "$temporary/archived/$(dirname "$path")"; mv "$source_root/$path" "$temporary/archived/$path"; done

# Nothing due: no change, no restart, no backup.
before=$(snapshot)
refresh || { cat "$temporary/refresh.log" >&2; fail 'tls-refresh with the native files retired'; }
jq -e '.source=="retired" and .changedPorts==[] and .regenerated==[] and .ingressRestarted==false and .backup==null and (.served|length)==5' "$temporary/result.json" >/dev/null || fail 'Retired refresh with nothing due'
! restarted || fail 'Nothing changed, so the ingress must not restart'
[[ "$(snapshot)" == "$before" ]] || fail 'Nothing was due, yet a file changed'
[[ ! -d "$directory/migration/tls-backups" ]] || fail 'Nothing changed, yet a backup was taken'

# The identity leaf is due: the native CA renews it with the same subject, names and key.
old_identity="$temporary/old-4200.crt"
identity_leaf 3 "$ingress/native/4200.key" "$old_identity"
cp "$old_identity" "$ingress/native/4200.crt"
refresh || { cat "$temporary/refresh.log" >&2; fail 'Retired refresh with the identity leaf due'; }
jq -e '.source=="retired" and .changedPorts==[4200] and .ingressRestarted==true and (.backup|startswith("migration/tls-backups/"))' "$temporary/result.json" >/dev/null || fail 'Identity renewal result'
restarted || fail 'The renewed identity leaf needs an ingress restart'
"$real_openssl" x509 -in "$ingress/native/4200.crt" -noout -checkend $((29*86400)) >/dev/null || fail 'The identity leaf is renewed for 30 days'
"$real_openssl" verify -CAfile "$pki/ca.crt" -verify_hostname "$fqdn" "$ingress/native/4200.crt" >/dev/null || fail 'The renewed leaf has the native CA and names'
[[ $(pubkey "$ingress/native/4200.crt") == "$(pubkey "$old_identity")" ]] || fail 'The renewed leaf keeps its key'
[[ $("$real_openssl" x509 -in "$ingress/native/4200.crt" -noout -subject) == "$("$real_openssl" x509 -in "$old_identity" -noout -subject)" ]] || fail 'The renewed leaf keeps its subject'
cmp -s "$ingress/native/4200.crt" "$directory/config/.migration/identity-leaf.pem" || fail 'The renewed leaf is kept with the suite configuration'
backup="$directory/$(jq -r .backup "$temporary/result.json")"
cmp -s "$backup/config_ingress_native_4200.crt" "$old_identity" || fail 'The replaced identity leaf is in the backup'
[[ $(stat -c %a "$ingress/native/4200.crt") == 600 && $(stat -c %a "$backup") == 700 ]] || fail 'Copies and backups stay owner-only'

# Idempotent: the same run again changes nothing.
before=$(snapshot)
refresh || { cat "$temporary/refresh.log" >&2; fail 'Repeated retired refresh'; }
jq -e '.changedPorts==[] and .ingressRestarted==false' "$temporary/result.json" >/dev/null && ! restarted && [[ "$(snapshot)" == "$before" ]] || fail 'A repeated refresh is not a no-op'

# Route and listener files that differ from what this controller generates (an earlier release
# wrote them, or one was removed) are regenerated from the record, backed up, and served.
printf '# written by an earlier controller\n' >> "$ingress/native-routes.caddy"; cp "$ingress/native-routes.caddy" "$temporary/routes.old"
rm -f "$ingress/native-listeners.caddy"
refresh || { cat "$temporary/refresh.log" >&2; fail 'Retired refresh regenerating the ingress fragments'; }
jq -e '.changedPorts==[] and .regenerated==["native-listeners.caddy","native-routes.caddy"] and .ingressRestarted==true and (.backup|startswith("migration/tls-backups/"))' "$temporary/result.json" >/dev/null || { cat "$temporary/result.json" >&2; fail 'Fragment regeneration result'; }
cmp -s "$ingress/native-routes.caddy" "$temporary/routes.native" && cmp -s "$ingress/native-listeners.caddy" "$temporary/listeners.native" || fail 'The regenerated fragments are what a native refresh writes'
backup="$directory/$(jq -r .backup "$temporary/result.json")"
cmp -s "$backup/config_ingress_native-routes.caddy" "$temporary/routes.old" && grep -q 'native-listeners.caddy	-$' "$backup/manifest.tsv" || fail 'The replaced fragment is in the backup, and the missing one is recorded as new'
[[ $(stat -c %u "$ingress/native-listeners.caddy") == "$(stat -c %u "$ingress")" && $(stat -c %a "$ingress/native-listeners.caddy") == 600 ]] || fail 'A new fragment belongs to the ingress directory owner, owner-only'
refresh && jq -e '.regenerated==[] and .ingressRestarted==false' "$temporary/result.json" >/dev/null && ! restarted || fail 'Regenerated fragments are not regenerated again'
# A failed restart after a regeneration restores the previous fragments.
cp "$temporary/routes.old" "$ingress/native-routes.caddy"; before=$(snapshot)
touch "$temporary/fail-restart"
refused 'the previous files were restored from migration/tls-backups/'
rm -f "$temporary/fail-restart"
[[ "$(snapshot)" == "$before" ]] || fail 'A failed regeneration must leave the previous fragments in place'
refresh && jq -e '.regenerated==["native-routes.caddy"]' "$temporary/result.json" >/dev/null || fail 'The regeneration then succeeds'
# A record naming another service behind a port is refused before anything changes.
cp "$directory/migration/native-tls.json" "$temporary/record.json"
jq '.listeners|=map(if .port==4020 then .upstream="hivemem:18790" else . end)' "$temporary/record.json" > "$directory/migration/native-tls.json"
before=$(snapshot)
refused 'names hivemem:18790 behind port 4020, where this controller serves emberpath:4020'
[[ "$(snapshot)" == "$before" ]] && ! restarted || fail 'A refused regeneration changed something'
cp "$temporary/record.json" "$directory/migration/native-tls.json"
# So is a port that is not a port number, before anything is written.
cp "$temporary/input.json" "$temporary/input.kept"
for bad in '"4020; :9 {"' 70000 0 4020.5; do
  jq --argjson bad "$bad" '.console.nativeListeners|=map(if .port==4020 then .port=$bad else . end)' "$temporary/input.kept" > "$temporary/input.json"
  printf '# stale\n' >> "$ingress/native-listeners.caddy"; before=$(snapshot)
  refused 'is not a port number'
  [[ "$(snapshot)" == "$before" ]] && ! restarted || fail "A listener port $bad changed something"
  cp "$temporary/listeners.native" "$ingress/native-listeners.caddy"
done
cp "$temporary/input.kept" "$temporary/input.json"
# A failure that was there before the fragments changed is not undone: the fragments stay, and the
# next run changes nothing instead of writing, restarting and restoring them again.
"$real_openssl" req -x509 -newkey rsa:2048 -nodes -days 3 -subj /CN=hive -addext 'subjectAltName=DNS:hive,DNS:localhost' -keyout "$temporary/memory-short.key" -out "$temporary/memory-short.crt" >/dev/null 2>&1
cp "$ingress/native/18443.crt" "$temporary/memory.crt.kept"; cp "$ingress/native/18443.key" "$temporary/memory.key.kept"
cp "$temporary/memory-short.crt" "$ingress/native/18443.crt"; cp "$temporary/memory-short.key" "$ingress/native/18443.key"
printf '# written by an earlier controller\n' >> "$ingress/native-routes.caddy"
refused 'port 18443 presents a certificate that expires within 7 days'
grep -q 'they are kept' "$temporary/refresh.log" || fail 'A pre-existing failure was not reported as such'
cmp -s "$ingress/native-routes.caddy" "$temporary/routes.native" && [[ $(grep -c 'restart ingress' "$temporary/docker.calls") == 1 ]] || fail 'A pre-existing failure undid the regenerated fragments'
[[ ! -e "$directory/migration/tls-pending.json" ]] || fail 'A kept change left its marker'
refused 'port 18443 presents a certificate that expires within 7 days'
! restarted || fail 'A pre-existing failure restarts the ingress on every run'
cp "$temporary/memory.crt.kept" "$ingress/native/18443.crt"; cp "$temporary/memory.key.kept" "$ingress/native/18443.key"
# A failure that appears only after the fragments changed restores them.
printf '# written by an earlier controller\n' >> "$ingress/native-routes.caddy"; before=$(snapshot)
cp "$ingress/console.crt" "$temporary/post-restart-18443"
refused 'the previous files were restored from migration/tls-backups/'
rm -f "$temporary/serve-18443" "$temporary/post-restart-18443"
[[ "$(snapshot)" == "$before" ]] || fail 'A failure caused by the regeneration must restore the previous fragments'
refresh && jq -e '.regenerated==["native-routes.caddy"]' "$temporary/result.json" >/dev/null || { cat "$temporary/refresh.log" >&2; fail 'The regeneration then succeeds'; }

# The console pair is due, and this host cannot renew it: a warning, nothing changes.
public_pair 10 "$temporary/due"
for port in 443 4020 4030; do cp "$temporary/due.crt" "$ingress/native/$port.crt"; cp "$temporary/due.key" "$ingress/native/$port.key"; done
cp "$temporary/due.crt" "$ingress/console.crt"; cp "$temporary/due.key" "$ingress/console.key"
before=$(snapshot)
refresh || { cat "$temporary/refresh.log" >&2; fail 'A due console pair without Tailscale'; }
grep -q 'cannot renew it with tailscale cert' "$temporary/refresh.log" && ! restarted && [[ "$(snapshot)" == "$before" ]] || fail 'A pair this host cannot renew must be reported and left alone'

# With Tailscale: one new pair for every port that served the old one, and for the console.
public_pair 80 "$temporary/tailscale/next"
refresh "$temporary/tailscale:" || { cat "$temporary/refresh.log" >&2; fail 'Retired refresh with the console pair due'; }
jq -e '.changedPorts==[443,4020,4030] and .ingressRestarted==true' "$temporary/result.json" >/dev/null || fail 'Console pair renewal result'
grep -q "^cert --cert-file .* --key-file .* --min-validity 528h $fqdn\$" "$temporary/tailscale.calls" || fail 'tailscale cert was asked for a new certificate for the console name'
for port in 443 4020 4030; do cmp -s "$ingress/native/$port.crt" "$temporary/tailscale/next.crt" && cmp -s "$ingress/native/$port.key" "$temporary/tailscale/next.key" || fail "Port $port has the renewed pair"; done
cmp -s "$ingress/console.crt" "$temporary/tailscale/next.crt" && cmp -s "$ingress/console.key" "$temporary/tailscale/next.key" || fail 'The console certificate follows the renewed pair'
backup="$directory/$(jq -r .backup "$temporary/result.json")"
cmp -s "$backup/config_ingress_console.crt" "$temporary/due.crt" && cmp -s "$backup/config_ingress_native_4030.key" "$temporary/due.key" || fail 'The replaced pair is in the backup'
cmp -s "$ingress/native/4200.crt" "$directory/config/.migration/identity-leaf.pem" || fail 'The identity leaf was not due and stays'
refresh "$temporary/tailscale:" && jq -e '.changedPorts==[] and .ingressRestarted==false' "$temporary/result.json" >/dev/null && ! restarted || fail 'A renewed pair is not renewed again'
renewed_pair=$(snapshot)

# Due again, and the stubs below stand for problems that must not fail a run with over 7 days left.
due_pair() { for port in 443 4020 4030; do cp "$temporary/due.crt" "$ingress/native/$port.crt"; cp "$temporary/due.key" "$ingress/native/$port.key"; done; cp "$temporary/due.crt" "$ingress/console.crt"; cp "$temporary/due.key" "$ingress/console.key"; }
due_pair; before=$(snapshot)
# An older tailscale without --min-validity returns its cached certificate: not renewed yet.
touch "$temporary/tailscale/old"; cp "$temporary/tailscale/next.crt" "$temporary/next.crt.kept"; cp "$temporary/tailscale/next.key" "$temporary/next.key.kept"
cp "$temporary/due.crt" "$temporary/tailscale/next.crt"; cp "$temporary/due.key" "$temporary/tailscale/next.key"; : > "$temporary/tailscale.calls"
refresh "$temporary/tailscale:" || { cat "$temporary/refresh.log" >&2; fail 'A cached Tailscale certificate with over 7 days left failed the run'; }
jq -e '.changedPorts==[] and (.warnings|any(test("still expires within 21 days.*not renewed yet")))' "$temporary/result.json" >/dev/null && ! restarted && [[ "$(snapshot)" == "$before" ]] || fail 'A cached Tailscale certificate is reported and changes nothing'
! grep -q -- --min-validity "$temporary/tailscale.calls" || fail 'A tailscale without --min-validity was given it'
grep -q 'Warning: tailscale cert returned' "$temporary/refresh.log" || fail 'The warning is in the log too'
rm -f "$temporary/tailscale/old"; mv "$temporary/next.crt.kept" "$temporary/tailscale/next.crt"; mv "$temporary/next.key.kept" "$temporary/tailscale/next.key"
# tailscaled down is not "no Tailscale": its own warning, and still no failure.
touch "$temporary/tailscale/down"
refresh "$temporary/tailscale:" || { cat "$temporary/refresh.log" >&2; fail 'tailscaled down with over 7 days left failed the run'; }
jq -e '.changedPorts==[] and (.warnings|any(test("tailscale status failed")))' "$temporary/result.json" >/dev/null && ! restarted || fail 'tailscaled down must be its own warning'
rm -f "$temporary/tailscale/down"

# Killed after writing every file, before the restart: the rerun restarts and checks.
touch "$temporary/kill-at-restart"
if ( refresh "$temporary/tailscale:" ) 2>/dev/null; then fail 'The killed run succeeded'; fi
jq -e '.phase=="written" and .ports==[443,4020,4030]' "$directory/migration/tls-pending.json" >/dev/null || fail 'A written change is marked pending'
refresh "$temporary/tailscale:" || { cat "$temporary/refresh.log" >&2; fail 'The rerun after a run killed before the restart'; }
jq -e '.recovered==true and .changedPorts==[443,4020,4030] and .ingressRestarted==true' "$temporary/result.json" >/dev/null && restarted || fail 'The rerun finishes the restart and the served check'
[[ ! -e "$directory/migration/tls-pending.json" && "$(snapshot)" == "$renewed_pair" ]] || fail 'The rerun converges on the renewed pair and clears the marker'

# Killed between port 443's key and certificate: the rerun restores the backup.
due_pair; before=$(snapshot)
printf '%s' "$ingress/native/443.key" > "$temporary/kill-after-mv"
if ( refresh "$temporary/tailscale:" ) 2>/dev/null; then fail 'The killed run succeeded'; fi
jq -e '.phase=="writing"' "$directory/migration/tls-pending.json" >/dev/null || fail 'An unfinished change is marked pending'
cmp -s "$ingress/native/443.key" "$temporary/tailscale/next.key" && cmp -s "$ingress/native/443.crt" "$temporary/due.crt" || fail 'The run was not killed between the key and the certificate'
pending_backup=$(jq -r '.backup|sub(".*/migration/";"migration/")' "$directory/migration/tls-pending.json")
# Without the marker, a mismatched pair points at the backup.
mv "$directory/migration/tls-pending.json" "$temporary/pending.json"
refused "config/ingress/native/443.crt and its key are not a pair; the most recent tls-refresh backup is $pending_backup"
mv "$temporary/pending.json" "$directory/migration/tls-pending.json"
refresh || { cat "$temporary/refresh.log" >&2; fail 'The rerun after a run killed while writing'; }
grep -q "stopped while writing; restoring the previous files from $pending_backup" "$temporary/refresh.log" || fail 'The rerun says it restores'
jq -e '.recovered==true and .changedPorts==[] and (.warnings|any(test("was undone")))' "$temporary/result.json" >/dev/null || fail 'The rerun reports the undone change'
[[ ! -e "$directory/migration/tls-pending.json" && "$(snapshot)" == "$before" ]] || fail 'The rerun restores every file of the unfinished change'
refresh "$temporary/tailscale:" && jq -e '.changedPorts==[443,4020,4030]' "$temporary/result.json" >/dev/null && [[ "$(snapshot)" == "$renewed_pair" ]] || fail 'The renewal then succeeds'

# The console and the ports serving its pair must carry the origin's name, never the short one.
cp -a "$ingress" "$temporary/ingress.kept"
"$real_openssl" req -x509 -newkey rsa:2048 -nodes -days 365 -subj /CN=hive -addext 'subjectAltName=DNS:hive' -keyout "$temporary/short.key" -out "$temporary/short.crt" >/dev/null 2>&1
for port in 443 4020 4030; do cp "$temporary/short.crt" "$ingress/native/$port.crt"; cp "$temporary/short.key" "$ingress/native/$port.key"; done
cp "$temporary/short.crt" "$ingress/console.crt"; cp "$temporary/short.key" "$ingress/console.key"
refused "port 443 presents a certificate that is not valid for $fqdn"
grep -q "port 4030 presents a certificate that is not valid for $fqdn" "$temporary/refresh.log" || fail 'A port serving the console pair must carry the origin name'
jq -e '.listeners|length==5' "$directory/migration/native-tls.json" >/dev/null || fail 'Record'
rm -rf "$ingress"; mv "$temporary/ingress.kept" "$ingress"

# Installed files that are not served (an ingress that missed a restart): one restart, then pass.
cp "$temporary/due.crt" "$temporary/stale-4020"
refresh || { cat "$temporary/refresh.log" >&2; fail 'A stale served certificate after one restart'; }
jq -e '.changedPorts==[] and .ingressRestarted==true' "$temporary/result.json" >/dev/null && [[ $(grep -c 'restart ingress' "$temporary/docker.calls") == 1 ]] || fail 'A stale served certificate gets exactly one restart'

# The identity leaf turns due during the run: it is renewed before the served check.
identity_leaf 3 "$ingress/native/4200.key" "$ingress/native/4200.crt"
touch "$temporary/due-late"
refresh || { cat "$temporary/refresh.log" >&2; fail 'An identity leaf that turned due during the run failed it'; }
[[ ! -e "$temporary/due-late" ]] || fail 'The simulated first check was not used'
jq -e '.changedPorts==[4200]' "$temporary/result.json" >/dev/null || fail 'The identity leaf is rechecked before the served check'

# Old backups hold old private keys: five newest are kept, and none older than 90 days.
for index in 1 2 3 4 5 6 7; do mkdir -p "$directory/migration/tls-backups/20260101T00000${index}Z.test"; done
touch -d '100 days ago' "$directory/migration/tls-backups"/*.test
identity_leaf 3 "$ingress/native/4200.key" "$ingress/native/4200.crt"
refresh || { cat "$temporary/refresh.log" >&2; fail 'A renewal with old backups'; }
kept=$(find "$directory/migration/tls-backups" -mindepth 1 -maxdepth 1 -type d | wc -l)
latest=$(jq -r .backup "$temporary/result.json")
[[ $kept -le 5 && -d "$directory/$latest" ]] && ! find "$directory/migration/tls-backups" -mindepth 1 -maxdepth 1 -name '*.test' | grep -q . || fail "Backups were not pruned ($kept kept)"

# A failure after the backup restores every replaced file.
identity_leaf 3 "$ingress/native/4200.key" "$ingress/native/4200.crt"
before=$(snapshot)
touch "$temporary/fail-restart"
refused 'the previous files were restored from migration/tls-backups/'
rm -f "$temporary/fail-restart"
[[ "$(snapshot)" == "$before" ]] || fail 'A failed restart must leave the previous files in place'
[[ $(grep -c 'restart ingress' "$temporary/docker.calls") == 2 ]] || fail 'After restoring, the ingress restarts with the previous files'

# A missing CA is refused before anything changes.
mv "$pki" "$temporary/pki-away"
refused 'Neither source can refresh the certificates here: the native files are retired, and the native CA'
[[ "$(snapshot)" == "$before" ]] && ! restarted || fail 'A refused refresh changed something'
mv "$temporary/pki-away" "$pki"
# So is a CA that did not issue the identity leaf, and a missing suite copy.
mv "$pki" "$temporary/pki-real"; mkdir "$pki"; authority "$pki" 'Another Authority'
refused 'was not issued by the native CA'
rm -rf "$pki"; mv "$temporary/pki-real" "$pki"
mv "$ingress/native/18443.key" "$temporary/memory.key"
refused 'config/ingress/native/18443.key is missing'
mv "$temporary/memory.key" "$ingress/native/18443.key"
[[ "$(snapshot)" == "$before" ]] || fail 'Refusals changed something'

# Partly removed native files are refused: neither source is complete.
mkdir -p "$source_root/opt/hive-router/shared"; cp "$temporary/archived/opt/hive-router/shared/.env" "$source_root/opt/hive-router/shared/.env"
refused 'Some native files are gone while others remain (missing: /opt/hive-iam/.env /opt/hive-skills/shared/.env /opt/hivemem/.env)'
rm -rf "$source_root/opt/hive-router"
# A record whose ports differ from the configuration says how to recover.
cp "$directory/migration/native-tls.json" "$temporary/record.json"
jq '.listeners|=map(select(.port!=18443))' "$temporary/record.json" > "$directory/migration/native-tls.json"
refused 'remove it and run tls-refresh again: without it, the configuration decides'
cp "$temporary/record.json" "$directory/migration/native-tls.json"

# Without the record (an installation retired before this release), the files themselves decide.
rm -f "$directory/migration/native-tls.json"
refresh || { cat "$temporary/refresh.log" >&2; fail 'Retired refresh without the certificate record'; }
jq -e '.source=="retired" and .changedPorts==[4200] and .regenerated==[] and (.served|map(.port)|sort)==[443,4020,4030,4200,18443]' "$temporary/result.json" >/dev/null || fail 'Retired refresh from the configuration'
cmp -s "$ingress/native-listeners.caddy" "$temporary/listeners.native" || fail 'The configuration derives the same listeners as the record'
refresh && jq -e '.changedPorts==[]' "$temporary/result.json" >/dev/null && ! restarted || fail 'Repeated refresh without the record'
printf 'migrate-native tls-refresh tests passed\n'
