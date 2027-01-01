// Ouimoon: the notifications of the website (founder, 13 December 2026), standard Web Push. This worker only shows what
// the server sent (a title, a text, a kind and the notification's own id) and opens Ouimoon when it is touched. It
// caches nothing and fetches nothing.
'use strict';

self.addEventListener('install', () => { self.skipWaiting(); });
self.addEventListener('activate', (event) => { event.waitUntil(self.clients.claim()); });

const ID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const KIND = /^[a-z_]{3,24}$/;
// Founder, 15 December 2026: « les notifications sonores et les rappels sonores c'est que pour une course et ça doit être
// arrêtable même téléphone verrouillé ». Only these kinds make a sound (same list as PushSender.RINGING); the others are silent.
// The end of a ride rings too (founder, 1 January 2027: « une alerte insistante »): the client's question, the driver's reminder.
const RINGING = ['ride_proposal', 'nearby_client', 'driver_near', 'driver_arrived', 'driver_found', 'client_ring', 'ride_call', 'arrival_question', 'ride_end'];
// The phone plays its notification sound once: a ride rings again every four seconds, about twenty seconds in all, until
// « Arrêter la sonnerie », a swipe or a touch. Not for a driver who is offline, nor where a notification cannot carry a button.
// A voice call (founder, 31 December 2026) rings as long as the caller waits, forty-five seconds at most.
const REPEATED = ['ride_proposal', 'driver_near', 'driver_arrived', 'driver_found', 'client_ring', 'ride_call', 'arrival_question', 'ride_end'];
const RINGS = 6, CALL_RINGS = 11, RING_EVERY = 4000, STOP = 'stop';
const VIBRATION = [300, 150, 300, 150, 300];
const stopped = new Set();

const pause = (ms) => new Promise((done) => { setTimeout(done, ms); });
const buttons = () => { try { return self.Notification.maxActions > 0; } catch (e) { return false; } };

/** Whether Ouimoon is on the screen: it rings by itself there, with the sound the person chose. */
async function onScreen() {
  try {
    const windows = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
    return windows.some((w) => w.visibilityState === 'visible' && new URL(w.url).origin === self.location.origin);
  } catch (e) { return false; }
}

/** Rings again while this very notification is still there and nobody stopped it. Never leaves an error behind. */
async function keepRinging(title, options) {
  const ring = options.data.ring;
  try {
    for (let i = 1; i < (options.data.kind === 'ride_call' ? CALL_RINGS : RINGS); i++) {
      await pause(RING_EVERY);
      const there = await self.registration.getNotifications({ tag: options.tag });
      if (stopped.has(ring) || !there.some((n) => n.data && n.data.ring === ring) || await onScreen()) return;
      await self.registration.showNotification(title, options);
    }
  } catch (e) { /* the phone refused: it rang once at least */ } finally { stopped.delete(ring); }
}

self.addEventListener('push', (event) => {
  let data = {};
  try { data = event.data ? event.data.json() : {}; } catch (e) { data = {}; }
  if (data === null || typeof data !== 'object') data = {};
  const title = typeof data.title === 'string' && data.title ? data.title.slice(0, 80) : 'Ouimoon';
  const body = typeof data.body === 'string' ? data.body.slice(0, 240) : '';
  const id = typeof data.id === 'string' && ID.test(data.id) ? data.id : '';
  const kind = typeof data.kind === 'string' && KIND.test(data.kind) ? data.kind : '';
  const options = {
    body,
    icon: '/icons/Icon-192.png',
    badge: '/icons/Icon-192.png',
    // « Appel manqué » takes the place of the call that was ringing.
    tag: kind === 'missed_call' ? 'ride_call' : kind || 'ouimoon',
    data: { id, kind },
  };
  if (!RINGING.includes(kind)) {
    options.silent = true;
    event.waitUntil(self.registration.showNotification(title, options));
    return;
  }
  // A phone that cannot vibrate, or refuses, ignores these.
  Object.assign(options, { vibrate: VIBRATION, renotify: true });
  const repeated = REPEATED.includes(kind) && buttons();
  if (repeated) {
    options.data.ring = `${Date.now()}-${Math.random().toString(36).slice(2, 10)}`;
    options.actions = [{ action: STOP, title: 'Arrêter la sonnerie' }];
  }
  event.waitUntil((async () => {
    await self.registration.showNotification(title, options);
    if (repeated) await keepRinging(title, options);
  })());
});

self.addEventListener('notificationclick', (event) => {
  const data = event.notification.data || {};
  if (data.ring) stopped.add(data.ring);
  if (event.action === STOP) {
    // The sound stops and the text stays, in silence: the person can still read it and open Ouimoon from it.
    const { title, body, icon, badge, tag } = event.notification;
    event.waitUntil(self.registration.showNotification(title, { body, icon, badge, tag, silent: true, data: { id: data.id || '', kind: data.kind || '' } })
      .catch(() => { event.notification.close(); }));
    return;
  }
  event.notification.close();
  const id = typeof data.id === 'string' && ID.test(data.id) ? data.id : '';
  const address = new URL('/', self.location.origin);
  if (id) address.searchParams.set('n', id);
  event.waitUntil((async () => {
    // Founder, 13 December 2026 (« l'app ne crash pas »): whatever fails here, the touch still opens Ouimoon or does
    // nothing at all; it never leaves an error behind.
    let windows = [];
    try { windows = await self.clients.matchAll({ type: 'window', includeUncontrolled: true }); } catch (e) { windows = []; }
    for (const client of windows) {
      let origin = '';
      try { origin = new URL(client.url).origin; } catch (e) { continue; }
      if (origin !== self.location.origin) continue;
      try {
        // Ouimoon is already open: it comes to the front and is told which notification was touched.
        await client.focus();
        if (id) client.postMessage({ ouimoonOpened: id });
        return;
      } catch (e) { /* that tab cannot come to the front: the next one, or a new one */ }
    }
    try { await self.clients.openWindow(address.href); } catch (e) { /* the browser refused: nothing more to do */ }
  })());
});
