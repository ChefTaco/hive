// The reviewed service contracts of a suite release manifest: services, private networks,
// datastores, storage formats and initialization commands. Published releases
// (scripts/release/build-suite-manifest.mjs) and the disposable developer proofs build
// their manifests from here, so the contract a proof exercises is the one that ships.
// Callers supply only exact image references and the service owner.
import { compareVersions, hiveRegistryComponent } from './suite-catalog.mjs';

// Datastore images: the hardened builds in deployment/datastores (deployment/images.json),
// published from this repository and pinned to their multi-architecture index digests.
// Each is the upstream image at an exact digest with unused, vulnerable tooling removed.
export const DATASTORE_IMAGES = Object.freeze({
  redis: 'ghcr.io/cheftaco/hive-redis@sha256:91cbdfcaf13a1c9c06fc168ddf0a1fafc5d4a1efadfc9b613ca7a366407880f2', // 8.2.10-1
  qdrant: 'ghcr.io/cheftaco/hive-qdrant@sha256:9cc1a19b58d263decd071ac6017e3702cf1423a3d748065546026823481e0827', // 1.18.3-2
  postgres17: 'ghcr.io/cheftaco/hive-postgres@sha256:a09fd1d3ef969e21b532e8ea93537c8b9001eda56e709f5fad55d500c956d381', // 17.11-2
  postgres18: 'ghcr.io/cheftaco/hive-postgres@sha256:dcb12bad768145e678454580eece1204dc69c6d9d91bd5e2588f80b4085d8c2d', // 18.6-2
});
export const DATASTORE_VERSIONS = Object.freeze({ redis: '8.2.10', qdrant: '1.18.3', postgres17: '17.11', postgres18: '18.6' });

