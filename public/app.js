const { ethers } = window;
const $ = (s) => document.querySelector(s);
const E18 = 10n ** 18n;
// Demo parameters, read once from the contracts (they are constants there).
let P = { r0: 400, feeBps: 400, capBps: 9000, ltvBps: 6000, liqBps: 7500, closeBps: 5000, bonusBps: 500, insBonusBps: 300, lenderBps: 7500, reserveBps: 2000, insBps: 500, t1: 4000, t2: 8000, r1: 1200, r2: 2400, rMax: 4800, warnBps: 7000 };
const POS = {}; // open loans seen on chain, for the liquidation panel
let isAdmin = false, ACCOUNTS = [];
let NET = { chainName: 'Base Sepolia', chainId: 84532, rpcUrl: 'https://sepolia.base.org', explorer: 'https://sepolia.basescan.org' };
const COL = ['crdb', 'nmb'];
const META = { ctsh: { sym: 'cTSH', name: 'Receipt token', color: '#7a6bd6' }, ntzs: { sym: 'nTZS', name: 'Mock Tanzanian shilling', color: '#c9a227' },
  crdb: { sym: 'tCRDB', name: 'Mock CRDB share', color: '#1f9d57' }, nmb: { sym: 'tNMB', name: 'Mock NMB share', color: '#d4552b' } };
const ABI = {
  erc20: ['function balanceOf(address) view returns (uint256)', 'function approve(address,uint256) returns (bool)', 'function allowance(address,address) view returns (uint256)'],
  pool: ['function UTIL_TIER1_BPS() view returns (uint256)', 'function UTIL_TIER2_BPS() view returns (uint256)', 'function RATE_BASE_BPS() view returns (uint256)', 'function RATE_TIER1_BPS() view returns (uint256)', 'function RATE_TIER2_BPS() view returns (uint256)', 'function RATE_AT_CAP_BPS() view returns (uint256)',
    'function MIN_LIQUIDATION_BPS() view returns (uint256)', 'function LIQUIDATION_INSURANCE_BPS() view returns (uint256)', 'function LENDER_INTEREST_BPS() view returns (uint256)', 'function RESERVE_INTEREST_BPS() view returns (uint256)', 'function INSURANCE_INTEREST_BPS() view returns (uint256)', 'function upfrontFeesCollected() view returns (uint256)', 'function cumulativeRate() view returns (uint256)', 'function lastRateUpdate() view returns (uint256)', 'function reserveBalance() view returns (uint256)', 'function insuranceBalance() view returns (uint256)', 'function insuranceLossesCovered() view returns (uint256)', 'function protocolRevenue() view returns (uint256)', 'function LIQUIDATION_BONUS_BPS() view returns (uint256)', 'function borrowRateBps() view returns (uint256)', 'function liquidate(address,address,uint256)',
    'function DEMO_BORROW_FEE_BPS() view returns (uint256)', 'function MAX_UTILIZATION_BPS() view returns (uint256)',
    'function supply(uint256)', 'function withdraw(uint256)', 'function depositCollateral(address,uint256)', 'function withdrawCollateral(address,uint256)',
    'function borrow(uint256)', 'function emergencyPaused() view returns (bool)', 'function setEmergencyPause(bool)', 'function repay(uint256)', 'function repayAll()',
    'function totalPoolAssets() view returns (uint256)', 'function utilizationBps() view returns (uint256)', 'function exchangeRate() view returns (uint256)',
    'function availableCash() view returns (uint256)', 'function totalBorrowedPrincipal() view returns (uint256)',
    'function suppliedBalanceOf(address) view returns (uint256)', 'function earnedInterestOf(address) view returns (uint256)',
    'function getLoanInfo(address) view returns (uint256,uint256,uint256)',
    'function loans(address) view returns (uint256 principalOutstanding, uint256 accruedInterestOutstanding, uint256 rateSnapshot)',
    'event Supplied(address indexed lender, uint256 ntzsAmount, uint256 ctshMinted)', 'event Withdrawn(address indexed lender, uint256 ntzsAmount, uint256 ctshBurned)',
    'event Borrowed(address indexed borrower, uint256 amount, uint256 fee, uint256 rateBps)', 'event Repaid(address indexed borrower, uint256 interestPaid, uint256 principalPaid)',
    'event Liquidated(address indexed borrower, address indexed liquidator, address asset, uint256 debtRepaid, uint256 collateralSeized, uint256 collateralToInsurance)', 'event BadDebtWrittenOff(address indexed borrower, uint256 principalWrittenOff, uint256 interestForgiven, uint256 coveredByInsurance)'],
  cm: ['function LOAN_TO_VALUE_BPS() view returns (uint256)', 'function LIQUIDATION_THRESHOLD_BPS() view returns (uint256)', 'function collateralBalances(address,address) view returns (uint256)', 'function insuranceCollateral(address) view returns (uint256)',
    'event CollateralDeposited(address indexed borrower, address indexed asset, uint256 amount)', 'event CollateralWithdrawn(address indexed borrower, address indexed asset, uint256 amount)'],
  oracle: ['function priceInNtzs(address) view returns (uint256)', 'function owner() view returns (address)', 'function setPrice(address,uint256)', 'function MAX_PRICE_CHANGE_BPS() view returns (uint256)', 'function frozen(address) view returns (bool)', 'function FREEZE_CHANGE_BPS() view returns (uint256)', 'event PriceUpdated(address indexed asset, uint256 newPriceInNtzs)', 'function resume(address)'],
};
let cfg, provider, signer, me, C = {}, A = {}, D = null, cur = null;
let guest = true, walletProvider = null; // guest: nobody connected yet, the page only reads public pool data
const num = (v) => Number(ethers.formatUnits(v, 18));
const fmt = (v, d = 2) => v.toLocaleString('en-US', { maximumFractionDigits: d });
const big = (s) => { s = String(s || '0'); if (/e/i.test(s)) s = Number(s).toFixed(18); const [i, f = ''] = s.split('.'); return ethers.parseUnits((i || '0') + '.' + (f.slice(0, 18) || '0'), 18); };
const minBig = (a, b) => (a < b ? a : b);

function toast(m, isError) { const t = $('#toast'); t.textContent = m; t.style.borderColor = isError ? 'var(--bad)' : 'var(--line)'; t.style.display = 'block'; clearTimeout(toast.t); toast.t = setTimeout(() => (t.style.display = 'none'), 4000); }
async function act(fn) {
  try { toast('Sending…'); const tx = await fn(); if (tx && tx.wait) await tx.wait(); toast('Confirmed'); }
  catch (e) { toast(friendly(e), true); }
  await refresh();
}
function friendly(e) {
  const m = e.reason || e.shortMessage || e.message || String(e);
  if (/coalesce/i.test(m)) { // ethers wraps an RPC error it cannot read: show the real reason from inside it
    const inner = (e.error && (e.error.message || (e.error.data && e.error.data.message))) || (e.info && e.info.error && e.info.error.message) || '';
    console.error('RPC error detail', e);
    return 'Network error' + (inner ? ': ' + inner : ': the RPC did not answer. Try again, or switch the RPC URL in your wallet') ;
  }
  if (e.code === 'ACTION_REJECTED' || /user rejected|user denied/i.test(m)) return 'Transaction cancelled in your wallet';
  if (/FAUCET_COOLDOWN/.test(m)) return 'You can claim test tokens once every 24 hours';
  if (/PRICE_CHANGE_TOO_LARGE/.test(m)) return `One price update can move a price by at most ${P.maxMove / 100}%. Make the change in smaller steps`;
  if (/PRICE_FROZEN/.test(m)) return 'A large price move froze this collateral. Borrowing, collateral withdrawal and liquidation resume when the admin reviews the price';
  if (/ZERO_PRICE/.test(m)) return 'A price must be above zero';
  if (/PAUSED/.test(m) && !/BORROWING_PAUSED/.test(m)) return 'The admin has paused new supply, deposits and borrowing. Repaying, withdrawing and liquidations still work';
  if (/insufficient funds/i.test(m)) return `Not enough ${NET.chainName} ETH for gas. Get free test ETH from a faucet first`;
  return m;
}

