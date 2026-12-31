// The website's notification worker (web/push-sw.js), run here with a browser played around it (founder, 13 December
// 2026: « l'app ne crash pas »). Run: node --test apps/mobile/web_test/
// Every case a real notification can meet: Ouimoon closed, open in this tab or another, another site open, a notification
// badly formed or of a kind this version does not know, a browser that refuses to focus or to open a window.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';

const source = readFileSync(fileURLToPath(new URL('../web/push-sw.js', import.meta.url)), 'utf8');
const ORIGIN = 'https://ouimoon.com';
const ID = '1f0c9b2e-5d1a-4f7e-9c33-0a8d2b6e4f10';
/** Values made inside the worker's own scope, compared by their content. */
const plain = (value) => JSON.parse(JSON.stringify(value ?? null));

/** The worker in a fresh scope, with the windows of the browser and what it does with them. */
function worker({ windows = [], openWindow, matchAll, maxActions = 2, during = () => {} } = {}) {
  const listeners = {};
  const shown = [], opened = [], calls = [], waits = [];
  // What is on the locked phone now: one notification per tag, as the browser keeps them.
  const there = new Map();
  const dismiss = (tag) => { there.delete(tag); };
  // The worker's four seconds pass at once; [during] plays what the person does meanwhile.
  const setTimeout = (done, ms) => { waits.push(ms); Promise.resolve(during({ round: waits.length, there, dismiss, fire })).then(done); };
  const self = {
    location: new URL(`${ORIGIN}/push-sw.js`),
    addEventListener: (type, listener) => { listeners[type] = listener; },
    skipWaiting: () => { calls.push('skipWaiting'); return Promise.resolve(); },
    registration: {
      showNotification: (title, options) => {
        if (options.silent && options.vibrate) throw new TypeError('a silent notification cannot vibrate');
        shown.push({ title, ...options });
        there.set(options.tag, { title, ...options, close: () => dismiss(options.tag) });
        return Promise.resolve();
      },
      getNotifications: async ({ tag }) => [...there.values()].filter((n) => n.tag === tag),
    },
    Notification: { maxActions },
    clients: {
      claim: () => { calls.push('claim'); return Promise.resolve(); },
      matchAll: matchAll || (async () => windows),
      openWindow: openWindow || (async (url) => { opened.push(url); return {}; }),
    },
  };
  vm.runInNewContext(source, { self, URL, console, setTimeout });
  async function fire(type, event) {
    let work = Promise.resolve();
    listeners[type]({ ...event, waitUntil: (promise) => { work = promise; } });
    await work; // a rejected promise here would be an error left in the browser
  }
  return { listeners, shown, opened, calls, fire, there, waits };
}

function pushOf(value) {
  return { data: { json: () => (typeof value === 'function' ? value() : value) } };
}

function tab(url, { focus } = {}) {
  const messages = [];
  return {
    url, messages, focused: 0,
    focus() { this.focused++; return focus ? focus() : Promise.resolve(this); },
    postMessage(message) { messages.push(message); },
  };
}

function click(data) {
  let closed = false;
  return { notification: { data, close: () => { closed = true; } }, get closed() { return closed; } };
}

test('installs and takes over at once, so an update while Ouimoon is open replaces it without a reload', async () => {
  const w = worker();
  await w.fire('install', {});
  await w.fire('activate', {});
  assert.deepEqual(plain(w.calls), ['skipWaiting', 'claim']);
  assert.equal(w.listeners.fetch, undefined, 'it serves no file: a new delivery is never hidden behind an old copy');
});

test('a notification from the server is shown with its text, its kind and its id only', async () => {
  const w = worker();
  await w.fire('push', pushOf({ title: 'Places libres Douala → Yaoundé', body: 'Mercredi à 7 h 30 : 3 places.', kind: 'voyage_seats', id: ID }));
  assert.equal(w.shown.length, 1);
  assert.equal(w.shown[0].title, 'Places libres Douala → Yaoundé');
  assert.equal(w.shown[0].body, 'Mercredi à 7 h 30 : 3 places.');
  assert.equal(w.shown[0].tag, 'voyage_seats');
  assert.deepEqual(plain(w.shown[0].data), { id: ID, kind: 'voyage_seats' });
});

test('a kind this version does not know is shown like any other', async () => {
  const w = worker();
  await w.fire('push', pushOf({ title: 'Ouimoon', body: 'Nouveau', kind: 'future_kind', id: ID }));
  assert.equal(w.shown[0].tag, 'future_kind');
});

