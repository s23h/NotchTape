#!/usr/bin/env node
// Makes a key and prints the SQL that registers it, so the key itself never reaches the server's logs.
//   node key.mjs <name> <poster|editor|device> <file to save the key in> <server url>
import { createHash, randomBytes } from 'node:crypto';
import { mkdirSync, writeFileSync } from 'node:fs';
import { dirname } from 'node:path';

const [name, role, file, url] = process.argv.slice(2);
if (!/^[a-z0-9-]{1,40}$/.test(name ?? '') || name === 'hn' || !['poster', 'editor', 'device'].includes(role) || !file || !/^https:\/\//.test(url ?? '')) {
  console.error('node key.mjs <name> <poster|editor|device> <file> <https url>'); process.exit(2);
}
const key = 'tape_' + randomBytes(32).toString('base64url');
mkdirSync(dirname(file), { recursive: true });
writeFileSync(file, JSON.stringify({ url, key }, null, 2) + '\n', { mode: 0o600, flag: 'wx' });
console.log(`INSERT INTO agents (name, role, key_hash, created_at) VALUES ('${name}', '${role}', '${createHash('sha256').update(key).digest('hex')}', ${Date.now()});`);
