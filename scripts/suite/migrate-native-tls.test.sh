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
  elif [[ "\$port" == 443 ]]; then cat "$ingress/console.crt"; else cat "$ingress/native/\$port.crt"; fi
  exit 0
fi
exec "$real_openssl" "\$@"
STUB
cat > "$temporary/bin/docker" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$temporary/docker.calls"
[[ "\$*" != *'restart ingress'* || ! -e "$temporary/fail-restart" ]]
STUB
cat > "$temporary/tailscale/tailscale" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$temporary/tailscale.calls"
case "\$1" in
  status) printf '{"Self":{"DNSName":"%s."},"CertDomains":["%s"]}\n' "$fqdn" "$fqdn";;
  cert) cp "$temporary/tailscale/next.crt" "\$3"; cp "$temporary/tailscale/next.key" "\$5";;
esac
STUB
chmod 700 "$temporary/bin/openssl" "$temporary/bin/docker" "$temporary/tailscale/tailscale"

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

# ---- The owner archives and removes the native files; the CA directory stays. ----
mkdir "$temporary/archived"
for path in opt/hive-router opt/hive-iam opt/hivemem opt/hive-skills var/lib/hive-iam-keyring; do mkdir -p "$temporary/archived/$(dirname "$path")"; mv "$source_root/$path" "$temporary/archived/$path"; done

# Nothing due: no change, no restart, no backup.
before=$(snapshot)
refresh || { cat "$temporary/refresh.log" >&2; fail 'tls-refresh with the native files retired'; }
jq -e '.source=="retired" and .changedPorts==[] and .ingressRestarted==false and .backup==null and (.served|length)==5' "$temporary/result.json" >/dev/null || fail 'Retired refresh with nothing due'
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
grep -q "^cert --cert-file .* --key-file .* $fqdn\$" "$temporary/tailscale.calls" || fail 'tailscale cert was asked for the console name'
for port in 443 4020 4030; do cmp -s "$ingress/native/$port.crt" "$temporary/tailscale/next.crt" && cmp -s "$ingress/native/$port.key" "$temporary/tailscale/next.key" || fail "Port $port has the renewed pair"; done
cmp -s "$ingress/console.crt" "$temporary/tailscale/next.crt" && cmp -s "$ingress/console.key" "$temporary/tailscale/next.key" || fail 'The console certificate follows the renewed pair'
backup="$directory/$(jq -r .backup "$temporary/result.json")"
cmp -s "$backup/config_ingress_console.crt" "$temporary/due.crt" && cmp -s "$backup/config_ingress_native_4030.key" "$temporary/due.key" || fail 'The replaced pair is in the backup'
cmp -s "$ingress/native/4200.crt" "$directory/config/.migration/identity-leaf.pem" || fail 'The identity leaf was not due and stays'
refresh "$temporary/tailscale:" && jq -e '.changedPorts==[] and .ingressRestarted==false' "$temporary/result.json" >/dev/null && ! restarted || fail 'A renewed pair is not renewed again'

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

# Without the record (an installation retired before this release), the files themselves decide.
rm -f "$directory/migration/native-tls.json"
refresh || { cat "$temporary/refresh.log" >&2; fail 'Retired refresh without the certificate record'; }
jq -e '.source=="retired" and .changedPorts==[4200] and (.served|map(.port)|sort)==[443,4020,4030,4200,18443]' "$temporary/result.json" >/dev/null || fail 'Retired refresh from the configuration'
refresh && jq -e '.changedPorts==[]' "$temporary/result.json" >/dev/null && ! restarted || fail 'Repeated refresh without the record'
printf 'migrate-native tls-refresh tests passed\n'
