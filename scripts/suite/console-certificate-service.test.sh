#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
source "$ROOT/scripts/suite/console-certificate-service.sh"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
fail() { printf 'certificate service test: %s\n' "$*" >&2; exit 1; }
owner=$(id -u)
unit="$work/renewal.service" config="$work/installation.json"
old=/opt/hive-releases/2.4.1 new=/opt/hive-releases/2.4.2
plan() { hive_certificate_service_plan "$unit" "$config" "$new" "$owner"; }
refused() { local status=0; plan > "$work/planned" || status=$?; [[ "$status" == "$1" ]] || fail "expected status $1, got $status"; }
refused 10
for flags in ' --owner deploy' ' --no-tailscale'; do
  # A unit an earlier release installed ran its checkout unchecked; a rebind adds the check.
  hive_certificate_service_text "$old" "$config" "$flags" legacy > "$unit"
  chmod 0644 "$unit"
  ! grep -q '^ExecStartPre=' "$unit" || fail 'the earlier template is not what earlier releases installed'
  plan > "$work/planned" || fail 'a unit of an earlier release was refused'
  cmp -s "$work/planned" <(hive_certificate_service_text "$new" "$config" "$flags") || fail 'a unit of an earlier release was not rebound with the controller check'
  hive_certificate_service_text "$old" "$config" "$flags" > "$unit"
  [[ $(grep -n '^ExecStartPre=/usr/bin/sha256sum --check --quiet --strict /etc/systemd/system/hive-console-certificate.sha256$' "$unit" | cut -d: -f1) -lt $(grep -n '^ExecStart=' "$unit" | cut -d: -f1) ]] || fail 'the service does not check its controller before it runs'
  before=$(sha256sum "$unit")
  plan > "$work/planned" || fail 'legacy managed unit refused'
  cmp -s "$work/planned" <(hive_certificate_service_text "$new" "$config" "$flags") || fail 'renewal options were not retained'
  [[ $(sha256sum "$unit") == "$before" ]] || fail 'planning changed the service'
  hive_certificate_service_plan "$unit" /opt/other/installation.json "$new" "$owner" > "$work/other" && fail 'another installation was selected'
  [[ ! -s "$work/other" ]] || fail 'another installation produced replacement content'
  hive_certificate_service_text "$new" "$config" "$flags" > "$unit"
  cmp -s "$unit" <(plan) || fail 'same-release repeat is not a no-op'
done
hive_certificate_service_text "$old" "$config" ' --owner deploy' > "$unit"
mkdir "$unit.d"; refused 20; rmdir "$unit.d"
printf 'Environment=CUSTOM_OPTION=example\n' >> "$unit"
refused 20
hive_certificate_service_text "$old" "$config" ' --owner deploy' > "$unit"
printf '\n' >> "$unit"
refused 20
hive_certificate_service_text "$old" "$config" ' --owner deploy' > "$unit"
chmod 0664 "$unit"; refused 20; chmod 0644 "$unit"
hive_certificate_service_plan "$unit" "$config" "$new" "$((owner+1))" >/dev/null && fail 'wrong ownership was accepted'
mv "$unit" "$work/original"; ln -s "$work/original" "$unit"; refused 20
rm "$unit"; ln -s /dev/null "$unit"; refused 20
rm "$unit"; mkdir "$unit"; refused 20

# The record the service checks before each run: every controller file the checkout declares,
# read from its literal list. A changed, missing or linked file fails the check.
checkout="$work/checkout"
mkdir -p "$checkout/scripts/suite"
printf '#!/usr/bin/env bash\n' > "$checkout/hive.sh"
printf '#!/usr/bin/env bash\n# renew\n' > "$checkout/scripts/console-certificate.sh"
printf "hive_runtime_files() {\n  printf '%%s\\\\n' hive.sh \\\\\n    scripts/suite/controller.sh scripts/console-certificate.sh\n}\n" > "$checkout/scripts/suite/controller.sh"
grep -qF "  printf '%s\\n' hive.sh \\" "$checkout/scripts/suite/controller.sh" || fail 'fixture controller list'
hive_certificate_pins "$checkout" > "$work/pins" || fail 'the controller files of a checkout could not be recorded'
[[ $(wc -l < "$work/pins") == 3 ]] && grep -q "  $checkout/scripts/console-certificate.sh\$" "$work/pins" || fail 'the record does not name every controller file by its absolute path'
sha256sum --check --quiet --strict "$work/pins" || fail 'an unchanged checkout failed its check'
printf 'id\n' >> "$checkout/scripts/console-certificate.sh"
! sha256sum --check --quiet --strict "$work/pins" >/dev/null 2>&1 || fail 'a changed renewal script passed the check'
hive_certificate_pins "$checkout" > "$work/pins"
printf '\n' >> "$checkout/hive.sh"
! sha256sum --check --quiet --strict "$work/pins" >/dev/null 2>&1 || fail 'a changed controller passed the check'
hive_certificate_pins "$checkout" > "$work/pins"
rm "$checkout/hive.sh"
! sha256sum --check --quiet --strict "$work/pins" >/dev/null 2>&1 || fail 'a missing controller file passed the check'
! hive_certificate_pins "$checkout" > /dev/null || fail 'a checkout with a missing controller file was recorded'
ln -s /bin/true "$checkout/hive.sh"
! hive_certificate_pins "$checkout" > /dev/null || fail 'a linked controller file was recorded'
rm "$checkout/hive.sh"; printf '#!/usr/bin/env bash\n' > "$checkout/hive.sh"
printf 'hive_runtime_files() {\n  ls\n}\n' > "$checkout/scripts/suite/controller.sh"
! hive_certificate_pins "$checkout" > /dev/null || fail 'a controller list that is not literal was accepted'
hive_certificate_pins "$ROOT" > "$work/pins" && sha256sum --check --quiet --strict "$work/pins" || fail 'this checkout could not be recorded and checked'
[[ $(wc -l < "$work/pins") == $(source "$ROOT/scripts/suite/controller.sh"; hive_runtime_files | wc -l) ]] || fail 'the record does not cover the controller files of the release digest'

