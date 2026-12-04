#!/usr/bin/env node
// Builds the suite release manifest releases/VERSION.json from releases/VERSION.inputs.json
// (the product image tags and versions of one suite release) and the reviewed service
// contracts in scripts/suite/release-contracts.mjs. Developer tool: the installer
// (hive.sh) needs no Node.
//
//   node scripts/release/build-suite-manifest.mjs --version X.Y.Z
//       Resolves every published image tag to its multi-architecture index digest and
//       writes releases/X.Y.Z.json. Private images need `docker login ghcr.io` first.
//   node scripts/release/build-suite-manifest.mjs --version X.Y.Z --check
//       Offline: rebuilds from the digests already pinned in releases/X.Y.Z.json and
//       fails unless the file is byte-identical, so no hand edit can hide in it.
//   --inputs FILE, --output FILE and --pinned FILE (a {component: image@digest} map used
//   instead of resolving tags) exist for tests.
//
// When the inputs carry "reviewedExtensions" (a path to a signed-list document, or inline
// {version, entries} and optionally issued), it also writes the reviewed-extension list beside the
// manifest (releases/X.Y.Z.reviewed-extensions.json) and pins its SHA-256 and version in the
// manifest at components.magnus.reviewedExtensions. --check reads that list instead of writing it.
//
// Signing is a separate, offline step for both files (see docs/RELEASING.md).
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { existsSync, readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { parseArgs } from 'node:util';
import { addFullComponents, coreRelease, CORE_PRODUCTS, DATASTORE_IMAGES, DATASTORE_VERSIONS, FULL_PRODUCTS, OPTIONAL_PRODUCTS, datastoreProfileReferences, datastoreProfileComponent, assertDatastoreProfileCurrent, applyDatastoreProfile, applyStorageRecovery, applyProductFormats, applyProductInitializations, applyMagnusUpgradeContract } from '../suite/release-contracts.mjs';
import { applySuiteCatalog, compareVersions } from '../suite/suite-catalog.mjs';

const root = resolve(import.meta.dirname, '../..');
const { values: args } = parseArgs({ options: { version: { type: 'string' }, check: { type: 'boolean', default: false }, 'resolve-tags': { type: 'boolean', default: false }, inputs: { type: 'string' }, output: { type: 'string' }, pinned: { type: 'string' } } });
assert(/^\d+\.\d+\.\d+$/.test(args.version ?? ''), '--version X.Y.Z is required');
const version = args.version;
const inputsFile = args.inputs ? resolve(args.inputs) : join(root, 'releases', version + '.inputs.json');
const manifestFile = args.output ? resolve(args.output) : join(root, 'releases', version + '.json');
const inputs = JSON.parse(readFileSync(inputsFile, 'utf8'));
assert.equal(inputs.schema, 1, 'Unsupported inputs schema');
assert.equal(inputs.version, version, 'Inputs describe a different suite version');
assert.match(inputs.user, /^[1-9][0-9]*:[1-9][0-9]*$/, 'Inputs need a non-root service owner uid:gid');
const products = inputs.products;
assert.deepEqual(Object.keys(products).filter((name) => !OPTIONAL_PRODUCTS.includes(name)).sort(), [...CORE_PRODUCTS, ...FULL_PRODUCTS].sort(), 'Inputs must name exactly the suite product images, and optionally ' + OPTIONAL_PRODUCTS.join(', '));
for (const [name, product] of Object.entries(products)) {
  assert.match(product.image, /^ghcr\.io\/[a-z0-9-]+\/[a-z0-9-]+:\d+\.\d+\.\d+$/, name + ': image must be an exact version tag');
  assert(product.version === undefined || /^\d+\.\d+\.\d+$/.test(product.version), name + ': invalid product version');
  assert(Array.isArray(product.platforms) && product.platforms.includes('linux/amd64'), name + ': platforms must include linux/amd64');
}
const datastoreReferences = datastoreProfileReferences(inputs.datastoreProfile);
assertDatastoreProfileCurrent(version, inputs.datastoreProfile);
const references = { ...products, ...datastoreReferences };
const repository = (reference) => reference.replace(/[:@].*$/, '');
if (products.embermend) {
  const parts = (products.magnus.version ?? '').split('.').map(Number);
  assert(parts.length === 3 && (parts[0] > 2 || parts[0] === 2 && parts[1] >= 5), 'Embermend requires the Magnus 2.5 managed remediation bridge or newer');
  assert.equal(products.magnus.embermendProtocol, 1, 'Embermend requires an explicitly reviewed Magnus embermendProtocol 1 release');
}
// Product versions that work only together, each a reviewed fact about two products. A release
// that pins the first without the second would ship a combination that is broken for its users,
// so it is refused here, as an Embermend without its Magnus bridge is above.
const newerThan = (name, floor) => typeof products[name]?.version === 'string' && compareVersions(products[name].version, floor) > 0;
const reaches = (name, floor) => typeof products[name]?.version === 'string' && compareVersions(products[name].version, floor) >= 0;
// Oathweave 2.10.1 can emit compact grants as soon as it starts. Its older resource servers
// reject that critical JWT header. Every resource server in a signed plan must know the format.
if (reaches('oathweave', '2.10.1')) {
  const compactGrantVerifiers = {
    'hive-registry': '1.8.2',
    emberpath: '2.14.1',
    hivemem: '1.15.2',
    hiveskills: '1.13.1',
    magnus: '4.5.2',
    'magnus-gateway': '4.5.2',
    cindertrace: '0.13.1',
    chattermost: '0.13.2',
    emberfold: '0.8.1',
    ardentstudio: '0.13.1',
    embermend: '0.8.1',
  };
  for (const [product, version] of Object.entries(compactGrantVerifiers)) {
    if (products[product]) assert(reaches(product, version), `Oathweave compact grants require ${product} ${version} or newer`);
  }
}
// Emberpath after 2.13.2 administers identity as the signed-in operator, with a token exchange
// that Oathweave has built in from 2.10.0; an older Oathweave refuses every such call.
if (newerThan('emberpath', '2.13.2')) assert(reaches('oathweave', '2.10.0'), 'Emberpath after 2.13.2 requires Oathweave 2.10.0 or newer (operator token exchange)');
if (products.ardentstudio) {
  // Ardent Project Studio after 0.12.0 acts for a person in Magnus with that person's exchanged
  // token only: Oathweave exchanges for a declared machine client from 2.10.0, and Magnus accepts
  // such a token on its Ardent bridge, and nowhere else, from 4.5.0.
  if (newerThan('ardentstudio', '0.12.0')) {
    assert(reaches('oathweave', '2.10.0'), 'Ardent Project Studio after 0.12.0 requires Oathweave 2.10.0 or newer (token exchange for its Magnus client)');
    assert(reaches('magnus', '4.5.0'), 'Ardent Project Studio after 0.12.0 requires Magnus 4.5.0 or newer (exchanged tokens on the Ardent bridge)');
  }
  // Magnus 4.5.0 no longer takes the acting person from a header, which is all Studio up to
  // 0.12.0 sends: its actions for a person would be refused.
  if (reaches('magnus', '4.5.0')) assert(newerThan('ardentstudio', '0.12.0'), 'Magnus 4.5.0 or newer requires an Ardent Project Studio after 0.12.0 (it no longer reads the acting person from a header)');
}
// The console's review of captured skills: this controller's ingress lets its four Magnus routes
// through only together with a Magnus that classes them as browser routes (4.5.0). An earlier
// Magnus serves one of them to machines only.
if (readFileSync(join(root, 'deployment', 'Caddyfile'), 'utf8').includes('"/api/v1/hermes-registry/held-captures"')) {
  assert(reaches('magnus', '4.5.0'), 'This controller\'s ingress allows the captured-skill review routes, which requires Magnus 4.5.0 or newer');
}
// The Magnus agent package hive.sh magnus-agent installs: Magnus's own version, with the npm
// tarball integrity reviewed into the inputs. Publishing checks it against the registry.
const magnusAgent = inputs.magnusAgent;
if (magnusAgent !== undefined) {
  assert.deepEqual(Object.keys(magnusAgent).sort(), ['integrity', 'name', 'version'], 'magnusAgent has name, version and integrity');
  assert.equal(magnusAgent.name, '@hivemagnus/magnus-agent', 'magnusAgent.name must be @hivemagnus/magnus-agent');
  assert.equal(magnusAgent.version, products.magnus.version, 'magnusAgent.version must be the Magnus version');
  assert.match(magnusAgent.integrity, /^sha512-[A-Za-z0-9+/]{86}==$/, 'magnusAgent.integrity must be an npm sha512 integrity');
}

// Index digest of a published tag, checked against the platforms the inputs promise.
function buildx(...command) {
  for (const program of [['docker', 'buildx'], [process.env.DOCKER_BUILDX ?? '/usr/libexec/docker/cli-plugins/docker-buildx']]) {
    try { return execFileSync(program[0], [...program.slice(1), ...command], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] }); } catch (error) { if (program.length === 1) throw error; }
  }
}
function resolveTag(name, { image, platforms }) {
  const index = JSON.parse(buildx('imagetools', 'inspect', image, '--format', '{{json .Manifest}}'));
  assert(/^sha256:[a-f0-9]{64}$/.test(index.digest), name + ': no index digest');
  const published = (index.manifests ?? []).filter((entry) => entry.platform?.os === 'linux').map((entry) => 'linux/' + entry.platform.architecture).sort();
  for (const platform of platforms) assert(published.includes(platform), `${name}: ${image} has no ${platform} image`);
  return repository(image) + '@' + index.digest;
}

