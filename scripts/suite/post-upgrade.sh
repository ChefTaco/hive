#!/usr/bin/env bash
# hive.sh post-upgrade: the steps that follow an upgrade, in one command. It checks the Magnus
# host agent on the Magnus host against the release's pinned agent and upgrades it through the
# existing magnus-agent paths. It adds the browser sign-in settings and HiveXUI browser clients
# that are missing, using console-clients add. It asks Magnus whether any Ardent installation is behind the Ardent
# its node agent stages, read only. Then it lists what is left for the operator. Every change goes
# through the confirmations of the command it uses; nothing is changed without them. Each step it
# finds done is marked done in the setup checklist the registry recorded, at once and idempotently.

# Runs one controller command as its own process, so that its errexit and traps behave exactly as
# when the operator runs it. It uses the same installation file and verified release.
hive_post_upgrade_run() {
  local -a confirmation=()
  [[ "${HIVE_CONFIRMED:-false}" != true ]] || confirmation=(--yes)
  bash "$HIVE_ROOT/hive.sh" "$@" --config "${HIVE_REGISTRY_ORIGINAL_CONFIG:-$HIVE_CONFIG}" --release "$HIVE_VERSION" \
    --manifest "$HIVE_MANIFEST" --signature "$HIVE_SIGNATURE" --trust-key "$HIVE_TRUST_KEY" "${confirmation[@]}"
}

# Marks a recorded setup checklist item done. Nothing happens when the registry recorded no
# checklist (a registry before 1.3.0) or the item is not on it or already done.
hive_post_upgrade_done() {
  [[ -n "${HIVE_POST_UPGRADE_CHECKLIST:-}" ]] || return 0
  hive_checklist_settle "$HIVE_POST_UPGRADE_CHECKLIST" "$1" done || return 0
  HIVE_POST_UPGRADE_CHECKLIST=$(jq -c --arg id "$1" 'map(if .id==$id then .status="done" else . end)' <<< "$HIVE_POST_UPGRADE_CHECKLIST")
}

# The step for the Magnus agent on the Magnus host: done, a command to run, or nothing to do.
hive_post_upgrade_agent() {
  local status installed wanted
  jq -e '.components.magnus!=null' "$HIVE_CONFIG" >/dev/null || return 0
  wanted=$(hive_magnus_agent_release | jq -er .version) || return 0
  if ! status=$(hive_post_upgrade_run magnus-agent status 2>/dev/null); then
    printf -- '- Magnus agent: could not be checked. Run: ./hive.sh magnus-agent status --config %s\n' "${HIVE_REGISTRY_ORIGINAL_CONFIG:-$HIVE_CONFIG}"
    return 0
  fi
  installed=$(jq -r '.installedVersion // empty' <<< "$status")
  if [[ -z "$installed" ]]; then
    printf -- '- Magnus agent: not installed on the Magnus host. Nothing to upgrade.\n'
    return 0
  fi
  if [[ "$installed" == "$wanted" ]]; then
    printf -- '- Magnus agent: %s, as this release pins.\n' "$installed"
    hive_post_upgrade_done magnus-agent-enrolled
    # A release can change only the signed reviewed-extension list; the current agent gets it.
    if jq -e '.components.magnus.reviewedExtensions!=null' "$HIVE_MANIFEST" >/dev/null 2>&1; then
      printf '  This release pins signed reviewed-extension list %s:\n' "$(jq -r .components.magnus.reviewedExtensions.version "$HIVE_MANIFEST")"
      hive_post_upgrade_run magnus-agent reviewed-extensions ||
        printf '  The list was not installed; see above. Rerun: ./hive.sh magnus-agent reviewed-extensions --config %s\n' "${HIVE_REGISTRY_ORIGINAL_CONFIG:-$HIVE_CONFIG}"
    fi
    return 0
  fi
  printf -- '- Magnus agent: %s on the Magnus host; this release pins %s.\n' "$installed" "$wanted"
  # Topology is not enrollment authority. Package updates preserve an operator's limited,
  # Ardent-only or full-node posture; full enrollment requires its separate explicit command.
  # An upgraded agent that has a node key keeps it. Before Magnus 3.0.0 one without a key binds it
  # by Magnus's automatic upgrade of existing nodes; from 3.0.0 the install enrolls it with a token.
  if hive_magnus_node_keys_only; then
    printf '  Its node key: kept when it has one; an agent without a key is enrolled with a one-time token, because this Magnus accepts node keys only.\n'
  else
    printf '  Its node key: nothing to do. An upgraded agent binds its own key automatically when Magnus has per-node credentials.\n'
  fi
  if hive_post_upgrade_run magnus-agent install; then hive_post_upgrade_done magnus-agent-enrolled
  else printf '  The agent update did not finish (the agent, or its signed reviewed-extension list); see above. Rerun: ./hive.sh magnus-agent install --config %s\n' "${HIVE_REGISTRY_ORIGINAL_CONFIG:-$HIVE_CONFIG}"; fi
}