test('a badly formed notification never breaks: Ouimoon is shown, nothing else', async () => {
  const cases = [
    { data: null },
    pushOf(() => { throw new SyntaxError('not JSON'); }),
    pushOf(null), pushOf(42), pushOf('texte'), pushOf([1, 2]), pushOf({}),
    pushOf({ title: 12, body: { a: 1 }, kind: 'Type Inconnu!', id: '../../etc' }),
    pushOf({ title: '', body: null, kind: null, id: null }),
  ];
  for (const event of cases) {
    const w = worker();
    await w.fire('push', event);
    assert.equal(w.shown.length, 1);
    assert.equal(w.shown[0].title, 'Ouimoon');
    assert.equal(typeof w.shown[0].body, 'string');
    assert.equal(w.shown[0].tag, 'ouimoon');
    assert.deepEqual(plain(w.shown[0].data), { id: '', kind: '' });
  }
});

test('a notification far too long is cut, not refused', async () => {
  const w = worker();
  await w.fire('push', pushOf({ title: 'T'.repeat(500), body: 'B'.repeat(5000), kind: 'ride_wish', id: ID }));
  assert.equal(w.shown[0].title.length, 80);
  assert.equal(w.shown[0].body.length, 240);
});

test('touched while Ouimoon is closed: it opens, with the notification id in the address', async () => {
  const w = worker({ windows: [] });
  const event = click({ id: ID, kind: 'ride_wish' });
  await w.fire('notificationclick', event);
  assert.ok(event.closed);
  assert.deepEqual(plain(w.opened), [`${ORIGIN}/?n=${ID}`]);
});

test('touched while Ouimoon is open, in front or in another tab: that tab comes forward and is told, no new tab', async () => {
  const other = tab('https://www.google.com/search?q=taxi');
  const ouimoon = tab(`${ORIGIN}/#/voyages`);
  const w = worker({ windows: [other, ouimoon] });
  await w.fire('notificationclick', click({ id: ID, kind: 'drivers_nearby' }));
  assert.equal(ouimoon.focused, 1);
  assert.deepEqual(plain(ouimoon.messages), [{ ouimoonOpened: ID }]);
  assert.equal(other.focused, 0, 'never another site');
  assert.deepEqual(plain(w.opened), []);
});

test('only other sites open: Ouimoon opens in a new tab', async () => {
  const w = worker({ windows: [tab('https://www.google.com/'), tab('about:blank')] });
  await w.fire('notificationclick', click({ id: ID }));
  assert.deepEqual(plain(w.opened), [`${ORIGIN}/?n=${ID}`]);
});

test('a touched notification with no id or a bad id opens Ouimoon plainly and tells nothing', async () => {
  for (const data of [undefined, null, {}, { id: 'abc' }, { id: 42 }, { id: `${ID}?x=1` }]) {
    const ouimoon = tab(`${ORIGIN}/`);
    const w = worker({ windows: [ouimoon] });
    await w.fire('notificationclick', click(data));
    assert.equal(ouimoon.focused, 1);
    assert.deepEqual(plain(ouimoon.messages), [], JSON.stringify(data));
    const closed = worker({ windows: [] });
    await closed.fire('notificationclick', click(data));
    assert.deepEqual(plain(closed.opened), [`${ORIGIN}/`]);
  }
});

test('a browser that refuses to focus, to list its tabs or to open a window leaves no error', async () => {
  const stubborn = tab(`${ORIGIN}/`, { focus: () => Promise.reject(new Error('InvalidAccessError')) });
  const w = worker({ windows: [stubborn] });
  await w.fire('notificationclick', click({ id: ID }));
  assert.deepEqual(plain(w.opened), [`${ORIGIN}/?n=${ID}`], 'a new tab instead');

  const blind = worker({ matchAll: () => Promise.reject(new Error('down')) });
  await blind.fire('notificationclick', click({ id: ID }));
  assert.deepEqual(plain(blind.opened), [`${ORIGIN}/?n=${ID}`]);

  const refused = worker({ windows: [], openWindow: () => Promise.reject(new TypeError('not allowed')) });
  await refused.fire('notificationclick', click({ id: ID })); // resolves: nothing thrown

  const odd = worker({ windows: [{ url: 'not a url', focus() { throw new Error('never'); } }] });
  await odd.fire('notificationclick', click({ id: ID }));
  assert.deepEqual(plain(odd.opened), [`${ORIGIN}/?n=${ID}`]);
});

// Founder, 15 December 2026: « les notifications sonores et les rappels sonores c'est que pour une course et ça doit être
// arrêtable même téléphone verrouillé ».
const RIDE = { title: 'Ton chauffeur arrive dans 2 min', body: 'Prépare-toi à le rejoindre.', kind: 'driver_near' };
const sounds = (w) => w.shown.filter((n) => !n.silent).length;