// Historical releases retain their original default pins. New releases explicitly select
// this reviewed tag set; the manifest builder resolves and verifies both architectures.
export const DATASTORE_RELEASE_PROFILES = Object.freeze({
  'runtime-2026-11': Object.freeze({
    redis: { image: 'ghcr.io/cheftaco/hive-redis:8.2.10-2', version: '8.2.10' },
    qdrant: { image: 'ghcr.io/cheftaco/hive-qdrant:1.18.3-3', version: '1.18.3' },
    postgres17: { image: 'ghcr.io/cheftaco/hive-postgres:17.11-3', version: '17.11' },
    postgres18: { image: 'ghcr.io/cheftaco/hive-postgres:18.6-3', version: '18.6' },
  }),
  'runtime-2026-11-xslt': Object.freeze({
    redis: { image: 'ghcr.io/cheftaco/hive-redis:8.2.10-2', version: '8.2.10' },
    qdrant: { image: 'ghcr.io/cheftaco/hive-qdrant:1.18.3-3', version: '1.18.3' },
    postgres17: { image: 'ghcr.io/cheftaco/hive-postgres:17.11-4', version: '17.11' },
    postgres18: { image: 'ghcr.io/cheftaco/hive-postgres:18.6-4', version: '18.6' },
  }),
  // PostgreSQL 17.12 and 18.7 security minor releases. The same hardened runtime, major,
  // collation receipt and storage format: an upgrade from the previous profile changes
  // only the image, with no storage transition.
  'runtime-2026-11-pg1712': Object.freeze({
    redis: { image: 'ghcr.io/cheftaco/hive-redis:8.2.10-2', version: '8.2.10' },
    qdrant: { image: 'ghcr.io/cheftaco/hive-qdrant:1.18.3-3', version: '1.18.3' },
    postgres17: { image: 'ghcr.io/cheftaco/hive-postgres:17.12-1', version: '17.12' },
    postgres18: { image: 'ghcr.io/cheftaco/hive-postgres:18.7-1', version: '18.7' },
  }),
  // The same PostgreSQL 17.12 and 18.7 with libxslt 1.1.45-r8 (CVE-2026-9947, CVE-2026-87636).
  // A library patch: the major, collation receipt and storage format are those of
  // runtime-2026-11-pg1712, so an upgrade from it changes only the image.
  'runtime-2026-11-pg1712-xslt': Object.freeze({
    redis: { image: 'ghcr.io/cheftaco/hive-redis:8.2.10-2', version: '8.2.10' },
    qdrant: { image: 'ghcr.io/cheftaco/hive-qdrant:1.18.3-3', version: '1.18.3' },
    postgres17: { image: 'ghcr.io/cheftaco/hive-postgres:17.12-2', version: '17.12' },
    postgres18: { image: 'ghcr.io/cheftaco/hive-postgres:18.7-2', version: '18.7' },
  }),
  // A library patch (Zstandard 1.6.0, CVE-2026-124851): the major, collation receipt and storage
  // format are those of runtime-2026-11-pg1712-xslt, so an upgrade from it changes only the image.
  'runtime-2026-11-pg1712-zstd': Object.freeze({
    redis: { image: 'ghcr.io/cheftaco/hive-redis:8.2.10-2', version: '8.2.10' },
    qdrant: { image: 'ghcr.io/cheftaco/hive-qdrant:1.18.3-3', version: '1.18.3' },
    postgres17: { image: 'ghcr.io/cheftaco/hive-postgres:17.12-3', version: '17.12' },
    postgres18: { image: 'ghcr.io/cheftaco/hive-postgres:18.7-3', version: '18.7' },
  }),
  // hive-redis 8.2.10-3 with OpenSSL 3.5.9-r2 (CVE-2026-124709). The same Redis release and AOF
  // format, and the PostgreSQL and Qdrant images of runtime-2026-11-pg1712-zstd, so an upgrade
  // from it changes only the Redis image.
  'runtime-2026-11-pg1712-zstd-openssl': Object.freeze({
    redis: { image: 'ghcr.io/cheftaco/hive-redis:8.2.10-3', version: '8.2.10' },
    qdrant: { image: 'ghcr.io/cheftaco/hive-qdrant:1.18.3-3', version: '1.18.3' },
    postgres17: { image: 'ghcr.io/cheftaco/hive-postgres:17.12-3', version: '17.12' },
    postgres18: { image: 'ghcr.io/cheftaco/hive-postgres:18.7-3', version: '18.7' },
  }),
  // hive-redis 8.2.10-4 with OpenSSL 3.5.10-r0 (CVE-2026-107494). The same Redis release and AOF
  // format, and the PostgreSQL and Qdrant images of runtime-2026-11-pg1712-zstd-openssl, so an
  // upgrade from it changes only the Redis image.
  'runtime-2026-11-pg1712-zstd-openssl3510': Object.freeze({
    redis: { image: 'ghcr.io/cheftaco/hive-redis:8.2.10-4', version: '8.2.10' },
    qdrant: { image: 'ghcr.io/cheftaco/hive-qdrant:1.18.3-3', version: '1.18.3' },
    postgres17: { image: 'ghcr.io/cheftaco/hive-postgres:17.12-3', version: '17.12' },
    postgres18: { image: 'ghcr.io/cheftaco/hive-postgres:18.7-3', version: '18.7' },
  }),
  // OpenSSL 4.0.4-r0 (CVE-2026-107494, CVE-2026-124709) in the PostgreSQL and Qdrant images, with the
  // Redis image of runtime-2026-11-pg1712-zstd-openssl3510. A library patch: the PostgreSQL major,
  // collation receipt and storage format, and the Redis and Qdrant data formats, are unchanged, so an
  // upgrade from it changes only the images.
  'runtime-2026-12-openssl404': Object.freeze({
    redis: { image: 'ghcr.io/cheftaco/hive-redis:8.2.10-4', version: '8.2.10' },
    qdrant: { image: 'ghcr.io/cheftaco/hive-qdrant:1.18.3-4', version: '1.18.3' },
    postgres17: { image: 'ghcr.io/cheftaco/hive-postgres:17.12-4', version: '17.12' },
    postgres18: { image: 'ghcr.io/cheftaco/hive-postgres:18.7-4', version: '18.7' },
  }),
  'runtime-2026-12-openssl404-hivemagnus': Object.freeze({
    redis: { image: 'ghcr.io/hivemagnus/hive-redis:8.2.10-4', version: '8.2.10' },
    qdrant: { image: 'ghcr.io/hivemagnus/hive-qdrant:1.18.3-4', version: '1.18.3' },
    postgres17: { image: 'ghcr.io/hivemagnus/hive-postgres:17.12-4', version: '17.12' },
    postgres18: { image: 'ghcr.io/hivemagnus/hive-postgres:18.7-4', version: '18.7' },
  }),
});
// A superseded profile names the last suite release that may select it, so later releases
// cannot carry a known-vulnerable datastore forward. Signed historical inputs still rebuild.
export const DATASTORE_PROFILE_LAST_RELEASE = Object.freeze({
  'runtime-2026-11': '3.2.1',
  'runtime-2026-11-xslt': '3.6.1',
  'runtime-2026-11-pg1712': '3.7.0',
  'runtime-2026-11-pg1712-xslt': '3.14.0',
  'runtime-2026-11-pg1712-zstd': '3.14.3',
  'runtime-2026-11-pg1712-zstd-openssl': '3.21.2',
  'runtime-2026-11-pg1712-zstd-openssl3510': '3.21.2',
});
export function assertDatastoreProfileCurrent(version, profile) {
  const last = typeof profile === 'string' && Object.hasOwn(DATASTORE_PROFILE_LAST_RELEASE, profile) ? DATASTORE_PROFILE_LAST_RELEASE[profile] : undefined;
  if (last === undefined) return;
  if (compareVersions(version, last) > 0) throw new Error(`Datastore profile ${profile} is superseded after suite ${last}; select a current reviewed profile`);
}
const DATASTORE_COMPONENTS = Object.freeze({
  redis: ['oathweave-redis', 'magnus-redis', 'cindertrace-redis'],
  qdrant: ['hivemem-qdrant'],
  postgres17: ['magnus-postgres', 'chattermost-postgres'],
  postgres18: ['cindertrace-postgres', 'embermend-postgres'],
});
export function datastoreProfileReferences(profile) {
  if (profile === undefined) return {};
  if (typeof profile !== 'string' || !Object.hasOwn(DATASTORE_RELEASE_PROFILES, profile)) {
    throw new Error('Unknown reviewed datastore profile');
  }
  return Object.fromEntries(Object.entries(DATASTORE_RELEASE_PROFILES[profile]).map(([name, spec]) => [
    'datastore:' + name, { ...spec, platforms: ['linux/amd64', 'linux/arm64'] },
  ]));
}
export function datastoreProfileComponent(reference) {
  const name = reference.replace(/^datastore:/, '');
  if (!reference.startsWith('datastore:') || !Object.hasOwn(DATASTORE_COMPONENTS, name)) {
    throw new Error('Unknown datastore reference');
  }
  return DATASTORE_COMPONENTS[name][0];
}
export function applyDatastoreProfile(manifest, profile, pinned) {
  for (const reference of Object.keys(datastoreProfileReferences(profile))) {
    const name = reference.slice('datastore:'.length);
    const image = pinned[reference];
    if (typeof image !== 'string' || !/^[a-z0-9./-]+@sha256:[a-f0-9]{64}$/.test(image)) {
      throw new Error('The reviewed datastore profile requires every exact image digest');
    }
    for (const component of DATASTORE_COMPONENTS[name]) {
      const target = manifest.components[component];
      if (!target) continue;
      target.image = image;
      if (name.startsWith('postgres')) {
        const from = target.storageFormat;
        target.storageFormat = from + '-runtime2';
        target.readableFormats = [target.storageFormat];
        target.migration = { from, command: ['hive-pg-reconcile'] };
      }
    }
  }
}

