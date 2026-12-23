// CIFER's own SDK against the stand-in. If the SDK is content, the stand-in is close enough to test ciferOS with.
//   CIFER_SDK=/path/to/the/sdk node --test tests/mock-vault.test.mjs
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { test } from 'node:test';
import { pathToFileURL } from 'node:url';

const sdk = process.env.CIFER_SDK;
const load = f => import(pathToFileURL(`${sdk}/${f}`));

test('CIFER’s SDK can use it from start to end', { skip: !sdk && 'set CIFER_SDK' }, async () => {
  const { supportsDevice, startDevice, pollDevice, refreshSession, revoke } = await load('auth.mjs');
  const { VaultClient } = await load('client.mjs');
  const mock = spawn(process.execPath, [new URL('mock-vault.mjs', import.meta.url).pathname], { stdio: ['ignore', 'pipe', 'inherit'] });
  try {
    const [line] = await once(mock.stdout, 'data');
    const { origin } = JSON.parse(line), fetchImpl = fetch;
    assert.equal(await supportsDevice({ origin, fetchImpl }), true);
    const pending = await startDevice({ origin, fetchImpl });
    await assert.rejects(pollDevice(pending, { origin, fetchImpl }), { code: 'PENDING' });
    let session = await pollDevice(pending, { origin, fetchImpl });
    session = await refreshSession(session, { origin });
    const vault = new VaultClient({ origin, getToken: () => session.accessToken });
    const { rooms } = await vault.listRooms();
    assert.equal(rooms.length, 2);
    const small = Buffer.from('hello'), large = Buffer.alloc(12 << 20, 7);
    for (const [name, bytes] of [['small.age', small], ['large.age', large]]) {
      const r = await vault.addFile(rooms[0].id, { name, bytes });
      assert.equal(r.verified, true);
      const back = await vault.downloadFile(rooms[0].id, r.id);
      assert.deepEqual(back.data, bytes);
    }
    assert.equal((await vault.listFiles(rooms[0].id)).files.length, 2);
    await assert.rejects(vault.addFile(rooms[1].id, { name: 'x', bytes: small }), /read-only/);
    await revoke(session, { origin, fetchImpl });
    await assert.rejects(vault.listRooms(), { code: 'RECONNECT' });
  } finally { mock.kill(); }
});