test('only the rides make a sound; everything else arrives in silence', async () => {
  for (const kind of ['ride_wish', 'city_moment', 'weekly_rides', 'voyage_seats', 'drivers_nearby', 'voyage_match', 'reminder', 'future_kind', '']) {
    const w = worker();
    await w.fire('push', pushOf({ title: 'Ouimoon', body: 'x', kind, id: ID }));
    assert.equal(w.shown.length, 1, kind);
    assert.equal(w.shown[0].silent, true, kind);
    assert.equal(w.shown[0].vibrate, undefined, kind);
  }
  for (const kind of ['ride_proposal', 'nearby_client', 'driver_near', 'driver_arrived', 'driver_found', 'client_ring', 'ride_call']) {
    const w = worker();
    await w.fire('push', pushOf({ ...RIDE, kind }));
    assert.ok(!w.shown[0].silent && w.shown[0].vibrate.length > 0 && w.shown[0].renotify, kind);
  }
});

test('a ride rings again every four seconds, about twenty seconds in all, with a button to stop it', async () => {
  const w = worker();
  await w.fire('push', pushOf(RIDE));
  assert.equal(sounds(w), 6);
  assert.deepEqual(w.waits, [4000, 4000, 4000, 4000, 4000]);
  assert.deepEqual(plain(w.shown[0].actions), [{ action: 'stop', title: 'Arrêter la sonnerie' }]);
  const offline = worker();
  await offline.fire('push', pushOf({ ...RIDE, kind: 'nearby_client' }));
  assert.equal(sounds(offline), 1, 'a driver who is offline hears it once');
});

test('a client who left something rings the same way, and a message after the ride makes no sound', async () => {
  const ring = worker();
  await ring.fire('push', pushOf({ title: 'Ton client a oublié quelque chose', body: 'x', kind: 'client_ring' }));
  assert.equal(sounds(ring), 6);
  const message = worker();
  await message.fire('push', pushOf({ title: 'Message de ton client', body: 'x', kind: 'ride_message' }));
  assert.equal(sounds(message), 0);
});

test('a voice call rings until it is missed, and « Appel manqué » takes its place in silence', async () => {
  const alone = worker();
  await alone.fire('push', pushOf({ title: 'Ton client t’appelle', body: 'x', kind: 'ride_call' }));
  assert.equal(sounds(alone), 11, 'about forty-five seconds');
  const missed = worker({ during: async ({ round, fire }) => {
    if (round === 3) await fire('push', pushOf({ title: 'Appel manqué', body: 'x', kind: 'missed_call' }));
  } });
  await missed.fire('push', pushOf({ title: 'Ton client t’appelle', body: 'x', kind: 'ride_call' }));
  assert.equal(sounds(missed), 3, 'the caller gave up: the phone falls silent');
  assert.equal(missed.shown.at(-1).title, 'Appel manqué');
  assert.ok(missed.shown.at(-1).silent);
});

test('« Arrêter la sonnerie » on the locked phone: the sound stops at once, the text stays, Ouimoon does not open', async () => {
  const w = worker({ during: async ({ round, there, fire }) => {
    if (round === 2) await fire('notificationclick', { action: 'stop', notification: there.get('driver_near') });
  } });
  await w.fire('push', pushOf(RIDE));
  assert.equal(sounds(w), 2, 'nothing more after the button');
  const last = w.shown.at(-1);
  assert.ok(last.silent && last.title === RIDE.title && last.body === RIDE.body && !last.actions);
  assert.ok(w.there.has('driver_near'));
  assert.deepEqual(plain(w.opened), []);
});

test('swiped away or touched, it never comes back', async () => {
  const swiped = worker({ during: ({ round, dismiss }) => { if (round === 1) dismiss('driver_near'); } });
  await swiped.fire('push', pushOf(RIDE));
  assert.equal(sounds(swiped), 1);
  const touched = worker({ during: async ({ round, there, fire }) => {
    if (round === 1) await fire('notificationclick', { action: '', notification: there.get('driver_near') });
  } });
  await touched.fire('push', pushOf(RIDE));
  assert.equal(sounds(touched), 1);
  assert.deepEqual(plain(touched.opened), [`${ORIGIN}/`]);
});

test('Ouimoon on the screen rings by itself, and a phone without buttons hears it once', async () => {
  const open = worker({ windows: [{ ...tab(`${ORIGIN}/`), visibilityState: 'visible' }] });
  await open.fire('push', pushOf(RIDE));
  assert.equal(sounds(open), 1);
  const iphone = worker({ maxActions: 0 });
  await iphone.fire('push', pushOf(RIDE));
  assert.equal(sounds(iphone), 1);
  assert.equal(iphone.shown[0].actions, undefined);
});
