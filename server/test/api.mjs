// Runs the server locally with an empty database and checks what agents, the editor and the app can each do.
import { spawn, execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test, { after, before } from 'node:test';
import assert from 'node:assert/strict';
import { Client, StreamableHTTPClientTransport } from '@modelcontextprotocol/client';

const dir = mkdtempSync(join(tmpdir(), 'tape-')), port = 8799, base = `http://127.0.0.1:${port}`;
const keys = Object.fromEntries(['claude', 'muse', 'boss', 'mac', 'gone', 'spam'].map((n) => [n, 'tape_' + n.padEnd(43, 'x')]));
const wr = (...a) => ['wrangler', ...a, '--persist-to', dir];
let server;

const call = async (who, method, path, body) => {
  const r = await fetch(base + path, { method, headers: who ? { Authorization: `Bearer ${keys[who] ?? who}` } : {}, body: body && JSON.stringify(body) });
  return { status: r.status, ...(await r.json()) };
};
const post = (who, body) => call(who, 'POST', '/v1/items', body);
const curate = (who, ...ops) => call(who, 'POST', '/v1/curate', { ops });
let n = 0;
const event = (item, type, extra) => call('mac', 'POST', '/v1/events', { events: [{ id: `e${n++}`, item, type, ...extra }] });
const tape = async () => (await call('mac', 'GET', '/v1/tape')).items;

before(async () => {
  const row = (name, role, gone = 'NULL') => `('${name}','${role}','${createHash('sha256').update(keys[name]).digest('hex')}',0,${gone})`;
  const old = Date.now() - 8 * 864e5;
  writeFileSync(join(dir, 'seed.sql'), `INSERT INTO agents (name, role, key_hash, created_at, revoked_at) VALUES ${[row('claude', 'poster'), row('muse', 'poster'), row('boss', 'editor'), row('mac', 'device'), row('gone', 'editor', 1), row('spam', 'poster')].join(',')};
    INSERT INTO items (id, source, key, text, kind, expires_at, created_at, updated_at) VALUES ('stale','claude','stale','Old','glance',${old},${old},${old});
    INSERT INTO events (id, item_id, type, at) VALUES ('stale-e','stale','shown',${old});`);
  execFileSync('npx', wr('d1', 'migrations', 'apply', 'DB', '--local'), { stdio: 'pipe', env: { ...process.env, CI: '1' } });
  execFileSync('npx', wr('d1', 'execute', 'DB', '--local', '--file', join(dir, 'seed.sql')), { stdio: 'pipe' });
  server = spawn('npx', wr('dev', '--port', String(port), '--test-scheduled', '--upstream-protocol', 'https'), { stdio: 'pipe', detached: true });
  let log = ''; for (const s of [server.stdout, server.stderr]) s.on('data', (d) => { log += d; });
  for (let i = 0; ; i++) { try { await fetch(base); break; } catch { if (i > 120) throw new Error('Server did not start\n' + log); await new Promise((r) => setTimeout(r, 250)); } }
});
after(() => { try { process.kill(-server.pid); } catch {} rmSync(dir, { recursive: true, force: true }); });

test('keys and roles', async () => {
  assert.equal((await call(null, 'GET', '/v1/tape')).status, 401);
  assert.equal((await call('tape_' + 'z'.repeat(43), 'GET', '/v1/tape')).status, 401);
  assert.equal((await call('gone', 'GET', '/v1/tape')).status, 401);
  assert.equal((await post('mac', { text: 'hi' })).status, 403);
  assert.equal((await call('claude', 'POST', '/v1/events', { events: [] })).status, 403);
  assert.equal((await call('mac', 'GET', '/v1/nope')).status, 404);
});

test('rejects bad input', async () => {
  for (const bad of [{}, { text: ' ' }, { text: 'x'.repeat(141) }, { text: 'a', url: 'javascript:alert(1)' }, { text: 'a', url: 'file:///etc/passwd' },
    { text: 'a', expires: '2020-01-01T00:00:00Z' }, { text: 'a', expires: '30d' }, { text: 'a', expires: '2027-01-01T00:00:00' }, { text: 'a', explore: 'yes' },
    { text: 'a', showAfter: '3h', expires: '1h' }, { items: [] }, { items: [{ text: 'a', key: 'k' }, { text: 'b', key: 'k' }] }])
    assert.equal((await post('claude', bad)).status, 400, JSON.stringify(bad));
  assert.equal((await post('claude', { text: 'x'.repeat(70_000) })).status, 413);
  assert.equal((await tape()).length, 0);
});

test('post, repost under the same key, and hold back until later', async () => {
  const a = (await post('claude', { text: 'One\nline\u202E', key: 'k1', url: 'https://example.com/a', topic: 'Textiles', explore: true })).items[0];
  assert.deepEqual([a.text, a.kind, a.topic, a.explore, a.lane], ['One line', 'read', 'textiles', true, 'lead']);
  const b = (await post('claude', { text: 'Reworded', key: 'k1' })).items[0];
  assert.equal(b.id, a.id);
  const later = (await post('claude', { text: 'Later', showAfter: '2h' })).items[0];
  assert.deepEqual((await tape()).map((i) => i.text), ['Reworded']);
  assert.deepEqual((await call('claude', 'GET', '/v1/items?state=queued')).items.map((i) => i.id), [later.id]);
  await curate('claude', { op: 'remove', id: a.id }, { op: 'remove', id: later.id });
  assert.equal((await tape()).length, 0);
});

test('only the editor changes other agents\' items, and a batch is all or nothing', async () => {
  const [a, b] = (await post('claude', { items: [{ text: 'A' }, { text: 'B' }] })).items;
  assert.equal((await curate('muse', { op: 'remove', id: a.id })).status, 403);
  assert.equal((await curate('boss', { op: 'remove', id: a.id }, { op: 'remove', id: 'missing' })).status, 404);
  assert.equal((await tape()).length, 2);
  assert.equal((await curate('boss', { op: 'rank', id: b.id, rank: 1 }, { op: 'rank', id: a.id, rank: 2 }, { op: 'edit', id: a.id, text: 'A2' })).applied, 3);
  assert.deepEqual((await tape()).map((i) => i.text), ['B', 'A2']);
  await curate('boss', { op: 'pin', id: a.id });
  assert.deepEqual((await tape()).map((i) => i.text), ['A2', 'B']);
  await curate('boss', { op: 'snooze', id: a.id, until: '2d' });
  assert.deepEqual((await tape()).map((i) => i.text), ['B']);
  await curate('boss', { op: 'remove', id: a.id }, { op: 'remove', id: b.id });
});

test('clicks finish "read" items, "less" is final, and feedback adds up', async () => {
  const [read, glance, dull] = (await post('claude', { items: [
    { text: 'Read me', key: 'r', url: 'https://example.com/', explore: true, topic: 'bees' }, { text: 'Just know', url: 'https://example.com/', kind: 'glance' }, { text: 'Dull', key: 'd' }] })).items;
  const shown = { id: 'same', item: read.id, type: 'shown', n: 3, ms: 18_000 };
  for (let i = 0; i < 2; i++) await call('mac', 'POST', '/v1/events', { events: [shown] });   // a retry
  await event(read.id, 'clicked', { ms: 2500 }); await event(glance.id, 'clicked', { ms: 900 }); await event(dull.id, 'less'); await event('missing', 'shown');
  assert.deepEqual((await tape()).map((i) => i.text), ['Just know']);

  await post('claude', { items: [{ text: 'Read me', key: 'r', url: 'https://example.com/' , explore: true, topic: 'bees' }, { text: 'Dull again', key: 'd' }] });
  assert.deepEqual((await tape()).map((i) => i.text), ['Just know']);
  assert.equal((await curate('boss', { op: 'restore', id: dull.id })).status, 409);

  const f = await call('boss', 'GET', '/v1/feedback'), r = f.items.find((i) => i.id === read.id);
  assert.deepEqual([r.shown, r.secondsOnScreen, r.clicked, r.secondsToClick], [3, 18, 1, 2.5]);
  assert.deepEqual([f.explore.items, f.explore.clicked, f.familiar.items, f.familiar.less, f.topics.bees.clicked], [1, 1, 2, 1, 1]);
  await post('claude', { text: 'Read me, part two', key: 'r', url: 'https://example.com/' });
  assert.ok((await tape()).some((i) => i.text === 'Read me, part two'));
});

test('private items stay between the agent that posted them and the app', async () => {
  const i = (await post('claude', { text: 'From Slack', key: 'p', private: true })).items[0];
  await event(i.id, 'hovered');
  assert.ok((await tape()).some((x) => x.id === i.id));
  for (const [who, sees] of [['claude', true], ['muse', false], ['boss', false]])
    for (const path of ['/v1/tape', '/v1/items?state=all', '/v1/feedback'])
      assert.equal(JSON.stringify(await call(who, 'GET', path)).includes('From Slack'), sees, `${who} ${path}`);
  const r = await curate('boss', { op: 'edit', id: i.id, text: 'x' });
  assert.equal(r.status, 404); assert.ok(!JSON.stringify(r).includes('Slack'));
  await curate('claude', { op: 'remove', id: i.id });
});

test('posting and removing over and over is capped', async () => {
  let last;
  for (let i = 0; i < 11; i++) { last = await post('spam', { items: Array.from({ length: 20 }, (_, n) => ({ text: `s${n}` })) }); if (last.status !== 200) break; await curate('spam', ...last.items.map((x) => ({ op: 'remove', id: x.id }))); }
  assert.equal(last.status, 429); assert.match(last.error, /a day/);
});

test('web pages cannot call it', async () => {
  const r = await fetch(base + '/v1/tape', { headers: { Origin: 'https://evil.example', Authorization: `Bearer ${keys.mac}` } });
  assert.equal(r.status, 403); assert.equal(r.headers.get('access-control-allow-origin'), null);
});

test('long reads', async () => {
  assert.equal((await post('claude', { text: 'No link', slot: 'long' })).status, 400);
  assert.equal((await post('claude', { text: 'Bad', slot: 'long', url: 'https://example.com/', minutes: 1.5 })).status, 400);
  const i = (await post('claude', { text: 'Looms', slot: 'long', url: 'https://example.com/looms', site: 'Quarterly', minutes: 18 })).items[0];
  assert.deepEqual([i.slot, i.site, i.minutes, i.lane], ['long', 'Quarterly', 18, 'lead']);
  assert.ok(Date.parse(i.expires) - Date.now() > 2.9 * 864e5);
});

test('the guide is open, and says nothing else is', async () => {
  const r = await fetch(base + '/');
  assert.equal(r.status, 200); assert.match(await r.text(), /for discovery/);
  assert.equal((await fetch(base + '/mcp', { method: 'POST' })).status, 401);
  assert.equal((await fetch(base + '/mcp', { method: 'POST', headers: { Origin: 'https://evil.example', Authorization: `Bearer ${keys.boss}` } })).status, 403);
});

test('an oversized MCP request is refused, with or without a declared length', async () => {
  const big = JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'tools/list', params: { x: 'x'.repeat(200_000) } });
  const headers = { Authorization: `Bearer ${keys.boss}`, 'Content-Type': 'application/json', Accept: 'application/json, text/event-stream' };
  assert.equal((await fetch(base + '/mcp', { method: 'POST', headers, body: big })).status, 413);
  assert.equal((await fetch(base + '/mcp', { method: 'POST', headers, body: new Blob([big]).stream(), duplex: 'half' })).status, 413);
});

