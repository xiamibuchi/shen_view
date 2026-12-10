const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const { readSourceDelivery, verifySourceLinks } = require('./source-delivery.cjs');

const platformStart = '<!-- shenview-platforms:start -->';
const platformEnd = '<!-- shenview-platforms:end -->';
const sourceStart = '<!-- shenview-source-links:start -->';
const sourceEnd = '<!-- shenview-source-links:end -->';

function macAssetName(manifest, name) {
  return 'ShenView-' + manifest.releaseVersion + '-macos-arm64-' + name;
}

function platformSection(manifest, macManifest, pr) {
  const firstOpen = macAssetName(macManifest, 'FIRST-OPEN.txt');
  const checksums = macAssetName(macManifest, 'SHA256SUMS.txt');
  return [platformStart,
    'Windows x64 portable preview (unsigned) and macOS Apple silicon community preview (ad-hoc, not notarized). / Windows x64 未签名便携预览版与 macOS Apple 芯片社区预览（ad-hoc 签名，未公证）。', '',
    'Source commit: ' + manifest.sourceCommit,
    'Release PR: #' + pr.number, '',
    'Windows package: ' + manifest.package,
    'macOS package: ' + macManifest.dmg, '',
    '### Windows x64', '',
    'Extract the entire ZIP before running ShenView.exe. Complex SVG requires WebView2 Runtime.',
    '完整解压后以普通权限运行。未签名程序可能出现 SmartScreen 提示；请勿关闭系统安全防护。', '',
    '### macOS 15+ Apple silicon (arm64)', '',
    'Open the DMG and drag ShenView.app to Applications. The app is ad-hoc signed and not notarized; Gatekeeper may block the first launch.',
    '打开 DMG 把 ShenView.app 拖入 Applications。应用为 ad-hoc 签名、未公证，首次打开可能被拦截。',
    'If blocked, open System Settings > Privacy & Security and click Open Anyway; on Chinese systems use “系统设置 → 隐私与安全性 → 仍要打开”.',
    '如果被拦截，在“系统设置 → 隐私与安全性”点“仍要打开”，完成系统认证后再次启动。',
    'Do not disable Gatekeeper globally or install unknown root certificates. / 不要全局关闭 Gatekeeper 或安装未知根证书。',
    'See the attached ' + firstOpen + ' for the full first-open and source-build instructions; the macOS checksum asset is ' + checksums + '.',
    '完整首次打开与源码构建说明见附件 ' + firstOpen + '；macOS 校验文件为 ' + checksums + '。', '',
    'HDR is experimental; physical highlights, cross-screen transitions and recovery remain unverified.',
    'HDR 为实验功能，实屏高光、跨屏与恢复尚未验收。Windows 不提供安装器或 MSIX；macOS 使用 DMG。', '',
    'Before publishing: verify both platform packages in clean environments, source links, notices and bilingual release notes.',
    '公开前仍须完成 Windows/macOS 最终包复验、附件与源码链接核对及中英文说明审阅。',
    'This draft does not certify that release acceptance is complete.',
    platformEnd].join('\n');
}

function sourceSection(delivery) {
  return [sourceStart, '### Sources / 源码与许可', '',
    '[ShenView source and helpers / 本版本源码](' + delivery.source.url + ')',
    '[Source ZIP / 源码下载](' + delivery.source.archiveUrl + ')',
    '[Licenses, rebuilding and replacement / 许可、重建与替换说明](' + delivery.source.instructionsUrl + ')',
    '', ...delivery.assets.filter(asset => asset.location === 'remote').map(asset => '- [' + asset.name + '](' + asset.url + ')'),
    '', 'SOURCES.json records exact source links, SHA256, sizes and matching binary hashes.',
    '源码在固定提交或依赖版本中集中保存；普通用户只需下载对应平台的 ZIP 或 DMG。',
    'macOS 的许可和首次打开说明在 DMG 的 Licenses/ 与 FIRST-OPEN.txt；Windows 源码索引见 SOURCES.json 附件。',
    'SOURCES-SHA256SUMS.txt verifies the source index and bundled notices snapshot.', sourceEnd].join('\n');
}

function draftBody(previous, manifest, macManifest, delivery, pr) {
  const platforms = platformSection(manifest, macManifest, pr);
  const links = sourceSection(delivery);
  let body;
  if (previous && previous.includes(platformStart) && previous.includes(platformEnd)) {
    const from = previous.indexOf(platformStart);
    const to = previous.indexOf(platformEnd);
    body = previous.slice(0, from) + platforms + previous.slice(to + platformEnd.length);
  } else {
    body = platforms;
  }
  const from = body.indexOf(sourceStart);
  const to = body.indexOf(sourceEnd);
  if ((from < 0) !== (to < 0) || (from >= 0 && to < from)) throw new Error('Malformed source-links section');
  return from < 0 ? body.trimEnd() + '\n\n' + links : body.slice(0, from) + links + body.slice(to + sourceEnd.length);
}