# Magnus 3.0.0 or later accepts node keys only: what its fleet summary still blocks, read from Magnus
# on its host, or where to look when it cannot be read here (an external Magnus, no answer).
hive_post_upgrade_node_keys() {
  local summary
  jq -e '.components.magnus!=null or .external.magnus!=null' "$HIVE_CONFIG" >/dev/null || return 0
  hive_magnus_node_keys_only || return 0
  if jq -e '.components.magnus!=null' "$HIVE_CONFIG" >/dev/null && summary=$(hive_magnus_node_summary 2>/dev/null) && jq -e '.supported==true' <<< "$summary" >/dev/null 2>&1; then
    if jq -e '.enforceReady==true' <<< "$summary" >/dev/null; then
      printf -- '- Magnus node keys: no blockers; every agent authenticates with its own key (mode %s).\n' "$(jq -r '.mode // "unknown"' <<< "$summary")"
      hive_post_upgrade_done magnus-node-keys
    else
      printf -- '- Magnus node keys: %s\n' "$(jq -r '[.blockers[]|"\(.code) (\(.count))"]|join(", ")' <<< "$summary")"
      printf '  Enroll or upgrade those agents: ./hive.sh magnus-agent install --config %s --host HOST enrolls an agent without a key with a one-time token. Magnus lists the nodes in GET /api/v1/node-credentials/summary. See UPGRADING.md, "Magnus 3.0.0: node keys only".\n' "${HIVE_REGISTRY_ORIGINAL_CONFIG:-$HIVE_CONFIG}"
    fi
    if jq -e '.modeDeprecated==true' <<< "$summary" >/dev/null; then
      printf '  Magnus runs with an explicit NODE_AUTH_MODE=%s, which is deprecated and removed in its next major: remove it from magnus.env once the summary has no blockers.\n' "$(jq -r .mode <<< "$summary")"
    fi
  else
    printf -- '- Magnus node keys: this Magnus accepts node keys only. Check its fleet summary, GET /api/v1/node-credentials/summary (ADMIN): enforceReady must be true. See UPGRADING.md, "Magnus 3.0.0: node keys only".\n'
  fi
}

# The Ardent installations: read from Magnus, never changed here. Update package replaces the
# runtime that a person's agents run on, so Magnus refuses it while a profile runs, and each
# extension's peer pins are only proven by the install itself; both stay a decision in HiveXUI.
# When every installation already runs the Ardent its node agent stages, the step is done.
hive_post_upgrade_ardent() {
  local summary lagging
  if summary=$(hive_magnus_ardent_installations 2>/dev/null); then lagging=$(hive_checklist_ardent_lagging "$summary"); else lagging=null; fi
  if [[ "$lagging" == '[]' ]]; then
    printf -- '- Ardent: every installation runs the Ardent version its node agent stages; nothing to update.\n'
    hive_post_upgrade_done ardent-packages-updated
    return 0
  fi
  if [[ "$lagging" == null ]]; then
    printf -- '- Ardent: Magnus could not be asked from here about its Ardent installations.\n'
  else
    printf -- '- Ardent: %s installation(s) to update:\n' "$(jq -r length <<< "$lagging")"
    jq -r '.[]|"    \(.name): \(.reason)"' <<< "$lagging"
  fi
  printf '  In HiveXUI, open Magnus > Ardent > Installations. Stop running profiles, choose Update package, then start them again. Rerun post-upgrade to confirm, or record it with ./hive.sh setup done ardent-packages-updated.\n'
}

