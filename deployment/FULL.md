# Fresh full-profile bootstrap

A signed full release may add Magnus, Cindertrace, ChatterMost and the optional
Emberfold HTTP service to the nine core components, which include the mandatory
[Hive Registry](README.md#hive-registry). Magnus and Cindertrace each
own a private PostgreSQL database and Redis instance; ChatterMost owns a separate
PostgreSQL database. Datastore listeners stay on product-local private networks. ChatterMost's owned
container wrapper expects the local database DNS alias `postgres`; the signed
service assigns that alias only inside its isolated chat datastore network.
Native host agents are opt-in selections with independent pinned artifacts; the
full profile does not install an agent merely because Magnus is selected.

Fresh initialization requires a reviewed `initialization` contract for each
PostgreSQL application. It names an immutable image digest, an apply `command`
and an exact `verificationCommand`; optional `entrypoint` and `workingDirectory`
are part of the signed contract. Examples are Magnus's `migrate` and
`verify-initialization`, which checks its transactional base-seed marker as well
as exact packaged migrations, Cindertrace's migration CLI and `--verify-current`,
and ChatterMost's separate migrator image with `migrate` and `validate-current`.
Hive never infers application schemas from a sibling checkout. The signed service
contract may request private runtime directories in `service.tmpfs` beneath `/run`
or `/var/run`; Hive forces the configured non-root owner and mode `0700`. A
PostgreSQL image using its standard socket directory declares
`["/var/run/postgresql"]`, while its persistent `PGDATA` stays under `/data`. No
host directory is mounted for these runtime paths.

Hive starts only private datastores, journals a migration claim before execution,
and verifies completion before starting applications. An interrupted claim runs
only the product verifier on retry. Failed or incomplete verification holds all
writers for product-owned recovery; Hive never silently repeats a migration with
an unknown outcome. Automatic application migrations and automatic upgrades stay
disabled after initialization.

The fresh Oathweave account receives explicit issuer/subject links to the new
product account IDs. Each product keeps its own native credentials, signing keys,
sessions and datastore passwords. Cindertrace prepares its password hash with the
exact product image's protected, idempotent CLI. ChatterMost preserves its native
API, session cookie and password login for Mattermost clients. Fresh configuration
never adopts an existing account or links identities by matching email.

Distributed configuration adds verified HTTPS `productEndpoints` for selected
Magnus, Cindertrace and ChatterMost services, alongside the four core endpoints.
The optional Emberfold HTTP service stays on the console host's Compose network.
Its API token remains in its protected backend environment. Browser configuration
contains the installation namespace and same-origin product paths only.

HiveXUI is the Magnus UI. It reaches the fleet API at `/api/magnus` with a
short-lived Oathweave resource token (audience `magnus`), and fresh setup links the
initial operator to Magnus as an explicit ADMIN. The ingress allows only the
browser-facing rows of Magnus's `docs/console-api.md`, answers 404 for everything
else, and forwards no machine credential, so `x-api-secret` and `x-node-token` never
reach Magnus through it. Agents and services keep using the Magnus endpoint directly.
The ingress also maps `GET /api/magnus/docs/openapi.json` to Magnus's public
`/api/docs/openapi.json`, the one browser route outside `/api/v1`. The former
`bootstrap.magnusConsoleOrigin` setting is refused with a clear message; remove it.

## Upgrading product schemas

A product can add database migrations without changing its storage-format label. Upgrade plans
include the exact signed migration and verification commands under `upgradeSchemaMigrations`.
The installer checks those product schemas before stopping services when migration writes have
not been approved. Current schemas need no migration permission.

When the check reports pending migrations, review the plan with the same permission you will use
to apply it:

```bash
./hive.sh plan --config installation.json --release latest --allow-migrations
./hive.sh upgrade --config installation.json --release latest --allow-migrations
```

Migration consent is bound to the plan digest. The installer takes a host-bound backup, applies
and verifies the selected product migrations on isolated restored stores, then runs the same
checks on stopped live stores before activation. Only private datastores start during this phase.
A durable journal binds each migration to its exact signed product specification. An interrupted
or uncertain attempt is reconciled by that product's verifier; it is never blindly replayed.
Automatic migrations on ordinary application startup remain disabled.

HiveMem uses this path, from HiveMem 1.9.0, to move data owned by Emberpath's former principal
`hive-router` to `emberpath` (`hivemem-server rename-agent`). Its verifier passes on an
installation that never had `hive-router`, so only migrated installations need the flag. After the
live rename, and before any service starts, the upgrade re-links the memory credential to
`emberpath`. See [UPGRADING.md](../UPGRADING.md#emberpaths-memory-principal-hive-router-becomes-emberpath).

## Setup checklist

Some steps after an install or upgrade still need a person. The controller records them in the
[Hive Registry](../docs/hive-registry-api.md#setup-checklist) with the install or upgrade, from the
installation file and the selected products, and HiveXUI shows them to administrators with a
nudge while any is pending. `./hive.sh status` lists the pending items after its JSON, on standard
error, and in `.registry.setup` of the registry host's JSON:

```text
Setup checklist: 2 pending (settle one by hand with ./hive.sh setup done ID or ./hive.sh setup skip ID):
  - magnus-agent-enrolled: Install the Magnus agent on the Magnus host
      ./hive.sh magnus-agent install
      See deployment/FULL.md#installing-the-agent
```

| Item | Listed when | Recorded by | Done when |
| --- | --- | --- | --- |
| `magnus-agent-enrolled` | Install and upgrade, with Magnus and a [host agent port](#magnus-host-agents) | Install, upgrade | `post-upgrade` finds the agent at the release's pinned version, or installs it; `./hive.sh magnus-agent install` on the Magnus host also records it once the pinned agent runs and Magnus accepts its heartbeat. Unattended, an update needs `--yes`. HiveXUI's check `magnus.agent` |
| `magnus-node-keys` | Upgrade, with Magnus, from a release that pins Magnus 3.0.0 or later | Upgrade | Magnus's fleet summary (`GET /api/v1/node-credentials/summary`) reports no blockers: found at the upgrade, or by `post-upgrade`, which lists the blockers until then. See [Node keys](#node-keys) |
| `oathweave-console-clients` | Upgrade, with Oathweave, the console and Magnus (or an external Magnus), Embermend or Ardent Project Studio | Upgrade | `post-upgrade` runs `./hive.sh console-clients add`, which first reads Oathweave: when every client and permission is already there, it is done without a confirmation. Check `oathweave.console-client` |
| `ardent-packages-updated` | Upgrade, with Magnus or an external Magnus | Upgrade | Magnus lists every Ardent installation on the Ardent version its node agent stages (`GET /api/v1/ardent/installations`), so Magnus > Ardent > Installations offers no Update package: found by `post-upgrade`, or at the upgrade for an external Magnus read through Ardent Project Studio. Until then `post-upgrade` names the installations behind; you update them in HiveXUI and rerun it, or record it with `./hive.sh setup done ardent-packages-updated`. See [Ardent packages](QUICKSTART.md#8-upgrade) |
| `certificate-renewal` | Install and upgrade, on a fresh installation whose console host is this machine | Install, upgrade | A renewal timer exists (`sudo ./scripts/console-certificate.sh schedule --config FILE`, see [QUICKSTART](QUICKSTART.md#9-keep-the-certificate-current)); found at the next upgrade or `post-upgrade`. Skip it when you renew another way |
| `first-admin` | Fresh install with Oathweave | Install | Create your administrator in Oathweave, then run `./hive.sh admin-access setup`. The wizard records identity setup when it completes product access. Check `iam.first-admin` |
| `administrator-product-access` | Fresh setup with Oathweave, from suite 3.11.0 | Install or upgrade | `./hive.sh admin-access setup` selects the administrator, uses sudo to provision separate product accounts and reviewed grants, reconnects changed services and records completion. |

The Magnus agent, browser client and Ardent items belong to a release: after an upgrade to
another release, one that was done is pending again. The certificate, first administrator and product access are
settled once. A skipped item stays skipped. Settle any item by hand:

```bash
./hive.sh setup                  # every recorded item: status, ID, title and command
./hive.sh setup done first-admin
./hive.sh setup skip certificate-renewal
```

`./hive.sh post-upgrade` marks each item it completes as done at once, and lists the items still
pending at its end. A step HiveXUI finds done while the registry still says pending shows as
"looks done"; run `post-upgrade` or `setup done ID` to record it. The checklist needs the Hive
Registry 1.3.0 or later, which the release pins; with an earlier registry, nothing is recorded and
the commands above say so.

## Hive Registry inventory

HiveXUI's Installed software view reads the Hive Registry's
[inventory](../docs/hive-registry-api.md#inventory) (Registry 1.4.0): the signed release's pins
beside the image each host reports it runs. It signs in to the registry with the browser client
`hivexui-registry` (audience `hive-registry`, permission `registry:inventory`, held by
`SUITE_ADMIN`); the registry verifies that token with Oathweave itself.

- **Fresh setup and `migrate-native`** create the client, its policy and the permission with the
  console's other clients.
- **Every install, upgrade, rollback, adoption and rehearsal** writes
  `config/hive-registry/identity.json` (the browser issuer and Oathweave's internal JWKS and
  userinfo URLs) and `config/hive-registry/authority.pem` (a copy of the ingress's
  `backend-ca.pem`), replacing either when it differs. They hold no secret, and the registry's
  environment file is not touched.
- **An existing installation** gets the client from `./hive.sh console-clients add` (and
  `post-upgrade`, which runs it): it adds the `hivexui-registry` policy to Oathweave's environment
  when it is missing, recreates Oathweave, creates the public client and adds `registry:inventory`
  to `SUITE_ADMIN`; see [browser sign-in settings](#browser-sign-in-settings). Then sign out of the
  console and in again.
- `hive.sh status`, `doctor` and every completed lifecycle command record what they observe, so
  the view shows the state as of the last of them (`observedAt`).

## Browser sign-in settings

Everyone signs in to the console, and re-authenticates before a sensitive action, on Oathweave's own
sign-in page (authorization code with PKCE); no product handles a password. That needs these
settings, which fresh setup writes and `./hive.sh console-clients add` adds to any existing
installation (fresh, moved with `migrate-native`, extended with `add`, or edited by hand):

| Where | Setting | Value when missing |
| --- | --- | --- |
| Oathweave | `IAM_BROWSER_ISSUER` | `identity.issuer` from the console's `runtime.json`, else `nativeMigration.browserIssuer`, else `ORIGIN/api/oathweave` |
| Oathweave | `IAM_BROWSER_AUTHORIZATION_URL`, `IAM_BROWSER_API_BASE_URL` | `ORIGIN/auth/authorize` and `ORIGIN/api/oathweave` (browser discovery), only when the issuer is on the console origin |
| Oathweave | `IAM_BROWSER_CLIENT_POLICIES` | the reviewed policy of every HiveXUI browser client of the installed products (`hivexui-oathweave`, `-emberpath`, `-hivemem`, `-hiveskills`, `-chattermost`, `-magnus`, `-embermend`, `-cindertrace`, `-ardentstudio`, `-registry`), merged into the existing JSON |
| Emberpath | `EMBERPATH_PASSWORD_RELAY` | `false`: Emberpath never forwards a password to Oathweave |
| Oathweave's store | the public clients and their permissions in `SUITE_ADMIN` | as fresh setup creates them |

- **Which file.** The command edits the environment file the active Compose definition gives the
  service (`compose.json`), which must be the one the installation file names
  (`components.oathweave.envFile`); an installation whose Oathweave reads another file than
  `config/oathweave.env` is handled the same. When the two disagree it stops and changes nothing.
- **Only what is missing.** Every key you set is kept, also when it differs from the value above;
  the command names it (`Kept on HOST: ...`). A `hivexui-*` policy you changed stays, and its client
  is then left as it is in the store and named. `EMBERPATH_PASSWORD_RELAY=true` stays too, and is
  named, until you remove it.
- **Read first.** `./hive.sh console-clients check` only reads, prints what is missing or needs
  attention (for example a `runtime.json` issuer that differs from Oathweave's, or a product whose
  `OATHWEAVE_ISSUER` differs) and exits non-zero until nothing is missing. `add` asks for
  confirmation only when something changes; `--yes` applies unattended.
- **Applying.** It copies each file it changes to `config/.browser-signin/STAMP/` (owner-only, with
  `changes.json`), writes the new keys with the file's owner and mode, moves the initializer's record
  and the active plan's pinned deployment inputs to the new bytes when nothing else changed since
  they were taken, and recreates only Oathweave and Emberpath when their environment changed,
  waiting for them to report healthy. Then it creates the missing browser clients. On a root-owned
  installation it needs `hosts.HOST.sudoPasswordFile`, as other configuration changes do.
- **Undo.** Copy the files from `config/.browser-signin/STAMP/` back over the ones named in its
  `changes.json` (`SERVICE.env` to that service's `file`; `receipt.json` and
  `deployment-inputs.PLAN.json`, when listed under `pinned`, to the installation directory;
  `initializer-receipt.json`, when `changes.json` names `initializer`, to that path),
  keeping their owner and mode, and recreate those services
  (`docker compose -f compose.json up -d --no-deps --force-recreate oathweave emberpath`). Copy
  them back only while nothing else changed those files since (for example `admin-access setup` or
  an upgrade); otherwise remove the added keys by hand. The clients it created stay; they are
  harmless without their policy.

## Magnus web terminal

The browser terminal gives a person a shell on a fleet node, so it is off in every
fresh installation. No release profile can select it. Turning it on takes two
explicit choices in the installation configuration, and the plan reports both under
`magnusTerminal`:

```json
{
  "components": {
    "magnus-gateway": {
      "host": "control",
      "envFile": "/opt/hive/config/magnus-gateway.env",
      "configDirectory": "/opt/hive/config/magnus-gateway"
    }
  },
  "bootstrap": {
    "magnusGateway": {
      "sshUsername": "deploy",
      "sshPrivateKeyFile": "/opt/credentials/fleet-gateway-key",
      "grantTerminalToInitialOperator": true
    }
  }
}
```

1. **Selecting `magnus-gateway`** deploys one non-root, read-only replica of the fleet
   gateway on Magnus's host, on port 4310. The key file must already exist on that host,
   owner-only and unencrypted. Hive copies it into the gateway's read-only `/config` and
   never creates a fleet key. Use a dedicated restricted account on each node. Hive
   generates `FLEET_GATEWAY_API_TOKEN` and `RESOURCE_ENROLLMENT_DASHBOARD_SECRET` once,
   gives Magnus the token's digest, the same drain secret and the gateway's URL, and
   records the gateway in the Hive Registry.
2. **`grantTerminalToInitialOperator: true`** adds `magnus:terminal` to the `hivexui-magnus`
   browser client. Oathweave gives its initial administrator every permission a browser
   client lists, and a browser token never carries more than the list, so this flag is what
   grants the terminal. Without it no token in this installation can carry the permission.

A terminal needs all of this: the gateway, an `ADMIN` link, `magnus:terminal`, and identity
verification within the last five minutes. The interactive setup asks the same questions and
defaults each to no. Both choices are read when the installation is first initialized.
Enabling the terminal on an existing installation has no command yet: its configuration is
fingerprinted, and a changed plan is refused rather than applied over it. Installations
initialized before this option list `magnus:terminal` in their client and role, which has no
effect until a gateway exists.

Without a gateway, Magnus is configured with `RESOURCE_ENROLLMENT_DASHBOARD_PARTICIPANT=absent`,
so a node with no console work can still pass a resource drain. `DASHBOARD_PUBLIC_ORIGIN` only
builds links in notifications: the console does not answer drain challenges, and the gateway does.

In a distributed configuration the gateway needs a `bootstrap.productEndpoints["magnus-gateway"]`
entry like any other product, on Magnus's host. Bind it where only the console host's ingress and
Magnus can reach it. Its `/internal` route is for Magnus and has no route through the ingress.

### Preparing nodes and the gateway key

The guided single-host installer offers to create the dedicated terminal account and gateway key
with sudo, validates an existing pair, and fills in their configuration. No separate preparation
commands are needed when accepting that offer. Full enrollment then enables the restricted managed
terminal through the native agent.

For a hand-written configuration or additional legacy SSH nodes, prepare the account and key
before installation. Hive refuses a key file it cannot read or that others can read. The gateway
uses this restricted SSH account for legacy nodes. As the account that runs `hive.sh` (UID 1000):

```bash
# On each node: a dedicated account with no sudo rights.
sudo useradd --create-home --shell /bin/bash --comment "Hive web terminal" hive-terminal

# On the Magnus host: the gateway key, owned by you and owner-only. Hive copies it.
sudo install -d -m 0700 -o "$USER" -g "$USER" /etc/hive/fleet
ssh-keygen -q -t ed25519 -N "" -C hive-fleet-gateway -f /etc/hive/fleet/gateway-key

# On each node: authorize that key for the terminal account only.
sudo install -d -m 0700 -o hive-terminal -g hive-terminal /home/hive-terminal/.ssh
sudo install -m 0600 -o hive-terminal -g hive-terminal /etc/hive/fleet/gateway-key.pub \
  /home/hive-terminal/.ssh/authorized_keys
```

Then answer `yes` to *Deploy the Magnus web terminal gateway*, `hive-terminal` to *Restricted
SSH account on fleet nodes*, `/etc/hive/fleet/gateway-key` to the key question, and `yes` to
grant the terminal to the initial operator if that account should use it. A terminal also needs
a Magnus node: [installing the agent](#installing-the-agent) adds one and approves its host key.

### Approving a node

The gateway never learns a host key from a connection, and a node with no approval refuses
every terminal. For each node, read the fingerprint on the node itself, over a path you
already trust, and approve that value:

```bash
# On the node:
ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub

# Optional: see what the network path presents. Compare it; never approve it on its own.
./hive.sh magnus-trust scan --config FILE --node-id NODE_ID --host node-1.example.com

# Approve. The gateway connects and confirms the node presents this fingerprint.
./hive.sh magnus-trust add --config FILE --node-id NODE_ID --host node-1.example.com \
  --fingerprint SHA256:... --approved-by alice --approval-ref change-1234
```

`--host` must be the node's inventory hostname or address. `list`, `rotate`, `extra` and `remove`
reach the same CLI; see the gateway's
[README](https://github.com/ChefTaco/magnus/blob/HEAD/services/fleet-gateway/README.md#trusting-a-host-key).
Approvals live in the gateway's data directory, so they survive restarts and are part of backups,
as the key in its configuration directory is. Restrict those backups accordingly.

Dispatch, ingestion, retention and notification integrations in fresh Cindertrace
configuration start disabled until the operator reviews their product-owned
settings. Ingestion starts with the first collector: see
[sending security events to Cindertrace](#sending-security-events-to-cindertrace). Migration rehearsals additionally enforce each product's isolated
read-only mode. Restored Magnus does not consume queued work or contact agents;
restored ChatterMost normally refuses logins and WebSocket upgrades. The separate
coordinated authentication copy below explicitly enables its volatile, read-only
authentication mode. PostgreSQL clusters
created for the full-profile fixture enable data checksums, which the exact
pinned datastore image verifies offline before candidate startup. Existing
clusters without checksums need a separately reviewed product recovery adapter;
Hive does not enable checksums or alter their data automatically.

All inference services, hosted APIs, model files, model storage, containers and
hardware provisioning remain external. Full installation creates none of them.

## Ardent Project Studio

[Ardent Project Studio](https://github.com/ChefTaco/ArdentStudio) (component `ardentstudio`) gives
Ardent agents shared team projects. HiveXUI shows its **Studio** section, a fullscreen page at
`/studio`, only when it is installed. A release offers it once its image is published
(`ghcr.io/cheftaco/ardent-studio`), and no profile selects it, so an installation without it, and
the upgrade of one, is unchanged. Interactive setup suggests it with the full profile when Magnus
and HiveMem are selected:

```text
Deploy Ardent Project Studio, team projects for Ardent agents (yes/no) [yes]:
```

An unattended configuration selects it as a component:

```json
"ardentstudio": {
  "host": "control",
  "envFile": "/opt/hive/config/ardentstudio.env",
  "configDirectory": "/opt/hive/config/ardentstudio"
}
```

It needs Magnus with at least one Ardent agent, and HiveMem, and runs on the console host with
Oathweave: its client secrets are generated there and never leave it. Magnus is the `magnus`
component or an [external Magnus](#external-magnus), and interactive setup offers Studio with
either. It needs a release whose
Oathweave supports browser-issued machine clients and whose Magnus links service identities
(role `ARDENT_SERVICE`). Fresh setup:

- registers the browser client `hivexui-ardentstudio` (audience `ardentstudio`, permissions
  `ardentstudio:projects:read|write`, `ardentstudio:templates:read|write`,
  `ardentstudio:review:write`, `ardentstudio:agents:admin`) and links the initial operator to a
  generated Studio account;
- declares two installation-owned Oathweave machine clients, because Oathweave binds one audience
  to each client: `ardentstudio-magnus` (audience `magnus`, permission `magnus:ardent`, tokens on
  the browser issuer) and `ardentstudio-hivemem` (audience `hivemem`, permissions
  `hivemem:workspaces:write` and `hivemem:memories:write`, tokens on the native issuer), each with
  a generated secret in `IAM_MACHINE_CLIENT_POLICIES` and `IAM_MACHINE_CLIENT_SECRETS`;
- writes Oathweave's `IAM_TOKEN_EXCHANGE_POLICIES` entry for `ardentstudio-magnus`, so Studio can
  act for a signed-in person in Magnus with that person's own token: it exchanges the person's
  Studio token (audience `ardentstudio`) for a 120-second one for the audience `magnus` with at
  most `magnus:view`, `magnus:operate` and `magnus:admin`. Magnus then decides by the person's own
  link and role. The entry is all Oathweave needs for a client it manages (from the Oathweave
  release after 2.9.3). It is written only beside a Magnus that accepts an exchanged token on its
  Ardent bridge alone: a suite Magnus of 4.5.0 or later, or an external Magnus, which must be
  upgraded to that release first ([upgrade notes](../UPGRADING.md));
- links `ardentstudio-magnus` in Magnus's `MAGNUS_OATHWEAVE_IDENTITIES_JSON` with role
  `ARDENT_SERVICE`, and `ardentstudio-hivemem` in HiveMem's `HIVEMEM_OATHWEAVE_SERVICES_JSON` with
  the scopes `workspaces:write` and `memories:write`;
- writes `config/ardentstudio.env` and the internal certificate authority Studio uses to verify
  Oathweave, Magnus and HiveMem.

Studio calls Magnus and HiveMem directly on their HTTPS endpoints, as itself, never through the
browser routes. For work a person asked for it names that person in `x-acting-subject`; the
ingress removes that header from every browser request to Magnus. Studio listens on plain HTTP
port 8097 on the console host's private network. The ingress maps `/api/ardentstudio/*` to it with
the prefix kept, no cookies either way and unbuffered event streams; without Studio the path
answers 404. Its state is the `ardentstudio-data` volume (`data/ardentstudio`), backed up with the
rest of the installation ([BACKUPS.md](BACKUPS.md#ardent-project-studio)).

`./hive.sh add ardentstudio` adds Studio to an existing installation with Magnus (the component or
an external Magnus) and HiveMem: its clients, links and environment as fresh setup writes them
([Adding the products that build on Magnus](#adding-the-products-that-build-on-magnus)).
[Adding an external Magnus and Studio to an existing installation](#adding-an-external-magnus-and-studio-to-an-existing-installation)
lists every entry, for an installation that is switching to an external Magnus at the same time.
Studio's README and `docs/OATHWEAVE.md` list its variables.

## External Magnus

Embermend can use this external control API when the signed suite offers the
Magnus 2.5 managed bridge. Select its API, worker and PostgreSQL components with
Oathweave, HiveXUI, ingress and Registry. Fresh initialization sets its verified
Magnus endpoint and adds a named, hashed bridge grant to the protected
`external-magnus.env` setup fragment. Merge that entry with existing Magnus
grants. Its initial application and target scopes are empty; a missing bridge or
unadmitted target remains an explicit Embermend readiness blocker. No second
Magnus service, existing-grant replacement or production mutation policy is
created by this selection.

An external Magnus is a Magnus control API that runs outside this installation: on another host,
managed and upgraded separately, with a publicly trusted certificate (for example from Let's
Encrypt, or a Tailscale certificate). The console's Magnus pages (fleet, Ardent, New Agent) use it
through the ingress `/api/magnus/*` routes with each person's Oathweave token, and Ardent Project
Studio can run on the console host without the `magnus` component. The installation configuration
names it at the top level:

```json
"external": {
  "magnus": { "url": "https://magnus.example.com:4000" }
}
```

The URL is HTTPS with a fully qualified DNS host name (not an IP address) and an optional port, and
nothing else: no path, query or credentials. It takes the place of the `magnus` component, so
`magnus`, `magnus-postgres`, `magnus-redis` and `magnus-gateway` are not selected, and the full
profile, which selects Magnus, is not used (choose core or custom). It needs the console, a release
that offers Magnus and a URL other than the console origin, and no `console.nativeListeners` entry for
`magnus`. It works on a fresh installation and on one moved with `migrate-native`. `hive.sh plan` shows it as `external`, and `hive.sh doctor` names it. Interactive setup asks
for it when Magnus is not selected:

```text
External Magnus HTTPS URL, managed outside this installation (blank for none):
```

Fresh setup with an external Magnus:

- registers the browser client `hivexui-magnus` (audience `magnus`, permissions `magnus:view`,
  `magnus:operate`, `magnus:admin`) exactly as for the component, and lists `magnus` in the console's
  `runtime.json` (`products.magnus` is `/api/magnus`, `identity.clients.magnus` is `hivexui-magnus`);
- routes the ingress Magnus routes to it: `config/ingress.env` gets
  `MAGNUS_ENDPOINT=https://magnus.example.com:4000`, `MAGNUS_TLS_NAME=magnus.example.com` and
  `MAGNUS_TRUST_FILE=/etc/ssl/certs/ca-certificates.crt`. The ingress verifies the external Magnus
  against its image's system trust store and on that host name, which it also sends as the TLS
  server name and the `Host` header; it never skips verification, and
  every product inside the installation is still verified against the suite authority only. The
  browser routes keep the same allowlist, and still remove `x-acting-subject`, machine credentials
  and cookies both ways;
- with Studio, writes `ARDENT_STUDIO_MAGNUS_URL=https://magnus.example.com:4000` into
  `config/ardentstudio.env` (Studio trusts public authorities as well as the suite authority in
  `NODE_EXTRA_CA_CERTS`) and declares the machine client `ardentstudio-magnus` on the browser issuer,
  as for the component;
- records Magnus in the Hive Registry as installed and `external`, with the URL and no host, version
  or image, so the console shows its section; `status` lists it under `externallyManaged`;
- writes `config/.initializer/external-magnus.env` on the Oathweave host (owner-only, recorded in the
  initialization receipt) and prints where it is. Hive cannot change another host's Magnus, so this
  file holds the entries to add there. None of them is a secret:

  ```text
  OATHWEAVE_ISSUER=https://console.example.com/api/oathweave
  OATHWEAVE_JWKS_URL=https://console.example.com/api/oathweave/oauth/jwks
  OATHWEAVE_USERINFO_URL=https://console.example.com/api/oathweave/oauth/userinfo
  MAGNUS_OATHWEAVE_IDENTITIES_JSON='[{"issuer":"https://console.example.com/api/oathweave","subject":"OPERATOR_SUBJECT","localUserId":"MAGNUS_ID","role":"ADMIN"},{"issuer":"https://console.example.com/api/oathweave","subject":"ardentstudio-magnus","localUserId":"ardentstudio","role":"ARDENT_SERVICE"}]'
  ```

  The issuer is Oathweave's browser issuer. The external Magnus reads the key set and userinfo
  through the console origin, which maps `/api/oathweave/*` to Oathweave's `/api/v1/*`, so it must
  reach the console and trust its certificate (add the console's authority to that Magnus's
  `NODE_EXTRA_CA_CERTS` if it is not publicly trusted). `OPERATOR_SUBJECT` is the initial
  operator's Oathweave ID (`config/.initializer/secrets/identity-id`) and `MAGNUS_ID` a generated
  Magnus account ID (`config/.initializer/secrets/magnus-id`). The second link, Studio's service
  identity, is there only with Studio. A Magnus trusts one Oathweave issuer: remove `IAM_CORE_URL`,
  `IAM_TOKEN_ISSUER` and `IAM_TOKEN_AUDIENCE` (Magnus 3.x refuses `IAM_CORE_URL` beside
  `OATHWEAVE_ISSUER`, and Magnus 4.0.0 and later refuse it outright and always need their own
  `JWT_SECRET` of 32 or more characters); merge the links with any that Magnus already has. Before
  moving that Magnus to 4.0.0, follow [Magnus 4.0.0](../UPGRADING.md#magnus-400-from-3180) (its
  standalone console's `magnus-ui credentials --check` included).
  The JSON is single-quoted, which Docker Compose, systemd and dotenv files remove. Then restart
  that Magnus.

On a migration (`hive.sh migrate-native prepare` with `external` in the configuration), the
migration writes the same `ingress.env` entries and `runtime.json` entry, adds `hivexui-magnus` to
`IAM_BROWSER_CLIENT_POLICIES`, and creates that client and its permissions in `SUITE_ADMIN` with the
console's other clients. Its native listeners and reviewed links are unchanged: no native listener
serves Magnus, and Magnus's identity links live on the external Magnus. It writes no
`external-magnus.env`; build the entries as described for an existing installation below.

Not configured for an external Magnus: the Magnus host agent port (`console.nativeListeners`; agents
connect to the external Magnus directly), the web terminal gateway (`magnus-gateway`, which runs
beside its Magnus; the terminal routes answer 404), and Magnus's HiveMem service identity
`magnus-hivemem`, as for a Magnus on another host ([Magnus and HiveMem](#magnus-and-hivemem)):
configure the latter on that Magnus by hand, or Ardent New Agent answers
`HIVEMEM_ENROLLMENT_UNAVAILABLE`. Host preflight (`install`, `upgrade` and `doctor`) refuses a
console host whose `ingress.env`, `runtime.json` or Studio environment does not use the external
Magnus, and warns when the external Magnus does not answer `/api/v1/health` from the console host
with a certificate its system trust store accepts.

### Adding an external Magnus and Studio to an existing installation

This applies to an installation set up fresh or moved with `migrate-native`. `hive.sh upgrade` does
not regenerate product environments or `runtime.json` on an existing installation. With the new
configuration it writes:

- the Compose definition, which then runs Studio (`env_file` `config/ardentstudio.env`,
  `config/ardentstudio` at `/config`, data in `data/ardentstudio`, created owned by Studio's user)
  and no Magnus. Studio's store starts at its release's storage format. An installation set up before
  Studio existed has no Studio format in `data-formats.json`; a component the upgrade adds, with no
  recorded format and no data, has nothing to migrate, so the upgrade records the release's format,
  as a fresh install does. Data in `data/ardentstudio` without a recorded format still stops the
  upgrade with `Storage transition needs --allow-migrations`;
- the ingress `config/ingress/Caddyfile`, replaced by this release's whenever it differs (the
  previous one is kept as `Caddyfile.previous`); `MAGNUS_TRUST_FILE` needs this release's Caddyfile;
- the Hive Registry record, with Magnus as `external`.

Everything else is edited by hand, on the console host, which must also run Oathweave (Studio's
requirement), before the upgrade. The steps below use `/opt/hive` as the installation directory,
`https://console.example.com` as the console origin and `https://magnus.example.com:4000` as the
external Magnus; they match what fresh setup generates, entry for entry. Keep every file owner-only
(mode 0600, its current owner) except `runtime.json` (0644), and back up first
(`hive.sh backup`). Where a migrated installation differs, the step says so.

1. **Generate four values** of 64 hex characters, owner-only, as fresh setup names them:

   ```bash
   cd /opt/hive/config/.initializer/secrets   # a migrated installation: /opt/hive/config/.migration/secrets
   for name in magnus-id studio-id studio-magnus-client studio-hivemem-client; do
     (umask 077; [ -e "$name" ] || openssl rand -hex 32 > "$name")
   done
   ```

   `magnus-id` is the operator's Magnus account ID, `studio-id` the operator's Studio account ID,
   and the other two are the Studio clients' secrets. `OPERATOR_SUBJECT` below is the operator's
   Oathweave user ID: `identity-id` in the same directory on a fresh installation, and on a migrated
   one the operator's native account ID (`nativeMigration.adminAccount.subject`, or a subject granted
   `SUITE_ADMIN` in the reviewed links file). `USERNAME` is that account's username.
   `BROWSER_ISSUER` is `IAM_BROWSER_ISSUER` in `config/oathweave.env` (`https://console.example.com/api/oathweave`
   on a fresh installation, `nativeMigration.browserIssuer` on a migrated one).

2. **Oathweave** (`config/oathweave.env`). Merge these keys into the JSON objects already there,
   keeping every existing key (such as `emberpath-hivemem`):

   - `IAM_BROWSER_CLIENT_POLICIES`:
     `"hivexui-magnus":{"audience":"magnus","permissions":["magnus:view","magnus:operate","magnus:admin"]}`
     and `"hivexui-ardentstudio":{"audience":"ardentstudio","permissions":["ardentstudio:projects:read","ardentstudio:projects:write","ardentstudio:templates:read","ardentstudio:templates:write","ardentstudio:review:write","ardentstudio:agents:admin"]}`;
   - `IAM_MACHINE_CLIENT_POLICIES`:
     `"ardentstudio-magnus":{"audience":"magnus","permissions":["magnus:ardent"],"lifetimeSeconds":300,"rotationOwner":"hive-suite","issuer":"browser"}`
     and `"ardentstudio-hivemem":{"audience":"hivemem","permissions":["hivemem:workspaces:write","hivemem:memories:write"],"lifetimeSeconds":300,"rotationOwner":"hive-suite"}`;
   - `IAM_MACHINE_CLIENT_SECRETS`: `"ardentstudio-magnus":"STUDIO_MAGNUS_CLIENT"` and
     `"ardentstudio-hivemem":"STUDIO_HIVEMEM_CLIENT"`, the contents of `studio-magnus-client` and
     `studio-hivemem-client`;
   - `IAM_TOKEN_EXCHANGE_POLICIES` (create it as `'{…}'` when it is not there), once Magnus is
     4.5.0 or later:
     `"ardentstudio-magnus":{"subjectAudiences":["ardentstudio"],"audiences":{"magnus":{"permissions":["magnus:view","magnus:operate","magnus:admin"],"lifetimeSeconds":120}}}`.
     Studio exchanges a signed-in person's token with it; the Oathweave release after 2.9.3
     grants the exchange to this client from the entry alone.

   Leave `config/oathweave/suite-bootstrap.json` alone: Oathweave reads it only when it seeds an
   empty store.

3. **HiveMem** (`config/hivemem.env`). Append to the `HIVEMEM_OATHWEAVE_SERVICES_JSON` array (create
   it as `[...]` if absent)
   `{"issuer":"NATIVE_ISSUER","clientId":"ardentstudio-hivemem","localId":"ardentstudio","scopes":["workspaces:write","memories:write"]}`,
   where `NATIVE_ISSUER` is `JWT_ISSUER` from `config/oathweave.env`.

4. **Studio** (`config/ardentstudio.env`, new, owned by Studio's service user `1000:1000`):

   ```text
   NODE_ENV=production
   NODE_EXTRA_CA_CERTS=/config/authority.pem
   ARDENT_STUDIO_HOST=0.0.0.0
   ARDENT_STUDIO_PORT=8097
   ARDENT_STUDIO_DATA=/data
   OATHWEAVE_ISSUER=BROWSER_ISSUER
   OATHWEAVE_JWKS_URL=https://oathweave:4200/api/v1/oauth/jwks
   OATHWEAVE_USERINFO_URL=https://oathweave:4200/api/v1/oauth/userinfo
   ARDENT_STUDIO_OATHWEAVE_IDENTITIES_JSON=[{"issuer":"BROWSER_ISSUER","subject":"OPERATOR_SUBJECT","localUserId":"STUDIO_ID","displayName":"USERNAME"}]
   ARDENT_STUDIO_OATHWEAVE_TOKEN_URL=https://oathweave:4200/api/v1/oauth/token
   ARDENT_STUDIO_MAGNUS_URL=https://magnus.example.com:4000
   ARDENT_STUDIO_MAGNUS_CLIENT_ID=ardentstudio-magnus
   ARDENT_STUDIO_MAGNUS_CLIENT_SECRET=STUDIO_MAGNUS_CLIENT
   ARDENT_STUDIO_MAGNUS_SCOPE=magnus:ardent
   ARDENT_STUDIO_HIVEMEM_URL=https://hivemem:18790
   ARDENT_STUDIO_HIVEMEM_CLIENT_ID=ardentstudio-hivemem
   ARDENT_STUDIO_HIVEMEM_CLIENT_SECRET=STUDIO_HIVEMEM_CLIENT
   ARDENT_STUDIO_HIVEMEM_SCOPE='hivemem:workspaces:write hivemem:memories:write'
   ```

   `STUDIO_ID` is the contents of `studio-id`.

5. **Studio's trust** (`config/ardentstudio/authority.pem`): a copy of the authority the ingress
   verifies the products with, `config/ingress/backend-ca.pem`, in a directory of mode 0700, both
   owned by `1000:1000`.

6. **Ingress** (`config/ingress.env`). Replace any `MAGNUS_ENDPOINT` and `MAGNUS_TLS_NAME`, and add:

   ```text
   MAGNUS_ENDPOINT=https://magnus.example.com:4000
   MAGNUS_TLS_NAME=magnus.example.com
   MAGNUS_TRUST_FILE=/etc/ssl/certs/ca-certificates.crt
   ARDENTSTUDIO_ENDPOINT=http://ardentstudio:8097
   ```

7. **Console** (`config/runtime.json`). Add `"magnus":"/api/magnus"` and
   `"ardentstudio":"/api/ardentstudio"` to `products`, and `"magnus":"hivexui-magnus"` and
   `"ardentstudio":"hivexui-ardentstudio"` to `identity.clients`. HiveXUI mounts this one file, so
   rewrite it in place rather than replacing it:
   `jq '.products+={magnus:"/api/magnus",ardentstudio:"/api/ardentstudio"} | .identity.clients+={magnus:"hivexui-magnus",ardentstudio:"hivexui-ardentstudio"}' runtime.json > runtime.json.new && cat runtime.json.new > runtime.json && rm runtime.json.new`.

8. **The external Magnus.** Add the four entries shown above to its environment, with
   `BROWSER_ISSUER` for the issuer in all three places, `OATHWEAVE_JWKS_URL` and
   `OATHWEAVE_USERINFO_URL` on the console origin, `OPERATOR_SUBJECT`, and `MAGNUS_ID` the contents
   of `magnus-id`. Restart it.

9. **Record the edits** so `hive.sh tls-refresh` still accepts the generated files it checks (a
   migrated installation has no initialization receipt and skips this step):

   ```bash
   cd /opt/hive/config
   for file in oathweave.env hivemem.env ingress.env runtime.json; do
     jq --arg path "$PWD/$file" --arg sha "$(sha256sum "$file" | cut -d ' ' -f1)" \
       'if .files[$path] then .files[$path]=$sha else . end' .initializer/receipt.json > .initializer/receipt.json.new
     chmod 600 .initializer/receipt.json.new && mv .initializer/receipt.json.new .initializer/receipt.json
   done
   ```

10. **The installation configuration.** Add the `external` object and the `ardentstudio` component
    (the JSON in [Ardent Project Studio](#ardent-project-studio), with this host and its paths), then
    review the plan and upgrade:

    ```bash
    ./hive.sh plan --config installation.json --release VERSION
    ./hive.sh upgrade --config installation.json --release VERSION
    ```

    Preflight refuses the upgrade until steps 4, 6 and 7 are in place. Compose recreates Oathweave,
    HiveMem and the ingress, whose environments changed, and starts Studio.

11. **Oathweave's browser clients and grants.** Oathweave now runs with the two browser policies, but
    an existing store has no such clients, and `SUITE_ADMIN` holds none of their permissions:

    ```bash
    ./hive.sh console-clients add --config installation.json
    ```

    It runs one transaction inside the running Oathweave container, with no token: it creates
    `hivexui-magnus` and `hivexui-ardentstudio` as public, first-party clients with the
    `authorization_code` grant and the console's `/auth/callback`, exactly as fresh setup seeds them,
    and adds the nine permissions of their policies to the `SUITE_ADMIN` role, which fresh setup and
    `migrate-native` create for the operator. It refuses, and changes nothing, when the running
    Oathweave lacks either policy, when the store has no `SUITE_ADMIN`, when a client of that name
    exists with another type or callback, or when any other user, role, client or assignment would
    change. A repeat changes nothing. Sign out and in again so the console gets tokens for Magnus
    and Studio.

The external Magnus alone: generate only `magnus-id` (step 1), add only the `hivexui-magnus` policy (step 2), skip
steps 3 to 5, leave out `ARDENTSTUDIO_ENDPOINT` (step 6), Studio's runtime entries (step 7) and
Studio's link (step 8), add only the `external` object (step 10), and create only `hivexui-magnus`
with the three Magnus permissions (step 11, which does that by itself without Studio). This section covers an installation without the
`magnus` component; moving a Magnus that the installation runs to another host is not covered.

### HiveSkills's executor on an external Magnus

`./hive.sh skills-executor migrate` (see
[Moving an existing installation](SKILLS_DEPLOYMENT.md#moving-an-existing-installation)) moves
HiveSkills from the static executor bearer to its Oathweave client. Hive cannot change an external
Magnus, so you make its two changes there, and Hive checks each before it relies on it:

1. Run `./hive.sh skills-executor migrate --config installation.json`. Hive cannot read the
   external Magnus's grants, so it asks Magnus through HiveSkills: with the static bearer, about
   the enabled deployment targets in HiveSkills's own store (or the installation file's
   `skillsDeployment` targets). Magnus answers with the registry it takes that bearer for, which is
   the registry of the link. An installation file without `skillsDeployment` needs nothing more.
   When HiveSkills has no target that Magnus answers for, name one of the registry's targets with
   `--target TARGET`. `--registry-id ID` is checked against Magnus's answer, never used instead of
   it. Hive then takes the backup, creates the Oathweave client and HiveSkills's copy of its
   secret, prints the exact entry to add, and stops with exit status 2 while HiveSkills keeps using
   the static bearer:

   ```json
   {"issuer":"<browser issuer>","subject":"hiveskills-magnus-executor","localUserId":"<registry ID>","role":"HIVESKILLS_SERVICE"}
   ```

2. On the external Magnus, add that entry to `MAGNUS_OATHWEAVE_IDENTITIES_JSON` of the server and of
   its fleet gateway, keeping every other entry, and restart both. Both need a Magnus later than
   3.6.0: an earlier one refuses the role at startup. The registry needs no other change; its
   `MAGNUS_HIVESKILLS_DEPLOYMENTS_JSON` grant stays as it is.
3. Run the same `migrate` again. Until the external Magnus takes the token for the same registry and
   target as the static bearer, Hive says why (no link yet, a link to another registry, Magnus not
   answering), prints the entry again and stops, with nothing else changed;
   `./hive.sh skills-executor status` shows the same. Once it does, Hive switches HiveSkills to the
   client, checks the token from inside HiveSkills again, and retires the static bearer on its side.
4. Hive then prints the last step: remove `tokenSha256` from that registry's entry in
   `MAGNUS_HIVESKILLS_DEPLOYMENTS_JSON` on the external Magnus and restart it, so the retired bearer
   is accepted nowhere. Its copy stays in the migration copies on the HiveSkills host. `status`
   keeps reminding you of it.

`./hive.sh skills-executor rollback --yes` abandons the move at any point; HiveSkills uses the
static bearer again. When you already removed `tokenSha256`, put it back on the external Magnus
first; the link may stay or go.

## Adding a product to an existing installation

`hive.sh add PRODUCT` adds a product, with the private datastores it owns, to an installation that
is already running, configured as fresh setup would have configured it. It supports `cindertrace`
(with `cindertrace-postgres` and `cindertrace-redis`), described here, `chattermost` (with
`chattermost-postgres`; [below](#adding-chattermost)), `magnus` (with `magnus-postgres` and
`magnus-redis`), `magnus-gateway`, `ardentstudio`, `embermend` (with `embermend-worker` and
`embermend-postgres`) and `emberfold` ([Adding the products that build on
Magnus](#adding-the-products-that-build-on-magnus)), and `cindertrace-collector`
([Events from a separate logging host](#events-from-a-separate-logging-host)).
[`hive.sh remove`](#removing-a-product) takes them out again. It works on an installation set up
fresh and on one moved with `migrate-native`:

```bash
./hive.sh add cindertrace --config installation.json
```

It shows what it will do and asks first; `--yes` applies it unattended. It uses the installed
release: pass `--release VERSION` only to name that same release, and upgrade first when you want a
newer one. It then:

1. **Backs up** the installation online, before anything changes (archive
   `pre-add-cindertrace-TIMESTAMP-ID`, listed by `hive.sh backups list`).
2. **Configures Cindertrace on the console host.** The product joins the console host, which must
   also run Oathweave. It generates Cindertrace's secrets once, issues its internal certificate from
   the installation's authority (the one the ingress verifies products with), and writes its
   private PostgreSQL and Redis configuration and `config/cindertrace.env` with the same contract
   fresh setup uses (`initialize-full-host.sh`). Native browser sign-in is on
   (`CINDERTRACE_BROWSER_AUTH_ENABLED=true`) with a local administrator named like the operator,
   whose password hash the pinned Cindertrace image prepares; this is the account of HiveXUI's
   Cindertrace recovery sign-in, for when Oathweave is unavailable. The operator's existing
   Oathweave account is linked to a new Cindertrace account with an explicit issuer/subject link
   (`CINDERTRACE_OATHWEAVE_IDENTITIES_JSON`, role `ADMIN`); nothing is matched by email. The
   operator is the account fresh setup created, or on a migrated installation
   `nativeMigration.adminAccount`. Existing files gain only their new entries: the browser client
   policy `hivexui-cindertrace` in Oathweave's `IAM_BROWSER_CLIENT_POLICIES`,
   `CINDERTRACE_ENDPOINT` and `CINDERTRACE_TLS_NAME` in `config/ingress.env`, and Cindertrace in the
   console's `runtime.json` (rewritten in place). Fresh setup's record of a file follows its new
   bytes, so `tls-refresh` keeps accepting it.
3. **Records the components** in the installation file, at the paths fresh setup uses. The previous
   file is kept as `additions/cindertrace.installation-before.json` beside it.
4. **Applies the change as an upgrade to the installed release**: the stopped pre-change backup,
   a rehearsal of the new Compose definition on a restored copy, Cindertrace's signed schema
   migration claimed in a journal, applied and verified on the new store
   ([Upgrading product schemas](#upgrading-product-schemas)), activation, and the Hive Registry
   record. Compose recreates Oathweave, the ingress and HiveXUI, whose configuration changed, and
   starts Cindertrace. Later backups, rehearsals, upgrades and the daily prune include Cindertrace
   like any other component.
5. **Creates the console client** `hivexui-cindertrace` in Oathweave's store and adds its
   permissions to `SUITE_ADMIN`, as `console-clients add` does. Sign out of the console and in
   again to see Cindertrace.

### Adding ChatterMost

From 3.15.0, `./hive.sh add chattermost` follows the same five steps for
ChatterMost and its private PostgreSQL (`chattermost-postgres`): its secrets, internal certificate,
`config/chattermost.env` (and the `runtime.env` and PostgreSQL password files fresh setup writes),
the operator as ChatterMost's administrator (`ADMIN_USERNAME`, `ADMIN_EMAIL`, a generated
password in the add journal's owner-only `secrets/chat-admin-password`) with an explicit
Oathweave link (`OATHWEAVE_CHAT_IDENTITIES_JSON`), the `hivexui-chattermost` browser policy and
console client (`chattermost:session`), `CHATTERMOST_ENDPOINT` and `CHATTERMOST_TLS_NAME` in the
ingress environment, ChatterMost in `runtime.json`, then the upgrade that runs its signed schema
migration. ChatterMost needs the operator's email: fresh setup's `bootstrap.adminEmail`, or on a
migrated installation `nativeMigration.adminAccount.email`, which you add to the installation file.

At the end it names the recovery account and the owner-only file that holds its password
(`config/.additions/cindertrace/secrets/security-admin-password`); no secret is printed.

| Where (console host) | What |
|---|---|
| `config/.additions/cindertrace/` | The host journal (`receipt.json`, the files it wrote and their digests), the generated secrets, Cindertrace's key and certificate |
| `config/cindertrace.env`, `config/cindertrace/`, `config/cindertrace-postgres/`, `config/cindertrace-redis/` | New, owned by the services' user |
| `config/oathweave.env` (the Oathweave `envFile`), `config/ingress.env`, `config/runtime.json` | The entries above added; every other line kept |
| `data-formats.json` | Recorded formats of the added components removed when they have no store (fresh setup records one for every component of its release); the upgrade records the release's formats |
| `data/cindertrace*` | Created by the upgrade; must not exist or be empty before |

**Interrupted?** Each step is journaled in `additions/cindertrace.json` beside the installation
file, and every step is idempotent. Repeat the same command, from the same checkout: it continues
after the last completed step, keeps the secrets it already generated, never repeats the first
backup, and repeats the same upgrade plan, which recovers its open transaction
([transactions and recovery](README.md#when-a-command-stops-transactions-and-recovery)). A file it
wrote that has changed since is never overwritten. Once complete, `add cindertrace` is refused:
Cindertrace is installed.

Refused before anything changes: a product `add` does not support, one already in the
installation file, an installation without Oathweave, HiveXUI, the ingress and the Hive Registry
on the console host, a [distributed installation](DISTRIBUTED.md), and an installation file that
names no operator account. The console host then refuses an installation running another
release, an open transaction, a store that already holds data, and an ingress or Oathweave already
set up for another Cindertrace; those leave the installation serving. The pre-add archive holds the
installation as it was before (restoring it is described in [BACKUPS.md](BACKUPS.md));
[`hive.sh remove`](#removing-a-product) takes the product out again.

Next, give Cindertrace its event sources: [Sending security events to Cindertrace](#sending-security-events-to-cindertrace).

### Adding the products that build on Magnus

The same five steps add Magnus and the products around it. Each gives the installed products what
fresh setup would have given them with it selected, and refuses before anything changes when what
it needs is missing:

| Command | Needs | Besides its own secrets and configuration |
|---|---|---|
| `add magnus [--agent-port PORT]` | no external Magnus | `hivexui-magnus` browser policy and console client; with HiveMem, the `magnus-hivemem` machine client and its HiveMem link ([Magnus and HiveMem](#magnus-and-hivemem)); `MAGNUS_ENDPOINT` in the ingress; Magnus in `runtime.json`. `--agent-port` publishes the [host agent port](#magnus-host-agents) on the console (`console.nativeListeners`, fresh installations only) |
| `add magnus-gateway --ssh-user NAME --ssh-key FILE [--grant-terminal]` | `magnus`, a fresh installation | The gateway holds the links Magnus holds; `config/magnus.env` gains `FLEET_GATEWAY_URL`, `FLEET_GATEWAY_TOKEN_SHA256` and `RESOURCE_ENROLLMENT_DASHBOARD_SECRET` and loses `RESOURCE_ENROLLMENT_DASHBOARD_PARTICIPANT=absent`; `MAGNUS_GATEWAY_ENDPOINT` in the ingress. The key is copied as fresh setup copies it ([Preparing nodes and the gateway key](#preparing-nodes-and-the-gateway-key)); the installation file records `bootstrap.magnusGateway`. `--grant-terminal` adds `magnus:terminal` to the `hivexui-magnus` policy and to `SUITE_ADMIN` |
| `add ardentstudio` | `magnus` or an external Magnus, and HiveMem | The `ardentstudio-magnus` and `ardentstudio-hivemem` machine clients; Studio's service link in `config/magnus.env` (and `config/magnus-gateway.env`) and in HiveMem; `hivexui-ardentstudio` policy and console client; `ARDENTSTUDIO_ENDPOINT`; Studio in `runtime.json` |
| `add embermend` | `magnus` or an external Magnus | The `embermend-coordinator` and `embermend-verifier` machine clients; the `embermend` grant in `MAGNUS_EMBERMEND_GRANTS_JSON`; `hivexui-embermend` policy and console client; `EMBERMEND_ENDPOINT`; Embermend in `runtime.json`; its signed schema migration |
| `add emberfold` | nothing | Its API token (`EMBERFOLD_API_TOKEN` in `config/emberfold.env`); the ingress already serves `/api/emberfold/` |

Changed Magnus and gateway environments take effect when the upgrade recreates them. With an
external Magnus, `add ardentstudio` and `add embermend` cannot change it: they write what it needs
(Studio's link, or the `embermend-INSTALLATION` grant) to the owner-only
`config/.additions/PRODUCT/external-magnus.env` and name it at the end; merge it into that Magnus's
environment and restart it ([External Magnus](#external-magnus)). An installation with an external
Magnus refuses `add magnus`. Magnus added without `--agent-port` publishes no host agent port; remove
it and add it again with the option to get one. ChatterMost account IDs are 26 characters, as fresh
setup generates them.

## Removing a product

`hive.sh remove PRODUCT` takes out a product `add` can add, whether fresh setup or `add` set it up:

```bash
./hive.sh remove ardentstudio --config installation.json
```

It shows what it will do and asks first; `--yes` applies it unattended. It refuses a product another
installed product needs (`magnus` while `magnus-gateway`, `ardentstudio` or `embermend` is
installed; `cindertrace` while its collector is), a [distributed installation](DISTRIBUTED.md), and on
an installation moved with `migrate-native` a product `add` did not add (Hive does not know what a
migrated product's configuration touches). Then, journaled in `removals/PRODUCT.json` beside the
installation file like `add`:

1. **Backs up** the installation online (archive `pre-remove-PRODUCT-TIMESTAMP-ID`).
2. **Stops and removes the product's containers.** For Magnus with a host agent port it also
   removes the host agent the installer set up, as `uninstall` does: only where the ownership record
   names this installation. Agents on other hosts lose their Magnus; remove them with
   `magnus-agent remove --host TARGET`.
3. **Takes the product out of the other products' configuration** on the console host, the inverse
   of what `add` put there: its browser and machine client policies and secrets in Oathweave, its
   HiveMem service link, Studio's link in Magnus and the gateway, Embermend's grant, the gateway
   settings in `config/magnus.env` (back to `RESOURCE_ENROLLMENT_DASHBOARD_PARTICIPANT=absent`, and
   `magnus:terminal` out of the `hivexui-magnus` policy), its ingress routes, the Magnus agent port
   and its `runtime.json` entry. For Magnus also Cindertrace's
   [inventory](#cindertraces-magnus-inventory) settings (`MAGNUS_INVENTORY_URL`,
   `MAGNUS_INVENTORY_TOKEN`), when they use the bearer Hive generated (settings made by hand stay;
   the bearer file stays too, so adding Magnus again reuses it), and the HiveSkills registry's
   Magnus executor client: its policy and secret in Oathweave and
   `config/hiveskills/skills-executor-client-secret`. This step runs on one host: a Cindertrace or
   HiveSkills on another host keeps these settings, so remove them there by hand. Each file is copied once, before its first change, to
   `config/.removals/PRODUCT/ARCHIVE/` (named by that removal's backup), so every removal keeps the
   files as they were right before it.
4. **Deletes its clients in Oathweave**: the console client Hive created (public, described as
   `HiveXUI AUDIENCE browser client` and with this console's callback, as `console-clients add` and
   fresh setup create it), the machine clients `IAM_MACHINE_CLIENT_SECRETS` manages, and the
   product's permissions in `SUITE_ADMIN`. Any other client of the same ID, such as one a person
   created, and a client a service account uses, is kept and named.
5. **Removes the components from the installation file** (the previous file is kept as
   `removals/PRODUCT.installation-before.json`, and an earlier removal's copy is set aside as
   `.complete-TIMESTAMP`, as `add` does with its own; a `full` or `core` profile that names a removed
   component becomes `custom`; Magnus takes its `console.nativeListeners` entry along, the gateway its
   `bootstrap.magnusGateway`) and applies that as an upgrade to the installed release. The Hive
   Registry drops the product from the installed list.

The product's data, its configuration and secrets, and every backup stay. The pre-remove archive
brings the product back with `hive.sh restore`; `add` refuses to adopt the data left behind.
`--purge` also deletes the product's data (`data/COMPONENT`), configuration (`config/COMPONENT.env`,
`config/COMPONENT/`), generated secrets, keys and certificates, and the copies in
`config/.removals/PRODUCT/` (they hold its secrets too), after the upgrade, and only after
you type the product name (`--yes` never stands in for it); the backups stay. A later `add` then
starts afresh. Sign out of the console and in again afterwards. With an external Magnus, remove
Studio's link or Embermend's grant from that Magnus yourself; `remove` names it.

**Interrupted?** Repeat the same command, with or without `--purge` as before: it continues after
the last completed step and never repeats the first backup.

## Magnus and HiveMem

Magnus's Ardent New Agent and Enable HiveMem give every Ardent agent its own HiveMem identity.
Magnus asks HiveMem for each agent's credential as its own Oathweave service identity, so no
long-lived HiveMem admin token exists. When Magnus, HiveMem and Oathweave are selected and Magnus
runs on the Oathweave host, fresh setup:

- declares the machine client `magnus-hivemem` (audience `hivemem`, tokens on the native issuer)
  with the permissions `hivemem:admin:agents`, `hivemem:workspaces:write` and the scopes Magnus
  grants agents (`hivemem:memories:read|write`, `hivemem:sessions:read|write`), and a generated
  secret in `IAM_MACHINE_CLIENT_POLICIES` and `IAM_MACHINE_CLIENT_SECRETS`;
- links it in HiveMem's `HIVEMEM_OATHWEAVE_SERVICES_JSON` as the principal `magnus-ardent` (an
  ID of its own, apart from any agent) with the same scopes;
- writes `MAGNUS_ARDENT_HIVEMEM_URL`, `MAGNUS_ARDENT_HIVEMEM_TOKEN_URL`,
  `MAGNUS_ARDENT_HIVEMEM_CLIENT_ID`, `MAGNUS_ARDENT_HIVEMEM_CLIENT_SECRET`,
  `MAGNUS_ARDENT_HIVEMEM_WORKSPACE_ID=ardent-agents` and `MAGNUS_ARDENT_HIVEMEM_AGENT_URL` (the
  console's `/memory/` route, which agents on fleet nodes reach) into `config/magnus.env`.

Magnus creates the `ardent-agents` workspace on first use and owns it. The secret stays in the
Oathweave and Magnus environments. When Magnus runs on another host, setup says so and leaves this
out; configure it by hand with the entries above (Magnus's `docs/ARDENT.md` shows them) and a
secret of 64 hex characters. An existing installation is configured the same way: merge the policy,
secret and link into the existing values, add the Magnus entries, and restart Oathweave, HiveMem
and Magnus.

## Magnus and HiveSkills

Magnus's Ardent skill install puts HiveSkills catalog releases onto Ardent profiles. When HiveSkills
is selected, fresh setup writes `MAGNUS_ARDENT_HIVESKILLS_URL` into `config/magnus.env`: the
registry's internal HTTPS address (`https://hiveskills:4030`, or its endpoint in a distributed
installation). Magnus accepts only an HTTPS URL; it trusts the registry's certificate through the
suite authority in `NODE_EXTRA_CA_CERTS`, and sends no credential, because catalog reads are public
within the suite network. Magnus checks every archive against the catalog's SHA-256. Without
HiveSkills the entry is left out and skill install answers `HIVESKILLS_UNCONFIGURED`. On an
existing installation, add the entry by hand and restart Magnus.

## Magnus command reconciliation

An Ardent action whose outcome Magnus could not confirm holds its command until an ADMIN settles it
from the Ardent installations page. Settling an outcome the node agent itself records as unknown
needs `COMMAND_RECONCILIATION_SECRET`: one independent key of at least 32 characters, the same on
the Magnus server and every node agent. Fresh setup generates it into `config/magnus.env`, and
`hive.sh magnus-agent install` copies it into each agent's environment beside the node credentials
(see below). On an existing installation, add a new random value (for example
`openssl rand -hex 32`) to `config/magnus.env`, restart Magnus, and run
`hive.sh magnus-agent install` again for each host, or add the same line to each agent's
`/opt/magnus-agent/.env` and restart `magnus-agent`. Without it, that one decision answers
`RECONCILIATION_UNAVAILABLE`; everything else works.

From a release that pins Magnus 3.0.0 or later, Magnus signs these decisions with its server key
for each node, and the agents verify that signature. Fresh setup then generates no
`COMMAND_RECONCILIATION_SECRET` and the agent install copies none; an existing installation keeps
the one it has (see [Node keys](#node-keys)).

## Magnus host agents

A host joins the fleet by running the Magnus agent, which calls Magnus's agent API. On a fresh
single-host installation Magnus listens only on the suite's private network, so setup offers to
publish that API on its own port:

```text
Port for Magnus host agents, for example 4000 (blank for none): 4000
```

The default is none. The port is published on the console bind address, with the console
certificate, so `tls-refresh` renews it too. The installation file records it as
`"console": {"nativeListeners": [{"port": 4000, "component": "magnus"}]}`, and the plan shows it
as `console.magnusAgentPort`. It is offered on fresh installations only for now; a distributed
Magnus has its own HTTPS endpoint, and adding the port to an existing installation is a follow-up.

The port is not the console. The ingress serves only the routes the agent and its Hermes sync
call (`GET /`, the heartbeat, log ingest, resource-lease, managed cron occurrence and Hermes
registry client routes, and of the node enrollment routes the server key, token enrollment and key
rotation) and answers 404 to everything else, including every operator, browser and system route
and the shared-secret legacy upgrade. Only the agent credentials (`x-log-token`,
`x-hermes-registry-token`, the five `x-magnus-*` headers of a request signed with the node key,
and, for a release that pins a Magnus before 3.0.0, `x-node-token`), `Content-Type` and `Accept`
reach Magnus: no `Authorization`, cookie or `x-api-secret` passes, and `X-Forwarded-For` is the
client's address. The controller installs `deployment/Caddyfile` as it is for a Magnus before
3.0.0; for Magnus 3.0.0 or later, which refuses the shared node secret, it installs the same file
without the line that relays `x-node-token` on this port. Bind the console to an
address that only your hosts can reach, or limit the port with your network's firewall: ports
Docker publishes bypass ufw.

### The node Magnus itself runs on

From Magnus 4.5.0 only a Magnus administrator may reach into the node that Magnus itself runs
on: commands, file reads and writes, schedules, roles, rollouts and the like on that node answer
`403 CONTROL_HOST_ADMIN_ONLY` to an operator, a viewer and a service credential below
administrator. A Magnus installed natively recognises its own host. The suite runs Magnus in a
container, which cannot, so Magnus reads the node from `MAGNUS_CONTROL_HOST_NODES` in
`config/magnus.env`: node ids, names or host names, separated by commas, compared without regard
to case. A name that no node has is ignored, without a warning.

With a release that pins Magnus 4.5.0 or later, the controller writes that setting itself where
Magnus runs on the console host: `./hive.sh magnus-agent install` registers that host's agent
under the console's host name, so the setting is that name. Fresh setup and `add magnus` write it,
and an upgrade adds it to an installation that has no such setting, after the pre-change backup
(`Magnus control host: ... now names NAME in MAGNUS_CONTROL_HOST_NODES`). A value already there,
an empty one included, is yours and is kept; the upgrade says so when it does not name that node.

Set it yourself, as a reviewed configuration change, when the controller cannot know the name:

- Magnus runs on a host other than the console host. Its agent registers under that host's
  Tailscale name (`./hive.sh magnus-agent status --config FILE` prints it as `hostFqdn`).
- The node on the Magnus host was not installed by `hive.sh magnus-agent install`, or carries
  another name. Use the node's id from Magnus, which never changes.

An external Magnus is not the suite's to configure: see its own documentation.

### Installing the agent

For a new Ardent assistant after the host agent is enrolled, see
[Create an Ardent assistant](#create-an-ardent-assistant).

One command installs the agent on the Magnus host, from the release checkout:

```bash
./hive.sh magnus-agent install --config FILE
```

It runs on the host through the same transport as every other `hive.sh` step: locally (asking
for your sudo password, as the agent is a root service), or over SSH with the host's
`sudoPasswordFile`. `--host ID` names another inventory host, and `--host deploy@node-1.example.com`
any fleet host, with `--ssh-config FILE` and `--sudo-password-file FILE` as that host needs. It:

1. checks the host: systemd, port 4100 free for the agent, and Node.js against the agent's
   `^24.22.3 || ^26.13.1`. Without a suitable Node.js it offers to install Node.js 24 from
   NodeSource's signed apt repository, after checking its key fingerprint
   `6F71F525282841EEDAF851B42F59B5F99B1BE0B4`; `--install-node` agrees unattended, and
   without consent it stops and prints the manual steps;
2. downloads exactly the agent version the release pins for its Magnus
   (`components.magnus.agentPackage`) and installs it only if the tarball matches the pinned
   npm integrity. The tarball must include a complete standalone `npm-shrinkwrap.json`, which
   pins every registry dependency and its integrity. The staged install uses `npm ci` with
   lifecycle scripts disabled and an explicit public npm registry, then runs the agent check
   before replacing a package. Older unlocked tarballs are refused; this controller requires a
   new locked Magnus agent artifact in a newly signed suite release;
3. prepares a dedicated non-root `hive-agent` account for native profiles, enables its user
   services at boot, and writes `ARDENT_OWNER_USER` in `/opt/magnus-agent/.env`. An explicitly
   configured owner and other native-runtime settings survive repairs and upgrades. The root-only
   environment also has `CONTROL_API_URL` from the console name and
   the agent port. For a release that pins a Magnus before 3.0.0, the node credentials
   (`NODE_MANAGER_SECRET`, `RESULT_SIGNING_SECRET` and, when Magnus has one,
   `COMMAND_RECONCILIATION_SECRET`) come from the Magnus host's own configuration; for another host
   they stream through the controller on standard input only. They are never printed and never a
   command-line value. They are written also when the agent gets its own node key (step 4):
   fleets with older agents need them. A release that pins Magnus 3.0.0 or later reads and writes
   none of them (see [Node keys](#node-keys));
4. with a Magnus that has per-node credentials, gives a **new** agent its own node key (see
   [Node keys](#node-keys) below);
5. runs the agent's `check`, then its own `install-service`, which sets up the versioned layout
   and unit that Magnus-driven upgrades use, and starts it. When the release pins a signed
   reviewed-extension list, it first verifies the list against the manifest and the publisher
   key, then runs the agent's own `reviewed-extensions install` as root, which verifies it again.
   An agent without that command keeps its built-in list; an agent that refuses the list keeps
   its previous pins and the command fails. `./hive.sh magnus-agent
   reviewed-extensions --config FILE [--host TARGET]` installs only the list on a current agent
   (see [docs/RELEASING.md](../docs/RELEASING.md#the-signed-reviewed-extension-list));
6. waits up to two minutes for Magnus to accept the first heartbeat and reports the node ID;
7. with the web terminal gateway, reads the host's SSH host key fingerprint on the host and
   offers to approve it (`--trust` agrees unattended), so the terminal works at once;
8. prints the node key fingerprint last, to compare with the fingerprint in Magnus's
   notification for the binding.

#### Node keys

**Current releases.** Every suite release from 3.9.0 pins Magnus 3 or later (3.18.0 and later pin
Magnus 4), which accepts node keys only:
a new agent, or an existing agent without a key, is enrolled with a one-time token; an agent with
a key keeps it; no fleet-wide node secret is generated or written. The rest of this section also
describes releases that pin Magnus 2.10.x, for installations still upgrading from them.

Magnus releases with per-node credentials (Magnus's `docs/NODE_CREDENTIALS.md`) give each agent
its own Ed25519 key instead of relying on the fleet-wide `NODE_MANAGER_SECRET` alone. The
installer asks the running Magnus whether it has them: Magnus serves
`GET /api/v1/node-enrollment/server-key` exactly when it does. Without them, nothing below
happens and the install is the same as before. With them, what the install does depends on the
agent host, and the plan shows which case applies before the confirmation:

| The agent host | What the install does |
|---|---|
| Has no agent service yet (a new node, or one reinstalled after `remove`) | Magnus issues a one-time enrollment token on its own host (registering the node first if Magnus has no record of it). The agent's `magnus-agent enroll --token` binds a new key as the agent's service account, at `/opt/magnus-agent/identity/node.key` (0600), before the service first starts |
| Already has a node key | Keeps it; no token is issued. Running the install again never re-enrolls a node |
| Runs an existing agent without a key | Nothing: after the update the agent binds its own key through Magnus's automatic upgrade of existing nodes, and Magnus notifies you with its fingerprint. An agent that reaches Magnus through the suite's host agent port is the exception: that automatic binding is not routed there (Magnus checks the caller's address, and through the port every agent has the ingress address), so it keeps the shared secret until you enroll it with a token as Magnus's node credentials guide describes |

The token takes the same path as the node credentials: from Magnus's API inside its container to
an owner-only temporary file on the controller, to the agent host on standard input, and to the
enroll command on its standard input. It is never a command-line value of any process, never
printed or logged, and the temporary files are removed on every exit, including an interrupt. A
token is valid for 15 minutes and works once; a failed enrollment starts no service, and running
the install again issues a new one. An agent version without per-node credentials cannot use a
token: it keeps the shared secret, and the unused token expires. An agent of 2.10.0 or later reads
the token with `magnus-agent enroll --token-file -` (standard input); for an agent that offers only
`--token`, a small wrapper hands it the token in memory.

**Magnus 3.0.0 or later.** From 3.0.0 Magnus runs in `enforce` mode by default: it accepts node
signatures only, refuses the shared node secret in both directions, and has closed the automatic
upgrade of existing nodes. A release that pins it changes the install like this:

| | A release pinning Magnus 2.10.x | A release pinning Magnus 3.0.0 or later |
|---|---|---|
| Fleet-wide secrets in the agent's `.env` | Written for every agent | None written. An existing agent keeps the lines it has, unchanged: they are never removed |
| A new agent | Enrolled with a token | Enrolled with a token; the token is required, and the install stops before any change when the running Magnus issues none or the agent cannot enroll |
| An existing agent without a key | Left to Magnus's automatic upgrade | Enrolled with a token |
| An agent with a key | Keeps it | Keeps it |
| A fresh Magnus | `NODE_MANAGER_SECRET`, `RESULT_SIGNING_SECRET`, `COMMAND_RECONCILIATION_SECRET` generated | None of the three generated |
| The host agent port | Relays `x-node-token` | Does not relay it |

An existing agent keeps `RESULT_SIGNING_SECRET` because the records it MACed with it before the
upgrade (its command ledger, receipts and decisions) stay readable only with that key. Magnus's
guide describes how to retire it: move its value to `RESULT_SIGNING_PREVIOUS_SECRET` in the
agent's `.env` and restart the agent. Older records keep verifying, new ones use a node-local key,
and the agent can then no longer be downgraded to 2.10.x without losing them, so the installer
leaves that step to you. An upgrade does not change the node secrets in an existing
installation's `config/magnus.env` either; Magnus 3.0.0 still accepts them there and needs them
only under an explicit `NODE_AUTH_MODE=compat` or `warn`. (An upgrade into a release pinning Magnus
4.0.0 removes only the settings Magnus 4 dropped; see
[Magnus 4.0.0](../UPGRADING.md#magnus-400-from-3180).) After the upgrade, `hive.sh post-upgrade` reads
Magnus's fleet summary (`GET /api/v1/node-credentials/summary`) and lists any blockers, or marks
the `magnus-node-keys` setup step done when there are none.

The installer also stages the exact Ardent package pinned by the signed host agent's dependency
lock. It verifies the npm integrity and prepares the package manifest the node agent checks. The
public package files live beside the protected agent directory, readable by the native owner;
credentials stay root-only. In **Magnus > Ardent installations**, choose **Install package**, then
create a profile with **New Agent**, after the enrollment review below. Staging never installs or starts an Ardent runtime. A custom
`ARDENT_STAGED_PACKAGE` remains operator-managed. The native owner record
(`/opt/magnus-agent.native-owner.json`) names the installation that created the account and the
agent directory. Removing the host agent removes its staged packages too, and the account when it
holds no Ardent profiles; an account with profiles stays with its record, so a reinstall of the
same installation recovers the same ownership (see
[what uninstall removes from the Magnus host](README.md#what-uninstall-removes-from-the-magnus-host)).

For full node capabilities on an installer-owned single-host installation, run:

```bash
./hive.sh magnus-agent enroll --config FILE
```

The guided installer offers this after the host agent, whether or not Studio is selected.
For unattended local commands, `--sudo-password-file FILE` accepts an operator-owned, owner-only
file and sends its contents to sudo on standard input. Interactive commands use the sudo prompt.
It prepares the host cron service, temporarily pauses the native owner's running Ardent profile
units, and prints a review of initializer provenance, ownership, retained history, process trees,
and the complete observed scheduler sources. Approval verifies all four live participants
(agent, API, gateway or declared-absent console, and scheduler), then completes node enrollment.
Commands and managed cron become available; a selected gateway provides restricted web terminals.
OS maintenance cron and timers remain outside Magnus and are left unchanged. The managed terminal
runs without sudo, with a read-only host filesystem and private temporary files. The node stops
its entire bounded process group before signing completion; terminal bytes are never recorded.

This also promotes an Ardent-only node created by the installer, preserving profiles and completed
Ardent command history. Unknown or unrelated command effects, foreign user cron, native schedulers,
incomplete source inventories and unsettled owners are held for independent review. The original
profile units resume on success, refusal or a repeated command after interruption; stopped units
are not newly enabled. `--yes` accepts the displayed bounded review unattended. If evidence changes,
review again. Repeating completed enrollment does not drain or restart the agent.

An intentionally limited installation can still use `magnus-agent prepare-ardent --config FILE`.
That empty-node path enables only Ardent actions and leaves full enrollment pending. It is no
longer the guided full-node default. Existing nodes outside installer provenance and distributed
installations use Magnus's independent workflow in
[command resource leases](https://github.com/ChefTaco/magnus/blob/main/docs/COMMAND_RESOURCE_LEASES.md).

Running it again repairs the installation, or upgrades the agent in place to the version a newer
release pins. `./hive.sh magnus-agent status --config FILE` prints one JSON document: the
installed version, the service state, Magnus's last heartbeat (with the node key state, when
Magnus has per-node credentials) and the web terminal approval;
`remove` stops and removes the agent, its staged packages and, unless it holds Ardent profiles,
its native account, each only where the host's ownership record shows this installation created
it; `--delete-agent-profiles` also deletes an account with profiles, after you type the
installation name. With `--trust` it also revokes the approval. Magnus keeps its record of the
node. An agent the record does not prove, such as one other tooling installed, stays and is
listed with the reason.

The agent's listener certificate is the console certificate on the console host, renewed with it:
`console-certificate.sh renew` and its weekly timer restart the agent after a renewal; after a
manual `tls-refresh`, run `sudo systemctl restart magnus-agent`. On any other host, the agent
gets a `tailscale cert` for the host's MagicDNS name and renews it itself.

Magnus calls the agent back on port 4100 of its host name, so that name must resolve from the
Magnus container. See the
[agent README](https://github.com/ChefTaco/magnus/blob/HEAD/packages/agent/README.md) for every
agent setting.

## Sending security events to Cindertrace

A fresh Cindertrace ingests nothing until a collector exists. Each collector signs its events
with its own credential and may send only the sources it is allowed. Create one with `hive.sh`,
from the release checkout:

```bash
./hive.sh cindertrace-collector add edge --sources tailscale --config FILE
```

The credential is generated on the Cindertrace host into
`config/.credentials/cindertrace-collectors/edge` (mode 0600) and is never printed or passed
as an argument. The command turns ingestion on, records the change for later `install`,
`upgrade` and backup runs, and recreates only Cindertrace. `list` shows each collector, its
sources and credential file; `remove ID` revokes one, and removing the last turns ingestion
off. Sources are `unifi_dns`, `unifi_ids`, `netflow`, `wazuh`, `tailscale`, `magnus`,
`magnus_ui`, `hive` and `chattermost`. Collectors survive upgrades: they live in the installation,
not the release.

Collectors send to `https://hive.example.com/api/v1/security-fusion/ingest/events` through the
console origin. Cindertrace's own collector, `node services/security-collector/dist/index.js`
in the Cindertrace image the release pins, reads `CINDERTRACE_API_URL=https://hive.example.com`,
`SECURITY_FUSION_COLLECTOR_ID=edge` and `SECURITY_FUSION_INGEST_SECRET` from that file, plus its
source settings, such as `TAILSCALE_LOCAL_ENABLED=true`; see Cindertrace's
[integrations](https://github.com/ChefTaco/cindertrace/blob/HEAD/docs/INTEGRATIONS.md).

Any client can send a batch the same way. The signature is HMAC-SHA256, keyed with the
credential, over `COLLECTOR_ID.TIMESTAMP.NONCE.BODY`. A test event from the Cindertrace host:

```bash
secret=/opt/hive/config/.credentials/cindertrace-collectors/edge
now=$(date -u +%Y-%m-%dT%H:%M:%S.000Z) id=test-$(date +%s) nonce=$(openssl rand -hex 16)
body=$(jq -cn --arg now "$now" --arg id "$id" '{schemaVersion:"1.0",collectorId:"edge",sentAt:$now,
  events:[{schemaVersion:"1.0",eventId:$id,source:"tailscale",sourceEventId:$id,kind:"device.login",
  observedAt:$now,severity:"medium",confidence:0.9,summary:"Test event",entities:[],attributes:{},evidence:[]}]}')
signature=$(printf '%s' "edge.$now.$nonce.$body" | openssl dgst -sha256 -hmac "$(cat "$secret")" -r | cut -d ' ' -f1)
curl -sS -H 'Content-Type: application/json' -H "x-security-collector-id: edge" \
  -H "x-security-timestamp: $now" -H "x-security-nonce: $nonce" -H "x-security-signature: $signature" \
  --data "$body" https://hive.example.com/api/v1/security-fusion/ingest/events
```

It answers `202` with the stored count, and the event appears under **Cindertrace > Events**.
A batch with a bad signature is refused with `401` and leaves no trace. A batch that is signed
but refused, for example `403` for a source the collector may not send or `400` for an invalid
event, marks the collector's *Cursor health* as `ERROR` under **Cindertrace > Sources**. The
mark records only that last refusal: the collector's next accepted batch sets it back to
`HEALTHY`.

### Events from a separate logging host

When syslog, Loki and a SIEM run on their own logging host, Cindertrace's collector runs inside
the installation, beside Cindertrace, and reads from there; nothing of Cindertrace runs on the
logging host. It is the optional component `cindertrace-collector`: the collector of the pinned
Cindertrace image (`node services/security-collector/dist/index.js`), started, stopped, backed up
and recreated by `install`, `upgrade`, `rollback`, `restore` and `backup` like every other
component. It pulls the network sources from Loki (`unifi_ids`, `unifi_dns` and `netflow` from the
firewall's syslog and flow streams, and UI audit such as `magnus_ui`) over HTTPS with a dedicated read
credential, optionally ChatterMost's security export, and sends signed batches to Cindertrace's
API inside the installation. Tools that push their own signed batches, such as a Wazuh forwarder
or Magnus's security export, each get their own collector credential instead (step 5).

1. **The logging host.** An HTTPS read endpoint for Loki with a dedicated token for this
   collector, reachable from the Cindertrace host: allow that host's address in the logging host's
   firewall.
2. **The source settings**, on the Cindertrace host, in an owner-only file beside the collector's
   credential, `config/.credentials/cindertrace-collectors/ID.sources.env` (here ID `logs`):

   ```text
   LOKI_URL=https://logs.example.com:3443
   LOKI_QUERY='{syslog_hostname="FIREWALL"}'
   LOKI_READ_TOKEN=THE_READ_TOKEN
   UI_SECURITY_SOURCES_JSON={"magnus_ui":["{job=\"magnus\"}"]}
   ```

   It holds source settings only: `LOKI_URL`, `LOKI_QUERY`, `LOKI_LIMIT`, `LOKI_READ_TOKEN`,
   `UI_SECURITY_SOURCES_JSON`, `CHATTERMOST_SECURITY_EXPORT_URL` and `_TOKEN`,
   `TAILSCALE_SECURITY_TOKEN` and `TAILSCALE_TAILNET`, `SECURITY_FUSION_MAX_RESPONSE_BYTES`, and,
   from Cindertrace 0.8.1 (suite 3.12.2), `SECURITY_FUSION_QUIET_AFTER_HOURS` and
   `SECURITY_FUSION_QUIET_SOURCES`. URLs are HTTPS without credentials; Loki needs `LOKI_QUERY`,
   which must select the firewall's streams explicitly, and a read token of at least 40 characters.
   The quiet-source signal marks a watched source `degraded` under **Cindertrace > Sources** when its
   polls succeed but it has had no event for `SECURITY_FUSION_QUIET_AFTER_HOURS` hours (default 6,
   `0` turns it off, at most 720); `SECURITY_FUSION_QUIET_SOURCES` is a comma-separated list of
   sources (default `netflow`). Write it without echoing the
   token, for example with an editor run through `sudo`, and keep it mode 0600.
3. **The collector's credential and environment**, from the release checkout:

   ```bash
   ./hive.sh cindertrace-collector add logs --sources unifi_ids,unifi_dns,netflow,magnus_ui --run --config FILE
   ```

   It creates the credential as for any collector, and with `--run` writes the component's
   environment, `config/cindertrace-collector.env` (owner-only): the generated settings
   (`CINDERTRACE_API_URL=https://cindertrace:4101`, `SECURITY_FUSION_COLLECTOR_ID`,
   `SECURITY_FUSION_STATE_DIR=/data`, the suite authority in `NODE_EXTRA_CA_CERTS`, UDP and local
   Tailscale off), the collector's credential, and the source settings, which may not override
   them. `config/cindertrace-collector/authority.pem` lets it verify Cindertrace. One collector runs
   per installation; the one that runs cannot be removed. No secret is printed or passed as an
   argument.
4. **Start it**, once:

   ```bash
   ./hive.sh add cindertrace-collector --config FILE
   ```

   This is [`hive.sh add`](#adding-a-product-to-an-existing-installation): an online backup, the
   component in the installation file, and an upgrade to the installed release that starts it
   (its state is `data/cindertrace-collector`). Later changes to the source settings: edit the file
   and repeat step 3, which recreates only the collector. Its sources report under
   **Cindertrace > Sources**, and its checkpoints are stored by the API and in its state, so it
   resumes where it stopped.
5. **Each pushing tool**: `./hive.sh cindertrace-collector add ID --sources wazuh` (or `magnus`),
   then point the tool at the console origin with that ID and the credential file's contents, as
   above.

**UniFi Network 11 and later.** UniFi Network 11 no longer logs firewall hits as syslog lines, so a
query that selects only the gateway's syslog stream leaves `netflow` and `unifi_dns` silent. Export
NetFlow/IPFIX from the gateway to a flow collector on the logging host instead, for example GoFlow2
writing JSON lines (`-format json`) that the log shipper sends to Loki with an `exporter` label, and
give the gateway's syslog stream the same label. Cindertrace 0.8.1 and later turn each flow into a
`netflow` event (and `unifi_dns` activity for port 53), with counts scaled by the sampling rate,
and also read UniFi's CEF lines (Activity Logging to a SIEM server) from Loki. Set `LOKI_QUERY` to a
selector that matches both streams, for example:

```text
LOKI_QUERY='{exporter="gateway"}'
```

Then repeat step 3. A firewall that exports nothing for six hours shows `netflow` as `degraded`,
the quiet-source signal described in step 2.

Rehearsals on restored copies never start the collector, so a rehearsal does not read the logging
host. The collector cannot read the host's Tailscale daemon; for `tailscale`, give it
`TAILSCALE_SECURITY_TOKEN` and `TAILSCALE_TAILNET` (API polling). The collector reads its
credential and tokens from its environment; the environment file is owner-only and lives in the
installation's configuration, like every product's.

### Cindertrace's Magnus inventory

Cindertrace reads Magnus's node inventory (`GET /api/v1/security-integration/inventory`) to list
fleet nodes as targets and to join cases by a node's ID, name, host name and address: a Wazuh
alert on the host name, an Embermend finding on the node ID and an IDS alert on the address then
share one case. From 3.17.0, install and upgrade configure it wherever the suite runs
Cindertrace and Magnus:

- a bearer of 64 hex characters is generated once on Cindertrace's host
  (`config/.credentials/cindertrace-magnus-inventory`, owner-only) and never printed or rotated;
- Cindertrace gets `MAGNUS_INVENTORY_URL` (Magnus's inventory route on its internal endpoint, or
  its distributed HTTPS endpoint) and `MAGNUS_INVENTORY_TOKEN` in `config/cindertrace.env`;
- Magnus gets only its SHA-256, `SECURITY_INVENTORY_TOKEN_SHA256`, in `config/magnus.env`.

Upgrading an existing installation adds them, and the upgrade recreates both services. Every
Cindertrace and Magnus release reads these settings. A bearer configured by hand is kept: when
Cindertrace already has `MAGNUS_INVENTORY_TOKEN`, or Magnus already accepts another
`SECURITY_INVENTORY_TOKEN_SHA256`, nothing is changed and a note says so. Placements Hive cannot
reach (Magnus on another host without an HTTPS endpoint, or an environment file outside the
installation directory) are left out with a note. Cindertrace's API reports the inventory sync
under its status (`unconfigured`, `healthy`, `degraded`, `error`).

With an [external Magnus](#external-magnus), Cindertrace is given the external Magnus's inventory
route, and the digest is added to `config/.initializer/external-magnus.env` on the identity host;
the command says when it changed. Add `SECURITY_INVENTORY_TOKEN_SHA256` from there to that
Magnus's environment and restart it (step 4 below); until then the sync reports an error.

### Cindertrace and an external Magnus

With an [external Magnus](#external-magnus), setup does not connect Cindertrace and Magnus beyond
[the inventory](#cindertraces-magnus-inventory); set these entries by hand. Cindertrace reads
Magnus's node inventory, Magnus reads Cindertrace's case
summary and links to its pages, and Magnus exports its observations as a collector. The examples
use `/opt/hive` as the installation directory, `https://console.example.com` as the console origin
and `https://magnus.example.com:4000` as the external Magnus.

1. **Two tokens**, each of 64 hex characters (`openssl rand -hex 32`), and their SHA-256 digests
   (`printf '%s' "$token" | sha256sum | cut -d ' ' -f1`): one for the inventory and one for the
   summary. Each side holds one token and the other side holds only its digest. From the next
   release install and upgrade set up the inventory token and its digest for you (see
   [the inventory](#cindertraces-magnus-inventory)); skip the inventory lines below then.
2. **Cindertrace** (`config/cindertrace.env` on the Cindertrace host, owner-only):

   ```text
   MAGNUS_INVENTORY_URL=https://magnus.example.com:4000/api/v1/security-integration/inventory
   MAGNUS_INVENTORY_TOKEN=INVENTORY_TOKEN
   SECURITY_SUMMARY_TOKEN_SHA256=SUMMARY_TOKEN_DIGEST
   ```

   `MAGNUS_INVENTORY_URL` is the full HTTPS URL of Magnus's inventory route; Cindertrace refuses to
   start with an inventory URL that is not HTTPS or has no token. Cindertrace pulls the inventory
   with that token as a bearer (every node's agent URL in it must be HTTPS), and answers `/api/v1/security-fusion/summary` only to a bearer
   whose digest is `SECURITY_SUMMARY_TOKEN_SHA256`. Record the edit (the initialization receipt, as
   in step 9 of [Adding an external Magnus](#adding-an-external-magnus-and-studio-to-an-existing-installation),
   with `cindertrace.env`), then recreate only Cindertrace:

   ```bash
   sudo docker compose -f /opt/hive/compose.json up -d --no-deps --force-recreate cindertrace
   ```

3. **The exporting collector.** Magnus signs its observation batches as the collector
   `magnus-control-api`, so create the credential under that ID:

   ```bash
   ./hive.sh cindertrace-collector add magnus-control-api --sources magnus --config FILE
   ```

4. **The external Magnus** (its server environment):

   ```text
   SECURITY_FUSION_MODE=remote
   SECURITY_FUSION_API_URL=https://console.example.com
   MAGNUS_SECURITY_CONSOLE_URL=https://console.example.com
   SECURITY_INVENTORY_TOKEN_SHA256=INVENTORY_TOKEN_DIGEST
   SECURITY_SUMMARY_TOKEN=SUMMARY_TOKEN
   SECURITY_EXPORT_ENABLED=true
   SECURITY_EXPORT_SECRET=COLLECTOR_CREDENTIAL
   ```

   Both URLs are the console origin with no path: Magnus appends `/api/v1/security-fusion/...` for
   the summary and the export, which the ingress routes to Cindertrace, and `/security-fusion/...`
   for links to Cindertrace's pages. `COLLECTOR_CREDENTIAL` is the contents of
   `config/.credentials/cindertrace-collectors/magnus-control-api`. Magnus must reach the console
   and trust its certificate, as for Oathweave. Restart that Magnus.

Magnus's fleet nodes then appear as Cindertrace targets, and its `magnus` events under
**Cindertrace > Events**. A rehearsal on a restored copy does not read the inventory.

### Suite audit collection

Cindertrace's collector can pull the suite audit export (HiveAuditRecord v1) of HiveMem,
HiveSkills, Ardent Project Studio and Embermend, under the sources of the same names. When an
installation includes Cindertrace and one or more of these products, `install` and every
`upgrade` configure it, before the pre-change backup:

| Where | What |
|---|---|
| Oathweave host, `config/.credentials/cindertrace-audit-PRODUCT` | One generated client secret per product (mode 0600), created once and never rotated by a later run |
| `config/oathweave.env` | `IAM_MACHINE_CLIENT_POLICIES` and `IAM_MACHINE_CLIENT_SECRETS` gain the machine client `cindertrace-audit-PRODUCT`: audience `PRODUCT`, only `PRODUCT:audit:read`, 300-second tokens on Oathweave's native issuer. An Oathweave client has one audience, so each product has its own |
| `config/hivemem.env` | `HIVEMEM_OATHWEAVE_SERVICES_JSON` links that client on the native issuer with only the `audit:read` scope |
| `config/hiveskills.env`, `config/ardentstudio.env` | `OATHWEAVE_NATIVE_ISSUERS` gains Oathweave's native issuer (its `JWT_ISSUER`) |
| `config/embermend.env`, `config/embermend-worker.env` | `OATHWEAVE_NATIVE_ISSUERS`, and an `EMBERMEND_IDENTITY_GRANTS` integration grant for the client with only `audit:read` in this installation |
| `config/cindertrace/audit-clients/` | A read-only copy of each client secret for the collector, as `/config/audit-clients/cindertrace-audit-PRODUCT` |
| `config/.credentials/cindertrace-collectors/suite-audit` | The collector credential `suite-audit`, allowed exactly the collected sources, kept with the collectors `cindertrace-collector` manages |
| `config/cindertrace.env` | `SECURITY_COLLECTOR_AUDIT_SOURCES_JSON` (each product's internal HTTPS export URL, audience, scope, client and secret file), `SECURITY_COLLECTOR_AUDIT_OATHWEAVE_URL`, `CINDERTRACE_API_URL`, `SECURITY_FUSION_COLLECTOR_ID=suite-audit`, and the collector registry with ingestion on |

Product URLs are the internal endpoints the release catalog names, such as
`https://hivemem:18790/v1/audit/export`, or a product's HTTPS endpoint in a
[distributed installation](DISTRIBUTED.md). Existing settings, links, grants, clients and
collectors are kept, a repeated run changes nothing, and no secret is printed. A product is
configured only when the release pins a version that serves the export, and nothing is
configured until it pins a Cindertrace whose collector reads it.

Limits:

- The client secrets stay on the Oathweave host, so Cindertrace must run there. Otherwise the
  run prints a note and configures nothing.
- The collector reads only HTTPS exports. Ardent Project Studio and Embermend serve plain HTTP on
  the console host's private network, so the run prints a note and skips them; their audit
  reaches Cindertrace once they serve HTTPS inside the installation.
- A product on another host is reached only on its distributed HTTPS endpoint.
- The suite does not run this audit collector yet (the `cindertrace-collector` component reads
  external sources only; see [Events from a separate logging host](#events-from-a-separate-logging-host)).
  Start it from the Cindertrace service on the
  Cindertrace host, which gives it these settings and the collector credential through the
  environment rather than an argument:

  ```bash
  SECURITY_FUSION_INGEST_SECRET=$(cat /opt/hive/config/.credentials/cindertrace-collectors/suite-audit) \
    docker compose -f /opt/hive/compose.json run -d --no-deps --name hive-audit-collector \
    -e SECURITY_FUSION_INGEST_SECRET cindertrace node services/security-collector/dist/index.js
  ```

  `hive.sh` does not manage this container: remove it (`docker rm -f hive-audit-collector`)
  before an upgrade, rollback, restore or stopped backup, and start it again afterwards, so it
  runs the Cindertrace image the release pins. Its checkpoints are stored by the Cindertrace
  API, so it resumes where it stopped.
- `cindertrace-collector remove suite-audit` revokes the credential until the next install or
  upgrade adds it again. A product removed from the installation keeps its Oathweave client
  until you remove it from `config/oathweave.env`.

## Developer rehearsal

`npm run test:suite:full -- --output NEW_PRIVATE_DIRECTORY --template-release
REVIEWED_CORE_FIXTURE_MANIFEST` exercises actual candidate images and two strictly
pinned SSH inventories on one physical developer host. Optional `--browser-review`
pauses before revocation and backups, creates a protected disposable browser
credential file, and waits for a protected `browser-completion.json` containing
`{"result":"passed"}`. Keep credentials and evidence outside Git.
Add `--release-live-networks` on a host short of Docker address pools: a rehearsal needs a
second set of private networks, so this takes the disposable stack down first.
Add `--magnus-gateway` to opt the fixture in to the web terminal and prove it end to end: a real
Oathweave token through the ingress to the real gateway and a disposable sshd node. It waits out the
five-minute verification window. Without the flag the run proves that the terminal is off.

A passing disposable run is not production cutover approval, physical multi-host
certification, ARM64 certification, or proof that every existing installation's
account recovery and data migration gates have passed. Preserve each independent
installation's state and rehearse its own backups before a separately approved
maintenance window.

The developer full-suite driver also makes a second, separate disposable copy of
each isolated restore for coordinated authentication checks. After its browser
review completes, it stops the original fixture writers before reusing the exact
console origin. The original restored configuration and data remain separately
fingerprinted. Application peers share one internal-only transport bridge across
the two inventory projects; datastore networks stay private. Original issuers,
signing keys, account IDs, passwords and client registrations are retained.
Transport overrides verify the preserved CA and certificate hostname. The derived
ingress permits reads and authentication only. ChatterMost additionally uses its
explicit volatile-authentication rehearsal mode and a read-only PostgreSQL source.

This proof exercises six resource audiences, native chat sign-in, retained post
and attachment reads, authenticated WebSocket ping, wrong-audience rejection and
online revocation while tokens are still live. It verifies unchanged durable chat
records and unchanged original restore bytes. It uses synthetic accounts from the
fresh fixture; it does not satisfy an existing installation's account-recovery or
current-password gate. Both inventory projects run on one physical development
host and do not constitute separate-machine transport certification. The driver
never selects production installations or activates restored state.

Add `--interactive` to the developer driver for a real terminal wizard and Apply
confirmation followed by the actual full installation. This path records its
protected transcript and repeats the generated configuration unattended. It uses
`control` and `identity` inventory IDs and a fixture-only SSH/SFTP client
configuration; it never edits the operator's SSH files. The unattended path
separately injects migration and host-activation interruptions before resuming.
For authenticated peer restores, a loopback-only raw TCP relay forwards TLS bytes
to the isolated ingress. It does not terminate TLS or add credentials; backend
containers retain internal-only networks and certificate verification.

## Create an Ardent assistant

From suite 3.10.0, run:

```bash
./hive.sh ardent setup
```

This uses the installation's enrolled Magnus host agent. The guided local installer also offers
it after full-node enrollment when HiveMem and Oathweave are selected. It installs only the Ardent
package already staged and verified by the signed host agent, then asks for your OpenAI-compatible
model API base URL (including `/v1`) and the model name it advertises. The model runs on that
external endpoint; Hive does not install a model server. This path supports endpoints without an
API key. Credentials in URLs and separate model API keys are refused.

The new profile is named `assistant`, with a general-purpose identity, the default skills and a
separate Magnus-managed HiveMem identity. Magnus creates and starts it through **New Agent**,
retains each step's receipt, and verifies readiness. Hive waits for completion and makes a real
model request before reporting success. The profile belongs to the host agent's dedicated
non-root native owner and appears in Magnus → Ardent and Studio. Dynamic Magnus profiles are
included in native suite backups; do not add them a second time to installation.json `agents`.

For an additional new profile, supply `--profile NAME`. Unattended setup needs all model settings
and consent:

```bash
./hive.sh ardent setup --profile assistant --model-url https://models.example.com/v1 --model example-model --yes
./hive.sh ardent status --profile assistant
./hive.sh ardent check --profile assistant
```

Use `--config FILE` when this controller manages several installations. The current flow selects
Magnus on the console host, with HiveMem and Oathweave configured. It never grants enrollment
capabilities itself: use the host-agent enrollment workflow first. Before it asks for anything or
sends a request, setup reads Magnus's enrollment and admission records for the node (`GET
/api/v1/resource-leases/enrollment/NODE/ardent-scope` and `/admission/NODE`) and stops, with
nothing sent and no receipt written, unless the node's Ardent scope is active, the node is
enrolled (or draining for enrollment, as after `magnus-agent prepare-ardent`) and its admission is
open: Magnus refuses the package installation and **New Agent** on any other node. Run
`./hive.sh magnus-agent enroll` first, or wait for the maintenance that closed admission.
`ardent status` shows the same reading as `inventory.enrollment`.

An existing profile without this controller's setup receipt is preserved and refused; choose a
new name or manage it in Magnus. Repeating completed setup reads its receipt and does not recreate
or reconfigure the profile. Interrupted deployments with an operation ID follow that same operation.
A failed operation needs review, then explicit `./hive.sh ardent resume OPERATION_ID --profile NAME`;
Magnus skips steps it already completed and refuses unresolved command owners. A request interrupted
before its operation ID was retained remains held for independent review. Do not delete its
protected `ardent-setup/NAME.json` beside the owning installation file to force another creation.

Setup that stopped before the profile was requested does not hold the profile name:

- **Refused package installation.** When setup does not send the package installation (the node
  became unenrolled, its admission closed or it holds an unsettled command), or Magnus refuses it
  and afterwards the node holds no command and no installed package, the receipt records
  `phase: "install-refused"` with the reason in `refusal` (`ardent status` shows it). Nothing was
  installed or created. Resolve the reason and run `./hive.sh ardent setup --profile NAME` again:
  it starts over, with the retained model settings unless you give new ones.
- **Package installation without a result** (`phase: "installing"`). A lost reply may hide work
  that is still running, so setup does not repeat it by itself. Releases up to 3.15.2 also left
  this phase when Magnus refused the installation, as on a node that was not enrolled. Once
  Magnus holds no command on the node (setup checks; Magnus > Ardent > Installations lists command
  owners) and the profile does not exist, review the installation and run
  `./hive.sh ardent setup --profile NAME --retry-install`. It installs the same verified package
  again (or skips it when the package is now installed) and continues. It applies only to this
  phase; a receipt at `creating` or later stays held.
The `check` command performs a new real inference probe; it does not resume or replay a failed task.

### Lucent (optional)

Lucent is an optional Ardent extension that lets an agent observe and test its own behaviour:
it records the agent's forecasts about its work and the outcomes, runs studies that compare the
agent's baseline with strategies, and keeps a self-model of beliefs that only scored evidence
moves. It never changes the agent's tools, grants or approvals. The Magnus host agent stages the
reviewed Lucent release with Ardent (3.20.2: Lucent 0.2.2 with Ardent 3.8.3) and verifies its
archive and installed files.

`ardent setup` creates its `assistant` without Lucent. Lucent is chosen when an agent is created:

1. In HiveXUI, open **Magnus > Ardent**, choose **New Agent** and pick the node and profile ID.
2. On the **Model** step, give the model (an Emberpath alias, or a llama.cpp or other
   OpenAI-compatible server by URL and model name) and select **Enable Lucent** under
   **Cognition**. Deploy.
3. The agent starts with Lucent **off**: it records nothing until you choose a mode. Open the agent
   in Studio (**Open in Studio**) and its **Cognitive Lab** tab, then choose **Observe** (forecasts
   and outcomes only), **Advise** or **Automatic within policy**. Changing the mode, running
   studies and reviewing strategies need a Magnus ADMIN.
4. Run **Calibration** first: it picks a task difficulty the model does not ace. Then run an
   **evidence-selection study**. Both run as ordinary tasks on the agent and make extra model
   calls.

With a reasoning model served by llama.cpp, set `thinking: false` under `providers.llamacpp` in
the profile YAML (the profile's **Configuration** tab in Magnus > Ardent; Ardent 3.8.2 or later),
save the revision and restart the profile (Magnus > Ardent > Installations > Restart). Study calls
then take seconds instead of most of a minute each.

Strategies the agent writes for itself pass a safety screen before any experiment uses them; a
strategy judged dangerous or uncertain, or one that could not be screened, waits in the Cognitive
Lab's safety review queue for an operator. New Agent configures no screen model, so until you add
one every such strategy shows **Screen: unavailable** and waits for review. To screen them
automatically, name a model in the profile YAML, preferably a different one from the agent's
(an OpenAI-compatible server; `api_key_env` is optional):

```yaml
plugins_config:
  lucent:
    screen: { base_url: 'https://screen.example.com/v1', model: screen-model }
``` Approving one only lets that exact strategy enter
experiments: a policy changes only when a study passes its gate. Native backups of a profile with
Lucent 0.2 need Ardent 3.8.3 or later (suite 3.20.2).

### Agent dependencies

`./hive.sh doctor` and `./hive.sh ardent status` list the agent dependencies Magnus resolved for
Ardent (`GET /api/v1/ardent/dependencies`, Magnus 3.3.0 and later), such as HiveMem, HiveSkills
and Emberpath. Each line names the dependency, its status (`usable`, `missing`, `unsupported` or
`awaiting_configuration`), its source (`override` for an explicit Magnus setting, `registry` for
one Magnus found through the Hive Registry's [service capabilities](../docs/hive-registry-api.md#service-capabilities),
or `none`) and, when it is not usable, why:

```text
Agent dependencies:
  hivemem: usable (source: registry)
  emberpath: unsupported (source: registry) - Emberpath 2.5.4 lacks emberpath.execution-trace.v1
```

`doctor` reads a suite-managed Magnus on its host and an external Magnus through Ardent Project
Studio's service identity, once the installation is in sync. A Magnus before 3.3.0 prints
`Magnus is too old to report agent dependencies (needs 3.3.0)`. A Magnus that does not answer is a
warning; neither fails `doctor`. `ardent status` prints the section after its JSON, on standard
error, and adds the report to the JSON as `dependencies` (`null` when Magnus did not answer). A
resolved dependency is only available: HiveMem enrollment, skill installation and channel
enablement still need their own steps and credentials.

The suite configures HiveMem, HiveSkills and (from 3.14.1) Emberpath for a suite-managed Magnus
explicitly, so they report `source: override`; Emberpath's address is
`MAGNUS_ARDENT_EMBERPATH_URL=<console origin>/v1`, the model route agents reach from their own
hosts. Magnus checks that address from inside its own container, so a console that listens only on
the host's loopback (`console.bindAddress` `127.0.0.1`, for example behind another proxy, or the
release round trip's `*.localhost` console) shows `emberpath: missing ... does not answer
(ECONNREFUSED)` although agents on other hosts reach Emberpath through the public origin. A
console bound to an address the containers can reach shows `usable`. Agents send an Emberpath
client key with their requests; `/v1` answers 401 without one. An installation set up before 3.14.1 keeps its Magnus environment and adds that line by hand
(`UPGRADING.md`, "Suite 3.14.1"). The suite does not set Magnus's Registry discovery
(`MAGNUS_HIVE_REGISTRY_URL` and `MAGNUS_HIVE_REGISTRY_TOKEN_FILE`): the Registry's internal
endpoints are private-network addresses that agents on fleet hosts cannot reach.
