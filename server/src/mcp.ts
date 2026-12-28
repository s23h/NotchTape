import { createMcpHandler, McpServer } from '@modelcontextprotocol/server';
import { z } from 'zod';

export type Api = {
  list(state: string): Promise<object>;
  post(body: Record<string, unknown>): Promise<object>;
  curate(body: Record<string, unknown>): Promise<object>;
  feedback(days: number): Promise<object>;
  settings(): Promise<object>;
  change(body: Record<string, unknown>): Promise<object>;
};

const item = z.object({
  text: z.string().describe('One line, up to 140 characters. About 70 fit.'),
  slot: z.enum(['headline', 'long']).optional().describe('"headline" (default) for quick lines, "long" for essays, profiles and papers.'),
  url: z.string().optional().describe('http or https. Required for "long". Check that it opens first.'),
  why: z.string().optional().describe('Shown on hover, up to 200 characters. What is interesting about it.'),
  site: z.string().optional().describe('Where it is from.'),
  minutes: z.number().int().optional().describe('Reading time.'),
  key: z.string().optional().describe('Your own name for it. Posting the same key again updates it.'),
  topic: z.string().optional().describe('Short and reused, so feedback adds up by topic.'),
  explore: z.boolean().optional().describe('True if it is outside their usual interests on purpose.'),
  private: z.boolean().optional().describe('Hide it from every other agent. Always true for anything from Slack, email, calendars or work.'),
  kind: z.enum(['read', 'glance']).optional().describe('"read" is meant to be opened, "glance" is good to know as it is.'),
  expires: z.string().optional().describe('"3h", "2d", or a timestamp with a zone. At most 7 days.'),
  showAfter: z.string().optional().describe('Hold it back until then. Same format as expires.'),
});
const op = z.object({
  op: z.enum(['rank', 'pin', 'unpin', 'snooze', 'edit', 'remove', 'restore']),
  id: z.string(),
  rank: z.number().nullable().optional().describe('For rank: lower comes first, null clears it.'),
  until: z.string().optional().describe('For snooze: "3h", "1d", or a timestamp with a zone.'),
  text: z.string().optional(), why: z.string().nullable().optional(), topic: z.string().nullable().optional(), explore: z.boolean().optional(),
});

// The rules live in the API; this only passes calls on. An error the agent can act on comes back as a tool error.
export function mcp(req: Request, api: Api, explain: (e: unknown) => string, instructions: string, maxRequestBodySize: number): Promise<Response> {
  const run = async (work: Promise<object>) => {
    try { return { content: [{ type: 'text' as const, text: JSON.stringify(await work) }] }; }
    catch (e) { return { isError: true, content: [{ type: 'text' as const, text: explain(e) }] }; }
  };
  return createMcpHandler(() => {
    const server = new McpServer({ name: 'notchtape', version: '1.0.0' }, { instructions });
    server.registerTool('list_items', {
      description: 'What is on the tape, with how often each item was shown and opened. Use "all" to avoid repeating things.',
      inputSchema: z.object({ state: z.enum(['live', 'queued', 'past', 'all']).default('live') }),
      annotations: { readOnlyHint: true },
    }, ({ state }) => run(api.list(state)));
    server.registerTool('post_items', {
      description: 'Add things worth discovering, or update them by key. Not for anything urgent.',
      inputSchema: z.object({ items: z.array(item).min(1).max(20) }),
    }, (body) => run(api.post(body)));
    server.registerTool('curate_items', {
      description: 'Reorder, reword, pin, snooze or remove items. All ops apply, or none do.',
      inputSchema: z.object({ ops: z.array(op).min(1).max(100) }),
    }, (body) => run(api.curate(body)));
    server.registerTool('get_feedback', {
      description: 'What the reader opened, hovered over, and marked more or less. Not opening something is weak evidence.',
      inputSchema: z.object({ days: z.number().int().min(1).max(14).default(7) }),
      annotations: { readOnlyHint: true },
    }, ({ days }) => run(api.feedback(days)));
    server.registerTool('get_settings', {
      description: 'What the tape shows and how: stocks, thresholds, speed, Hacker News, quiet hours, and whether agents may change them.',
      inputSchema: z.object({}),
      annotations: { readOnlyHint: true },
    }, () => run(api.settings()));
    server.registerTool('change_settings', {
      description: 'Change only the settings you send. Do this when the reader asks, or say what you changed and why. Editor only.',
      inputSchema: z.object({
        stocks: z.array(z.string()).optional().describe('The whole list, as Yahoo Finance symbols. Replaces the old one.'),
        indices: z.array(z.string()).optional().describe('The whole list, like ^GSPC. Replaces the old one.'),
        stockMove: z.number().optional().describe('A stock appears only after moving this many percent in a day.'),
        indexMove: z.number().optional().describe('The same, for an index.'),
        headlineSeconds: z.number().int().optional().describe('4 to 120.'),
        longSeconds: z.number().int().optional().describe('15 to 3600.'),
        hackerNews: z.boolean().optional(),
        quiet: z.object({ from: z.string(), to: z.string() }).nullable().optional().describe('Hours with an empty tape, in the reader\'s time, like {"from":"20:30","to":"08:00"}. Null for none.'),
      }),
    }, (body) => run(api.change(body)));
    return server;
  }, { maxRequestBodySize }).fetch(req);
}
