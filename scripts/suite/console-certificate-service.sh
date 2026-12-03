#!/usr/bin/env bash
# Plan an update only for the exact service template installed by Hive. Return 10
# for an absent/other installation and 20 for an unsafe or customized service.
# The optional owner argument lets unprivileged tests exercise real fixture files;
# production callers always require root ownership.
hive_certificate_service_plan() {
  local file=$1 config=$2 hive=$3 expected_owner=${4:-0} line previous flags actual
  local -a arguments=()
  [[ -e "$file" || -L "$file" ]] || return 10
  [[ -f "$file" && ! -L "$file" && $(stat -c %u "$file") == "$expected_owner" && $(stat -c %a "$file") == 644 && $(stat -c %s "$file") -lt 8192 ]] || return 20
  [[ ! -e "$file.d" && ! -L "$file.d" ]] || return 20
  line=$(sed -n 's/^ExecStart=//p' "$file")
  read -r -a arguments <<< "$line"
  [[ ${#arguments[@]} == 7 || ${#arguments[@]} == 8 ]] || return 20
  [[ ${arguments[1]} == renew && ${arguments[2]} == --config && ${arguments[4]} == --hive ]] || return 20
  [[ ${arguments[3]} == "$config" ]] || return 10
  previous=${arguments[5]}
  [[ ${arguments[0]} == "$previous/scripts/console-certificate.sh" ]] || return 20
  # These paths are embedded in systemd's ExecStart, not interpreted by a shell.
  [[ "$previous" =~ ^/[A-Za-z0-9_./+-]+$ && "$config" =~ ^/[A-Za-z0-9_./+-]+$ && "$hive" =~ ^/[A-Za-z0-9_./+-]+$ ]] || return 20
  if [[ ${#arguments[@]} == 8 && ${arguments[6]} == --owner && ${arguments[7]} =~ ^[a-z_][a-z0-9_-]*[$]?$ ]]; then
    flags=" --owner ${arguments[7]}"
  elif [[ ${#arguments[@]} == 7 && ${arguments[6]} == --no-tailscale ]]; then flags=' --no-tailscale'
  else return 20; fi
  # Exactly this template or the one earlier releases installed, which ran the checkout without
  # checking it. Extra trailing whitespace or newlines are refused too, preserving customized units.
  cmp -s "$file" <(hive_certificate_service_text "$previous" "$config" "$flags") ||
    cmp -s "$file" <(hive_certificate_service_text "$previous" "$config" "$flags" legacy) || return 20
  hive_certificate_service_text "$hive" "$config" "$flags"
}

# The renewal runs as root from a checkout its operator owns. Before it starts, systemd checks
# every controller file of that checkout against the SHA-256 recorded, in a root-owned file, when
# the renewal was scheduled or rebound; a changed file fails the unit and nothing of it runs.
HIVE_CERTIFICATE_PINS=/etc/systemd/system/hive-console-certificate.sha256
hive_certificate_service_text() { # CHECKOUT CONFIG FLAGS [legacy]
  local check="ExecStartPre=/usr/bin/sha256sum --check --quiet --strict $HIVE_CERTIFICATE_PINS"$'\n'
  [[ ${4:-} != legacy ]] || check=''
  printf '[Unit]\nDescription=Renew the Hive console certificate\nAfter=network-online.target docker.service tailscaled.service\nWants=network-online.target\n\n[Service]\nType=oneshot\n%sExecStart=%s/scripts/console-certificate.sh renew --config %s --hive %s%s\n' "$check" "$1" "$2" "$1" "$3"
}

# One "SHA256  /absolute/path" line, as sha256sum --check reads it, for every controller file of
# a checkout: the list its controller.sh declares, the same one a signed release's controller
# digest covers. The literal list is read, never run.
hive_certificate_pins() { # CHECKOUT
  local checkout=$1 definition body file
  local -a files=()
  [[ "$checkout" =~ ^/[A-Za-z0-9_./+-]+$ && -f "$checkout/scripts/suite/controller.sh" && ! -L "$checkout/scripts/suite/controller.sh" ]] || return 1
  definition=$(sed -n '/^hive_runtime_files() {$/,/^}$/p' "$checkout/scripts/suite/controller.sh") || return 1
  [[ $definition == "hive_runtime_files() {"$'\n'"  printf '%s\\n' "* && $definition == *$'\n}' ]] || return 1
  body=${definition#"hive_runtime_files() {"$'\n'"  printf '%s\\n' "}
  body=${body%$'\n}'}
  body=${body//$'\\\n'/ }
  body=${body//$'\n'/ }
  read -r -a files <<< "$body"
  [[ " ${files[*]} " == *' hive.sh '* && " ${files[*]} " == *' scripts/console-certificate.sh '* && " ${files[*]} " == *' scripts/suite/controller.sh '* ]] || return 1
  for file in "${files[@]}"; do
    [[ $file =~ ^[A-Za-z0-9][A-Za-z0-9._/-]*$ && /$file/ != *'/../'* && -f "$checkout/$file" && ! -L "$checkout/$file" ]] || return 1
    sha256sum -- "$checkout/$file" || return 1
  done
}
