# Upgrading Hive

A suite installation upgrades to a newer signed release with the release's own controller:

```bash
./hive.sh upgrade --config ~/.config/hive/ID/installation.json --release X.Y.Z
```

The launcher checks out and verifies the tagged controller of that release. The upgrade prints its
plan, takes a verified pre-change backup and rehearses data changes on a copy before activation.
Moving from 2.x to 3.x with existing PostgreSQL stores also needs `--allow-migrations`, described
below, and so does moving an installation with Emberpath or HiveSkills from a release before
3.4.0 to 3.4.0 or later, an installation with Embermend from a release before 3.6.0 to 3.6.0 or
later, an installation that runs Magnus from a release before 3.8.0 to 3.8.0 or later, and every
installation moving from a release before 3.14.0 to 3.14.0 or later (Emberpath 2.6.0's data
format; see [Suite 3.14.0](#suite-3140-ardent-execution-recovery-lineage-and-artifact-transfer-v2)),
an installation with a suite-managed Magnus (the full profile) moving from a release before
3.14.2 to 3.14.2 or later (one Magnus migration; see
[Suite 3.14.2](#suite-3142-magnus-335-agent-definitions-and-ardent-321)), and every installation
moving from a release before 3.15.0 to 3.15.0 or later (Oathweave 2.6.0's and HiveSkills 1.11.1's
data formats; see [Suite 3.15.0](#suite-3150-product-security-round)), and an installation with
a suite-managed Magnus moving from a release before 3.15.2 to 3.15.2 or later (one Magnus
migration; see [Suite 3.15.2](#suite-3152-emberpath-client-keys-for-agents-and-step-up-only-before-a-change)), and
every installation moving from a release before 3.17.0 to 3.17.0 or later (HiveSkills 1.12.0's data
format; see [Suite 3.17.0](#suite-3170-hiveskills-format-6-cindertraces-magnus-inventory-and-embermend-jobsrecover)), and
every installation moving from a release before 3.23.0 to 3.23.0 or later (Oathweave 2.10.0's key
store; see [Suite 3.23.0](#suite-3230-product-security-releases-the-oathweave-key-store-and-signed-backups)). An
installation that runs Magnus moves to 3.9.0 or later (Magnus 3) from 3.8.1 only, after its nodes
have their keys; see [Suite 3.9.0](#suite-390-magnus-301-node-keys-only). An installation that runs
Magnus moves to a release pinning Magnus 4.0.0 only from one whose Magnus is 3.7.0 or later (suite
3.17.1; 3.17.0 is withdrawn); see [Magnus 4.0.0](#magnus-400-from-3180). A failed or uncertain step
holds its transaction for recovery, as described in
[when a command stops](deployment/README.md#when-a-command-stops-transactions-and-recovery); never
delete transaction or runtime receipts to force another attempt. See also
[the upgrade procedure](deployment/QUICKSTART.md#8-upgrade).

## GitHub repository move

Update a development clone with `git remote set-url origin https://github.com/HiveMagnus/Hive.git`.
The launcher accepts existing signed release caches from before the move and fetches new ones
from HiveMagnus. Existing installations need no configuration or data migration for this move.

Newly signed releases may select the HiveMagnus GHCR images. Keep the original signed
release and its image locations available for backups and rollbacks.

## Suite 3.25.2: Magnus 4.5.4 and optional Hermes health

New installations with Magnus use the 4.5.4 server, fleet gateway and host agent package.
An upgrade from 3.25.1 requires no migration approval.

```bash
./hive.sh plan --config ~/.config/hive/ID/installation.json --release 3.25.2
./hive.sh upgrade --config ~/.config/hive/ID/installation.json --release 3.25.2
./hive.sh post-upgrade --config ~/.config/hive/ID/installation.json --release 3.25.2
```

Set `MAGNUS_HERMES_EXPECTED=true` in the Magnus agent's service environment on nodes expected
to run Hermes. The default skips the Hermes CLI health check.

## Suite 3.25.1: ingress, Node runtime and Magnus 4.5.3

Hive Ingress 2.0.9 and the Hive Registry 1.8.3 image use updated build and runtime bases.
Magnus 4.5.3 refreshes the production dependency locks for the server, fleet gateway,
dashboard and host agent. From 3.25.0, this release requires no migration or new setting.

```bash
./hive.sh plan --config ~/.config/hive/ID/installation.json --release 3.25.1
./hive.sh upgrade --config ~/.config/hive/ID/installation.json --release 3.25.1
```

Run `./hive.sh post-upgrade` for the matching Magnus 4.5.3 host agent. Existing upgrade
requirements apply when starting before 3.25.0, including external token verifier compatibility
and `--allow-migrations` for selected Embermend and ChatterMost installations crossing that release.

## Suite 3.25.0: scale fixes for Hive products

**Identity.** Oathweave 2.10.1 keeps ordinary access tokens in their existing format. When a
token would exceed its transport budget, it issues signed compact grants without dropping
roles or permissions. All resource servers pinned by this suite understand both formats.
Before upgrading an issuer, upgrade every separately operated resource server or SDK
consumer that accepts its tokens. The suite controller stops the existing managed services
before starting their replacements. After a rollback to an older suite, get fresh access
tokens or sign in again if a service still sees a compact token.

**Data.** Installations with suite-managed Embermend or ChatterMost need `--allow-migrations`
to create their paging indexes. Retain the verified pre-upgrade backup. ChatterMost's PostgreSQL
rollback mirror is assembled at clean shutdown by default. A rollback to a ChatterMost
version that reads its entire history from the legacy document still needs a current mirror
that fits PostgreSQL's JSONB limit. Follow the [backup and restore notes](deployment/BACKUPS.md)
before attempting a rollback across a datastore format change.

```bash
./hive.sh plan --config ~/.config/hive/ID/installation.json --release 3.25.0
./hive.sh upgrade --config ~/.config/hive/ID/installation.json --release 3.25.0
```

Add `--allow-migrations` if suite-managed Embermend or ChatterMost is installed. If upgrading from before
3.23.0, also follow [the 3.23.0 upgrade notes](#suite-3230-product-security-releases-the-oathweave-key-store-and-signed-backups).
Run `./hive.sh post-upgrade` for the matching Magnus 4.5.2 host agent. Its managed profile
packages pair Ardent 3.10.1 with the reviewed Lucent 0.3.1 extension.

**Registry diagnostics.** If 3.24.0 reported `catalog-mismatch` after an image was rebuilt
under the same version, compare the running images with the signed manifest. Registry 1.8.1
selected the lowest recorded digest for a version. Registry 1.8.3 returns every recorded image
for each requested version, and the controller checks the full catalog before reporting a mismatch.

## Suite 3.24.0: pruned migration copies and larger Registry answers

3.24.0 pins Hive Registry 1.8.1 (image 2.0.19) and changes the controller. Every other product pin
is that of 3.23.3.

**From 3.23.x** the upgrade needs no `--allow-migrations`: no product migrates data, and no
setting is new, renamed or removed. A code-only `./hive.sh rollback` to 3.23.3 is possible; the
Registry's store is unchanged.

```bash
./hive.sh plan    --config ~/.config/hive/ID/installation.json --release 3.24.0
./hive.sh upgrade --config ~/.config/hive/ID/installation.json --release 3.24.0
```

From 3.23.0, everything in [the notes for 3.23.1](#suite-3231-magnus-can-renew-hivemem-identities-it-did-not-enroll)
applies too; run `./hive.sh post-upgrade` afterwards for the Magnus 4.5.1 host agent. **From
3.21.3 or 3.22.x** the upgrade crosses 3.23.0 in the same step: follow
[Suite 3.23.0](#suite-3230-product-security-releases-the-oathweave-key-store-and-signed-backups)
with 3.24.0 as the release (`--allow-migrations` is required).

**What you get:**

- **Old product migration copies are pruned.** Every product migration keeps a verified copy of
  that product's store in its data directory, and until now nothing removed them, so every later
  backup carried them. `backups list` and `backups prune` now show them as `migration-copy`, and
  `prune --apply` and the daily prune remove one once it is older than `keepDays` and a newer
  restorable pair is kept. Run `./hive.sh backups prune` after the upgrade to see what it would
  free. See [product migration copies](deployment/BACKUPS.md#product-migration-copies).
- **Larger Registry answers and diagnostics.** Registry writes, host diagnostics, JSON `status` and
  `doctor` reports, support bundles and `skills-prepare` hand their data on through files and
  streams, so data over Linux's 128 KiB argument limit no longer stops them. `status` and `doctor`
  also ask the Registry only for the versions the active manifests pin (Hive Registry 1.8.1 serves
  them; with an older Registry they read the full catalog, as before).

**Rolling back to 3.23.3** keeps every pruned copy pruned and returns `backups prune` to leaving
migration copies alone.

## Suite 3.23.3: status and doctor on a long Registry history

3.23.3 changes the controller only. Every product pin is that of 3.23.2.

**From 3.23.0, 3.23.1 or 3.23.2** the upgrade needs no `--allow-migrations`: no product migrates
data, and no setting is new, renamed or removed. A code-only `./hive.sh rollback` to 3.23.2 is
possible.

```bash
./hive.sh plan    --config ~/.config/hive/ID/installation.json --release 3.23.3
./hive.sh upgrade --config ~/.config/hive/ID/installation.json --release 3.23.3
```

From 3.23.0, everything in [the notes for 3.23.1](#suite-3231-magnus-can-renew-hivemem-identities-it-did-not-enroll)
and [3.23.2](#suite-3232-merge-an-old-hivemem-identity-into-a-live-one) applies too; run
`./hive.sh post-upgrade` afterwards for the Magnus 4.5.1 host agent. From 3.23.1, the HiveMem 1.15.1
notes of 3.23.2 apply. **From 3.21.3 or 3.22.x** the upgrade crosses 3.23.0 in the same step:
follow [Suite 3.23.0](#suite-3230-product-security-releases-the-oathweave-key-store-and-signed-backups)
with 3.23.3 as the release (`--allow-migrations` is required).

**What you get: `status` and `doctor` work however long the Registry's history grows.** The Hive
Registry keeps each product's version history, so its product list grows with every recorded
release. Once that list passed 128 KiB, the Linux limit for one command-line argument, `status`
and `doctor` stopped with `jq: Argument list too long`. The controller now hands that JSON to
`jq` through files, in the Registry report and in the completion check of install, upgrade,
rollback and adoption, which passed it the same way. Backups, pruning and the products themselves
were not affected.

**Rolling back to 3.23.2** brings back the old controller, and with it the failing `status` and
`doctor` on such an installation.

## Suite 3.23.2: merge an old HiveMem identity into a live one

3.23.2 pins HiveMem 1.15.1. Every other pin is that of 3.23.1, and the controller is the same.

**From 3.23.0 or 3.23.1** the upgrade needs no `--allow-migrations`: no product migrates data, and
no setting is new, renamed or removed. A code-only `./hive.sh rollback` to 3.23.1 is possible.

```bash
./hive.sh plan    --config ~/.config/hive/ID/installation.json --release 3.23.2
./hive.sh upgrade --config ~/.config/hive/ID/installation.json --release 3.23.2
```

From 3.23.0, everything in [the notes for 3.23.1](#suite-3231-magnus-can-renew-hivemem-identities-it-did-not-enroll)
applies too; run `./hive.sh post-upgrade` afterwards for the Magnus 4.5.1 host agent. **From
3.21.3 or 3.22.x** the upgrade crosses 3.23.0 in the same step: follow
[Suite 3.23.0](#suite-3230-product-security-releases-the-oathweave-key-store-and-signed-backups)
with 3.23.2 as the release (`--allow-migrations` is required).

**What you get: an agent's old memories can join its current identity.** An Ardent profile that
was given a new HiveMem identity (for example by **Enable HiveMem**, in Magnus's workspace) no
longer sees the memories of the identity it used before. HiveMem's offline `rename-agent` command
can now merge the old identity into the new one without disturbing the new one's credentials:

- The target keeps its agent record and credential state, so the profile's credential keeps
  working and the operator that renews it (such as Magnus) keeps renewing it.
- `--move-workspace FROM:TO` moves the merged records into the target's workspace. The target must
  be a member of `TO`.
- The old ID keeps a disabled record, and tokens issued for it are refused.

HiveMem must be stopped for the applying run. Take a backup first: there is no undo except a
restore. On the HiveMem host, from the installation directory:

```bash
sudo docker compose -f compose.json run --rm --no-deps hivemem rename-agent \
  --from OLD_ID --to NEW_ID --allow-existing-target --move-workspace default:WORKSPACE_ID --dry-run
sudo docker compose -f compose.json stop hivemem
sudo docker compose -f compose.json run --rm --no-deps hivemem rename-agent \
  --from OLD_ID --to NEW_ID --allow-existing-target --move-workspace default:WORKSPACE_ID
sudo docker compose -f compose.json run --rm --no-deps hivemem rename-agent --from OLD_ID --to NEW_ID --verify
sudo docker compose -f compose.json start hivemem
```

Check the dry run before applying: the target record kept with its generation and deadline, the
counts per workspace before and afterwards, and no `problem:` line. Give the same flags to the
applying run; a merge applied without `--move-workspace` cannot move the records afterwards.

**Rolling back to 3.23.1** keeps a merge that was applied; HiveMem 1.15.0 reads the merged data as
it is.

## Suite 3.23.1: Magnus can renew HiveMem identities it did not enroll

3.23.1 pins HiveMem 1.15.0 and Magnus 4.5.1 (server, fleet gateway and host agent). Every other
pin is that of 3.23.0, and the controller is the same.

**From 3.23.0** the upgrade needs no `--allow-migrations`: no product migrates data, and no
setting is new, renamed or removed. A code-only `./hive.sh rollback` to 3.23.0 is possible (see
the last paragraph for what it undoes).

```bash
./hive.sh plan    --config ~/.config/hive/ID/installation.json --release 3.23.1
./hive.sh upgrade --config ~/.config/hive/ID/installation.json --release 3.23.1
./hive.sh post-upgrade --config ~/.config/hive/ID/installation.json --release 3.23.1
```

**From 3.21.3 or 3.22.x** the upgrade crosses 3.23.0 in the same step. Follow
[Suite 3.23.0](#suite-3230-product-security-releases-the-oathweave-key-store-and-signed-backups)
from its first line to its last, with 3.23.1 as the release: `--allow-migrations` is required,
the way back is the pre-upgrade backup, and what it says about the Magnus 4.5.0 host agent holds
for the 4.5.1 agent you then install.

**Host agents move to 4.5.1 in version only.** `./hive.sh post-upgrade` from the new checkout
installs the Magnus 4.5.1 host agent. It is the 4.5.0 agent under a new version number: all
Magnus packages share one version, and only the server changed. Until an agent is moved, Magnus
shows it as one version behind; move the agents of your other nodes whenever it suits you.
Ardent stays 3.10.0 and the reviewed Lucent 0.3.0, so there is no Ardent package to update.

**What you get: Magnus renews HiveMem identities it did not enroll.** An Ardent profile that got
its HiveMem agent before New Agent existed, or outside Magnus, keeps that agent, because its
memories belong to it. Until now Magnus could not renew such an agent's credential (HiveMem
answers `403` to an operator that did not enroll the agent, as the notes for 3.23.0 say), and
**Enable HiveMem** would give the profile a new, empty identity beside it. With this release a
HiveMem administrator hands the renewal to Magnus, once for each such agent:

1. Read Magnus's operator string, on the Magnus host. It is an identifier (the issuer of
   Magnus's HiveMem credential, a colon and its local ID), not a credential:

   ```bash
   sudo docker compose -f DIRECTORY/compose.json exec magnus magnus-server ardent hivemem operator
   ```

2. Ask Magnus what it would record, without recording it. `--expires-at` is the deadline of the
   credential the profile holds now. The answer includes the assign request for the HiveMem
   administrator:

   ```bash
   sudo docker compose -f DIRECTORY/compose.json exec magnus magnus-server ardent hivemem adopt \
     NODE PROFILE --agent AGENT_ID --workspace WORKSPACE_ID \
     --expires-at 2027-01-02T03:04:05Z --dry-run
   ```

3. As a HiveMem administrator, send that request to HiveMem
   (`POST /v1/actor-credentials/OPERATION_ID`). It issues no credential and changes no permission:

   ```json
   {"action":"assign","agent_id":"AGENT_ID","operator":"OPERATOR","workspace_id":"WORKSPACE_ID"}
   ```

4. Run the command of step 2 again without `--dry-run`. Magnus records the profile for its
   renewal job, audits `ardent.hivemem.adopt`, and sends nothing to the node. The first renewal
   is due halfway between the credential's issue time (`--issued-at`, by default now) and its
   deadline.

What to know before you adopt an identity:

- Magnus refuses, and records nothing, unless the node is managed and has the profile, the
  profile reports HiveMem ready with exactly this agent and workspace, Magnus does not already
  renew the profile as another identity (or this identity for another profile), and HiveMem is
  1.15.0 or later.
- Magnus cannot see whether the administrator made the assignment. Without it the first renewal
  fails, raises `ardent.hivemem.renewal_failed` and is retried; the profile keeps the credential
  it has until its deadline.
- A renewal asks for `memories:read`, `memories:write`, `sessions:read` and `sessions:write`.
  HiveMem never adds a permission the agent's last credential did not hold, and an agent that
  held more gets a credential with these four. A renewal also sets the agent's display name to
  `Ardent PROFILE on NODE`. The agent ID, its workspace and its memories do not change.
- An assignment makes Magnus an operator of record for the agent, like the operator that
  enrolled it: in a workspace Magnus administers it can then also rotate and disable the agent.
  HiveMem has no route to withdraw an assignment yet; an administrator disables or rotates the
  agent to contain it. The operator string is matched exactly, so a Magnus that changes how it
  signs in to HiveMem needs a new assignment.
- When an adopted credential expires or its renewal is held for recovery, have a HiveMem
  administrator reissue it and deliver it to the profile, then restart automatic renewal with
  `magnus-server ardent hivemem recover NODE PROFILE --expires-at TIME` (same `docker compose
  exec magnus` form as above). Running `adopt` again changes nothing: it reports the hold and
  prints the `recover` command. Do not run **Enable HiveMem** on such a profile: that enrolls a
  new identity.

Renewal of the identities Magnus enrolled itself is unchanged, and nothing changes in HiveMem
until an administrator assigns an operator. See "Renew a HiveMem identity Magnus did not enroll"
in Magnus's `docs/ARDENT.md` for the full procedure.

**Rolling back to 3.23.0** keeps the assignments in HiveMem's store, but HiveMem 1.14.0 ignores
them and refuses `assign`: the assigned operator's renewals in the `default` workspace answer
`403` again, and Magnus 4.5.0 has no `adopt` command. Identities Magnus enrolled keep renewing.
Upgrade again before the adopted credentials are due.

## Suite 3.23.0: product security releases, the Oathweave key store and signed backups

3.23.0 pins Oathweave 2.10.0, Emberpath 2.14.0, HiveMem 1.14.0, HiveSkills 1.13.0, HiveXUI 0.22.0,
Magnus 4.5.0 (server, fleet gateway and host agent, which stages Ardent 3.10.0), Cindertrace
0.13.0, ChatterMost 0.13.0, Emberfold 0.8.0, Ardent Project Studio 0.13.0, Embermend 0.8.0 and the
Hive Registry 1.7.0 (image 2.0.17). The ingress image and the datastore profile are those of
3.22.2. The controller changes. Read all of this before you run `plan`: the upgrade cannot be
undone without the backup, and several products change what people and clients may do.

Upgrade from 3.21.3, 3.22.0, 3.22.1 or 3.22.2. From 3.21.3 with Studio installed, the same upgrade
crosses the [Studio schema 17 boundary](#suite-3220-reviewed-agent-workflows-and-studio-schema-17).
From an earlier release, the conditions of the releases in between apply as well: a suite-managed
Magnus must already be 4.0.0 or later (suite 3.18.0 or later), and an installation whose Oathweave
store is still `oathweave-v1` (a release before 3.15.0) upgrades through a release from 3.15.0 to
3.22.2 first.

**Every upgrade to 3.23.0 needs `--allow-migrations`, and its way back is the pre-upgrade backup:**

- Oathweave 2.10.0 moves its store from `oathweave-managed-format-2` to
  `oathweave-managed-format-3` (the key store: two new tables and one new permission on three
  system roles). Without the flag the compatibility step stops before anything changes ("Storage
  transition needs --allow-migrations"). The upgrade rehearses Oathweave's `migrate` on the
  restored backup, then runs it once on the stopped store. Oathweave 2.9.3 and older refuse the
  migrated database, so a code-only `rollback` from 3.23.0 is refused.
- On a full installation, Magnus 4.5.0 (`20261203120000_hermes_registry_slug_owners`, one small
  table) and Embermend 0.8.0 (`20261203000000_ingesting_actor`, four nullable columns) add one
  database migration each. They need no storage transition of their own: the upgrade runs each
  product's exact verifier on the restored copy, finds the migration pending and runs the
  product's `migrate`. The earlier Magnus and Embermend would start on the migrated databases,
  but the suite's exact verifiers for them refuse those databases, so the way back is the same
  backup.
- No other product migrates data. Emberpath, HiveMem, HiveSkills, Cindertrace, ChatterMost and
  Studio keep their formats (Studio stays on schema 17).

**Before the upgrade.** Check these on the running installation; each one is quick.

1. **An external Magnus is upgraded first.** With `external.magnus` in `installation.json`, the
   suite cannot see which Magnus runs. Upgrade that Magnus to 4.5.0 or later on its own host
   before you upgrade the suite (or add Studio). On an installation with Studio the upgrade
   writes the token-exchange entry described below, and an earlier Magnus would take a token
   Studio exchanged for the person's own sign-in on every route; Studio 0.13.0 also no longer
   sends the header an earlier Magnus reads. If you cannot upgrade Magnus first, keep the suite
   on its current release. Without Studio an earlier external Magnus keeps working, and the
   console's captured-skills page says that this Magnus does not offer the review.
2. **The name of the node Magnus runs on.** Where the suite runs Magnus on the console host, the
   upgrade writes that host's name as the node Magnus itself runs on (see "What the upgrade
   writes by itself"): the name `./hive.sh magnus-agent install` registers the host's agent under,
   which `./hive.sh magnus-agent status --config FILE` prints as `hostFqdn`. Check in Magnus that
   the node of that host carries this name. If it carries another, or Magnus runs on another
   host, set `MAGNUS_CONTROL_HOST_NODES` yourself as described in
   [The node Magnus itself runs on](deployment/FULL.md#the-node-magnus-itself-runs-on).
3. **Oathweave's audit history.** From this release Oathweave deletes database audit rows older
   than `AUDIT_MAX_AGE_DAYS` (default 365), a bounded number each hour, beginning about a minute
   after it starts. To keep more history in the database, set a larger value in
   `config/oathweave.env` before the upgrade; a value below 1 prunes nothing. The audit files were
   already pruned this way.
4. **Embermend approvals older than 72 hours.** An approval given more than 72 hours before the
   upgrade stops working at the upgrade, and a plan whose window opens more than 72 hours after
   its approval needs approving again. Let waiting plans run first, approve them again after the
   upgrade, or set a longer `EMBERMEND_APPROVAL_MAX_HOURS` before the upgrade, the same value in
   `config/embermend.env` and `config/embermend-worker.env`.
5. **ChatterMost's File upload switch.** If **System > File upload** was ever switched off,
   uploads kept working until now and stop with this release. Switch it on before the upgrade if
   people upload files.
6. **Settings you changed yourself.** What the suite writes passes every new start check. If you
   set one of these by hand, review it first:
   - `HIVE_SKILLS_TRUSTED_PROXIES` in `config/hiveskills.env` (it applies only where the
     controller sets none: a HiveSkills with its own published endpoint, or on another host than
     the ingress). A range written as an IPv4-mapped IPv6 address (`::ffff:10.0.0.0/8`) now
     stops HiveSkills at start: write `10.0.0.0/8`. An IPv6 range such as `::/0` no longer
     trusts IPv4 peers: list the IPv4 range as well.
   - `HIVE_SKILLS_CANARY_PROMOTE_AFTER=1` now behaves as `2` (see HiveSkills below).
   - Oathweave behind a reverse proxy of your own that sends `X-Real-IP` but no
     `X-Forwarded-For`: have it send `X-Forwarded-For`, or set `TRUST_X_REAL_IP=true`; otherwise
     every client is seen as the proxy. The suite ingress sends `X-Forwarded-For`.
   - Cindertrace: collector secrets (`SECURITY_FUSION_COLLECTOR_CREDENTIALS_JSON`,
     `SECURITY_FUSION_INGEST_SECRET`) of at least 32 characters, and `SECURITY_FUSION_UDP_SENDERS`
     when UDP input is on with a bind that is not loopback; otherwise the collector does not
     start. The suite's secrets are longer and it keeps UDP off.
   - Emberpath: a plain-HTTP `HIVEMEM_INTERNAL_URL` to an address that is not loopback stops the
     start while a HiveMem credential is set. The suite's value is unaffected.
   - Product body limits raised above the ingress ceilings (for example
     `ARDENT_STUDIO_MAX_BLOB_BYTES` over 64 MiB, Emberpath's `MAX_REQUEST_BODY_BYTES` over 64 MiB
     or `MAX_ADMIN_BODY_BYTES` over 4 MiB, or `HIVEMEM_MAX_BODY_BYTES` over 64 MiB): add the
     matching `HIVE_INGRESS_MAX_BODY_*` line to `config/ingress.env`, as
     [Request limits at the ingress](deployment/README.md#request-limits-at-the-ingress) lists.
   - ChatterMost: `RATE_LIMIT_LOGIN_ACCOUNT_MAX` and `RATE_LIMIT_LOGIN_SOURCE_MAX` keep their
     names and change their meaning (see sign-in limits below).
7. **Two deprecated switches stay unset.** `IAM_LEGACY_ROUTER_OPERATOR_HEADER=true` (Oathweave)
   and `MAGNUS_ARDENT_ACTING_SUBJECT_HEADER=legacy` (Magnus) bring back the headers this release
   stops believing. Both exist for installations that upgrade one product at a time, log a
   warning at start, and are to be removed in their product's next release (Oathweave's next
   minor release). The suite upgrades the products together and sets neither; do not add them.

**The upgrade.**

```bash
./hive.sh plan    --config ~/.config/hive/ID/installation.json --release 3.23.0 --allow-migrations
./hive.sh upgrade --config ~/.config/hive/ID/installation.json --release 3.23.0 --allow-migrations
```

Keep the pre-upgrade backup the upgrade takes, with its rehearsal, until you are sure you stay on
3.23.0.

**What the upgrade writes by itself**, after the pre-change backup and before any service starts:

- **`MAGNUS_CONTROL_HOST_NODES` in `config/magnus.env`**, where the suite runs Magnus on the
  console host: the console's host name, under which `./hive.sh magnus-agent install` registers
  that host's agent (`Magnus control host: ... now names NAME in MAGNUS_CONTROL_HOST_NODES`). It
  writes nothing when the setting is already there, an empty one included (it says so when the
  value does not name that node), when Magnus runs on another host than the console, and for an
  external Magnus. A name that no node has is ignored by Magnus without a warning, which is why
  step 2 above matters.
- **The Studio token-exchange entry in `config/oathweave.env`**, on an installation that runs
  Studio (`Studio token exchange: … now has the ardentstudio-magnus entry`):

  ```json
  {"ardentstudio-magnus":{"subjectAudiences":["ardentstudio"],"audiences":{"magnus":{"permissions":["magnus:view","magnus:operate","magnus:admin"],"lifetimeSeconds":120}}}}
  ```

  It is merged into `IAM_TOKEN_EXCHANGE_POLICIES`. Entries you wrote for other clients stay as
  they are, and a repeat changes nothing. It writes nothing when an entry under
  `ardentstudio-magnus` is already there and differs from the one above: yours is kept and
  reported, and Studio works only if it grants the same exchange. The entry is all Oathweave
  2.10.0 needs: it exchanges for a client it manages through `IAM_MACHINE_CLIENT_SECRETS`, as
  this one is, while the entry exists, and stores nothing on the client's record.

  To check after the upgrade:

  ```bash
  sudo grep -c '^IAM_TOKEN_EXCHANGE_POLICIES=.*"ardentstudio-magnus"' DIRECTORY/config/oathweave.env
  ```

  prints `1`. To add the entry by hand instead (an entry of your own under that client that you
  want replaced, or a Studio client the suite did not declare): merge the JSON above into the
  object of `IAM_TOKEN_EXCHANGE_POLICIES` in `config/oathweave.env`, keeping its other keys, on one
  line in single quotes, and restart Oathweave
  (`sudo docker compose -f DIRECTORY/compose.json up -d --no-deps --force-recreate oathweave`).
  The compatibility check of an upgrade or rollback refuses an `IAM_TOKEN_EXCHANGE_POLICIES` that
  is not a JSON object, before anything stops.

The upgrade also rebinds an existing certificate renewal service to the new checkout and records
that checkout's controller files (see "Controller changes" below). It does not rewrite the native
console routes of a migrated installation, and it creates no backup signing key: both are steps
below.

**After the upgrade.**

1. **Install the Magnus 4.5.0 host agent**: run `./hive.sh post-upgrade` from the new checkout,
   and upgrade the agents of your other nodes as you usually do. For every agent on 4.5.0:
   - **The agent takes its install directory for root at its first start.** A root agent whose
     install directory (`/opt/magnus-agent`) holds anything that belongs to another account, or
     that group or others can write, makes the whole tree `root:root` once, removes that write
     access, logs `INSTALL DIRECTORY TAKEN FOR ROOT`, keeps a record in
     `.magnus/install-ownership.json` and starts as usual; Magnus stores it with the node and
     writes one `agent.install_ownership_taken` audit event. Nothing is needed beforehand, and a
     managed upgrade is confirmed as usual. Afterwards a deploy account that owned the directory
     can no longer write there, or read its private files: scripts of yours that install, stage
     or edit files in it (certificates, `.env`, staged packages) or read them need `sudo`. The
     agent does not start, and names the paths and the fix, when a directory above its own
     belongs to another account or is open to every account, when a link in it points outside
     to something that is not root's, or when the file system is read-only; a managed upgrade of
     such a node is reverted and the node stays on its previous version.
     `MAGNUS_AGENT_INSTALL_OWNERSHIP=refuse` makes the agent stop with the fix instead of taking
     the directory.
   - The account that owns a managed Hermes or Ardent home must be able to run Node.js: the
     agent tries its own, then `/usr/bin/node` and `/usr/local/bin/node`. A root agent whose only
     Node.js lives under `/root` reports `No Node.js program that ACCOUNT can run` on those
     actions until one of the two system paths exists.
   - Commands and tools the agent starts no longer inherit its whole environment. Name a
     variable they relied on (`DOCKER_HOST` or `KUBECONFIG`, for example) in
     `MAGNUS_AGENT_CHILD_ENV_ALLOW`.
   - An Ardent profile's management token is read from the profile's `.env`. With the token only
     in the agent's environment under a name that does not begin with `ARDENT_`, the profile
     reads as not running.
   - On a node where a root agent managed Codex without `CODEX_USER`, `HERMES_USER` or
     `HERMES_OWNER`, Codex reads as not installed until `CODEX_USER` is set (`CODEX_USER=root`
     keeps root's). Codex updates need npm 8.15 or later.
   - A remote `/ping` no longer reports the agent's version: read it from Magnus, or on the node
     against `127.0.0.1`.
2. **Update the Ardent packages to 3.10.0**, as after earlier releases (Magnus > Ardent >
   Installations: stop the profiles, Update package, start them). The reviewed Lucent stays
   0.3.0. Four changes of Ardent 3.10.0 can stop a profile, its team missions or its Codex tasks;
   read its upgrade notes first:
   - a profile that receives team missions needs a `mission` ceiling for each peer in
     `peers.yaml`, added after the package update (3.9.0 rejects a file that has it);
   - the management token must be at least 32 characters (those Ardent and Magnus write are
     longer), and the profile `.env` a regular file of the account that runs Ardent with no group
     or other access (`chmod 600`);
   - A2A on a `listen_host` that is not loopback needs `a2a.tls_terminated: true`, and a peer with
     an `http://` URL outside loopback needs `https://` or `allow_cleartext: true`;
   - Codex tasks fail with `CODEX_TOOL_ISOLATION_FAILED` while Codex's `config.toml` enables an
     MCP server.
3. **Migrated installations: regenerate the native console routes.** The cookie and prefix change
   is in `config/ingress/native-routes.caddy`, which an upgrade does not rewrite. Run
   `./hive.sh migrate-native tls-refresh --config FILE` once (or let the scheduled refresh
   run): it backs up the old file, writes the new one and restarts the ingress. A client that
   sent another product's session cookie to the native Emberpath admin paths and relied on it
   there has to send Emberpath's own session or a bearer token instead.
4. **Create the backup signing key and write its fingerprint down.** Backup signing begins with
   this release (see "Backup exports are signed" below). Run
   `./hive.sh backups signing init --config FILE`, or let the first `backups export` (the
   scheduled copy included) do it, and keep the fingerprint it prints where the installation file
   is kept: a new controller machine needs it.
5. **Authenticator apps, if you have not done this since 3.22.2.** Oathweave 2.9.3 (suite 3.22.2)
   stopped returning the stored authenticator secret from its user routes, and its notes asked
   every account that signs in with an authenticator app to set it up again (turn two-step
   sign-in off and on for that account), because a secret that was read before still produces
   valid codes until it is replaced. An installation that comes from 3.22.1 or earlier gets that
   fix with this upgrade and does it now. Accounts that enrolled again after 3.22.2 need not
   repeat it: Oathweave 2.10.0 changes nothing about these secrets.

**What changes for people and clients.** Announce these; none needs a setting on a suite
installation.

- **Operators lose reach into the Magnus host's own node (Magnus 4.5.0).** Commands and quick
  commands, file access, cron jobs, roles, rollouts, skill pushes, Linux users, system updates
  and changes to that node's record need a Magnus administrator there; an operator, a viewer and
  a service credential mapped to one of them (the Hermes plugin operator credential, for one) get
  `403 CONTROL_HOST_ADMIN_ONLY`. Status reads, the Ardent bridge and plans approved through the
  signed approval bridge are unchanged, and cron jobs and roles already installed there keep
  running. Fleet-wide scans leave that node out.
- **Magnus, below administrator.** The file browser no longer reads system paths (`/etc`,
  `/root`, `/var/lib`, any `.ssh` directory and the like: `403 SENSITIVE_PATH_ADMIN_ONLY`). The
  Hermes plugin operator credential dispatches only `/usr/bin/uptime` and
  `systemctl status magnus-agent --no-pager` (`403 COMMAND_NOT_REVIEWED` otherwise).
- **Magnus's own email-and-password sessions end once** with the upgrade: sign in again. Sign-in
  through Oathweave, the API secret and service credentials are not affected.
- **Captured Hermes skills wait for an administrator (Magnus 4.5.0, HiveXUI 0.22.0).** A skill a
  Hermes agent learns or edits on one host is used there at once and reaches no other host
  until a Magnus administrator approves it under **Magnus > Hermes Agent > Captured skills**.
  Revisions published before the upgrade and existing targets stay as they are. Only
  installations that use the Hermes registry sync are affected.
- **Sign-in limits no longer lock an account out, in Oathweave, Cindertrace and ChatterMost.**
  Only failed sign-ins count, and they refuse the client address they came from, not the account:
  - Oathweave refuses one address for one account after the password policy's `lockoutAttempts`
    failures, for `lockoutDurationMin` minutes; failures from other addresses only delay that
    account's next password sign-ins, by at most 3 seconds. An account that was locked before the
    upgrade stays locked until that lock runs out (15 minutes by default, one day at most) or an
    administrator unlocks it. A consumer of the `auth.lockout` event now receives it when one
    address becomes refused for an account.
  - Cindertrace's local sign-in refuses a client address after 5 failures for one account or 20
    in all, as before; failures from other addresses add a wait of at most 2 seconds.
  - ChatterMost: `RATE_LIMIT_LOGIN_ACCOUNT_MAX` (20) is now failed sign-ins for one account from
    one client address in 15 minutes, and `RATE_LIMIT_LOGIN_SOURCE_MAX` (20) failed sign-ins from
    one address in a minute. Failures from other addresses space an account's password checks by
    at most 5 seconds.
- **Emberpath forwards only known request headers to providers, and has limits.** A client that
  relies on another header reaching its provider needs that name in
  `EMBERPATH_UPSTREAM_REQUEST_HEADER_ALLOW`, or `EMBERPATH_UPSTREAM_REQUEST_HEADERS=passthrough`
  for the old behaviour. One key has at most 64 requests in flight (`429` with `retry-after: 1`),
  a provider queues at most 512 (the request tries the next provider or gets `503`), and a client
  stream that stalls for 120 seconds is cut. Each is a setting, and `0` restores unlimited. A
  body declared as something other than JSON answers `415`, and wrong keys are throttled. Check
  after the upgrade that your agents' model calls still work.
- **Embermend approvals last 72 hours** (step 4 above), and a plan approved by someone who has
  since lost `approve` over its scope no longer dispatches (`AUTHORIZER_AUTHORITY_REVOKED`).
- **HiveSkills promotes automatically only with two canary targets** that have reported the
  release activated for at least ten minutes. A fleet with a single canary target is promoted by
  hand. OS-account sign-in (source installs) asks PAM only for the accounts in
  `HIVE_SKILLS_ADMIN_USERS`. Leave `HIVE_SKILLS_REQUIRE_ENROLLED_TARGET` unset: turning it on
  refuses every bridge and reader without an enrollment.
- **HiveMem credential operations.** A caller that holds `admin:agents` without the admin role
  (a fleet manager such as Magnus) rotates, renews or disables only an agent it enrolled, or
  rotated or renewed before, under the same identity. Agents it enrolled stay manageable. An
  agent registered another way, or enrolled under a different operator identity, answers `403`:
  an administrator runs the operation, or the operator's credential gets `admin:all` for one
  rotation or renewal. Check after the upgrade that Magnus still renews its agents' HiveMem
  credentials. Non-administrators no longer read `metadata` from `GET /v1/agents`.
- **Studio acts for people with their own token (Studio 0.13.0).** New Agent, agent definitions,
  Apply, catalog skill installs, Cognitive Lab operator actions, previews, development notes,
  studies and challenges need the person's own Magnus access: the Magnus account link and a
  Magnus permission in Oathweave, `magnus:admin` for the administrator actions and any Magnus
  permission for previews, development notes and studies (`403 MAGNUS_ACCESS_REQUIRED` without).
  Projects, team turns, reviews, recovery, imports and reads keep working with Studio's own
  identity. Agent routes need a role in a project where the agent holds a role: people who used
  Agent Studio on an agent of a members-only project they do not belong to lose that access.
  Hand-offs are capped at 20 from one agent turn and 50 that follow from one task a person
  started (`ARDENT_STUDIO_MAX_HANDOFFS_PER_TASK`, `ARDENT_STUDIO_MAX_HANDOFF_CHAIN`).
- **ChatterMost.** A channel name must be unique in its team, ignoring case; after the first
  start look for `channels_share_a_name` in its log. The Hermes bot token works only on a bot
  account: `hermes_bot_username_taken` in the log means a person holds the bot's name. Other
  members no longer read a post's edit history. Cindertrace wraps the title and summary of its
  case notifications in backticks; anything that reads those two lines from the channel should
  strip them.
- **An Emberpath console that administers identity.** HiveXUI with Oathweave sign-in, the suite
  default, is not affected. An Emberpath whose own console is used for identity administration:
  - in OS sign-in mode (`HIVE_ROUTER_AUTH_MODE=os`), console operators act with the
    `hive-router` client's own permissions and are no longer treated as `SUPER_ADMIN`. They still
    read everything and create or change users, service accounts, groups and roles within the
    seeded `IAM_ADMIN`, `OPERATOR`, `VIEWER` and `SERVICE` roles. They can no longer grant
    `SUPER_ADMIN`, `DEPLOY_AGENT` or a role with a permission outside the client's policy,
    change, lock, unlock, reset, delete or sign out an account that holds one, or manage sign-in
    and token-exchange clients. Do those as a `SUPER_ADMIN` signed in to Oathweave (HiveXUI, or
    the API).
  - in `iam-oidc` mode, each call is made as the signed-in operator, who needs the Oathweave
    permission for it and signs in again after an Emberpath restart before administering
    identity (`403 STEP_UP_REQUIRED`, reason `IAM_SESSION_REQUIRED`).
- **Oathweave, smaller changes.** The Swagger page at `/api/docs` answers 404 in production
  (`IAM_API_DOCS_UI=true` keeps it; `/api/docs/openapi.json` is unchanged). Turning sudo on for a
  system login needs `iam:system:sudo`, and managing a token-exchange client needs `SUPER_ADMIN`.
- **The setup checklist in the UI needs a signed-in read.** The Registry omits `setup` from
  `GET /api/registry/v1/installation` without a credential, and HiveXUI 0.22.0 reads it with the
  signed-in administrator's `hivexui-registry` token. `./hive.sh setup`, `status` and
  `post-upgrade` read the checklist with the installer credential and are unchanged.
- **Paths the ingress now refuses.** A client that sent `//`, a `.` or `..` segment, a
  backslash or `%2f` in the path of a product request through the console port gets 404. The
  suite UI never sends such a path. Send ids that contain a slash in the query or the body.
- **Request body ceilings at the ingress.** Requests through the console port and the Magnus
  host agent port are refused with 413 above a ceiling per product, listed in
  [Request limits at the ingress](deployment/README.md#request-limits-at-the-ingress). The
  defaults cover every product's default limits (step 6 above for limits you raised).

**Backup exports are signed, from this release.** The controller switches signing on by the
Oathweave version in the signed release manifest, and 3.23.0 is the first release that pins an
Oathweave with the key store. There is nothing to do at upgrade time: the first `backups export`
(the scheduled copy included) creates the installation's signing key in Oathweave and its
key-encryption key in `DIRECTORY/keystore/` on the Oathweave host, and prints the key's
fingerprint (step 4 above does it at a time of your choosing). **Write the fingerprint down.** What
changes:

- `backups export` needs Oathweave running. When it cannot sign it exports nothing;
  `HIVE_BACKUP_EXPORT_UNSIGNED=ARCHIVE` exports that archive unsigned.
- `backups import` refuses an export without a signature, which is every export made before
  the upgrade. `HIVE_BACKUP_ACCEPT_UNSIGNED=ARCHIVE` imports one and prints what it trusts.
  Export again after the upgrade to have signed copies; older copies stay as they are.
- An export signed with a key this machine has no record of (a new controller machine) needs
  `HIVE_BACKUP_TRUST_SIGNER=FINGERPRINT` once.
- `rehearse --archive` and `restore --archive` check an imported backup against its signed
  export first. Backups made on their host, `upgrade` and `rollback` are unchanged.
- `DIRECTORY/keystore/` is not in any backup, on purpose. After a restore onto a rebuilt
  Oathweave host the next export rotates the signing key and prints the new fingerprint.
- A scheduled copy pruned by `retention.backup.copy.keep` goes with its `signature.json`.
- If the running Oathweave turns out to have no key store although the release pins one that
  does, `export` does not fail: it exports unsigned and says so.
- Going back to a release that pins an earlier Oathweave (the restore below) turns signing off
  again; see [when signing begins](deployment/BACKUPS.md#signed-exports).

See [Signed exports](deployment/BACKUPS.md#signed-exports).

**Rolling back.** There is no code-only way back from 3.23.0: `./hive.sh rollback` is refused,
because the earlier Oathweave cannot read the migrated store. Restore the verified pre-upgrade
backup, as [restoring a backup](deployment/BACKUPS.md#preparing-a-restore-approval) describes.
The upgrade wrote settings into `config/` after that backup, so the restore first reports
"Secrets/configuration changed since backup": put the archive's `config` back as that section
describes, then apply the restore. It brings back the earlier environment files and every
database, so the settings the upgrade wrote go with it, and backups are unsigned again under the
earlier release. Host agents are not part of the backup: an agent already on 4.5.0 stays on it,
and an install directory it took for root stays root's.

**Controller changes that are not tied to a product.**

- **`--release latest` has a floor.** A launcher checkout that already holds a signed manifest
  newer than the release the index reports as latest refuses `--release latest` and prints both
  versions. This happens in a checkout of `main` between the merge of a release and its
  publication, or after a release was unpublished. Pass the exact version instead
  (`--release X.Y.Z`); nothing else changes.
- **Guided setup from a checkout that is not a signed release.** A fresh interactive
  `./hive.sh --release latest` from a release tag, or from `main` while it equals the newest
  release, works as before. From a checkout with unreleased controller changes, guided setup no
  longer runs its preparation helpers with `sudo`: it hands over to the signed controller of the
  selected release first, and that controller prepares the machine. The hand-over needs `curl`,
  `git`, `jq`, `openssl`, `flock`, `cmp`, `sed` and `sha256sum` already installed; when one is
  missing, setup stops and names the packages. Without `--release`, such a checkout asks for one.
  Saved configurations, `--non-interactive` and custom `--manifest` runs are unchanged.
- **Certificate renewal timer.** A successful upgrade rebinds an existing
  `hive-console-certificate.service` to the new release checkout, as before, and now also records
  that checkout's controller files in `/etc/systemd/system/hive-console-certificate.sha256`. From
  then on the weekly renewal fails, without running anything, if a controller file of that
  checkout was changed. Do not edit a release checkout; if you must, run
  `sudo ./scripts/console-certificate.sh schedule --config FILE --refresh-existing` afterwards.
  A customized service file is left alone, as before, and keeps running unchecked.
- **Importing backups.** `backups import` now refuses two kinds of export it took before; see
  [Off-host copies](deployment/BACKUPS.md#off-host-copies). A copy whose `compose.json` is neither
  the host's active one nor one kept under `releases/` (for example a copy from before a
  configuration change of the same release) needs `HIVE_BACKUP_ACCEPT_COMPOSE=SHA256` after you
  have read that file. An installation with `retention.backup.copy.encrypt` needs
  `HIVE_BACKUP_ACCEPT_PLAINTEXT=ARCHIVE` to import an export made without `--encrypt`. Backups
  already on a host, and `restore`, `rehearse`, `upgrade` and `rollback`, are unchanged.

## Suite 3.22.2: Oathweave 2.9.3

Upgrading from 3.22.0 or 3.22.1 requires no data migration or environment change: only the
Oathweave image changes. Upgrading from 3.21.3 with Studio installed crosses the
[Studio schema 17 boundary](#suite-3220-reviewed-agent-workflows-and-studio-schema-17) and requires
`--allow-migrations`. Retain the pre-upgrade backup when crossing that boundary. Coming from 3.22.0
or earlier, run `./hive.sh post-upgrade` from the new checkout to install the Magnus 4.4.1 host
agent.

Oathweave 2.9.3 stops returning the TOTP secret and three other private columns from its user
routes (see the [changelog](CHANGELOG.md)). After the upgrade, have every account that signs in with
an authenticator app set it up again (turn two-step sign-in off and on for that account): a secret
that was read before the upgrade still produces valid codes until it is replaced.

## Suite 3.22.1: node unenrollment

Upgrading from 3.22.0 requires no data migration or environment change. Upgrading from 3.21.3 with
Studio installed crosses the [Studio schema 17 boundary](#suite-3220-reviewed-agent-workflows-and-studio-schema-17)
and requires `--allow-migrations`. Retain the pre-upgrade backup when crossing that boundary.
Run `./hive.sh post-upgrade` from the new checkout to install the Magnus 4.4.1 host agent.

## Suite 3.22.0: reviewed agent workflows and Studio schema 17

Run `./hive.sh post-upgrade` from the new checkout to install the Magnus 4.4.0 host agent. It stages Ardent 3.9.0 and retains the reviewed Lucent 0.3.0 package for existing profiles.

When Studio is installed, crossing from a suite with Studio 0.11.x or earlier to Studio 0.12.0 requires
`--allow-migrations`. The controller rehearses migrations 13–17 on a restored copy before applying
them to the stopped database. Retain the pre-upgrade backup, including Studio's blobs. Use it when
rolling back across this boundary so the earlier Studio image can open its original schema. If the restore reports that configuration changed,
keep the installation stopped and reconcile the archived configuration before applying the reviewed restore.
See [restoring a backup](deployment/BACKUPS.md#preparing-a-restore-approval).

## Suite 3.21.3: Magnus 4.3.3 and security rebuilds

Upgrade from 3.21.1 (or earlier, as for 3.21.1). No database migration or environment change is
required. 3.21.3 brings 3.21.2's Magnus changes, because 3.21.2 was tagged but never published,
and rebuilds every product image with patched OpenSSL; ChatterMost 0.12.3 also takes `ws` 8.23.0.
The datastore profile `runtime-2026-12-openssl404` replaces the Redis, PostgreSQL and Qdrant
images with rebuilds of the same versions, with no storage transition. Run `./hive.sh post-upgrade`
from the 3.21.3 checkout to install the Magnus 4.3.3 host agent. Ardent stays 3.8.4 and the
reviewed Lucent stays 0.3.0.

## Suite 3.21.2: Magnus 4.3.2

3.21.2 was tagged but never published, and the launcher refuses it; upgrade to 3.21.3 instead.

Upgrade from 3.21.1 (or earlier, as for 3.21.1). No database migration or environment change is
required. Run `./hive.sh post-upgrade` from the 3.21.2 checkout to install the Magnus 4.3.2 host
agent. Ardent stays 3.8.4 and the reviewed Lucent stays 0.3.0.

## Suite 3.21.1: fresh agent-dependency report

Upgrade from 3.21.0 (or earlier, as for 3.21.0). Only the controller changes: every product image
and the Magnus host agent are those of 3.21.0, and no database migration is required. `doctor`
and `ardent setup` ask Magnus for a fresh agent-dependency report.

## Suite 3.21.0: Lucent 0.3.0 and guided-setup fixes

Upgrade from 3.20.2 (or earlier, as for 3.20.2). No database migration is required. The Oathweave,
Emberpath, Embermend, Cindertrace and ingress images are security rebuilds with no data change. Run
`./hive.sh post-upgrade` from the 3.21.0 checkout to install the Magnus 4.3.0 host agent, which
stages Ardent 3.8.4. On a node with Lucent profiles, stop them and install the staged Ardent 3.8.4
(Magnus > Ardent installations, or the `package-install` profile action): it replaces Lucent 0.2.2
with 0.3.0 in place. A profile left on Ardent 3.8.3 with Lucent 0.2.2 keeps working and stays
recognized. Installations installed with 3.20.2 can use the `hive` command again after the
upgrade (see the [Fixed](CHANGELOG.md#3210---2026-12-01) list).

## Suite 3.20.2: native backups of Lucent 0.2 profiles

Upgrade from 3.20.1 (or earlier, as for 3.20.1). No database migration is required. Run
`./hive.sh post-upgrade` from the 3.20.2 checkout to install the Magnus 4.2.3 host agent, then
install the staged Ardent 3.8.3 on nodes with managed Ardent profiles before installing or upgrading
Lucent 0.2 profiles there. A node already on Ardent 3.8.1 or 3.8.2 with Lucent 0.2 profiles refuses
native backups until Ardent 3.8.3 is installed.

## Suite 3.20.1: Ardent thinking setting and the release default

Upgrade from 3.20.0, 3.19.1 or the 3.18 line as for 3.20.0. No database migration is required. After
the suite upgrade, run `./hive.sh post-upgrade` from the 3.20.1 checkout: it now installs the
Magnus 4.2.2 host agent without `--release`. Then install the staged Ardent 3.8.2 on nodes that
host managed Ardent profiles (stop them first, as before). To turn reasoning off on a llama.cpp
profile whose chat template reasons by default, set `providers.llamacpp.thinking: false`.

## Suite 3.20.0: the Cognitive Lab

Upgrade from 3.19.1 or the 3.18 line. Install the Magnus 4.2.1 host agent first. A suite-managed
Magnus must already be on 4.0.0 or later. For an external Magnus, update that installation and its
node agents separately. No database migration is required: Magnus 4.2.1, HiveMem 1.13.0 and
Emberpath 2.13.0 keep their storage formats, so the upgrade needs no `--allow-migrations` from
3.18.0 or later.

The Cognitive Lab's operator parts need Ardent Project Studio 0.11.0, which this release pins, and a
node agent at studio level 7, which the 4.2.1 agent provides. Without it, the Lab says which
upgrade it needs; older agents keep working otherwise. Upgrade the agents on the nodes that host
Lucent profiles.

On each node, stop its running managed Ardent profiles before using **Install package** to install
the staged Ardent 3.8.1, as for 3.19.1. A profile that carries the reviewed Lucent 0.1.0 has that
archive replaced by the reviewed 0.2.2 in place; any other Lucent archive stops the Ardent upgrade
for review. Restart the profiles you stopped.

HiveMem 1.13.0 accepts the memory types `self_knowledge` and `developmental`. A rollback to an
earlier release reads memories of those types as `episodic`, and their payload keeps the real type.

## Suite 3.19.1: Lucent in New Agent

Upgrade from the 3.18 line. Install the Magnus 4.1.1 host agent first. A suite-managed
Magnus must already be on 4.0.0 or later. For an external Magnus, update that installation
and the nodes that will host Lucent separately. No database migration is required from 3.18.

Before a backup or upgrade on a suite-managed Ardent node, run the installed Magnus agent's
`native-snapshot inspect --json` with its service environment. Its `safety` counts include
unfinished studies, pending memory projections and uncertain tasks. A nonzero count can keep
the native services stopped after capture. Review the affected profiles before taking them offline.

On the selected node, stop its running managed Ardent profiles before using **Install package**
to install the staged Ardent 3.7.0. Magnus checks the published Lucent archive and installed
files. Restart any profiles you stopped. Select Lucent when creating a profile with **New Agent**.
Enable its study mode on that profile before starting a study or challenge in Studio’s Cognitive Lab.


## Withdrawn releases and rollbacks (from 3.19.1)

3.17.0 stays withdrawn: its controller refuses a double-quoted, escaped environment value (such as
an Embermend grant administrator access wrote) after it has stopped services. Use 3.17.1 or later.
From this release a withdrawn release is refused on every path to it, not only with `--release`:
for `plan`, `install`, `init`, `upgrade` and `rollback`, also when a custom `--manifest` is given
without `--release`, and when neither is given and the installation file (or the checkout) names
it. Rollbacks work as before: run them from the checkout whose controller should perform them, as
the release notes of each release describe. A checkout of 3.17.0 itself (or of any release before
the one that withdrew it) does not know about the withdrawal. `HIVE_ALLOW_WITHDRAWN_RELEASE=X.Y.Z`
still runs exactly that release for a recovery that needs it. Other commands are unchanged, so an
installation still on 3.17.0 can be backed up and upgraded as usual.

## Native snapshot refusals and retired native installations (from 3.19.1)

- **Backups and upgrades with native agent profiles.** When the Magnus host agent refuses to
  inspect its profiles, Hive now prints the agent's reason, such as `NATIVE_SNAPSHOT_REFUSED: A
  profile plugin is outside the declared native snapshot roots`, instead of saying the
  native-snapshot CLI is missing. Fix what it names on that host (for that example, move the
  plugin into the profile or install directory, or remove it) and retry; nothing was stopped.
- **`migrate-native verify` after the native files are retired.** It no longer refuses: it checks
  what the retained records and the running suite prove (see
  [Verification](deployment/MIGRATE_NATIVE.md#verification)). The native stores are gone, so
  `migrate-native rollback` is no longer a way back; the pre-change backups are. Before you archive
  `/var/lib/hive-iam-keyring`, run `migrate-native verify` once with this release: it records the
  native keyring's SHA-256 in `migration/native-keyring.json`, so later checks can prove the suite
  still signs with the native key. An installation whose keyring is already gone reports the key as
  not compared.
- **`migrate-native tls-refresh` after the native files are retired** now also regenerates
  `config/ingress/native-routes.caddy` and `native-listeners.caddy` when they differ from what this
  controller generates. The first run after the upgrade may therefore replace them and restart the
  ingress once, with the previous files in `migration/tls-backups/`; later runs change nothing
  unless a certificate is due.

## HiveSkills's Magnus executor through Oathweave (from 3.18.2)

For installations with HiveSkills, Oathweave and a Magnus (suite-managed or external) whose
HiveSkills reaches Magnus with the static executor bearer, which is every one set up before Hive
created the `hiveskills-magnus-executor` client. Nothing changes on upgrade; the static bearer
keeps working. To move to the short-lived Oathweave tokens, run once:

```bash
./hive.sh skills-executor migrate --config ~/.config/hive/ID/installation.json
```

- It needs a release pinning a Magnus later than 3.6.0 and a HiveSkills later than 1.11.1 (3.17.0
  or later), with HiveSkills on the Oathweave host. Otherwise it refuses before any change.
- It finds the registry by asking Magnus, with the static bearer, about a real target that
  HiveSkills deploys to, so an installation file without `skillsDeployment` needs no extra input.
  `--target TARGET` names the target when HiveSkills has none Magnus answers for.
- It takes an online backup, then creates the client, links it in Magnus, switches HiveSkills and
  checks a token fetched inside HiveSkills against Magnus. Only after that check passes, and
  HiveSkills has logged no fallback, does it retire the static bearer. A failed step puts the static
  bearer back. A busy host stops it without a rollback; repeat the command. See
  [Moving an existing installation](deployment/SKILLS_DEPLOYMENT.md#moving-an-existing-installation).
- Afterwards Oathweave is required for skill deployments: while it is down, HiveSkills cannot deploy,
  with no fallback.
- When the installation file names `skillsDeployment.executor.credentialFile`, remove it and delete
  or rotate that source token, as the command prints; `skills-prepare` refuses until you do.
- With an external Magnus, Hive prints the link to add there and waits for it. When it finishes,
  it prints the `tokenSha256` to remove there. See
  [HiveSkills's executor on an external Magnus](deployment/FULL.md#hiveskills-executor-on-an-external-magnus).
- Oathweave, HiveSkills, and a suite-managed Magnus and its gateway restart one at a time. The
  static bearer works throughout, so no step needs downtime beyond those restarts.

## Certificate refresh after the native files are retired (from 3.18.1)

For installations moved with `hive.sh migrate-native`. `migrate-native tls-refresh` now also works
once the native installation's files have been archived and removed. It then renews the suite's
own copies in `<directory>/config/ingress/native` (see
[Certificates](deployment/MIGRATE_NATIVE.md#certificates)):

- Keep the native CA directory, `/var/lib/hive-iam-pki`, when you archive the rest. Without it the
  refresh refuses, because nothing else can renew the identity (4200) leaf.
- The console certificate renews with `tailscale cert` only when this host's Tailscale issues
  certificates for its name. Renew any other certificate yourself and replace the copies of every
  port that serves it.
- A local script or timer that renewed the copies by hand while `tls-refresh` could not can be
  retired: schedule `migrate-native tls-refresh` weekly from this release's checkout instead.
  It restarts the ingress only when something changed. Each run now checks every served
  certificate and fails when one has under 7 days left, so keep its failures visible to you.
- While the native files are present, the copies and the restart work as before. Each run now
  also does three things:
  - writes `migration/native-tls.json`;
  - checks the served certificates;
  - holds `controller.lock`, so it refuses while another controller command or an unfinished
    suite transaction is in progress.
- A run that stopped part-way leaves `migration/tls-pending.json`. The next run finishes or undoes
  it on its own; do not remove the file by hand.
- Read the `warnings` field of the result (also in the log). A cached Tailscale certificate, a
  stopped tailscaled or a certificate Hive cannot renew is reported there, without failing the run
  while every served certificate has more than 7 days left.

## Magnus 4.0.0 (from 3.18.0)

Magnus 4.0.0 removes what Magnus 3 announced: the server's external IAM mode (`IAM_CORE_URL`,
`IAM_TOKEN_ISSUER`, `IAM_TOKEN_AUDIENCE`), the standalone console's embedded Emberpath admin proxy
(`HIVE_ROUTER_ADMIN_URL`, `HIVE_ROUTER_CA_PATH`, `/api/hive-router/dashboard`) and the console's
legacy control-node credential key. It has no migration and still stages Ardent 3.6.0. The signed
manifest carries this as the Magnus component's `upgrade` (`minUpgradeFrom` and
`removedEnvironment`). For an installation that runs Magnus (the full profile):

1. **Before the plan is confirmed**, `hive.sh upgrade` (and a `rollback` into such a release) reads
   the running Magnus on its host and Magnus's configured environment file (the installation's
   `components.magnus.envFile`), as Docker Compose reads it, and refuses, with nothing changed,
   when:
   - the running Magnus is older than 3.7.0, or a prerelease of it. The refusal names the newest
     signed release that pins 3.7.0 and is not withdrawn (3.17.1) as the step to take first;
   - the file has a line Compose would read differently, a NUL byte or invalid UTF-8;
   - `IAM_CORE_URL` is set: that Magnus runs in the external IAM mode, which Magnus 4 removed. Move
     it to Oathweave mode first; Hive does not do that by deleting the setting;
   - `OATHWEAVE_ISSUER` is not set (the suite's Magnus always runs in Oathweave mode);
   - `JWT_SECRET` is missing, shorter than 32 characters, the same as another Magnus secret, or
     different from the one the running Magnus holds (changed without a restart). Fresh setup has
     always generated a dedicated one. To set one, use a random value (`openssl rand -hex 32`),
     restart Magnus on the current release and repeat.

   For a rollback, a Magnus that is not running (one that did not start) only gets a warning. The
   Magnus host repeats these checks in the upgrade's or rollback's compatibility step, before
   anything stops.
2. **The removed settings go.** Hive never wrote them, so only a hand edit leaves one. When the file
   still assigns any of the five in a form Compose reads (`export`, blanks, `KEY: VALUE`, CRLF), the
   check names them, and the upgrade removes those lines in its migration step, after the
   pre-change backup (which keeps the old file). The removal is staged, journaled and pinned with
   the step's other configuration changes, and reported once it is in place. Every other line stays
   byte for byte. `MAGNUS_ROUTER_URL` and the `HIVE_ROUTER_URL`, `_MODEL`, `_API_KEY` and
   `_HEALTH_URL` aliases are unchanged and stay.
3. **No console credentials to check.** Magnus's `magnus-ui credentials --check` checks the
   standalone console's control-node credentials. A suite installation runs no standalone console:
   HiveXUI is its Magnus console and holds no control-node credentials, so there is nothing to
   check or re-encrypt. A standalone console you run yourself against the suite's Magnus is not
   upgraded by Hive; follow Magnus's notes for it.
4. **Install the 4.0.0 host agent before the upgrade**: Magnus upgrades its agents first. Run
   `./hive.sh magnus-agent install` from the 3.18.0 checkout, on 3.17.1, for the Magnus host and
   every fleet host. `post-upgrade` runs only after the server has moved, so it catches up an agent
   you skipped; it does not replace this step. Hive installs the agent package from the signed
   manifest directly, so Magnus's `--allow-major` does not apply.

Sign-in is unchanged: the suite's Magnus runs in Oathweave mode and HiveXUI sends Oathweave tokens
for the audience `magnus`. Magnus 4.0.0's new settings are optional and the suite sets none:
`MAGNUS_BACKUP_KEEP_DAYS`, `MAGNUS_BACKUP_PRUNE` and `MAGNUS_AUDIT_RETENTION_DAYS` (at least 90;
unset keeps the audit log forever). Add them to Magnus's environment file if you want them. Hive's
own backups are unaffected.

A rollback to 3.17.1 needs nothing restored: Magnus 3.7.0 reads the same data and runs without the
removed settings. A restore of the pre-upgrade backup puts the old file back with the old release.
Put a removed setting back only if you also go back to using it.

**External Magnus.** An external Magnus is upgraded outside the installation, and suite 3.18.0
works with it on 3.x. `hive.sh upgrade` prints what moving it to 4.0.0 takes: start from 3.7.0;
with its standalone console stopped and as the account the console runs as, make
`magnus-ui credentials --check` pass against the real console state (`--reencrypt` first if it
names legacy values); move its server to Oathweave mode and remove the five settings above; keep a
`JWT_SECRET` of at least 32 characters. Magnus's own `UPGRADING.md`, "Version 4.0.0", has the
details.

## Environment files as Hive reads them (from 3.17.1)

Every service reads its `config/*.env` file as a Docker Compose `env_file`, and Hive reads and
changes it the same way:

| Form | Example | Value |
| --- | --- | --- |
| Unquoted | `KEY=[{"kind":"operator"}]` | the rest of the line, up to an inline comment (a space, then `#`), without trailing blanks; `$$` is a literal `$` |
| Single-quoted | `KEY='[{"kind":"operator"}]'` | everything between the quotes, as it is |
| Double-quoted | `KEY="[{\"kind\":\"operator\"}]"` | `\\`, `\"` and `\$` are a backslash, a quote and a `$`; `$$` is a literal `$` |

An `export` prefix, blanks before the name and around the `=`, and `KEY: VALUE` in place of
`KEY=VALUE` are allowed, and the last line of a key wins. Fresh
setup writes values unquoted, the suite's in-place edits single-quoted, and administrator access
JSON-escaped in double quotes. A change Hive makes is written where the effective line is, in its
quoting, so a change and its reverse give back the same bytes. Hive refuses, with the reason, a
value it cannot read exactly as Compose does: another backslash escape such as `\n`, a variable
substitution such as `$NAME` or `${NAME}`, a quoted value that does not end on its line, or text
after a closing quote, or a name with no value at all (`KEY` alone, which Compose takes from its
own environment). Every other line is copied byte for byte, so a change never touches them. Before
an upgrade or a rollback stops anything, the files its later steps read or rewrite must also be
whole: no NUL byte, valid UTF-8, and every line blank, a comment or an assignment read as above.
Only Compose reads these files; Hive does not hand them to systemd.

## Embermend `jobs:recover` (from 3.17.0)

The upgrade gives the operator's Embermend grant `jobs:recover` when the grant is exactly the one
fresh setup or `admin-access` wrote (kind operator, the reviewed permissions, this installation's
scope with no applications or targets). It does so after the pre-upgrade backup, with the other
configuration changes of the upgrade's migration step, so that backup still holds the grant the
earlier Embermend reads. Then run `post-upgrade` (or `./hive.sh console-clients add`): it widens
the `hivexui-embermend` browser policy and adds `embermend:jobs:recover` to the `SUITE_ADMIN` role
in Oathweave. Sign out of the console and in again to use it. A grant or policy you changed by hand
is kept and named; add the permission there yourself if you want it.

Embermend 0.6.1 refuses at startup a grant naming a permission it does not know. A rollback to a
release pinning it takes `jobs:recover` out of the reviewed grant before it starts that Embermend,
and refuses before anything stops while a grant you wrote by hand still names it (remove it there
first). A restore of an archive of such a release does the same before it compares the
configuration with the archive's.

## Cindertrace's Magnus inventory (from 3.17.0)

Upgrading an installation that runs Cindertrace and Magnus configures Cindertrace's Magnus inventory
and recreates both; nothing to do. With an external Magnus, the upgrade prints where the new
`SECURITY_INVENTORY_TOKEN_SHA256` entry is: add it to that Magnus's environment and restart it, or
Cindertrace reports its inventory sync as failing. If you set up the inventory by hand before, it is
kept. See [Cindertrace's Magnus inventory](deployment/FULL.md#cindertraces-magnus-inventory).

## Adding and removing products (from 3.17.0)

`hive.sh add` now also adds `magnus` (with `--agent-port PORT` for the host agent port),
`magnus-gateway` (`--ssh-user NAME --ssh-key FILE [--grant-terminal]`), `ardentstudio`, `embermend`
and `emberfold`, and `hive.sh remove PRODUCT [--purge]` takes out any product `add` adds; see
[Adding a product](deployment/FULL.md#adding-a-product-to-an-existing-installation) and
[Removing a product](deployment/FULL.md#removing-a-product). Nothing changes for an installation
that uses neither. Neither command changes the release: run them with the installed one.

`add chattermost` before this release generated a 64-character ChatterMost account ID, which
ChatterMost refuses (it needs 26 characters), so ChatterMost did not start and the add held. If
yours did: restore the `pre-add-chattermost-...` backup it took (`hive.sh restore`), delete
`config/.additions/chattermost` on the console host and `additions/chattermost.json` beside the
installation file, then run `add chattermost` again with this release.

## Guided administrator access on migrated installations (from 3.17.0)

An installation moved with `migrate-native` can now use `admin-access setup`. It needs a
configuration baseline, which cutover records from this release on. An installation migrated
earlier has none: after upgrading, record it once, then run setup:

```bash
./hive.sh admin-access adopt-baseline --config ~/.config/hive/ID/installation.json --release latest
./hive.sh admin-access setup --config ~/.config/hive/ID/installation.json --release latest
```

`adopt-baseline` lists the product environment files with their SHA-256 and asks before it
records them; it changes no file and restarts nothing. Review the files first if anyone edited them
by hand since cutover. See [Administrator access](deployment/MIGRATE_NATIVE.md#administrator-access).
Nothing changes for fresh installations.

## Magnus command units after uninstall (from 3.17.0)

`uninstall` and `magnus-agent remove` now stop the agent's Magnus command units
(`magnus-exec-*.service`). A host uninstalled with an earlier release can still have some loaded,
and a new agent's enrollment there holds with `DRAIN_EVIDENCE_UNAVAILABLE` (`supervisor-unverified`).
Before installing again on such a host, list them and stop those whose worker ran from the removed
agent's directory (`/opt/magnus-agent/.magnus/execution-supervisor/` by default):

```bash
systemctl list-units --all 'magnus-exec-*.service'
systemctl show -p ExecStart magnus-exec-HASH.service
sudo systemctl stop magnus-exec-HASH.service
sudo systemctl reset-failed magnus-exec-HASH.service   # only if it is still listed as failed
```

## Emberpath's security exporter issuer setting (from 3.16.0)

Emberpath 2.12.0 reads the native Oathweave issuer names its security exporter
(`GET /api/security/events`) accepts from `OATHWEAVE_NATIVE_ISSUERS`, and deprecates
`HIVE_ROUTER_IAM_ISSUER`: the old name still works while the new one is unset, and Emberpath logs
a one-time warning at startup when it is set. Only installations moved from a native Hive Router
with `migrate-native` have the old name in `config/emberpath.env`; fresh installations never wrote
it and nothing changes for them.

From 3.16.0, the first suite release that pins Emberpath 2.12.0, nothing is for you to do:

- `upgrade` moves `HIVE_ROUTER_IAM_ISSUER` to `OATHWEAVE_NATIVE_ISSUERS` with the same value, after
  the pre-change backup (which keeps the old file) and before any service starts. When
  `OATHWEAVE_NATIVE_ISSUERS` is already set, the new image ignores the old name, so the upgrade only
  removes it. An https value (no native name) is left as it is, since the suite sets
  `OATHWEAVE_ISSUER` beside it. The exporter accepts the same issuers as before, without the warning.
- `migrate-native` writes `OATHWEAVE_NATIVE_ISSUERS` in place of the old name.

An upgrade into a release that still pins an older Emberpath, or a code-only rollback to one,
changes nothing: those images read only `HIVE_ROUTER_IAM_ISSUER`.

To check after the upgrade:

```bash
sudo grep -E '^(OATHWEAVE_NATIVE_ISSUERS|HIVE_ROUTER_IAM_ISSUER)=' DIRECTORY/config/emberpath.env
```

shows `OATHWEAVE_NATIVE_ISSUERS='hive-iam'` (or your native issuer) and no `HIVE_ROUTER_IAM_ISSUER`.

**Rolling back across this change.** A restore of the pre-upgrade backup brings the old file back.
A code-only rollback to a release with an Emberpath before 2.12.0 keeps `OATHWEAVE_NATIVE_ISSUERS`,
which that image ignores, so its exporter falls back to its default `hive-iam`. That is the value a
default native install has, and nothing changes. If yours named another native issuer, add
`HIVE_ROUTER_IAM_ISSUER='VALUE'` back to `config/emberpath.env` before the rollback. As after any
upgrade that changed a pinned environment file, a rollback with the same configuration can stop at
staging with "Deployment input artifacts changed for this plan": set a new `configurationRevision`
in `installation.json` first, as described for the rollback to 3.15.0 below.

## Magnus agent directories recorded by 3.15.2 or earlier (from 3.15.3)

Releases up to 3.15.2 could record an agent directory that already held files as created by the
installer (the Magnus host agent installed into an existing directory), and `magnus-agent remove`
or `uninstall --purge` then deleted it whole. From 3.15.3 removal trusts only claims the installer
records when it makes the directory itself, pinned to that directory's device, inode and creation time (a
directory made again at the same path later is kept and reported as replaced), so a directory
recorded by an earlier release is kept and reported (`comes from a Hive release (3.15.2 or
earlier)`): check what is in it, back up
anything that is not the agent's, and remove it by hand. Until you upgrade, do not run
`magnus-agent remove` or `uninstall --purge` on a host whose agent directory held other files
before the install (`--delete-agent-profiles` does not change this).

## Daily backups and off-host copies (from 3.15.0)

Nothing changes until you opt in. `"retention": {"backup": {"keep": 7}}` has the daily prune take
an online backup first; `backups export` and `backups import` copy backups off the host and back.
Controllers of 3.14.3 and earlier refuse `retention.backup`: remove it before running one, for
example for a rollback. See [daily backups](deployment/BACKUPS.md#daily-backups) and
[off-host copies](deployment/BACKUPS.md#off-host-copies).

## Backup pruning on several hosts (from 3.15.0)

The 3.15.0 controller removes old backup and rehearsal pairs on installations with
several hosts too; earlier controllers only listed them there and released restored copies.
`backups prune --apply` sets the pairs aside on every host, records the decision on every host,
and only then removes them, each step under that host's lock, so an interrupted prune is finished
or put back by the next one and never leaves a restore point half-removed; see
[pruning on several hosts](deployment/BACKUPS.md#pruning-on-several-hosts).

- Automatic pruning stays off on existing installations with several hosts. `retention.auto`
  and the daily prune remove pairs there only when the installation file also sets
  `"retention": {"multiHost": true}`; an installation file that sets `auto: true` without it keeps
  doing nothing after upgrades, as before. `backups schedule enable` there needs `multiHost` and
  every host running the same controller.
- `multiHost` is new: remove it from the installation file before running the controller of
  3.14.3 or earlier (for example for a rollback), which refuses unknown retention keys.
- Preview with `./hive.sh backups prune` before the first `--apply`.

## First-party console clients (from 3.15.0)

Oathweave asks no consent for a first-party client. Fresh setup has always created the HiveXUI
browser clients as first-party, but an installation whose clients were created otherwise (by
hand, or by an older migration) shows a consent prompt at sign-in. After upgrading, run
`./hive.sh console-clients add` (or `post-upgrade`, which runs it): it marks the suite's own
`hivexui-*` clients first-party when they are public clients with this console's callback, and
changes nothing else about them, and nothing about any other client. It names them and asks
first; `--yes` applies unattended.

## Client addresses and OIDC discovery (from 3.15.0)

The 3.15.0 controller passes the ingress's client address to more products and gives
Oathweave its discovery base:

- **HiveSkills 1.10.0 and later** get `HIVE_SKILLS_TRUSTED_PROXIES` and **Emberpath** gets
  `EMBERPATH_TRUSTED_PROXIES` in their container environment when they run on the ingress's host
  without a published port: the pinned `console.networkSubnet`, or Docker's private ranges. Their
  sign-in throttles, and the `X-Forwarded-For` Emberpath sends to Oathweave and HiveMem, then see
  the real client instead of the ingress. A value in the product's environment file is replaced by
  this one. An older HiveSkills, which accepts only single addresses, gets nothing; an older
  Emberpath ignores it. The upgrade recreates both containers.
- **Oathweave's `IAM_PUBLIC_URL`.** Oathweave releases that serve native OIDC discovery need
  `IAM_PUBLIC_URL`, its own HTTPS endpoint (without `/api/v1`); without it discovery answers 503,
  while JWKS, userinfo and sign-in keep working. Fresh installations get it in
  `config/oathweave.env`. On an existing installation, add it before the `plan` of the upgrade that
  pins such an Oathweave, so the pre-change backup and the plan include it: `https://oathweave:4200`
  when Oathweave has no published endpoint, otherwise
  `bootstrap.productEndpoints.oathweave.origin` from the installation file:

  ```bash
  printf 'IAM_PUBLIC_URL=%s\n' "$(jq -r '.bootstrap.productEndpoints.oathweave.origin // "https://oathweave:4200"' ~/.config/hive/ID/installation.json)" >> /opt/hive/config/oathweave.env
  ```

  It must be HTTPS, or Oathweave refuses to start. Older Oathweave images ignore it.
- **Embermend's worker** drains for up to `EMBERMEND_WORKER_DRAIN_SECONDS` (default 8) when
  stopped. Every suite container has a 45-second stop grace period, so the drain completes.

## The setup checklist

From the Hive Registry 1.3.0, an upgrade records the steps that follow it, such as the Magnus host
agent, the HiveXUI browser clients and the Ardent packages, in the registry's
[setup checklist](deployment/FULL.md#setup-checklist). After the upgrade, run
`./hive.sh post-upgrade`: it marks each step it completes as done and lists the rest, which
`./hive.sh status` and HiveXUI show too. Settle a step you finished another way with
`./hive.sh setup done ID`, or one that does not apply with `./hive.sh setup skip ID`. An
installation upgraded from a registry before 1.3.0 gets its first checklist with that upgrade.
The registry keeps it without a migration, so the upgrade needs no `--allow-migrations` for it.

## Service capabilities and agent dependencies

From suite 3.14.0, which pins the Hive Registry 1.5.0, an install or upgrade records each product's
[service capabilities](docs/hive-registry-api.md#service-capabilities) with its connection. They
are kept in the stored connection, so the upgrade needs no `--allow-migrations` for them, and a
connection recorded before reads back without the field until the next install, upgrade or adopt
records it. A rollback to a release with an older registry drops them again with its own record.
Products read them only with the registry's existing read credential; nothing new is issued.

`./hive.sh doctor` and `./hive.sh ardent status` list the [agent dependencies](deployment/FULL.md#agent-dependencies)
that Magnus 3.3.0 or later resolves. With an older Magnus they say it is too old to report them,
and `doctor` still passes. Discovery never enables an integration: HiveMem enrollment, skill
installation and channel enablement keep their existing steps.

## Suite audit collection

No published suite release enables this yet: `hive_audit_collection_releases`
(`scripts/suite/audit-collection.sh`) names no Cindertrace or product version, so through 3.14.3
`install` and `upgrade` configure nothing for it. From the release that first names them (its
section below will say so), an upgrade of an installation with Cindertrace configures [suite audit collection](deployment/FULL.md#suite-audit-collection)
for each included product whose pinned version serves the export: an Oathweave machine client
per product with a generated secret, the product setting that accepts it, and Cindertrace's
collector settings with the `suite-audit` collector credential. It adds settings only, keeps every
existing client, link, grant and collector, and needs no `--allow-migrations`. Repeating it, or a
later upgrade, never rotates the secrets. The suite does not run the collector process itself;
start it as that section describes.

An older Cindertrace does not know the new sources and refuses to start with the `suite-audit`
credential. Before rolling back to a release whose Cindertrace predates them, run
`./hive.sh cindertrace-collector remove suite-audit`. The other settings are ignored by older
products.

## Emberpath's memory principal: hive-router becomes emberpath

From suite 3.12.0, which pins HiveMem 1.9.0, HiveMem data owned by `hive-router`, the HiveMem
principal of Emberpath on an installation migrated from the native Hive Router, moves to
`emberpath`, the principal fresh installations already use. HiveMem keys ownership on that
principal, so the data must move with it. The upgrade does it as HiveMem's signed initialization
(see [Upgrading product schemas](deployment/FULL.md#upgrading-product-schemas)):

1. Before anything stops, the read-only check `hivemem-server rename-agent --from hive-router --to
   emberpath --verify` runs. An installation that never had `hive-router` passes and needs no
   flag. One that has it needs `--allow-migrations`; without it the upgrade stops before any
   service is stopped.
2. With the flag, after the pre-change backup, the rename runs and is verified on the restored
   copy, then once on the stopped live store, journaled like any product migration. It moves
   memories (private ones into `emberpath`'s collections, with their vectors), sessions, episodes,
   conclusions, queue jobs, webhooks, workspace membership, operation receipts and the agent record
   with its credential state. `hive-router` keeps a disabled record, so a token still issued to it
   is refused rather than starting a new, empty owner.
3. Still before any service starts, the memory credential follows: HiveMem's
   `HIVEMEM_OATHWEAVE_SERVICES_JSON` links to `hive-router` name `emberpath`, Emberpath's
   credential record does too, and a still-valid static fallback `HIVE_ROUTER_MEMORY_PROXY_TOKEN`
   for `hive-router` is re-issued by HiveMem for `emberpath` with the same role, scope and
   remaining lifetime (an expired one is left as it is). From 3.12.1, HiveMem's own
   `HIVEMEM_ADMIN_TOKEN` for `hive-router` is re-issued the same way, also when Emberpath runs on
   another host. `config/.memory-identity-renames.json`
   records the rename, so a later credential step never links the old principal again. When
   Emberpath runs on another host than HiveMem, the upgrade prints the `issue-token` command for
   its static token, if it has one.

To see what will move before the upgrade, run the read-only plan with the new HiveMem image
against the running installation (safe while HiveMem serves; `DIRECTORY` is the installation
directory on the HiveMem host, and the image is the one the release pins):

```bash
printf '{"services":{"hivemem":{"image":"ghcr.io/cheftaco/hivemem:1.9.0"}}}\n' > /tmp/hivemem-rename-plan.json
sudo docker compose -f DIRECTORY/compose.json -f /tmp/hivemem-rename-plan.json run --rm --no-deps -T hivemem \
  rename-agent --from hive-router --to emberpath --dry-run
```

If `emberpath` already owns HiveMem data, the rename refuses (exit 3) without writing and the
rehearsal holds the upgrade: merge the two principals by hand with `--allow-existing-target`
first, on the stopped store, after a backup.

**Rolling back across this release.** A rollback restores the pre-upgrade backup, which holds the
data and the credential settings from before the rename, so they stay consistent. A code-only
rollback keeps the renamed data, which older HiveMem versions read, and the re-linked settings.

## Suite 3.18.2: the HiveSkills executor through Oathweave

3.18.2 pins exactly the products of 3.18.1; only the controller changes, and nothing needs
`--allow-migrations`.

- **From 3.18.0 or 3.18.1:** upgrade as usual. A code-only `rollback` to either works.
- **From 3.17.1:** the steps of [Suite 3.18.0](#suite-3180-magnus-400) apply with `--release 3.18.2`
  (install the 4.0.0 Magnus host agent first).
- **Optional, afterwards:** move HiveSkills's Magnus executor to its Oathweave client with
  `./hive.sh skills-executor migrate`; see
  [HiveSkills's Magnus executor through Oathweave](#hiveskillss-magnus-executor-through-oathweave-from-3182).
  An installation set up fresh from 3.17.0 on already uses the client.

## Suite 3.18.1: certificate refresh after the native files are retired

3.18.1 pins exactly the products of 3.18.0; only the controller changes, and nothing needs
`--allow-migrations`.

- **From 3.18.0:** upgrade as usual. A code-only `rollback` to 3.18.0 works.
- **From 3.17.1:** the steps of [Suite 3.18.0](#suite-3180-magnus-400) apply with `--release 3.18.1`
  (install the 4.0.0 Magnus host agent first).
- **Installations moved with `hive.sh migrate-native`:** see
  [Certificate refresh after the native files are retired](#certificate-refresh-after-the-native-files-are-retired-from-3181).
  Schedule `migrate-native tls-refresh` from the 3.18.1 checkout and watch its failures and its
  `warnings`.

## Suite 3.18.0: Magnus 4.0.0

3.18.0 pins Magnus 4.0.0 (server, fleet gateway and host agent); every other product is that of
3.17.1, and no product has a migration, so the upgrade needs no `--allow-migrations`. See
[Magnus 4.0.0](#magnus-400-from-3180) for what the upgrade checks and changes.

- **From 3.17.1 only.** Magnus 4.0.0 upgrades only from Magnus 3.7.0. From 3.16.0 or earlier, an
  installation with a suite-managed Magnus is refused before the plan, naming 3.17.1: upgrade to
  [3.17.1](#suite-3171-environment-values-as-docker-compose-reads-them) first. 3.17.0 is now
  withdrawn with `refuse`; never use it.
- **Steps**, where the installation manages the Magnus host agent:

  ```bash
  ./hive.sh magnus-agent install --config ~/.config/hive/ID/installation.json --release 3.18.0
  ./hive.sh plan --config ~/.config/hive/ID/installation.json --release 3.18.0
  ./hive.sh upgrade --config ~/.config/hive/ID/installation.json --release 3.18.0
  ./hive.sh post-upgrade --config ~/.config/hive/ID/installation.json --release 3.18.0
  ./hive.sh doctor --config ~/.config/hive/ID/installation.json --release 3.18.0
  ```

- **An external Magnus** keeps working on 3.x: the upgrade changes only the pins of the products
  the suite runs and prints what moving that Magnus to 4.0.0 takes.
- **Rolling back** to 3.17.1 is a code-only `rollback`; Magnus 3.7.0 reads the same data and runs
  without the removed settings. Set a new `configurationRevision` first if `post-upgrade` or a
  hand edit changed the configuration.

## Suite 3.17.1: environment values as Docker Compose reads them

3.17.1 pins exactly the products of 3.17.0; only the controller changes. **Upgrade to 3.17.1, not
3.17.0.** 3.17.0 is withdrawn, with a warning in 3.17.1 and with `refuse` from 3.18.0: its upgrade refuses an environment value written
double-quoted and escaped, the form administrator access publication (`hive.sh admin-access`,
since 3.11.0) writes JSON in, such as

```text
EMBERMEND_IDENTITY_GRANTS="[{\"kind\":\"operator\",\"permissions\":[\"read\",\"evidence\",\"assess\"],...}]"
```

It stopped with "EMBERMEND_IDENTITY_GRANTS in .../config/embermend.env is not a JSON array; fix it
by hand first", and only at activation, after the one-way migrations had run, so the way back was
the pre-upgrade backup. Such a value is correct: Docker Compose reads it as the JSON it holds. Do
not rewrite it. 3.17.1 reads it as Compose does, keeps its quoting when it changes it, and reads
every value the upgrade will need in its compatibility check, before anything stops. See
[the environment file format](#environment-files-as-hive-reads-them-from-3171).

- **From 3.16.0** (or a restore of the pre-upgrade backup of a failed 3.17.0 upgrade): every step
  of [Suite 3.17.0](#suite-3170-hiveskills-format-6-cindertraces-magnus-inventory-and-embermend-jobsrecover)
  applies, with `--release 3.17.1`, and the upgrade needs `--allow-migrations`. After a restore,
  set a new `configurationRevision` in `installation.json` only if you changed the configuration
  by hand since; the failed transaction is closed by the restore.
- **From 3.17.0:** no migration and no setting changes:

  ```bash
  ./hive.sh plan --config ~/.config/hive/ID/installation.json --release 3.17.1
  ./hive.sh upgrade --config ~/.config/hive/ID/installation.json --release 3.17.1
  ```

  A code-only `rollback` to 3.17.0 works only while no Embermend grant is written double-quoted:
  that rollback runs 3.17.0's controller, which stops with "is not a JSON array" after the services
  have stopped and holds the suite. With such a grant, keep 3.17.1, or restore the pre-upgrade
  backup instead of rolling back.

**A held 3.17.0 upgrade.** If a 3.17.0 upgrade stopped as above, its transaction is held. Restore
the `pre-upgrade-*` backup it took, with the 3.17.1 controller, exactly as
[the 3.17.0 notes](#suite-3170-hiveskills-format-6-cindertraces-magnus-inventory-and-embermend-jobsrecover)
describe: `restore --prepare-reconciliation` now prepares its preview over the held transaction
(3.17.0 refused it with "Restore requires installation-bound write reconciliation"), then review
the template, put back the archive's configuration and repeat with `--reconciliation FILE`. Then
upgrade to 3.17.1 with `--allow-migrations`; the migrations run again from the restored data.

**The compatibility check refuses unreadable values.** Before anything stops, an upgrade or a
rollback now reads the values its later steps read or change: Emberpath's issuer and memory
settings, HiveMem's `HIVEMEM_OATHWEAVE_SERVICES_JSON` and admin token, Embermend's
`EMBERMEND_IDENTITY_GRANTS` (API and worker), the native issuers of HiveSkills and Ardent Project
Studio, and Oathweave's issuers and client policies. A value Compose would read differently
(another backslash escape, a `$NAME` substitution, a quoted value not closed on its line), JSON of
the wrong type, or a file with a NUL byte, with bytes that are not UTF-8 or with any line Hive
cannot read that way, is named, and nothing is stopped or changed: fix it by hand, set a new
`configurationRevision`, and repeat.

## Suite 3.17.0: HiveSkills format 6, Cindertrace's Magnus inventory and Embermend `jobs:recover`

Suite 3.17.0 is withdrawn (refused from 3.18.0); upgrade to
[3.17.1](#suite-3171-environment-values-as-docker-compose-reads-them) instead, which pins the same
products. The steps below apply with `--release 3.17.1`.

3.17.0 pins Hive Registry 1.6.1 (image 2.0.15), Oathweave 2.9.0, HiveSkills 1.12.0, HiveXUI
0.17.0, Magnus 3.7.0 (server, fleet gateway and host agent), Cindertrace 0.12.0, ChatterMost
0.12.0 and its migrator, and Embermend 0.7.0. Emberpath, HiveMem, Emberfold, Ardent Project
Studio, the ingress and the datastore profile are those of 3.16.0. From 3.15.3 or earlier, also
read the sections of the releases in between.

**Every upgrade to 3.17.0 needs `--allow-migrations`**, and its way back is the pre-upgrade backup:

- HiveSkills 1.12.0 adds `managed-format-6` (three additive tables, readable only by 1.12.0 and
  later). The suite declares `hiveskills-managed-format-6`: the upgrade runs HiveSkills' `migrate`
  on the rehearsal copy, then once on the stopped live store. It is one-way: a code-only `rollback`
  from 3.17.0 is refused, and `./hive.sh restore` of the verified pre-upgrade backup is the way
  back. On first start the registry creates its transparency log key in its data directory, so
  backups taken from now on hold that private key: keep them as protected as the rest of the
  installation's secrets.
- On a full installation, Cindertrace 0.12.0 applies one additive migration
  (`20261128000000_inventory_skipped_targets`) and ChatterMost 0.12.0 one expansion-only migration
  (`202611280000_runtime_entity`), each through its signed initialization, verified on the restored
  copy first. ChatterMost's first start then copies its history into per-entity rows before it
  reports ready; its database grows by about the size of its current state, so keep at least
  twice the size of ChatterMost's part of the last backup free on its host.
- Oathweave 2.9.0, HiveXUI 0.17.0, Magnus 3.7.0, Embermend 0.7.0 and the Hive Registry 1.6.1 have
  no migration.

What else changes:

- **Embermend `jobs:recover`.** The upgrade widens the operator's reviewed Embermend grant after
  the pre-upgrade backup; `post-upgrade` widens the `hivexui-embermend` browser policy and adds
  `embermend:jobs:recover` to `SUITE_ADMIN`. Sign out of the console and in again afterwards, so
  your token carries it. See [Embermend `jobs:recover`](#embermend-jobsrecover-from-3170).
- **Cindertrace's Magnus inventory.** Where the suite runs Cindertrace and Magnus, the upgrade
  configures it. With an external Magnus it writes `SECURITY_INVENTORY_TOKEN_SHA256` to
  `config/.initializer/external-magnus.env` instead: copy that one line into the external Magnus's
  environment and restart Magnus, or Cindertrace reports its inventory sync as failing. See
  [Cindertrace's Magnus inventory](#cindertraces-magnus-inventory-from-3170).
- **Oathweave 2.9.0 refuses at startup a policy keyed `oathweave-enrollment` in
  `IAM_TOKEN_EXCHANGE_POLICIES`**; that name is reserved for identity enrollment. The suite never
  writes `IAM_TOKEN_EXCHANGE_POLICIES`. If you added it to `config/oathweave.env` yourself, check
  for that key before upgrading:

  ```bash
  sudo grep -c '^IAM_TOKEN_EXCHANGE_POLICIES=.*"oathweave-enrollment"' DIRECTORY/config/oathweave.env
  ```

  `0` means nothing to do. Token-exchange refusals of a presented token now answer
  `invalid_request` instead of `invalid_grant`; no suite product calls token exchange.
- **HiveXUI 0.17.0 serves `/theme-boot.js`**, loaded before the app. The suite's ingress forwards
  every non-API path to HiveXUI, so nothing changes there; a proxy of your own in front of the
  console that allows only listed paths must allow it. The light theme is the default for viewers
  whose system prefers it; the theme menu in the top bar pins either theme.
- **Cindertrace's Proser audit source.** Cindertrace 0.12.0 can collect Proser's audit export
  (source `proser`). The suite does not configure it. To use it on an existing installation, first
  add `proser` to that collector's `allowedSources` in `SECURITY_FUSION_COLLECTOR_CREDENTIALS_JSON`
  (`config/cindertrace.env`), then configure the source in `SECURITY_COLLECTOR_AUDIT_SOURCES_JSON`.
  It needs a Proser release with the audit export.
- **Magnus 3.7.0.** A supervised host agent refuses a command outside its completion registry with
  409 `UNREGISTERED_COMMAND` before anything starts. Leases earlier agents left `unknown` that way
  are not settled by the upgrade: an ADMIN can now settle each from the console or the API. Still
  pins Ardent 3.6.0, so Ardent profiles need no update.
- **The HiveSkills registry's Oathweave client for Magnus.** 3.17.0 is the first release whose
  Magnus and HiveSkills support it: fresh setup with `skillsDeployment` declares
  `hiveskills-magnus-executor`. Existing installations keep the static executor credential, which
  keeps working; see [the executor client](deployment/SKILLS_DEPLOYMENT.md#the-registrys-oathweave-executor-client).

**Steps.** `ID` is your installation.

1. Where the installation manages the Magnus host agent (the full profile, or an installation that
   ran `magnus-agent install`), install the 3.7.0 agent first:

   ```bash
   ./hive.sh magnus-agent install --config ~/.config/hive/ID/installation.json --release 3.17.0
   ```

2. Plan, then upgrade:

   ```bash
   ./hive.sh plan --config ~/.config/hive/ID/installation.json --release 3.17.0 --allow-migrations
   ./hive.sh upgrade --config ~/.config/hive/ID/installation.json --release 3.17.0 --allow-migrations
   ```

3. Run `./hive.sh post-upgrade --config ~/.config/hive/ID/installation.json --release 3.17.0`
   (or `console-clients add`), then sign out of the console and in again.
4. With an external Magnus, copy `SECURITY_INVENTORY_TOKEN_SHA256` from
   `config/.initializer/external-magnus.env` into that Magnus's environment and restart it.
5. Check with `./hive.sh doctor --config ...` and `./hive.sh console-clients check --config ...`
   (exit 0).

**An external Magnus** (`external.magnus`) is not upgraded by the suite: upgrade that Magnus fleet
on its own host, agents first, as Magnus's own notes for 3.7.0 describe. Cindertrace 0.12.0 reports
skipped inventory nodes only with Magnus 3.7.0 or later; with an earlier Magnus its inventory sync
works as in 0.11.0.

**Rolling back.** A code-only `rollback` to 3.16.0 is refused: HiveSkills' data format changed.
Keep the `pre-upgrade-*` backup the upgrade takes; the way back is a restore of it, from the 3.17.0
release checkout. The upgrade and `post-upgrade` change the configuration (the Embermend grant and
browser policy, Cindertrace's inventory settings), so put the archive's configuration back while
the services are held, between `restore --prepare-reconciliation` and `restore --reconciliation`,
exactly as [the 3.15.1 notes](#suite-3151-browser-sign-in-on-every-installation-no-password-relay)
show. A restore of a 3.16.0 archive takes `jobs:recover` out of the reviewed Embermend grant before
Embermend 0.6.1 starts. To upgrade again afterwards, set a new `configurationRevision` in
`installation.json` first.

## Suite 3.16.0: HiveCommon 0.11 across the suite

3.16.0 pins Oathweave 2.8.0, Emberpath 2.12.0, HiveXUI 0.16.0, Magnus 3.6.0 (server, fleet gateway
and host agent), Cindertrace 0.11.0, ChatterMost 0.11.0 and its migrator, Emberfold 0.5.1 and
Ardent Project Studio 0.9.0. HiveMem, HiveSkills, Embermend, the Hive Registry, the ingress and the
datastore profile are those of 3.15.3. From 3.15.2 or earlier, also read the sections of the
releases in between (from 3.15.0 or 3.15.1, "Suite 3.15.2" and its `--allow-migrations` with a
suite-managed Magnus).

- **Migration.** None: no product changes its data format or applies a migration, so `plan`,
  `rehearse` and `upgrade` from 3.15.3 need no `--allow-migrations`.
- **Emberpath's issuer setting.** On an installation moved with `migrate-native`, the upgrade moves
  `HIVE_ROUTER_IAM_ISSUER` in `config/emberpath.env` to `OATHWEAVE_NATIVE_ISSUERS`; see
  [Emberpath's security exporter issuer setting](#emberpaths-security-exporter-issuer-setting-from-3160).
  Fresh installations have neither and nothing changes.
- **Security exporter tokens.** Emberpath 2.12.0 verifies the tokens of its security exporter
  client with HiveCommon's verifier, which refuses a lifetime above 15 minutes. Oathweave issues
  client_credentials tokens for at most its `JWT_ACCESS_TTL` (900 seconds unless you changed it),
  whatever the client's `lifetimeSeconds`, so a default Oathweave is unaffected. If you raised
  `JWT_ACCESS_TTL` in `config/oathweave.env` above 900 and collect Emberpath's security events
  (for example with Cindertrace's `hive` source), set that client's `lifetimeSeconds` in
  `IAM_MACHINE_CLIENT_POLICIES` to 900 or less before upgrading.
- **Proxy and rate-limit settings you edited yourself.** The suite writes only CIDR ranges and
  host names that the new parsers accept. If you edited them: Oathweave 2.8.0 leaves out each
  `TRUSTED_PROXY_IPS` entry it cannot read (the log names it: `TRUSTED_PROXY_IPS: ignoring`), and
  stops at startup on a `RATE_LIMIT_WINDOW_MS` or `RATE_LIMIT_MAX_ATTEMPTS` that is not a whole
  number above zero; ChatterMost 0.11.0 stops at startup on a `TRUSTED_PROXIES` entry it cannot
  read, such as `192.0.2.0/`. Check `config/oathweave.env` and `config/chattermost.env` first.
- **Magnus 3.6.0.** No migration and no setting to add. `MAGNUS_TRUSTED_PROXIES` is new and
  optional; the suite does not set it, so Magnus keeps limiting by the connecting address. It still
  pins Ardent 3.6.0, so Ardent profiles need no update.
- **HiveXUI 0.16.0.** Live streams renew the session once on a 401 and then ask you to sign in
  again ("Sign in again to receive live updates"), instead of retrying three times.
- **Ardent Project Studio 0.9.0.** Its audit export now writes actions with underscores inside a
  segment (`template.import_definition`), as the suite's record pattern requires. A collector that
  matched the hyphenated form should match the new one.

**Steps.** `ID` is your installation.

1. Where the installation manages the Magnus host agent (the full profile, or an installation that
   ran `magnus-agent install`), install the 3.6.0 agent first:

   ```bash
   ./hive.sh magnus-agent install --config ~/.config/hive/ID/installation.json --release 3.16.0
   ```

2. Upgrade:

   ```bash
   ./hive.sh upgrade --config ~/.config/hive/ID/installation.json --release 3.16.0
   ```

3. Run `./hive.sh post-upgrade --config ~/.config/hive/ID/installation.json --release 3.16.0`. From
   3.15.3 it adds nothing.
4. Check with `./hive.sh doctor --config ...` and `./hive.sh console-clients check --config ...`
   (exit 0). On an installation moved with `migrate-native`, check the issuer setting as described
   in [Emberpath's security exporter issuer
   setting](#emberpaths-security-exporter-issuer-setting-from-3160).

**An external Magnus** (`external.magnus`) is not upgraded by the suite: upgrade that Magnus fleet
on its own host, agents first, as Magnus's own notes for 3.6.0 describe. Nothing in this release
requires it; HiveXUI 0.16.0 and Ardent Project Studio 0.9.0 work with a Magnus 3.5.x fleet.

**Rolling back.** A code-only rollback to 3.15.3 is allowed: nothing was migrated. On an
installation whose upgrade moved the issuer setting, read [rolling back across that
change](#emberpaths-security-exporter-issuer-setting-from-3160) first: with a native issuer other
than `hive-iam`, add `HIVE_ROUTER_IAM_ISSUER` back. As the upgrade changed a pinned environment
file there, and as after anything else that changed the configuration since the upgrade, set a new
`configurationRevision` in `installation.json` first (a value it has not had before), then roll
back from the retained 3.15.3 checkout:

```bash
./hive.sh rollback --config ~/.config/hive/ID/installation.json --release 3.15.3
```

The 3.6.0 host agent stays and works with Magnus 3.5.1.

## Suite 3.15.3: Magnus 3.5.1, Ardent setup and agent directory fixes

3.15.3 pins Magnus 3.5.1 (server, fleet gateway and host agent). Every other pin, the datastore
profile and the Hive Registry are those of 3.15.2. From 3.15.0 or 3.15.1, also read "Suite 3.15.2"
below: its `--allow-migrations` (with a suite-managed Magnus) and, from 3.15.0, its `post-upgrade`
apply.

- **Magnus 3.5.1 pins Ardent 3.6.0.** The host agent stages Ardent 3.6.0 for the profiles it
  installs from now on, such as the one `ardent setup` creates. Existing profiles keep running
  their installed Ardent, and a 3.5.1 agent still manages Ardent 3.5.1 profiles. From Ardent
  3.6.0 a profile's `GET /health/ready` answers `status: not_ready` with its 503 instead of
  `degraded`; the status codes are unchanged, so a monitor that matched the word should match the
  status code. Magnus has no code, route, setting or migration change.
- **`ardent setup` checks the node first.** It reads Magnus's enrollment and admission records for
  the node and stops, with nothing sent and no receipt written, unless the node is enrolled with
  an active Ardent scope and open admission. A package installation that Magnus refuses no longer
  leaves a receipt that holds the profile name. A receipt that an earlier release left at
  `installing` after such a refusal is recovered with `ardent setup --retry-install` (see
  `deployment/FULL.md`, "Create an Ardent assistant").
- **Agent directories.** The installer now claims an agent directory only when it creates it, and
  removal deletes only that very directory. A directory recorded by 3.15.2 or earlier is kept and
  reported; see [Magnus agent directories recorded by 3.15.2 or
  earlier](#magnus-agent-directories-recorded-by-3152-or-earlier-from-3153).
- **Migration.** None: no product changes its data format or applies a migration, so `plan`,
  `rehearse` and `upgrade` from 3.15.2 need no `--allow-migrations`.

**Steps.** `ID` is your installation.

1. Where the installation manages the Magnus host agent (the full profile, or an installation that
   ran `magnus-agent install`), install the 3.5.1 agent first:

   ```bash
   ./hive.sh magnus-agent install --config ~/.config/hive/ID/installation.json --release 3.15.3
   ```

2. Upgrade:

   ```bash
   ./hive.sh upgrade --config ~/.config/hive/ID/installation.json --release 3.15.3
   ```

3. Run `./hive.sh post-upgrade --config ~/.config/hive/ID/installation.json --release 3.15.3`. From
   3.15.2 it adds nothing, but it lists each Ardent installation whose node agent now stages
   Ardent 3.6.0 and leaves the setup checklist item `ardent-packages-updated` pending. Move those
   profiles when you choose: in HiveXUI, Magnus > Ardent > Installations, stop the running
   profiles, choose Update package and start them again; then run `post-upgrade` again to settle
   the item, or record it with `./hive.sh setup done ardent-packages-updated`. Profiles left on
   Ardent 3.5.1 keep working.
4. Check with `./hive.sh doctor --config ...` and `./hive.sh console-clients check --config ...`
   (exit 0).

**An external Magnus** (`external.magnus`) is not upgraded by the suite: upgrade that Magnus fleet
on its own host, agents first, as Magnus's own notes for 3.5.1 describe. Nothing in this release
requires it; HiveXUI and Ardent Project Studio work with a Magnus 3.5.0 fleet as with 3.5.1.

**Rolling back.** A code-only rollback to 3.15.2 is allowed: nothing was migrated, and Magnus
3.5.0 runs on the same database. Anything that changed the configuration since the upgrade (for
example `admin-access setup` or `console-clients add`) moves the pinned deployment inputs, so set a
new `configurationRevision` in `installation.json` first (a value it has not had before), then roll
back from the retained 3.15.2 checkout:

```bash
./hive.sh rollback --config ~/.config/hive/ID/installation.json --release 3.15.2
```

The 3.5.1 host agent stays and works with Magnus 3.5.0, and profiles it installed on Ardent 3.6.0
keep running. The 3.15.2 controller does not have this release's `ardent setup` and agent
directory fixes, so until you upgrade again do not run `magnus-agent remove` or
`uninstall --purge` on a host whose agent directory held other files before the install.

## Suite 3.15.2: Emberpath client keys for agents, and step-up only before a change

3.15.2 pins Emberpath 2.11.0, Magnus 3.5.0 (server, fleet gateway and host agent; the host agents
keep staging Ardent 3.5.1, so managed Ardent profiles need nothing), Ardent Project Studio 0.8.0
and HiveXUI 0.15.0. Every other pin, the datastore profile and the Hive Registry are those of
3.15.1. From 3.15.0, also read "Suite 3.15.1" below and run `post-upgrade` after the upgrade; from
3.14.x, the `--allow-migrations` of 3.15.0 applies.

- **Agents with an Emberpath model alias get their Emberpath client key.** In HiveXUI, New Agent,
  resume and Create agent from definition (Studio > Gallery) ask for the key when the model is an
  Emberpath alias, and an alias agent has **Set Emberpath key** to set or rotate it. Create the key
  in Emberpath > API Keys first (issuing a key asks you to verify your identity). Magnus checks the
  key with Emberpath and writes it only to the agent profile's `.env` (which backups of the profile
  include, like the rest of it); Magnus and Studio never store, log or return it. Without a key, New Agent answers `400 EMBERPATH_KEY_REQUIRED`.
  Alias agents created before 3.15.2 got no key and every model request failed with 401: give
  them one with Set Emberpath key.
- **Step-up only before a change.** Emberpath 2.11.0 asks for a recent sign-in only for writes, so
  opening API Keys, Clients or Roles with an older sign-in no longer shows "Verify your identity";
  issuing or changing a key still does. Identity writes through Emberpath's own Oathweave proxy
  (`/api/emberpath/iam/users`, `service-accounts`, `system-users`, `groups`, `enrollments`) now
  need a recent sign-in as well; HiveXUI is not affected (it calls Oathweave directly), but a
  script that keeps a long-lived Emberpath administrator session must step up.
  `EMBERPATH_RECENT_AUTH_SECONDS` (default 900, 60 to 43200) sets the window; nothing needs to be set.
- **Migration.** A suite-managed Magnus (the full profile) applies one fast migration
  (`20261127120000_ardent_agent_operation_model_credential_kind`, which widens one check
  constraint), so on such an installation `plan`, `rehearse` and `upgrade` need
  `--allow-migrations`. Existing rows are unchanged, and Magnus 3.4.1 runs on the migrated
  database. Emberpath, Ardent Project Studio and HiveXUI have no migration.
- **Console routes.** The ingress forwards Magnus 3.5.0's new Set Emberpath key route; the upgrade
  installs the new Caddyfile.
- **`admin-access setup`** works again on an installation that has been upgraded before (it
  refused with "active deployment inputs changed").

**Steps.** `ID` is your installation.

1. Where the installation manages the Magnus host agent (the full profile, or an installation that
   ran `magnus-agent install`), install the 3.5.0 agent first; setting a key needs it:

   ```bash
   ./hive.sh magnus-agent install --config ~/.config/hive/ID/installation.json --release 3.15.2
   ```

2. Upgrade. With a suite-managed Magnus:

   ```bash
   ./hive.sh upgrade --config ~/.config/hive/ID/installation.json --release 3.15.2 --allow-migrations
   ```

   Without Magnus, or with an external Magnus, leave out `--allow-migrations`.
3. Run `./hive.sh post-upgrade --config ~/.config/hive/ID/installation.json --release 3.15.2`. From
   3.15.1 it has nothing to add; from 3.15.0 it adds the browser sign-in settings of 3.15.1.
4. Check with `./hive.sh doctor --config ...` and `./hive.sh console-clients check --config ...`
   (exit 0).

**An external Magnus** (`external.magnus`) is not upgraded by the suite: upgrade that Magnus fleet
on its own host, agents first, as Magnus's own notes for 3.5.0 describe, and set
`MAGNUS_ARDENT_EMBERPATH_URL` explicitly on its server (Magnus sends a key only to that address).
HiveXUI 0.15.0's Emberpath alias features (New Agent with an alias, Set Emberpath key and Create
agent from definition with an alias) need that Magnus and the agents of the chosen nodes at 3.5.0;
until then they fail, while agents with a model URL work as before.

**Rolling back.** A code-only rollback to 3.15.1 is allowed: the Magnus migration stays applied
and Magnus 3.4.1 runs on it. Anything that changed the configuration since the upgrade (for
example `admin-access setup`, `console-clients add`, or `post-upgrade` from 3.15.0) moves the
pinned deployment inputs, and a rollback with the same configuration then stops at staging with
"Deployment input artifacts changed for this plan". So set a new `configurationRevision` in
`installation.json` first (a value it has not had before), then roll back from the retained 3.15.1
checkout:

```bash
./hive.sh rollback --config ~/.config/hive/ID/installation.json --release 3.15.1
```

The 3.5.0 host agent stays and works with Magnus 3.4.1, and agents created with an Emberpath key
keep it and keep working. Upgrading again later needs nothing more than the steps above.

## Suite 3.15.1: browser sign-in on every installation, no password relay

Every sign-in and every re-authentication before a sensitive action (such as an upgrade or a
credential change) goes through Oathweave's own sign-in page, so MFA and passkey-only accounts can
re-authenticate too, and no product handles a password: Emberpath no longer relays one to
Oathweave. That needs Oathweave's browser sign-in settings and every HiveXUI browser client on the
installation, which fresh setup has always written but an installation moved with
`migrate-native`, extended with `add` or edited by hand may lack. `post-upgrade` adds what is
missing; see [browser sign-in settings](deployment/FULL.md#browser-sign-in-settings).

3.15.1 pins Oathweave 2.7.0, Emberpath 2.10.0 and HiveXUI 0.14.0, which work only together: HiveXUI
re-authenticates through Oathweave's `prompt=login` and Emberpath accepts that step-up instead of a
password. Every other pin is that of 3.15.0. None of the three changes a data format, so the
upgrade from 3.15.0 needs no `--allow-migrations` (from 3.14.x, the flag of 3.15.0 applies) and a
code-only rollback to 3.15.0 is allowed.

- **Emberpath signing in through Oathweave (`HIVE_ROUTER_AUTH_MODE=iam-oidc`, as `migrate-native`
  sets it).** After `post-upgrade`, `POST /api/emberpath/auth/login` and
  `/api/emberpath/auth/reauthenticate` answer `410 PASSWORD_RELAY_DISABLED`. A script or tool that
  signs in to Emberpath with an Oathweave password stops working; use an Oathweave token or an
  Emberpath client key instead. An installation in OS mode keeps its PAM sign-in.
- **Re-authentication.** Emberpath treats a sign-in as recent for 15 minutes. After that, a
  credential or policy change (such as issuing an Emberpath API key) shows "Verify your identity":
  confirm with your password and authenticator code, or with a passkey alone, then submit the
  change again. Cancelling leaves it undone. Step-ups are kept in memory, so after an Emberpath
  restart you verify again.
- **Passkeys.** Account security registers a passkey; "Sign in with a passkey" then needs no
  password (`IAM_PASSWORDLESS_PASSKEYS`, on by default in Oathweave 2.7.0).

**What `post-upgrade` does** (it runs `./hive.sh console-clients add`), adding only what is
missing and keeping every key you set:

- In the environment file Oathweave's Compose service reads (`components.oathweave.envFile`, which
  need not be `config/oathweave.env`): `IAM_BROWSER_ISSUER` (the issuer the console's
  `runtime.json` already uses), `IAM_BROWSER_AUTHORIZATION_URL` and `IAM_BROWSER_API_BASE_URL`
  (browser discovery on the console origin), and the reviewed policy of every HiveXUI browser
  client of the installed products in `IAM_BROWSER_CLIENT_POLICIES`, merged into the JSON there.
- In Emberpath's environment file: `EMBERPATH_PASSWORD_RELAY=false`.
- It copies each file it changes to `config/.browser-signin/STAMP/`, moves the active plan's
  pinned deployment inputs with the change, recreates Oathweave and Emberpath when their
  environment changed and waits until they are healthy.
- Then it creates the missing public browser clients in Oathweave's store and adds their
  permissions to `SUITE_ADMIN`, as before.

It reads first and asks once; `--yes` applies unattended. An installation that already has
everything (every fresh installation) shows "nothing to add" and is not changed.

**Steps.** `ID` is your installation; `/opt/hive` its directory on the Oathweave host.

1. Before the upgrade, preview with the new controller; it only reads:

   ```bash
   ./hive.sh console-clients check --config ~/.config/hive/ID/installation.json --release 3.15.1
   ```

   `To add ...` lines are what `post-upgrade` will add. Resolve every `Needs attention` line by
   hand first (for example a `runtime.json` issuer that is not Oathweave's browser issuer). On an
   installation owned by root, set `hosts.HOST.sudoPasswordFile` in the installation file so the
   command can write the environment files.
2. Upgrade as usual (`./hive.sh upgrade ... --release 3.15.1`); it takes the pre-change backup.
3. Run `./hive.sh post-upgrade --config ~/.config/hive/ID/installation.json --release 3.15.1`
   (add `--yes` when unattended).
4. Every `Kept on HOST` line is a value you set that differs from the reviewed one. In particular
   `EMBERPATH_PASSWORD_RELAY=true` keeps the relay on: remove the line (the default is off), then
   run `post-upgrade` again.
5. Sign out of the console and in again.

**Verify.**

- `./hive.sh console-clients check --config ...` prints `Browser sign-in settings: nothing to add`
  and `Nothing to add`, and exits 0. `./hive.sh doctor` passes.
- Browser discovery answers on the console:
  `curl -fsS "https://console.example.com/api/oathweave/oauth/.well-known/openid-configuration?client_id=hivexui-emberpath" | jq '{issuer,authorization_endpoint}'`
  shows the browser issuer and `https://console.example.com/auth/authorize`.
- In HiveXUI, sign out and in: the sign-in is Oathweave's page. Start a sensitive action (for
  example an Emberpath key change): it sends you to Oathweave's page again, also with MFA or a
  passkey, and never shows a password form of its own.

**Rolling back.** A code-only rollback to 3.15.0 is allowed, but `post-upgrade` changed
environment files that 3.15.0's own plan pinned, so a rollback with the same configuration stops
at staging with "Deployment input artifacts changed for this plan". Set a new
`configurationRevision` in `installation.json` first (a value it has not had before), then roll
back from the retained 3.15.0 checkout:

```bash
./hive.sh rollback --config ~/.config/hive/ID/installation.json --release 3.15.0
```

The added settings stay: 3.15.0's Oathweave and HiveXUI use them as they are, and its Emberpath
2.9.0 does not know `EMBERPATH_PASSWORD_RELAY`, so its password sign-in works again. If a rollback
already stopped that way, the transaction stays open (on an installation that fresh setup
initialized with 3.15.0's plan it cannot close as aborted): put back the pinned files, which are
the `config` directory of the upgrade's `pre-upgrade-*` backup when nothing else changed
configuration between that backup and the 3.15.0 plan, and repeat the same rollback command. To
remove the added settings themselves, use the undo in
[browser sign-in settings](deployment/FULL.md#browser-sign-in-settings) while nothing else changed
those files since `post-upgrade`. The browser clients that were created stay in Oathweave's store;
they are harmless without their policies.

**From 3.14.x, and going back.** An upgrade from 3.14.x crosses 3.15.0's data formats: run it
with `--allow-migrations`, read "Suite 3.15.0" below first, and keep the `pre-upgrade-*` backup it
takes, because no code-only rollback reaches 3.14.x. The way back is a restore of that backup, from
the 3.15.1 release checkout. Restore refuses configuration that changed since the backup ("Secrets/
configuration changed since backup"), and the upgrade and `post-upgrade` both change it (the
browser sign-in settings and `config/.browser-signin/`, and HiveMem's
`config/.memory-identity-renames.json`). So put the archive's configuration back while the
services are held, between the two restore commands of [backups](deployment/BACKUPS.md#preparing-a-restore-approval):

```bash
./hive.sh restore --config ~/.config/hive/ID/installation.json --archive pre-upgrade-STAMP --prepare-reconciliation --yes
# Services are held. Keep the current configuration beside it and put back the archive's:
sudo mv /opt/hive/config /opt/hive/config.before-restore
sudo tar -xzf /opt/hive/backups/pre-upgrade-STAMP/state.tar.gz -C /opt/hive --same-owner --same-permissions config
# Save the printed template as approval.json, review it, set subsequentWritesReconciled to true:
./hive.sh restore --config ~/.config/hive/ID/installation.json --archive pre-upgrade-STAMP --reconciliation approval.json --yes
```

The installation then runs 3.14.x again with the data and configuration of the backup; check it
with `./hive.sh doctor` from the 3.14.x release checkout. To upgrade again, first set a new
`configurationRevision` in `installation.json`: the earlier upgrade's plan pinned the configuration
`post-upgrade` wrote, so repeating it stops with "Deployment input artifacts changed for this plan".

## Suite 3.15.0: product security round

3.15.0 pins Oathweave 2.6.0, Emberpath 2.9.0, HiveMem 1.12.0, HiveSkills 1.11.1, HiveXUI 0.13.0,
Cindertrace 0.10.0, ChatterMost 0.10.0, Emberfold 0.5.0, Ardent Project Studio 0.7.0,
Embermend 0.6.1, Magnus 3.4.1 (server, fleet gateway and host agent, which stages Ardent 3.5.1),
the Hive Registry 1.6.0 (image 2.0.14, which advertises Cindertrace's `audit.v1` export), and
selects the datastore profile `runtime-2026-11-pg1712-zstd-openssl`. The ingress image and the
storage recovery profile are those of 3.14.3. The controller changes; the
generic sections above marked "from 3.15.0" describe its new features. Read all of this before you
run `plan`.

**Every upgrade to 3.15.0 needs `--allow-migrations`**, and its way back is the pre-upgrade backup:

- Oathweave 2.5.0 and 2.6.0 add five SQLite migrations, one of which drops the legacy
  `encryptedPassword` column, and refuse to start while any is pending. The suite declares the new
  format `oathweave-managed-format-2`: the upgrade runs `oathweave migrate --backup-dir
  /data/migration-backups` on the rehearsal copy, then once on the stopped live store. No earlier
  Oathweave reads the migrated database, so a code-only `rollback` from 3.15.0 is refused;
  `./hive.sh restore` of the verified pre-upgrade backup is the way back.
- HiveSkills 1.10.0 adds `managed-format-4` and `-5` (two additive tables); the suite declares
  `hiveskills-managed-format-5`, which its `migrate` reaches from `managed-format-3` in one run.
- On a full installation, Cindertrace 0.10.0 (`source_poll_stats`), Embermend 0.5.0
  (`list_paging`) and Magnus 3.4.1 (two fast migrations) each apply additive migrations through
  their signed initialization, verified on the restored copy first.
- Ardent Project Studio 0.7.0 applies its one-way migrations 11 (`file_deletion`) and 12
  (`project_membership_purge`) itself when it first starts, which the rehearsal exercises on the
  copy. Studio 0.5.x and 0.6.x then refuse the database.
- The Redis image changes (`hive-redis` 8.2.10-3, OpenSSL 3.5.9-r2 for CVE-2026-124709). Redis
  8.2.10 and its AOF and RDB formats are unchanged, so this is no storage transition; the Redis
  containers are recreated. PostgreSQL and Qdrant keep their images.

**ChatterMost moves from 0.7.2 to 0.10.0 in one step.** ChatterMost's own Compose release manager
only upgrades through its stepping stones (0.7.2 to 0.8.0 to 0.9.0 to 0.10.0). The suite upgrades
directly, because what those stones protect is already covered. ChatterMost's Prisma migrations and
stored layout are unchanged from 0.7.2 to 0.10.0, and the migrator still verifies the exact
migration lineage. Its one-time startup step, moving Policy-form retention values onto channels,
runs at 0.10.0's first start as it does in 0.8.0. The rule that a rollback must land on a release
that can verify scrypt passwords (0.9.0 or later) holds because 3.15.0 cannot be rolled back
code-only (Oathweave above): its way back restores the pre-upgrade backup, whose password hashes
0.7.2 verifies. Before upgrading:

- **Channels with a retention limit lose older posts and files about a minute after ChatterMost
  starts**, then hourly, permanently, with their edit history, reactions and attachments. Earlier
  releases saved the channel Policy form's **Retention days** but never applied it; 0.10.0 moves
  every saved value onto its channel and enforces it, together with limits set through the channel
  patch or import APIs. A thread is purged when its newest post is older than the limit. List the
  affected channels on the ChatterMost host (substitute your installation directory for
  `/opt/hive`):

  ```bash
  sudo docker compose -f /opt/hive/compose.json exec -T chattermost-postgres psql -X -U chattermost_app -d chattermost -c \
    "SELECT c->>'id' AS channel_id, c->>'name' AS channel, c->'retentionDays' AS api_limit, c->'agentPolicy'->'retention_days' AS form_limit FROM \"RuntimeState\", jsonb_array_elements(\"value\"->'channels') AS c WHERE \"key\" = 'default' AND (c->'retentionDays' <> 'null'::jsonb OR c->'agentPolicy' ? 'retention_days')"
  ```

  No rows means nothing will be purged. To keep a listed channel in full, clear its limit while
  still on 3.14.x: for `form_limit`, empty **Retention days** in its Policy panel and save; for
  `api_limit`, send `PUT /api/v4/channels/CHANNEL_ID/patch` with `{"retention_days": null}` as a
  system admin. From 0.9.0 only system admins can set limits (audited as
  `channel.retention_changed`); each purge is audited as `channel.retention_purged`.
- **The first sweep also removes attachment files of posts deleted earlier, and uploads older than
  a week that no post references.** Set `ORPHAN_UPLOAD_GRACE_HOURS=0` in `config/chattermost.env`
  before the `plan` to keep the uploads.
- New and changed passwords are hashed with scrypt (`PASSWORD_HASHING=scrypt`, the 0.10.0 default);
  bcrypt hashes are replaced at each account's next sign-in. Oathweave sign-in is unaffected.
- Post `order` lists are newest first; deleting a thread's root deletes its replies; the import
  helper no longer accepts `--token`; the container health check calls `/health/ready`, so a
  database outage marks ChatterMost unhealthy.

**Oathweave 2.4.0 to 2.6.0.**

- Group role assignments now reach tokens: a member of a group gains its roles and permissions at the
  next sign-in or refresh. Review group role assignments before upgrading.
- Confidential clients must send their secret on the `refresh_token` grant. Refresh tokens stop at
  their session's hard expiry (`JWT_REFRESH_TTL`), and replaying a rotated refresh token revokes the
  session (`token.refresh_reuse`). TOTP codes are accepted once. HTTP Basic client credentials are
  form-URL-decoded. The token, introspection and revocation endpoints are throttled per address.
  HiveXUI's public PKCE clients are unaffected.
- Account lockout follows the stored password policy (5 attempts, 15 minutes by default) instead of
  `RATE_LIMIT_*`. Introspection and revocation are limited to the issuing client unless it holds
  `iam:tokens:introspect` or `iam:tokens:revoke`, and `allowedIps` also applies at the token
  endpoint. Writes with the `hive-router` token need `x-hive-operator`.
- id tokens and UserInfo carry `preferred_username` and `name` only with the `profile` scope and
  `email` only with `email`; id tokens always carry `sid` and `auth_time`. Relying-party tokens are
  audience-bound.
- Deactivating or deleting a user revokes their sessions and refresh tokens, and a browser sign-out
  revokes the session's refresh tokens. Revocations are published at `GET
  /api/oathweave/hive/events` (`session.revoked`, `user.sessions_revoked`; needs
  `iam:tokens:introspect` or `iam:sessions:revoke`). No 3.15.0 product follows the feed yet.
- Add `IAM_PUBLIC_URL` before the `plan`, as
  [OIDC discovery](#client-addresses-and-oidc-discovery-from-3150) describes; without it native
  discovery answers 503.

**Emberpath 2.7.0 to 2.9.0** (no data format change).

- `POST /api/pull` needs a client key with the `ollama:manage` (or `*`) scope.
- `/api/auth/login` and `/api/auth/reauthenticate` answer an MFA-enabled Oathweave administrator
  with `401 MFA_REQUIRED` and accept `mfaCode`.
- A provider's `timeoutMs` is an idle timeout per wait, and its `concurrency` limits running
  streams; review both for long streams.
- Upstream response headers are allowlisted (`x-request-id` and `x-ratelimit-*` arrive as
  `x-emberpath-upstream-*`), and a 403 no longer includes `route_decision`. IAM-proxy writes need
  `iam:*` permissions instead of `router:admin:write`. Circuit breakers use a 60-second window.
- Oathweave token URLs must be HTTPS off loopback; the suite's are.
- The controller sets `EMBERPATH_TRUSTED_PROXIES`, as described above.

**HiveMem 1.10.0 to 1.12.0** (no data format change).

- `/v1/health` reports `release` as the package version (`1.12.0`), no longer `1.2.2`.
- POST routes accept `Idempotency-Key`. Its records are kept in the process for 24 hours.
- Administering the implicit `default` workspace needs the admin role.
- Search is limited to 600 requests a minute (429), and errors use `error:{code,message,requestId}`.
- Oathweave tokens get 5 seconds of clock tolerance, and a sign-out can take up to 3 seconds to
  reach HiveMem.
- 1.11.0 writes a version 2 pending-write journal that 1.10.x and older refuse; the backup is the
  way back.

**HiveSkills 1.10.0 to 1.11.1.**

- Request bodies are limited to 64 KiB per route; a release upload may be up to 70 MiB.
- Errors carry `error.message`, and health `release` is the package version.
- Failed sign-ins are throttled per client, 10 in 5 minutes. The controller sets
  `HIVE_SKILLS_TRUSTED_PROXIES`.
- Pinning publisher keys makes the Hermes bridge refuse unsigned releases. Redeploy the bridge
  (`scripts/deploy-hermes-agent.sh`) after upgrading.

**Cindertrace 0.9.0 to 0.10.0.**

- The controller sets `CINDERTRACE_TRUSTED_PROXIES=ingress` when the ingress runs on Cindertrace's
  host and Cindertrace has no published endpoint, so sign-in throttling and the API rate limits
  apply per browser again (see
  [client addresses](deployment/README.md#client-addresses-and-reverse-proxies)). With a published
  endpoint it keeps the default, `loopback`.
- Approvals fail with 503 `DISPATCH_DISABLED` while `SECURITY_DISPATCH_ENABLED` is not `true`, and
  undecided previews and approval requests expire after ten minutes.
- Startup stops on invalid settings, and on a `DASHBOARD_*` setting that disagrees with its
  `CINDERTRACE_*` name. The old HS256 console tokens are refused, and `SECURITY_CONSOLE_TOKEN_SECRET`
  is no longer read.
- Viewers can read the overview, sources and policies. Optional TOTP and extra local accounts need
  HiveXUI 0.13.0.

**Embermend 0.4.0 to 0.6.1.**

- Work whose stored operator grant no longer matches `EMBERMEND_IDENTITY_GRANTS` fails with an
  `ACTOR_*` code, and its scheduled occurrences are blocked. Review the `job.authority-*` and
  `schedule.blocked` audit entries.
- An identity-provider outage answers 503 `IDENTITY_PROVIDER_UNAVAILABLE`.
- The API health check reads `/health/ready`, which checks PostgreSQL.
- List endpoints page with cursors.
- The default authority source stays the grants list. Oathweave role authority is opt-in.

**Ardent Project Studio 0.7.0.**

- Projects stay open to everyone linked until an owner limits their members.
- `GET /people` is limited to administrators and project owners.
- Uploads whose bytes do not match their type get 422 `CONTENT_MISMATCH`.
- An hourly sweep removes stored bytes nothing references.
- `ardent-studio backup DIR` is new. HiveXUI 0.13.0 has the Members and Purge views.

**Emberfold 0.5.0** has no data. A credentialed HTTP provider must use HTTPS unless it is on
loopback; the suite configures none.

**HiveXUI 0.13.0.**

- Requests time out after 30 seconds for reads and 120 seconds for writes.
- A 401 checks the Oathweave session, and signing out signs out every tab and ends the ChatterMost
  session.
- The sign-in form has no prefilled username.
- Do not cache `/version.json` at a proxy in front of the console.

**Magnus 3.4.1, its host agent and Ardent 3.5.1.**

- Upgrade the host agents before the server. A 3.4.1 server refuses file pushes, role applications
  and library skill deploys to an older agent with 409 `AGENT_FILE_WRITE_UNSUPPORTED`. On an
  installation whose host agent the suite installed, run `./hive.sh magnus-agent install --release
  3.15.0` before the upgrade, or `./hive.sh post-upgrade --yes` straight after it. Update other
  fleet agents from Magnus.
- After the agents run 3.4.1, re-run `sudo magnus-agent install-service` on each node for the
  tighter systemd unit.
- Writes to system paths need the ADMIN role, `/dev` is refused, and paths must be absolute.
- Agent command `args` are literal arguments.
- Agents answer 413 for request bodies over `MAGNUS_AGENT_BODY_LIMIT_BYTES` (16 MiB).
- Hermes installs run one pinned, hash-checked installer as the Hermes home's owner. Set
  `HERMES_USER` on a node whose Hermes lives in another account's home.
- AI tools that need approval pause on every chat path, including non-streaming chat, and
  scheduled AI operations stop at such a tool.
- `MAGNUS_BACKUP_KEEP` now deletes older dumps.
- An external Magnus whose `IAM_CORE_URL` is plain HTTP to a host other than loopback refuses to
  start: switch it to HTTPS first. A suite-managed Magnus trusts Oathweave through
  `OATHWEAVE_ISSUER` and is unaffected.
- Ardent profiles keep their version until you update them in Magnus > Ardent, after the node
  agents run 3.4.1: Ardent 3.4.0 and later accept the management token only with the `Bearer`
  scheme. Ardent 3.4.0 applies `execution.max_parallel_tasks` above 4; set 4 to keep the previous
  concurrency.

## Suite 3.14.3: Magnus 3.3.6 XML dependency fixes

3.14.3 pins Magnus 3.3.6 for the server, fleet gateway and host agent. An upgrade from 3.14.2
requires no new migrations or settings. An upgrade from 3.14.1 or earlier includes the 3.14.2 Magnus
migration, so on an installation with a suite-managed Magnus (the full profile) it needs
`--allow-migrations`. After upgrading the suite, run `./hive.sh post-upgrade --yes`
with the same installation config to update the Hive-managed host agents. Update independently
installed fleet agents from Magnus.

## Suite 3.14.2: Magnus 3.3.5, agent definitions and Ardent 3.2.1

3.14.2 pins Magnus 3.3.5 for the server, the fleet gateway and the host agent package (its agent
stages Ardent 3.2.1). Every other product, the datastore and storage recovery profiles and the
controller are those of 3.14.1.

- **Migration.** A suite-managed Magnus (the full profile) applies
  `20261124190000_ardent_agent_operation_definition_kind`, a fast additive change to one check
  constraint, so on such an installation `plan`, `rehearse` and `upgrade` from 3.14.1 need
  `--allow-migrations`. An installation without Magnus, or with an external Magnus, needs none (an
  external Magnus is upgraded on its own host). Existing rows are unchanged; a rollback restores the
  pre-upgrade backup.
- **Agent definitions.** Installing a portable agent definition
  (`POST /api/v1/ardent/agent-definitions/install`, Studio's "Create agent from definition") works
  again; on 3.14.0 and 3.14.1 it failed with 500.
- **Host agents.** `./hive.sh post-upgrade --yes` (or `./hive.sh magnus-agent install`) moves the
  agents the suite installs to 3.3.5; fleet agents that you installed yourself are upgraded from
  Magnus as before. Ardent profiles keep running the version they have until you update them in
  Magnus > Ardent; 3.2.1 changes only the client package, not the runtime.

## Suite 3.14.1: agent model route, Magnus 3.3.3 and Zstandard 1.6.0

3.14.1 pins Magnus 3.3.3 (server, fleet gateway and host agent), HiveSkills 1.9.1 and Cindertrace
0.8.2, and selects the datastore profile `runtime-2026-11-pg1712-zstd` (`hive-postgres` 17.12-3 and
18.7-3 with Zstandard 1.6.0, CVE-2026-124851). Every other product, Redis, Qdrant and the storage
recovery profile are those of 3.14.0. It adds no data migration, so an upgrade from 3.14.0 needs no
`--allow-migrations`; the PostgreSQL images change only a library, so there is no storage transition.
The controller changes.

- **Magnus 3.3.3** checks Emberpath at its model API in the agent dependency report (a console's
  root health is not Emberpath's), and treats an empty `Last-Event-ID` on an Ardent task stream as no
  cursor, so a stream opened through the console no longer fails with 400. Its host agent's native
  snapshot knows the Ardent 3.2.0 tables: on 3.14.0 with Magnus 3.3.0, a native backup or upgrade of
  an installation whose host agent owns an Ardent 3.2.0 profile (guided Ardent setup creates one)
  captured the profile and then held, leaving it stopped. Upgrade the host agent to 3.3.3 first
  (`./hive.sh magnus-agent install --release 3.14.1`), then upgrade the suite.
- **HiveSkills 1.9.1** lists `skills.pinned-release.v1` in its health responses, so a Magnus without
  the Hive Registry can tell that pinned releases are available.
- **A fresh installation's Magnus gets `MAGNUS_ARDENT_EMBERPATH_URL=<console origin>/v1`.** New Agent
  writes that address into an agent that uses an Emberpath model alias, and the agent calls it from its
  own host. An installation set up before 3.14.1 keeps its Magnus environment; to use Emberpath aliases
  there, add the line to `config/magnus.env` before you run `plan`, so the pre-change backup and the
  plan include it:

  ```bash
  printf 'MAGNUS_ARDENT_EMBERPATH_URL=%s/v1\n' "$(jq -r .origin ~/.config/hive/ID/installation.json)" >> /opt/hive/config/magnus.env
  ```

  An external Magnus is configured on its own host, as before.
- **Setup waits for apt.** Installing prerequisites, Node.js for the Magnus agent and the full-node
  packages now waits up to 10 minutes while another package manager, such as the unattended upgrades
  of a freshly booted machine, holds apt's lock, instead of failing.

## Suite 3.14.0: Ardent execution recovery, lineage and artifact transfer v2

3.14.0 pins Magnus 3.3.0 (server, fleet gateway and host agent, which carries Ardent 3.2.0),
Ardent Project Studio 0.5.1, Emberpath 2.6.0, HiveSkills 1.9.0, HiveXUI 0.12.0, Oathweave 2.3.3
and the Hive Registry 1.5.0 (image 2.0.13). HiveMem, Cindertrace, ChatterMost, Emberfold, Embermend,
the ingress image and the datastore and storage recovery profiles are those of 3.13.5. Oathweave
2.3.3 fixes fresh installations, which failed on Oathweave's first start from 3.13.0 to 3.13.5;
it changes nothing for an existing installation. The
controller changes too: the ingress allows the new Magnus browser routes, and a new Studio is
named by its installation.

**Take the upgrade with `--allow-migrations`.** Emberpath 2.6.0 moves its router data from
`emberpath-managed-format-2` to `emberpath-managed-format-3`, which adds six nullable `Trace`
columns and two indexes. The change is additive and fast. Every installation has Emberpath, so
every upgrade to 3.14.0 needs the flag; without it the upgrade stops before any service is stopped:

```bash
./hive.sh plan --config ~/.config/hive/ID/installation.json --release 3.14.0 --allow-migrations
./hive.sh upgrade --config ~/.config/hive/ID/installation.json --release 3.14.0 --allow-migrations
```

The installer takes and verifies the pre-change backup, runs `emberpath migrate` on the restored
copy, then once on the stopped live store, as described in
[Suite 3.4](#suite-34-emberpath-and-hiveskills-data-formats). The transition is declared from
`managed-format-2` only: an installation still on a release before 3.4.0 (`emberpath-v1`) upgrades
to a release from 3.4.0 to 3.13.5 first. A code-only `rollback` from 3.14.0 is refused, because no
earlier release reads the new format; recover with the verified pre-upgrade backup.

**Ardent Project Studio: back up, migrations 7 to 10 are one-way.** Studio 0.5.1 runs its
migrations 7 to 10 on its first start. They are additive and keep existing rows, but Studio 0.4.x
no longer starts on a database they have run on. The upgrade's pre-change backup covers Studio's
data; keep it until you have checked Studio on 0.5.1, because going back to 0.4.x means restoring
it. Studio 0.5.1 still works with an older Magnus: task recovery, Ardent lineage, artifact transfer
v2 and definition deploy need Magnus 3.3.0 and agents that report those capabilities, and fall back
otherwise.

- The Studio of a fresh installation gets `ARDENT_STUDIO_INSTANCE_ID=<installation ID>`, so its
  execution references name the installation (`hive.sh add` does not add Studio). An existing Studio keeps the default `local`, which is fine. To use the
  installation ID, add the line to `config/ardentstudio.env` before you run `plan`, so the
  pre-change backup and the plan include it. References recorded earlier keep `local`.

**Ardent 3.2.0: interrupted tasks resume after a restart by default.** An agent's task that was
`running` continues under the same ID from its last completed model or tool boundary instead of
becoming `unknown`; a task with an unsettled effect is held for a decision, which Studio and
HiveXUI offer. Set `execution.recovery.enabled: false` in the profile's Ardent configuration for
the earlier behaviour. Release any extension package that pins an exact `@hivemagnus/ardent` peer
for 3.2.0 before Magnus moves the agents: a managed upgrade holds the runtime when a peer differs.
Profiles keep their installed Ardent until a managed upgrade moves them; until then the new
recovery, lineage and artifact reads answer `409 unsupported_capability`.

**Magnus 3.3.0** adds no migration. Host agents: `./hive.sh post-upgrade --yes` (or
`./hive.sh magnus-agent install`) moves the agents the suite installs to 3.3.0; fleet agents that
Magnus manages move with `magnus-server agents upgrade --to 3.3.0`. An external Magnus is upgraded
outside this release, and the **Installed software** page lists it as differing until it runs
3.3.0.

- Magnus 3.3.0 has new optional settings `MAGNUS_HIVE_REGISTRY_URL` and
  `MAGNUS_HIVE_REGISTRY_TOKEN_FILE` for [agent dependency discovery](deployment/FULL.md#agent-dependencies).
  The suite does not set them, on a fresh Magnus or an existing one, and you do not need them: the
  suite already configures HiveMem and HiveSkills for Magnus explicitly, and an explicit setting
  always wins. The Registry's internal endpoints are addresses on the installation's private
  network, which agents on fleet hosts cannot reach, so a Registry-resolved Emberpath would give
  New Agent a model URL those agents cannot use. Until Magnus distinguishes the URL it uses from
  the one it gives agents, `doctor` and `ardent status` report Emberpath as `missing` unless
  `MAGNUS_ARDENT_EMBERPATH_URL` is set; neither fails because of it.

**Ingress.** The Magnus browser allowlist adds `GET /api/v1/ardent/dependencies` and
`POST /api/v1/ardent/agent-definitions/validate` and `/install`, and forwards `Range` and
`If-Range` when the browser sends them, so HiveXUI can show the dependency report and resume an
artifact download. The upgrade installs the new Caddyfile with the release.

## Suite 3.13.5: agent checklist item

3.13.5 is a controller release with the product pins, datastore profile and storage recovery profile
of 3.13.4 (Magnus 3.2.1, Hive Registry 1.4.2). Upgrade from 3.13.0 or later with `plan` and
`upgrade` as usual; no flag is needed.

- After an upgrade that changes the Magnus agent pin, an unattended `post-upgrade` without `--yes`
  still does not update the agent on the Magnus host, and now says that unattended use needs
  `--yes`. Run `./hive.sh post-upgrade --yes`, or `./hive.sh magnus-agent install`.
- `./hive.sh magnus-agent install` on the Magnus host now records `magnus-agent-enrolled` as done once
  the pinned agent runs and Magnus has accepted its heartbeat. Previously the item stayed pending
  until `post-upgrade` ran again. An agent on a fleet host never settles it.

## Suite 3.13.4: Hive Registry 1.4.2

3.13.4 pins the Hive Registry 1.4.2 (image 2.0.12) and is otherwise 3.13.3: Magnus 3.2.1, the same
other products, datastore and storage recovery profiles, and the same controller. The Registry's
startup line now reports the port it is bound to and its two flags, and logs nothing taken from
its environment. There are no Registry schema or API changes.

- Upgrade from 3.13.0 or later with `plan` and `upgrade` as usual; no flag is needed. An
  installation on 3.13.2 or earlier also gets Magnus 3.2.1; see "Suite 3.13.3" below.

## Suite 3.13.3: Magnus 3.2.1

3.13.3 pins Magnus 3.2.1 for the server, the fleet gateway and the host agent. Every other product,
the datastore profile, the storage recovery profile and the controller are the same as in 3.13.2.
Magnus 3.2.1 changes no settings or migrations: its server and console packages ship
production-only `npm-shrinkwrap.json` files, so a native npm install no longer records their
development tooling as `extraneous` lock entries.

- Upgrade from 3.13.0, 3.13.1 or 3.13.2 with `plan` and `upgrade` as usual; no flag is needed.
- Host agents: `./hive.sh post-upgrade` (or `./hive.sh magnus-agent install`) moves the agents
  the suite installs to 3.2.1. Fleet agents that Magnus manages move with
  `magnus-server agents upgrade --to 3.2.1`.
- An external Magnus is upgraded outside this release. The **Installed software** page compares
  it with this release's pins: a Magnus and agents on 3.2.1 match 3.13.3, and ones still on 3.2.0
  are listed as differing until they are upgraded.

## Suite 3.13.2: console-clients checklist

Suite 3.13.2 pins the same products as 3.13.0 and 3.13.1, and only the controller changes, so run it
from its own release checkout. Upgrading from 3.13.0 or 3.13.1 needs no flag and no configuration
change. From 3.12.9, follow the 3.13.0 steps below with 3.13.2, including the `hivexui-registry`
policy before any `plan`, `rehearse` or `upgrade`.

- `console-clients add` reads Oathweave before it asks for confirmation. When every client exists
  and `SUITE_ADMIN` has their permissions, it changes nothing and records
  `oathweave-console-clients` as done, without `--yes`. An unattended `post-upgrade` therefore no
  longer leaves that item pending after each upgrade. Earlier controllers left it pending; settle
  it there with `./hive.sh setup done oathweave-console-clients` once the clients exist.

```bash
./hive.sh upgrade --config ~/.config/hive/ID/installation.json --release 3.13.2
```

## Suite 3.13.1: controller fixes

Suite 3.13.1 pins the same products as 3.13.0, and only the controller changes, so run it from its
own release checkout. Upgrading from 3.13.0 needs no flag and no configuration change. From 3.12.9,
follow the 3.13.0 steps below with 3.13.1, including the `hivexui-registry` policy before any
`plan`, `rehearse` or `upgrade`.

- `rehearse` followed by `upgrade` under one plan works again when the release changes the ingress
  Caddyfile. 3.13.0 refused the upgrade with "Deployment input artifacts changed for this plan".
- A failed read-only check (stage, compatibility, preflight, native preparation) closes its
  transaction as aborted on an installation migrated from native services, as it does on others.
  3.13.1 does not close a transaction that a 3.13.0 controller already left prepared; `doctor`
  reports it as an incomplete transaction.

```bash
./hive.sh upgrade --config ~/.config/hive/ID/installation.json --release 3.13.1
```

## Suite 3.13.0: Hive Registry 1.4.1 and the Installed software view

Suite 3.13.0 pins the Hive Registry 1.4.1, HiveXUI 0.11.0 and Magnus 3.2.0 (the server, the fleet
gateway and the host agent package), and adds HiveXUI's Installed software view: the signed
release's pins beside what each host reports it runs. No storage format changes and no product has
a migration, so an upgrade from 3.12.9 needs no flag. The controller changes, so run 3.13.0 from
its own release checkout. For an existing installation:

1. Before any `plan`, `rehearse` or `upgrade` of 3.13.0, add the `hivexui-registry` policy to
   `IAM_BROWSER_CLIENT_POLICIES` in `config/oathweave.env`, as `deployment/FULL.md`, "Hive
   Registry inventory", describes. A rehearsal or upgrade pins the deployment inputs of its plan,
   so an edit after one of them makes that plan refuse ("Deployment input artifacts changed for
   this plan") until the installation has a new `configurationRevision`.
2. Upgrade. The controller writes `config/hive-registry/identity.json` and `authority.pem`.
3. Run `./hive.sh console-clients add` (or `./hive.sh post-upgrade` where it runs it), then sign
   out of the console and in again.
4. Run `./hive.sh status` once, so the registry records what the hosts run.

With the 3.13.0 controller itself, do not run `rehearse` on its own before the upgrade: the
upgrade installs the new Caddyfile (which adds the Magnus installation route) after the
rehearsal pinned the old one, and refuses. The upgrade rehearses its own pre-change backup
anyway. Up to 3.13.0, an installation that moved from native services with `migrate-native`
does not close a transaction that failed in its read-only checks. Each further command then
stops with "A different transaction requires recovery". Releases after 3.13.0 fix both.

A rollback to a release with an older registry keeps both files and the recorded observations;
that registry ignores them. Step 1 and the new registry files change the deployment inputs that
3.12.9's own plan pinned, so a rollback to 3.12.9 stops with "Deployment input artifacts changed for
this plan" until the installation has a new `configurationRevision`: set one in
`installation.json`, then run the rollback from the retained 3.12.9 checkout.

```bash
./hive.sh plan    --config ~/.config/hive/ID/installation.json --release 3.13.0
./hive.sh upgrade --config ~/.config/hive/ID/installation.json --release 3.13.0
```

After upgrading, `./hive.sh post-upgrade` from the retained 3.13.0 checkout also updates the
installer-owned Magnus host agent to 3.2.0. An external Magnus and other fleet nodes are upgraded
by their own reviewed procedures. A native npm install of Magnus 3.2.0 no longer needs an `effect`
override; Magnus's own installation report shows whether it matches the shipped lock.

## Suite 3.12.9: effect 3.22.1 in the Prisma-based products

Suite 3.12.9 pins Oathweave 2.3.2, Emberpath 2.5.4, Embermend 0.3.4, Magnus 3.1.5 (the server,
the fleet gateway and the host agent package, with Ardent 3.1.4) and ChatterMost 0.7.2, each of
which forces the npm package `effect` to 3.22.1 (CVE-2026-121707). It also brings 3.12.8's
changes, HiveXUI 0.10.3 among them, because 3.12.8 was tagged but never published. The datastore
profile, the storage recovery profile and the controller are those of 3.12.7, and none of these
product versions has a database migration, so an upgrade from 3.12.7 needs no migration flag.

```bash
./hive.sh plan    --config ~/.config/hive/ID/installation.json --release 3.12.9
./hive.sh upgrade --config ~/.config/hive/ID/installation.json --release 3.12.9
```

After upgrading, run `./hive.sh post-upgrade` from the retained 3.12.9 checkout to update the
installer-owned Magnus host agent to 3.1.5. An external Magnus and other fleet nodes are upgraded by
their own reviewed procedures, not by this upgrade.

## Suite 3.12.8: HiveXUI 0.10.3, Embermend 0.3.3 and Magnus 3.1.4

Suite 3.12.8 was tagged but never published; upgrade to [3.12.9](#suite-3129-effect-3221-in-the-prisma-based-products) instead.

Suite 3.12.8 pins HiveXUI 0.10.3, Embermend 0.3.3 and Magnus 3.1.4 (the server, the fleet gateway
and the host agent package, with Ardent 3.1.4). Every other product pin, the datastore profile,
the storage recovery profile and the controller are those of 3.12.7, and none of these product
versions has a database migration, so an upgrade from 3.12.7 needs no migration flag.

```bash
./hive.sh plan    --config ~/.config/hive/ID/installation.json --release 3.12.8
./hive.sh upgrade --config ~/.config/hive/ID/installation.json --release 3.12.8
```

After upgrading, run `./hive.sh post-upgrade` from the retained 3.12.8 checkout to update the
installer-owned Magnus host agent to 3.1.4. An external Magnus and other fleet nodes are upgraded by
their own reviewed procedures, not by this upgrade.

## Suite 3.12.7: Oathweave client addresses

Suite 3.12.7 pins the same products as 3.12.6 and changes only the controller, so run it from its
own release checkout. Upgrading from 3.12.6 needs no migration flag.

```bash
./hive.sh plan    --config ~/.config/hive/ID/installation.json --release 3.12.7
./hive.sh upgrade --config ~/.config/hive/ID/installation.json --release 3.12.7
```

On an installation without `console.networkSubnet`, the upgrade sets Oathweave's
`TRUSTED_PROXY_IPS` to Docker's private ranges, so Oathweave limits sign-ins and records audit
events per browser instead of per ingress. It replaces a `TRUSTED_PROXY_IPS` you added to
`config/oathweave.env` by hand on such an installation; the private ranges include the suite
network's range that the earlier instructions named. Installations with a pinned network, which
includes every `migrate-native` installation, are unchanged. IP allowlists on Oathweave accounts or
clients now see browser addresses rather than the ingress's.

## Suite 3.12.6: ChatterMost 0.7.1

Suite 3.12.6 updates ChatterMost and its migrator to 0.7.1, a security release with no database
migration. Every other product pin stays that of 3.12.5. Upgrading from 3.12.5 needs no migration
flag. The controller changes, so run 3.12.6 from its own release checkout.

```bash
./hive.sh plan    --config ~/.config/hive/ID/installation.json --release 3.12.6
./hive.sh upgrade --config ~/.config/hive/ID/installation.json --release 3.12.6
```

ChatterMost 0.7.1 limits each client address to 200 open WebSocket connections, 120 handshakes a
minute and 20 connections that have not signed in, and counts sign-up, password changes and
password resets against the per-address sign-in budget (`RATE_LIMIT_LOGIN_SOURCE_MAX`, 20 a
minute). With the ingress on ChatterMost's host and no published ChatterMost port, the upgrade
sets ChatterMost's `TRUSTED_PROXIES` so these limits apply to each browser rather than to the
ingress; see [Client addresses and reverse proxies](deployment/README.md#client-addresses-and-reverse-proxies).
A ChatterMost placed on another host with a published port keeps using the connecting address.

## Suite 3.12.5: Fleet test submissions

Suite 3.12.5 updates HiveXUI to 0.10.2. The Fleet Submit test form now sends task UUIDs
that Ardent accepts. HiveXUI includes the patched nginx package, and Hive ingress 2.0.7
rebuilds Caddy with Go 1.26.11. Upgrading from 3.12.4 requires no migration flag.

```bash
./hive.sh plan    --config ~/.config/hive/ID/installation.json --release 3.12.5
./hive.sh upgrade --config ~/.config/hive/ID/installation.json --release 3.12.5
```

## Suite 3.12.4: guided setup

New installations launched with `--release latest` use the retained, verified checkout for
installation, certificate renewal and backup pruning. Use the checkout path printed by the launcher
when resuming setup with the exact version. Guided Tailscale setup accepts `tailscale` as the
HTTPS bind address and reuses the certificate it prepares, including for a custom HTTPS port.
Suite 3.12.4 uses the product and datastore digests from 3.12.3. Use the normal signed upgrade
from 3.12.3:

```bash
./hive.sh plan    --config ~/.config/hive/ID/installation.json --release 3.12.4
./hive.sh upgrade --config ~/.config/hive/ID/installation.json --release 3.12.4
```

## Suite 3.12.3: bounded container logs and security updates

Suite 3.12.3 pins HiveMem 1.9.1 and HiveXUI 0.10.1, which move to `@hivemagnus/hive-common` 0.5.1
(a fix for a polynomial regular-expression denial of service in the path handling of the
unauthenticated health endpoints), and the Hive Registry 1.3.2 (image 2.0.9), which no longer logs
successful health and readiness probes. Every other product pin, the datastore profile and the
storage recovery profile are those of 3.12.2 (Cindertrace 0.8.1, Emberpath 2.5.3 and Magnus 3.1.3).
None of the three has a schema migration: HiveMem 1.9.1 keeps 1.9.0's storage, so its signed
initialization verifier finds nothing pending on an installation already on 3.12.x, and an upgrade
from 3.12.2 needs no migration flag. The controller changes (bounded container logs, below), so a
checkout of the 3.12.2 tag refuses the 3.12.3 manifest; run 3.12.3 from a checkout of its tag
(`--release latest` or `--release 3.12.3`).

```bash
./hive.sh plan    --config ~/.config/hive/ID/installation.json --release 3.12.3
./hive.sh upgrade --config ~/.config/hive/ID/installation.json --release 3.12.3
```

**Bounded container logs.** From suite 3.12.3, every container the controller creates rotates its
Docker log (`json-file`, 10 MB per file, 3 files), as
[Container logs](deployment/README.md#container-logs) describes. The setting is part of the
rendered Compose file, and Docker Compose recreates a container whose configuration changed. So
the first upgrade to 3.12.3 recreates every container on each host, including datastores and other
services whose image is unchanged, instead of only restarting them. Data is kept: every store is a
bind mount of the installation's `data` directory.

The log of each replaced container is removed with it, so `docker logs` shows nothing from before
the upgrade. Save what you need first, for example
`docker compose -f /opt/hive/compose.json logs --no-color > /path/to/pre-upgrade.log`, with the
installation directory in place of `/opt/hive`. This is also how an oversized log goes away.

To use other bounds, set `containerLogs` (`{"maxSize":"50m","maxFiles":5}`) in the installation
file before the upgrade. Containers that the suite did not create keep their own log settings; see
[Container logs](deployment/README.md#container-logs) for a host-wide Docker default.

**Upgrading from 3.12.1, 3.12.0 or 3.11.x.** Follow [Suite 3.12.2](#suite-3122-cindertrace-081),
[Suite 3.12.1](#suite-3121-memory-identity-relink-fixes) and, from 3.11.x,
[Suite 3.12.0](#suite-3120-cindertrace-080-and-the-emberpath-memory-principal) with
`--release 3.12.3`: from 3.11.x the upgrade needs `--allow-migrations` where `hive-router` owns
HiveMem data, as for 3.12.0.

**Rolling back to 3.12.2.** Run the rollback from the 3.12.2 release checkout. It restores the
pre-upgrade backup and the older Compose file, and recreates every container again, with Docker's
unbounded default log and without the history of the 3.12.3 containers. Controllers before 3.12.3
refuse the `containerLogs` key, so remove it from the installation file first.

## Suite 3.12.2: Cindertrace 0.8.1

Suite 3.12.2 pins Cindertrace 0.8.1, for Cindertrace and the optional `cindertrace-collector`
component, which run the same image. Every other product pin, the datastore profile and the storage
recovery profile are those of 3.12.1 (HiveXUI 0.10.0, HiveMem 1.9.0, Emberpath 2.5.3 and Magnus
3.1.3). Cindertrace 0.8.1 has no schema migration, so the upgrade's Cindertrace verifier finds
nothing pending and an upgrade from 3.12.1 needs no migration flag. The controller changes (the
collector's source settings accept the quiet-source settings), so a checkout of the 3.12.1 tag
refuses the 3.12.2 manifest; run 3.12.2 from a checkout of its tag (`--release latest` or
`--release 3.12.2`).

```bash
./hive.sh plan    --config ~/.config/hive/ID/installation.json --release 3.12.2
./hive.sh upgrade --config ~/.config/hive/ID/installation.json --release 3.12.2
```

What changes in Cindertrace's collector:

- **UniFi flows from Loki.** UniFi Network 11 no longer logs firewall hits as syslog lines, so the
  `netflow` and `unifi_dns` sources went silent. The collector now reads a gateway's IPFIX or
  NetFlow v9 export decoded by GoFlow2 (JSON lines in Loki): each flow becomes a `netflow` event,
  plus `unifi_dns` activity when either port is 53, with byte, packet and flow counts scaled by the
  sampling rate. It also reads UniFi's CEF lines (Activity Logging to a SIEM server) on the Loki
  path. Point `LOKI_QUERY` at every stream of the gateway, as
  [Events from a separate logging host](deployment/FULL.md#events-from-a-separate-logging-host)
  describes, then repeat `cindertrace-collector add ID --run` to recreate the collector.
- **Summary rows.** Five-minute flow and firewall summaries no longer lose the rows of later polls
  of the same window as duplicates, so busy windows count every row.
- **Quiet sources.** A watched source whose polls succeed but that has had no event for
  `SECURITY_FUSION_QUIET_AFTER_HOURS` hours (default 6, `0` turns it off) reports `degraded` under
  **Cindertrace > Sources**. `SECURITY_FUSION_QUIET_SOURCES` lists the watched sources (default
  `netflow`). The defaults apply after the upgrade: a collector that polls `netflow` but receives
  no flows shows `netflow` as `degraded` after six hours. Set either in the collector's source settings file.

**Upgrading from 3.12.0 or 3.11.x.** Follow [Suite 3.12.1](#suite-3121-memory-identity-relink-fixes)
and, from 3.11.x, [Suite 3.12.0](#suite-3120-cindertrace-080-and-the-emberpath-memory-principal)
with `--release 3.12.2`: from 3.11.x the upgrade needs `--allow-migrations` where `hive-router`
owns HiveMem data, as for 3.12.0.

**Rolling back to 3.12.1.** Run the rollback from the 3.12.1 release checkout. It restores the
pre-upgrade backup; the 3.12.1 controller refuses a collector source settings file that sets the
quiet-source settings, so remove them before repeating `cindertrace-collector add ID --run` there.

## Suite 3.12.1: memory identity relink fixes

Suite 3.12.1 is a controller release. Every product pin, the datastore profile and the storage
recovery profile are those of 3.12.0 (Cindertrace 0.8.0, HiveXUI 0.10.0, HiveMem 1.9.0, Emberpath
2.5.3 and Magnus 3.1.3), and no storage format changes, so an upgrade from 3.12.0 needs no
migration flag. The controller has a new signed source digest, so a checkout of the 3.12.0 tag
refuses the 3.12.1 manifest; run 3.12.1 from a checkout of its tag (`--release latest` or
`--release 3.12.1`).

```bash
./hive.sh plan    --config ~/.config/hive/ID/installation.json --release 3.12.1
./hive.sh upgrade --config ~/.config/hive/ID/installation.json --release 3.12.1
```

The release fixes two cases of the HiveMem identity re-link that runs with
[Emberpath's memory principal](#emberpaths-memory-principal-hive-router-becomes-emberpath):

- **HiveMem's own admin token.** The re-link also re-issues `HIVEMEM_ADMIN_TOKEN` in HiveMem's
  environment when it was issued for the old ID, with the same role, scope and remaining lifetime.
  Under 3.12.0 an installation that completed the rename kept an operator token that HiveMem
  refuses.
- **An interrupted re-link.** A crash between moving a re-linked settings file into place and
  pinning it is now finished by repeating the same upgrade. The deployment-input checks first
  complete, or refuse, this plan's journaled change, and accept only files that hold their
  journaled original or staged content and a result equal to the journaled digest.

**Installations already on 3.12.0.** An installation that already completed the rename under
3.12.0 needs nothing extra and no flag. The upgrade's verifier finds the rename complete, and the
re-link that follows it re-issues a `HIVEMEM_ADMIN_TOKEN` still issued for `hive-router` (an
expired one is left as it is; issue a new one with `hivemem-server issue-token` when needed).
Fresh installations, and installations without data owned by `hive-router`, are not affected.

**Upgrading from 3.11.x.** Follow [Suite 3.12.0](#suite-3120-cindertrace-080-and-the-emberpath-memory-principal)
with `--release 3.12.1`: the upgrade needs `--allow-migrations` where `hive-router` owns HiveMem
data, as for 3.12.0, and now gets both fixes above, so a retry finishes an interrupted re-link.

**Rolling back to 3.12.0.** Run the rollback from the 3.12.0 release checkout. It restores the
pre-upgrade backup; both releases pin the same products.

## Suite 3.12.0: Cindertrace 0.8.0 and the emberpath memory principal

Suite 3.12.0 pins Cindertrace 0.8.0, HiveXUI 0.10.0, HiveMem 1.9.0, Emberpath 2.5.3 and Magnus
3.1.3 (the server, the fleet gateway and the host agent package, with Ardent 3.1.4). Every other
product pin, the datastore profile and the storage recovery profile are those of 3.11.2. Pass
`--release 3.12.0` to later commands, as described in
[the upgrade procedure](deployment/QUICKSTART.md#8-upgrade). From an earlier release, follow the
steps below for each release you skip.

**`--allow-migrations` where `hive-router` owns HiveMem data.** HiveMem 1.9.0 brings the signed
initialization that moves HiveMem data from `hive-router` to `emberpath`, described in
[Emberpath's memory principal](#emberpaths-memory-principal-hive-router-becomes-emberpath).
Installations migrated from the native Hive Router (`hive.sh migrate-native`) have such data, so
their upgrade needs `--allow-migrations`; without it the upgrade stops before any service is
stopped. Fresh installations need no flag. Run the read-only `rename-agent --dry-run` shown there
first to see what moves.

```bash
./hive.sh plan    --config ~/.config/hive/ID/installation.json --release 3.12.0 --allow-migrations
./hive.sh upgrade --config ~/.config/hive/ID/installation.json --release 3.12.0 --allow-migrations
```

**New controller.** The controller gains `hive.sh add`, the HiveMem rename and credential re-link
and the managed collector, so 3.12.0 has its own controller source and a checkout of the 3.11.2 tag
refuses the 3.12.0 manifest. Run 3.12.0 from a checkout of its tag; `--release latest` and
`--release 3.12.0` select it.

**Cindertrace's standalone console is gone.** Cindertrace 0.8.0 no longer ships its own console.
The suite already served Cindertrace through HiveXUI, so an installation with Cindertrace needs no
change; HiveXUI 0.10.0 adds a Cindertrace recovery sign-in with Cindertrace's local accounts for
when Oathweave is unavailable. Cindertrace's API, collector and schema migrations are unchanged
from 0.7.2, and its settings, including `SECURITY_CONSOLE_TOKEN_SECRET`, stay as they are.

**Adding Cindertrace to an installation.** An installation without Cindertrace can add it after
upgrading, with `./hive.sh add cindertrace --config FILE --release 3.12.0`; see
[Adding a product to an existing installation](deployment/FULL.md#adding-a-product-to-an-existing-installation).

**Managed collector.** The release offers the optional `cindertrace-collector` component, which
runs Cindertrace's collector inside the installation for sources outside it, such as a logging
host's Loki. No profile selects it, so an upgrade does not start it; add it with
`cindertrace-collector add ID --sources ... --run` and `./hive.sh add cindertrace-collector`, as
[Events from a separate logging host](deployment/FULL.md#events-from-a-separate-logging-host)
describes.

**Magnus 3.1.3.** An external Magnus is upgraded by its own procedure, not by this upgrade. A
leftover `SECURITY_FUSION_RECEIPT_SIGNING_KEY` in a Magnus server's settings is now ignored.

**Rolling back to 3.11.2.** Run the rollback from the 3.11.2 release checkout. It restores the
pre-upgrade backup, which holds HiveMem data and the memory credential from before the rename.
The `cindertrace-collector` component is new in 3.12.0 and 3.11.2 does not know it, so add it only
once you no longer expect to roll back.

## Suite 3.11.2: product maintenance releases

Suite 3.11.2 pins Oathweave 2.3.1, HiveMem 1.8.1, Emberpath 2.5.2, Magnus 3.1.2 (the server, the
fleet gateway and the host agent package) and Ardent Project Studio 0.4.3. HiveXUI stays at 0.9.2;
its Magnus browser contract is byte-identical to Magnus 3.1.2's. The datastore profile and the
storage recovery profile are those of 3.11.1, no storage format changes and none of these product
versions has a database migration, so an upgrade from 3.11.1 needs no flag. Pass `--release 3.11.2`
to later commands, as described in [the upgrade procedure](deployment/QUICKSTART.md#8-upgrade).
From an earlier release, follow the steps below for each release you skip, with 3.11.2 in place of
3.11.1.

**New controller.** The `hive.sh --help` text changed, so 3.11.2 has its own controller source and
a checkout of the 3.11.1 tag refuses the 3.11.2 manifest. Run 3.11.2 from a checkout of its tag;
`--release latest` and `--release 3.11.2` select it.

**Emberpath security export.** Emberpath 2.5.2 removes the static security-export credential,
which expired on 2026-09-30. `GET /api/security/events` accepts only the `security-exporter`
Oathweave client token. `HIVE_ROUTER_SECURITY_EXPORT_TOKEN_HASH` in `config/emberpath.env` is now
ignored and can stay. `HIVE_ROUTER_SECURITY_EXPORT_STATIC_FALLBACK_ENABLED=true` is still refused at
startup, as it has been since the credential expired, so a running Emberpath 2.5.1 needs no change.

**Oathweave SDK issuer.** The Oathweave server is unchanged. Its in-repository SDK now expects the
server's default issuer, `hive-iam`, when a verifier sets none. This affects only services built
against that SDK; no pinned suite image changes because of it, so an installation needs no change.

**Rolling back to 3.11.1.** Nothing to change first; the earlier product versions read the same
data. Run the rollback from the 3.11.1 release checkout.

## Suite 3.11.1: Cindertrace 0.7.2

Suite 3.11.1 pins Cindertrace 0.7.2, whose standalone console is built with Next.js 16.4.6 for
GHSA-mfr8-8qww-v76h. Every other product pin, the datastore profile, the storage recovery profile
and the controller are those of 3.11.0, and no storage format changes, so an upgrade from 3.11.0
needs no flag. Cindertrace 0.7.2 has no database migration. Pass `--release 3.11.1` to later
commands, as described in [the upgrade procedure](deployment/QUICKSTART.md#8-upgrade). From an
earlier release, follow the steps below for each release you skip, with 3.11.1 in place of 3.11.0.

**Shared controller.** 3.11.0 and 3.11.1 have the same controller source, so a checkout of either
tag can run both releases' commands; give the exact version to keep 3.11.1's pins. The
administrator access journals of 3.11.0 keep the same ownership under 3.11.1.

**Rolling back to 3.11.0.** Nothing to change first; Cindertrace 0.7.1 reads the same data.

## Suite 3.11.0: guided administrator product access

Suite 3.11.0 pins HiveMem 1.8.0 and ChatterMost 0.7.0, including the matching ChatterMost
migrator. These releases add product-owned native administrator provisioning with durable
receipts. All other product pins, datastore and storage recovery profiles, and storage formats
are unchanged from 3.10.0. An upgrade from 3.10.0 needs no `--allow-migrations`; older releases
retain the upgrade requirements documented below.

After upgrading, create your administrator in **Oathweave > Users**, then run:

```bash
./hive.sh admin-access setup --release 3.11.0
```

Choose the exact account and review its installed products. Hive requests sudo when needed,
creates separate native identities, installs their reviewed links and grants, adds the Suite
Administrator role and reconnects affected services. It preserves the initial operator, other
accounts, service identities and existing ownership. Sign out of HiveXUI and sign in with your
own account afterward. No manual identity-file editing is needed; see
[administrator product access](deployment/QUICKSTART.md#administrator-product-access).

The setup checklist now tracks `administrator-product-access` separately from `first-admin`.
Guided setup records both as done after it finishes. Upgrading alone does not choose an account
or grant product access automatically. A successful interactive upgrade offers the guided flow;
an unattended upgrade leaves it for you to run later. For an exact account, use
`admin-access setup alice`. Read its retained operation with `admin-access status alice`.
After an interruption, repeat the same
setup command to follow the original account IDs and protected receipts rather than creating a
replacement identity.

The command covers products managed by this installation; an external Magnus needs its own
installation owner. Native agent enrollment and service permissions stay unchanged. Embermend
application and target scopes stay explicit. If existing administrator permissions include web
terminal access, the review discloses it and Magnus keeps its usual recent-authentication check.

After guided administrator setup, keep using the retained 3.11.0 or a newer compatible
controller for maintenance. Earlier controllers change ownership of the new protected access
journals during privileged operations on operator-owned installations. Returning to one needs
a separately reviewed recovery procedure; retain the verified 3.11.0 backup and its receipts.

Take and rehearse a fresh backup after access setup. Restoring an archive from before a grant
change also requires reviewing its configuration changes with the installation owner; the restore
guard refuses to pair archived accounts with changed secrets or identity links.

## Suite 3.10.0: guided Ardent assistants and local native recovery

Suite 3.10.0 adds `./hive.sh ardent setup`: it installs the verified Ardent package staged by
Magnus and creates the default `assistant` profile through Magnus's durable New Agent workflow.
The guided local installer offers this after full-node enrollment. Existing installations can
run it from the retained 3.10.0 checkout when ready. Supply a model endpoint and model when
prompted; Hive configures HiveMem, starts the profile and tests real inference. See
[Create an Ardent assistant](deployment/FULL.md#create-an-ardent-assistant) for named profiles,
unattended settings and explicit recovery. Existing profiles are preserved; an upgrade never
creates or reconfigures one automatically.

Every product pin remains that of 3.9.8, including Magnus 3.1.1 and its staged Ardent 3.1.3.
The datastore and storage recovery profiles, initialization contracts and storage formats are
unchanged. An upgrade from 3.9.8 needs no `--allow-migrations`; older releases retain the upgrade
requirements documented below. Run `./hive.sh post-upgrade` to verify the existing agent and
package versions and settle applicable checklist steps. Package maintenance keeps enrollment
scope and existing native identities, credentials and journals.

Local native backup, rehearsal and restore now request ordinary sudo authorization from the
installation operator when needed. Protected unattended and remote privilege configuration
remains explicit. Profiles created through New Agent are included automatically in native suite
backups; do not duplicate them in installation.json `agents`. The recovery contracts and held
restore review remain unchanged. Keep the selected release checkout for later lifecycle commands
and scheduled services.

## Suite 3.9.8: guided setup and verified quick diagnostics

Suite 3.9.8 pins Magnus 3.1.1: the server, fleet gateway and node agent. Every other product
pin, datastore profile, storage recovery profile and storage format stays unchanged from 3.9.7,
so an upgrade from 3.9.7 needs no migration flag. The controller includes the guided setup fixes
below and has a new signed source digest. Existing backups and native profiles keep their
normal recovery contracts.

After upgrading, run `./hive.sh post-upgrade` from the retained 3.9.8 checkout to update the
installer-owned Magnus host agent to 3.1.1. Update other fleet nodes through their usual reviewed
agent upgrade workflow. Package updates preserve each node's existing enrollment scope; they do
not grant full-node capabilities automatically.

**Fresh local setup.** Full-node enrollment recognizes the exact backup-pruning job written by
this installation's current controller, after an independent privileged crontab read. The job
stays outside Magnus management. Edited jobs, duplicate jobs and unrelated user schedules still
require independent review. Successful certificate renewal scheduling and host-agent installation
are recorded immediately in the setup checklist, including when a later review fails. The initial
operator's personal administrator step remains pending. Child commands retain the selected release,
manifest, signature and trust key.

**Quick diagnostics.** The fixed **magnus status** action runs only the exact reviewed service
status diagnostic, with its bounded timeout, signed completion receipt and empty supervised process
group. Both the server and agent need 3.1.1 for the new completion registry. Unsupported quick
commands return an explanatory refusal before any work is registered or dispatched; use node
diagnostics or the dedicated managed operation instead. Verified historical uptime receipts keep
their original authority. Existing uncertain work is never relabeled or replayed and still needs
its normal explicit reconciliation.

## Suite 3.9.7: HiveXUI 0.9.2 and the read-only software status

Suite 3.9.7 pins HiveXUI 0.9.2. Every other product pin, including Magnus 3.1.0, the datastore
profile, the storage recovery profile and the controller are those of 3.9.6, and no storage format
changes, so an upgrade from 3.9.6 needs no flag. Pass `--release 3.9.7` to later commands, as
described in [the upgrade procedure](deployment/QUICKSTART.md#8-upgrade). From 3.8.1, upgrade
directly to 3.9.7 as described for 3.9.0 below, with 3.9.7 and Magnus 3.1.0 in place of 3.9.0 and
3.0.1.

**The node software card reads a read-only endpoint.** In HiveXUI, **Magnus > Fleet > Nodes**, node
detail's Software revisions card reads Magnus 3.1.0's `GET /api/v1/nodes/:nodeId/software` when
you press **Check versions** or **Read update cache**: the installed versions (Node.js, npm,
Python, Redis, Docker, Tailscale and the Magnus agent) and the pending updates in the node's
existing APT cache, with the time of its last repository refresh. It no longer dispatches shell
commands, refreshes no repository and runs nothing on the node, and node viewers can use it. The
suite ingress already passes this route. **APT upgrade** stays an explicit operator command.

**Mixed fleets.** A node whose agent is older than 3.1.0 answers `SOFTWARE_STATUS_UNAVAILABLE`;
the card then says that the software status is unavailable and to update Magnus and the node agent,
instead of showing an error, and it never falls back to a shell command. The same applies to an
external Magnus server older than 3.1.0, which does not have the route. Move agents that Magnus
manages with `magnus-server agents upgrade --to 3.1.0`, and the agents the suite installs with
`./hive.sh post-upgrade` or `./hive.sh magnus-agent install --config FILE --host HOST`.

**Rolling back to 3.9.6.** Nothing to change first; the card then dispatches its earlier shell
probes again.

## Suite 3.9.6: Magnus 3.1.0 and native profile backup

Suite 3.9.6 pins Magnus 3.1.0: the server, the fleet gateway and the node agent. Every other
product pin, the datastore profile, the storage recovery profile and the controller are those of
3.9.5, and no storage format changes. Magnus 3.1.0 adds no migrations and no settings, so an upgrade
from 3.9.5 needs no flag. Pass `--release 3.9.6` to later commands, as described in
[the upgrade procedure](deployment/QUICKSTART.md#8-upgrade). From 3.8.1, upgrade directly to 3.9.6
as described for 3.9.0 below, with 3.9.6 and Magnus 3.1.0 in place of 3.9.0 and 3.0.1.

**Native profiles are now backed up.** Magnus 3.1.0 is the first release whose agent has the
`native-snapshot` contract. Once the Magnus agent that the Hive installer created runs 3.1.0,
backups, upgrades and rollbacks include its Ardent profiles, also those created through **New
Agent**, and the receipt's `nativeProfiles` reads `"included": true`; see
[Magnus-managed native profiles](deployment/BACKUPS.md#magnus-managed-native-profiles). No flag or
setting turns this on. The upgrade's own pre-change backup still runs with the agent that was
installed before, so it lists those profiles as not included ("the installed Magnus agent 3.0.3
has no native-snapshot"). `./hive.sh post-upgrade` (or `./hive.sh magnus-agent install`) then moves
the agent to the pinned 3.1.0, and every later backup includes them.

**Agents installed outside the Hive installer are still not part of Hive backups.** A host without
the installation's Magnus component, or a Magnus agent without the installer's ownership record
(such as a fleet agent that Magnus upgrades with `magnus-server agents upgrade --to 3.1.0`), is
listed as not included, as in 3.9.5. Back those agents up with their own tooling.

Magnus 3.1.0 mixes with 3.0.x agents in both directions; agents that Magnus manages move with
`magnus-server agents upgrade --to 3.1.0`. An external Magnus is upgraded outside this
installation.

**Rolling back to 3.9.5.** Nothing to change first. The 3.9.5 controller restores and rehearses
archives that hold native profiles, and its rollback takes and rehearses its own backup.

## Suite 3.9.5: restored copies and native profile backup

Suite 3.9.5 changes no storage format and needs no flag from 3.9.4: every product pin (including
Magnus 3.0.3), the datastore profile and the storage recovery profile are those of 3.9.4. The
controller changes, so the release pins a new controller digest. Pass `--release 3.9.5` to later
commands, as described in [the upgrade procedure](deployment/QUICKSTART.md#8-upgrade). From
3.8.1, upgrade directly to 3.9.5 as described for 3.9.0 below, with 3.9.5 and Magnus 3.0.3 in
place of 3.9.0 and 3.0.1.

**Restored copies.** Only the newest passed rehearsal keeps its full restored copy. The rehearse
step of the upgrade releases the restored files (`data/`, `config/`, `releases/`, `agents/`,
`agent-profiles/`, `native-profiles/`) of every earlier passed rehearsal before it extracts its
own, so the upgrade needs less free space than before. Each one keeps `result.json`,
`isolated.json`, `resources-released.json`, its container diagnostics and its small records, and
gains `copy-released.json`. Their backups stay restorable, also by the 3.9.4 and earlier
controllers. Rehearsals made by older controllers keep their copies until
`./hive.sh backups prune --apply` or the [daily prune](deployment/BACKUPS.md#daily-pruning)
releases them; the dry run lists them as `release copy, frees X`. `--keep-full N` keeps more full
copies for one run. `./hive.sh rehearse --archive ID` rebuilds one to inspect it. On an
installation with several hosts, `prune --apply` now releases copies on each host; removing
pairs stays refused there. See [restored copies](deployment/BACKUPS.md#restored-copies).

**Native profiles in backups.** From 3.9.5, backups, upgrades and rollbacks also capture the
Ardent profiles of the Magnus agent that the Hive installer created, even when the installation
file has `"agents": []`; see [Magnus-managed native profiles](deployment/BACKUPS.md#magnus-managed-native-profiles).
This needs a Magnus agent with the `native-snapshot` contract, and **no Magnus release has it
yet**: with Magnus 3.0.3, those profiles are listed as not included ("the installed Magnus agent
3.0.3 has no native-snapshot"), in the output and in the backup receipt, and the backup and the
upgrade continue, as in 3.9.4, which backed up no native profiles. **Agents installed outside the
Hive installer are not part of Hive backups**: a host without the installation's Magnus
component, or a Magnus agent without the installer's ownership record (such as a fleet agent
owned by an ordinary account), is also listed as not included. The receipt's `nativeProfiles`
field says which. An installer-owned agent that fails its ownership checks, or whose
`native-snapshot` fails, stops the backup. If that happens in an upgrade before anything was
reserved or stopped, the transaction closes as aborted and the suite keeps serving.

An archive that does contain `native-profiles/` (only possible with a Magnus agent that has the
contract) needs the 3.9.5 or later controller to rehearse or restore: older controllers refuse
the member. Restoring a suite-only archive onto an installation whose installer-owned agent now
has backed-up profiles is refused, because it would orphan them. 3.9.5 also adds
`restore --prepare-reconciliation` and the narrow `backup --native-recovery` and
`restore --native-recovery` operations; see [backups](deployment/BACKUPS.md).

**Rolling back to 3.9.4.** Nothing to change first. The 3.9.4 controller accepts rehearsals whose
copies were released, and its rollback takes and rehearses its own backup. If the daily prune is
enabled, the rollback points it back at the 3.9.4 controller.

## Suite 3.9.4: daily backup pruning

Suite 3.9.4 changes no storage format and needs no flag from 3.9.3: every product pin, the datastore
profile and the storage recovery profile are those of 3.9.3. The controller changes, so the release
pins a new controller digest. Pass `--release 3.9.4` to later commands, as described in
[the upgrade procedure](deployment/QUICKSTART.md#8-upgrade). From 3.8.1, upgrade directly to 3.9.4
as described for 3.9.0 below, with 3.9.4 and Magnus 3.0.3 in place of 3.9.0 and 3.0.1.

The 3.9.4 controller can prune old backup and rehearsal pairs every day on a single-host
installation: `./hive.sh backups schedule enable [--at HH:MM]` adds one line to the crontab of the
controller's user that runs `backups prune --apply` with the installation file's retention settings,
`status` shows it with its last run and `disable` removes it. See
[daily pruning](deployment/BACKUPS.md#daily-pruning). An upgrade changes nothing here: an existing
installation prunes on a schedule only once its operator enables it, and installations with
several hosts refuse, as for `prune --apply`. Guided setup of a new single-host installation offers
it, defaulting to yes at 03:40, and saved configurations ask for it with
`"retention": {"schedule": "HH:MM"}`, which `install` reads.

Each scheduled run prunes only while the installation's receipt names the controller the line runs.
A later `upgrade`, `rollback` or `adopt` moves the line to the controller it ran with, so run them
with the controller that should own the schedule. A run that meets another controller's receipt,
the controller lock or an open transaction removes nothing and says so in its log.

The 3.9.3 and older controllers do not know the line and refuse `retention.schedule`. Before rolling
back to one of them, run `./hive.sh backups schedule disable` with the 3.9.4 controller and remove
`retention.schedule` from the installation file. A line left behind refuses every run, because the
installation then runs another controller; remove it with `crontab -e`.

## Suite 3.9.3: retention and the hive-common 0.5.0 products

Suite 3.9.3 changes no storage format and needs no flag from 3.9.2. It pins HiveMem 1.7.1,
HiveSkills 1.8.1, Cindertrace 0.7.1, Embermend 0.3.2, Emberpath 2.5.1, Ardent Project Studio 0.4.2
and ChatterMost 0.6.4, which move to `@hivemagnus/hive-common` 0.5.0 and add no migrations
(ChatterMost's 0.6.1 is a reviewed upgrade source); every other pin, the datastore profile and the
storage recovery profile are those of 3.9.2. The controller changes, so the release pins a new
controller digest: it adds `./hive.sh backups list|prune`, as described below, with automatic
pruning off by default, accepts protected sudo password files with or without a final newline,
recognizes the `node-MainThread` process name in fresh Magnus node enrollment, and lets the
browser ingress pass Magnus's read-only `GET /api/v1/nodes/ID/software` route. Pass `--release
3.9.3` to later commands, as described in [the upgrade procedure](deployment/QUICKSTART.md#8-upgrade).

Leave the installation file without `retention` to keep the defaults, under which an upgrade
removes no backup; a 3.9.2 or older controller refuses the key, so remove it before rolling back.

Retention protects only archives that the installation's state files name, the newest restorable
pairs it keeps, and those newer than its age limit. It does not know which archive you plan to
restore later. Before `./hive.sh backups prune --apply`, or before turning on `"auto": true`, copy
any such archive, for example a pre-3.0.0 original-state backup kept for the PostgreSQL collation
recovery, outside the installation directory.

From 3.8.1, upgrade directly to 3.9.3 as described for 3.9.0 below, with 3.9.3 and Magnus 3.0.3 in
place of 3.9.0 and 3.0.1; managed agents still cross the major from 2.10.3, with `magnus-server
agents upgrade --to 3.0.3 --allow-major` or the HiveXUI option.

## Backup and rehearsal retention

From suite 3.9.3, the controller has [retention rules](deployment/BACKUPS.md#retention) for old
pre-change backups and their restore rehearsals. Automatic pruning is **off by default**.
Single-host installations can review `./hive.sh backups prune` (a dry run), remove eligible pairs
with `--apply`, or explicitly opt into pruning after successful upgrades with
`"retention": {"keep":5,"keepDays":14,"auto":true}`. The defaults keep the newest 5 restorable
pairs and everything from the last 14 days, plus the installed release's upgrade archive,
anything a transaction, receipt, recovery record or reconciliation names, and every backup
without a rehearsal.

Multi-host installations support listing and dry runs only. Destructive pruning refuses before
any host action, including when `auto` is explicitly enabled, until selection and deletion have
coordinated locking across all hosts. A change in protection on one host must not leave a restore
point without its counterpart elsewhere. A pruning refusal never fails a completed upgrade.

Retention is not in suite 3.9.2 or earlier. Their controllers reject an installation file with
`retention`: remove the key before rolling back to one of them. The 3.9.3 controller rejects
`retention.schedule`, added in 3.9.4 for the [daily prune](deployment/BACKUPS.md#daily-pruning).

## Suite 3.9.2: Magnus 3.0.3, HiveXUI 0.9.1, ingress 2.0.6

Suite 3.9.2 changes no storage format and needs no flag from 3.9.1. It pins Magnus, its fleet
gateway and agent 3.0.3, HiveXUI 0.9.1 and `hive-ingress` 2.0.6; every other pin, the datastore
profile and the storage recovery profile are those of 3.9.1. The controller is that of 3.9.1, so
the release pins the same controller digest; pass `--release 3.9.2` to later commands, as described
in [the upgrade procedure](deployment/QUICKSTART.md#8-upgrade).

Magnus 3.0.3 changes only the node agent and adds no migrations and no settings. The agent now
creates the missing parents of the Ardent install prefix, as the owner and one level at a time
inside the owner home, so installing or updating the Ardent package works on a fresh owner account
without `~/.local/share`. Move the agents to 3.0.3 as for any patch within the major: `./hive.sh
post-upgrade` and `./hive.sh magnus-agent install --config FILE --host HOST` for the agents the suite
installs, and `magnus-server agents upgrade --to 3.0.3` for the agents Magnus manages. Retry a
failed **Update package** once the node's agent runs 3.0.3.

HiveXUI 0.9.1 offers ADMIN an **Allow major upgrade** option in Upgrade agents against a Magnus
that reports 3.0.1 or later, the browser counterpart of `magnus-server agents upgrade
--allow-major`. The ingress 2.0.6 is the same Caddy build as 2.0.5 with the OpenTelemetry log SDK
1.47.0 (CVE-2026-128085).

From 3.8.1, upgrade directly to 3.9.2 as described for 3.9.0 below, with 3.9.2 and Magnus 3.0.3 in
place of 3.9.0 and 3.0.1; managed agents still cross the major from 2.10.3, with `magnus-server
agents upgrade --to 3.0.3 --allow-major` or the HiveXUI option.

## Suite 3.9.1: Magnus 3.0.2, retiring the shared keys

Suite 3.9.1 changes no storage format and needs no flag from 3.9.0. It pins Magnus, its fleet
gateway and agent 3.0.2, which add no migrations; every other pin, the datastore profile and the
storage recovery profile are those of 3.9.0. The controller changes, so the release pins a new
controller digest: `./hive.sh post-upgrade` now settles the `ardent-packages-updated` setup item
itself, read only, when Magnus reports every Ardent installation on the version its node agent
stages, and otherwise names the installations that are behind.

Magnus 3.0.2 removes the last uses of the shared keys that Magnus 3.0.0 kept. The server signs the
console drain finding it records for itself with its server key instead of `RESULT_SIGNING_SECRET`,
and fetches the agents' writer proofs whether or not that key is set. The new verify-only
`RESULT_SIGNING_PREVIOUS_SECRET` (server) and `COMMAND_RECONCILIATION_PREVIOUS_SECRET` (agent) keep
records stored with the shared keys verifying, and `magnus-agent historical-settlements
list|reseal|prune` moves an agent's stored historical settlements to its node-local keys. Nothing
changes until an operator moves a key: the upgrade changes no existing `config/magnus.env` or agent
`.env`.

To retire the keys, first move the server and every agent to 3.0.2: the suite upgrade moves a
suite-managed Magnus, `./hive.sh post-upgrade` and `./hive.sh magnus-agent install --config FILE
--host HOST` the agents the suite installs, and `magnus-server agents upgrade --to 3.0.2` (within
the major, no `--allow-major`) the agents Magnus manages. Then follow Magnus's
`docs/NODE_CREDENTIALS.md`, "Retiring the shared keys": on the server, rename
`RESULT_SIGNING_SECRET=` to `RESULT_SIGNING_PREVIOUS_SECRET=` in `config/magnus.env` and restart
Magnus; on each agent, rename `COMMAND_RECONCILIATION_SECRET=` to
`COMMAND_RECONCILIATION_PREVIOUS_SECRET=`, restart it, run `magnus-agent historical-settlements
reseal --apply` as root, check with `historical-settlements list --check`, then remove the previous
slot.

From 3.8.1, upgrade directly to 3.9.1 as described for 3.9.0 below, with 3.9.1 and Magnus 3.0.2 in
place of 3.9.0 and 3.0.1; managed agents still cross the major from 2.10.3, with `magnus-server
agents upgrade --to 3.0.2 --allow-major`.

## Suite 3.9.0: Magnus 3.0.1, node keys only

Suite 3.9.0 pins Magnus, its fleet gateway and agent 3.0.1, and HiveXUI 0.9.0, whose console reads
the Magnus 3 contract. Every other pin, the datastore profile, the storage recovery profile and
every storage format are those of 3.8.1. Magnus 3.0.0 and 3.0.1 add no migrations to 2.10.2 (their
release metadata lists none), so **an upgrade from 3.8.1 needs no flag**. The controller changes
as the next section describes, so the release pins a new controller digest.

Magnus 3 upgrades from 2.10.2 only, so an installation on a release before 3.8.1 upgrades to
3.8.1 first (from 3.7.x with `--allow-migrations`, as described for 3.8.0 below). Then, in this
order:

1. **Prepare the fleet on 3.8.1 (Magnus 2.10.2).** Every agent runs 2.10.2 or later and every
   node has its key, as the next section's list describes: `./hive.sh magnus-agent install --config
   FILE [--host HOST]` for the agents the suite installs, and enrollment with a one-time token for
   any other. Optionally run Magnus with `NODE_AUTH_MODE=warn` for a day. Before the upgrade,
   `GET /api/v1/node-credentials/summary` must report no blockers and `config/magnus.env` must
   set no `NODE_AUTH_MODE`.
2. **Upgrade the Magnus server first, 2.10.2 to 3.0.1,** with the suite:
   `./hive.sh upgrade --config FILE --release 3.9.0`. Before it confirms the plan or changes
   anything, the upgrade checks the running Magnus as Magnus 3's own start-up guard will, and
   refuses, naming the blockers, while a real node has no active key, its keys were all revoked,
   its agent does not sign evidence or runs 2.10.0 or 2.10.1, or the server key cannot be read.
   Magnus 3.0.1 itself, with `NODE_AUTH_MODE` unset, refuses to start on the same blockers. Agents
   on 2.10.2 keep working with the 3.0.1 server.
3. **Then the agents, 2.10.2 to 2.10.3 to 3.0.1.** After the upgrade, `./hive.sh post-upgrade`
   moves the Magnus host's own agent to the pinned 3.0.1, and `./hive.sh magnus-agent install
   --config FILE --host HOST` does the same for each fleet host the suite installed; agents keep
   their keys. Agents that Magnus manages move with its managed upgrade, which crosses the major
   only from 2.10.3: run, in Magnus's container (`docker compose -f DIRECTORY/compose.json exec
   magnus ...`), `magnus-server agents upgrade --to 2.10.3 --dry-run`, then without `--dry-run`,
   then `magnus-server agents upgrade --to 3.0.1 --allow-major --dry-run`, then without
   `--dry-run`. See Magnus's `docs/NODE_CREDENTIALS.md`, "Moving agents across a major version".

To upgrade before every node is ready, set `NODE_AUTH_MODE=compat` explicitly in
`config/magnus.env` first: the check then passes with a deprecation note and Magnus 3.0.1 keeps
accepting the shared node secret for this major. That explicit `compat` is also the rollback: a
Magnus 3.0.1 that locks agents out returns to the shared node secret by setting
`NODE_AUTH_MODE=compat` in `config/magnus.env` and restarting it, with no change of release;
remove it again once the summary has no blockers.

## Magnus 3.0.0: node keys only

Suite 3.9.0 is the release that pins Magnus 3 (3.0.1). Magnus 3.0.0 runs in `enforce` mode by
default: nodes authenticate with their own keys only, the shared node secret is refused in both
directions, HMAC-only evidence is refused, and the automatic binding of keys for existing nodes is closed. A Magnus whose
`NODE_AUTH_MODE` is unset **refuses to start** while any real node has no active key, an agent
does not sign its evidence, or an agent runs 2.10.0 or 2.10.1. See Magnus's
`docs/NODE_CREDENTIALS.md`, "Upgrading to 3.0.0".

Before the suite upgrade, on the current release (Magnus 2.10.2):

1. Run every agent on 2.10.2 or later (`./hive.sh magnus-agent install --config FILE [--host HOST]`).
2. Give every node its key. An agent that reaches Magnus through the suite's host agent port never
   binds one automatically; enroll it with a token as Magnus's guide describes.
3. Set `NODE_AUTH_MODE=warn` in `config/magnus.env`, restart Magnus, use the fleet for a day, and
   confirm `GET /api/v1/node-credentials/summary` reports `enforceReady: true`.
4. Remove `NODE_AUTH_MODE` again (or set `enforce`) before the upgrade. To upgrade first and
   enforce later, set `NODE_AUTH_MODE=compat` explicitly instead: Magnus 3.0.0 honours it,
   deprecated, for this major.

What the controller of 3.9.0 changes:

- `hive.sh magnus-agent install` copies no `NODE_MANAGER_SECRET`, `RESULT_SIGNING_SECRET` or
  `COMMAND_RECONCILIATION_SECRET` to an agent. A new agent, and an existing agent without a key,
  is enrolled with a one-time token (read by `magnus-agent enroll --token-file -`); without a token
  the install stops before changing anything. An agent with a key keeps it. An existing agent's
  `.env` keeps the secret lines it has: they are never removed, because records it MACed with
  `RESULT_SIGNING_SECRET` stay readable only with it. To retire it, follow Magnus's guide: move its
  value to `RESULT_SIGNING_PREVIOUS_SECRET` (and keep it there while those records matter); the
  agent can then no longer be downgraded to 2.10.x without losing them.
- A fresh installation generates none of those three secrets for Magnus. An upgrade never changes
  an existing `config/magnus.env`.
- The ingress `Caddyfile` the upgrade installs no longer relays `x-node-token` on the host agent
  port; the node signature headers, token enrollment and the server key still pass. The
  shared-secret legacy upgrade was never routed there.
- `hive.sh upgrade` checks the running Magnus 2.x first, before the plan is confirmed and before
  any change, as Magnus 3's start-up guard will: it reads the active release, `NODE_AUTH_MODE` in
  `config/magnus.env` and the fleet (real nodes only: the internal `__control-api__` and
  `__dashboard__` log sources and decommissioned nodes never count). With the mode unset it
  refuses while a node has no active key, its keys were all revoked, its agent does not sign
  evidence, its agent runs 2.10.0 or 2.10.1, or the server key cannot be read, naming the blockers
  and the two ways out. An explicit `compat` or `warn` passes with a deprecation note, an explicit
  `enforce` passes and names what it will refuse, a value other than those three is refused, and so
  is a Magnus older than 2.10.2. A Magnus that does not answer is refused unless the mode is
  explicit. An external Magnus is only warned about; `hive.sh plan` contacts no host and prints a
  note instead.
- `hive.sh post-upgrade` reads Magnus's fleet summary and lists its blockers, notes an explicit
  (deprecated) `compat` or `warn`, and marks the `magnus-node-keys` setup step done when the
  summary has no blockers.

The controller changes, so the release pins a new controller digest. A release that pins Magnus
2.10.x keeps the earlier behaviour exactly.

## Suite 3.8.1: Magnus managed requests to agents with a node key

Suite 3.8.1 changes no storage format and needs no flag from 3.8.0. It pins Magnus, its fleet
gateway and agent 2.10.2, which add no migrations; every other pin and the controller are those of
3.8.0. With Magnus 2.10.0, an agent that had bound its own node key refused the server's managed
requests on an enrolled node, so agent upgrades from the console failed. Upgrade the suite first;
Magnus 2.10.2 then reaches those agents and can upgrade them. From 3.7.x, upgrade directly to
3.8.1 with `--allow-migrations`, as described for 3.8.0 below.

## Suite 3.8.0: Magnus node credentials and product security updates

Suite 3.8.0 changes no storage format. It selects the `runtime-2026-11-pg1712-xslt` datastore
profile: the same PostgreSQL 17.12 and 18.7 as `hive-postgres` 17.12-2 and 18.7-2 with libxslt
1.1.45-r8 (CVE-2026-9947, CVE-2026-87636), which start on the existing data with no storage
transition; Redis and Qdrant are unchanged. Magnus 2.10.0 adds two
additive database migrations (new node credential tables and two columns with defaults; no row is
rewritten). The upgrade finds them pending on the restored copy, so an installation that runs Magnus
upgrades from 3.7.x with:

```bash
./hive.sh plan --config ~/.config/hive/ID/installation.json --release 3.8.0 --allow-migrations
./hive.sh upgrade --config ~/.config/hive/ID/installation.json --release 3.8.0 --allow-migrations
```

An installation without Magnus, or with an external Magnus, needs no flag. The other products add
no migration; HiveMem 1.7.0 keeps every existing collection name and gives an encoded name only to
private collections of agent IDs that Qdrant could not store. The controller changes, and the
upgrade installs the new ingress `Caddyfile`, which sends each product one forwarded client address
and routes Magnus 2.10's node credentials. Check these before or after upgrading:

- **Oathweave 2.3.0:** a confidential client must send its client secret to exchange an
  authorization code. The suite's HiveXUI clients are public PKCE clients and need nothing. A
  Magnus console registered as a confidential client needs `HIVE_OAUTH_CLIENT_SECRET`; a
  confidential client without a secret gets one with `POST /clients/{id}/rotate-secret`. Behind
  several proxies, list every tier in `TRUSTED_PROXY_IPS`.
- **Emberpath 2.5.0:** changing a provider's `baseUrl` to another scheme, host or port requires
  its secret again, a provider behind a redirect fails until `baseUrl` is its final address, and
  provider reads and configuration exports show `[redacted]` for credential header values.
- **HiveMem 1.7.0:** editing or moving a memory needs write access to its workspace (and to the
  destination), and only an administrator can create the `default` workspace record.
- **Chattermost 0.6.1:** sockets close when their credential ends, and channel, post and team
  routes require the matching membership or manager role.
- **Magnus 2.10.0:** host agents get their own node keys in `compat` mode; the shared node secret
  keeps working. Upgrade Magnus first, then the agents (`./hive.sh magnus-agent install`). A new
  agent is enrolled with a one-time token. Magnus's server signing key is kept in its data
  directory, so the suite backup includes it. An existing agent that reaches Magnus through the
  suite's host agent port keeps the shared secret until it is enrolled with a token; see
  [Node keys](deployment/FULL.md#node-keys) and Magnus's `docs/NODE_CREDENTIALS.md`. Leave
  `NODE_AUTH_MODE=enforce` off until every agent has a key.

Magnus 2.9.x ignores the new tables. Before moving an agent that has bound a key back to an
older agent release, reset that node's credentials in Magnus, as its upgrade notes describe.

## Suite 3.7.0: PostgreSQL security update

Suite 3.7.0 selects the `runtime-2026-11-pg1712` datastore profile: PostgreSQL 17.12 and 18.7
(`hive-postgres` 17.12-1 and 18.7-1), which fix CVE-2026-6460 and, on 18, CVE-2026-116322. This is a
minor update within each major on the same hardened runtime, so the data files, collation receipt
and storage formats stay as they are. From 3.6.x the PostgreSQL stores need no `--allow-migrations`
and no dump or reload: the upgrade stops the suite, takes its verified backup, rehearses the new
images on a restored copy, then starts them on the existing data. Expect the usual upgrade downtime.
A binary rollback to 3.6.x can still read the data.

The PostgreSQL release notes ask for some indexes to be rebuilt after updating: GiST indexes using
`gist_trgm_ops`, B-tree indexes on `bpchar` columns declared without a length, and any GIN index or
table you suspect is affected by the corruption fixes. The suite's products do not create these
index types. If you added your own, rebuild them with `REINDEX` after the upgrade. Take a new full
backup before relying on PostgreSQL incremental backups.

The same release pins Emberpath 2.4.0, Cindertrace 0.6.1, HiveSkills 1.7.1 and Chattermost 0.5.2,
none of which changes its data format. Emberpath's new Decisions API (`POST /v1/decisions`) stays
off after the upgrade: set `EMBERPATH_DECISIONS_JEV_ENABLED=true` to serve it with the TypeSafe and
OpenRouter keys Emberpath already holds for its shadow decision model, then add the `decision` alias
and its rules as Emberpath's README describes.

## Suite 3.6.1: model API at /v1 on migrated hosts

Suite 3.6.1 changes no data format and needs no flag from 3.6.0. It pins Magnus 2.9.1 and a new
controller. On an installation migrated with `hive.sh migrate-native`, the console port's ingress
overlay sent all of `/v1/*` to HiveMem, so the Emberpath model API answered only on its native
listener. After upgrading, regenerate the overlay so `/v1/models`, `/v1/chat/completions` and the
rest reach Emberpath on the console port:

```sh
./hive.sh migrate-native tls-refresh --config ~/.config/hive/ID/installation.json --release 3.6.1
```

## Suite 3.6: the setup checklist and an Embermend migration

Suite 3.6.0 changes one product's database: Embermend 0.3.0 adds the migration
`20261112000000_audit_export`, a nullable `Audit.actorKind` column and an `Audit (createdAt, id)`
index. Embermend applies its migrations only through the suite's signed `migrate` command and
refuses older history in its exact verifier, so an installation on 3.5.0 that includes Embermend
upgrades with explicit approval; the controller rehearses the migration on the restored copy, runs
it once on the stopped live store and checks the verifier before activation:

```bash
./hive.sh upgrade --config ~/.config/hive/ID/installation.json --release 3.6.0 --allow-migrations
```

No other product changes its data format or adds a migration, so an installation on 3.5.0 without
Embermend upgrades without `--allow-migrations`. An installation on a release before 3.4.0 that
includes Emberpath or HiveSkills still needs it, for the 3.4.0 transitions described below.

This release has its own controller again: it records the [setup checklist](#the-setup-checklist)
and carries [suite audit collection](#suite-audit-collection). The launcher selects the 3.6.0
controller for `--release 3.6.0`; the 3.5.0 controller refuses the 3.6.0 manifest. The upgrade
replaces the Hive Registry with 1.3.0 (image 2.0.7), which records the checklist, and HiveXUI 0.7.0
shows it to administrators. HiveMem 1.6.0, HiveSkills 1.7.0, Ardent Project Studio 0.4.0 and
Embermend 0.3.0 serve the suite audit export and Cindertrace 0.6.0 can collect it, but 3.6.0 does
not configure collection yet: the upgrade adds no audit clients or collector settings.

## Suite 3.5: event feeds and a new controller

Suite 3.5.0 changes no product data format. Emberpath 2.3.0 and HiveSkills 1.6.0 keep the formats
3.4.0 introduced, and Magnus 2.8.0, Cindertrace 0.5.0 and Embermend 0.2.0 add no database
migration, so an installation on 3.4.0 upgrades without `--allow-migrations`:

```bash
./hive.sh upgrade --config ~/.config/hive/ID/installation.json --release 3.5.0
```

An installation on a release before 3.4.0 that includes Emberpath or HiveSkills still needs
`--allow-migrations`, for the 3.4.0 transitions described below.

Unlike 3.3.0 and 3.4.0, this release has its own controller: the ingress allows the new Magnus
browser routes, and the registry sync records product capabilities. The launcher selects the 3.5.0
controller for `--release 3.5.0`; the 3.4.0 controller refuses the 3.5.0 manifest. The upgrade
replaces the Hive Registry with 1.2.0 (image 2.0.6), which records the `events.v1` capability that
Magnus, Cindertrace, HiveSkills and Embermend now declare, and HiveXUI 0.6.0 reads it to build its
inbox. Emberpath 2.3.0 and HiveSkills 1.6.0 no longer serve their own web UIs; their APIs are
unchanged.

## Suite 3.4: Emberpath and HiveSkills data formats

Emberpath 2.2.0 adds its router data format `managed-format-2`: a nullable `Trace.actorId`
column with actor and client-key time indexes. HiveSkills 1.5.0 adds `managed-format-3`: a side
table binding deployment targets to Magnus nodes and agents. Both changes are additive and
existing rows are kept. The suite runs the products with automatic migration off, so neither
starts on data in its older format until its own `migrate` command has run.

Suite 3.4.0 therefore declares a storage transition for each (`emberpath-v1` to
`emberpath-managed-format-2`, `hiveskills-v1` to `hiveskills-managed-format-3`), and an
installation that includes either product upgrades with explicit approval:

```bash
./hive.sh upgrade --config ~/.config/hive/ID/installation.json --release 3.4.0 --allow-migrations
```

Without `--allow-migrations` the upgrade stops before any service is stopped. With it, the
installer takes and verifies the pre-change backup, runs each product's `migrate` on the
restored copy and starts the rehearsal, then runs `migrate` once on the stopped live store and
records the new format before activation. Each `migrate` also keeps the product's own verified
copy of its store under `migration-backups/` in that product's data directory; it stays until you
remove it. Repeating the upgrade does not migrate again. Fresh 3.4.0 installs create the new
formats directly and need no flag.

Code-only rollback from 3.4.0 to an earlier release is refused for these two products, because
the earlier release does not declare the new formats readable. Recovery uses the verified
pre-upgrade backup, as for any other storage transition.

## Suite 3.0: patched datastore runtime

The container suite selects maintained system libraries and patched embedded SQLite.
Product database schemas and PostgreSQL majors are retained. PostgreSQL's glibc/ICU
change requires an explicit maintenance window to rebuild indexes before recording
new collation versions. The PostgreSQL images omit LLVM JIT; workloads relying on
JIT acceleration need separate performance validation.

For an existing full installation, use the published release controller:

```bash
./hive.sh upgrade --config ~/.config/hive/ID/installation.json --release 3.0.3 --allow-migrations
```

The installer verifies a pre-change backup, rehearses the new runtime and migration
on a disposable copy, then migrates the stopped live stores. Credentials, ownership,
PostgreSQL majors, application records and component selection are retained. A
core installation without PostgreSQL does not need this storage transition.
Individual product selections remain supported.

A failed or uncertain live migration holds the transaction for recovery; never
repeat it blindly. PostgreSQL startup requires its successful runtime receipt.
Code-only rollback to the former collation runtime is refused. Recovery requires
write reconciliation and a verified rehearsal of the original-state backup using
the retained original controller and images; it must not discard later writes.

Ardent 3.0 changes its low-level SQLite handle; integrations using driver-specific
methods must adapt. HTTP/CLI contracts remain compatible. The new driver packages
Linux x64/arm64 Node-API binaries, so native installs need no database compiler,
postinstall download or manual rebuild.

When upgrading from 3.0.2 to 3.0.3, omit `--allow-migrations`: the PostgreSQL
runtime and storage formats are unchanged. For an existing native Magnus node,
run the signed release's `hive.sh magnus-agent enroll` with the same installation
configuration. This upgrades the agent and stages the verified Ardent package
while retaining the node identity. In **Magnus → Ardent → Installations**, stop
running profiles, choose **Update package**, then start the profiles again.
Magnus 2.3.7 retains verified older package checkpoints automatically. Preserve
any checkpoint it refuses to verify and use the recovery guidance rather than
removing it by hand.

### Retrying a failed 3.0.0 full-stack rehearsal

Use 3.0.2 or later for an existing full installation. Version 3.0.0 could reconcile
only the first PostgreSQL store when a migration subprocess consumed the controller's
component list. The remaining stores refused startup, and the isolated rehearsal
held activation before live migration. Fresh installations do not use that transition.

Run the same upgrade command above with `--allow-migrations`. A subsequent signed
upgrade can continue only after verifying that stopped live data, configuration,
storage formats, active definition, receipt, ownership and permissions still match
the original verified backup and that no native agent was staged. It retains the
failed transaction, backup and rehearsal, and records an archive-bound handoff.
Changed data or an uncertain live migration remains held for explicit recovery.
Do not edit transaction or runtime receipts, or refresh collation metadata manually.

## Retired npm 1.x installations

The npm 1.x line (`@hivemagnus/hive`, `hive-router`, `hive-iam-server`, `hivemem-server`,
`hive-skills` and `hive-iam-sdk`) is retired. 1.2.2 was its last release, and it receives no more
fixes. Its source and its upgrade, adoption and recovery documentation remain at the
[`v1.2.2` tag](https://github.com/HiveMagnus/Hive/blob/v1.2.2/UPGRADING.md).

- **Native systemd installations** (Router, IAM, HiveMem and optional Skills as system services)
  move onto the suite with [`hive.sh migrate-native`](deployment/MIGRATE_NATIVE.md). It keeps every
  native port, certificate, issuer, signing key, account and token, and leaves the native runtime in
  place for rollback.
- **Launcher-managed installations** (`npx @hivemagnus/hive init`) have no automatic migration.
  `hive.sh adopt` takes over existing suite Compose stacks only. Install the suite fresh and move
  agents and clients to it deliberately; never run suite initialization over the launcher's data.
- **SDK consumers**: `@hivemagnus/hivemem-sdk` continues in the
  [HiveMem repository](https://github.com/HiveMagnus/HiveMem). The IAM SDK continues in the
  [Oathweave repository](https://github.com/HiveMagnus/Oathweave).

## Release conventions

Each CHANGELOG release lists new required and optional configuration, removed names, migration
impact, wire and data compatibility, rollback limits and any key action. How a suite release is
built, signed and verified is in [docs/RELEASING.md](docs/RELEASING.md).
