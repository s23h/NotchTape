// NotchTape server: one shared list that agents write and curate, and the app displays.
// It is for discovery, things you would not otherwise have come across. It has no notion of urgent:
// anything critical belongs in a real notification.
// Every request needs a key. Roles: poster (own items), editor (any item), device (the app).

import { guide } from './guide';
import { mcp } from './mcp';

type Role = 'poster' | 'editor' | 'device';
type Agent = { name: string; role: Role };
type Item = {
  id: string; source: string; key: string; text: string; why: string | null; url: string | null;
  kind: 'read' | 'glance'; topic: string | null; explore: number; slot: 'headline' | 'long'; site: string | null; minutes: number | null; private: number; state: 'live' | 'done' | 'removed' | 'muted';
  pinned: number; rank: number | null; show_after: number | null; expires_at: number;
  created_at: number; updated_at: number; edited_by: string | null;
};
type Obj = Record<string, unknown>;

const HOUR = 3_600_000, DAY = 24 * HOUR;
const KEEP = 7 * DAY;          // items and their events are deleted this long after expiry
const MAX_LIVE = 20;           // live items one agent may hold
const MAX_BODY = 64 * 1024;
const MAX_NEW = 200;          // new items one agent may add in a day, removed ones included

class Bad extends Error {
  constructor(readonly status: number, message: string) { super(message); }
}

const SAFE = { 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff', 'X-Robots-Tag': 'noindex', 'Strict-Transport-Security': 'max-age=31536000', 'Referrer-Policy': 'no-referrer' };
const json = (body: unknown, status = 200) =>
  Response.json(body, { status, headers: SAFE });

/* ---- reading input */

async function body(req: Request): Promise<Obj> {
  const reader = req.body?.getReader();
  const chunks: Uint8Array[] = [];
  let size = 0;
  while (reader) {
    const { done, value } = await reader.read();
    if (done) break;
    size += value.length;
    if (size > MAX_BODY) { await reader.cancel(); throw new Bad(413, 'Body is over 64 KB.'); }
    chunks.push(value);
  }
  let parsed: unknown;
  try { parsed = JSON.parse(await new Blob(chunks).text()); } catch { throw new Bad(400, 'Body must be JSON.'); }
  return obj(parsed, 'Body');
}

function obj(v: unknown, what: string): Obj {
  if (typeof v !== 'object' || v === null || Array.isArray(v)) throw new Bad(400, `${what} must be an object.`);
  return v as Obj;
}

function list(v: unknown, what: string, max: number): Obj[] {
  if (!Array.isArray(v) || !v.length || v.length > max) throw new Bad(400, `${what} must be a list of 1 to ${max}.`);
  return v.map((x) => obj(x, `Each of ${what}`));
}

// One line of plain text: no control characters, and no invisible ones that could reorder or hide words.
function line(v: unknown, what: string, max: number): string {
  if (typeof v !== 'string') throw new Bad(400, `${what} must be text.`);
  const s = v.replace(/[\p{Cc}\u2028\u2029]+/gu, ' ').replace(/[\u200B\u200E\u200F\u202A-\u202E\u2060-\u2069\uFEFF]/g, '').replace(/ {2,}/g, ' ').trim();
  if (!s) throw new Bad(400, `${what} is empty.`);
  if (s.length > max) throw new Bad(400, `${what} is ${s.length} characters; the limit is ${max}.`);
  return s;
}

function link(v: unknown): string {
  if (typeof v === 'string' && v.length <= 2000 && URL.canParse(v)) {
    const u = new URL(v);
    if ((u.protocol === 'https:' || u.protocol === 'http:') && !u.username && !u.password) return u.href;
  }
  throw new Bad(400, 'url must be an http or https link.');
}

function oneOf<T extends string>(v: unknown, what: string, options: readonly T[]): T {
  const hit = options.find((o) => o === v);
  if (!hit) throw new Bad(400, `${what} must be one of: ${options.join(', ')}.`);
  return hit;
}

function flag(v: unknown, what: string): number {
  if (v != null && typeof v !== 'boolean') throw new Bad(400, `${what} must be true or false.`);
  return v ? 1 : 0;
}

function whole(v: unknown, what: string, min: number, max: number): number {
  if (typeof v !== 'number' || !Number.isInteger(v) || v < min || v > max) throw new Bad(400, `${what} must be a whole number from ${min} to ${max}.`);
  return v;
}

// A full timestamp with a zone, or a length from now such as "45m", "3h", "2d".
function time(v: unknown, what: string, now: number): number {
  const rel = typeof v === 'string' && /^(\d{1,4})(m|h|d)$/.exec(v);
  const at = rel ? now + Number(rel[1]) * { m: 60_000, h: HOUR, d: DAY }[rel[2] as 'm' | 'h' | 'd']
    : typeof v === 'string' && /^\d{4}-\d\d-\d\dT.*(Z|[+-]\d\d:\d\d)$/.test(v) ? Date.parse(v) : NaN;
  if (!Number.isFinite(at)) throw new Bad(400, `${what} must be like "3h", or a timestamp with a zone like 2027-01-05T15:00:00-05:00.`);
  if (at <= now) throw new Bad(400, `${what} is in the past.`);
  if (at > now + KEEP) throw new Bad(400, `${what} can be at most 7 days away.`);
  return at;
}

/* ---- who is asking */

async function whoIs(req: Request, env: Env): Promise<Agent> {
  const key = /^Bearer (tape_[\w-]{43})$/.exec(req.headers.get('Authorization') ?? '')?.[1];
  if (!key) throw new Bad(401, 'Send your key as "Authorization: Bearer <key>".');
  const digest = new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(key)));
  const hash = [...digest].map((b) => b.toString(16).padStart(2, '0')).join('');
  const agent = await env.DB.prepare('SELECT name, role FROM agents WHERE key_hash = ?1 AND revoked_at IS NULL').bind(hash).first<Agent>();
  if (!agent) throw new Bad(401, 'That key is not valid.');
  return agent;
}

