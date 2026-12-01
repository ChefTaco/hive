#!/usr/bin/env bash
set -Eeuo pipefail
HIVE_ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
source "$HIVE_ROOT/scripts/suite/controller.sh"
source "$HIVE_ROOT/scripts/suite/magnus-agent.sh"
temporary=$(mktemp -d); trap 'rm -rf -- "$temporary"' EXIT
HIVE_CONFIG="$temporary/installation.json"
printf '{"bootstrap":{},"hosts":{"control":{"target":"local"}}}\n' > "$HIVE_CONFIG"
HIVE_AGENT_HOST=control HIVE_MAGNUS_HOST=control HIVE_AGENT_ON_CONSOLE=true
state=draining fail_inspect=false fail_apply=false fail_terminal_preflight=false fixture_runtime_ready=true
hive_magnus_agent_release() { printf '{"version":"9.9.9"}\n'; }
hive_retention_schedule_review() { printf 'null\n'; }
hive_magnus_agent_enrollment_runtime() { printf 'agent-install\n' >> "$temporary/calls"; fixture_runtime_ready=true; }
hive_magnus_agent_action() {
  if [[ "$2" == magnus-agent-terminal-preflight ]]; then
    printf 'terminal-preflight\n' >> "$temporary/calls"
    [[ "$fail_terminal_preflight" != true ]] || return 1
    return 0
  fi
  local mode; mode=$(jq -r .mode <<< "$3"); printf '%s\n' "$mode" >> "$temporary/calls"
  case "$mode" in
    status)
      if [[ ${fail_status_readback:-false} == true && $(awk '$0=="status"{n++} END{print n+0}' "$temporary/calls") -gt 1 ]]; then return 1; fi
      jq -nc --arg state "$state" --argjson ready "$fixture_runtime_ready" '{state:$state,agentRuntime:{version:(if $ready then "9.9.9" else "1.0.0" end),supervisor:$ready,terminalUser:""}}';;
    pause|resume|release) printf '{}\n';;
    inspect)
      local count; count=$(awk '$0=="inspect"{n++} END{print n+0}' "$temporary/calls")
      [[ "$fail_inspect" != true && !( "$fail_inspect" == final && "$count" == 2 ) ]] || return 1
      # First discovery starts an allowed helper; only the subsequent snapshot is approved.
      if [[ "$count" == 1 ]]; then printf '{"state":"review","reviewSHA256":"%s"}\n' "$(printf 'a%.0s' {1..64})"
      else printf '{"state":"review","reviewSHA256":"%s"}\n' "$(printf 'b%.0s' {1..64})"; fi;;
    apply) jq -e '.reviewSHA256==("b"*64)' <<< "$3" >/dev/null; [[ "$fail_apply" != true ]] || return 1; printf '{"state":"enrolled"}\n';;
  esac
}
HIVE_CONFIRMED=false
if hive_magnus_agent_enroll '{"mode":"inspect"}' </dev/null > "$temporary/result" 2>&1; then exit 1; fi
[[ $(cat "$temporary/calls") == status ]]
: > "$temporary/calls"; HIVE_CONFIRMED=true
hive_magnus_agent_enroll '{"mode":"inspect"}' > "$temporary/result"
[[ $(cat "$temporary/calls") == $'status\npause\ninspect\ninspect\napply\nrelease\nresume' ]]
# The approved review is summarized in a few lines; its exact evidence is kept, owner-only.
grep -q '^Full-node review of this node:' "$temporary/result"
grep -Fq "Exact evidence (review bbbbbbbbbbbb): $temporary/full-node-review-bbbbbbbbbbbb.json" "$temporary/result"
jq -e '.reviewSHA256==("b"*64)' "$temporary/full-node-review-bbbbbbbbbbbb.json" >/dev/null
[[ $(stat -c %a "$temporary/full-node-review-bbbbbbbbbbbb.json") == 600 ]]
grep -q '^Full-node enrollment is complete: this node is a full Magnus node' "$temporary/result"
! grep -q '"state"' "$temporary/result"
: > "$temporary/calls"; fail_inspect=true
if hive_magnus_agent_enroll '{"mode":"inspect"}' > "$temporary/result" 2>&1; then exit 1; fi
[[ $(cat "$temporary/calls") == $'status\npause\ninspect\nrelease\nresume' ]]
# A failed final snapshot or changed post-approval evidence stays held and resumes profiles.
: > "$temporary/calls"; fail_inspect=final
if hive_magnus_agent_enroll '{"mode":"inspect"}' > "$temporary/result" 2>&1; then exit 1; fi
[[ $(cat "$temporary/calls") == $'status\npause\ninspect\ninspect\nrelease\nresume' ]]
: > "$temporary/calls"; fail_inspect=false; fail_apply=true
if hive_magnus_agent_enroll '{"mode":"inspect"}' > "$temporary/result" 2>&1; then exit 1; fi
[[ $(cat "$temporary/calls") == $'status\npause\ninspect\ninspect\napply\nrelease\nresume' ]]
fail_apply=false
: > "$temporary/calls"; state=enrolled
hive_magnus_agent_enroll '{"mode":"inspect"}' > "$temporary/result"
[[ $(cat "$temporary/calls") == $'status\nrelease\nresume\nstatus' ]]
: > "$temporary/calls"; state=draining; fail_inspect=false; fixture_runtime_ready=false
hive_magnus_agent_enroll '{"mode":"inspect"}' > "$temporary/result"
[[ $(cat "$temporary/calls") == $'status\nagent-install\npause\ninspect\ninspect\napply\nrelease\nresume' ]]
: > "$temporary/calls"; state=enrolled
hive_magnus_agent_enroll '{"mode":"inspect"}' > "$temporary/result"
[[ $(cat "$temporary/calls") == $'status\nagent-install\nrelease\nresume\nstatus' ]]
jq -e '.agentRuntime.version=="9.9.9" and .agentRuntime.supervisor==true' "$temporary/result" >/dev/null
# Do not return a stale success when the repaired runtime cannot be read back.
: > "$temporary/calls"; fail_status_readback=true
if hive_magnus_agent_enroll '{"mode":"inspect"}' > "$temporary/result" 2>&1; then exit 1; fi
[[ $(cat "$temporary/calls") == $'status\nagent-install\nrelease\nresume\nstatus' ]]
fail_status_readback=false
# A selected gateway's machine routes must validate before profiles pause.
: > "$temporary/calls"; state=draining; fixture_runtime_ready=true
hive_magnus_agent_enroll '{"mode":"inspect","gatewaySelected":true}' > "$temporary/result"
[[ $(cat "$temporary/calls") == $'status\nterminal-preflight\npause\ninspect\ninspect\napply\nrelease\nresume' ]]
: > "$temporary/calls"; fail_terminal_preflight=true
if hive_magnus_agent_enroll '{"mode":"inspect","gatewaySelected":true}' > "$temporary/result" 2>&1; then exit 1; fi
[[ $(cat "$temporary/calls") == $'status\nterminal-preflight' ]]
: > "$temporary/calls"; state=enrolled
if hive_magnus_agent_enroll '{"mode":"inspect","gatewaySelected":true}' > "$temporary/result" 2>&1; then exit 1; fi
[[ $(cat "$temporary/calls") == $'status\nrelease\nresume\nterminal-preflight' ]]
printf 'Passed: discovery preparation, exact final-snapshot approval, pause/review/apply/resume, failed-review recovery and enrolled maintenance recovery.\n'