let pinned;
if (args.check) {
  assert(existsSync(manifestFile), 'Nothing to check: ' + manifestFile);
  const current = JSON.parse(readFileSync(manifestFile, 'utf8'));
  pinned = Object.fromEntries(Object.entries(references).map(([name, product]) => {
    const component = name === 'chat-migrator' ? current.components.chattermost?.initialization : current.components[name.startsWith('datastore:') ? datastoreProfileComponent(name) : name];
    assert(component?.image, name + ': missing from the manifest');
    assert.equal(repository(component.image), repository(product.image), name + ': image repository differs from the inputs');
    return [name, component.image];
  }));
} else if (args.pinned) {
  pinned = JSON.parse(readFileSync(resolve(args.pinned), 'utf8'));
  for (const [name, product] of Object.entries(references)) assert.equal(repository(pinned[name] ?? ''), repository(product.image), name + ': pinned image differs from the inputs');
} else {
  pinned = Object.fromEntries(Object.entries(references).map(([name, product]) => [name, resolveTag(name, product)]));
}
for (const [name, image] of Object.entries(pinned)) assert.match(image, /^[a-z0-9./-]+@sha256:[a-f0-9]{64}$/, name + ': not pinned by digest');

if (args['resolve-tags']) {
  for (const [name, reference] of Object.entries(references)) assert.equal(pinned[name], resolveTag(name, reference), name + ': published tag differs from the signed digest');
}

