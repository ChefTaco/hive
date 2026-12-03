import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { applySuiteCatalog, catalogFor, checkCapabilities, checkServiceCapabilities, compareVersions, suiteCatalog } from './suite-catalog.mjs';
import { assertDatastoreProfileCurrent } from './release-contracts.mjs';

const withSince = (name, since, run) => {
  const capability = suiteCatalog[name].capabilities['events.v1'];
  const previous = capability.since;
  capability.since = since;
  try { return run(); } finally { capability.since = previous; }
};

test('declares the events feed path per product, relative to its browser prefix', () => {
  assert.equal(suiteCatalog.magnus.capabilities['events.v1'].path, '/hive/events');
  assert.equal(suiteCatalog.cindertrace.capabilities['events.v1'].path, '/hive/events');
  assert.equal(suiteCatalog.hiveskills.capabilities['events.v1'].path, '/v1/hive/events');
  assert.equal(suiteCatalog.embermend.capabilities['events.v1'].path, '/api/v1/hive/events');
  assert.equal(suiteCatalog.hivemem.capabilities['events.v1'].path, '/hive/events');
  // The first released version serving each feed.
  const since = { magnus: '2.8.0', cindertrace: '0.5.0', hiveskills: '1.6.0', embermend: '0.2.0', hivemem: '1.11.0' };
  for (const [name, version] of Object.entries(since)) assert.equal(suiteCatalog[name].capabilities['events.v1'].since, version, name);
  assert.equal(suiteCatalog['hive-registry'].capabilities['inventory.v1'].since, '1.4.0');
  // Cindertrace serves its own audit as HiveAuditRecord v1 from 0.10.0.
  assert.deepEqual(suiteCatalog.cindertrace.capabilities['audit.v1'], { path: '/audit/export', since: '0.10.0' });
  for (const [name, entry] of Object.entries(suiteCatalog)) if (entry.capabilities) assert.ok(entry.connection.browserPrefix, name);
});

test('emits a capability only from its since version, and only its path', () => {
  withSince('magnus', null, () => assert.equal(catalogFor('magnus', '99.0.0').capabilities, undefined, 'since null is never emitted'));
  withSince('magnus', '2.8.0', () => {
    assert.equal(catalogFor('magnus', '2.7.9').capabilities, undefined);
    assert.equal('capabilities' in catalogFor('magnus', '2.7.9'), false);
    assert.deepEqual(catalogFor('magnus', '2.8.0').capabilities, { 'events.v1': { path: '/hive/events' } });
    assert.deepEqual(catalogFor('magnus', '2.10.0').capabilities, { 'events.v1': { path: '/hive/events' } });
    assert.deepEqual(Object.keys(catalogFor('magnus', '3.0.0')).slice(-3), ['connection', 'capabilities', 'serviceCapabilities']);
    const manifest = applySuiteCatalog({ version: '9.9.9', components: { magnus: { version: '2.8.1' }, cindertrace: { version: '0.4.0' }, emberpath: {} } });
    assert.deepEqual(manifest.components.magnus.catalog.capabilities, { 'events.v1': { path: '/hive/events' } });
    assert.equal(manifest.components.cindertrace.catalog.capabilities, undefined);
    assert.equal(manifest.components.emberpath.catalog.capabilities, undefined);
    assert.equal(manifest.components.emberpath.version, '9.9.9');
  });
  assert.equal(suiteCatalog.magnus.capabilities['events.v1'].since, '2.8.0', 'the source catalog is not changed');
});

test('older pins do not advertise the HiveMem feed or the Cindertrace audit export', () => {
  assert.equal(catalogFor('hivemem', '1.10.0').capabilities, undefined);
  assert.equal(catalogFor('hivemem', '1.9.1').capabilities, undefined);
  assert.deepEqual(catalogFor('hivemem', '1.11.0').capabilities, { 'events.v1': { path: '/hive/events' } });
  assert.deepEqual(catalogFor('hivemem', '1.11.0').serviceCapabilities, [{ name: 'memory.v1', since: '1.9.1' }]);
  assert.deepEqual(catalogFor('cindertrace', '0.9.0').capabilities, { 'events.v1': { path: '/hive/events' } });
  assert.deepEqual(catalogFor('cindertrace', '0.10.0').capabilities, { 'events.v1': { path: '/hive/events' }, 'audit.v1': { path: '/audit/export' } });
});

