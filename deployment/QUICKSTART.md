# Install Hive on one host

This guide takes a freshly installed Ubuntu or Debian server to a running Hive suite with every
product, signed in through the UI. Each step is safe to repeat. The launcher selects the
latest published suite release; you can also select an exact version. The examples use the
console name `hive.example.com` and the installation directory `/opt/hive`; use your own values.

## What you need

- **A host** running Ubuntu 22.04 or 24.04, or Debian 12 or 13, on amd64 or arm64, with at least
  2 CPUs, 4 GB of memory and 20 GB of free disk. The `full` profile uses about 1 GB of memory
  when idle and about 6 GB of container images. On another Linux distribution, install Docker
  Engine with the Compose plugin and the tools that `./scripts/install-prerequisites.sh --check`
  lists yourself.
- **An account with sudo** that will own and run the installation. Use the account with UID 1000
  (on Ubuntu and Debian, the first account created on the machine): the suite's services run as
  UID/GID 1000. With any other account, run the setup with `sudo`.
- **A DNS name for the console**, and a certificate for it (step 3). The browser reaches the
  console at `https://NAME`.
- **No model runtime.** Inference stays external. You can connect an OpenAI-compatible,
  Ollama or llama.cpp endpoint during setup or later; Hive downloads no model.

## 1. Get the launcher

```bash
sudo apt-get update && sudo apt-get install -y git    # only if git is missing
git clone https://github.com/HiveMagnus/Hive.git hive
cd hive
```

Run the preparation commands from this checkout. `--release latest` resolves the published
release once and runs its matching tagged controller; an exact `--release 3.25.2` selects that
version instead. The launcher prints the version and retained checkout path, under
`${XDG_DATA_HOME:-$HOME/.local/share}/hive/releases/`. The signed release still pins the exact
controller source. After setup, switch to the retained release checkout printed by the launcher
for later commands and certificate renewal timers. Keep that directory.

## Guided local setup

With Hive 2.4.0 or later, run `./hive.sh --release latest` from the checkout for a fresh local
installation. Choose the local installation and setup detects the host architecture. It offers
to prepare Docker and the required tools, using sudo after showing its changes and asking for
consent. A new Docker group membership takes effect in a child shell. Setup then offers to create
the installation directory.

Setup runs these preparation steps with sudo only from the controller of a signed release: a
checkout whose controller files a signed manifest pins, such as a release tag. From a checkout
that has changed since the newest release, the launcher first verifies the release you selected
and continues setup in its signed controller. For that it needs `curl`, `git`, `jq` and `openssl`
on the machine; when one is missing, setup stops and names the packages to install.

If Tailscale is already logged in with HTTPS certificates enabled, setup suggests this host's
HTTPS name and can obtain and use its certificate. Enter `tailscale` when asked for a bind address
to use the detected tailnet address. The loopback default is for access through a tunnel or local
reverse proxy. Tailscale remains optional: bring your own DNS name and certificate on other
networks. Selecting the optional local web terminal offers to prepare and use its dedicated
account and key. After installation, setup offers the certificate renewal timer
and, when its listener was selected, the Magnus host agent. Full-node review then enables
commands, managed cron and a selected web terminal gateway, while retaining the option to decline
enrollment or deliberately choose the separate Ardent-only path.

Guided setup records completed certificate renewal and host-agent installation in the setup
checklist. Creating your personal administrator account remains a separate step. Full-node
review leaves the installer's verified daily backup-pruning job under the installation operator;
Magnus does not take control of that job. Other user cron jobs still need independent review.