// The controller that installs this release. A different controller cannot use it.
const runtimeFiles = execFileSync('bash', ['-c', 'source scripts/suite/controller.sh; hive_runtime_files'], { cwd: root, encoding: 'utf8' }).trim().split('\n');
const dirty = execFileSync('git', ['status', '--porcelain', '--', ...runtimeFiles], { cwd: root, encoding: 'utf8' }).trim();
assert.equal(dirty, '', 'Commit the controller runtime before pinning its digest:\n' + dirty);
const controllerSHA256 = execFileSync('bash', ['-c', 'source scripts/suite/controller.sh; hive_controller_digest'], { cwd: root, encoding: 'utf8', env: { ...process.env, HIVE_ROOT: root } }).trim();
assert.match(controllerSHA256, /^[a-f0-9]{64}$/);

const manifest = coreRelease({ version, images: pinned, user: inputs.user, registryVersion: products['hive-registry'].version });
addFullComponents(manifest, { images: pinned, user: inputs.user });
applyDatastoreProfile(manifest, inputs.datastoreProfile, pinned);
applyStorageRecovery(manifest, inputs.storageRecovery);
applyProductFormats(manifest, products);
applyProductInitializations(manifest, products);
manifest.controllerSHA256 = controllerSHA256;
// Releases this publisher withdrew. Launchers refuse ("refuse") or warn about ("warn") them before
// plan, install or upgrade. The list is cumulative: every entry of the newest earlier manifest stays.
if (inputs.withdrawn !== undefined) {
  const semver = /^[0-9]+\.[0-9]+\.[0-9]+$/;
  const newer = (a, b) => { const x = a.split('.').map(Number), y = b.split('.').map(Number); return x[0] - y[0] || x[1] - y[1] || x[2] - y[2]; };
  assert(Array.isArray(inputs.withdrawn) && inputs.withdrawn.length > 0, 'withdrawn lists at least one release');
  for (const entry of inputs.withdrawn) {
    assert.deepEqual(Object.keys(entry).filter((key) => !['version', 'action', 'reason', 'replacement'].includes(key)), [], 'withdrawn entries have version, action, reason and replacement only');
    assert.match(entry.version, semver, 'A withdrawn release is an exact X.Y.Z');
    assert(newer(entry.version, version) < 0, `withdrawn ${entry.version} is not older than ${version}`);
    assert(existsSync(join(root, 'releases', entry.version + '.json')), `withdrawn ${entry.version} is not a signed release in releases/`);
    assert(['refuse', 'warn'].includes(entry.action), 'A withdrawn action is refuse or warn');
    assert(typeof entry.reason === 'string' && entry.reason.length > 0 && entry.reason.length <= 300 && !/[\t\n\r]/.test(entry.reason), 'A withdrawn reason is one line of at most 300 characters');
    if (entry.replacement !== undefined) assert(semver.test(entry.replacement) && newer(entry.replacement, entry.version) > 0, 'A replacement is a later exact release');
  }
  assert.equal(new Set(inputs.withdrawn.map((entry) => entry.version)).size, inputs.withdrawn.length, 'A release is withdrawn once');
  manifest.withdrawn = [...inputs.withdrawn].sort((a, b) => newer(a.version, b.version)).map(({ version: v, action, reason, replacement }) => ({ version: v, action, reason, ...(replacement ? { replacement } : {}) }));
}
const earlier = (existsSync(join(root, 'releases')) ? readdirSync(join(root, 'releases')) : []).filter((name) => /^[0-9]+\.[0-9]+\.[0-9]+\.json$/.test(name)).map((name) => name.slice(0, -5))
  .filter((name) => { const x = name.split('.').map(Number), y = version.split('.').map(Number); return (x[0] - y[0] || x[1] - y[1] || x[2] - y[2]) < 0; })
  .sort((a, b) => { const x = a.split('.').map(Number), y = b.split('.').map(Number); return x[0] - y[0] || x[1] - y[1] || x[2] - y[2]; }).pop();