# Exercise the real upgrade hook without writing system service files or using sudo.
# Only fixture ownership is stubbed; the pure planner above checks real ownership.
rmdir "$unit"
mkdir "$work/bin"
stat_binary=$(command -v stat)
cat > "$work/bin/stat" <<EOF
#!/usr/bin/env bash
if [[ \$1 == -c && \$2 == %u && \$3 == "$unit" ]]; then echo 0; else exec "$stat_binary" "\$@"; fi
EOF
cat > "$work/bin/systemctl" <<EOF
#!/usr/bin/env bash
case \$(cat "$work/systemctl-mode") in fail) exit 1;; custom) echo /etc/systemd/system/example.conf;; esac
EOF
chmod +x "$work/bin/"*
printf 'normal\n' > "$work/systemctl-mode"
(
  export PATH="$work/bin:$PATH"
  source "$ROOT/scripts/suite/controller.sh"
  source "$ROOT/scripts/suite/guided-setup.sh"
  HIVE_ROOT=$ROOT HIVE_CONFIG=$config HIVE_VERSION=2.4.2
  unset HIVE_REGISTRY_ORIGINAL_CONFIG
  selected=2.4.2
  hive_checkout_release() { printf '%s\n' "$selected"; }
  hive_setup_sudo() { printf '%s\n' "$*" >> "$work/sudo.log"; }
  printf '{"bootstrap":{},"console":{"host":"control"},"hosts":{"control":{"target":"local"}}}\n' > "$config"
  hive_setup_refresh_certificate "$unit"
  [[ ! -e "$work/sudo.log" ]] || fail 'absent service requested sudo'
  hive_certificate_service_text "$old" "$config" ' --owner deploy' > "$unit"; chmod 0644 "$unit"
  hive_setup_refresh_certificate "$unit"
  grep -qF -- '--refresh-existing' "$work/sudo.log" || fail 'upgrade did not request the guarded refresh'
  rm "$work/sudo.log"
  for mode in custom fail; do
    printf '%s\n' "$mode" > "$work/systemctl-mode"
    hive_setup_refresh_certificate "$unit" 2> "$work/refusal"
    [[ ! -e "$work/sudo.log" && -s "$work/refusal" ]] || fail 'unknown or custom overrides requested sudo'
  done
  printf 'normal\n' > "$work/systemctl-mode"
  selected=2.4.1
  hive_setup_refresh_certificate "$unit" 2> "$work/refusal"
  [[ ! -e "$work/sudo.log" && -s "$work/refusal" ]] || fail 'a different checkout was scheduled'
  selected=2.4.2
  hive_certificate_service_text "$ROOT" "$config" ' --owner deploy' > "$unit"
  hive_setup_refresh_certificate "$unit"
  [[ ! -e "$work/sudo.log" ]] || fail 'repeat requested sudo'
  # The configured credential is validated by the real transport helper and sent
  # on stdin, so unattended upgrades do not fall back to a terminal prompt.
  hive_certificate_service_text "$old" "$config" ' --owner deploy' > "$unit"
  printf 'obviously-fake-sudo-password\n' > "$work/password"; chmod 0600 "$work/password"
  jq --arg file "$work/password" '.hosts.control.sudoPasswordFile=$file' "$config" > "$work/config.new"; mv "$work/config.new" "$config"
  cat > "$work/bin/sudo" <<EOF
#!/usr/bin/env bash
set -euo pipefail
IFS= read -r password
[[ \$password == obviously-fake-sudo-password ]]
printf '%s\\n' "\$*" >> "$work/sudo.log"
EOF
  chmod +x "$work/bin/sudo"
  hive_setup_refresh_certificate "$unit"
  grep -qF -- '-k -S -p' "$work/sudo.log" || fail 'configured sudo file was not used'
  ! grep -qF 'obviously-fake-sudo-password' "$work/sudo.log" || fail 'password entered arguments'
  rm "$work/sudo.log"
  chmod 0644 "$work/password"
  ( hive_setup_refresh_certificate "$unit" ) > "$work/unsafe" 2>&1 && fail 'group-readable sudo credential was accepted'
  [[ ! -e "$work/sudo.log" ]] || fail 'unsafe credential reached sudo'
)
printf 'Passed: the controller check before each renewal and its record; legacy service rebind, both renewal modes, repeat no-op, isolation, customizations, ownership, modes and symlink refusal.\n'
