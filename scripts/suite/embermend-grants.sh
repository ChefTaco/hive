#!/usr/bin/env bash

# The operator's Embermend grant follows the pinned Embermend. Embermend 0.7.0 adds the
# operator-only permission jobs:recover (hive_embermend_jobs_recover), and Embermend allows only
# what both the token and the grant hold, so the grant fresh setup or admin-access wrote gains it
# on install and upgrade into such a release, and loses it again on a rollback to an earlier one
# (Embermend 0.6.1 refuses a grant naming a permission it does not know). Only an operator grant
# that is exactly one of the two reviewed lists changes; any other grant was written by hand and
# is kept. The worker reads the same grants.

hive_embermend_grants_action() { # HOST INPUT
  HIVE_HOST_ACTION=embermend-grants HIVE_EMBERMEND_GRANTS_INPUT=$2 hive_host "$1" "$(cat "$HIVE_ROOT/scripts/suite/embermend-grants-host.sh")"
}

hive_embermend_grants_provision() {
  local host result
  jq -e '.components.embermend!=null' "$HIVE_CONFIG" >/dev/null || return 0
  host=$(jq -r .components.embermend.host "$HIVE_CONFIG")
  result=$(hive_embermend_grants_action "$host" "$(jq -nc --argjson jobsRecover "$(if hive_embermend_jobs_recover; then printf true; else printf false; fi)" '{jobsRecover:$jobsRecover}')") ||
    hive_die 'The Embermend operator grants could not be brought in line with the release; no service was changed'
  if jq -e '.changed|length>0' <<< "$result" >/dev/null; then
    printf 'Embermend operator grants %s embermend jobs:recover (%s).\n' "$(jq -r 'if .jobsRecover then "now include" else "no longer include" end' <<< "$result")" "$(jq -r '.changed|join(", ")' <<< "$result")" >&2
  fi
}
