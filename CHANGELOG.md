# Changelog

All notable changes to this project are documented in this file. The format is based on
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project follows
[Semantic Versioning](https://semver.org/).

## [Unreleased]

- Suite images publish under the HiveMagnus GHCR namespace. Release inputs can select
  the reviewed HiveMagnus datastore images by name.
- The release launcher, installation links and suite catalog use the canonical HiveMagnus
  repositories. Previously verified release caches remain usable.

## [3.25.2] - 2026-12-05

- Pins Magnus 4.5.4 for the server, fleet gateway and host agent.
- Magnus only checks the Hermes CLI on hosts configured with `MAGNUS_HERMES_EXPECTED=true`.
  Those hosts report degraded health if the CLI is unavailable. Other hosts skip the check.
- Upgrades from 3.25.1 need no database migration. See the
  [3.25.2 upgrade notes](UPGRADING.md#suite-3252-magnus-454-and-optional-hermes-health).

## [3.25.1] - 2026-12-04

- Pins Hive Ingress 2.0.9, built with Go 1.27.4 on the updated Caddy Alpine base.
- Rebuilds Hive Registry 1.8.3 as image 2.0.22 on the updated hardened Node 26.13.1 runtime.
- Pins Magnus 4.5.3 for the server, fleet gateway and host agent. The release updates runtime
  dependencies and production npm locks.
- From 3.25.0, the upgrade needs no database migration or configuration change. See the
  [3.25.1 upgrade notes](UPGRADING.md#suite-3251-ingress-node-runtime-and-magnus-453).

## [3.25.0] - 2026-12-04

- Oathweave keeps large role and permission sets within the bearer transport budget. The suite
  upgrades its resource servers to compatible verifiers alongside the issuer.
- HiveMem and ChatterMost recover large stores on restart. Emberfold and Ardent process long
  conversations and reuse verified checkpoint sources. Lucent resumes deliveries past a
  permanent rejection.
- HiveSkills reconciles release history incrementally and reclaims deleted archives. Cindertrace
  purges retained records in bounded batches. Emberpath scores providers from independent samples.
- Magnus scans the full fleet. Studio and Embermend page large result sets, and HiveXUI follows
  their cursors and pages fleet selections.
- Embermend and ChatterMost installations apply their paging index migrations. Follow the
  [3.25.0 upgrade notes](UPGRADING.md#suite-3250-scale-fixes-for-hive-products).

### Fixed

- `status` and `doctor` reported `catalog-mismatch` drift for products whose image was rebuilt under
  the same version (such as the datastores' security rebuilds): the Registry keeps one catalog row
  per version and image digest, and its version-pinned answer returned the row with the lowest
  image digest, which could differ from the release pin. Hive Registry 1.8.3
  (image 2.0.21) returns every recorded image of a pinned version, and the controller confirms a
  catalog mismatch in a pinned answer against the full catalog before reporting it, so a Registry
  before 1.8.3 reports no false drift either. Hive Registry 1.8.2 (image 2.0.20) verifies compact
  Oathweave access tokens with HiveCommon 0.12.2.

## [3.24.0] - 2026-12-04

Controller and Hive Registry changes for installations that have grown: old product migration
copies are pruned, and the controller's Registry, diagnostics and Skills payloads no longer pass
through command-line arguments. Hive Registry 1.8.1 (image 2.0.19); every other product pin is
that of 3.23.3. No product migrates data and no setting changes: from 3.23.x the upgrade needs no
`--allow-migrations`. From a release before 3.23.0 the upgrade crosses 3.23.0 in the same step,
and everything in
[its upgrade notes](UPGRADING.md#suite-3230-product-security-releases-the-oathweave-key-store-and-signed-backups)
applies. See [the notes for 3.24.0](UPGRADING.md#suite-3240-pruned-migration-copies-and-larger-registry-answers).

### Added

- `backups prune` removes the copies that product migrations leave in their data directories
  (`data/PRODUCT/migration-backups/pre-migrate-*`, `data/PRODUCT/STORE/backups/pre-migrate-*`
  from a product's own first-start migration, and `FILE.pre-migrate-STAMP.bak` beside a
  database) once they are older than `keepDays` and a newer restorable pair covers them. They
  stayed for ever before, and every later backup carried them. `backups list` shows them as
  `migration-copy`; a copy a state file names stays. Each removal is recorded in
  `retention/migration-copies-*.json`. See
  [product migration copies](deployment/BACKUPS.md#product-migration-copies).

### Changed

- Registry drift checks (`status`, `doctor`) request only the product versions that the active
  signed manifests pin, so their answer no longer grows with the Registry's history. Hive Registry
  1.8.1 (image 2.0.19) serves these exact version requests; a caller that names no versions gets
  the full catalog as before. With an older Registry the controller falls back to the full
  catalog. Registry image 2.0.18 (1.8.0) is used by no release: its in-container client refused
  the encoded, dotted version pins.

### Fixed

- Keep large Registry writes, host diagnostics, and signed Skills manifests out of command-line
  arguments so inventory updates, JSON status and doctor reports, support bundles, and
  `skills-prepare` can handle data larger than the Linux per-argument limit.

## [3.23.3] - 2026-12-04

A controller fix: `status` and `doctor` work again on installations whose Hive Registry has
recorded many releases. Every product pin is that of 3.23.2. No product migrates data and no
setting changes: from 3.23.0, 3.23.1 or 3.23.2 the upgrade needs no `--allow-migrations`. From a
release before 3.23.0 the upgrade crosses 3.23.0 in the same step, and everything in
[its upgrade notes](UPGRADING.md#suite-3230-product-security-releases-the-oathweave-key-store-and-signed-backups)
applies. See [the notes for 3.23.3](UPGRADING.md#suite-3233-status-and-doctor-on-a-long-registry-history).

### Fixed

- `status` and `doctor` failed with `jq: Argument list too long` once the Hive Registry's product
  list grew past 128 KiB, the Linux limit for one command-line argument. The list grows with every
  recorded release, because each product keeps its version history. The registry report and the
  completion check of install, upgrade, rollback and adopt now hand this JSON to `jq` through
  files.

## [3.23.2] - 2026-12-04

HiveMem 1.15.1: merging one HiveMem agent into another that already exists keeps the existing
agent's record and credentials, and can move the merged records to another workspace. Every other
pin is that of 3.23.1, and so is the controller. No product migrates data and no setting changes:
from 3.23.1 the upgrade needs no `--allow-migrations`. From a release before 3.23.0 the upgrade
crosses 3.23.0 in the same step, and everything in
[its upgrade notes](UPGRADING.md#suite-3230-product-security-releases-the-oathweave-key-store-and-signed-backups)
applies. See [the notes for 3.23.2](UPGRADING.md#suite-3232-merge-an-old-hivemem-identity-into-a-live-one).

### Added

- HiveMem 1.15.1: `rename-agent --move-workspace FROM:TO` (repeatable) moves the source agent's
  memories, sessions, episodes, messages and conclusions from workspace `FROM` to `TO` in the same
  journaled write as the rename. It refuses, and writes nothing, when `TO` is neither `default`
  nor an existing workspace, or when the target agent would not belong to it.

### Fixed

- HiveMem 1.15.1: `rename-agent --allow-existing-target` replaced the target's agent record with
  the source's, so the target's credentials no longer matched its record and its renewal failed.
  A target that has a record now keeps it (name, active flag, token generation, credential
  deadline and scopes) and only notes the merge. The source's credential operations stay with its
  disabled record, so the source's operators do not become operators of record for the target.

## [3.23.1] - 2026-12-03

Magnus 4.5.1 and HiveMem 1.15.0: Magnus can renew the HiveMem credential of an Ardent profile
whose HiveMem identity it did not enroll, once a HiveMem administrator has assigned it. Every other
pin is that of 3.23.0, and so is the controller. No product migrates data and no setting changes:
from 3.23.0 the upgrade needs no `--allow-migrations`. From a release before 3.23.0 the upgrade
crosses 3.23.0 in the same step, and everything in
[its upgrade notes](UPGRADING.md#suite-3230-product-security-releases-the-oathweave-key-store-and-signed-backups)
applies. See [the notes for 3.23.1](UPGRADING.md#suite-3231-magnus-can-renew-hivemem-identities-it-did-not-enroll).

### Added

- HiveMem 1.15.0: `assign`, a credential action for HiveMem administrators
  (`POST /v1/actor-credentials/OPERATION_ID`). It names an operator of record for an existing
  agent, for example a fleet manager's linked service identity, so that this operator can renew
  the agent's credential from then on. It issues no credential and changes no permission, scope
  or deadline, and it is audited (`actor-credential.assign`). `GET /v1/capabilities` reports
  `actor_credential_assignment: assign-v1`, `GET /v1/auth/me` returns the caller's own operator
  string as `credential_operator`, and an administrator reads an agent's operators of record as
  `credential_operators`. Nothing changes until an administrator assigns an operator.
- Magnus 4.5.1, server: `magnus-server ardent hivemem adopt` puts the HiveMem agent an Ardent
  profile already uses under Magnus's credential renewal, without changing the agent, and
  `magnus-server ardent hivemem operator` prints the operator string the HiveMem administrator
  assigns. This is for profiles that got their HiveMem identity before New Agent existed or
  outside Magnus: until now Magnus renewed only identities it had enrolled, and Enable HiveMem
  gives such a profile a new, empty identity. `magnus-server ardent hivemem recover` restarts
  automatic renewal of an adopted identity after an administrator reissued its credential (when
  it expired or its renewal was held for recovery); `adopt` again changes nothing and says so.
  These commands need HiveMem 1.15.0.

### Changed

- Magnus 4.5.1, server: before a credential request Magnus creates and checks only its own
  agents' workspace, and the notification for an adopted identity whose credential expired or is
  held says to have it reissued in HiveMem and to run `recover`, not to run Enable HiveMem. Renewal
  of the identities Magnus enrolled is unchanged.
- The Magnus fleet gateway and the host agent package (`@hivemagnus/magnus-agent`) are pinned at
  4.5.1 with the content of 4.5.0: all Magnus packages share one version. The agent still stages
  Ardent 3.10.0.

### Fixed

- The upgrade round trip between two releases (`scripts/suite/release-upgrade-roundtrip.sh`, the
  job that runs after a release is published) accepts the setting an upgrade to 3.23.0 adds by
  itself. With the full and Embermend profiles it required Magnus's environment after the upgrade
  to be byte for byte what it was before, and stopped with "After the upgrade the Magnus
  environment is not exactly its other lines" once the upgrade had written
  `MAGNUS_CONTROL_HOST_NODES` there, so the steps after it did not run. It now expects the
  earlier lines and exactly that one line, with the console's host name, under the controller's
  own conditions (a release that pins Magnus 4.5.0 or later, Magnus on the console host, no such
  setting yet); a second new line, another value or a changed line still fails, and without those
  conditions the file must be unchanged as before. Only the test changes: no controller file and
  no release is affected.

## [3.23.0] - 2026-12-03

A security release of every product, with the controller changes below. It pins Oathweave 2.10.0,
Emberpath 2.14.0, HiveMem 1.14.0, HiveSkills 1.13.0, HiveXUI 0.22.0, Magnus 4.5.0 (server, fleet
gateway and host agent package, which stages Ardent 3.10.0), Cindertrace 0.13.0, ChatterMost 0.13.0
(application and migrator), Emberfold 0.8.0, Ardent Project Studio 0.13.0, Embermend 0.8.0 and the
Hive Registry 1.7.0 (image `hive-registry` 2.0.17). All of them are on `@hivemagnus/hive-common`
0.12.1. The ingress image (`hive-ingress` 2.0.8) and the datastore profile
(`runtime-2026-12-openssl404`) are those of 3.22.2.

**Every upgrade to 3.23.0 needs `--allow-migrations`, and its way back is the pre-upgrade backup.**
Oathweave 2.10.0 migrates its store (the key store), and on a full installation Magnus 4.5.0 and
Embermend 0.8.0 add one database migration each. Several products change what people and clients
may do; read [the upgrade notes](UPGRADING.md#suite-3230-product-security-releases-the-oathweave-key-store-and-signed-backups)
before `plan`.

### Security

Product releases. Each product's own changelog has the detail; the upgrade notes say what to check
before and announce after.

- Oathweave 2.10.0.
  - A key store holds named Ed25519 signing keys with versions (migration
    `20261203000000_key_store`). The suite signs backup exports with it.
  - Failed sign-ins no longer lock an account. They are counted for each account and client
    address: that address is refused for that account, and failures from other addresses only
    delay the account's next password sign-ins, by at most 3 seconds.
  - The `x-hive-operator` header no longer decides who acts on a request of the `hive-router`
    client. Emberpath administers identity with the signed-in operator's own exchanged token, and
    the client's own token carries the client policy's permissions and no more.
  - A client managed through `IAM_MACHINE_CLIENT_SECRETS` may exchange tokens while it has an
    entry in `IAM_TOKEN_EXCHANGE_POLICIES`.
  - Audit rows older than `AUDIT_MAX_AGE_DAYS` (default 365) are deleted from the database, hourly.
    `X-Real-IP` is believed only with `TRUST_X_REAL_IP=true`, the Swagger page answers 404 in
    production, and password checks are bounded (4 at a time, 64 waiting, then `503 SERVER_BUSY`).
- Emberpath 2.14.0.
  - Console identity administration (`/api/iam/*`) acts as the signed-in operator, through token
    exchange at Oathweave.
  - Only known request headers are forwarded to model providers.
  - New default limits: 64 requests in flight for one key (`429`), a provider queue of 512 (`503`,
    or the next provider) and a client stream that stalls for 120 seconds is cut. `0` restores
    unlimited.
  - Wrong keys are throttled, a body declared as something other than JSON answers `415`,
    `/api-docs` needs `router:admin:read`, a spend budget charges an estimate when the provider
    reports no usage, and in production Emberpath does not start with a plain-HTTP
    `HIVEMEM_INTERNAL_URL` beyond loopback while a HiveMem credential is set.
- HiveMem 1.14.0. A caller that holds `admin:agents` without the admin role rotates, renews or
  disables only an agent it ran a credential operation for under the same identity, and `enroll`
  answers `403` for an ID that is already an identity. Each account has quotas (1,000 stored
  multimodal references, 20 pending or running negotiations; `429` beyond). `content_kind`,
  `instruction_authority` and `publication_origin` are written by the server only (`422`).
  `GET /v1/agents` returns `metadata` to administrators only.
- HiveSkills 1.13.0. Automatic promotion needs two canary targets that have reported the release
  activated for at least ten minutes (`HIVE_SKILLS_CANARY_PROMOTE_AFTER=1` behaves as `2`).
  OS-account sign-in asks PAM only for the accounts in `HIVE_SKILLS_ADMIN_USERS`. In
  `HIVE_SKILLS_TRUSTED_PROXIES`, IPv4 and IPv6 ranges match their own family only, and a range
  written as an IPv4-mapped IPv6 address stops the start. The new
  `HIVE_SKILLS_REQUIRE_ENROLLED_TARGET` is off by default, and the suite leaves it off.
- Magnus 4.5.0, server and fleet gateway.
  - A linked service (Ardent Project Studio) acts for a person only with that person's own
    exchanged token; the `x-acting-subject` header is no longer read.
  - Only an administrator may reach into the node Magnus itself runs on
    (`403 CONTROL_HOST_ADMIN_ONLY` below administrator).
  - The Hermes plugin operator credential dispatches two reviewed quick commands and nothing else
    (`403 COMMAND_NOT_REVIEWED`).
  - A skill captured by a host's Hermes registry sync waits for an administrator's approval
    before any other installation receives it (migration
    `20261203120000_hermes_registry_slug_owners`).
  - Locally issued user tokens must carry the server's issuer and audience, failed local sign-ins
    are throttled, a caller below administrator no longer reads system paths through the file
    browser, and the assistant runs only tools on its policy lists and never stores a memory
    without approval.
- Magnus 4.5.0, host agent.
  - A root agent no longer reads or writes by path inside a home another account owns: it works
    there as that account.
  - A root agent whose install directory belongs to another account takes it for root at its
    first start.
  - Processes the agent starts inherit an allowlisted environment, a profile's management token
    is read from the profile's `.env`, Codex is managed only for the account that `CODEX_USER`,
    `HERMES_USER` or `HERMES_OWNER` names, and a remote `/ping` no longer reports the version.
  - The agent stages Ardent 3.10.0: a per-peer ceiling for team missions, checks of the management
    token and the profile `.env`, no cleartext A2A by default, and every Codex run isolated. The
    reviewed Lucent stays 0.3.0.
- Ardent Project Studio 0.13.0. Studio exchanges a person's own token at Oathweave for every action
  it takes for that person in Magnus, and fails closed when it cannot
  (`409 TOKEN_EXCHANGE_NOT_CONFIGURED`, `403 MAGNUS_ACCESS_REQUIRED`, `409 TOKEN_EXCHANGE_REFUSED`,
  `503 TOKEN_EXCHANGE_UNAVAILABLE`). Agent routes need a role in a project where the agent holds a
  role. Hand-offs are capped (20 from one agent turn, 50 that follow from one task a person started).
  Avatar uploads no longer take SVG, a PDF over 512 MiB, 120 seconds or 5,000 pages is stored and
  reported as `unsupported`, and a deliverable's media type is checked. No database migration.
- Cindertrace 0.13.0. Only failed sign-ins count towards the local sign-in limit, and failures from
  other addresses add a wait of at most 2 seconds to an account's sign-ins and never refuse them.
  Collector secrets must be at least 32 characters, UDP input on a non-loopback bind needs
  `SECURITY_FUSION_UDP_SENDERS`, and the title and summary of a case notification to ChatterMost
  are wrapped in backticks. No database migration.
- Embermend 0.8.0. An approval stops working 72 hours after it was given
  (`EMBERMEND_APPROVAL_MAX_HOURS`), and a plan approved by someone who has since lost `approve`
  over its scope no longer dispatches. A coordinator or integration whose grant holds `ingest`
  together with `propose`, `execute` or `publish-explanation` is refused at sign-in; the grants a
  suite installation writes are unaffected. A grants file that stays invalid for 5 minutes stops
  all authorization (`EMBERMEND_AUTHORITY_RELOAD_GRACE_SECONDS`). One database migration
  (`20261203000000_ingesting_actor`).
- ChatterMost 0.13.0 (application and migrator). The sign-in limits count failed attempts only and
  refuse a client address only for its own failures; failures from other addresses space an
  account's password checks by at most 5 seconds and never refuse a sign-in. The **File upload**
  switch is enforced, a channel name must be unique in its team (ignoring case), the Hermes bot
  token works only on a bot account, and other members no longer read a post's edit history. No
  migration and no new setting.
- Emberfold 0.8.0. `serve` refuses a bind that is not loopback unless
  `EMBERFOLD_ALLOW_NON_LOOPBACK=true` or `--allow-non-loopback` says so (the image sets it), and the
  token settings have upper bounds.
- HiveXUI 0.22.0. Sign-out shows the sign-in form only after the identity service confirms that
  the session is over, the sign-in portal refuses a link that names the console's own origin or
  one of its own clients, the Content Security Policy is stricter, and API answers are not kept in
  the browser's cache. It reads the setup checklist with the signed-in administrator's Registry
  token (see the Registry entry below).

Controller, ingress and Registry.

- The Hive Registry reads its identity provider's key set with a bound, on
  `@hivemagnus/hive-common` 0.12.1 (from 0.7.0). A key set over 256 KiB, or an answer that is not a
  key set, is refused before it is parsed as keys: a signed-in read of the inventory or of the
  setup checklist then answers `503 jwks_unavailable`, the shared credentials and the anonymous
  summary keep working, and sign-in works again with the next good answer. The Registry's own
  transport no longer collects an identity answer before handing it on: it stops reading where
  the verifier stops (256 KiB for keys, 64 KiB for the session check) and closes the connection,
  where it used to read up to 1 MiB first. Part of Hive Registry 1.7.0 (image `hive-registry`
  2.0.17). Nothing to configure.

- Ardent Project Studio gets an Oathweave token-exchange policy (`IAM_TOKEN_EXCHANGE_POLICIES` in
  `config/oathweave.env`): its Magnus client `ardentstudio-magnus` may exchange a signed-in
  person's Studio token (audience `ardentstudio`) for a 120-second token for the audience `magnus`
  that carries at most `magnus:view`, `magnus:operate` and `magnus:admin`. Studio releases that act
  for people with their own exchanged token need it, and Magnus then decides by the person's own
  link and role instead of a header Studio wrote. Fresh setup and `add ardentstudio` write the
  entry, an `upgrade` merges it into an installation that already runs Studio (after the
  pre-change backup, staged and pinned like the other setting changes of an upgrade), and
  `remove ardentstudio` takes it out. Policies of other clients in the same setting are kept, an
  entry under Studio's client that differs from this one is kept as written, and an upgrade or
  rollback now checks before anything stops that the setting is a JSON object. The entry is all
  Oathweave needs from 2.10.0 on, which exchanges for a client it manages through
  `IAM_MACHINE_CLIENT_SECRETS` while its entry exists; 2.9.3 and earlier refuse the exchange for
  such a client. The suite writes the entry only beside a Magnus that accepts an exchanged token on
  its Ardent bridge alone: a suite Magnus of 4.5.0 or later, or an external Magnus, which you
  upgrade first. See the upgrade notes for that order and for rolling back.

- `--release latest` no longer goes back to an older release. The launcher compares the release
  the index names with the newest signed release manifest in its own checkout and refuses an older
  one, naming both versions. An exact `--release X.Y.Z` still selects any signed release.
- Guided setup prepares a machine with `sudo` only from the controller of a signed release: a
  checkout whose controller files a signed manifest in it pins. From any other checkout, such as
  `main` with unreleased changes, `./hive.sh --release latest` first verifies the release and
  hands setup to its signed controller, which then offers the same preparation. Before, the
  launcher checkout ran its own prerequisite, directory, certificate and terminal helpers with
  `sudo` ahead of every signature check.
- On an installation migrated from native services, the native console paths that reach Emberpath
  (`/api/*` outside the product prefixes, and `/health*`) now carry Emberpath's own session cookie
  only, in both directions, as `/api/emberpath/*` does; before, every product's session cookie
  was forwarded. `/api/ardentstudio/*` and `/api/embermend/*` no longer fall through to Emberpath
  while those products are not installed: they answer 404, as on a fresh installation.
- The ingress refuses an ambiguous path under every product prefix, not only Magnus's and the
  Registry's: an empty or dot segment (also encoded), a backslash, an encoded slash or an encoded
  control byte under `/api/`, `/v1/` or `/memory/` answers 404 before any route sees it.
- The ingress denies every Magnus `context-release*` path to browsers, not the exact path only.
- The ingress drops `Forwarded` and `X-Real-IP` headers a caller sends, as it already replaces
  `X-Forwarded-For`.
- An answer under `/api/` without a `Content-Security-Policy` of its own gets
  `default-src 'none'; frame-ancestors 'none'; sandbox`.
- Every product route and the Magnus host agent port have a request body ceiling at the ingress,
  at or above the product's largest request (see
  [Request limits at the ingress](deployment/README.md#request-limits-at-the-ingress)). The
  agent port now answers 413 for a body over its ceiling.
- The Hive Registry no longer tells anonymous callers what is unfinished on an installation.
  `GET /v1/installation` keeps its public shape but carries the setup checklist only for an
  authenticated caller: the installer credentials, as before, or a signed-in administrator's
  Oathweave token for the `hive-registry` audience with `registry:inventory`, which gets the
  public fields and the checklist. Other routes still refuse that token.
- The weekly certificate renewal, which runs as root from the operator's release checkout, now
  checks that checkout first. `console-certificate.sh schedule` records the SHA-256 of every
  controller file in a root-owned file, and the service verifies them before each run; a changed
  file fails the renewal before anything from the checkout runs. A renewal service installed by
  an earlier release gets the check when a successful upgrade rebinds it.
- `backups import` no longer takes a backup whose Compose definition the host has never run. A
  restore starts the archive's `compose.json`, and an export can be changed where it is kept with
  its receipt and checksums recomputed. Each host now imports a backup only when that file equals
  its active definition or one kept with a release it activated; any other is refused with its
  SHA-256, which `HIVE_BACKUP_ACCEPT_COMPOSE` accepts after review.
- `backups import` refuses an export that is not encrypted on an installation whose
  `retention.backup.copy.encrypt` is set, unless `HIVE_BACKUP_ACCEPT_PLAINTEXT` names the archive.
- Backup exports are signed, and imports verify them, from this release: the first that pins
  Oathweave 2.10.0, the first Oathweave with the key store. The controller decides by the Oathweave
  version the signed manifest pins, so beside an earlier Oathweave (after a rollback, or when it
  runs for an earlier release) it signs nothing and demands nothing: exports, imports, rehearsals,
  restores and scheduled copies are exactly as before, and `backups export` says in one line that
  backups are not signed yet. Until now an export carried only hashes of its own contents, so
  whoever could write the place it was kept could change it and recompute them. `backups export`
  now has the installation's key in Oathweave's key store sign the manifest (`signature.json`),
  which names the installation, the archive, the export time and every host's file and backup by
  SHA-256. `backups import` verifies that signature with `openssl` against public keys the
  controller recorded itself (`~/.local/state/hive/ID/backup-signing-keys.json`), before it reads
  any file and without Oathweave running; `rehearse` and `restore` check an imported backup against
  its signed export again. An export that is unsigned, changed, or signed by a key the controller
  has no record of is refused. The key that opens the signing key stays in `DIRECTORY/keystore/` on
  the Oathweave host and is never part of a backup. `backups signing status|init|rotate|distrust`
  manages the key; `HIVE_BACKUP_TRUST_SIGNER`, `HIVE_BACKUP_ACCEPT_UNSIGNED` and
  `HIVE_BACKUP_EXPORT_UNSIGNED` are the explicit overrides. When the release pins an Oathweave with
  the key store and the one running has none, the export goes unsigned, as before, and says so. See
  [Signed exports](deployment/BACKUPS.md#signed-exports).
- `backups import` checks and uses one private copy of the manifest and of each host's file. It
  hashed a file where the export lay and read it again to import it, so a file changed in between
  on a share another account can write was imported unchecked.

### Added

- A review of captured Hermes skills in the console: **Magnus > Hermes Agent > Captured skills**
  (HiveXUI 0.22.0) lists the captures that wait for approval, and a Magnus administrator reads,
  approves or rejects each one. It needs Magnus 4.5.0 and the ingress routes of the next entry,
  both part of this release.
- The console ingress lets four Magnus browser routes through, for the console's review of
  captured skills: `GET /api/magnus/hermes-registry/held-captures` (the captures that wait),
  `GET /api/magnus/hermes-registry/revisions/KIND/SLUG/REVISION` (one revision to read),
  `POST /api/magnus/hermes-registry/revisions/KIND/SLUG/REVISION/consent` and
  `POST /api/magnus/hermes-registry/revisions/skill/SLUG/REVISION/reject` (an administrator's
  decision). Magnus 4.5.0 publishes their contracts and classes them as browser routes, for
  administrators only; they answered 404 at the ingress before, and the manifest builder refuses a
  release that allows them beside an older Magnus. They take a person's bearer token like every
  other Magnus browser route, and the two decisions a request body of at most 16 KiB. Every other
  `/api/magnus/hermes-registry/*` route, the registry status included, still answers 404 on the
  console port, a registry client's token is still never passed on from it, and the Magnus host
  agent port does not serve the four routes. The Caddyfile is part of the controller, so this
  changes the controller digest, not an image.

### Changed

- This release declares the Oathweave storage format `oathweave-managed-format-3` (from
  `oathweave-managed-format-2`), as every release that pins Oathweave 2.10.0 or later does: that
  Oathweave adds its key store migration, refuses to start while it is pending, and Oathweave 2.9.3
  and older refuse a database that has it. An upgrade into such a release therefore needs
  `--allow-migrations`, rehearses Oathweave's `migrate` on the restored backup and runs it once on
  the stopped store; a code-only rollback across it is refused. Releases pinning an older Oathweave
  are unchanged.
- With a release that pins Magnus 4.5.0 or later, the controller tells a Magnus on the console
  host which node is its own host (`MAGNUS_CONTROL_HOST_NODES` in `config/magnus.env`, the
  console's host name, under which `magnus-agent install` registers that host's agent). That
  Magnus lets only an administrator reach into its own host's node and, in a container, cannot
  recognise the host itself. Fresh setup writes the setting; an upgrade adds it where it is
  absent and keeps a value that is already there. See
  [The node Magnus itself runs on](deployment/FULL.md#the-node-magnus-itself-runs-on).
- The manifest builder refuses product pins that work only together when they are apart:
  Emberpath after 2.13.2 and Ardent Project Studio after 0.12.0 need Oathweave 2.10.0 or newer,
  that Studio and Magnus 4.5.0 or newer need each other, and a controller whose ingress allows
  the captured-skill review routes needs Magnus 4.5.0 or newer.
- Hive Registry 1.7.0 (image `hive-registry` 2.0.17, from 1.6.1 and 2.0.16) carries the change
  listed under Security above: the setup checklist only for an authenticated caller, and the
  bounded read of the identity provider's key set.

## [3.22.2] - 2026-12-03

- Oathweave 2.9.3 (security): replies of `GET /users/:id`, `POST /users` and `PATCH /users/:id` returned the stored user row with only the password hash removed, so a caller with `iam:users:read` received the account's TOTP secret, its backup-code hashes, its sign-in address allowlist and its last sign-in address. Those columns are no longer returned to anyone. No other product changes.

## [3.22.1] - 2026-12-02

- HiveXUI 0.21.1 adds an administrator-only Danger Operations section on the Nodes list and node details. Confirm the hostname to unenroll a node.
- Magnus 4.4.1 removes retired nodes with settled enrollment and protects active work, unresolved ownership, and admission fences.

## [3.22.0] - 2026-12-02

- Ship Magnus 4.4.0 and its host agent with Ardent 3.9.0, Ardent Studio 0.12.0 and HiveXUI 0.21.0. Developers can investigate agent answers, compare isolated task variations and measure time, token usage and defects in matched workflows. Studio can retain regression cases and verify the exact revision promoted to a canary.

- Require migration approval when upgrading an installation with Ardent Studio to schema 17 and require the pre-upgrade backup when rolling it back.

## [3.21.3] - 2026-12-02

Magnus 4.3.3 (with the 4.3.2 resource-enrollment, scheduler-discovery and historical-mutation fixes)
and security rebuilds of every product image. 3.21.3 carries the changes of 3.21.2, which was tagged
but never published. No product migrates data, and the datastore images change with no storage
transition.

### Security

- Every Wolfi-based image moves to OpenSSL 4.0.4-r0 (CVE-2026-107494, CVE-2026-124709), built on
  `hive-node-runtime` 26.13.1-2: Oathweave 2.9.2, Emberpath 2.13.2, HiveMem 1.13.1, HiveSkills
  1.12.1, Cindertrace 0.12.2, Emberfold 0.7.1, Ardent Project Studio 0.11.1, Embermend 0.7.2 and
  Magnus 4.3.3 (server, fleet gateway and host agent package). None changes behaviour.
- Pins ChatterMost 0.12.3 (application and migrator): `ws` 8.23.0 (CVE-2026-140009, memory
  exhaustion through unbounded automatic pong replies) and OpenSSL 4.0.4. Its standalone manager's
  first `start` of a new installation also works again. No schema or settings change.
- Pins HiveXUI 0.20.1, whose image requires OpenSSL 3.5.10-r0 or later (CVE-2026-107494). No
  behaviour change.

- The Hive Registry image 2.0.16 (Registry 1.6.1, unchanged) and the controller's recovery helper
  image build on `hive-node-runtime` 26.13.1-2, which requires OpenSSL 4.0.4-r0.
- `hive-node-runtime` 26.13.1-2, `hive-postgres` 17.12-4 and 18.7-4 and `hive-qdrant` 1.18.3-4
  require OpenSSL 4.0.4-r0 (`openssl-4.0`, `openssl-4.0-libssl`, `openssl-4.0-libcrypto`), which
  fixes CVE-2026-107494 and CVE-2026-124709 in 4.0.3. The new datastore profile
  `runtime-2026-12-openssl404` selects them with `hive-redis` 8.2.10-4. PostgreSQL, Redis and
  Qdrant and their storage formats are unchanged, so there is no storage transition. The builds
  fail if the patched packages are missing.
- `hive-redis` 8.2.10-4 installs OpenSSL 3.5.10-r0 (`libssl3`, `libcrypto3`), which fixes
  CVE-2026-107494 in 3.5.9-r2. The new datastore profile `runtime-2026-11-pg1712-zstd-openssl3510`
  selects it with the unchanged PostgreSQL and Qdrant images. Redis and its AOF and RDB formats are
  unchanged, so there is no storage transition. The build fails if the patched packages are
  missing.

## [3.21.2] - 2026-12-02

3.21.2 was tagged and signed but never published: the tagged release's image gate found
CVE-2026-140009 in ChatterMost and CVE-2026-107494 in HiveXUI and the Redis image (published after
the release was built). 3.21.3 carries its changes and the fixes, and the launcher refuses 3.21.2.

Magnus 4.3.2. With no console participant
(`RESOURCE_ENROLLMENT_DASHBOARD_PARTICIPANT=absent`), a node whose console work is all settled can
now complete its resource-enrollment drain; reserved, running or unknown console work still refuses
it. The host agent's scheduler discovery binds timers that run executables up to 256 MiB and
recognizes the Raspberry Pi OS zram writeback service, so they no longer leave a node's scheduler
proof pending. The agent's historical-mutation tool reads the node's full host name from the
agent's `.env` before it opens the mutation barrier. Every other pin is that of 3.21.1, and no
product migrates data.

## [3.21.1] - 2026-12-01

A controller fix release: every product pin is that of 3.21.0, and no product migrates data.

### Fixed

- `doctor` and `ardent setup` ask Magnus for a fresh agent-dependency report. Magnus keeps its last
  report for five minutes, so a `doctor` run right after an upgrade restarted the ingress listed
  HiveMem, HiveSkills and Emberpath as `missing` (`ECONNREFUSED`) although they answered again.

## [3.21.0] - 2026-12-01

Magnus 4.3.0 stages Ardent 3.8.4 and reviews Lucent 0.3.0: study concurrency is bounded, study
executors declare no external effect, and the safety screen uses the safety-only `lucent-screen/2`
rubric, which judges only whether a strategy is dangerous, not whether it is correct. Installing
Ardent 3.8.4 on a node replaces the Lucent 0.2.2 of its stopped profiles with 0.3.0 in place.
HiveXUI 0.20.0 offers **Restart profile** where a profile change was made, follows a running
Cognitive Lab study or calibration, and explains the Lucent option in New Agent. The release also
brings the guided-setup and `hive` command fixes below, and security updates of Oathweave 2.9.1,
Emberpath 2.13.1, Embermend 0.7.1, Cindertrace 0.12.1 and the ingress image 2.0.8. Every other pin
is that of 3.20.2, and no product migrates data.

### Security

- Oathweave 2.9.1, Emberpath 2.13.1, Embermend 0.7.1 (and its scanner image) and Cindertrace 0.12.1
  ship cross-spawn 7.1.2, which fixes CVE-2026-137199 (GHSA-ghv9-86vm-4v8m). The advisory concerns
  Windows batch-file spawning, which these Linux images never do, but the images carried the
  package. They change nothing else.
- `hive-ingress` 2.0.8 installs OpenSSL 3.5.9-r2 or later (`libssl3`, `libcrypto3`; the build takes
  3.5.10-r0), which fixes CVE-2026-124709 in 3.5.9-r1. Caddy terminates TLS and QUIC in Go, so the
  OpenSSL QUIC server the advisory concerns never ran in the ingress, but the image carried the
  package. The build fails if the patched packages are missing.

### Added

- Signed reviewed-extension lists. A suite release can pin a list of reviewed Ardent extensions
  in `releases/X.Y.Z.reviewed-extensions.json`, with its own detached signature by the suite
  publisher key. The signed manifest pins it at `components.magnus.reviewedExtensions`.
  - `hive.sh magnus-agent install` and `post-upgrade` verify the list and hand it to the node
    agent's `reviewed-extensions install`, run as root. An older agent is skipped with a note; a
    list the agent refuses fails the command, and the node keeps its previous pins.
  - The new `hive.sh magnus-agent reviewed-extensions` installs only the list.
  - The GitHub release attaches the list and its signature for standalone Magnus nodes.
  - Releases without a list behave as before.
- Guided local setup ends with next steps:
  - a reminder to log out and back in (or run `newgrp docker`) when setup added you to the
    `docker` group, because the shell that started setup does not have the group;
  - an offer to install the `hive` command, which runs the installed release's controller from
    any directory;
  - where to sign in;
  - a pointer to the optional Lucent extension.

### Changed

- Guided setup defaults the console bind address to the tailnet address when the console name is
  this host's Tailscale name. The loopback default left the console unreachable at its own name.
- Guided setup suggests port 4000 for Magnus host agents and explains that without the port no
  host can run Ardent agents and a running Magnus cannot get one later. Answer `none` to leave it
  out. Saved and unattended configurations are unchanged.
- `ardent setup` offers the model an endpoint advertises as the default answer when it lists
  exactly one.
- The inference question says that a model server without HTTPS can still serve Ardent agents
  through Ardent setup or New Agent.
- The deployment guides describe how to add Lucent to an agent (New Agent, the Cognitive Lab,
  `thinking: false` for reasoning models): [Lucent](deployment/FULL.md#lucent-optional).
- A command run from a checkout that cannot run the installation's release (such as the `main`
  clone guided setup started from) runs in the controller that installed the installation, as
  the `hive` command does, and says so. Before, `./hive.sh admin-access setup` from that clone
  refused with `Signed release requires different controller source`. `install`, `init`, `plan`,
  `upgrade` and `rollback` still run in the checkout.
- Guided setup checks an external inference endpoint when it is entered: an `http://` URL is
  refused there with the reason, instead of failing the whole setup after every later question.
  The engine is checked too; the API protocol is asked only for Ollama, and the model question
  offers the model the endpoint lists when it lists exactly one.
- Guided setup explains the product profiles (what `core` and `full` install), the configuration
  modes, what Emberpath registration of an endpoint does, and that the certificate request can
  take a minute or two.
- Guided setup no longer asks to apply prerequisite changes with sudo when there are none: when
  only the `docker` group of the current shell is missing, it continues in a shell with the group.
- Guided install shows a short plan summary and saves the exact plan as `plan-X.Y.Z.json` beside
  the configuration, instead of printing about 300 lines of JSON before the confirmation.
- Full-node enrollment in guided setup is one question instead of two, and its review is a short
  summary (agent, Ardent owner, schedules, what it enables) with the exact evidence saved as
  `full-node-review-ID.json` beside the configuration. The raw JSON lines after approval are
  replaced by one completion line.
- `ardent setup` reports one line per finished deployment step and a one-line check result
  instead of repeating the operation JSON; the JSON is still printed when a step fails.
- The setup checklist lists `first-admin` (create your administrator in Oathweave > Users) before
  `administrator-product-access`, which sets up that administrator.
- `admin-access setup` says why it needs sudo before asking, and reports when it could not update
  the setup checklist, with the two `setup done` commands that settle it, instead of leaving both
  items pending without a word.
- A local command run from a shell that has not picked up its new `docker` group membership stops
  with that reason and the fix (log out and back in, or `newgrp docker`), instead of Docker's
  bare `permission denied` or a checklist that "did not answer".
- `hive.sh entry-point install` says how to put `~/.local/bin` on PATH.

### Fixed

- The `hive` command handed its installation to the controller as an installation name in
  `HIVE_INSTALLATION`, which every controller reads as a configuration file, so with one recorded
  installation every command that needs it stopped with `HIVE_INSTALLATION names hive, which is
  not a regular file`. It now hands over the recorded configuration file, and the controller also
  accepts an installation name there.

## [3.20.2] - 2026-11-30

Magnus 4.2.3 stages Ardent 3.8.3. Ardent 3.8.1 and 3.8.2 classified three Lucent 0.2 tables that
carry a status column as passive, so a stopped profile with Lucent 0.2 was never idle and its
native backups and upgrades were refused. Ardent 3.8.3 classifies them as settled state tables.
The Magnus node agent also writes its Ardent package receipt as 0600 explicitly. Every other pin is
that of 3.20.1, and no product migrates data.

## [3.20.1] - 2026-11-30

Magnus 4.2.2 stages Ardent 3.8.2, which adds the llama.cpp `thinking` setting: `false` turns off the
default reasoning of chat templates such as Qwen (`reasoning_effort` cannot), for example on a
profile that runs Lucent studies. New Agent's reviewed Lucent stays 0.2.2. The controller now
follows a newer release checkout that shares its controller with the release named in the
installation file: after an upgrade from 3.19.1, `post-upgrade`, `magnus-agent`, `doctor` and
`backup` use 3.20.1 without `--release` (before, they kept the file's release and its older
Magnus agent pin). `rollback` keeps the file's release as its default target. Every other pin is
that of 3.20.0, and no product migrates data.

## [3.20.0] - 2026-11-30

The Cognitive Lab is a Studio area in HiveXUI 0.19.0 beside Team, Room and Agents. Ardent Project
Studio 0.11.0 serves its operator routes (Lucent status, beliefs and lineages, the safety review
queue, mode changes and policy rollback, belief challenges) through Magnus 4.2.1's allow-listed
Lucent relay, which needs the 4.2.1 node agent (studio level 7). Magnus 4.2.1 stages Ardent 3.8.1
(capability version 2 cognitive hooks, `plugins_config`, typed development memories, attention
manifests from Emberfold 0.7.0 and journal classification of the Lucent 0.2 tables) and offers the
reviewed Lucent 0.2.2 in **New Agent**, replacing a retained reviewed 0.1.0 in place. HiveMem
1.13.0 adds the `self_knowledge` and `developmental` memory types, which reasoning jobs never
consolidate or rescore. Emberpath 2.13.0 returns optional cognitive signals (token log
probabilities, entropy, sample agreement and reasoning budget, each with its provenance) when a
request asks for them. None of these products migrates data; every other pin is that of 3.19.1.

## [3.19.1] - 2026-11-30

HiveXUI 0.18.0 offers Lucent in **New Agent**. Magnus 4.1.1 stages Ardent 3.7.0
and verifies the Lucent 0.1.0 extension. Ardent Project Studio 0.10.0 runs studies
and challenges on the selected agent. Emberfold 0.6.0 reports which sources reached
the model. Lucent starts in off mode and records study evidence within the profile.

### Fixed

- **A Magnus agent that refuses a native snapshot is no longer reported as missing.** When the
  agent's `native-snapshot inspect` ran and refused (for example `NATIVE_SNAPSHOT_REFUSED: A profile
  plugin is outside the declared native snapshot roots`), a backup or an upgrade stopped with
  "Installed Magnus lacks a usable native-snapshot CLI". Hive now tells the two apart: a CLI that
  did not run or gave no answer it can read is still "lacks a usable native-snapshot CLI", and a
  refusal prints the agent's code and message, with what to do and that nothing was stopped. A
  refused shutdown, resume or recovery adds the same reason to its message, and so do the checks of
  stopped native profiles that a held backup and a restore continuation run. The agent's text is
  reduced first: printable ASCII only; values after credential-like names (quoted or not, JSON keys
  included), the word after `Bearer` or `Basic` and long opaque strings masked; at most 240
  characters; exactly one line, from the first refusal. Nothing else in the agent's output or
  environment is printed.
- **A withdrawn release is refused on every path to it.** The launcher refused a withdrawn release
  (3.17.0 is withdrawn with `refuse` from 3.18.0) only for `plan`, `install`, `init` and `upgrade`
  given `--release`. The controller now checks the release it has selected, before anything is
  planned or changed, for `plan`, `install`, `init`, `upgrade` and `rollback`. That covers
  `--release`, a custom `--manifest` without `--release` (the signed manifest must name the release
  it claims) and the installation file's or checkout's own release. A `rollback --release` is also
  checked by the launcher, and still runs in the current checkout's controller; `latest` is refused
  for it. `HIVE_ALLOW_WITHDRAWN_RELEASE=X.Y.Z` still runs exactly that release for a recovery. A
  checkout of the withdrawn release itself cannot know it was withdrawn.
- **`hive.sh migrate-native verify` on a migrated installation whose native files were archived
  and removed.** It read the native environment files and refused. It now tells the two states
  apart as `tls-refresh` does. Retired, it checks the preservation receipt, the probes and served
  copies of every listener (including `tls-refresh`'s certificate check), a token for the native
  machine client from the suite's copied credentials against the recorded native issuer, the copied
  memory credential and the retirement marker. The token is verified with the native keyring where
  it was kept. Otherwise the suite's copy must match the native keyring's SHA-256, which
  preservation, and each `verify` while the native keyring is present
  (`migration/native-keyring.json`), now record. Without such a record the signature is reported as
  checked with the suite's key only (`signatureVerifiedWithNativeKey: null`,
  `keyComparedWithNative: false`), never as the native key. The native stores are retired, so they
  are not compared and `rollback` is no longer available; the result says so (`source: "retired"`).
- **`hive.sh migrate-native tls-refresh` regenerates the ingress route and listener files on a
  retired installation.** `native-routes.caddy` and `native-listeners.caddy` were written only by a
  native refresh, so a retired installation kept what an earlier controller wrote. They are now
  generated from this controller and the retained listeners (`migration/native-tls.json`, else
  `console.nativeListeners`) and replaced, in the same backed-up change as a certificate renewal,
  only when they differ; the result lists them in `regenerated`. A record that names another
  service behind a port, a port that is not a port number, or an incomplete generated file is
  refused before any change. A served-check failure restores them only when it was not there
  before they changed, so a certificate that already failed does not make every run write,
  restart and restore again.

## [3.18.2] - 2026-11-29

A controller release: every product pin is that of 3.18.1. `hive.sh skills-executor
migrate|status|rollback` moves an existing installation's HiveSkills Magnus executor from the static
bearer to its Oathweave client, with a suite-managed or an external Magnus. Nothing changes on
upgrade; the static bearer keeps working until you run it. No migration. Read `UPGRADING.md`,
"Suite 3.18.2", and "HiveSkills's Magnus executor through Oathweave".

### Added

- `hive.sh skills-executor migrate|status|rollback` moves an existing installation's HiveSkills
  Magnus executor from the static bearer to the `hiveskills-magnus-executor` Oathweave client.
  - It asks Magnus, with the static bearer and for a real target, which registry it takes the
    bearer for. The target is HiveSkills's own, the installation file's, or `--target`.
  - It creates the client and HiveSkills's copy of its secret, owned and protected like the static
    credential file. It adds the `HIVESKILLS_SERVICE` link to Magnus and its gateway, then switches
    HiveSkills.
  - It retires the static `credentialFile` and the grant's `tokenSha256` only after a token
    fetched inside HiveSkills, with HiveSkills's own secret reader and token provider, gets Magnus's answer for the same registry
    and target, and HiveSkills has logged no fallback. A `5xx`, `HIVESKILLS_UNCONFIGURED` or an
    answer without a Magnus error code never counts.
  - Each step is journaled and backed up, and a rerun finishes it or does nothing. A failure puts
    the static bearer back. The rollback restores a file whole only while nobody changed it since,
    and otherwise only the settings it wrote. It decides every file on every host before it
    writes any, so a refusal restores nothing. A busy host stops the command without a rollback.
  - With an external Magnus, Hive prints the link to add there, waits for it, and checks it before
    relying on it.
  - `skills-prepare` refuses while the installation file still names the retired static bearer.

  Read `UPGRADING.md`, "HiveSkills's Magnus executor through Oathweave".

## [3.18.1] - 2026-11-29

A controller release: every product pin is that of 3.18.0. `hive.sh migrate-native tls-refresh` works
on an installation moved with `migrate-native` whose native files were archived and removed, and
checks every served certificate. No migration; from 3.18.0 nothing else changes. Read
`UPGRADING.md`, "Suite 3.18.1", and "Certificate refresh after the native files are retired".

### Fixed

- **`hive.sh migrate-native tls-refresh` on a migrated installation whose native files were archived
  and removed.** It read the native environment files and failed once they were gone. It now tells
  the two states apart: from the new record `migration/native-tls.json` when an earlier refresh
  wrote it, and otherwise from the native environment files themselves. It refuses when only some
  of them are gone.
  - **Native files present:** unchanged. It copies the native certificates into the ingress, renews
    the identity leaf from the native CA when under 7 days remain, and restarts the ingress.
  - **Native files retired:** the ingress copies in `config/ingress/native` are the source of
    truth, renewed in place, with the native CA directory (`/var/lib/hive-iam-pki`):
    - the console pair, and every port serving the same pair, with `tailscale cert` when under 21
      days remain and this host's Tailscale issues certificates for its name. `console.crt`, which
      the ingress serves on the console port, follows it;
    - the identity leaf from the native CA when under 7 days remain, with the same subject, names
      and key, for 30 days.

    Each replaced file is backed up first to `migration/tls-backups/<time>/`, keeping the five
    newest and none older than 90 days, and flushed to disk before it is renamed. The ingress
    restarts only when a file changed, or once when a port serves another certificate than its
    current copy. A failure while installing the files, during the restart or in the served check
    of a renewed certificate restores the previous files. A run that stops part-way leaves
    `migration/tls-pending.json`, and the next run finishes it (all files written) or restores its
    backup (not all written). `tailscale cert` gets `--min-validity` where supported. A cached
    certificate from an older `tailscale`, or a failing `tailscale status`, is a warning (exit 0
    while the served check passes). The identity leaf is checked again just before the served
    check. It refuses before any change when a copy, the native CA or the CA's issuance of the
    identity leaf is missing, or when the record no longer matches the configuration (with how to
    recover). Not yet covered on a retired installation: regenerating the ingress route and
    listener files, and `migrate-native verify`.
- `migrate-native tls-refresh` now checks every served certificate after the restart, in both
  states. Each one must be the installed one, have at least 7 days left and chain to a trusted root,
  or be the pinned self-signed certificate. It must be valid for the origin's name; only a port
  that does not serve the console pair or the identity leaf, and whose certificate lacks the name,
  is checked for the short host name. It holds `controller.lock` and refuses beside a held suite
  transaction in both states. It prints the result, with any warnings, as one JSON line.

## [3.18.0] - 2026-11-29

Magnus 4.0.0: the server, the fleet gateway and the host agent. Every other pin is that of 3.17.1.
Magnus 4.0.0 removes the server's external IAM mode, the standalone console's Emberpath admin
proxy and the console's legacy credential key; it has no migration and still stages Ardent 3.6.0.
It upgrades only from Magnus 3.7.0, so a suite-managed Magnus moves to 3.18.0 from 3.17.1, with
the 4.0.0 host agent installed first and no `--allow-migrations`. 3.17.0 is now withdrawn with
`refuse`. Read `UPGRADING.md`, "Suite 3.18.0", first.

### Products

- **Magnus 4.0.0** (server, fleet gateway and host agent, from 3.7.0): see Magnus's own notes for
  4.0.0. The suite's Magnus runs in Oathweave mode and HiveXUI is its console, so sign-in and the
  console are unchanged. No migration; `embermendProtocol` stays 1.

### Added

- **Magnus 4.0.0 support.** A Magnus upgrade contract in `scripts/suite/release-contracts.mjs`
  (`MAGNUS_UPGRADE_CONTRACTS`) gives a manifest pinning Magnus 4.0.0 or later the Magnus component's
  `upgrade`: `minUpgradeFrom` 3.7.0 and the settings Magnus 4.0.0 removed (`IAM_CORE_URL`,
  `IAM_TOKEN_ISSUER`, `IAM_TOKEN_AUDIENCE`, `HIVE_ROUTER_ADMIN_URL`, `HIVE_ROUTER_CA_PATH`). The
  controller validates it. Manifests pinning an older Magnus are unchanged.
- `hive.sh upgrade`, and `rollback`, into such a release refuse before the plan when:
  - the running suite-managed Magnus is older than `minUpgradeFrom`, or a prerelease of it. The
    refusal names the newest signed release that pins it and is not withdrawn;
  - Magnus's configured environment file has a line Docker Compose would read differently, a NUL
    byte or invalid UTF-8;
  - the file has a non-empty `IAM_CORE_URL` (external IAM mode, which is refused, never deleted) or
    no `OATHWEAVE_ISSUER`;
  - its `JWT_SECRET` is missing, under 32 characters, the same as another Magnus purpose secret, or
    different from the running container's (compared by digest).

  The Magnus host reads the file with the shared Compose reader and reports names and states only.
  The compatibility step on the Magnus host repeats the floor and file checks for an upgrade and a
  rollback before anything stops. `hive.sh plan` mentions the contract. With an external Magnus,
  the upgrade warns what moving that Magnus to 4.0.0 takes, `magnus-ui credentials --check` on its
  standalone console included.
- The upgrade's migration step removes those settings from Magnus's environment after the
  pre-change backup, in every form Compose reads (`export`, blanks, `KEY: VALUE`, CRLF). The change
  is staged, journaled and pinned with the upgrade's other configuration changes, and reported once
  in place. Every other line, and a missing final newline, stays byte for byte.
- The release upgrade round trip seeds the five settings by hand on a Magnus profile. It checks
  that an IAM-mode Magnus is refused, that the settings are gone after the upgrade, and that the new
  Magnus and, after the rollback, the earlier one start.

### Changed

- `external-magnus.env` also tells the operator to remove `IAM_TOKEN_ISSUER` and
  `IAM_TOKEN_AUDIENCE` and that Magnus 4 always needs its own `JWT_SECRET`.

## [3.17.1] - 2026-11-29

A controller fix for 3.17.0, which refuses an environment value written double-quoted and escaped:
its upgrade stopped with "EMBERMEND_IDENTITY_GRANTS ... is not a JSON array" on an installation
whose Embermend grant is in that form, as administrator access publication writes JSON
(`"[{\"kind\":\"operator\",...}]"`), and it stopped only at activation, after the one-way
migrations had run. Every product pin is that of 3.17.0; only the controller changes. From 3.16.0
the upgrade still needs `--allow-migrations`; from 3.17.0 it needs none. 3.17.0 is withdrawn with
a warning in favour of 3.17.1. Read `UPGRADING.md`, "Suite 3.17.1", first.

### Fixed

- **Environment values are read as Docker Compose reads them.** One shared reader and writer
  (`scripts/suite/env-file-host.sh`) replaces the separate copies in the upgrade's identity and
  grant steps, the rollback check, restore narrowing, audit collection, the memory credential, the
  security inventory, Cindertrace collectors, browser sign-in, `hive.sh add`/`remove` and the
  external Magnus preflight. Unquoted, single-quoted and double-quoted values (with `\\`, `\"`,
  `\$` and `$$`) mean what they mean to Compose, with `export`, leading blanks, `KEY = v`,
  `KEY: v` and inline comments. Lines are selected and copied as bytes, so a change leaves every
  other line, bytes that are not UTF-8 and a missing final newline included, exactly as it was. A value Compose would read differently (another escape, a `$NAME` substitution, a
  quoted value that does not end on its line) is refused with the reason, never guessed. 3.17.0
  read the double-quoted form with its backslashes left in, so the upgrade, audit collection and
  the memory credential refused such JSON, and the rollback check and restore narrowing skipped it.
- **An in-place change keeps its line's quoting.** The upgrade's grant and identity changes
  rewrite the effective line where it is, in its own quoting: a double-quoted value stays
  double-quoted and escaped (3.17.0 rewrote it single-quoted), so a widening and the narrowing
  that reverses it give back the same bytes in all three forms. A grant narrowed by hand is still
  left exactly as it is.
- **The upgrade reads every such value before anything stops.** The compatibility check of an
  upgrade or a rollback now reads each environment value that the later steps (migrate, activate,
  post-upgrade) read or change, with the JSON type they need, and every line of those files (no
  NUL byte, valid UTF-8, nothing Hive would misread), and refuses while every service still runs. 3.17.0 met an unreadable value only at activation, after the migrations.
- **`restore --prepare-reconciliation` works while an upgrade is held.** The restore preview
  prepared over an open transaction only with an approval it is meant to produce, so the
  documented way back from a held upgrade stopped with "Restore requires installation-bound write
  reconciliation". The preview now prepares without one; the restore itself still requires it.

### Changed

- The release upgrade round trip has a third profile, `embermend`: the full profile with
  Embermend and the operator grant narrowed by hand, double-quoted and escaped, which the upgrade,
  `post-upgrade` and the rollback must leave byte for byte. The upgrade matrix can list a release
  once per starting point.

## [3.17.0] - 2026-11-29

Cindertrace reads the Magnus fleet inventory, the operator can reconcile an Embermend job with
the narrower `jobs:recover`, HiveSkills keeps a signed transparency log, and `hive.sh add` and
`hive.sh remove` cover every optional product. Pins Hive Registry 1.6.1 (image 2.0.15), Oathweave
2.9.0, HiveSkills 1.12.0, HiveXUI 0.17.0, Magnus 3.7.0 (server, fleet gateway and host agent; it
still stages Ardent 3.6.0), Cindertrace 0.12.0, ChatterMost 0.12.0 and its migrator, and Embermend
0.7.0. Emberpath, HiveMem, Emberfold, Ardent Project Studio, the ingress and the datastore profile
are those of 3.16.0. HiveSkills 1.12.0 changes its data format one way, and Cindertrace and
ChatterMost each apply a migration, so the upgrade from 3.16.0 always needs `--allow-migrations`
and the way back is the pre-upgrade backup. Install the 3.7.0 host agent first. Read
`UPGRADING.md`, "Suite 3.17.0", first.

### Products

- **Hive Registry 1.6.1** (image `hive-registry` 2.0.15, from 1.6.0 and 2.0.14): refuses a
  product's `consolePath`, `browserPrefix` and capability paths starting with `//` or `/\` (see
  Fixed). No data change.
- **Oathweave 2.9.0** (from 2.8.0): RFC 8693 token exchange gains actor tokens, refresh-token
  subjects and an audit record for every exchange; refusals of a presented token now answer
  `invalid_request` instead of `invalid_grant`. Identity enrollment delegations are minted by the
  same engine and now carry `act`. A policy keyed `oathweave-enrollment` in
  `IAM_TOKEN_EXCHANGE_POLICIES` stops Oathweave at startup; the suite never writes
  `IAM_TOKEN_EXCHANGE_POLICIES`. No migration.
- **HiveSkills 1.12.0** (from 1.11.1): signed revocation lists, an append-only transparency log of
  releases and a signature overview for HiveXUI. Its `managed-format-6` migration adds three tables
  that only 1.12.0 and later read, so the suite declares `hiveskills-managed-format-6` and a
  code-only rollback across it is refused. The registry creates its transparency log key in its
  data directory on first start, so backups now hold that private key. Re-uploading a version that
  existed before is refused.
- **HiveXUI 0.17.0** (from 0.16.0): a light theme that follows the viewer's system setting, with a
  theme menu; chat unread and mention badges (ChatterMost 0.12.0); the HiveSkills Signatures
  screen (HiveSkills 1.12.0); the rest of Embermend's operator API, including the Schedules list
  (Embermend 0.7.0). It serves a new static file, `/theme-boot.js`; the suite's ingress forwards
  every non-API path to HiveXUI, so it needs no change. No migration.
- **Magnus 3.7.0** (from 3.6.0): a supervised host agent refuses a command outside its completion
  registry with 409 `UNREGISTERED_COMMAND` before anything starts, an ADMIN can settle an unknown
  non-Ardent command, the security inventory export lists the nodes it skips (`skipped[]`), the
  HiveSkills executor routes accept the registry's Oathweave token (`HIVESKILLS_SERVICE` links), and
  the console re-encrypts control-node credentials left under the legacy key. Still pins Ardent
  3.6.0. No migration and no new setting.
- **Cindertrace 0.12.0** (from 0.11.0): inventory sync status and skipped nodes, Embermend security
  signals, host aliases from the Magnus inventory and Proser as a suite audit source. One additive
  migration (`20261128000000_inventory_skipped_targets`); its schema profile stays
  `cindertrace-v2`.
- **ChatterMost 0.12.0** (from 0.11.0, migrator too): per-member unread and mention counts, and
  history in per-entity PostgreSQL rows with a mirror kept for a rollback. One expansion-only
  migration (`202611280000_runtime_entity`); the first start copies the history into rows before
  it reports ready, and the database grows by about the size of its current state.
- **Embermend 0.7.0** (from 0.6.1): the operator-only `jobs:recover` permission, the Ardent
  `embermend_job_reconcile` tool and `GET /api/v1/schedules`. No migration; still Magnus
  `embermendProtocol` 1.

### Security

- CI enforces immutable pins in every workflow: `npm run actions:check`
  (`scripts/check-action-pins.sh`, run by Hive CI) fails on a third-party Action not pinned by
  its full commit SHA with a `# vX.Y.Z` comment, or on a `docker://` action or job container image
  not pinned by digest. Every workflow, the publish jobs included, already met it.

### Fixed

- `console-clients check` and `console-clients add`, run on their own, read the signed release
  (the installation's, or `--manifest`), so with Embermend 0.7.0 or later they expect the
  `hivexui-embermend` policy with `embermend:jobs:recover`. Before, they used the earlier list
  without a manifest: `check` then refused the policy `post-upgrade` had widened ("Oathweave runs
  without the reviewed browser policy for hivexui-embermend") and `add` did not widen it.
- `backup` refuses, with a clear message, when the open transaction already recorded the requested
  pre-change archive and it is missing, instead of taking it again from the changed state.
- The security inventory and audit collection pending markers live in `.pending-records/` beside
  the configuration, so a leftover one never blocks a restore's configuration check; after a
  restore narrows the Embermend grant for the restored release, its receipt and plan pin name the
  narrowed deployment inputs, so `admin-access` and `doctor` see no change.
- Audit collection no longer passes client secrets or collector credentials in command lines.
- A rerun of a held upgrade or rollback continues from the pre-change backup its first attempt
  took (the open transaction records it) instead of taking a new one. A new one would hold what the
  first attempt already changed, such as an upgrade's identity, issuer or Embermend grant changes,
  beside the earlier release, which that release may refuse to start with after a restore.
- Environment changes made during an upgrade, rollback or restore (memory identity, Emberpath
  issuer, Embermend grant) replace the setting where it is, in its own quoting, so a change and its
  reverse give back the same bytes; a restore's Embermend narrowing then matches the archive's
  configuration as intended. An interrupted restore narrowing is put back and redone automatically,
  and a restore of an archive that already holds the widened grant narrows it for the restored
  release.
- The security inventory and audit collection steps refresh the initializer's record of a file only
  when it still has the bytes they wrote (a pending marker), never over a hand edit.
- Stale partial backup copies are removed only when they carry this installation's owner marker,
  so an installation whose ID starts with this one's plus a hyphen keeps its own.
- The pre-push hook also skips commits the push target already has when the remote branch
  exists, so a branch rebased onto, or merged with, a main that holds an already-published
  flagged commit can be pushed. New commits in the push are still checked. Repository tooling
  only; nothing to do when upgrading.
- `hive.sh add chattermost` generates the operator's ChatterMost account ID with 26 characters, as
  fresh setup does. It generated 64, which ChatterMost refuses (`ADMIN_INITIAL_ID`), so the added
  ChatterMost did not start. See `UPGRADING.md`, "Adding and removing products".
- The private-data check (`scripts/check-private-data.sh`) fails closed. A commit-message input
  large enough to fill a pipe, such as a new branch's whole history at pre-push, passed even when
  it named a private term: `grep -q` exited early and the resulting SIGPIPE read as "no match". An
  unreadable denylist, message file or staged file, or an invalid pattern, now stops the check
  (exit 2) instead of passing.
- Hive Registry: a product's `consolePath` and `browserPrefix` (and capability paths) may no
  longer start with `//` or `/\`, which a browser reads as another host. The registry refuses such
  a sync (422), and the browser contract refuses them on parsing, as HiveXUI does. The contract's
  shape and version (5) are unchanged; HiveXUI vendors the new file.
- The pre-push hook checks outgoing commits only: a new branch is compared with the push target's
  remote-tracking branches, so a commit that removes an already-published term can be pushed
  without bypassing the hooks.
- The private-data check also checks commit-message lines that start with `#` (git keeps them with
  `-m`), lists files NUL-separated so non-ASCII names are checked, validates each `.private-terms`
  line as a pattern of its own, strips carriage returns from it, exits 2 when it is a directory or
  a dangling link, and reports an unreadable file without its name. The pre-push hook counts only
  the push target's tracking branches as published; a push to a URL rather than a configured
  remote checks the whole history.
- `scripts/privacy-fail-closed.test.sh` (run in CI) covers 50 MB messages, 3000-commit pushes and
  a removal-only push with a test-only term. Repository tooling only; nothing to do when upgrading.
- `uninstall`, `uninstall --purge` and `magnus-agent remove` stop and unload the Magnus command
  units (`magnus-exec-*.service`) of the agent they remove. The agent's execution supervisor leaves
  one loaded after each Magnus command, and a later install's full-node enrollment then held with
  `DRAIN_EVIDENCE_UNAVAILABLE` (`supervisor-unverified`) until they were stopped by hand. Only units
  whose worker runs from that agent's directory go (resolved as the agent resolves it, so
  `/opt/./magnus-agent` is still its own); other `magnus-exec` units stay and are reported.
- Release contracts: a suite pinning HiveSkills 1.12.0 or later declares its storage format
  `hiveskills-managed-format-6` (from `hiveskills-managed-format-5`), so the upgrade runs
  HiveSkills's `migrate` with `--allow-migrations` instead of HiveSkills refusing to start, and a
  code-only rollback to a release on format-5 is refused (HiveSkills 1.12.0 refuses that
  downgrade). Releases pinning older HiveSkills are unchanged.
- Removing the Magnus host agent (`uninstall`, `uninstall --purge`, `magnus-agent remove`) stops
  before deleting anything when systemctl cannot list the agent's command units (`list-units` or
  `show` fails), or when one of them is still loaded after it was stopped and reset. A failed
  listing was taken for an empty one, and a unit left loaded was reported only after the agent
  directory and its ownership record were deleted, so the removal could not be repeated. Now the
  agent's unit, directory, staged packages, account and ownership record stay, the command names
  what is left and how to stop it, and exits non-zero; running it again finishes the removal.
  `uninstall` reports that host as not removed, and `uninstall --purge` stops after removing the
  containers, before it deletes any data or the installation file, so it can be repeated. Another
  agent's `magnus-exec` units are still only reported.
- The console ingress lets three Magnus browser routes through: `GET /api/magnus/hermes/summary`
  (mission control's Hermes tiles), `GET /api/magnus/heartbeat/stream/stats` and
  `POST /api/magnus/discovery/scan` (the nodes page), which the Magnus release that publishes
  their contracts reclassifies from machine to browser. They answered 404 at the ingress. The
  Caddyfile is part of the controller, so this changes the controller digest, not an image.

### Changed

- Scheduled off-host copies. With `"retention": {"backup": {"copy": {"to": DESTINATION}}}` the
  daily run exports each scheduled backup to a directory on the controller machine (such as a
  mounted share) or `USER@HOST:/PATH` over SSH, optionally encrypted (`encrypt`, an age recipient),
  and with `keep` keeps the newest verified copies there, removing only older scheduled copies of
  this installation by the files their manifest lists. Hive uses the controller account's own SSH
  keys and known hosts and never creates a credential; `backups schedule enable` checks the
  destination and `status` shows the copy rule. See
  [scheduled off-host copies](deployment/BACKUPS.md#scheduled-off-host-copies).
- `backups export` writes each copy as `NAME.partial`, reads every file back where it landed and
  compares it with what was sent, and only then renames it; a copy that fails is removed. It
  refuses unsafe destinations: a symbolic link, a directory another account owns or any account
  may write, the system's own trees and the installation's own directories. See
  [off-host copies](deployment/BACKUPS.md#off-host-copies).
- `backups export` over SSH: when the connection drops after the copy was renamed into place, the
  finished copy is read back and recorded instead of being reported as removed, and an outcome it
  cannot establish is reported as unknown. Each export removes partial copies of this installation
  older than a day at the destination. A remote path is checked without resolving this machine's
  symbolic links.

### Added

- Hive Registry 1.6.1 (image `hive-registry` 2.0.15) carries the Registry fix listed below to
  installations: a product's `consolePath`, `browserPrefix` and capability paths may not start
  with `//` or `/\`.

- The HiveSkills registry's own Oathweave client for the Magnus executor routes, for a release
  whose Magnus is later than 3.6.0 (server and fleet gateway) and whose HiveSkills is later than
  1.11.1. Fresh setup with `skillsDeployment` and HiveSkills on the Oathweave host declares the
  machine client `hiveskills-magnus-executor` (audience `magnus`, permission `magnus:hiveskills`,
  browser issuer) with a generated secret, gives HiveSkills the secret as
  `/config/skills-executor-client-secret`, and links the client in Magnus and the gateway with
  role `HIVESKILLS_SERVICE` for the registry ID. `skills-prepare` proposes the executor's
  `oathweave` settings beside the static credential, which HiveSkills keeps as its fallback, and
  verifies target readiness with a client-credentials token first. `executor.credentialFile` is
  optional there: without it Magnus's grant has no `tokenSha256`. `admin-access` keeps
  `HIVESKILLS_SERVICE` links. Older releases and existing installations keep the static
  credential only. See
  [the executor client](deployment/SKILLS_DEPLOYMENT.md#the-registrys-oathweave-executor-client).
- `hive.sh add` adds `magnus` (with its PostgreSQL and Redis, and with `--agent-port PORT` the host
  agent port), `magnus-gateway` (`--ssh-user NAME --ssh-key FILE [--grant-terminal]`; needs
  Magnus), `ardentstudio` (needs Magnus or an external Magnus, and HiveMem), `embermend` (with its
  worker and PostgreSQL; needs Magnus or an external Magnus) and `emberfold`, through the same
  journaled backup, configuration, upgrade and console client steps as `add cindertrace`. Each
  product gets what fresh setup writes for it, and the installed products gain what fresh setup
  would have given them: Oathweave browser and machine client policies and secrets
  (`magnus-hivemem`, `ardentstudio-magnus`, `ardentstudio-hivemem`, `embermend-coordinator`,
  `embermend-verifier`), HiveMem service links, Studio's link in Magnus and its gateway,
  Embermend's grant, the gateway settings in Magnus, ingress routes and `runtime.json` entries.
  With an external Magnus, Studio's link and Embermend's grant go to an owner-only fragment to add
  there; such an installation refuses `add magnus`. A missing dependency is refused before
  anything changes.
- `hive.sh remove PRODUCT [--purge]` takes out every product `add` adds: online backup, containers
  stopped and removed (with Magnus, the installer's host agent), the product's entries taken out of
  the other products' configuration (each file copied first), its browser and machine clients
  deleted in Oathweave and its permissions dropped from `SUITE_ADMIN`, the components removed from
  the installation file and the change applied as an upgrade, which updates the Hive Registry.
  Journaled like `add`. Data, configuration and backups stay; `--purge` deletes the product's
  data, configuration and secrets after the operator types the product name. A product another
  installed product needs is refused, and so is a product `migrate-native` brought.
- Cindertrace's Magnus inventory. Install and upgrade, wherever the suite runs Cindertrace and
  Magnus, generate an inventory bearer once on Cindertrace's host and set Cindertrace's
  `MAGNUS_INVENTORY_URL` and `MAGNUS_INVENTORY_TOKEN` and Magnus's
  `SECURITY_INVENTORY_TOKEN_SHA256` (only the digest), so Cindertrace lists fleet nodes and joins
  cases by a node's ID, name, host name and address. With an external Magnus the digest is added
  to `config/.initializer/external-magnus.env` for the operator. A bearer configured by hand, in
  either product, is kept. See
  [Cindertrace's Magnus inventory](deployment/FULL.md#cindertraces-magnus-inventory).
- `embermend:jobs:recover` for the operator (reconcile a job whose outcome is unknown without the
  wider `recover`), for a release pinning Embermend 0.7.0 or later. Embermend allows only what both
  the browser token and the grant hold, so each gets it: fresh setup, `admin-access` and `hive.sh
  add embermend` write it into the `hivexui-embermend` browser client and the operator's Embermend
  grant; an upgrade into such a release widens an operator grant that is exactly the earlier
  reviewed one (API and worker alike) in its migration step, after the pre-upgrade backup, staged
  and pinned with the other configuration changes, and a rollback or restore to an earlier Embermend
  narrows it before that Embermend starts (a rollback is refused, before anything stops, while a
  hand-written grant still names it); `admin-access` follows the release both ways;
  `console-clients add` (run by `post-upgrade`) widens a `hivexui-embermend` policy that is exactly
  the one an earlier release wrote and adds the permission to `SUITE_ADMIN`. Policies and grants
  changed by hand are kept. See UPGRADING.
- `hive.sh remove magnus` also takes Cindertrace's Magnus inventory settings
  (`MAGNUS_INVENTORY_URL`, `MAGNUS_INVENTORY_TOKEN`, only when they use the bearer Hive generated)
  and the HiveSkills registry's Magnus executor client (`hiveskills-magnus-executor` in Oathweave and
  HiveSkills's copy of its secret) out of the other products' configuration, keeping copies like
  its other changes. Values it rewrites, client secrets included, no longer appear in a command line.
- Guided administrator access (`admin-access setup`) on installations moved with `migrate-native`.
  Cutover now records a configuration baseline equivalent to a fresh initializer's receipt
  (`config/.initializer/receipt.json`, `"source": "migrate-native"`) over the product environment
  files, and `admin-access adopt-baseline` records it, after review, on an installation migrated
  earlier. The account in `nativeMigration.adminAccount` is the initial operator. Neither records a
  baseline when the installation's browser issuer is not the console's (guided access could not
  sign in with it), and setup refuses such an installation before any change. Rollback sets the
  baseline aside with the suite; Ardent review and the fresh console certificate refresh still
  refuse it. See `deployment/MIGRATE_NATIVE.md`, "Administrator access".

## [3.16.0] - 2026-11-28

The products move to HiveCommon 0.11 together: client addresses, rate limits, service tokens,
token verification and live streams now come from the suite's shared kit. Pins Oathweave 2.8.0,
Emberpath 2.12.0, HiveXUI 0.16.0, Magnus 3.6.0 (server, fleet gateway and host agent; it still
stages Ardent 3.6.0), Cindertrace 0.11.0, ChatterMost 0.11.0 and its migrator, Emberfold 0.5.1 and
Ardent Project Studio 0.9.0. HiveMem, HiveSkills, Embermend, the Hive Registry, the ingress and the
datastore profile are those of 3.15.3. No product has a migration or a data format change, so the
upgrade from 3.15.3 needs no `--allow-migrations` and a code-only rollback to 3.15.3 is allowed.
Install the 3.6.0 host agent first. Read `UPGRADING.md`, "Suite 3.16.0", first.

### Products

- **Oathweave 2.8.0** (from 2.7.0): client addresses (rate limits, IP allowlists, session risk and
  audit) and the Redis sign-in limiter are HiveCommon's, with the same keys, limits and 429 answers.
  `TRUSTED_PROXY_IPS` entries HiveCommon refuses are left out with a startup warning
  (`TRUSTED_PROXY_IPS: ignoring "<entry>": <reason>`) instead of being misread, and
  `RATE_LIMIT_WINDOW_MS` and `RATE_LIMIT_MAX_ATTEMPTS` must be whole numbers above zero. The
  suite's own settings (CIDR ranges) are unaffected. A Redis error reply now fails the request
  with 500 instead of letting it through. No migration.
- **Emberpath 2.12.0** (from 2.11.0): the security exporter (`GET /api/security/events`) verifies its
  Oathweave tokens with HiveCommon's verifier: exactly one audience, a lifetime of at most 15
  minutes, `jti` required, and the key set only over HTTPS. Oathweave client secrets go to HTTPS
  token URLs only, loopback included (the suite already uses `https://oathweave:4200`).
  `OATHWEAVE_NATIVE_ISSUERS` replaces `HIVE_ROUTER_IAM_ISSUER` (see Changed). No migration.
- **HiveXUI 0.16.0** (from 0.15.0): live streams (Magnus events, log tail, agent operations, Studio
  feeds) and the Studio agent preview read their server-sent events with HiveCommon's `/sse`: a
  401 renews the session once and reconnects, the backoff resets after a connection that delivered
  an event, and a 4xx other than 401, 403, 404, 408 and 429 stops the stream. No server change is
  needed.
- **Magnus 3.6.0** (from 3.5.1): HiveCommon 0.11.1 for rate limits, request IDs and service tokens.
  When Redis is unavailable, routes that are not fail-closed are limited per process instead of
  unlimited; an inbound `x-request-id` is reused only when it is 1-128 safe characters. The new
  `MAGNUS_TRUSTED_PROXIES` is optional and the suite does not set it. The Hive IAM mode
  (`IAM_CORE_URL`) is deprecated; suite installations use Oathweave mode. Still pins Ardent 3.6.0.
  No migration.
- **Cindertrace 0.11.0** (from 0.10.0): the collector's Oathweave tokens are cached and renewed
  through HiveCommon, the API rate limiter and client address are HiveCommon's with the same
  keys, limits and answers, and a Redis error now answers 503 on the sign-in and API routes. No
  migration.
- **ChatterMost 0.11.0** (from 0.10.0, migrator too): rate limiting on HiveCommon 0.11.1 with the
  same Mattermost 429; `TRUSTED_PROXIES` is parsed strictly, so an entry such as `192.0.2.0/` (an
  empty prefix, which used to trust every address) stops startup. The suite writes CIDR ranges. No
  database migration.
- **Emberfold 0.5.1** (from 0.5.0): HiveCommon 0.10.0 for the bearer check; no behaviour change.
- **Ardent Project Studio 0.9.0** (from 0.8.0): `ARDENT_STUDIO_OATHWEAVE_TOKEN_URL` must be `https:`
  (the suite already writes one); Magnus event streams are read with HiveCommon's parser; the audit
  export builds its records with the suite's audit kit, so an action such as
  `template.import-definition` is exported as `template.import_definition`. No migration.

### Changed

- **Emberpath's security exporter issuer setting takes its new name once the release pins
  Emberpath 2.12.0 or later, from this release.** Emberpath 2.12.0 reads Oathweave's native issuer names from
  `OATHWEAVE_NATIVE_ISSUERS` and deprecates `HIVE_ROUTER_IAM_ISSUER` (still read while the new name
  is unset, with a warning at startup). With such a release, `migrate-native` writes the native
  Router's `HIVE_ROUTER_IAM_ISSUER` value (`hive-iam` on a default native install) to
  `config/emberpath.env` as `OATHWEAVE_NATIVE_ISSUERS`, and `upgrade` moves an existing
  `HIVE_ROUTER_IAM_ISSUER` there with the same value, after the pre-change backup and before any
  service starts, staged, journaled and pinned like the memory identity change. When
  `OATHWEAVE_NATIVE_ISSUERS` is already set, the new image ignores the old name and the upgrade
  only removes it; an https value is left as it is. A release that pins an older Emberpath keeps
  writing and leaving `HIVE_ROUTER_IAM_ISSUER`, the only name those images read. The controller
  passes the decision to hosts as `emberpathNativeIssuers`. Fresh installations never wrote the
  setting and still do not. See `UPGRADING.md`, "Emberpath's security exporter issuer setting".

## [3.15.3] - 2026-11-28

Magnus 3.5.1, and two controller fixes: `ardent setup` checks the node's enrollment before it
sends anything, and agent removal deletes only the agent directory the installer itself created.
Pins Magnus 3.5.1 (server, fleet gateway and host agent); every other pin, the datastore profile
and the Hive Registry are those of 3.15.2. No product has a migration or a data format change, so
the upgrade from 3.15.2 needs no `--allow-migrations` and a code-only rollback to 3.15.2 is
allowed. Install the 3.5.1 host agent first. Read `UPGRADING.md`, "Suite 3.15.3", first.

### Products

- **Magnus 3.5.1** (from 3.5.0): pins Ardent 3.6.0, so the host agent stages Ardent 3.6.0 for the
  Ardent profiles it installs; existing profiles keep their Ardent until you upgrade them, and a
  3.5.1 agent still manages Ardent 3.5.1 profiles. From Ardent 3.6.0 a profile's
  `GET /health/ready` says `status: not_ready` with its 503 instead of `degraded` (status codes are
  unchanged). No Magnus code, route, setting or migration change.

### Fixed

- **`magnus-agent remove` and `uninstall --purge` no longer delete an agent directory the installer
  did not create.** Releases up to 3.15.2 recorded a directory as installer-created when it already
  existed without an agent in it, even when it held other files, and removal then deleted the whole
  directory. The installer now records only a directory it makes itself: it writes a creation note
  beside the directory before making it and pins the note to that directory, so a rerun after an
  interrupted install still claims it, and a directory that was already there stays the operator's,
  empty or not. The claim records the directory's device and inode and its creation (birth) time
  to the nanosecond (`agentRootCreated`, `agentRootInode`, `agentRootBirth`), and removal deletes
  the directory only when the one at that path is still the very directory the installer made, so
  a directory replaced at the same path after the install is kept and reported, even when the file
  system gave it the inode of the deleted original (a lab reinstall got the same inode back). Where
  the file system records no birth time, `agentRootBirth` is empty and the device and inode decide. A claim from 3.15.2 or earlier is kept and reported too, to be checked and
  removed by hand. Regression tests: install into a directory holding an unrelated file, and
  install then replace the directory with one holding an unrelated file, also on the recorded
  inode; after remove and purge the file is still there.
- **`ardent setup` on a node that is not enrolled no longer blocks the profile name.** It sent the
  package installation anyway, Magnus refused it (`503`), and the receipt it kept at `installing`
  refused every later run of that profile ("interrupted around a request whose outcome needs
  review"). Setup now reads Magnus's enrollment and admission records for the node first and stops,
  with nothing sent and no receipt written, unless its Ardent scope is active, the node is enrolled
  (or draining for enrollment) and its admission is open; it reads them again right before the
  package installation and **New Agent**. A package installation that setup does not send (the
  node became unenrolled, its admission closed or it holds an unsettled command), or that Magnus
  refuses while the node then holds no command and no installed package, is recorded as
  `install-refused` with the reason (`ardent status` shows it), and the next `ardent setup` starts
  over. A reply that never came back still keeps the `installing` hold.
- New `ardent setup --retry-install` recovers a receipt left at `installing`, including those that
  earlier releases left after such a refusal: once Magnus holds no command on the node and the
  profile does not exist, it installs the same verified package again and continues. Receipts at
  `creating` or later stay held. See `deployment/FULL.md`, "Create an Ardent assistant".
- `uninstall --purge` no longer prints "the installation file still sets retention.schedule" right
  before it deletes that file. `uninstall` without `--purge` keeps the file and still names it in
  the note.

## [3.15.2] - 2026-11-27

Emberpath client keys for agents, and Emberpath asks for a step-up only before a change. Pins
Emberpath 2.11.0, Magnus 3.5.0 (server, fleet gateway and host agent; the agents keep staging
Ardent 3.5.1), Ardent Project Studio 0.8.0 and HiveXUI 0.15.0; every other pin, the datastore
profile and the Hive Registry are those of 3.15.1. An installation whose Magnus the suite manages
(the full profile) applies one fast Magnus migration, so its upgrade needs `--allow-migrations`;
the migration is safe under the Magnus 3.4.1 of 3.15.1, so a code-only rollback to 3.15.1 is
allowed. Install the 3.5.0 host agent first. Read `UPGRADING.md`, "Suite 3.15.2", first.

### Products

- **Magnus 3.5.0** (from 3.4.1): New Agent and agent definition installs take the Emberpath client
  key (`emberpath_client_key`) that an agent with an Emberpath model alias needs, check it with
  Emberpath and write it to the new profile through the 3.5.0 host agent, without storing, logging
  or returning it; without a key they answer `400 EMBERPATH_KEY_REQUIRED`. A new route sets or
  rotates the key of an existing alias agent (Set Emberpath key). One fast migration
  (`20261127120000_ardent_agent_operation_model_credential_kind`), safe under 3.4.1.
- **Emberpath 2.11.0** (from 2.10.0): a step-up is needed only for writes: reading client keys,
  Oathweave clients, roles, the password policy and Hive actors no longer answers
  `403 STEP_UP_REQUIRED`. Identity writes through Emberpath's Oathweave proxy
  (`/api/iam/users`, `service-accounts`, `system-users`, `groups`, `enrollments`) now need a recent
  sign-in. New optional `EMBERPATH_RECENT_AUTH_SECONDS` (default 900). No migration.
- **Ardent Project Studio 0.8.0** (from 0.7.0): relays the Emberpath client key on Create agent from
  definition (deploy check, deploy and `POST /agents`), never storing it. No migration.
- **HiveXUI 0.15.0** (from 0.14.0): an Emberpath key field in New Agent, resume and Create agent
  from definition, Set Emberpath key on an alias agent, and the step-up outcome ("Identity
  verified") shown inside the open drawer beside its actions instead of a toast over them. No
  migration and no `runtime.json` change.

### Fixed

- The console ingress forwards Magnus 3.5.0's Set Emberpath key route
  (`POST /api/magnus/ardent/installations/NODE/profiles/NAME/model-credential`); it answered 404.
- `admin-access setup` refused every installation that had been upgraded at least once with
  "administrator configuration publication refused: active deployment inputs changed": its check of
  the deployment inputs counted the `Caddyfile.previous` and `Caddyfile.pre-registry` copies that an
  upgrade keeps beside the live Caddyfile, which the plan's own pin leaves out.
- `uninstall --purge` and `magnus-agent remove` remove what the installer set up for the Magnus
  host agent, so a later install, upgrade or Ardent setup on that host starts clean. Before, they
  left `/opt/magnus-agent.native-owner.json`, `/opt/magnus-agent-artifacts`, the `hive-agent`
  account with its home and the Ardent setup receipts, and the next install or upgrade failed its
  native discovery, agent install or Ardent setup. The ownership record now names the
  installation that created the account and the agent directory, and only what it proves goes:
  the agent, its unit and directory, its staged Ardent packages, the account and its home (only
  while its UID, home and groups are the recorded ones and no other agent names it), then the
  record. An account that holds Ardent profiles stays with them unless `--delete-agent-profiles`
  is given (with `uninstall --purge`, or to `magnus-agent remove` after typing the installation
  name). A separately managed fleet agent (no record), another installation's account, and an
  agent recorded by an earlier release (no installation in its record) are left untouched; the
  command lists them with the reason and exits non-zero. See
  [what uninstall removes from the Magnus host](deployment/README.md#what-uninstall-removes-from-the-magnus-host).
- `uninstall --purge` deletes this installation's Ardent setup receipts (`ardent-setup/` beside the
  installation file), which made Ardent setup of a reinstalled installation refuse with "belongs to
  a different installation or node", and the web terminal approval log when nothing else is left.
- A removed host agent whose account keeps its profiles no longer stops backups and upgrades:
  native discovery reports its profiles as not included (`agent-removed`), and a restore of an
  archive with native profiles asks for the agent first.
- A repeated install of the same installation file and release (for example `install --config`
  after `uninstall` without `--purge`) has the plan of the install before it. When one of its
  read-only checks failed, the abort refused over that install's `bootstrap.PLAN.json`, staged
  agent files and receipt and left the transaction open. A new transaction now records those
  files with their digests, and the abort ignores them while they are unchanged.

## [3.15.1] - 2026-11-27

Browser sign-in on every installation, and no product handles a password any more. Pins
Oathweave 2.7.0, Emberpath 2.10.0 and HiveXUI 0.14.0, which must move together; every other pin,
the datastore profile and the Hive Registry are those of 3.15.0. None of the three changes a data
format, so the upgrade from 3.15.0 needs no `--allow-migrations` and a binary rollback to 3.15.0
is allowed. Run `post-upgrade` after the upgrade: it adds the browser sign-in settings an
installation may lack. Read `UPGRADING.md`, "Suite 3.15.1", first.

### Products

- **Oathweave 2.7.0** (from 2.6.0): OpenID Connect `prompt=login` and `max_age` (answered with
  `LOGIN_REQUIRED` and a login ticket), `/oauth/authorize/cancel`, and re-authentication with a
  user-verified passkey alone (`IAM_PASSWORDLESS_PASSKEYS`, on by default). No migration.
- **Emberpath 2.10.0** (from 2.9.0): the Oathweave password relay is off. With
  `HIVE_ROUTER_AUTH_MODE=iam-oidc`, `POST /api/auth/login` and `POST /api/auth/reauthenticate`
  answer `410 PASSWORD_RELAY_DISABLED` with `Deprecation` and `Sunset` headers unless
  `EMBERPATH_PASSWORD_RELAY=true` (deprecated, removed in the next major); sensitive changes take a
  step-up with a fresh Oathweave ID token (`POST /api/auth/step-up`). Step-ups are kept in memory,
  so a restart asks again. No migration.
- **HiveXUI 0.14.0** (from 0.13.0): passkey sign-in, re-authentication before a sensitive action
  through Oathweave's `prompt=login` (password and code, or a passkey alone), and no Emberpath
  password sign-in. No migration and no `runtime.json` change.

### Added

- Browser sign-in on every installation. `console-clients add`, which `post-upgrade` runs, now
  first adds the browser sign-in settings that fresh setup writes and an installation moved with
  `migrate-native`, extended with `add` or edited by hand may lack: Oathweave's
  `IAM_BROWSER_ISSUER`, `IAM_BROWSER_AUTHORIZATION_URL` and `IAM_BROWSER_API_BASE_URL`, the
  reviewed policy of every HiveXUI browser client of the installed products in
  `IAM_BROWSER_CLIENT_POLICIES`, and `EMBERPATH_PASSWORD_RELAY=false` for Emberpath. It edits the
  environment file each service's Compose definition reads (not necessarily
  `config/oathweave.env`), adds only missing keys and keeps every key the operator set, copies each
  changed file to `config/.browser-signin/`, moves the active plan's pin with the change and
  recreates only Oathweave and Emberpath when their environment changed. It now also covers the
  core clients (`hivexui-oathweave`, `-emberpath`, `-hivemem`, `-hiveskills`, `-chattermost`),
  created only while their running policy is the reviewed one. The new
  `console-clients check` only reads and exits non-zero while something is missing. See
  [Suite 3.15.1](UPGRADING.md#suite-3151-browser-sign-in-on-every-installation-no-password-relay)
  and [browser sign-in settings](deployment/FULL.md#browser-sign-in-settings).
- Fresh setup writes Oathweave's browser discovery URLs (`IAM_BROWSER_AUTHORIZATION_URL`,
  `IAM_BROWSER_API_BASE_URL`), and fresh setup and `migrate-native` write
  `EMBERPATH_PASSWORD_RELAY=false`: people sign in and re-authenticate on Oathweave's own page.

### Fixed

- `console-clients add` keeps fresh setup's previous initialization record
  (`initializer-receipt.json`, named in `changes.json`) with the files it changes, so an undo from
  `config/.browser-signin/STAMP/` restores it too; before, certificate renewal refused the
  restored environment files.
- The release upgrade round trip sets a new `configurationRevision` before rolling back when
  `post-upgrade` added settings, as an operator must (see UPGRADING, Suite 3.15.1).

## [3.15.0] - 2026-11-26

Product update with the controller changes below. Pins Oathweave 2.6.0, Emberpath 2.9.0,
HiveMem 1.12.0, HiveSkills 1.11.1, HiveXUI 0.13.0, Cindertrace 0.10.0, ChatterMost 0.10.0,
Emberfold 0.5.0, Ardent Project Studio 0.7.0, Embermend 0.6.1 and Magnus 3.4.1 (server, fleet
gateway and host agent; Ardent 3.5.1 for the agents), with the datastore profile
`runtime-2026-11-pg1712-zstd-openssl` (`hive-redis` 8.2.10-3) and the Hive Registry 1.6.0 (image
2.0.14). The ingress image is that of 3.14.3. Every upgrade to 3.15.0 needs `--allow-migrations` (Oathweave's and
HiveSkills' data formats, and the Cindertrace and Embermend schema migrations on full
installations), and no earlier release reads the migrated Oathweave store, so the way back is the
pre-upgrade backup. Read `UPGRADING.md`, "Suite 3.15.0", first: ChatterMost 0.10.0 starts
deleting old posts in channels that have a retention limit.

### Products

- **Oathweave 2.6.0** (from 2.3.3): five SQLite migrations, one of which drops the legacy
  encrypted password column. The suite declares the new format `oathweave-managed-format-2`, so the
  upgrade runs Oathweave's own `migrate` on the rehearsal copy and then on the stopped store.
  Group roles reach tokens; confidential clients authenticate on refresh; refresh stops at the
  session's hard expiry and a replayed refresh token revokes the session; TOTP codes are
  single-use; `preferred_username` and `name` need the `profile` scope; deactivating a user or
  signing out revokes their sessions and refresh tokens, published on a `session.revoked` event
  feed.
- **HiveSkills 1.11.1** (from 1.9.1): data format `hiveskills-managed-format-5` (two additive
  tables), applied by its `migrate` in one step; trusted-proxy sign-in throttling, per-route body
  limits and signed releases.
- **Emberpath 2.9.0** (from 2.6.0): no data format change. Anthropic streaming and tools,
  `POST /api/pull` needs `ollama:manage`, Oathweave sign-in answers `MFA_REQUIRED`, idle provider
  timeouts, upstream header allowlist, circuit breakers, and HTTPS-only Oathweave token URLs off
  loopback.
- **HiveMem 1.12.0** (from 1.9.1): no data format change. `Idempotency-Key` on POST routes, the
  `events.v1` feed, a search rate limit, clock tolerance for Oathweave tokens and `release` in
  `/v1/health` reporting the package version.
- **Cindertrace 0.10.0** (from 0.8.2): one additive migration (`source_poll_stats`), run by its
  signed initialization; per-client sign-in throttling behind a trusted proxy, optional TOTP and
  the `audit.v1` export.
- **Embermend 0.6.1** (from 0.3.4): one additive migration (`list_paging`); work stops when its
  operator's grant is removed or narrowed. The default grants mode is unchanged.
- **ChatterMost 0.10.0** (from 0.7.2): channel retention limits are enforced (system admins only),
  deleted attachments and old orphan uploads are removed, scrypt password hashing, newest-first post
  order. No database migration.
- **Ardent Project Studio 0.7.0** (from 0.5.1): project membership and purge; migrations 11 and 12
  run on its first start.
- **HiveXUI 0.13.0**, **Emberfold 0.5.0** and **Magnus 3.4.1**: see UPGRADING.

### Security

- **Cindertrace throttles sign-ins per client behind the ingress.** Cindertrace reads the client
  address from `X-Forwarded-For` only from `CINDERTRACE_TRUSTED_PROXIES` (default `loopback`), so
  behind the ingress every browser shared one sign-in and rate-limit bucket. When the ingress runs
  on Cindertrace's host and Cindertrace has no published endpoint, the controller sets
  `CINDERTRACE_TRUSTED_PROXIES=ingress`, which Cindertrace resolves to the ingress container alone.
- **The release withdraws 3.2.1 and 3.12.8** (tagged, never published; the launcher refuses them)
  and warns about 3.14.0 and 3.14.1 (their Magnus fails agent-definition installs).
- The repository privacy checks (`scripts/check-private-data.sh` and `scripts/scan-secrets.sh`) now report a finding as `path:line: rule` and never print the matching text or the line around it, so a failing check cannot copy a private term or a credential into a public CI log. A path that itself contains a private term is shown as `(path redacted)`. Exit codes are unchanged, and `scripts/privacy-output.test.sh` (run in CI) plants fake values and checks they stay out of the output. Repository tooling only; nothing to do when upgrading.
- The ingress sets `Strict-Transport-Security`, `X-Content-Type-Options: nosniff` and
  `Referrer-Policy` on every console-origin response that has none of its own, so product APIs no
  longer depend on each product for them, and limits request bodies to the static console to 16 KB
  (413 beyond). The Caddyfile is a controller runtime file: installations get this with the next
  release's upgrade. See [response security headers](deployment/README.md#response-security-headers).
- Every third-party GitHub Action is pinned by commit SHA (with its version in a comment),
  including the image-publishing and release jobs that hold `packages: write`, `id-token: write`
  or `contents: write`. Dependabot's github-actions group keeps the pins current, and new
  Dependabot `docker` updates cover the digest-pinned Dockerfile bases (ingress, Node.js runtime
  and Hive Registry builder).
- A daily *Published image re-scan* workflow scans every image the newest published release pins
  with a fresh Trivy database and opens or updates an issue on HIGH/CRITICAL findings. The two
  Qdrant Trivy exceptions now expire on 2027-03-01, so they are re-reviewed.
- The release-publish job refuses a tag whose commit is not on `main` and a release whose
  `CHANGELOG.md` section is empty, and leaves out the `chattermost-migrator` row for a release
  without ChatterMost instead of printing `null`.
- `hive-redis` 8.2.10-3 installs OpenSSL 3.5.9-r2 (`libssl3`, `libcrypto3`), which fixes
  CVE-2026-124709 in 3.5.9-r0. The new datastore profile `runtime-2026-11-pg1712-zstd-openssl`
  selects it with the PostgreSQL and Qdrant images of `runtime-2026-11-pg1712-zstd`, which remains
  selectable up to 3.14.3. Redis and its data formats are unchanged.
- The Docker (`install-prerequisites.sh`) and NodeSource (Magnus host agent) apt signing keys must
  now be exactly one primary key with the pinned fingerprint. The check accepted a downloaded file
  when any fingerprint in it matched, then installed the whole file as the repository's
  `Signed-By` keyring, so an extra key in the file would have been trusted for packages installed
  as root. Existing keyrings are not changed; a refused download leaves nothing behind.
- Publisher key rotation works. The release launcher refused every release whose
  `trust/publisher.pub` differed from its own checkout's, so after a rotation neither a rollback
  from a new checkout nor a newer release from an old checkout could launch. A rotated key now
  ships with a statement in `trust/rotations/` signed by the key it retires. The launcher follows
  these statements forward to a newer key, and trusts a retired key only through its own
  checkout's history and only for releases before the retirement. `scripts/release/publisher-key-rotation.sh`
  creates (offline) and checks the statements. No operator action is needed: the key has not
  been rotated.

### Added

- Hive Registry 1.6.0 (image `hive-registry` 2.0.14) carries the Registry changes listed below to
  installations: the `audit.v1` capability (browser contract version 5), the case-insensitive
  `Bearer` scheme, the Node.js 26.13.1 build and `@hivemagnus/hive-common` 0.7.x.

- Diagnostics for monitoring and issue reports. `status --json` and `doctor --json` print one
  JSON document each; `doctor --json` reports every check, with `ok` false and exit status 1
  when one failed, instead of stopping at the first. `logs COMPONENT [--since D] [--tail N|all]`
  prints one component's container log from its host. `support-bundle` writes an owner-only
  archive with the status and doctor reports, each host's transaction and receipt phases,
  `compose ps` and log tails, with credentials, tokens and private keys redacted. See
  [diagnostics](deployment/README.md#diagnostics). Plain `status` and `doctor` are unchanged.
- Daily backups and off-host copies. With `"retention": {"backup": {"keep": 7}}` the daily prune
  first takes an online backup (`backups/scheduled-*`), and retention keeps the newest `keep`
  scheduled backups. `backups export ARCHIVE --to DIRECTORY|USER@HOST:/PATH [--encrypt
  AGE_RECIPIENT]` copies a verified backup of every host into an owner-only directory with a
  SHA-256 manifest; `backups import --from DIRECTORY [--identity FILE]` checks every file and
  member before it puts the backup back on every host. See
  [off-host copies](deployment/BACKUPS.md#off-host-copies).
- Backup pruning on installations with several hosts. `backups prune --apply` now removes old
  backup and rehearsal pairs there in three steps, each under every host's lock: every host sets
  aside the pairs it still finds removable, every host records the decision, then every host
  removes them. A pair goes only when every host holding it set it aside; otherwise everything
  is put back. An interrupted prune is finished (after a recorded decision) or put back by the
  next one, so a restore point is never left half-removed, and a host with an unfinished prune
  refuses another. `retention.auto` and the daily prune do this only with the new
  `"retention": {"multiHost": true}`; automatic pruning stays off on existing multi-host
  installations. See [pruning on several hosts](deployment/BACKUPS.md#pruning-on-several-hosts)
  and UPGRADING.
- Hive Registry catalog capabilities for newer product pins: HiveMem 1.11.0 and later advertise
  its HiveEvent v1 feed (`events.v1`, `/api/hivemem/hive/events`), and Cindertrace 0.10.0 and
  later its own audit export as HiveAuditRecord v1 (`audit.v1`, `/api/cindertrace/audit/export`).
  `audit.v1` is new in the Registry's browser contract. Older pins advertise neither.
- `uninstall [--purge]` and `remove PRODUCT`. `uninstall` removes every host's containers, the
  installer's Magnus host agent, the daily prune crontab line, the console certificate renewal
  service that renews this installation and the `hive` command record, and keeps data,
  configuration and backups; `--purge` also deletes them, only after the installation name is
  typed (`--yes` never does). `remove cindertrace-collector` backs up, stops the collector, takes
  it out of the installation file and applies that as an upgrade; its data stays. See
  [uninstalling](deployment/README.md#uninstalling).
- `hive.sh add chattermost` adds ChatterMost and its private PostgreSQL to a running installation,
  configured as fresh setup does, with the same backup, journal, upgrade and console-client steps as
  `add cindertrace`. A migrated installation names the operator's email in the new optional
  `nativeMigration.adminAccount.email`. See
  [adding ChatterMost](deployment/FULL.md#adding-chattermost).
- A real-image upgrade round trip in CI. `scripts/suite/release-upgrade-roundtrip.sh` installs a
  signed release with its own tagged controller (core or full profile), upgrades it with the next
  release's controller and `--allow-migrations`, runs `post-upgrade` and `doctor`, and rolls back.
  The *Suite release* workflow runs it after publishing a release, from the release before it
  (`scripts/release/upgrade-pair.sh` chooses the pair); the *Release upgrade round trip* workflow
  also runs weekly and on pull requests that change it for the two newest releases, and by hand
  for any pair.
- HiveSkills 1.10.0 and later and Emberpath trust the ingress's `X-Forwarded-For` when they run on
  its host without a published port (`HIVE_SKILLS_TRUSTED_PROXIES`, `EMBERPATH_TRUSTED_PROXIES`:
  the pinned suite network or Docker's private ranges), so their sign-in throttles see the client,
  as ChatterMost and Oathweave already do. Fresh installations write `IAM_PUBLIC_URL` (Oathweave's
  own HTTPS endpoint) to `oathweave.env` for native OIDC discovery; existing installations add it
  as UPGRADING describes. Older images ignore both.

### Fixed

- The upgrade round trip (`release-upgrade-roundtrip.sh`) skips its rollback step when the older
  release cannot read a storage format of the newer one, as its description said; it ran the
  rollback anyway, which the host refuses, so every round trip into 3.15.0 would have failed.
  `scripts/release/rollback-crossing.sh` decides.
- A product's own storage migration runs with the private datastores it requires started, in the
  rehearsal and on the live store, and stopped again afterwards. Oathweave 2.5.0 and later reach
  their Redis from `migrate`, which failed with the datastores stopped, so the first upgrade with an
  Oathweave format transition held at the rehearsal.
- `uninstall --purge` deletes an installation directory that setup created with sudo. When every
  file in it belonged to the operator, the purge ran without root, emptied the directory and then
  failed to remove it from its root-owned parent; repeating the command then stopped at the empty
  directory. The purge now uses root when the parent is not writable, and a repeated purge finishes
  an emptied directory.

- `console-clients add` marks the suite's own HiveXUI browser clients first-party when an existing
  one is not (a public `hivexui-*` client with this console's callback), so Oathweave asks no
  consent at sign-in; nothing else about them, and no other client, changes. Clients it creates
  are first-party, as before. See UPGRADING.
- Container resource limits. Every container now runs with `pids_limit: 4096` by default, and
  the installation file's new `containerLimits` sets `memory`, `cpus` and `pids` for every
  container (`"*"`) or per component, over the signed manifest. The manifest contract accepts
  `pids_limit` and checks the types of `mem_limit`, `cpus` and `pids_limit`. No memory ceiling is
  set by default. See [container resource limits](deployment/README.md#container-resource-limits).
  Upgrade note: the first upgrade with this controller recreates every container to add the
  process limit; data is kept.
- Guided setup checks each answer where it is asked: the installation name, directory, SSH
  target, architecture, console origin, profile, bind address, port, configuration mode,
  operator username and email. A typo is explained and the question is asked again, instead of
  being found by the final validation after about 20 questions and discarding every answer. End
  of input (Ctrl-D or a closed terminal) at any question now stops with a message naming that
  question, instead of exiting silently.
- `examples/installation.schema.json` matches what the controller accepts again. It lacked
  `external`, `nativeMigration`, `console.nativeListeners`, `console.edgeSubnet`,
  `hosts.*.sudoPasswordFile` and `bootstrap.magnusGateway`, so configurations that guided setup
  itself writes failed the published schema. `interactive.test.py` now validates every
  configuration guided setup writes against the schema, and `installation-schema.test.mjs`
  checks hand-written shapes against both the schema and `hive_validate`.
- Hive Registry accepts the `Authorization` scheme in any letter case (`bearer ...`), as
  RFC 9110 requires; a standards-compliant client no longer gets `invalid_credential`.
- The ingress round trip waits for the console upstream before its first assertion, instead of
  failing intermittently with "Service unavailable" while the HiveXUI container starts.
- A stable `hive` command. Every successful install, upgrade, rollback and adopt records the
  controller that ran it in `~/.local/state/hive/ID/controller.json`, and
  `hive.sh entry-point install` installs `~/.local/bin/hive`, which runs that controller (after
  checking its source digest) with the arguments it was given. Operators no longer need to `cd`
  into the release checkout for lifecycle commands. An installation records its controller from
  its next upgrade with this release on. See
  [the hive command](deployment/README.md#the-hive-command).

### Changed

- Dependabot now opens one grouped weekly pull request (group `hivemagnus`) for `@hivemagnus/*` package updates, so suite package bumps arrive together. Repository configuration only; nothing to do when upgrading. The existing Hive Registry npm updates keep their minor-and-patch group for everything else.
- Hive Registry accepts `@hivemagnus/hive-common` 0.7.x (`^0.7.0`). The Registry uses only its
  Oathweave token verifier; 0.7.0's 15-second `createCaFetch` deadline applies to its key-set
  fetches, which are short. It reaches installations with the next Hive Registry image version.
- Hive Registry builds on Node.js 26.13.1, the major of its `hive-node-runtime` 26.13.1 runtime
  image, and accepts `@hivemagnus/hive-common` 0.6.x (`^0.6.1`; the `^0.5.1` range excluded every
  0.6 release). Both reach installations with the next Hive Registry image version.
- Hive Registry builds on Node.js 26.13.1, the major of its `hive-node-runtime` 26.13.1 runtime
  image, and accepts `@hivemagnus/hive-common` 0.6.x (`^0.6.1`; the `^0.5.1` range excluded every
  0.6 release). Both reach installations with the next Hive Registry image version.
- `npm run check:release-docs` also requires, for the newest release in `releases/`, non-empty
  notes under `## [X.Y.Z]` in `CHANGELOG.md` (the release workflow publishes them), a
  `## Suite X.Y.Z` section in `UPGRADING.md`, and the publisher key fingerprint in the README.
  A release commit adds all three.
- The README publishes the publisher key fingerprint, so it can be compared with a source other
  than the release notes, which the release workflow computes from the same tagged tree.
- `deployment/residual-risks.json` records known vulnerabilities that the image scanners cannot
  see, each bound to the upstream pin it was reviewed for; `scripts/release/check-residual-risks.sh`
  fails when that pin changes. It tracks Qdrant 1.18.3's bundled Zstandard 1.5.x
  (CVE-2026-124851).
- `npm run test:suite` runs its controller tests with bounded parallelism (`HIVE_TEST_JOBS`,
  default 4) from `scripts/test-suite.json` and reports every failure in a closing summary,
  instead of stopping at the first one in a 51-step `&&` chain. Locally it takes about 4 minutes
  instead of about 16.
- The recovery CI job uses its small corpus for every prose-only pull request: Markdown at the
  root, under `docs/` and the deployment guides, not only `README.md` and `CONTRIBUTING.md`.
- The request `hive_host` sends to every host script is built by `scripts/suite/host-request.jq`,
  one field per line, instead of a 2 KB single-line jq program, and its arguments are listed one
  per line, so the security-relevant payload can be reviewed. The payload is byte-for-byte the
  same. `host-request.jq` is a new controller runtime file.
- Withdrawn releases. A release's inputs may list earlier releases as `withdrawn` (`refuse` or
  `warn`, with a reason and an optional replacement); the signed manifest carries the cumulative
  list, and the launcher refuses or warns before `plan`, `install`, `init` or `upgrade` of a
  listed release with `--release`. `HIVE_ALLOW_WITHDRAWN_RELEASE=X.Y.Z` overrides a refusal for a
  recovery. No release is withdrawn yet; see docs/RELEASING.md, "Withdrawing a release".

### Documentation

- QUICKSTART section 8 shows which upgrades need `--allow-migrations` as one table generated from
  `deployment/upgrade-matrix.json` (`scripts/release/upgrade-matrix.mjs`), instead of a paragraph
  per release. `check:release-docs` fails when the table is stale or the newest release has no
  row; a release commit adds its row.
- README, UPGRADING and QUICKSTART now agree on when `--allow-migrations` is needed, including
  every installation moving to 3.14.0 or later and a suite-managed Magnus moving to 3.14.2 or
  later; QUICKSTART §8 covers 3.14.1 to 3.14.3. UPGRADING's generic sections name suite versions
  instead of component versions, and say that no release enables suite audit collection yet.
- RELEASING step 1 points at the newest profile in `DATASTORE_PROFILES` instead of naming one that
  is no longer allowed.

## [3.14.3] - 2026-11-25

### Security

- Pins Magnus 3.3.6 for the server, fleet gateway and host agent. The host agent ships
  `fast-xml-parser` 5.12.1 and `fast-xml-builder` 1.3.2, which fix the upstream denial-of-service
  advisories [GHSA-7cfw-w2rf-f3jc](https://github.com/NaturalIntelligence/fast-xml-parser/security/advisories/GHSA-7cfw-w2rf-f3jc)
  and [GHSA-g62r-xqpr-7fwx](https://github.com/NaturalIntelligence/fast-xml-parser/security/advisories/GHSA-g62r-xqpr-7fwx).

## [3.14.2] - 2026-11-24

Product update: Magnus 3.3.5 (server, fleet gateway and host agent; Ardent 3.2.1 for the agents).
Everything else is as in 3.14.1. A suite-managed Magnus applies one fast, additive migration
(`--allow-migrations`); the controller is unchanged. See `UPGRADING.md`, "Suite 3.14.2".

### Changed

- Pins Magnus 3.3.5.
  - **Magnus 3.3.4:** portable agent-definition installs work. Magnus 3.3.0-3.3.3 recorded a
    definition install as an operation kind its database refused, so every
    `POST /api/v1/ardent/agent-definitions/install` failed with 500 after its preflight passed,
    before anything was created on the node. Migration
    `20261124190000_ardent_agent_operation_definition_kind` widens the check; existing rows already
    satisfy it.
  - **Magnus 3.3.5:** the host agent and New Agent stage Ardent 3.2.1, whose only change is
    `@hivemagnus/ardent-client`: `viaMagnus` takes `apiBase`, so a client reaches Magnus through a
    console at `https://<console>/api/magnus`. The Ardent runtime is unchanged.

### Fixed

- `deployment/FULL.md` ("Agent dependencies") no longer says the suite leaves Emberpath's address
  unset; since 3.14.1 a fresh installation's Magnus gets `MAGNUS_ARDENT_EMBERPATH_URL`.

## [3.14.1] - 2026-11-24

Product, datastore and controller update: Magnus 3.3.3 (server, fleet gateway and host agent),
HiveSkills 1.9.1, Cindertrace 0.8.2 and the `runtime-2026-11-pg1712-zstd` datastore profile
(`hive-postgres` 17.12-3 and 18.7-3); everything else is as in 3.14.0. No data migration. See
`UPGRADING.md`, "Suite 3.14.1".

### Changed

- Pins Magnus 3.3.3, HiveSkills 1.9.1 and Cindertrace 0.8.2, and selects the datastore profile
  `runtime-2026-11-pg1712-zstd`.
  - **Magnus 3.3.3:** the agent dependency report checks Emberpath at its model API, so a console
    whose root health belongs to another service no longer makes Emberpath look usable; an Ardent task
    stream treats an empty `Last-Event-ID` as no cursor (the console's ingress always forwards the
    header), so a stream opened through the console no longer fails with 400; and the host agent's
    native snapshot knows the Ardent 3.2.0 tables, so a native backup or upgrade of an installation
    whose host agent owns an Ardent 3.2.0 profile (guided Ardent setup creates one) resumes the profile
    instead of holding the suite.
  - **HiveSkills 1.9.1:** its health responses list `skills.pinned-release.v1`.

### Security

- **Zstandard 1.6.0 (CVE-2026-124851) in the PostgreSQL and Cindertrace images.** The 3.14.0 images
  carried `libzstd1` 1.5.7. `hive-postgres` 17.12-3 and 18.7-3 (profile `runtime-2026-11-pg1712-zstd`)
  and Cindertrace 0.8.2 carry 1.6.0-r0. A library patch: same PostgreSQL majors, runtime and collation
  receipt, so the upgrade has no storage transition. Qdrant 1.18.3 still bundles Zstandard 1.5.x in its
  binary; no Qdrant release ships 1.6.0 yet, and Qdrant is reached only by HiveMem on the private
  network.

### Fixed

- **A fresh installation's Magnus can deploy agents with an Emberpath model alias.** Setup now writes
  `MAGNUS_ARDENT_EMBERPATH_URL=<console origin>/v1`, the model route agents reach from their hosts;
  before, New Agent and definition installs refused an Emberpath alias and the dependency report listed
  Emberpath as missing. Existing installations add the line by hand (see `UPGRADING.md`).
- **Installing prerequisites, Node.js for the Magnus agent and full-node packages waits for apt.** On a
  freshly booted machine, unattended upgrades can hold apt's lock for minutes; guided setup then failed
  at "Node.js could not be installed". Every apt call now waits up to 10 minutes for another package
  manager to finish (installs through `DPkg::Lock::Timeout`, `apt-get update` by retrying while the
  lists lock is held) and says that it is waiting. Other apt failures are reported at once.

## [3.14.0] - 2026-11-24

Product highlights: execution recovery (interrupted Ardent tasks resume, or wait for a decision),
execution ancestry and lineage across Studio, Magnus, Ardent and Emberpath, artifact transfer v2
(resumable, digest-verified downloads with renditions), parallel tool scheduling, one retry policy
with backoff, chat catch-up after an outage, portable agent definitions, agent dependency
discovery, branch-and-join workflows in Studio, and the HiveXUI lineage, recovery and delivery
views. See `UPGRADING.md`, "Suite 3.14.0".

### Changed

- Pins Magnus 3.3.0 (server, fleet gateway and host agent; Ardent 3.2.0 for the agents),
  Ardent Project Studio 0.5.1, Emberpath 2.6.0, HiveSkills 1.9.0, HiveXUI 0.12.0, Oathweave
  2.3.3 and the Hive Registry 1.5.0 (image 2.0.13). HiveMem, Cindertrace, ChatterMost, Emberfold,
  Embermend, the ingress image and the datastore and storage recovery profiles are as in 3.13.5.
  - **Ardent 3.2.0 (through Magnus 3.3.0):** interrupted tasks resume after a restart by default
    (`execution.recovery.enabled: false` restores the earlier behaviour); execution context and
    lineage for every task; artifact transfer v2 with `Range`/`If-Range` and renditions;
    independent read tool calls run in parallel; llama.cpp, A2A and channel retries share one
    policy; Mattermost and ChatterMost channels catch up on posts missed during an outage.
  - **Magnus 3.3.0:** portable agent definitions (`hive-agent-definition/1`: export, preflight,
    install), the agent dependency report (`GET /api/v1/ardent/dependencies`), the Ardent 3.2.0
    recovery, lineage and artifact routes, and pinned HiveSkills releases. New optional settings
    `MAGNUS_HIVE_REGISTRY_URL` and `MAGNUS_HIVE_REGISTRY_TOKEN_FILE`; the suite does not set them.
  - **Ardent Project Studio 0.5.1:** branch-and-join workflows, task recovery decisions, lineage,
    resumable artifact imports with renditions, and agent definitions from templates. Its
    migrations 7 to 10 run on first start and are one-way. 0.5.1 retries a turn Magnus refuses
    while another command runs on the same node, so parallel workflow branches no longer fail.
  - **Oathweave 2.3.3:** a fresh full installation starts again. Since 3.13.0 the first-start
    bootstrap included the Hive Registry inventory client, whose audience Oathweave 2.3.2 did not
    accept, so a fresh installation stopped when Oathweave first started. Existing installations
    never re-read that file and were not affected.
  - **Emberpath 2.6.0:** traces record the caller's execution context and every upstream attempt;
    retries back off with jitter and honour `Retry-After` within a request deadline. Its router
    data format moves to `managed-format-3`.
  - **HiveSkills 1.9.0:** exact pinned releases for enrolled targets (`skills.pinned-release.v1`);
    archives are checked against their digest before they are served. No storage change.
  - **HiveXUI 0.12.0:** Studio recovery chips and decisions, the lineage drawer, the workflows
    drawer, resumable verified downloads with previews and provenance in Deliverable Review, an
    Executions tab in Agent 360, and the agent dependency report on the Magnus Ardent overview.
- **Emberpath storage transition.** Emberpath 2.6.0's `emberpath-managed-format-3` adds six
  nullable `Trace` columns and two indexes. The release declares the transition from
  `emberpath-managed-format-2` with Emberpath's own `migrate`, so the upgrade needs
  `--allow-migrations`; fresh installs create the new format directly. An installation still on
  `emberpath-v1` (a release before 3.4.0) upgrades to a 3.4.0 to 3.13.5 release first.
- **Studio names itself by the installation.** The Ardent Project Studio of a fresh installation
  gets `ARDENT_STUDIO_INSTANCE_ID` set to the installation ID, so its execution references read
  `hx1:studio:<installation>:…`. An existing Studio keeps `local` unless you set it. (The 3.14.0
  notes as tagged also named `hive.sh add ardentstudio`; `hive.sh add` does not add Studio.)

### Added

- **Ingress routes for Magnus 3.3.0.** The browser allowlist adds `GET /api/v1/ardent/dependencies`
  and `POST /api/v1/ardent/agent-definitions/validate` and `/install`, the new browser rows of
  Magnus's console API; the profile definition and artifact `content` reads were already covered.
  `Range` and `If-Range` reach Magnus only when the browser sends them, so a resumed artifact
  download continues where it stopped.
- **Service capabilities in the Hive Registry (Registry 1.5.0, image 2.0.13).** The suite catalog
  declares per product the capabilities it offers other products, each with the first version
  offering it: Emberpath `emberpath.execution-trace.v1` and `retry-signal.v1` (2.6.0), HiveMem
  `memory.v1` (1.9.1), HiveSkills `skills.pinned-release.v1` (1.9.0) and Magnus
  `ardent.recovery.v1`, `ardent.lineage.v1` and `artifact-transfer.v2` (3.3.0). `hive.sh` records
  them with each product's connection, and `GET /v1/products/{id}/connection` serves them with a
  credential as `serviceCapabilities` beside `internalEndpoints`: those the recorded version
  offers, or, when the registry cannot tell the version (an external Magnus), every one with its
  `since` for the reader to compare. An entry is `confirmed: true` only once the product is
  recorded as running that version, after the install, upgrade, rollback or adoption completed;
  while it is still `activating`, including a failed or held activation, its entries are
  `confirmed: false`, so a caller never relies on a capability the running service may not have
  yet. `?capability=NAME` narrows a connection to one entry (`404 capability_not_offered`
  otherwise) and `GET /v1/products?capability=NAME` lists the products offering it, confirmed or
  not. The public views and the browser contract are unchanged, and the browser
  `capabilities` stay as they are. See `docs/hive-registry-api.md`, "Service capabilities".
- **Agent dependencies in `doctor` and `ardent status`.** Both list the agent dependencies Magnus
  resolved for Ardent (`GET /api/v1/ardent/dependencies`): each one's name, status, source and,
  when it is not usable, the reason. They read Magnus the way the Ardent installation check does,
  on its host with its API secret, or an external Magnus through Studio's service identity. A
  Magnus before 3.3.0 prints `Magnus is too old to report agent dependencies (needs 3.3.0)`; a
  Magnus that does not answer is a warning. Neither fails `doctor`. `ardent status` also adds the
  report to its JSON as `dependencies`. See `deployment/FULL.md`, "Agent dependencies".

### Fixed

- **Guided Ardent setup no longer stops right after installing the Ardent package.** On a fresh
  host, setup installs the staged package and then creates the profile at once, while Magnus is
  still releasing the install command's node owner, so the create was refused before any request
  was sent and the retained receipt then blocked every rerun ("do not create it again"). Setup now
  waits up to 60 seconds for reserved or running owners to settle; an unknown owner is held work
  and still refuses at once. A create refused before any request was sent now drops the receipt
  and says so, so `./hive.sh ardent setup` can simply run again. An ambiguous refusal, where a
  request may have reached Magnus, still keeps the receipt and repeats nothing.

## [3.13.5] - 2026-11-21

### Changed

- Pins the products, datastore profile and storage recovery profile of 3.13.4; only the
  controller changes. See `UPGRADING.md`, "Suite 3.13.5".

### Fixed

- **The Magnus agent checklist item stays pending after the agent is updated by hand.**
  `./hive.sh magnus-agent install` on the Magnus host now records `magnus-agent-enrolled` as done
  once the release's pinned agent runs there and Magnus has accepted its heartbeat, as
  `post-upgrade` and guided setup already did. An agent on a fleet host never settles it. When an
  unattended `post-upgrade` or `magnus-agent install` stops at the agent confirmation, the message
  now says that unattended use needs `--yes`; an agent update still never runs without it.

## [3.13.4] - 2026-11-21

### Changed

- Pins the Hive Registry 1.4.2 (image 2.0.12); otherwise 3.13.3 (Magnus 3.2.1, the same other
  products, profiles and controller). See `UPGRADING.md`, "Suite 3.13.4".

### Fixed

- Hive Registry 1.4.2 (image 2.0.12): the startup line reports the port the server is bound
  to, not the configured value read from the environment, so no environment-derived value is
  logged as is. It still carries only the port, `readOnly` and `inventorySignIn`.

## [3.13.3] - 2026-11-21

### Changed

- Pins Magnus 3.2.1 (server, fleet gateway and host agent; production-only package
  shrinkwraps, no settings or migrations). Every other product, the datastore profile, the
  storage recovery profile and the controller are as in 3.13.2. See `UPGRADING.md`,
  "Suite 3.13.3".

## [3.13.2] - 2026-11-21

### Changed

- Pins the same products, datastore profile and storage recovery profile as 3.13.1; only the
  controller changes. See `UPGRADING.md`, "Suite 3.13.2".

### Fixed

- **`post-upgrade` leaves the browser-clients checklist item pending when nothing is missing.**
  `hive.sh console-clients add` now reads Oathweave before it asks for confirmation. When every
  wanted client exists and `SUITE_ADMIN` already has their permissions, it reports "Nothing to
  add", changes nothing and records `oathweave-console-clients` as done, with or without `--yes`.
  Previously, an unattended `post-upgrade` was cancelled at the confirmation, so the item stayed
  pending after every upgrade until it was settled by hand. When something is missing, the
  command names it before the confirmation, and a client that conflicts is refused before it.

## [3.13.1] - 2026-11-20

### Changed

- Pins the same products, datastore profile and storage recovery profile as 3.13.0; only the
  controller changes. See `UPGRADING.md`, "Suite 3.13.1".

### Fixed

- **Rehearse, then upgrade under the same plan, is refused when the Caddyfile changes.** `hive.sh
  rehearse` followed by `upgrade` under the same plan no longer refuses the upgrade with
  "Deployment input artifacts changed for this plan" when the release changes the ingress
  Caddyfile. An upgrade or rollback installs the release Caddyfile before it stages, but a
  rehearsal leaves the live file alone. A rehearsal now pins the release Caddyfile in its place,
  and the copies kept beside it (`Caddyfile.previous`, `Caddyfile.pre-registry`) no longer count
  as deployment inputs. Upgrades and rollbacks still pin the live file, so an edit after staging
  is still refused.
- **A failed read-only check leaves the transaction open on migrated installations.** A failure in
  an upgrade's read-only checks (stage, compatibility, preflight, native preparation) now closes
  the transaction as aborted on an installation that moved from native services earlier.
  Previously, any configuration with a `nativeMigration` record left it prepared, which refused
  every new plan with "A different transaction requires recovery". Only `migrate-native prepare`
  keeps its own staging and recovery.

## [3.13.0] - 2026-11-20

### Changed

- Pins Magnus 3.2.0 (the server, the fleet gateway and the host agent package). Its server and
  console packages ship `npm-shrinkwrap.json`, so a native npm install gets the dependency graph
  the release images run, and `GET /api/v1/system/installation` lists any runtime dependency whose
  installed version differs from it. No migration, new setting or protocol change.
- Pins HiveXUI 0.11.0, which adds the Installed software view: the signed release's pins beside
  what each host reports it runs, and Magnus's installation report.
- Pins the Hive Registry 1.4.1 (image 2.0.11), below. Every other product pin, the datastore
  profile and the storage recovery profile are those of 3.12.9; the controller changes. See
  `UPGRADING.md`, "Suite 3.13.0".

### Added

- Hive Registry 1.4.1 (image 2.0.11) serves an inventory to administrators: `GET /v1/inventory`
  puts each product's signed release pin (version and image digest) beside what each host reports
  it runs (the configured and local image, whether they match, state and health), for HiveXUI's
  Installed software view. It accepts an Oathweave token for the new `hive-registry` audience with
  `registry:inventory`, besides the shared credentials; every other route still refuses such a
  token. The browser contract (version 4) adds the `inventory.v1` capability, and the inventory
  has its own contract, `inventory-contract.ts`. No storage format change.
- `hive.sh status`, `doctor` and completed lifecycle commands record what the hosts run in a
  registry that serves the inventory (`PUT /v1/observations`), best effort.
- The HiveXUI browser client `hivexui-registry`: created by fresh setup and `migrate-native`, and by
  `console-clients add` on an existing installation once its policy is in Oathweave (skipped and
  named otherwise). Every registry provisioning writes `identity.json` and `authority.pem` beside
  the registry credentials. See `deployment/FULL.md`, "Hive Registry inventory".

### Fixed

- Hive Registry 1.4.0 (image 2.0.10) was published but no release pins it: its credential guard
  refused every recorded observation, because a host's activation receipt carries the manifest's
  SHA-256 as `digest`, which looked like an opaque token. 1.4.1 exempts it like `manifestDigest`.
- `console-clients add` on an installation that grants the Magnus web terminal stopped before
  creating any client. It now leaves only `hivexui-magnus` to fresh setup and adds the others,
  the registry client among them, and `post-upgrade` runs it there too.
- The ingress forwards Magnus's `GET /api/v1/system/installation` (Magnus 3.2.0) to the browser,
  so HiveXUI's Installed software view can show the Magnus installation report.

## [3.12.9] - 2026-11-20

### Security

- Pins Oathweave 2.3.2, Emberpath 2.5.4, Embermend 0.3.4, Magnus 3.1.5 (the server, the fleet
  gateway and the host agent package) and ChatterMost 0.7.2 (application and migrator). Each
  forces the npm package `effect` to 3.22.1, which fixes CVE-2026-121707 (cubic regular-expression
  backtracking in `Schema.TemplateLiteral`). In these images `effect` is loaded only by the Prisma
  command-line tool's configuration loader, which runs migrations from files in the image, so no
  request reached it; the release image gate flags it nonetheless. No product has a migration.

### Changed

- Pins HiveXUI 0.10.3 (ChatterMost 0.7.1's browser conversation contract and encoded reaction
  removal), as the unpublished 3.12.8 did. Every other product pin, the datastore profile, the
  storage recovery profile and the controller are those of 3.12.7, so an upgrade from 3.12.7 needs
  no flag. See `UPGRADING.md`, "Suite 3.12.9".

## [3.12.8] - 2026-11-20

3.12.8 was tagged and signed but never published: the tagged release's image gate found
CVE-2026-121707 (published after the release was built) in five of its images. 3.12.9 carries its
changes and the fix.

### Security

- Pins Magnus 3.1.4 for the server, the fleet gateway and the host agent package. Its images and
  agent lockfile carry `ws` 8.23.0 (GHSA-37g9-w4hg-h9qr) and drop the vulnerable dev-only Vite
  build chain; its API, browser contract and schema are those of 3.1.3, with Ardent 3.1.4.
- Pins Embermend 0.3.3, which redacts private-key blocks in linear time instead of with a regex
  that was quadratic on many unmatched `-----BEGIN …PRIVATE KEY-----` markers. No migration.

### Changed

- Pins HiveXUI 0.10.3, which vendors ChatterMost 0.7.1's browser conversation contract: requests
  ChatterMost 0.7.1 refuses, such as reaction names with path, query or markup characters, stop in
  the browser, and reaction removal encodes every path segment. Every other product pin, the
  datastore profile, the storage recovery profile and the controller are those of 3.12.7, so an
  upgrade from 3.12.7 needs no flag. See `UPGRADING.md`, "Suite 3.12.8".

## [3.12.7] - 2026-11-19

### Fixed

- Oathweave receives the browser's address on installations without a pinned suite network.
  When `console.networkSubnet` is not set, the ingress runs on Oathweave's host and Oathweave
  publishes no port of its own, the controller sets Oathweave's `TRUSTED_PROXY_IPS` to the private
  ranges Docker assigns. Before, every browser shared the ingress's address for Oathweave's
  per-address sign-in limits (5 attempts in 15 minutes by default) and its audit records.
  Installations with a pinned network keep the list setup or `migrate-native` wrote. Every
  product pin stays that of 3.12.6.

## [3.12.6] - 2026-11-19

### Security

- Pins ChatterMost 0.7.1 (application and migrator), which hardens it for Internet exposure:
  validated reaction names, size limits on every member-writable field, per-address budgets for
  sign-up, password changes and WebSocket upgrades, and a stricter Content Security Policy. No
  database migration.

### Fixed

- ChatterMost now receives the browser's address. When the ingress runs on the same host and
  ChatterMost publishes no port of its own, the controller sets ChatterMost's `TRUSTED_PROXIES` to
  the pinned suite network (`console.networkSubnet`), or to the private ranges Docker assigns when
  none is pinned. Before, every console user shared the ingress's address for ChatterMost's
  per-address sign-in, sign-up and WebSocket limits.

## [3.12.5] - 2026-11-18

### Fixed

- Pins HiveXUI 0.10.2. The Fleet Submit test form sends a UUID so Ardent accepts the task
  and the profile can use its configured tools, including HiveMem.

### Security

- HiveXUI 0.10.2 requires nginx 1.30.7 or later to address the November nginx advisories.
- Hive ingress 2.0.7 rebuilds Caddy with Go 1.26.11, which fixes CVE-2026-97054.

## [3.12.4] - 2026-11-18

### Fixed

- `--release latest` retains the verified release checkout even when the launcher already has
  matching source. Guided installs can use that checkout for certificate renewal and backup pruning
  without tying either job to the launcher's branch.
- Guided local setup detects the host architecture, uses the certificate and terminal account it
  prepares, and accepts `tailscale` as the HTTPS bind address. An explicit port in the HTTPS origin
  becomes the listener default. The preparation helpers leave follow-up instructions to the wizard.
  Retrying a saved guided installation can offer Tailscale renewal.

This release uses the product and datastore image digests from 3.12.3.

## [3.12.3] - 2026-11-18

### Security

- Pins HiveMem 1.9.1 and HiveXUI 0.10.1, which move to `@hivemagnus/hive-common` 0.5.1: it fixes
  a polynomial regular-expression denial of service in the path handling of the unauthenticated
  health endpoints. Neither has a schema migration.

### Changed

- Pins the Hive Registry 1.3.2 (image 2.0.9). Every other product pin, the datastore profile and
  the storage recovery profile are those of 3.12.2. The controller changes. An upgrade from 3.12.2
  needs no flag; the first upgrade to 3.12.3 recreates every container (see below). See
  `UPGRADING.md`, "Suite 3.12.3".
- Every service the controller renders now has a bounded Docker log: `json-file`, rotated at
  10 MB, 3 files kept. This covers the products, datastores, ingress, HiveXUI, optional components
  such as `cindertrace-collector`, and rehearsal and restored-copy projects (including a restored
  Compose file from before this change). Before, Docker kept each container's whole log. The new
  installation-file setting `containerLogs` (`{"maxSize":"10m","maxFiles":3}`, both optional)
  changes the bounds; see `deployment/README.md`, "Container logs". The rendered Compose file
  changes, so the next upgrade recreates every container, including ones whose image is
  unchanged, and the log of each replaced container is removed with it. Adopting an existing
  Compose project ignores the log settings when it compares the project with the plan.
- Hive Registry 1.3.2 (image 2.0.9) no longer writes an access log line for a successful health or
  readiness probe (`GET /health/live` or `GET /health/ready` answered 200), which the container
  health check sends every few seconds. Failed probes and every other request are still logged.

## [3.12.2] - 2026-11-18

### Changed

- Pins Cindertrace 0.8.1 for Cindertrace and the `cindertrace-collector` component (one image).
  Its collector reads UniFi IPFIX/NetFlow v9 flows decoded by GoFlow2 (JSON lines in Loki) as
  `netflow` events, and `unifi_dns` activity for port 53, with counts scaled by the sampling rate;
  reads UniFi CEF lines on the Loki path; no longer drops later polls' five-minute flow and firewall
  summary rows as duplicates; and reports a watched source `degraded` when it has had no event for
  `SECURITY_FUSION_QUIET_AFTER_HOURS` hours (default 6; `SECURITY_FUSION_QUIET_SOURCES`, default
  `netflow`). Cindertrace 0.8.1 has no schema migration. Every other product pin, the datastore
  profile and the storage recovery profile are those of 3.12.1. The controller changes. An upgrade
  from 3.12.1 needs no flag. See `UPGRADING.md`, "Suite 3.12.2".
- The source settings of the collector the installation runs
  (`cindertrace-collector add ID --run`) may set `SECURITY_FUSION_QUIET_AFTER_HOURS` (0 to 720)
  and `SECURITY_FUSION_QUIET_SOURCES` (a comma-separated list of source names).
- `deployment/FULL.md`, "Events from a separate logging host": UniFi Network 11 no longer logs
  firewall hits as syslog; export NetFlow/IPFIX into a collector shipped to Loki and select both
  streams with `LOKI_QUERY`.

## [3.12.1] - 2026-11-17

### Changed

- The controller changes; every product pin, the datastore profile and the storage recovery profile
  are those of 3.12.0. An upgrade from 3.12.0 needs no flag. See `UPGRADING.md`, "Suite 3.12.1".

### Fixed

- The HiveMem identity relink also re-issues HiveMem's own static `HIVEMEM_ADMIN_TOKEN` when it
  was issued for the old ID (same role, scope and remaining lifetime). Before, an installation that
  completed the `hive-router` → `emberpath` rename kept an operator token HiveMem now refuses.
- A crash between moving a HiveMem identity relink file and pinning it is now finished by the
  ordinary retry of the upgrade. The deployment-input guards first complete (or refuse) this plan's
  journaled change, accepting only files that hold their journaled original or staged content and a
  result equal to the journaled digest. Tested through the host program's real `migrate` step.

## [3.12.0] - 2026-11-17

### Added

- `hive.sh add cindertrace` adds Cindertrace, with its private PostgreSQL and Redis, to an existing
  installation (set up fresh or moved with `migrate-native`) on its console host. It takes an
  online backup first, then reuses fresh setup's configuration: generated secrets, an internal
  certificate from the installation's authority, native browser sign-in with a local administrator
  (HiveXUI's Cindertrace recovery sign-in) and an explicit issuer/subject link from the operator's
  existing Oathweave account. It adds the `hivexui-cindertrace` browser policy to Oathweave, the
  Cindertrace routes to the ingress and Cindertrace to the console's `runtime.json`, adds the
  components to the installation file (keeping its previous copy), applies the change as an
  upgrade to the installed release (stopped backup, rehearsal on a restored copy, Cindertrace's
  schema migration claimed, applied and verified, Hive Registry record) and creates the console
  client in Oathweave. Every step is journaled beside the installation file and on the host;
  repeating the command continues an interrupted add. See `deployment/FULL.md`, "Adding a product
  to an existing installation".
- `cindertrace-collector add` accepts the `magnus_ui` source (Magnus UI audit read from Loki).
- Cindertrace's collector can run inside the installation as the optional component
  `cindertrace-collector` (the pinned Cindertrace image's `security-collector`), for sources outside
  the installation such as a logging host's Loki. `cindertrace-collector add ID --sources ... --run`
  writes its owner-only environment from the generated settings, its credential and the source
  settings in `ID.sources.env` beside the credential (source settings only), and
  `hive.sh add cindertrace-collector` starts it. Lifecycle commands stop, back up and recreate it
  like any other component; rehearsals never start it. Releases built from now on offer the
  component; no profile selects it. See `deployment/FULL.md`, "Events from a separate logging host".

### Changed

- Pins Cindertrace 0.8.0 (its standalone console is removed; HiveXUI, which the suite already
  used, is Cindertrace's only browser interface, and the API, collector and migration contract are
  unchanged), HiveXUI 0.10.0 (Cindertrace recovery sign-in with Cindertrace's own local accounts
  when Oathweave is unavailable), HiveMem 1.9.0 (`rename-agent`), Emberpath 2.5.3 (its memory
  principal is `emberpath`), and Magnus 3.1.3 for the server, the fleet gateway and the host agent
  package (Ardent 3.1.4; the retired receipt signing key is ignored). HiveXUI 0.10.0's Magnus
  browser contract is byte-identical to Magnus 3.1.3's. The datastore profile and the storage
  recovery profile are those of 3.11.2. The controller changes. An upgrade needs
  `--allow-migrations` where HiveMem has data owned by `hive-router` (installations migrated from
  the native Hive Router); elsewhere it needs no flag. See `UPGRADING.md`, "Suite 3.12.0".
- `console-clients add` (and `post-upgrade`) also creates the `hivexui-cindertrace` browser client
  when the installation has Cindertrace.
- From HiveMem 1.9.0, the release manifest gives HiveMem a signed initialization that moves HiveMem
  data owned by `hive-router` (Emberpath's principal on installations migrated from the native
  Hive Router) to `emberpath`, with HiveMem's `rename-agent`. An upgrade verifies it read-only
  first, needs `--allow-migrations` only where `hive-router` exists, rehearses it on the restored
  backup and runs it once on the stopped live store. Before any service starts, the memory
  credential follows: HiveMem's service links, Emberpath's credential record and a still-valid
  static fallback token are moved to `emberpath`, and the rename is recorded so a later credential
  step never links the old principal. See `UPGRADING.md`.

### Fixed

- `deployment/REHEARSALS.md` no longer describes the retired standalone Cindertrace console's
  Oathweave configuration; it describes HiveXUI's Oathweave and recovery sign-in for Cindertrace.
- The HiveMem identity relink after the `hive-router` → `emberpath` rename (#156) no longer traps a
  retry. Its changes to `hivemem.env` and `emberpath.env` are staged beside them until the static
  token has been re-issued, then journaled with the expected pinned-input digest, moved into place
  and pinned. A failed token issuance leaves no pinned input changed; a crash between the move and
  the pin is finished by the next run. Any other edit is still refused.

## [3.11.2] - 2026-11-17

### Changed

- Pins Oathweave 2.3.1 (its SDK's default issuer now matches the server default; the server is
  unchanged), HiveMem 1.8.1 (deployment script and documentation fixes), Emberpath 2.5.2 (removes
  the expired static security-export credential), Magnus 3.1.2 for the server, the fleet gateway
  and the host agent package (help text and environment schema fixes), and Ardent Project Studio
  0.4.3 (Magnus contracts 3.1.2, no behaviour change). HiveXUI stays at 0.9.2. The datastore
  profile and the storage recovery profile are unchanged, and no storage format changes, so an
  upgrade from 3.11.1 needs no flag. The controller changes with the help text fix below. See
  `UPGRADING.md`, "Suite 3.11.2: product maintenance releases".

### Fixed

- `hive.sh --help` now says `--release latest` also works for `admin-access` (and names install and
  init for guided setup), matching the launcher. A launcher test keeps the two in step.

## [3.11.1] - 2026-11-17

### Security

- Pins Cindertrace 0.7.2, which updates its standalone console to Next.js 16.4.6 for
  GHSA-mfr8-8qww-v76h. The console is part of the Cindertrace runtime image. Cindertrace 0.7.2 has
  no database migration. Every other product pin, the datastore profile, the storage recovery
  profile and the controller are unchanged from 3.11.0, and no storage format changes, so an
  upgrade from 3.11.0 needs no flag. See `UPGRADING.md`, "Suite 3.11.1: Cindertrace 0.7.2".

## [3.11.0] - 2026-11-16

### Added

- Guided `hive.sh admin-access setup` selects an existing administrator and uses sudo to provision
  distinct identities across installed products, maintain their reviewed grants and verify service
  restarts. Durable receipts, safe continuation and exact native account ownership checks preserve
  existing accounts and prevent duplicate or conflicting grants. The setup checklist links the flow.

### Changed

- Pins HiveMem 1.8.0 and ChatterMost 0.7.0, including its matching migrator. Their product-owned
  administrator provisioning APIs create separate native accounts through the running services
  and retain durable receipts without issuing credentials or adopting existing identities. All
  other product pins, datastore and storage recovery profiles, and storage formats stay unchanged
  from 3.10.0; upgrading from 3.10.0 needs no migration flag.
- Administrator setup documentation now guides account selection, sudo approval and product
  access configuration. The command adds the Suite Administrator role and maintains the reviewed
  product links and scoped grants; users do not edit identity files. Identity setup and product
  authorization remain separate checklist items, both settled after successful guided setup.

### Fixed

- Administrator provisioning credentials stay out of process arguments while product access is
  prepared, including retries that reuse retained credentials.

## [3.10.0] - 2026-11-16

### Changed

- Includes the Ardent setup controller with a new signed source digest. Every product pin,
  datastore profile, storage recovery profile and storage format stays unchanged from 3.9.8;
  upgrading from 3.9.8 needs no migration flag.

### Added

- `hive.sh ardent setup` installs the Ardent package staged by the signed Magnus host agent and
  creates its default `assistant` profile through Magnus's durable New Agent workflow. Guided local
  setup offers it after full-node enrollment. It asks for an OpenAI-compatible model endpoint and
  model, configures HiveMem, starts the profile and tests real inference. `--profile` selects a
  different new profile; `ardent status`, `check` and explicit `resume OPERATION_ID` keep deployment
  progress reviewable. Protected operation receipts prevent duplicate creation after interruption;
  existing profiles and uncertain work are preserved.

### Fixed

- Local native backup, rehearsal and restore request ordinary sudo authorization, so installation
  operators can run recovery commands without a manual root or configuration workaround.

## [3.9.8] - 2026-11-15

### Changed

- Pins Magnus 3.1.1 (server, fleet gateway and node agent). The fixed **magnus status**
  diagnostic completes with signed, supervised evidence; unsupported quick commands are refused
  before creating work. Historical verified uptime receipts remain valid. All other product
  pins, datastore and storage-recovery profiles, and storage formats stay unchanged from 3.9.7.
  See `UPGRADING.md`, "Suite 3.9.8: guided setup and verified quick diagnostics".

### Fixed

- Full-node enrollment recognizes the exact daily retention entry written by the installation's
  current controller, after an independent privileged crontab read. The entry stays outside Magnus
  management and remains in the review evidence; edited entries, duplicates and foreign schedules
  still require independent review.

- Guided setup now records successful HTTPS renewal scheduling and Magnus host-agent installation
  in the setup checklist immediately, including when a later capability review fails. Declined
  or failed preparation stays pending, and creating a personal administrator remains a separate
  step. An unavailable checklist reports how to retry without undoing completed preparation.
- Guided host-agent installation and enrollment retain the exact selected release, manifest,
  signature and trust key throughout their child commands.

## [3.9.7] - 2026-11-15

### Changed

- Pins HiveXUI 0.9.2. On Magnus node detail, the Software revisions card's **Check versions** and
  **Read update cache** now read Magnus 3.1.0's read-only software status
  (`GET /api/v1/nodes/:nodeId/software`) instead of dispatching shell commands to the node:
  installed versions, and the pending updates in the node's existing APT cache with its refresh
  time. Any node reader can use them; nothing runs on the node. In a mixed fleet, a node whose
  agent is older than 3.1.0 (Magnus answers `SOFTWARE_STATUS_UNAVAILABLE`), or a Magnus server
  without the route, shows the status as unavailable with update guidance instead of an error,
  and the card never falls back to a shell command. HiveXUI 0.9.2 also refreshes the Ardent
  profile list when **New Agent** finishes and corrects accessible labels in Studio and
  Recommendations. The ingress already passes the route. Every other product pin, the datastore
  profile, the storage recovery profile and the controller are unchanged from 3.9.6, and no
  storage format changes, so an upgrade from 3.9.6 needs no flag. See `UPGRADING.md`, "Suite
  3.9.7: HiveXUI 0.9.2 and the read-only software status".

## [3.9.6] - 2026-11-15

### Changed

- Pins Magnus 3.1.0 (server, fleet gateway and node agent). Its agent is the first with the
  `native-snapshot` contract, so backups, upgrades and rollbacks now include the Ardent profiles of
  the Magnus agent that the Hive installer created, once that agent runs 3.1.0 (`./hive.sh
  post-upgrade` moves it). No flag or setting is needed. Agents installed outside the Hive
  installer, such as fleet agents, are still not part of Hive backups and are listed as not
  included. Every other product pin, the datastore profile, the storage recovery profile and the
  controller are unchanged from 3.9.5, and no storage format changes, so an upgrade from 3.9.5
  needs no flag. See `UPGRADING.md`, "Suite 3.9.6: Magnus 3.1.0 and native profile backup".

## [3.9.5] - 2026-11-15

### Added

- Only the newest passed rehearsal keeps its full restored copy of the installation.
  - **The rehearse step:** before it extracts its own copy, each rehearse step releases the
    restored files of earlier passed rehearsals and of superseded attempts. This covers
    `hive.sh rehearse` and the rehearsal in every upgrade and rollback. The released files are
    `data/`, `config/` (with its copies of secret environment files), `releases/`, `agents/`,
    `agent-profiles/`, `native-profiles/` and scratch directories.
  - **Evidence kept:** `result.json`, `isolated.json`, `resources-released.json` and the container
    diagnostics stay byte for byte, and `copy-released.json` records what went. Backups stay
    restorable by this and every earlier controller since 2.4.0.
  - **Never released:** failed and incomplete rehearsals keep everything.
  - **`backups prune`:** it lists each copy it would release (`release copy, frees X`), and
    `--apply` and the daily prune release them, keeping the newest `--keep-full N` (default 1).
    `backups list` shows a released copy as `restored copy released DATE; evidence kept`. A
    multi-host `--apply` releases copies only; pair removal stays refused there.
  - `./hive.sh rehearse --archive ID` rebuilds a full copy.

- `restore --prepare-reconciliation` verifies a rehearsed archive, holds services, and prints
  current suite and native inventory digests for operator review before a destructive restore.
- `backup --native-recovery FILE` explicitly reconciles an approved pre-capture native shutdown,
  preserves the failed session's evidence, and resumes only its original clean services. It
  exits without taking a backup or replaying work.
- `restore --native-recovery FILE` lets a newer trusted controller continue an unchanged,
  approved restore that stopped before any file promotion. It retains the failed evidence and
  staging copy, uses the original reservation, and refuses partial promotions.

### Fixed

- Include Magnus-created native Ardent profiles in online and stopped backups even when the
  installation's `agents` list is empty. The product bundle preserves the shared runtime,
  policies, credentials, service state and ownership; capture holds managed admissions and
  native writers before suite stores are copied. Rehearsal verifies the native bundle offline,
  and restore requires exact inventory reconciliation and retains previous state without
  replaying uncertain work. This requires a Magnus agent with the `native-snapshot` contract;
  without it the profiles are listed as not included (below).
- Native profile backup covers only the Magnus agent that the Hive installer created and recorded
  (`ROOT.native-owner.json`), on a host where the installation places Magnus. Agents installed
  outside the Hive installer are not part of Hive backups. On a host without the Magnus
  component, discovery does not run; a Magnus agent installed by other tooling (such as a fleet
  agent owned by an ordinary account) is left alone. Backups, upgrades and restore checks continue,
  print "native profiles not included" with the reason, and record it in the backup receipt as
  `nativeProfiles: {"included": false, "reason": ...}`. Before this, such a host failed the
  upgrade's native preparation, which held the whole suite stopped. An installer-owned root that
  fails its checks still fails, now with a message.
- Native profile backup needs a Magnus agent with the `native-snapshot` contract. No Magnus release
  has it yet, and this release still pins Magnus 3.0.3. Until one does, an installer-owned agent's
  profiles are listed as not included ("the installed Magnus agent VERSION has no native-snapshot;
  upgrade Magnus to include agent profiles in backups") in the output and in the receipt
  (`reason: "no-native-snapshot"`), and backups, upgrades and restore checks continue, as in 3.9.4,
  which backed up no native profiles. They are included with no further change once a Magnus with
  the contract is installed. An agent whose `native-snapshot` fails, or that does not run, still
  stops the backup.
- A native preparation that fails before it reserves anything, on the first host, now closes the
  transaction as aborted and leaves the suite serving, like a failed stage or preflight, instead of
  holding (stopping) the whole suite. A failure after a reservation, or on a later host, still holds
  for recovery.

### Changed

- Every product pin (Magnus stays 3.0.3), the datastore profile and the storage recovery profile
  are unchanged from 3.9.4, and no storage format changes, so an upgrade from 3.9.4 needs no flag.
  The controller changes, so this release pins a new controller digest. See `UPGRADING.md`,
  "Suite 3.9.5: restored copies and native profile backup".

## [3.9.4] - 2026-11-15

### Added

- Daily backup pruning: `hive.sh backups schedule enable [--at HH:MM] | disable | status`. `enable`
  adds one line, marked with the installation file's path, to the crontab of the user who runs the
  controller and keeps every other line byte for byte; repeating it changes nothing. The line runs
  `backups schedule run`, which is `backups prune --apply` with the installation file's `keep` and
  `keepDays`, non-interactively and with the configured SSH and sudo password files. Each run takes
  the host lock, refuses while a transaction is open, and removes nothing unless the host's receipt
  names the digest of the controller the line runs. It appends its time, outcome and output to
  `~/.local/state/hive/INSTALLATION/retention-schedule.log`. Installations with several hosts refuse
  enabling and every run with the multi-host message, before contacting a host. A successful
  `upgrade`, `rollback` or `adopt` moves the line to the controller it ran with. The installation
  file's new `retention.schedule` (`"HH:MM"`) has `install` add the line. Guided setup of a
  single-host installation offers it, defaulting to yes at 03:40. Existing installations change
  nothing until their operator enables it. The 3.9.3 controller refuses `retention.schedule`, so
  before rolling back to it, disable the schedule and remove the key. See
  `deployment/BACKUPS.md#daily-pruning` and `UPGRADING.md`. The controller changes, so this
  release pins a new controller digest.

### Changed

- Every product pin, the datastore profile and the storage recovery profile are unchanged from
  3.9.3, and no storage format changes, so an upgrade from 3.9.3 needs no flag. See `UPGRADING.md`,
  "Suite 3.9.4: daily backup pruning".

## [3.9.3] - 2026-11-15

### Added

- Backup and rehearsal retention. `hive.sh backups list` shows each host's backups and restore
  rehearsals and why each stays; `hive.sh backups prune [--keep N] [--keep-days D] [--apply]` is a
  dry run unless `--apply` is given, prints what it would remove and the space that frees, and
  removes a backup together with its rehearsal on single-host installations. It keeps the newest N
  restorable pairs (default 5) and everything newer than D days (default 14), and never removes the
  newest restorable pair, the installed release's upgrade archive, anything a transaction, receipt,
  recovery or supersession record or reconciliation names, or a backup that has no rehearsal (such
  as those `hive.sh backup` takes). It holds the controller lock and refuses while a transaction is
  open. Automatic pruning after a successful upgrade requires explicit single-host opt-in through
  the new `retention` settings (`{"keep":5,"keepDays":14,"auto":false}` by default); each prune that
  removes something is recorded under `retention/` on the host, and copies kept elsewhere are never
  touched. Retention protects only archives that the installation's state files name, the newest
  restorable pairs it keeps and those newer than its age limit: keep any archive you plan to
  restore later, such as a pre-3.0.0 original-state backup, outside the installation directory
  before `./hive.sh backups prune --apply`. See `deployment/BACKUPS.md#retention` and
  `UPGRADING.md`, "Backup and rehearsal retention". The controller changes, so this release pins a
  new controller digest.

### Changed

- HiveMem 1.7.1, HiveSkills 1.8.1, Cindertrace 0.7.1, Embermend 0.3.2, Emberpath 2.5.1, Ardent
  Project Studio 0.4.2 and ChatterMost 0.6.4, each on `@hivemagnus/hive-common` 0.5.0. The shared
  kit's audit export redaction also masks URL credentials with only a user or only a password and
  detail keys containing `jwt`, `bearer` or `signature`; verifier and health settings are checked at
  startup; security headers, constant-time comparisons, bounded request bodies and the HiveEvent
  feed order come from the shared helpers. Routes, responses, tokens and feed cursors are unchanged.
  HiveMem discards the rest of an upload over its body limit after the 413 instead of resetting the
  connection, Emberpath refuses an admin token without `roles` or `clientId` before the online
  session check, and HiveSkills answers a malformed feed cursor, which it never writes, with 400.
  None of these versions adds a migration or changes a storage format, so an upgrade from 3.9.2
  needs no flag.
- ChatterMost 0.6.4 (0.6.2 and 0.6.3 were never published). Health responses carry `X-Request-Id`
  like every other response, and an Oathweave token without a `roles` array is refused before the
  online session check. 0.6.1 is a reviewed upgrade source and no database migration was added.
- Every other pin, the datastore profile and the storage recovery profile are unchanged from 3.9.2.
  See `UPGRADING.md`, "Suite 3.9.3: retention and the hive-common 0.5.0 products".

### Fixed

- The browser ingress permits only the exact GET route for Magnus's read-only node software and
  package-cache status. Mutating methods, extra path segments and the host-agent listener remain
  denied. The controller changes with it.
- Protected sudo password files work with or without a final newline. Host commands and file
  transfers keep their input separate from the password, and empty or multiline password files
  fail before an action runs. The controller changes with it.
- Fresh Magnus node enrollment recognizes both Node.js main-thread process names while retaining
  the exact process count and parent checks. Current Node.js releases no longer fail full-node
  review solely because they report `node-MainThread` instead of `MainThread`. Read-only process
  sampling briefly waits for transient container health checks to finish; persistent extra
  processes or changing process identities still hold enrollment for review.
- Automatic backup pruning defaults to off. Destructive pruning across multiple hosts is refused
  before any host is changed until coordinated retention locking is implemented; listing and
  dry-run planning remain available. This prevents a late lock, transaction or protection change
  on one host from leaving a restore point without its counterpart on another.
- `hive.sh --help` describes retention as it now works: `--apply` on single-host installations
  only, list and dry run on several hosts, and automatic pruning after an upgrade off unless a
  single-host installation sets `"auto": true`. Retention protects only archives that state files
  name, so keep any archive you plan to restore later outside the installation directory before
  `--apply`.

## [3.9.2] - 2026-11-15

### Changed

- Magnus, its fleet gateway and agent 3.0.3. The node agent creates, as the owner and one level at a
  time inside the owner home, the missing parents of the Ardent install prefix before it stages a
  package, so installing or updating the Ardent package no longer fails on a fresh owner account
  without `~/.local/share`. Magnus 3.0.3 adds no migrations and no settings, so an upgrade from
  3.9.1 needs no flag. Retry a failed **Update package** once the node's agent runs 3.0.3.
- HiveXUI 0.9.1. Upgrade agents offers ADMIN an **Allow major upgrade** option against a Magnus
  that reports 3.0.1 or later: it asks first, explains the 2.10.3 stepping stone and the per-node
  major-upgrade authorization the server signs, and sends `allowMajor` with the check and the run.
  The upgrade problem codes come from the vendored Magnus 3.0.2 browser contract, and the
  end-to-end stack binds node keys with a one-time enrollment token instead of shared node keys.
- Every other pin, the datastore profile and the storage recovery profile are unchanged from
  3.9.1, and so is the controller: the release pins the controller digest of 3.9.1. See
  `UPGRADING.md`, "Suite 3.9.2: Magnus 3.0.3, HiveXUI 0.9.1, ingress 2.0.6".

### Security

- The ingress is `hive-ingress` 2.0.6: the same Caddy 2.11.9 build, Go toolchain and base image as
  2.0.5, with `go.opentelemetry.io/otel/sdk/log` 1.47.0 instead of 0.22.0, which fixes
  CVE-2026-128085 (GHSA-q7gw-24fr-5p69, moderate: the attribute value length limit could be
  bypassed). A suite release adopts it by naming the tag in its inputs.

## [3.9.1] - 2026-11-15

### Changed

- Magnus, its fleet gateway and agent 3.0.2. The Magnus server signs the console drain finding it
  records for itself with its server key instead of `RESULT_SIGNING_SECRET`, and fetches the
  agents' writer proofs, which they sign with their node keys, whether or not that key is set. The new
  verify-only `RESULT_SIGNING_PREVIOUS_SECRET` (server) and `COMMAND_RECONCILIATION_PREVIOUS_SECRET`
  (agent) keep stored records verifying, and the agent CLI adds `magnus-agent
  historical-settlements list|reseal|prune` to move stored settlements to the node-local keys, so
  the last shared keys can be retired. Magnus 3.0.2 adds no migrations, so an upgrade from 3.9.0
  needs no flag. Every other pin, the datastore profile and the storage recovery profile are
  unchanged from 3.9.0; the controller changes as below, so the release pins a new controller
  digest. See `UPGRADING.md`, "Suite 3.9.1: Magnus 3.0.2, retiring the shared keys".
- The `ardent-packages-updated` setup item settles itself. `hive.sh post-upgrade` asks Magnus, read
  only, for its Ardent installations (`GET /api/v1/ardent/installations`): when every one runs the
  Ardent version its node agent stages, the item is done; otherwise it names each installation that
  is behind, did not answer or has no checked staged package, and the item stays pending. A
  suite-managed Magnus is read on its host with its API secret, after `post-upgrade` moves the host
  agent; an external Magnus is read through Ardent Project Studio's service identity, also at the
  upgrade itself. Nothing is installed or restarted: Update package stays in HiveXUI. The
  controller changes, so this release pins a new controller digest.

## [3.9.0] - 2026-11-14

### Changed

- Magnus, its fleet gateway and agent 3.0.1, and HiveXUI 0.9.0. Magnus 3 accepts node keys only
  (`NODE_AUTH_MODE` enforce by default) and refuses to start while a real node lacks its key; it
  adds no migrations to 2.10.2, so the storage formats are unchanged and an upgrade from 3.8.1
  needs no flag. Upgrade the Magnus server first, then the agents. HiveXUI 0.9.0 reads the
  Magnus 3 contract. Every other pin, the datastore profile and the storage recovery profile are
  unchanged from 3.8.1; the controller changes as below, so the release pins a new controller
  digest. See `UPGRADING.md`, "Suite 3.9.0: Magnus 3.0.1, node keys only".
- Magnus 3.0.0 support, gated on the pinned Magnus version: a release that pins Magnus 3.0.0 or
  later (node keys only, `enforce` by default) changes the controller as follows, and a release
  that pins Magnus 2.10.x behaves exactly as before. See `UPGRADING.md`, "Magnus 3.0.0: node keys
  only".
  - `hive.sh magnus-agent install` reads and writes no `NODE_MANAGER_SECRET`,
    `RESULT_SIGNING_SECRET` or `COMMAND_RECONCILIATION_SECRET` for an agent. A new agent, and an
    existing agent without a node key (Magnus 3.0.0 closes the automatic binding), is enrolled
    with a one-time token, which is required: the install stops before any change when the
    running Magnus issues none or the agent cannot enroll. An existing agent's secret lines are
    kept unchanged, never removed.
  - Fresh setup generates none of the three secrets for Magnus; an existing `config/magnus.env`
    is never changed.
  - The ingress no longer relays `x-node-token` on the Magnus host agent port. The controller
    derives this `Caddyfile` from `deployment/Caddyfile`, which a 2.10.x release installs as it is.
  - Full-node enrollment signs its scheduler inventory request to the agent with Magnus's server
    key, and the managed terminal route preflight no longer sends a shared secret.
  - `hive.sh post-upgrade` reads Magnus's fleet summary and lists its node-key blockers, and the
    upgrade's setup checklist gains a `magnus-node-keys` step, done when there are none.
  - `hive.sh upgrade` checks a suite-managed Magnus that runs 2.x before it changes anything, the
    way Magnus 3's start-up guard checks its fleet: with `NODE_AUTH_MODE` unset in
    `config/magnus.env`, it refuses while a real node has no active key, an agent does not sign
    its evidence, or an agent runs 2.10.0 or 2.10.1, and names the blockers with the two ways out
    (enroll or upgrade them, or set `NODE_AUTH_MODE=compat` explicitly). An explicit `compat` or
    `warn` passes with a deprecation note, an explicit `enforce` passes with what it will refuse,
    and a Magnus older than 2.10.2 is refused (Magnus 3 upgrades from 2.10.2 only). An external
    Magnus only gets a warning; `hive.sh plan`, which contacts no host, prints a note.
- The agent install reads the enrollment token with `magnus-agent enroll --token-file -` when the
  agent offers it (2.10.0 and later), and keeps the in-memory wrapper only for an agent that does
  not.
- The native agent and Skills developer round trips (`native-agent-roundtrip.mjs`,
  `skills-native-roundtrip.mjs`) read the server image's Magnus version: against Magnus 3.x the
  synthetic server and agent get no shared node secret or result key, the agent binds its node key
  with a one-time enrollment token, and the proof waits until the fleet summary has no blockers.
  Against 2.x they run as before.
- The controller runtime changes, so this release pins a new controller digest.

## [3.8.1] - 2026-11-14

### Fixed

- Magnus, its fleet gateway and agent 2.10.2. A 2.10.0 agent with a node key refused every signed
  managed request from the server on an enrolled node as a replay, which blocked agent upgrades and
  other managed changes of that node; 2.10.2 authenticates each request once and reaches 2.10.0
  and 2.10.1 agents with a key without upgrading them first. It also includes 2.10.1's Hermes
  health check, which no longer waits on a slow version probe. Every other pin, the datastore
  profile, the storage recovery profile and the controller are unchanged from 3.8.0. Magnus
  2.10.1 and 2.10.2 add no migrations, so an upgrade from 3.8.0 needs no flag.

## [3.8.0] - 2026-11-14

### Changed

- Product update with a new controller: Oathweave 2.3.0, Emberpath 2.5.0, HiveMem 1.7.0,
  HiveSkills 1.8.0, HiveXUI 0.8.0, Magnus and its fleet gateway and agent 2.10.0, Cindertrace 0.7.0,
  Chattermost and its migrator 0.6.1, Emberfold 0.4.0, Ardent Project Studio 0.4.1, Embermend 0.3.1
  and the Hive Registry 1.3.1 (image 2.0.8), with the `runtime-2026-11-pg1712-xslt` datastore
  profile (`hive-postgres` 17.12-2 and 18.7-2, under Security). The ingress image (2.0.5), Redis,
  Qdrant and the storage recovery profile are unchanged from 3.7.0. No storage format changes.
  Magnus 2.10.0 adds two additive database migrations, so an upgrade of an installation that runs
  Magnus needs `--allow-migrations`. The controller changes (below), so an installation upgrades
  with the 3.8.0 controller, which `./hive.sh upgrade --release 3.8.0` selects, and the upgrade
  installs the new ingress `Caddyfile`. Every pinned image passes the full HIGH/CRITICAL policy on
  both architectures.
- Oathweave 2.3.0 requires a confidential client to send its client secret when it exchanges an
  authorization code, and reads `X-Forwarded-For` from the right. Suite browser clients (public,
  with PKCE) are unaffected; a Magnus console registered as a confidential client needs
  `HIVE_OAUTH_CLIENT_SECRET`. A deployment with several proxy tiers lists every tier in
  `TRUSTED_PROXY_IPS`.
- Emberpath 2.5.0 binds a stored provider credential to the origin of the provider's `baseUrl`: an
  update that moves a provider to another scheme, host or port must send the secret again. Provider
  requests no longer follow redirects, and provider reads redact credential header values.
- HiveMem 1.7.0 requires workspace write access to edit or move a memory, lets only an
  administrator create the `default` workspace record, and limits other agents' profiles to what
  the caller can read. Private memories of an agent ID that Qdrant cannot use in a collection name
  get an encoded collection name; every other collection keeps its exact name.
- Chattermost 0.6.1 ends a WebSocket with its credential and tightens channel, post and team
  permissions. Its `v0.6.0` tag is not a release.
- Magnus 2.10.0 gives each host agent its own node key (per-node credentials, `compat` mode by
  default) and keeps the shared node secret working for older agents. `hive.sh magnus-agent
  install` enrolls a new agent with a one-time token (see Added). Back up Magnus's server signing
  key with its data; see Magnus's `docs/NODE_CREDENTIALS.md`.
- Every yes-or-no prompt of `hive.sh` accepts `y` or `yes` in any case. The final "Apply this
  exact installation plan?" prompt accepted only a lowercase `y` and cancelled on `yes`.
- Host preflight (`hive.sh doctor` and the lifecycle commands) names the file, directory or port
  behind each refusal; several checks failed with only "Host preflight failed".
- `hive.sh --help` lists `migrate-native refresh-memory-token`.

### Added

- `hive.sh magnus-agent install` gives a new Magnus agent its own node key when the running
  Magnus has per-node credentials (it serves `GET /api/v1/node-enrollment/server-key`). Magnus
  issues a one-time enrollment token on its host, registering the node first when it has no
  record of it; the token travels like the node credentials (owner-only temporary file, standard
  input only, removed on every exit) and the agent's own `enroll --token` binds the key as the
  agent's service account before its service first starts. The command ends with the key
  fingerprint. A node that already has a key keeps it, and an existing agent without one is left
  to Magnus's automatic upgrade, as `post-upgrade` now says. With an older Magnus the install is
  unchanged. The fleet-wide `NODE_MANAGER_SECRET`, `RESULT_SIGNING_SECRET` and
  `COMMAND_RECONCILIATION_SECRET` are still written to every agent until Magnus's enforce phase.
  `magnus-agent status` includes the node key state Magnus reports. See "Node keys" in
  `deployment/FULL.md`. This changes controller runtime files, so the next release has a new
  controller digest.

### Security

- PostgreSQL runtime images `hive-postgres` 17.12-2 and 18.7-2 with libxslt 1.1.45-r8, which fixes
  CVE-2026-9947 and CVE-2026-87636 (HIGH) in the 1.1.45-r6 of 17.12-1 and 18.7-1. The new
  `runtime-2026-11-pg1712-xslt` datastore profile selects them; the PostgreSQL versions, collation
  receipt and storage formats are those of `runtime-2026-11-pg1712`, so an upgrade replaces only the
  images. Suite releases after 3.7.0 can no longer select `runtime-2026-11-pg1712`. See
  [the advisory record](docs/ADVISORY_REMEDIATION.md#postgresql-libxslt-1145-r8-2026-11-14).
- The ingress sends every product exactly one forwarded client address, the one it resolved, on
  every route (`deployment/Caddyfile`). This was already the effective behaviour with the default
  settings; it is now explicit and holds when the ingress itself is behind another proxy.
- An installation behind another reverse proxy can name it: `console.trustedProxies` (written to
  `HIVE_INGRESS_TRUSTED_PROXIES` in `config/ingress.env`). The ingress then takes the client
  address from that proxy's `X-Forwarded-For`, read from the right and skipping the listed
  proxies, so a caller cannot choose its own address. With nothing listed, behaviour is unchanged.
- A fresh installation with `console.networkSubnet` writes `TRUSTED_PROXY_IPS` for Oathweave, as
  `migrate-native` already did, so Oathweave rate limits and audits by the real client address
  instead of the ingress address. See "Client addresses and reverse proxies" in
  `deployment/README.md`, which also covers existing installations.

  These changes are part of the controller and the ingress configuration, so the next release has
  a new controller digest and an upgrade installs the new `Caddyfile`. They work with every
  Oathweave version; Oathweave releases that read `X-Forwarded-For` from the right need nothing
  else from the suite, because the ingress sends a single address.

### Fixed

- The ingress routes Magnus 2.10's node credentials. The host agent port passes the five
  `x-magnus-*` headers of a request signed with the node key, and routes the agent's public server
  key, enrollment with a one-time token and key rotation (`/api/v1/node-enrollment/server-key`,
  `enroll`, `rotate`). Without them `hive.sh magnus-agent install` of a new agent through that port
  failed at enrollment, and an agent with a key would have been refused. The automatic first
  binding with the shared node secret (`legacy-upgrade`) stays unrouted there, because Magnus checks
  the caller's address and every agent on the port has the ingress address; existing agents on the
  port keep the shared secret until they are enrolled with a token. The browser allowlist adds
  Magnus's new ADMIN routes for node keys (`GET /api/v1/nodes/{id}/credentials`, its `revoke` and
  `reset`, and `/api/v1/node-credentials/summary`, `pending-bindings` with `approve` and `reject`,
  and `downgrade-check`), which HiveXUI 0.8.0 uses.

- `hive.sh migrate-native`: the Redis export, import and comparison helper now fails when the
  store ends the connection before answering a command. It used to end with status 0 and no
  result, so the failure surfaced later as a missing export file.
- Hive Registry: a request target that is not a path (such as `GET //`) answers 404 `not_found`
  instead of 500 `internal` with an error log line. Hive Registry 1.3.1 (image 2.0.8) carries the fix.
- A refused sudo password file (wrong owner or permissions) now stops a host action in every case.
  In lifecycle steps the refusal was printed and the action then continued over SSH without sudo.
- `scripts/install-prerequisites.sh --check` reports readiness on other Linux distributions, as
  the quickstart describes, instead of stopping at "unsupported distribution". Guided setup can
  therefore continue on a prepared host or controller that is not Ubuntu or Debian. Every mode that
  changes the system still refuses there.
- `hive.sh magnus-agent install --host` removes its temporary copy of the node credentials on every
  exit, including an interrupt at the confirmation prompt.
- `scripts/console-certificate.sh` removes its scratch copy of a Tailscale key when issuing fails,
  and `schedule` refuses a checkout path, configuration path or account name that systemd would
  split or expand in the renewal service, instead of writing a broken unit.
- `scripts/prepare-terminal.sh` creates the terminal account's home at `/home/hive-terminal` on hosts
  whose `useradd` default is elsewhere, so a repeat no longer refuses the account it created.
- Interactive setup refuses an HTTPS listener port that is not a number from 1 to 65535 with a
  clear message.

## [3.7.0] - 2026-11-13

### Changed

- Product update on the same controller: Emberpath 2.4.0, Cindertrace 0.6.1, HiveSkills 1.7.1 and
  Chattermost and its migrator 0.5.2, with the `runtime-2026-11-pg1712` datastore profile below.
  Every other pin and the storage recovery profile are unchanged from 3.6.1. No product changes its
  data format or adds a migration, so an upgrade from 3.6.x needs no `--allow-migrations`.
- Emberpath 2.4.0 serves the OpenAI Decisions API at `POST /v1/decisions`, with a `decision` alias
  that prefers Jev through TypeSafe or OpenRouter and can fall back to OpenAI `gpt-6-luna`. It is off
  until the operator sets `EMBERPATH_DECISIONS_JEV_ENABLED=true` or adds a provider that serves the
  route; see Emberpath's README.
- Cindertrace 0.6.1 rejects an ingested event with an out-of-range time on its own instead of failing
  the whole batch, and its collector stamps zero or unparsable source times with the receive time.
- Emberpath, Cindertrace, HiveSkills and Chattermost use `@hono/node-server` 2.1.8 (GHSA-qv5m-9pm6-hqp3,
  GHSA-jpvv-r467-5p4w).

### Security

- PostgreSQL runtime images `hive-postgres` 17.12-1 and 18.7-1, built from the PostgreSQL 17.12 and
  18.7 security releases, fix [CVE-2026-6460](https://www.postgresql.org/support/security/CVE-2026-6460/)
  (CVSS 8.8: a user who can create database objects could run code as the database's operating
  system user through `ALTER ... SET DATA TYPE`) and, on PostgreSQL 18,
  [CVE-2026-116322](https://www.postgresql.org/support/security/CVE-2026-116322/) (an unauthenticated
  client could make the server restart). A new `runtime-2026-11-pg1712` datastore profile selects
  them. It keeps the PostgreSQL majors, the hardened runtime, its collation receipt and every storage
  format, so an upgrade from a release on `runtime-2026-11-xslt` replaces only the images and needs
  no `--allow-migrations` for them. Redis and Qdrant are unchanged. Suite releases after 3.6.1 can no
  longer select a superseded datastore profile, and the image workflow now also starts data written
  by the previously published image directly on each candidate.

## [3.6.1] - 2026-11-12

### Changed

- Magnus, its fleet gateway and agent 2.9.1: an assistant model route whose primary provider is not
  Ollama sends its own model to that provider. No migrations and no new settings. Every other pin,
  the datastore profile and the storage recovery profile are unchanged from 3.6.0. The controller
  changes (the fixes below), so an installation upgrades with the 3.6.1 controller.

### Fixed

- `hive.sh console-clients add` now marks the `oathweave-console-clients` setup checklist item done,
  as `post-upgrade` already did.
- On an installation migrated with `hive.sh migrate-native`, the generated ingress overlay
  `native-routes.caddy` sent all of `/v1/*` on the console port to HiveMem, as the native Router's
  admin plane did, which hid the base Caddyfile's `/v1` route to Emberpath's OpenAI-compatible API
  (`/v1/models`, `/v1/chat/completions`, `/v1/embeddings` and the rest). The overlay now sends only
  HiveMem's own `/v1` routes there (its top-level API paths, with `/v1/chat` matched exactly), so
  existing HiveMem clients on the console port keep working and the model API answers at `/v1` as on
  a fresh install. `migrate-native prepare` and `migrate-native tls-refresh` write the overlay, so an
  installation migrated earlier picks this up at its next `tls-refresh` with the new controller. This
  changes the controller, so it ships with the next suite release.

## [3.6.0] - 2026-11-12

### Changed

- Product update with a new controller: Magnus and its fleet gateway and agent 2.9.0, HiveXUI 0.7.0, HiveMem 1.6.0, HiveSkills 1.7.0, Cindertrace 0.6.0, Emberfold 0.3.0, Ardent Project Studio 0.4.0, Embermend 0.3.0 and the Hive Registry 1.3.0 (image 2.0.7), which together bring the setup checklist and the HiveXUI record search. Oathweave, Emberpath, Chattermost, the ingress image, the datastore profile and the storage recovery profile are unchanged. The controller changes (the setup checklist and suite audit collection below), so an installation upgrades with the 3.6.0 controller, which `./hive.sh upgrade --release 3.6.0` selects. Every pinned image passes the full HIGH/CRITICAL policy on both architectures.
- HiveMem 1.6.0, HiveSkills 1.7.0, Ardent Project Studio 0.4.0 and Embermend 0.3.0 serve the suite audit export, and Cindertrace 0.6.0 can collect it. Suite audit collection stays off in this release: `hive_audit_collection_releases` names no version yet, so `install` and `upgrade` configure no audit clients, product settings or collector.
- Embermend 0.3.0 adds the database migration `20261112000000_audit_export` (a nullable `Audit.actorKind` column and an `Audit (createdAt, id)` index). Embermend runs its migrations only through the suite's signed `migrate` initialization command, so an upgrade from 3.5.0 of an installation that includes Embermend needs `--allow-migrations`: the controller rehearses the migration on the restored copy, then runs it on the stopped live store, and Embermend's exact-history verifier must pass before activation. No other product changes its data format or adds a migration: HiveMem, HiveSkills, Ardent Project Studio, Magnus, Cindertrace and Emberfold keep their stores, and an installation without Embermend upgrades from 3.5.0 without the flag.

### Added

- The first-run setup checklist. After an install or upgrade, the controller records the steps that still need a person in the Hive Registry as an optional `setup` object on `GET /v1/installation`, with fixed item ids: `magnus-agent-enrolled`, `oathweave-console-clients`, `ardent-packages-updated`, `certificate-renewal` and `first-admin`, each with its status (`pending`, `done` or `skipped`), a `./hive.sh` command, a docs anchor and, where HiveXUI can confirm it, a readiness `check`. The list depends on the installation file and the selected products. `hive.sh post-upgrade` marks each item it completes as done, `hive.sh status` lists the pending ones, and the new `hive.sh setup [list]`, `setup done ID` and `setup skip ID` settle one by hand. See the [setup checklist](deployment/FULL.md#setup-checklist).
- Hive Registry 1.3.0 (image 2.0.7) records the checklist through the install and upgrade sync, settles one item with `PUT /v1/setup/items/{id}`, and keeps it in its append-only history, so the storage format and migrations are unchanged and installations recorded earlier read back without the field. Its browser contract is version 3. The controller sends the checklist only to a registry from 1.3.0, as pinned by the release manifest. See the [Registry API](docs/hive-registry-api.md#setup-checklist).
- Suite audit collection. When an installation includes Cindertrace and HiveMem, HiveSkills, Ardent Project Studio or Embermend, `install` and `upgrade` declare one Oathweave machine client per product (`cindertrace-audit-PRODUCT`, audience `PRODUCT`, only `PRODUCT:audit:read`) with a secret generated once on the Oathweave host, the product setting that accepts it (a HiveMem service link with the `audit:read` scope, `OATHWEAVE_NATIVE_ISSUERS`, and an Embermend integration grant), and Cindertrace's collector settings (`SECURITY_COLLECTOR_AUDIT_SOURCES_JSON` with each product's internal HTTPS export URL, `SECURITY_COLLECTOR_AUDIT_OATHWEAVE_URL`) with a `suite-audit` collector credential allowed exactly those sources. Every step is idempotent and never rotates a secret. Each product, and Cindertrace, is configured only from the release version that ships its export or collector (`hive_audit_collection_releases` in `scripts/suite/audit-collection.sh`, unset until released). Cindertrace must run on the Oathweave host; Studio and Embermend, which serve plain HTTP inside the installation, are skipped with a note; and the suite does not run the collector process yet. See [suite audit collection](deployment/FULL.md#suite-audit-collection).

## [3.5.0] - 2026-11-12

### Changed

- Product update with a new controller: Magnus and its fleet gateway and agent 2.8.0, HiveXUI 0.6.0, Cindertrace 0.5.0, HiveSkills 1.6.0, Emberpath 2.3.0, Embermend 0.2.0 and the Hive Registry 1.2.0 (image 2.0.6), which together bring the HiveXUI inbox. Oathweave, HiveMem, Chattermost, Emberfold, Ardent Project Studio, the ingress image, the datastore profile and the storage recovery profile are unchanged. The controller changes (the ingress allowlist and the registry sync below), so an installation upgrades with the 3.5.0 controller, which `./hive.sh upgrade --release 3.5.0` selects. Every pinned image passes the full HIGH/CRITICAL policy on both architectures.
- Magnus 2.8.0, Cindertrace 0.5.0, HiveSkills 1.6.0 and Embermend 0.2.0 serve the HiveEvent v1 feed, so the suite catalog declares `events.v1` from those versions and the 3.5.0 manifest carries it for exactly these four products. Emberpath 2.3.0 and HiveSkills 1.6.0 retire their bundled web UIs; HiveXUI is the only UI.
- No product changes its data format in this release: Emberpath stays at `emberpath-managed-format-2` and HiveSkills at `hiveskills-managed-format-3`, and Magnus, Cindertrace and Embermend add no database migration. An upgrade from 3.4.0 needs no `--allow-migrations`. An upgrade from an earlier release still runs the 3.4.0 Emberpath and HiveSkills transitions and needs it, as before.

### Added

- Product capabilities in the Hive Registry. A product and its connection may announce `capabilities`, such as `{"events.v1": {"path": "/hive/events"}}`, a path relative to the product's browser prefix as the browser sees it, before the ingress maps it to the product's own route; products without any omit the field. The suite catalog declares each capability with the first product version that serves it, and a release manifest carries it only for a component pinned at that version or newer. Magnus, Cindertrace, HiveSkills and Embermend declare their `events.v1` feed paths. `hive.sh` records capabilities with the product's connection, so the registry needs no migration and connections recorded earlier read back unchanged. External uses and externally managed products can carry them too. See the [Registry API](docs/hive-registry-api.md#capabilities).
- The ingress allows the Magnus browser routes `GET /api/v1/agents/identity` and `GET /api/v1/agents/{agentRef}/identity` (Magnus 2.7.0), `GET /api/v1/hive/events` (the suite event feed, Magnus 2.8.0) and `GET /api/v1/ardent/installations/{node}/profiles/{name}/tasks/{task}/stream` as its own row, so the allowlist matches every browser row of Magnus's route inventory. The Caddyfile reaches installations with the controller; the ingress image is unchanged.
- The Hive Registry publishes its browser contract, `services/hive-registry/src/browser-contract.ts` (version 2), for HiveXUI to vendor in place of its hand-written pin.

## [3.4.0] - 2026-11-12

### Changed

- Product update on the 3.2.2 controller: Magnus and its fleet gateway and agent 2.7.0, HiveXUI 0.5.0, Emberpath 2.2.0, HiveSkills 1.5.0 and Cindertrace 0.4.0, which together bring Agent 360. Oathweave, HiveMem, Chattermost, Emberfold, Ardent Project Studio, Embermend, the Hive Registry, the ingress, the datastore profile and the storage recovery profile are unchanged. Every pinned image passes the full HIGH/CRITICAL policy on both architectures.
- Emberpath 2.2.0 and HiveSkills 1.5.0 change their product data formats (`emberpath-managed-format-2`, `hiveskills-managed-format-3`). The release declares an explicit storage transition that runs each product's own `migrate` on the rehearsal copy and then on the stopped live store, so upgrading an installation with either product needs `--allow-migrations`. Fresh installs create the new formats directly. Release manifests that pin earlier product versions are unchanged. See [UPGRADING](UPGRADING.md#suite-34-emberpath-and-hiveskills-data-formats).

## [3.3.0] - 2026-11-12

### Changed

- Publish the signed product update on the 3.2.2 controller: HiveSkills 1.4.0, Chattermost and its migrator 0.5.1, Cindertrace 0.3.0, Ardent Project Studio 0.3.0, Emberpath 2.1.0, HiveMem 1.5.0 and HiveXUI 0.4.0. Magnus 2.5.0 and its agent, Oathweave, Emberfold, Embermend, the Hive Registry, the ingress, the datastore profile and the storage recovery profile are unchanged. Every pinned image passes the full HIGH/CRITICAL policy on both architectures.

## [3.2.2] - 2026-11-12

### Changed

- Keep the reviewed Registry compiler pinned to TypeScript 6.0.3 with strict checks and explicit Node types; dependency automation leaves compiler selection to compatibility review.

### Security

- Update both PostgreSQL runtime images to the fixed libxslt 1.1.45-r6 package for CVE-2026-125350. Keep the full image policy and existing database majors, collation runtime identities and data formats.

### Fixed

- Preserve existing Magnus enrollment scopes during post-upgrade agent updates, including unattended `--yes` runs. Package maintenance uses `magnus-agent install`; full-node enrollment remains a separate explicit action. Document scope-preserving maintenance for already published controllers.

## [3.2.1] - 2026-11-12

Publication was blocked by the fresh image gate; the immutable tag and failed evidence are retained. The subsequent 3.2.2 release includes the fixes with patched PostgreSQL images.

### Fixed

- Register the proven storage format of a newly added component before schema initialization populates its database, so subsequent configuration changes remain compatible. Existing unversioned data still requires an explicit signed migration.
- Provide an explicit signed recovery profile for the first Embermend PostgreSQL store registration, requiring the existing major, exact runtime receipt and offline checksums before acceptance.

## [3.2.0] - 2026-11-12

### Added

- Publish the signed Embermend-compatible suite: Magnus 2.5.0, Oathweave 2.2.0, HiveXUI 0.3.0, optional Embermend 0.1.0 and the exact published native agent integrity. Existing profiles keep Embermend disabled until selected.

- Capture API and worker services sharing a datastore in one online-backup pause group, including transitive shared dependencies; retain each store exactly once.

- Allow explicit Embermend selection with an existing external Magnus; retain the bridge requirement and prepare an empty scoped grant fragment without deploying another Magnus or replacing its existing grants.

- Require Magnus 2.5.0 or newer with the explicit managed bridge declaration when selecting Embermend; published 2.4 releases do not supply those actions.
- Build clean Embermend runtime and isolated scanner candidates alongside the other suite products; API and worker use the same runtime target.

- `hive.sh post-upgrade` finishes an upgrade in one command. It upgrades an outdated Magnus agent on the Magnus host through the existing enrollment or install paths, adds missing HiveXUI browser clients to Oathweave, and lists the remaining manual steps. Every change is confirmed first.
- Commands other than `install`, `init` and `plan` find the installation file themselves when there is exactly one under the configuration directory, or when `HIVE_INSTALLATION` names it. With several, they ask in a terminal and refuse unattended. `status`, `doctor` and the other lifecycle commands no longer start the setup questions when `--config` is missing.
- Add optional Embermend catalog, ingress, identity initialization and shared API/worker contracts for a compatible Magnus release. Existing profiles and mutation authority remain unchanged; combined acceptance is required before production adoption.

### Removed

- Retire the npm 1.x line. Remove the source of `@hivemagnus/hive`, `hive-router`, `hive-iam-server`, `hive-iam-sdk`, `hivemem-server`, `hivemem-sdk` and `hive-skills` (`services/hive-router`, `services/hive-iam`, `services/hive-mem`, `services/hive-skills`, `packages/hive` and its release tooling), the npm publish and server image workflow, and their deploy, backup, doctor, development, packaging, upgrade and end-to-end scripts, OpenAPI snapshots and runbooks. 1.2.2 was the last release; the packages stay on npm without further fixes, and their source remains at the `v1.2.2` tag. The products continue in their own repositories, and `@hivemagnus/hivemem-sdk` continues in the HiveMem repository. Native installations move to the suite with `hive.sh migrate-native`. The controller runtime files, signed releases and suite images are unchanged.

### Changed

- CI, Dependabot and the root scripts cover only the controller, the release tooling and the Hive Registry. Dependabot now watches the Hive Registry's dependencies.
- The smaller recovery corpus in CI applies only to pull requests that change nothing but the root README and contribution prose.
- Rewrite the architecture overview for the suite, and clarify when a new Docker group membership needs a new login.

## [3.1.2] - 2026-11-11

### Security

- Build the shared Node runtime from digest-pinned Node.js 26.13.1 on the hardened glibc base. Verify the exact runtime version, embedded SQLite, non-root startup and real TLS/HTTP2 exchanges on both architectures before publication.
- Require Node.js 24.22.3 or 26.13.1 across supported native installations, build tooling and recovery helpers. Reject earlier vulnerable patch versions during enrollment and diagnosis. Native source deployments check install-shell and service runtimes before remote writes or credential refresh.
- Upgrade legacy Router, IAM and Skills Hono dependencies to 4.13.18 to bound memory for request bodies delivered in tiny chunks.

### Changed

- Pin the patched product images: Emberpath 2.0.5, Oathweave 2.1.2, HiveMem 1.4.2, HiveSkills 1.3.4, HiveXUI 0.2.8, Magnus 2.4.3, Cindertrace 0.2.3, ChatterMost 0.4.5, Emberfold 0.2.3 and Ardent Project Studio 0.2.1. Include the exact published Magnus agent 2.4.3 package integrity and Hive Registry image 2.0.5.
- Retain existing datastore formats, authentication requirements, installation-specific extension packages and protected profile configuration. Upgrades take host-bound backups and rehearse the candidate before activation.

## [3.1.1] - 2026-11-11

### Fixed

- Update HiveXUI to 0.2.7 and Magnus to 2.4.2. Command status and selected output follow read-only updates without a manual refresh; transient reads retry without redispatching commands.
- Use the registered `/usr/bin/uptime` diagnostic with its exact 60-second completion budget. Explain custom-command outcome review and the stop/update/start sequence for Ardent package changes.
- Preserve Ardent 3.1.1, optional extension packages, existing datastore formats and other product pins.

## [3.1.0] - 2026-11-11

### Changed

- Update Magnus to 2.4.1 and its pinned Ardent 3.1.1 runtime. Reviewed plugins preserve owner-bound workflows, permissions, scheduling, channels and recovery through managed native updates. Bounded plugin ingress supports large image batches without widening authentication. Private extensions and protected bindings remain optional and installation-specific.
- Retain existing datastore formats and all other product pins. Custom runtimes require an explicit compatibility and recovery transaction that preserves adoption records.

- Supply explicit preparation and stopped-restore context to installation-specific migration checkers. A long recovery rehearsal can verify matching conservative scheduling refusals while live admission keeps its freshness requirements.

- Preserve pinned private extension packages and protected profile bindings through explicit legacy migration and future managed updates. Keep modern schedule bytes and revisions unchanged, repeat compatibility checks on the restored stopped backup, and validate every current task/session before code rollback. Stream archive and journal digests to bound recovery memory use.

- Add an explicit host-local legacy Ardent migration with verified package pins, journal and rollback rehearsals, host-bound recovery archives, off-host acknowledgement, preserved adoption checkpoints and service-user ownership.

## [3.0.3] - 2026-11-10

### Fixed

- Update Magnus to 2.3.7 so successive managed Ardent package updates retain verified older checkpoints instead of blocking at an existing `ardent.previous` directory. The agent refuses unsafe or uncertain state and restores the prior package paths on a failed promotion.
- Preserve the 3.0.2 migration controller, datastore formats and other product pins. An existing 3.0.2 installation does not repeat the PostgreSQL runtime migration when upgrading to 3.0.3.

## [3.0.2] - 2026-11-10

### Security

- Update HiveXUI to 0.2.6 with Alpine libxslt 1.1.43-r4 or newer, addressing CVE-2026-9947 and CVE-2026-87636. Both native image architectures now execute and pass an all-findings HIGH/CRITICAL scan before version publication. Keep package inventory and raw reports intact.

### Upgrades

- Include the corrected 3.0.1 controller: every storage migration receives isolated input, large SSH host programs stream separately from JSON, and a subsequent signed upgrade can recover an unchanged failed isolated rehearsal while preserving its evidence. Live schema journals and uncertain migration outcomes remain held.
- Use 3.0.2 for full-stack upgrades. Version 3.0.0 could stop safely at its multi-PostgreSQL rehearsal; the 3.0.1 tag did not publish because its final image scan identified the libxslt findings. These earlier tags and signed bytes are retained unchanged.
- Existing PostgreSQL stores still require `--allow-migrations`, a verified backup and an isolated rehearsal before reindexing and collation refresh. Code-only downgrade across the runtime transition is refused; see [upgrade and recovery guidance](UPGRADING.md).

## [3.0.1] - 2026-11-10

### Fixed

- Stream the verified host program separately from its JSON input over local and SSH stdin, including protected and cached sudo. Large full-stack controllers no longer exceed the operating system's per-argument size limit; script and secret bytes remain out of process arguments.
- Isolate storage migration subprocess input from the controller's component enumeration. A full-stack upgrade now reconciles every PostgreSQL store in both the isolated rehearsal and live migration, even when a subprocess reads stdin. Unknown migration outcomes remain held and are never replayed.
- Allow a newer signed upgrade to recover an earlier failed isolated rehearsal only when every live data/configuration byte, storage format, active definition, receipt, ownership and mode still matches its verified pre-upgrade archive, all live containers are stopped, and no native agent was staged. Preserve the original transaction, backup, failed rehearsal and a bound recovery handoff receipt. A live schema-migration journal, changed state or an uncertain live migration still requires explicit recovery.

## [3.0.0] - 2026-11-10

### Security

- Replace affected Debian runtime libraries with maintained, inventoried runtimes. Container services and recovery verification use the pinned Node 26.13.0 image; Redis and Qdrant retain their service versions and tested data formats.
- Replace affected embedded SQLite with `@photostructure/sqlite` 3.3.1 (SQLite 3.54.1), including application and packaged recovery handles. Native Linux x64/arm64 installs use bundled Node-API binaries without a compiler or dependency install scripts. See [the advisory remediation review](docs/ADVISORY_REMEDIATION.md).
- Require full HIGH/CRITICAL image checks, including findings without a fix, on both architectures before publishing a signed suite release. Retain unfiltered reports and existing narrowly scoped upstream-SBOM exceptions.

### Breaking changes

- Existing PostgreSQL stores need `--allow-migrations` to enter the new collation runtime. The installer takes a verified pre-change backup, rehearses migration on a copy, then rebuilds indexes offline before refreshing metadata. Authentication and ownership remain intact. Code-only rollback across this boundary is refused; recovery requires the rehearsed original-state backup and write reconciliation.
- PostgreSQL remains on versions 17.11 and 18.6, rebuilt against libxml2 2.15.4 and ICU 79.1. LLVM JIT is omitted; workloads relying on it need separate performance validation. Legacy Perl/Python/Tcl procedural-language extensions require a separately reviewed migration and are refused.
- Ardent 3.0 and Studio 0.2 change their low-level database handles. Driver-specific integrations must adapt; HTTP/CLI contracts and application schemas remain compatible.

### Changed

- Select the patched datastore tags through an explicit reviewed profile while retaining historical release defaults and individual product selections. Verify every product and datastore tag against its signed digest before publication.
- Reconcile PostgreSQL template catalogs as well as ordinary databases, restoring the original template connection setting on success and failure. Later database creation inherits current ICU metadata.
- Build and validate suite images on matching native amd64/arm64 runners, preserving recovery checks and reusing their validated caches for publication with provenance and an SBOM.
- Keep ChatterMost HTTPS/WebSocket and Magnus terminal gateway readiness working for IP product endpoints on Node 26, with full certificate identity verification.
- Use each PostgreSQL image's native Unix socket for online capture and isolated recovery verification, clearing libpq host/service overrides so backup stays local.
- Wait for disposable registry readiness and clean up resources created by failed rehearsal setup.

### Product versions

| Product | Version |
|---|---|
| Ardent | 3.0.0 |
| Ardent Project Studio | 0.2.0 |
| Magnus packages and images | 2.3.6 |
| Oathweave | 2.1.1 |
| Emberpath | 2.0.4 |
| HiveMem | 1.4.1 |
| HiveSkills | 1.3.3 |
| Cindertrace | 0.2.2 |
| ChatterMost | 0.4.4 |
| Emberfold | 0.2.2 |
| Hive Registry image | 2.0.4 (application 1.1.0) |
| PostgreSQL runtime images | 17.11-3 and 18.6-3 |
| Redis runtime image | 8.2.10-2 |
| Qdrant runtime image | 1.18.3-3 |

HiveXUI 0.2.5, ingress 2.0.5 and the previously published document engine/codec remain compatible. Existing installations retain their product selection, credentials, agent enrollment and execution history.

## [2.4.2] - 2026-11-10

### Fixed

- Successful upgrades refresh an existing local Hive certificate-renewal service
  to the verified controller checkout. Renewal options and timer state are retained; customized,
  unsafe or unrelated units are not replaced. The launcher can retain the new checkout without
  requiring a manual edit of the renewal service.
  Unattended refresh honors the host's protected sudo-password file and sends its value only on stdin.
- Pin Magnus server, gateway and native host agent 2.3.4. The corrected standalone agent lock
  allows clean native installation with lifecycle scripts disabled. The 2.3.3 lock used by
  Hive 2.4.1 was inconsistent; upgrades safely retained the previous native agent on failure.
- Magnus now checks a clean installation of its actual packed agent before publication and
  on both supported Node versions, including a regression for development dependencies that
  remain validated when omitted from the installed runtime.

### Security

- All 18 pinned images passed on amd64 and arm64 with zero fixable HIGH/CRITICAL findings
  under the existing image-specific exception policy; no new exceptions were added. Unfixed
  upstream advisories remain: CVE-2023-2953, CVE-2023-45853, CVE-2025-69720, CVE-2026-119373, CVE-2026-119374, CVE-2026-119379, CVE-2026-16742, CVE-2026-24882, CVE-2026-41992, CVE-2026-53613, CVE-2026-53615, CVE-2026-54369, CVE-2026-6653, CVE-2026-74860, CVE-2026-76642, CVE-2026-76844, CVE-2026-78408, CVE-2026-78409, CVE-2026-78410, CVE-2026-85091, CVE-2026-86138, CVE-2026-86139, CVE-2026-86140, CVE-2026-86142, CVE-2026-86143, CVE-2026-86144, CVE-2026-9538.

## [2.4.1] - 2026-11-10

### Changed

- Pin HiveXUI 0.2.5 for canonical command-result status and initial Studio agent guidance.
- Pin Magnus server, gateway and native host agent 2.3.3, tracking Ardent 2.3.1.
- Pin Ardent Project Studio 0.1.1 with the published Magnus service contract and patched lint tooling.
- Publish ingress 2.0.5 with Caddy 2.11.9 and its matching checksum-pinned base.

- Refresh dependencies of the legacy Router workspace and its console build (Vite 8 and React
  plugin 6). Native install scripts stay explicitly versioned.

- Measure backup/recovery acceptance by phase and run it independently of Node verification.
  Presentation-only pull requests use a smaller real corpus; installer, shared, unknown, main
  and release changes retain the full corpus, with conservative fallback on classification failure.
  Both sizes retain ownership, failure recovery, rehearsals and both restore paths.
- Synthetic Compose failure cleanup is bounded and retains the original assertion; a forced
  coordinator stop fails the fixture instead of qualifying supervisor absence.
- Synthetic recovery writers stop gracefully; client readiness replaces fixed sleeps, and
  ownership checks share one disposable sudo host with the recovery driver.
- CI package setup uses authenticated HTTPS sources, bounded retries and download inactivity
  deadlines. Failed fixture builds expose package diagnostics; browser setup has a bounded deadline.

### Fixed

- Certificate renewal selects the exact tagged release when multiple signed releases share
  controller code. Untagged, incompatible and multiply tagged choices remain ambiguous;
  signature and source verification still apply. Compatible saved configuration pins are retained.

### Security

- All 18 pinned images passed the release scan on amd64 and arm64 with no fixable HIGH or
  CRITICAL findings under the existing image-specific exception policy. Unfixed upstream
  advisories remain: CVE-2023-2953, CVE-2023-45853, CVE-2025-69720, CVE-2026-119373,
  CVE-2026-119374, CVE-2026-119379, CVE-2026-16742, CVE-2026-24882, CVE-2026-41992,
  CVE-2026-53613, CVE-2026-53615, CVE-2026-54369, CVE-2026-6653, CVE-2026-74860, CVE-2026-76642,
  CVE-2026-76844, CVE-2026-78408, CVE-2026-78409, CVE-2026-78410, CVE-2026-85091, CVE-2026-86138,
  CVE-2026-86139, CVE-2026-86140, CVE-2026-86142, CVE-2026-86143, CVE-2026-86144, CVE-2026-9538.

### Next

- Pin the Magnus native agent bundle as `agentArtifacts` in the release, so the agent needs no
  host Node.js.
- A bring-your-own certificate for `magnus-agent install` on a host without Tailscale.
- Adding the Magnus agent port to an existing installation, as a reviewed configuration change.
- An Emberfold area in HiveXUI; Emberfold is reachable only through its API.

## [2.4.0] - 2026-11-09

### Added

- Guided full-node enrollment includes commands, managed cron and selected restricted web terminals.
  The installer reviews the scheduler boundary and can promote its Ardent-only nodes while retaining
  completed history and profiles. Native profile maintenance resumes after refusal; reruns recover
  interrupted pauses.
- Native agent setup configures the explicit restricted terminal account; full-node setup prepares
  cron only when the capability is selected. The standalone Ardent-only command remains available.
- Pins Magnus server, fleet gateway and host agent 2.3.2, and HiveXUI 0.2.4. The console exposes
  approved command timeouts and finite UTC cron creation, pause and resume with explicit expiry.
  Other product image pins remain those of Hive 2.3.0.

### Fixed

- Verified stopped rehearsal containers and networks are released after checks and before later
  upgrades, while restored data, archive receipts and protected diagnostics remain available.
  Retries retain finished prior attempts and restore fresh test stores.
- Restricted terminals retain PTY marker traversal under the native service umask, while keeping
  journals private and markers owner-only.
- Managed cron last-run status and bounded execution history come from verified scheduler
  occurrences, including earlier runs; uncertain results remain pending and legacy history is retained.
- The native agent listener forwards the exact managed-terminal claim and receipt routes.
  Full enrollment checks these routes with non-mutating validation requests before pausing profiles.
- Full enrollment prepares scheduler discovery before its final approval snapshot, so newly
  activated user helpers cannot invalidate the first review. Post-approval drift still holds enrollment.
- Native dependency failures report a bounded npm error code while keeping raw diagnostics private
  and retaining the previous agent.
- Local agent commands accept a protected sudo-password file for unattended enrollment and
  repair, using standard input only and retaining the interactive sudo prompt when no file is supplied.
  Completed enrollment reads back the repaired runtime before reporting its version and readiness.
- Upgrades verify signed product schema commands even when the storage format is unchanged.
  Pending writes require explicit approval bound to the plan, run first on isolated restored
  stores, and retain exact product-owned recovery evidence. Current schemas skip migration;
  missing consent is detected before shutdown. Failed journal writes cannot start a migration.
- Release candidates can promote to their stable release through the upgrade path; moving from
  stable to its earlier candidate still requires an explicit rollback.

### Migration impact

- Magnus applies two additive participant-claim migrations. Existing history, profiles and
  credentials are retained; full enrollment requires an exact approved review. The upgrade
  keeps the standard host-bound backup and isolated restore rehearsal before activation.

### Security

- All 18 pinned images passed the release scan on amd64 and arm64 with no fixable HIGH or
  CRITICAL findings. Unfixed upstream advisories remain:
  CVE-2023-2953, CVE-2023-45853, CVE-2025-69720, CVE-2026-119373, CVE-2026-119374,
  CVE-2026-119379, CVE-2026-16742, CVE-2026-24882, CVE-2026-41992, CVE-2026-53613,
  CVE-2026-53615, CVE-2026-54369, CVE-2026-6653, CVE-2026-74860, CVE-2026-76642,
  CVE-2026-76844, CVE-2026-78408, CVE-2026-78409, CVE-2026-78410, CVE-2026-85091,
  CVE-2026-86138, CVE-2026-86139, CVE-2026-86140, CVE-2026-86142, CVE-2026-86143,
  CVE-2026-86144, CVE-2026-9538

## [2.3.0] - 2026-11-09

### Added

- Guided local installation prepares Docker and controller tools with consent, activates new
  Docker group membership without logging out or changing the operator's primary group, creates
  the installation directory, and offers
  a Tailscale console certificate when the host is already configured for it. The optional local
  web terminal can prepare its own restricted account and dedicated key. After installation,
  setup offers certificate renewal and the Magnus host agent. Saved configurations, unattended
  installs and planning retain their existing behavior.
- Fresh single-host installations can review observed native-owner and service process evidence
  before enabling managed Ardent actions. Setup obtains live participant drain proofs and uses
  a separate generated reconciliation authority. Existing histories require independent review;
  node-wide commands, cron and web terminals remain excluded on an Ardent-only node.

### Fixed

- The Magnus host installer prepares a non-root native-runtime owner and its user services,
  preserves native settings on repair, and stages the exact Ardent dependency from the signed
  agent's lockfile so the console can offer Install package. Runtime installation stays explicit.
- Emberfold receives the certificate authority referenced by its outbound TLS environment.
- Setup no longer asks for a native agent runtime when the selected release offers none.
- The browser walkthrough returns from fullscreen Studio before visiting the next console page
  and preserves intermediate results during long reviews.

### Changed

- Pin Magnus 2.2.3 with verified TLS endpoint selection, IP-only certificate compatibility,
  automatic recovery from an unusable DNS endpoint and the native owner's npm cache repair.
- Pin HiveXUI 0.2.3 with the correct Studio readiness route, independent product access when
  a valid suite user has no Emberpath identity, and supported API-key metadata examples.
- Pin Emberpath 2.0.3 with per-key trace privacy accepted by its strict public metadata contract.
- Pin HiveSkills 1.3.2, whose catalog explicitly reports no promoted release instead of breaking
  client response validation.

### Security

- All 18 pinned images passed the release scan on amd64 and arm64 with no fixable HIGH or
  CRITICAL findings. Unfixed upstream advisories remain:
  CVE-2023-2953, CVE-2023-45853, CVE-2025-69720, CVE-2026-119373, CVE-2026-119374,
  CVE-2026-119379, CVE-2026-16742, CVE-2026-24882, CVE-2026-41992, CVE-2026-53613,
  CVE-2026-53615, CVE-2026-54369, CVE-2026-6653, CVE-2026-74860, CVE-2026-76642,
  CVE-2026-76844, CVE-2026-78408, CVE-2026-78409, CVE-2026-78410, CVE-2026-85091,
  CVE-2026-86138, CVE-2026-86139, CVE-2026-86140, CVE-2026-86142, CVE-2026-86143,
  CVE-2026-86144, CVE-2026-9538

## [2.2.0] - 2026-11-08

### Added

- An external Magnus: an installation configuration can name a Magnus control API that runs
  outside the installation, `"external": {"magnus": {"url": "https://magnus.example.com:4000"}}`
  (HTTPS, a DNS host name and an optional port), in place of the `magnus` component. Ardent Project
  Studio can then run on the console host without the component. Fresh setup registers the
  `hivexui-magnus` browser client, lists Magnus in the console's `runtime.json`, routes the ingress
  Magnus routes to the external URL (`MAGNUS_TRUST_FILE` verifies it against the ingress image's
  system trust store and on its own name; every other product keeps the suite authority), points
  Studio at it, and writes `config/.initializer/external-magnus.env` with the Oathweave issuer, key
  set, userinfo and identity links to add on that Magnus. Interactive setup asks for it when Magnus is
  not selected; `plan` and `doctor` show it, and host preflight checks the console host's routes to
  it. The Hive Registry records it as installed and `external`, so the console shows its section
  (Hive Registry 1.1.0, image `hive-registry:2.0.3`). It works on installations moved with
  `migrate-native` too, whose migration then adds the Magnus client and route; a
  `console.nativeListeners` entry for `magnus` is refused beside it. `deployment/FULL.md` lists the
  manual steps for an existing installation. An installation without an external Magnus generates
  the same files and Compose definition as before; its ingress configuration adapts to the same
  routes.
- `hive.sh console-clients add`: creates the HiveXUI browser clients of Magnus (the component or
  external) and Ardent Project Studio in an existing Oathweave store, and adds their permissions to
  `SUITE_ADMIN`, in one transaction inside the Oathweave container that refuses any other change.

### Fixed

- An upgrade that adds a component the installation's recorded storage formats predate, such as
  Ardent Project Studio on an installation set up before Studio existed, no longer stops with
  `Storage transition needs --allow-migrations`: a component that is not deployed yet and has no
  data starts at its release's format, as on a fresh install. Data without a recorded format is
  still refused without an explicit migration.

### Release

- Pin the Hive Registry 1.1.0 (`hive-registry` 2.0.3, which records an external product), and
  Magnus server, fleet gateway and host-agent package 2.2.1 (Ardent 2.3.0). Every other image is
  unchanged from 2.1.1, including Ardent Project Studio 0.1.0. Both architectures pass the image gate
  with no fixable HIGH or CRITICAL findings; unfixed distribution findings remain.
- No datastore format change for existing products. Existing installations use the reviewed upgrade
  plan, pre-change backup and restored-copy rehearsal; adding an external Magnus and Ardent Project
  Studio to an existing installation is the manual configuration change in `deployment/FULL.md`,
  followed by `hive.sh upgrade` and `hive.sh console-clients add`.

## [2.1.1] - 2026-11-08

The publisher key is unchanged: DER SHA-256 `c0d0665a70969f37c8f1cffbdcf8e54df13626f8dbd4b5759a7c44843d86d1b2`.

The tag `v2.1.0` was pushed before its signed manifest was committed, so its release check failed
and nothing was published. Release tags are never moved; 2.1.1 is the first release with these
changes.

### Added

- Ardent Project Studio (`ardentstudio`) as an optional product: its catalog entry (Studio section,
  `/studio`, `/api/ardentstudio`), release contract (`ardentstudio-v1`, offered only when the
  release inputs name its image and selected by no profile), fresh configuration with its
  Oathweave browser client, two machine clients for Magnus and HiveMem with generated secrets and
  their service links, the ingress route (prefix kept, no cookies, unbuffered streams, 404 when it
  is not installed), the interactive offer with the full profile, and its data volume in backups.
  An installation without it is unchanged.
- Magnus's HiveMem service identity: fresh setup with Magnus, HiveMem and Oathweave on one host
  declares the Oathweave machine client `magnus-hivemem` (audience `hivemem`, `admin:agents`,
  `workspaces:write` and the memory and session scopes Magnus grants Ardent agents) with a
  generated secret, links it in HiveMem as `magnus-ardent`, and gives Magnus the
  `MAGNUS_ARDENT_HIVEMEM_*` settings, so Ardent New Agent enrolls every agent in HiveMem and
  creates their `ardent-agents` workspace. When Magnus runs on another host, setup says so and
  configures none of it.
- Magnus's HiveSkills registry for Ardent skill installs: with HiveSkills selected, fresh setup
  writes `MAGNUS_ARDENT_HIVESKILLS_URL` (the registry's internal HTTPS address, trusted through the
  suite authority) into Magnus's environment.
- Magnus command reconciliation: fresh setup generates an independent
  `COMMAND_RECONCILIATION_SECRET` for Magnus, and `hive.sh magnus-agent install` copies it into
  each node agent's environment, refusing a key shorter than 32 characters. Existing installations
  add it by hand (`deployment/FULL.md`).
- Magnus browser routes for New Agent: its operation status and stream, `POST /ardent/agents`,
  operation resume and a profile's HiveMem enrollment. The ingress forwards `Last-Event-ID` to
  Magnus and removes `x-acting-subject` from browser requests.

### Fixed

- The ingress (`hive-ingress` 2.0.4) removes vulnerable go-jose v3 by upgrading Smallstep crypto to 0.92.0,
  pinning the upstream certificates compatibility commit and using go-jose v4.1.9. No local
  certificate authority or TLS configuration is changed.
- Upgrade the ingress's x/crypto pin past removal of the obsolete OpenPGP package (GO-2026-5932).
- Restored-peer rehearsals run a static native client with request data in protected JSON,
  avoiding JavaScript construction from session headers and retained attachment metadata.
- Fresh initialization reads machine-client secrets and the initial security-console password
  directly from protected files, keeping them out of subprocess arguments and shell traces.

### Release

- Pin Oathweave 2.1.0, HiveMem 1.4.0, HiveXUI 0.2.0 (the fullscreen Studio and the Magnus New Agent
  wizard), Magnus server, fleet gateway and host-agent package 2.2.0 (Ardent 2.2.1), the ingress
  2.0.4, and offer Ardent Project Studio 0.1.0 (`ghcr.io/cheftaco/ardent-studio`). Every other image
  is unchanged from 2.0.6. Both architectures pass the image gate with no fixable HIGH or CRITICAL
  findings; unfixed distribution findings remain.
- No datastore format change for existing products. Existing installations use the reviewed upgrade
  plan, pre-change backup and restored-copy rehearsal; adding Ardent Project Studio, Magnus's
  HiveMem identity and the command reconciliation key to an existing installation is a manual
  configuration change (`deployment/FULL.md`).

## [2.0.6] - 2026-11-07

The publisher key is unchanged: DER SHA-256 `c0d0665a70969f37c8f1cffbdcf8e54df13626f8dbd4b5759a7c44843d86d1b2`.

### Added

- `hive.sh --release latest` resolves the latest published suite release once and launches its
  matching tagged controller. Exact versions remain selectable, retained checkouts leave the
  original checkout untouched, and manifest signatures and controller digests remain enforced.
  API errors, dirty retained checkouts and publisher-key changes stop before setup.

### Security

- Keep Cindertrace collector secrets and secret-bearing JSON out of process arguments. Read credential files and JSON through files or stdin; test every `jq` invocation rather than sampling short-lived processes.
- Require a complete, integrity-bearing `npm-shrinkwrap.json` inside the signed Magnus agent tarball. Install the staged package with `npm ci --omit=dev --ignore-scripts` against the public registry, and check it before changing the installed agent. Unlocked packages from earlier releases are refused; publish a new locked agent artifact and a newly signed suite release before using this controller.
- Align legacy IAM workspace overrides and its lock with Hono 4.13.16 and `@hono/node-server` 2.1.6, retaining the SimpleWebAuthn 14.1.0 update. Test `text/ping` CSRF and raw request-target backslashes.

### Release

- Refresh the ingress with `golang.org/x/net` 0.62.0 (CVE-2026-78661) and the hardened Qdrant/PostgreSQL images with patched zlib (CVE-2026-76844 and CVE-2026-85091). Keep the datastore binaries and storage formats unchanged. Both architectures pass the image gate with no fixable HIGH or CRITICAL findings; unfixed distribution findings remain.
- Pin Oathweave 2.0.4 and Magnus server, fleet gateway and host-agent package 2.1.2. The dashboard artifact includes Next.js 16.4.5; the HTTP adapter is 2.1.6. Preserve the SimpleWebAuthn 14.1.0 fix.
- No datastore format or schema change relative to Hive 2.0.5. Existing installations use the reviewed upgrade plan, pre-change backup and restored-copy rehearsal. Native agent runtime artifacts remain external to this release.

## [2.0.5] - 2026-11-07

`releases/2.0.5.json` pins exactly the images and versions of 2.0.4 except Oathweave, now 2.0.3.
The controller is unchanged (`controllerSHA256` equals 2.0.4's), and so is the publisher key
(fingerprint `c0d0665a70969f37c8f1cffbdcf8e54df13626f8dbd4b5759a7c44843d86d1b2`).

### Security

- Oathweave 2.0.3 updates `@simplewebauthn/server` to 14.1.0, which fixes GHSA-2g3p-m8c9-hhwh:
  certificate revocation lists are processed only for attestation certificates that chain to a
  trusted anchor. Oathweave requests no attestation, but a passkey registration response can
  still carry an attestation certificate chain.
- Rescanned on 2026-11-07, the images have no CRITICAL or HIGH finding with a fix available, on
  linux/amd64 and linux/arm64, and their unfixed findings are exactly those listed for 2.0.4.

### Dependencies

- Oathweave (`services/hive-iam`): `@simplewebauthn/server` 14 (includes the fix for
  GHSA-2g3p-m8c9-hhwh), BullMQ 6, nanoid 6, dotenv 18, argon2 0.45, `@hono/swagger-ui` 0.6,
  Prisma 7.10, Hono 4.13.16 and `@hono/node-server` 2.1.6. argon2 0.45 renames the `Options`
  type to `HashOptions`; hashes keep the same encoding, and stored 0.43 hashes verify.
  BullMQ 6 processes audit jobs that BullMQ 5 queued. Both lock files (workspace and the
  standalone deployment lock) are updated together.
- Router: dotenv 18, Hono 4.13.16 and `@hono/node-server` 2.1.6. HiveSkills, HiveMem core and the
  IAM SDK: minor and patch updates.

## [2.0.4] - 2026-11-07

`releases/2.0.4.json` pins exactly the images and versions of 2.0.3 and now also the Magnus agent
package, `@hivemagnus/magnus-agent` 2.1.1 with its registry integrity
(`components.magnus.agentPackage`). The rest of the release is the controller. The publisher key
is unchanged (fingerprint `c0d0665a70969f37c8f1cffbdcf8e54df13626f8dbd4b5759a7c44843d86d1b2`).

### Security

- Rescanned on 2026-11-07, the images have no CRITICAL or HIGH finding with a fix available, on
  linux/amd64 and linux/arm64, and their unfixed findings are exactly those listed for 2.0.3.
- The ingress links `github.com/go-jose/go-jose/v3` v3.0.5 (GHSA-mgcc-cww5-fp2q,
  GHSA-4w3g-jfj2-cw2q, GHSA-vvm8-gf78-28g4; no patched v3 release). Its only importer in the
  build is `go.step.sm/crypto/jose`, through Caddy's PKI app (`caddypki`, the smallstep
  authority). The newest `smallstep/certificates` (v0.30.2) does not build with the
  `go.step.sm/crypto` release that moved to go-jose v4, so no update removes it yet. The suite's
  ingress never configures that app: its configuration has only the `http` and `tls` apps,
  certificates are loaded from files, there is no automation, internal issuer or `acme_server`,
  and the admin API is off, so the vulnerable parsing is not reachable.


### Added

- A fresh installation with Magnus can publish the Magnus agent API for host agents on its own
  port (`console.nativeListeners: [{"port": N, "component": "magnus"}]`, offered by interactive
  setup, off by default). The ingress serves it on the console bind address with the console
  certificate and its own route set: the agent and Hermes sync routes only, the agent
  credentials only, and the client address in `X-Forwarded-For`. Before this, a host agent on a
  fresh single-host installation had no route to Magnus, so the full profile's fleet could not
  have nodes. See [Magnus host agents](deployment/FULL.md#magnus-host-agents).
- `hive.sh magnus-agent install|status|remove` installs the Magnus agent on the Magnus host or
  another fleet host through the controller's transport. It checks Node.js against the agent's
  engines and, with consent, installs Node.js 24 from NodeSource's signed apt repository with a
  pinned key fingerprint; installs exactly the agent version the release pins, verified against
  the tarball integrity the release manifest now records (`components.magnus.agentPackage`,
  from the release inputs and checked against the registry when publishing); moves the node
  credentials into a root-only environment without printing them or passing them as arguments;
  sets up the agent's own upgradeable service; waits for Magnus to accept its first heartbeat;
  and offers to approve the host key for the web terminal. It is idempotent and upgrades in place.
- `hive.sh cindertrace-collector add ID --sources SOURCE[,SOURCE]`, `list` and `remove ID`
  provision the credentials Cindertrace collectors sign events with. A credential is generated
  on the Cindertrace host into an owner-only file and never printed; Cindertrace ingests while a
  collector exists, and only Cindertrace is recreated. Before this, a fresh installation could
  not receive security events without editing its digest-checked environment. See
  [sending security events](deployment/FULL.md#sending-security-events-to-cindertrace).
- `npm run check:release-docs` fails when an install example names anything but the newest
  signed release.
- CI runs the ingress transport acceptance, which now proves the agent port's allowlist, that
  forged identity headers on it have no effect and that the console port still refuses agent
  credentials.

### Fixed

- The online backup's pauses no longer grow with the data. An application was paused for the
  whole capture of its group, which included a snapshot of every Qdrant collection, a full copy of
  every SQLite database and the write of the Redis dump; on an installation with 80 collections
  and a few hundred MiB of SQLite, the memory and identity groups paused for many seconds, and
  clients with shorter timeouts saw errors. Now everything that can be taken while the application
  serves is taken first, and the pause only proves those copies current or brings what changed up
  to date:
  - Qdrant collections are snapshotted while serving, between two readings of each collection's
    version (its shards' operation numbers, queued updates, points, segments and configuration).
    While paused, only collections written or created since are snapshotted again. A Qdrant that
    reports no versions has every collection snapshotted while paused, as before.
  - SQLite databases are copied while serving. While paused, in one read transaction, a database
    unchanged since its copy is kept without being read again, and any other is compared with its
    copy and only what differs is written; a WAL database's log is copied with it and checkpointed
    into the copy afterwards. Files changed shortly before their copy are compared by content.
  - Redis forks its snapshot while the application is paused; the dump is written and collected
    after the pause.
  Each group still holds the state of one instant. The receipt now records each pause's steps
  (`steps`) and the work done before it (`staged`). The online backup acceptance seeds a data set
  of a real installation's size and fails when any pause exceeds a budget (2 s by default).
- A command that failed in its read-only checks (staging, storage compatibility, native and
  external preflight) left its transaction open, so `doctor` reported `incomplete-transaction`
  and every other plan was refused until the same plan succeeded. Nothing had changed on the
  host, so the transaction now closes as `aborted`, keeping its record; `doctor` treats it as
  closed and the next plan proceeds. From quiescence on, recovery is unchanged. See
  [when a command stops](deployment/README.md#when-a-command-stops-transactions-and-recovery).
- A host side that runs as root through `sudoPasswordFile` on an installation an ordinary account
  owns left root-owned archives, rehearsals, transactions and receipts that account could not
  read. Every host action now gives what it wrote back to the installation directory's owner,
  keeping modes; service data and root-owned installations, as on production hosts, are
  unchanged.
- The installation guide, README and deployment overview of 2.0.3 still installed 2.0.2.
- FULL.md now shows how to create the web terminal's restricted node account and gateway key.

## [2.0.3] - 2026-11-06

A controller release. `releases/2.0.3.json` pins exactly the images and versions of 2.0.2;
only `hive.sh` changes. The publisher key is unchanged (fingerprint
`c0d0665a70969f37c8f1cffbdcf8e54df13626f8dbd4b5759a7c44843d86d1b2`).

### Upgrading

- Upgrade any 2.0.2 installation that takes online backups: on a host whose host side runs as root
  (`sudoPasswordFile`, as production hosts use), every online backup of an installation with
  HiveMem failed in 2.0.2. It failed safely: every service kept serving and no archive was kept.
  `--stopped` backups were not affected. Run the upgrade from a checkout of `v2.0.3`; no option
  is needed even though the installation file still names an earlier release.

### Security

- Rescanned on 2026-11-06, the images have no CRITICAL or HIGH finding with a fix available, on
  linux/amd64 and linux/arm64. Since 2.0.2, the vulnerability database lists three more HIGH
  findings with no fix available upstream: CVE-2026-85091 (zlib1g) in every image on a Debian
  base, and CVE-2026-119374 and CVE-2026-119379 (libsqlite3-0) in `hive-postgres` and
  `hive-qdrant`. The other unfixed findings are those listed for 2.0.0.

### Fixed

- The online backup works when the host side runs as root. The directory it stages a Qdrant
  store's collection snapshots in, for the verification Qdrant that rebuilds the store, was
  created by the host side, so as root it was root's and owner-only; Qdrant, running as its
  service user, could not read the snapshots and stopped, and the backup reported that a snapshot
  helper could not start. The directory now belongs to the service user and stays private to it.
  Every other staging directory and file the online backup, rehearsal and restore mount into a
  product container already belonged to that product's service user.
- Commands use the checkout's own signed release when the installation file names a release this
  controller cannot run. An upgrade leaves the file unchanged, so from the new checkout `backup`,
  `upgrade` and `rollback` refused with `Signed release requires different controller source`
  unless given `--release`. The choice is reported, the file is never rewritten, `--release`
  still chooses, and `--manifest` uses that manifest's version.
- A migrated Emberpath signs in through Oathweave. It kept the native Router's
  `HIVE_ROUTER_AUTH_MODE=os`, which checks OS passwords with `pamtester`, which the product image
  does not have: its own password sign-in could never succeed and `check` reported auth-mode FAIL.
  Migration, and the next `hive.sh upgrade` of an installation migrated earlier, set `iam-oidc`
  when the native Router's Oathweave client is configured. Console access is unchanged: it uses
  Oathweave tokens, which Emberpath accepts in either mode.
- Interactive setup explains the console bind address: the default, 127.0.0.1, serves this host
  only.

### Added

- `npm run test:suite:online-backup:sudo` runs the online backup acceptance with the host side as
  root through `sudo -S` over SSH, the way production hosts run it, while every service runs as a
  non-root user; CI runs it. `scripts/suite/sudo-host.sh` provides that host for the distributed
  and native-migration rehearsals too.

## [2.0.2] - 2026-11-06

`releases/2.0.2.json` pins Oathweave 2.0.2, Emberpath 2.0.2 and HiveMem 1.3.2, which ship
together: they carry Emberpath's self-renewing HiveMem service credential. Every other image is
exactly as in 2.0.1: HiveSkills 1.3.1, HiveXUI 0.1.1, Magnus 2.1.1 (with the optional fleet
gateway), Cindertrace 0.2.1, ChatterMost 0.4.1, Emberfold 0.2.1, `hive-registry:2.0.2`,
`hive-ingress:2.0.2` and the hardened datastores. The publisher key is unchanged (fingerprint
`c0d0665a70969f37c8f1cffbdcf8e54df13626f8dbd4b5759a7c44843d86d1b2`). The controller also
backs up a running suite online, fixes the ingress keep-alive race behind occasional POST 503s,
checks console certificate names for real, and adds a guided single-host installation
([deployment/QUICKSTART.md](deployment/QUICKSTART.md)).

### Upgrading

- On an installation migrated with `hive.sh migrate-native` (2.0.0 or 2.0.1), run
  `hive.sh upgrade` to 2.0.2 **before the copied `HIVE_ROUTER_MEMORY_PROXY_TOKEN` expires**.
  Until the upgrade, the console's memory pages, memory agents in the actors list, and actor
  onboarding and rotation depend on that static token, and fail once it expires. The upgrade
  provisions the self-renewing credential with no other step; afterwards the token is only a
  fallback. Set the installation file's `release` to `2.0.2` (or pass `--release 2.0.2`) and
  run the upgrade from a checkout of the `v2.0.2` tag. Like every upgrade, it first takes a
  backup with the suite stopped.
- The products' own changes: Oathweave 2.0.2 creates installation-owned machine clients at
  startup (`IAM_MACHINE_CLIENT_SECRETS`), HiveMem 1.3.2 accepts linked Oathweave service
  identities (`HIVEMEM_OATHWEAVE_SERVICES_JSON`) and its image listens on all interfaces
  through `HIVEMEM_TS_CORE_HOST`, and Emberpath 2.0.2 renews its HiveMem token in-process and
  names itself on its admin port's fallback page. See each product's changelog.

### Security

- Rescanned on 2026-11-06 (`scripts/release/scan-suite-images.sh`), every pinned image has no
  CRITICAL or HIGH finding with a fix available, on linux/amd64 and linux/arm64. The accepted
  exceptions in `deployment/trivy/` are unchanged, and the unfixed findings are exactly those
  listed for 2.0.0, including in the three new product images.
- The service credential is scoped to HiveMem: an Oathweave confidential client limited to the
  client credentials grant, whose five-minute tokens carry the `hivemem` audience and cannot be
  exchanged for a HiveMem bearer token. Its secret is generated on the host and never printed.

### Added

- `scripts/install-prerequisites.sh` installs what `hive.sh` needs on Ubuntu 22.04 and 24.04 and
  Debian 12 and 13 (amd64, arm64): Docker Engine and the Compose plugin from Docker's apt
  repository, after checking its signing key, and the tools the controller and host scripts use.
  It shows its plan before changing anything, is safe to re-run, adds the operator to the
  `docker` group, can create the installation directory, and has `--check`, `--dry-run` and
  `--controller` modes. It refuses unsupported systems, snap Docker and rootless Docker.
- `scripts/console-certificate.sh` issues the console certificate with `tailscale cert`, owned
  by the operator with an owner-only key, checks any certificate the way the installer does, and
  renews it into a running installation, weekly from a systemd timer if asked.
- `hive.sh tls-refresh` installs a renewed console certificate into a fresh installation: it
  checks the files at `bootstrap.certificateFile` and `privateKeyFile`, copies them into the
  ingress, records them in the initialization receipt and restarts only the ingress.
  Repeating `install` keeps working afterwards. Without `--release` it uses the release that
  pins the checkout's own controller. `scripts/console-certificate.sh renew` and its weekly
  timer run it.
- [Install Hive on one host](deployment/QUICKSTART.md): a step-by-step guide from a bare host
  to a signed-in console, with every setup question, certificate choices, backups, upgrades,
  firewall notes, controller-over-SSH setup and common errors.
- Emberpath's HiveMem credential renews itself. `hive.sh migrate-native prepare`, `hive.sh upgrade`
  and `hive.sh install` declare an Oathweave machine client for Emberpath wherever it serves
  HiveMem-backed endpoints, with its secret generated on the host and never printed. Emberpath
  fetches five-minute `hivemem` tokens and renews them itself, so the copied native
  `HIVE_ROUTER_MEMORY_PROXY_TOKEN` no longer has to be renewed or refreshed: it remains only a
  fallback until it expires. A migrated 2.0.0 or 2.0.1 installation switches over on its next
  `hive.sh upgrade`. Requires Emberpath 2.0.2, HiveMem 1.3.2 and Oathweave 2.0.2.

### Changed

- `hive.sh backup` takes its archive while the suite keeps serving. No container stops or
  restarts: each application pauses only while its own stores are captured (on a hive-sized
  installation, about a second, and under four seconds for HiveMem with 81 vector
  collections), and its requests wait instead of failing. SQLite is copied with the online
  backup API, Redis with `BGSAVE`, Qdrant with per-collection snapshots, PostgreSQL with
  `pg_basebackup`, and files are copied while serving and brought up to date in the pause. Each
  store is rebuilt and verified by its own product image before the archive is written, and the
  archive is verified while the suite serves. The archive has the stopped layout, so `rehearse`
  and `restore` (including an earlier controller's) accept it, and stopped archives keep
  restoring. The receipt records `"mode": "online"` and every pause. `--stopped` keeps the
  previous behaviour. A failed backup resumes every service and keeps no archive. Upgrades and
  rollbacks still back up with the suite stopped. See `deployment/BACKUPS.md`.
- Tree digests, which every backup, rehearsal and restore computes, hash files in parallel. A
  datastore's preallocated sparse files can appear many times larger than they are, so this
  also shortens the stopped backup. The digests are unchanged.

- `hive-set-admin-password` accepts the protected token file as its only argument
  (`hive-set-admin-password FILE`), as well as `--token-file FILE`. A token value given as an
  argument is still refused.

### Fixed

- The console certificate name check never failed: `openssl x509 -checkhost` exits 0 when the
  name does not match, so a console certificate for another name passed setup and `doctor`.
  Setup and host preflight now use `openssl verify -verify_hostname` (or `-verify_ip`) and
  refuse it, naming the origin.
- Host preflight and setup name a missing tool, an unreachable Docker daemon or a missing
  Compose plugin, with the command that installs the prerequisites, instead of failing silently.
- `install` no longer prints "Review the plan, then run install" while it installs, and ends
  with the console origin, where the initial sign-in is, and the next commands.
- Interactive setup offers `/opt/ID` as the installation directory and asks again, with the
  command that creates it, when a local directory cannot be created; it asks for an SSH
  configuration file for an SSH target; before an install it connects to each SSH host and
  checks its directory; and a repeated setup offers to continue with the configuration it
  already wrote instead of asking every question and then refusing.
- The ingress no longer fails an occasional POST with `503 Service unavailable`. It kept idle
  upstream connections for Caddy's default of two minutes, while the products, all Node servers,
  close an idle keep-alive connection after five seconds. A request sent on a connection at the
  instant its backend closed it failed: a GET was retried on a new connection, but a POST, such as
  a memory write or search, was not. Clients saw it rarely, and more often under load, such as
  during an online backup. Every upstream transport now closes idle connections after two
  seconds (`keepalive 2s` in `deployment/Caddyfile`), and `npm run test:suite:ingress-keepalive`
  reproduces the race against the real ingress image.
- `hive.sh upgrade`, `rollback` and `adopt` install the release's Caddyfile wherever the
  installed one differs, keeping the previous file as `Caddyfile.previous`. Before, an
  installation that already had the Hive Registry route kept its Caddyfile, so the transport fix
  reaches existing and migrated installations with their 2.0.2 upgrade.
- The README and `deployment/README.md` install the current release, and
  `deployment/MIGRATE_NATIVE.md` documents the memory credential, the token-file argument and
  when `refresh-memory-token` is still needed. `deployment/BACKUPS.md` describes online backups.
- The restored-peer proof script validates and encodes the attachment ID it requests.

## [2.0.1] - 2026-11-06

A controller-only release. `releases/2.0.1.json` pins exactly the images and versions of 2.0.0;
only `hive.sh` changes. Rescanned on 2026-11-06, the images have no CRITICAL or HIGH finding
with a fix available, and their unfixed findings are those listed for 2.0.0.

### Added

- `hive.sh migrate-native refresh-memory-token` copies a renewed `HIVE_ROUTER_MEMORY_PROXY_TOKEN`
  from the native Router environment into the suite Emberpath and recreates it, without printing
  the value.

### Changed

- `hive.sh migrate-native verify` checks a live suite without failing on client writes: the
  preservation receipt of its cutover, the serving checks and the invariants no client changes.
  It writes `migration/live-verification.json` and no longer compares rows or vectors.
- A cutover started with 2.0.0 and not finished cannot be continued by this controller: roll it
  back, then run `prepare` and `cutover` again. A suite that a 2.0.0 cutover verified passes
  `verify`, which accepts that exact verification as its receipt.

### Fixed

- `hive.sh migrate-native cutover` no longer rolls back a busy installation. Verification compared
  the running suite with the copy taken when the native services stopped, so the writes of
  clients that reconnected in the seconds before it ran failed it: an Emberpath API key recording
  its use, and memory traffic and the memory worker changing vectors. Verification now has two
  phases. Preservation compares the migrated copy exactly (every row, password hash, signing key,
  the issuer, every vector and every Redis record) after the product migrations and before the
  suite starts, while no port is published and no product or memory worker runs. The serving
  checks then run while clients use the suite: ports, exact certificates, a machine token signed
  by the native key with the native issuer, native memory credentials on both ports, the signing
  keys and the native store bytes, and the credential rows, where a client may change only
  `ClientApiKey.lastUsedAt` and `updatedAt`. Rollback is unchanged. See
  `deployment/MIGRATE_NATIVE.md`.
- Verification no longer passes a store it could not read. A comparison that ran while Oathweave
  was writing could fail with `database is locked`, and that store was left out of the result
  unchecked. Readers now wait for the lock, and an unreadable store is a violation.

## [2.0.0] - 2026-11-05

The first Hive suite release. `./hive.sh --release 2.0.0` installs the core or full profile from
the signed manifest `releases/2.0.0.json`, which pins Oathweave 2.0.1, Emberpath 2.0.1, HiveMem
1.3.1, HiveSkills 1.3.1, HiveXUI 0.1.1, Magnus 2.1.1 (with the optional fleet gateway), Cindertrace
0.2.1, ChatterMost 0.4.1, Emberfold 0.2.1, the Hive Registry and the ingress by image digest. No npm
package is published for this release; the legacy npm packages stay on their 1.x line.

### Security

- Every image the 2.0.0 manifest pins has no CRITICAL or HIGH finding with a fix available, on linux/amd64 and linux/arm64 (`scripts/release/scan-suite-images.sh`). The product images drop npm, npx, corepack and apt from their runtime. The ingress is `hive-ingress:2.0.2`, Caddy 2.11.7 compiled with Go 1.26.10, `golang.org/x/net` v0.60.0 and go-jose v4.1.6, which fixes CVE-2026-78669 (HTTP/2 SETTINGS flood) and the other Go findings of the upstream 2.11.7 build. PostgreSQL, Redis and Qdrant ship as hardened suite images (`hive-postgres`, `hive-redis`, `hive-qdrant`); see `deployment/README.md`.
- Accepted exceptions, each scoped to one image in `deployment/trivy/`: go-jose v3 CVE-2026-116587 (no fixed release; only reachable through Caddy's PKI app, which the suite never enables) and, in `hive-qdrant`, pyo3 GHSA-36hh-v3qg-5jq4 and quinn-proto GHSA-4w2j-m93h-cj5j (listed in Qdrant's bundled SBOM but not linked into its binary).
- `hive-ingress:2.0.0` and `2.0.1` were published from `main` before these fixes and are not used by any release.
- HIGH and CRITICAL findings with no fix available upstream, as scanned on 2026-11-05:
  - Debian 12 base of every product image, `hive-registry` and `hive-redis`: CVE-2023-45853 (zlib, CRITICAL, will not be fixed), CVE-2026-76844 (zlib), CVE-2025-69720 (ncurses), CVE-2026-16742 (libsystemd0, libudev1), CVE-2026-41992 (gzip), CVE-2026-53613, CVE-2026-53615 and CVE-2026-78410 (util-linux), CVE-2026-54369 (libacl1), CVE-2026-9538 (perl-base); `magnus-server` and `cindertrace` also CVE-2023-2953 (libldap).
  - Debian 13 base of `hive-postgres` and `hive-qdrant`: CVE-2025-69720, CVE-2026-119373, CVE-2026-16742, CVE-2026-54369, CVE-2026-76642, CVE-2026-76844, CVE-2026-78408, CVE-2026-78409, CVE-2026-78410 and CVE-2026-9538; `hive-postgres` also CVE-2026-24882, CVE-2026-6653, CVE-2026-74860 and CVE-2026-86138 to CVE-2026-86144 (except CVE-2026-86141).
  - `hive-ingress`: CVE-2026-116587 (go-jose v3, see above). `hivexui`: none.

### Added

- Publish signed suite releases: `releases/X.Y.Z.json` with its Ed25519 signature and the publisher key `trust/publisher.pub`, built by `scripts/release/build-suite-manifest.mjs` from the service contracts in `scripts/suite/release-contracts.mjs` (which the developer proofs now share) and checked by `scripts/release/check-suite-release.sh`. The *Suite release* workflow publishes the suite images from `main` and the GitHub release from the tag. See `docs/RELEASING.md`.

- Add the Magnus fleet gateway as an optional suite component, `magnus-gateway`, with the ingress routes for the browser terminal under `/api/magnus/terminal/*`. It is off by default, and no release profile can select it. `bootstrap.magnusGateway.grantTerminalToInitialOperator` is the separate choice that lists `magnus:terminal` in the `hivexui-magnus` client, which a fresh install no longer does. `hive.sh magnus-trust` approves each node's host key with a fingerprint read on the node.

- Configure Magnus with `RESOURCE_ENROLLMENT_DASHBOARD_PARTICIPANT=absent` when no gateway is selected, so nodes can pass a resource drain.

- Route `GET /api/magnus/docs/openapi.json` to Magnus's public API document.

- Add `hive.sh migrate-native`, which moves an existing native installation onto the suite on its native ports with its issuers, keys, accounts and data, with `plan`, `prepare`, `cutover`, `verify` and `rollback`, and a one-use token for setting the administrator password. See `deployment/MIGRATE_NATIVE.md`.
- Add `backup-hive.sh --online`, a capture for rehearsals that never stops a service. It is not a coordinated recovery point.
- Add the Hive Registry, a mandatory container in every installation: a SQLite install catalog and read-only lookup API at `/api/registry`, written by `hive.sh` from the signed manifest and observed state. `hive.sh registry` looks up entries and manages externally managed products, `status` and `doctor` report drift, and upgrade and adoption add it to existing installations. Not related to the HiveSkills skills registry.

- Publish `ghcr.io/cheftaco/hive-registry` and `ghcr.io/cheftaco/hive-ingress` (linux/amd64 and linux/arm64) from the *Suite release* workflow. `publish.yml` now runs only for legacy `v1.*` tags and no longer builds them.

- Wire Magnus into the suite with HiveXUI as its console: an Oathweave browser client and explicit ADMIN link for the fresh operator, and an `/api/magnus` ingress mapping limited to Magnus's browser-facing routes that forwards no machine credential. `bootstrap.magnusConsoleOrigin` is removed, and a configuration that still sets it is refused with a clear message.

- Add `hive.sh install|upgrade --relax-auth-limits` for testing. It renders the setting for Oathweave, Cindertrace and ChatterMost, is part of the plan digest, and is reported as `authLimits` by the plan and `hive.sh status`.

- Document isolated temporary-account authentication forks and central public-client authorization without weakening existing-account acceptance or changing production identity.

- Verify immutable product-owned browser contract integration, native memory
  pagination and direct authorized incident summaries across the extracted console.

- Record candidate workflow parity, final browser contract checks, authenticated
  peer restores and native consumer acceptance with explicit installation gates.

- Report current native user-service state separately from historical acceptance, and rehearse real user-manager activation, stop/restart, authenticated work and ownership-checked cleanup.

- Verify immutable Skills list/view and scoped Chat adapter consumption with a separately selected public native Hermes messaging artifact, retaining protected profile bytes and explicit gateway supervision limits.

- Rehearse packaged native agent consumption of immutable Skills, scoped Chat WebSockets and the embedded Emberfold SDK in disposable HTTPS fixtures with source-preserving checkpoint recovery.

- Complete integrated native Codex acceptance through the signed Bash adapter and document existing-data rehearsal boundaries.

- Rehearse explicitly captured existing security and chat stores in isolated candidate containers, retaining native account IDs, archives and protected credentials with exact row/file integrity checks and online-backup consistency limits.

- Prepare optional exact Skills host mappings with publisher-verified immutable native clients, protected owner proposals and read-only Magnus readiness checks; incomplete enrollment remains held without activating mappings or dispatching jobs.

- Rehearse coordinated identity enrollment and native Hermes streaming with a
  separately scoped HiveMem plugin, preserving profile credentials through
  product-owned initialization, exact retry, backup and isolated restore.
- Bootstrap custom product selections without allocating unselected backend
  credentials; journal native profile setup before invoking product-owned writes.
- Expand fresh full-suite browser verification for security investigations,
  evidence, native chat sessions, attachments, WebSockets and unexpired revocation.

- Verify scoped native Codex Responses streaming through Emberpath, including
  compressed requests, aliases, protected profiles and cross-product rejection.
- Keep every product's native session cookies at its owning API; preserve bearer
  clients, streaming and chat WebSocket transport at shared HTTPS ingress.
- Rehearse a packaged native Ardent gateway with distinct scoped model and memory
  identities, private CA verification, preserved profiles and isolated recovery.
- Verify native artifact versions, bind extracted contents and credential files to
  retries, isolate launcher environments and record explicit product acceptance.
- Add native-agent acceptance and per-host status summaries; rehearse a packaged
  Magnus agent with verified TLS, heartbeat and an authenticated read-only job.
- Configure protected external-provider enrollment through standalone or suite
  ingress APIs, with interactive CA/credential references and explicit aliases.
- Verify actual Emberpath enrollment and inference after external HTTPS acceptance,
  followed by signed core bundle upgrade, compatible rollback and isolated recovery.
- Pin deployment input files through retries, migrations and activation, with
  explicit configuration revisions and release recovery fingerprints.
- Support protected per-host SSH configuration and rehearse two SSH inventories
  through interrupted activation, credential-drift refusal and isolated recovery.
- Add complete terminal core configuration, protected first-install bootstrap,
  scoped product account links and private initialization before ingress activation.
- Retain controller source/archive digests with release recovery artifacts.
- Exercise interactive and unattended core installation, four-product SSO,
  repeated execution, verified backup and isolated restoration on actual containers.
- Preserve sparse backups and fail immediately on any database integrity error;
  check SQLite WAL families through private copies and retain rehearsal dependencies.
- Isolate identity cookies at shared ingress while preserving native product sessions, streaming and WebSockets.
- Add disposable-account browser rehearsal support for consent, MFA, passkeys, recovery and step-up authentication.
- Separate unprivileged HTTPS ingress/static-console deployment candidate and
  disposable native/container SSO, resource API and protocol transport acceptance.
- Experimental shell suite controller with offline installation plans, signed
  release verification, constrained per-host Compose rendering and fail-closed
  activation. Candidate lifecycle and native-agent adapters include protected recovery
  receipts and isolated tests; production migration gates remain held.
- External-only inference endpoint verification and Emberpath provider enrollment.
  Reject obsolete managed-inference settings and manifests with migration guidance;
  preserve existing model resources and hold legacy inference projects before changes.
- Reproducible public product extraction with provenance hashes and an explicit
  ecosystem migration and workflow-parity ledger.
- Opt-in `test:e2e:fresh` command installs exact public npm packages for all four
  services, tests environment-configured model streaming and memory recall with
  the published SDK, checks Skills distribution and restart persistence, and
  removes its isolated installation, processes and containers automatically.
- Test-only settings `HIVE_FRESH_VERSION` and `HIVE_FRESH_REPORT_PATH`; provider
  settings reuse `HIVE_E2E_*`. No server configuration, migrations, compatibility
  ranges, production credentials or signing-key changes are required.

## [1.2.2] - 2026-11-02

### Security

- Require TLS 1.2 or newer for Python deployment, readiness and Redis backup connections.
  Router IAM/HiveMem HTTPS clients always verify certificates, including development loopback;
  keep legacy insecure-TLS switches false and configure the corresponding CA path instead.
- Return fixed queue failure messages instead of exception details, including older stored
  job errors; keep account identifiers and SSH diagnostics out of operator-tool output.
- Use linear URL normalization and backup path classification, constrain the test registry's
  redirects to public npm, and separate executable test fixtures from their JSON data.
- No datastore migrations, new required server env names, wire schema changes or secret/key actions.
  The legacy TLS switches remain recognized; they no longer disable certificate verification.

### Added

- Environment-configured `deploy:npm` for existing independent systemd/npm installations, with
  exact bundle/engine checks, verified off-host backups, guarded code switching, automation
  opt-outs, durable host receipts and required live provider streaming/memory-recall cleanup.
- Optional operator-tool configuration `HIVE_NPM_DEPLOY_TARGETS`; existing `DEPLOY_*` and
  `HIVE_E2E_*` values provide SSH, credentials and the model provider. No server env names were
  removed or made required, and no migration, wire-format or secret/key changes are introduced.
- Keep staged runtime directories readable by the original service accounts under the worker's
  restrictive umask. Preservation checks allow provider-health telemetry changes while still
  rejecting changes to provider configuration or credentials.

### Migration impact and compatibility

- No new migrations; minimum upgrade-from versions and data/wire compatibility ranges are unchanged.
  Existing configurations, credentials and signing keys require no migration or rotation.
- The launcher and all four servers are released together as 1.2.2. Unchanged SDKs remain at 1.0.3.

## [1.2.1] - 2026-11-02

### Fixed

- Accept reordered npm registry JSON keys during fresh installation and staged upgrades, while still rejecting changed manifests and package integrity.
- Wait for the complete public npm release bundle and verify tarball integrity before building release images.

### Migration impact and compatibility

- No new migrations, required/optional/removed environment names, wire changes or secret/key actions.
  Migration impact remains fast; minimum upgrade-from versions and data compatibility are unchanged.
- The published 1.2.0 launcher can bootstrap from its unchanged public tarballs with `init --from DIR`;
  enrolled 1.2.0 installs should upgrade using the complete 1.2.1 tarball bundle with `upgrade --from DIR`.
  See UPGRADING.md for exact commands.

## [1.2.0] - 2026-11-01

### Added

- Hive 1.2 managed release bundles, versioned npm runtimes, explicit adoption, whole-stack
  upgrade/rollback, verified native-store backups, recovery receipts and migration planning.
- Read-only JSON checks and release/compatibility metadata across all server packages;
  owner-only upgrade coordinator, console upgrade review/apply and update notices.
- Public-npm-to-packed upgrade/restore CI on Node 24 and 26, including old SDKs and tokens.
- Non-root multi-platform server images with provenance/SBOMs, exact/minor/major channels,
  and enrolled Compose startup gates with recovery to recorded image digests.

### New environment variables

- Optional, default off outside managed setup: `HIVE_AUTO_MIGRATE`, `HIVE_UPDATE_CHECK`,
  `HIVE_AUTO_UPGRADE`, `HIVE_UI_UPGRADE`, `HIVE_COMPOSE_UPGRADE_SUPERVISOR`.
- Optional coordinator policy: `HIVE_AUTO_UPGRADE_POLICY`, `HIVE_AUTO_UPGRADE_WINDOW`,
  `HIVE_AUTO_UPGRADE_TIMEZONE`, `HIVE_BACKUP_DIR`, `HIVE_UPDATE_REGISTRY`.
- Internal managed wiring: `HIVE_MANAGED_PROJECT`, `HIVE_COORDINATOR_SOCKET`.
- No new required secrets and no removed environment names. Managed initialization explicitly
  enables migrations/checks; unattended application stays off. Images enable backed-up migrations.

### Migration impact and compatibility

- Minimum tested adoption: launcher/Skills 1.1.0 and IAM/Router/HiveMem 1.0.3. Existing IAM
  SQL/checksums are preserved; format adoption is fast and does not destructively convert data.
- Startup no longer silently applies pending migrations without explicit opt-in. Explicit IAM
  migration does not provision signing keys, users or clients. Edited migration history fails closed.
- Wire formats remain compatible with existing 1.x consumers and SDK 1.0.3. Unknown peer versions
  warn. Old IAM code cannot accept unknown future migrations; incompatible rollback requires an
  explicitly reviewed data restore. No secret/signing-key rotation or regeneration is required.
- Launcher and all four servers move to 1.2.0; unchanged SDKs remain 1.0.3.

## [1.1.0] - 2026-11-01

### Added

- Launcher support for optional Hive Skills: install/configure/start, TLS and private state,
  Router integration, OS/PAM administration, status/doctor, and dependency-ordered shutdown.
  `--services all` includes Skills; the default three-service setup remains compatible.
- Skills `env-schema` and read-only `check` commands for launcher integration.
- Public `@hivemagnus/hive-skills` server package with a CLI, explicit environment-file loading,
  Hermes distribution scripts, bundled seed source, and fresh-install CI coverage.
- A migration runbook for existing systemd installations using pinned public npm packages.
- `npm run test:e2e:model`: environment-configured real-provider verification covering ordinary
  inference, streaming, SDK memory recall, authentication, traces and cleanup, with private reports
  and network-free regression tests.

### Changed

- Launcher and Skills packages are 1.1.0; unchanged servers/SDKs retain their versions.
  Release tags match the launcher, and publishing skips versions already on npm.
- Launcher-managed servers trust the generated local CA unless the user supplies a CA override.

### Fixed

- Skills resolves its deployment helper and bundled seed source from the installed package,
  and explicit initial seeding promotes the bundled release to the stable channel.
- Full-state backups retain systemd drop-ins and the active npm runtime's manifest and lockfile,
  so isolated recovery preserves service overrides and the inputs needed to reinstall code.

## [1.0.3] - 2026-10-31

### Fixed

- **Memory SDK**: context helpers preserve the server's formatted recall content, citations and
  token budget, and support nested retrieval records alongside legacy flat memories. Real model
  prompts no longer lose retrieved facts as `Memory: undefined`.
- **Router authentication**: client-key expiry in metadata is enforced, including existing keys
  without a database expiry. Expired or malformed metadata expiry fails closed.

## [1.0.2] - 2026-10-31

### Fixed

- **Hive console**: a fresh Router no longer appears degraded solely because the optional
  security exporter has not loaded IAM keys yet. The key-cache diagnostic remains visible,
  and aging or expired cached keys still degrade the Router status.

## [1.0.1] - 2026-10-31

### Added

- The Hive IAM server is published as the Docker image `ghcr.io/cheftaco/hive-iam-server`
  (`linux/amd64` and `linux/arm64`, with build provenance and an SBOM). The Compose example can
  run it instead of building (`IAM_IMAGE`), and `npm run check:iam-compose` runs that example end
  to end.

### Fixed

- **Privacy and authentication**: IAM access logs omit query strings; launcher diagnostics
  omit URL credentials, queries and fragments, and env quoting errors omit rejected values.
  Router strips credential-like caller headers before forwarding to providers and redacts them
  in traces. HiveMem rejects malformed JWT claims and returns safe JSON parse errors while
  continuing to accept legacy tokens that omit optional claims. Skills rejects malformed
  session signatures without a server error and updates its Hono server adapter.

- **Hive console**: opening a memory no longer fails to load its conflicts with
  `422 content is required`. The console now sends the memory's content, workspace, scope and type,
  as HiveMem's conflicts API expects.

## [1.0.0] - 2026-10-30

The first public release.

### Added

- **Hive Router**: an OpenAI-compatible model gateway with provider capability discovery,
  adaptive and objective-based routing, streaming-aware failover, per-key quotas, tracing, and the
  unified Hive console.
- **Hive IAM**: an OAuth 2.0 / OIDC identity service with users, roles, service accounts, scoped
  client credentials, audit logging, and secret rotation. Callers can only grant roles and
  permissions they hold, and can only manage accounts with no more access than they have; only
  `SUPER_ADMIN` can grant `SUPER_ADMIN` or change sign-in clients.
- **HiveMem**: a long-term memory API backed by Qdrant, with filtered semantic search, a knowledge
  graph, temporal queries, historical reads, consolidation and reasoning jobs, webhooks, and peer
  conclusions.
- **Hive Skills**: a checksummed skills registry for Hermes Agent.
- npm packages under the `@hivemagnus` scope:
  - `@hivemagnus/hive`, the `hive` launcher (`npx @hivemagnus/hive init`, then `hive start`). It
    installs the server packages on demand after asking, writes an env file per service with
    generated secrets and the wiring between them, creates a local CA and TLS certificate, finds
    or starts Qdrant and Redis (in Docker, after asking), and runs the servers in dependency order
    with health checks. `hive status`, `hive doctor` and `hive install` check and upgrade the setup.
  - `@hivemagnus/hivemem-server`, `@hivemagnus/hive-router` (with the Hive console bundled) and
    `@hivemagnus/hive-iam-server`. Each server command can `start`, `check` its configuration and
    dependencies, print an `env-schema`, and load settings with `--env-file`. The IAM server runs
    its database migrations and creates the first admin account on first start; a Docker image and
    a Compose example with Redis are in `services/hive-iam/apps/iam-core`.
    `hivemem-server issue-token` mints HiveMem access tokens, such as the Router's
    `HIVE_ROUTER_MEMORY_PROXY_TOKEN`.
  - `@hivemagnus/hivemem-sdk` and `@hivemagnus/hive-iam-sdk`, TypeScript SDKs for HiveMem and Hive
    IAM.
- Node.js 24 and Node.js 26 are supported.

### Notes

- Without explicit paths, the servers keep their data in `${HIVE_HOME:-~/.hive}/<service>`.
- HiveMem refuses to start if Qdrant is unreachable. Set `HIVEMEM_TS_PERSISTENCE=memory` to opt in
  to volatile in-memory storage.
- The Router and IAM servers use native add-ons (`better-sqlite3`, and `argon2` for IAM) whose
  install scripts npm 12 blocks by default. The `hive` launcher allows them; when installing a
  server yourself, pass `--allow-scripts=better-sqlite3,argon2` to `npx` or `npm install -g`, or
  list them under `allowScripts` in your project's `package.json`.

[2.0.0]: https://github.com/HiveMagnus/Hive/releases/tag/v2.0.0
[1.0.1]: https://github.com/HiveMagnus/Hive/compare/v1.0.0...v1.0.1
[1.0.0]: https://github.com/HiveMagnus/Hive/releases/tag/v1.0.0