function only(agent: Agent, ...roles: Role[]) {
  if (!roles.includes(agent.role)) throw new Bad(403, `A ${agent.role} key cannot do this.`);
}

/* ---- the list */

// "lead" is what someone chose to put here. "filler" is untouched HN, shown in between.
const lane = (i: Item) => (i.source !== 'hn' || i.pinned || i.rank !== null ? 'lead' : 'filler');
const iso = (ms: number | null) => (ms === null ? null : new Date(ms).toISOString());
const view = (i: Item) => ({
  id: i.id, source: i.source, key: i.key, text: i.text, why: i.why, url: i.url, kind: i.kind, topic: i.topic, explore: !!i.explore,
  slot: i.slot, site: i.site, minutes: i.minutes, private: !!i.private, state: i.state, lane: lane(i), pinned: !!i.pinned, rank: i.rank, showAfter: iso(i.show_after), expires: iso(i.expires_at),
  created: iso(i.created_at), editedBy: i.edited_by,
});

const ORDER = `ORDER BY i.pinned DESC, i.rank IS NULL, i.rank, i.created_at DESC, i.id`;
const ON_AIR = `i.state = 'live' AND i.expires_at > ?1 AND (i.show_after IS NULL OR i.show_after <= ?1)`;

// What one agent may see: the app sees everything, an agent everything but other agents' private items.
const seen = (a: Agent, param: string) => (a.role === 'device' ? `${param} = ${param}` : `(i.private = 0 OR i.source = ${param})`);

const STATS = `COALESCE(SUM(CASE WHEN e.type = 'shown' THEN e.n END), 0) AS shown,
  COALESCE(SUM(CASE WHEN e.type = 'shown' THEN e.ms END), 0) AS shown_ms,
  COALESCE(SUM(e.type = 'hovered'), 0) AS hovered, COALESCE(SUM(e.type = 'clicked'), 0) AS clicked,
  COALESCE(SUM(e.type = 'more'), 0) AS more, COALESCE(SUM(e.type = 'less'), 0) AS less,
  MIN(CASE WHEN e.type = 'clicked' THEN e.ms END) AS click_ms`;
type Stats = { shown: number; shown_ms: number; hovered: number; clicked: number; more: number; less: number; click_ms: number | null };
const stats = (s: Stats) => ({
  shown: s.shown, secondsOnScreen: Math.round(s.shown_ms / 1000), hovered: s.hovered, clicked: s.clicked,
  secondsToClick: s.click_ms === null ? null : Math.round(s.click_ms / 100) / 10, more: s.more, less: s.less,
});

