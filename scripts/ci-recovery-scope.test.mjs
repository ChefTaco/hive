import assert from 'node:assert/strict';
import { test } from 'node:test';
import { classifyEvent, parseRawDiff, recoveryScope } from './ci-recovery-scope.mjs';
const change = (path, extra = {}) => ({ path, status: 'M', oldMode: '100644', newMode: '100644', ...extra });

test('only prose-only PR changes select the small corpus', () => {
  assert.equal(recoveryScope([change('CONTRIBUTING.md'), change('README.md')]).full, false);
  for (const path of ['UPGRADING.md', 'CHANGELOG.md', 'SECURITY.md', 'docs/RELEASING.md', 'docs/runbooks/restore.md', 'deployment/QUICKSTART.md', 'deployment/BACKUPS.md']) {
    assert.equal(recoveryScope([change(path)]).full, false, path);
    assert.equal(recoveryScope([change('README.md'), change(path, { status: 'A' })]).full, false, path);
  }
  for (const path of ['hive.sh', 'scripts/suite/snapshot-data.mjs', 'deployment/Caddyfile', 'deployment/images.json', 'deployment/datastores/README.md', 'deployment/.md', 'docs/acceptance/3.14.0.json', 'docs/.hidden.md', 'docs/RELEASING.md.sh', 'examples/README.md', 'releases/2.4.0.json', '.github/workflows/hive-ci.yml', 'package.json', 'services/hive-registry/src/app.ts', 'services/hive-registry/README.md', 'LICENSE', 'unknown/file', 'docs/../README.md']) {
    assert.equal(recoveryScope([change(path)]).full, true, path);
    assert.equal(recoveryScope([change('README.md'), change(path)]).full, true, path);
  }
  assert.equal(recoveryScope([]).full, true);
  for (const extra of [{ status: 'D' }, { status: 'R' }, { newMode: '120000' }, { oldMode: '100755' }]) assert.equal(recoveryScope([change('README.md', extra)]).full, true);
  assert.equal(recoveryScope([change('README.md')]).recovery, 'focused');
});

test('release pull requests that add signed release files, the matrix and prose skip recovery', () => {
  const added = (path) => change(path, { status: 'A' });
  const release = ['releases/3.21.0.json', 'releases/3.21.0.json.sig', 'releases/3.21.0.inputs.json'].map(added);
  const docs = [change('CHANGELOG.md'), change('UPGRADING.md'), change('README.md'), change('deployment/README.md'), change('deployment/QUICKSTART.md'), change('docs/RELEASING.md'), change('deployment/upgrade-matrix.json')];
  assert.deepEqual(recoveryScope([...release, ...docs]), { full: false, recovery: 'none', reason: 'release-only-pr', releases: ['3.21.0'] });
  const list = ['releases/3.21.0.reviewed-extensions.json', 'releases/3.21.0.reviewed-extensions.json.sig'].map(added);
  assert.equal(recoveryScope([...release, ...list]).recovery, 'none');
  // Two releases in one pull request are both checked, oldest first.
  assert.deepEqual(recoveryScope([...release, added('releases/3.20.10.json'), added('releases/3.20.10.json.sig')]).releases, ['3.20.10', '3.21.0']);
  // A changed (not added) release file, any other file, or release files without a new manifest run everything.
  for (const extra of [change('releases/3.20.2.json'), change('releases/3.20.2.inputs.json'), added('releases/latest.json'), added('releases/3.21.json'),
    added('scripts/suite/controller.sh'), change('hive.sh'), change('deployment/images.json'), change('scripts/release/build-suite-manifest.mjs'),
    change('.github/workflows/hive-ci.yml'), change('package.json'), added('docs/acceptance/3.21.0.json'), change('releases/3.21.0.json', { status: 'D' })]) {
    assert.equal(recoveryScope([...release, extra]).recovery, 'full', extra.path);
  }
  for (const partial of [[change('deployment/upgrade-matrix.json')], [added('releases/3.21.0.json.sig')], [added('releases/3.21.0.reviewed-extensions.json'), change('CHANGELOG.md')]]) {
    assert.equal(recoveryScope(partial).recovery, 'full', partial[0].path);
  }
});

test('raw parsing preserves special modes and refuses malformed or renamed records', () => {
  const raw = ':100644 100644 aaaa bbbb M\0README.md\0';
  assert.deepEqual(parseRawDiff(raw), [change('README.md')]);
  for (const input of [raw.slice(0, -1), ':100644 100644 a b R100\0a\0b\0', ':100644 100644 a b M\0']) assert.throws(() => parseRawDiff(input));
});

test('main, releases, manual events and uncertain history always use full recovery', () => {
  const event = { pull_request: { base: { sha: 'a'.repeat(40) }, head: { sha: 'b'.repeat(40) } } };
  for (const name of ['push', 'workflow_dispatch', 'workflow_call', undefined]) assert.equal(classifyEvent(name, event).full, true);
  assert.equal(classifyEvent('pull_request', {}).full, true);
  assert.equal(classifyEvent('pull_request', event, () => { throw Error('No history'); }).full, true);
  assert.equal(classifyEvent('pull_request', event, (...args) => args[0] === 'diff' ? ':100644 100644 a b M\0README.md\0' : '').full, false);
  assert.equal(classifyEvent('pull_request', event, (...args) => args[0] === 'diff' ? 'truncated' : '').full, true);
  assert.equal(classifyEvent('push', event).recovery, 'full');
  assert.equal(classifyEvent('pull_request', event, (...args) => args[0] === 'diff' ? ':000000 100644 0 b A\0releases/3.21.0.json\0' : '').recovery, 'none');
});
