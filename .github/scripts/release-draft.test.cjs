const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const crypto = require('node:crypto');
const { readArtifact, readMacArtifact, createDraft, draftBody } = require('./release-draft.cjs');
const { sourceFixture } = require('./release-test-fixture.cjs');

const hash = bytes => crypto.createHash('sha256').update(bytes).digest('hex');

function writeMacFixture(root, sha, overrides = {}) {
  fs.mkdirSync(root, { recursive: true });
  const dmg = 'mac dmg bytes';
  const dmgName = 'ShenView-0.1.0.1-macos-arm64.dmg';
  const manifest = {
    version: '0.1.0+1', releaseVersion: '0.1.0.1', shortVersion: '0.1.0', buildNumber: '1',
    platform: 'macos-arm64', architecture: 'arm64', minimumMacOS: '15.0',
    bundleIdentifier: 'app.shenview.desktop', distributionChannel: 'community-preview',
    firstOpen: 'FIRST-OPEN.txt', dmg: dmgName, sha256: hash(dmg), sourceCommit: sha,
    sourceDirty: false, signing: 'ad-hoc', notarized: false, gatekeeper: 'manual-approval',
    ...overrides,
  };
  fs.writeFileSync(path.join(root, 'release.json'), JSON.stringify(manifest));
  fs.writeFileSync(path.join(root, dmgName), dmg);
  fs.writeFileSync(path.join(root, 'SHA256SUMS.txt'), hash(dmg) + '  ' + dmgName + '\n');
  const checksumAsset = 'ShenView-' + manifest.releaseVersion + '-macos-arm64-SHA256SUMS.txt';
  fs.writeFileSync(path.join(root, 'FIRST-OPEN.txt'), 'Open Anyway\n仍要打开\n' + checksumAsset + '\n');
  for (const name of ['signing.txt', 'entitlements.plist', 'dmg-verify.txt']) {
    fs.writeFileSync(path.join(root, name), 'evidence\n');
  }
  return { manifest, dmgName };
}

test('release accepts only the clean merged Windows commit and ignores macOS manifests', () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'shenview-release-'));
  const manifest = {
    version: '0.1.0', windowsVersion: '0.1.0.7', sourceCommit: 'abc123', sourceDirty: false,
    installerType: 'portable', package: 'ShenView-0.1.0.7-windows-x64-portable.zip',
  };
  const write = () => fs.writeFileSync(path.join(root, 'release.json'), JSON.stringify(manifest));
  try {
    const zip = Buffer.from('portable package bytes');
    fs.writeFileSync(path.join(root, manifest.package), zip);
    fs.writeFileSync(path.join(root, 'SHA256SUMS.txt'), hash(zip) + '  ' + manifest.package + '\n');
    fs.mkdirSync(path.join(root, 'macos'));
    fs.writeFileSync(path.join(root, 'macos', 'release.json'), JSON.stringify({ platform: 'macos-arm64' }));
    write();
    assert.equal(readArtifact(root, 'abc123').tag, 'v0.1.0');
    assert.throws(() => readArtifact(root, 'another-commit'));
    manifest.sourceDirty = true; write();
    assert.throws(() => readArtifact(root, 'abc123'));
    manifest.sourceDirty = false; write();
    fs.appendFileSync(path.join(root, manifest.package), 'tampered');
    assert.throws(() => readArtifact(root, 'abc123'));
    manifest.package = '../outside.zip'; write();
    assert.throws(() => readArtifact(root, 'abc123'));
  } finally { fs.rmSync(root, { recursive: true }); }
});

test('macOS release accepts only a clean community preview with matching DMG and guide', () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'shenview-macos-release-'));
  const sha = 'c'.repeat(40);
  try {
    writeMacFixture(root, sha);
    assert.equal(readMacArtifact(root, sha).tag, 'v0.1.0');
    assert.throws(() => readMacArtifact(root, 'another-commit'), /clean community/);
    writeMacFixture(root, sha, { sourceDirty: true });
    assert.throws(() => readMacArtifact(root, sha), /clean community/);
    writeMacFixture(root, sha, { distributionChannel: 'signed' });
    assert.throws(() => readMacArtifact(root, sha), /clean community/);
    writeMacFixture(root, sha, { firstOpen: 'OTHER.txt' });
    assert.throws(() => readMacArtifact(root, sha), /clean community/);
    writeMacFixture(root, sha, { gatekeeper: 'accepted' });
    assert.throws(() => readMacArtifact(root, sha), /clean community/);
    writeMacFixture(root, sha, { sha256: '0'.repeat(64) });
    assert.throws(() => readMacArtifact(root, sha), /checksum/);
    writeMacFixture(root, sha);
    fs.unlinkSync(path.join(root, 'FIRST-OPEN.txt'));
    assert.throws(() => readMacArtifact(root, sha));
    writeMacFixture(root, sha);
    fs.writeFileSync(path.join(root, 'FIRST-OPEN.txt'), 'missing instructions\n');
    assert.throws(() => readMacArtifact(root, sha), /incomplete/);
  } finally { fs.rmSync(root, { recursive: true }); }
});