async function ensureChain() {
  const hex = '0x' + NET.chainId.toString(16);
  try { await window.ethereum.request({ method: 'wallet_switchEthereumChain', params: [{ chainId: hex }] }); }
  catch (e) {
    if (e.code !== 4902 && !/unrecognized chain/i.test(e.message || '')) throw e;
    await window.ethereum.request({ method: 'wallet_addEthereumChain', params: [{ chainId: hex, chainName: NET.chainName, rpcUrls: [NET.rpcUrl], nativeCurrency: { name: 'Ether', symbol: 'ETH', decimals: 18 }, blockExplorerUrls: NET.explorer ? [NET.explorer] : [] }] });
  }
}
// Builds the contract handles for whoever is looking: a read-only RPC connection for a guest, or the wallet's signer once connected.
async function bootstrap(runner, addr) {
  A = cfg.deployments; me = addr;
  C = { pool: new ethers.Contract(A.pool, ABI.pool, runner), cm: new ethers.Contract(A.collateralManager, ABI.cm, runner),
    oracle: new ethers.Contract(A.oracle, ABI.oracle, runner), tok: (k) => new ethers.Contract(A[k], ABI.erc20, runner) };
  const v = (await Promise.all([C.pool.DEMO_BORROW_FEE_BPS(), C.pool.MAX_UTILIZATION_BPS(), C.cm.LOAN_TO_VALUE_BPS(), C.cm.LIQUIDATION_THRESHOLD_BPS(), C.pool.MIN_LIQUIDATION_BPS(), C.pool.LIQUIDATION_BONUS_BPS(),
    C.oracle.MAX_PRICE_CHANGE_BPS(), C.pool.UTIL_TIER1_BPS(), C.pool.UTIL_TIER2_BPS(), C.pool.RATE_TIER1_BPS(), C.pool.RATE_TIER2_BPS(), C.pool.RATE_AT_CAP_BPS(), C.oracle.FREEZE_CHANGE_BPS(), C.pool.LIQUIDATION_INSURANCE_BPS(), C.pool.LENDER_INTEREST_BPS(), C.pool.RESERVE_INTEREST_BPS(), C.pool.INSURANCE_INTEREST_BPS(), C.pool.RATE_BASE_BPS().catch(() => 0n)])).map(Number); // an older deployment has no base rate: treated as 0%
  P = { ...P, feeBps: v[0], capBps: v[1], ltvBps: v[2], liqBps: v[3], closeBps: v[4], bonusBps: v[5], maxMove: v[6], t1: v[7], t2: v[8], r1: v[9], r2: v[10], rMax: v[11], freezePct: v[12] / 100, insBonusBps: v[13], lenderBps: v[14], reserveBps: v[15], insBps: v[16], r0: v[17] };
  isAdmin = addr !== ethers.ZeroAddress && (await C.oracle.owner()).toLowerCase() === addr.toLowerCase(); // the demo admin owns the price feed
  guest = addr === ethers.ZeroAddress;
  document.body.classList.toggle('guest', guest);
  $('#navDash').hidden = isAdmin; $('#navAdmin').hidden = !isAdmin; $('#rolePill').hidden = !isAdmin;
  $('#connectBtn').hidden = !guest; $('#walletPill').hidden = guest;
  route();
  await refresh();
}

async function connect() {
  if (!walletProvider) { $('#guestNote').innerHTML = noWalletText(); throw new Error('Open this page in a wallet app or a browser with a wallet to connect'); }
  await ensureChain(); await walletProvider.send('eth_requestAccounts', []);
  signer = await walletProvider.getSigner(); provider = walletProvider;
  await bootstrap(signer, await signer.getAddress());
}

const noWalletText = () => `No wallet found in this browser. Open this page inside your wallet app's browser, for example <a href="https://link.metamask.io/dapp/${location.host}${location.pathname}" style="color:var(--g1)">in MetaMask</a>, or use a desktop browser with a wallet extension.`;
const promptConnect = () => $('#connectBtn').click();

async function refresh() {
  try {
    const [assets, util, rate, cash, borrowed, supplied, earned, info, ntzsBal, ctshBal, rateBps, halted, loan, cumRate, lastUpd] = await Promise.all([
      C.pool.totalPoolAssets(), C.pool.utilizationBps(), C.pool.exchangeRate(), C.pool.availableCash(), C.pool.totalBorrowedPrincipal(),
      C.pool.suppliedBalanceOf(me), C.pool.earnedInterestOf(me), C.pool.getLoanInfo(me), C.tok('ntzs').balanceOf(me), C.tok('ctsh').balanceOf(me), C.pool.borrowRateBps(), C.pool.emergencyPaused(), C.pool.loans(me), C.pool.cumulativeRate(), C.pool.lastRateUpdate()]);
    const cols = {};
    await Promise.all(COL.map(async (k) => {
      const [price, dep, bal, frozen, held, insHeld] = await Promise.all([C.oracle.priceInNtzs(A[k]), C.cm.collateralBalances(me, A[k]), C.tok(k).balanceOf(me), C.oracle.frozen(A[k]), C.tok(k).balanceOf(A.collateralManager), C.cm.insuranceCollateral(A[k])]);
      const total = held - insHeld; // borrowers' deposits only; the insurance share is shown to the admin
      cols[k] = { price: num(price), dep: num(dep), bal: num(bal), balRaw: bal, frozen, total: num(total) };
    }));
    D = { assets: num(assets), util: Number(util) / 100, cash: num(cash), borrowed: num(borrowed), supplied: num(supplied), earned: num(earned), price: num(rate), ntzs: num(ntzsBal),
      principal: num(loan[0]), debt: num(info[0]), col: num(info[1]), cap: num(info[2]), cols, rateBps: Number(rateBps), halted,
      raw: { ntzs: ntzsBal, ctsh: ctshBal, rate, supplied, cash, debt: info[0] },
      loanChain: { stored: num(loan[1]), snap: num(loan[2]), cum: num(cumRate), lastUpdate: Number(lastUpd) } };
    if (isAdmin) { // protocol money, shown to the admin only
      const [up, res, ins, cov] = await Promise.all([C.pool.upfrontFeesCollected(), C.pool.reserveBalance(), C.pool.insuranceBalance(), C.pool.insuranceLossesCovered()]);
      const insCol = {}; await Promise.all(COL.map(async (k) => { insCol[k] = num(await C.cm.insuranceCollateral(A[k])); }));
      D.proto = { upfront: num(up), reserve: num(res), ins: num(ins), covered: num(cov), insCol };
    }
    D.frozenHeld = COL.some((k) => cols[k].frozen && cols[k].dep > 0); // borrow, collateral withdrawal and liquidation are blocked while a held asset is frozen
    D.poolAvail = Math.max(0, Math.min(D.cash, D.assets * P.capBps / 1e4 - D.borrowed));
    if (isPaused() || D.halted || D.frozenHeld) D.poolAvail = 0;
    render(); // the dashboard is drawn now; activity and loan lists fill in behind it
    loadSlowParts();
  } catch (e) { toast(friendly(e), true); }
}

const interestPct = () => D.rateBps / 100; // current yearly borrow rate, set by pool utilization and accrued every second
const rateAt = (u) => (u <= P.t1 ? P.r0 + (P.r1 - P.r0) * u / P.t1 : u <= P.t2 ? P.r1 + (P.r2 - P.r1) * (u - P.t1) / (P.t2 - P.t1) : u >= P.capBps ? P.rMax : P.r2 + (P.rMax - P.r2) * (u - P.t2) / (P.capBps - P.t2)); // u in bps, result in bps
// All interest goes to lenders and accrues continuously, so supply APY = e^(utilization x borrow rate) - 1.
const supplyApy = () => (Math.exp(D.util / 100 * D.rateBps / 1e4 * P.lenderBps / 1e4) - 1) * 100; // lenders get their share of the interest paid
const healthOf = (col, debt) => (debt > 0 ? col * P.liqBps / 1e4 / debt : Infinity);
const hfText = (h) => (h === Infinity ? '∞' : h.toFixed(2)), tone = (h) => (h < 1 ? 'bad' : h < P.liqBps / P.warnBps ? 'warn' : 'ok'); // warn once debt passes 70% of collateral value
const curveText = () => `${P.r0 / 100}% to ${P.r1 / 100}% as utilization rises to ${P.t1 / 100}%, ${P.r1 / 100}% to ${P.r2 / 100}% up to ${P.t2 / 100}%, ${P.r2 / 100}% to ${P.rMax / 100}% up to ${P.capBps / 100}%`;
const isPaused = () => D.util >= P.capBps / 100 - 1e-9;
function maxFor(mode, id) {
  const c = D.cols[id];
  if (mode === 'supply') return D.ntzs;
  if (mode === 'withdraw') return num(minBig(D.raw.supplied, D.raw.cash));
  if (mode === 'deposit') return c.bal;
  if (mode === 'release') return Math.min(c.dep, D.debt ? Math.max(0, (D.cap - D.debt) / (c.price * P.ltvBps / 1e4)) * 0.999 : Infinity);
  if (mode === 'borrow') return Math.min(Math.max(0, D.cap - D.debt), D.poolAvail) * 0.999;
  return Math.min(D.debt, D.ntzs);
}
function maxStr(mode, id) {
  if (mode === 'supply') return ethers.formatUnits(D.raw.ntzs, 18);
  if (mode === 'withdraw') return ethers.formatUnits(minBig(D.raw.supplied, D.raw.cash), 18);
  if (mode === 'deposit') return ethers.formatUnits(D.cols[id].balRaw, 18);
  if (mode === 'repay') return ethers.formatUnits(minBig(D.raw.debt, D.raw.ntzs), 18);
  return (Math.floor(maxFor(mode, id) * 1e6) / 1e6).toFixed(6);
}
function sim(mode, id, x) {
  let { debt, col, cap } = D;
  if (mode === 'deposit' || mode === 'release') { const v = x * D.cols[id].price * (mode === 'deposit' ? 1 : -1); col += v; cap += v * P.ltvBps / 1e4; }
  if (mode === 'borrow') debt += x;
  if (mode === 'repay') debt -= x;
  return { debt, col, cap };
}