test('refuses malformed capability declarations', () => {
  const entry = (capabilities, browserPrefix = '/api/example') => ({ connection: { browserPrefix }, capabilities });
  for (const bad of [
    entry([]),
    entry({ 'Events.V1': { path: '/x', since: null } }),
    entry({ 'events.v1': { path: 'relative', since: null } }),
    entry({ 'events.v1': { path: '/a/../b', since: null } }),
    entry({ 'events.v1': { path: '/x', since: 'latest' } }),
    entry({ 'events.v1': { path: '/x', since: null, token: 'fake' } }),
    entry({ 'events.v1': { path: '/x', since: null } }, null),
  ]) assert.throws(() => checkCapabilities('example', bad), /Suite catalog example/, JSON.stringify(bad));
  checkCapabilities('example', entry({ 'events.v1': { path: '/v1/hive/events', since: '1.6.0' } }));
});

test('declares the service capabilities other products negotiate, with the first version offering each', () => {
  const declared = Object.fromEntries(Object.entries(suiteCatalog).filter(([, entry]) => entry.serviceCapabilities).map(([name, entry]) => [name, entry.serviceCapabilities]));
  assert.deepEqual(declared, {
    emberpath: [{ name: 'emberpath.execution-trace.v1', since: '2.6.0' }, { name: 'retry-signal.v1', since: '2.6.0' }],
    hivemem: [{ name: 'memory.v1', since: '1.9.1' }],
    hiveskills: [{ name: 'skills.pinned-release.v1', since: '1.9.0' }],
    magnus: [{ name: 'ardent.recovery.v1', since: '3.3.0' }, { name: 'ardent.lineage.v1', since: '3.3.0' }, { name: 'artifact-transfer.v2', since: '3.3.0' }],
  });
  // Browser capabilities are a separate declaration and stay as they are.
  assert.deepEqual(suiteCatalog.magnus.capabilities, { 'events.v1': { path: '/hive/events', since: '2.8.0' } });
});

test('emits every released service capability with its since, whatever the pinned version', () => {
  // The registry compares since with the version it records; an external Magnus runs its own.
  const magnus = [{ name: 'ardent.recovery.v1', since: '3.3.0' }, { name: 'ardent.lineage.v1', since: '3.3.0' }, { name: 'artifact-transfer.v2', since: '3.3.0' }];
  assert.deepEqual(catalogFor('magnus', '3.2.1').serviceCapabilities, magnus);
  assert.deepEqual(catalogFor('magnus', '3.3.0').serviceCapabilities, magnus);
  assert.deepEqual(catalogFor('hivemem', '1.9.1').serviceCapabilities, [{ name: 'memory.v1', since: '1.9.1' }]);
  assert.equal('serviceCapabilities' in catalogFor('hivexui', '0.11.0'), false);
  const entry = suiteCatalog.hiveskills.serviceCapabilities[0];
  const previous = entry.since;
  entry.since = null;
  try { assert.equal('serviceCapabilities' in catalogFor('hiveskills', '9.0.0'), false, 'since null is never emitted'); } finally { entry.since = previous; }
  const manifest = applySuiteCatalog({ version: '9.9.9', components: { emberpath: { version: '2.5.4' }, oathweave: {} } });
  assert.deepEqual(manifest.components.emberpath.catalog.serviceCapabilities.map(({ name }) => name), ['emberpath.execution-trace.v1', 'retry-signal.v1']);
  assert.equal(manifest.components.oathweave.catalog.serviceCapabilities, undefined);
});

test('refuses malformed service capability declarations', () => {
  for (const bad of [{}, [], Array.from({ length: 33 }, (_, index) => ({ name: `c${index}.v1`, since: null })),
    [{ name: 'Retry.V1', since: null }], [{ name: 'retry-signal.v1', since: 'latest' }], [{ name: 'retry-signal.v1', since: '1.0.0', token: 'fake' }],
    [{ since: '1.0.0' }], ['retry-signal.v1'], [{ name: 'retry-signal.v1', since: '1.0.0' }, { name: 'retry-signal.v1', since: '2.0.0' }]])
    assert.throws(() => checkServiceCapabilities('example', { serviceCapabilities: bad }), /Suite catalog example/, JSON.stringify(bad));
  checkServiceCapabilities('example', { serviceCapabilities: [{ name: 'retry-signal.v1', since: '2.6.0' }, { name: 'future.v1', since: null }] });
  checkServiceCapabilities('example', {});
});

