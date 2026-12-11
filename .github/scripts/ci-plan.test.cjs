const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const { planChecks } = require('./ci-plan.cjs');
const { validateGate } = require('./pr-gate.cjs');

const plan = (quick, windows, macos, compat = false, common = quick) => ({
  quick_required: quick, common_required: common, windows_required: windows, macos_required: macos,
  commit_compat_required: compat,
});

test('documentation, native platforms and shared inputs select independent checks', () => {
  const cases = [
    [['README.md', 'docs/guide/open.md'], plan(false, false, false)],
    [['apps/viewer/macos/Runner/AppDelegate.swift'], plan(false, false, true)],
    [['apps/viewer/integration_test/macos_menu_acceptance_test.dart'], plan(false, false, true)],
    [['tool/build/build_ffmpeg_macos.sh'], plan(false, false, true)],
    [['tool/release/package_macos.sh'], plan(false, false, true)],
    [['tool/release/compare_macos_trees.py'], plan(false, false, true)],
    [['tool/check/macos_dmg_smoke.sh'], plan(false, false, true)],
    [['packaging/macos/community-preview/FIRST-OPEN.txt'], plan(false, false, true)],
    [['packaging/channels/homebrew/shenview.rb.in'], plan(false, false, true)],
    [['native/svg_codec/macos.entitlements'], plan(false, false, true)],
    [['apps/viewer/windows/runner/main.cpp'], plan(false, true, false)],
    [['apps/viewer/integration_test/windows_instance_test.dart'], plan(false, true, false)],
    [['tool/check/windows_config_smoke.ps1'], plan(false, true, false)],
    [['apps/viewer/macos/Runner/Info.plist', 'apps/viewer/windows/CMakeLists.txt'], plan(false, true, true)],
    [['docs/guide/open.md', 'apps/viewer/macos/Runner/Info.plist'], plan(false, false, true)],
  ];
  for (const [files, expected] of cases) assert.deepEqual(planChecks(files), expected, files.join(','));
  for (const files of [[], ['docs/sample.ps1'], ['docs/guide/x.dart'], ['LICENSE'],
    ['apps/viewer/pubspec.yaml'], ['apps/viewer/lib/main.dart'], ['apps/viewer/test/native_test.dart'],
    ['native/hdr_codecs/gainmap_main.cpp'], ['third_party/ffmpeg/source.lock.json'],
    ['tool/paths.sh'], ['unknown/new.input'], ['apps/viewer/testdata/note.md']]) {
    assert.deepEqual(planChecks(files), plan(true, true, true), JSON.stringify(files));
  }
});

test('validator, hook and workflow changes retain cross-platform compatibility tests', () => {
  for (const file of ['.githooks/commit-msg', 'tool/check/commit_message.sh',
    'tool/check/commit_message_test.sh', '.gitattributes', '.github/workflows/pr-checks.yml']) {
    assert.deepEqual(planChecks([file]), plan(true, true, true, true));
  }
});

test('CLI includes deleted and renamed paths and all changes since PR base', t => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'shenview-ci-plan-'));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const git = (...args) => execFileSync('git', args, { cwd: root, encoding: 'utf8' }).trim();
  git('init', '-q');
  git('config', 'user.name', 'CI Test');
  git('config', 'user.email', 'ci-test@example.invalid');
  git('config', 'commit.gpgsign', 'false');
  git('config', 'core.hooksPath', path.join(root, 'no-hooks'));
  fs.mkdirSync(path.join(root, 'apps/viewer/lib'), { recursive: true });
  fs.writeFileSync(path.join(root, 'apps/viewer/lib/old.dart'), 'original source\n');
  git('add', '.');
  git('commit', '-qm', 'test: base');
  const base = git('rev-parse', 'HEAD');
  fs.mkdirSync(path.join(root, 'docs'), { recursive: true });
  git('mv', 'apps/viewer/lib/old.dart', 'docs/moved.md');
  git('commit', '-qm', 'test: move source into docs');
  fs.mkdirSync(path.join(root, 'apps/viewer/macos'), { recursive: true });
  fs.writeFileSync(path.join(root, 'apps/viewer/macos/Info.plist'), 'native input\n');
  git('add', '.');
  git('commit', '-qm', 'test: macOS change after shared deletion');
  const event = path.join(root, 'event.json');
  const output = path.join(root, 'output.txt');
  fs.writeFileSync(event, JSON.stringify({ pull_request: { base: { sha: base }, head: { sha: git('rev-parse', 'HEAD') } } }));
  const result = JSON.parse(execFileSync(process.execPath, [path.join(__dirname, 'ci-plan.cjs')], {
    cwd: root, encoding: 'utf8', env: { ...process.env, GITHUB_EVENT_PATH: event, GITHUB_OUTPUT: output },
  }));
  assert.ok(result.files.includes('apps/viewer/lib/old.dart'));
  assert.ok(result.files.includes('docs/moved.md'));
  assert.equal(result.quick_required, true);
  assert.equal(result.windows_required, true);
  assert.equal(result.macos_required, true);
  assert.match(fs.readFileSync(output, 'utf8'), /quick_required=true\n/);
});

function needs(flags) {
  const result = { plan: { result: 'success', outputs: Object.fromEntries(
    Object.entries(flags).map(([key, value]) => [key, String(value)]),
  ) } };
  for (const name of ['quick', 'common', 'windows', 'macos']) {
    result[name] = { result: flags[`${name}_required`] ? 'success' : 'skipped' };
  }
  return result;
}

test('gate requires exactly the planned jobs and rejects all other outcomes', () => {
  for (const quick of [false, true]) for (const common of [false, true]) for (const windows of [false, true]) for (const macos of [false, true]) {
    const expected = needs(plan(quick, windows, macos, false, common));
    validateGate(expected);
    for (const name of ['quick', 'common', 'windows', 'macos']) {
      for (const result of ['success', 'failure', 'cancelled', 'skipped', undefined]) {
        if (result === expected[name].result) continue;
        assert.throws(() => validateGate({ ...expected, [name]: { result } }), `${name}:${result}`);
      }
      const missing = { ...expected };
      delete missing[name];
      assert.throws(() => validateGate(missing));
    }
    for (const key of Object.keys(expected.plan.outputs)) {
      for (const value of [undefined, '', 'yes', true]) {
        const invalid = { ...expected, plan: { ...expected.plan, outputs: { ...expected.plan.outputs, [key]: value } } };
        assert.throws(() => validateGate(invalid));
      }
    }
    for (const result of ['failure', 'cancelled', 'skipped', undefined]) {
      assert.throws(() => validateGate({ ...expected, plan: { ...expected.plan, result } }));
    }
  }
  validateGate(needs(plan(true, true, true, true)));
  assert.throws(() => validateGate(needs(plan(true, true, false, true))));
  assert.throws(() => validateGate({}));
});
