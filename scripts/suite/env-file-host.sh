#!/usr/bin/env bash
# Definitions only, transported before the host scripts that read or change an installation's
# KEY=VALUE environment files. Every service reads these files as Docker Compose env_file entries,
# so this is the one reader and writer of their values, with Compose's meaning:
#   - a line is [export ]KEY=VALUE, with optional blanks around the =; the last line of a key wins
#   - unquoted: the rest of the line, up to an inline comment (a space, then #), without trailing
#     blanks; $$ is a literal $
#   - single-quoted: everything between the quotes, as it is
#   - double-quoted: \\, \" and \$ are a backslash, a quote and a $; $$ is a literal $
#   - after a closing quote only blanks and a comment may follow
# Hive itself has written all three: fresh setup writes values unquoted, the in-place edits
# single-quoted, and administrator access publication (since suite 3.11.0) JSON-escaped in double
# quotes, as [{\"kind\":\"operator\",...}]. A value this reader cannot read exactly as Compose
# does (another backslash escape, a variable substitution such as $NAME, a quoted value that does
# not end on its line, or text after a closing quote) is refused, never guessed. systemd reads
# the same three forms the same way.
# A changed value is written back where its line is, in that line's own quoting, so a change and
# its reverse give back the same bytes; a new key is appended single-quoted. Values travel in
# files and on standard input, never in a command line.
hive_env_jq='
def hive_env_line($key): test("^[ \t]*(export[ \t]+)?" + $key + "[ \t]*=");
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
def hive_env_parse($key):
  (capture("^(?<prefix>[ \t]*(export[ \t]+)?" + $key + "[ \t]*=[ \t]*)(?<rest>.*)$") // error("it is not a KEY=VALUE line")) as $match |
  ($match.rest|explode) as $rest |
  def closing($suffix): if ($suffix|implode|test("^[ \t\r]*(#.*)?$")) then . else error("it has text after its closing quote") end;
  if ($rest[0:1])==[34] then
    (reduce range(1; $rest|length) as $i ({end:null,escape:false};
      if .end!=null then . elif .escape then .escape=false elif $rest[$i]==92 then .escape=true
      elif $rest[$i]==34 then .end=$i else . end)).end as $end |
    if $end==null then error("its double-quoted value does not end on its line") else . end |
    {prefix:$match.prefix,style:"double",value:($rest[1:$end]|implode|hive_env_unescape(true)),suffix:($rest[$end+1:]|implode)} | closing($rest[$end+1:])
  elif ($rest[0:1])==[39] then
    ($rest[1:]|index([39])) as $end |
    if $end==null then error("its single-quoted value does not end on its line")
    elif $end>0 and $rest[$end]==92 then error("its single-quoted value ends with a backslash")
    else {prefix:$match.prefix,style:"single",value:($rest[1:$end+1]|implode),suffix:($rest[$end+2:]|implode)} | closing($rest[$end+2:]) end
  else
    (($rest|index([32,35])) // ($rest|length)) as $cut |
    ($rest[:$cut]|implode|sub("[ \t\r]+$";"")) as $raw |
    {prefix:$match.prefix,style:"unquoted",value:($raw|hive_env_unescape(false)),suffix:($rest[($raw|explode|length):]|implode)}
  end;
def hive_env_value($key): [split("\n")[]|select(hive_env_line($key))] | if length==0 then "" else .[-1]|hive_env_parse($key)|.value end;
def hive_env_encode($style; $value):
  if ($value|test("[\u0000-\u001f\u007f]")) then error("a value with a line break or another control character cannot be written to an environment file")
  elif $style=="unquoted" and ($value|test("[\\s$#]|^[\"\u0027]")|not) then $value
  elif ($style=="single" or $style=="unquoted") and ($value|contains("\u0027")|not) and ($value|endswith("\\")|not) then "\u0027" + $value + "\u0027"
  else "\"" + ($value|split("\\")|join("\\\\")|split("\"")|join("\\\"")|split("$")|join("$$")) + "\"" end;
def hive_env_lines: if endswith("\n") then .[:-1] else . end | if .=="" then [] else split("\n") end;
def hive_env_set($key; $value):
  hive_env_lines as $lines |
  [range(0; $lines|length) | select($lines[.]|hive_env_line($key))] as $hits |
  if ($hits|length)==0 then $lines + [$key + "=" + hive_env_encode("single"; $value)]
  else ($lines[$hits[-1]]|hive_env_parse($key)) as $line |
    [range(0; $lines|length) as $i |
      if $i==$hits[-1] then $line.prefix + hive_env_encode($line.style; $value) + $line.suffix
      elif any($hits[]; .==$i) then empty else $lines[$i] end]
  end | join("\n") + "\n";
def hive_env_unset($key): hive_env_lines | map(select(hive_env_line($key)|not)) | if length==0 then "" else join("\n") + "\n" end;
'
hive_env_key() { [[ "$1" =~ ^[A-Z_][A-Z0-9_]*$ ]] || { printf 'Hive: %s is not an environment setting name\n' "$1" >&2; return 1; }; }
hive_env_error() { # KEY FILE JQ-STDERR
  printf 'Hive: %s in %s cannot be read as Docker Compose reads it: %s\n' "$1" "$2" "$(sed -n 's/^jq: error ([^)]*): //p' <<< "$3" | head -n 1)" >&2
}
# The value of KEY in FILE as the service sees it (empty when the key is absent). Fails, with the
# reason, on a value Compose would read differently.
hive_env_get() { # FILE KEY
  local error status=0
  hive_env_key "$2" || return 1
  { error=$(jq -Rrs --arg key "$2" "$hive_env_jq"'hive_env_value($key)' "$1" 2>&1 >&3 3>&-) || status=$?; } 3>&1
  (( status == 0 )) || { hive_env_error "$2" "$1" "$error"; return 1; }
}
# FILE with KEY set to the value read from VALUE_FILE (a file or a process substitution, so the
# value never reaches a command line), on standard output.
hive_env_render_set() { # FILE KEY VALUE_FILE
  local error status=0
  hive_env_key "$2" || return 1
  { error=$(jq -Rjs --arg key "$2" --rawfile value "$3" "$hive_env_jq"'hive_env_set($key; $value)' "$1" 2>&1 >&3 3>&-) || status=$?; } 3>&1
  (( status == 0 )) || { hive_env_error "$2" "$1" "$error"; return 1; }
}
# FILE without any line of KEY, on standard output.
hive_env_render_unset() { # FILE KEY
  hive_env_key "$2" || return 1
  jq -Rjs --arg key "$2" "$hive_env_jq"'hive_env_unset($key)' "$1"
}
# Whether FILE assigns KEY at all (any line, as Compose matches it).
hive_env_has() { # FILE KEY
  hive_env_key "$2" || return 1
  jq -Rse --arg key "$2" "$hive_env_jq"'any(split("\n")[]; hive_env_line($key))' "$1" >/dev/null
}
