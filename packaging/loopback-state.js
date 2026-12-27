// CI only: a machine already "connected" to a loopback coordinator, so installing
// a real package never asks the live site for a code.
const { mkdirSync, writeFileSync } = require('node:fs');
const { dirname } = require('node:path');
const path = process.argv[2];
if (!path) throw new Error('state path required');
mkdirSync(dirname(path), { recursive: true });
writeFileSync(path, JSON.stringify({
  version: 1, coordinator_url: 'http://127.0.0.1:1', machine_id: 'test', machine_name: 'test',
  seed_b64: Buffer.from('0123456789abcdef0123456789abcdef').toString('base64'),
  seq: 0, active_leases: [], pending_reports: [],
}));