test('publisher uploads Windows and macOS assets together and refuses published releases', async () => {
  const previous = process.cwd();
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'shenview-publisher-'));
  fs.mkdirSync(path.join(root, 'release-artifact'));
  const directory = path.join(root, 'release-artifact');
  const sha = 'c'.repeat(40);
  const manifest = { version: '0.1.0', windowsVersion: '0.1.0.1', sourceCommit: sha,
    sourceDirty: false, installerType: 'portable', package: 'ShenView-0.1.0.1-windows-x64-portable.zip' };
  fs.writeFileSync(path.join(directory, 'release.json'), JSON.stringify(manifest));
  fs.writeFileSync(path.join(directory, manifest.package), 'zip');
  fs.writeFileSync(path.join(directory, 'SHA256SUMS.txt'), hash('zip') + '  ' + manifest.package);
  const mac = writeMacFixture(path.join(directory, 'macos'), sha);
  const source = sourceFixture(root, manifest);
  const context = { repo: { owner: 'xiamibuchi', repo: 'shen_view' }, payload: { pull_request: {
    merged: true, number: 8, merge_commit_sha: sha,
    head: { ref: 'release/0.1.0', repo: { full_name: 'xiamibuchi/shen_view' } },
    base: { ref: 'main', repo: { full_name: 'xiamibuchi/shen_view' } },
  } } };
  let existing = [];
  let appAssets = [];
  let sourceAvailable = true;
  let tagged = false;
  let comparison = { status: 'ahead', behind_by: 0 };
  let mainSha = sha;
  const writes = [];
  const deleted = [];
  const listReleases = () => {};
  const github = {
    paginate: async (fn, args) => fn === listReleases ? existing : args.release_id === 1 ? appAssets :
      source.delivery.assets.filter(asset => asset.location === 'remote').map(asset => ({
        name: asset.name, size: asset.bytes, state: 'uploaded', digest: 'sha256:' + asset.sha256,
      })),
    rest: { git: {
      getCommit: async () => ({ data: { sha } }),
      getRef: async args => {
        if (args.ref === 'heads/main') return { data: { object: { sha: mainSha } } };
        if (tagged) return { data: { object: { sha } } };
        throw Object.assign(new Error('not found'), { status: 404 });
      },
    }, repos: {
      listReleases, listReleaseAssets() {},
      getReleaseByTag: async args => {
        if (!sourceAvailable) throw Object.assign(new Error('source unavailable'), { status: 404 });
        return { data: { id: 2, draft: false, tag_name: args.tag } };
      },
      compareCommitsWithBasehead: async () => ({ data: comparison }),
      createRelease: async args => { writes.push(args); return { data: { id: 1, html_url: 'draft-url' } }; },
      uploadReleaseAsset: async args => { writes.push(args); },
      updateRelease: async args => { writes.push(args); },
      deleteReleaseAsset: async args => { deleted.push({ ...args, afterWrites: writes.length }); },
    } },
  };
  try {
    process.chdir(root);
    await createDraft({ github, context, core: { notice() {} } });
    assert.equal(writes[0].draft, true);
    assert.equal(writes[0].target_commitish, sha);
    assert.match(writes[0].name, /Windows & macOS/);
    assert.equal(writes.length, 15);
    assert.match(writes[0].body, /unsigned|Unsigned/);
    assert.match(writes[0].body, /macOS 15\+ Apple silicon/);
    assert.match(writes[0].body, /Open Anyway/);
    assert.match(writes[0].body, /仍要打开/);
    assert.match(writes[0].body, /Windows package: /);
    assert.match(writes[0].body, /macOS package: /);
    assert.ok(writes.some(write => write.name === 'SOURCES.json'));
    assert.ok(writes.some(write => write.name === mac.dmgName));
    assert.ok(writes.some(write => write.name === 'ShenView-0.1.0.1-macos-arm64-FIRST-OPEN.txt'));
    assert.ok(writes.some(write => write.name === 'ShenView-0.1.0.1-macos-arm64-SHA256SUMS.txt'));
    assert.ok(!writes.some(write => write.name === 'imagemagick-windows.zip'));
    assert.match(writes[0].body, /third-party-sources-v1/);
    assert.match(writes[0].body, /HDR is experimental/);
    existing = [{ tag_name: 'v0.1.0', draft: false, target_commitish: sha }];
    await assert.rejects(createDraft({ github, context, core: {} }));
    existing = [{ tag_name: 'v0.1.0', draft: true, target_commitish: 'other' }];
    await assert.rejects(createDraft({ github, context, core: {} }));
    assert.equal(writes.length, 15);
    const draftBodyWithNotes = draftBody(undefined, manifest, mac.manifest, source.delivery, { number: 29 }) +
      '\nMaintainer notes: keep me';
    existing = [{ id: 1, tag_name: 'v0.1.0', draft: true, target_commitish: 'a'.repeat(40), body: draftBodyWithNotes }];
    appAssets = [{ id: 20, name: 'SOURCES.md' }, { id: 21, name: 'imagemagick-windows.zip' },
      { id: 22, name: 'ShenView-0.1.0.1-source.zip' }, { id: 23, name: 'custom-notes.pdf' }];
    await createDraft({ github, context, core: { notice() {} } });
    assert.equal(writes.length, 29);
    assert.equal(writes.at(-1).target_commitish, sha);
    assert.equal(writes.at(-1).draft, true);
    assert.match(writes.at(-1).body, /Maintainer notes: keep me/);
    assert.deepEqual(deleted.map(asset => asset.asset_id), [20, 21, 22]);
    assert.ok(deleted.every(asset => asset.afterWrites === 28));
    comparison = { status: 'diverged', behind_by: 1 };
    await assert.rejects(createDraft({ github, context, core: {} }), /descendant/);
    comparison = { status: 'ahead', behind_by: 0 };
    mainSha = 'b'.repeat(40);
    await assert.rejects(createDraft({ github, context, core: {} }), /descendant/);
    mainSha = sha;
    tagged = true;
    await assert.rejects(createDraft({ github, context, core: {} }), /tagged/);
    tagged = false;
    sourceAvailable = false;
    await assert.rejects(createDraft({ github, context, core: {} }), /unavailable/);
    sourceAvailable = true;
    fs.rmSync(path.join(source.sourceDirectory, 'SOURCES.json'));
    await assert.rejects(createDraft({ github, context, core: {} }), /exactly one source/);
    assert.equal(writes.length, 29);
  } finally { process.chdir(previous); fs.rmSync(root, { recursive: true }); }
});

