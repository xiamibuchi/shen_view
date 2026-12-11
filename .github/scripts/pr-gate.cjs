function validateGate(needs) {
  if (needs.plan?.result !== 'success') throw new Error('plan must succeed');
  const outputs = needs.plan.outputs ?? {};
  for (const name of ['quick_required', 'common_required', 'windows_required', 'macos_required',
    'commit_compat_required']) {
    if (!['true', 'false'].includes(outputs[name])) throw new Error(`Missing CI plan: ${name}`);
  }
  if (outputs.commit_compat_required === 'true' &&
      (outputs.windows_required !== 'true' || outputs.macos_required !== 'true')) {
    throw new Error('Commit compatibility requires both platforms');
  }
  for (const name of ['quick', 'common', 'windows', 'macos']) {
    const expected = outputs[`${name}_required`] === 'true' ? 'success' : 'skipped';
    if (needs[name]?.result !== expected) throw new Error(`${name} result must be ${expected}`);
  }
}

if (require.main === module) validateGate(JSON.parse(process.env.CI_NEEDS));
module.exports = { validateGate };