test('MCP, current and older clients', async () => {
  const connect = async (who) => { const c = new Client({ name: 't', version: '1' }); await c.connect(new StreamableHTTPClientTransport(new URL(base + '/mcp'), { requestInit: { headers: { Authorization: `Bearer ${keys[who]}` } } })); return c; };
  const c = await connect('boss'), data = (r) => JSON.parse(r.content[0].text);
  assert.deepEqual((await c.listTools()).tools.map((t) => t.name).sort(), ['change_settings', 'curate_items', 'get_feedback', 'get_settings', 'list_items', 'post_items']);
  const made = data(await c.callTool({ name: 'post_items', arguments: { items: [{ text: 'Via MCP', slot: 'long', url: 'https://example.com/m' }] } })).items[0];
  assert.equal(made.source, 'boss');
  assert.equal(data(await c.callTool({ name: 'curate_items', arguments: { ops: [{ op: 'remove', id: made.id }] } })).applied, 1);
  assert.ok(data(await c.callTool({ name: 'list_items', arguments: { state: 'past' } })).items.some((i) => i.id === made.id));
  assert.equal(data(await c.callTool({ name: 'get_feedback', arguments: {} })).days, 7);
  assert.equal(data(await c.callTool({ name: 'change_settings', arguments: { longSeconds: 90 } })).longSeconds, 90);
  const bad = await c.callTool({ name: 'post_items', arguments: { items: [{ text: 'x', slot: 'long' }] } });
  assert.ok(bad.isError); assert.match(bad.content[0].text, /needs a url/);
  await c.close();
  const mac = await connect('mac');
  assert.ok((await mac.callTool({ name: 'post_items', arguments: { items: [{ text: 'x' }] } })).isError);
  await mac.close();

  const r = await fetch(base + '/mcp', { method: 'POST', headers: { Authorization: `Bearer ${keys.boss}`, 'Content-Type': 'application/json', Accept: 'application/json, text/event-stream' },
    body: JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'initialize', params: { protocolVersion: '2025-06-18', capabilities: {}, clientInfo: { name: 'old', version: '1' } } }) });
  assert.equal(r.status, 200); assert.match(await r.text(), /"protocolVersion":"2025-06-18"/);
});

