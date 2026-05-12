const express = require('express');
const https = require('https');
const { X509Source } = require('@spiffe/spiffe-workload-api');

const app = express();
app.use(express.json());

const TRUST_DOMAIN = process.env.TRUST_DOMAIN || 'prod.spiffe-tutorial.io';
const FRONTEND_SPIFFE_ID = `spiffe://${TRUST_DOMAIN}/ns/demo/sa/frontend`;
const SOCKET_PATH = process.env.SPIFFE_ENDPOINT_SOCKET || '/run/spire/sockets/agent.sock';
const PORT = parseInt(process.env.PORT || '8443');

let x509Source = null;

async function initSpiffe() {
  x509Source = await X509Source.create({ socketPath: SOCKET_PATH });
  console.log(`✅ Got SVID: ${x509Source.svids[0]?.id}`);
  x509Source.on('update', () => { console.log('🔄 SVID rotated, restarting TLS server...'); restartTlsServer(); });
}

function requireSpiffeId(allowedIds) {
  return (req, res, next) => {
    const cert = req.socket.getPeerCertificate();
    if (!cert?.subjectaltname) return res.status(401).json({ error: 'Client certificate required' });
    const match = cert.subjectaltname.match(/URI:spiffe:\/\/[^,]+/);
    if (!match) return res.status(401).json({ error: 'No SPIFFE ID in client cert' });
    const clientId = match[0].replace('URI:', '');
    req.clientSpiffeId = clientId;
    if (allowedIds.length && !allowedIds.includes(clientId)) return res.status(403).json({ error: 'Forbidden', clientId });
    console.log(`✅ Authenticated: ${clientId}`);
    next();
  };
}

app.get('/health', (req, res) => res.json({ status: 'healthy', spiffeId: x509Source?.svids[0]?.id }));
app.get('/orders', requireSpiffeId([FRONTEND_SPIFFE_ID]), (req, res) => {
  res.json([{ id: 'ORD-001', item: 'Widget', qty: 5, status: 'shipped' }, { id: 'ORD-002', item: 'Gadget', qty: 2, status: 'pending' }]);
});

let httpsServer = null;

function startTlsServer() {
  const svid = x509Source.svids[0];
  const bundle = x509Source.bundles.get(TRUST_DOMAIN);
  httpsServer = https.createServer({
    cert: svid.certificates.map(c => c.export()).join('\n'),
    key: svid.privateKey.export({ type: 'pkcs8', format: 'pem' }),
    ca: bundle.x509Authorities.map(a => a.export()).join('\n'),
    requestCert: true,
    rejectUnauthorized: true
  }, app);
  httpsServer.listen(PORT, () => console.log(`Backend mTLS server on port ${PORT}`));
}

function restartTlsServer() {
  if (httpsServer) httpsServer.close(() => startTlsServer());
}

initSpiffe().then(startTlsServer).catch(err => { console.error(err); process.exit(1); });
