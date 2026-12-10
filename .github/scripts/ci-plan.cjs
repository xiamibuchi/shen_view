const fs = require('node:fs');
const { execFileSync } = require('node:child_process');

function planChecks(files) {
  const plan = {
    quick_required: false, common_required: false, windows_required: false, macos_required: false,
    commit_compat_required: false,
  };
  for (const file of files.length ? files : ['']) {
    if (file === 'README.md' || /^docs\/(?:[^/]+\/)*[^/]+\.md$/.test(file)) continue;
    if (/^(?:\.githooks\/|tool\/check\/commit_message|\.github\/workflows\/)/.test(file) ||
        file === '.gitattributes') plan.commit_compat_required = true;
    if (file.startsWith('apps/viewer/integration_test/macos_') ||
        file.startsWith('apps/viewer/macos/') ||
        /^native\/[^/]+\/macos\.[^/]+$/.test(file) ||
        /^tool\/build\/(?:build_(?:ffmpeg|hdr_codecs)_macos\.sh|bundle_macos_codecs\.(?:sh|py)|macos_native_cache\.py)$/.test(file) ||
        /^tool\/(?:ci\/package_macos\.sh|release\/(?:package_macos\.sh|compare_macos_trees\.py)|check\/macos_[^/]+\.(?:sh|swift|py))$/.test(file) ||
        file.startsWith('packaging/macos/') ||
        file.startsWith('packaging/channels/homebrew/')) {
      plan.macos_required = true;
    } else if (file.startsWith('apps/viewer/integration_test/windows_') ||
        file.startsWith('apps/viewer/windows/') ||
        /^tool\/(?:build|release|check)\/[^/]*windows[^/]*\.ps1$/.test(file) ||
        file === 'tool/ci/windows.ps1') {
      plan.windows_required = true;
    } else {
      // Shared and unclassified inputs retain the complete job set.
      plan.quick_required = plan.common_required = plan.windows_required = plan.macos_required = true;
    }
  }
  if (plan.commit_compat_required) plan.windows_required = plan.macos_required = true;
  return plan;
}

if (require.main === module) {
  const event = JSON.parse(fs.readFileSync(process.env.GITHUB_EVENT_PATH, 'utf8'));
  // Include both names of a rename so moving source into docs cannot skip checks.
  const files = execFileSync('git', ['diff', '--name-only', '--no-renames', '-z',
    event.pull_request.base.sha, event.pull_request.head.sha], { encoding: 'utf8' })
    .split('\0').filter(Boolean);
  const plan = planChecks(files);
  fs.appendFileSync(process.env.GITHUB_OUTPUT,
    Object.entries(plan).map(([name, value]) => `${name}=${value}\n`).join(''));
  console.log(JSON.stringify({ files, ...plan }, null, 2));
}

module.exports = { planChecks };