test('settings: the editor and the app can change them, until the reader locks them', async () => {
  const patch = (who, b) => call(who, 'PATCH', '/v1/settings', b);
  assert.equal((await patch('claude', { stockMove: 5 })).status, 403);
  let r = await patch('boss', { stocks: ['nvda', 'BP.L', 'NVDA'], stockMove: 5.04, quiet: { from: '20:30', to: '08:00' } });
  assert.deepEqual([r.stocks, r.stockMove, r.quiet, r.indexMove, r.changedBy], [['NVDA', 'BP.L'], 5, { from: '20:30', to: '08:00' }, 2, 'boss']);
  r = await patch('mac', { quiet: null });
  assert.deepEqual([r.quiet, r.stocks, r.changedBy], [null, ['NVDA', 'BP.L'], 'mac']);
  for (const bad of [{}, { nope: 1 }, { __proto__x: 1 }, { stocks: ['../x'] }, { stocks: ['A/B'] }, { stocks: 'NVDA' }, { stockMove: -1 }, { stockMove: '5' }, { headlineSeconds: 1 }, { hackerNews: 'no' }, { quiet: { from: '25:00', to: '08:00' } }, { quiet: { from: '08:00', to: '08:00' } }])
    assert.equal((await patch('boss', bad)).status, 400, JSON.stringify(bad));
  assert.equal((await patch('boss', { locked: false })).status, 403);
  assert.equal((await patch('mac', { locked: true })).locked, true);
  assert.equal((await patch('boss', { stockMove: 9 })).status, 403);
  assert.equal((await patch('mac', { stockMove: 6 })).stockMove, 6);
  await patch('mac', { locked: false });
  assert.equal((await call('mac', 'GET', '/v1/tape')).settings.stockMove, 6);
});