// Explicit recovery for the first compatible Embermend release's omitted datastore
// registration. This is a read-only verifier of an already initialized, checksum-enabled
// PostgreSQL 18 store with this exact runtime's collation receipt. It cannot initialize,
// migrate an unknown major/runtime, or admit a directory just because it contains data.
export function applyStorageRecovery(manifest, recovery) {
  if (recovery === undefined) return;
  const target = manifest.components['embermend-postgres'];
  if (recovery !== 'embermend-postgres-runtime2-unversioned' || !target
      || target.storageFormat !== 'embermend-postgres-18-runtime2') {
    throw new Error('Unknown or inapplicable reviewed storage recovery');
  }
  target.migration = { from: 'unversioned', command: ['bash', '-euc',
    '[[ $(id -u) != 0 && "$PGDATA" == /data/pgdata && ! -L "$PGDATA" && ! -L "$PGDATA/PG_VERSION" && $(cat "$PGDATA/PG_VERSION") == 18 && ! -L "$PGDATA/.hive-runtime-collation" && $(cat "$PGDATA/.hive-runtime-collation") == "$(cat /usr/share/hive/postgres-runtime-id)" ]]; exec pg_checksums --check -D "$PGDATA"',
  ] };
}

// Product-owned SQLite data formats that change in a reviewed product version. The suite
// runs Emberpath and HiveSkills with HIVE_AUTO_MIGRATE=false, and both refuse to start on
// data their own `migrate` has not brought to the current format. An upgrade therefore
// declares the storage transition, approved with --allow-migrations: the controller
// rehearses `migrate` on the restored backup, then runs it once on the stopped live store
// before activation. `migrate` takes the product's own verified pre-migration copy (kept
// beside the store, as the native migration does) and is a no-op on current data. Fresh
// installs initialize with automatic migration and record the new format directly.
// Releases pinning older product versions keep their original formats byte for byte.
const PRODUCT_FORMATS = Object.freeze({
  // Studio 0.12.0 adds migrations 13–17. The previous image refuses the migrated database.
  ardentstudio: Object.freeze([{ since: '0.12.0', storageFormat: 'ardentstudio-schema-17', from: 'ardentstudio-v1' }]),
  // Emberpath 2.6.0's managed-format-3 adds the nullable execution columns and indexes of Trace;
  // it migrates from managed-format-2, so an installation still on emberpath-v1 (a release before
  // 3.4.0) upgrades through a release that pins Emberpath 2.2.0 to 2.5.x first.
  emberpath: Object.freeze([
    { since: '2.2.0', storageFormat: 'emberpath-managed-format-2', from: 'emberpath-v1' },
    { since: '2.6.0', storageFormat: 'emberpath-managed-format-3', from: 'emberpath-managed-format-2' },
  ]),
  // HiveSkills 1.10.0 adds managed-format-4 and -5 (two additive tables); its migrate applies both
  // in one run, so the suite names only the newest. HiveSkills 1.12.0 adds managed-format-6 and
  // refuses to be downgraded across it, so a code-only rollback from it is refused too.
  hiveskills: Object.freeze([
    { since: '1.5.0', storageFormat: 'hiveskills-managed-format-3', from: 'hiveskills-v1' },
    { since: '1.10.0', storageFormat: 'hiveskills-managed-format-5', from: 'hiveskills-managed-format-3' },
    { since: '1.12.0', storageFormat: 'hiveskills-managed-format-6', from: 'hiveskills-managed-format-5' },
  ]),
  // Oathweave 2.5.0 and 2.6.0 add five SQLite migrations, one of which drops a column, and refuse to
  // start with any of them pending while HIVE_AUTO_MIGRATE is false; no earlier Oathweave reads the
  // migrated database. Its migrate takes the same backup directory argument.
  // Oathweave 2.10.0 adds the key store migration (two tables and a permission on the system
  // roles). It refuses to start with it pending, and 2.9.3 and older refuse a database that has it,
  // so a code-only rollback across it is refused too. An installation still on oathweave-v1 (a
  // release before 3.15.0) upgrades through a release that pins Oathweave 2.5.0 to 2.9.x first.
  oathweave: Object.freeze([
    { since: '2.5.0', storageFormat: 'oathweave-managed-format-2', from: 'oathweave-v1' },
    { since: '2.10.0', storageFormat: 'oathweave-managed-format-3', from: 'oathweave-managed-format-2' },
  ]),
});
const PRODUCT_MIGRATION = Object.freeze(['migrate', '--backup-dir', '/data/migration-backups']);
const atLeast = (version, since) => compareVersions(version, since) >= 0;
export function applyProductFormats(manifest, products) {
  for (const [name, formats] of Object.entries(PRODUCT_FORMATS)) {
    const target = manifest.components[name];
    if (!target) continue;
    const version = products[name]?.version;
    if (typeof version !== 'string' || !/^\d+\.\d+\.\d+$/.test(version)) throw new Error(name + ': the product data format needs its exact version');
    const format = formats.filter((entry) => atLeast(version, entry.since)).at(-1);
    if (!format) continue;
    target.storageFormat = format.storageFormat;
    target.readableFormats = [format.storageFormat];
    target.migration = { from: format.from, command: [...PRODUCT_MIGRATION] };
  }
}

