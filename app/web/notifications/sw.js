// Notifications web (Web Push) de Lyrics & Vocab : un mot au hasard, sa fiche au toucher.
// Dossier à part (portée /notifications/) : ne remplace pas le service worker de Flutter.
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (evenement) => evenement.waitUntil(self.clients.claim()));

self.addEventListener('push', (evenement) => {
  let donnees = {};
  try {
    donnees = evenement.data ? evenement.data.json() : {};
  } catch (e) {}
  evenement.waitUntil(
    self.registration.showNotification(donnees.titre || 'Lyrics & Vocab', {
      body: donnees.texte || '',
      icon: '../icons/Icon-192.png',
      badge: '../favicon-48.png',
      tag: 'mot',
      data: { mot: donnees.mot_id || null },
    })
  );
});

self.addEventListener('notificationclick', (evenement) => {
  evenement.notification.close();
  const mot = evenement.notification.data && evenement.notification.data.mot;
  const cible = new URL(mot ? '../?mot=' + encodeURIComponent(mot) : '../', self.location.href).href;
  evenement.waitUntil(
    // L'application déjà ouverte est contrôlée par le service worker de Flutter : « navigate »
    // y est refusé ; une nouvelle fenêtre s'ouvre alors sur la fiche.
    self.clients
      .matchAll({ type: 'window', includeUncontrolled: true })
      .then((fenetres) => {
        const ouverte = fenetres.find((f) => new URL(f.url).origin === self.location.origin);
        if (!ouverte) return self.clients.openWindow(cible);
        return ouverte
          .navigate(cible)
          .then((f) => (f || ouverte).focus())
          .catch(() => self.clients.openWindow(cible));
      })
  );
});
