// The administration's notification worker (web/push-sw.js), run here with a browser played around it (founder, 16 December
// 2026). Run: node --test apps/admin/web_test/
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';

const source = readFileSync(fileURLToPath(new URL('../web/push-sw.js', import.meta.url)), 'utf8');
const server = readFileSync(fileURLToPath(new URL('../../../backend/src/main/java/com/waka/identity/admin/StaffNotices.java', import.meta.url)), 'utf8');
const ORIGIN = 'https://admin.ouimoon.com';
const plain = (value) => JSON.parse(JSON.stringify(value ?? null));

function worker({ windows = [], openWindow, matchAll } = {}) {
  const listeners = {}, shown = [], opened = [], calls = [];
  const self = {
    location: new URL(`${ORIGIN}/push-sw.js`),
    addEventListener: (type, listener) => { listeners[type] = listener; },
    skipWaiting: () => { calls.push('skipWaiting'); return Promise.resolve(); },
    registration: {
      showNotification: (title, options) => {
        if (options.silent && options.vibrate) throw new TypeError('a silent notification cannot vibrate');
        shown.push({ title, ...options });
        return Promise.resolve();
      },
    },
    clients: {
      claim: () => { calls.push('claim'); return Promise.resolve(); },
      matchAll: matchAll || (async () => windows),
      openWindow: openWindow || (async (url) => { opened.push(url); return {}; }),
    },
  };
  vm.runInNewContext(source, { self, URL, console });
  async function fire(type, event) {
    let work = Promise.resolve();
    listeners[type]({ ...event, waitUntil: (promise) => { work = promise; } });
    await work; // a rejected promise here would be an error left in the browser
  }
  return { listeners, shown, opened, calls, fire };
}
const pushOf = (value) => ({ data: { json: () => (typeof value === 'function' ? value() : value) } });
function tab(url, { focus } = {}) {
  const messages = [];
  return { url, messages, focused: 0, focus() { this.focused++; return focus ? focus() : Promise.resolve(this); }, postMessage(m) { messages.push(m); } };
}
function click(data) {
  let closed = false;
  return { notification: { data, close: () => { closed = true; } }, get closed() { return closed; } };
}
const WORK = { title: '2 dossiers de chauffeur à examiner', body: 'Touche pour ouvrir l’administration.', kind: 'staff_notice', about: 'work', section: 'applications' };
const DANGER = { title: 'Danger signalé', body: 'Un problème de sécurité sur un trajet.', kind: 'staff_urgent', about: 'danger', section: 'assistance' };

test('installs at once and serves no file', async () => {
  const w = worker();
  await w.fire('install', {});
  await w.fire('activate', {});
  assert.deepEqual(plain(w.calls), ['skipWaiting', 'claim']);
  assert.equal(w.listeners.fetch, undefined, 'a new delivery is never hidden behind an old copy');
});

test('the ordinary work arrives in silence, in one notification that replaces the one before', async () => {
  const w = worker();
  await w.fire('push', pushOf(WORK));
  await w.fire('push', pushOf({ ...WORK, title: '3 nouveautés dans ton travail', section: 'notices' }));
  assert.deepEqual(w.shown.map((n) => [n.silent, n.vibrate, n.tag]), [[true, undefined, 'staff_notice-work'], [true, undefined, 'staff_notice-work']]);
  assert.deepEqual(plain(w.shown[0].data), { section: 'applications' });
});

test('« Son pour les urgences »: one sound, once, and one urgent subject never hides the other', async () => {
  const w = worker();
  await w.fire('push', pushOf(DANGER));
  await w.fire('push', pushOf({ ...DANGER, title: 'Retraits d’argent arrêtés', about: 'withdrawals_stopped', section: 'finance' }));
  assert.equal(w.shown.length, 2, 'never rung again');
  for (const n of w.shown) assert.ok(!n.silent && n.vibrate.length > 0 && n.renotify);
  assert.notEqual(w.shown[0].tag, w.shown[1].tag);
});

test('the kind that rings is the one the server sends for urgent things, and no other', () => {
  const urgent = server.match(/ORDINARY = "([a-z_]+)", URGENT = "([a-z_]+)"/);
  assert.ok(urgent);
  assert.deepEqual(source.match(/RINGING = \[([^\]]*)\]/)[1], `'${urgent[2]}'`);
});

test('a badly formed notification never breaks, and cannot name an address', async () => {
  for (const event of [{ data: null }, pushOf(() => { throw new SyntaxError('not JSON'); }), pushOf(null), pushOf(42), pushOf([1]), pushOf({}),
    pushOf({ title: 12, body: {}, kind: 'Inconnu !', about: '../x', section: 'https://exemple.cm' })]) {
    const w = worker();
    await w.fire('push', event);
    assert.equal(w.shown.length, 1);
    assert.equal(w.shown[0].title, 'Ouimoon admin');
    assert.equal(w.shown[0].silent, true);
    assert.deepEqual(plain(w.shown[0].data), { section: 'notices' });
  }
  const long = worker();
  await long.fire('push', pushOf({ ...WORK, title: 'T'.repeat(500), body: 'B'.repeat(5000) }));
  assert.equal(long.shown[0].title.length, 80);
  assert.equal(long.shown[0].body.length, 240);
});

test('the administration already open is told that something arrived; other sites are not', async () => {
  const admin = tab(`${ORIGIN}/`), other = tab('https://ouimoon.com/');
  await worker({ windows: [other, admin] }).fire('push', pushOf(WORK));
  assert.deepEqual(plain(admin.messages), [{ ouimoonAdmin: 'arrived' }]);
  assert.deepEqual(other.messages, []);
});

test('touched: the open administration comes forward with the page to open, or a new one opens on it', async () => {
  const admin = tab(`${ORIGIN}/`), w = worker({ windows: [tab('https://ouimoon.com/'), admin] }), event = click({ section: 'finance' });
  await w.fire('notificationclick', event);
  assert.ok(event.closed && admin.focused === 1);
  assert.deepEqual(plain(admin.messages), [{ ouimoonAdmin: 'open', section: 'finance' }]);
  assert.deepEqual(w.opened, []);
  const closed = worker();
  await closed.fire('notificationclick', click({ section: 'finance' }));
  assert.deepEqual(plain(closed.opened), [`${ORIGIN}/?avis=finance`]);
  for (const data of [undefined, null, {}, { section: 'a&b=c' }, { section: 42 }]) {
    const bad = worker();
    await bad.fire('notificationclick', click(data));
    assert.deepEqual(plain(bad.opened), [`${ORIGIN}/?avis=notices`]);
  }
});

test('a browser that refuses everything leaves no error', async () => {
  const stubborn = worker({ windows: [tab(`${ORIGIN}/`, { focus: () => Promise.reject(new Error('InvalidAccessError')) })] });
  await stubborn.fire('notificationclick', click({ section: 'team' }));
  assert.deepEqual(plain(stubborn.opened), [`${ORIGIN}/?avis=team`]);
  await worker({ matchAll: () => Promise.reject(new Error('down')) }).fire('push', pushOf(WORK));
  await worker({ openWindow: () => Promise.reject(new TypeError('not allowed')) }).fire('notificationclick', click({}));
});