const badge = (k) => `<span class="ico" style="background:${META[k].color}">${META[k].sym.replace('t', '').slice(0, 2)}</span>`;
// CRDB and NMB show the official logo from public/logos/<crdb|nmb>.png when that file exists; otherwise a coloured badge.
window.logoFallback = (img, k) => { img.outerHTML = badge(k); };
const icon = (k) => (k === 'crdb' || k === 'nmb' ? `<img class="ico logo-img" src="logos/${k}.png" alt="${META[k].sym}" onerror="logoFallback(this,'${k}')">` : badge(k));
const btn = (m, id, t, ghost, dis) => `<button class="btn sm${ghost ? ' ghost' : ''}" data-act="${m}" data-id="${id}"${dis ? ' disabled' : ''}>${t}</button>`;
const row = (k, cells, btns, sub, lab = []) => { let n = 0; cells = cells.replace(/<div>/g, () => `<div data-label="${lab[n++] || ''}">`); return `<div class="trow"><div class="asset">${icon(k)}<div><b>${META[k].sym}</b><small>${sub}</small></div></div>${cells}<div class="act">${btns}</div></div>`; };
const phead = (t, sum, tip) => `<div class="phead"><h2>${t}${tip ? ` <span class="tip" title="${tip}">i</span>` : ''}</h2><div class="psum">${sum || ''}</div></div>`;
const thead = (a, b, c) => `<div class="thead"><span>${a}</span><span>${b}</span><span>${c}</span><span></span></div>`;
const kv = (k, v) => `<div><span>${k}</span><b>${v}</b></div>`;
const cmp = (v, d = 2) => (Math.abs(v) < 1000 ? fmt(v, d) : new Intl.NumberFormat('en-US', { notation: 'compact', maximumFractionDigits: d }).format(v));
const sp = (v, d = 2) => `<span title="${fmt(v, 4)}">${cmp(v, d)}</span>`; // compact number, exact value on hover
const gaugePos = (hf) => (hf === Infinity ? 100 : Math.min(hf, 3) / 3 * 100);

function render() {
  const hf = healthOf(D.col, D.debt), net = D.supplied + D.col - D.debt;
  const earn = D.supplied * supplyApy() / 100 - D.debt * interestPct() / 100, netApy = net > 0 ? earn / net * 100 : 0;
  $('#pauseBanner').hidden = !D.halted;
  const frozenSyms = COL.filter((k) => D.cols[k].frozen).map((k) => META[k].sym);
  $('#freezeBanner').hidden = !frozenSyms.length;
  $('#freezeText').textContent = `${frozenSyms.join(' and ')} frozen after a ${P.freezePct}%+ price move. Borrowing, collateral withdrawal and liquidation wait for the admin.`;

  if (guest) { $('#guestNote').hidden = false; if (walletProvider) $('#guestNote').textContent = 'Browse the markets. Connect your wallet to supply, borrow or deposit collateral.'; } else $('#guestNote').hidden = true;
  $('#netWorth').innerHTML = `${sp(net)} <small>nTZS</small>`;
  $('#netApy').textContent = (netApy > 0 ? '+' : '') + netApy.toFixed(2) + '%'; $('#netApy').className = netApy < 0 ? 'bad' : '';
  $('#hf').textContent = hfText(hf); $('#hf').className = tone(hf);
  $('#riskAlert').innerHTML = D.debt > 0 && hf < 1 ? '<div class="alert critical">Your loan can be liquidated right now. Repay debt or add collateral.</div>'
    : D.debt > 0 && hf < P.liqBps / P.warnBps ? '<div class="alert warning">Your health factor is low. A small price drop could allow liquidation.</div>' : '';

  // Your supplies (nTZS only)
  $('#yourSupplies').innerHTML = phead('Your supplies', `<span>Supplied <b>${cmp(D.supplied)}</b></span><span>Earned <b>${cmp(D.earned)}</b></span>`, 'nTZS you lend earns the supply APY. cTSH is your receipt; its price rises only when borrowers repay.') +
    (D.raw.supplied > 0n ? thead('Asset', 'Balance', 'Supply APY') + row('ntzs', `<div>${sp(D.supplied)}</div><div>${supplyApy().toFixed(2)}%</div>`, btn('supply', 'ntzs', 'Supply', 1, D.halted) + btn('withdraw', 'ntzs', 'Withdraw', 1), 'Earned ' + cmp(D.earned), ['Balance', 'Supply APY']) : '<div class="empty">Nothing supplied yet.</div>');

  // Assets to supply (nTZS only)
  $('#toSupply').innerHTML = phead('Assets to supply') + thead('Asset', 'Wallet balance', 'Supply APY') +
    row('ntzs', `<div>${guest ? '—' : sp(D.ntzs)}</div><div>${supplyApy().toFixed(2)}%</div>`, btn('supply', 'ntzs', 'Supply', 0, D.halted), 'Lend to earn', ['Wallet balance', 'Supply APY']);

  // Collateral assets (tCRDB, tNMB): what can be deposited
  $('#colAssets').innerHTML = phead('Collateral assets', `<span>Max LTV <b>${P.ltvBps / 100}%</b></span><span>Liquidation <b>${P.liqBps / 100}%</b></span>`, 'Mock share tokens priced by an admin-set demo feed. They earn nothing; they back your loan.') + thead('Asset', 'Wallet balance', 'Price') +
    COL.map((k) => { const c = D.cols[k]; return row(k, `<div>${guest ? '—' : fmt(c.bal, 4)}</div><div>${fmt(c.price, 0)} nTZS</div>`, btn('deposit', k, 'Deposit', 0, D.halted), 'Mock share', ['Wallet balance', 'Price']); }).join('');

  // Your collateral: what is deposited, shown in full
  const dep = COL.filter((k) => D.cols[k].dep > 0);
  $('#yourCollateral').innerHTML = phead('Your collateral', `<span>Value <b>${fmt(D.col, 0)} nTZS</b></span>`) +
    (dep.length ? thead('Asset', 'Deposited', 'Value') + dep.map((k) => { const c = D.cols[k]; return row(k, `<div>${fmt(c.dep, 4)}<small>${META[k].sym}</small></div><div>${fmt(c.dep * c.price, 0)}<small>nTZS</small></div>`, btn('deposit', k, 'Add', 1, D.halted) + btn('release', k, 'Withdraw', 1, c.frozen), `Price ${fmt(c.price, 0)}`, ['Deposited', 'Value']); }).join('') : '<div class="empty">No collateral deposited yet.</div>');

  // Your borrows
  $('#yourBorrows').innerHTML = phead('Your borrows', `<span>Debt <b>${cmp(D.debt)}</b></span><span>Borrow rate <b>${interestPct().toFixed(2)}%</b></span>`, 'Interest accrues every second at the pool\'s variable rate. Repayments pay interest first, then principal.') +
    (D.raw.debt > 0n ? thead('Asset', 'Debt', 'Borrow rate') + row('ntzs', `<div>${sp(D.debt)}</div><div>${interestPct().toFixed(2)}%</div>`, btn('repay', 'ntzs', 'Repay') + btn('borrow', 'ntzs', 'Borrow', 1, maxFor('borrow', 'ntzs') <= 0), 'Variable', ['Debt', 'Borrow rate']) : '<div class="empty">Nothing borrowed yet.</div>');

  // Assets to borrow
  const av = maxFor('borrow', 'ntzs');
  $('#toBorrow').innerHTML = phead('Assets to borrow', '', `Variable rate set by pool utilization (${curveText()}). ${P.feeBps / 100}% fee once at origination. Borrowing pauses at ${P.capBps / 100}% utilization.`) + thead('Asset', 'Available', 'Borrow rate') +
    row('ntzs', `<div>${guest ? sp(D.poolAvail) : sp(av)}</div><div>${interestPct().toFixed(2)}%</div>`, btn('borrow', 'ntzs', 'Borrow', 0, guest ? D.poolAvail <= 0 : av <= 0), `${P.feeBps / 100}% fee`, ['Available', 'Borrow rate']) +
    (!guest && D.col <= 0 ? '<div class="empty" style="padding-top:4px">Deposit collateral to unlock borrowing.</div>' : '');

  renderDebtDetails();
  renderRisk(hf);
  renderMarkets();
  if (route.v === 'asset') renderAsset(route.id);
  if (isAdmin) renderAdmin();
}