for (const entry of (earlier ? JSON.parse(readFileSync(join(root, 'releases', earlier + '.json'), 'utf8')).withdrawn ?? [] : [])) {
  assert((manifest.withdrawn ?? []).some((kept) => kept.version === entry.version), `${earlier} withdrew ${entry.version}; keep it in withdrawn`);
}
// Each component records the version of what it runs; applySuiteCatalog falls back to the suite version.
for (const [name, product] of Object.entries(products)) if (product.version && manifest.components[name]) manifest.components[name].version = product.version;
if (products.embermend?.version) manifest.components['embermend-worker'].version = products.embermend.version;
if (products.cindertrace?.version) manifest.components['cindertrace-collector'].version = products.cindertrace.version;
if (products.embermend) manifest.components.magnus.embermendProtocol = products.magnus.embermendProtocol;
applyMagnusUpgradeContract(manifest, products);
const datastoreVersion = { [DATASTORE_IMAGES.redis]: DATASTORE_VERSIONS.redis, [DATASTORE_IMAGES.qdrant]: DATASTORE_VERSIONS.qdrant, [DATASTORE_IMAGES.postgres17]: DATASTORE_VERSIONS.postgres17, [DATASTORE_IMAGES.postgres18]: DATASTORE_VERSIONS.postgres18 };
for (const [name, spec] of Object.entries(datastoreReferences)) datastoreVersion[pinned[name]] = spec.version;
for (const component of Object.values(manifest.components)) if (component.kind === 'datastore') component.version = datastoreVersion[component.image] ?? assert.fail('Unreviewed datastore image ' + component.image);
if (magnusAgent) {
  if (!args.check && !args.pinned) {
    const published = execFileSync('npm', ['view', `${magnusAgent.name}@${magnusAgent.version}`, 'dist.integrity'], { encoding: 'utf8' }).trim();
    assert.equal(published, magnusAgent.integrity, `${magnusAgent.name}@${magnusAgent.version}: the registry integrity differs from the inputs`);
  }
  manifest.components.magnus.agentPackage = { ...magnusAgent };
}
// The signed reviewed-extension list the Magnus node agents install (docs/RELEASING.md). It is a
// file of its own, signed separately, so an agent verifies it with the publisher key without the
// manifest; the manifest pins its exact bytes.
const listFile = manifestFile.replace(/\.json$/, '') + '.reviewed-extensions.json';
let listBytes;
if (inputs.reviewedExtensions !== undefined) {
  assert(magnusAgent, 'reviewedExtensions needs a pinned magnusAgent: the agent installs the list');
  const source = inputs.reviewedExtensions;
  if (args.check) {
    assert(existsSync(listFile), 'Nothing to check: ' + listFile);
    listBytes = readFileSync(listFile);
  } else if (typeof source === 'string') {
    listBytes = readFileSync(resolve(dirname(inputsFile), source));
  } else {
    assert(source && typeof source === 'object' && !Array.isArray(source), 'reviewedExtensions is a path or {version, entries}');
    assert.deepEqual(Object.keys(source).filter((key) => !['version', 'issued', 'entries'].includes(key)), [], 'inline reviewedExtensions has version, entries and optionally issued');
    const issued = source.issued ?? new Date().toISOString().replace(/\.\d{3}Z$/, 'Z');
    listBytes = Buffer.from(JSON.stringify({ schema: 1, version: source.version, issued, entries: source.entries }, null, 2) + '\n');
  }
  const list = reviewedExtensionList(listBytes);
  // The list in the release is the one the inputs describe.
  if (typeof source === 'string') {
    const described = resolve(dirname(inputsFile), source);
    if (resolve(described) !== resolve(listFile)) assert(existsSync(described) && readFileSync(described).equals(listBytes), 'The reviewed-extension list differs from ' + source);
  } else {
    assert.equal(list.version, source.version, 'The reviewed-extension list version differs from the inputs');
    assert.deepEqual(list.entries, source.entries, 'The reviewed-extension list entries differ from the inputs');
    if (source.issued !== undefined) assert.equal(list.issued, source.issued, 'The reviewed-extension list issue time differs from the inputs');
  }
  // Versions only grow: an agent refuses a lower one, so a later release never ships one.
  const previous = earlier ? JSON.parse(readFileSync(join(root, 'releases', earlier + '.json'), 'utf8')).components?.magnus?.reviewedExtensions : undefined;
  if (previous) {
    assert(list.version >= previous.version, `The reviewed-extension list version ${list.version} is lower than ${previous.version} in ${earlier}`);
    if (list.version === previous.version) assert.equal(sha256(listBytes), previous.sha256, `${earlier} pins different bytes for reviewed-extension list version ${list.version}; give the list a new version`);
  }
  manifest.components.magnus.reviewedExtensions = { version: list.version, sha256: sha256(listBytes) };
}
applySuiteCatalog(manifest);
const document = JSON.stringify(manifest, null, 2) + '\n';