// The ingress mapping of each browser prefix, read from the Caddyfile: a handle_path block that
// strips the prefix and may rewrite it to another root, or a handle that strips it explicitly.
const caddyfile = readFileSync(new URL('../../deployment/Caddyfile', import.meta.url), 'utf8');
function ingressMapping(prefix) {
  const escaped = prefix.replace(/[.*+?^${}()|[\]\\/]/g, '\\$&');
  const block = new RegExp(`\\n\\thandle_path ${escaped}/\\* \\{\\n((?:\\t\\t.*\\n)+)\\t\\}`).exec(caddyfile);
  if (block) {
    const rewrite = /^\t\trewrite \* (\S*)\{uri\}$/m.exec(block[1]);
    return (rest) => (rewrite ? rewrite[1] : '') + rest;
  }
  assert.match(caddyfile, new RegExp(`\\n\\t\\tpath ${escaped}/\\*\\n`), `${prefix} has no ingress route`);
  assert.match(caddyfile, new RegExp(`\\n\\t\\turi strip_prefix ${escaped}\\n`), `${prefix} is routed but not stripped`);
  return (rest) => rest;
}
// Where each product serves each capability natively.
const nativeRoutes = {
  'events.v1': { magnus: '/api/v1/hive/events', cindertrace: '/api/v1/hive/events', hiveskills: '/v1/hive/events', embermend: '/api/v1/hive/events', hivemem: '/v1/hive/events' },
  'audit.v1': { cindertrace: '/api/v1/audit/export' },
  'inventory.v1': { 'hive-registry': '/v1/inventory' },
};