# Exercise the actual host collector with transient and persistent health-check
# processes. No Docker daemon or sleeps are used by this fixture.
source <(sed -n '/^gateway_processes() {$/,/^}$/p' "$HIVE_ROOT/scripts/suite/magnus-agent-host.sh")
die() { printf '%s\n' "$*" >&2; return 1; }
docker() {
  local count=0
  [[ ! -f "$temporary/gateway-reads" ]] || count=$(cat "$temporary/gateway-reads")
  count=$((count+1)); printf '%s\n' "$count" > "$temporary/gateway-reads"
  printf 'PID PPID COMMAND\n1 0 docker-init\n6 1 node-MainThread\n'
  if [[ ${gateway_busy:-false} == true || "$count" == 1 || "$count" == 3 ]]; then
    printf '7 0 node-MainThread\n'
  fi
}
sleep() { printf 'wait\n' >> "$temporary/gateway-waits"; }
gateway_processes example-gateway > "$temporary/gateway-snapshot"
[[ $(cat "$temporary/gateway-reads") == 5 ]]
[[ $(wc -l < "$temporary/gateway-waits") == 4 ]]
jq -e 'length==2 and .[1].ppid==.[0].pid' "$temporary/gateway-snapshot" >/dev/null
rm "$temporary/gateway-reads" "$temporary/gateway-waits"
gateway_busy=true
if gateway_processes example-gateway > "$temporary/gateway-snapshot" 2> "$temporary/gateway-refused"; then exit 1; fi
[[ $(cat "$temporary/gateway-reads") == 24 ]]
[[ $(wc -l < "$temporary/gateway-waits") == 23 ]]
[[ ! -s "$temporary/gateway-snapshot" ]]
grep -q 'pause unrelated work and retry' "$temporary/gateway-refused"
printf 'Passed: gateway process inventory waits for two identical read-only snapshots, and refuses persistent extra processes within a bounded window.\n'