When the console name is this host's Tailscale name, the bind address defaults to the tailnet
address, where that name points. Setup suggests port `4000` for Magnus host agents: without an
agent port no host, this one included, can run Ardent agents, and a running Magnus cannot get one
later; answer `none` to leave it out. Setup ends with the next steps: when it added you to the
`docker` group, log out and back in (or run `newgrp docker`) before further commands in the shell
you started from; it offers the `hive` command in `~/.local/bin`, which runs the installed
release's controller from any directory (see [the hive command](README.md#the-hive-command)); and
it points to the optional [Lucent](FULL.md#lucent-optional) extension.

Every offer can be declined. Existing configuration files and non-interactive commands retain
explicit prerequisite and certificate management. The following steps describe that manual path
and remote-host preparation.

## 2. Install the prerequisites

```bash
sudo ./scripts/install-prerequisites.sh --directory /opt/hive
```

The script shows what it will change and asks before it changes anything. It:

- adds Docker's own apt repository, after checking its signing key fingerprint, and installs
  Docker Engine with the Compose plugin (`docker-ce`, `docker-ce-cli`, `containerd.io`,
  `docker-compose-plugin`), then enables the service;
- installs the tools `hive.sh` and its host scripts use: `jq`, OpenSSL, curl, git, `ss`
  (iproute2), `flock` (util-linux), coreutils and the rest;
- adds you to the `docker` group, so `hive.sh` can run without sudo. Members of that group
  control Docker, which is equivalent to root on the host;
- creates the empty installation directory `/opt/hive`, owned by you.

**Log out and back in** so your shell picks up the `docker` group (guided setup does this for you
in a child shell), then confirm:

```bash
./scripts/install-prerequisites.sh --check     # prints "Ready" when everything is in place
```

`--dry-run` only shows the plan, and `--yes` applies it without asking. The script refuses an
unsupported distribution or architecture, and Docker installed as a snap: the snap can only reach
files under `/home`. If the distribution's `docker.io` package is installed and has the Compose
plugin, it is kept; otherwise `--replace-conflicting` replaces it with Docker's packages.
Rootless Docker is not supported, because the services need host files owned by UID 1000.

## 3. Get a console certificate

The console needs a certificate and an unencrypted private key, as files on the host, for the
exact name in the console origin. Choose one:

**Tailscale.** On a host in a tailnet with MagicDNS and HTTPS Certificates turned on (DNS page
of the Tailscale admin console):

```bash
sudo ./scripts/console-certificate.sh tailscale
```

It runs `tailscale cert` for the host's MagicDNS name and writes `/etc/hive/tls/console.crt`
(mode 0644) and `/etc/hive/tls/console.key` (mode 0600), both owned by you, then prints the
origin to use: `https://` and the MagicDNS name. Certificates from public authorities, including
these, are published in Certificate Transparency logs, so the name becomes public.

**Your own certificate.** Copy the certificate chain (PEM, leaf first) and its key anywhere
outside the installation directory, make yourself the owner and the key owner-only, and check
them the way the installer will:

```bash
sudo install -d -m 0750 -o "$USER" -g "$USER" /etc/hive/tls
sudo install -m 0644 -o "$USER" -g "$USER" fullchain.pem /etc/hive/tls/console.crt
sudo install -m 0600 -o "$USER" -g "$USER" privkey.pem /etc/hive/tls/console.key
./scripts/console-certificate.sh check --cert /etc/hive/tls/console.crt \
  --key /etc/hive/tls/console.key --name hive.example.com
```

**ACME (for example Let's Encrypt).** Hive does not run an ACME client: the ingress has ACME
turned off. Use one such as certbot or acme.sh, with a DNS-01 challenge or an HTTP-01 challenge
on port 80 (the suite does not use port 80), and have its deploy hook copy the files into place
as above. Step 9 installs a renewed certificate.

## 4. Run the setup

```bash
./hive.sh --release latest
```

`latest` excludes draft and prerelease releases and requires GitHub access; if lookup fails,
setup stops. It never silently uses a cached older release. To choose a version, replace
`latest` with that exact version. `hive.sh` checks the release signature first, then asks these
questions. Press Enter to accept the default shown in brackets.

| Question | Answer |
|---|---|
| Installation name | `hive`: lowercase letters, digits and hyphens |
| Installation directory on the selected host | the default, `/opt/hive`. A local directory you cannot create is asked for again, with the command that creates it |
| Host SSH target | `local` |
| Host architecture | the default |
| Console HTTPS origin | `https://hive.example.com`, the name on the certificate. Add `:PORT` if the listener port is not 443 |
| Product profile | `full` for every product, or `core` (see the [README](../README.md)) |
| HTTPS bind address | The default `127.0.0.1` accepts connections from this host only; guided setup defaults to `tailscale` when the console name is this host's Tailscale name. Use `0.0.0.0` to serve every network the host is on, or one of the host's addresses. `0.0.0.0` also works when a Tailscale address appears only after Docker starts at boot |
| HTTPS listener port | The port from the console origin, or `443` by default |
| Configuration mode | `fresh` |
| Initial operator username | `admin` |
| Initial operator email | your address, for identity recovery |
| Existing console certificate file | `/etc/hive/tls/console.crt` |
| Protected console private key file | `/etc/hive/tls/console.key` |
| Deploy the Magnus web terminal gateway | `no`. For `yes`, first create the restricted account and key in [preparing nodes](FULL.md#preparing-nodes-and-the-gateway-key) |
| Port for Magnus host agents | blank for none (guided setup suggests `4000`; answer `none` there). Give a port, such as `4000`, to let hosts, this one included, join the Magnus fleet and run Ardent agents: a running Magnus cannot get one later. See [Magnus host agents](FULL.md#magnus-host-agents) |
| Existing external inference HTTPS endpoint | blank to skip; see [external inference](INFERENCE.md). A model server without HTTPS, such as llama.cpp on a private network, can still serve Ardent agents: give its URL to Ardent setup or New Agent instead |
| Native agent runtime | Release 3.25.2 skips this question because it pins no native runtime artifacts; the guided local setup offers a Magnus host agent after installation, as in [Magnus host agents](FULL.md#magnus-host-agents) |
| Prune old backups and rehearsals daily | the default, `yes`: from 3.9.4, a line in your crontab removes old backup and rehearsal pairs every day at 03:40, local time, keeping the newest 5 restorable pairs, everything from the last 14 days and anything a recovery needs. Give another time such as `04:15`, or `no`. Asked only for a single-host installation; see [daily pruning](BACKUPS.md#daily-pruning) |
| Write protected installation configuration to | the default, `~/.config/hive/hive/installation.json` |

`hive.sh` then prints the plan: every product, image digest and host path. Guided setup prints
a short summary instead (console, host, products and versions, agent port, web terminal,
inference) and saves the exact plan beside the configuration as `plan-X.Y.Z.json`. Answer `y` to
apply it. The first install pulls the images and takes a few minutes; later commands take seconds.

If it stops after writing the configuration file, fix the cause and run `./hive.sh --release
X.Y.Z` again from the retained checkout, replacing `X.Y.Z` with the exact version it reported.
After the installation name,
it offers to continue with the saved file instead of asking everything again. Use that exact version for retries and for planning then applying,
so a new release cannot change the plan between commands. Unattended, for example with 3.25.2:

```bash
./hive.sh install --config ~/.config/hive/hive/installation.json --release 3.25.2
```

After setup, change to the retained release checkout path printed by the launcher before
following steps 5–10. Keep that directory: certificate renewal timers refer to it.

## 5. Check the installation

```bash
./hive.sh status --config ~/.config/hive/hive/installation.json    # every container, as JSON
./hive.sh doctor --config ~/.config/hive/hive/installation.json    # host preflight and registry
```

`status` lists each container with its state and health, and `doctor` reports
`Hive Registry: in sync with this installation`. With Magnus, `doctor` then lists the
[agent dependencies](FULL.md#agent-dependencies) Magnus resolved. After its JSON, `status` lists the
[setup checklist](FULL.md#setup-checklist) items still pending, such as the certificate renewal
below; `install` and `upgrade` end with the same list, and HiveXUI shows it to administrators.
`./hive.sh setup done ID` or `./hive.sh setup skip ID` settles one by hand.

`--config` is optional for every command except `install`, `init` and `plan`, which set up or
preview an installation. When `~/.config/hive` holds
a single installation, the controller uses it and says so (`Hive: using ...`). With several
installations it asks which one in a terminal, and refuses unattended. `HIVE_INSTALLATION=FILE`,
or the installation's name, chooses one without passing `--config` each time.

## 6. Sign in

The initial operator's password is generated once, into a file only you can read:

```bash
cat /opt/hive/config/initial-credentials.env    # SEED_ADMIN_USERNAME and SEED_ADMIN_PASSWORD
```

Open `https://hive.example.com/` and sign in with that username and password. The UI shows
a section for each installed product. Add a second factor, a passkey or an authenticator app,
under **Oathweave > Account security**. Keep the file owner-only and leave it where it is: never
edit or remove files under `/opt/hive/config`, because the installer checks their digests when a
command is repeated.

Create your own administrator account, then complete the product access step below before using
it for the installation. Keep the initial operator for recovery. The guided command records the
completed administrator steps in the setup checklist.

### Administrator product access

From suite 3.11.0, create your account in **Oathweave > Users** and select **IAM Administrator**
as its initial role. Then run:

```bash
./hive.sh admin-access setup --release latest
```

Choose the account from the list and review the products it will administer. Hive asks for sudo
when needed, adds the Suite Administrator role, creates separate product accounts and installs
their identity grants. It preserves the initial operator, existing accounts and service identities,
then reconnects only the affected services. Sign out of HiveXUI and sign in with your own account.
The setup checklist records both administrator identity setup and product access as done.

For a named account, use `./hive.sh admin-access setup alice --release latest`.
`admin-access list` lists active administrators; `admin-access status alice` reads the retained
operation. An unattended setup needs `--yes` after reviewing the exact account and products.
If the installation's existing administrator role includes web terminal access, the review says so;
Magnus still requires its normal recent-authentication check. The command does not expand native
agent enrollment, service permissions, or Embermend's application and target scopes.

Upgrade an existing installation to the current release first. This flow manages products owned
by this installation; an external Magnus needs its own installation owner. Conflicting identities,
locked or disabled accounts and changed recovery evidence are refused. Repeat the same setup
command after an interruption to follow its original operation and account IDs. Keep the protected
receipts under the installation's `config/.admin-access`; backups include them. No identity-file
editing or copying the initial operator's product identity is needed.
Take and rehearse a fresh backup after setup so the product accounts, access links and protected
receipts share the same restore point; see [backups](BACKUPS.md).

## 7. Back up

```bash
./hive.sh backup --config ~/.config/hive/hive/installation.json --archive first-backup --yes
```

The archive is written to `/opt/hive/backups/first-backup` and verified. From 2.0.2 a backup keeps
the suite serving; `--stopped` stops every service while it runs instead, which is what 2.0.0 and
2.0.1 always do. Copy archives off the host: `./hive.sh backups export first-backup --to
DIRECTORY|USER@HOST:/PATH --encrypt AGE_RECIPIENT` copies every host's part (from
3.15.0), and `"retention": {"backup": {"keep": 7}}` has the daily prune take a backup first;
see [off-host copies](BACKUPS.md#off-host-copies). See [backups](BACKUPS.md) for what is captured,
restores and rehearsals.

Each upgrade keeps its own backup and a restored rehearsal copy. If setup's daily pruning was
declined, enable it later from 3.9.4, and check it at any time:

```bash
./hive.sh backups schedule enable --config ~/.config/hive/hive/installation.json --at 03:40
./hive.sh backups schedule status --config ~/.config/hive/hive/installation.json
```

## 8. Upgrade

Return to the original launcher checkout (from step 1). It can select and retain the new release
controller for you; older tagged controllers may not support `latest`:

```bash
./hive.sh upgrade --config ~/.config/hive/hive/installation.json --release latest
```

After a successful interactive upgrade, Hive offers guided product access setup for an existing
administrator. Accept the offer to choose the account and review its access. If you decline, or
upgrade unattended, run `./hive.sh admin-access setup --release latest` when ready; the setup
checklist keeps the product-access step pending until it is completed. See
[administrator product access](#administrator-product-access).

Whether an upgrade needs `--allow-migrations`, by release (older ones below the table; an upgrade
across several releases needs the flag when any release it crosses does):

<!-- upgrade-matrix:start (generated from deployment/upgrade-matrix.json by scripts/release/upgrade-matrix.mjs --write) -->
| To | From | `--allow-migrations` | Notes |
| --- | --- | --- | --- |
| [3.11.0](../UPGRADING.md#suite-3110-guided-administrator-product-access) | 3.10.0 | No | HiveMem moves to 1.8.0, ChatterMost and its migrator to 0.7.0; other pins and storage formats stay unchanged. |
| [3.11.1](../UPGRADING.md#suite-3111-cindertrace-072) | 3.11.0 | No | Only Cindertrace moves, to 0.7.2; the controller and every other pin stay those of 3.11.0. |
| [3.11.2](../UPGRADING.md#suite-3112-product-maintenance-releases) | 3.11.1 | No | Oathweave 2.3.1, HiveMem 1.8.1, Emberpath 2.5.2, Magnus and its host agent 3.1.2, Ardent Project Studio 0.4.3; no storage format changes. New controller: run it from its own release checkout. |
| [3.12.0](../UPGRADING.md#suite-3120-cindertrace-080-and-the-emberpath-memory-principal) | 3.11.2 | Only when HiveMem has data owned by `hive-router` (an installation migrated from the native Hive Router), which moves to `emberpath` | Cindertrace 0.8.0, HiveXUI 0.10.0, HiveMem 1.9.0, Emberpath 2.5.3, Magnus and its host agent 3.1.3. New controller. |
| [3.12.1](../UPGRADING.md#suite-3121-memory-identity-relink-fixes) | 3.12.0 | No | Every product pin stays that of 3.12.0; new controller. From 3.11.2 straight, the flag of 3.12.0 applies. |
| [3.12.2](../UPGRADING.md#suite-3122-cindertrace-081) | 3.12.1 | No | Cindertrace 0.8.1, with no schema migration; new controller. From 3.11.2 straight, the flag of 3.12.0 applies. |
| [3.12.3](../UPGRADING.md#suite-3123-bounded-container-logs-and-security-updates) | 3.12.2 | No | HiveMem 1.9.1, HiveXUI 0.10.1, Hive Registry 1.3.2, none with a schema migration. Every container gets a bounded Docker log, so the first upgrade to 3.12.3 recreates every container, datastores included; data is kept, but `docker logs` loses the history of each replaced container. New controller. From 3.11.2 straight, the flag of 3.12.0 applies. |
| [3.12.9](../UPGRADING.md#suite-3129-effect-3221-in-the-prisma-based-products) | 3.12.7 | No | The controller is that of 3.12.7; the launcher still runs 3.12.9 from its own release checkout. 3.12.8 was tagged but never published. |
| [3.13.0](../UPGRADING.md#suite-3130-hive-registry-141-and-the-installed-software-view) | 3.12.9 | No | New controller. HiveXUI's Installed software view: before the upgrade add the `hivexui-registry` browser client policy to Oathweave, and after it run `./hive.sh console-clients add`. |
| [3.13.1](../UPGRADING.md#suite-3131-controller-fixes) | 3.13.0 | No | The same products; controller fixes for the rehearsal before an upgrade and for installations migrated from native services. |
| [3.13.2](../UPGRADING.md#suite-3132-console-clients-checklist) | 3.13.0 or 3.13.1 | No | The same products; `post-upgrade` records the browser-clients checklist item when Oathweave already has every client. |
| [3.13.3](../UPGRADING.md#suite-3133-magnus-321) | an earlier 3.13 release | No | Magnus 3.2.1 (server, fleet gateway and host agent); otherwise 3.13.2. |
| [3.13.4](../UPGRADING.md#suite-3134-hive-registry-142) | 3.13.0 or later | No | 3.13.3 with the Hive Registry 1.4.2. |
| [3.13.5](../UPGRADING.md#suite-3135-agent-checklist-item) | 3.13.0 or later | No | The products of 3.13.4; `magnus-agent install` on the Magnus host records the agent checklist item. |
| [3.14.0](../UPGRADING.md#suite-3140-ardent-execution-recovery-lineage-and-artifact-transfer-v2) | any earlier release | Yes | Emberpath 2.6.0's data format, `emberpath-managed-format-3`. Ardent Project Studio 0.5.1 also runs one-way migrations on its first start: keep the pre-change backup. |
| [3.14.1](../UPGRADING.md#suite-3141-agent-model-route-magnus-333-and-zstandard-160) | 3.14.0 | No | Magnus 3.3.3, HiveSkills 1.9.1, Cindertrace 0.8.2 and PostgreSQL images with Zstandard 1.6.0; new controller. Upgrade the Magnus host agent first. |
| [3.14.2](../UPGRADING.md#suite-3142-magnus-335-agent-definitions-and-ardent-321) | 3.14.0 or 3.14.1 | Only when the installation has a suite-managed Magnus (the full profile): one fast, additive Magnus migration | Magnus 3.3.5, agent definitions and Ardent 3.2.1. |
| [3.14.3](../UPGRADING.md#suite-3143-magnus-336-xml-dependency-fixes) | 3.14.2 | No | Magnus 3.3.6. From 3.14.0 or 3.14.1, the flag of 3.14.2 applies. |
| [3.15.0](../UPGRADING.md#suite-3150-product-security-round) | 3.14.0 or later | Yes | Oathweave 2.6.0 (`oathweave-managed-format-2`, one-way) and HiveSkills 1.11.1 (`hiveskills-managed-format-5`) change their data formats; full installations also apply Cindertrace, Embermend and Magnus migrations, and Ardent Project Studio 0.7.0 runs one-way migrations on its first start. ChatterMost moves from 0.7.2 to 0.10.0 directly. The way back is the pre-upgrade backup. Upgrade the Magnus host agent first. |
| [3.15.1](../UPGRADING.md#suite-3151-browser-sign-in-on-every-installation-no-password-relay) | 3.15.0 | No | Oathweave 2.7.0, Emberpath 2.10.0 and HiveXUI 0.14.0 together, none with a data format change; new controller. Run `post-upgrade` afterwards: it adds the browser sign-in settings and turns the Emberpath password relay off. From 3.14.x, the flag of 3.15.0 applies. |
| [3.15.2](../UPGRADING.md#suite-3152-emberpath-client-keys-for-agents-and-step-up-only-before-a-change) | 3.15.0 or 3.15.1 | Only when the installation has a suite-managed Magnus (the full profile): one fast Magnus migration, safe under 3.15.1's Magnus | Emberpath 2.11.0, Magnus 3.5.0, Ardent Project Studio 0.8.0 and HiveXUI 0.15.0: Emberpath client keys for agents, and a step-up only before a change. Install the 3.5.0 Magnus host agent first. From 3.15.0, run `post-upgrade` afterwards (3.15.1's browser sign-in settings); from 3.14.x, the flag of 3.15.0 applies. |
| [3.15.3](../UPGRADING.md#suite-3153-magnus-351-ardent-setup-and-agent-directory-fixes) | 3.15.2 | No | Magnus 3.5.1 (its host agents stage Ardent 3.6.0; no migration) and controller fixes: `ardent setup` checks enrollment first, and agent removal deletes only the directory the installer created. Install the 3.5.1 Magnus host agent first. From 3.15.0 or 3.15.1, the flag of 3.15.2 applies. |
| [3.16.0](../UPGRADING.md#suite-3160-hivecommon-011-across-the-suite) | 3.15.3 | No | Oathweave 2.8.0, Emberpath 2.12.0, HiveXUI 0.16.0, Magnus 3.6.0, Cindertrace 0.11.0, ChatterMost 0.11.0, Emberfold 0.5.1 and Ardent Project Studio 0.9.0 on HiveCommon 0.11, none with a migration; on a `migrate-native` installation the upgrade moves Emberpath's `HIVE_ROUTER_IAM_ISSUER` to `OATHWEAVE_NATIVE_ISSUERS`. Install the 3.6.0 Magnus host agent first. From 3.15.2 or earlier, the flags of the releases in between apply. |
| [3.17.0](../UPGRADING.md#suite-3170-hiveskills-format-6-cindertraces-magnus-inventory-and-embermend-jobsrecover) | 3.16.0 | Yes | Withdrawn, refused from 3.18.0: upgrade to 3.17.1 instead, which pins the same products. HiveSkills 1.12.0 (`hiveskills-managed-format-6`, one-way) changes its data format, and full installations also apply Cindertrace 0.12.0's and ChatterMost 0.12.0's migrations; the way back is the pre-upgrade backup. Oathweave 2.9.0, HiveXUI 0.17.0 (serves `/theme-boot.js`), Magnus 3.7.0, Embermend 0.7.0 and Hive Registry 1.6.1 have none. Install the 3.7.0 Magnus host agent first, then run `post-upgrade` and sign in again for Embermend `jobs:recover`; with an external Magnus, add the printed `SECURITY_INVENTORY_TOKEN_SHA256` to it. From 3.15.3 or earlier, the flags of the releases in between apply. |
| [3.17.1](../UPGRADING.md#suite-3171-environment-values-as-docker-compose-reads-them) | 3.16.0 | Yes | The products of 3.17.0 with a controller that reads environment values as Docker Compose does, double-quoted escaped JSON included, and checks them before anything stops; upgrade to 3.17.1 instead of 3.17.0 (withdrawn with a warning, refused from 3.18.0). HiveSkills 1.12.0's format is one-way, so the way back is the pre-upgrade backup. Install the 3.7.0 Magnus host agent first, then run `post-upgrade`. From 3.15.3 or earlier, the flags of the releases in between apply. |
| [3.17.1](../UPGRADING.md#suite-3171-environment-values-as-docker-compose-reads-them) | 3.17.0 | No | Only the controller changes; every product pin stays that of 3.17.0, and a code-only rollback to 3.17.0 works only while no Embermend grant is written double-quoted (see UPGRADING). |
| [3.18.0](../UPGRADING.md#suite-3180-magnus-400) | 3.17.1 | No | Magnus 4.0.0 (server, fleet gateway and host agent), no migration; every other pin is that of 3.17.1. Install the 4.0.0 Magnus host agent first. A suite-managed Magnus older than 3.7.0 is refused, naming 3.17.1; an IAM-mode Magnus or a JWT_SECRET changed without a restart is refused before anything stops. An external Magnus keeps working on 3.x. |
| [3.18.1](../UPGRADING.md#suite-3181-certificate-refresh-after-the-native-files-are-retired) | 3.17.1 | No | The products of 3.18.0 (Magnus 4.0.0) with its controller fixes: the steps of 3.18.0 apply. Install the 4.0.0 Magnus host agent first. |
| [3.18.1](../UPGRADING.md#suite-3181-certificate-refresh-after-the-native-files-are-retired) | 3.18.0 | No | Only the controller changes: `migrate-native tls-refresh` works after the native files are retired and checks every served certificate. A code-only rollback to 3.18.0 works. |
| [3.18.2](../UPGRADING.md#suite-3182-the-hiveskills-executor-through-oathweave) | 3.17.1 | No | The products of 3.18.0 (Magnus 4.0.0) with the newer controller: the steps of 3.18.0 apply. Install the 4.0.0 Magnus host agent first. |
| [3.18.2](../UPGRADING.md#suite-3182-the-hiveskills-executor-through-oathweave) | 3.18.0 or 3.18.1 | No | Only the controller changes: `hive.sh skills-executor` (migrate, status, rollback) moves HiveSkills's Magnus executor from the static bearer to its Oathweave client when you run it. A code-only rollback works. |
| [3.19.1](../UPGRADING.md#suite-3191-lucent-in-new-agent) | 3.18.0, 3.18.1 or 3.18.2 | No | Install the Magnus 4.1.1 host agent first. HiveXUI 0.18.0, Ardent Project Studio 0.10.0, Ardent 3.7.0 and Emberfold 0.6.0 support the optional Lucent 0.1.0 extension. |
| [3.20.0](../UPGRADING.md#suite-3200-the-cognitive-lab) | 3.18.0, 3.18.1, 3.18.2 or 3.19.1 | No | Magnus 4.2.1 (stages Ardent 3.8.1 and the reviewed Lucent 0.2.2), HiveXUI 0.19.0 and Ardent Project Studio 0.11.0 (the Cognitive Lab), HiveMem 1.13.0, Emberpath 2.13.0 and Emberfold 0.7.0, none with a migration. Install the 4.2.1 Magnus host agent first. |
| [3.20.1](../UPGRADING.md#suite-3201-ardent-thinking-setting-and-the-release-default) | 3.18.0, 3.18.1, 3.18.2, 3.19.1 or 3.20.0 | No | Magnus 4.2.2 (stages Ardent 3.8.2 with the llama.cpp thinking setting; reviewed Lucent 0.2.2) and the controller's default to a newer shared-controller checkout, no migration. |
| [3.20.2](../UPGRADING.md#suite-3202-native-backups-of-lucent-02-profiles) | 3.18.0, 3.18.1, 3.18.2, 3.19.1, 3.20.0 or 3.20.1 | No | Magnus 4.2.3 (stages Ardent 3.8.3, which lets Lucent 0.2 profiles be backed up natively; reviewed Lucent 0.2.2), no migration. |
| [3.21.0](../UPGRADING.md#suite-3210-lucent-030-and-guided-setup-fixes) | 3.18.0, 3.18.1, 3.18.2, 3.19.1, 3.20.0, 3.20.1 or 3.20.2 | No | Magnus 4.3.0 (stages Ardent 3.8.4; reviewed Lucent 0.3.0 with the safety-only screen rubric), HiveXUI 0.20.0, guided-setup fixes and security rebuilds of Oathweave, Emberpath, Embermend, Cindertrace and the ingress, no migration. |
| [3.21.1](../UPGRADING.md#suite-3211-fresh-agent-dependency-report) | 3.18.0, 3.18.1, 3.18.2, 3.19.1, 3.20.0, 3.20.1, 3.20.2 or 3.21.0 | No | Controller fix only (doctor and ardent setup ask Magnus for a fresh agent-dependency report); every product pin is that of 3.21.0, no migration. |
| [3.21.3](../UPGRADING.md#suite-3213-magnus-433-and-security-rebuilds) | 3.18.0, 3.18.1, 3.18.2, 3.19.1, 3.20.0, 3.20.1, 3.20.2, 3.21.0 or 3.21.1 | No | Magnus 4.3.3 (resource enrollment without a console participant, scheduler discovery and historical-mutation fixes) and OpenSSL security rebuilds of every product and datastore image, with ChatterMost 0.12.3 (ws 8.23.0) and HiveXUI 0.20.1; no migration. 3.21.2 was tagged but never published. |
| [3.22.0](../UPGRADING.md#suite-3220-reviewed-agent-workflows-and-studio-schema-17) | 3.21.3 | Only when Studio is installed and its data is on the earlier format | Studio applies schema migrations 13–17. Retain the pre-upgrade backup for rollback. The new Magnus host agent stages Ardent 3.9.0. |
| [3.22.1](../UPGRADING.md#suite-3221-node-unenrollment) | 3.21.3 or 3.22.0 | Only when Studio is installed and its data is on the earlier format | HiveXUI 0.21.1 adds Danger Operations. Magnus 4.4.1 supports unenrolling retired nodes. No migration from 3.22.0. |
| [3.22.2](../UPGRADING.md#suite-3222-oathweave-293) | 3.21.3, 3.22.0 or 3.22.1 | Only when Studio is installed and its data is on the earlier format | Oathweave 2.9.3 stops returning TOTP secrets from its user routes; re-enroll authenticator apps afterwards. No migration from 3.22.0 or 3.22.1. |
| [3.23.0](../UPGRADING.md#suite-3230-product-security-releases-the-oathweave-key-store-and-signed-backups) | 3.21.3, 3.22.0, 3.22.1 or 3.22.2 | Yes | Security releases of every product. Oathweave 2.10.0 migrates its store (the key store, `oathweave-managed-format-3`), and full installations also apply one Magnus 4.5.0 and one Embermend 0.8.0 migration; the way back is the pre-upgrade backup. Backup exports are signed from this release. With an external Magnus, upgrade it to 4.5.0 first. Run `post-upgrade` afterwards for the Magnus 4.5.0 host agent, which stages Ardent 3.10.0. From 3.21.3 with Studio, the upgrade also crosses the Studio schema 17 boundary of 3.22.0. |
| [3.23.1](../UPGRADING.md#suite-3231-magnus-can-renew-hivemem-identities-it-did-not-enroll) | 3.21.3, 3.22.0, 3.22.1 or 3.22.2 | Yes | The upgrade to 3.23.0 and this release in one step: everything in the notes for 3.23.0 applies (Oathweave's key store migration, one Magnus and one Embermend migration on full installations, the pre-upgrade backup as the way back), and `post-upgrade` installs the Magnus 4.5.1 host agent. |
| [3.23.1](../UPGRADING.md#suite-3231-magnus-can-renew-hivemem-identities-it-did-not-enroll) | 3.23.0 | No | HiveMem 1.15.0 and Magnus 4.5.1: Magnus can renew the HiveMem identity of an Ardent profile it did not enroll, once a HiveMem administrator assigns it. No migration and no setting change; the controller is that of 3.23.0. Run `post-upgrade` afterwards for the Magnus 4.5.1 host agent, which differs from 4.5.0 in its version only. |
| [3.23.2](../UPGRADING.md#suite-3232-merge-an-old-hivemem-identity-into-a-live-one) | 3.21.3, 3.22.0, 3.22.1 or 3.22.2 | Yes | The upgrade to 3.23.0 and this release in one step: everything in the notes for 3.23.0 applies (Oathweave's key store migration, one Magnus and one Embermend migration on full installations, the pre-upgrade backup as the way back), and `post-upgrade` installs the Magnus 4.5.1 host agent. |
| [3.23.2](../UPGRADING.md#suite-3232-merge-an-old-hivemem-identity-into-a-live-one) | 3.23.0 or 3.23.1 | No | HiveMem 1.15.1: `rename-agent` can merge an old identity into a live one, keeping the live one's credentials, and move the merged records to its workspace. No migration and no setting change; the controller is that of 3.23.1. From 3.23.0, run `post-upgrade` afterwards for the Magnus 4.5.1 host agent. |
| [3.23.3](../UPGRADING.md#suite-3233-status-and-doctor-on-a-long-registry-history) | 3.21.3, 3.22.0, 3.22.1 or 3.22.2 | Yes | The upgrade to 3.23.0 and this release in one step: everything in the notes for 3.23.0 applies (Oathweave's key store migration, one Magnus and one Embermend migration on full installations, the pre-upgrade backup as the way back), and `post-upgrade` installs the Magnus 4.5.1 host agent. |
| [3.23.3](../UPGRADING.md#suite-3233-status-and-doctor-on-a-long-registry-history) | 3.23.0, 3.23.1 or 3.23.2 | No | A controller fix: `status` and `doctor` no longer stop with `jq: Argument list too long` once the Hive Registry's product list passes 128 KiB. Every product pin is that of 3.23.2; no migration and no setting change. From 3.23.0, run `post-upgrade` afterwards for the Magnus 4.5.1 host agent. |
| [3.24.0](../UPGRADING.md#suite-3240-pruned-migration-copies-and-larger-registry-answers) | 3.21.3, 3.22.0, 3.22.1 or 3.22.2 | Yes | The upgrade to 3.23.0 and this release in one step: everything in the notes for 3.23.0 applies (Oathweave's key store migration, one Magnus and one Embermend migration on full installations, the pre-upgrade backup as the way back), and `post-upgrade` installs the Magnus 4.5.1 host agent. |
| [3.24.0](../UPGRADING.md#suite-3240-pruned-migration-copies-and-larger-registry-answers) | 3.23.0, 3.23.1, 3.23.2 or 3.23.3 | No | Hive Registry 1.8.1 and a controller that prunes old product migration copies and passes large Registry and diagnostics data through files. No migration and no setting change. From 3.23.0, run `post-upgrade` afterwards for the Magnus 4.5.1 host agent. |
| [3.25.0](../UPGRADING.md#suite-3250-scale-fixes-for-hive-products) | 3.21.3, 3.22.0, 3.22.1 or 3.22.2 | Yes | Crosses the 3.23.0 Oathweave key-store migration. Embermend and ChatterMost apply paging indexes when installed. Upgrade external Oathweave verifiers first. |
| [3.25.0](../UPGRADING.md#suite-3250-scale-fixes-for-hive-products) | 3.23.0, 3.23.1, 3.23.2, 3.23.3 or 3.24.0 | Only when suite-managed Embermend or ChatterMost is selected | Upgrade external Oathweave verifiers first. Run post-upgrade for the Magnus 4.5.2 host agent. |
| [3.25.1](../UPGRADING.md#suite-3251-ingress-node-runtime-and-magnus-453) | 3.25.0 | No | Ingress 2.0.9, Registry 1.8.3 image 2.0.22, and Magnus 4.5.3. Run post-upgrade for the host agent. |
| [3.25.2](../UPGRADING.md#suite-3252-magnus-454-and-optional-hermes-health) | 3.25.1 | No | Magnus 4.5.4 makes Hermes CLI health checks opt-in. Run post-upgrade for the host agent. |
<!-- upgrade-matrix:end -->

Use an exact version instead of `latest` to review and apply a specific release. Existing
PostgreSQL stores need explicit migration approval when moving from 2.x to 3.6.0, and so do
existing Emberpath and HiveSkills stores when moving from a release before 3.4.0 (see
[UPGRADING](../UPGRADING.md#suite-34-emberpath-and-hiveskills-data-formats)) and an existing
Embermend store when moving from a release before 3.6.0 (see
[UPGRADING](../UPGRADING.md#suite-36-the-setup-checklist-and-an-embermend-migration)), and an
installation that runs Magnus when moving from a release before 3.8.0 (see
[UPGRADING](../UPGRADING.md#suite-380-magnus-node-credentials-and-product-security-updates)),
every installation when moving to 3.14.0 or later from an earlier release, and every
installation when moving from a release before 3.23.0 to 3.23.0 or later (see
[UPGRADING](../UPGRADING.md#suite-3230-product-security-releases-the-oathweave-key-store-and-signed-backups)):

```bash
./hive.sh plan --config ~/.config/hive/hive/installation.json --release 3.25.2 --allow-migrations
./hive.sh upgrade --config ~/.config/hive/hive/installation.json --release 3.25.2 --allow-migrations
```

An installation that runs Magnus moves from 3.8.1 to 3.9.0 or later, which pin Magnus 3 or later
(node keys only), without an additional flag. Later upgrades through 3.14.0 also need no flag
for this change. First give every Magnus node its key. The upgrade checks the running Magnus
before it changes anything and stops while a node would be locked out, naming the blockers
and the ways out; see
[UPGRADING](../UPGRADING.md#suite-390-magnus-301-node-keys-only) for the order, server first, then
agents.

The upgrade prints its plan, takes a verified pre-change backup and rehearses data changes on a
copy. From 3.9.3, `./hive.sh backups list` shows the kept backup and rehearsal pairs and why, and
`./hive.sh backups prune` previews what the [retention rules](BACKUPS.md#retention) would remove;
automatic pruning after an upgrade is off unless the installation enables it. From
3.9.4, `./hive.sh backups schedule enable` prunes them every day instead; see
[daily pruning](BACKUPS.md#daily-pruning). From 3.9.5, only the newest passed rehearsal keeps its
full restored copy; the others keep their evidence and their backups stay restorable (see
[restored copies](BACKUPS.md#restored-copies)). The UI is unavailable while its services and stores are stopped or migrated; duration
depends on the data and index rebuilds. After upgrading, switch to the retained checkout the
launcher printed. `./hive.sh rollback` can return to a compatible storage format. The PostgreSQL collation
transition introduced in 3.0.0 refuses code-only rollback: recovery requires the verified
original-state backup and write reconciliation. Read the release notes,
[advisory remediation](../docs/ADVISORY_REMEDIATION.md#postgresql-needs-a-separate-migration-proof)
and [UPGRADING](../UPGRADING.md) first.

The installation file keeps the release it was installed with, and an upgrade does not rewrite
it. From 2.0.3, a checkout uses its own signed release when the file names one this controller
cannot run, and says so (`Hive: using release X.Y.Z, which this checkout's controller installs`),
so `backup`, `upgrade` and `rollback` work from the new checkout without options. `--release`
chooses another release, and `--manifest` uses that manifest's version. Earlier controllers need
`--release X.Y.Z`, or `"release"` set in the file, or they refuse with `Signed release requires
different controller source`. Starting with 2.4.2, a successful upgrade refreshes an
existing local Hive certificate-renewal service to its verified controller checkout.

A checkout that cannot run the installation's release at all, such as a clone of the main branch
that guided setup started from, hands every command except `install`, `init`, `plan`, `upgrade`
and `rollback` to the controller that installed the installation, the one the
[`hive` command](README.md#the-hive-command) runs, and says so (`Hive: installation hive runs
release X.Y.Z; using the controller that installed it`). Before, such a checkout refused with
`Signed release requires different controller source`.

When two releases share the same controller source, a checkout of the newer release tag uses its
own release for every command except `rollback`, and says so, so `post-upgrade`, `magnus-agent`,
`doctor` and `backup` follow the release now installed. Before 3.20.1 such a checkout retained the
older release named in the file, and later commands needed `--release`. A `rollback` keeps the
file's release as its default target. Certificate renewal uses a unique matching release tag in
this case, so its receipt follows that checkout.

Then finish maintenance from the retained release checkout with the individual commands:

```bash
./hive.sh magnus-agent status --config ~/.config/hive/hive/installation.json --release 3.25.2
./hive.sh magnus-agent install --config ~/.config/hive/hive/installation.json --release 3.25.2
./hive.sh console-clients add --config ~/.config/hive/hive/installation.json --release 3.25.2
./hive.sh doctor --config ~/.config/hive/hive/installation.json --release 3.25.2
```

Run the Magnus commands only when this installation hosts Magnus and has a host agent to update;
run `console-clients add` when it hosts Oathweave: it adds missing browser sign-in settings and
HiveXUI browser clients ([browser sign-in settings](FULL.md#browser-sign-in-settings)).
`magnus-agent install` updates the package while preserving the node's existing enrollment scope.
Full-node enrollment is a separate authorization through `magnus-agent enroll`; a package update
must not enable commands, cron or web terminals on an intentionally limited node. See
[Magnus host agents](FULL.md#magnus-host-agents) for enrollment review and other hosts.
With a release that pins Magnus 3.0.0 or later, such as 3.14.0, which accepts node keys only, an
agent that already has a key keeps it and is not re-enrolled, an agent without one is enrolled with
a one-time token, and no fleet-wide node secret is copied to agents (see
[node keys](FULL.md#node-keys); under a release that pins Magnus 2.10.x an existing agent binds its
own key automatically instead); `./hive.sh post-upgrade` then lists any blockers from Magnus's fleet summary
(see [Upgrading](../UPGRADING.md#magnus-300-node-keys-only)).

Update Ardent packages in HiveXUI under Magnus > Ardent > Installations: stop running profiles,
choose Update package, then start them again. `./hive.sh post-upgrade` asks Magnus, read only,
whether any installation is behind the Ardent version its node agent stages: it names those, and
records `ardent-packages-updated` as done once none is (also when the upgrade changed nothing for
Ardent). With an external Magnus it asks through Ardent Project Studio's service identity, so
without Studio record it yourself with `./hive.sh setup done ardent-packages-updated`. The
controller never runs Update package itself: Magnus refuses it while a profile runs, so it means
stopping agents people use, and an extension's peer pins are proven only by the install. Update agents on other fleet hosts separately,
and check certificate renewal when nothing renews the certificate.

From the Hive Registry 1.3.0, the upgrade records these steps in the
[setup checklist](FULL.md#setup-checklist), and `./hive.sh post-upgrade` marks each one it
completes as done; `./hive.sh status` lists what is still pending.

**Published controller compatibility:** releases 3.2.0 and 3.2.1 include `post-upgrade`, but on a
single-host installation that command can request full-node enrollment. Use the individual
commands above when maintaining a limited or Ardent-only node. The scope-preserving
`post-upgrade` fix in 3.2.2 and later uses `magnus-agent install` for all
package updates and `console-clients add` for missing clients. Each change asks for confirmation
(from 3.13.2, `console-clients add` asks only when a client or permission is missing);
`--yes` confirms these maintenance steps and does not authorize full-node enrollment.

## 9. Keep the certificate current

The installer copies the certificate into the ingress, so a renewed certificate needs installing.
`./hive.sh tls-refresh` does that: it checks the files at the paths you gave during setup,
copies them into the ingress, records them for later runs and restarts only the ingress. When
nothing changed it does nothing. The previous files are kept as `console.crt.previous` and
`console.key.previous` in `/opt/hive/config/.initializer`.

```bash
./hive.sh tls-refresh --config ~/.config/hive/hive/installation.json
```

For a Tailscale certificate, `schedule` does it all weekly from a systemd timer: it refreshes the
certificate with `tailscale cert`, then runs `tls-refresh` from this checkout as the account that
owns the configuration.

```bash
sudo ./scripts/console-certificate.sh schedule --config ~/.config/hive/hive/installation.json
```

The timer runs as root from a checkout your account owns. `schedule` therefore records the
SHA-256 of every controller file of that checkout in the root-owned
`/etc/systemd/system/hive-console-certificate.sha256`, and the service checks the checkout against
that record before each run: after any change to those files the renewal fails without running
anything from the checkout, and `journalctl -u hive-console-certificate.service` names the file.
Keep the release checkout unchanged. After a deliberate change, run `schedule` again.

Tailscale certificates last 90 days, and `tailscale cert` returns a new one as expiry nears.
`sudo ./scripts/console-certificate.sh renew --config FILE` runs the same step once. For a
certificate you renew another way, add `--no-tailscale`, or run `tls-refresh` from your ACME
client's deploy hook. Run these on the console host. Successful upgrades refresh an
existing matching Hive service automatically, preserving its renewal options and timer state. They
do not create or enable a timer. Customized or unsafe service files remain unchanged and produce a
review message; manage those through your existing service configuration.
For unattended upgrades, this refresh uses the console host's configured owner-only
`sudoPasswordFile`; otherwise it uses the account's normal sudo authorization.

## 10. Optional: add this host to the Magnus fleet

With the full profile and a port for Magnus host agents, one command installs the Magnus agent on
this host, waits for Magnus to accept its first heartbeat and, with the web terminal, approves
the host's SSH key so a terminal opens at once:

```bash
./hive.sh magnus-agent install --config ~/.config/hive/hive/installation.json
```

It asks before installing Node.js 24 from NodeSource when the host has no suitable Node.js, and
asks for your sudo password, as the agent runs as a root service. With a Magnus that has per-node
credentials, the new agent also gets its own node key with a one-time enrollment token, and the
command ends by printing the key's fingerprint. With Magnus 3.0.0 or later the token is the only
way in: the agent gets no fleet-wide node secret, and the command stops before changing anything
when no token can be issued. See [installing the agent](FULL.md#installing-the-agent).

## Firewall and ports

The suite publishes only the console listener. Docker inserts its own firewall rules, so a port
it publishes is reachable on the bind address even when ufw would block it: ufw does not protect
it. Choose the bind address on purpose. To check what is listening:

```bash
sudo ss -lntp 'sport = :443'
```

## Managing the host from another machine

`hive.sh` can also run on a controller, such as a laptop, that reaches the host over SSH. The
controller needs only the tools, not Docker:

```bash
sudo ./scripts/install-prerequisites.sh --controller     # on the controller
sudo ./scripts/install-prerequisites.sh --directory /opt/hive    # on the host, as above
```

`hive.sh` runs SSH with `BatchMode=yes` and `StrictHostKeyChecking=yes`, so first make sure this
works without a prompt, with a key and a known host key:

```bash
ssh -o BatchMode=yes -o StrictHostKeyChecking=yes deploy@hive.example.com true
```

Answer `deploy@hive.example.com` to *Host SSH target*. The next question asks for an SSH
configuration file: leave it blank when that `ssh` command works as it is, or give an owner-only
`ssh_config` (mode 0600) with a `Host` block naming the `IdentityFile`. The certificate, key and
installation directory are paths on the host. Before the plan, `hive.sh` connects to the host and
checks that it can create the installation directory there.

When the account needs sudo on the host (it is not UID 1000 in the `docker` group), add an
owner-only file holding its sudo password to `hosts.control` in the installation file, then
continue with `./hive.sh install --config FILE`. Commands on the host then run as root, and the
installation directory is owned by root:

```json
"sudoPasswordFile": "/path/to/sudo-password"
```

## Create an Ardent assistant

From suite 3.10.0, finish host-agent enrollment, then run
`./hive.sh ardent setup`. Guided local setup offers this too. Provide your OpenAI-compatible
model endpoint and model name (when the endpoint advertises a single model, setup offers it); the
endpoint must not require an API key. Hive installs the
verified staged Ardent package and creates the default `assistant` profile with HiveMem, starts
it and tests a real model response. It does not install a model server.

Use `./hive.sh ardent status` to see progress, `./hive.sh ardent check` to test the connection
again, or `--profile NAME` for a different new profile. Existing profiles are preserved. See
[the full setup and recovery instructions](FULL.md#create-an-ardent-assistant).

`ardent setup` creates the assistant without the optional Lucent extension. To try Lucent, create
another agent with **Magnus > Ardent > New Agent**, select **Enable Lucent** on its Model step, and
choose its mode in Studio's **Cognitive Lab**; it starts off. See [Lucent](FULL.md#lucent-optional).

## When something goes wrong

| Message | What to do |
|---|---|
| `... must be a canonical absolute path that ... can create or write` | Create the directory for your account, as the message shows, or with `sudo ./scripts/install-prerequisites.sh --directory /opt/hive` |
| `Installation ... already has a configuration` | Answer `yes` to continue with it, or choose another installation name |
| `permission denied while trying to connect to the docker API` | After manual preparation, your shell does not have the new `docker` group yet: log out and back in, then run `./scripts/install-prerequisites.sh --check`. Guided setup continues in a shell with the new membership by itself |
| `Required tool missing on this host: ...` | Run `sudo ./scripts/install-prerequisites.sh` on that host, then `./scripts/install-prerequisites.sh --check` |
| `incomplete-transaction` from `doctor`, or `A different transaction requires recovery` | A command stopped part-way. Repeat exactly the same command; see [when a command stops](README.md#when-a-command-stops-transactions-and-recovery) |
| `Requested HTTPS port is already occupied` | Something else listens on the port: `sudo ss -lntp 'sport = :443'`. Stop it or choose another port |
| `Console certificate and private key do not match`, or `... is not valid for NAME` | Check the files with `./scripts/console-certificate.sh check --cert FILE --key FILE --name NAME` |
| `Permission denied (publickey,password)`, or `Host control is not ready` | The controller's SSH key or host key is not accepted; see [Managing the host from another machine](#managing-the-host-from-another-machine) |

For later upgrades, database schemas are checked separately from storage-format compatibility.
If a check reports pending product migrations, review and apply with `--allow-migrations`;
verification and migration run on restored copies before the live stores. See
[Upgrading product schemas](FULL.md#upgrading-product-schemas).