/* ---- settings: what the app shows and how. The app and the editor can both change them; the reader can lock agents out. */

type Settings = {
  stocks: string[]; indices: string[]; stockMove: number; indexMove: number;
  headlineSeconds: number; longSeconds: number; hackerNews: boolean; quiet: { from: string; to: string } | null;
};
const DEFAULTS: Settings = {
  stocks: ['AAPL', 'GOOGL', 'MSFT', 'AMZN', 'TSLA', 'META', 'NVDA', 'SPY'], indices: ['^GSPC', '^DJI', '^IXIC', '^VIX'],
  stockMove: 4, indexMove: 2, headlineSeconds: 6, longSeconds: 60, hackerNews: true, quiet: null,
};

const symbols = (v: unknown, what: string) => {
  if (!Array.isArray(v) || v.length > 30) throw new Bad(400, `${what} must be a list of up to 30.`);
  return [...new Set(v.map((s) => {
    const symbol = typeof s === 'string' ? s.trim().toUpperCase() : '';
    if (!/^\^?[A-Z0-9][A-Z0-9.=-]{0,14}$/.test(symbol)) throw new Bad(400, `${what} must be Yahoo Finance symbols, like AAPL, BP.L or ^GSPC.`);
    return symbol;
  }))];
};
const percent = (v: unknown, what: string) => {
  if (typeof v !== 'number' || !(v >= 0 && v <= 100)) throw new Bad(400, `${what} must be a percentage from 0 to 100.`);
  return Math.round(v * 10) / 10;
};
const clock = (v: unknown, what: string) => {
  if (typeof v !== 'string' || !/^([01]\d|2[0-3]):[0-5]\d$/.test(v)) throw new Bad(400, `${what} must be a time like 20:30.`);
  return v;
};
const READ: { [K in keyof Settings]: (v: unknown) => Settings[K] } = {
  stocks: (v) => symbols(v, 'stocks'),
  indices: (v) => symbols(v, 'indices'),
  stockMove: (v) => percent(v, 'stockMove'),
  indexMove: (v) => percent(v, 'indexMove'),
  headlineSeconds: (v) => whole(v, 'headlineSeconds', 4, 120),
  longSeconds: (v) => whole(v, 'longSeconds', 15, 3600),
  hackerNews: (v) => {
    if (typeof v !== 'boolean') throw new Bad(400, 'hackerNews must be true or false.');
    return v;
  },
  quiet: (v) => {
    if (v === null) return null;
    const q = obj(v, 'quiet'), out = { from: clock(q.from, 'quiet.from'), to: clock(q.to, 'quiet.to') };
    if (out.from === out.to) throw new Bad(400, 'quiet.from and quiet.to must differ. Use null for no quiet hours.');
    return out;
  },
};

async function getSettings(env: Env) {
  const row = await env.DB.prepare('SELECT value, locked, updated_at, updated_by FROM settings WHERE id = 1')
    .first<{ value: string; locked: number; updated_at: number; updated_by: string }>();
  return {
    ...DEFAULTS, ...(row ? JSON.parse(row.value) as Partial<Settings> : {}),
    locked: !!row?.locked, changedBy: row?.updated_by ?? null, changed: iso(row?.updated_at ?? null),
  };
}