// HiveMem keys ownership on the token subject. Emberpath's memory principal was the Hive
// Router's subject, hive-router; from HiveMem 1.9.0 the suite moves that data to emberpath with
// HiveMem's own rename-agent, as HiveMem's signed initialization: an upgrade verifies it first
// (read-only, so the preflight can run while HiveMem serves), rehearses it on the restored backup
// and runs it once on the stopped live store, journaled like any product schema migration and
// approved with --allow-migrations. It finds nothing to do on an installation that never had
// hive-router, so fresh installs and later upgrades verify and move on. After the live rename,
// initialize-migrations-host.sh re-links the memory credential (hive_memory_identity_relink).
// Releases pinning older HiveMem versions keep their manifests byte for byte.
export const MEMORY_IDENTITY_RENAME = Object.freeze({ since: '1.9.0', from: 'hive-router', to: 'emberpath' });
export function applyProductInitializations(manifest, products) {
  const hivemem = manifest.components.hivemem;
  const version = products.hivemem?.version;
  if (!hivemem || typeof version !== 'string' || !/^\d+\.\d+\.\d+$/.test(version) || !atLeast(version, MEMORY_IDENTITY_RENAME.since)) return;
  const command = ['rename-agent', '--from', MEMORY_IDENTITY_RENAME.from, '--to', MEMORY_IDENTITY_RENAME.to];
  hivemem.initialization = { image: hivemem.image, command, verificationCommand: [...command, '--verify'] };
}

