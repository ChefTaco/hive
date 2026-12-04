import { createHash, timingSafeEqual } from 'node:crypto';
import type { IncomingMessage, RequestListener, ServerResponse } from 'node:http';
import { z } from 'zod';
import type { InventoryAuthorizer } from './identity.js';
import { capabilityName, externalProduct, observationsRequest, productId, setupItemId, setupItemUpdate, syncRequest } from './schema.js';
import { findSecret } from './secrets.js';
import { Conflict, Missing, type RegistryStore } from './store.js';
import { historyView, inventoryView, privateConnection, privateInstallation, privateProduct, publicConnection, publicInstallation, publicProduct, publicProductVisible, serviceCapabilitiesOf, signedInInstallation } from './views.js';

export type AppOptions = {
  store: RegistryStore; installation: string; readToken: string; writeToken: string; readOnly: boolean; log?: (line: string) => void;
  /**
   * Oathweave sign-in for GET /v1/inventory and for the setup checklist on GET /v1/installation.
   * Without it, only the shared credentials read them.
   */
  inventoryAuthorizer?: InventoryAuthorizer;
};
type Access = 'public' | 'read' | 'write' | 'invalid';
type Reply = { status: number; body: unknown; headers?: Record<string, string> };

const maximumBody = 1024 * 1024;
const hash = (value: string): Buffer => createHash('sha256').update(value).digest();
const matches = (value: string, expected: string): boolean => timingSafeEqual(hash(value), hash(expected));
const failure = (status: number, code: string, message: string, headers?: Record<string, string>): Reply => ({ status, body: { error: { code, message } }, ...(headers ? { headers } : {}) });
const notFound = (): Reply => failure(404, 'not_found', 'No such registry resource');

class HttpFailure extends Error {
  constructor(readonly reply: Reply) {
    super(reply.status.toString());
  }
}

async function readBody(request: IncomingMessage): Promise<unknown> {
  const chunks: Buffer[] = [];
  let size = 0;
  for await (const chunk of request as AsyncIterable<Buffer>) {
    size += chunk.length;
    if (size > maximumBody) throw new HttpFailure(failure(413, 'too_large', 'Request body is too large'));
    chunks.push(chunk);
  }
  try {
    return JSON.parse(Buffer.concat(chunks).toString('utf8'));
  } catch {
    throw new HttpFailure(failure(400, 'invalid_json', 'Request body must be JSON'));
  }
}

function validated<T>(schema: z.ZodType<T>, value: unknown): T {
  const secret = findSecret(value);
  // The path identifies the field for the operator. The value itself is never returned.
  if (secret) throw new HttpFailure(failure(422, 'secret_rejected', `The registry never stores credentials; refused field ${secret.slice(0, 200)}`));
  const parsed = schema.safeParse(value);
  if (!parsed.success) throw new HttpFailure(failure(422, 'invalid_request', parsed.error.issues.slice(0, 5).map((issue) => `${issue.path.join('.') || '$'}: ${issue.message}`).join('; ').slice(0, 800)));
  return parsed.data;
}