// Interest is worked out from on-chain numbers only (the loan's stored interest and rate snapshot, the pool's cumulative rate and last update time) plus the current clock, rounded down to the minute.
// Nothing is kept in the browser, so every device and browser shows the same figure.
function accruedNow() {
  const L = D.loanChain; if (!L || D.principal <= 0) return 0;
  const now = Math.max(Math.floor(Date.now() / 60000) * 60, L.lastUpdate);
  const cum = L.cum + D.rateBps / 1e4 * (now - L.lastUpdate) / 31536000;
  return L.stored + D.principal * Math.max(0, cum - L.snap);
}

function renderDebtDetails() {
  const el = $('#debtDetails'); el.hidden = D.raw.debt === 0n;
  if (el.hidden) return;
  // Interest moves in whole-minute steps and is shown to 6 decimals so a single minute is visible even on small loans.
  const interest = accruedNow(), owed = D.principal + interest, fee = D.principal * P.feeBps / 1e4;
  const used = D.cap > 0 ? D.debt / D.cap * 100 : 100;
  el.innerHTML = phead('Debt details', '') +
    `<div class="facts" style="padding-bottom:4px"><div><span>Total to repay now</span><b style="font-size:20px">${fmt(owed, 2)} nTZS</b></div></div>
    <div class="info" style="margin:8px 20px 6px">${kv('Principal borrowed', fmt(D.principal, 2) + ' nTZS')}${kv('Interest accrued', fmt(interest, 6) + ' nTZS')}${kv(`Upfront fee (${P.feeBps / 100}%, once)`, fmt(fee, 2) + ' nTZS')}${kv('Received at borrowing', fmt(D.principal - fee, 2) + ' nTZS')}</div>
    <div class="pad" style="padding-top:8px"><div class="hint" style="margin:0 0 6px"><span>Borrowing limit used</span><b>${Math.min(used, 999).toFixed(0)}% of ${cmp(D.cap)}</b></div><div class="track"><div class="fill" style="width:${Math.min(used, 100)}%"></div></div></div>`;
}

function renderRisk(hf) {
  const ltvNow = D.col > 0 ? D.debt / D.col * 100 : 0, room = D.debt > 0 && hf !== Infinity ? Math.max(0, (1 - 1 / hf) * 100) : null;
  let body = D.debt > 0 ? `<div class="bar"><b style="left:${gaugePos(hf)}%"></b></div><div class="scale"><span style="left:0">0</span><span style="left:33.3%">1.0</span><span style="left:50%">1.5</span><span style="left:100%">3+</span></div>` : '<div class="empty">No debt, so nothing can be liquidated.</div>';
  body += `<div class="facts"><div><span>Current LTV</span><b>${ltvNow.toFixed(1)}%</b></div><div><span>Max LTV</span><b>${P.ltvBps / 100}%</b></div><div><span>Liquidation threshold</span><b>${P.liqBps / 100}%</b></div>${room === null ? '' : `<div><span>Room before liquidation</span><b class="${room < 10 ? 'bad' : room < 25 ? 'warn' : 'ok'}">collateral can fall ${room.toFixed(1)}%</b></div>`}</div>`;
  $('#riskPanel').innerHTML = phead('Risk', 'Liquidated when health factor falls below 1.0', 'Health factor = collateral value × liquidation threshold ÷ debt. Room before liquidation is how far all your collateral prices could fall together.') + body;
}

const goRow = (id, cells, sub) => `<div class="trow click" data-go="#/asset/${id}"><div class="asset">${icon(id)}<div><b>${META[id].sym}</b><small>${sub}</small></div></div>${cells}</div>`;
function renderMarkets() {
  $('#tvl').innerHTML = sp(D.assets, 2) + ' <small>nTZS</small>'; $('#borrowed').innerHTML = sp(D.borrowed) + ' <small>nTZS</small>'; $('#liquidity').innerHTML = sp(D.cash) + ' <small>nTZS</small>';
  const hd = (cols) => `<div class="thead">${cols.map((c) => `<span>${c}</span>`).join('')}</div>`;
  $('#mktBorrow').innerHTML = `<h2>Borrowable asset</h2><div class="mk">` + hd(['Asset', 'Total supplied', 'Supply APY', 'Total borrowed', 'Borrow rate', 'Utilization']) +
    goRow('ntzs', `<div>${sp(D.assets)}</div><div>${supplyApy().toFixed(2)}%</div><div>${sp(D.borrowed)}</div><div>${interestPct().toFixed(2)}%</div><div>${D.util.toFixed(1)}%</div>`, META.ntzs.name) + '</div>';
  $('#mktCol').innerHTML = `<h2>Collateral assets</h2><div class="mk">` + hd(['Asset', 'Price (demo)', 'Total deposited', 'Max LTV', 'Liquidation threshold', 'Liquidation bonus']) +
    COL.map((k) => goRow(k, `<div>${fmt(D.cols[k].price, 0)} nTZS</div><div>${fmt(D.cols[k].total, 4)}</div><div>${P.ltvBps / 100}%</div><div>${P.liqBps / 100}%</div><div>${P.bonusBps / 100}%</div>`, META[k].name)).join('') + '</div>';
}

// ───────── Charts (inline SVG) ─────────
function rateChart() {
  const W = 640, H = 220, L = 40, R = 12, T = 12, B = 28, maxR = P.rMax / 100, x = (bps) => L + bps / 1e4 * (W - L - R), y = (r) => T + (1 - r / maxR) * (H - T - B);
  const pts = []; for (let u = 0; u <= P.capBps; u += 100) pts.push([x(u), y(rateAt(u) / 100)]);
  const line = pts.map((p, i) => (i ? 'L' : 'M') + p[0].toFixed(1) + ' ' + p[1].toFixed(1)).join(' ');
  const cur = [x(D.util * 100), y(D.rateBps / 100)];
  const yt = [0, 12, 24, 48].map((r) => `<line class="grid" x1="${L}" x2="${W - R}" y1="${y(r)}" y2="${y(r)}"/><text x="${L - 6}" y="${y(r) + 4}" text-anchor="end">${r}%</text>`).join('');
  const xt = [0, 2500, 5000, 7500, 10000].map((u) => `<text x="${x(u)}" y="${H - 8}" text-anchor="middle">${u / 100}%</text>`).join('');
  return `<svg class="chart" viewBox="0 0 ${W} ${H}" role="img" aria-label="Borrow rate by utilization">${yt}${xt}<line class="cap" x1="${x(P.capBps)}" x2="${x(P.capBps)}" y1="${T}" y2="${H - B}"/><text x="${x(P.capBps) - 5}" y="${T + 10}" text-anchor="end">Borrowing paused at ${P.capBps / 100}%</text><path class="ln" d="${line}"/><circle class="dot" cx="${cur[0]}" cy="${cur[1]}" r="5"/><text x="${Math.min(cur[0] + 8, W - 90)}" y="${Math.max(cur[1] - 8, T + 12)}">Now ${(D.rateBps / 100).toFixed(1)}%</text></svg>`;
}
function priceChart(k) {
  const pts = scan.events.filter((e) => e.name === 'PriceUpdated' && e.e.args[0].toLowerCase() === A[k].toLowerCase()).map((e) => num(e.e.args[1]));
  if (pts.length < 2) return '<div class="empty">The demo price has not changed yet.</div>';
  const W = 640, H = 200, L = 52, R = 12, T = 12, B = 24, lo = Math.min(...pts), hi = Math.max(...pts), span = hi - lo || 1;
  const x = (i) => L + i / (pts.length - 1) * (W - L - R), y = (v) => T + (1 - (v - lo) / span) * (H - T - B);
  const line = pts.map((v, i) => (i ? 'L' : 'M') + x(i).toFixed(1) + ' ' + y(v).toFixed(1)).join(' ');
  return `<svg class="chart" viewBox="0 0 ${W} ${H}" role="img" aria-label="Demo price history"><line class="grid" x1="${L}" x2="${W - R}" y1="${y(hi)}" y2="${y(hi)}"/><line class="grid" x1="${L}" x2="${W - R}" y1="${y(lo)}" y2="${y(lo)}"/><text x="${L - 6}" y="${y(hi) + 4}" text-anchor="end">${cmp(hi)}</text><text x="${L - 6}" y="${y(lo) + 4}" text-anchor="end">${cmp(lo)}</text><path class="area" d="${line} L${x(pts.length - 1)} ${H - B} L${x(0)} ${H - B} Z"/><path class="ln" d="${line}"/><circle class="dot" cx="${x(pts.length - 1)}" cy="${y(pts[pts.length - 1])}" r="4.5"/><text x="${L}" y="${H - 6}">Oldest</text><text x="${W - R}" y="${H - 6}" text-anchor="end">Latest</text></svg>`;
}

