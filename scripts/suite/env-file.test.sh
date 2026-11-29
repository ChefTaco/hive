#!/usr/bin/env bash
# env-file-host.sh: environment values are read as Docker Compose reads them (unquoted,
# single-quoted, and double-quoted with escapes, as administrator access publication writes JSON),
# a value Compose would read differently is refused, and a change written back keeps its line, its
# quoting and every other byte, so a change and its reverse give back the same file.
set -Eeuo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
temporary=$(mktemp -d)
trap 'rm -rf -- "$temporary"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
source "$ROOT/scripts/suite/env-file-host.sh"
file="$temporary/product.env"

grants='[{"kind":"operator","permissions":["read","evidence","assess"],"scope":{"installationId":"example-suite","applicationIds":[],"targetIds":[]},"subject":"fake-operator"}]'
# Exactly as administrator access publication writes a value: JSON-escaped in double quotes.
escaped=$(jq -Rr '@json' <<< "$grants")
[[ "$escaped" == \"*\" && "$escaped" == *'\"kind\"'* ]] || fail 'The fixture is not the double-quoted escaped form'

# ---- Reading: each form, as Compose reads it. ----
cat > "$file" <<EOF
# a comment
PLAIN=[{"kind":"y"}]
SINGLE='[{"kind":"x"}]'
DOUBLE=$escaped
EMPTY=
QUOTED_EMPTY=""
SPACED = spaced value  # with a comment
export EXPORTED=exported
HASH=a#b
DOLLARS=a\$\$b
SINGLE_LITERAL='a\\b\$\$c'
DOUBLE_ESCAPES="back\\\\slash \\"quote\\" \\\$dollar \$\$two"
TRAILING="x" # trailing comment
REPEATED=first
REPEATED='second'
COLON: colon value
COLON_TIGHT:tight
  INDENTED = '[{"kind":"z"}]' # indented
export EXPORTED_COLON: "exported colon"
TAB_HASH=v	# not a comment
LAST=1
EOF
check() { # KEY EXPECTED
  local value
  value=$(hive_env_get "$file" "$1") || fail "$1 was refused"
  [[ "$value" == "$2" ]] || fail "$1 reads as [$value], not [$2]"
}
check PLAIN '[{"kind":"y"}]'
check SINGLE '[{"kind":"x"}]'
check DOUBLE "$grants"
check EMPTY ''
check QUOTED_EMPTY ''
check SPACED 'spaced value'
check EXPORTED exported
check HASH 'a#b'
check DOLLARS 'a$b'
check SINGLE_LITERAL 'a\b$$c'
check DOUBLE_ESCAPES 'back\slash "quote" $dollar $two'
check TRAILING x
check REPEATED second
check MISSING ''
check COLON 'colon value'
check COLON_TIGHT tight
check INDENTED '[{"kind":"z"}]'
check EXPORTED_COLON 'exported colon'
check TAB_HASH "$(printf 'v\t# not a comment')"
# Docker Compose itself reads the file the same way (docker compose config prints a literal $ as $$).
if docker compose version >/dev/null 2>&1; then
  jq -n --arg file "$file" '{services:{probe:{image:"example.com/probe@sha256:'"$(printf 'a%.0s' {1..64})"'",env_file:[$file]}}}' > "$temporary/compose.json"
  docker compose -f "$temporary/compose.json" config --format json > "$temporary/config.json" 2> "$temporary/compose.log" || { cat "$temporary/compose.log" >&2; fail 'Docker Compose could not read the fixture'; }
  while IFS= read -r key; do
    compose=$(jq -r --arg key "$key" '.services.probe.environment[$key]|gsub("\\$\\$";"$")' "$temporary/config.json")
    [[ "$(hive_env_get "$file" "$key")" == "$compose" ]] || fail "$key reads differently from Docker Compose: [$compose]"
  done < <(jq -r '.services.probe.environment|keys[]' "$temporary/config.json")
  [[ $(jq -r '.services.probe.environment.DOUBLE' "$temporary/config.json") == "$grants" ]] || fail 'Compose does not read the escaped grant as the same JSON'
  compared=' and Docker Compose agrees on every key'
else
  compared=' (Docker Compose is not installed here, so it was not compared)'
fi

# ---- Refusals: never a guess. ----
refuse() { # LINE REASON
  printf 'BEFORE=1\nVALUE=%s\nAFTER=2\n' "$1" > "$temporary/refused.env"
  if hive_env_get "$temporary/refused.env" VALUE > "$temporary/out" 2> "$temporary/err"; then fail "[$1] was read as [$(cat "$temporary/out")]"; fi
  grep -qF "$2" "$temporary/err" || { cat "$temporary/err" >&2; fail "[$1] was refused without the reason $2"; }
  [[ ! -s "$temporary/out" ]] || fail "[$1] printed a value although refused"
}
refuse '"a\nb"' 'backslash escape'
refuse '"unterminated' 'does not end on its line'
refuse "'unterminated" 'does not end on its line'
refuse '"x"y' 'text after its closing quote'
refuse "'x'y" 'text after its closing quote'
refuse '$HOME' 'variable substitution'
refuse '"${HOME}"' 'variable substitution'
refuse "'a\\'" 'ends with a backslash'
refuse_line() { # LINE REASON: the whole line, as written
  printf 'BEFORE=1\n%s\nAFTER=2\n' "$1" > "$temporary/refused.env"
  if hive_env_get "$temporary/refused.env" VALUE > "$temporary/out" 2> "$temporary/err"; then fail "[$1] was read as [$(cat "$temporary/out")]"; fi
  grep -qF "$2" "$temporary/err" || { cat "$temporary/err" >&2; fail "[$1] was refused without the reason $2"; }
}
refuse_line 'VALUE' 'without a value'
refuse_line 'export VALUE' 'without a value'
hive_env_get "$file" 'lower' 2>/dev/null && fail 'An invalid key was accepted'
# A value never reaches a command line (only the key and the program do).
mkdir "$temporary/bin"
printf '#!/usr/bin/env bash\nprintf "%%s\\0" "$@" >> %q\nexec %q "$@"\n' "$temporary/argv" "$(command -v jq)" > "$temporary/bin/jq"; chmod 700 "$temporary/bin/jq"
( PATH="$temporary/bin:$PATH"; hive_env_get "$file" DOUBLE >/dev/null; hive_env_render_set "$file" DOUBLE <(printf '%s' "$grants") >/dev/null )
! grep -qaF 'fake-operator' "$temporary/argv" || fail 'A value reached a command line'

# ---- Writing: in place, in the line's own quoting; a round trip is byte-exact. ----
widened=$(jq -c '.[0].permissions+=["jobs:recover"]' <<< "$grants")
roundtrip() { # STYLE-LABEL LINE-AS-WRITTEN
  printf 'FIRST=1\n%s\nEMBERMEND_WORKER_CONCURRENCY=2\n' "$2" > "$temporary/round.env"
  cp "$temporary/round.env" "$temporary/original.env"
  [[ $(hive_env_get "$temporary/round.env" EMBERMEND_IDENTITY_GRANTS) == "$grants" ]] || fail "$1: the grant does not read back"
  hive_env_render_set "$temporary/round.env" EMBERMEND_IDENTITY_GRANTS <(printf '%s' "$widened") > "$temporary/widened.env" || fail "$1: widening failed"
  [[ $(hive_env_get "$temporary/widened.env" EMBERMEND_IDENTITY_GRANTS) == "$widened" ]] || fail "$1: the widened grant does not read back"
  [[ $(sed -n 1p "$temporary/widened.env") == FIRST=1 && $(sed -n 3p "$temporary/widened.env") == EMBERMEND_WORKER_CONCURRENCY=2 && $(wc -l < "$temporary/widened.env") == 3 ]] || fail "$1: the line moved or another line changed"
  hive_env_render_set "$temporary/widened.env" EMBERMEND_IDENTITY_GRANTS <(printf '%s' "$grants") > "$temporary/narrowed.env" || fail "$1: narrowing failed"
  cmp -s "$temporary/narrowed.env" "$temporary/original.env" || { diff "$temporary/original.env" "$temporary/narrowed.env" >&2; fail "$1: widen then narrow is not byte-exact"; }
  printf '%s\n' "$(sed -n 2p "$temporary/widened.env")"
}
[[ $(roundtrip unquoted "EMBERMEND_IDENTITY_GRANTS=$grants") == "EMBERMEND_IDENTITY_GRANTS=$widened" ]] || fail 'An unquoted grant did not stay unquoted'
[[ $(roundtrip single "EMBERMEND_IDENTITY_GRANTS='$grants'") == "EMBERMEND_IDENTITY_GRANTS='$widened'" ]] || fail 'A single-quoted grant did not stay single-quoted'
[[ $(roundtrip double "EMBERMEND_IDENTITY_GRANTS=$escaped") == "EMBERMEND_IDENTITY_GRANTS=$(jq -Rr '@json' <<< "$widened")" ]] || fail 'A double-quoted grant did not stay escaped in double quotes'
[[ $(roundtrip export "export EMBERMEND_IDENTITY_GRANTS = '$grants' # reviewed") == "export EMBERMEND_IDENTITY_GRANTS = '$widened' # reviewed" ]] || fail 'The prefix or the comment of a line was not kept'
# Double quotes escape a backslash, a quote and a $ (as $$), as administrator access does.
printf 'VALUE="x"\n' > "$temporary/dq.env"
hive_env_render_set "$temporary/dq.env" VALUE <(printf '%s' 'a\b"c$d') > "$temporary/dq.next"
[[ $(cat "$temporary/dq.next") == 'VALUE="a\\b\"c$$d"' && $(hive_env_get "$temporary/dq.next" VALUE) == 'a\b"c$d' ]] || fail 'A double-quoted value was not escaped as Compose reads it'
# A value an unquoted or single-quoted line cannot hold changes quoting, keeping its meaning.
printf 'VALUE=plain\nOTHER=1\n' > "$temporary/q.env"
hive_env_render_set "$temporary/q.env" VALUE <(printf '%s' 'two words') > "$temporary/q.next"
[[ $(sed -n 1p "$temporary/q.next") == "VALUE='two words'" ]] || fail 'A value with a space was not quoted'
hive_env_render_set "$temporary/q.env" VALUE <(printf '%s' "it's") > "$temporary/q.next"
[[ $(hive_env_get "$temporary/q.next" VALUE) == "it's" ]] || fail 'A value with a single quote was not written readably'
if hive_env_render_set "$temporary/q.env" VALUE <(printf 'a\nb') > /dev/null 2>&1; then fail 'A line break was written'; fi
# Earlier lines of the key go; a new key is appended single-quoted; unset removes every line.
printf 'A=1\nKEY=old\nB=2\nKEY="newer"\n' > "$temporary/dup.env"
hive_env_render_set "$temporary/dup.env" KEY <(printf '%s' 'v w') > "$temporary/dup.next"
[[ $(cat "$temporary/dup.next") == $'A=1\nB=2\nKEY="v w"' ]] || fail 'The effective line was not the one replaced'
hive_env_render_set "$temporary/dup.env" NEW <(printf '%s' '[1]') > "$temporary/dup.next"
[[ $(tail -n 1 "$temporary/dup.next") == "NEW='[1]'" ]] || fail 'A new key was not appended single-quoted'
hive_env_render_unset "$temporary/dup.env" KEY > "$temporary/dup.next"
[[ $(cat "$temporary/dup.next") == $'A=1\nB=2' ]] || fail 'Unset left a line of the key'
hive_env_has "$file" EXPORTED && hive_env_has "$file" SPACED && ! hive_env_has "$file" MISSING || fail 'hive_env_has does not match lines as Compose does'

# ---- Bytes: every other line stays as it is, invalid UTF-8 and a missing final newline included. ----
printf 'SMTP_PASSWORD=caf\xe9\nIAM_TOKEN_ISSUER=https://issuer.example.com\nKEY=old\nTAIL=t\xff' > "$temporary/bytes.env"
[[ $(hive_env_get "$temporary/bytes.env" IAM_TOKEN_ISSUER) == https://issuer.example.com && $(hive_env_get "$temporary/bytes.env" KEY) == old ]] || fail 'A line after an invalid UTF-8 byte was misread'
if hive_env_get "$temporary/bytes.env" SMTP_PASSWORD > /dev/null 2> "$temporary/err"; then fail 'A value with an invalid UTF-8 byte was read'; fi
grep -q 'not valid UTF-8' "$temporary/err" || fail 'The invalid UTF-8 value was not explained'
others() { LC_ALL=C grep -av '^KEY=' "$1" | od -An -tx1; }
hive_env_render_set "$temporary/bytes.env" KEY <(printf '%s' 'new-value') > "$temporary/bytes.set"
[[ $(others "$temporary/bytes.set") == "$(others "$temporary/bytes.env")" && $(LC_ALL=C grep -a '^KEY=' "$temporary/bytes.set") == "KEY=new-value" ]] || { od -c "$temporary/bytes.set" >&2; fail 'Setting a key changed another line'; }
[[ $(tail -c 1 "$temporary/bytes.set" | od -An -tx1) == ' ff' ]] || fail 'Setting a key added a final newline'
hive_env_render_set "$temporary/bytes.set" KEY <(printf '%s' old) | cmp -s - "$temporary/bytes.env" || fail 'Setting a key back is not byte-exact around invalid UTF-8'
hive_env_render_unset "$temporary/bytes.env" IAM_TOKEN_ISSUER > "$temporary/bytes.unset"
cmp -s "$temporary/bytes.unset" <(printf 'SMTP_PASSWORD=caf\xe9\nKEY=old\nTAIL=t\xff') || { od -c "$temporary/bytes.unset" >&2; fail 'Unset corrupted another line or merged lines'; }
hive_env_render_unset "$temporary/bytes.env" TAIL | cmp -s - <(printf 'SMTP_PASSWORD=caf\xe9\nIAM_TOKEN_ISSUER=https://issuer.example.com\nKEY=old\n') || fail 'Unset of the last line did not keep the line before it whole'
hive_env_render_set "$temporary/bytes.env" NEW <(printf '%s' v) | cmp -s - <(printf 'SMTP_PASSWORD=caf\xe9\nIAM_TOKEN_ISSUER=https://issuer.example.com\nKEY=old\nTAIL=t\xff\nNEW=%sv%s\n' "'" "'") || fail 'Appending to a file without a final newline was not exact'
# The forms Compose accepts are rewritten in place, in their form.
printf '  COLON : "a"  # note\nexport TIGHT:b\n' > "$temporary/forms.env"
hive_env_render_set "$temporary/forms.env" COLON <(printf '%s' 'x y') > "$temporary/forms.mid"
hive_env_render_set "$temporary/forms.mid" TIGHT <(printf '%s' c) > "$temporary/forms.next"
[[ $(cat "$temporary/forms.next") == $'  COLON : "x y"  # note\nexport TIGHT:c' ]] || { cat "$temporary/forms.next" >&2; fail 'A colon or export line lost its form'; }
# A NUL byte is refused by every reader and writer.
printf 'KEY=a\nOTHER=b\000c\n' > "$temporary/nul.env"
if hive_env_get "$temporary/nul.env" KEY >/dev/null 2>&1 || hive_env_render_set "$temporary/nul.env" KEY <(printf x) >/dev/null 2>&1 || hive_env_render_unset "$temporary/nul.env" KEY >/dev/null 2>&1; then fail 'A file with a NUL byte was read or rewritten'; fi
# The whole-file check the upgrade runs before anything stops.
hive_env_check_file "$file" || fail 'The forms Compose accepts failed the file check'
for bad in 'nul' 'utf8' 'multi' 'substitution' 'bare' 'after'; do
  case $bad in
    nul) printf 'A=1\nB=\000\n' > "$temporary/check.env";;
    utf8) printf 'A=1\nB=caf\xe9\n' > "$temporary/check.env";;
    multi) printf 'A="one\ntwo"\n' > "$temporary/check.env";;
    substitution) printf 'A=${HOME}/x\n' > "$temporary/check.env";;
    bare) printf 'A=1\nB\n' > "$temporary/check.env";;
    after) printf "A='x'y\n" > "$temporary/check.env";;
  esac
  if hive_env_check_file "$temporary/check.env" 2> "$temporary/err"; then fail "The file check accepted a file with $bad"; fi
  grep -q 'Hive:' "$temporary/err" || fail "The file check did not explain $bad"
