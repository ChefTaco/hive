# Deployment reference

> **New installation?** Start with [Install Hive on one host](QUICKSTART.md): prerequisites,
> console certificate, setup answers, first sign-in, backups and upgrades, step by step. This page
> is the reference for what the controller assembles.

The shell controller assembles ingress and the static UI (HiveXUI) in the console
host's Compose project. The signed manifest identifies their `ingress` and
`static-ui` service kinds; installation JSON supplies the console host, explicit
bind address/port and public runtime file. See `examples/installation.schema.json`
and `examples/installation.json`. `console.compose.json` remains a standalone
reference fragment. The local `candidate` image checks below change no installation.

## Published releases

Each suite release is a tag `vX.Y.Z` (2.0.0 and later) whose tree holds the signed manifest
`releases/X.Y.Z.json`, its detached Ed25519 signature `releases/X.Y.Z.json.sig` and the publisher
key `trust/publisher.pub`; the same three files are attached to its
[GitHub release](https://github.com/HiveMagnus/Hive/releases). The manifest pins every product,
datastore and initialization image by multi-architecture digest (linux/amd64 and linux/arm64),
lists the `core` and `full` profiles, the mandatory Hive Registry and the optional
`magnus-gateway`, Ardent Project Studio and [Embermend](EMBERMEND.md), and pins the controller source with `controllerSHA256`, so install it from a
checkout of the same tag. The launcher downloads that checkout for you:

```bash
git clone https://github.com/HiveMagnus/Hive.git hive && cd hive
./hive.sh --release latest
```

Replace `latest` with an exact version, such as `3.25.2`, to select it explicitly. The launcher
resolves `latest` for `install`/`init`, `plan`, `upgrade` and `admin-access`, and reports the exact
version before starting setup. It retains matching tagged controllers under
`${XDG_DATA_HOME:-$HOME/.local/share}/hive/releases/`, verifies their clean Git checkout and signed
manifest against the original publisher key, and checks the signed source digest before executing
the controller. The selected controller also enforces its normal release checks.
Do not remove a retained checkout used by a certificate renewal timer. API failures never fall
back to an older release. Custom `--manifest`, `--signature` and `--trust-key` inputs require an
exact version and keep the existing local-controller behavior.

The signed services run as UID/GID 1000 (HiveXUI as 101), so run fresh setup as that account or as
a host administrator. `scripts/install-prerequisites.sh` installs what the controller and hosts need, and
`scripts/console-certificate.sh` gets, checks and renews the console certificate. To install from separately downloaded files, pass `--manifest`, `--signature`
and `--trust-key`; check the key's fingerprint against the one in the release notes first.
[docs/RELEASING.md](../docs/RELEASING.md) describes how a release is built, signed and verified.

### Suite images and their provenance

The Hive Registry, the ingress and the datastores are built from this repository by the
*Suite release* workflow from `deployment/images.json`, which names each image's exact version,
Dockerfile and upstream base digest. Every image is published for linux/amd64 and linux/arm64
with an SBOM, maximum provenance and a GitHub build attestation
(`gh attestation verify oci://ghcr.io/cheftaco/IMAGE@DIGEST --owner ChefTaco`). An image tag is
never rebuilt; a change takes a new version.

| Image | Built from | Changes from upstream |
|---|---|---|
| `hive-registry` | `services/hive-registry/Dockerfile`, built with Node 26.13.1 and run on the shared hardened Node 26.13.1 image | Only runtime dependencies and compiled registry artifacts; no npm, yarn or apt |
| `hive-node-runtime` 26.13.1-3 | `deployment/runtime/node.Dockerfile` | Digest-pinned official Node security binary on the hardened glibc base, with native-addon libraries and package metadata; verified TLS/HTTP2 and embedded SQLite on both architectures |
| `hive-ingress` 2.0.9 | `deployment/ingress.Dockerfile` | Caddy 2.11.9 compiled from its module with Go 1.27.4, `golang.org/x/net` v0.62.0, go-jose v4.1.9 and `go.opentelemetry.io/otel/sdk/log` 1.47.0 (`deployment/caddy/go.mod` and `go.sum`), on the official Caddy 2.11.9 Alpine image with curl removed and Alpine packages upgraded |
| `hive-postgres` 17.12-2, 18.7-2 | `deployment/datastores/postgres.Dockerfile` | gosu and apt removed. The suite runs PostgreSQL as its non-root service owner, so the entrypoint never reaches its root-only gosu step; initdb and data checksums are unchanged |
| `hive-redis` 8.2.10-1 | `deployment/datastores/redis.Dockerfile` | pending Debian security updates applied, apt removed |
| `hive-qdrant` 1.18.3-2 | `deployment/datastores/qdrant.Dockerfile` | pending Debian security updates applied, apt and the unused web dashboard (`/qdrant/static`) removed; the Qdrant binary and its storage format are upstream's |

To rebuild one locally, pass the base digest from `deployment/images.json`, for example
`docker build -f deployment/datastores/postgres.Dockerfile --build-arg
POSTGRES_IMAGE=postgres:17.12-trixie@sha256:... deployment/datastores`. Images that apply
pending distribution updates are pinned by the digest that was published, not reproduced
byte for byte.

Qdrant stays on 1.18.x so existing storage opens unchanged. A copy of 1.18.1-written production
storage opened with `hive-qdrant` 1.18.3-2 returned the same collections, point counts and exact
vector query results as upstream 1.18.1.

`scripts/release/scan-suite-images.sh releases/X.Y.Z.json` is the release gate: every pinned
image, on both architectures, has no CRITICAL or HIGH finding with a fix available. Accepted
exceptions are kept per image in `deployment/trivy/`, each scoped to one advisory and package:

- `hive-qdrant`: GHSA-36hh-v3qg-5jq4 (pyo3) and GHSA-4w2j-m93h-cj5j (quinn-proto) appear in
  Qdrant's bundled SBOM `/qdrant/qdrant.spdx.json`, which lists the whole Cargo workspace. Neither
  crate is linked into the binary: none of the 218 crate source paths embedded in the 1.18.3 binary
  is pyo3 or quinn-proto. The SBOM is kept unmodified.

The ingress source no longer needs a go-jose v3 exception. Smallstep crypto 0.92.0 uses go-jose
v4.1.9; its certificates consumer needs the compatibility changes merged in upstream
[Smallstep certificates #2848](https://github.com/smallstep/certificates/pull/2848). Until those
changes are tagged, `go.mod` pins the merged commit as
`v0.30.3-0.20261105213751-6d5a251fbe01` with checksums in `go.sum`. Replace it with a compatible
tagged release after build and ingress protocol verification. The PKI dependency remains part
of Caddy's standard modules; the suite still uses static certificates and does not enable it.
The `golang.org/x/crypto` pin also includes upstream commit `2f1f834330b2`, removing the obsolete
OpenPGP package identified by [GO-2026-5932](https://pkg.go.dev/vuln/GO-2026-5932); replace this
pseudo-version with a compatible tagged fix once available.
Previously published images retain their original dependencies and exceptions until rebuilt
and released; editing these source pins does not patch an installation.

Findings with no fix available upstream are listed in each release's notes.

Caddy and the static HiveXUI service run separately as non-root users, with read-only
root filesystems and no host control credentials. Prepare the protected ingress
environment and an owner-readable `/config` directory containing the Caddyfile,
`console.crt`, `console.key`, and `backend-ca.pem`. Prepare an empty ingress state
directory owned by UID/GID 1000. Runtime secrets and certificates remain outside Git.
Only Caddy receives the ingress private key. HiveXUI receives public runtime JSON.
HiveXUI cannot receive an environment file or backend configuration directory.
The renderer provides its writable nginx tmpfs directories and publishes only
ingress. Host preflight checks runtime configuration, disk capacity, SSH trust,
permissions, architecture, the listener, certificate hostname/expiry and matching
private key before deployment state is created. `ss` (iproute2), `df` and coreutils
are required on console hosts. Configure private backend/datastore network
memberships in the signed release; datastore ports remain unpublished.

Set `HIVE_CONSOLE_HOST` and each selected product's `*_ENDPOINT` and `*_TLS_NAME`.
Set `EMBERPATH_API_ENDPOINT` and `EMBERPATH_API_TLS_NAME` separately for the
native model API listener; `EMBERPATH_ENDPOINT` targets its browser administration
listener. An endpoint contains only HTTPS scheme, host and optional port. A TLS name matches
the upstream certificate. The CA bundle contains the exact approved roots. No
transport disables certificate verification. Unconfigured products fail closed.
Compose names can be used only for services on this host and a shared bridge;
remote placements need explicit verified HTTPS endpoints. Static HiveXUI is local
to ingress. Do not expose datastore ports.
Set `ARDENTSTUDIO_ENDPOINT=http://ardentstudio:8097` only when Ardent Project Studio is installed on
this host; without it `/api/ardentstudio/*` answers 404.
For an [external Magnus](FULL.md#external-magnus), set `MAGNUS_ENDPOINT` and `MAGNUS_TLS_NAME` to
its URL and host name and `MAGNUS_TRUST_FILE=/etc/ssl/certs/ca-certificates.crt`: the Magnus routes
then verify it against the image's system trust store instead of `backend-ca.pem`. Leave
`MAGNUS_TRUST_FILE` unset for a Magnus inside the installation.

Browser prefixes are `/api/emberpath`, `/api/oathweave`, `/api/hivemem`,
`/api/hiveskills`, `/api/cindertrace`, `/api/chattermost`, and `/api/magnus`.
The read-only [Hive Registry](#hive-registry) adds `/api/registry`.
Configure the same prefixes in HiveXUI runtime JSON. The first three rewrite to `/api`, `/api/v1`,
and `/v1` respectively; Skills receives its native paths, Cindertrace `/api/v1`,
and chat its native `/api/v4` paths. Magnus is the exception to prefix mapping:
only an explicit list of browser-facing routes rewrites to `/api/v1`, and everything
else answers 404 (see [FULL.md](FULL.md)). `/api/magnus/terminal/*` reaches the optional
fleet gateway instead of Magnus, for its exact routes, and answers 404 when no gateway is
selected ([Magnus web terminal](FULL.md#magnus-web-terminal)). The ingress preserves user Authorization,
Origin and native product sessions without injecting an administrator credential.
Oathweave's SSO and refresh cookies reach only Oathweave; other APIs cannot set
these identity cookies. Static assets receive no Authorization or Cookie header
and cannot set cookies. Browser bearer requests omit cookies except where the
native chat session is required, including attachments and WebSockets.

The native model `/v1`, memory `/memory/v1`, Mattermost `/api/v4` and signed
security `/api/v1/security-fusion` paths are explicit. Existing independent product
origins must remain available during migration. Verify all native URLs, streaming,
WebSockets and attachment paths before changing an installation's public ingress.

Build the ingress candidate with `docker build -f deployment/ingress.Dockerfile
-t hive-ingress:candidate deployment`. The derived image removes Caddy's
privileged-port file capability before running it with all capabilities dropped.
The readiness listener is container-local loopback only.

After building HiveXUI as `hivexui:candidate`, run
`node scripts/suite/ingress-roundtrip.mjs` for disposable transport acceptance.
It checks TLS certificate-name rejection, path mappings, identity-cookie isolation,
native session preservation, streaming and WebSocket upgrades, plus the Magnus route
allowlist, header stripping, and the fleet gateway's routes and browser headers. Set `HIVE_MAGNUS_ROUTE_INVENTORY` to Magnus's
`docs/console-api.md` to check every row of that inventory. It is not a product authorization or migrated
data test. Released deployment must use registry image digests rather than these
local candidate tags.

For the real browser-protocol/resource authorization check, build the extracted
Oathweave and Emberpath images as `oathweave:candidate` and `emberpath:candidate`,
then run `npm run test:suite:containers` from Hive as an unprivileged operator
with Docker access. This starts fresh product stores, generated test keys and
an isolated Redis network. It checks local-ID preservation, reader write denial,
native-token rejection and logout revocation on the actual receiving API. It
cleans up its containers and networks and never selects a live installation.
This bounded acceptance does not certify a fresh core/full installer or migration.

Inference is external: see [external provider configuration](INFERENCE.md).
No inference image, model volume, GPU matrix or model artifact belongs in a Hive release.

**Existing native installation?** Use [`hive.sh migrate-native`](MIGRATE_NATIVE.md): it keeps every native port, certificate, issuer, key and account. `adopt` takes over existing Compose stacks only.

## Fresh core setup

Run `./hive.sh` for terminal setup with a signed manifest and publisher key, or
prepare the same installation JSON for unattended use. The wizard selects actual
release components and dependencies, exact versions, protected certificate/key
references, an explicit HTTPS listener, optional external endpoints and opt-in
native agent profiles. It never asks for a password on the command line. Provider
authorization remains an explicit operator step. Inventory defaults to a protected
configuration directory outside the checkout.

This section covers a co-located core and its private Redis and Qdrant stores; the
[full](FULL.md), [distributed](DISTRIBUTED.md) and [custom](CUSTOM.md) guides cover the other
placements. Configure `bootstrap` in installation JSON using the initial
operator labels and existing console TLS file references. `./hive.sh init` can
prepare and review configuration separately; `install` performs this step when
requested. Per-product secrets, initial identities and internal transport keys are
generated once into protected files. Retries check the exact inputs and file
digests. Existing data, configuration, model resources and Compose projects are
never silently adopted or overwritten.

A renewed console certificate goes in with `./hive.sh tls-refresh --config FILE`: it checks the
files at `bootstrap.certificateFile` and `privateKeyFile` like the initializer does, replaces the
ingress copies, records their digests in the initialization receipt so retries keep working, and
restarts only the ingress. An installation moved with `migrate-native` uses its own
`migrate-native tls-refresh`, which also renews the suite's certificate copies once the native
files are archived and removed; see [Certificates](MIGRATE_NATIVE.md#certificates).

A product left out at setup joins later with `./hive.sh add PRODUCT --config FILE` (Magnus, its
fleet gateway, Ardent Project Studio, Embermend, Emberfold, ChatterMost, Cindertrace, and its
collector for sources outside the installation): it backs up first, configures the product on the console host as fresh setup would, with
its own secrets, internal certificate and private datastores, an explicit link from the operator's
Oathweave account and its console client, records it in the installation file and applies it as an
upgrade to the installed release, rehearsal and schema migration included. Every step is
journaled; repeat the command to continue an interrupted add. See
[Adding a product to an existing installation](FULL.md#adding-a-product-to-an-existing-installation).

Only private backends and datastores run during first initialization. After
readiness, they stop and the normal release starts with automatic migrations and
upgrades disabled. Ingress, the UI and agents wait for that boundary. Initial
Oathweave browser clients and resource grants come from its own bootstrap contract;
Emberpath and HiveMem retain explicit, independently allocated local account IDs.
Recovery delivery still needs the operator's trusted out-of-band delivery consumer.

`npm run test:suite:core -- --output NEW_PRIVATE_DIRECTORY` exercises actual pinned
images using a temporary loopback registry, generated accounts and empty stores.
Add `--interactive` to exercise the terminal installer. Both variants verify repeat
execution, four-product SSO, audience/revocation denial, a host-bound backup and an
isolated restore. Their local trust keys and images are developer fixtures; they
are not published release artifacts or migration approval. Separate fresh
[distributed core](DISTRIBUTED.md), [full](FULL.md) and [custom](CUSTOM.md) drivers
also pass interrupted execution, stable retry and isolated recovery across two
strict SSH inventories on one physical host. Full setup includes both an actual
terminal wizard and unattended installation, plus authenticated restored peers.
Separate physical machines and existing installations retain their own gates.

## Client addresses and reverse proxies

The products rate limit, allowlist and audit by client address. The ingress decides that address
once and sends each product exactly one, in `X-Forwarded-For`; a forwarding header a caller sends
is never passed on.

- **Browsers connect to the console directly** (the default). The client address is the address
  that connected to the ingress. Nothing needs configuring.
- **Another reverse proxy or load balancer is in front of the console.** Without configuration
  every request appears to come from that proxy. List its addresses or CIDR ranges in
  `console.trustedProxies`, for example `"trustedProxies": ["192.0.2.10"]`. The ingress then reads
  that proxy's `X-Forwarded-For` from the right, skipping the listed proxies, so the first address
  that is not one of them is the client and a caller still cannot choose its own address by
  sending the header. List every proxy tier. Setup writes the list to
  `HIVE_INGRESS_TRUSTED_PROXIES` in `config/ingress.env`, space-separated. On an existing
  installation add that line yourself, record the edit as in
  [step 9 of the Studio upgrade](FULL.md) (`ingress.env`) so `hive.sh tls-refresh` still accepts
  the file, and apply it as a reviewed configuration change (a new `configurationRevision`, then
  `hive.sh plan` and `hive.sh upgrade`), which recreates the ingress. The ingress must then be
  reachable only through that proxy: bind `console.bindAddress` accordingly.
- **Oathweave.** Oathweave believes a forwarded address only from the proxies in its
  `TRUSTED_PROXY_IPS`, and otherwise uses the connecting address, which behind the ingress is the
  ingress itself: every browser then shares one address for Oathweave's per-address sign-in limits
  and audit records. To give Oathweave the real client address, the ingress needs a known address
  range: set `console.networkSubnet` to an unused IPv4 CIDR (for example `10.200.0.0/24`). Setup
  then pins the console host's suite network to it and writes `TRUSTED_PROXY_IPS` with that range
  to `config/oathweave.env`, when the ingress and Oathweave share a host and Oathweave has no
  directly published endpoint. `migrate-native` always does this. Without a pinned subnet, from
  3.12.7 the controller sets `TRUSTED_PROXY_IPS` in Oathweave's container environment on every
  install and upgrade instead, under the same conditions: the private ranges Docker assigns
  (`10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`, `fc00::/7`), which only the installation's own
  containers can use to reach it. That value takes precedence over one in `config/oathweave.env`;
  to trust a narrower range, pin `console.networkSubnet` at setup. Oathweave reads
  `X-Forwarded-For` from the right as well and never uses an address a caller supplied.
- **ChatterMost.** ChatterMost limits sign-ins, sign-ups, password changes and WebSocket
  connections per client address, and believes a forwarded address only from the peers in its
  `TRUSTED_PROXIES`. When the ingress runs on ChatterMost's host and ChatterMost has no directly
  published endpoint, the controller sets `TRUSTED_PROXIES` in ChatterMost's container
  environment on every install and upgrade: the pinned `console.networkSubnet`, or, without one,
  the private ranges Docker assigns (`10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`,
  `fc00::/7`), which only the installation's own containers can use to reach it. A ChatterMost
  with a published endpoint gets no trusted proxies and uses the connecting address.
- HiveSkills 1.10.0 and later (`HIVE_SKILLS_TRUSTED_PROXIES`) and Emberpath
  (`EMBERPATH_TRUSTED_PROXIES`) get the same list under the same conditions. An older HiveSkills,
  which accepts only single addresses, gets none.
- **Cindertrace.** Cindertrace 0.9.0 and later key sign-in throttling, the API rate limits and
  authentication audit records on the client address, which they read from `X-Forwarded-For`
  only when the connecting peer is listed in `CINDERTRACE_TRUSTED_PROXIES` (default `loopback`).
  From 3.15.0, when the ingress runs on Cindertrace's host and Cindertrace has no directly
  published endpoint, the controller sets `CINDERTRACE_TRUSTED_PROXIES=ingress` in Cindertrace's
  container environment on every install and upgrade. Cindertrace resolves that name to the
  ingress container's address, and looks it up again when the address changes, so it trusts the
  ingress alone. Otherwise it keeps its default and uses the connecting address.

### Response security headers

The ingress adds `Strict-Transport-Security: max-age=31536000`, `X-Content-Type-Options: nosniff`
and `Referrer-Policy: strict-origin-when-cross-origin` to every response of the console origin
that does not already carry its own (HiveXUI keeps its CSP and `no-referrer`, Oathweave its HSTS).
HSTS names the console host only, without `includeSubDomains`; Oathweave already sent it for that
host. Requests to the static console (everything outside `/api`, `/v1`, `/memory` and the other
product routes) may carry at most 16 KB of body and are otherwise answered with 413.

## Request limits at the ingress

The ingress applies these to the console port before a product sees a request. They are in
`deployment/Caddyfile`, which the controller installs with each release.

- **Ambiguous product paths are refused.** Under `/api/`, `/v1/` and `/memory/` (and the native
  console paths of a migrated installation), a request whose path has an empty segment (`//`), a
  dot segment (`.` or `..`, also written `%2e`), a backslash (`\` or `%5c`), an encoded slash
  (`%2f`) or an encoded control byte answers `404 API unavailable`. The query string is not
  examined. `/api/magnus/` and `/api/registry/` also refuse `%25` and every `%2e`, as before.
- **Forwarding headers.** `Forwarded` and `X-Real-IP` from a caller are dropped, like a caller's
  `X-Forwarded-For`.
- **A fallback content policy.** An answer under `/api/` that carries no
  `Content-Security-Policy` gets `default-src 'none'; frame-ancestors 'none'; sandbox`, so a
  browser that opens it as a page or in a frame renders it inert. A product's own policy is kept.
- **Request body ceilings.** A larger body answers `413 Request body too large`. Each product
  still applies its own, smaller limits per route.

  | Route | Ceiling | Variable |
  | --- | --- | --- |
  | `/api/emberpath/*` | 4 MiB | `HIVE_INGRESS_MAX_BODY_EMBERPATH` |
  | `/v1/*` (model API) | 64 MiB | `HIVE_INGRESS_MAX_BODY_MODELS` |
  | `/api/oathweave/*` | 10 MiB | `HIVE_INGRESS_MAX_BODY_OATHWEAVE` |
  | `/api/hivemem/*`, `/memory/*` | 64 MiB | `HIVE_INGRESS_MAX_BODY_HIVEMEM` |
  | `/api/hiveskills/*` | 70 MiB | `HIVE_INGRESS_MAX_BODY_HIVESKILLS` |
  | `/api/cindertrace/*`, `/api/v1/security-fusion/*` | 1 MiB | `HIVE_INGRESS_MAX_BODY_CINDERTRACE` |
  | `/api/chattermost/*`, `/api/v4/*` | 32 MiB | `HIVE_INGRESS_MAX_BODY_CHATTERMOST` |
  | `/api/magnus/*` (terminal routes: 256 KiB; registry consent and rejection: 16 KiB) | 4 MiB | `HIVE_INGRESS_MAX_BODY_MAGNUS` |
  | Magnus host agent port | 8 MiB | `HIVE_INGRESS_MAX_BODY_MAGNUS_AGENTS` |
  | `/api/ardentstudio/*` | 64 MiB | `HIVE_INGRESS_MAX_BODY_ARDENTSTUDIO` |
  | `/api/embermend/*` | 4 MiB | `HIVE_INGRESS_MAX_BODY_EMBERMEND` |
  | `/api/emberfold/*` | 16 MiB | `HIVE_INGRESS_MAX_BODY_EMBERFOLD` |
  | `/api/registry/*`, readiness routes, the console itself | 16 KiB | none |

  Each ceiling is at or above the largest request its product takes with default settings. When
  you raise a product's own limit past it (for example `ARDENT_STUDIO_MAX_BLOB_BYTES`,
  `MAX_REQUEST_BODY_BYTES` or `HIVEMEM_MAX_BODY_BYTES`), set the variable to the same size in
  `config/ingress.env`, such as `HIVE_INGRESS_MAX_BODY_ARDENTSTUDIO='256MiB'`, and apply it the
  way the section above describes for `HIVE_INGRESS_TRUSTED_PROXIES`. The native listeners of a
  migrated installation pass requests through unchanged and have no ceiling of their own.

## The hive command

Lifecycle commands must run from the controller of the installed release. `./hive.sh
entry-point install` puts a `hive` command in `~/.local/bin` (or the directory you name) that does
this for you: every successful `install`, `upgrade`, `rollback` and `adopt` records the controller
that ran it, owner-only, in `~/.local/state/hive/ID/controller.json`, and `hive ARGS...` runs that
controller with the same arguments after checking that its source still has the recorded digest.
The installation is the one `--config` names, `HIVE_INSTALLATION` (its name or configuration
file), or the only one recorded.
`./hive.sh entry-point status` lists the records. An upgrade with `hive upgrade --release X.Y.Z`
still selects the new release's controller through the launcher, and records it when it succeeds.

## When a command stops: transactions and recovery

`install`, `upgrade`, `rollback`, `backup`, `rehearse`, `restore` and `adopt` each open a
transaction on every host, recorded in the installation directory's `transaction.json` with the
plan it belongs to. While one is open, `status` and `doctor` report
`incomplete-transaction: HOST is in phase PHASE`, and a different plan is refused with
`A different transaction requires recovery`.

**Closed as aborted.** When a command fails in its read-only checks (staging, which verifies the
release and pulls images; the storage compatibility check; the native agent and external
endpoint preflight), nothing has been stopped, paused, initialized, staged or activated.
`hive.sh` closes the transaction as `aborted`, keeps its record in `transaction.json` and
`aborted-transaction.PLAN.json`, and says so. `doctor` treats it as closed. Fix the cause, then
run the same command or any other. Configuration a command provisions before its transaction
opens, such as the registry and memory credentials, is idempotent and stays.

**Repeat the same command.** In any other open phase (`prepared` after data initialization or
agent staging, `quiesced`, `backed-up`, `migrated`, `activating`, `ready`, `restoring` or
`recovery-required`), something on the host may have changed. Repeat exactly the same command,
from the same checkout with the same installation file and options, so it resumes its own plan;
a backup or rollback the message names is the other way back. A `migration-started` phase is
never replayed: the product's migration outcome is unknown and needs its own recovery.

**Start fresh** only when every host's phase is `complete` or `aborted`. Never edit
`transaction.json` by hand.

Finished isolated rehearsals release their stopped containers and networks, retaining receipts
and protected diagnostics. Staging also cleans verified leftovers from earlier controllers before
downtime. Only the newest passed rehearsal keeps its full restored copy: each rehearse step first
releases the restored files of earlier passed rehearsals (their data, configuration and release
copies), keeping their result, isolated Compose definition and diagnostics, so their backups stay
restorable. Failed and incomplete rehearsals keep everything. See
[restored copies](BACKUPS.md#restored-copies). A repeated rehearsal preserves the finished prior
attempt under `rehearsal-history/` and restores a fresh copy; incomplete or unverified attempts
require review.
`hive.sh backups prune` removes old backup and rehearsal pairs together and releases older restored
copies, as a dry run unless `--apply` is given; with several hosts it sets pairs aside, records the decision and removes them on every host under its lock; a successful upgrade runs it only when the
installation opts in, and `hive.sh backups schedule enable` runs it every day; see
[retention](BACKUPS.md#retention).

## Hive Registry

Every installation runs a Hive Registry: its install catalog and lookup API, a small
SQLite container on the console host. It is unrelated to HiveSkills, the skills
registry. It holds the products the signed release offers, what this installation
actually runs, the links an operator or client needs, and an append-only history.
Independent installations never share one. See the [API reference](../docs/hive-registry-api.md).

`hive.sh` is the normal writer. The signed manifest is the source: each component's
`catalog` block is generated from `scripts/suite/suite-catalog.json`. A configuration or a
release without the registry is refused. `upgrade` and `adopt` add it to an existing
installation without rewriting the configuration file. `upgrade`, `rollback` and `adopt`
also install the release's Caddyfile wherever the installed one differs, keeping the previous
file as `Caddyfile.pre-registry` when it had no registry route and as `Caddyfile.previous`
otherwise. Adoption restarts nothing, so its route starts with the next ingress restart.

```bash
./hive.sh registry list --config FILE           # also: installed, summary, history
./hive.sh registry get emberpath --config FILE  # also: connection ID
./hive.sh registry add ID --file ENTRY.json --config FILE  # also: update, remove
```

`add`, `update` and `remove` cover externally managed products only. Entries are private
unless they set `"public": true`, and any credential in one is refused. Lookups and writes
run over SSH through a client inside the container; the controller and host need no Node.

The installer generates separate read and write credentials once into owner-only files,
`config/hive-registry/read-token` and `write-token`. Hosts and internal endpoints need a
credential; see the API reference for what is public. The ingress passes only explicit GET
routes under `/api/registry/` and strips cookies, so writes never leave the private network.

The registry starts before the products it records and marks them `activating`. After
activation, the installer records `installed` only for products observed running their
exact signed image. A product the configuration names as external, such as an
[external Magnus](FULL.md#external-magnus), is recorded as `external` with its URL and no host;
`status` lists it under `externallyManaged`. If that record fails, services keep running, the command fails and
the transaction stays open, so the install cannot look finished with a wrong catalog.
Repeat the command to finish: writes are idempotent and add no duplicates. If the registry
cannot start, the operation holds. `status` reports `registry.state` and each drift by name
(`in-sync`, `drift`, `missing`, `unavailable` or `not-active`), and `doctor` fails on any drift.

Backups, restores and adoption treat its data like any product's: the stopped archive
includes the whole SQLite family. Rehearsals mount `/data` read-only and serve a private
copy that refuses writes. A rollback to a release from before the registry stops it and
keeps its data for the next upgrade.

## Diagnostics

Like plain `status` and `doctor`, these commands change no container, configuration or installation
file.

- `./hive.sh status --json` prints one JSON document for monitoring: `hosts` (the per-host
  reports that plain `status` prints one by one) and `setup.pending`, the setup checklist items
  still open, which plain `status` lists on standard error.
- `./hive.sh doctor --json` runs the checks of `doctor` and prints them as one document: each
  host's preflight (`passed` or `failed` with its `error`), the Hive Registry state and drift,
  the agent dependencies Magnus reports and any warnings. Unlike `doctor`, a failed check does
  not stop the others. `ok` is `false`, and the exit status 1, when any check failed; a Magnus
  that does not answer is a warning, as in `doctor`.
- `./hive.sh logs COMPONENT [--since D] [--tail N|all]` prints one component's container log
  from the host that runs it, with timestamps. `--since` takes `30s`, `15m`, `2h`, `7d` or an
  ISO 8601 date or time. The default is the last 200 lines, or every line since `--since`.
- `./hive.sh support-bundle [--since D] [--tail N|all] [--output FILE]` writes an owner-only
  `hive-support-ID-TIME.tar.gz` (in the current directory unless `--output` names a new
  `.tar.gz` file) for an issue report: the controller's release and digest, a summary of the
  installation file (products, logical hosts and versions; no SSH targets or file paths), the
  `status --json` and `doctor --json` reports, each host's transaction and receipt phases, data
  formats, Docker version, free space and `compose ps`, and the last 200 lines (or `--tail`) of
  every container log. Credentials, bearer tokens, JSON Web Tokens, passwords in URLs, private
  keys and the values of settings named like passwords, secrets, tokens or keys are redacted from
  the logs and from every string of the JSON reports, including preflight errors and warnings. Redaction is pattern-based, and host names, paths, the console origin and log text
  are kept: read the files before you share the bundle. `errors.txt` lists every step that
  failed.
## Uninstalling

From 3.15.0:

```bash
./hive.sh uninstall --config ~/.config/hive/ID/installation.json           # shows the plan, asks
./hive.sh uninstall --config ~/.config/hive/ID/installation.json --purge   # also deletes the data
```

`uninstall` stops and removes the containers on every host (`docker compose down`), then the
Magnus host agent the installer set up (`magnus-agent remove`), the daily prune line in your
crontab, this machine's console certificate renewal service and timer when they renew this
installation, and the `hive` command's record. Each host refuses while a transaction is open or
another controller runs. Every installation directory stays with its data, configuration and
backups, as does the installation file, and records `uninstalled.json`; `./hive.sh install` with
the same file brings the installation back. When that file sets `retention.schedule`, uninstall
says so: installing it again also schedules the daily prune again. `--purge` deletes the file, so
it does not print that note.

`--purge` also deletes every host's installation directory, with all data and backups, and on
this machine the installation file and what Hive wrote beside it (the `additions/` journals, the
copies `remove` keeps, this installation's Ardent setup receipts in `ardent-setup/`, and the web
terminal approval log `magnus-trust.log` when nothing else is left); that directory goes only when
nothing else is left in it. It asks you to type the installation name, and
`--yes` never answers that question. Export any backup you want to keep first
(`./hive.sh backups export ARCHIVE --to DESTINATION`). Deleting files the products own needs
root: on this machine through sudo, on another host through its `sudoPasswordFile` or
passwordless sudo.

### What uninstall removes from the Magnus host

The installer records what it creates for the Magnus host agent in an ownership record beside the
agent directory, `/opt/magnus-agent.native-owner.json`, which names the installation. `uninstall`
and `magnus-agent remove` remove only what that record shows this installation created:

| What | Removed when |
|---|---|
| The `magnus-agent` service, its unit and `/opt/magnus-agent` | The record names this installation and says it created that directory |
| The agent's Magnus command units (`magnus-exec-*.service`), which stay loaded after a Magnus command ends | The agent is removed; they are stopped and unloaded first. Only a unit whose worker runs from this agent's directory (`/opt/magnus-agent/.magnus/execution-supervisor/`) and whose name and description are the agent's goes; any other `magnus-exec` unit, such as one of another agent on the host, stays and is reported without failing the command. When systemctl cannot list them, or one of the agent's own is still loaded after it was stopped, nothing is deleted: the agent's unit, directory and ownership record stay, the command names what is left and exits non-zero, and running it again after you stop those units finishes the removal. `uninstall --purge` then stops before deleting any data, so repeat it |
| The staged Ardent packages in `/opt/magnus-agent-artifacts` | The agent is removed; only the version directories the installer stages go, so other files keep the directory |
| The `hive-agent` account and its home | The record names this installation; the account's UID, home and groups are still the recorded ones; no other agent on the host names it; and it holds no Ardent profile (`~/.ardent/profiles/*` or an `ardent@` user unit). With profiles, only `uninstall --purge --delete-agent-profiles` or `magnus-agent remove --delete-agent-profiles` deletes it, after you type the installation name |
| The ownership record | Nothing it describes is left. While the account stays with its profiles, the record stays too and notes that the agent was removed; a later install of the same installation takes the account over again, and backups report its profiles as not included |

After `uninstall --purge`, which also deletes Magnus's data, a later install of the same
installation over an account that kept its profiles installs and starts the agent in that account, but the guided full-node enrollment (`magnus-agent enroll`, and
`prepare-ardent`) then stops with "Existing work needs a prior reviewed Ardent scope": the new
Magnus has no record of those profiles, so it does not adopt them on its own. Review that node in
Magnus's independent workflow (see [Magnus host agents](FULL.md#magnus-host-agents)), or, when you
do not need the profiles, uninstall with `--purge --delete-agent-profiles` and install again.

Anything else stays, and the command lists it with the reason and exits non-zero (a purge still
finishes): an agent other tooling installed, such as a separately managed fleet agent (it has no
record); an account or agent recorded for another installation; and an agent installed by an
earlier release, whose record names no installation, so Hive cannot prove which installation
created it. Remove such leftovers with the tooling that installed them. For an agent that an
earlier release of this installer set up, check that nothing else uses it, keep a copy of any
profiles you want (`~hive-agent/.ardent`), then, on that host:

```bash
sudo systemctl disable --now magnus-agent
sudo rm -f /etc/systemd/system/magnus-agent.service && sudo systemctl daemon-reload
sudo rm -rf /opt/magnus-agent /opt/magnus-agent-artifacts
sudo loginctl disable-linger hive-agent && sudo userdel -r hive-agent
sudo rm -f /opt/magnus-agent.native-owner.json
```

A later install on that host then creates a new agent, account and record. Until the leftover
record is gone, an install that finds it without its account stops and names it. Agents installed
on other fleet hosts with `magnus-agent install --host` are not part of `uninstall`; remove them
with `magnus-agent remove --host TARGET` before uninstalling.

`./hive.sh remove PRODUCT` takes out a product `add` can add, unless another installed product
needs it: an online backup first, then its containers are stopped and removed, its Oathweave
clients, links, grants, ingress routes and console entry leave the other products, its components
leave the installation file (the previous file is kept beside it), and the change is applied as an
upgrade to the installed release. Its data, configuration and backups stay; `--purge` also deletes
its data, configuration and secrets, after you type the product name. See
[Removing a product](FULL.md#removing-a-product).

## Container logs

Every service the controller renders rotates its Docker log: the products, their datastores,
the ingress and HiveXUI, optional components such as `cindertrace-collector`, and the isolated
projects of rehearsals and restored copies. Each container writes Docker's `json-file` log,
rotates it at 10 MB and keeps 3 files, so one container keeps at most about 30 MB of log.
Without this setting Docker keeps a container's whole log for as long as the container exists.

To change the bounds, set `containerLogs` in the installation file:

```json
"containerLogs": { "maxSize": "50m", "maxFiles": 5 }
```

`maxSize` is the size at which a log rotates, in megabytes from `"1m"` to `"9999m"` (default
`"10m"`). `maxFiles` is the number of files kept per container, from 1 to 20 (default 3). The
settings are part of the rendered Compose file, so the next `install` or `upgrade` recreates each
container with them. `docker logs` then starts with the new container: the log of the replaced
container is removed with it. Controllers before suite 3.12.3 refuse the key.

Containers that the suite did not create, such as those of an older deployment on the same host,
keep their own settings. A host-wide default for them belongs in Docker's `daemon.json`
(`"log-driver": "json-file"` with `"log-opts": {"max-size": "10m", "max-file": "3"}`), which
applies to containers created after the Docker daemon restarts.

## Container resource limits

Every container runs with a process limit (Compose `pids_limit`) of 4096, so a runaway or
compromised product cannot exhaust the host's process table and starve the ingress and Oathweave
beside it. A signed manifest may set `mem_limit`, `cpus` and `pids_limit` for a component. The
installation file overrides both, for every container with `"*"` or per component:

```json
"containerLimits": {
  "*": { "pids": 2048 },
  "hivemem-qdrant": { "memory": "4g" },
  "magnus-postgres": { "memory": "2g", "cpus": 2 }
}
```

`memory` is a Compose memory ceiling (`512m`, `4g`): a container that exceeds it is killed and
restarted, so size it from the container's observed peak (`docker stats`) with headroom, and
leave datastores unbounded unless you know their working set. `cpus` is a CPU share and `pids`
a process and thread limit from 64. A changed limit is applied by the next `upgrade`, which
recreates the affected containers.

## Relaxed authentication limits for testing

`./hive.sh install --relax-auth-limits` and `./hive.sh upgrade --relax-auth-limits`
render testing settings for each selected product: `RELAX_AUTH_LIMITS=true` for
Oathweave and Cindertrace, and `RATE_LIMIT_LOGIN_SOURCE_MAX=10000` with
`RATE_LIMIT_LOGIN_ACCOUNT_MAX=10000` for ChatterMost. Use `./hive.sh plan
--relax-auth-limits` to review it first. The choice is part of the plan digest, so
toggling it is a new reviewed plan that recreates only changed services, and an
upgrade without the flag restores normal limits. The plan and `./hive.sh status`
report the state as `authLimits`. Never use it on an internet-facing installation.

Native Magnus artifact staging, authenticated heartbeat and a read-only command
now have a separate disposable rehearsal. Native Ardent model/memory, Codex
Responses, Hermes streaming and its HiveMem plugin also have integrated core
recovery proof. Ardent Skills, scoped chat and embedded Emberfold, plus Hermes's
native Skills tools and Mattermost adapter, have a separate
[consumer drill](NATIVE_CONSUMERS.md). Actual Magnus
[user-service activation and restart](USER_SERVICES.md) also pass. Existing profiles
and provider authorization retain their own acceptance gates. See
[native agents](NATIVE_AGENTS.md) for protected configuration, preflight, explicit
acceptance and status.

Deployment plans include a controller source fingerprint. Signed manifests may
require it using `controllerSHA256`. A different controller cannot resume the same
plan silently. A deterministic controller archive and its digest are retained with
each activated or adopted release for recovery.
