#!/usr/bin/env node
// Guards upgrades: an upgraded contract must keep every existing storage variable exactly where it was; new variables may only be added at the END.
//   node scripts/storage-layout.js save    records the current layout of the three upgradeable contracts in layouts/ (do this right after a deployment or upgrade)
//   node scripts/storage-layout.js check   compares the code you are about to deploy with that record and fails if anything moved
const { execFileSync } = require('child_process');
const fs = require('fs'), path = require('path');
const CONTRACTS = [['LendingPool', 'src/LendingPool.sol'], ['CollateralManager', 'src/CollateralManager.sol'], ['PriceOracle', 'src/PriceOracle.sol']];
const dir = path.join(__dirname, '..', 'layouts');
const norm = (t) => String(t).replace(/\)\d+/g, ')'); // type names carry compiler ids that change between builds; ignore them
const simplify = (layout) => layout.storage.map((v) => ({ label: v.label, slot: String(v.slot), offset: v.offset, type: norm(v.type) }));

function current(name, file) {
  const out = execFileSync('forge', ['inspect', `${file}:${name}`, 'storage-layout', '--json'], { encoding: 'utf8', cwd: path.join(__dirname, '..') });
  return simplify(JSON.parse(out));
}

// Returns a list of problems (empty = safe). Exported for testing.
function compare(name, oldL, newL) {
  const problems = [];
  oldL.forEach((o, i) => {
    const n = newL[i];
    if (!n) problems.push(`${name}: variable "${o.label}" was removed`);
    else if (n.label !== o.label || n.slot !== o.slot || n.offset !== o.offset || n.type !== o.type)
      problems.push(`${name}: slot ${o.slot} was "${o.label}" (${o.type}) and is now "${n.label}" (${n.type}). Existing variables must not be changed, moved or removed.`);
  });
  return problems;
}
module.exports = { compare, norm, simplify };

if (require.main === module) {
  const mode = process.argv[2];
  if (!['save', 'check'].includes(mode)) { console.error('Usage: node scripts/storage-layout.js save|check'); process.exit(2); }
  if (mode === 'save') fs.mkdirSync(dir, { recursive: true });
  let bad = [];
  for (const [name, file] of CONTRACTS) {
    const now = current(name, file), recorded = path.join(dir, `${name}.json`);
    if (mode === 'save') { fs.writeFileSync(recorded, JSON.stringify(now, null, 2) + '\n'); console.log(`saved ${name} (${now.length} variables)`); continue; }
    if (!fs.existsSync(recorded)) { console.error(`No saved layout for ${name}. Run "npm run layout:save" after the first deployment.`); process.exit(2); }
    const problems = compare(name, JSON.parse(fs.readFileSync(recorded, 'utf8')), now);
    bad = bad.concat(problems);
    console.log(problems.length ? `FAIL ${name}` : `ok   ${name} (${now.length} variables, ${now.length - JSON.parse(fs.readFileSync(recorded, 'utf8')).length} new)`);
  }
  if (bad.length) { console.error('\n' + bad.join('\n') + '\n\nDo not deploy this upgrade: it would corrupt the data already stored in the proxy.'); process.exit(1); }
}
