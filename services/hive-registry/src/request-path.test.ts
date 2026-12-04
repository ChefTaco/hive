import assert from 'node:assert/strict';
import { test } from 'node:test';
import { requestPathAllowed } from './request-path.js';

test('the client forwards the paths the controller sends', () => {
  for (const path of [
    '/v1/installation',
    '/v1/products',
    '/v1/products?installed=true',
    '/v1/products?capability=events.v1',
    '/v1/products/emberpath/connection',
    '/v1/observations',
    // Exact version pins, encoded as the controller encodes them (jq @uri of ID@VERSION).
    '/v1/products?versions=pinned&pin=emberpath%402.13.2&pin=hive-registry%401.8.1&pin=postgres17%4017.12-4',
    '/v1/products?versions=pinned&pin=magnus%404.5.1%2Bbuild.7',
  ]) assert.equal(requestPathAllowed(path), true, path);
});

test('the client refuses paths that leave /v1/ or are not plain', () => {
  for (const path of [
    '/v1/../health/ready',
    '/v1/products/..',
    '/v1/products/a.b',
    '/v1/%2e%2e/admin',
    '//v1/products',
    '/v1//products',
    '/v2/products',
    'http://example.com/v1/products',
    '/v1/products?x=1#fragment',
    '/v1/products?x=a b',
    '/v1/products?x=a\nb',
    `/v1/products?${'a'.repeat(9000)}`,
  ]) assert.equal(requestPathAllowed(path), false, path);
});