async function changeSettings(env: Env, now: number, agent: Agent, b: Obj) {
  const { locked, ...rest } = b, names = Object.keys(rest);
  if (!names.length && locked === undefined) throw new Bad(400, 'Nothing to change.');
  if (locked !== undefined && agent.role !== 'device') throw new Bad(403, 'Only the reader can lock or unlock settings, in the app.');
  const patch: Obj = {};
  for (const name of names) {
    if (!Object.hasOwn(READ, name)) throw new Bad(400, `There is no setting "${name.slice(0, 40)}". There are: ${Object.keys(READ).join(', ')}.`);
    patch[name] = READ[name as keyof Settings](rest[name]);
  }
  // json_patch would drop nulls, so quiet hours are set by name. The lock is checked in the same statement that writes.
  const pairs = Object.entries(patch).map(([k, v]) => [k, JSON.stringify(v)]);
  const set = pairs.reduce((sql, _, i) => `json_set(${sql}, '$.' || ?${5 + i * 2}, json(?${6 + i * 2}))`, 'value');
  const done = await env.DB.batch([
    env.DB.prepare(`INSERT OR IGNORE INTO settings (id, value, updated_at, updated_by) VALUES (1, '{}', ?1, ?2)`).bind(now, agent.name),
    env.DB.prepare(`UPDATE settings SET value = ${set}, locked = COALESCE(?1, locked), updated_at = ?2, updated_by = ?3 WHERE id = 1 AND (locked = 0 OR ?4 = 'device')`)
      .bind(locked === undefined ? null : flag(locked, 'locked'), now, agent.name, agent.role, ...pairs.flat()),
  ]);
  if (!done[1].meta.changes) throw new Bad(403, 'The reader has stopped agents from changing settings. Suggest it to them instead.');
  return getSettings(env);
}

async function tape(env: Env, now: number, agent: Agent) {
  const settings = await getSettings(env);
  const { results } = await env.DB.prepare(`SELECT i.* FROM items i WHERE ${ON_AIR} AND ${seen(agent, '?2')} ${ORDER} LIMIT 100`).bind(now, agent.name).all<Item>();
  return { items: results.filter((i) => settings.hackerNews || lane(i) === 'lead').map(view), settings };
}

async function listItems(env: Env, now: number, agent: Agent, state: string) {
  const where = {
    live: ON_AIR,
    queued: `i.state = 'live' AND i.expires_at > ?1 AND i.show_after > ?1`,
    past: `(i.state != 'live' OR i.expires_at <= ?1)`,
    all: `?1 = ?1`,
  }[oneOf(state, 'state', ['live', 'queued', 'past', 'all'])];
  const { results } = await env.DB.prepare(
    `SELECT i.*, ${STATS} FROM items i LEFT JOIN events e ON e.item_id = i.id WHERE ${where} AND ${seen(agent, '?2')} GROUP BY i.id ${ORDER} LIMIT 300`,
  ).bind(now, agent.name).all<Item & Stats>();
  return { items: results.map((r) => ({ ...view(r), stats: stats(r) })) };
}

async function post(env: Env, now: number, agent: Agent, b: Obj) {
  const raw = 'items' in b ? list(b.items, 'items', MAX_LIVE) : [b];
  const items = raw.map((r) => {
    const url = r.url == null ? null : link(r.url);
    return {
      key: r.key == null ? crypto.randomUUID() : line(r.key, 'key', 100),
      text: line(r.text, 'text', 140),
      why: r.why == null ? null : line(r.why, 'why', 200),
      url,
      kind: r.kind == null ? (url ? 'read' : 'glance') : oneOf(r.kind, 'kind', ['read', 'glance']),
      topic: r.topic == null ? null : line(r.topic, 'topic', 40).toLowerCase(),
      explore: flag(r.explore, 'explore'),
      private: flag(r.private, 'private'),
      slot: r.slot == null ? 'headline' : oneOf(r.slot, 'slot', ['headline', 'long']),
      site: r.site == null ? null : line(r.site, 'site', 60),
      minutes: r.minutes == null ? null : whole(r.minutes, 'minutes', 1, 600),
      showAfter: r.showAfter == null ? null : time(r.showAfter, 'showAfter', now),
      expires: r.expires == null ? null : time(r.expires, 'expires', now),
    };
  });
  const keys = items.map((i) => i.key);
  if (new Set(keys).size !== keys.length) throw new Bad(400, 'Two items share a key.');
  for (const i of items) {
    if (i.slot === 'long' && !i.url) throw new Bad(400, 'A long read needs a url.');
    i.expires ??= Math.min((i.showAfter ?? now) + (i.slot === 'long' ? 3 : 1) * DAY, now + KEEP);
    if (i.showAfter && i.expires <= i.showAfter) throw new Bad(400, 'expires must be later than showAfter.');
  }

  const held = await env.DB.prepare(
    `SELECT COUNT(*) AS n FROM items WHERE source = ?1 AND state = 'live' AND expires_at > ?2 AND key NOT IN (SELECT value FROM json_each(?3))`,
  ).bind(agent.name, now, JSON.stringify(keys)).first<{ n: number }>();
  if ((held?.n ?? 0) + items.length > MAX_LIVE) throw new Bad(429, `You can hold ${MAX_LIVE} live items and have ${held?.n}. Remove some, or let them expire.`);

  const added = await env.DB.prepare('SELECT COUNT(*) AS n FROM items WHERE source = ?1 AND created_at > ?2').bind(agent.name, now - DAY).first<{ n: number }>();
  if ((added?.n ?? 0) + items.length > MAX_NEW) throw new Bad(429, `You can add ${MAX_NEW} items a day. This is meant to be a slow drip.`);

  // Reposting a key updates it. One already opened comes back only if its text changed; a muted one never does.
  const rows = await env.DB.batch<Item>(items.map((i) => env.DB.prepare(
    `INSERT INTO items (id, source, key, text, why, url, kind, topic, explore, show_after, expires_at, created_at, updated_at, slot, site, minutes, private)
     VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?12, ?13, ?14, ?15, ?16)
     ON CONFLICT (source, key) DO UPDATE SET
       state = CASE WHEN state = 'muted' THEN 'muted' WHEN state = 'done' AND text = excluded.text THEN 'done' ELSE 'live' END,
       text = excluded.text, why = excluded.why, url = excluded.url, kind = excluded.kind, topic = excluded.topic, explore = excluded.explore,
       slot = excluded.slot, site = excluded.site, minutes = excluded.minutes, private = excluded.private,
       show_after = excluded.show_after, expires_at = excluded.expires_at, updated_at = excluded.updated_at, edited_by = NULL
     RETURNING *`,
  ).bind(crypto.randomUUID(), agent.name, i.key, i.text, i.why, i.url, i.kind, i.topic, i.explore, i.showAfter, i.expires, now, i.slot, i.site, i.minutes, i.private)));
  return { items: rows.map((r) => view(r.results[0])) };
}

