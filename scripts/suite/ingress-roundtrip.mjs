#!/usr/bin/env node
// Disposable transport acceptance; not an application authorization/parity test.
import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { mkdtempSync, mkdirSync, readFileSync, writeFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { randomBytes } from 'node:crypto';
import https from 'node:https';
const caddyImage = process.env.HIVE_INGRESS_TEST_IMAGE || 'hive-ingress:candidate';
const nodeImage =
  'node:24.22.3-slim@sha256:dc26ae92c9fb15cf6b1d63e20f0944b2efe0f115b20e00be48fb23fceb061c54';
const root = new URL('../..', import.meta.url).pathname;
const temporary = mkdtempSync(join(tmpdir(), 'hive-ingress-acceptance-'));
const network = 'hive-ingress-test-' + randomBytes(5).toString('hex');
const containers = [];
const docker = (...args) =>
  execFileSync('docker', args, { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] }).trim();
const delay = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
let passed = false;
try {
  execFileSync(
    'openssl',
    [
      'req',
      '-x509',
      '-newkey',
      'rsa:2048',
      '-nodes',
      '-keyout',
      join(temporary, 'console.key'),
      '-out',
      join(temporary, 'console.crt'),
      '-subj',
      '/CN=localhost',
      '-addext',
      'subjectAltName=DNS:localhost',
      '-days',
      '1',
    ],
    { stdio: 'ignore' },
  );
  writeFileSync(join(temporary, 'backend-ca.pem'), readFileSync(join(temporary, 'console.crt')), {
    mode: 0o600,
  });
  writeFileSync(join(temporary, 'Caddyfile'), readFileSync(join(root, 'deployment/Caddyfile')), {
    mode: 0o600,
  });
  writeFileSync(
    join(temporary, 'backend.cjs'),
    `
const https=require('https'),http=require('http'),fs=require('fs'),crypto=require('crypto');
const names=['__Host-oathweave_sso','iam_refresh','hive_router_admin','hivemem_dash','hive_skills_session','cindertrace_session','MMSID','MMUSERID','MMCSRF'];
const server=https.createServer({key:fs.readFileSync('/config/console.key'),cert:fs.readFileSync('/config/console.crt')},(req,res)=>{
 if(req.url==='/v1/stream'||req.url==='/api/v1/events/stream'){res.writeHead(200,{'Content-Type':'text/event-stream'});res.write('data: first\\n\\n');setTimeout(()=>res.end('data: last\\n\\n'),350);return;}
 res.setHeader('Set-Cookie',names.map(name=>name+'=obviously-fake-native; Path=/; Secure; HttpOnly'));
 if(req.url.includes('own-policy'))res.setHeader('Content-Security-Policy',"default-src 'self'");
 res.setHeader('Content-Type','application/json');const chunks=[];let size=0;req.on('data',chunk=>{size+=chunk.length;if(size<=65536)chunks.push(chunk);});req.on('end',()=>res.end(JSON.stringify({path:req.url,method:req.method,authorization:req.headers.authorization,cookie:req.headers.cookie,origin:req.headers.origin,headers:req.headers,size,body:Buffer.concat(chunks).toString()})));
});
server.on('upgrade',(req,socket)=>{const accept=crypto.createHash('sha1').update(req.headers['sec-websocket-key']+'258EAFA5-E914-47DA-95CA-C5AB0DC85B11').digest('base64');socket.write('HTTP/1.1 101 Switching Protocols\\r\\nUpgrade: websocket\\r\\nConnection: Upgrade\\r\\nSec-WebSocket-Accept: '+accept+'\\r\\nX-Fixture-Cookie: '+req.headers.cookie+'\\r\\n\\r\\n');socket.write(Buffer.from([129,2,111,107]));setTimeout(()=>socket.destroy(),2000);});
server.listen(9443,'0.0.0.0');
const plain=http.createServer((req,res)=>{res.setHeader('Set-Cookie','MMSID=obviously-fake-forged');res.setHeader('Content-Type','application/json');res.end(JSON.stringify({path:req.url,authorization:req.headers.authorization,cookie:req.headers.cookie,origin:req.headers.origin,headers:req.headers}));});
plain.listen(8096,'0.0.0.0');
const studio=http.createServer((req,res)=>{
 res.setHeader('Set-Cookie','hive_studio_forged=obviously-fake; Path=/');
 if(req.url.endsWith('/stream')){res.writeHead(200,{'Content-Type':'text/event-stream'});res.write('data: first\\n\\n');setTimeout(()=>res.end('data: last\\n\\n'),350);return;}
 res.setHeader('Content-Type','application/json');const chunks=[];let size=0;req.on('data',chunk=>{size+=chunk.length;if(size<=65536)chunks.push(chunk);});req.on('end',()=>res.end(JSON.stringify({path:req.url,method:req.method,headers:req.headers,size,body:Buffer.concat(chunks).toString()})));
});
studio.listen(8097,'0.0.0.0');
const registry=http.createServer((req,res)=>{res.setHeader('Set-Cookie','hive_registry_forged=obviously-fake; Path=/');res.setHeader('Content-Type','application/json');res.end(JSON.stringify({path:req.url,method:req.method,authorization:req.headers.authorization,cookie:req.headers.cookie,origin:req.headers.origin}));});
registry.listen(8095,'0.0.0.0');
const gateway=https.createServer({key:fs.readFileSync('/config/console.key'),cert:fs.readFileSync('/config/console.crt')},(req,res)=>{
 res.setHeader('Set-Cookie','hive_gateway_forged=obviously-fake; Path=/');
 if(req.url.startsWith('/terminal/stream')){res.writeHead(200,{'Content-Type':'application/octet-stream'});res.write('first output');setTimeout(()=>res.end(' last output'),350);return;}
 res.setHeader('Content-Type','application/json');const chunks=[];req.on('data',chunk=>chunks.push(chunk));req.on('end',()=>res.end(JSON.stringify({gateway:true,path:req.url,method:req.method,headers:req.headers,body:Buffer.concat(chunks).toString()})));
});
gateway.listen(4310,'0.0.0.0');
`,
    { mode: 0o600 },
  );
  docker('network', 'create', network);
  const user = `${process.getuid()}:${process.getgid()}`;
  const restrictions = [
    '--user',
    user,
    '--read-only',
    '--cap-drop',
    'ALL',
    '--security-opt',
    'no-new-privileges',
    '--tmpfs',
    '/tmp',
  ];
  const backend = network + '-backend';
  containers.push(backend);
  docker(
    'run',
    '-d',
    '--name',
    backend,
    '--network',
    network,
    '--network-alias',
    'backend',
    '--network-alias',
    'emberfold',
    '--network-alias',
    'ardentstudio',
    '--network-alias',
    'hive-registry',
    '--network-alias',
    'magnus-gateway',
    ...restrictions,
    '-v',
    `${temporary}:/config:ro`,
    nodeImage,
    'node',
    '/config/backend.cjs',
  );
  const ui = network + '-ui';
  containers.push(ui);
  docker(
    'run',
    '-d',
    '--name',
    ui,
    '--network',
    network,
    '--network-alias',
    'hivexui',
    '--read-only',
    '--cap-drop',
    'ALL',
    '--security-opt',
    'no-new-privileges',
    '--tmpfs',
    '/tmp',
    '--tmpfs',
    '/var/cache/nginx',
    '--tmpfs',
    '/var/run',
    process.env.HIVEXUI_TEST_IMAGE || 'hivexui:candidate',
  );
  const ingress = network + '-edge';
  containers.push(ingress);
  const env = [
    '-e',
    'HIVE_CONSOLE_HOST=localhost',
    '-e',
    'XDG_CONFIG_HOME=/data/config',
    '-e',
    'XDG_DATA_HOME=/data',
  ];
  for (const product of [
    'EMBERPATH',
    'EMBERPATH_API',
    'OATHWEAVE',
    'HIVEMEM',
    'HIVESKILLS',
    'CINDERTRACE',
    'CHATTERMOST',
    'MAGNUS',
  ])
    env.push(
      '-e',
      product + '_ENDPOINT=https://backend:9443',
      '-e',
      product + '_TLS_NAME=' + (product === 'HIVESKILLS' ? 'wrong.invalid' : 'localhost'),
    );
  // A fresh installation's Magnus host agent port, as initialize-host.sh writes it.
  writeFileSync(join(temporary, 'native-listeners-magnus-agents.caddy'), ':4000 {\n\ttls /config/console.crt /config/console.key\n\timport magnus_agent_listener\n}\n', { mode: 0o600 });
  // The gateway is optional: this ingress has it, and a second one below does not.
  let agentPort;
  async function startIngress(name, environment, state, extraPorts = [], mounts = [], config = '/config/Caddyfile') {
    mkdirSync(state, { recursive: true, mode: 0o700 });
    docker(
      'run',
      '-d',
      '--name',
      name,
      '--network',
      network,
      ...restrictions,
      ...environment,
      ...mounts.flatMap((mount) => ['-v', mount]),
      '-v',
      `${temporary}:/config:ro`,
      '-v',
      `${state}:/data`,
      '-p',
      '127.0.0.1::8443',
      ...extraPorts.flatMap((port) => ['-p', '127.0.0.1::' + port]),
      caddyImage,
      'caddy',
      'run',
      '--config',
      config,
      '--adapter',
      'caddyfile',
    );
    let inspect;
    for (let attempt = 0; attempt < 50; attempt++) {
      inspect = JSON.parse(docker('inspect', name))[0];
      if (inspect.NetworkSettings.Ports['8443/tcp']?.length) break;
      if (inspect.State.Status === 'exited') break;
      await delay(100);
    }
    writeFileSync(join(temporary, name + '-inspect.json'), JSON.stringify(inspect, null, 2), {
      mode: 0o600,
    });
    const port = inspect.NetworkSettings.Ports['8443/tcp']?.[0]?.HostPort;
    assert(port, 'Ingress did not publish its test listener');
    if (extraPorts.includes(4000)) agentPort = inspect.NetworkSettings.Ports['4000/tcp']?.[0]?.HostPort;
    return port;
  }
  const options = {
    hostname: 'localhost',
    port: await startIngress(
      ingress,
      [...env, '-e', 'MAGNUS_GATEWAY_ENDPOINT=https://magnus-gateway:4310', '-e', 'MAGNUS_GATEWAY_TLS_NAME=localhost', '-e', 'ARDENTSTUDIO_ENDPOINT=http://ardentstudio:8097'],
      join(temporary, 'state'),
      [4000],
    ),
    ca: readFileSync(join(temporary, 'console.crt')),
    timeout: 5000,
  };
  async function request(path, headers = {}, method = 'GET', body, target = options) {
    return new Promise((resolve, reject) => {
      const req = https.request({ ...target, path, headers, method }, (res) => {
        const chunks = [];
        let first;
        res.on('data', (chunk) => {
          first ??= Date.now();
          chunks.push(chunk);
        });
        res.on('end', () =>
          resolve({
            status: res.statusCode,
            cookies: res.headers['set-cookie'],
            headers: res.headers,
            body: Buffer.concat(chunks).toString(),
            streamMilliseconds: Date.now() - first,
          }),
        );
      });
      req.on('timeout', () => req.destroy(new Error('timeout')));
      req.on('error', reject);
      req.end(body);
    });
  }
  async function waitReady(target) {
    for (let attempt = 0; attempt < 80; attempt++) {
      try {
        if ((await request('/_hive/ready', {}, 'GET', undefined, target)).status === 200) return;
      } catch {}
      await delay(100);
    }
    assert.fail('Ingress did not become ready');
  }
  await waitReady(options);
  // The ingress answers before its upstream containers do; wait for the console itself.
  let console_ = await request('/');
  for (let attempt = 0; attempt < 100 && console_.status === 503; attempt++) { await delay(100); console_ = await request('/'); }
  assert.match(console_.body, /HiveXUI/);
  // Response security headers on the console origin, for the UI and the product APIs alike,
  // and no request body on routes that never take one.
  for (const path of ['/', '/api/hivemem/v1/health', '/api/unknown']) {
    const response = path === '/' ? console_ : await request(path);
    assert.equal(response.headers['strict-transport-security'], 'max-age=31536000', path + ' has no HSTS');
    assert.equal(response.headers['x-content-type-options'], 'nosniff', path + ' has no nosniff');
    // HiveXUI sends its own, stricter policy, which the ingress keeps.
    assert.equal(response.headers['referrer-policy'], path === '/' ? 'no-referrer' : 'strict-origin-when-cross-origin', path + ' has the wrong referrer policy');
  }
  const oversized = 'x'.repeat(64 * 1024);
  assert.equal((await request('/', { 'Content-Type': 'text/plain', 'Content-Length': String(oversized.length) }, 'POST', oversized)).status, 413, 'The static console accepted a large request body');
  const cookieNames = ['__Host-oathweave_sso', 'iam_refresh', 'hive_router_admin', 'hivemem_dash', 'hive_skills_session', 'cindertrace_session', 'MMSID', 'MMUSERID', 'MMCSRF'];
  const headers = {
    Authorization: 'Bearer obviously-fake-transport-fixture',
    Cookie: cookieNames.map(name => `${name}=obviously-fake-cookie`).join('; '),
    Origin: 'https://console.example.com',
  };
  const cookieKeys = value => (value || '').split(';').map(part => part.trim().split('=')[0]).filter(Boolean).sort();
  const chatCookies = ['MMSID', 'MMUSERID', 'MMCSRF'].sort();
  for (const [input, expected, allowed] of [
    ['/api/emberpath/providers?limit=1', '/api/providers?limit=1', ['hive_router_admin']],
    ['/api/emberpath/health/ready', '/health/ready', []],
    ['/api/cindertrace/health/ready', '/ready', []],
    ['/api/oathweave/users', '/api/v1/users', ['__Host-oathweave_sso', 'iam_refresh']],
    // An external Magnus reads Oathweave's key set and userinfo through the console origin.
    ['/api/oathweave/oauth/jwks', '/api/v1/oauth/jwks', ['__Host-oathweave_sso', 'iam_refresh']],
    ['/api/oathweave/oauth/userinfo', '/api/v1/oauth/userinfo', ['__Host-oathweave_sso', 'iam_refresh']],
    ['/api/hivemem/memories', '/v1/memories', ['hivemem_dash']],
    ['/api/cindertrace/security-fusion/cases', '/api/v1/security-fusion/cases', ['cindertrace_session']],
    ['/api/chattermost/api/v4/users/me', '/api/v4/users/me', chatCookies],
    ['/api/emberfold/v1/health', '/v1/health', []],
    ['/v1/models', '/v1/models', []],
    ['/memory/v1/memories', '/v1/memories', ['hivemem_dash']],
    ['/api/v4/users/me', '/api/v4/users/me', chatCookies],
    ['/api/v1/security-fusion/events', '/api/v1/security-fusion/events', ['cindertrace_session']],
  ]) {
    const result = await request(input, { ...headers, 'X-Forwarded-For': '192.0.2.1' });
    assert.equal(result.status, 200, input);
    const body = JSON.parse(result.body);
    assert.equal(body.path, expected);
    assert.equal(body.authorization, headers.Authorization);
    // Products rate limit, allowlist and audit by this address: it is the one that connected to
    // the ingress, alone, never one the caller sent.
    assert.match(body.headers['x-forwarded-for'] ?? '', /^[0-9a-f.:]+$/, input + ' did not receive exactly one client address');
    assert.notEqual(body.headers['x-forwarded-for'], '192.0.2.1', input + ' trusted a caller forwarding header');
    assert.equal(body.origin, headers.Origin);
    assert.deepEqual(cookieKeys(body.cookie), [...allowed].sort(), input + ' forwarded another product session');
    const cookies = (result.cookies || []).filter(Boolean);
    assert.deepEqual(cookies.map(cookie => cookie.split('=')[0]).sort(), [...allowed].sort(), input + ' accepted another product Set-Cookie');
    const withoutCookies = JSON.parse((await request(input, { Authorization: headers.Authorization })).body);
    assert.equal(withoutCookies.cookie, undefined, 'Ingress introduced a cookie for a native bearer client');
  }
  assert.equal(
    (await request('/api/hiveskills/admin/skills', headers)).status,
    503,
    'Mismatched upstream certificate name was accepted',
  );
  // A product path that could read differently at the ingress and at the product never reaches
  // a product: empty and dot segments (also encoded), backslashes, encoded slashes and control
  // bytes, under every product prefix and whatever the cleaned path would have matched.
  for (const prefix of ['/api/emberpath', '/api/oathweave', '/api/hivemem', '/api/hiveskills', '/api/cindertrace', '/api/chattermost', '/api/ardentstudio', '/api/emberfold', '/api/v4', '/api/v1/security-fusion', '/v1', '/memory'])
    for (const suffix of ['//users', '/a//b', '/a/../b', '/a/./b', '/a/..', '/a/.', '/a/..?x=1', '/a/%2e%2e/b', '/a/%2E/b', '/a/.%2e/b', '/a%2Fb', '/a%2fb', '/a/..%2fb', '/a%5Cb', '/a\\b', '/a%00', '/a%0d%0ab', '/a%7f']) {
      const result = await request(prefix + suffix, headers);
      assert.equal(result.status, 404, prefix + suffix + ' was not refused');
      assert.equal(result.body, 'API unavailable', prefix + suffix + ' reached a product: ' + result.body.slice(0, 200));
    }
  for (const path of ['//api/emberpath/providers', '/x/../api/oathweave/users', '/./v1/models', '/API/hivemem/a%2fb', '/ui/..%2f../memory/v1/memories', '/api%2Fhivemem/memories', '/api-docs//x']) {
    const result = await request(path, headers);
    assert.equal(result.status, 404, path + ' was not refused');
    assert.doesNotMatch(result.body, /"path"/, path + ' reached a product');
  }
  // Ordinary names keep working: dots inside a segment, other encoded characters and a query
  // that carries slashes or dot segments.
  for (const [input, expected] of [
    ['/api/hivemem/memories/a.b..c', '/v1/memories/a.b..c'],
    ['/api/emberpath/providers/.hidden', '/api/providers/.hidden'],
    ['/v1/models/example-4.1', '/v1/models/example-4.1'],
    ['/api/oathweave/users/alice@example.com', '/api/v1/users/alice@example.com'],
    ['/api/chattermost/api/v4/files/a%20b%2525', '/api/v4/files/a%20b%2525'],
    ['/memory/v1/memories?path=%2F..%2Fa//b&next=/a/../b', '/v1/memories?path=%2F..%2Fa//b&next=/a/../b'],
  ]) {
    const result = await request(input, headers);
    assert.equal(result.status, 200, input + ' was refused');
    assert.equal(JSON.parse(result.body).path, expected, input);
  }
  // Forwarded and X-Real-IP name a client address to servers that read them; no product gets
  // one a caller sent, over either kind of upstream.
  for (const input of ['/api/emberpath/providers', '/api/oathweave/users', '/v1/models', '/memory/v1/memories', '/api/emberfold/v1/health', '/api/ardentstudio/v1/projects']) {
    const received = JSON.parse((await request(input, { ...headers, Forwarded: 'for=192.0.2.1;proto=https', 'X-Real-IP': '192.0.2.1' })).body);
    assert.equal(received.headers.forwarded, undefined, input + ' passed on a caller Forwarded header');
    assert.equal(received.headers['x-real-ip'], undefined, input + ' passed on a caller X-Real-IP header');
  }
  // An API answer without a policy of its own gets one that renders it inert as a document; a
  // product's own policy stays, and paths outside /api/ are left alone.
  const inert = "default-src 'none'; frame-ancestors 'none'; sandbox";
  for (const path of ['/api/hivemem/memories', '/api/oathweave/users', '/api/v4/users/me', '/api/unknown', '/api/emberpath/a//b'])
    assert.equal((await request(path, headers)).headers['content-security-policy'], inert, path + ' has no fallback content policy');
  assert.equal((await request('/api/emberpath/own-policy', headers)).headers['content-security-policy'], "default-src 'self'", 'A product content policy was replaced');
  for (const path of ['/v1/models', '/memory/v1/memories'])
    assert.equal((await request(path, headers)).headers['content-security-policy'], undefined, path + ' got an API content policy');
  assert.notEqual(console_.headers['content-security-policy'], inert, 'The console lost its own content policy');
  // Request bodies: each route takes its product's largest request and no more.
  const sized = (bytes) => Buffer.alloc(bytes, 'x');
  const post = (path, bytes, target = options) => request(path, { Authorization: headers.Authorization, 'Content-Type': 'application/octet-stream', 'Content-Length': String(bytes) }, 'POST', sized(bytes), target);
  const MiB = 1024 * 1024;
  for (const [path, limit] of [
    ['/api/cindertrace/security-fusion/ingest/events', 1 * MiB],
    ['/api/v1/security-fusion/ingest/events', 1 * MiB],
    ['/api/emberpath/config/import', 4 * MiB],
    ['/api/oathweave/users', 10 * MiB],
    ['/api/emberfold/v1/recall', 16 * MiB],
    ['/api/chattermost/api/v4/files', 32 * MiB],
    ['/api/v4/files', 32 * MiB],
    ['/api/hivemem/admin/workspaces/w1/import', 64 * MiB],
    ['/memory/v1/admin/workspaces/w1/import', 64 * MiB],
    ['/v1/audio/transcriptions', 64 * MiB],
    ['/api/ardentstudio/v1/projects/p1/files', 64 * MiB],
  ]) {
    const accepted = await post(path, limit);
    assert.equal(accepted.status, 200, path + ' refused a body at its limit');
    if ('size' in JSON.parse(accepted.body)) assert.equal(JSON.parse(accepted.body).size, limit, path + ' did not deliver the whole body');
    assert.equal((await post(path, limit + 1)).status, 413, path + ' accepted a body over its limit');
  }
  assert.equal((await post('/api/magnus/commands', 4 * MiB + 1)).status, 413, 'The Magnus browser routes accepted a body over their limit');
  assert.equal((await post('/api/magnus/commands', 1 * MiB)).status, 200, 'The Magnus browser routes refused an ordinary body');
  assert.equal((await post('/api/magnus/terminal/input', 256 * 1024 + 1)).status, 413, 'The terminal routes accepted a body over their limit');
  assert.equal((await request('/api/registry/v1/products', { Authorization: headers.Authorization, 'Content-Length': String(16 * 1024 + 1) }, 'GET', sized(16 * 1024 + 1))).status, 413, 'The registry routes accepted a request body');
  // Behind an outer reverse proxy (HIVE_INGRESS_TRUSTED_PROXIES): the proxy's X-Forwarded-For is
  // read from the right, skipping trusted proxies, and the product still receives one address.
  // This test connects from a private address, as that proxy would.
  const proxiedName = network + '-edge-proxied';
  containers.push(proxiedName);
  const viaProxy = { ...options, port: await startIngress(proxiedName, [...env, '-e', 'HIVE_INGRESS_TRUSTED_PROXIES=private_ranges', '-e', 'HIVE_INGRESS_MAX_BODY_CINDERTRACE=2MiB'], join(temporary, 'state-proxied')) };
  await waitReady(viaProxy);
  // config/ingress.env raises one product's ceiling for an installation configured to take more.
  assert.equal((await post('/api/cindertrace/security-fusion/ingest/events', 2 * MiB, viaProxy)).status, 200, 'A raised body limit was not applied');
  assert.equal((await post('/api/cindertrace/security-fusion/ingest/events', 2 * MiB + 1, viaProxy)).status, 413, 'A raised body limit was not enforced');
  assert.equal((await post('/api/oathweave/users', 10 * MiB + 1, viaProxy)).status, 413, 'Raising one body limit changed another');
  for (const [sent, expected] of [
    ['198.51.100.7', '198.51.100.7'],
    ['203.0.113.9, 198.51.100.7', '198.51.100.7'],
    ['203.0.113.9, 198.51.100.7, 10.1.2.3', '198.51.100.7'],
  ]) {
    for (const path of ['/api/oathweave/users', '/api/hivemem/memories', '/api/magnus/console/session']) {
      const result = await request(path, { Authorization: headers.Authorization, 'X-Forwarded-For': sent }, 'GET', undefined, viaProxy);
      assert.equal(result.status, 200, path);
      assert.equal(JSON.parse(result.body).headers['x-forwarded-for'], expected, path + ' resolved the wrong client address from "' + sent + '"');
    }
  }
  assert.equal(
    (await request('/api/unknown/path')).status,
    404,
    'Unknown API fell through to static HTML',
  );
  const stream = await request('/v1/stream', headers);
  assert.match(stream.body, /first[\s\S]*last/);
  assert(stream.streamMilliseconds > 150, 'Streaming response was buffered until completion');
  // Magnus: only browser-facing routes, only the headers its API reads.
  const refused = 'API unavailable';
  const magnusHeaders = {
    ...headers,
    Accept: 'application/json',
    'Content-Type': 'application/json',
    'X-Idempotency-Key': 'obviously-fake-key',
    'X-Trace-Id': 'obviously-fake-trace',
    'X-Api-Secret': 'obviously-fake-secret',
    'x-node-token': 'obviously-fake-node-token',
    'X-Log-Token': 'obviously-fake-log-token',
    'X-Forwarded-For': '192.0.2.1',
    'X-Acting-Subject': 'obviously-fake-subject',
    'Last-Event-ID': '42',
  };
  for (const [input, expected, method, payload] of [
    ['/api/magnus/health/ready', '/api/v1/health'],
    ['/api/magnus/health', '/api/v1/health'],
    ['/api/magnus/console/session', '/api/v1/console/session'],
    ['/api/magnus/nodes/node-1/gpu', '/api/v1/nodes/node-1/gpu'],
    ['/api/magnus/nodes/node-1/software', '/api/v1/nodes/node-1/software'],
    ['/api/magnus/system/installation', '/api/v1/system/installation'],
    ['/api/magnus/agents/identity?actorId=actor-1', '/api/v1/agents/identity?actorId=actor-1'],
    ['/api/magnus/agents/node-1~main/identity', '/api/v1/agents/node-1~main/identity'],
    ['/api/magnus/hive/events?after=cursor-1&limit=50', '/api/v1/hive/events?after=cursor-1&limit=50'],
    ['/api/magnus/ardent/installations/node-1/profiles/main/tasks/task-1/stream', '/api/v1/ardent/installations/node-1/profiles/main/tasks/task-1/stream'],
    ['/api/magnus/files/read?path=%2Fetc%2Fhosts', '/api/v1/files/read?path=%2Fetc%2Fhosts'],
    ['/api/magnus/ardent/installations/node-1/profiles/main/sessions/one', '/api/v1/ardent/installations/node-1/profiles/main/sessions/one'],
    ['/api/magnus/ardent/agents/operations/op-1', '/api/v1/ardent/agents/operations/op-1'],
    ['/api/magnus/ardent/agents/operations/op-1/stream', '/api/v1/ardent/agents/operations/op-1/stream'],
    ['/api/magnus/ardent/installations/node-1/profiles/main/tasks/task-1/artifacts', '/api/v1/ardent/installations/node-1/profiles/main/tasks/task-1/artifacts'],
    ['/api/magnus/ardent/agents', '/api/v1/ardent/agents', 'POST', '{"synthetic":true}'],
    ['/api/magnus/ardent/agents/operations/op-1/resume', '/api/v1/ardent/agents/operations/op-1/resume', 'POST', '{"synthetic":true}'],
    ['/api/magnus/ardent/installations/node-1/profiles/main/hivemem', '/api/v1/ardent/installations/node-1/profiles/main/hivemem', 'POST', '{"synthetic":true}'],
    ['/api/magnus/ardent/installations/node-1/profiles/main/model-credential', '/api/v1/ardent/installations/node-1/profiles/main/model-credential', 'POST', '{"synthetic":true}'],
    ['/api/magnus/commands', '/api/v1/commands', 'POST', '{"synthetic":true}'],
    ['/api/magnus/notifications/preferences', '/api/v1/notifications/preferences', 'PUT', '{"synthetic":true}'],
    ['/api/magnus/nodes/node-1', '/api/v1/nodes/node-1', 'PATCH', '{"synthetic":true}'],
    ['/api/magnus/nodes/node-1', '/api/v1/nodes/node-1', 'DELETE'],
    // Magnus 2.10 node credentials: ADMIN browser routes (the role is checked by Magnus).
    ['/api/magnus/nodes/node-1/credentials', '/api/v1/nodes/node-1/credentials'],
    ['/api/magnus/node-credentials/summary', '/api/v1/node-credentials/summary'],
    ['/api/magnus/node-credentials/pending-bindings', '/api/v1/node-credentials/pending-bindings'],
    ['/api/magnus/node-credentials/downgrade-check?nodeId=node-1&to=2.9.1', '/api/v1/node-credentials/downgrade-check?nodeId=node-1&to=2.9.1'],
    ['/api/magnus/nodes/node-1/credentials/revoke', '/api/v1/nodes/node-1/credentials/revoke', 'POST', '{"synthetic":true}'],
    ['/api/magnus/nodes/node-1/credentials/reset', '/api/v1/nodes/node-1/credentials/reset', 'POST', '{"synthetic":true}'],
    ['/api/magnus/node-credentials/pending-bindings/binding-1/approve', '/api/v1/node-credentials/pending-bindings/binding-1/approve', 'POST', '{"synthetic":true}'],
    ['/api/magnus/node-credentials/pending-bindings/binding-1/reject', '/api/v1/node-credentials/pending-bindings/binding-1/reject', 'POST', '{"synthetic":true}'],
    // Magnus 3.3.0: agent dependencies, portable agent definitions and artifact transfer v2.
    ['/api/magnus/ardent/dependencies?refresh=true', '/api/v1/ardent/dependencies?refresh=true'],
    ['/api/magnus/ardent/agent-definitions/validate', '/api/v1/ardent/agent-definitions/validate', 'POST', '{"synthetic":true}'],
    ['/api/magnus/ardent/agent-definitions/install', '/api/v1/ardent/agent-definitions/install', 'POST', '{"synthetic":true}'],
    ['/api/magnus/ardent/installations/node-1/profiles/main/definition', '/api/v1/ardent/installations/node-1/profiles/main/definition'],
    ['/api/magnus/ardent/installations/node-1/profiles/main/artifacts/' + 'a'.repeat(64) + '/content', '/api/v1/ardent/installations/node-1/profiles/main/artifacts/' + 'a'.repeat(64) + '/content'],
    // Mission control's Hermes tiles and heartbeat statistics, and the nodes page's discovery scan
    // (browser routes from the Magnus release that publishes their contracts).
    ['/api/magnus/hermes/summary', '/api/v1/hermes/summary'],
    ['/api/magnus/heartbeat/stream/stats', '/api/v1/heartbeat/stream/stats'],
    ['/api/magnus/discovery/scan', '/api/v1/discovery/scan', 'POST', '{"synthetic":true}'],
    // The console's review of captured skills: the captures that wait, one revision to read, and
    // an administrator's decision (browser routes from the Magnus release that publishes their
    // contracts). Consent is recorded for any kind of revision; only a skill can be refused.
    ['/api/magnus/hermes-registry/held-captures', '/api/v1/hermes-registry/held-captures'],
    ['/api/magnus/hermes-registry/revisions/skill/example-skill/3', '/api/v1/hermes-registry/revisions/skill/example-skill/3'],
    ['/api/magnus/hermes-registry/revisions/plugin/example-plugin/12', '/api/v1/hermes-registry/revisions/plugin/example-plugin/12'],
    ['/api/magnus/hermes-registry/revisions/skill/example-skill/3/consent', '/api/v1/hermes-registry/revisions/skill/example-skill/3/consent', 'POST', '{"evidence":"Synthetic evidence of a review."}'],
    ['/api/magnus/hermes-registry/revisions/plugin/example-plugin/12/consent', '/api/v1/hermes-registry/revisions/plugin/example-plugin/12/consent', 'POST', '{"evidence":"Synthetic evidence of a review."}'],
    ['/api/magnus/hermes-registry/revisions/skill/example-skill/3/reject', '/api/v1/hermes-registry/revisions/skill/example-skill/3/reject', 'POST', '{"reason":"Synthetic reason."}'],
  ]) {
    const result = await request(input, magnusHeaders, method, payload);
    assert.equal(result.status, 200, input);
    const body = JSON.parse(result.body);
    assert.equal(body.path, expected);
    assert.equal(body.method, method ?? 'GET');
    assert.equal(body.body, payload ?? '', input + ' changed the request body');
    assert.equal(body.authorization, headers.Authorization);
    assert.equal(body.headers['x-idempotency-key'], 'obviously-fake-key');
    assert.equal(body.headers['x-trace-id'], 'obviously-fake-trace');
    assert.equal(body.headers.accept, 'application/json');
    assert.equal(body.headers['content-type'], 'application/json');
    assert.equal(body.headers['last-event-id'], '42', input + ' dropped Last-Event-ID');
    for (const name of ['x-api-secret', 'x-node-token', 'x-log-token', 'x-acting-subject', 'cookie', 'origin'])
      assert.equal(body.headers[name], undefined, input + ' forwarded ' + name);
    assert.notEqual(body.headers['x-forwarded-for'], '192.0.2.1', 'Ingress trusted a browser forwarding header');
    assert.deepEqual((result.cookies || []).filter(Boolean), [], input + ' let Magnus set a cookie');
    assert.equal(body.headers.range, undefined, input + ' invented a Range header');
    assert.equal(body.headers['if-range'], undefined, input + ' invented an If-Range header');
  }
  {
    // A resumed artifact download sends Range and If-Range through to Magnus.
    const content = '/api/magnus/ardent/installations/node-1/profiles/main/artifacts/' + 'b'.repeat(64) + '/content';
    const result = await request(content, { ...headers, Range: 'bytes=1024-', 'If-Range': '"sha256-synthetic"' });
    assert.equal(result.status, 200, content);
    const body = JSON.parse(result.body);
    assert.equal(body.headers.range, 'bytes=1024-', 'Ingress dropped Range on an artifact download');
    assert.equal(body.headers['if-range'], '"sha256-synthetic"', 'Ingress dropped If-Range on an artifact download');
    const plain = JSON.parse((await request(content, { ...headers, Range: 'bytes=0-1023' })).body);
    assert.equal(plain.headers.range, 'bytes=0-1023', 'Ingress dropped Range without If-Range');
    assert.equal(plain.headers['if-range'], undefined, 'Ingress invented an If-Range header');
    for (const name of ['x-api-secret', 'x-node-token', 'x-acting-subject', 'cookie'])
      assert.equal(JSON.parse((await request(content, { ...magnusHeaders, Range: 'bytes=0-1', 'If-Range': '"x"' })).body).headers[name], undefined, 'A range request forwarded ' + name);
  }
  assert.equal((await request('/api/magnus/console/session', { Authorization: 'Basic b2JfdmlvdXNseQ==' })).status, 401, 'Non-bearer Authorization reached Magnus');
  // The review routes are browser routes like any other: a person's bearer token or nothing. A
  // registry client's own token is never passed on from this port, so it opens nothing here, and
  // these routes are not on the port where that token is passed on (checked with the agent port).
  const reviewed = '/api/magnus/hermes-registry/revisions/skill/example-skill/3';
  for (const [path, method, payload] of [
    ['/api/magnus/hermes-registry/held-captures'], [reviewed],
    [reviewed + '/consent', 'POST', '{"evidence":"Synthetic evidence of a review."}'], [reviewed + '/reject', 'POST', '{}'],
  ]) {
    const registryToken = { 'X-Hermes-Registry-Token': 'obviously-fake-registry-token', 'Content-Type': 'application/json' };
    const machine = JSON.parse((await request(path, registryToken, method, payload)).body);
    assert.equal(machine.headers['x-hermes-registry-token'], undefined, path + ' passed a registry token on from the console port');
    assert(!machine.authorization, path + ' invented a credential for a registry token');
    const person = JSON.parse((await request(path, { ...magnusHeaders, ...registryToken }, method, payload)).body);
    assert.equal(person.headers['x-hermes-registry-token'], undefined, path + ' passed a registry token on beside a bearer token');
    assert.equal(person.authorization, headers.Authorization);
    for (const authorization of ['Basic b2JfdmlvdXNseQ==', 'Bearer two words', 'obviously-fake-registry-token'])
      assert.equal((await request(path, { ...registryToken, Authorization: authorization }, method, payload)).status, 401, path + ' took a credential that is not a bearer token');
  }
  // A decision is a short text. Its largest form, 2,000 characters of evidence that each need
  // escaping, passes whole; nothing much larger does, while other Magnus routes keep their ceiling.
  const evidence = JSON.stringify({ evidence: '\u0001'.repeat(2000) });
  const longest = await request(reviewed + '/consent', magnusHeaders, 'POST', evidence);
  assert.equal(longest.status, 200, 'The longest consent was refused');
  assert.equal(JSON.parse(longest.body).body, evidence, 'The longest consent did not arrive whole');
  for (const decision of ['/consent', '/reject']) {
    assert.equal((await post(reviewed + decision, 16 * 1024)).status, 200, decision + ' refused a body at its limit');
    assert.equal((await post(reviewed + decision, 16 * 1024 + 1)).status, 413, decision + ' accepted a body over its limit');
  }
  assert.equal((await post('/api/magnus/commands', 16 * 1024 + 1)).status, 200, 'The decision limit reached another Magnus route');
  for (const [input, method] of [
    ['/api/magnus/heartbeat', 'POST'],
    // The review routes take their own methods and shapes only, and only a skill can be refused.
    ['/api/magnus/hermes-registry/held-captures', 'POST'],
    ['/api/magnus/hermes-registry/held-captures', 'DELETE'],
    ['/api/magnus/hermes-registry/held-captures/extra'],
    ['/api/magnus/hermes-registry/held-captures/'],
    ['/api/magnus/hermes-registry/revisions/skill/example-skill/3', 'POST'],
    ['/api/magnus/hermes-registry/revisions/skill/example-skill/3', 'PUT'],
    ['/api/magnus/hermes-registry/revisions/skill/example-skill/3', 'PATCH'],
    ['/api/magnus/hermes-registry/revisions/skill/example-skill/3', 'DELETE'],
    ['/api/magnus/hermes-registry/revisions/skill/example-skill/3/extra'],
    ['/api/magnus/hermes-registry/revisions/skill/example-skill/3/'],
    ['/api/magnus/hermes-registry/revisions/skill/example-skill'],
    ['/api/magnus/hermes-registry/revisions/skill'],
    ['/api/magnus/hermes-registry/revisions'],
    ['/api/magnus/hermes-registry/revisions/skill/example%2Fskill/3'],
    ['/api/magnus/hermes-registry/revisions/skill/example-skill/3/consent'],
    ['/api/magnus/hermes-registry/revisions/skill/example-skill/3/consent', 'PUT'],
    ['/api/magnus/hermes-registry/revisions/skill/example-skill/3/consent', 'DELETE'],
    ['/api/magnus/hermes-registry/revisions/skill/example-skill/3/consent/extra', 'POST'],
    ['/api/magnus/hermes-registry/revisions/skill/example-skill/consent', 'POST'],
    ['/api/magnus/hermes-registry/revisions/skill/example-skill/3/approve', 'POST'],
    ['/api/magnus/hermes-registry/revisions/skill/example-skill/3/reject'],
    ['/api/magnus/hermes-registry/revisions/skill/example-skill/3/reject/extra', 'POST'],
    ['/api/magnus/hermes-registry/revisions/skill/example-skill/reject', 'POST'],
    ['/api/magnus/hermes-registry/revisions/plugin/example-plugin/12/reject', 'POST'],
    ['/api/magnus/Hermes-Registry/held-captures'],
    // The rest of the registry stays machine-only for a browser: its status, publishing and
    // assignment, and every route a registry client calls with its own token.
    ['/api/magnus/hermes-registry/status'],
    ['/api/magnus/hermes-registry'],
    ['/api/magnus/hermes-registry/'],
    ['/api/magnus/hermes-registry/revisions', 'POST'],
    ['/api/magnus/hermes-registry/clients', 'POST'],
    ['/api/magnus/hermes-registry/sources/refresh', 'POST'],
    ['/api/magnus/hermes-registry/targets', 'POST'],
    ['/api/magnus/hermes-registry/profile-groups/profile-1', 'PUT'],
    ['/api/magnus/hermes-registry/manifest'],
    ['/api/magnus/hermes-registry/profiles'],
    ['/api/magnus/hermes-registry/policy'],
    ['/api/magnus/hermes-registry/artifacts/skill/example-skill/3'],
    ['/api/magnus/hermes-registry/core/slot', 'POST'],
    ['/api/magnus/hermes-registry/core/receipts', 'POST'],
    ['/api/magnus/hermes-registry/tool-surface', 'POST'],
    ['/api/magnus/hermes-registry/policy/receipts', 'POST'],
    ['/api/magnus/hermes-registry/capture', 'POST'],
    ['/api/magnus/hermes-registry/receipts', 'POST'],
    ['/api/magnus/hermes-registry/inventory', 'POST'],
    // The agent-facing enrollment routes and token issuing are not browser routes.
    ['/api/magnus/node-enrollment/server-key'],
    ['/api/magnus/node-enrollment/enroll', 'POST'],
    ['/api/magnus/node-enrollment/legacy-upgrade', 'POST'],
    ['/api/magnus/node-enrollment/rotate', 'POST'],
    ['/api/magnus/nodes/node-1/enrollment-token', 'POST'],
    ['/api/magnus/nodes/node-1/credentials', 'POST'],
    ['/api/magnus/nodes/node-1/software', 'POST'],
    ['/api/magnus/nodes/node-1/software', 'PATCH'],
    ['/api/magnus/nodes/node-1/software/refresh'],
    ['/api/magnus/nodes/node-1/credentials/revoke'],
    ['/api/magnus/nodes/node-1/credentials/rotate', 'POST'],
    ['/api/magnus/node-credentials/summary', 'POST'],
    ['/api/magnus/node-credentials/pending-bindings/binding-1/approve'],
    ['/api/magnus/ardent/agents'],
    ['/api/magnus/ardent/agents/operations'],
    ['/api/magnus/ardent/agents/operations/op-1', 'POST'],
    ['/api/magnus/ardent/agents/operations/op-1/resume'],
    ['/api/magnus/ardent/installations/node-1/profiles/main/hivemem/extra', 'POST'],
    ['/api/magnus/ardent/installations/node-1/profiles/main/model-credential/extra', 'POST'],
    ['/api/magnus/ardent/installations/node-1/model-credential', 'POST'],
    ['/api/magnus/ardent/dependencies', 'POST'],
    ['/api/magnus/ardent/dependencies/hivemem'],
    ['/api/magnus/ardent/agent-definitions/validate'],
    ['/api/magnus/ardent/agent-definitions/install'],
    ['/api/magnus/ardent/agent-definitions', 'POST'],
    ['/api/magnus/heartbeat/stream/stats', 'POST'],
    ['/api/magnus/heartbeat/stream/stats/extra'],
    ['/api/magnus/discovery/scan'],
    ['/api/magnus/hermes/summary', 'POST'],
    ['/api/magnus/hermes/summary/extra'],
    ['/api/magnus/orchestra/summary'],
    ['/api/magnus/terminal/ticket', 'POST'],
    ['/api/magnus/health/ready', 'POST'],
    ['/api/magnus/nodes/scan-users'],
    ['/api/magnus/nodes/SCAN-USERS'],
    ['/api/magnus/nodes/compare'],
    ['/api/magnus/nodes/tags'],
    ['/api/magnus/agents/upgrade/runs/latest'],
    ['/api/magnus/agents/identity', 'POST'],
    ['/api/magnus/agents/node-1~main/identity/extra'],
    ['/api/magnus/hive/events', 'POST'],
    ['/api/magnus/hive/events/extra'],
    ['/api/magnus/hive'],
    ['/api/magnus/ardent/installations/node-1/profiles/main/context-release'],
    ['/api/magnus/ardent/installations/node-1/profiles/main/context-releases'],
    ['/api/magnus/ardent/installations/node-1/profiles/main/context-release-history'],
    ['/api/magnus/ardent/installations/node-1/profiles/main/context-release/'],
    ['/api/magnus/ardent/installations/node-1/profiles/main/context-release/current'],
    ['/api/magnus/ardent/installations/node-1/profiles/main/context-release.json'],
    ['/api/magnus/ardent/installations/node-1/profiles/main/context-adoptions/release-1'],
    ['/api/magnus/nodes', 'DELETE'],
    ['/api/magnus/nodes', 'OPTIONS'],
    ['/api/magnus/nodes/node-1/unknown'],
    ['/api/magnus/nodes/'],
    ['/api/magnus'],
    ['/API/MAGNUS/nodes'],
    ['/api/magnus/Nodes'],
    ['/api/magnus//nodes'],
    ['/api/magnus/nodes//node-1'],
    ['/api/magnus/nodes/%2Fnode-1'],
    ['/api/magnus/nodes%2Fnode-1'],
    ['/api/magnus/nodes/scan%2Dusers'],
    ['/api/magnus/nodes/../heartbeat'],
    ['/api/magnus/nodes/./node-1'],
    ['/api/magnus/nodes/%2e%2e/heartbeat'],
    ['/api/magnus/nodes/node-1%00'],
    ['/api/magnus/nodes/node-1%0a'],
    ['/api/magnus/nodes/node%252F1'],
    ['/api/magnus/nodes/node%5c1'],
    ['/api/magnus/docs/openapi.json', 'POST'],
    ['/api/magnus/docs/openapi'],
    ['/api/magnus/docs/other.json'],
    ['/api/magnus/docs'],
    ['/api/magnus/internal/resource-enrollment/drain', 'POST'],
    ['/api/magnus/terminal/internal/resource-enrollment/drain', 'POST'],
    ['/api/magnus/terminal/../internal/resource-enrollment/drain', 'POST'],
    ['/api/magnus/terminal/%2e%2e/internal/resource-enrollment/drain', 'POST'],
    ['/api/magnus/terminal/..%2finternal', 'POST'],
    ['/api/magnus/terminal/health'],
    ['/api/magnus/health/internal'],
    ['/api/magnus/terminal/open'],
    ['/api/magnus/terminal/input'],
    ['/api/magnus/terminal/resize'],
    ['/api/magnus/terminal/renew'],
    ['/api/magnus/terminal/close'],
    ['/api/magnus/terminal/stream', 'POST'],
    ['/api/magnus/terminal/status', 'POST'],
    ['/api/magnus/terminal/open', 'PUT'],
    ['/api/magnus/terminal/open', 'DELETE'],
    ['/api/magnus/terminal/open', 'OPTIONS'],
    ['/api/magnus/terminal/open/extra', 'POST'],
    ['/api/magnus/terminal/open/', 'POST'],
    ['/api/magnus/terminal/OPEN', 'POST'],
    ['/api/magnus/terminal//open', 'POST'],
    ['/api/magnus/terminal/unknown', 'POST'],
    ['/api/magnus/terminal/'],
    ['/api/magnus/terminal'],
  ]) {
    const result = await request(input, magnusHeaders, method);
    assert.equal(result.status, 404, (method ?? 'GET') + ' ' + input + ' was not refused');
    assert.equal(result.body, refused, input + ' reached a backend');
  }
  // The API docs route is the one Magnus browser route outside /api/v1.
  const magnusDocs = JSON.parse((await request('/api/magnus/docs/openapi.json', magnusHeaders)).body);
  assert.equal(magnusDocs.path, '/api/docs/openapi.json');
  assert.equal(magnusDocs.method, 'GET');
  assert.equal(magnusDocs.headers['x-api-secret'], undefined, 'The docs route forwarded a machine secret');
  // The terminal goes to the gateway, not to Magnus, with its browser headers intact and
  // every credential a browser could use against the gateway's machine routes removed.
  const terminalHeaders = {
    ...magnusHeaders,
    'Sec-Fetch-Site': 'same-origin',
    'x-fleet-gateway-token': 'obviously-fake-gateway-token',
    'x-resource-drain-key': 'obviously-fake-drain-key',
  };
  for (const [verb, method, query, payload] of [
    ['open', 'POST', '', '{"nodeId":"node-1"}'],
    ['input', 'POST', '', '{"sessionId":"ts_fake","data":"x"}'],
    ['resize', 'POST', '', '{"sessionId":"ts_fake","cols":80,"rows":24}'],
    ['renew', 'POST', '', '{"sessionId":"ts_fake"}'],
    ['close', 'POST', '', '{"sessionId":"ts_fake"}'],
    ['status', 'GET', '?sessionId=ts_fake'],
  ]) {
    const result = await request('/api/magnus/terminal/' + verb + query, terminalHeaders, method, payload);
    assert.equal(result.status, 200, verb);
    const body = JSON.parse(result.body);
    assert.equal(body.gateway, true, verb + ' did not reach the gateway');
    assert.equal(body.path, '/terminal/' + verb + query);
    assert.equal(body.method, method);
    assert.equal(body.body, payload ?? '', verb + ' changed the request body');
    assert.equal(body.headers.origin, headers.Origin, verb + ' dropped Origin');
    assert.equal(body.headers['sec-fetch-site'], 'same-origin', verb + ' dropped Sec-Fetch-Site');
    assert.equal(body.headers.authorization, headers.Authorization);
    assert.equal(body.headers['content-type'], 'application/json');
    for (const name of ['x-api-secret', 'x-node-token', 'x-log-token', 'x-fleet-gateway-token', 'x-resource-drain-key', 'x-idempotency-key', 'cookie'])
      assert.equal(body.headers[name], undefined, verb + ' forwarded ' + name);
    assert.notEqual(body.headers['x-forwarded-for'], '192.0.2.1', 'Ingress trusted a browser forwarding header');
    assert(!body.headers['x-forwarded-for'].includes(','), 'X-Forwarded-For must hold exactly one address');
    assert.deepEqual((result.cookies || []).filter(Boolean), [], verb + ' let the gateway set a cookie');
  }
  // A same-origin browser GET has no Origin. A header the request did not have must stay
  // absent, because the gateway refuses an empty one and would refuse every stream.
  for (const [sent, origin, site] of [
    [{ 'Sec-Fetch-Site': 'same-origin' }, undefined, 'same-origin'],
    [{ Origin: headers.Origin }, headers.Origin, undefined],
    [{}, undefined, undefined],
    [{ Origin: 'https://attacker.example.com', 'Sec-Fetch-Site': 'cross-site' }, 'https://attacker.example.com', 'cross-site'],
  ]) {
    const body = JSON.parse((await request('/api/magnus/terminal/status?sessionId=ts_fake', { Authorization: headers.Authorization, ...sent })).body);
    assert.equal(body.headers.origin, origin, 'Origin was changed on the way to the gateway');
    assert.equal(body.headers['sec-fetch-site'], site, 'Sec-Fetch-Site was changed on the way to the gateway');
  }
  const terminalStream = await request('/api/magnus/terminal/stream?sessionId=ts_fake', { Authorization: headers.Authorization, 'Sec-Fetch-Site': 'same-origin', 'Accept-Encoding': 'gzip' });
  assert.equal(terminalStream.status, 200);
  assert.equal(terminalStream.body, 'first output last output', 'Terminal stream was compressed or altered');
  assert(terminalStream.streamMilliseconds > 150, 'Terminal stream was buffered until completion');
  for (const authorization of ['Basic b2JfdmlvdXNseQ==', 'Bearer two words', 'Bearer a,b'])
    assert.equal((await request('/api/magnus/terminal/open', { Authorization: authorization }, 'POST', '{}')).status, 401, 'Non-bearer Authorization reached the gateway');
  // The Magnus API itself keeps stripping a machine secret on the routes beside the terminal.
  const besideTerminal = JSON.parse((await request('/api/magnus/console/session', terminalHeaders)).body);
  assert.equal(besideTerminal.headers['x-api-secret'], undefined);
  assert.equal(besideTerminal.gateway, undefined, 'A Magnus route reached the gateway');
  // Ardent Project Studio keeps its own prefix, gets the bearer token and no cookie either way,
  // and streams its project events unbuffered.
  for (const method of ['GET', 'POST']) {
    const studio = await request('/api/ardentstudio/v1/projects?limit=1', { ...headers, 'X-Idempotency-Key': 'obviously-fake-key', 'Last-Event-ID': '7' }, method, method === 'POST' ? '{"synthetic":true}' : undefined);
    assert.equal(studio.status, 200, 'Studio ' + method);
    const body = JSON.parse(studio.body);
    assert.equal(body.path, '/api/ardentstudio/v1/projects?limit=1', 'Studio lost its prefix');
    assert.equal(body.method, method);
    assert.equal(body.headers.authorization, headers.Authorization);
    assert.equal(body.headers['x-idempotency-key'], 'obviously-fake-key');
    assert.equal(body.headers['last-event-id'], '7');
    assert.equal(body.headers.cookie, undefined, 'A product session cookie reached Studio');
    assert.deepEqual((studio.cookies || []).filter(Boolean), [], 'Studio set a cookie');
  }
  const studioStream = await request('/api/ardentstudio/v1/projects/project-1/stream', { Authorization: headers.Authorization, Accept: 'text/event-stream' });
  assert.equal(studioStream.status, 200);
  assert.match(studioStream.body, /first[\s\S]*last/);
  assert(studioStream.streamMilliseconds > 150, 'Studio event stream was buffered until completion');
  // Off by default: without a selected gateway the terminal routes do not exist at all.
  const withoutGatewayName = network + '-edge-no-gateway';
  containers.push(withoutGatewayName);
  const withoutGateway = { ...options, port: await startIngress(withoutGatewayName, env, join(temporary, 'state-no-gateway')) };
  await waitReady(withoutGateway);
  for (const [path, method] of [['/api/magnus/terminal/open', 'POST'], ['/api/magnus/terminal/stream?sessionId=ts_fake', 'GET'], ['/api/magnus/terminal/status?sessionId=ts_fake', 'GET'], ['/api/magnus/terminal/close', 'POST']]) {
    const result = await request(path, { Authorization: headers.Authorization }, method, method === 'POST' ? '{}' : undefined, withoutGateway);
    assert.equal(result.status, 404, path + ' exists without a selected gateway');
    assert.equal(result.body, refused);
  }
  assert.equal(JSON.parse((await request('/api/magnus/console/session', { Authorization: headers.Authorization }, 'GET', undefined, withoutGateway)).body).path, '/api/v1/console/session');
  // Without Studio its prefix is an unknown API, as before.
  const withoutStudio = await request('/api/ardentstudio/v1/projects', { Authorization: headers.Authorization }, 'GET', undefined, withoutGateway);
  assert.equal(withoutStudio.status, 404, 'Studio route exists without Studio');
  assert.equal(withoutStudio.body, refused);
  const magnusStream = await request('/api/magnus/events/stream', { ...magnusHeaders, Accept: 'text/event-stream' });
  assert.equal(magnusStream.status, 200);
  assert.match(magnusStream.body, /first[\s\S]*last/);
  assert(magnusStream.streamMilliseconds > 150, 'Magnus event stream was buffered until completion');
  // An external Magnus: another host whose certificate a public authority issued. Here a test
  // authority stands in for one, added to a copy of the ingress image's own system trust store.
  // The ingress verifies the external Magnus against that store and on its own name, never
  // against the suite authority, and every other product keeps the suite authority only.
  const external = join(temporary, 'external');
  mkdirSync(external, { mode: 0o700 });
  const openssl = (...args) => execFileSync('openssl', args, { stdio: 'ignore' });
  openssl('req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-keyout', join(external, 'public-ca.key'), '-out', join(external, 'public-ca.crt'), '-subj', '/CN=Synthetic public root',
    '-addext', 'basicConstraints=critical,CA:TRUE', '-addext', 'keyUsage=critical,keyCertSign,cRLSign', '-days', '1');
  writeFileSync(join(external, 'leaf.ext'), 'subjectAltName=DNS:magnus.example.com\nbasicConstraints=critical,CA:FALSE\nextendedKeyUsage=serverAuth\nkeyUsage=critical,digitalSignature,keyEncipherment\n', { mode: 0o600 });
  openssl('req', '-new', '-newkey', 'rsa:2048', '-nodes', '-keyout', join(external, 'console.key'), '-out', join(external, 'leaf.csr'), '-subj', '/CN=magnus.example.com');
  openssl('x509', '-req', '-in', join(external, 'leaf.csr'), '-CA', join(external, 'public-ca.crt'), '-CAkey', join(external, 'public-ca.key'), '-set_serial', '0x' + randomBytes(16).toString('hex'),
    '-days', '1', '-extfile', join(external, 'leaf.ext'), '-out', join(external, 'console.crt'));
  writeFileSync(join(external, 'backend.cjs'), readFileSync(join(temporary, 'backend.cjs')), { mode: 0o600 });
  const systemTrust = join(temporary, 'system-trust.pem');
  writeFileSync(systemTrust, docker('run', '--rm', '--entrypoint', 'cat', caddyImage, '/etc/ssl/certs/ca-certificates.crt') + '\n' + readFileSync(join(external, 'public-ca.crt')), { mode: 0o600 });
  const externalServer = network + '-external-magnus';
  containers.push(externalServer);
  docker('run', '-d', '--name', externalServer, '--network', network, '--network-alias', 'magnus.example.com', ...restrictions, '-v', `${external}:/config:ro`, nodeImage, 'node', '/config/backend.cjs');
  // As initialize-host.sh writes ingress.env for an external Magnus.
  const externalEnvironment = (endpoint, name) => [
    ...env.filter((_, index, all) => !/^MAGNUS_(ENDPOINT|TLS_NAME)=/.test(all[index]) && !/^MAGNUS_(ENDPOINT|TLS_NAME)=/.test(all[index + 1] ?? '')),
    '-e', 'MAGNUS_ENDPOINT=' + endpoint, '-e', 'MAGNUS_TLS_NAME=' + name, '-e', 'MAGNUS_TRUST_FILE=/etc/ssl/certs/ca-certificates.crt',
  ];
  const trustMount = [`${systemTrust}:/etc/ssl/certs/ca-certificates.crt:ro`];
  async function externalIngress(suffix, endpoint, name, extra = []) {
    const container = network + '-edge-' + suffix;
    containers.push(container);
    const target = { ...options, port: await startIngress(container, [...externalEnvironment(endpoint, name), ...extra], join(temporary, 'state-' + suffix), [], trustMount) };
    await waitReady(target);
    return target;
  }
  // Oathweave is pointed at the external host too: the public authority must not verify it.
  const viaExternal = await externalIngress('external', 'https://magnus.example.com:9443', 'magnus.example.com', ['-e', 'OATHWEAVE_ENDPOINT=https://magnus.example.com:9443', '-e', 'OATHWEAVE_TLS_NAME=magnus.example.com']);
  for (const [input, expected, method, payload] of [
    ['/api/magnus/health/ready', '/api/v1/health'],
    ['/api/magnus/console/session', '/api/v1/console/session'],
    ['/api/magnus/nodes/node-1', '/api/v1/nodes/node-1', 'PATCH', '{"synthetic":true}'],
    ['/api/magnus/ardent/agents', '/api/v1/ardent/agents', 'POST', '{"synthetic":true}'],
    ['/api/magnus/ardent/installations/node-1/profiles/main/tasks/task-1/artifacts', '/api/v1/ardent/installations/node-1/profiles/main/tasks/task-1/artifacts'],
    ['/api/magnus/docs/openapi.json', '/api/docs/openapi.json'],
  ]) {
    const result = await request(input, magnusHeaders, method, payload, viaExternal);
    assert.equal(result.status, 200, input + ' did not reach the external Magnus: ' + result.body.slice(0, 200));
    const body = JSON.parse(result.body);
    assert.equal(body.path, expected);
    assert.equal(body.method, method ?? 'GET');
    assert.equal(body.body, payload ?? '', input + ' changed the request body on the way to the external Magnus');
    assert.equal(body.headers.authorization, headers.Authorization, input + ' dropped the bearer token');
    // Its own name, as a proxy in front of it would route by, never the console's.
    assert.equal(body.headers.host, 'magnus.example.com:9443', input + ' reached the external Magnus under another host name');
    for (const name of ['x-api-secret', 'x-node-token', 'x-log-token', 'x-acting-subject', 'cookie', 'origin'])
      assert.equal(body.headers[name], undefined, input + ' forwarded ' + name + ' to the external Magnus');
    assert.notEqual(body.headers['x-forwarded-for'], '192.0.2.1', 'Ingress trusted a browser forwarding header for the external Magnus');
    assert.deepEqual((result.cookies || []).filter(Boolean), [], input + ' let the external Magnus set a cookie');
  }
  const externalStream = await request('/api/magnus/events/stream', { ...magnusHeaders, Accept: 'text/event-stream' }, 'GET', undefined, viaExternal);
  assert.equal(externalStream.status, 200);
  assert(externalStream.streamMilliseconds > 150, 'The external Magnus event stream was buffered until completion');
  for (const [path, method] of [['/api/magnus/heartbeat', 'POST'], ['/api/magnus/nodes/scan-users', 'GET'], ['/api/magnus/terminal/open', 'POST'], ['/api/magnus//nodes', 'GET']]) {
    const result = await request(path, magnusHeaders, method, method === 'POST' ? '{}' : undefined, viaExternal);
    assert.equal(result.status, 404, path + ' passed the allowlist to the external Magnus');
    assert.equal(result.body, refused);
  }
  assert.equal((await request('/api/magnus/console/session', { Authorization: 'Basic b2JfdmlvdXNseQ==' }, 'GET', undefined, viaExternal)).status, 401, 'Non-bearer Authorization reached the external Magnus');
  assert.equal((await request('/api/oathweave/users', headers, 'GET', undefined, viaExternal)).status, 503, 'A product inside the installation was verified with the public trust store');
  assert.equal(JSON.parse((await request('/api/hivemem/memories', headers, 'GET', undefined, viaExternal)).body).path, '/v1/memories', 'The suite authority stopped verifying the other products');
  // The suite authority does not verify an external Magnus, and neither does a certificate for another name.
  const suiteSigned = await externalIngress('external-suite-ca', 'https://backend:9443', 'localhost');
  assert.equal((await request('/api/magnus/console/session', { Authorization: headers.Authorization }, 'GET', undefined, suiteSigned)).status, 503, 'The suite authority verified an external Magnus');
  const wrongName = await externalIngress('external-wrong-name', 'https://magnus.example.com:9443', 'fleet.example.com');
  assert.equal((await request('/api/magnus/console/session', { Authorization: headers.Authorization }, 'GET', undefined, wrongName)).status, 503, 'An external Magnus certificate for another name was accepted');
  // Without MAGNUS_TRUST_FILE, as in every installation without an external Magnus, the public
  // authority does not verify Magnus either.
  const internalOnly = network + '-edge-internal-trust';
  containers.push(internalOnly);
  const internalTarget = { ...options, port: await startIngress(internalOnly, externalEnvironment('https://magnus.example.com:9443', 'magnus.example.com').filter((value, index, all) => value !== 'MAGNUS_TRUST_FILE=/etc/ssl/certs/ca-certificates.crt' && all[index + 1] !== 'MAGNUS_TRUST_FILE=/etc/ssl/certs/ca-certificates.crt'), join(temporary, 'state-internal-trust'), [], trustMount) };
  await waitReady(internalTarget);
  assert.equal((await request('/api/magnus/console/session', { Authorization: headers.Authorization }, 'GET', undefined, internalTarget)).status, 503, 'Magnus left the suite authority without MAGNUS_TRUST_FILE');
  // Optional: the whole of Magnus's own route inventory, when a checkout supplies it.
  if (process.env.HIVE_MAGNUS_ROUTE_INVENTORY) {
    const counts = { browser: 0, refused: 0 };
    let section = '';
    for (const line of readFileSync(process.env.HIVE_MAGNUS_ROUTE_INVENTORY, 'utf8').split('\n')) {
      if (line.startsWith('## ')) section = line.slice(3);
      if (section === 'Browser-facing' && line.startsWith('| GET | `/api/docs/openapi.json` |')) {
        assert.equal(JSON.parse((await request('/api/magnus/docs/openapi.json')).body).path, '/api/docs/openapi.json');
        counts.browser++;
      }
      const row = line.match(/^\| (GET|POST|PUT|PATCH|DELETE|ALL) \| `(\/api\/v1\/[^`]*)` \| ([^|]*?) \|/);
      if (!row || section === 'Explicit denies') continue;
      // The class column decides, wherever a row is listed: a machine row may sit beside the browser table.
      const allowed = section === 'Browser-facing' && row[3] === 'browser';
      const path = '/api/magnus' + row[2].slice('/api/v1'.length).replace(/:[A-Za-z]+/g, 'probe').replace(/\/\*$/, '/probe/deep');
      if (allowed) assert(!/\*/.test(path), 'Browser inventory row is not a concrete path: ' + row[2]);
      const concrete = path.replace(/\*/g, 'probe');
      const method = row[1] === 'ALL' ? 'GET' : row[1];
      const result = await request(concrete, { Authorization: headers.Authorization }, method);
      if (allowed) {
        assert.equal(result.status, 200, method + ' ' + concrete + ' was refused');
        if (!result.body.startsWith('data:')) assert.equal(JSON.parse(result.body).path, '/api/v1' + concrete.slice('/api/magnus'.length));
        counts.browser++;
      } else {
        assert.equal(result.status, 404, method + ' ' + concrete + ' (' + section + ') was allowed');
        counts.refused++;
      }
    }
    console.log('Magnus route inventory: ' + counts.browser + ' browser rows allowed, ' + counts.refused + ' other rows refused.');
  }
  await new Promise((resolve, reject) => {
    const req = https.get({
      ...options,
      path: '/api/chattermost/api/v4/websocket',
      headers: {
        ...headers,
        Connection: 'Upgrade',
        Upgrade: 'websocket',
        'Sec-WebSocket-Version': '13',
        'Sec-WebSocket-Key': 'dGhlIHNhbXBsZSBub25jZQ==',
      },
    });
    req.on('upgrade', (res, socket, head) => {
      assert.equal(res.statusCode, 101);
      assert.deepEqual(cookieKeys(res.headers['x-fixture-cookie']), chatCookies);
      const done = (buffer) => {
        try {
          assert.equal(buffer.subarray(0, 4).toString('hex'), '81026f6b');
          socket.destroy();
          resolve();
        } catch (error) {
          socket.destroy();
          reject(error);
        }
      };
      if (head.length) done(head);
      else socket.once('data', done);
      socket.on('error', reject);
    });
    req.on('response', () => reject(new Error('WebSocket upgrade was not proxied')));
    req.on('error', reject);
    req.on('timeout', () => req.destroy(new Error('timeout')));
  });
  // Hive Registry lookups: explicit GET routes only, no cookies either way, and a
  // bearer credential or nothing. Writes stop at the ingress, whatever they carry.
  for (const [input, expected] of [
    ['/api/registry/health/ready', '/health/ready'],
    ['/api/registry/v1/installation', '/v1/installation'],
    ['/api/registry/v1/inventory', '/v1/inventory'],
    ['/api/registry/v1/products', '/v1/products'],
    ['/api/registry/v1/products?installed=true', '/v1/products?installed=true'],
    ['/api/registry/v1/products/emberpath', '/v1/products/emberpath'],
    ['/api/registry/v1/products/hive-registry/connection', '/v1/products/hive-registry/connection'],
  ]) {
    const result = await request(input, headers);
    assert.equal(result.status, 200, input);
    const body = JSON.parse(result.body);
    assert.equal(body.path, expected, input);
    assert.equal(body.method, 'GET');
    assert.equal(body.cookie, undefined, input + ' forwarded a cookie to the registry');
    assert.equal(body.origin, undefined, input + ' forwarded a browser origin to the registry');
    assert.deepEqual((result.cookies || []).filter(Boolean), [], input + ' let the registry set a cookie');
    assert.equal(body.authorization, input.endsWith('/health/ready') ? undefined : headers.Authorization, input);
    const unsigned = JSON.parse((await request(input, { Cookie: headers.Cookie })).body);
    assert(!unsigned.authorization, input + ' invented a credential');
  }
  for (const method of ['POST', 'PUT', 'PATCH', 'DELETE', 'HEAD', 'OPTIONS'])
    for (const path of ['/api/registry/v1/sync', '/api/registry/v1/observations', '/api/registry/v1/inventory', '/api/registry/v1/products', '/api/registry/v1/products/emberpath', '/api/registry/health/ready', '/api/registry/anything']) {
      const result = await request(path, { Authorization: headers.Authorization, 'Content-Type': 'application/json' }, method, ['POST', 'PUT', 'PATCH'].includes(method) ? '{}' : undefined);
      assert.equal(result.status, 405, method + ' ' + path + ' reached past the ingress');
    }
  for (const path of ['/api/registry/v1/sync', '/api/registry/v1/observations', '/api/registry/v1/inventory/x', '/api/registry/v1/history', '/api/registry/v1/unknown', '/api/registry/v2/products', '/api/registry/v1/products/Bad', '/api/registry/v1/products/emberpath/other', '/api/registry/health/live', '/api/registry/', '/api/registry/v1/products/%2e%2e/sync', '/api/registry/v1//products', '/api/registry/v1/products%2femberpath'])
    assert.equal((await request(path, headers)).status, 404, path + ' passed the registry allowlist');
  for (const authorization of ['Basic b2J2aW91c2x5OmZha2U=', 'Bearer two words', 'Bearer ', 'Bearer a,b'])
    assert.equal((await request('/api/registry/v1/products', { Authorization: authorization })).status, 401, authorization);
  // The Magnus host agent port of a fresh installation: its own route allowlist, agent credentials
  // only, and no header a client sends can claim an identity or an address.
  const agents = { ...options, port: agentPort };
  const forged = {
    'Content-Type': 'application/json',
    'X-Node-Token': 'obviously-fake-node-token',
    'X-Log-Token': 'obviously-fake-log-token',
    'X-Hermes-Registry-Token': 'obviously-fake-registry-token',
    'X-Magnus-Node-Id': 'node-1',
    'X-Magnus-Key-Id': 'a'.repeat(64),
    'X-Magnus-Timestamp': '1700000000000',
    'X-Magnus-Nonce': 'obviously-fake-nonce-1',
    'X-Magnus-Signature': 'b'.repeat(86),
    Authorization: 'Bearer obviously-fake-operator-token',
    'X-Api-Secret': 'obviously-fake-system-secret',
    'X-Fleet-Gateway-Token': 'obviously-fake-gateway-token',
    'X-Resource-Drain-Key': 'obviously-fake-drain-key',
    Cookie: '__Host-oathweave_sso=obviously-fake; MMAUTHTOKEN=obviously-fake',
    'X-Forwarded-For': '203.0.113.9',
    'X-Real-Ip': '203.0.113.9',
    'X-Forwarded-User': 'admin',
    'X-Forwarded-Proto': 'http',
    'X-Hive-User': 'admin',
    'X-Hive-Roles': 'ADMIN',
    'X-Magnus-Work-Id': 'obviously-fake-work',
    Origin: 'https://evil.example.com',
  };
  const agentRoutes = [
    ['GET', '/'],
    ['POST', '/api/v1/heartbeat'],
    ['POST', '/api/v1/logs/ingest'],
    ['POST', '/api/v1/resource-leases/claim'],
    ['POST', '/api/v1/resource-leases/recovery-claim'],
    ['POST', '/api/v1/resource-leases/legacy-admission'],
    ['POST', '/api/v1/resource-leases/enrollment/node-status'],
    ['POST', '/api/v1/resource-leases/enrollment/scheduler-status'],
    ['POST', '/api/v1/resource-leases/enrollment/terminal-claim'],
    ['POST', '/api/v1/resource-leases/enrollment/terminal-receipt'],
    ['POST', '/api/v1/resource-leases/enrollment/work/work-1/node-receipt'],
    ['POST', '/api/v1/cron/managed-occurrences/admit'],
    ['POST', '/api/v1/cron/managed-occurrences/settle'],
    ['GET', '/api/v1/hermes-registry/manifest'],
    ['GET', '/api/v1/hermes-registry/profiles'],
    ['GET', '/api/v1/hermes-registry/policy'],
    ['GET', '/api/v1/hermes-registry/artifacts/skill/example/3'],
    ['POST', '/api/v1/hermes-registry/core/slot'],
    ['POST', '/api/v1/hermes-registry/core/receipts'],
    ['POST', '/api/v1/hermes-registry/tool-surface'],
    ['POST', '/api/v1/hermes-registry/policy/receipts'],
    ['POST', '/api/v1/hermes-registry/capture'],
    ['POST', '/api/v1/hermes-registry/receipts'],
    ['POST', '/api/v1/hermes-registry/inventory'],
    ['GET', '/api/v1/node-enrollment/server-key'],
    ['POST', '/api/v1/node-enrollment/enroll'],
    ['POST', '/api/v1/node-enrollment/rotate'],
  ];
  for (const [method, path] of agentRoutes) {
    const payload = method === 'POST' ? '{"synthetic":true}' : undefined;
    const result = await request(path, forged, method, payload, agents);
    assert.equal(result.status, 200, method + ' ' + path + ' did not reach Magnus on the agent port');
    const body = JSON.parse(result.body);
    assert.equal(body.path, path, path + ' was rewritten on the agent port');
    assert.equal(body.method, method);
    assert.equal(body.body, payload ?? '', path + ' changed the request body');
    assert.equal(body.headers['x-node-token'], 'obviously-fake-node-token');
    assert.equal(body.headers['x-log-token'], 'obviously-fake-log-token');
    assert.equal(body.headers['x-hermes-registry-token'], 'obviously-fake-registry-token');
    // A request signed with the node key (Magnus 2.10) keeps its five signature headers.
    assert.equal(body.headers['x-magnus-node-id'], 'node-1', path + ' dropped the node signature');
    assert.equal(body.headers['x-magnus-key-id'], 'a'.repeat(64));
    assert.equal(body.headers['x-magnus-timestamp'], '1700000000000');
    assert.equal(body.headers['x-magnus-nonce'], 'obviously-fake-nonce-1');
    assert.equal(body.headers['x-magnus-signature'], 'b'.repeat(86));
    for (const name of ['authorization', 'x-api-secret', 'x-fleet-gateway-token', 'x-resource-drain-key', 'cookie', 'x-real-ip', 'x-forwarded-user', 'x-hive-user', 'x-hive-roles', 'x-magnus-work-id', 'origin'])
      assert.equal(body.headers[name], undefined, path + ' forwarded ' + name + ' from an agent port client');
    assert.notEqual(body.headers['x-forwarded-for'], '203.0.113.9', 'The agent port trusted a client X-Forwarded-For');
    assert.match(body.headers['x-forwarded-for'] ?? '', /^[0-9a-f.:]+$/, 'The agent port did not record the client address');
    assert.notEqual(body.headers['x-forwarded-proto'], 'http', 'The agent port trusted a client X-Forwarded-Proto');
    assert.deepEqual((result.cookies || []).filter(Boolean), [], path + ' let Magnus set a cookie on the agent port');
  }
  for (const action of ['terminal-claim', 'terminal-receipt']) {
    const result = await request('/api/magnus/resource-leases/enrollment/' + action, forged, 'POST', '{}');
    assert.equal(result.status, 404, 'The browser listener exposed a machine terminal route');
  }
  // Operator, admin, browser and system routes, a wrong method on an agent route and any path that
  // could read differently upstream never reach Magnus on the agent port.
  for (const [method, path] of [
    ['GET', '/api/v1/nodes'],
    ['GET', '/api/v1/console/session'],
    ['POST', '/api/v1/commands/execute'],
    ['POST', '/api/v1/quick-command'],
    ['GET', '/api/v1/users'],
    ['POST', '/api/v1/auth/login'],
    ['POST', '/api/v1/terminal/ticket'],
    ['POST', '/api/v1/fleet-gateway/sessions'],
    ['GET', '/api/v1/resource-leases/admission/node-1'],
    ['POST', '/api/v1/resource-leases/admission/node-1/close'],
    ['POST', '/api/v1/resource-leases/enrollment/node-1/begin'],
    ['POST', '/api/v1/resource-leases/enrollment/dashboard/status'],
    ['POST', '/api/v1/resource-leases/transfer/authority-snapshot'],
    ['POST', '/api/v1/hermes-registry/clients'],
    ['POST', '/api/v1/hermes-registry/revisions'],
    ['GET', '/api/v1/hermes-registry/status'],
    // A person reviews captured skills in the console: a registry token gains none of it here.
    ['GET', '/api/v1/hermes-registry/held-captures'],
    ['GET', '/api/v1/hermes-registry/revisions/skill/example-skill/3'],
    ['POST', '/api/v1/hermes-registry/revisions/skill/example-skill/3/consent'],
    ['POST', '/api/v1/hermes-registry/revisions/skill/example-skill/3/reject'],
    ['POST', '/api/v1/cron/sync'],
    ['GET', '/api/v1/heartbeat'],
    ['GET', '/api/v1/resource-leases/enrollment/terminal-claim'],
    ['GET', '/api/v1/resource-leases/enrollment/terminal-receipt'],
    ['POST', '/api/v1/resource-leases/enrollment/terminal-claim/extra'],
    ['POST', '/api/v1/resource-leases/enrollment/terminal-receipt/extra'],
    ['DELETE', '/api/v1/heartbeat'],
    ['GET', '/api/docs/openapi.json'],
    ['GET', '/metrics'],
    ['GET', '/api/magnus/console/session'],
    ['GET', '/'.repeat(2) + 'api/v1/heartbeat'],
    ['POST', '/api/v1/heartbeat/../users'],
    ['POST', '/api/v1/%2e%2e/users'],
    ['POST', '/api/v1/heartbeat%2f..%2fusers'],
    ['POST', '/api/v1/resource-leases/enrollment/work/a/b/node-receipt'],
    // The automatic first binding checks the caller's address, which is the ingress here.
    ['POST', '/api/v1/node-enrollment/legacy-upgrade'],
    ['GET', '/api/v1/node-enrollment/enroll'],
    ['POST', '/api/v1/node-enrollment/server-key'],
    ['POST', '/api/v1/node-enrollment/other'],
    ['POST', '/api/v1/nodes/node-1/enrollment-token'],
    ['GET', '/api/v1/nodes/node-1/credentials'],
    ['GET', '/api/v1/nodes/node-1/software'],
    ['POST', '/api/v1/nodes/node-1/credentials/revoke'],
    ['GET', '/api/v1/node-credentials/summary'],
  ]) {
    const result = await request(path, forged, method, method === 'POST' ? '{}' : undefined, agents);
    assert.equal(result.status, 404, method + ' ' + path + ' passed the agent port allowlist: ' + result.body.slice(0, 200));
    assert.doesNotMatch(result.body, /"path"/, method + ' ' + path + ' reached Magnus from the agent port');
  }
  // The agent port takes a Hermes capture (at most 4.5 MB) and nothing much larger.
  const capture = (bytes) => request('/api/v1/hermes-registry/capture', { ...forged, 'Content-Length': String(bytes) }, 'POST', sized(bytes), agents);
  assert.equal((await capture(4500000)).status, 200, 'The agent port refused a full Hermes capture');
  assert.equal((await capture(8 * MiB + 1)).status, 413, 'The agent port accepted a body over its limit');
  // The console port keeps refusing agent credentials and agent routes.
  const consoleHeartbeat = await request('/api/magnus/heartbeat', { Authorization: headers.Authorization, 'X-Node-Token': 'obviously-fake-node-token', 'Content-Type': 'application/json' }, 'POST', '{}');
  assert.equal(consoleHeartbeat.status, 404, 'The console port served an agent route');
  const consoleSession = JSON.parse((await request('/api/magnus/console/session', { Authorization: headers.Authorization, 'X-Node-Token': 'obviously-fake-node-token' })).body);
  assert.equal(consoleSession.headers['x-node-token'], undefined, 'The console port forwarded x-node-token');
  // A release pinning Magnus 3.0.0 or later: the controller's ingress for it no longer relays the
  // shared node secret on the agent port; signatures, token enrollment and the server key still pass.
  writeFileSync(join(temporary, 'magnus-3-release.json'), JSON.stringify({ components: { magnus: { version: '3.0.0' } } }), { mode: 0o600 });
  const keysOnlyTemplate = execFileSync('bash', ['-c', 'source "$1/scripts/suite/controller.sh"; HIVE_ROOT=$1 HIVE_MANIFEST=$2; hive_ingress_template', 'ingress', root, join(temporary, 'magnus-3-release.json')], { encoding: 'utf8' });
  writeFileSync(join(temporary, 'Caddyfile-magnus-3'), Buffer.from(keysOnlyTemplate, 'base64'), { mode: 0o600 });
  const keysOnlyName = network + '-edge-node-keys';
  containers.push(keysOnlyName);
  await waitReady({ ...options, port: await startIngress(keysOnlyName, env, join(temporary, 'state-node-keys'), [4000], [], '/config/Caddyfile-magnus-3') });
  const keysOnly = { ...options, port: agentPort };
  for (const [method, path] of [['POST', '/api/v1/heartbeat'], ['POST', '/api/v1/resource-leases/enrollment/terminal-claim'], ['GET', '/api/v1/node-enrollment/server-key'], ['POST', '/api/v1/node-enrollment/enroll'], ['POST', '/api/v1/node-enrollment/rotate']]) {
    const result = await request(path, forged, method, method === 'POST' ? '{}' : undefined, keysOnly);
    assert.equal(result.status, 200, method + ' ' + path + ' did not reach Magnus on the Magnus 3 agent port');
    const body = JSON.parse(result.body);
    assert.equal(body.headers['x-node-token'], undefined, path + ' relayed x-node-token for Magnus 3');
    assert.equal(body.headers['x-magnus-signature'], 'b'.repeat(86), path + ' dropped the node signature for Magnus 3');
    assert.equal(body.headers['x-magnus-node-id'], 'node-1');
    assert.equal(body.headers['x-log-token'], 'obviously-fake-log-token');
  }
  assert.equal((await request('/api/v1/node-enrollment/legacy-upgrade', forged, 'POST', '{}', keysOnly)).status, 404, 'The Magnus 3 agent port routed the legacy upgrade');
  // A migrated installation (hive.sh migrate-native) adds the native console paths on this port.
  // Emberpath's native routes carry Emberpath's own session only, in both directions, and a
  // prefix that belongs to a product stays that product's while the product is not installed.
  const migratedDirectory = join(temporary, 'migrated');
  mkdirSync(migratedDirectory, { mode: 0o700 });
  const nativeRoutes = execFileSync('bash', ['-c', 'source <(sed -n "/^native_routes_caddy() {$/,/^}$/p" "$1/scripts/suite/migrate-native-host.sh"); native_routes_caddy', 'routes', root], { encoding: 'utf8' });
  writeFileSync(join(migratedDirectory, 'native-routes.caddy'), nativeRoutes, { mode: 0o600 });
  const migratedCaddyfile = readFileSync(join(root, 'deployment/Caddyfile'), 'utf8').replace('import /config/native-routes*.caddy', 'import /migrated/native-routes*.caddy');
  assert.match(migratedCaddyfile, /import \/migrated\/native-routes/);
  writeFileSync(join(migratedDirectory, 'Caddyfile'), migratedCaddyfile, { mode: 0o600 });
  const migratedName = network + '-edge-migrated';
  containers.push(migratedName);
  const migrated = { ...options, port: await startIngress(migratedName, env, join(temporary, 'state-migrated'), [], [`${migratedDirectory}:/migrated:ro`], '/migrated/Caddyfile') };
  await waitReady(migrated);
  for (const [input, expected, allowed] of [
    ['/api/providers?limit=1', '/api/providers?limit=1', ['hive_router_admin']],
    ['/health/ready', '/health/ready', ['hive_router_admin']],
    ['/api/emberpath/providers', '/api/providers', ['hive_router_admin']],
    ['/v1/memories', '/v1/memories', ['hivemem_dash']],
    ['/v1/models', '/v1/models', []],
    ['/api/oathweave/users', '/api/v1/users', ['__Host-oathweave_sso', 'iam_refresh']],
  ]) {
    const result = await request(input, headers, 'GET', undefined, migrated);
    assert.equal(result.status, 200, 'migrated ' + input);
    const body = JSON.parse(result.body);
    assert.equal(body.path, expected, 'migrated ' + input);
    assert.deepEqual(cookieKeys(body.cookie), [...allowed].sort(), 'migrated ' + input + ' forwarded another product session');
    assert.deepEqual((result.cookies || []).filter(Boolean).map(cookie => cookie.split('=')[0]).sort(), [...allowed].sort(), 'migrated ' + input + ' accepted another product Set-Cookie');
  }
  for (const path of ['/api/ardentstudio/v1/projects', '/api/embermend/v1/jobs', '/api/unknown-product/x']) {
    const result = await request(path, headers, 'GET', undefined, migrated);
    if (path.startsWith('/api/unknown-product/')) { assert.equal(JSON.parse(result.body).path, path, 'An unclaimed native path no longer reaches the native admin API'); continue; }
    assert.equal(result.status, 404, 'migrated ' + path + ' without its product was served: ' + result.body.slice(0, 200));
    assert.doesNotMatch(result.body, /"path"/, 'migrated ' + path + ' reached another product');
  }
  passed = true;
  console.log(
    'PASS: non-root static UI/Caddy, verified upstream TLS rejection, explicit mappings, product cookie isolation, native sessions, streaming, WebSocket transport, the Magnus route allowlist with machine credentials and acting subjects stripped, the optional Ardent Project Studio route with its prefix kept, no cookies and unbuffered streams, the exact fleet gateway browser routes with Origin and Sec-Fetch-Site intact, an external Magnus verified against the system trust store on its own name while every other product keeps the suite authority, and the Magnus host agent port with its own allowlist and no client-asserted identity, without the shared node secret for Magnus 3, a migrated console port that keeps product cookies and prefixes apart, ambiguous product paths refused under every prefix, caller Forwarded and X-Real-IP headers dropped, the fallback content policy on API answers, and a request body ceiling per route, and the captured-skill review routes for a bearer token only.',
  );
} catch (error) {
  for (const container of containers) {
    try {
      const logs = spawnSync('docker', ['logs', container], { encoding: 'utf8' });
      writeFileSync(join(temporary, container + '.log'), logs.stdout + logs.stderr, {
        mode: 0o600,
      });
    } catch {}
  }
  console.error('Disposable ingress evidence retained at ' + temporary);
  throw error;
} finally {
  for (const container of containers.reverse()) {
    try {
      docker('rm', '-f', container);
    } catch {}
  }
  try {
    docker('network', 'rm', network);
  } catch {}
  if (passed) rmSync(temporary, { recursive: true, force: true });
}
