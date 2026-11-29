#!/usr/bin/env bash
# Definitions only, transported before the host scripts that read or change an installation's
# KEY=VALUE environment files. Every service reads these files as Docker Compose env_file entries,
# so this is the one reader and writer of their values, with Compose's meaning (checked against
# docker compose config in env-file.test.sh):
#   - a line is [export ]KEY=VALUE or [export ]KEY: VALUE, with optional blanks before the line and
#     around the = or :; the last line of a key wins; a bare KEY (no value, which Compose takes from
#     its own environment) is refused
#   - unquoted: the rest of the line, up to an inline comment (a space, then #), without trailing
#     blanks; $$ is a literal $
#   - single-quoted: everything between the quotes, as it is
#   - double-quoted: \\, \" and \$ are a backslash, a quote and a $; $$ is a literal $
#   - after a closing quote only blanks and a comment may follow
# Hive itself has written all three: fresh setup writes values unquoted, the in-place edits
# single-quoted, and administrator access publication (since suite 3.11.0) JSON-escaped in double
# quotes, as [{\"kind\":\"operator\",...}]. A value this reader cannot read exactly as Compose
# does (another backslash escape, a variable substitution such as $NAME, a quoted value that does
# not end on its line, or text after a closing quote) is refused, never guessed. Only Compose
# reads these files; Hive does not hand them to systemd.
# A changed value is written back where its line is, in that line's own quoting, so a change and
# its reverse give back the same bytes; a new key is appended single-quoted. Every other line, and a
# missing final newline, stays byte for byte: lines are selected and copied as bytes (LC_ALL=C grep,
# sed and awk), and only the one line read or written must be UTF-8, which jq then parses. A file
# with a NUL byte is refused. Values travel in files and on standard input, never in a command line.
hive_env_jq='
def hive_env_unescape($escapes):
  reduce explode[] as $c ({out:[],escape:false,dollar:false,skip:false};
    if .escape then
      if $c==92 or $c==34 or $c==36 then .out+=[$c]|.escape=false
      else error("its double-quoted value has a backslash escape other than \\\\, \\\" or \\$") end
    else
      (if .dollar then
        if $c==36 then .out+=[36]|.dollar=false|.skip=true
        elif ($c>=65 and $c<=90) or ($c>=97 and $c<=122) or $c==95 or $c==123 or $c==40 then
          error("it uses a variable substitution ($NAME), which Hive does not resolve; write $$ for a literal $")
        else .out+=[36]|.dollar=false end
      else . end) |
      if .skip then .skip=false
      elif $escapes and $c==92 then .escape=true
      elif $c==36 then .dollar=true
      else .out+=[$c] end
    end) |
  if .escape then error("its double-quoted value ends with a backslash")
  else .out + (if .dollar then [36] else [] end) | implode end;
