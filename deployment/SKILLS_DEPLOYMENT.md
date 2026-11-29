# Optional native Skills deployment

Skills reads and publication administration work without host deployment targets.
Deployment requires an explicit existing Magnus node and Hermes profile; selecting
the products does not enroll a node, create an account, mint a target credential,
install Hermes or guess a profile. The suite never runs the legacy SSH deployment
helper. Magnus remains the owner of approved host jobs.

Use protected installation configuration to opt in:

```json
{
  "skillsDeployment": {
    "registryId": "example-registry",
    "clientVersion": "1.2.2",
    "executor": {
      "origin": "https://magnus.example.com",
      "credentialFile": "/protected/skills-executor-token",
      "caFile": "/protected/authority.pem"
    },
    "targets": [{
      "target": "example-profile",
      "host": "agent-host",
      "nodeId": "explicit-existing-node-id",
      "agentTarget": "example-native-profile",
      "owner": "operator",
      "home": "/opt/operator",
      "hermesHome": "/opt/operator/hermes",
      "environmentFile": "/protected/example-skills.env",
      "clientDirectory": "/opt/hive-skills-client",
      "nodeBinary": "/usr/local/bin/node",
      "caFile": "/protected/authority.pem"
    }]
  }
}
```

After the suite is installed, use the explicit preparation command:

```bash
./hive.sh skills-prepare --config /protected/installation.json \
  --manifest /protected/release.json --signature /protected/release.json.sig \
  --trust-key /protected/publisher.pub --non-interactive --yes
```

It validates every selected host before staging, then writes owner-only proposals
under each installation's `config/skills-proposals/<plan SHA-256>.json`. They
contain protected file references, exact mappings and an executor token digest;
they contain no raw token. Existing different proposals fail without overwrite.
The command never changes active backend or agent configuration. An unavailable
owner readiness check returns exit status 2 with proposals retained for review.
Apply their approved values through the corresponding owning service's supported
operator workflow, then rerun preparation to check the exact active posture.
Root client preparation requires an explicitly root-owned operator session on that
host; the controller never inserts sudo or changes an existing SSH identity.

The executor credential file contains a single raw random token, without `Bearer`
or an environment assignment, with owner-only permissions. It is copied only to
the registry backend's protected configuration. Magnus receives its SHA-256 in
`MAGNUS_HIVESKILLS_DEPLOYMENTS_JSON`, alongside the exact registry-target to node
and native-target bindings. It grants only the fixed Skills operation and read-only
posture API. Browser clients never receive this credential or native target tokens.

### The registry's Oathweave executor client

With a release whose Magnus is later than 3.6.0 (server and fleet gateway) and whose HiveSkills is
later than 1.11.1, HiveSkills can reach Magnus with short-lived Oathweave tokens instead of the
static credential. Fresh setup of an installation whose `skillsDeployment` is in the installation
file, with HiveSkills on the Oathweave host, then:

- declares the Oathweave machine client `hiveskills-magnus-executor` (audience `magnus`,
  permission `magnus:hiveskills`, five-minute tokens on the browser issuer, the one Magnus
  verifies) with a generated secret in `IAM_MACHINE_CLIENT_POLICIES` and
  `IAM_MACHINE_CLIENT_SECRETS`;
- writes that secret, owner-only, to `config/hiveskills/skills-executor-client-secret`, which
  HiveSkills reads as `/config/skills-executor-client-secret`; it reaches no other product;
- links the client in Magnus's (and the fleet gateway's) `MAGNUS_OATHWEAVE_IDENTITIES_JSON` with
  role `HIVESKILLS_SERVICE` and the registry ID as `localUserId`.

`skills-prepare` then proposes the executor with an `oathweave` section
(`{"tokenUrl":"<Oathweave>/api/v1/oauth/token","clientId":"hiveskills-magnus-executor",
"clientSecretFile":"/config/skills-executor-client-secret","audience":"magnus",
"scope":"magnus:hiveskills"}`) beside the static `credentialFile`. HiveSkills prefers the token and
falls back to the static credential only when it cannot get one or Magnus refuses it (`401` or
`403`), so a registry keeps working while Magnus is moved over. Readiness verification checks every
target with a client-credentials token fetched inside the running HiveSkills container, as the
registry fetches it, and falls back to the static credential in the same cases; when Magnus refused
the token it says so and names the link to add.

`executor.credentialFile` is then optional. Without it the proposal has no static credential and
`magnusGrants.<registry>` has no `tokenSha256`: Oathweave is the only credential, with no fallback.
A release with an older Magnus or HiveSkills, an installation set up before (no client secret on
the registry host) until it is moved as described below, or HiveSkills on another host than
Oathweave keeps the static credential only, and `skills-prepare` refuses a deployment without
`credentialFile` there. Do not add the `HIVESKILLS_SERVICE` link to a Magnus 3.6.0 or earlier, or
its fleet gateway: they refuse the role at startup. Remove it before rolling Magnus back.