done

# ---- Administrator access publication reads its own double-quoted form the same way. ----
(
  config=$temporary; directory=$temporary
  source "$ROOT/scripts/suite/admin-access-files-host.sh"
  admin_access_files_path() { :; }; admin_access_files_regular() { [[ -f "$1" ]]; }
  printf 'FIRST=1\nEMBERMEND_IDENTITY_GRANTS=%s\nLAST=2\n' "$escaped" > "$temporary/admin.env"
  [[ $(admin_access_env_value "$temporary/admin.env" EMBERMEND_IDENTITY_GRANTS) == "$(hive_env_get "$temporary/admin.env" EMBERMEND_IDENTITY_GRANTS)" ]] || fail 'Administrator access and the shared reader disagree'
)
# Every host script that reads an environment file uses this reader, and travels with it.
for script in audit-collection-host cindertrace-host browser-signin-host security-inventory-host memory-credential-host product-files-host preflight-host initialize-migrations-host; do
  ! grep -q 'startswith($sq) and endswith($sq)' "$ROOT/scripts/suite/$script.sh" || fail "$script.sh still strips quotes itself"
done
for caller in audit-collection cindertrace console-clients memory-credential security-inventory add-product uninstall diagnostics; do
  grep -q 'scripts/suite/env-file-host.sh' "$ROOT/scripts/suite/$caller.sh" || fail "$caller.sh does not send the shared reader"
done
grep -q 'env-file-host.sh initialize-migrations-host.sh' "$ROOT/scripts/suite/lifecycle.sh" && grep -q 'scripts/suite/env-file-host.sh' "$ROOT/scripts/suite/controller.sh" || fail 'The lifecycle or the controller bundle lacks the shared reader'
printf 'Passed: environment values read as Docker Compose reads them%s, refusals instead of guesses, and in-place writes that keep each line and its quoting byte for byte.\n' "$compared"