# Build the cron entry with the actual installer formatter, then exercise both
# independent observations. These fixtures never read or change a real crontab.
(
  source "$HIVE_ROOT/scripts/suite/retention-schedule.sh"
  source <(sed -n '/^retention_schedule_proof() {$/,/^}$/p' "$HIVE_ROOT/scripts/suite/magnus-agent-host.sh")
  die() { printf '%s\n' "$*" >&2; exit 1; }
  HIVE_CONFIG="$temporary/retention-installation.json"
  XDG_STATE_HOME="$temporary/state"
  printf '{"installation":"example-suite","retention":{"schedule":"03:40"}}\n' > "$HIVE_CONFIG"
  fixture_controller_sha=$(printf 'a%.0s' {1..64})
  fixture_installed_sha=$fixture_controller_sha
  hive_controller_digest() { printf '%s\n' "$fixture_controller_sha"; }
  hive_retention_schedule_installed() { jq -nc --arg sha "$fixture_installed_sha" '{controllerSourceSHA256:$sha}'; }
  id() { [[ "$*" == -un ]] && printf 'deploy\n'; }
  hive_retention_crontab_read() { cp -- "$temporary/retention-crontab" "$1"; }
  crontab() { [[ "$*" == '-u deploy -l' ]] || return 1; cat -- "$temporary/retention-crontab"; }
  expected=$(hive_retention_schedule_entry 03:40 "$(realpath -e -- "$HIVE_ROOT/hive.sh")" "$HIVE_CONFIG" \
    "$(hive_retention_schedule_state)/retention-schedule.log" "$(hive_retention_schedule_search_path)")
  printf '%s\n' "$expected" > "$temporary/retention-crontab"
  request=$(jq -nc --argjson proof "$(hive_retention_schedule_review)" '{retentionSchedule:$proof}')
  jq -e '.retentionSchedule.username=="deploy"' <<< "$request" >/dev/null
  retention_schedule_proof > "$temporary/retention-source"
  # Use Node's content-digest implementation independently of the shell hasher.
  printf '%s' "$expected" | node --input-type=module -e '
    import {createHash} from "node:crypto"; import {readFileSync} from "node:fs";
    const source=JSON.parse(readFileSync(process.argv[1],"utf8"));
    const digest=createHash("sha256").update("magnus.scheduler-content.v2\0").update(readFileSync(0)).digest("hex");
    if(source.length!==1||source[0].identityVersion!==2||source[0].sourceSha256!==digest||source[0].count!==1) process.exit(1);
  ' "$temporary/retention-source"
  for edit in command controller time config path log marker; do
    case "$edit" in
      command) edited=${expected/ backups schedule run / backups prune --apply };;
      controller) edited=${expected/\/hive.sh /\/other.sh };;
      time) edited="41${expected#40}";;
      config) edited=${expected/--config "$HIVE_CONFIG"/--config /opt/other.json};;
      path) edited=${expected/PATH=/PATH=/opt/foreign:};;
      log) edited=${expected/retention-schedule.log/other.log};;
      marker) edited="0 0 * * * /bin/false # hive-retention-schedule config=$HIVE_CONFIG";;
    esac
    printf '%s\n' "$edited" > "$temporary/retention-crontab"
    [[ $(hive_retention_schedule_review) == null ]]
    if (retention_schedule_proof) > /dev/null 2>&1; then exit 1; fi
  done
  printf '%s\n%s\n' "$expected" "$expected" > "$temporary/retention-crontab"
  [[ $(hive_retention_schedule_review) == null ]]
  if (retention_schedule_proof) > /dev/null 2>&1; then exit 1; fi
  printf '%s\n' "$expected" > "$temporary/retention-crontab"
  fixture_installed_sha=$(printf 'b%.0s' {1..64})
  [[ $(hive_retention_schedule_review) == null ]]
)
printf 'Passed: exact installed-controller retention cron provenance, independent root read, edited fields, forged marker, duplicates and changed receipt refusals.\n'