async function curate(env: Env, now: number, agent: Agent, b: Obj) {
  const ops = list(b.ops, 'ops', 100);
  const ids = ops.map((o) => line(o.id, 'id', 100));
  const found = await env.DB.prepare(`SELECT i.* FROM items i WHERE i.id IN (SELECT value FROM json_each(?1)) AND ${seen(agent, '?2')}`).bind(JSON.stringify(ids), agent.name).all<Item>();
  const byId = new Map(found.results.map((i) => [i.id, i]));

  // Everything is checked before anything is written, so a batch applies whole or not at all.
  const writes = ops.map((o, n) => {
    const item = byId.get(ids[n]);
    if (!item) throw new Bad(404, `No item ${ids[n]}.`);
    if (agent.role !== 'editor' && item.source !== agent.name) throw new Bad(403, `Only an editor can change items from ${item.source}.`);
    if (item.state === 'muted') throw new Bad(409, `"${item.text}" was muted by the reader and stays that way.`);
    const set = (sql: string, ...values: (string | number | null)[]) =>
      env.DB.prepare(`UPDATE items SET ${sql}, updated_at = ?2, edited_by = ?3 WHERE id = ?1 AND state != 'muted'`).bind(item.id, now, agent.name, ...values);
    switch (oneOf(o.op, 'op', ['rank', 'pin', 'unpin', 'snooze', 'edit', 'remove', 'restore'])) {
      case 'rank':
        if (o.rank !== null && (typeof o.rank !== 'number' || !Number.isFinite(o.rank))) throw new Bad(400, 'rank must be a number, or null to clear it.');
        return set('rank = ?4', o.rank);
      case 'pin': return set('pinned = 1');
      case 'unpin': return set('pinned = 0');
      case 'snooze': {
        const until = time(o.until, 'until', now);
        return set('show_after = ?4, expires_at = MAX(expires_at, ?5)', until, until + HOUR);
      }
      case 'edit': {
        if (o.text === undefined && o.why === undefined && o.topic === undefined && o.explore === undefined) throw new Bad(400, 'edit needs text, why, topic or explore.');
        return set('text = ?4, why = ?5, topic = ?6, explore = ?7',
          o.text === undefined ? item.text : line(o.text, 'text', 140),
          o.why === undefined ? item.why : o.why === null ? null : line(o.why, 'why', 200),
          o.topic === undefined ? item.topic : o.topic === null ? null : line(o.topic, 'topic', 40).toLowerCase(),
          o.explore === undefined ? item.explore : flag(o.explore, 'explore'));
      }
      case 'remove': return set(`state = 'removed'`);
      case 'restore': return set(`state = 'live'`);
    }
  });
  await env.DB.batch(writes);
  return { applied: writes.length };
}

