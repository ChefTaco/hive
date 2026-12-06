# Migrating a native installation onto the suite

`hive.sh migrate-native` moves one existing native installation (Router, IAM, HiveMem and,
where installed, Skills as systemd services) onto the Docker suite on the same host and the
same ports. Clients keep their URLs, certificates, tokens and credentials. Each installation
is independent: run this once per host, with its own configuration. Data, links and tokens
are never shared between installations.

Nothing here touches inference services or model files.

## What stays, and what changes

| Stays | How |
| --- | --- |
| Native issuer, signing keys and verification keys | Copied byte for byte; `JWT_ISSUER` is unchanged |
| Users, password hashes, roles, client registrations | Rows are compared before and after. Additions are listed below |
| Migration history, audit rows and audit files | Copied. Product migrations only add to the history |
| Memory vectors | Restored through Qdrant's own snapshots; counts and content digests are compared |
| Machine-client policies and kept client names | `IAM_MACHINE_CLIENT_POLICIES` and `HIVE_ROUTER_*` are copied byte for byte, except that a release pinning Emberpath 2.12.0 or later gets a native `HIVE_ROUTER_IAM_ISSUER` as `OATHWEAVE_NATIVE_ISSUERS` with the same value |
| Redis records | Restored with their absolute expiry, never extended |
| The previous runtime, units and data | Kept. Native files are only read, except the markers listed under "Cutover" |

Added to the copy, and only to the copy: the `SUITE_ADMIN` role with no members unless a
reviewed grant names one, and the `hivexui-*` public browser clients. Product migrations also
add their own schema changes.

Changes people will notice:

