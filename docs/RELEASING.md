# Releasing the Hive suite

A suite release is a signed manifest that pins the exact images `hive.sh` installs. Suite versions
start at 2.0.0 and use tags `vX.Y.Z`. The `v1.Y.Z` tags belong to the retired npm 1.x line; a
suite release publishes nothing to npm.

## What a release contains

| File | Meaning |
|---|---|
| `releases/X.Y.Z.inputs.json` | The product image tags and versions of this release, and the service owner |
| `releases/X.Y.Z.json` | The manifest: every component, network, datastore, storage format, initialization contract and catalog entry, images pinned by digest, and `controllerSHA256` |
| `releases/X.Y.Z.json.sig` | Detached Ed25519 signature of the manifest bytes |
| `releases/X.Y.Z.reviewed-extensions.json`, `.json.sig` | Optional: the [signed reviewed-extension list](#the-signed-reviewed-extension-list) the Magnus node agents install, and its detached signature. The manifest pins its SHA-256 |
| `trust/publisher.pub` | The publisher's public key |

The service contracts come from `scripts/suite/release-contracts.mjs` and the catalog from
`scripts/suite/suite-catalog.json`. A catalog entry's `capabilities` name the first product version
that serves each one (`since`); a manifest carries a capability only for a component pinned at that
version or newer, so set `since` when the product release that serves it is published. Suite 3.5.0 is the first release to
carry one (`events.v1` from Magnus 2.8.0, Cindertrace 0.5.0, HiveSkills 1.6.0 and Embermend 0.2.0).
In the same way, `hive_audit_collection_releases` in `scripts/suite/audit-collection.sh` names the
first version of Cindertrace, HiveMem, HiveSkills, Ardent Project Studio and Embermend that collects
or serves the suite audit export; `null` configures nothing for that product. Set each one in the
release that first pins it. That file is a controller runtime file, so this changes the controller
digest. The developer proofs build their manifests from the same code,
so a release ships the contracts they exercised. `controllerSHA256` is the digest of the controller
runtime files (`hive_runtime_files` in `scripts/suite/controller.sh`); `hive.sh` refuses the manifest
when run from any other controller source, so install from a checkout of the release tag.
For the same reason `build-suite-manifest.mjs --version X.Y.Z --check` reproduces an older
release's bytes only from the controller source of that release's tag.

## Steps

1. **Release the products.** Each product repository publishes its own multi-architecture image
   from its own version tag. Record the exact tags in `releases/X.Y.Z.inputs.json`. The input file
   lists the platforms each image must provide. Use `ghcr.io/hivemagnus` for new images and
   confirm the exact digest is available anonymously before signing. Set `"datastoreProfile"`
   to the newest profile in `DATASTORE_RELEASE_PROFILES` (`scripts/suite/release-contracts.mjs`).
   It selects the reviewed Redis,
   Qdrant and PostgreSQL tags; older inputs retain their historical pins, and
   `DATASTORE_PROFILE_LAST_RELEASE` refuses a superseded profile in any release after the last one
   allowed to select it. A profile that changes a storage format (as the PostgreSQL collation
   migration of `runtime-2026-11-pg1712-xslt` did) requires the normal backup and rehearsal
   workflow and an UPGRADING note; the [datastore profile history](#datastore-profile-history)
   records why each profile exists.
   `DATASTORE_PROFILE_LAST_RELEASE` names the last suite release that may select each superseded
   profile; a later release that names one is refused, so a new datastore profile is adopted by the
   next release.
   A product version that changes its own data format needs an entry in `PRODUCT_FORMATS` in
   `scripts/suite/release-contracts.mjs` before its first suite release. The builder then
   declares the storage transition and the product's `migrate` command for every release
   pinning that version or newer, so the upgrade requires `--allow-migrations` and the
   controller rehearses and runs the migration. Emberpath 2.2.0 and HiveSkills 1.5.0 are the
   first such versions.
   Oathweave has no format number of its own: its format is the list of migrations it has applied,
   and every Oathweave refuses a database with a migration it does not know. So each Oathweave
   release that adds a migration needs the next `oathweave-managed-format-N` entry (2.5.0 and
   2.10.0 so far), or an upgrade into it leaves Oathweave stopped with the migration pending.
   A product with a signed `initialization` (Magnus, Cindertrace, Embermend) needs no entry for a
   new database migration: the upgrade runs its exact verifier on the restored copy and, when
   that finds the migration pending, requires `--allow-migrations` and runs the product's
   `migrate` command. Embermend 0.3.0 in suite 3.6.0 is the first such migration.
   A Magnus major that sets `minUpgradeFrom` or removes settings in its own release manifest
   (`release/X.Y.Z.json` in the Magnus repository) needs an entry in `MAGNUS_UPGRADE_CONTRACTS`
   in `scripts/suite/release-contracts.mjs` before its first suite release. Every manifest
   pinning that Magnus or a later one then carries `components.magnus.upgrade`: the controller
   refuses an upgrade or a rollback into it from a suite whose running Magnus is older than
   `minUpgradeFrom` (before the plan, and again on the Magnus host before anything stops), and the
   upgrade removes the listed settings from Magnus's environment after its pre-change backup.
   Magnus 4.0.0 is the first (from 3.7.0). Say so in the release's `deployment/upgrade-matrix.json`
   row too: its `from` names the releases that pin a Magnus it upgrades from and are not withdrawn
   (for Magnus 4.0.0, 3.17.1).
   Product versions that work only together are refused apart by the manifest builder
   (`scripts/release/build-suite-manifest.mjs`, beside the Embermend and Magnus bridge check): an
   Emberpath after 2.13.2 or an Ardent Project Studio after 0.12.0 needs Oathweave 2.10.0 or
   newer; that Studio also needs Magnus 4.5.0 or newer, and Magnus 4.5.0 or newer needs that
   Studio; and a controller whose ingress allows the captured-skill review routes needs Magnus
   4.5.0 or newer. Add a line there when a product release states such a requirement.
   Optional products (`OPTIONAL_PRODUCTS` in `scripts/suite/release-contracts.mjs`) are offered
   only when the inputs name their image and no profile selects them. Ardent Project Studio is
   one: after its first image is published, add
   `"ardentstudio": {"image": "ghcr.io/cheftaco/ardent-studio:X.Y.Z", "version": "X.Y.Z", ...}`,
   with a Magnus that links service identities and an Oathweave with browser-issued machine
   clients.
2. **Publish the suite images.** The Hive Registry, the ingress and the hardened datastores are built
   from this repository; `deployment/images.json` gives each one's version and base.
   Merge the release candidate to `main`, then run *Actions > Suite release > Run workflow* on
   `main` with `image` set to `all` (or one `NAME:VERSION`) and `dry_run` off. It builds and executes
   both architectures on matching native runners, reuses the validated build caches, then publishes each image with provenance, an SBOM and an attestation. An
   existing tag is never rebuilt: a changed image takes a new version in `deployment/images.json`.
   The registry and ingress tags named in the inputs file, and the datastore digests in
   `scripts/suite/release-contracts.mjs`, must match what was published.
3. **Build the manifest.** With every controller runtime change committed:

   ```bash
   node scripts/release/build-suite-manifest.mjs --version X.Y.Z
   ```

   It resolves every tag to its index digest, checks the platforms and writes `releases/X.Y.Z.json`.
   Images that are not public yet need `docker login ghcr.io` first.
   With `reviewedExtensions` in the inputs it also writes `releases/X.Y.Z.reviewed-extensions.json`
   and pins it in the manifest (see [below](#the-signed-reviewed-extension-list)).
4. **Sign it** offline, on the machine that holds the publisher key. Sign the manifest, and the
   reviewed-extension list when the release has one, each with its own detached signature:

   ```bash
   openssl pkeyutl -sign -inkey PUBLISHER_KEY -rawin -in releases/X.Y.Z.json -out releases/X.Y.Z.json.sig
   openssl pkeyutl -sign -inkey PUBLISHER_KEY -rawin -in releases/X.Y.Z.reviewed-extensions.json -out releases/X.Y.Z.reviewed-extensions.json.sig
   ```

5. **Check it** exactly as an installer will:

   ```bash
   scripts/release/check-suite-release.sh X.Y.Z --registry
   ```

   This verifies the signature, rebuilds the manifest from its pinned digests and compares the bytes,
   runs `hive.sh plan` (the controller's own `hive_manifest` checks) for the core and full
   profiles, and with `--registry` resolves every pinned digest. For a release with a
   reviewed-extension list it also checks the list's signature, SHA-256 and version against the
   manifest, and with `--registry` that every entry's `integrity` is the one npm publishes.
   Then run the image gate, `HIVE_IMAGE_SECURITY_MODE=all scripts/release/scan-suite-images.sh releases/X.Y.Z.json`. It requires
   that no pinned image, on either architecture, has a CRITICAL or HIGH finding, including
   unfixed findings, when `HIVE_IMAGE_SECURITY_MODE=all` is set. New tagged releases enforce
   this full policy automatically. Exceptions go in `deployment/trivy/IMAGE.trivyignore.yaml`, one advisory per entry
   with its justification and an `expired_at` date, after which the finding is reported again and
   must be re-reviewed. Keep the unfiltered reports and document every accepted scoped exception.
   After publication, the *Published image re-scan* workflow (`image-rescan.yml`) re-scans the
   newest published release daily with that day's Trivy database and opens or updates an issue when
   a HIGH or CRITICAL finding appears.
   The scan script downloads the Trivy vulnerability database into its cache directory
   (`TRIVY_CACHE_DIR`, default `~/.cache/hive-trivy`) at most once per UTC day. It downloads again
   when the cached build is more than 24 hours old, because Trivy publishes a new database daily.
   Every scan of both architectures reuses that database with `--skip-db-update`.
   The script fails closed, scans nothing and says why when the database was downloaded more than
   24 hours ago or built more than 48 hours ago (an upstream publication that is a day late).
   In CI, the release job and the daily re-scan share the database through an Actions cache keyed
   by the UTC date.
6. **Commit and tag.** Commit the manifest, the signature and any documentation, and let CI pass
   on `main`. The documentation includes a row for the release in `deployment/upgrade-matrix.json`
   (whether it needs `--allow-migrations`, from which releases, and its UPGRADING anchor), then
   `node scripts/release/upgrade-matrix.mjs --write` to regenerate the table in
   `deployment/QUICKSTART.md`; `npm run check:release-docs` fails without the row or with a stale
   table.
   Controller, script and workflow changes can merge first in their own pull requests.
   A pull request that only adds the new `releases/X.Y.Z.*` files and changes `CHANGELOG.md`,
   `UPGRADING.md`, the README and deployment guides, `docs/**/*.md` and
   `deployment/upgrade-matrix.json` is a *release pull request*: CI runs every source test,
   `check:release-docs` and `scripts/release/check-suite-release.sh X.Y.Z` for each new release,
   but not the recovery corpus, which the tag workflow runs anyway before it publishes the release
   (see [docs/ci-recovery.md](ci-recovery.md#coverage-selection)). Anything else in it runs the
   whole CI. What blocks publication is the release-candidate lab run before tagging (an upgrade
   of a real installation to the candidate) and, in the tag workflow, the full recovery corpus,
   the signed manifest checks and the image security gate; the upgrade round trips below run only
   after the release is published. Then push the tag `vX.Y.Z` on that commit of `main`; the workflow refuses a tag whose
   commit is not on `main`, and a release without notes under `## [X.Y.Z]` in `CHANGELOG.md`. The *Suite release* workflow checks the tagged tree again
   and checks every pinned digest against the published tag named in the inputs file. Then it publishes the GitHub
   release with the manifest, the signature and the publisher key attached. Its last job runs the
   [release upgrade round trip](../.github/workflows/release-upgrade.yml) for the published
   release: installed from the release before it with that release's controller, upgraded with
   `--allow-migrations` by the new one, checked, and rolled back, for the core and full profiles.
   A failure there does not withdraw the release; review it before announcing the release.
7. **Make new packages public.** A first push to GitHub Container Registry creates a private
   package. Set every new package to public before announcing the release.

## The signed reviewed-extension list

A Magnus node agent installs an Ardent extension in place only when the extension is on its
reviewed list. Each agent ships a built-in list. A suite release can deliver a newer list
without a Magnus release, so a reviewed extension patch needs only a suite release. The list is a
file of its own, signed with the suite publisher key:

```json
{"schema":1,"version":4,"issued":"2026-12-01T00:00:00Z","entries":[
  {"name":"@hivemagnus/lucent","version":"X.Y.Z","core":"ARDENT_X.Y.Z","integrity":"sha512-...","packageTreeSha256":"<64 hex>"}]}
```

- `version` is a positive integer that never decreases from one suite release to the next. The
  builder refuses a lower one, and refuses the same version with different bytes.
- `issued` is ISO-8601 UTC.
- Each entry names an exact extension version, the exact Ardent `core` it was reviewed with,
  its npm `integrity` and its installed-tree digest.

**Inputs.** `releases/X.Y.Z.inputs.json` names the list as `"reviewedExtensions"`, in one of
two forms:

- a path, relative to the inputs file, to a complete list document, whose bytes are used
  unchanged
- inline `{"version": N, "issued": "...", "entries": [...]}`. When `issued` is left out, the
  build time is used, so give it for a reproducible rebuild.

The list needs a pinned `magnusAgent`.

**Build.** `build-suite-manifest.mjs` writes `releases/X.Y.Z.reviewed-extensions.json` and pins
`components.magnus.reviewedExtensions: {"version": N, "sha256": "<list SHA-256>"}` in the signed
manifest. `--check` reads the committed list and never rewrites it. Sign both files (step 4).

**Release assets.** The *Suite release* workflow attaches the list and its signature to the
GitHub release.

**Install.** `hive.sh magnus-agent install` and the `post-upgrade` agent step handle the list
like this:

1. They verify the list's SHA-256 against the manifest, and its signature against the
   release's publisher key. A missing or changed list, or a bad or missing signature, stops the
   command before any host changes.
2. They copy the list and its signature to the node.
3. On the node, they run the agent's own command as root (the command needs root; the
   agent's service keeps its own account and environment):

   ```bash
   magnus-agent reviewed-extensions install --file FILE --signature FILE.sig
   ```

   The agent verifies the signature again with the publisher key built into it. When the agent
   refuses the list (its signature does not verify with that key, or its version is lower than
   the installed one), the command fails with a clear error after the agent itself is settled,
   and the node keeps its previous reviewed pins.
4. `post-upgrade` gives an agent that already runs the pinned version only the list. For fleet
   hosts, use `hive.sh magnus-agent reviewed-extensions --host TARGET`.
5. An agent that has no `reviewed-extensions install` command (one from before that Magnus
   release) is skipped, with a note: it keeps its built-in list.

Hive never writes a list the agent has not verified itself.

**Standalone Magnus.** Without Hive, download `X.Y.Z.reviewed-extensions.json` and
`X.Y.Z.reviewed-extensions.json.sig` from the suite release. On each node, as root, run:

```bash
magnus-agent reviewed-extensions install --file X.Y.Z.reviewed-extensions.json --signature X.Y.Z.reviewed-extensions.json.sig
```

**Rollback.** Rolling back to an older suite leaves the installed list in place.

- A controller from before the list (3.20.x and earlier) does not know the field and changes
  nothing.
- A newer one hands the older release's list to the agent, which keeps the higher version it
  has and refuses the lower one. `magnus-agent install` and `reviewed-extensions` then fail with
  that refusal, and the agent keeps the higher list.
- To really go back to a lower list, an operator runs the agent's command with
  `--allow-rollback`.
- A suite release without the field (3.20.x and earlier) behaves exactly as before.

## Withdrawing a release

A signed release that must not be used, such as one tagged but never published or one with a
defect that later releases fix, is withdrawn by the next release. Its inputs list it:

```json
"withdrawn": [
  { "version": "3.12.8", "action": "refuse", "reason": "Tagged but never published", "replacement": "3.12.9" }
]
```

`build-suite-manifest.mjs` copies the list into the signed manifest, sorted, after checking that
each version is an earlier signed release in `releases/`, the action is `refuse` or `warn`, the
reason is one line of at most 300 characters and a replacement is later. The list is cumulative:
the build fails when it drops an entry of the newest earlier manifest. The launcher reads the
newest manifest in its own checkout whose signature verifies. Before `plan`, `install`, `init`,
`upgrade` or `rollback` it refuses a `refuse` release and warns about a `warn` one, whichever way the
release was chosen: `--release` (exact, or `latest` except for `rollback`, checked before the
launcher fetches that release's controller), a custom `--manifest` with or without `--release` (the
signed manifest must name that release), or neither (the installation file's release or the
checkout's own). The controller makes the check after it has selected the release, so no path
skips it. `HIVE_ALLOW_WITHDRAWN_RELEASE=X.Y.Z` runs exactly that refused release, for a recovery that
needs it. Other commands (`backup`, `status` and the rest) are not affected, so an installation that
runs a withdrawn release can still be backed up and upgraded away. A withdrawal reaches a controller
with the release that carries it: a checkout of an older release, including the withdrawn release
itself, does not know it. A `rollback` still runs in the controller of the checkout it is started
from, as before; the launcher never fetches another release's controller for it.

## The publisher key

The key is an Ed25519 key in PEM form, created with `openssl genpkey -algorithm ED25519`. Its public
half is `openssl pkey -in KEY -pubout`. The private key never enters a repository, a CI secret or a
release; signing happens offline and CI only verifies. Each release's notes give the key's
fingerprint, the SHA-256 of the DER public key:

```bash
openssl pkey -pubin -in trust/publisher.pub -outform DER | sha256sum
```

### Rotating the key

A rotated key ships in a new release together with a rotation statement signed by the key it
retires. Launchers trust a release key that differs from their own only through those statements:

- **Newer releases from an older checkout.** The launcher follows `trust/rotations/NNNN.json`
  statements from its own key, each verified with the key it retires, until it reaches the
  release's `trust/publisher.pub`. The release must not be older than the statement's
  `firstRelease`.
- **Older releases (rollback) from a newer checkout.** A retired key is trusted only through the
  launcher checkout's own statements, and only for releases before the `firstRelease` of the
  statement that retired it. A downloaded release can never extend a retired key's validity, so
  a leaked retired key cannot sign a later release.

To rotate, offline, with the current private key:

```bash
openssl genpkey -algorithm ED25519 -out NEW.key
openssl pkey -in NEW.key -pubout -out NEW.pub
scripts/release/publisher-key-rotation.sh create --retired-key CURRENT.key --next-key NEW.pub --first-release X.Y.Z
```

`create` writes and signs the next statement and installs `NEW.pub` as `trust/publisher.pub`.
Sign release X.Y.Z, and every later one, with `NEW.key`, and commit the statement, its signature
and the new public key in that release. `scripts/release/publisher-key-rotation.sh check` (run by
`npm test`) verifies that the statements are numbered without gaps, each is signed by the key it
retires, their `firstRelease` values increase, and the newest introduces `trust/publisher.pub`.
Publish the new fingerprint wherever the old one was published. Never delete or edit a committed
statement: older and newer launchers depend on it.

The one-line install script of the project site (`install.sh`) pins the publisher key's SHA-256
(`openssl pkey -pubin -in trust/publisher.pub -outform DER | sha256sum`) and verifies a release
with it before it runs anything. It follows the same statements forward from its pinned key and
reads them as text, in the shape `create` writes them: one field per line, the keys as PEM
strings. Keep that shape. Update the pin there with the rotation; a copy that still pins the
retired key keeps working through the statements, for releases from `firstRelease` on. After a
key compromise, change the pin first: the script cannot know that a key it pins was retired.

If the current key is compromised, do not rotate with it: a statement signed by a compromised key
proves nothing. Publish a security advisory, and have operators replace `trust/publisher.pub` in
their checkout after verifying the new fingerprint out of band.

## Residual risks

A vulnerability that stays in a pinned image because no fixed upstream release exists, and that
the image scanners cannot see (a library linked statically into a binary), is recorded in
`deployment/residual-risks.json` with the exact upstream pin it was reviewed for and the condition
that resolves it. `scripts/release/check-residual-risks.sh` (run by `npm test`) fails as soon as
that pin changes in `deployment/images.json`, so the next upstream release is checked on purpose:
remove the entry when the new pin resolves the risk, or confirm it and update `reviewedPin` and
`reviewed`. Today it tracks Qdrant 1.18.3's bundled Zstandard 1.5.x (CVE-2026-124851).

## Datastore profile history

These records explain why older releases pin the datastore images they do. They do not change
the steps above.

### First Embermend datastore registration recovery

Suite 3.2.0 can initialize a newly selected Embermend PostgreSQL store before
recording its storage format. Later configuration changes correctly refuse that
unversioned data. Suite 3.2.2 explicitly selects
`storageRecovery: "embermend-postgres-runtime2-unversioned"` in its signed inputs.
The ordinary backed-up, rehearsed upgrade with `--allow-migrations` verifies the
existing PostgreSQL 18 major, exact runtime collation receipt and offline data
checksums before recording its format. It never creates a database, changes
credentials or marks arbitrary existing data as new. Failed verifiers retain the
held upgrade for reviewed recovery. Existing correctly registered stores need no
storage transition. New additions record their proven format before initialization.
Historical signed release bytes remain unchanged.

Suite 3.2.1 remains a retained failed release tag: a fresh security scan rejected
its PostgreSQL libxslt dependency before publication. Suite 3.2.2 selects the new
`runtime-2026-11-xslt` image profile. The earlier profile and signed manifests keep
their original pins. This library patch preserves the major, collation identity and
storage format; the explicit unversioned-store recovery remains separately verified.

Suite 3.7.0 and later select `runtime-2026-11-pg1712`: the PostgreSQL 17.12 and 18.7 security
releases as `hive-postgres` 17.12-1 and 18.7-1. A minor release keeps the major, the hardened
runtime and its collation receipt, so the storage format, readable formats and reconciliation
command are identical to `runtime-2026-11-xslt` and an upgrade between them has no storage
transition. Only the image and its recorded version change. The image workflow checks this by
starting data written by the previous image (`upgradeFrom` in `deployment/images.json`) directly on
the candidate. `runtime-2026-11-xslt` remains selectable up to suite 3.6.1, and its signed
manifests keep their pins.

Suite 3.8.0 and later select `runtime-2026-11-pg1712-xslt`: the same PostgreSQL 17.12 and 18.7 as
`hive-postgres` 17.12-2 and 18.7-2 with libxslt 1.1.45-r8. A library patch keeps the major, the
runtime and its collation receipt, so an upgrade from `runtime-2026-11-pg1712` has no storage
transition; the image workflow starts data written by 17.12-1 and 18.7-1 on the candidate.
`runtime-2026-11-pg1712` remains selectable up to suite 3.7.0.

Suite 3.14.1 and later select `runtime-2026-11-pg1712-zstd`: the same PostgreSQL 17.12 and 18.7 as
`hive-postgres` 17.12-3 and 18.7-3 with Zstandard 1.6.0 (`libzstd1` 1.6.0-r0), which fixes
CVE-2026-124851 in zstd 1.5.1 to 1.5.7. A library patch keeps the major, the runtime and its
collation receipt, so an upgrade from `runtime-2026-11-pg1712-xslt` has no storage transition; the
image workflow starts data written by 17.12-2 and 18.7-2 on the candidate. Redis and Qdrant keep
their images: Qdrant 1.18.3 bundles Zstandard 1.5.x inside its binary, and no Qdrant release ships
1.6.0 yet. `runtime-2026-11-pg1712-xslt` remains selectable up to suite 3.14.0.

Suite 3.15.0 and later select `runtime-2026-11-pg1712-zstd-openssl`: `hive-redis` 8.2.10-3, the same
Redis 8.2.10 with OpenSSL 3.5.9-r2 (`libssl3` and `libcrypto3`), which fixes CVE-2026-124709 in
3.5.9-r0. Redis, its AOF and RDB formats and the PostgreSQL and Qdrant images are those of
`runtime-2026-11-pg1712-zstd`, so an upgrade from it changes only the Redis image, with no storage
transition. `runtime-2026-11-pg1712-zstd` remains selectable up to suite 3.14.3.

Suite 3.21.3 and later select `runtime-2026-11-pg1712-zstd-openssl3510`: `hive-redis` 8.2.10-4, the
same Redis 8.2.10 with OpenSSL 3.5.10-r0, which fixes CVE-2026-107494 in 3.5.9-r2. Redis, its AOF
and RDB formats and the PostgreSQL and Qdrant images are those of
`runtime-2026-11-pg1712-zstd-openssl`, so an upgrade from it changes only the Redis image, with no
storage transition. `runtime-2026-11-pg1712-zstd-openssl` remains selectable up to suite 3.21.2.

Suite 3.21.3 and later select `runtime-2026-12-openssl404`: `hive-postgres` 17.12-4 and 18.7-4 and
`hive-qdrant` 1.18.3-4 require OpenSSL 4.0.4-r0, which fixes CVE-2026-107494 and CVE-2026-124709 in
4.0.3, with `hive-redis` 8.2.10-4. The PostgreSQL versions, major, collation receipt and storage
format and the Redis and Qdrant data formats are unchanged, so an upgrade from
`runtime-2026-11-pg1712-zstd-openssl3510` changes only the images, with no storage transition.
`runtime-2026-11-pg1712-zstd-openssl3510` never shipped in a published release and remains
selectable up to suite 3.21.2.

`runtime-2026-12-openssl404-hivemagnus` uses the same four image tags and digests in
`ghcr.io/hivemagnus`. The original profile remains valid for rebuilding the earlier releases.