function readArtifact(root, expectedSha) {
  const entries = fs.readdirSync(root, { recursive: true });
  const manifests = entries
    .filter(name => path.basename(name) === 'release.json')
    .map(name => ({
      name,
      manifest: JSON.parse(fs.readFileSync(path.join(root, name), 'utf8')),
    }))
    .filter(entry => entry.manifest.installerType === 'portable');
  if (manifests.length !== 1) throw new Error('Expected exactly one portable release manifest');
  const directory = path.dirname(path.join(root, manifests[0].name));
  const manifest = manifests[0].manifest;
  if (manifest.sourceCommit !== expectedSha || manifest.sourceDirty !== false ||
      manifest.installerType !== 'portable') {
    throw new Error('Artifact is not a clean build of the merged commit');
  }
  if (!/^[0-9]+\.[0-9]+\.[0-9]+$/.test(manifest.version) ||
      !new RegExp('^' + manifest.version.replaceAll('.', '\\.') + '\\.[0-9]+$').test(manifest.windowsVersion) ||
      manifest.package !== 'ShenView-' + manifest.windowsVersion + '-windows-x64-portable.zip') {
    throw new Error('Unexpected release version or package name');
  }
  const packagePath = path.join(directory, manifest.package);
  const hash = crypto.createHash('sha256').update(fs.readFileSync(packagePath)).digest('hex');
  const checksum = fs.readFileSync(path.join(directory, 'SHA256SUMS.txt'), 'utf8').trim();
  if (checksum !== hash + '  ' + manifest.package) throw new Error('Package checksum mismatch');
  return { manifest, directory, tag: 'v' + manifest.version };
}

function readMacArtifact(root, expectedSha) {
  const entries = fs.readdirSync(root, { recursive: true });
  const manifests = entries.filter(name => path.basename(name) === 'release.json');
  if (manifests.length !== 1) throw new Error('Expected exactly one macOS release manifest');
  const directory = path.dirname(path.join(root, manifests[0]));
  const manifest = JSON.parse(fs.readFileSync(path.join(directory, 'release.json'), 'utf8'));
  if (manifest.sourceCommit !== expectedSha || manifest.sourceDirty !== false ||
      manifest.platform !== 'macos-arm64' || manifest.architecture !== 'arm64' ||
      manifest.minimumMacOS !== '15.0' || manifest.bundleIdentifier !== 'app.shenview.desktop' ||
      manifest.distributionChannel !== 'community-preview' ||
      manifest.firstOpen !== 'FIRST-OPEN.txt' || manifest.signing !== 'ad-hoc' ||
      manifest.notarized !== false || manifest.gatekeeper !== 'manual-approval') {
    throw new Error('macOS artifact is not a clean community preview of the merged commit');
  }
  if (!/^[0-9]+\.[0-9]+\.[0-9]+$/.test(manifest.shortVersion) ||
      manifest.version !== manifest.shortVersion + '+' + manifest.buildNumber ||
      manifest.releaseVersion !== manifest.shortVersion + '.' + manifest.buildNumber ||
      manifest.dmg !== 'ShenView-' + manifest.releaseVersion + '-macos-arm64.dmg') {
    throw new Error('Unexpected macOS release version or package name');
  }
  if (path.basename(manifest.dmg) !== manifest.dmg || manifest.dmg.includes('\\')) {
    throw new Error('Unsafe macOS package name');
  }
  const dmgPath = path.join(directory, manifest.dmg);
  const hash = crypto.createHash('sha256').update(fs.readFileSync(dmgPath)).digest('hex');
  if (manifest.sha256 !== hash) throw new Error('macOS DMG checksum mismatch');
  const checksum = fs.readFileSync(path.join(directory, 'SHA256SUMS.txt'), 'utf8').trim();
  if (checksum !== hash + '  ' + manifest.dmg) throw new Error('macOS checksum manifest mismatch');
  const firstOpen = fs.readFileSync(path.join(directory, 'FIRST-OPEN.txt'), 'utf8');
  const checksumAsset = macAssetName(manifest, 'SHA256SUMS.txt');
  if (!firstOpen.includes('Open Anyway') || !firstOpen.includes('仍要打开') ||
      !firstOpen.includes(checksumAsset)) {
    throw new Error('macOS first-open guide is incomplete');
  }
  for (const name of ['signing.txt', 'entitlements.plist', 'dmg-verify.txt']) {
    if (!fs.statSync(path.join(directory, name)).isFile()) {
      throw new Error('Missing macOS release evidence: ' + name);
    }
  }
  return { manifest, directory, tag: 'v' + manifest.shortVersion };
}

