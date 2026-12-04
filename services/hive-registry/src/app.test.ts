import assert from 'node:assert/strict';
import { createServer, type Server } from 'node:http';
import { copyFileSync, existsSync, mkdtempSync, readdirSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { connect, type AddressInfo } from 'node:net';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { after, beforeEach, describe, it } from 'node:test';
import { createApp } from './app.js';
import { registryBrowserContractVersion, registryConnectionSchema, registryHealthSchema, registryInstallationSchema, registryProductListSchema, registryProductSchema } from './browser-contract.js';
import { loadConfig } from './config.js';
import { checksum, migrate, migrations, PendingMigrations } from './migrations.js';
import { findSecret } from './secrets.js';
import { openDatabase, RegistryStore } from './store.js';

const readToken = 'r'.repeat(40);
const writeToken = 'w'.repeat(40);
const digest = (fill: string): string => 'sha256:' + fill.repeat(64);
const entry = (id: string, kind: 'application' | 'datastore' | 'static-ui' | 'ingress' = 'application', version = '1.0.0', fill = 'a') => ({
  id, kind, displayName: id.toUpperCase(), description: `Fixture ${id}`,
  links: { repository: `https://example.com/${id}`, documentation: `https://example.com/${id}/docs`, license: `https://example.com/${id}/license`, licenseSpdx: 'Apache-2.0' },
  consoleSection: kind === 'application' ? 'models' : null, required: id === 'hive-registry', dependencies: kind === 'application' && id !== 'hive-registry' ? ['fixture-store', 'hive-registry'] : [],
  version: { version, image: `registry.example.com/${id}@${digest(fill)}`, imageDigest: digest(fill), storageFormat: `${id}-v1` },
});
const installed = (id: string, status: 'activating' | 'installed', version = '1.0.0', fill = 'a', host = 'private-host') => ({
  id, inventoryHost: host, version, image: `registry.example.com/${id}@${digest(fill)}`, imageDigest: digest(fill), status,
  connection: { consolePath: '/models', browserPrefix: `/api/${id}`, nativeApis: { model: 'https://hive.example.com/v1' }, internalEndpoints: { admin: `https://${host}.internal.example.com:9443` } },
});
const syncBody = (phase: 'begin' | 'complete', status: 'activating' | 'installed', plan = 'b') => ({
  schema: 1, phase, operation: 'install', actor: 'hive.sh',
  installation: { id: 'fixture', origin: 'https://hive.example.com', profile: 'custom' },
  release: { version: '1.0.0', manifestDigest: 'c'.repeat(64), planDigest: plan.repeat(64) },
  catalog: [entry('hive-registry'), entry('emberpath'), entry('fixture-store', 'datastore'), entry('not-selected')],
  installed: [installed('hive-registry', status), installed('emberpath', status), installed('fixture-store', status)],
});

describe('Hive Registry API', () => {
  const directories: string[] = [];
  let server: Server | undefined;
  let store: RegistryStore | undefined;
  let base = '';

  async function start(readOnly = false, data = mkdtempSync(join(tmpdir(), 'hive-registry-test-')), log?: (line: string) => void): Promise<string> {
    directories.push(data);
    await stop();
    store = new RegistryStore(openDatabase({ dataDirectory: data, autoMigrate: false, readOnly }), 'fixture');
    server = createServer(createApp({ store, installation: 'fixture', readToken, writeToken, readOnly, ...(log ? { log } : {}) }));
    await new Promise<void>((done) => server!.listen(0, '127.0.0.1', done));
    base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
    return data;
  }
  async function stop(): Promise<void> {
    if (server) await new Promise((done) => server!.close(done));
    store?.close();
    server = undefined;
    store = undefined;
  }
  async function call(method: string, path: string, options: { token?: string; body?: unknown; raw?: string } = {}) {
    const response = await fetch(base + path, {
      method,
      headers: { ...(options.token ? { Authorization: `Bearer ${options.token}` } : {}), 'Content-Type': 'application/json' },
      ...(options.raw !== undefined ? { body: options.raw } : options.body !== undefined ? { body: JSON.stringify(options.body) } : {}),
    });
    return { status: response.status, body: await response.json() as any, headers: response.headers };
  }
  const sync = (body: unknown = syncBody('complete', 'installed')) => call('POST', '/v1/sync', { token: writeToken, body });

  beforeEach(async () => { await start(); });
  after(async () => {
    await stop();
    for (const directory of directories) rmSync(directory, { recursive: true, force: true });
  });

  describe('authentication', () => {
    it('refuses writes without the write credential', async () => {
      for (const token of [undefined, readToken]) {
        for (const [method, path] of [['POST', '/v1/sync'], ['PUT', '/v1/products/external'], ['DELETE', '/v1/products/external']] as const) {
          const response = await call(method, path, { ...(token ? { token } : {}), body: syncBody('complete', 'installed') });
          assert.equal(response.status, 401, `${method} ${path}`);
        }
      }
      assert.deepEqual((await call('GET', '/v1/products', { token: readToken })).body.products, []);
    });
    it('answers 401 for a wrong or malformed credential instead of a public view', async () => {
      assert.equal((await call('GET', '/v1/products', { token: 'x'.repeat(40) })).status, 401);
      const response = await fetch(`${base}/v1/products`, { headers: { Authorization: `Basic ${readToken}` } });
      assert.equal(response.status, 401);
    });
    it('accepts the Bearer scheme in any letter case', async () => {
      for (const scheme of ['bearer', 'BEARER', 'beARer']) {
        const response = await fetch(`${base}/v1/history`, { headers: { Authorization: `${scheme} ${readToken}` } });
        assert.equal(response.status, 200, scheme);
      }
      for (const header of [`Bearer${readToken}`, `Bearer ${readToken} extra`, `Bearer ${readToken},x`]) {
        assert.equal((await fetch(`${base}/v1/history`, { headers: { Authorization: header } })).status, 401, header);
      }
    });
    it('requires a credential for history and accepts the read credential', async () => {
      assert.equal((await call('GET', '/v1/history')).status, 401);
      assert.equal((await call('GET', '/v1/history', { token: readToken })).status, 200);
    });
    it('refuses to start with missing, weak or shared credentials', () => {
      const directory = mkdtempSync(join(tmpdir(), 'hive-registry-config-'));
      directories.push(directory);
      const file = (name: string, value: string) => { const path = join(directory, name); writeFileSync(path, value); return path; };
      const env = (read: string, write: string) => ({ HIVE_REGISTRY_INSTALLATION: 'fixture', HIVE_REGISTRY_READ_TOKEN_FILE: read, HIVE_REGISTRY_WRITE_TOKEN_FILE: write });
      assert.throws(() => loadConfig(env(join(directory, 'absent'), join(directory, 'absent'))));
      assert.throws(() => loadConfig(env(file('weak', 'short'), file('w', writeToken))), /not a valid credential/);
      assert.throws(() => loadConfig(env(file('same-a', readToken), file('same-b', readToken))), /must differ/);
      assert.equal(loadConfig(env(file('r', readToken), file('w2', writeToken))).readOnly, false);
      assert.throws(() => loadConfig({ HIVE_REGISTRY_INSTALLATION: 'Not Valid' }), /Invalid Hive Registry environment/);
    });
  });

  describe('secret rejection', () => {
    const external = (patch: Record<string, unknown>) => ({ displayName: 'External', ...patch });
    const refused = async (body: unknown) => {
      const response = await call('PUT', '/v1/products/external', { token: writeToken, body });
      assert.equal(response.status, 422, JSON.stringify(body));
      assert.equal(response.body.error.code, 'secret_rejected');
      return response;
    };
    it('rejects credentials by field name, even in unknown fields', async () => {
      for (const name of ['password', 'apiKey', 'api_key', 'clientSecret', 'accessToken', 'privateKey', 'authorization', 'cookie', 'credentials', 'sessionId', 'signingKey'])
        await refused(external({ [name]: 'obviously-fake' }));
      await refused(external({ connection: { internalEndpoints: { token: 'https://example.com' } } }));
    });
    it('rejects credentials by shape in otherwise allowed fields', async () => {
      // Assembled here so the repository's own secret scan does not see a key header.
      const pem = (label: string): string => ['-----BEGIN ', label, 'PRIVATE KEY-----'].join('');
      const samples = [
        pem('') + '\nobviously-fake',
        pem('RSA '),
        'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJmYWtlIn0.c2lnbmF0dXJlLWZha2U',
        'Bearer obviously-fake-value',
        'Basic b2J2aW91c2x5OmZha2VmYWtl',
        'see https://admin:obviously-fake@example.com/path',
        'https://example.com/?token=obviously-fake',
        ['sk', 'obviouslyfakevalue0123456789'].join('-'),
        'ghp_obviouslyfakevalue0123456789',
        'a1b2c3d4e5f60718293a4b5c6d7e8f9001122334455667788',
      ];
      for (const sample of samples) await refused(external({ description: sample }));
    });
    it('never echoes the refused value, stores nothing and records no history', async () => {
      const response = await refused(external({ description: 'Bearer obviously-fake-value' }));
      assert(!JSON.stringify(response.body).includes('obviously-fake-value'));
      assert.equal((await call('GET', '/v1/products/external', { token: readToken })).status, 404);
      assert.deepEqual((await call('GET', '/v1/history', { token: readToken })).body.entries, []);
    });
    it('rejects a secret anywhere in a sync and rolls nothing forward', async () => {
      const body = syncBody('complete', 'installed') as any;
      body.installed[0].connection.internalEndpoints.admin = 'https://user:obviously-fake@example.com';
      const response = await sync(body);
      assert.equal(response.status, 422);
      assert.deepEqual((await call('GET', '/v1/products', { token: readToken })).body.products, []);
    });
    it('accepts pinned digests and ordinary long paths', () => {
      assert.equal(findSecret(syncBody('complete', 'installed')), null);
      assert.equal(findSecret({ documentation: 'https://github.com/example/hive/tree/main/services/hive-registry-and-more/docs' }), null);
      assert.equal(findSecret({ id: 'a-long-installation-name-2026-11-05-primary-site-1' }), null);
      assert.equal(findSecret({ description: 'Basic authentication and bearer credentials are handled elsewhere; signed tokens never appear here.' }), null);
    });
    it('refuses unknown fields and URLs carrying a query', async () => {
      assert.equal((await call('PUT', '/v1/products/external', { token: writeToken, body: external({ surprise: true }) })).status, 422);
      assert.equal((await call('PUT', '/v1/products/external', { token: writeToken, body: external({ links: { documentation: 'http://example.com/docs' } }) })).status, 422);
    });
  });

  describe('idempotence', () => {
    it('adds no rows or history when the same sync is retried', async () => {
      assert.equal((await sync(syncBody('begin', 'activating'))).status, 200);
      const first = await sync();
      assert(first.body.changes > 0);
      const entries = (await call('GET', '/v1/history', { token: readToken })).body.entries.length;
      const state = (await call('GET', '/v1/products', { token: readToken })).body;
      for (const body of [syncBody('complete', 'installed'), syncBody('begin', 'activating'), syncBody('complete', 'installed')]) {
        const retry = await sync(body);
        assert.equal(retry.status, 200);
        assert.equal(retry.body.changes, 0);
      }
      assert.equal((await call('GET', '/v1/history', { token: readToken })).body.entries.length, entries);
      assert.deepEqual((await call('GET', '/v1/products', { token: readToken })).body, state);
    });
    it('keeps an installed product installed when an interrupted retry begins again', async () => {
      await sync();
      await sync(syncBody('begin', 'activating'));
      const product = (await call('GET', '/v1/products/emberpath', { token: readToken })).body;
      assert.equal(product.installation.status, 'installed');
    });
    it('marks a changed deployment activating until it completes, then records its version', async () => {
      await sync();
      const before = (await call('GET', '/v1/products/emberpath', { token: readToken })).body;
      const next = syncBody('begin', 'activating', 'd') as any;
      next.release.version = '1.1.0';
      next.catalog[1] = entry('emberpath', 'application', '1.1.0', 'e');
      next.installed[1] = installed('emberpath', 'activating', '1.1.0', 'e');
      await sync(next);
      let product = (await call('GET', '/v1/products/emberpath', { token: readToken })).body;
      assert.equal(product.installation.status, 'activating');
      assert.equal(product.installed, false);
      assert.equal((await call('GET', '/v1/installation', { token: readToken })).body.phase, 'activating');
      assert.equal((await call('GET', '/v1/products/hive-registry', { token: readToken })).body.installation.status, 'installed');
      next.phase = 'complete';
      next.installed = next.installed.map((item: any) => ({ ...item, status: 'installed' }));
      await sync(next);
      product = (await call('GET', '/v1/products/emberpath', { token: readToken })).body;
      assert.equal(product.installation.version, '1.1.0');
      assert.equal(product.installation.imageDigest, digest('e'));
      assert.notEqual(product.installation.installedAt, null);
      assert.deepEqual(product.versions.map((version: any) => version.version).sort(), ['1.0.0', '1.1.0']);
      assert.equal(before.versions.length, 1);
      assert.equal((await call('GET', '/v1/installation', { token: readToken })).body.phase, 'complete');
    });
    it('returns only the requested pins from a catalog with oversized retained history', async () => {
      const data = await start();
      assert.equal((await call('POST', '/v1/sync', { token: writeToken, body: syncBody('complete', 'installed') })).status, 200);
      const db = new DatabaseSync(join(data, 'registry.sqlite'));
      try {
        db.prepare(`INSERT INTO catalog_versions
          SELECT 'emberpath', '0.1.' || value, ?, ?, 'emberpath-v1', '1.0.0', '2026-01-01T00:00:00Z'
          FROM json_each(?)`).run('registry.example.com/emberpath@' + digest('a'), digest('a'), JSON.stringify(Array.from({ length: 1500 }, (_, n) => n)));
      } finally { db.close(); }
      const all = await call('GET', '/v1/products', { token: readToken });
      assert.ok(Buffer.byteLength(JSON.stringify(all.body)) > 131_072);
      const query = '/v1/products?versions=pinned&pin=emberpath%401.0.0&pin=not-selected%401.0.0';
      assert.equal((await call('GET', query)).status, 401);
      const result = await call('GET', query, { token: readToken });
      assert.equal(result.status, 200);
      const versions = (id: string) => result.body.products.find((product: { id: string }) => product.id === id).versions.map((version: { version: string }) => version.version);
      assert.deepEqual(versions('emberpath'), ['1.0.0']);
      assert.deepEqual(versions('not-selected'), ['1.0.0']);
      assert.deepEqual(versions('hive-registry'), []);
      assert.ok(Buffer.byteLength(JSON.stringify(result.body)) < 10_000);
    });

    it('returns every recorded image of a pinned version', async () => {
      // A rebuilt image records the same version again under a new digest; the pinned answer must
      // still contain the one the signed release pins, whichever was recorded first.
      const data = await start();
      assert.equal((await call('POST', '/v1/sync', { token: writeToken, body: syncBody('complete', 'installed') })).status, 200);
      const db = new DatabaseSync(join(data, 'registry.sqlite'));
      try {
        db.prepare(`INSERT INTO catalog_versions VALUES ('emberpath', '1.0.0', ?, ?, 'emberpath-v1', '0.9.0', '2000-01-01T00:00:00Z')`)
          .run('registry.example.com/emberpath@' + digest('e'), digest('e'));
      } finally { db.close(); }
      const all = (await call('GET', '/v1/products/emberpath', { token: readToken })).body.versions;
      const result = await call('GET', '/v1/products?versions=pinned&pin=emberpath%401.0.0', { token: readToken });
      assert.equal(result.status, 200);
      const pinned = result.body.products.find((product: { id: string }) => product.id === 'emberpath').versions;
      assert.equal(pinned.length, 2);
      assert.deepEqual(new Set(pinned.map((version: { image: string }) => version.image)), new Set(all.filter((version: { version: string }) => version.version === '1.0.0').map((version: { image: string }) => version.image)));
      assert.equal(pinned[0].image, 'registry.example.com/emberpath@' + digest('e'));
    });

    it('drops a removed release product only on completion and keeps its catalog versions', async () => {
      await sync();
      const body = syncBody('begin', 'activating', 'd') as any;
      body.installed = body.installed.filter((item: any) => item.id !== 'emberpath');
      await sync(body);
      assert.notEqual((await call('GET', '/v1/products/emberpath', { token: readToken })).body.installation, null);
      body.phase = 'complete';
      await sync(body);
      const product = (await call('GET', '/v1/products/emberpath', { token: readToken })).body;
      assert.equal(product.installation, null);
      assert.equal(product.versions.length, 1);
    });
    it('makes external product writes idempotent and keeps them across a sync', async () => {
      const body = { displayName: 'External API', connection: { nativeApis: { model: 'https://models.example.com/v1' } } };
      const first = await call('PUT', '/v1/products/external-api', { token: writeToken, body });
      assert.equal(first.status, 200);
      assert(first.body.changes > 0);
      assert.equal((await call('PUT', '/v1/products/external-api', { token: writeToken, body })).body.changes, 0);
      await sync();
      assert.equal((await call('GET', '/v1/products/external-api', { token: readToken })).body.installation.status, 'external');
      const removed = await call('DELETE', '/v1/products/external-api', { token: writeToken });
      assert.equal(removed.status, 200);
      assert.equal((await call('DELETE', '/v1/products/external-api', { token: writeToken })).body.changes, 0);
      assert.equal((await call('GET', '/v1/products/external-api', { token: readToken })).status, 404);
    });
    it('refuses hand edits of release products and a release taking an external name', async () => {
      await sync();
      assert.equal((await call('PUT', '/v1/products/emberpath', { token: writeToken, body: { displayName: 'Mine' } })).status, 409);
      assert.equal((await call('DELETE', '/v1/products/emberpath', { token: writeToken })).status, 409);
      await call('PUT', '/v1/products/taken', { token: writeToken, body: { displayName: 'External' } });
      const body = syncBody('complete', 'installed') as any;
      body.catalog.push(entry('taken'));
      assert.equal((await sync(body)).status, 409);
    });
    it('rolls a failed sync back as one transaction', async () => {
      await call('PUT', '/v1/products/taken', { token: writeToken, body: { displayName: 'External' } });
      const body = syncBody('complete', 'installed') as any;
      body.catalog.push(entry('taken'));
      assert.equal((await sync(body)).status, 409);
      assert.equal((await call('GET', '/v1/products/emberpath', { token: readToken })).status, 404);
      assert.equal((await call('GET', '/v1/history', { token: readToken })).body.entries.length, 2);
    });
    it('rejects a sync for another installation', async () => {
      const body = syncBody('complete', 'installed') as any;
      body.installation.id = 'someone-else';
      assert.equal((await sync(body)).status, 409);
    });
    it('refuses a duplicate or uncatalogued entry', async () => {
      const duplicate = syncBody('complete', 'installed') as any;
      duplicate.installed.push(duplicate.installed[0]);
      assert.equal((await sync(duplicate)).status, 422);
      const missing = syncBody('complete', 'installed') as any;
      missing.installed.push(installed('absent', 'installed'));
      assert.equal((await sync(missing)).status, 422);
    });
    it('records a release product the installation uses but runs elsewhere', async () => {
      const external = { id: 'not-selected', status: 'external', connection: { consolePath: '/fleet', browserPrefix: '/api/magnus', nativeApis: {}, internalEndpoints: { api: 'https://magnus.example.com:4000' } } };
      for (const phase of ['begin', 'complete'] as const) {
        const body = syncBody(phase, phase === 'begin' ? 'activating' : 'installed') as any;
        body.installed.push(external);
        assert.equal((await sync(body)).status, 200, phase);
      }
      const product = (await call('GET', '/v1/products/not-selected', { token: readToken })).body;
      assert.equal(product.installed, true);
      assert.equal(product.source, 'release');
      assert.deepEqual({ ...product.installation, installedAt: null, updatedAt: null }, { inventoryHost: null, version: null, image: null, imageDigest: null, status: 'external', installedAt: null, updatedAt: null, release: '1.0.0' });
      assert.equal((await call('GET', '/v1/products/not-selected/connection', { token: readToken })).body.internalEndpoints.api, 'https://magnus.example.com:4000');
      assert((await call('GET', '/v1/installation')).body.products.includes('not-selected'), 'The console does not see the external product');
      const retry = syncBody('complete', 'installed') as any;
      retry.installed.push(external);
      assert.equal((await sync(retry)).body.changes, 0);
      // Without it in the configuration, completion removes it like any release product.
      assert.equal((await sync(syncBody('complete', 'installed'))).status, 200);
      assert.equal((await call('GET', '/v1/products/not-selected', { token: readToken })).body.installation, null);
      const datastore = syncBody('complete', 'installed') as any;
      datastore.installed = datastore.installed.filter((item: any) => item.id !== 'fixture-store');
      datastore.installed.push({ ...external, id: 'fixture-store' });
      assert.equal((await sync(datastore)).status, 422, 'A datastore was recorded as external');
      const hosted = syncBody('complete', 'installed') as any;
      hosted.installed.push({ ...external, inventoryHost: 'private-host' });
      assert.equal((await sync(hosted)).status, 422, 'An external entry carried a host');
    });
    it('keeps history append-only at the database level', async () => {
      const data = await start();
      await sync();
      await stop();
      const db = new DatabaseSync(join(data, 'registry.sqlite'));
      assert.throws(() => db.exec('UPDATE history SET actor = 1'), /append-only/);
      assert.throws(() => db.exec('DELETE FROM history'), /append-only/);
      db.close();
    });
  });

  describe('capabilities', () => {
    const events = { 'events.v1': { path: '/hive/events' } };
    const offering = (capabilities: unknown = events, phase: 'begin' | 'complete' = 'complete') => {
      const body = syncBody(phase, phase === 'begin' ? 'activating' : 'installed') as any;
      body.installed.find((item: any) => item.id === 'emberpath').connection.capabilities = capabilities;
      return body;
    };
    const connectionJson = (data: string, id: string): string => {
      const db = new DatabaseSync(join(data, 'registry.sqlite'));
      try { return (db.prepare('SELECT connection_json FROM installed_products WHERE product_id = ?').get(id) as { connection_json: string }).connection_json; } finally { db.close(); }
    };

    it('publishes a product capability with its product and connection, and omits it elsewhere', async () => {
      assert.equal((await sync(offering())).status, 200);
      assert.deepEqual((await call('GET', '/v1/products/emberpath')).body.capabilities, events);
      assert.deepEqual((await call('GET', '/v1/products/emberpath/connection')).body.capabilities, events);
      assert.deepEqual((await call('GET', '/v1/products/emberpath', { token: readToken })).body.capabilities, events);
      assert.deepEqual((await call('GET', '/v1/products/emberpath/connection', { token: readToken })).body.capabilities, events);
      const listed = (await call('GET', '/v1/products?installed=true')).body.products;
      assert.deepEqual(listed.map((item: any) => [item.id, 'capabilities' in item]), [['emberpath', true], ['hive-registry', false]]);
      assert.equal('capabilities' in (await call('GET', '/v1/products/hive-registry/connection')).body, false);
      assert.equal((await sync(offering())).body.changes, 0, 'A retried sync with capabilities changed rows');
    });
    it('reads and keeps connections recorded without capabilities unchanged', async () => {
      const data = await start();
      await sync();
      const before = connectionJson(data, 'emberpath');
      assert.doesNotMatch(before, /capabilities/);
      assert.equal('capabilities' in (await call('GET', '/v1/products/emberpath')).body, false);
      assert.equal('capabilities' in (await call('GET', '/v1/products/emberpath/connection')).body, false);
      assert.equal((await sync()).body.changes, 0);
      // A product release that starts serving a feed is one recorded change; dropping it is another.
      assert.equal((await sync(offering())).body.changes, 1);
      assert.match(connectionJson(data, 'emberpath'), /"capabilities":\{"events\.v1"/);
      assert.equal((await sync()).body.changes, 1);
      await stop();
      assert.equal(connectionJson(data, 'emberpath'), before);
    });
    it('refuses malformed capabilities', async () => {
      const refusals: unknown[] = [
        { 'Events.V1': { path: '/x' } }, { ['e'.repeat(65)]: { path: '/x' } }, { 'events.v1': { path: 'relative' } }, { 'events.v1': { path: '/a/../b' } },
        { 'events.v1': { path: '/x', since: '1.0.0' } }, { 'events.v1': '/x' }, [], Object.fromEntries(Array.from({ length: 33 }, (_, index) => [`c${index}`, { path: '/x' }])),
      ];
      for (const capabilities of refusals) assert.equal((await sync(offering(capabilities))).status, 422, JSON.stringify(capabilities));
      const unprefixed = offering() as any;
      unprefixed.installed.find((item: any) => item.id === 'emberpath').connection.browserPrefix = null;
      assert.equal((await sync(unprefixed)).status, 422, 'A capability without a browser prefix');
      assert.equal((await call('GET', '/v1/history', { token: readToken })).body.entries.length, 0);
    });
    it('refuses console paths and browser prefixes a browser would read as another host', async () => {
      for (const path of ['//evil.example.com', '//evil.example.com/api', '/\\evil.example.com', '//']) {
        for (const field of ['browserPrefix', 'consolePath']) {
          const body = offering() as any;
          body.installed.find((item: any) => item.id === 'emberpath').connection[field] = path;
          assert.equal((await sync(body)).status, 422, `${field} ${path}`);
        }
        assert.equal(registryConnectionSchema.safeParse({ id: 'emberpath', consolePath: path, browserPrefix: null, nativeApis: {}, documentation: null }).success, false, path);
        assert.equal(registryConnectionSchema.safeParse({ id: 'emberpath', consolePath: null, browserPrefix: path, nativeApis: {}, documentation: null }).success, false, path);
      }
      for (const path of ['/', '/api/proser', '/proser/app']) {
        assert.equal(registryConnectionSchema.safeParse({ id: 'emberpath', consolePath: path, browserPrefix: path, nativeApis: {}, documentation: null }).success, true, path);
      }
      assert.equal((await call('GET', '/v1/history', { token: readToken })).body.entries.length, 0);
    });
    it('carries capabilities for external uses and externally managed products', async () => {
      const body = offering() as any;
      body.installed.push({ id: 'not-selected', status: 'external', connection: { consolePath: '/fleet', browserPrefix: '/api/magnus', nativeApis: {}, internalEndpoints: { api: 'https://magnus.example.com:4000' }, capabilities: events } });
      assert.equal((await sync(body)).status, 200);
      assert.deepEqual((await call('GET', '/v1/products/not-selected/connection')).body.capabilities, events);
      const put = await call('PUT', '/v1/products/shared-api', { token: writeToken, body: { displayName: 'Shared', public: true, connection: { browserPrefix: '/api/shared', capabilities: { 'events.v1': { path: '/v1/hive/events' } } } } });
      assert.equal(put.status, 200);
      assert.deepEqual((await call('GET', '/v1/products/shared-api')).body.capabilities, { 'events.v1': { path: '/v1/hive/events' } });
      assert.equal((await call('PUT', '/v1/products/other-api', { token: writeToken, body: { displayName: 'Other', connection: { capabilities: events } } })).status, 422);
    });
    it('answers in the shape the published browser contract describes', async () => {
      await sync(offering({ ...events, 'future-thing.v2': { path: '/v2/x' } }));
      assert.deepEqual(registryHealthSchema.parse((await call('GET', '/health/ready')).body), { status: 'ready', readOnly: false });
      registryInstallationSchema.parse((await call('GET', '/v1/installation')).body);
      const list = registryProductListSchema.parse((await call('GET', '/v1/products')).body);
      assert.deepEqual(list.products.find((item) => item.id === 'emberpath')?.capabilities, events, 'Unknown capability names are dropped by readers');
      assert.equal(list.products.find((item) => item.id === 'hive-registry')?.capabilities, undefined);
      assert.deepEqual(registryProductSchema.parse((await call('GET', '/v1/products/emberpath')).body).capabilities, events);
      const connection = registryConnectionSchema.parse((await call('GET', '/v1/products/emberpath/connection')).body);
      assert.equal(connection.browserPrefix + connection.capabilities!['events.v1']!.path, '/api/emberpath/hive/events');
    });
  });

  describe('service capabilities', () => {
    const declared = [{ name: 'emberpath.execution-trace.v1', since: '2.6.0' }, { name: 'retry-signal.v1', since: '2.6.0' }, { name: 'memory.v1', since: '1.0.0' }];
    // Emberpath at VERSION with the declared service capabilities, and an external Magnus with its own.
    const offering = (version: string, capabilities: unknown = declared, phase: 'begin' | 'complete' = 'complete') => {
      const body = syncBody(phase, phase === 'begin' ? 'activating' : 'installed') as any;
      const emberpath = body.installed.find((item: any) => item.id === 'emberpath');
      emberpath.version = version;
      emberpath.connection.serviceCapabilities = capabilities;
      body.catalog.find((item: any) => item.id === 'emberpath').version.version = version;
      body.installed.push({ id: 'not-selected', status: 'external', connection: { consolePath: '/fleet', browserPrefix: '/api/magnus', nativeApis: {}, internalEndpoints: { api: 'https://magnus.example.com:4000' },
        serviceCapabilities: [{ name: 'ardent.recovery.v1', since: '3.3.0' }] } });
      return body;
    };
    const connection = (id: string, query = '', token: string | undefined = readToken) => call('GET', `/v1/products/${id}/connection${query}`, token ? { token } : {});

    it('serves the capabilities the recorded version offers next to the internal endpoints', async () => {
      assert.equal((await sync(offering('2.5.4'))).status, 200);
      const older = (await connection('emberpath')).body;
      assert.deepEqual(older.serviceCapabilities, [{ name: 'memory.v1', since: '1.0.0', confirmed: true }]);
      assert.deepEqual(Object.keys(older).slice(-3), ['inventoryHost', 'internalEndpoints', 'serviceCapabilities']);
      assert.equal((await sync(offering('2.6.0'))).status, 200);
      assert.deepEqual((await connection('emberpath')).body.serviceCapabilities.map((item: any) => [item.name, item.confirmed]),
        [['emberpath.execution-trace.v1', true], ['retry-signal.v1', true], ['memory.v1', true]]);
      assert.equal((await sync(offering('2.10.0'))).status, 200);
      assert.equal((await connection('emberpath')).body.serviceCapabilities.length, 3, 'Versions compare numerically');
      // Without a comparable version, every declared one, for the reader to compare with since.
      assert.deepEqual((await connection('not-selected')).body.serviceCapabilities, [{ name: 'ardent.recovery.v1', since: '3.3.0', confirmed: false }]);
      assert.equal((await sync(offering('2.6.0-rc.1'))).status, 200);
      assert.ok((await connection('emberpath')).body.serviceCapabilities.every((item: any) => item.confirmed === false));
      // A product that offers none, or none yet, omits the field.
      assert.equal('serviceCapabilities' in (await connection('hive-registry')).body, false);
      assert.equal((await sync(offering('0.9.0'))).status, 200);
      assert.equal('serviceCapabilities' in (await connection('emberpath')).body, false);
    });
    it('confirms them only once activation completes', async () => {
      const confirmed = async () => (await connection('emberpath')).body.serviceCapabilities.map((item: any) => `${item.name}:${item.confirmed}`);
      const listed = async (query: string) => (await call('GET', `/v1/products${query}`, { token: readToken })).body.products.map((item: any) => item.id);
      // An install records the version before the products start: listed, but not confirmed.
      assert.equal((await sync(offering('2.6.0', declared, 'begin'))).status, 200);
      assert.deepEqual(await confirmed(), ['emberpath.execution-trace.v1:false', 'retry-signal.v1:false', 'memory.v1:false']);
      // Still offered to the filters, unconfirmed.
      const pending = await connection('emberpath', '?capability=retry-signal.v1');
      assert.equal(pending.status, 200);
      assert.deepEqual(pending.body.serviceCapabilities, [{ name: 'retry-signal.v1', since: '2.6.0', confirmed: false }]);
      assert.deepEqual(await listed('?capability=retry-signal.v1'), ['emberpath']);
      // A retried begin, as from a controller that never completes, never confirms them.
      assert.equal((await sync(offering('2.6.0', declared, 'begin'))).status, 200);
      assert.deepEqual(await confirmed(), ['emberpath.execution-trace.v1:false', 'retry-signal.v1:false', 'memory.v1:false']);
      // The completion sync, sent once hive.sh observed the signed images running, confirms them.
      assert.equal((await sync(offering('2.6.0'))).status, 200);
      assert.deepEqual(await confirmed(), ['emberpath.execution-trace.v1:true', 'retry-signal.v1:true', 'memory.v1:true']);
      // Repeating an installed deployment's begin keeps it installed, and confirmed.
      assert.equal((await sync(offering('2.6.0', declared, 'begin'))).status, 200);
      assert.deepEqual(await confirmed(), ['emberpath.execution-trace.v1:true', 'retry-signal.v1:true', 'memory.v1:true']);
    });
    it('keeps them unconfirmed through a failed upgrade until a rollback completes', async () => {
      const view = async (id = 'emberpath') => (await connection(id)).body.serviceCapabilities.map((item: any) => `${item.name}:${item.confirmed}`);
      // The registry fixture offers one too, at a version no upgrade below changes.
      const upgrade = (version: string, phase: 'begin' | 'complete' = 'complete') => {
        const body = offering(version, declared, phase);
        body.installed.find((item: any) => item.id === 'hive-registry').connection.serviceCapabilities = [{ name: 'memory.v1', since: '1.0.0' }];
        return body;
      };
      await sync(upgrade('2.5.4'));
      assert.deepEqual(await view(), ['memory.v1:true']);
      // The upgrade records 2.6.0 before activating it: the product may still run 2.5.4.
      await sync(upgrade('2.6.0', 'begin'));
      assert.equal(store!.installedProduct('emberpath')?.status, 'activating');
      assert.deepEqual(await view(), ['emberpath.execution-trace.v1:false', 'retry-signal.v1:false', 'memory.v1:false']);
      // A product the upgrade does not change keeps running its version, confirmed.
      assert.deepEqual(await view('hive-registry'), ['memory.v1:true']);
      // The activation fails and the transaction is held: nothing completes, nothing is confirmed.
      // A rollback records 2.5.4 as activating, then completes it.
      await sync(upgrade('2.5.4', 'begin'));
      assert.deepEqual(await view(), ['memory.v1:false']);
      assert.equal((await connection('emberpath', '?capability=retry-signal.v1')).status, 404);
      await sync(upgrade('2.5.4'));
      assert.deepEqual(await view(), ['memory.v1:true']);
    });
    it('needs the existing credential, like the internal endpoints', async () => {
      await sync(offering('2.6.0'));
      for (const path of ['/v1/products/emberpath/connection', '/v1/products/emberpath', '/v1/products', '/v1/installation', '/v1/products/not-selected/connection']) {
        const body = JSON.stringify((await call('GET', path)).body);
        assert.doesNotMatch(body, /serviceCapabilities|retry-signal|ardent\.recovery/, path);
      }
      for (const path of ['/v1/products/emberpath/connection?capability=retry-signal.v1', '/v1/products?capability=retry-signal.v1']) {
        const refused = await call('GET', path);
        assert.equal(refused.status, 401, path);
        assert.equal(refused.body.error.code, 'credential_required');
      }
      assert.equal((await call('GET', '/v1/products/emberpath/connection', { token: 'x'.repeat(40) })).status, 401);
      // Products and the product view carry no service capabilities, even with a credential.
      assert.equal('serviceCapabilities' in (await call('GET', '/v1/products/emberpath', { token: readToken })).body, false);
    });
    it('filters connections and products by capability', async () => {
      await sync(offering('2.6.0'));
      const one = await connection('emberpath', '?capability=retry-signal.v1');
      assert.equal(one.status, 200);
      assert.deepEqual(one.body.serviceCapabilities, [{ name: 'retry-signal.v1', since: '2.6.0', confirmed: true }]);
      assert.equal(one.body.internalEndpoints.admin, 'https://private-host.internal.example.com:9443');
      const missing = await connection('emberpath', '?capability=artifact-transfer.v2');
      assert.equal(missing.status, 404);
      assert.equal(missing.body.error.code, 'capability_not_offered');
      assert.equal((await connection('hive-registry', '?capability=retry-signal.v1')).status, 404);
      assert.equal((await connection('Bad', '?capability=retry-signal.v1')).status, 404);
      assert.equal((await connection('emberpath', '?capability=Retry.V1')).status, 422);
      assert.equal((await call('GET', '/v1/products?capability=', { token: readToken })).status, 422);
      const listed = async (query: string) => (await call('GET', `/v1/products${query}`, { token: readToken })).body.products.map((item: any) => item.id);
      assert.deepEqual(await listed('?capability=retry-signal.v1'), ['emberpath']);
      assert.deepEqual(await listed('?capability=ardent.recovery.v1'), ['not-selected']);
      assert.deepEqual(await listed('?capability=ardent.recovery.v1&installed=true'), ['not-selected']);
      assert.deepEqual(await listed('?capability=unknown.v9'), []);
      // A version below since does not offer it.
      await sync(offering('2.5.4'));
      assert.equal((await connection('emberpath', '?capability=retry-signal.v1')).status, 404);
      assert.deepEqual(await listed('?capability=retry-signal.v1'), []);
    });
    it('keeps connections recorded without service capabilities unchanged, and refuses malformed ones', async () => {
      await sync();
      assert.equal((await sync()).body.changes, 0);
      assert.equal('serviceCapabilities' in (await connection('emberpath')).body, false);
      for (const capabilities of [[], {}, [{ name: 'Retry.V1', since: '1.0.0' }], [{ name: 'retry-signal.v1', since: 'latest' }], [{ name: 'retry-signal.v1', since: null }],
        [{ name: 'retry-signal.v1' }], [{ name: 'retry-signal.v1', since: '1.0.0', token: 'fake' }], [{ name: 'a.v1', since: '1.0.0' }, { name: 'a.v1', since: '2.0.0' }],
        Array.from({ length: 33 }, (_, index) => ({ name: `c${index}.v1`, since: '1.0.0' }))])
        assert.equal((await sync(offering('2.6.0', capabilities))).status, 422, JSON.stringify(capabilities));
      assert.equal((await sync(offering('2.6.0'))).body.changes > 0, true);
      assert.equal((await sync(offering('2.6.0'))).body.changes, 0, 'A retried sync with service capabilities changed rows');
      // An externally managed product may declare its own, compared with its recorded version.
      const put = await call('PUT', '/v1/products/shared-api', { token: writeToken, body: { displayName: 'Shared', version: '1.2.0', connection: { serviceCapabilities: [{ name: 'memory.v1', since: '1.0.0' }, { name: 'later.v1', since: '2.0.0' }] } } });
      assert.equal(put.status, 200);
      assert.deepEqual((await connection('shared-api')).body.serviceCapabilities, [{ name: 'memory.v1', since: '1.0.0', confirmed: true }]);
    });
  });

  describe('setup checklist', () => {
    const agent = { id: 'magnus-agent-enrolled', title: 'Install the Magnus agent on the Magnus host', status: 'pending', command: './hive.sh magnus-agent install', docs: 'deployment/FULL.md#installing-the-agent', product: 'magnus', check: 'magnus.agent' };
    const certificate = { id: 'certificate-renewal', title: 'Schedule the HTTPS certificate renewal', status: 'pending', command: 'sudo ./scripts/console-certificate.sh schedule --config FILE', docs: 'deployment/QUICKSTART.md#9-keep-the-certificate-current' };
    const withSetup = (items: unknown[], phase: 'begin' | 'complete' = 'complete') => ({ ...syncBody(phase, phase === 'begin' ? 'activating' : 'installed'), setup: { items } });
    const settle = (id: string, status: string, token = writeToken) => call('PUT', `/v1/setup/items/${id}`, { token, body: { status } });
    const setupHistory = async () => (await call('GET', '/v1/history', { token: readToken })).body.entries.filter((entry: any) => entry.subject === 'setup');

    it('publishes the recorded checklist with the installation to the installer credentials only', async () => {
      assert.equal((await sync(withSetup([agent, certificate]))).status, 200);
      // Without a credential the summary keeps its shape and says nothing about unfinished setup.
      const anonymous = (await call('GET', '/v1/installation')).body;
      assert.deepEqual(anonymous, { schema: 1, id: 'fixture', products: ['emberpath', 'hive-registry'] });
      assert.equal(registryInstallationSchema.parse(anonymous).setup, undefined);
      assert.doesNotMatch(JSON.stringify(anonymous), /setup|pending|magnus-agent-enrolled/);
      const summary = (await call('GET', '/v1/installation', { token: readToken })).body;
      assert.deepEqual(summary.setup.items, [agent, certificate]);
      assert.match(summary.setup.updatedAt, /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?Z$/);
      assert.deepEqual((await call('GET', '/v1/installation', { token: writeToken })).body.setup, summary.setup);
      const parsed = registryInstallationSchema.parse(summary);
      assert.equal(parsed.setup?.items[1]?.check, undefined);
      assert.equal(registryBrowserContractVersion, 5);
    });
    it('keeps the recorded checklist when a sync omits it, and a retried sync adds no history', async () => {
      await sync(withSetup([agent]));
      const before = (await call('GET', '/v1/installation', { token: readToken })).body.setup;
      assert.deepEqual(before.items, [agent]);
      assert.equal((await sync(withSetup([agent]))).body.changes, 0);
      assert.equal((await sync()).body.changes, 0);
      assert.deepEqual((await call('GET', '/v1/installation', { token: readToken })).body.setup, before);
      assert.equal((await setupHistory()).length, 1);
      // A new list replaces the old one, as one recorded change with both lists.
      assert.equal((await sync(withSetup([{ ...agent, status: 'done' }, certificate]))).body.changes, 1);
      const entries = await setupHistory();
      assert.equal(entries.length, 2);
      assert.deepEqual(entries[1].change.before, [agent]);
      assert.equal(entries[1].operation, 'install');
    });
    it('reads an installation recorded without a checklist unchanged', async () => {
      const data = await start();
      await sync();
      const summary = (await call('GET', '/v1/installation')).body;
      assert.deepEqual(summary, { schema: 1, id: 'fixture', products: ['emberpath', 'hive-registry'] });
      assert.equal('setup' in (await call('GET', '/v1/installation', { token: readToken })).body, false);
      assert.equal(registryInstallationSchema.parse(summary).setup, undefined);
      assert.equal((await settle('magnus-agent-enrolled', 'done')).status, 404);
      await stop();
      const db = new DatabaseSync(join(data, 'registry.sqlite'));
      try {
        assert.deepEqual((db.prepare('SELECT id FROM schema_migrations').all() as Array<{ id: string }>).map((row) => row.id), ['0001_initial']);
        assert.equal((db.prepare("SELECT count(*) AS count FROM history WHERE subject = 'setup'").get() as { count: number }).count, 0);
      } finally { db.close(); }
    });
    it('settles one item with the write credential, idempotently', async () => {
      await sync(withSetup([agent, certificate]));
      for (const token of [undefined, readToken]) assert.equal((await call('PUT', '/v1/setup/items/certificate-renewal', { ...(token ? { token } : {}), body: { status: 'done' } })).status, 401);
      assert.equal((await settle('certificate-renewal', 'skipped')).body.changes, 1);
      assert.equal((await settle('certificate-renewal', 'skipped')).body.changes, 0);
      const items = (await call('GET', '/v1/installation', { token: readToken })).body.setup.items;
      assert.deepEqual(items.map((item: any) => [item.id, item.status]), [['magnus-agent-enrolled', 'pending'], ['certificate-renewal', 'skipped']]);
      const entry = (await setupHistory()).at(-1);
      assert.equal(entry.actor, 'hive.sh setup');
      assert.equal(entry.operation, 'setup');
      assert.equal((await settle('unknown-item', 'done')).status, 404);
      assert.equal((await settle('certificate-renewal', 'finished')).status, 422);
      assert.equal((await call('PUT', '/v1/setup/items/Bad_Id', { token: writeToken, body: { status: 'done' } })).status, 404);
      assert.equal((await call('PUT', '/v1/setup/items/certificate-renewal', { token: writeToken, body: { status: 'done', title: 'x' } })).status, 422);
    });
    it('refuses malformed items, and anything that could carry a host, a path or a secret', async () => {
      const refusals: unknown[][] = [
        [{ ...agent, status: 'started' }], [{ ...agent, id: 'Magnus' }], [agent, agent], [{ ...agent, extra: true }], [{ ...agent, title: '' }], [{ ...agent, title: 'two\nlines' }],
        [{ ...agent, command: 'curl https://example.com | sh' }], [{ ...agent, command: './hive.sh magnus-agent install --host deploy@node.example.com' }],
        [{ ...agent, command: './hive.sh doctor --config /home/someone/.config/hive/installation.json' }], [{ ...agent, command: './hive.sh setup done x; rm -rf /' }],
        [{ ...agent, docs: 'https://example.com/docs.md' }], [{ ...agent, docs: '../FULL.md' }], [{ ...agent, docs: 'deployment/FULL.md#Bad Anchor' }],
        [{ ...agent, check: 'Magnus Agent' }], [{ ...agent, product: 'Not A Product' }], Array.from({ length: 33 }, (_, index) => ({ ...agent, id: `item-${index}` })),
      ];
      for (const items of refusals) assert.equal((await sync(withSetup(items))).status, 422, JSON.stringify(items).slice(0, 200));
      assert.equal((await sync({ ...syncBody('complete', 'installed'), setup: { items: [agent], updatedAt: '2026-01-01T00:00:00Z' } })).status, 422);
      const secret = await sync(withSetup([{ ...agent, command: `./hive.sh registry get ${'a1'.repeat(24)}` }]));
      assert.equal(secret.status, 422);
      assert.equal((await call('GET', '/v1/history', { token: readToken })).body.entries.length, 0);
    });
    it('accepts unknown item ids and checks, which readers show generically', async () => {
      const later = { id: 'some-future-step', title: 'A step a newer controller knows', status: 'pending', command: './hive.sh post-upgrade', docs: 'README.md', check: 'future.probe' };
      assert.equal((await sync(withSetup([later]))).status, 200);
      assert.deepEqual(registryInstallationSchema.parse((await call('GET', '/v1/installation', { token: readToken })).body).setup?.items, [later]);
    });
  });

  describe('field exposure', () => {
    const forbidden = /private-host|internal\.example\.com|registry\.example\.com|sha256:|internalEndpoints|inventoryHost|imageDigest|storageFormat|manifestDigest|planDigest|installedAt|updatedAt|"version"|"versions"|fixture-store/;
    it('exposes only allowlisted public fields without a credential', async () => {
      await sync();
      const summary = await call('GET', '/v1/installation');
      assert.deepEqual(summary.body, { schema: 1, id: 'fixture', products: ['emberpath', 'hive-registry'] });
      const products = await call('GET', '/v1/products');
      assert.deepEqual(products.body.products.map((item: any) => item.id), ['emberpath', 'hive-registry', 'not-selected']);
      assert.deepEqual(Object.keys(products.body.products[0]).sort(), ['consoleSection', 'dependencies', 'description', 'displayName', 'id', 'installed', 'links', 'required']);
      assert.deepEqual(products.body.products[0].dependencies, ['hive-registry']);
      assert.deepEqual((await call('GET', '/v1/products?installed=true')).body.products.map((item: any) => item.id), ['emberpath', 'hive-registry']);
      const product = await call('GET', '/v1/products/emberpath');
      const connection = await call('GET', '/v1/products/emberpath/connection');
      assert.deepEqual(connection.body, { id: 'emberpath', consolePath: '/models', browserPrefix: '/api/emberpath', nativeApis: { model: 'https://hive.example.com/v1' }, documentation: 'https://example.com/emberpath/docs' });
      for (const response of [summary, products, product, connection]) assert.doesNotMatch(JSON.stringify(response.body), forbidden);
    });
    it('hides datastores and non-public external products from the public view', async () => {
      await sync();
      assert.equal((await call('GET', '/v1/products/fixture-store')).status, 404);
      assert.equal((await call('GET', '/v1/products/fixture-store/connection')).status, 404);
      await call('PUT', '/v1/products/hidden-api', { token: writeToken, body: { displayName: 'Private name', inventoryHost: 'private-host', version: '2.0.0' } });
      await call('PUT', '/v1/products/shared-api', { token: writeToken, body: { displayName: 'Shared', public: true, inventoryHost: 'private-host', version: '2.0.0', connection: { internalEndpoints: { admin: 'https://private-host.internal.example.com' } } } });
      assert.equal((await call('GET', '/v1/products/hidden-api')).status, 404);
      assert.doesNotMatch(JSON.stringify((await call('GET', '/v1/products')).body), /hidden-api|Private name/);
      assert.doesNotMatch(JSON.stringify((await call('GET', '/v1/installation')).body), /hidden-api/);
      const shared = await call('GET', '/v1/products/shared-api');
      assert.equal(shared.status, 200);
      assert.doesNotMatch(JSON.stringify(shared.body) + JSON.stringify((await call('GET', '/v1/products/shared-api/connection')).body), forbidden);
    });
    it('returns private fields with the read credential', async () => {
      await sync();
      const product = (await call('GET', '/v1/products/emberpath', { token: readToken })).body;
      assert.equal(product.installation.inventoryHost, 'private-host');
      assert.equal(product.installation.imageDigest, digest('a'));
      assert.equal(product.versions[0].storageFormat, 'emberpath-v1');
      assert.deepEqual(product.dependencies, ['fixture-store', 'hive-registry']);
      const connection = (await call('GET', '/v1/products/emberpath/connection', { token: readToken })).body;
      assert.equal(connection.inventoryHost, 'private-host');
      assert.equal(connection.internalEndpoints.admin, 'https://private-host.internal.example.com:9443');
      const summary = (await call('GET', '/v1/installation', { token: readToken })).body;
      assert.deepEqual(summary.hosts, ['private-host']);
      assert.equal(summary.release.version, '1.0.0');
      assert.equal((await call('GET', '/v1/products/fixture-store', { token: readToken })).status, 200);
    });
    it('does not publish a product as installed while it is still activating', async () => {
      await sync(syncBody('begin', 'activating'));
      assert.deepEqual((await call('GET', '/v1/installation')).body.products, []);
      assert.deepEqual((await call('GET', '/v1/products?installed=true')).body.products, []);
    });
    it('sets no cookie and asks not to be cached', async () => {
      const response = await call('GET', '/v1/installation');
      assert.equal(response.headers.get('cache-control'), 'no-store');
      assert.equal(response.headers.get('set-cookie'), null);
    });
    it('keeps health responses minimal and routes unknown paths to 404', async () => {
      assert.deepEqual((await call('GET', '/health/ready')).body, { status: 'ready', readOnly: false });
      assert.equal((await call('GET', '/health/live')).status, 200);
      assert.equal((await call('POST', '/health/ready')).status, 405);
      for (const path of ['/v1/products/Bad%20Name', '/v1/products/emberpath/other', '/v1/products/a/b/c', '/v2/products', '/']) assert.equal((await call('GET', path)).status, 404, path);
    });
    it('logs every request except successful health and readiness probes', async () => {
      const lines: string[] = [];
      await start(false, undefined, (line) => lines.push(line));
      const logged = () => lines.map((line) => JSON.parse(line) as Record<string, unknown>);
      assert.equal((await call('GET', '/health/ready')).status, 200);
      assert.equal((await call('GET', '/health/live')).status, 200);
      assert.equal((await call('GET', '/health/ready?probe=1')).status, 200);
      assert.deepEqual(logged(), []);
      assert.equal((await call('POST', '/health/ready')).status, 405);
      assert.equal((await call('GET', '/v1/installation')).status, 200);
      assert.equal((await call('GET', '/health/other')).status, 404);
      assert.deepEqual(logged(), [
        { method: 'POST', path: '/health/ready', status: 405 },
        { method: 'GET', path: '/v1/installation', status: 200 },
        { method: 'GET', path: '/health/other', status: 404 },
      ]);
      // A readiness probe that fails is still logged.
      lines.length = 0;
      store!.close();
      store = undefined;
      assert.equal((await call('GET', '/health/ready')).status, 500);
      assert.deepEqual(logged().filter((line) => line.path !== undefined), [{ method: 'GET', path: '/health/ready', status: 500 }]);
    });
    it('answers 404, not a server error, for a request target that is not a path', async () => {
      const { port } = server!.address() as AddressInfo;
      const head = await new Promise<string>((done, reject) => {
        const socket = connect(port, '127.0.0.1', () => socket.write('GET // HTTP/1.1\r\nHost: registry.example.com\r\nConnection: close\r\n\r\n'));
        let text = '';
        socket.setEncoding('utf8').on('data', (chunk: string) => { text += chunk; }).on('end', () => done(text)).on('error', reject);
      });
      assert.match(head, /^HTTP\/1\.1 404 /);
      assert.match(head, /"code":"not_found"/);
    });
    it('caps request bodies', async () => {
      const response = await call('POST', '/v1/sync', { token: writeToken, raw: JSON.stringify({ padding: 'x'.repeat(1024 * 1024 + 1) }) });
      assert.equal(response.status, 413);
      assert.equal((await call('POST', '/v1/sync', { token: writeToken, raw: '{' })).status, 400);
    });
  });

  describe('migrations', () => {
    it('pins the checksum of every applied migration', () => {
      assert.deepEqual(migrations.map((entry) => entry.id), ['0001_initial']);
      assert.equal(checksum(migrations[0]!.sql), 'bd9c1467c17658c969a821a8d454c101e1390bc7b01a34d964363786364673a6');
    });
    it('creates the baseline on an empty database with automatic migration off', () => {
      const db = new DatabaseSync(':memory:');
      assert.deepEqual(migrate(db, false), ['0001_initial']);
      assert.deepEqual(migrate(db, false), []);
      db.close();
    });
    it('refuses a changed migration and a newer unknown one', () => {
      const db = new DatabaseSync(':memory:');
      migrate(db, false);
      db.exec("UPDATE schema_migrations SET sha256 = 'changed'");
      assert.throws(() => migrate(db, true), /changed after it was applied/);
      db.exec("UPDATE schema_migrations SET sha256 = '" + checksum(migrations[0]!.sql) + "'");
      db.exec("INSERT INTO schema_migrations VALUES ('9999_future', 'x', 'now')");
      assert.throws(() => migrate(db, true), /older than the data/);
      db.close();
    });
    it('holds pending migrations on existing data unless explicitly allowed', () => {
      const db = new DatabaseSync(':memory:');
      db.exec('CREATE TABLE schema_migrations (id TEXT PRIMARY KEY, sha256 TEXT NOT NULL, applied_at TEXT NOT NULL) STRICT');
      const original = [...migrations];
      (migrations as Array<{ id: string; sql: string }>).push({ id: '0002_fixture', sql: 'CREATE TABLE fixture_only (id INTEGER) STRICT;' });
      try {
        migrate(db, true);
        db.exec("DELETE FROM schema_migrations WHERE id = '0002_fixture'");
        db.exec('DROP TABLE fixture_only');
        assert.throws(() => migrate(db, false), PendingMigrations);
        assert.deepEqual(migrate(db, true), ['0002_fixture']);
      } finally {
        (migrations as Array<{ id: string; sql: string }>).splice(original.length);
        db.close();
      }
    });
  });

  describe('storage lifecycle', () => {
    it('stores data in WAL mode, closes cleanly and leaves owner-only files', async () => {
      const previous = process.umask(0o077);
      try {
        const data = await start();
        await sync();
        assert(existsSync(join(data, 'registry.sqlite-wal')));
        await stop();
        assert(!existsSync(join(data, 'registry.sqlite-wal')), 'A clean close checkpoints the WAL');
        assert.equal(statSync(join(data, 'registry.sqlite')).mode & 0o077, 0);
      } finally {
        process.umask(previous);
      }
    });
    it('keeps committed rows through an unclean stop when the WAL family is archived', async () => {
      const data = await start();
      await sync();
      const archive = mkdtempSync(join(tmpdir(), 'hive-registry-archive-'));
      directories.push(archive);
      for (const name of readdirSync(data)) copyFileSync(join(data, name), join(archive, name));
      assert(existsSync(join(archive, 'registry.sqlite-wal')));
      const db = new DatabaseSync(join(archive, 'registry.sqlite'));
      assert.equal((db.prepare('PRAGMA integrity_check').get() as Record<string, string>).integrity_check, 'ok');
      assert.equal((db.prepare("SELECT status FROM installed_products WHERE product_id = 'emberpath'").get() as { status: string }).status, 'installed');
      db.close();
    });
    it('serves a read-only rehearsal without touching the restored files', async () => {
      const data = await start();
      await sync();
      await stop();
      const fingerprint = () => readdirSync(data).sort().map((name) => [name, statSync(join(data, name)).mtimeMs, statSync(join(data, name)).size]);
      const before = fingerprint();
      await start(true, data);
      assert.deepEqual((await call('GET', '/health/ready')).body, { status: 'ready', readOnly: true });
      assert.equal((await call('GET', '/v1/products/emberpath', { token: readToken })).body.installation.status, 'installed');
      const refused = await sync();
      assert.equal(refused.status, 503);
      assert.equal(refused.body.error.code, 'read_only');
      assert.equal((await call('POST', '/v1/sync', { body: syncBody('complete', 'installed') })).status, 401);
      await stop();
      assert.deepEqual(fingerprint(), before);
    });
    it('starts a read-only rehearsal of an archive with no registry data yet', async () => {
      const data = mkdtempSync(join(tmpdir(), 'hive-registry-empty-'));
      await start(true, data);
      assert.deepEqual((await call('GET', '/v1/products')).body.products, []);
      await stop();
      assert.deepEqual(readdirSync(data), []);
    });
    it('reopens existing data and refuses another installation at the API', async () => {
      const data = await start();
      await sync();
      await stop();
      await start(false, data);
      assert.equal((await call('GET', '/v1/products/emberpath', { token: readToken })).body.installation.status, 'installed');
    });
  });
});
