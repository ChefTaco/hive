#!/usr/bin/env bash
# Product-owned bootstrap contracts. Called by the fresh initializer after all hosts have passed
# preflight, and by hive.sh add for one product added to an existing installation
# (add-product-host.sh). No existing product state is adopted here.

# Ardent Project Studio's Oathweave machine clients. Oathweave binds one audience to a client.
studio_magnus_client=ardentstudio-magnus
studio_hivemem_client=ardentstudio-hivemem
# Magnus's own HiveMem service identity: it enrolls Ardent agents and creates their workspace.
# Its secret is generated where Oathweave and Magnus run together; without that, it is not configured.
magnus_hivemem_client=magnus-hivemem
magnus_hivemem_permissions='["admin:agents","workspaces:write","memories:read","memories:write","sessions:read","sessions:write"]'

# The generated secrets a full-profile product's configuration reads, besides its account ID.
# Magnus's HiveMem client secret (magnus-hivemem-client) is not listed: it exists only where
# Magnus has a HiveMem service identity.
hive_full_secret_names() {
  local name
  case $1 in
    cindertrace) printf '%s\n' security-db security-redis security-admin-password security-session security-console security-audit security-receipt security-backup security-rate;;
    chattermost) printf '%s\n' chat-db chat-cookie chat-token chat-admin-password chat-bot;;
    # The fleet-wide node secrets (magnus-manager, magnus-result, magnus-reconcile) only for a Magnus
    # before 3.0.0: from 3.0.0 nodes authenticate with their own keys only.
    magnus)
      for name in magnus-db magnus-redis magnus-api magnus-jwt magnus-manager magnus-audit magnus-result magnus-log magnus-rotation magnus-metrics magnus-webhook magnus-reconcile magnus-resource-review; do
        if [[ "${magnus_node_keys_only:-false}" == true && "$name" =~ ^magnus-(manager|result|reconcile)$ ]]; then continue; fi
        printf '%s\n' "$name"
      done;;
    magnus-gateway) printf '%s\n' magnus-gateway-api magnus-gateway-drain;;
    emberfold) printf '%s\n' context-api;;
    embermend) printf '%s\n' embermend-db embermend-magnus embermend-coordinator embermend-verifier;;
    ardentstudio) printf '%s\n' studio-id studio-magnus-client studio-hivemem-client;;
    *) return 1;;
  esac
}