# Browser sign-in, whatever set the installation up: Oathweave's browser issuer, discovery URLs
# and client policies, Emberpath without its password relay, and the browser clients for products
# added since the Oathweave store was created. The command adds only what is missing and reports
# "nothing to add" otherwise.
hive_post_upgrade_clients() {
  jq -e '.components.oathweave!=null and .console!=null' "$HIVE_CONFIG" >/dev/null || return 0
  printf -- '- Browser sign-in settings and HiveXUI browser clients in Oathweave:\n'
  if hive_post_upgrade_run console-clients add; then hive_post_upgrade_done oathweave-console-clients
  else printf '  Not applied; see above. Rerun: ./hive.sh console-clients add --config %s\n' "${HIVE_REGISTRY_ORIGINAL_CONFIG:-$HIVE_CONFIG}"; fi
}

# Fleet agents that are already current get only the release's signed reviewed-extension list.
hive_post_upgrade_fleet_list() {
  jq -e '.components.magnus.reviewedExtensions!=null' "$HIVE_MANIFEST" >/dev/null 2>&1 || return 0
  printf '  This release pins signed reviewed-extension list %s. Fleet agents that already run the pinned version get it with ./hive.sh magnus-agent reviewed-extensions --config %s --host HOST.\n' \
    "$(jq -r .components.magnus.reviewedExtensions.version "$HIVE_MANIFEST")" "$HIVE_CONFIG"
}

hive_post_upgrade() {
  HIVE_POST_UPGRADE_CHECKLIST=$(hive_checklist_recorded 2>/dev/null) || HIVE_POST_UPGRADE_CHECKLIST=''
  printf 'After the upgrade to %s:\n' "$HIVE_VERSION"
  hive_post_upgrade_agent
  hive_post_upgrade_node_keys
  hive_post_upgrade_clients
  if jq -e '.components.magnus!=null or .external.magnus!=null' "$HIVE_CONFIG" >/dev/null; then
    hive_post_upgrade_ardent
    if hive_magnus_node_keys_only; then
      printf -- '- Fleet hosts with their own Magnus agent: run ./hive.sh magnus-agent install --config %s --host HOST for each one. Agents with a node key keep it; an agent without one is enrolled with a one-time token. No fleet-wide node secret is copied to agents any more.\n' "$HIVE_CONFIG"
      hive_post_upgrade_fleet_list
    else
      printf -- '- Fleet hosts with their own Magnus agent: run ./hive.sh magnus-agent install --config %s --host HOST for each one. Upgraded agents bind their node keys automatically; only new agents are enrolled with a one-time token.\n' "$HIVE_CONFIG"
      hive_post_upgrade_fleet_list
    fi
  fi
  case "$(hive_checklist_certificate_scheduled)" in
    false) printf -- '- HTTPS certificate: nothing renews it on this host. See deployment/QUICKSTART.md, section 9.\n';;
    true) hive_post_upgrade_done certificate-renewal;;
  esac
  if [[ -n "$HIVE_POST_UPGRADE_CHECKLIST" ]]; then hive_checklist_print_pending "$HIVE_POST_UPGRADE_CHECKLIST"; fi
  printf 'Check the result with: ./hive.sh doctor --config %s\n' "${HIVE_REGISTRY_ORIGINAL_CONFIG:-$HIVE_CONFIG}"
}
