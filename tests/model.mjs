import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { apply } from '../host/model.mjs';

const scenario = process.argv[2];
if (!scenario) {
  for (const name of ['ok', 'tool', 'truncated', 'no-finish', 'auth', 'empty']) {
    const child = spawnSync(process.execPath, [fileURLToPath(import.meta.url), name], {
      input: 'sample', encoding: 'utf8', timeout: 5000,
      env: { ...process.env, DSH_NVIM_PROBE: '0' },
    });
    const frames = child.stdout.trim().split('\n').map(s => JSON.parse(s));
    assert.deepEqual(frames[0], { type: 'ready' });
    assert.equal(frames.length, 2);
    assert.equal(child.status, name === 'ok' ? 0 : 1);
    if (name === 'ok') assert.deepEqual(frames[1], { type: 'answer', text: 'done' });
    else assert.equal(frames[1].type, 'error');
    assert.ok(!child.stdout.includes('secret'));
  }
  console.log('DSH no-tool model stream checks passed');
} else {
  const llm = {
    providerRetryPolicy(provider) { assert.equal(provider, 'mock'); },
    async *stream({provider, model, tools, messages}) {
      assert.equal(provider, 'mock'); assert.equal(model, 'mock'); assert.deepEqual(tools, []);
      assert.deepEqual(messages, [{ role: 'user', content: [{ type: 'text', text: 'sample' }] }]);
      yield { type: 'reasoning-delta', text: 'secret' };
      if (scenario !== 'empty') yield { type: 'text-delta', index: 0, text: 'draft' };
      if (scenario === 'tool') yield { type: 'tool-call-delta' };
      if (scenario === 'no-finish') return;
      if (scenario === 'ok') yield { type: 'block-end', index: 0, block: { type: 'text', text: 'done' } };
      yield { type: 'finish', reason: scenario === 'auth' ? { kind: 'error', failure: { code: 'AUTH', message: 'secret' } } : { kind: scenario === 'truncated' ? 'length' : 'stop' } };
    },
  };
  apply({ llm, agentDefaultModel: { currentSelection: () => ({provider: 'mock', model: 'mock'}) },
    get(key) { if (key === 'appExit') return code => { process.exitCode = code; }; },
  });
}
