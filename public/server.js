// NexaFi static server + /api/config (RPC url and deployed addresses).
const http = require('http'), fs = require('fs'), path = require('path');
const root = __dirname; // this file lives in public/ next to the UI files
const PORT = process.env.PORT || 4000;
const network = () => { // network.json holds the Base Sepolia settings
  let net = { chainName: 'Base Sepolia', chainId: 84532, rpcUrl: 'https://sepolia.base.org', explorer: 'https://sepolia.basescan.org' };
  try { net = JSON.parse(fs.readFileSync(path.join(root, 'network.json'), 'utf8')); } catch {}
  if (process.env.RPC_URL) net.rpcUrl = process.env.RPC_URL;
  return net;
};
const types = { '.html': 'text/html', '.css': 'text/css', '.js': 'text/javascript', '.json': 'application/json', '.png': 'image/png', '.svg': 'image/svg+xml', '.jpg': 'image/jpeg', '.webp': 'image/webp' };
http.createServer((req, res) => {
  const urlPath = decodeURIComponent(req.url.split('?')[0]);
  if (urlPath === '/api/config') {
    try {
      const deployments = JSON.parse(fs.readFileSync(path.join(root, 'deployments.json'), 'utf8'));
      if (!deployments.pool) throw new Error('not deployed');
      res.writeHead(200, { 'Content-Type': 'application/json' });
      const net = network();
      return res.end(JSON.stringify({ rpcUrl: net.rpcUrl, network: net, deployments }));
    } catch { res.writeHead(500); return res.end('Run the forge deploy script first.'); }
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
}).listen(PORT, () => console.log(`NexaFi on http://localhost:${PORT}`));