#### Moving an existing installation

An installation whose HiveSkills already reaches Magnus with the static bearer moves to the
Oathweave client with one command, without downtime: Magnus accepts the static bearer and the
token side by side, and HiveSkills keeps the static bearer as its fallback until the token is
proven.

```bash
./hive.sh skills-executor migrate --config ~/.config/hive/ID/installation.json
```

It prints its plan and asks before changing anything (`--yes` skips the question). It needs a
release whose Magnus is later than 3.6.0 (server and fleet gateway) and whose HiveSkills is later
than 1.11.1, HiveSkills on the Oathweave host, and an executor that answers with the static bearer
now; otherwise it refuses before any change and says why.

Hive never guesses the registry. It asks Magnus, through HiveSkills and with the static bearer,
about a real target: `GET /api/v1/hiveskills/targets/<target>` answers with the registry Magnus
takes that bearer for. The target is the one named with `--target TARGET`, or else the first that
answers among the installation file's `skillsDeployment` targets, a suite-managed Magnus's grant
targets, and the enabled deployment targets in HiveSkills's own store. An installation without
`skillsDeployment`, such as one whose HiveSkills deployments were configured by hand against an
external Magnus, is therefore covered too: its HiveSkills already knows its targets. With
`--registry-id ID` (or `skillsDeployment.registryId`) Hive only checks that Magnus names that
registry, and refuses otherwise.

Magnus has accepted a credential only when it answers the way it answers once the credential is
authorized: the target's registry from the targets route, and from the jobs route `404 NOT_FOUND`
(a job never admitted), `403` "Target is outside this registry executor grant", or `409
TARGET_UNAVAILABLE` or `JOB_BINDING_CONFLICT`. A `5xx`, `503 HIVESKILLS_UNCONFIGURED`, a `401`, a
refusal naming the link or grant, or an answer without a Magnus error code is never acceptance.

The steps, each recorded in the journal `skills-executor.json` beside the installation file:

1. Hive checks that Magnus accepts the static bearer now and records the registry and target, then
   takes an online backup of the installation (`pre-skills-executor-…`). No service stops.
2. It creates the `hiveskills-magnus-executor` client with a generated secret in Oathweave (a
   secret written by fresh setup is reused), and writes HiveSkills's copy of the secret with the
   owner and mode of the static credential file, which HiveSkills already reads (Oathweave
   restarts).