// A Magnus major's upgrade contract, from Magnus's own release manifest (release/X.Y.Z.json in the
// Magnus repository): the oldest Magnus it upgrades from (minUpgradeFrom) and the settings it
// removed (removedEnvironment, server and console). A manifest pinning that Magnus or a later one
// carries it as components.magnus.upgrade. Before an upgrade changes anything, the controller
// refuses one from a suite whose Magnus is older than minUpgradeFrom (hive_magnus_upgrade_check);
// after the pre-change backup, the upgrade takes the removed settings out of Magnus's environment
// (hive_magnus_removed_environment_files), journaled and pinned like its other configuration
// changes. Magnus 4.0.0 refuses to start with IAM_CORE_URL set and ignores or warns about the
// others. Releases pinning an older Magnus keep their manifests byte for byte.
export const MAGNUS_UPGRADE_CONTRACTS = Object.freeze([
  Object.freeze({
    since: '4.0.0',
    minUpgradeFrom: '3.7.0',
    removedEnvironment: Object.freeze(['IAM_CORE_URL', 'IAM_TOKEN_ISSUER', 'IAM_TOKEN_AUDIENCE', 'HIVE_ROUTER_ADMIN_URL', 'HIVE_ROUTER_CA_PATH']),
  }),
  Object.freeze({
    since: '4.1.0',
    minUpgradeFrom: '4.0.0',
    removedEnvironment: Object.freeze(['IAM_CORE_URL', 'IAM_TOKEN_ISSUER', 'IAM_TOKEN_AUDIENCE', 'HIVE_ROUTER_ADMIN_URL', 'HIVE_ROUTER_CA_PATH']),
  }),
]);
export function applyMagnusUpgradeContract(manifest, products) {
  const magnus = manifest.components.magnus;
  if (!magnus) return;
  const version = products.magnus?.version;
  if (typeof version !== 'string' || !/^\d+\.\d+\.\d+$/.test(version)) throw new Error('magnus: the upgrade contract needs its exact version');
  const contract = MAGNUS_UPGRADE_CONTRACTS.filter((entry) => atLeast(version, entry.since)).at(-1);
  if (!contract) return;
  magnus.upgrade = { minUpgradeFrom: contract.minUpgradeFrom, removedEnvironment: [...contract.removedEnvironment] };
}

