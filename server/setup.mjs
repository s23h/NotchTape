#!/usr/bin/env node
// Puts your own tape server on your own Cloudflare account, and connects this Mac to it. Safe to run again.
//   npm run setup
//   npm run setup -- --domain tape.example.com     on a domain you have in Cloudflare
//   npm run setup -- --agent muse                  what to call your first agent
//   npm run setup -- --account <id>                if your login has more than one account
import { existsSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { parseArgs } from 'node:util';
import { add, brief, fail, here, keys, list, next, wrangler } from './agents.mjs';

if (Number(process.versions.node.split('.')[0]) < 22) fail(`This needs Node 22 or later. You have ${process.versions.node}.`);
const s = { type: 'string' };
const { values: o } = parseArgs({ options: { domain: s, account: s, agent: { ...s, default: 'agent' }, name: { ...s, default: 'notchtape' } } });
if (o.domain && !/^([a-z0-9-]+\.)+[a-z]{2,}$/.test(o.domain)) fail('--domain should look like tape.example.com.');
const step = (m) => console.log(`• ${m}`);
const config = join(here, 'wrangler.jsonc'), device = join(keys, 'device.json');

step('Checking your Cloudflare sign-in');
let who = wrangler(['whoami', '--json'], { check: false });
if (who.status !== 0) {
  wrangler(['login'], { show: true });
  who = wrangler(['whoami', '--json']);
}

if (existsSync(config)) step('Using the wrangler.jsonc that is already here');
else {
  const { accounts } = JSON.parse(who.stdout);
  const account = o.account ? accounts.find((a) => a.id === o.account) : accounts.length === 1 && accounts[0];
  if (!account) fail(`Which account? Run again with --account and one of these:\n${accounts.map((a) => `  ${a.id}  ${a.name}`).join('\n')}`);
  const base = JSON.parse(readFileSync(join(here, 'wrangler.example.jsonc'), 'utf8'));
  const { routes, d1_databases: [db], ...rest } = base;
  const made = {
    ...rest, name: o.name, account_id: account.id,
    ...(o.domain ? { routes: [{ pattern: o.domain, custom_domain: true }], workers_dev: false } : { workers_dev: true }),
  };
  const save = (id) => writeFileSync(config, JSON.stringify({ ...made, d1_databases: [{ ...db, database_name: o.name, database_id: id }] }, null, 2) + '\n');
  step('Finding or making the database');
  save('pending'); // so that wrangler knows which account to ask
  const find = () => JSON.parse(wrangler(['d1', 'list', '--json']).stdout).find((d) => d.name === o.name)?.uuid;
  let id = find();
  if (!id) { wrangler(['d1', 'create', o.name]); id = find(); }
  if (!id) fail('The database was not made. Delete wrangler.jsonc and try again.');
  save(id);
}

step('Preparing the database');
wrangler(['d1', 'migrations', 'apply', 'DB', '--remote']);
step('Putting the server up');
const { routes } = JSON.parse(readFileSync(config, 'utf8'));
const out = wrangler(['deploy']).stdout;
const url = routes ? `https://${routes[0].pattern}` : /https:\/\/[\w.-]+\.workers\.dev/.exec(out)?.[0];
if (!url) fail(`The server is up, but its address was not in the output:\n${out}`);

step('Making keys');
if (existsSync(device)) {
  if (JSON.parse(readFileSync(device, 'utf8')).url !== url) fail(`${device} points to another server. Move it away to connect this Mac to ${url}.`);
} else add('mac', 'device', url);
const agent = join(keys, `${o.agent}.json`), others = list().filter((a) => a.role !== 'device' && !a.revoked_at);
if (!others.length) add(o.agent, 'editor', url);
if (existsSync(agent)) brief(o.agent, others.find((a) => a.name === o.agent)?.role ?? 'editor', url);

step('Waiting for it to answer');
const { key } = JSON.parse(readFileSync(device, 'utf8'));
for (let i = 0, good = 0; ; i++) { // a new address can come and go for a moment
  const code = await fetch(`${url}/v1/tape`, { headers: { Authorization: `Bearer ${key}` } }).then((r) => r.status, () => 0);
  good = code === 200 ? good + 1 : 0;
  if (good === 3) break;
  if (i === 40) fail(`${url} is not answering yet (${code}). A new address can take a few minutes. Run this again.`);
  await new Promise((r) => setTimeout(r, code === 200 ? 500 : 3000));
}
console.log(`\nYour tape is at ${url}\nQuit and reopen NotchTape to connect it. Hacker News arrives within about 15 minutes.`);
if (existsSync(agent)) console.log(next(o.agent, url));
