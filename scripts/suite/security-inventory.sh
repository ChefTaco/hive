#!/usr/bin/env bash

# Cindertrace's Magnus inventory. Cindertrace reads Magnus's node inventory
# (GET /api/v1/security-integration/inventory) with a dedicated bearer, and with it joins cases by
# a node's ID, name, host name and address. On install and upgrade, where the suite runs
# Cindertrace and Magnus, or Cindertrace beside an external Magnus, this generates the bearer once
# on Cindertrace's host, gives Cindertrace the inventory URL and the bearer (MAGNUS_INVENTORY_URL,
# MAGNUS_INVENTORY_TOKEN) and Magnus its SHA-256 (SECURITY_INVENTORY_TOKEN_SHA256); for an external
# Magnus the digest goes into the entries file the identity host keeps for the operator. Every
# Cindertrace (from 0.1.0) and Magnus (from 1.0.0) release reads these settings, so no pinned
# version gates it. An inventory bearer the operator configured, in either product, is kept.

hive_security_inventory_path=/api/v1/security-integration/inventory

hive_security_inventory_action() { # HOST ACTION INPUT
  HIVE_HOST_ACTION=$2 HIVE_SECURITY_INVENTORY_INPUT=$3 hive_host "$1" "$(cat "$HIVE_ROOT/scripts/suite/env-file-host.sh" "$HIVE_ROOT/scripts/suite/security-inventory-host.sh")"
}

# Where Cindertrace reads the inventory and who holds the Magnus side, or only notes.
hive_security_inventory_plan() {
  jq -c --arg path "$hive_security_inventory_path" '
    . as $c |
    def standard($name): $c.components[$name].envFile == ($c.hosts[$c.components[$name].host].directory+"/config/"+$name+".env");
    def outside: "uses an environment file outside its installation directory, so Cindertrace'"'"'s Magnus inventory is not configured; see deployment/FULL.md#cindertraces-magnus-inventory to set it by hand.";
    if .components.cindertrace==null then {notes:[]}
    elif (standard("cindertrace")|not) then {notes:["Cindertrace "+outside]}
    elif .components.magnus!=null then
      (.bootstrap.productEndpoints.magnus.origin // (if .components.magnus.host==.components.cindertrace.host then "https://magnus:4000" else null end)) as $origin |
      if (standard("magnus")|not) then {notes:["Magnus "+outside]}
      elif $origin==null then {notes:["Magnus runs on another host than Cindertrace without an HTTPS endpoint, so Cindertrace'"'"'s Magnus inventory is not configured."]}
      else {cindertraceHost:.components.cindertrace.host,url:($origin+$path),magnusHost:.components.magnus.host,notes:[]} end
    elif .external.magnus!=null and .components.oathweave!=null and .bootstrap!=null then
      {cindertraceHost:.components.cindertrace.host,url:((.external.magnus.url|rtrimstr("/"))+$path),externalHost:.components.oathweave.host,notes:[]}
    else {notes:[]} end' "$HIVE_CONFIG"
}

hive_security_inventory_provision() {
  local plan result note digest
  plan=$(hive_security_inventory_plan) || hive_die 'The Cindertrace inventory plan could not be read'
  while IFS= read -r note; do printf 'Note: %s\n' "$note" >&2; done < <(jq -r '.notes[]' <<< "$plan")
  jq -e '.cindertraceHost!=null' <<< "$plan" >/dev/null || return 0
  # Magnus accepts one inventory bearer: one it already accepts for something else stays, and
  # then nothing is changed.
  if jq -e '.magnusHost!=null' <<< "$plan" >/dev/null; then
    result=$(hive_security_inventory_action "$(jq -r .magnusHost <<< "$plan")" security-inventory-magnus-check '{}') ||
      hive_die 'Magnus could not be checked for its inventory bearer; no service was changed'
  fi
  result=$(hive_security_inventory_action "$(jq -r .cindertraceHost <<< "$plan")" security-inventory-cindertrace "$(jq -c --argjson magnus "${result:-null}" '{url,magnusSha256:($magnus.sha256 // "")}' <<< "$plan")") ||
    hive_die 'Cindertrace could not be configured to read the Magnus inventory; no service was changed'
  if jq -e '.kept' <<< "$result" >/dev/null; then
    printf 'Note: %s\n' "$(jq -r .kept <<< "$result")" >&2; return 0
  fi
  digest=$(jq -er '.sha256|select(test("^[0-9a-f]{64}$"))' <<< "$result") || hive_die 'Cindertrace returned no inventory bearer digest'
  if jq -e '.magnusHost!=null' <<< "$plan" >/dev/null; then
    hive_security_inventory_action "$(jq -r .magnusHost <<< "$plan")" security-inventory-magnus "$(jq -nc --arg sha "$digest" '{sha256:$sha}')" >/dev/null ||
      hive_die 'Magnus could not be set to accept the Cindertrace inventory bearer; Cindertrace has it, and the next install or upgrade completes it'
  else
    result=$(hive_security_inventory_action "$(jq -r .externalHost <<< "$plan")" security-inventory-external "$(jq -nc --arg sha "$digest" '{sha256:$sha}')") ||
      hive_die 'The external Magnus entries could not be updated with the Cindertrace inventory digest'
    if jq -e '.missing==true' <<< "$result" >/dev/null; then
      # Only the digest, which is no secret: the bearer stays on Cindertrace's host.
      printf 'External Magnus: add SECURITY_INVENTORY_TOKEN_SHA256=%s to the environment of the Magnus at %s and restart it. Until then Cindertrace reports its Magnus inventory as failing. See deployment/FULL.md#cindertraces-magnus-inventory\n' "$digest" "$(jq -r .external.magnus.url "$HIVE_CONFIG")" >&2
    elif jq -e '.changed|length>0' <<< "$result" >/dev/null; then
      printf 'External Magnus: add SECURITY_INVENTORY_TOKEN_SHA256 from %s/config/.initializer/external-magnus.env on host %s to the environment of the Magnus at %s and restart it. Until then Cindertrace reports its Magnus inventory as failing. See deployment/FULL.md#cindertraces-magnus-inventory\n' \
        "$(jq -r --arg host "$(jq -r .externalHost <<< "$plan")" '.hosts[$host].directory' "$HIVE_CONFIG")" "$(jq -r .externalHost <<< "$plan")" "$(jq -r .external.magnus.url "$HIVE_CONFIG")" >&2
    fi
  fi
}