function macUploads(mac) {
  return [
    { name: mac.manifest.dmg, file: path.join(mac.directory, mac.manifest.dmg) },
    { name: macAssetName(mac.manifest, 'FIRST-OPEN.txt'), file: path.join(mac.directory, 'FIRST-OPEN.txt') },
    { name: macAssetName(mac.manifest, 'SHA256SUMS.txt'), file: path.join(mac.directory, 'SHA256SUMS.txt') },
    { name: macAssetName(mac.manifest, 'release.json'), file: path.join(mac.directory, 'release.json') },
    { name: macAssetName(mac.manifest, 'signing.txt'), file: path.join(mac.directory, 'signing.txt') },
    { name: macAssetName(mac.manifest, 'entitlements.plist'), file: path.join(mac.directory, 'entitlements.plist') },
    { name: macAssetName(mac.manifest, 'dmg-verify.txt'), file: path.join(mac.directory, 'dmg-verify.txt') },
  ];
}

async function createDraft({ github, context, core }) {
  const pr = context.payload.pull_request;
  const mergedSha = pr.merge_commit_sha;
  if (!pr.merged || pr.base.ref !== 'main' || pr.head.repo.full_name !== pr.base.repo.full_name) {
    throw new Error('Only merged release PRs from this repository can create drafts');
  }
  const windows = readArtifact('release-artifact', mergedSha);
  const mac = readMacArtifact('release-artifact/macos', mergedSha);
  const { uploads: sourceAssets, delivery } = readSourceDelivery('release-artifact', windows.manifest);
  await verifySourceLinks(github, delivery);
  if (mac.manifest.shortVersion !== windows.manifest.version ||
      mac.manifest.releaseVersion !== windows.manifest.windowsVersion ||
      mac.manifest.sourceCommit !== windows.manifest.sourceCommit ||
      mac.tag !== windows.tag) {
    throw new Error('Windows and macOS artifacts do not match');
  }
  if (pr.head.ref !== 'release/' + windows.manifest.version) throw new Error('Release branch and artifact version differ');
  const repo = context.repo;
  const releases = await github.paginate(github.rest.repos.listReleases, { ...repo, per_page: 100 });
  let release = releases.find(item => item.tag_name === windows.tag);
  if (release && !release.draft) throw new Error('Refusing to change a published release');
  let tagged = false;
  try {
    const ref = await github.rest.git.getRef({ ...repo, ref: 'tags/' + windows.tag });
    tagged = true;
    if (!release || ref.data.object.sha !== mergedSha) {
      throw new Error('Refusing to reuse an existing release tag');
    }
  } catch (error) {
    if (error.status !== 404) throw error;
  }
  if (release && release.target_commitish !== mergedSha) {
    if (tagged || !/^[a-f0-9]{40}$/.test(release.target_commitish)) throw new Error('Refusing to advance a tagged or unpinned draft');
    const main = (await github.rest.git.getRef({ ...repo, ref: 'heads/main' })).data;
    const comparison = (await github.rest.repos.compareCommitsWithBasehead({ ...repo, basehead: release.target_commitish + '...' + mergedSha })).data;
    if (main.object.sha !== mergedSha || comparison.status !== 'ahead' || comparison.behind_by !== 0) {
      throw new Error('Draft may only advance to a descendant on current main');
    }
  }
  const body = draftBody(release?.body, windows.manifest, mac.manifest, delivery, pr);
  if (!release) {
    release = (await github.rest.repos.createRelease({
      ...repo, tag_name: windows.tag, target_commitish: mergedSha,
      name: windows.tag + ' — Windows & macOS 社区预览', draft: true, prerelease: true, body,
    })).data;
  }
  const assets = await github.paginate(github.rest.repos.listReleaseAssets, { ...repo, release_id: release.id, per_page: 100 });
  const uploads = [
    { name: windows.manifest.package, file: path.join(windows.directory, windows.manifest.package) },
    { name: 'SHA256SUMS.txt', file: path.join(windows.directory, 'SHA256SUMS.txt') },
    { name: 'release.json', file: path.join(windows.directory, 'release.json') },
    ...sourceAssets,
    ...macUploads(mac),
  ];
  for (const { name, file } of uploads) {
    const old = assets.find(asset => asset.name === name);
    if (old) await github.rest.repos.deleteReleaseAsset({ ...repo, asset_id: old.id });
    await github.rest.repos.uploadReleaseAsset({
      ...repo, release_id: release.id, name,
      data: fs.readFileSync(file),
    });
  }
  const obsolete = new Set(delivery.assets.filter(asset => asset.location === 'remote').map(asset => asset.name)
    .concat(['ShenView-' + windows.manifest.windowsVersion + '-source.zip', 'SOURCES.md']));
  for (const asset of assets.filter(asset => obsolete.has(asset.name))) {
    await github.rest.repos.deleteReleaseAsset({ ...repo, asset_id: asset.id });
  }
  await github.rest.repos.updateRelease({
    ...repo, release_id: release.id, name: windows.tag + ' — Windows & macOS 社区预览',
    target_commitish: mergedSha, body, draft: true, prerelease: true,
  });
  core.notice('Draft ready: ' + release.html_url);
}

module.exports = { readArtifact, readMacArtifact, createDraft, draftBody, macAssetName };