// Product images each profile needs. chat-migrator is ChatterMost's initialization image.
export const CORE_PRODUCTS = Object.freeze(['hive-registry', 'oathweave', 'emberpath', 'hivemem', 'hiveskills', 'hivexui', 'ingress']);
export const FULL_PRODUCTS = Object.freeze(['magnus', 'cindertrace', 'chattermost', 'chat-migrator', 'emberfold', 'magnus-gateway']);
// Offered only when the release inputs name an image, and never selected by a profile, so an
// installation without them, and the upgrade of one, is unchanged. Ardent Project Studio is
// published as ghcr.io/cheftaco/ardent-studio.
export const OPTIONAL_PRODUCTS = Object.freeze(['ardentstudio', 'embermend']);
// HiveXUI's nginx image runs as its own unprivileged account.
export const STATIC_UI_USER = '101:101';

const health = (command) => ({ test: ['CMD', ...command], interval: '2s', timeout: '5s', retries: 40, start_period: '5s' });
const need = (images, name) => images[name] ?? (() => { throw Error('Release contract needs an image for ' + name); })();

function redisComponent(image, user, network) {
  return {
    image,
    kind: 'datastore',
    storageFormat: 'redis-aof-v1',
    service: {
      user,
      command: ['redis-server', '/config/redis.conf'],
      networks: [network],
      healthcheck: {
        test: ['CMD-SHELL', 'REDISCLI_AUTH="$(sed -n "s/^requirepass //p" /config/redis.conf)" redis-cli --no-auth-warning ping | grep -q PONG'],
        interval: '2s',
        timeout: '3s',
        retries: 20,
      },
    },
  };
}

// The nine core components: the mandatory registry, identity, models, memory, skills,
// the console and ingress, and the private identity and memory stores.
export function coreRelease({ version, images, user, registryVersion }) {
  const app = (name, network, dependencies) => ({
    image: need(images, name),
    storageFormat: name + '-v1',
    kind: 'application',
    service: {
      user,
      healthcheck: { test: ['CMD', 'node', '/app/healthcheck.mjs'], interval: '2s', timeout: '4s', start_period: '2s', retries: 30 },
      networks: ['default', ...(network ? [network] : [])],
      ...(dependencies ? { depends_on: Object.fromEntries(dependencies.map((name) => [name, { condition: 'service_healthy' }])) } : {}),
    },
    ...(dependencies ? { requiresLocal: dependencies } : {}),
  });
  const components = {
    'hive-registry': hiveRegistryComponent(need(images, 'hive-registry'), user, ...(registryVersion ? [registryVersion] : [])),
    oathweave: app('oathweave', 'identity-data', ['oathweave-redis']),
    emberpath: app('emberpath'),
    hivemem: app('hivemem', 'memory-data', ['hivemem-qdrant']),
    hiveskills: app('hiveskills'),
    hivexui: {
      image: need(images, 'hivexui'),
      kind: 'static-ui',
      service: {
        user: STATIC_UI_USER,
        healthcheck: { test: ['CMD', 'wget', '-q', '-O', '/dev/null', 'http://127.0.0.1:8080/'], interval: '2s', timeout: '3s', retries: 20 },
      },
    },
    ingress: {
      image: need(images, 'ingress'),
      kind: 'ingress',
      requiresLocal: ['hivexui'],
      service: {
        user,
        command: ['caddy', 'run', '--config', '/config/Caddyfile', '--adapter', 'caddyfile'],
        healthcheck: { test: ['CMD', 'wget', '-q', '-O', '/dev/null', 'http://127.0.0.1:8081/ready'], interval: '2s', timeout: '3s', retries: 20 },
        depends_on: { hivexui: { condition: 'service_healthy' } },
      },
    },
    'oathweave-redis': redisComponent(images['oathweave-redis'] ?? DATASTORE_IMAGES.redis, user, 'identity-data'),
    'hivemem-qdrant': {
      image: images['hivemem-qdrant'] ?? DATASTORE_IMAGES.qdrant,
      kind: 'datastore',
      storageFormat: 'qdrant-v1.18.1',
      service: {
        user,
        working_dir: '/data',
        entrypoint: ['/qdrant/qdrant'],
        command: ['--config-path', '/config/qdrant.yaml'],
        networks: ['memory-data'],
        healthcheck: {
          test: ['CMD', 'bash', '-ec', 'exec 3<>/dev/tcp/127.0.0.1/6333; printf "GET /readyz HTTP/1.1\\r\\nHost: localhost\\r\\nConnection: close\\r\\n\\r\\n" >&3; IFS= read -r status <&3; [[ "$$status" == *" 200 "* ]]'],
          interval: '2s',
          timeout: '3s',
          retries: 20,
        },
      },
    },
  };
  const names = Object.keys(components).sort();
  return {
    schema: 1,
    version,
    profiles: { core: names, full: [...names] },
    networks: { 'identity-data': { driver: 'bridge', internal: true }, 'memory-data': { driver: 'bridge', internal: true } },
    components,
  };
}