test('every declared capability reaches the product route through the ingress', () => {
  for (const [capability, routes] of Object.entries(nativeRoutes)) {
    const declared = Object.entries(suiteCatalog).filter(([, entry]) => entry.capabilities?.[capability]).map(([name]) => name).sort();
    assert.deepEqual(declared, Object.keys(routes).sort(), capability);
  }
  for (const [name, entry] of Object.entries(suiteCatalog)) {
    for (const [capability, { path }] of Object.entries(entry.capabilities ?? {})) {
      const prefix = entry.connection.browserPrefix;
      assert.equal(ingressMapping(prefix)(path), nativeRoutes[capability]?.[name], `${name} ${capability}: ${prefix}${path}`);
    }
  }
  // The registry serves only its allowlisted reads through the ingress: the inventory is one.
  assert.match(caddyfile, /@registry_read path_regexp \^\/v1\/\(installation\|inventory\|/);
  // Magnus is default deny behind the prefix: its feed must be on the browser allowlist.
  const allowlist = caddyfile.slice(caddyfile.indexOf('@magnus_browser expression'), caddyfile.indexOf('handle @magnus_browser'));
  assert.match(allowlist, /\{path\} == "\/api\/v1\/hive\/events"/);
});

// What the Magnus browser allowlist lets through, read from the Caddyfile's own expression: the
// exact paths and anchored patterns it lists for a method, applied to a path as Magnus sees it.
function magnusBrowserAllows(method, path) {
  const allowlist = caddyfile.slice(caddyfile.indexOf('@magnus_browser expression'), caddyfile.indexOf('handle @magnus_browser'));
  const section = new RegExp(`\\(\\{method\\} == "${method}" && \\(\\n([\\s\\S]*?)\\n\\t\\t\\t\\)\\)`).exec(allowlist)?.[1] ?? '';
  const exact = [...section.matchAll(/\{path\} == "([^"]+)"/g)].map((match) => match[1]);
  const patterns = [...section.matchAll(/\{path\}\.matches\("([^"]+)"\)/g)].map((match) => match[1]);
  for (const pattern of patterns) assert.match(pattern, /^\^.*\$$/, `An allowlist pattern is not anchored: ${pattern}`);
  return exact.includes(path) || patterns.some((pattern) => new RegExp(pattern).test(path));
}

test('the Magnus browser allowlist takes the captured-skill review routes and no other registry route', () => {
  const registry = '/api/v1/hermes-registry';
  // The console's review page: the captures that wait, one revision to read, and the decision.
  for (const [method, path] of [
    ['GET', `${registry}/held-captures`],
    ['GET', `${registry}/revisions/skill/example-skill/3`],
    ['GET', `${registry}/revisions/plugin/example-plugin/12`],
    ['POST', `${registry}/revisions/skill/example-skill/3/consent`],
    ['POST', `${registry}/revisions/plugin/example-plugin/12/consent`],
    ['POST', `${registry}/revisions/skill/example-skill/3/reject`],
  ]) assert.equal(magnusBrowserAllows(method, path), true, `${method} ${path} is refused`);
  // Other methods, another shape of the same paths, and a refusal of anything but a skill.
  for (const [method, path] of [
    ['POST', `${registry}/held-captures`], ['DELETE', `${registry}/held-captures`], ['GET', `${registry}/held-captures/extra`], ['GET', `${registry}/held-captures/`],
    ['POST', `${registry}/revisions/skill/example-skill/3`], ['PUT', `${registry}/revisions/skill/example-skill/3`], ['PATCH', `${registry}/revisions/skill/example-skill/3`],
    ['DELETE', `${registry}/revisions/skill/example-skill/3`], ['GET', `${registry}/revisions`], ['GET', `${registry}/revisions/skill`], ['GET', `${registry}/revisions/skill/example-skill`],
    ['GET', `${registry}/revisions/skill/example-skill/3/extra`], ['GET', `${registry}/revisions/skill/example-skill/3/`], ['GET', `${registry}/revisions/skill//3`],
    ['GET', `${registry}/revisions/skill/example-skill/3/consent`], ['PUT', `${registry}/revisions/skill/example-skill/3/consent`], ['DELETE', `${registry}/revisions/skill/example-skill/3/consent`],
    ['POST', `${registry}/revisions/skill/example-skill/3/consent/extra`], ['POST', `${registry}/revisions/skill/example-skill/consent`], ['POST', `${registry}/revisions/skill/example-skill/3/approve`],
    ['GET', `${registry}/revisions/skill/example-skill/3/reject`], ['POST', `${registry}/revisions/plugin/example-plugin/12/reject`], ['POST', `${registry}/revisions/skill/example-skill/3/reject/extra`],
    ['POST', `${registry}/revisions/skill/example-skill/reject`], ['POST', '/api/v1/hermes-registry-other/revisions/skill/example-skill/3/consent'], ['GET', '/api/v2/hermes-registry/held-captures'],
  ]) assert.equal(magnusBrowserAllows(method, path), false, `${method} ${path} is allowed`);
  // The rest of the registry stays machine-only for a browser: its status, publishing and
  // assignment, and every route a registry client calls with its own token.
  for (const [method, path] of [
    ['GET', `${registry}/status`], ['GET', registry], ['GET', `${registry}/`], ['POST', `${registry}/revisions`], ['POST', `${registry}/clients`], ['POST', `${registry}/sources/refresh`],
    ['POST', `${registry}/targets`], ['PUT', `${registry}/profile-groups/profile-1`], ['GET', `${registry}/manifest`], ['GET', `${registry}/profiles`], ['GET', `${registry}/policy`],
    ['GET', `${registry}/artifacts/skill/example-skill/3`], ['POST', `${registry}/core/slot`], ['POST', `${registry}/core/receipts`], ['POST', `${registry}/tool-surface`],
    ['POST', `${registry}/policy/receipts`], ['POST', `${registry}/capture`], ['POST', `${registry}/receipts`], ['POST', `${registry}/inventory`],
  ]) assert.equal(magnusBrowserAllows(method, path), false, `${method} ${path} is allowed`);
  // The reader agrees with routes this file already relies on.
  assert.equal(magnusBrowserAllows('GET', '/api/v1/hive/events'), true);
  assert.equal(magnusBrowserAllows('GET', '/api/v1/nodes/node-1'), true);
  assert.equal(magnusBrowserAllows('POST', '/api/v1/heartbeat'), false);
  assert.equal(magnusBrowserAllows('TRACE', '/api/v1/nodes'), false);
  // The registry client's port keeps its own list, and the review routes are not on it.
  const agents = caddyfile.slice(caddyfile.indexOf('@magnus_agent expression'), caddyfile.indexOf('handle @magnus_agent {'));
  assert.match(agents, /hermes-registry\/capture/);
  assert.doesNotMatch(agents, /held-captures|hermes-registry\/revisions/);
  // The decisions are short texts: they take the small request body ceiling, not Magnus's general one.
  assert.match(caddyfile, /\n\t\t\t@magnus_registry_decision \{\n\t\t\t\tmethod POST\n\t\t\t\tpath_regexp \^\/api\/v1\/hermes-registry\/revisions\/\[\^\/\]\+\/\[\^\/\]\+\/\[\^\/\]\+\/\(consent\|reject\)\$\n\t\t\t\}\n\t\t\trequest_body @magnus_registry_decision \{\n\t\t\t\tmax_size 16KiB\n\t\t\t\}\n/);
});

test('reads the ingress mappings it relies on', () => {
  assert.equal(ingressMapping('/api/magnus')('/nodes'), '/api/v1/nodes');
  assert.equal(ingressMapping('/api/hiveskills')('/v1/skills'), '/v1/skills');
  assert.equal(ingressMapping('/api/embermend')('/api/v1/plans'), '/api/v1/plans');
  assert.equal(ingressMapping('/api/hivemem')('/x'), '/v1/x');
  assert.throws(() => ingressMapping('/api/nowhere'), /no ingress route/);
});

test('versions compare numerically, part by part', () => {
  assert.equal(compareVersions('2.10.0', '2.9.9'), 1);
  assert.equal(compareVersions('2.9.9', '2.10.0'), -1);
  assert.equal(compareVersions('3.6.1', '3.6.1'), 0);
  assert.equal(compareVersions('3.6', '3.6.0'), 0);
  assert.equal(compareVersions('3.10.0', '3.2.1'), 1);
  // A superseded datastore profile may be selected up to its last release, and not after.
  assert.doesNotThrow(() => assertDatastoreProfileCurrent('3.6.1', 'runtime-2026-11-xslt'));
  assert.doesNotThrow(() => assertDatastoreProfileCurrent('3.2.10', 'runtime-2026-11-xslt'));
  assert.throws(() => assertDatastoreProfileCurrent('3.6.2', 'runtime-2026-11-xslt'), /superseded/);
  assert.throws(() => assertDatastoreProfileCurrent('3.10.0', 'runtime-2026-11'), /superseded/);
  assert.doesNotThrow(() => assertDatastoreProfileCurrent('3.7.0', 'runtime-2026-11-pg1712'));
  assert.throws(() => assertDatastoreProfileCurrent('3.8.0', 'runtime-2026-11-pg1712'), /superseded/);
  assert.doesNotThrow(() => assertDatastoreProfileCurrent('3.14.0', 'runtime-2026-11-pg1712-xslt'));
  assert.throws(() => assertDatastoreProfileCurrent('3.14.1', 'runtime-2026-11-pg1712-xslt'), /superseded/);
  assert.doesNotThrow(() => assertDatastoreProfileCurrent('3.14.3', 'runtime-2026-11-pg1712-zstd'));
  assert.throws(() => assertDatastoreProfileCurrent('3.15.0', 'runtime-2026-11-pg1712-zstd'), /superseded/);
  assert.doesNotThrow(() => assertDatastoreProfileCurrent('3.21.2', 'runtime-2026-11-pg1712-zstd-openssl'));
  assert.throws(() => assertDatastoreProfileCurrent('3.21.3', 'runtime-2026-11-pg1712-zstd-openssl'), /superseded/);
  assert.doesNotThrow(() => assertDatastoreProfileCurrent('3.21.2', 'runtime-2026-11-pg1712-zstd-openssl3510'));
  assert.throws(() => assertDatastoreProfileCurrent('3.21.3', 'runtime-2026-11-pg1712-zstd-openssl3510'), /superseded/);
  assert.doesNotThrow(() => assertDatastoreProfileCurrent('9.9.9', 'runtime-2026-12-openssl404'));
});