3. It adds the `HIVESKILLS_SERVICE` link to Magnus and its fleet gateway (they restart). With an
   external Magnus you add it; see
   [HiveSkills's executor on an external Magnus](FULL.md#hiveskills-executor-on-an-external-magnus).
4. Inside the running HiveSkills container, as its user, it reads the secret as HiveSkills's reader
   does (a regular file of that user, closed to group and others), gets a token from HiveSkills's
   own token provider (`createServiceTokenProvider` of its `@hivemagnus/hive-common`, with the
   options HiveSkills gives it), and asks Magnus about the target with it. The token passes only when Magnus names the
   same registry for it.
5. It adds the `oathweave` section to `HIVE_SKILLS_MAGNUS_EXECUTOR_JSON`, keeping `credentialFile`
   (HiveSkills restarts), and checks the token again through HiveSkills's own settings. HiveSkills
   must also have logged no fallback to the static bearer since the switch (`magnus executor: …
   using the static credential file`); an unreadable log is a failure too.
6. Only then it retires the static bearer: `credentialFile` leaves the executor and the file moves
   into the migration copies (HiveSkills restarts), and the registry's `tokenSha256` leaves
   Magnus's grant (Magnus and its gateway restart). The token is checked once more.

After the move Oathweave is required: while Oathweave is down, HiveSkills gets no token and cannot
deploy skills, and with the static bearer retired there is no fallback (it fails closed).

When the installation file names the static bearer's source
(`skillsDeployment.executor.credentialFile`), Hive prints the last step for you: remove
`credentialFile` from `skillsDeployment.executor` and delete (or rotate) that token file. Until
then `skills-prepare` refuses, so it never proposes the retired static bearer again; it also waits
while a migration is unfinished.

Before a step changes a file, Hive copies it to `.skills-executor/<migration>/` in the
installation directory of that host, with the digest of what it wrote and the settings it wrote.
Every recreated container must come back healthy. When a step or a token check fails, Hive puts
every file back, removes what it created and restarts what it changed, so HiveSkills uses the
static bearer again; the journal says `rolled-back`, and the next `migrate` starts over. A file
nobody changed since comes back whole. A file changed since (another setting added, say) gets
back only the settings the migration wrote; when one of those changed too, the rollback refuses
and names the copy to restore that setting from by hand. Hive decides every file on every host
before it writes any, so a refusal restores nothing anywhere: HiveSkills never goes back to the
static bearer while Magnus's grant stays without its digest. Put the setting back as the migration
wrote it, or restore it by hand, then repeat `./hive.sh skills-executor rollback --yes`.

A host whose controller lock is held, or with an open suite transaction, refuses the step before
changing anything; Hive then stops without a rollback, and you repeat the command. A run that
stopped part-way (a lost connection or a killed command) continues where it stopped on the next
`migrate`. A completed migration reruns as a no-op while what runs still matches it; after a
backup restore or a hand edit brought the static bearer back, `migrate` says so and moves again
from what runs now. `./hive.sh skills-executor status` shows the step, which credential HiveSkills
uses, whether what runs matches a completed journal and, with a suite-managed Magnus, whether the
link is there and which grants still have a static bearer. It also prints what is left for you: the
held link for an external Magnus, the `tokenSha256` to remove there, and the source token.
`./hive.sh skills-executor rollback --yes` puts the static bearer back at any point, a completed
migration included, from the same copies.

For a new deployment, complete the ordinary Magnus node enrollment/drain workflow
and identify the existing profile independently. Keep any old deployment operation
with unknown outcome held; do not create a replacement job to clear it. Configure
explicit server-owned mappings and the native agent's
`MAGNUS_AGENT_HIVESKILLS_TARGETS_JSON` through the protected owning configuration.
The native mapping contains registry ID, registry target, owner, home, Hermes home,
`envFile`, exact `syncScript`, `nodeBinary` and optional `caFile`. No application
container needs the Docker socket or a host password database.

A release maintainer exports the reviewed public client using HiveSkills's
`scripts/build-native-client.mjs`. Its signed release record is
`nativeClients.hiveskills` with exact `version`, HTTPS artifact `url`, archive
`sha256`, tested `nodeVersion`, and the SHA-256 of exactly `hermes-sync.mjs`,
`archive-utils.mjs`, `LICENSE` and `NOTICE`. A selected client version must match
that signed record. The installer verifies the bundled publisher signature before
using it. It neither downloads a Node runtime nor upgrades the host's Node.

An explicit root operator must prepare a missing client on the chosen host. Hive
never escalates privileges. Staging creates only a new immutable digest directory:
`<clientDirectory>/<archive SHA-256>/hermes-sync.mjs`. Existing client contents,
profiles and credentials are not overwritten, deleted, chowned or adopted. A
non-root run can verify an already prepared root-owned client; a missing client
returns a held state with an operator preparation instruction. Changed bytes or
untrusted paths fail. Client and executable paths, including all parent
directories, must be root-owned, canonical and unwritable by other accounts.

Use a dedicated owner-only native environment file, belonging to the explicit
unprivileged profile owner. Its allowed keys are `HIVE_SKILLS_URL`,
`HIVE_SKILLS_TARGET_TOKEN`, `HIVE_SKILLS_HERMES_VERSION`, `HIVE_SKILLS_TARGET`,
`HERMES_HOME`, `HERMES_BIN` and `NODE_EXTRA_CA_CERTS`. Infrastructure and node
manager variables are rejected. Registry access uses HTTPS; a private CA is an
explicit protected `caFile`. `NODE_EXTRA_CA_CERTS`, if present, must match that
file, which the agent supplies at Node startup.

Before enabling backend deployment configuration, read-only verification calls
Magnus's authenticated `GET /api/v1/hiveskills/targets/{target}` and compares exact
registry ID, node ID, native target, native configuration digest and signed client
digest. Magnus verifies current node enrollment, hostname, heartbeat and retained
ownership, then reads the authenticated native agent's posture. Missing or changed
state remains unavailable for operator review. This check never dispatches a job,
issues credentials or reseeds state. A fresh suite without existing enrolled
nodes therefore keeps deployment unavailable until this owner workflow finishes.

After configuration, HiveXUI prepares an exact publication preview. A recent
Oathweave-authenticated authorized operator approves its digest with an expiring
one-use approval. The Skills backend records the durable Magnus job ID before
execution. Retries and reconciliation inspect that original signed receipt;
unknown outcomes never trigger another dispatch or implicit credential rotation.

For developer verification, `scripts/suite/skills-client-roundtrip.mjs` stages the
real public client in a disposable root container with synthetic owner files,
then checks non-root verification, unchanged credentials, stable repeated staging
and refusal to overwrite tampered files. `skills-native-roundtrip.mjs` separately
runs real native admission, immutable publication synchronization and unknown
outcome containment against disposable Magnus, PostgreSQL and Redis. Neither
proof selects an existing host or authorizes production cutover.
