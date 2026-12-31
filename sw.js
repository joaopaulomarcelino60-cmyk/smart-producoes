'use strict';
/* Smart Produções v92: service worker antigo se remove.
   Sem notificação externa, sem contador no ícone e sem cache. */
self.addEventListener('install', () => { self.skipWaiting(); });
self.addEventListener('activate', event => {
  event.waitUntil((async () => {
    try {
      if (self.navigator && self.navigator.clearAppBadge)
        await self.navigator.clearAppBadge();
    } catch (e) {}
    try { await self.registration.unregister(); } catch (e) {}
    const janelas = await self.clients.matchAll({ type: 'window' });
    janelas.forEach(j => { try { j.navigate(j.url); } catch (e) {} });
  })());
});