test('draft body refreshes both platforms, preserves notes and migrates legacy Windows text', () => {
  const manifest = {
    sourceCommit: 'c'.repeat(40), package: 'ShenView-0.1.0.1-windows-x64-portable.zip',
    version: '0.1.0', windowsVersion: '0.1.0.1',
  };
  const macManifest = { releaseVersion: '0.1.0.1', dmg: 'ShenView-0.1.0.1-macos-arm64.dmg' };
  const delivery = { source: { url: 'tree', archiveUrl: 'archive', instructionsUrl: 'instructions' }, assets: [] };
  const body = draftBody(undefined, manifest, macManifest, delivery, { number: 31 });
  assert.ok(body.includes('\nRelease PR: #31\n'));
  assert.match(body, /macOS 15\+ Apple silicon/);
  assert.match(body, /Open Anyway/);
  assert.match(body, /仍要打开/);
  assert.match(body, /ShenView-0.1.0.1-macos-arm64-FIRST-OPEN.txt/);
  assert.match(body, /ShenView-0.1.0.1-macos-arm64-SHA256SUMS.txt/);
  assert.match(body, /Windows package: ShenView-0.1.0.1-windows-x64-portable.zip/);
  assert.match(body, /macOS package: ShenView-0.1.0.1-macos-arm64.dmg/);
  const withNotes = body + '\nMaintainer notes';
  assert.equal(draftBody(withNotes, manifest, macManifest, delivery, { number: 31 }), withNotes);
  const legacy = 'Windows x64 portable preview (unsigned).\nSource delivery: old instructions\nMaintainer notes';
  const migrated = draftBody(legacy, manifest, macManifest, delivery, { number: 31 });
  assert.match(migrated, /macOS 15\+ Apple silicon/);
  assert.doesNotMatch(migrated, /Source delivery:/);
  const malformed = body.replace('<!-- shenview-source-links:end -->', '');
  assert.throws(() => draftBody(malformed, manifest, macManifest, delivery, {}), /Malformed/);
});
