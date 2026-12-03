// The registry's runtime verifier (createInventoryAuthorizer, as server.ts builds it) against a
// local identity endpoint over TLS: a normal sign-in, and what the registry does when the
// endpoint's key set is too large, endless or not a key set. Nothing outside this process is
// contacted.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createServer, type Server } from 'node:http';
import { createServer as createHttpsServer, type Server as HttpsServer } from 'node:https';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import type { AddressInfo } from 'node:net';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, before, describe, it } from 'node:test';
import { exportJWK, generateKeyPair, SignJWT, type JWK } from 'jose';
import { createApp } from './app.js';
import { authorityFetch, createInventoryAuthorizer, INVENTORY_AUDIENCE, INVENTORY_PERMISSION } from './identity.js';
import { openDatabase, RegistryStore } from './store.js';

const readToken = 'r'.repeat(40);
const writeToken = 'w'.repeat(40);
const KiB = 1024;
// The bound @hivemagnus/hive-common puts on a key set (OATHWEAVE_JWKS_MAX_BYTES).
const JWKS_LIMIT = 256 * KiB;

type Mode = 'good' | 'padded' | 'endless' | 'not-a-key-set' | 'not-json' | 'keys-not-objects' | 'error';

describe('Hive Registry identity endpoint', async () => {
  const keys = await generateKeyPair('RS256');
  const jwk: JWK = { ...(await exportJWK(keys.publicKey)), kid: 'fixture', alg: 'RS256', use: 'sig' };
  const directory = mkdtempSync(join(tmpdir(), 'hive-registry-identity-'));
  const at = (name: string) => join(directory, name);
  let identity: HttpsServer;
  let origin = '';
  let mode: Mode = 'good';
  // What the endpoint saw of its last key set answer.
  const served = { requests: 0, bytes: 0, cutShort: false, finished: false };

  // A key set that verifies the fixture token and is larger than the limit: real key first, then
  // well-formed filler keys nothing uses.
  const padded = (bytes: number): string => {
    const filler = { kty: 'oct', kid: 'filler', k: 'A'.repeat(1000) };
    const keySet = { keys: [jwk, ...Array.from({ length: Math.ceil(bytes / 1000) }, (_, index) => ({ ...filler, kid: `filler-${index}` }))] };
    return JSON.stringify(keySet);
  };

  before(async () => {
    const openssl = (...args: string[]) => execFileSync('openssl', args, { stdio: 'ignore' });
    openssl('req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '1', '-subj', '/CN=Fixture CA', '-keyout', at('ca.key'), '-out', at('ca.pem'), '-addext', 'basicConstraints=critical,CA:TRUE', '-addext', 'keyUsage=critical,keyCertSign');
    openssl('req', '-newkey', 'rsa:2048', '-nodes', '-subj', '/CN=localhost', '-keyout', at('server.key'), '-out', at('server.csr'));
    writeFileSync(at('ext'), 'subjectAltName=DNS:localhost\n');
    openssl('x509', '-req', '-in', at('server.csr'), '-CA', at('ca.pem'), '-CAkey', at('ca.key'), '-CAcreateserial', '-days', '1', '-extfile', at('ext'), '-out', at('server.pem'));
    identity = createHttpsServer({ key: readFileSync(at('server.key')), cert: readFileSync(at('server.pem')) }, (request, response) => {
      if (request.url === '/api/v1/oauth/userinfo') {
        response.writeHead(200, { 'content-type': 'application/json' });
        response.end(JSON.stringify({ sub: 'user-1', name: 'Alice Example' }));
        return;
      }
      if (request.url !== '/api/v1/oauth/jwks') { response.writeHead(404).end(); return; }
      served.requests += 1; served.bytes = 0; served.cutShort = false; served.finished = false;
      response.on('close', () => { served.cutShort = !response.writableFinished; });
      response.on('finish', () => { served.finished = true; });
      if (mode === 'error') { response.writeHead(500, { 'content-type': 'application/json' }).end('{"error":"synthetic"}'); return; }
      response.writeHead(200, { 'content-type': 'application/json' });
      if (mode === 'endless') {
        // A key set that never ends: well-formed so far, a megabyte at a time, as long as the
        // reader takes it. It stops by itself only after 64 MiB.
        const block = Buffer.from(`{"kty":"oct","kid":"filler","k":"${'A'.repeat(1024 * 1024 - 40)}"},`);
        response.write('{"keys":[');
        const send = (): void => {
          while (!response.destroyed && served.bytes < 64 * KiB * KiB) {
            served.bytes += block.length;
            if (!response.write(block)) { response.once('drain', send); return; }
          }
          if (!response.destroyed) response.end('{}]}');
        };
        send();
        return;
      }
      const body = mode === 'good' ? JSON.stringify({ keys: [jwk] })
        : mode === 'padded' ? padded(JWKS_LIMIT + 16 * KiB)
        : mode === 'not-a-key-set' ? JSON.stringify({ issuer: 'not a key set' })
        : mode === 'keys-not-objects' ? JSON.stringify({ keys: ['not', 'keys'] })
        : '<html>not json</html>';
      served.bytes = Buffer.byteLength(body);
      response.end(body);
    });
    await new Promise<void>((done) => identity.listen(0, '127.0.0.1', done));
    origin = `https://localhost:${(identity.address() as AddressInfo).port}`;
  });

  const servers: Server[] = [];
  const stores: RegistryStore[] = [];
  after(async () => {
    for (const server of servers) await new Promise((done) => server.close(done));
    for (const store of stores) store.close();
    identity.closeAllConnections();
    await new Promise((done) => identity.close(done));
    rmSync(directory, { recursive: true, force: true });
  });

  const issuer = () => `${origin}/api/oathweave`;
  const token = () => new SignJWT({ actorType: 'USER', sessionId: 'session-1', clientId: 'hivexui-registry', permissions: [INVENTORY_PERMISSION], roles: ['SUITE_ADMIN'] })
    .setProtectedHeader({ alg: 'RS256', kid: 'fixture' }).setIssuer(issuer()).setAudience(INVENTORY_AUDIENCE)
    .setSubject('user-1').setJti(crypto.randomUUID()).setIssuedAt().setExpirationTime('5m').sign(keys.privateKey);

  /** A registry as server.ts starts it, with its own verifier and so its own key cache. */
  async function registry(): Promise<(path: string, bearer?: string) => Promise<{ status: number; body: any }>> {
    const data = mkdtempSync(join(directory, 'data-'));
    const store = new RegistryStore(openDatabase({ dataDirectory: data, autoMigrate: false, readOnly: false }), 'fixture');
    stores.push(store);
    const authorizer = createInventoryAuthorizer({ schema: 1, issuer: issuer(), jwksUrl: `${origin}/api/v1/oauth/jwks`, userinfoUrl: `${origin}/api/v1/oauth/userinfo`, audience: INVENTORY_AUDIENCE, authorityFile: at('ca.pem') });
    const server = createServer(createApp({ store, installation: 'fixture', readToken, writeToken, readOnly: false, inventoryAuthorizer: authorizer }));
    servers.push(server);
    await new Promise<void>((done) => server.listen(0, '127.0.0.1', done));
    const base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
    return async (path, bearer) => {
      const response = await fetch(base + path, { headers: bearer ? { Authorization: `Bearer ${bearer}` } : {} });
      return { status: response.status, body: await response.json() as any };
    };
  }
  const unavailable = (response: { status: number; body: any }, what: string) => {
    assert.equal(response.status, 503, what);
    assert.equal(response.body.error.code, 'jwks_unavailable', what);
    assert.equal('schema' in response.body, false, what);
  };

  it('signs an administrator in with the keys and the session answer of the endpoint', async () => {
    mode = 'good';
    const call = await registry();
    const bearer = await token();
    assert.equal((await call('/v1/inventory', bearer)).status, 200);
    const installation = await call('/v1/installation', bearer);
    assert.equal(installation.status, 200);
    assert.equal(installation.body.id, 'fixture');
    // The keys are fetched once and reused.
    assert.equal((await call('/v1/inventory', await token())).status, 200);
    assert.equal(served.requests, 1);
    // The other credentials and the anonymous summary never ask the endpoint.
    assert.equal((await call('/v1/inventory', readToken)).status, 200);
    assert.equal((await call('/v1/installation')).status, 200);
    assert.equal(served.requests, 1);
  });

  it('refuses a key set larger than 256 KiB, although it holds the right key', async () => {
    mode = 'padded';
    const call = await registry();
    const before = served.requests;
    unavailable(await call('/v1/inventory', await token()), 'inventory');
    unavailable(await call('/v1/installation', await token()), 'installation');
    assert.ok(served.bytes > JWKS_LIMIT && served.bytes < 2 * JWKS_LIMIT, 'the fixture is just over the limit');
    assert.ok(served.requests > before, 'the endpoint was asked');
    // The shared credentials and the anonymous summary keep working meanwhile.
    assert.equal((await call('/v1/inventory', readToken)).status, 200);
    assert.equal((await call('/v1/installation')).status, 200);
  });

  it('stops reading a key set that does not end, and answers', async () => {
    mode = 'endless';
    const call = await registry();
    const started = Date.now();
    unavailable(await call('/v1/inventory', await token()), 'inventory');
    assert.ok(Date.now() - started < 5_000, 'the refusal does not wait for the body to end');
    // The registry dropped the connection: the endpoint could not finish, and what it could hand
    // to the connection before noticing stays far below what it was ready to send (64 MiB). The
    // rest sat in socket buffers; the registry itself read at most the limit and a chunk.
    for (let waited = 0; waited < 2_000 && !served.cutShort; waited += 20) await new Promise((done) => setTimeout(done, 20));
    assert.equal(served.cutShort, true, 'the registry kept reading an endless key set');
    assert.equal(served.finished, false);
    assert.ok(served.bytes <= 16 * KiB * KiB, `the endpoint was read for ${served.bytes} bytes`);
  });

  it('hands a response on as it arrives and stops at its own megabyte', async () => {
    mode = 'endless';
    // The registry's transport itself: the body is a stream the reader can stop, and it ends with
    // an error once the endpoint has sent more than any identity answer may hold.
    const response = await authorityFetch(at('ca.pem'))(`${origin}/api/v1/oauth/jwks`, { headers: { accept: 'application/json' } });
    assert.equal(response.status, 200);
    const reader = response.body!.getReader();
    let read = 0;
    await assert.rejects(async () => { for (;;) { const { done, value } = await reader.read(); if (done) return; read += value.byteLength; } }, /Identity response is too large/);
    assert.ok(read <= 1024 * KiB, `the transport handed on ${read} bytes`);
    // A reader that stops early closes the connection.
    const second = await authorityFetch(at('ca.pem'))(`${origin}/api/v1/oauth/jwks`);
    const stopping = second.body!.getReader();
    const first = await stopping.read();
    assert.ok(first.value && first.value.byteLength > 0);
    await stopping.cancel();
    for (let waited = 0; waited < 2_000 && !served.cutShort; waited += 20) await new Promise((done) => setTimeout(done, 20));
    assert.equal(served.cutShort, true, 'a cancelled read left the connection open');
  });

  it('refuses an answer that is not a key set', async () => {
    for (const malformed of ['not-a-key-set', 'keys-not-objects', 'not-json', 'error'] as const) {
      mode = malformed;
      const call = await registry();
      unavailable(await call('/v1/inventory', await token()), malformed);
      unavailable(await call('/v1/installation', await token()), malformed);
    }
  });

  it('signs in again as soon as the endpoint serves a good key set', async () => {
    const call = await registry();
    const bearer = await token();
    for (const bad of ['padded', 'not-a-key-set', 'endless', 'error'] as const) {
      mode = bad;
      unavailable(await call('/v1/inventory', bearer), bad);
    }
    mode = 'good';
    assert.equal((await call('/v1/inventory', bearer)).status, 200);
    assert.equal((await call('/v1/installation', await token())).status, 200);
    // And stays signed in from the cached keys when the endpoint misbehaves afterwards.
    mode = 'not-json';
    const asked = served.requests;
    assert.equal((await call('/v1/inventory', await token())).status, 200);
    assert.equal(served.requests, asked);
  });
});