export function createApp(options: AppOptions): RequestListener {
  const { store } = options;

  function access(request: IncomingMessage): Access {
    const header = request.headers.authorization;
    if (!header) return 'public';
    // The scheme is case-insensitive (RFC 9110 section 11.1); the credential is a single token.
    const token = /^bearer +([^ ,]+)$/i.exec(header)?.[1];
    if (!token) return 'invalid';
    // Compare both so a request takes the same time whichever credential it holds.
    const read = matches(token, options.readToken);
    const write = matches(token, options.writeToken);
    return write ? 'write' : read ? 'read' : 'invalid';
  }

  function read(route: string[], url: URL, level: 'public' | 'read' | 'write'): Reply {
    const privileged = level !== 'public';
    if (route.length === 1 && route[0] === 'installation') {
      const installation = store.installation();
      return { status: 200, body: privileged ? privateInstallation(installation, options.installation, store) : publicInstallation(installation, options.installation, store) };
    }
    if (route.length === 1 && route[0] === 'history') {
      if (!privileged) return failure(401, 'credential_required', 'History requires a registry read credential');
      const after = z.coerce.number().int().min(0).catch(0).parse(url.searchParams.get('after') ?? 0);
      const limit = z.coerce.number().int().min(1).max(1000).catch(200).parse(url.searchParams.get('limit') ?? 200);
      return { status: 200, body: { schema: 1, entries: store.history(after, limit).map(historyView) } };
    }
    if (route[0] !== 'products') return notFound();
    // ?capability=NAME keeps the products, or the connection entry, offering that service
    // capability, confirmed or not (an activating product still offers what its recorded version
    // offers; see views.ts). Service capabilities are private, so the filter needs a credential.
    const capability = url.searchParams.get('capability');
    if (capability !== null) {
      if (!privileged) return failure(401, 'credential_required', 'Service capabilities require a registry read credential');
      if (!capabilityName.safeParse(capability).success) return failure(422, 'invalid_request', 'capability: Expected a capability name');
    }
    const offers = (id: string): boolean => capability === null || serviceCapabilitiesOf(store.installedProduct(id), capability).length > 0;
    if (route.length === 1) {
      const installedFilter = url.searchParams.get('installed');
      const versionMode = url.searchParams.get('versions');
      const pins = new Map<string, Set<string>>();
      const pinned = versionMode === 'pinned';
      if (pinned) {
        if (!privileged) return failure(401, 'credential_required', 'Catalog pins require a registry read credential');
        const requested = url.searchParams.getAll('pin');
        if (requested.length > 200) return failure(422, 'invalid_request', 'At most 200 catalog pins can be requested');
        for (const pin of requested) {
          const match = /^([a-z][a-z0-9-]{0,47})@([0-9A-Za-z][0-9A-Za-z.+_-]{0,63})$/.exec(pin);
          if (!match) return failure(422, 'invalid_request', 'pin: Expected a product ID and version');
          const id = match[1]!;
          let versions = pins.get(id);
          if (!versions) { versions = new Set<string>(); pins.set(id, versions); }
          versions.add(match[2]!);
        }
      }
      const noPins = new Set<string>();
      const items = store.products().filter((row) => (privileged || publicProductVisible(row)) && offers(row.id)).map((row) => {
        const installed = store.installedProduct(row.id);
        return privileged ? privateProduct(row, installed, store, pinned ? pins.get(row.id) ?? noPins : undefined) : publicProduct(row, installed, store);
      }).filter((item) => (installedFilter === 'true' ? item.installed : installedFilter === 'false' ? !item.installed : true));
      return { status: 200, body: { schema: 1, products: items } };
    }
    const id = route[1];
    if (route.length > 3 || !id || !productId.safeParse(id).success) return notFound();
    const row = store.product(id);
    if (!row || (!privileged && !publicProductVisible(row))) return notFound();
    const installed = store.installedProduct(id);
    if (route.length === 2) return { status: 200, body: privileged ? privateProduct(row, installed, store) : publicProduct(row, installed, store) };
    if (route[2] !== 'connection') return notFound();
    if (capability !== null) {
      if (!offers(id)) return failure(404, 'capability_not_offered', 'This product does not offer that service capability');
      return { status: 200, body: privateConnection(row, installed, capability) };
    }
    return { status: 200, body: privileged ? privateConnection(row, installed) : publicConnection(row, installed) };
  }

  async function write(route: string[], method: string, request: IncomingMessage): Promise<Reply> {
    if (route.length === 1 && route[0] === 'observations' && method === 'PUT') {
      const body = validated(observationsRequest, await readBody(request));
      return { status: 200, body: { schema: 1, ...store.recordObservations(body.hosts, 'hive.sh') } };
    }
    if (route.length === 1 && route[0] === 'sync' && method === 'POST') {
      const result = store.sync(validated(syncRequest, await readBody(request)));
      return { status: 200, body: { schema: 1, ...result } };
    }
    if (route.length === 3 && route[0] === 'setup' && route[1] === 'items' && method === 'PUT' && setupItemId.safeParse(route[2]).success) {
      const update = validated(setupItemUpdate, await readBody(request));
      return { status: 200, body: { schema: 1, ...store.updateSetupItem(route[2]!, update.status, 'hive.sh setup') } };
    }
    const id = route[1];
    if (route.length === 2 && route[0] === 'products' && id && productId.safeParse(id).success) {
      if (method === 'PUT') return { status: 200, body: { schema: 1, ...store.putExternal(id, validated(externalProduct, await readBody(request)), 'hive.sh registry') } };
      if (method === 'DELETE') return { status: 200, body: { schema: 1, ...store.deleteExternal(id, 'hive.sh registry') } };
    }
    return notFound();
  }

  async function dispatch(request: IncomingMessage): Promise<Reply> {
    const method = request.method ?? 'GET';
    // A request target that is not a path, such as `//`, does not parse. It names no resource.
    const url = URL.parse(request.url ?? '/', 'http://registry.invalid');
    if (!url) return notFound();
    if (url.pathname === '/health/live') return method === 'GET' ? { status: 200, body: { status: 'live' } } : failure(405, 'method_not_allowed', 'Use GET', { Allow: 'GET' });
    if (url.pathname === '/health/ready') {
      if (method !== 'GET') return failure(405, 'method_not_allowed', 'Use GET', { Allow: 'GET' });
      store.ready();
      return { status: 200, body: { status: 'ready', readOnly: options.readOnly } };
    }
    if (!url.pathname.startsWith('/v1/')) return notFound();
    const route = url.pathname.slice(4).split('/');
    const level = access(request);
    // The inventory is the one view a person may read, with an Oathweave token for this audience
    // that carries registry:inventory. Any other route refuses such a token like any unknown one.
    if (route.length === 1 && route[0] === 'inventory' && method === 'GET') {
      if (level === 'read' || level === 'write') return { status: 200, body: inventoryView(store.installation(), options.installation, store) };
      if (level === 'public') return failure(401, 'credential_required', 'The inventory requires an administrator sign-in', { 'WWW-Authenticate': 'Bearer' });
      if (!options.inventoryAuthorizer) return failure(401, 'invalid_credential', 'Registry credential was not accepted');
      const verdict = await options.inventoryAuthorizer(request.headers.authorization ?? '');
      if (!verdict.ok) return failure(verdict.status, verdict.code, verdict.message, verdict.status === 401 ? { 'WWW-Authenticate': 'Bearer' } : undefined);
      return { status: 200, body: inventoryView(store.installation(), options.installation, store) };
    }
    // The installation summary is public, without its setup checklist. A signed-in administrator
    // (the same Oathweave token as for the inventory) reads the same summary with the checklist;
    // the shared credentials keep reading the private view, which carries it too.
    if (route.length === 1 && route[0] === 'installation' && method === 'GET' && level === 'invalid' && options.inventoryAuthorizer) {
      const verdict = await options.inventoryAuthorizer(request.headers.authorization ?? '');
      if (!verdict.ok) return failure(verdict.status, verdict.code, verdict.message, verdict.status === 401 ? { 'WWW-Authenticate': 'Bearer' } : undefined);
      return { status: 200, body: signedInInstallation(store.installation(), options.installation, store) };
    }
    if (level === 'invalid') return failure(401, 'invalid_credential', 'Registry credential was not accepted');
    if (method === 'GET') return read(route, url, level);
    if (method !== 'POST' && method !== 'PUT' && method !== 'DELETE') return failure(405, 'method_not_allowed', 'Method is not supported');
    if (level !== 'write') return failure(401, 'credential_required', 'Writes require the installer write credential');
    if (options.readOnly) return failure(503, 'read_only', 'This registry is a read-only rehearsal copy');
    return write(route, method, request);
  }

  return (request: IncomingMessage, response: ServerResponse): void => {
    void dispatch(request)
      .catch((error: unknown): Reply => {
        if (error instanceof HttpFailure) return error.reply;
        if (error instanceof Conflict) return failure(409, 'conflict', error.message);
        if (error instanceof Missing) return failure(404, 'not_found', error.message);
        options.log?.(JSON.stringify({ level: 'error', message: error instanceof Error ? error.message : 'unknown' }));
        return failure(500, 'internal', 'Registry request failed');
      })
      .then((reply) => {
        response.writeHead(reply.status, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff', ...reply.headers });
        response.end(request.method === 'HEAD' ? undefined : JSON.stringify(reply.body));
        // Paths and status only: query strings and headers are never logged.
        const path = (request.url ?? '').split('?')[0];
        // A successful health or readiness probe runs every few seconds; only its failures are logged.
        if (request.method === 'GET' && reply.status === 200 && (path === '/health/live' || path === '/health/ready')) return;
        options.log?.(JSON.stringify({ method: request.method, path, status: reply.status }));
      });
  };
}
