// The start of the site (web/flutter_bootstrap.js), run here with a browser played around it. Run:
// node --test apps/mobile/web_test/
// The tester's recording of 16 December 2026: on a weak network one font did not come, and the app, which never asks for
// it again, showed crossed boxes instead of its icons until it was closed.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';

const source = readFileSync(fileURLToPath(new URL('../web/flutter_bootstrap.js', import.meta.url)), 'utf8')
  .replace('{{flutter_js}}', '').replace('{{flutter_build_config}}', '');
const SITE = 'https://chauffeur.ouimoon.com/';
const ICONS = 'assets/fonts/MaterialIcons-Regular.otf';

/** The page once its start script ran; [answers]: what the network does at each request, the last one repeated. */
function page(answers) {
  const asked = [], waits = [];
  let loaded = 0;
  const window = {
    localStorage: { getItem: () => null },
    addEventListener() {},
    fetch: async (input, init) => {
      asked.push({ url: typeof input === 'string' ? input : input.url, init });
      const answer = answers[Math.min(asked.length, answers.length) - 1];
      return answer();
    },
  };
  const document = { baseURI: SITE, getElementById: () => null, createElement: () => ({}), head: { appendChild() {} } };
  const setTimeout = (done, ms) => { waits.push(ms); queueMicrotask(done); };
  vm.runInNewContext(source, { window, document, URL, Response, Promise, setTimeout, location: new URL(SITE),
    _flutter: { loader: { load: () => { loaded++; } } } });
  return { window, asked, waits, loaded: () => loaded };
}
const good = (text = 'police') => () => new Response(text, { status: 200, headers: { 'content-type': 'font/otf' } });
const down = () => { throw new TypeError('Failed to fetch'); };
/** A font whose second half never comes. */
const cut = () => new Response(new ReadableStream({ start(c) { c.enqueue(new Uint8Array([1, 2])); c.error(new TypeError('cut')); } }));

test('the app starts, and everything the network gives at once is asked once', async () => {
  const p = page([good()]);
  assert.equal(p.loaded(), 1);
  const answer = await p.window.fetch(ICONS);
  assert.equal(await answer.text(), 'police');
  assert.equal(answer.headers.get('content-type'), 'font/otf');
  assert.equal(p.asked.length, 1);
});

for (const [name, first] of [['does not come', down], ['is cut half way', cut], ['meets a server restarting', () => new Response('', { status: 502 })]]) {
  test(`a font that ${name} is asked again`, async () => {
    const p = page([first, first, good()]);
    const answer = await p.window.fetch(ICONS);
    assert.equal(answer.status, 200);
    assert.equal(await answer.text(), 'police');
    assert.equal(p.asked.length, 3);
    assert.ok(p.waits.includes(500) && p.waits.includes(1500), `${p.waits}`);
  });
}

test('the list of the fonts too', async () => {
  const p = page([down, good('[]')]);
  assert.equal(await (await p.window.fetch('assets/FontManifest.json')).text(), '[]');
});

test('without any network the answer still comes, after four tries', async () => {
  const p = page([down]);
  await assert.rejects(p.window.fetch(ICONS), /Failed to fetch/);
  assert.equal(p.asked.length, 4);
  const broken = page([() => new Response('', { status: 503 })]);
  assert.equal((await broken.window.fetch(ICONS)).status, 503);
  assert.equal(broken.asked.length, 4);
});

test('a missing file is not asked again', async () => {
  const p = page([() => new Response('', { status: 404 })]);
  assert.equal((await p.window.fetch(ICONS)).status, 404);
  assert.equal(p.asked.length, 1);
});

test('nothing but the files of the app is ever sent twice: not a payment, not a ride, not another site', async () => {
  for (const [input, init] of [
    ['/api/payments', { method: 'POST', body: '{}' }], ['/api/rides/current', undefined],
    [`${SITE}assets/fonts/x.otf`, { method: 'POST' }], ['https://maps.googleapis.com/assets/x.otf', undefined],
    [{ url: `${SITE}assets/fonts/x.otf`, method: 'POST' }, undefined],
  ]) {
    const p = page([down]);
    await assert.rejects(p.window.fetch(input, init));
    assert.equal(p.asked.length, 1, JSON.stringify(input));
    assert.equal(p.asked[0].init, init, 'sent as it was');
  }
});
