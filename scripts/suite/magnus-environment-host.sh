#!/usr/bin/env bash
# Definitions only, transported after env-file-host.sh and before the host scripts that check a
# Magnus environment for a Magnus 4 start: the readiness check before an upgrade
# (magnus-agent-host.sh) and the compatibility step on the Magnus host
# (hive_magnus_upgrade_preflight in initialize-migrations-host.sh). Names and states only; no value
# leaves these functions.
# X.Y.Z[-PRERELEASE] is at least the release FLOOR (X.Y.Z): a prerelease of the floor itself is not.
hive_magnus_floor_met() { # VERSION FLOOR
  [[ "$2" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 1
  [[ "$1" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)(-[0-9A-Za-z.-]+)?$ ]] || return 1
  local core=${BASH_REMATCH[1]}.${BASH_REMATCH[2]}.${BASH_REMATCH[3]} prerelease=${BASH_REMATCH[4]}
  jq -en --arg core "$core" --arg floor "$2" --argjson prerelease "$([[ -n "$prerelease" ]] && printf true || printf false)" \
    '($core|split(".")|map(tonumber)) as $c | ($floor|split(".")|map(tonumber)) as $f | $c > $f or ($c == $f and ($prerelease|not))' >/dev/null
}
# The purpose secrets Magnus 4 requires to be distinct from each other (Magnus's own env check).
hive_magnus_purpose_secrets='API_SECRET JWT_SECRET NODE_MANAGER_SECRET AGENT_DISCOVERY_SECRET CREDENTIAL_ROTATION_KEY AUDIT_HMAC_SECRET RESULT_SIGNING_SECRET RESULT_SIGNING_PREVIOUS_SECRET LOG_INGEST_SIGNING_SECRET LOG_INGEST_PREVIOUS_SIGNING_SECRET METRICS_TOKEN WEBHOOK_ENCRYPTION_KEY RESOURCE_ENROLLMENT_DASHBOARD_SECRET SECURITY_APPROVAL_BRIDGE_TOKEN COMMAND_RECONCILIATION_SECRET RESOURCE_PARTICIPANT_RECONCILIATION_SECRET SHARED_RESOURCE_RECONCILIATION_SECRET'
# The state of one Magnus environment FILE for a Magnus 4 start, on standard output as JSON, names
# and states only: whether every line reads as Compose reads it, JWT_SECRET (set, short under 32
# characters, reused when another purpose secret has the same value, missing), IAM_CORE_URL (set
# when non-empty) and OATHWEAVE_ISSUER (set or missing). Shared by the readiness check before an
# upgrade (magnus-agent-host.sh) and the compatibility step on the Magnus host.
hive_magnus_environment_state() { # FILE
  local file=$1 jwt='' state=missing name value iam=unset issuer=missing
  if ! hive_env_check_file "$file" 2>/dev/null; then jq -nc '{readable:false}'; return 0; fi
  jwt=$(hive_env_get "$file" JWT_SECRET) || { jq -nc '{readable:false}'; return 0; }
  if [[ -n "$jwt" ]]; then
    state=set; (( ${#jwt} >= 32 )) || state=short
    for name in $hive_magnus_purpose_secrets; do
      [[ "$name" != JWT_SECRET ]] || continue
      value=$(hive_env_get "$file" "$name") || { jq -nc '{readable:false}'; return 0; }
      if [[ -n "$value" && "$value" == "$jwt" ]]; then state=reused; break; fi
    done
  fi
  value=$(hive_env_get "$file" IAM_CORE_URL) || { jq -nc '{readable:false}'; return 0; }
  [[ -z "${value//[[:space:]]/}" ]] || iam=set
  value=$(hive_env_get "$file" OATHWEAVE_ISSUER) || { jq -nc '{readable:false}'; return 0; }
  [[ -z "${value//[[:space:]]/}" ]] || issuer=set
  jq -nc --arg jwt "$state" --arg iam "$iam" --arg issuer "$issuer" '{readable:true,jwtSecret:$jwt,iamCoreUrl:$iam,oathweaveIssuer:$issuer}'
}