- **Sign-in.** The native consoles used host (PAM) accounts. Containers have no PAM, so the
  UI, HiveXUI, signs in through Oathweave. See [First sign-in](#first-sign-in).
- **Old console sessions** end. Agents and machine clients are not affected.
- **Direct Redis and Qdrant access** ends: the suite's stores are private. Anything reaching
  native port 6333 sees the stopped native store.
- **Certificate renewal** that restarted a native unit stops working. See
  [Certificates](#certificates).

## The native ports

The ingress listens on every native port and presents the exact certificate the native service
presented there, whatever TLS name the client sends. Requests pass through unchanged, including
streaming. Products keep private certificates from a new internal authority, so they reach each
other under their own names. The native authority's key is not copied into the suite.

| Port | Native service | Now reaches | Certificate |
| --- | --- | --- | --- |
| 443 | Router console and admin | Ingress: HiveXUI, `/api/<product>/*` and the native paths below | Router's |
| 4020 | Router model API | `emberpath:4020` | Router's |
| 4200 | IAM | `oathweave:4200` | IAM's, from its private CA |
| 18443, or `HIVEMEM_WEB_PORT` | HiveMem | `hivemem:18790` | HiveMem's |
| 4030 | Skills, where installed | `hiveskills:4030` | Skills' |

On port 443 a migrated installation keeps what the native Router served:

| Path | Reaches |
| --- | --- |
| HiveMem's own `/v1` routes (`/v1/memories`, `/v1/sessions`, `/v1/auth`, `/v1/health`, `POST /v1/chat` and the rest of its API), `/dashboard` | **HiveMem**, as the native Router proxied them |
| Every other `/v1/*` path (`/v1/models`, `/v1/chat/completions`, `/v1/embeddings`, `/v1/responses` and the rest of the OpenAI-compatible API) | Emberpath's model API, as on a fresh suite. The native Router answered these from HiveMem, which has no such routes; port 4020 serves them as before |
| `/health`, `/health/*`, `/api/*` not owned by a suite product | Emberpath's admin plane, including `/api/security/events` |

Ports owned by other services on the host are left alone. `plan` lists what it found. Add a
port to `console.nativeListeners` only if `plan` shows a native Hive service on it.

## Configuration

One owner-only JSON file per installation. Paths and names below are placeholders.

```json
{
  "schema": 1, "installation": "primary", "release": "X.Y.Z", "profile": "custom",
  "origin": "https://hive.example.com",
  "hosts": { "control": { "target": "deploy@hive.example.com", "directory": "/opt/hive-suite",
                          "sudoPasswordFile": "/secure/primary-sudo-password" } },
  "components": { "...": "hive-registry, oathweave, oathweave-redis, emberpath, hivemem, hivemem-qdrant, hivexui, ingress, and hiveskills where installed" },
  "agents": [], "inference": [],
  "console": {
    "host": "control", "bindAddress": "0.0.0.0", "httpsPort": 443,
    "runtimeFile": "/opt/hive-suite/config/runtime.json",
    "nativeListeners": [ {"port": 4020, "component": "emberpath"}, {"port": 4200, "component": "oathweave"},
                         {"port": 18443, "component": "hivemem"}, {"port": 4030, "component": "hiveskills"} ],
    "networkSubnet": "10.200.0.0/24"
  },
  "nativeMigration": {
    "schema": 1,
    "expectedHost": "hive", "machineIdSHA256": "<sha256 of /etc/machine-id>",
    "source": { "root": "/", "serviceManager": "systemd", "qdrantContainer": "<native qdrant container>" },
    "browserIssuer": "https://hive.example.com/api/oathweave",
    "reviewedLinksFile": "/secure/primary-links.json",
    "adminAccount": { "subject": "<oathweave user id>", "username": "admin", "tokenFile": "/secure/primary-reset-token" },
    "dataAliases": { "hiveskills": "/opt/hive-skills/shared/data" },
    "imageRegistry": { "server": "ghcr.io", "username": "<user>", "passwordFile": "/root/ghcr-token" }
  }
}
```

- `release` is the exact suite release you migrate onto, such as the version `--release latest`
  reports.
- `sudoPasswordFile`, on the controller, and `imageRegistry.passwordFile`, on the host, must be
  owner-only. Neither value ever reaches a command line. The image credential is removed from the
  host when `prepare` finishes.
- `networkSubnet` must not overlap anything on the host. The identity service trusts forwarded
  client addresses only from this subnet, so audit records keep the real client address.
  A reverse proxy in front of the console is named in `console.trustedProxies`; see
  [Client addresses and reverse proxies](README.md#client-addresses-and-reverse-proxies).
- `dataAliases.hiveskills` keeps stored archive paths valid without rewriting a row.

### Reviewed links

The file holds explicit, approved entries only. `plan` lists the accounts on each side and what is
still missing. Nothing is ever matched by email, username or display name. A subject that does not
exist in this installation, or a local account that does not exist in the product, is refused.

```json
{ "schema": 1, "installation": "primary",
  "links": [ {"product": "emberpath", "subject": "<oathweave user id>", "localId": "<local id>", "approved": true} ],
  "grants": [ {"subject": "<oathweave user id>", "role": "SUITE_ADMIN", "approved": true} ] }
```

`hivemem` links name an agent ID. `hiveskills` links name an account in `HIVE_SKILLS_ADMIN_USERS`.
A grant is needed because roles created before the suite carry no product permissions.

## Phases

Each command is `hive.sh migrate-native <phase> --config FILE --manifest RELEASE --trust-key KEY`.
Every step leaves a receipt in `<directory>/migration/steps`, and repeating a command continues.

| Phase | What it does | Native services |
| --- | --- | --- |
| `plan` | Checks the installation binding, lists units, ports, certificates, sizes, accounts and missing decisions. Writes nothing | Running |
| `prepare` | Renders configuration, stages images, copies data online, applies product migrations to the copy, boots it with no ports, compares records, removes the copy | Running |
| `cutover` | See below | Stopped |
| `verify` | Checks the running suite while clients use it, also once the native files are retired; see [Verification](#verification) | Stopped |
| `status` | Lists the receipts | Any |
| `rollback` | See below | Started |
| `issue-admin-token` | Issues a new reset token for the configured administrator | Stopped |
| `tls-refresh` | Reloads the native certificates, or renews the suite's copies once the native files are retired; see [Certificates](#certificates) | Stopped |
| `refresh-memory-token` | Copies a renewed `HIVE_ROUTER_MEMORY_PROXY_TOKEN` from the native Router environment into the suite Emberpath and recreates it. Not needed from 2.0.2: see [Memory credential](#memory-credential) | Stopped |

Run `prepare` close to the maintenance window, then `cutover` without changing the configuration:
the plan digest binds them. A configuration or link change requires `prepare` again.

### Cutover

1. Writes `/etc/hive/native-retired-to-suite`, adds a `ConditionPathExists` drop-in to each native
   unit and disables them, and disables the identity certificate timer. A reboot, timer or fleet
   restart therefore cannot start a native service. Unit files stay as they were.
2. Stops Router, Skills, IAM and Memory, in that order, and records the hashes of the native databases.
3. Takes the final copy with every writer stopped, restores vectors and Redis records, then stops
   the native Qdrant container.
4. Applies product migrations to the copy, adds the browser clients and reviewed grants.
5. Checks preservation on the copy, before the suite starts: see [Verification](#verification).
6. Starts the suite on the native ports, records it in the Hive Registry.
7. Runs the serving checks while clients reconnect.
8. Records the configuration baseline: see [Administrator access](#administrator-access).
9. Issues the administrator reset token.

If either check fails, the installation rolls back automatically. With `--hold-on-failure`, a
preservation failure leaves the suite unstarted and a serving failure leaves it running, for
inspection; then run `rollback`.

### Verification

Clients reconnect as soon as the suite publishes the native ports, and their requests change data
legitimately: an Emberpath API key records when it was last used, memories are written, the memory
worker runs its pending jobs, tokens are issued and audited. So verification has two phases.

**Preservation** runs on the migrated copy right after the product migrations, with only its Redis
and Qdrant running. No product, memory worker or published port exists yet, so nothing but the
migration has touched the data, and it is compared exactly with the copy taken when the native
services stopped:

- every row of every table of Oathweave, Emberpath and HiveSkills: no existing row may change or
  disappear (the migrations only add rows, such as the browser clients and the `SUITE_ADMIN` grant);
- every account, username and password hash;
- the signing and verification keys, byte for byte, and the issuer;
- every vector point: counts and content;
- every Redis record under the identity namespace, by value, except those whose own expiry passed.

The result is `<directory>/migration/preserved.json`, bound to the plan and to the capture receipt.

**Serving checks** run once the suite serves, and accept client writes:

- the preservation receipt is valid for this plan and this capture;
- every native port answers and presents its exact native certificate;
- a native machine client obtains a token signed by the native key, with the native issuer;
- the native memory credential works on the memory port and on the console port;
- the signing keys and the issuer are still the native ones, and the native stores still have the
  exact bytes recorded at the stop, which rollback requires;
- during cutover only, the credentials stay exact: account password hashes, and the existing rows
  of Oathweave `clients`, `roles` and `user_role_assignments` and of Emberpath `ClientApiKey`. A
  client using its API key may change only `ClientApiKey.lastUsedAt` and `updatedAt`. This list
  is `LIVE_COLUMNS` in `scripts/suite/migrate-native-data.mjs`.

The result is `<directory>/migration/verification.json`.

`verify`, run later against the live suite, repeats the serving checks without the credential
comparison, because by then the owner may have reset the administrator password or rotated a key.
It never compares live rows or vectors with the capture: preservation already proved those, before
any client could change them. Its result is `<directory>/migration/live-verification.json`, with
`source` `native` or `retired`.

Once the owner has archived and removed the native files (see [Certificates](#certificates); `verify`
tells the two states apart exactly as `tls-refresh` does, and refuses when only some are gone),
`verify` checks what the retained records and the running suite still prove:

- the preservation receipt, as above;
- every listener, from `migration/native-tls.json` (or else the configuration), answers its probes and
  presents its copy in `config/ingress/native`; every served certificate also passes the check
  `tls-refresh` makes (the installed copy, seven days left, the right name and a trusted chain),
  because nothing else renews the copies now;
- the native machine client, with the identifier and secret the suite copied into
  `config/emberpath.env`, obtains a token. The token must verify with the native signing key where
  `/var/lib/hive-iam-keyring` was kept. Otherwise it is verified with the suite's copy in
  `data/oathweave/keyring`, and that copy must match the SHA-256 of the native keyring files that
  preservation recorded, or that a `verify` recorded while the native keyring was still present
  (`migration/native-keyring.json`). An installation preserved before those records existed has
  none: the signature is then reported as checked with the suite's own key only
  (`signatureVerifiedWithNativeKey: null`, `keyComparedWithNative: false`), because a key that
  signed the token proves nothing about the native key. Its issuer, and the suite's `JWT_ISSUER`,
  must be the native issuer that the preservation receipt recorded;
- the memory credential the suite copied into `config/hivemem.env` works on the memory port and the
  console port;
- with systemd, the retirement marker `/etc/hive/native-retired-to-suite` is still in place.

It cannot compare the native stores with the bytes recorded at the stop: they are retired with the
native files, so `nativeStoresUnchangedSinceStop` is `null`, and `rollback`, which needs them, is no
longer a way back. Where the native keyring is gone, `invariants.keyring` says it was not checked.

### Rollback

Stops the suite, then checks that the native databases still have the exact bytes recorded at step 2,
and refuses to start anything if they do not. It reopens the units and starts Qdrant, Memory, IAM,
Router and Skills in that order.

**Writes made after cutover are not copied back.** They stay in `<directory>/attempts/<time>/data`,
and `rollback-receipt.json` reports what differs: rows per table and vector counts. Reconcile from
there by hand. This includes a password set after cutover: the native service keeps its previous
state. Tokens issued by the suite remain valid until they expire, because the signing keys are the
same. A later `prepare` and `cutover` start from the native stores again. The configuration
baseline goes with the suite it described, to `attempts/<time>/configuration-baseline.json`.

### Certificates

The ingress serves each native port from its own copy of that port's certificate, in
`<directory>/config/ingress/native/<port>.crt` and `.key`; the console port is served from
`config/ingress/console.crt` and `.key`, a copy of the console port's pair. **Schedule
`tls-refresh` at least weekly**, and renew any certificate near expiry before `cutover`.
`tls-refresh` works in one of two ways, chosen by what is on the host:

- **The native files are present.** The native files are the source of every certificate:
  `tls-refresh` copies them into the ingress and restarts it. Native renewal (for example a
  Let's Encrypt or `tailscale cert` renewal of the Router's pair) is unchanged and keeps writing the
  native files, except for the identity leaf, which the disabled timer used to renew: when that
  leaf has under seven days left, `tls-refresh` issues a new one from the native CA with the same
  subject, names and key, for 30 days, kept in `config/.migration/identity-leaf.pem`. Native files
  are not changed. Each run records the native environment files it read in
  `<directory>/migration/native-tls.json`.
- **The native files are retired.** Once the suite has taken over, the owner may archive and
  remove the native installation (`/opt/hive-router`, `/opt/hive-iam`, `/opt/hivemem`,
  `/opt/hive-skills`). Keep the native CA directory, `/var/lib/hive-iam-pki`: it renews the
  identity leaf. From then on the ingress copies are the source of truth for every certificate,
  and `tls-refresh` renews them in place:
  - the console port's pair, and every port whose copy is the same pair (for example 4020 and 4030),
    when it has under 21 days left and this host's Tailscale issues certificates for its name.
    It runs one `tailscale cert` for the name on the certificate, with `--min-validity 528h` when
    the installed `tailscale` supports it, so that Tailscale issues a new certificate instead of
    returning its cached one. The new pair is checked for that name, its key and at least 21 days,
    then written to each of those ports and to `console.crt`. An older `tailscale` may return the
    cached certificate: that is not renewed yet, a warning, and the next run tries again. A failing
    `tailscale status` (tailscaled not running) is a warning of its own. Any other pair is
    reported and left alone: renew it yourself, put it in place of those ports' files in
    `config/ingress/native` and run `tls-refresh` again, which also updates `console.crt`;
  - the identity leaf, when it has under seven days left, from `/var/lib/hive-iam-pki` exactly as
    above. It is checked again just before the served check, so a leaf that reaches the seven-day
    mark during the run is renewed rather than refused;
  - other certificates (such as a self-signed HiveMem certificate) are only checked, with a warning
    from 21 days before expiry.

  Warnings fail nothing while the served check passes: every served certificate still needs seven
  days. They appear in the log and in the `warnings` field of the result.

  Every file it replaces is first copied, with its owner and mode, to
  `<directory>/migration/tls-backups/<time>/`. The five newest backups are kept, and none older than
  90 days, since they hold old private keys. Each written file is flushed to disk before it is
  renamed into place. The ingress restarts only when a file changed, so a run with nothing due
  changes nothing. The exception is a port that serves another certificate than its current copy
  (an ingress that missed a restart): the ingress restarts once, and every port is checked again.
  If installing the files or the restart fails, or a renewed certificate is then not served as
  expected, the previous files are restored (and the ingress restarted with them), and the command
  fails.

  A change in progress is recorded in `migration/tls-pending.json`. The record names the backup,
  the ports and the files, and the phase: `writing` while the files are written, and `written` once
  all of them are. If a run stops part-way (a reboot, a killed process), the next `tls-refresh`
  continues from that record before anything else:
  - after `written`, it restarts the ingress and runs the served check, restoring the backup if a
    renewed certificate fails it;
  - otherwise it restores the backup and then refreshes as usual.

  The record is removed once the run succeeds or the restore completes. A port whose certificate
  and key do not match is refused with the backup to restore from.

  The ingress route and listener files, `config/ingress/native-routes.caddy` and
  `native-listeners.caddy`, are regenerated as a native refresh writes them. The routes depend on
  this controller only. The listeners need each port and the suite service behind it: they come
  from `migration/native-tls.json`, or else from `console.nativeListeners`, and each service is the
  one this controller puts behind that component (`emberpath:4020`, `oathweave:4200`,
  `hivemem:18790`, `hiveskills:4030`). A file that differs from the generated one, such as one an
  earlier release wrote, is replaced in the same backed-up change as a renewed certificate; one that
  is current changes nothing, so a refresh with nothing due still does not restart the ingress. A
  record that names another service behind a port, or a listener for a component no native port
  serves, is refused before anything changes, and so is a port that is not a port number. If the
  served check finds a failure after a regeneration that it did not find just before, every
  replaced file is restored; a failure that was already there (a certificate Hive cannot renew,
  for example) leaves the regenerated files in place and fails the run as before. The `Caddyfile` itself is not rewritten here: `hive.sh upgrade` installs
  the release's Caddyfile.

`tls-refresh` tells the two apart from `migration/native-tls.json` when an earlier refresh wrote it,
and otherwise from the native environment files themselves (`/opt/hive-router/shared/.env`,
`/opt/hive-iam/.env`, `/opt/hivemem/.env`): all present is the first way, all absent the second.
It refuses, and changes nothing, in these cases:
- only some of the native files are gone;
- the native files are retired and the suite's copies are incomplete;
- the native CA is missing, or did not issue the identity leaf;
- the record lists other ports than the configuration, or can no longer be read.

If the record is stale, check it, remove `migration/native-tls.json` and run `tls-refresh` again:
the native files and the configuration then decide. Either way, `tls-refresh` holds the
installation's `controller.lock` and refuses while another controller command holds it, or while
a suite transaction (`transaction.json`) is not complete.

After the restart, either way, every listener is checked as its clients reach it (at
`nativeMigration.verifyAddress`, default `127.0.0.1`). It must present the certificate installed
for that port, with at least seven days left, and with a chain to a root its clients trust: the
system roots, the native CA or `nativeMigration.verifyExtraTrustFile`. A self-signed certificate
must be served exactly as installed.

The certificate must also be valid for the origin's name. That rule always holds for the console
port, every port serving the console pair, and the identity port. Only another port whose
installed certificate lacks the origin's name, such as a self-signed HiveMem certificate issued
for the short host name, is checked for the short host name instead. A failed check fails the
command.

The command prints one JSON line:
- `source` (`native` or `retired`);
- what changed;
- which ingress fragments were regenerated (`regenerated`, retired only);
- whether the ingress restarted;
- whether an interrupted run was recovered;
- the backup;
- the warnings;
- each port's served certificate.

On a retired installation, `tls-refresh` regenerates the ingress route and listener files and
`migrate-native verify` checks what remains verifiable; see above and [Verification](#verification).

### Emberpath sign-in

A native Router that checked OS passwords through PAM (`HIVE_ROUTER_AUTH_MODE=os`) cannot do so
in the suite: the Emberpath image has no `pamtester`, and the accounts are now Oathweave's. When
the native Router has an Oathweave client (`HIVE_ROUTER_IAM_CLIENT_ID` and its secret), `prepare`
sets `HIVE_ROUTER_AUTH_MODE=iam-oidc`, and `hive.sh upgrade` does the same for an installation
migrated earlier. Emberpath's own password sign-in then goes through Oathweave, and its `check`
passes. UI access does not depend on it: HiveXUI signs in through Oathweave and calls
Emberpath with Oathweave tokens, which Emberpath accepts in either mode.

### Memory credential

The native Router reached HiveMem with `HIVE_ROUTER_MEMORY_PROXY_TOKEN`, an admin token valid for
at most 30 days that something on the host renewed. In the suite, Emberpath renews its own
credential instead, so nothing has to:

- `prepare`, `hive.sh upgrade` and `hive.sh install` declare an Oathweave machine client,
  `emberpath-hivemem`, wherever Emberpath serves its HiveMem-backed endpoints (the Router memory
  pages, memory agents in the actors list, and actor onboarding and rotation). Its secret is
  generated once on the host, kept in `<directory>/config/.credentials/` and written to
  `config/oathweave.env` (`IAM_MACHINE_CLIENT_POLICIES`, `IAM_MACHINE_CLIENT_SECRETS`) and
  `config/emberpath.env` (`EMBERPATH_HIVEMEM_CLIENT_ID`, `EMBERPATH_HIVEMEM_CLIENT_SECRET`). It is
  never printed. `config/hivemem.env` gets the public link (`HIVEMEM_OATHWEAVE_SERVICES_JSON`).
- Oathweave creates the client on start. Emberpath requests a token for the `hivemem` audience,
  valid for five minutes, when it first needs one, and the next one before it expires. HiveMem
  accepts it as the principal of the native token (`hive-router`), so ownership and audit records
  continue.
- The copied `HIVE_ROUTER_MEMORY_PROXY_TOKEN` stays as a fallback while no service token can be
  obtained, and is never sent after its own expiry. `refresh-memory-token` still copies a renewed
  native value, but nothing depends on it.

An installation migrated with 2.0.0 or 2.0.1 gets the client on its next `hive.sh upgrade`, with no
other step. A fresh suite does not expose those Emberpath endpoints, so its Emberpath has no HiveMem
identity at all. When Emberpath and Oathweave run on different hosts, the step is skipped, because
the secret would have to cross hosts; Emberpath then needs `HIVE_ROUTER_MEMORY_PROXY_TOKEN` as before.
To contain the client, deactivate it in Oathweave or disable the `hive-router` agent in HiveMem.

### External Magnus

A migrated installation can use an [external Magnus](FULL.md#external-magnus), a Magnus that runs
on another host with a publicly trusted certificate. With `external.magnus` in the configuration
before `prepare`, the migration adds the console's Magnus client and route. An installation that is
already migrated gains it, and optionally Ardent Project Studio, by the steps in
[FULL.md](FULL.md#adding-an-external-magnus-and-studio-to-an-existing-installation), then
`hive.sh upgrade` and `hive.sh console-clients add`. Its native listeners and reviewed links are
unchanged; a `console.nativeListeners` entry for `magnus` is refused beside an external Magnus.

## First sign-in

Roles and passwords carry over, so an administrator whose password had expired stays expired. The
owner sets a new password once, per installation, with a one-use token:

1. Cutover writes the token to `adminAccount.tokenFile` on the controller, mode 0600. It expires
   after 24 hours (`adminAccount.tokenTtlSeconds`). The identity store holds only its SHA-256, and
   only for the one account named in the configuration. `issue-admin-token` issues a new one and
   cancels the old one; it refuses to overwrite an existing token file.
2. On the host, on a terminal:

   ```bash
   sudo /opt/hive-suite/bin/hive-set-admin-password
   ```

   or, from the controller, `hive.sh migrate-native set-admin-password --config FILE`. It prompts for
   the token and the new password without echo. A protected, owner-only file can replace the token prompt:
   `hive-set-admin-password FILE` (or `--token-file FILE`). Neither secret can be given as an argument. They leave the script only on
   standard input of the request to the identity service, so they appear in no command line,
   environment, log or history.
3. Sign in to HiveXUI at the installation's origin, then delete the token file.

The identity service enforces the rest. The password policy and history apply; a refused password
leaves the token unused. The route allows ten attempts per address in five minutes. A used,
expired or wrong token is refused. A success revokes the account's sessions, clears any lockout and
records `auth.password_reset_completed`; issuing records `auth.password_reset_issued`. Neither holds
a secret. No other account changes.

**MFA is left exactly as it is.** The reset does not disable or enrol anything, so an account with
MFA still needs its second factor. Enrol a passkey under Account security after first sign-in.

A HiveXUI section works only when the account has a reviewed link and a grant for that product;
otherwise that section reports it needs a link. `plan` lists what is missing.

## Administrator access

After the first sign-in, give your own administrator product access with guided administrator
access, as on a fresh installation: create the account in Oathweave > Users, then run
`./hive.sh admin-access setup --config FILE`. The account named in `adminAccount` counts as the
initial operator, which already has its product access through the reviewed links, so setup asks
for another administrator.

Guided access changes product environment files only when they are still the reviewed ones. A
fresh installation's initializer records them in `<directory>/config/.initializer/receipt.json`;
a migrated installation gets the same record, marked `"source": "migrate-native"`, over the
product environment files (`config/*.env` and `config/*/*.env`), the **configuration baseline**.
Cutover records it once the serving checks pass, unless the browser issuer is not the console's
(`https://<console>/api/oathweave`): guided access cannot sign in with another issuer, so cutover
then records none and says why. The other configuration writers (memory
credentials, audit collection, browser sign-in, `add`, `refresh-memory-token`, upgrades) keep it
current when they change a file it lists. Paths that need a fresh installation, the Ardent node
review and `tls-refresh` of a fresh console certificate, still refuse it.

An installation migrated with an earlier release has no baseline, and `admin-access setup` stops
and says so. Record it once:

```bash
./hive.sh admin-access adopt-baseline --config FILE --release latest
```

It requires a suite that cutover started and verified (`migration/verification.json` passed), on
the bound host, with no transaction held. It lists each environment file with its SHA-256 and asks
for confirmation (`--yes` answers it); review the files first if anyone edited them by hand since
cutover, because they become the reviewed state. It then records them only if they are still the
files it showed, and changes nothing else: no file is rewritten and no service restarts. It
refuses when the installation's browser issuer is not the console's
(`https://<console>/api/oathweave`), because guided access could not sign in with it, and when the
host has a fresh initializer's receipt. Running it again reports the existing baseline.

## Rehearsing

`scripts/suite/native-migration-rehearsal.mjs --config PRIVATE_JSON` runs the real native packages
and this controller on a restored copy, on a local Docker target with no outbound network. The source
archive comes from the native installation's own backup tool, `scripts/backup-hive.sh` at the
[`v1.2.2` tag](https://github.com/HiveMagnus/Hive/tree/v1.2.2/scripts). Its `--online` option takes
the archive without stopping a service; that is not a coordinated recovery point. The default
backup stops the native services while it captures state.