/* ---- what the reader did */

async function record(env: Env, now: number, b: Obj) {
  const events = list(b.events, 'events', 200).map((e) => {
    return {
      id: line(e.id, 'id', 100), item: line(e.item, 'item', 100), type: oneOf(e.type, 'type', ['shown', 'hovered', 'clicked', 'more', 'less']),
      n: e.n == null ? 1 : whole(e.n, 'n', 1, 10_000), ms: e.ms == null ? null : whole(e.ms, 'ms', 0, DAY),
      at: e.at == null ? now : whole(e.at, 'at', now - KEEP, now + HOUR),
    };
  });
  const data = JSON.stringify(events);
  const pick = (types: string) => `id IN (SELECT value ->> 'item' FROM json_each(?1) WHERE value ->> 'type' IN (${types}))`;
  await env.DB.batch([
    // Only for items that still exist, so an old queue cannot leave strays behind.
    env.DB.prepare(`INSERT OR IGNORE INTO events (id, item_id, type, n, ms, at)
      SELECT value ->> 'id', value ->> 'item', value ->> 'type', value ->> 'n', value ->> 'ms', value ->> 'at'
      FROM json_each(?1) WHERE value ->> 'item' IN (SELECT id FROM items)`).bind(data),
    env.DB.prepare(`UPDATE items SET state = 'done', updated_at = ?2 WHERE state = 'live' AND kind = 'read' AND ${pick(`'clicked'`)}`).bind(data, now),
    env.DB.prepare(`UPDATE items SET state = 'muted', updated_at = ?2 WHERE ${pick(`'less'`)}`).bind(data, now),
  ]);
  return { recorded: events.length };
}

async function feedback(env: Env, now: number, agent: Agent, days: number) {
  if (!Number.isInteger(days) || days < 1 || days > 14) throw new Bad(400, 'days must be 1 to 14.');
  const { results } = await env.DB.prepare(
    `SELECT i.*, ${STATS} FROM items i JOIN events e ON e.item_id = i.id WHERE e.at > ?1 AND ${seen(agent, '?2')} GROUP BY i.id
     ORDER BY less + more DESC, clicked DESC, hovered DESC, shown DESC LIMIT 200`,
  ).bind(now - days * DAY, agent.name).all<Item & Stats>();
  // Exploring is totalled apart from the rest: it will always be clicked less, and that is not a reason to do less of it.
  const total = (rows: (Item & Stats)[]) => ({
    items: rows.length, clicked: rows.filter((r) => r.clicked).length, hovered: rows.filter((r) => r.hovered).length,
    more: rows.filter((r) => r.more).length, less: rows.filter((r) => r.less).length,
  });
  const topics = Map.groupBy(results.filter((r) => r.topic), (r) => r.topic!);
  return {
    days,
    note: 'This tape is for discovery. Not clicking is weak evidence; judge clicks only on kind "read". Do not drop exploring because it is clicked less.',
    explore: total(results.filter((r) => r.explore)),
    familiar: total(results.filter((r) => !r.explore && lane(r) === 'lead')),
    filler: total(results.filter((r) => !r.explore && lane(r) === 'filler')),
    topics: Object.fromEntries([...topics].map(([t, rows]) => [t, total(rows)])),
    items: results.map((r) => ({ id: r.id, source: r.source, text: r.text, url: r.url, kind: r.kind, slot: r.slot, topic: r.topic, explore: !!r.explore, state: r.state, ...stats(r) })),
  };
}

/* ---- Hacker News, every five minutes */