// ───────── Asset detail page ─────────
function renderAsset(id) {
  if (!META[id] || id === 'ctsh') { location.hash = '#/markets'; return; }
  const m = META[id], stat = (k, v) => `<div><span>${k}</span><b>${v}</b></div>`;
  let body;
  if (id === 'ntzs') {
    body = `<div class="panel"><h2>Reserve status</h2><div class="cards">${stat('Total supplied', sp(D.assets) + ' nTZS')}${stat('Available liquidity', sp(D.cash) + ' nTZS')}${stat('Total borrowed', sp(D.borrowed) + ' nTZS')}${stat('Utilization', D.util.toFixed(2) + '%')}${stat('Supply APY', supplyApy().toFixed(2) + '%')}${stat('Borrow rate', interestPct().toFixed(2) + '%')}${stat('cTSH price', D.price.toFixed(4) + ' nTZS')}</div>
      <div class="pad"><div class="track"><div class="fill" style="width:${Math.min(D.util, 100)}%"></div></div><small>Utilization. Borrowing pauses at ${P.capBps / 100}%.</small></div></div>
      <div class="panel"><h2>Interest rate model</h2><div class="pad">${rateChart()}</div><div class="facts"><div><span>At ${P.t1 / 100}% utilization</span><b>${P.r1 / 100}%</b></div><div><span>At ${P.t2 / 100}%</span><b>${P.r2 / 100}%</b></div><div><span>At ${P.capBps / 100}%</span><b>${P.rMax / 100}%</b></div></div></div>
      <div class="panel"><h2>Borrow terms</h2><div class="facts"><div><span>Upfront fee</span><b>${P.feeBps / 100}% once</b></div><div><span>Max LTV</span><b>${P.ltvBps / 100}%</b></div><div><span>Liquidation threshold</span><b>${P.liqBps / 100}%</b></div><div><span>Liquidation bonus</span><b>${P.bonusBps / 100}%</b></div><div><span>Close factor</span><b>${P.closeBps / 100}%</b></div></div></div>`;
  } else {
    const c = D.cols[id];
    body = `<div class="panel"><h2>Collateral status</h2><div class="cards">${stat('Price (demo feed)', fmt(c.price, 0) + ' nTZS')}${stat('Total deposited', fmt(c.total, 4) + ' ' + m.sym)}${stat('Max LTV', P.ltvBps / 100 + '%')}${stat('Liquidation threshold', P.liqBps / 100 + '%')}${stat('Liquidation bonus', P.bonusBps / 100 + '%')}${guest ? '' : stat('Your deposit', fmt(c.dep, 4) + ' ' + m.sym)}</div>${c.frozen ? '<div class="pad"><span class="bad">Frozen after a large price move.</span></div>' : ''}</div>
      <div class="panel"><h2>Demo price history</h2><div class="pad">${priceChart(id)}</div></div>`;
  }
  const acts = id === 'ntzs' ? btn('supply', 'ntzs', 'Supply', 0, D.halted) + btn('borrow', 'ntzs', 'Borrow', 1, maxFor('borrow', 'ntzs') <= 0) : btn('deposit', id, 'Deposit', 0, D.halted);
  $('#viewAsset').innerHTML = `<a class="back" href="#/markets">← Markets</a><div class="ahead">${icon(id)}<div><h1>${m.sym}</h1><small>${m.name}</small></div><div class="act">${isAdmin ? '' : acts}</div></div>` + body;
}

function renderAdmin() {
  $('#priceInfo').textContent = COL.map((k) => `${META[k].sym} ${fmt(D.cols[k].price, 0)} nTZS`).join('   ·   ');
  $('#pauseInfo').textContent = D.halted ? 'Paused' : 'Running';
  $('#pauseBtn').textContent = D.halted ? 'Resume' : 'Pause';
  $('#freezeBox').innerHTML = COL.map((k) => `<div class="hint"><span>${META[k].sym}: ${D.cols[k].frozen ? 'FROZEN after a large price move' : 'normal'}</span>${D.cols[k].frozen ? `<button class="btn sm" data-resume="${k}">Resume ${META[k].sym}</button>` : ''}</div>`).join('');
  if (D.proto) {
    const q = D.proto, colLines = COL.map((k) => kv(META[k].sym + ' held', fmt(q.insCol[k], 4) + ' (≈ ' + fmt(q.insCol[k] * D.cols[k].price, 0) + ' nTZS)')).join('');
    $('#protocolPanel').innerHTML = `<h2>Protocol funds</h2><div class="split">
      <div><h3>Protocol revenue</h3><div class="big">${fmt(q.reserve + q.upfront, 0)} <small>nTZS</small></div><div class="info">${kv('Reserve (' + P.reserveBps / 100 + '% of interest)', fmt(q.reserve, 0) + ' nTZS')}${kv('Upfront fees (' + P.feeBps / 100 + '% of each loan)', fmt(q.upfront, 0) + ' nTZS')}</div></div>
      <div><h3>Protocol insurance</h3><div class="big">${fmt(q.ins, 0)} <small>nTZS</small></div><div class="info">${kv('Cut of interest (' + P.insBps / 100 + '%) after payouts', fmt(q.ins, 0) + ' nTZS')}${kv('Bad debt covered so far', fmt(q.covered, 0) + ' nTZS')}${colLines}</div></div></div>
      <p class="pnote">Insurance also receives ${P.insBonusBps / 100}% of every liquidation as collateral tokens. It pays lenders' bad debt (nTZS) before lenders take any loss.</p>`;
  }
  $('#termsBox').innerHTML = kv('Collateral ratio', `borrow up to ${P.ltvBps / 100}% of collateral value`) + kv('Borrow rate', `${interestPct().toFixed(2)}% a year now (${curveText()})`) + kv('Liquidation', `when debt > ${P.liqBps / 100}% of collateral; repay ${P.closeBps / 100}% to 100% per call; ${(P.bonusBps + P.insBonusBps) / 100}% taken (${P.bonusBps / 100}% liquidator, ${P.insBonusBps / 100}% insurance)`) + kv('Upfront fee', `${P.feeBps / 100}% of the loan, once at origination (protocol revenue)`) + kv('Interest split', `${P.lenderBps / 100}% lenders, ${P.reserveBps / 100}% reserve, ${P.insBps / 100}% insurance`) +
    kv('Borrowing pauses at', P.capBps / 100 + '% utilization') + kv('Pool utilization', D.util.toFixed(2) + '%') + kv('Available liquidity', fmt(D.cash, 0) + ' nTZS');
}

