const express = require('express');
const https = require('https');
const fetch = require('node-fetch');
const { X509Source } = require('@spiffe/spiffe-workload-api');

const app = express();
app.use(express.json());

const BACKEND_URL = process.env.BACKEND_URL || 'https://backend.demo.svc.cluster.local:8443';
const TRUST_DOMAIN = process.env.TRUST_DOMAIN || 'prod.spiffe-tutorial.io';
const BACKEND_SPIFFE_ID = `spiffe://${TRUST_DOMAIN}/ns/demo/sa/backend`;
const SOCKET_PATH = process.env.SPIFFE_ENDPOINT_SOCKET || '/run/spire/sockets/agent.sock';

let x509Source = null;

async function initSpiffe() {
  console.log(`Connecting to SPIRE Agent at ${SOCKET_PATH}...`);
  x509Source = await X509Source.create({ socketPath: SOCKET_PATH });
  const myId = x509Source.svids[0]?.id;
  console.log(`✅ Got SVID: ${myId}`);
  x509Source.on('update', () => console.log(`🔄 SVID rotated!`));
}

function createMtlsAgent() {
  const svid = x509Source.svids[0];
  const bundle = x509Source.bundles.get(TRUST_DOMAIN);
  return new https.Agent({
    cert: svid.certificates.map(c => c.export()).join('\n'),
    key: svid.privateKey.export({ type: 'pkcs8', format: 'pem' }),
    ca: bundle.x509Authorities.map(a => a.export()).join('\n'),
    checkServerIdentity: (hostname, cert) => {
      const san = cert.subjectaltname || '';
      const match = san.match(/URI:spiffe:\/\/[^,]+/);
      if (!match) return new Error('No SPIFFE ID in server cert');
      const peerId = match[0].replace('URI:', '');
      if (peerId !== BACKEND_SPIFFE_ID) return new Error(`Unexpected SPIFFE ID: ${peerId}`);
      console.log(`✅ Server verified: ${peerId}`);
    }
  });
}

app.get('/health', (req, res) => res.json({ status: 'healthy', spiffeId: x509Source?.svids[0]?.id }));

app.get('/my-identity', (req, res) => {
  if (!x509Source) return res.status(503).json({ error: 'SPIFFE not initialized' });
  const svid = x509Source.svids[0];
  res.json({ spiffeId: svid?.id, expiresAt: svid?.expiresAt });
});

app.get('/orders', async (req, res) => {
  if (!x509Source) return res.status(503).json({ error: 'SPIFFE not initialized' });
  try {
    const agent = createMtlsAgent();
    const response = await fetch(`${BACKEND_URL}/orders`, { agent });
    if (!response.ok) throw new Error(`Backend returned ${response.status}`);
    const orders = await response.json();
    res.json({ source: 'frontend', mySpiffeId: x509Source.svids[0]?.id, orders });
  } catch (err) {
    res.status(502).json({ error: 'Failed to call backend', details: err.message });
  }
});

const PORT = process.env.PORT || 3000;
initSpiffe().then(() => app.listen(PORT, () => console.log(`Frontend on port ${PORT}`))).catch(err => { console.error(err); process.exit(1); });
