// Ouimoon admin: what waits in somebody's work, on the phones that person chose (founder, 16 December 2026), standard Web
// Push. This worker only shows what the server sent (a title, a text, a kind and the page to open) and opens the
// administration when it is touched. It caches nothing and fetches nothing.
'use strict';

self.addEventListener('install', () => { self.skipWaiting(); });
self.addEventListener('activate', (event) => { event.waitUntil(self.clients.claim()); });

const KIND = /^[a-z_]{3,24}$/;
const SECTION = /^[A-Za-z]{3,24}$/;
// « Son pour les urgences »: a reported danger and stopped withdrawals make one short sound, once (same kind as
// StaffNotices.URGENT on the server); everything else is silent.
const RINGING = ['staff_urgent'];
const VIBRATION = [300, 150, 300];

const text = (value, longest) => (typeof value === 'string' ? value.slice(0, longest) : '');

async function windows() {
  try {
    const all = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
    return all.filter((one) => { try { return new URL(one.url).origin === self.location.origin; } catch (e) { return false; } });
  } catch (e) { return []; }
}

self.addEventListener('push', (event) => {
  let data = {};
  try { data = event.data ? event.data.json() : {}; } catch (e) { data = {}; }
  if (data === null || typeof data !== 'object') data = {};
  const kind = KIND.test(text(data.kind, 25)) ? data.kind : 'staff_notice';
  const about = KIND.test(text(data.about, 25)) ? data.about : 'work';
  const section = SECTION.test(text(data.section, 25)) ? data.section : 'notices';
  const urgent = RINGING.includes(kind);
  const options = {
    body: text(data.body, 240),
    icon: '/icons/Icon-192.png',
    badge: '/icons/Icon-192.png',
    // The ordinary work is one notification that says it all: the last one replaces the one before. Each urgent subject
    // has its own, so that neither hides the other.
    tag: `${kind}-${about}`,
    data: { section },
  };
  // A phone that cannot vibrate, or refuses, ignores these.
  if (urgent) Object.assign(options, { vibrate: VIBRATION, renotify: true, requireInteraction: true });
  else options.silent = true;
  event.waitUntil((async () => {
    await self.registration.showNotification(text(data.title, 80) || 'Ouimoon admin', options);
    // The administration open on this phone: its bell says that something arrived.
    for (const one of await windows()) { try { one.postMessage({ ouimoonAdmin: 'arrived' }); } catch (e) { /* that tab is gone */ } }
  })());
});

self.addEventListener('notificationclick', (event) => {
  const data = event.notification.data || {};
  const section = SECTION.test(text(data.section, 25)) ? data.section : 'notices';
  event.notification.close();
  event.waitUntil((async () => {
    // Whatever fails here, the touch still opens the administration or does nothing at all; it leaves no error behind.
    for (const one of await windows()) {
      try {
        await one.focus();
        one.postMessage({ ouimoonAdmin: 'open', section });
        return;
      } catch (e) { /* that tab cannot come to the front: the next one, or a new one */ }
    }
    const address = new URL('/', self.location.origin);
    address.searchParams.set('avis', section);
    try { await self.clients.openWindow(address.href); } catch (e) { /* the browser refused: nothing more to do */ }
  })());
});