# The Oathweave machine clients a product's configuration uses, as {CLIENT:{policy,secret}}: the
# IAM_MACHINE_CLIENT_POLICIES entry and the name of the generated secret IAM_MACHINE_CLIENT_SECRETS
# holds for it. Magnus's is its HiveMem service identity.
hive_full_machine_clients() {
  case $1 in
    # Studio's service identities. Its Magnus tokens use the browser issuer, the one Magnus verifies
    # people on, so Magnus can relate the service to the person it acts for. HiveMem links services
    # on the native issuer. Each token carries only the permissions Studio requests as its scope.
    ardentstudio) jq -nc --arg magnus "$studio_magnus_client" --arg memory "$studio_hivemem_client" '{
      ($magnus):{policy:{audience:"magnus",permissions:["magnus:ardent"],lifetimeSeconds:300,rotationOwner:"hive-suite",issuer:"browser"},secret:"studio-magnus-client"},
      ($memory):{policy:{audience:"hivemem",permissions:["hivemem:workspaces:write","hivemem:memories:write"],lifetimeSeconds:300,rotationOwner:"hive-suite"},secret:"studio-hivemem-client"}}';;
    embermend) jq -nc '{
      "embermend-coordinator":{policy:{audience:"embermend",permissions:["embermend:read","embermend:evidence","embermend:assess","embermend:prepare","embermend:propose","embermend:publish-explanation"],lifetimeSeconds:300,rotationOwner:"hive-suite",issuer:"browser"},secret:"embermend-coordinator"},
      "embermend-verifier":{policy:{audience:"embermend",permissions:["embermend:read","embermend:evidence","embermend:ingest"],lifetimeSeconds:300,rotationOwner:"hive-suite",issuer:"browser"},secret:"embermend-verifier"}}';;
    # Magnus enrolls each Ardent agent in HiveMem: it holds every scope it grants an agent.
    magnus) jq -nc --arg client "$magnus_hivemem_client" --argjson scopes "$magnus_hivemem_permissions" '{($client):{policy:{audience:"hivemem",permissions:($scopes|map("hivemem:"+.)),lifetimeSeconds:300,rotationOwner:"hive-suite"},secret:"magnus-hivemem-client"}}';;
    *) printf '{}\n';;
  esac
}
# The Oathweave token-exchange policies a product's configuration uses, as IAM_TOKEN_EXCHANGE_POLICIES
# entries by client. Studio acts for a signed-in person in Magnus only with that person's own token:
# as its Magnus client it exchanges the token the person presented (audience ardentstudio) for a
# short-lived one addressed to Magnus, which names the person and that client as the actor. A
# delegated token carries at most the three role permissions, never magnus:terminal. The entry is
# all Oathweave needs: the client is one it manages through IAM_MACHINE_CLIENT_SECRETS, and from the
# release after 2.9.3 it exchanges for such a client while its entry exists, with nothing stored
# on the client's record (2.9.3 and earlier exchange nothing for it).
# Only where the controller says so (studioTokenExchange, host-request.jq): beside a Magnus that
# accepts an exchanged token on its Ardent bridge alone, or one the suite does not run. An upgrade
# gives an installation that already runs Studio the same entry (hive_studio_exchange_stage in
# initialize-migrations-host.sh, which repeats it: that file travels without this one).
hive_full_exchange_policies() {
  case $1 in
    ardentstudio)
      jq -e '.studioTokenExchange==true' <<< "$input" >/dev/null || { printf '{}\n'; return 0; }
      jq -nc --arg magnus "$studio_magnus_client" '{
      ($magnus):{subjectAudiences:["ardentstudio"],audiences:{magnus:{permissions:["magnus:view","magnus:operate","magnus:admin"],lifetimeSeconds:120}}}}';;
    *) printf '{}\n';;
  esac
}
# SECRETS-JSON with the secrets of CLIENTS-JSON (hive_full_machine_clients), read from $state/secrets.
hive_full_machine_secrets() { # CLIENTS-JSON SECRETS-JSON
  local secrets=$2 id name
  while IFS=$'\t' read -r id name; do
    secrets=$(jq -c --arg id "$id" --rawfile value "$state/secrets/$name" '. + {($id):($value|rtrimstr("\n"))}' <<< "$secrets")
  done < <(jq -r 'to_entries[]|[.key,.value.secret]|@tsv' <<< "$1")
  printf '%s\n' "$secrets"
}
# A HiveMem service link on Oathweave's native issuer, with the scope ceiling its client's policy grants.
hive_full_memory_service() { # PRODUCT NATIVE-ISSUER
  case $1 in
    ardentstudio) jq -nc --arg issuer "$2" --arg client "$studio_hivemem_client" '{issuer:$issuer,clientId:$client,localId:"ardentstudio",scopes:["workspaces:write","memories:write"]}';;
    magnus) jq -nc --arg issuer "$2" --arg client "$magnus_hivemem_client" --argjson scopes "$magnus_hivemem_permissions" '{issuer:$issuer,clientId:$client,localId:"magnus-ardent",scopes:$scopes}';;
    *) return 1;;
  esac
}
# Ardent Project Studio's Magnus client is a service link: role ARDENT_SERVICE, subject = client ID.
hive_full_studio_magnus_link() { # ISSUER
  jq -nc --arg issuer "$1" --arg studio "$studio_magnus_client" '{issuer:$issuer,subject:$studio,localUserId:"ardentstudio",role:"ARDENT_SERVICE"}'
}
# Embermend's grant in Magnus, under NAME: the hash of its Magnus token and no target yet.
hive_full_embermend_grant() { # NAME
  jq -nc --arg name "$1" --arg token "$(printf '%s' "$(secret embermend-magnus)" | sha256sum | cut -d ' ' -f1)" --arg installation "$installation" '{($name):{tokenSha256:$token,installationId:$installation,productInstallationId:$installation,applicationIds:[],targets:{}}}'
}
hive_full_configuration() {
  local component password image user uid gid hash_output password_hash endpoint hostname magnus_identities
  for component in magnus cindertrace chattermost; do
    has_component "$component" || continue
    case "$component" in magnus) password=$(secret magnus-db);; cindertrace) password=$(secret security-db);; chattermost) password=$(secret chat-db);; esac
    printf '%s\n' "$password" | publish_file "$component-postgres" "$directory/config/$component-postgres/password"
    if [[ "$component" != chattermost ]]; then
      case "$component" in magnus) password=$(secret magnus-redis);; cindertrace) password=$(secret security-redis);; esac
      printf 'bind 0.0.0.0\nprotected-mode yes\ndir /data\nappendonly yes\nappendfsync everysec\nrequirepass %s\n' "$password" | publish_file "$component-redis" "$directory/config/$component-redis/redis.conf"
    fi
  done
  # The gateway and the server must hold the same links.
  # Ardent Project Studio's Magnus client is a service link: role ARDENT_SERVICE, subject = client ID.
  # The HiveSkills registry's executor client is one too: role HIVESKILLS_SERVICE, subject = client
  # ID, local user = the registry ID (a key of MAGNUS_HIVESKILLS_DEPLOYMENTS_JSON), only for a Magnus
  # and gateway that know the role (skillsExecutorOathweave): an older one refuses it at startup.
  # An external Magnus holds the same links; the identity host writes them for the operator.
  # hive.sh add magnus-gateway gives the gateway the links its Magnus already holds.
  magnus_identities=${magnus_identities_override:-}
  if [[ -z "$magnus_identities" ]] && { has_component magnus || { [[ -n "$external_magnus" ]] && has_component oathweave; }; }; then
    magnus_identities=$(jq -nc --arg issuer "$issuer" --arg subject "$subject" --arg id "$(secret magnus-id)" '[{issuer:$issuer,subject:$subject,localUserId:$id,role:"ADMIN"}]')
    if selected ardentstudio; then magnus_identities=$(jq -c --argjson link "$(hive_full_studio_magnus_link "$issuer")" '. + [$link]' <<< "$magnus_identities"); fi
    if [[ "${skills_executor_oathweave:-false}" == true ]]; then
      magnus_identities=$(jq -c --arg issuer "$issuer" --arg subject "${skills_executor_client:-hiveskills-magnus-executor}" --arg registry "$(jq -r '.skillsDeployment.registryId // empty' <<< "$input")" '. + [{issuer:$issuer,subject:$subject,localUserId:$registry,role:"HIVESKILLS_SERVICE"}]' <<< "$magnus_identities")
    fi
  fi
  if has_component magnus; then
    {
      common_environment; resource_identity; line MAGNUS_HOME /data; line MAGNUS_AUTO_MIGRATE false; line MAGNUS_UPDATE_CHECK false; line MAGNUS_AGENT_UPGRADES false
      if selected embermend; then
        line MAGNUS_EMBERMEND_GRANTS_JSON "$(hive_full_embermend_grant embermend)"
      fi
      line DATABASE_URL "postgresql://magnus:$(secret magnus-db)@magnus-postgres:5432/magnus"
      line REDIS_URL "redis://:$(secret magnus-redis)@magnus-redis:6379"
      if [[ "$magnus_node_keys_only" == true ]]; then
        # Magnus 3.0.0 or later: nodes and decisions are signed with node and server keys only, so a
        # fresh Magnus gets none of the fleet-wide node secrets and agents need none.
        line API_SECRET "$(secret magnus-api)"; line JWT_SECRET "$(secret magnus-jwt)"
        line AUDIT_HMAC_SECRET "$(secret magnus-audit)"; line LOG_INGEST_SIGNING_SECRET "$(secret magnus-log)"
        line CREDENTIAL_ROTATION_KEY "$(secret magnus-rotation)"; line METRICS_TOKEN "$(secret magnus-metrics)"; line WEBHOOK_ENCRYPTION_KEY "$(secret magnus-webhook)"
      else
      line API_SECRET "$(secret magnus-api)"; line JWT_SECRET "$(secret magnus-jwt)"; line NODE_MANAGER_SECRET "$(secret magnus-manager)"
      line AUDIT_HMAC_SECRET "$(secret magnus-audit)"; line RESULT_SIGNING_SECRET "$(secret magnus-result)"; line LOG_INGEST_SIGNING_SECRET "$(secret magnus-log)"
      line CREDENTIAL_ROTATION_KEY "$(secret magnus-rotation)"; line METRICS_TOKEN "$(secret magnus-metrics)"; line WEBHOOK_ENCRYPTION_KEY "$(secret magnus-webhook)"
      # The node agents hold the same key (hive.sh magnus-agent install copies it), so an ADMIN can
      # settle an Ardent action whose outcome is unknown.
      line COMMAND_RECONCILIATION_SECRET "$(secret magnus-reconcile)"
      fi
      line RESOURCE_PARTICIPANT_RECONCILIATION_SECRET "$(secret magnus-resource-review)"
      line TLS_CERT_PATH /config/tls.crt; line TLS_KEY_PATH /config/tls.key; line CONTROL_API_BIND_HOST 0.0.0.0; line CONTROL_API_PORT 4000
      # Only an administrator may reach into the node Magnus itself runs on. In a container Magnus
      # cannot recognise its host, so the suite names that node where it knows the name
      # (magnusControlHostNodes, host-request.jq). An upgrade writes the same setting
      # (hive_magnus_control_host_stage in initialize-migrations-host.sh).
      if jq -e '(.magnusControlHostNodes // [])|length>0' <<< "$input" >/dev/null; then
        line MAGNUS_CONTROL_HOST_NODES "$(jq -r '.magnusControlHostNodes|join(",")' <<< "$input")"
      fi
      line CONTROL_API_URL "$(product_endpoint magnus https://magnus:4000)"; line CORS_ORIGIN "$origin"; line DASHBOARD_PUBLIC_ORIGIN "$origin"
      line SECURITY_FUSION_MODE off; line ENABLE_AGENT_DISCOVERY false
      line MAGNUS_CONSOLE_BASE_PATH /fleet; line MAGNUS_HERMES_ENABLED true
      line MAGNUS_OATHWEAVE_IDENTITIES_JSON "$magnus_identities"
      # Ardent New Agent enrolls each agent in HiveMem as Magnus's own Oathweave service identity and
      # creates the agents' workspace. Agents on fleet nodes reach HiveMem through the console.
      if [[ "$magnus_memory" == true ]]; then
        line MAGNUS_ARDENT_HIVEMEM_URL "$(product_endpoint hivemem https://hivemem:18790)"
        line MAGNUS_ARDENT_HIVEMEM_AGENT_URL "$origin/memory/"
        line MAGNUS_ARDENT_HIVEMEM_TOKEN_URL "$(product_endpoint oathweave https://oathweave:4200)/api/v1/oauth/token"
        line MAGNUS_ARDENT_HIVEMEM_CLIENT_ID "$magnus_hivemem_client"; line MAGNUS_ARDENT_HIVEMEM_CLIENT_SECRET "$(secret magnus-hivemem-client)"
        line MAGNUS_ARDENT_HIVEMEM_WORKSPACE_ID ardent-agents
      fi
      # Ardent skill installs fetch HiveSkills catalog releases over HTTPS from the registry's internal
      # address; its certificate is issued by the suite authority Magnus trusts (NODE_EXTRA_CA_CERTS).
      if selected hiveskills; then line MAGNUS_ARDENT_HIVESKILLS_URL "$(product_endpoint hiveskills https://hiveskills:4030)"; fi
      # An agent given an Emberpath model alias calls Emberpath's OpenAI-compatible API itself, from its
      # fleet host, so New Agent writes the console's model route (served under /v1), not an internal address.
      if co_located emberpath; then line MAGNUS_ARDENT_EMBERPATH_URL "$origin/v1"; fi
      # DASHBOARD_PUBLIC_ORIGIN above is only for links in notifications: the console does not
      # answer drain challenges, the gateway does. With no gateway, say so explicitly, or every
      # node's resource drain waits for a participant that does not exist. CA trust for the
      # gateway's certificate comes from NODE_EXTRA_CA_CERTS in the common environment.
      if co_located magnus-gateway; then
        line FLEET_GATEWAY_URL "$(product_endpoint magnus-gateway https://magnus-gateway:4310)"
        line FLEET_GATEWAY_TOKEN_SHA256 "$(printf '%s' "$(secret magnus-gateway-api)" | sha256sum | cut -d ' ' -f1)"
        line RESOURCE_ENROLLMENT_DASHBOARD_SECRET "$(secret magnus-gateway-drain)"
      else line RESOURCE_ENROLLMENT_DASHBOARD_PARTICIPANT absent; fi
    } | publish_file magnus "$directory/config/magnus.env"
  fi
  if has_component magnus-gateway; then
    endpoint=$(product_endpoint magnus-gateway https://magnus-gateway:4310); hostname=${endpoint#https://}; hostname=${hostname%%:*}
    {
      common_environment; resource_identity
      line TLS_CERT_PATH /config/tls.crt; line TLS_KEY_PATH /config/tls.key; line FLEET_GATEWAY_BIND_HOST 0.0.0.0; line FLEET_GATEWAY_PORT 4310; line FLEET_GATEWAY_TLS_NAME "$hostname"
      line FLEET_GATEWAY_PUBLIC_ORIGIN "$origin"; line FLEET_GATEWAY_TRUST_FORWARDED_FOR true
      line MAGNUS_OATHWEAVE_IDENTITIES_JSON "$magnus_identities"
      line CONTROL_API_URL "$(product_endpoint magnus https://magnus:4000)"; line CONTROL_API_CA_PATH /config/authority.pem
      line FLEET_GATEWAY_API_TOKEN "$(secret magnus-gateway-api)"; line RESOURCE_ENROLLMENT_DASHBOARD_SECRET "$(secret magnus-gateway-drain)"
      line FLEET_GATEWAY_SSH_USERNAME "$(jq -er .bootstrap.magnusGateway.sshUsername <<< "$input")"; line FLEET_GATEWAY_SSH_PRIVATE_KEY_PATH /config/ssh-key
      line FLEET_GATEWAY_KNOWN_HOSTS_FILE /data/known-hosts/known-hosts.json
    } | publish_file magnus-gateway "$directory/config/magnus-gateway.env"
    publish_file magnus-gateway "$directory/config/magnus-gateway/ssh-key" < "$(jq -er .bootstrap.magnusGateway.sshPrivateKeyFile <<< "$input")"
  fi
  if has_component cindertrace; then
    jq -nc --arg username "$username" --rawfile password "$state/secrets/security-admin-password" '{username:$username,password:($password|rtrimstr("\n"))}' | publish_file cindertrace "$directory/config/cindertrace/initial-browser-account.json"
    image=$(jq -er .bootstrapImages.cindertrace <<< "$input")
    [[ "$image" =~ @sha256:[a-f0-9]{64}$ ]] || die 'Fresh browser credential hashing requires an exact reviewed Cindertrace image digest'
    user=$(jq -er .bootstrapServiceUsers.cindertrace <<< "$input"); uid=${user%:*}; gid=${user#*:}
    hash_output="$state/cindertrace-browser"
    install -d -m 700 -o "$uid" -g "$gid" "$hash_output"
    docker pull --quiet "$image" >/dev/null
    docker run --rm --network none --user "$user" --read-only --cap-drop ALL --security-opt no-new-privileges:true \
      --tmpfs /tmp:mode=1777 \
      --mount "type=bind,source=$directory/config/cindertrace/initial-browser-account.json,target=/config/initial-browser-account.json,readonly" \
      --mount "type=bind,source=$hash_output,target=/data" \
      --entrypoint node "$image" services/security-fusion/dist/browser-auth/hash-password.js --config /config/initial-browser-account.json --output /data/browser-admin.json >/dev/null || die 'Product-owned Cindertrace browser credential preparation failed; protected inputs are retained'
    record_file "$hash_output/browser-admin.json"
    password_hash=$(jq -er '.schema==1 and (.passwordHash|type=="string") | select(.)' "$hash_output/browser-admin.json" >/dev/null && jq -er .passwordHash "$hash_output/browser-admin.json")
    [[ "$password_hash" == '$argon2id$'* ]] || die 'Product-owned browser password hash is invalid'
    {
      common_environment; resource_identity; line CINDERTRACE_STATE_DIR /data
      line DATABASE_URL "postgresql://cindertrace:$(secret security-db)@cindertrace-postgres:5432/cindertrace"
      line REDIS_URL "redis://:$(secret security-redis)@cindertrace-redis:6379/0"
      line TLS_CERT_PATH /config/tls.crt; line TLS_KEY_PATH /config/tls.key; line SECURITY_BIND_HOST 0.0.0.0; line SECURITY_API_PORT 4101
      line CINDERTRACE_BROWSER_AUTH_ENABLED true; line DASHBOARD_PUBLIC_ORIGIN "$origin"; line DASHBOARD_ADMIN_USERNAME "$username"
      line DASHBOARD_ADMIN_ACCOUNT_ID "$(secret security-id)"; line DASHBOARD_ADMIN_PASSWORD_HASH "'$password_hash'"
      line SESSION_SECRET "$(secret security-session)"; line SECURITY_CONSOLE_TOKEN_SECRET "$(secret security-console)"; line AUDIT_HMAC_SECRET "$(secret security-audit)"
      line SECURITY_FUSION_RECEIPT_SIGNING_KEY "$(secret security-receipt)"; line SECURITY_BACKUP_ENCRYPTION_KEY "$(secret security-backup)"; line AUTH_RATE_LIMIT_LABEL_KEY "$(secret security-rate)"
      line SECURITY_WRITES_ENABLED true; line SECURITY_INGEST_ENABLED false; line SECURITY_DISPATCH_ENABLED false; line SECURITY_RETENTION_ENABLED false; line SECURITY_NOTIFICATIONS_ENABLED false
      line SECURITY_APPROVAL_MODE console; line SECURITY_FUSION_UDP_ENABLED false; line TAILSCALE_LOCAL_ENABLED false
      line SECURITY_FUSION_EVIDENCE_DIR /data/security-fusion/evidence; line SECURITY_FUSION_STATE_DIR /data/collector; line SECURITY_MIGRATION_HISTORY_DIR /data
      line SECURITY_FUSION_RECEIPT_CHAIN_EXPORT /data/receipt-heads.jsonl; line AUDIT_LOG_DIR /data/audit-logs; line UI_SECURITY_LOG_PATH /data/ui-security/events.jsonl; line SECURITY_BACKUP_STATUS_FILE /data/backup-status.json
      line CINDERTRACE_OATHWEAVE_IDENTITIES_JSON "$(jq -nc --arg issuer "$issuer" --arg subject "$subject" --arg id "$(secret security-id)" '[{issuer:$issuer,subject:$subject,localUserId:$id,role:"ADMIN"}]')"
    } | publish_file cindertrace "$directory/config/cindertrace.env"
  fi
  if has_component chattermost; then
    endpoint=$(product_endpoint chattermost https://chattermost:8065); hostname=${endpoint#https://}; hostname=${hostname%%:*}
    {
      common_environment; resource_identity
      line DATABASE_URL "postgresql://chattermost_app:$(secret chat-db)@chattermost-postgres:5432/chattermost?schema=public"
      line SERVER_URL "$origin"; line PORT 8065; line BIND_HOST 0.0.0.0; line TLS_CERT_PATH /config/tls.crt; line TLS_KEY_PATH /config/tls.key; line TLS_PROBE_SERVER_NAME "$hostname"; line TLS_PROBE_CA_PATH /config/authority.pem
      line CHATTERMOST_ENV_FILE /config/runtime.env; line POSTGRES_PASSWORD_FILE /config/postgres-password
      line COOKIE_SECRET "$(secret chat-cookie)"; line TOKEN_HASH_SECRET "$(secret chat-token)"
      line ADMIN_USERNAME "$username"; line ADMIN_EMAIL "$email"; line ADMIN_PASSWORD "$(secret chat-admin-password)"; line ADMIN_INITIAL_ID "$(secret chat-id)"; line ADMIN_FORCE_PASSWORD_RESET false
      line HERMES_BOT_TOKEN "$(secret chat-bot)"; line STORE_BACKEND postgres; line STORE_PATH /data/store.json; line FILE_STORAGE_PATH /data/files; line PROFILE_IMAGE_STORAGE_PATH /data/profile-images
      line ENABLE_TELEMETRY false; line ENABLE_DIAGNOSTICS false; line ENABLE_SECURITY_ALERT_CHECKS false; line ENABLE_PUBLIC_FILE_LINKS false; line ENABLE_REDIS_FANOUT false; line ENABLE_DISTRIBUTED_RATE_LIMIT false
      line OATHWEAVE_BROWSER_ORIGINS_JSON "$(jq -nc --arg origin "$origin" '[$origin]')"
      line OATHWEAVE_CHAT_IDENTITIES_JSON "$(jq -nc --arg issuer "$issuer" --arg subject "$subject" --arg id "$(secret chat-id)" '[{issuer:$issuer,subject:$subject,localUserId:$id}]')"
    } | publish_file chattermost "$directory/config/chattermost.env"
    publish_file chattermost "$directory/config/chattermost/runtime.env" < "$directory/config/chattermost.env"
    printf '%s\n' "$(secret chat-db)" | publish_file chattermost "$directory/config/chattermost/postgres-password"
  fi
  if has_component emberfold; then
    {
      common_environment; line EMBERFOLD_API_TOKEN "$(secret context-api)"
    } | publish_file emberfold "$directory/config/emberfold.env"
    printf '%s\n' '{"host":"0.0.0.0","port":8096,"providers":[],"concurrency":2,"timeout_ms":120000}' | publish_file emberfold "$directory/config/emberfold/service.json"
  fi
  if has_component embermend; then
    printf '%s\n' "$(secret embermend-db)" | publish_file embermend-postgres "$directory/config/embermend-postgres/password"
    {
      common_environment; resource_identity
      line DATABASE_URL "postgresql://embermend:$(secret embermend-db)@embermend-postgres:5432/embermend"
      line MAGNUS_URL "${external_magnus:-$(product_endpoint magnus https://magnus:4000)}"; line MAGNUS_EMBERMEND_TOKEN "$(secret embermend-magnus)"
      line EMBERMEND_BIND 0.0.0.0; line EMBERMEND_PORT 4180
      line EMBERMEND_IDENTITY_GRANTS "$(jq -nc --arg subject "$subject" --arg installation "$installation" --argjson jobsRecover "$(jq -c '.embermendJobsRecover==true' <<< "$input")" '[{subject:$subject,kind:"operator",permissions:(["read","evidence","assess","prepare","propose","publish-explanation","ingest","policy"]+(if $jobsRecover then ["jobs:recover"] else [] end)),scope:{installationId:$installation,applicationIds:[],targetIds:[]}},{subject:"embermend-coordinator",kind:"coordinator",permissions:["read","evidence","assess","prepare","propose","publish-explanation"],scope:{installationId:$installation,applicationIds:[],targetIds:[]}},{subject:"embermend-verifier",kind:"integration",permissions:["read","evidence","ingest"],scope:{installationId:$installation,applicationIds:[],targetIds:[]}}]')"
    } | publish_file embermend "$directory/config/embermend.env"
    publish_file embermend-worker "$directory/config/embermend-worker.env" < "$directory/config/embermend.env"
  fi
  if has_component ardentstudio; then
    # Studio reaches Magnus and HiveMem directly on their verified HTTPS endpoints, as itself,
    # never through the browser routes. Its operator link carries no permission ceiling.
    {
      line NODE_ENV production; line NODE_EXTRA_CA_CERTS /config/authority.pem
      line ARDENT_STUDIO_HOST 0.0.0.0; line ARDENT_STUDIO_PORT 8097; line ARDENT_STUDIO_DATA /data
      # Studio 0.5.0 names itself in execution references (hx1:studio:<instance>:...) by the
      # installation ID the Hive Registry records; earlier versions ignore it.
      line ARDENT_STUDIO_INSTANCE_ID "$installation"
      resource_identity
      line ARDENT_STUDIO_OATHWEAVE_IDENTITIES_JSON "$(jq -nc --arg issuer "$issuer" --arg subject "$subject" --arg id "$(secret studio-id)" --arg name "$username" '[{issuer:$issuer,subject:$subject,localUserId:$id,displayName:$name}]')"
      line ARDENT_STUDIO_OATHWEAVE_TOKEN_URL "$(product_endpoint oathweave https://oathweave:4200)/api/v1/oauth/token"
      line ARDENT_STUDIO_MAGNUS_URL "${external_magnus:-$(product_endpoint magnus https://magnus:4000)}"
      line ARDENT_STUDIO_MAGNUS_CLIENT_ID "$studio_magnus_client"; line ARDENT_STUDIO_MAGNUS_CLIENT_SECRET "$(secret studio-magnus-client)"
      line ARDENT_STUDIO_MAGNUS_SCOPE magnus:ardent
      line ARDENT_STUDIO_HIVEMEM_URL "$(product_endpoint hivemem https://hivemem:18790)"
      line ARDENT_STUDIO_HIVEMEM_CLIENT_ID "$studio_hivemem_client"; line ARDENT_STUDIO_HIVEMEM_CLIENT_SECRET "$(secret studio-hivemem-client)"
      line ARDENT_STUDIO_HIVEMEM_SCOPE "'hivemem:workspaces:write hivemem:memories:write'"
    } | publish_file ardentstudio "$directory/config/ardentstudio.env"
  fi
  # Hive does not run an external Magnus and cannot write its environment. These are the entries
  # it needs, for the operator to add there: Oathweave's browser issuer, its key set and userinfo
  # as another host reaches them (through the console origin, which maps /api/oathweave/* to
  # /api/v1/*), and the links. No entry is a secret; the file is owner-only like the rest.
  if [[ -n "$external_magnus" ]] && has_component oathweave; then
    local external_file="$state/external-magnus.env" pending
    pending=$(mktemp "$state/publish.XXXXXX")
    {
      printf '# Generated by hive.sh for installation %s. Add these entries to the environment of the\n' "$installation"
      printf '# Magnus at %s and restart it; see deployment/FULL.md#external-magnus.\n' "$external_magnus"
      printf '# Merge MAGNUS_OATHWEAVE_IDENTITIES_JSON with any links that Magnus already has. A Magnus\n'
      printf '# trusts one Oathweave issuer. Remove IAM_CORE_URL, IAM_TOKEN_ISSUER and IAM_TOKEN_AUDIENCE:\n'
      printf '# Magnus 3.x refuses IAM_CORE_URL beside OATHWEAVE_ISSUER, and Magnus 4.0.0 and later refuse\n'
      printf '# it outright. Magnus 4 also always needs its own JWT_SECRET (32+ characters).\n'
      line OATHWEAVE_ISSUER "$issuer"
      line OATHWEAVE_JWKS_URL "$origin/api/oathweave/oauth/jwks"
      line OATHWEAVE_USERINFO_URL "$origin/api/oathweave/oauth/userinfo"
      line MAGNUS_OATHWEAVE_IDENTITIES_JSON "'$magnus_identities'"
      if selected embermend; then
        printf '# Embermend requires the external Magnus 2.5+ bridge. Merge this named grant with existing\n'
        printf '# MAGNUS_EMBERMEND_GRANTS_JSON entries; never replace unrelated grants. Target and application\n'
        printf '# access remain empty until reviewed setup; this fragment grants no fleet action.\n'
        line MAGNUS_EMBERMEND_GRANTS_JSON "'$(hive_full_embermend_grant "embermend-$installation")'"
      fi
    } > "$pending"
    chmod 600 "$pending"
    if [[ -e "$external_file" || -L "$external_file" ]]; then
      [[ -f "$external_file" && ! -L "$external_file" ]] && cmp -s "$pending" "$external_file" || die 'Existing configuration differs; it will not be overwritten'
      rm -- "$pending"
    else sync -f "$pending"; mv -T -- "$pending" "$external_file"; fi
    record_file "$external_file"
  fi
}
