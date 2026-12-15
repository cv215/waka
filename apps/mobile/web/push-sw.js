// Ouimoon: the notifications of the website (founder, 13 December 2026), standard Web Push. This worker only shows what
// the server sent (a title, a text, a kind and the notification's own id) and opens Ouimoon when it is touched. It
// caches nothing and fetches nothing.
'use strict';

self.addEventListener('install', () => { self.skipWaiting(); });
self.addEventListener('activate', (event) => { event.waitUntil(self.clients.claim()); });

const ID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const KIND = /^[a-z_]{3,24}$/;
// Founder, 15 December 2026 (« Sonnerie + notification »): a new ride for the driver, the client's driver two minutes away
// or there: the locked phone vibrates with its own notification sound.
const URGENT = ['ride_proposal', 'driver_near', 'driver_arrived'];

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
    tag: kind || 'ouimoon',
    data: { id, kind },
  };
  // A phone that cannot vibrate, or refuses, ignores these.
  if (URGENT.includes(kind)) Object.assign(options, { vibrate: [300, 150, 300, 150, 300], renotify: true });
  event.waitUntil(self.registration.showNotification(title, options));
});

self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  const data = event.notification.data || {};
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
