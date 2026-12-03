# The request hive_host sends to a host script, on standard input with the program.
# Input: the installation configuration. Every $variable is an --arg/--argjson that hive_host
# (scripts/suite/controller.sh) sets from the controller's state. One field per line, so a
# reviewer can see what reaches a host; keep it that way.
{
  directory:.hosts[$host].directory,
  minimumFreeMiB:(.hosts[$host].minimumFreeMiB // 2048),
  origin,
  host:$host,
  installation:$installation,
  version:$version,
  digest:$digest,
  plan:$plan,
  controllerSourceSHA256:$controller,
  controllerArchiveSHA256:$controllerArchive,
  registry:$registry,
  memoryCredential:$memoryCredential,
  auditCollection:$auditCollection,
  securityInventory:$securityInventory,
  magnusTrust:$magnusTrust,
  cindertrace:$cindertrace,
  magnusAgent:$magnusAgent,
  abortStep:$abortStep,
  action:$action,
  operation:$operation,
  archive:$archive,
  allowMigrations:$allowMigrations,
  prepareReconciliation:$prepareReconciliation,
  placements:(.components|with_entries(select(.value.host==$host))),
  console:(if .console.host==$host then .console else null end),
  bootstrap:(.bootstrap // null),
  bootstrapImages:$images,
  bootstrapIdentityIds:$identityIds,
  bootstrapServiceUsers:$serviceUsers,
  magnusMemoryIdentity:(.components.magnus!=null and .components.hivemem!=null and .components.oathweave!=null and .components.magnus.host==.components.oathweave.host),
  ingressTemplate:$ingressTemplate,
  integrityScript:$integrityScript,
  snapshotTool:$snapshotTool,
  nativeBackupTool:$nativeBackupTool,
  nativeRecovery:($nativeRecovery.hosts[$host] // null),
  nativeRecoveryConfigurationSHA256:$recoveryConfig,
  nativeRecoveryManifestSemanticSHA256:$recoverySemantic,
  skillsDeployment:(.skillsDeployment // null),
  skillsRelease:{manifest:$skillsManifest,signature:$skillsSignature,trust:$skillsTrust},
  skillsTokenSHA256:$skillsTokenSHA,
  nativeMigration:(.nativeMigration // null),
  dataTool:$dataTool,
  adminScript:$adminScript,
  reviewedLinks:$reviewedLinks,
  tokenDigest:$tokenDigest,
  tokenTtlSeconds:$tokenTtlSeconds,
  agents:[.agents[]|select(.host==$host)],
  inference:[.inference[]|select(.host==$host)]
}
+ (if .external then {external:.external} else {} end)
+ (if $skillsExecutor!=null then {skillsExecutor:$skillsExecutor} else {} end)
+ (if $consoleClients!=null then {consoleClients:$consoleClients} + (if env.HIVE_CONSOLE_CLIENTS_CHECK=="true" then {consoleClientsCheck:true} else {} end) else {} end)
+ (if $consoleClients!=null and env.HIVE_CONSOLE_CLIENTS_OWNED!=null then {consoleClientsFirstParty:(env.HIVE_CONSOLE_CLIENTS_OWNED|fromjson)} else {} end)
+ (if $browserSignin!=null then {browserSignin:$browserSignin} else {} end)
+ (if $adminAccess!=null then {adminAccess:$adminAccess} else {} end)
+ (if $retention!=null then {retention:$retention} else {} end)
+ (if $addProduct!=null then {addProduct:$addProduct} else {} end)
+ (if $diagnostics!=null then {diagnostics:$diagnostics} else {} end)
+ (if $backupTransfer!=null then {backupTransfer:$backupTransfer} else {} end)
+ (if $uninstall!=null then {uninstall:$uninstall} else {} end)
+ (if $embermendJobsRecover==true then {embermendJobsRecover:true} else {} end)
+ (if $magnusNodeKeysOnly==true then {magnusNodeKeysOnly:true} else {} end)
+ (if $emberpathNativeIssuers==true then {emberpathNativeIssuers:true} else {} end)
# Studio may exchange a person's token for one addressed to Magnus (hive_magnus_exchange_bridge):
# beside a suite Magnus that confines such a token to its Ardent bridge, or an external Magnus.
+ (if .components.ardentstudio!=null and .components.oathweave!=null and
    (.components.magnus==null or $magnusExchangeBridge==true)
   then {studioTokenExchange:true} else {} end)
# The node a suite Magnus itself runs on (hive_magnus_control_host): the console's host name,
# under which hive.sh magnus-agent install registers the agent of the console host.
+ (((.origin // "")|sub("^https://";"")|split(":")[0] // ""|ascii_downcase) as $name |
   if $magnusControlHost==true and .components.magnus!=null and .console.host!=null and
     .components.magnus.host==.console.host and ($name|test("^[a-z0-9]([a-z0-9.-]{0,251}[a-z0-9])?$"))
   then {magnusControlHostNodes:[$name]} else {} end)
# Backup exports are signed with a key in Oathweave's key store (hive_oathweave_key_store): only
# beside an Oathweave that has one, on an installation that places Oathweave.
+ (if $backupSigning==true and .components.oathweave!=null then {backupSigning:true} else {} end)
# The settings the pinned Magnus removed (hive_magnus_removed_environment), by name only.
+ (if ($magnusRemovedEnvironment|length)>0 then {magnusRemovedEnvironment:$magnusRemovedEnvironment} else {} end)
# HiveSkills reaches Magnus with its own Oathweave client (hive_skills_executor_oathweave): only
# when Oathweave can hold the client secret beside the registry, so the secret never leaves it.
+ (if $skillsExecutorOathweave==true and .skillsDeployment!=null and .components.magnus!=null and
    .components.hiveskills!=null and .components.oathweave!=null and
    .components.hiveskills.host==.components.oathweave.host
   then {skillsExecutorOathweave:true} else {} end)
