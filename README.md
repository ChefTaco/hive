# Hive

[Project site: UI previews and installation walkthroughs](https://hivemagnus.com/).

[![CI](https://github.com/HiveMagnus/Hive/actions/workflows/hive-ci.yml/badge.svg)](https://github.com/HiveMagnus/Hive/actions/workflows/hive-ci.yml)
[![License: Apache-2.0](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)

**Hive is a self-hosted control plane for AI agents, installed as one suite.** `hive.sh`, the
suite controller in this repository, installs a set of independent products from a signed release
manifest that pins every container image by digest, and manages their whole lifecycle: plan,
install, status, doctor, backup, restore rehearsal, upgrade and rollback. It needs only Bash, jq,
openssl and Docker Compose on the controller; no Node.js runtime.

| Product | What it does |
|---|---|
| [**Oathweave**](https://github.com/HiveMagnus/Oathweave) | OAuth 2.0 / OIDC identity: one sign-in and resource-scoped tokens for every product |
| [**Emberpath**](https://github.com/HiveMagnus/Emberpath) | OpenAI-compatible model gateway with routing, failover, quotas and tracing |
| [**HiveMem**](https://github.com/HiveMagnus/HiveMem) | Long-term memory API for agents, persisted to Qdrant |
| [**HiveSkills**](https://github.com/HiveMagnus/HiveSkills) | Registry of versioned, checksummed skills for agents |
| [**HiveXUI**](https://github.com/HiveMagnus/HiveXUI) | The web UI for the whole suite, Magnus included |
| [**Magnus**](https://github.com/HiveMagnus/Magnus) | Fleet management for agent hosts, with an optional web terminal gateway |
| [**Embermend**](https://github.com/HiveMagnus/Embermend) | Optional security assessment, recommendations and authorized remediation through compatible Magnus; [setup](deployment/EMBERMEND.md) |
| [**Cindertrace**](https://github.com/HiveMagnus/Cindertrace) | Security event collection and response |
| [**ChatterMost**](https://github.com/HiveMagnus/ChatterMost) | Mattermost-compatible team chat for people and agents |
| [**Emberfold**](https://github.com/HiveMagnus/Emberfold) | Context engine HTTP service |
| [**Ardent Project Studio**](https://github.com/HiveMagnus/ArdentStudio) | Team projects for Ardent agents: team assignment, the conversation room and deliverable review |
| [**Hive Registry**](docs/hive-registry-api.md) | Mandatory per-installation install catalog and lookup API (not the skills registry) |
| **Hive Ingress** | The single HTTPS entry point, with explicit browser and native path mappings |

The `core` profile installs Oathweave, Emberpath, HiveMem, HiveSkills, HiveXUI, the ingress and the
Registry with their private Redis and Qdrant stores. The `full` profile adds Magnus, Cindertrace,
ChatterMost (each with its own private PostgreSQL) and Emberfold. The Magnus web terminal gateway is
offered by every release but never selected by a profile. Ardent Project Studio is offered from release
2.1.1 and is never selected by a profile either; interactive setup suggests it with the
full profile. Inference stays external. A product left out at setup joins a running installation
later with `./hive.sh add PRODUCT`, and `./hive.sh remove PRODUCT` takes one out again (see
[adding](deployment/FULL.md#adding-a-product-to-an-existing-installation) and
[removing](deployment/FULL.md#removing-a-product) a product).

## Install the suite

On a fresh Ubuntu 22.04/24.04 or Debian 12/13 host (amd64 or arm64), from a checkout of the
launcher:

```bash
git clone https://github.com/HiveMagnus/Hive.git hive && cd hive
./hive.sh --release latest
```

The guided local setup offers prerequisites, HTTPS, account preparation and full Magnus node
enrollment with consent. When it adds you to the `docker` group, setup itself continues in a shell
that already has the new membership; the shell you started it from gets it only after you log out
and back in (or run `newgrp docker`), and setup reminds you at the end. Tailscale is optional; an
existing login can provide the HTTPS certificate, or you can bring your own. Setup ends by
offering the `hive` command, so later commands run the installed release's controller from any
directory.

[Install Hive on one host](deployment/QUICKSTART.md) walks through each step: the setup
questions and their answers, other certificate sources, the first sign-in, backups, upgrades,
certificate renewal, firewalls and managing the host from another machine.

`--release latest` resolves GitHub’s latest published, non-prerelease suite release once, prints
the exact version, and runs its tagged controller. To choose a version, use `./hive.sh --release
3.20.1` instead. The launcher retains release checkouts under
`${XDG_DATA_HOME:-$HOME/.local/share}/hive/releases/`; keep them for later commands and certificate
renewal timers. It leaves the original checkout and current working directory unchanged. After
setup, change to the printed release checkout for the lifecycle commands below; return to the
original launcher checkout when selecting a new release with `--release latest`. Or run
`./hive.sh entry-point install` once: the `hive` command it installs runs the controller that last
installed or upgraded the installation, from any directory (see
[the hive command](deployment/README.md#the-hive-command)).

For example, release 3.25.2 verifies `releases/3.25.2.json` against `releases/3.25.2.json.sig` with the publisher key
in `trust/publisher.pub` before installing product resources, and refuses a manifest pinned to a different
controller. The setup writes a protected installation file that the same commands accept
unattended. Use the exact version setup reported for repeatable planning and applying
(the following is an example for 3.25.2):

```bash
./hive.sh plan    --config ~/.config/hive/ID/installation.json --release 3.25.2
./hive.sh install --config ~/.config/hive/ID/installation.json --release 3.25.2 --non-interactive --yes
./hive.sh status  --config ~/.config/hive/ID/installation.json
./hive.sh doctor  --config ~/.config/hive/ID/installation.json
```

Install and upgrade end with the steps that still need a person, such as the Magnus host agent or
the certificate renewal timer. The Hive Registry records them as the
[setup checklist](deployment/FULL.md#setup-checklist), HiveXUI shows them to administrators,
`status` lists the pending ones, `post-upgrade` marks those it completes, and
`./hive.sh setup done ID` or `./hive.sh setup skip ID` settles one by hand.

After creating your own administrator in Oathweave, run `./hive.sh admin-access setup --release latest`.
Choose the account and review its products; Hive uses sudo to set up separate product identities
and access grants. See [administrator product access](deployment/QUICKSTART.md#administrator-product-access).

With Magnus and its host agent enrolled, `./hive.sh ardent setup` creates an Ardent assistant
through Magnus, with its own HiveMem identity and your OpenAI-compatible model endpoint; see
[create an Ardent assistant](deployment/QUICKSTART.md#create-an-ardent-assistant).

See the [deployment guide](deployment/README.md) for fresh setup, the [full profile](deployment/FULL.md),
[distributed](deployment/DISTRIBUTED.md) and [custom](deployment/CUSTOM.md) placements, existing
installations ([`hive.sh migrate-native`](deployment/MIGRATE_NATIVE.md)) and native agents. Suite
releases are listed on the [releases page](https://github.com/HiveMagnus/Hive/releases); how they are
built and signed is in [docs/RELEASING.md](docs/RELEASING.md).

## The retired npm packages

Before the suite, this repository published Router, IAM, HiveMem and Skills as npm packages
(`@hivemagnus/hive`, `hive-router`, `hive-iam-server`, `hivemem-server`, `hive-skills` and
`hive-iam-sdk`) with an `npx` launcher. That 1.x line is retired: 1.2.2 was its last release, and
its source is no longer in this repository (it remains at the
[`v1.2.2` tag](https://github.com/HiveMagnus/Hive/tree/v1.2.2)). The products now live in their own
repositories, listed above. `@hivemagnus/hivemem-sdk` is maintained in the
[HiveMem repository](https://github.com/HiveMagnus/HiveMem). To move an existing native installation
onto the suite, see [UPGRADING.md](UPGRADING.md#retired-npm-1x-installations).

## Development

The controller is Bash; its tests and the Hive Registry need Node.js 24 (`>=24.22.3`) or 26
(`>=26.13.1`), Python 3 and jq. `.nvmrc` pins the development version.

```bash
npm run bootstrap      # install the Hive Registry dependencies and the git hooks
npm run typecheck
npm test               # controller, install-script, release-document and Registry tests
npm run scan:secrets   # repository secret scanner (also runs in CI)
npm run check:private  # private-data check (also runs in CI)
```

`npm run test:suite` runs only the controller tests. The `test:suite:*` scripts run the slower
container round trips, such as `npm run test:suite:core`; they need Docker.
See [docs/HIVE_ARCHITECTURE.md](docs/HIVE_ARCHITECTURE.md) for how the controller, the signed
releases, the Registry and the ingress fit together.

## Security

On first install, the controller generates each product's secrets once into protected files and
never prints them. Please report vulnerabilities privately; see [SECURITY.md](SECURITY.md).

Releases are signed with one Ed25519 publisher key. Its fingerprint, the SHA-256 of the DER public
key, is:

```text
c0d0665a70969f37c8f1cffbdcf8e54df13626f8dbd4b5759a7c44843d86d1b2
```

Compare it with `openssl pkey -pubin -in trust/publisher.pub -outform DER | sha256sum` before
trusting a checkout, and with the fingerprint in the release notes. A rotated key ships with a
statement signed by the key it replaces; see
[rotating the key](docs/RELEASING.md#rotating-the-key).

## Contributing

Contributions are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md) and the
[Code of Conduct](CODE_OF_CONDUCT.md).

## Upgrading

A suite installation upgrades to a newer signed release with `./hive.sh upgrade --config FILE
--release X.Y.Z` (or `--release latest`); the launcher selects its verified controller. The
upgrade takes a verified backup and rehearses data changes on a copy before activation, then
`./hive.sh post-upgrade` finishes the steps that follow it, such as Magnus host agents and
HiveXUI browser clients.

- **Migration approval.** `--allow-migrations` is needed when the rehearsal finds pending product
  data changes: from 2.x to 3.x with existing PostgreSQL stores, when an installation with
  Emberpath or HiveSkills comes from before 3.4.0, one with Embermend from before 3.6.0, or one
  that runs Magnus from before 3.8.0, for every installation moving from before 3.14.0 to 3.14.0
  or later (Emberpath 2.6.0's data format), and for an installation with a suite-managed Magnus
  (the full profile) moving from before 3.14.2 to 3.14.2 or later (Magnus migration
  `20261124190000_ardent_agent_operation_definition_kind`) or from before 3.15.2 to 3.15.2 or
  later, and for every installation moving from before 3.15.0 to 3.15.0 or later (Oathweave's and
  HiveSkills' data formats) or from before 3.17.0 to 3.17.1 or later (HiveSkills 1.12.0's data
  format). [UPGRADING](UPGRADING.md) lists each case. Code-only rollback across the 3.0.0 PostgreSQL collation change is refused; recovery uses
  the original-state backup and write reconciliation.
- **Magnus node keys.** Releases from 3.9.0 pin Magnus 3 or later, which accept node keys only.
  An installation that runs Magnus reaches them from 3.8.1, after every Magnus node has its key.
- **Magnus 4.** Releases from 3.18.0 pin Magnus 4.0.0, which upgrades only from Magnus 3.7.0: an
  installation that runs Magnus moves to 3.18.0 from 3.17.1. 3.17.0 is withdrawn; see
  [Magnus 4.0.0](UPGRADING.md#magnus-400-from-3180).
- **Backups and rehearsals.** Each upgrade keeps a backup and a restore rehearsal. `./hive.sh
  backups list|prune` reviews and removes old pairs, `./hive.sh backups schedule enable` prunes
  them daily, and only the newest passed rehearsal keeps its full
  restored copy (see [retention](deployment/BACKUPS.md#retention)). Backups include the Ardent
  profiles of the installer's Magnus host agent
  (see [native profiles](deployment/BACKUPS.md#magnus-managed-native-profiles)).

See [the upgrade procedure](deployment/QUICKSTART.md#8-upgrade) and the per-release notes in
[UPGRADING.md](UPGRADING.md). Existing native installations move onto the suite with
[`hive.sh migrate-native`](deployment/MIGRATE_NATIVE.md); never run fresh-install initialization
over their data.

## License

[Apache License 2.0](LICENSE) © ChefTaco and contributors.