# One assignment line: {key, prefix, style, value, suffix}. Blank and comment lines are not ones.
def hive_env_parse_line:
  if test("^[ \t]*(export[ \t]+)?[A-Za-z_][A-Za-z0-9_.-]*[ \t]*\r?$") then error("it names a setting without a value, which Compose takes from its own environment")
  else . end |
  (capture("^(?<prefix>[ \t]*(export[ \t]+)?(?<key>[A-Za-z_][A-Za-z0-9_.-]*)[ \t]*[=:][ \t]*)(?<rest>.*)$") // error("it is not a KEY=VALUE line")) as $match |
  ($match.rest|explode) as $rest |
  def closing($suffix): if ($suffix|implode|test("^[ \t\r]*(#.*)?$")) then . else error("it has text after its closing quote") end;
  {key:$match.key,prefix:$match.prefix} +
  if ($rest[0:1])==[34] then
    (reduce range(1; $rest|length) as $i ({end:null,escape:false};
      if .end!=null then . elif .escape then .escape=false elif $rest[$i]==92 then .escape=true
      elif $rest[$i]==34 then .end=$i else . end)).end as $end |
    if $end==null then error("its double-quoted value does not end on its line") else . end |
    {style:"double",value:($rest[1:$end]|implode|hive_env_unescape(true)),suffix:($rest[$end+1:]|implode)} | closing($rest[$end+1:])
  elif ($rest[0:1])==[39] then
    ($rest[1:]|index([39])) as $end |
    if $end==null then error("its single-quoted value does not end on its line")
    elif $end>0 and $rest[$end]==92 then error("its single-quoted value ends with a backslash")
    else {style:"single",value:($rest[1:$end+1]|implode),suffix:($rest[$end+2:]|implode)} | closing($rest[$end+2:]) end
  else
    (($rest|index([32,35])) // ($rest|length)) as $cut |
    ($rest[:$cut]|implode|sub("[ \t\r]+$";"")) as $raw |
    {style:"unquoted",value:($raw|hive_env_unescape(false)),suffix:($rest[($raw|explode|length):]|implode)}
  end;
def hive_env_parse($key): hive_env_parse_line | if .key==$key then . else error("it is not a line of " + $key) end;
def hive_env_sq: [39]|implode;
def hive_env_encode($style; $value):
  if ($value|test("[\u0000-\u001f\u007f]")) then error("a value with a line break or another control character cannot be written to an environment file")
  elif $style=="unquoted" and ($value|test("[\\s$#]|^\"")|not) and ($value|startswith(hive_env_sq)|not) then $value
  elif ($style=="single" or $style=="unquoted") and ($value|contains(hive_env_sq)|not) and ($value|endswith("\\")|not) then hive_env_sq + $value + hive_env_sq
  else "\"" + ($value|split("\\")|join("\\\\")|split("\"")|join("\\\"")|split("$")|join("$$")) + "\"" end;
# Every line of a whole (UTF-8) file: blank, a comment, or an assignment read exactly as Compose
# reads it. The problems, one per line.
def hive_env_problems: [inputs] | to_entries[] | .key as $number | .value |
  select(test("^[ \t]*(#.*)?\r?$")|not) |
  ((capture("^[ \t]*(export[ \t]+)?(?<key>[A-Za-z_][A-Za-z0-9_.-]*)").key // "") as $key |
   try (hive_env_parse_line|empty) catch "line \($number+1)\(if $key=="" then "" else " (" + $key + ")" end): \(.)");
'
hive_env_key() { [[ "$1" =~ ^[A-Z_][A-Z0-9_]*$ ]] || { printf 'Hive: %s is not an environment setting name\n' "$1" >&2; return 1; }; }
hive_env_fail() { printf 'Hive: %s in %s cannot be read as Docker Compose reads it: %s\n' "$1" "$2" "$3" >&2; return 1; }
hive_env_jq_reason() { sed -n 's/^jq: error ([^)]*): //p' <<< "$1" | head -n 1; }
hive_env_nul_free() { tr -d '\000' < "$1" | cmp -s -- - "$1"; }
hive_env_utf8() { iconv -f UTF-8 -t UTF-8 <<< "$1" >/dev/null 2>&1; }
# The numbers of the lines that assign KEY, as bytes.
hive_env_numbers() { # FILE KEY
  { LC_ALL=C grep -naE "^[[:blank:]]*(export[[:blank:]]+)?$2[[:blank:]]*([=:]|\$)" -- "$1" || [[ $? == 1 ]]; } | cut -d: -f1
}
# One line of FILE, as bytes, checked to be UTF-8 before jq reads it.
hive_env_line() { # FILE NUMBER
  local line
  line=$(LC_ALL=C sed -n "$2p" -- "$1") && hive_env_utf8 "$line" || return 1
  printf '%s' "$line"
}
# The value of KEY in FILE as the service sees it (empty when the key is absent). Fails, with the
# reason, on a value Compose would read differently.
hive_env_get() { # FILE KEY
  local number line error status=0
  hive_env_key "$2" || return 1
  [[ -f "$1" && -r "$1" ]] || { printf 'Hive: %s cannot be read\n' "$1" >&2; return 1; }
  hive_env_nul_free "$1" || { hive_env_fail "$2" "$1" 'the file holds a NUL byte'; return 1; }
  number=$(hive_env_numbers "$1" "$2" | tail -n 1)
  [[ -n "$number" ]] || { printf '\n'; return 0; }
  line=$(hive_env_line "$1" "$number") || { hive_env_fail "$2" "$1" 'its line is not valid UTF-8'; return 1; }
  { error=$(printf '%s' "$line" | jq -Rrs --arg key "$2" "$hive_env_jq"'hive_env_parse($key)|.value' 2>&1 >&3 3>&-) || status=$?; } 3>&1
  (( status == 0 )) || { hive_env_fail "$2" "$1" "$(hive_env_jq_reason "$error")"; return 1; }
}
# FILE with KEY set to the value read from VALUE_FILE (a file or a process substitution, so the
# value never reaches a command line), on standard output.
hive_env_render_set() { # FILE KEY VALUE_FILE
  local value numbers last line next error status=0 trim=false
  hive_env_key "$2" || return 1
  hive_env_nul_free "$1" || { hive_env_fail "$2" "$1" 'the file holds a NUL byte'; return 1; }
  IFS= read -r -d '' value < "$3" || true
  hive_env_utf8 "$value" || { printf 'Hive: the new value of %s is not valid UTF-8\n' "$2" >&2; return 1; }
  numbers=$(hive_env_numbers "$1" "$2")
  if [[ -s "$1" && $(tail -c 1 -- "$1" | wc -l) == 0 ]]; then trim=true; fi
  if [[ -z "$numbers" ]]; then
    { error=$(printf '%s' "$value" | jq -Rjs --arg key "$2" "$hive_env_jq"'$key + "=" + hive_env_encode("single"; .)' 2>&1 >&4 4>&-) || status=$?; } 4> "$1.env-next.$$"
    if (( status )); then rm -f -- "$1.env-next.$$"; printf 'Hive: %s cannot be written to %s: %s\n' "$2" "$1" "$(hive_env_jq_reason "$error")" >&2; return 1; fi
    cat -- "$1"; [[ "$trim" != true ]] || printf '\n'; cat -- "$1.env-next.$$"; printf '\n'; rm -f -- "$1.env-next.$$"
    return 0
  fi
  last=${numbers##*$'\n'}
  line=$(hive_env_line "$1" "$last") || { hive_env_fail "$2" "$1" 'its line is not valid UTF-8'; return 1; }
  { next=$(printf '%s' "$line" | jq -Rjs --arg key "$2" --rawfile value <(printf '%s' "$value") "$hive_env_jq"'hive_env_parse($key) as $line | $line.prefix + hive_env_encode($line.style; $value) + $line.suffix' 2>&3) || status=$?; } 3>&1
  if (( status )); then printf 'Hive: %s cannot be rewritten in %s: %s\n' "$2" "$1" "$(hive_env_jq_reason "$next")" >&2; return 1; fi
  printf '%s\n' "$next" | LC_ALL=C awk -v target="$last" -v skip=" ${numbers//$'\n'/ } " '
    NR==target { getline replacement < "/dev/stdin"; print replacement; next }
    index(skip, " " NR " ") { next }
    { print }' "$1" | if [[ "$trim" == true ]]; then head -c -1; else cat; fi
}
# FILE without any line of KEY, on standard output.
hive_env_render_unset() { # FILE KEY
  local numbers total trim=false
  hive_env_key "$2" || return 1
  hive_env_nul_free "$1" || { hive_env_fail "$2" "$1" 'the file holds a NUL byte'; return 1; }
  numbers=$(hive_env_numbers "$1" "$2")
  [[ -n "$numbers" ]] || { cat -- "$1"; return 0; }
  total=$(LC_ALL=C awk 'END { print NR }' "$1")
  # A missing final newline stays missing only while the last line stays.
  if [[ $(tail -c 1 -- "$1" | wc -l) == 0 && " ${numbers//$'\n'/ } " != *" $total "* ]]; then trim=true; fi
  LC_ALL=C awk -v skip=" ${numbers//$'\n'/ } " 'index(skip, " " NR " ") { next } { print }' "$1" |
    if [[ "$trim" == true ]]; then head -c -1; else cat; fi
}
# Whether FILE assigns KEY at all (any line, as Compose matches it).
hive_env_has() { # FILE KEY
  hive_env_key "$2" || return 1
  [[ -n $(hive_env_numbers "$1" "$2") ]]
}
# Whether every line of FILE reads exactly as Compose reads it: no NUL byte, valid UTF-8, and each
# line blank, a comment or an assignment this reader reads (hive_env_parse_line). Prints each
# problem; reads no value out.
hive_env_check_file() { # FILE
  local problems
  [[ -f "$1" && -r "$1" ]] || { printf 'Hive: %s cannot be read\n' "$1" >&2; return 1; }
  hive_env_nul_free "$1" || { printf 'Hive: %s holds a NUL byte\n' "$1" >&2; return 1; }
  iconv -f UTF-8 -t UTF-8 < "$1" >/dev/null 2>&1 || { printf 'Hive: %s is not valid UTF-8\n' "$1" >&2; return 1; }
  problems=$(jq -Rnr "$hive_env_jq"'hive_env_problems' < "$1") || { printf 'Hive: %s could not be checked\n' "$1" >&2; return 1; }
  [[ -z "$problems" ]] || { printf 'Hive: %s cannot be read as Docker Compose reads it:\n%s\n' "$1" "$(sed 's/^/  /' <<< "$problems")" >&2; return 1; }
}