// Adds Magnus, Cindertrace, ChatterMost (each with private PostgreSQL, and Redis for the
// first two), the Emberfold service and the optional Magnus fleet gateway, which is
// offered but never part of a profile, and the optional products the images name.
export function addFullComponents(manifest, { images, user }) {
  for (const [product, database, role, postgres, major] of [
    ['magnus', 'magnus', 'magnus', images['magnus-postgres'] ?? DATASTORE_IMAGES.postgres17, '17'],
    ['cindertrace', 'cindertrace', 'cindertrace', images['cindertrace-postgres'] ?? DATASTORE_IMAGES.postgres18, '18'],
    ['chattermost', 'chattermost', 'chattermost_app', images['chattermost-postgres'] ?? DATASTORE_IMAGES.postgres17, '17'],
  ]) {
    const network = product + '-data';
    manifest.networks[network] = { driver: 'bridge', internal: true };
    manifest.components[product + '-postgres'] = {
      image: postgres,
      kind: 'datastore',
      storageFormat: product + '-postgres-' + major,
      service: {
        user,
        tmpfs: ['/var/run/postgresql'],
        environment: { PGDATA: '/data/pgdata', POSTGRES_DB: database, POSTGRES_USER: role, POSTGRES_PASSWORD_FILE: '/config/password', POSTGRES_INITDB_ARGS: '--data-checksums' },
        // ChatterMost's container expects the database at the DNS name postgres.
        networks: product === 'chattermost' ? { [network]: { aliases: ['postgres'] } } : [network],
        healthcheck: health(['pg_isready', '-h', '127.0.0.1', '-U', role, '-d', database]),
      },
    };
    if (product !== 'chattermost') manifest.components[product + '-redis'] = redisComponent(images[product + '-redis'] ?? manifest.components['oathweave-redis'].image, user, network);
    const dependencies = { [product + '-postgres']: { condition: 'service_healthy' }, ...(product === 'chattermost' ? {} : { [product + '-redis']: { condition: 'service_healthy' } }) };
    const healthcheck = product === 'chattermost'
      ? health(['node', 'dist/scripts/container.js', 'health'])
      : health(['node', '-e', `fetch('https://localhost:${product === 'magnus' ? 4000 : 4101}/${product === 'cindertrace' ? 'ready' : ''}').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))`]);
    const initialization = product === 'magnus'
      ? { image: need(images, 'magnus'), command: ['migrate'], verificationCommand: ['verify-initialization'] }
      : product === 'cindertrace'
        ? { image: need(images, 'cindertrace'), command: ['node', 'scripts/apply-migrations.mjs'], verificationCommand: ['node', 'scripts/apply-migrations.mjs', '--verify-current'], workingDirectory: '/app/services/security-fusion' }
        : { image: need(images, 'chat-migrator'), command: ['migrate'], verificationCommand: ['validate-current'] };
    manifest.components[product] = {
      image: need(images, product),
      kind: 'application',
      storageFormat: product + '-v1',
      requiresLocal: Object.keys(dependencies),
      service: { user, networks: ['default', network], depends_on: dependencies, healthcheck },
      initialization,
    };
  }
  // Cindertrace's own collector, from the same image, as an opt-in component: it reads sources
  // outside the installation (such as a logging host's Loki) and sends signed batches to the
  // Cindertrace API inside it. No profile selects it; hive.sh add cindertrace-collector does.
  // It serves nothing, so its health is that the collector process runs.
  manifest.components['cindertrace-collector'] = {
    image: need(images, 'cindertrace'),
    kind: 'application',
    storageFormat: 'cindertrace-collector-state-v1',
    requiresLocal: ['cindertrace'],
    service: {
      user,
      command: ['node', 'services/security-collector/dist/index.js'],
      depends_on: { cindertrace: { condition: 'service_healthy' } },
      healthcheck: health(['node', '-e', "const f=require('fs'),t='security-collector/'+'dist/index.js';process.exit(f.readdirSync('/proc').some((p)=>{try{return /^[0-9]+$/.test(p)&&f.readFileSync('/proc/'+p+'/cmdline','utf8').includes(t)}catch{return false}})?0:1)"]),
    },
  };
  manifest.components.emberfold = {
    image: need(images, 'emberfold'),
    kind: 'application',
    storageFormat: 'emberfold-stateless-v1',
    service: { user, healthcheck: health(['node', '-e', "fetch('http://127.0.0.1:8096/readyz').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"]) },
  };
  // Offered, but no profile selects it: the web terminal is an explicit opt-in.
  manifest.components['magnus-gateway'] = {
    image: need(images, 'magnus-gateway'),
    kind: 'application',
    storageFormat: 'magnus-gateway-known-hosts-v1',
    requiresLocal: ['magnus'],
    service: { user, depends_on: { magnus: { condition: 'service_healthy' } }, healthcheck: health(['magnus-fleet-gateway', 'healthcheck']) },
  };
  // Ardent Project Studio: SQLite and content-addressed files in /data, plain HTTP on the
  // console host's private network. It reaches Magnus, HiveMem and Oathweave over HTTPS.
  if (images.ardentstudio) {
    manifest.components.ardentstudio = {
      image: images.ardentstudio,
      kind: 'application',
      storageFormat: 'ardentstudio-v1',
      service: { user, healthcheck: health(['node', '/app/healthcheck.mjs']) },
    };
  }
  if (images.embermend) {
    const network = 'embermend-data';
    manifest.networks[network] = { driver: 'bridge', internal: true };
    manifest.components['embermend-postgres'] = {
      image: images['embermend-postgres'] ?? DATASTORE_IMAGES.postgres18, kind: 'datastore', storageFormat: 'embermend-postgres-18',
      service: { user, networks: [network], tmpfs: ['/var/run/postgresql'], environment: { PGDATA: '/data/pgdata', POSTGRES_DB: 'embermend', POSTGRES_USER: 'embermend', POSTGRES_PASSWORD_FILE: '/config/password', POSTGRES_INITDB_ARGS: '--data-checksums' }, healthcheck: health(['pg_isready', '-h', '127.0.0.1', '-U', 'embermend', '-d', 'embermend']) },
    };
    const service = { user, networks: ['default', network], depends_on: { 'embermend-postgres': { condition: 'service_healthy' } } };
    manifest.components['embermend-worker'] = { image: images.embermend, kind: 'application', storageFormat: 'embermend-worker-stateless-v1', requiresLocal: ['embermend-postgres'], service: { ...service, command: ['worker'], healthcheck: health(['node', '/app/healthcheck.mjs', 'worker']) } };
    manifest.components.embermend = { image: images.embermend, kind: 'application', storageFormat: 'embermend-v1', requiresLocal: ['magnus', 'oathweave', 'hivexui', 'embermend-postgres', 'embermend-worker'], service: { ...service, command: ['api'], healthcheck: health(['node', '/app/healthcheck.mjs']) }, initialization: { image: images.embermend, command: ['migrate'], verificationCommand: ['verify-initialization'] } };
  }
  manifest.profiles.full = Object.keys(manifest.components).filter((name) => !['magnus-gateway', 'cindertrace-collector'].includes(name) && !name.startsWith('embermend') && !OPTIONAL_PRODUCTS.includes(name)).sort();
  return manifest;
}
