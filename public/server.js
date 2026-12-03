// NexaFi static server + /api/config (RPC url and deployed addresses).
const http = require('http'), fs = require('fs'), path = require('path');
const root = __dirname; // this file lives in public/ next to the UI files
const PORT = process.env.PORT || 4000;
// NEXAFI_LOCAL=1 (npm run start:local) serves the private Anvil rehearsal deployment from public/local/ instead of the Base Sepolia files.
const LOCAL = process.env.NEXAFI_LOCAL === '1';
const dataDir = LOCAL ? path.join(root, 'local') : root;
const network = () => { // network.json holds the Base Sepolia settings (or the local Anvil settings in local mode)
  let net = LOCAL ? { chainName: 'Local Anvil', chainId: 31337, rpcUrl: 'http://127.0.0.1:8545', explorer: '' } : { chainName: 'Base Sepolia', chainId: 84532, rpcUrl: 'https://sepolia.base.org', explorer: 'https://sepolia.basescan.org' };
  try { net = JSON.parse(fs.readFileSync(path.join(dataDir, 'network.json'), 'utf8')); } catch {}
  if (process.env.RPC_URL) net.rpcUrl = process.env.RPC_URL;
  return net;
};
const types = { '.html': 'text/html', '.css': 'text/css', '.js': 'text/javascript', '.json': 'application/json', '.png': 'image/png', '.svg': 'image/svg+xml', '.jpg': 'image/jpeg', '.webp': 'image/webp' };
http.createServer((req, res) => {
  const urlPath = decodeURIComponent(req.url.split('?')[0]);
  if (urlPath === '/api/config') {
    try {
      const deployments = JSON.parse(fs.readFileSync(path.join(dataDir, 'deployments.json'), 'utf8'));
      if (!deployments.pool) throw new Error('not deployed');
      res.writeHead(200, { 'Content-Type': 'application/json' });
      const net = network();
      return res.end(JSON.stringify({ rpcUrl: net.rpcUrl, network: net, deployments }));
    } catch { res.writeHead(500); return res.end(LOCAL ? 'Run script/DeployLocal.s.sol against Anvil first.' : 'Run the forge deploy script first.'); }
  }
  if (urlPath === '/vendor/ethers.umd.min.js') { // served locally so the UI works without internet
    const local = [path.join(root, 'vendor', 'ethers.umd.min.js'), path.join(root, '..', 'node_modules', 'ethers', 'dist', 'ethers.umd.min.js')].find((f) => fs.existsSync(f));
    if (!local) { res.writeHead(404); return res.end('ethers is missing: run "npm install" once while online.'); }
    res.writeHead(200, { 'Content-Type': 'text/javascript' });
    return fs.createReadStream(local).pipe(res);
  }
  const file = path.join(root, urlPath === '/' ? 'index.html' : urlPath);
  if (!file.startsWith(root) || path.basename(file) === 'server.js' || !fs.existsSync(file) || fs.statSync(file).isDirectory()) { res.writeHead(404); return res.end('Not found'); }
  res.writeHead(200, { 'Content-Type': types[path.extname(file)] || 'text/plain' });
  fs.createReadStream(file).pipe(res);
}).listen(PORT, () => console.log(`NexaFi on http://localhost:${PORT}${LOCAL ? ' (LOCAL Anvil rehearsal, chain 31337)' : ''}`));
