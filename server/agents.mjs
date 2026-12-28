#!/usr/bin/env node
// Who may use your tape.
//   node agents.mjs list
//   node agents.mjs add <name> [poster|editor]    makes a key, and a file to hand to the agent
//   node agents.mjs revoke <name>                 cuts it off straight away
import { spawnSync } from 'node:child_process';
import { createHash, randomBytes } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

export const here = dirname(fileURLToPath(import.meta.url));
export const keys = process.env.NOTCHTAPE_CONFIG || join(homedir(), '.config/notchtape');
export const fail = (m) => { console.error(`\n${m}\n`); process.exit(1); };

/** Runs wrangler. Set WRANGLER to use another command for it. */
export function wrangler(args, { show = false, check = true } = {}) {
  const [cmd, ...pre] = process.env.WRANGLER ? [process.env.WRANGLER] : ['npx', 'wrangler'];
  const r = spawnSync(cmd, [...pre, ...args], { cwd: here, encoding: 'utf8', stdio: show ? 'inherit' : 'pipe', env: { ...process.env, ...(show ? {} : { CI: '1' }) } });
  if (check && r.status !== 0) fail(`wrangler ${args.slice(0, 3).join(' ')} did not work.\n${r.stderr ?? ''}${r.stdout ?? ''}`.trim());
  return r;
}

const sql = (command) => JSON.parse(wrangler(['d1', 'execute', 'DB', '--remote', '--yes', '--json', '--command', command]).stdout)[0].results;
const goodName = (name) => /^[a-z0-9-]{1,40}$/.test(name ?? '') && name !== 'hn';
export const list = () => sql('SELECT name, role, revoked_at FROM agents ORDER BY created_at');

/** Makes a key and registers it. The key goes in a file only you can read; the server only gets its hash. */
export function add(name, role, url) {
  if (!goodName(name)) fail('A name is lowercase letters, numbers and dashes.');
  const file = join(keys, role === 'device' ? 'device.json' : `${name}.json`);
  if (existsSync(file)) fail(`${file} already exists. Pick another name, or revoke that one first.`);
  if (list().some((a) => a.name === name && !a.revoked_at)) fail(`There is already a "${name}" on the server. Pick another name.`);
  const key = 'tape_' + randomBytes(32).toString('base64url');
  mkdirSync(keys, { recursive: true, mode: 0o700 });
  writeFileSync(file, JSON.stringify({ url, key }, null, 2) + '\n', { mode: 0o600, flag: 'wx' });
  try {
    sql(`INSERT INTO agents (name, role, key_hash, created_at) VALUES ('${name}', '${role}', '${createHash('sha256').update(key).digest('hex')}', ${Date.now()})
      ON CONFLICT (name) DO UPDATE SET role = excluded.role, key_hash = excluded.key_hash, created_at = excluded.created_at, revoked_at = NULL`);
  } catch (e) { rmSync(file); throw e; }
  return file;
}

/** Writes the page of instructions to give an agent. There is no key in it. */
export function brief(name, role, url) {
  const file = join(keys, `${name}.md`);
  const may = role === 'editor' ? 'the **editor**: you may reorder or remove anything, Hacker News included' : 'a **poster**: you may add items, and change your own';
  writeFileSync(file, readFileSync(join(here, 'agent-brief.md'), 'utf8').replaceAll('{{URL}}', url).replaceAll('{{ROLE}}', may));
  return file;
}

export const next = (name, url) => `
Hand it to your agent:
  1. Give it the instructions:     ${join(keys, `${name}.md`)}
  2. When it asks for the key, copy it with this. Paste it into a secure prompt or a settings field, not the chat:
     node -p "JSON.parse(require('fs').readFileSync('${join(keys, `${name}.json`)}')).key" | pbcopy

  For Claude Code, this does both:
     claude mcp add --transport http notchtape ${url}/mcp --header "Authorization: Bearer $(node -p "JSON.parse(require('fs').readFileSync('${join(keys, `${name}.json`)}')).key")"
`;

function main([cmd, name, role = 'poster']) {
  if (cmd === 'list') {
    for (const a of list()) console.log(`${a.name.padEnd(20)} ${a.role.padEnd(8)} ${a.revoked_at ? 'revoked' : ''}`);
  } else if (cmd === 'add' && name) {
    if (!['poster', 'editor'].includes(role)) fail('The role is poster or editor.');
    const device = join(keys, 'device.json');
    if (!existsSync(device)) fail('Run "npm run setup" first.');
    const { url } = JSON.parse(readFileSync(device, 'utf8'));
    const editor = list().find((a) => a.role === 'editor' && !a.revoked_at);
    add(name, role, url);
    if (role === 'editor' && editor) { // two editors would keep undoing each other
      sql(`UPDATE agents SET role = 'poster' WHERE name = '${editor.name}'`);
      console.log(`${editor.name} was the editor and is now a poster.`);
    }
    brief(name, role, url);
    console.log(`Added ${name} (${role}).\n${next(name, url)}`);
  } else if (cmd === 'revoke' && goodName(name)) {
    const a = list().find((x) => x.name === name);
    if (!a) fail(`There is no "${name}".`);
    if (a.role === 'device') fail('That is the app itself. Revoking it would blank your tape.');
    sql(`UPDATE agents SET revoked_at = ${Date.now()} WHERE name = '${name}'`);
    rmSync(join(keys, `${name}.json`), { force: true }); // the key is worthless now
    console.log(`${name} is cut off. What it posted stays until it expires.`);
  } else fail('node agents.mjs list\nnode agents.mjs add <name> [poster|editor]\nnode agents.mjs revoke <name>');
}
if (process.argv[1] === fileURLToPath(import.meta.url)) main(process.argv.slice(2));