// ───────── Routing ─────────
function route() {
  const [v0, id] = location.hash.replace(/^#\/?/, '').split('/');
  let v = v0 === 'markets' || v0 === 'asset' || v0 === 'admin' ? v0 : 'dash';
  if (v === 'admin' && !isAdmin) v = 'dash';
  if (v === 'dash' && isAdmin) v = 'admin';
  route.v = v; route.id = id;
  ['Dash', 'Markets', 'Asset', 'Admin'].forEach((n) => { $('#view' + n).hidden = n.toLowerCase() !== v; });
  $('#navDash').classList.toggle('on', v === 'dash'); $('#navMarkets').classList.toggle('on', v === 'markets' || v === 'asset'); $('#navAdmin').classList.toggle('on', v === 'admin');
  if (D && v === 'asset') renderAsset(id);
  window.scrollTo(0, 0);
}

const blockTimes = {};
const who = (a) => { const i = ACCOUNTS.indexOf(a.toLowerCase()); return i >= 0 ? `Account ${i}` : a.slice(0, 6) + '…' + a.slice(-4); };
const tokName = (addr) => { const k = COL.find((c) => A[c].toLowerCase() === addr.toLowerCase()); return k ? META[k].sym : addr.slice(0, 6); };
// Reads pool and collateral logs in small block ranges (public RPCs limit eth_getLogs) and remembers how far it has scanned, so each refresh only reads new blocks.
const scan = { next: null, events: [], chunk: 5000 };
let slowRun = null;
function loadSlowParts() { // reading the event history can take many requests, so it never holds up the dashboard, and only one run happens at a time
  if (!slowRun) slowRun = (async () => { await renderActivity(); await renderPositions(); if (D && route.v === 'asset') renderAsset(route.id); })().catch((e) => toast(friendly(e), true)).finally(() => { slowRun = null; });
  return slowRun;
}
async function scanLogs() {
  const iface = new ethers.Interface([...ABI.pool, ...ABI.cm, ...ABI.oracle].filter((x) => x.startsWith('event')));
  const latest = await provider.getBlockNumber();
  if (scan.next === null) scan.next = Number(A.deploymentBlock || 0);
  while (scan.next <= latest) {
    const to = Math.min(scan.next + scan.chunk - 1, latest);
    try {
      const logs = await provider.getLogs({ address: [A.pool, A.collateralManager, A.oracle], fromBlock: scan.next, toBlock: to });
      for (const l of logs) { const p = iface.parseLog(l); if (p) scan.events.push({ e: { blockNumber: l.blockNumber, index: l.index, args: p.args }, name: p.name }); }
      scan.next = to + 1;
    } catch (err) { if (scan.chunk <= 500) throw err; scan.chunk = Math.floor(scan.chunk / 2); }
  }
}
async function loadActivity() {
  await scanLogs();
  const KNOWN = new Set(['Supplied', 'Withdrawn', 'Borrowed', 'Repaid', 'Liquidated', 'BadDebtWrittenOff', 'CollateralDeposited', 'CollateralWithdrawn']);
  const all = scan.events.filter((x) => KNOWN.has(x.name)).sort((a, b) => b.e.blockNumber - a.e.blockNumber || b.e.index - a.e.index);
  const rows = all.slice(0, 60).map(({ e, name }) => {
    const a = e.args, f = (v) => fmt(num(v));
    const acct = a[0], text = {
      Supplied: () => `Supplied ${f(a[1])} nTZS`, Withdrawn: () => `Withdrew ${f(a[1])} nTZS`, Borrowed: () => `Borrowed ${f(a[1])} nTZS (fee ${f(a[2])}${a[3] !== undefined ? `, rate ${(Number(a[3]) / 100).toFixed(2)}% a year` : ''})`,
      Repaid: () => `Repaid ${f(a[1] + a[2])} nTZS (interest ${f(a[1])}, principal ${f(a[2])})`,
      Liquidated: () => `${who(a[1])} liquidated ${who(a[0])}: repaid ${f(a[3])} nTZS of debt, took ${f(a[4])} ${tokName(a[2])} (insurance ${f(a[5])})`,
      BadDebtWrittenOff: () => `Bad debt written off against lenders: ${f(a[1])} nTZS principal (insurance covered ${f(a[3])})`,
      CollateralDeposited: () => `Deposited ${f(a[2])} ${tokName(a[1])} collateral`, CollateralWithdrawn: () => `Withdrew ${f(a[2])} ${tokName(a[1])} collateral` }[name]();
    return { block: e.blockNumber, acct, acct2: name === 'Liquidated' ? a[1] : null, text };
  });
  await Promise.all([...new Set(rows.map((r) => r.block))].filter((b) => !(b in blockTimes)).map(async (b) => { blockTimes[b] = (await provider.getBlock(b)).timestamp; }));
  return rows.map((r) => ({ ...r, time: blockTimes[r.block] }));
}
async function renderActivity() {
  const rows = await loadActivity();
  const table = (list, showWho) => !list.length ? '<p class="pnote">No activity yet.</p>' :
    `<table class="tbl"><tr><th>Time</th>${showWho ? '<th>Account</th>' : ''}<th>Action</th></tr>${list.map((r) => `<tr><td>${new Date(r.time * 1000).toLocaleString()}</td>${showWho ? `<td>${who(r.acct)}</td>` : ''}<td>${r.text}</td></tr>`).join('')}</table>`;
  if (isAdmin) $('#allActivity').innerHTML = table(rows, true);
  else $('#myActivity').innerHTML = table(rows.filter((r) => r.acct.toLowerCase() === me.toLowerCase() || (r.acct2 && r.acct2.toLowerCase() === me.toLowerCase())), false);
}

// ───────── Liquidation: open loans and the liquidate dialog ─────────
async function renderPositions() {
  const borrowers = [...new Set(scan.events.filter((x) => x.name === 'Borrowed').map((x) => x.e.args[0].toLowerCase()))];
  const found = await Promise.all(borrowers.map(async (b) => {
    const [info, c, n] = await Promise.all([C.pool.getLoanInfo(b), C.cm.collateralBalances(b, A.crdb), C.cm.collateralBalances(b, A.nmb)]);
    return { b, debt: num(info[0]), col: num(info[1]), bal: { crdb: num(c), nmb: num(n) } };
  }));
  Object.keys(POS).forEach((k) => delete POS[k]);
  found.filter((p) => p.debt > 0).forEach((p) => { p.hf = healthOf(p.col, p.debt); POS[p.b] = p; });
  // Borrowers see their own loan; other users see someone else's loan only once it can be liquidated. The admin sees all of them.
  const list = Object.values(POS).filter((p) => isAdmin || p.b === me.toLowerCase() || p.hf < 1).sort((a, b) => a.hf - b.hf);
  const canAct = !isAdmin;
  const liqHtml = `<h2>${isAdmin ? 'Open loans and liquidations' : 'Your loan and liquidations'}</h2>` + (!list.length ? `<p class="pnote">${isAdmin ? 'No open loans.' : 'No loans eligible for liquidation.'}</p>` :
    `<div class="scroll"><table class="tbl"><tr><th>Borrower</th><th>Debt</th><th>Collateral value</th><th>Health factor</th><th>Est. liquidator profit</th><th></th></tr>${list.map((p) => {
      const risky = p.hf < 1, mine = p.b === me.toLowerCase(), frz = COL.some((k) => D.cols[k].frozen && p.bal[k] > 0);
      const est = risky && !frz ? liqEstimate(p) : null;
      return `<tr><td>${who(p.b)}${mine ? ' (you)' : ''}</td><td>${fmt(p.debt, 0)} nTZS</td><td>${fmt(p.col, 0)} nTZS</td><td class="${tone(p.hf)}">${hfText(p.hf)}</td><td>${est ? `≈ ${fmt(est.profit, 0)} nTZS<small> repay ${fmt(est.repay, 0)}, take ${META[est.k].sym}</small>` : '–'}</td><td>${frz ? '<small>Frozen</small>' : risky && !mine && canAct ? `<button class="btn" data-liq="${p.b}">Liquidate</button>` : risky ? '<small>Liquidatable</small>' : mine && canAct ? btn('repay', 'ntzs', 'Repay', 1) : ''}</td></tr>`;
    }).join('')}</table></div>`) +
    `<p class="pnote">Health factor below 1.0 can be liquidated: repay at least ${P.closeBps / 100}% of the debt (up to all of it), receive collateral plus a ${P.bonusBps / 100}% bonus.${isAdmin ? ' To test, lower a demo price until a loan turns red.' : ''}</p>`;
  $('#liqPanel').innerHTML = liqHtml; $('#liqPanelAdmin').innerHTML = liqHtml;
}

// Best single call for a liquidator: repay the whole debt (or what the collateral covers), take the asset that pays the most. The bonus is the profit.
function liqEstimate(p) {
  let best = null;
  COL.forEach((k) => {
    const price = D.cols[k].price, held = p.bal[k] * price; if (held <= 0) return;
    const repay = Math.min(p.debt, held / (1 + (P.bonusBps + P.insBonusBps) / 1e4)), profit = repay * P.bonusBps / 1e4;
    if (!best || profit > best.profit) best = { k, repay, profit };
  });
  return best;
}

function openLiquidate(addr) {
  const p = POS[addr]; if (!p) return;
  const assets = COL.filter((k) => p.bal[k] > 0);
  if (!assets.length) return toast('This borrower has no collateral left', true);
  const minRepay = p.debt * P.closeBps / 1e4, maxRepay = () => Math.min(p.debt, D.ntzs);
  openModal(`<h3>Liquidate ${who(addr)}<button class="x" id="close" aria-label="Close">×</button></h3>
  <div class="info"><div><span>Debt</span><b>${fmt(p.debt)} nTZS</b></div><div><span>Health factor</span><b>${hfText(p.hf)}</b></div></div>
  <div class="field"><select id="liqAsset" aria-label="Collateral to take">${assets.map((k) => `<option value="${k}">Take ${META[k].sym} (${fmt(p.bal[k])} held)</option>`).join('')}</select></div>
  <div class="field">${icon('ntzs')}<input id="amt" type="number" min="0" step="any" inputmode="decimal" placeholder="nTZS to repay" aria-label="Amount to repay"></div>
  <div class="hint"><span>Repay at least ${fmt(minRepay)} nTZS (${P.closeBps / 100}% of the debt), up to ${fmt(maxRepay())} nTZS</span><button id="max">Max</button></div>
  <div class="info" id="infoBox"></div><div class="err" id="err"></div><button class="btn" id="go">Liquidate</button>`);
  const calc = () => {
    const k = $('#liqAsset').value, x = parseFloat($('#amt').value) || 0, price = D.cols[k].price, repay = Math.min(x, p.debt);
    let seize = repay * (1 + P.bonusBps / 1e4) / price, pay = repay, toIns = repay * P.insBonusBps / 1e4 / price; // seize is capped by what the borrower holds, and the repayment shrinks with it
    if (seize + toIns > p.bal[k]) { const sh = p.bal[k] / (seize + toIns); seize *= sh; toIns *= sh; pay = seize * price / (1 + P.bonusBps / 1e4); }
    let err = '';
    if (x <= 0) err = 'Enter an amount'; else if (x < minRepay - 1e-9) err = 'Repay at least ' + fmt(minRepay) + ' nTZS'; else if (x > D.ntzs + 1e-9) err = 'You do not have that much nTZS'; else if (p.hf >= 1) err = 'This loan is healthy';
    $('#infoBox').innerHTML = kv('You repay', fmt(pay) + ' nTZS') + kv('You receive', `${fmt(seize, 4)} ${META[k].sym}`) + kv('Collateral value received', fmt(seize * price) + ' nTZS') + kv('Your bonus', fmt(seize * price - pay) + ' nTZS');
    $('#err').textContent = x > 0 ? err : ''; $('#go').disabled = !!err;
  };
  $('#close').onclick = closeModal; $('#amt').oninput = calc; $('#liqAsset').onchange = calc;
  $('#max').onclick = () => { $('#amt').value = (Math.floor(maxRepay() * 1e6) / 1e6).toFixed(6); calc(); };
  $('#go').onclick = () => { const s = $('#amt').value, k = $('#liqAsset').value; runFlow('Liquidate', { approve: ['ntzs', A.pool, big(s)], call: () => C.pool.liquidate(addr, A[k], big(s)), done: 'Liquidation complete' }); };
  $('#amt').focus(); calc();
}

const TITLES = { supply: (s) => `Supply ${s}`, withdraw: (s) => `Withdraw ${s}`, deposit: (s) => `Deposit ${s} as collateral`, release: (s) => `Withdraw ${s} collateral`, borrow: (s) => `Borrow ${s}`, repay: (s) => `Repay ${s}` };
const VERB = { supply: 'Supply', withdraw: 'Withdraw', deposit: 'Deposit', release: 'Withdraw', borrow: 'Borrow', repay: 'Repay' };
const BAL = { supply: 'Wallet balance', withdraw: 'Available to withdraw', deposit: 'Wallet balance', release: 'Can withdraw now', borrow: 'Available to borrow', repay: 'Debt to repay' };
const txLink = (hash) => (NET.explorer ? `<a href="${NET.explorer}/tx/${hash}" target="_blank" rel="noopener">View transaction</a>` : `<code>${hash.slice(0, 10)}…</code>`);
// What each action sends: an optional token approval, then the call itself.
const PLAN = {
  supply: (id, s) => { const x = big(s); return { approve: ['ntzs', A.pool, x], call: () => C.pool.supply(x), done: `You supplied ${fmt(num(x))} nTZS` }; },
  withdraw: (id, s) => { const x = big(s), c = x >= D.raw.supplied ? D.raw.ctsh : x * E18 / D.raw.rate; return { approve: ['ctsh', A.pool, c], call: () => C.pool.withdraw(c), done: `You withdrew ${fmt(num(x))} nTZS` }; },
  deposit: (id, s) => { const x = big(s); return { approve: [id, A.collateralManager, x], call: () => C.pool.depositCollateral(A[id], x), done: `You deposited ${fmt(num(x))} ${META[id].sym} as collateral` }; },
  release: (id, s) => { const x = big(s); return { call: () => C.pool.withdrawCollateral(A[id], x), done: `You withdrew ${fmt(num(x))} ${META[id].sym}` }; },
  borrow: (id, s) => { const x = big(s); return { call: () => C.pool.borrow(x), done: `You borrowed ${fmt(num(x))} nTZS` }; },
  repay: (id, s) => { const x = big(s), all = x >= D.raw.debt; return { approve: ['ntzs', A.pool, all ? D.raw.debt * 101n / 100n + 1n : x], call: () => (all ? C.pool.repayAll() : C.pool.repay(x)), done: all ? 'Your loan is fully repaid' : `You repaid ${fmt(num(x))} nTZS` }; },
};
// Aave-style flow: a step list (approve, then confirm), waiting states with a transaction link, then a success screen.
async function runFlow(title, plan) {
  const steps = [];
  if (plan.approve) steps.push({ label: `Approve ${META[plan.approve[0]].sym}`, note: 'Lets the protocol move your tokens' });
  steps.push({ label: title, note: 'Confirm in your wallet' });
  const st = steps.map(() => ''); let at = 0, err = '';
  const paint = () => {
    openModal(`<h3>${title}<button class="x" id="close" aria-label="Close">×</button></h3><ol class="steps">${steps.map((x, i) => `<li class="${st[i]}"><span class="dot">${st[i] === 'done' ? '✓' : st[i] === 'fail' ? '!' : i + 1}</span><div><b>${x.label}</b><small>${x.note}</small></div></li>`).join('')}</ol><div class="err">${err}</div>${err ? '<button class="btn" id="retry">Try again</button>' : ''}`);
    if (err) $('#retry').onclick = () => runFlow(title, plan);
  };
  try {
    if (plan.approve) {
      const [key, spender, amount] = plan.approve;
      if ((await C.tok(key).allowance(me, spender)) >= amount) { st[0] = 'done'; steps[0].note = 'Already approved'; }
      else { st[0] = 'run'; paint(); const tx = await C.tok(key).approve(spender, amount); steps[0].note = 'Waiting for confirmation… ' + txLink(tx.hash); paint(); await tx.wait(); st[0] = 'done'; steps[0].note = 'Approved'; }
      at = 1;
    }
    st[at] = 'run'; paint();
    const tx = await plan.call(); steps[at].note = 'Waiting for confirmation… ' + txLink(tx.hash); paint(); await tx.wait();
    openModal(`<div class="success"><div class="tick">✓</div><h4>All done</h4><p>${plan.done}</p>${txLink(tx.hash)}</div><div style="height:14px"></div><button class="btn" id="close">Close</button>`);
    await refresh();
  } catch (e) { st[at] = 'fail'; err = friendly(e); paint(); }
}
const openModal = (html) => { $('#modal').innerHTML = html; $('#overlay').hidden = false; };
const closeModal = () => { $('#overlay').hidden = true; cur = null; };
function openAction(mode, id) {
  cur = { mode, id }; const m = META[id];
  openModal(`<h3>${TITLES[mode](m.sym)}<button class="x" id="close" aria-label="Close">×</button></h3>
  <div class="field">${icon(id)}<input id="amt" type="number" min="0" step="any" inputmode="decimal" placeholder="0.00" aria-label="Amount"></div>
  <div class="hint"><span>${BAL[mode]}: ${fmt(maxFor(mode, id))} ${m.sym}</span><button id="max">Max</button></div>
  <div class="info" id="infoBox"></div><div class="err" id="err"></div><button class="btn" id="go">${VERB[mode]} ${m.sym}</button>`);
  $('#close').onclick = closeModal; $('#amt').oninput = preview;
  $('#max').onclick = () => { $('#amt').value = maxStr(mode, id); preview(); };
  $('#go').onclick = () => { const s = $('#amt').value; runFlow(`${VERB[mode]} ${m.sym}`, PLAN[mode](id, s)); };
  $('#amt').focus(); preview();
}
function preview() {
  const { mode, id } = cur, m = META[id], x = parseFloat($('#amt').value) || 0, max = maxFor(mode, id), n = sim(mode, id, x);
  let err = '';
  if (x <= 0) err = 'Enter an amount'
  else if (x > max + 1e-9) err = mode === 'withdraw' && D.raw.supplied > D.raw.cash ? `Only ${fmt(max)} nTZS of liquidity is available right now` : `Amount is above your limit of ${fmt(max)} ${m.sym}`;
  else if (n.debt > n.cap + 1e-9) err = 'This would put your loan above its borrowing limit';
  const r = (k, v) => `<div><span>${k}</span><b>${v}</b></div>`;
  let rows = '';
  if (mode === 'supply') rows = r('You receive', fmt(x / D.price, 4) + ' cTSH') + r('Supply APY', supplyApy().toFixed(2) + '%');
  if (mode === 'withdraw') rows = r('You burn', fmt(x / D.price, 4) + ' cTSH') + r('You receive', fmt(x) + ' nTZS') + r('Pool liquidity', fmt(D.cash, 0) + ' nTZS');
  if (mode === 'deposit' || mode === 'release') rows = r('Health factor after', hfText(healthOf(n.col, n.debt))) + r('Price', fmt(D.cols[id].price, 0) + ' nTZS') + r('Collateral value', `${fmt(D.col, 0)} → ${fmt(n.col, 0)} nTZS`) + r('Borrowing limit', `${fmt(D.cap, 0)} → ${fmt(n.cap, 0)} nTZS`);
  if (mode === 'borrow') rows = r(`Upfront fee (${P.feeBps / 100}%)`, fmt(x * P.feeBps / 1e4) + ' nTZS') + r('You receive', fmt(x * (1 - P.feeBps / 1e4)) + ' nTZS') + r('Debt after', fmt(n.debt) + ' nTZS') + r('Health factor after', hfText(healthOf(n.col, n.debt))) + r('Pool rate after', `${(D.rateBps / 100).toFixed(2)}% → ${(rateAt(Math.min(1e4, (D.borrowed + x) / Math.max(D.assets, 1e-9) * 1e4)) / 100).toFixed(2)}%`);
  if (mode === 'repay') rows = r('Debt after', fmt(Math.max(0, D.debt - x)) + ' nTZS');
  $('#infoBox').innerHTML = rows; $('#err').textContent = x > 0 ? err : ''; $('#go').disabled = !!err;
}

function openContracts() {
  const scan = (ad) => (NET.explorer ? `<a href="${NET.explorer}/address/${ad}" target="_blank" rel="noopener" style="color:var(--g1)">${ad}</a>` : ad);
  const contracts = Object.entries(A).filter(([, v]) => ethers.isAddress(v)).map(([k, ad]) => `<div class="acct"><div><b>${k}</b><code>${scan(ad)}</code></div><button class="btn ghost" data-copy="${ad}">Copy</button></div>`).join('');
  openModal(`<h3>Contract addresses<button class="x" id="close" aria-label="Close">×</button></h3>
  <div class="info"><div><span>Network</span><b>${NET.chainName}</b></div><div><span>Chain ID</span><b>${NET.chainId}</b></div><div><span>RPC URL</span><b>${cfg.rpcUrl}</b></div></div>
  <b style="display:block;margin-top:14px">Deployed contracts</b>${contracts}
  <p class="note">Testnet contracts. Use a wallet that only holds test funds.</p>`);
  $('#close').onclick = closeModal;
}

async function claimFaucet() {
  if (guest) return promptConnect();
  const faucet = new ethers.Contract(A.faucet, ['function claimAll()'], signer);
  await act(() => faucet.claimAll());
}

// The Node server provides /api/config; on a plain static host the same data comes from network.json and deployments.json.
async function loadConfig() {
  try { const r = await fetch('/api/config'); if (r.ok) return await r.json(); } catch {}
  const [network, deployments] = await Promise.all([fetch('network.json').then((r) => r.json()), fetch('deployments.json').then((r) => r.json())]);
  return { rpcUrl: network.rpcUrl, network, deployments };
}

async function init() {
  cfg = await loadConfig(); NET = cfg.network || NET; A = cfg.deployments;
  if (!A.pool) { toast('Contracts are not deployed yet. Run the deploy script first.', true); return; }
  readProvider = new ethers.JsonRpcProvider(cfg.rpcUrl, NET.chainId, { staticNetwork: true }); provider = readProvider;
  if (window.ethereum) {
    walletProvider = new ethers.BrowserProvider(window.ethereum);
    window.ethereum.on('accountsChanged', () => location.reload()); window.ethereum.on('chainChanged', () => location.reload());
  }
  $('#faucetBtn').hidden = !A.faucet; $('#faucetBtn').onclick = claimFaucet;
  $('#netTag').textContent = NET.chainId === 31337 ? 'Local' : 'Testnet';
  $('#themeBtn').onclick = () => { const t = document.documentElement.dataset.theme === 'light' ? 'dark' : 'light'; document.documentElement.dataset.theme = t; try { localStorage.setItem('nexafi-theme', t); } catch {} };
  $('#menuBtn').onclick = (e) => { e.stopPropagation(); $('#menu').hidden = !$('#menu').hidden; };
  window.addEventListener('hashchange', route);
  if (NET.feedbackUrl) { $('#feedbackLink').href = NET.feedbackUrl; $('#feedbackLink').hidden = false; }
  $('#helpBtn').onclick = () => openModal(`<h3>How to test<button class="x" id="close" aria-label="Close">×</button></h3>` + $('#howtoSrc').innerHTML);
  document.addEventListener('click', (e) => { if (e.target.id === 'close') closeModal(); if (!e.target.closest('#menuBtn')) $('#menu').hidden = true; });
  $('#netBadge').textContent = NET.chainName;
  $('#contractsBtn').onclick = openContracts;
  $('#priceAsset').innerHTML = COL.map((k) => `<option value="${k}">${META[k].sym}</option>`).join('');
  $('#pauseBtn').onclick = () => act(() => C.pool.setEmergencyPause(!D.halted));
  $('#priceBtn').onclick = () => act(() => C.oracle.setPrice(A[$('#priceAsset').value], big($('#priceVal').value)));
  document.addEventListener('click', (e) => {
    const b = e.target.closest('[data-act]'); if (b && D) return guest ? promptConnect() : openAction(b.dataset.act, b.dataset.id);
    const rs = e.target.closest('[data-resume]'); if (rs && D) return act(() => C.oracle.resume(A[rs.dataset.resume]));
    const go = e.target.closest('[data-go]'); if (go) { location.hash = go.dataset.go; return; }
    const l = e.target.closest('[data-liq]'); if (l && D) return guest ? promptConnect() : openLiquidate(l.dataset.liq);
    const c = e.target.closest('[data-copy]');
    if (c) { try { navigator.clipboard.writeText(c.dataset.copy).then(() => toast('Address copied'), () => toast('Copy blocked, select the address instead')); } catch { toast('Copy blocked, select the address instead'); } }
    if (e.target.id === 'overlay') closeModal();
  });
  document.addEventListener('keydown', (e) => { if (e.key === 'Escape') closeModal(); });
  let poller = null;
  const startPolling = () => { if (!poller) poller = setInterval(() => { if ($('#overlay').hidden) refresh(); }, 60000); if (!window.debtTick) window.debtTick = setInterval(() => { if (D && !isAdmin && !guest) renderDebtDetails(); }, 15000); };
  const start = async () => { await connect(); startPolling(); };
  $('#connectBtn').onclick = () => start().catch((e) => toast(friendly(e), true));
  // Everyone sees the public markets first; a wallet that is already authorised connects straight away.
  await bootstrap(readProvider, ethers.ZeroAddress); startPolling();
  if (!walletProvider) $('#guestNote').innerHTML = noWalletText();
  else if ((await walletProvider.send('eth_accounts', [])).length) await start();
}
init().catch((e) => toast(friendly(e), true));
