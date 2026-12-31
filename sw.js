'use strict';
/* Smart Produções — service worker do push (v78).
   Só notificação na barra do celular + contador no ícone.
   Não guarda cache do aplicativo: a atualização continua pelo link,
   sem prender versão antiga no aparelho. */
self.addEventListener('install', () => { self.skipWaiting(); });
self.addEventListener('activate', event => {
  event.waitUntil(self.clients.claim());
});
self.addEventListener('fetch', event => {
  // Rede sempre: nada de cache prendendo versão antiga.
  event.respondWith(fetch(event.request));
});
self.addEventListener('push', event => {
  let dados = {};
  try { dados = event.data ? event.data.json() : {}; } catch (e) { dados = {}; }
  const titulo = String(dados.titulo || 'Smart Produções').slice(0, 120);
  const corpo = String(dados.corpo || 'Você tem um aviso novo no aplicativo.').slice(0, 300);
  const destino = typeof dados.destino === 'string' && dados.destino.startsWith('/')
    ? dados.destino : '/';
  const naoLidas = Number(dados.naoLidas || 0);
  event.waitUntil((async () => {
    try {
      if (naoLidas > 0 && self.navigator && self.navigator.setAppBadge)
        await self.navigator.setAppBadge(Math.min(naoLidas, 99));
    } catch (e) {}
    await self.registration.showNotification(titulo, {
      body: corpo,
      icon: '/icon-192-v67.png',
      badge: '/icon-192-v67.png',
      tag: String(dados.tag || 'smart-producoes').slice(0, 80),
      renotify: true,
      data: { destino }
    });
  })());
});
self.addEventListener('notificationclick', event => {
  event.notification.close();
  const destino = (event.notification.data && event.notification.data.destino) || '/';
  event.waitUntil((async () => {
    const janelas = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
    for (const janela of janelas) {
      try {
        const url = new URL(janela.url);
        if (url.origin === self.location.origin) {
          await janela.focus();
          if ('navigate' in janela) await janela.navigate(destino).catch(() => {});
          return;
        }
      } catch (e) {}
    }
    await self.clients.openWindow(destino);
  })());
});
/* Assinatura trocou/expirou no navegador: avisa a página aberta para
   renovar; sem página aberta, a próxima entrada renova ao ativar. */
self.addEventListener('pushsubscriptionchange', event => {
  event.waitUntil((async () => {
    const janelas = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
    janelas.forEach(j => j.postMessage({ tipo: 'push-assinatura-mudou' }));
  })());
});
