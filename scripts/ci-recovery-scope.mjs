// Chooses how much of the real recovery acceptance a CI run needs (docs/ci-recovery.md):
//   full     the installation-sized corpus (every push, tag, manual run and most pull requests)
//   focused  the small corpus, for pull requests that change nothing but prose
//   none     no recovery run, for suite release pull requests: new signed release files, the
//            upgrade matrix and prose only. The tag workflow runs the full corpus before it
//            publishes the release; the upgrade round trips run after publication, as before.
// Prose: Markdown at the root (README, CONTRIBUTING, UPGRADING, CHANGELOG, SECURITY,
// CODE_OF_CONDUCT), Markdown anywhere under docs/, and the deployment guides (deployment/*.md).
// None of these is a controller runtime file or read by the recovery corpus. A release pull request
// may also add (never change) releases/X.Y.Z files and add or change deployment/upgrade-matrix.json.
// Everything else, docs/acceptance JSON included, runs the full corpus and the whole CI.
const prose = [
  /^(README|CONTRIBUTING|UPGRADING|CHANGELOG|SECURITY|CODE_OF_CONDUCT)\.md$/,
  /^docs\/([A-Za-z0-9_.-]+\/)*[A-Za-z0-9_-][A-Za-z0-9_.-]*\.md$/,
  /^deployment\/[A-Za-z0-9_-][A-Za-z0-9_.-]*\.md$/,
];
// New signed release files: the manifest, its signature and inputs, and the signed reviewed
// extension list with its signature. Committed release files are immutable, so only additions count.
const releaseFile = /^releases\/(\d+\.\d+\.\d+)\.(json|json\.sig|inputs\.json|reviewed-extensions\.json|reviewed-extensions\.json\.sig)$/;
const releaseDocument = /^deployment\/upgrade-matrix\.json$/;
import { execFileSync } from 'node:child_process';
import { appendFileSync, readFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';

const result = (recovery, reason, releases = []) => ({ full: recovery === 'full', recovery, reason, releases });

export function recoveryScope(changes) {
  if (!changes.length) return result('full', 'empty-or-unknown-diff');
  const releases = new Set();
  let releaseOnly = false;
  for (const { status, oldMode, newMode, path } of changes) {
    if (!['A', 'M'].includes(status) || newMode !== '100644' || (status === 'M' && oldMode !== '100644')) return result('full', 'special-change');
    if (!/^[A-Za-z0-9_./-]+$/.test(path) || path.split('/').some((part) => part === '..' || !part)) return result('full', 'ambiguous-path');
    if (prose.some((pattern) => pattern.test(path))) continue;
    const release = releaseFile.exec(path);
    if (release && status === 'A') { releases.add(release[1]); releaseOnly = true; continue; }
    if (releaseDocument.test(path)) { releaseOnly = true; continue; }
    return result('full', 'installer-shared-or-unclassified-change');
  }
  // A release pull request adds at least one signed manifest; the matrix alone is not a release.
  const manifests = [...releases].filter((version) => changes.some(({ path, status }) => status === 'A' && path === `releases/${version}.json`));
  if (releaseOnly && !manifests.length) return result('full', 'release-files-without-a-new-manifest');
  if (releaseOnly) return result('none', 'release-only-pr', manifests.sort(compareVersions));
  return result('focused', 'prose-only-pr');
}

function compareVersions(a, b) {
  const x = a.split('.').map(Number), y = b.split('.').map(Number);
  return x[0] - y[0] || x[1] - y[1] || x[2] - y[2];
}

export function parseRawDiff(raw) {
  const fields = raw.split('\0');
  if (fields.pop() !== '') throw Error('Truncated raw diff');
  const changes = [];
  while (fields.length) {
    const header = fields.shift(), path = fields.shift();
    const match = /^:(\d{6}) (\d{6}) [a-f0-9]+ [a-f0-9]+ ([A-Z])$/.exec(header);
    if (!match || path === undefined) throw Error('Ambiguous raw diff');
    changes.push({ oldMode: match[1], newMode: match[2], status: match[3], path });
  }
  return changes;
}

export function classifyEvent(eventName, event, git = (...args) => execFileSync('git', args, { encoding: 'utf8' })) {
  if (eventName !== 'pull_request') return result('full', 'main-release-or-manual');
  const base = event.pull_request?.base?.sha, head = event.pull_request?.head?.sha;
  if (![base, head].every((value) => /^[a-f0-9]{40}$/.test(value ?? ''))) return result('full', 'missing-history');
  try {
    git('cat-file', '-e', base + '^{commit}'); git('cat-file', '-e', head + '^{commit}');
    // A divergent or rewritten base is uncertain; never narrow it to a convenient merge base.
    git('merge-base', '--is-ancestor', base, head);
    return recoveryScope(parseRawDiff(git('diff', '--raw', '--no-abbrev', '--no-renames', '-z', base, head, '--')));
  } catch { return result('full', 'unavailable-or-ambiguous-history'); }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  let scope;
  try { scope = classifyEvent(process.env.GITHUB_EVENT_NAME, JSON.parse(readFileSync(process.env.GITHUB_EVENT_PATH, 'utf8'))); }
  catch { scope = result('full', 'unreadable-event'); }
  console.log(JSON.stringify(scope));
  if (process.env.GITHUB_OUTPUT) {
    appendFileSync(process.env.GITHUB_OUTPUT, `full=${scope.full}\nrecovery=${scope.recovery}\nreason=${scope.reason}\nreleases=${scope.releases.join(' ')}\n`);
  }
}
