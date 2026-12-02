// Disposable headless composition. No Agent, Session, filesystem, or tools.
export const inject = ['llm', 'agentDefaultModel'];
const LIMIT = 1024 * 1024;
class ProtocolError extends Error {}
const invalid = (message) => { throw new ProtocolError(message); };
const write = (record) => new Promise((resolve, reject) => {
  process.stdout.write(JSON.stringify(record) + '\n', err => err ? reject(err) : resolve());
});

async function answer(ctx, prompt, route) {
  if (process.env.DSH_NVIM_PROBE === '1') return '{"answer":"probe"}';
  const blocks = new Map();
  let size = 0, finish;
  const chunks = ctx.llm.stream({
    ...route, tools: [], messages: [{ role: 'user', content: [{ type: 'text', text: prompt }] }],
  });
  for await (const chunk of chunks) {
    if (finish) invalid('Unexpected chunk after model completion');
    if (chunk.type === 'tool-call-delta' || chunk.blockType === 'tool-call' || chunk.block?.type === 'tool-call') {
      invalid('A tool call is not a text proposal');
    }
    if (chunk.type === 'finish') {
      if (chunk.reason?.kind !== 'stop') {
        const code = chunk.reason?.failure?.code;
        invalid(typeof code === 'string' && /^[A-Z0-9_]{1,60}$/.test(code)
          ? `Model request failed (${code})` : 'Model did not finish normally');
      }
      finish = true;
    } else if (chunk.type === 'text-delta' || (chunk.type === 'block-end' && chunk.block.type === 'text')) {
      const previous = blocks.get(chunk.index);
      if (previous?.closed) continue;
      const closed = chunk.type === 'block-end';
      const text = closed ? chunk.block.text : chunk.text;
      const bytes = Buffer.byteLength(text) + (closed ? 0 : previous?.bytes ?? 0);
      size += bytes - (previous?.bytes ?? 0);
      if (size > LIMIT || blocks.size > 1024) invalid('Model output too large');
      blocks.set(chunk.index, { text: (closed ? '' : previous?.text ?? '') + text, bytes, closed });
    }
  }
  const text = Array.from(blocks.values(), block => block.text).join('');
  if (!finish || !text.trim()) invalid('Missing completed text response');
  return text;
}

async function run(ctx) {
  // Like the shipped headless runner: don't block apply on its own loader.
  await ctx.get('loader')?.await();
  const { provider, model, reasoningEffort } = ctx.agentDefaultModel.currentSelection();
  if (!provider || !model) invalid('No default model selected in headless profile');
  // Checks registration locally; unlike model discovery this does not contact
  // an endpoint or look up a credential. Applies even in synthetic probe mode.
  ctx.llm.providerRetryPolicy(provider);
  const input = process.stdin;
  if (input.listenerCount('data') || input.listenerCount('readable') || input.readableEnded) {
    invalid('Prompt pipe already in use');
  }
  const prompt = new Promise((resolve, reject) => {
    const parts = [];
    let bytes = 0;
    input.on('data', chunk => {
      bytes += Buffer.byteLength(chunk);
      if (bytes <= LIMIT) parts.push(Buffer.from(chunk));
      else reject(new ProtocolError('Prompt too large'));
    });
    input.once('end', () => resolve(Buffer.concat(parts).toString('utf8')));
    input.once('error', () => reject(new ProtocolError('Cannot read prompt pipe')));
  });
  const [, text] = await Promise.all([write({ type: 'ready' }), prompt]);
  if (!text.trim()) invalid('Empty prompt');
  return answer(ctx, text, { provider, model, reasoningEffort });
}

export function apply(ctx) {
  const exit = ctx.get('appExit');
  if (typeof exit !== 'function') throw new Error('Expected a one-shot DSH CLI host');
  void run(ctx).then(
    async text => { await write({ type: 'answer', text }); exit(0); },
    async err => {
      // Never expose raw provider response, prompt, credentials or stack trace.
      await write({ type: 'error', message: err instanceof ProtocolError ? err.message : 'DSH model service unavailable' });
      exit(1);
    },
  ).catch(() => exit(1));
}