async function pullHN(env: Env, now: number) {
  const r = await fetch('https://hn.algolia.com/api/v1/search?tags=front_page&hitsPerPage=30', { signal: AbortSignal.timeout(15_000) });
  if (!r.ok) throw new Error(`HN answered ${r.status}`);
  const { hits } = await r.json<{ hits: { objectID: string; title?: string; url?: string; created_at_i: number }[] }>();
  const rows = hits.flatMap((h) => {
    try {
      const talk = `https://news.ycombinator.com/item?id=${encodeURIComponent(h.objectID)}`;
      return [{ id: crypto.randomUUID(), key: h.objectID, text: line((h.title ?? '').slice(0, 140), 'title', 140), url: h.url ? link(h.url) : talk, at: h.created_at_i * 1000 }];
    } catch { return []; }
  });
  // A story lasts two hours past its last sighting on the front page. Edits and removals are left as they are.
  await env.DB.prepare(
    `INSERT INTO items (id, source, key, text, url, kind, expires_at, created_at, updated_at)
     SELECT value ->> 'id', 'hn', value ->> 'key', value ->> 'text', value ->> 'url', 'read', ?2, value ->> 'at', ?3 FROM json_each(?1) WHERE true
     ON CONFLICT (source, key) DO UPDATE SET expires_at = MAX(expires_at, excluded.expires_at)`,
  ).bind(JSON.stringify(rows), now + 2 * HOUR, now).run();
}

async function prune(env: Env, now: number) {
  await env.DB.batch([
    env.DB.prepare('DELETE FROM events WHERE item_id IN (SELECT id FROM items WHERE expires_at < ?1)').bind(now - KEEP),
    env.DB.prepare('DELETE FROM items WHERE expires_at < ?1').bind(now - KEEP),
  ]);
}

export default {
  async fetch(req, env) {
    const url = new URL(req.url), now = Date.now();
    try {
      if (url.protocol !== 'https:') throw new Bad(403, 'Use https. If you sent a key just now, replace it.');
      if (req.method === 'GET' && url.pathname === '/')
        return new Response(guide(url.origin), { headers: { ...SAFE, 'Content-Type': 'text/markdown; charset=utf-8' } });
      if (req.headers.has('Origin')) throw new Bad(403, 'Not for web pages.');
      const agent = await whoIs(req, env);
      if (url.pathname === '/mcp') {
        if (Number(req.headers.get('Content-Length') ?? 0) > MAX_BODY) throw new Bad(413, 'Body is over 64 KB.');
        return await mcp(req, {
          list: (state) => listItems(env, now, agent, state),
          post: async (b) => { only(agent, 'poster', 'editor'); return post(env, now, agent, b); },
          curate: async (b) => { only(agent, 'poster', 'editor'); return curate(env, now, agent, b); },
          feedback: (days) => feedback(env, now, agent, days),
          settings: () => getSettings(env),
          change: async (b) => { only(agent, 'editor'); return changeSettings(env, now, agent, b); },
        }, (e) => {
          if (e instanceof Bad) return e.message;
          console.error(JSON.stringify({ at: 'mcp', error: String(e) }));
          return 'Something went wrong.';
        }, guide(url.origin), MAX_BODY);
      }
      switch (`${req.method} ${url.pathname}`) {
        case 'GET /v1/tape': return json(await tape(env, now, agent));
        case 'GET /v1/items': return json(await listItems(env, now, agent, url.searchParams.get('state') ?? 'live'));
        case 'GET /v1/feedback': return json(await feedback(env, now, agent, Number(url.searchParams.get('days') ?? 7)));
        case 'GET /v1/settings': return json(await getSettings(env));
        case 'PATCH /v1/settings': only(agent, 'editor', 'device'); return json(await changeSettings(env, now, agent, await body(req)));
        case 'POST /v1/items': only(agent, 'poster', 'editor'); return json(await post(env, now, agent, await body(req)));
        case 'POST /v1/curate': only(agent, 'poster', 'editor'); return json(await curate(env, now, agent, await body(req)));
        case 'POST /v1/events': only(agent, 'device'); return json(await record(env, now, await body(req)));
        default: throw new Bad(404, 'Not here.');
      }
    } catch (e) {
      if (e instanceof Bad) return json({ error: e.message }, e.status);
      console.error(JSON.stringify({ at: 'fetch', path: url.pathname, error: String(e) }));
      return json({ error: 'Something went wrong.' }, 500);
    }
  },
  async scheduled(_event, env) {
    const now = Date.now();
    await prune(env, now);
    await pullHN(env, now);
  },
} satisfies ExportedHandler<Env>;