test('one agent cannot fill the tape', async () => {
  assert.equal((await post('muse', { items: Array.from({ length: 20 }, (_, i) => ({ text: `n${i}` })) })).status, 200);
  assert.equal((await post('muse', { text: 'one more' })).status, 429);
});

test('HN arrives as filler, removals survive the next fetch, and old rows are deleted', async () => {
  const run = async () => assert.equal((await fetch(base + '/__scheduled')).status, 200);
  await run();
  const hn = (await tape()).filter((i) => i.source === 'hn');
  assert.ok(hn.length > 10, `${hn.length} stories`);
  assert.ok(hn.every((i) => i.lane === 'filler' && i.url));
  await call('boss', 'PATCH', '/v1/settings', { hackerNews: false });
  assert.ok(!(await tape()).some((i) => i.source === 'hn'));
  await call('boss', 'PATCH', '/v1/settings', { hackerNews: true });
  await curate('boss', { op: 'remove', id: hn[0].id }, { op: 'rank', id: hn[1].id, rank: 1 });
  await run();
  const next = (await tape()).filter((i) => i.source === 'hn');
  assert.ok(!next.some((i) => i.id === hn[0].id));
  assert.equal(next.find((i) => i.id === hn[1].id).lane, 'lead');
  assert.ok(!(await call('boss', 'GET', '/v1/items?state=all')).items.some((i) => i.id === 'stale'));
});