if (args.check) {
  assert.equal(readFileSync(manifestFile, 'utf8'), document, manifestFile + ' differs from the reviewed contracts and its pinned digests');
  console.log(`releases/${version}.json matches the reviewed contracts (controller ${controllerSHA256})`);
} else {
  writeFileSync(manifestFile, document);
  console.log(`Wrote ${manifestFile} (controller ${controllerSHA256})`);
  if (listBytes) {
    if (!existsSync(listFile) || !readFileSync(listFile).equals(listBytes)) writeFileSync(listFile, listBytes);
    console.log(`Wrote ${listFile} (reviewed-extension list ${manifest.components.magnus.reviewedExtensions.version}, sha256 ${manifest.components.magnus.reviewedExtensions.sha256}); sign it as well as the manifest`);
  }
  for (const [name, image] of Object.entries(pinned)) console.log(`  ${name.padEnd(15)} ${image}`);
}

function sha256(bytes) { return createHash('sha256').update(bytes).digest('hex'); }

// The signed reviewed-extension list contract shared with the Magnus node agent:
// {"schema":1,"version":N,"issued":"ISO-8601 UTC","entries":[{name,version,core,integrity,packageTreeSha256}]}
function reviewedExtensionList(bytes) {
  let list;
  try { list = JSON.parse(bytes.toString('utf8')); } catch { assert.fail('The reviewed-extension list is not JSON'); }
  assert(list && typeof list === 'object' && !Array.isArray(list), 'The reviewed-extension list is an object');
  assert.deepEqual(Object.keys(list).sort(), ['entries', 'issued', 'schema', 'version'], 'The reviewed-extension list has schema, version, issued and entries only');
  assert.equal(list.schema, 1, 'Unsupported reviewed-extension list schema');
  assert(Number.isSafeInteger(list.version) && list.version > 0, 'The reviewed-extension list version is a positive integer');
  assert(typeof list.issued === 'string' && /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,9})?Z$/.test(list.issued) && !Number.isNaN(Date.parse(list.issued)), 'The reviewed-extension list issue time is ISO-8601 UTC');
  assert(Array.isArray(list.entries) && list.entries.length > 0, 'The reviewed-extension list has entries');
  const semver = /^\d+\.\d+\.\d+$/;
  for (const entry of list.entries) {
    assert(entry && typeof entry === 'object' && !Array.isArray(entry), 'A reviewed extension is an object');
    assert.deepEqual(Object.keys(entry).sort(), ['core', 'integrity', 'name', 'packageTreeSha256', 'version'], 'A reviewed extension has name, version, core, integrity and packageTreeSha256 only');
    assert.match(entry.name, /^@[a-z0-9][a-z0-9._-]*\/[a-z0-9][a-z0-9._-]*$/, 'A reviewed extension is a scoped npm package');
    assert.match(entry.version, semver, `${entry.name}: version is an exact X.Y.Z`);
    assert.match(entry.core, semver, `${entry.name}: core is the exact Ardent X.Y.Z`);
    assert.match(entry.integrity, /^sha512-[A-Za-z0-9+/]{86}==$/, `${entry.name}: integrity is an npm sha512 integrity`);
    assert.match(entry.packageTreeSha256, /^[a-f0-9]{64}$/, `${entry.name}: packageTreeSha256 is 64 lowercase hex`);
  }
  const keys = list.entries.map((entry) => `${entry.name}@${entry.version}@${entry.core}`);
  assert.equal(new Set(keys).size, keys.length, 'A reviewed extension is listed once per version and core');
  return list;
}
