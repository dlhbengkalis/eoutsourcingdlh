/* e-Outsourcing: simpan berkas aplikasi di perangkat agar dapat dibuka tanpa internet.
 * Selama tersambung versi terbaru selalu diambil lebih dulu; salinan dipakai bila jaringan gagal atau lebih dari 4 detik.
 * Panggilan API dan foto (host lain) tidak disentuh dan tidak disimpan di sini.
 * Naikkan angka V dan ?v= di index.html setiap berkas di bawah diganti. */
var V = 'eo-shell-102', Q = '?v=102';
var CORE = ['./', 'config.js', 'lokal.js' + Q, 'supa.js' + Q, 'data.js' + Q, 'regu.js' + Q, 'masuk.js' + Q, 'harian.js' + Q, 'manifest.webmanifest', 'icons/logo.svg', 'fonts/Inter-latin.woff'];
self.addEventListener('install', function (e) {
  // pra-simpan berkas inti; kegagalan satu berkas tidak membatalkan pemasangan
  e.waitUntil(caches.open(V).then(function (c) {
    return Promise.all(CORE.map(function (u) { return c.add(new Request(u, { cache: 'reload' })).catch(function () {}); }));
  }).then(function () { return self.skipWaiting(); }));
});
self.addEventListener('activate', function (e) {
  e.waitUntil(caches.keys().then(function (ks) {
    return Promise.all(ks.filter(function (k) { return k.indexOf('eo-shell-') === 0 && k !== V; }).map(function (k) { return caches.delete(k); }));
  }).then(function () { return self.clients.claim(); }));
});
self.addEventListener('fetch', function (e) {
  var r = e.request;
  if (r.method !== 'GET') return;
  var u = new URL(r.url);
  if (u.origin !== location.origin || /\.(apk|sql)$/.test(u.pathname) || /\/sw\.js$/.test(u.pathname)) return;
  var halaman = r.mode === 'navigate', tetap = /\/(icons|fonts)\//.test(u.pathname), kunci = halaman && /\/(index\.html)?$/.test(u.pathname) ? './' : r;
  e.respondWith(caches.open(V).then(function (c) {
    return c.match(kunci).then(function (hit) {
      var net = (halaman ? fetch(u.href, { cache: 'no-cache', credentials: 'same-origin' }) : fetch(r, tetap ? {} : { cache: 'no-cache' })).then(function (res) {
        if (res.ok && !res.redirected) c.put(kunci, res.clone());
        return res.status >= 500 && hit ? hit : res;
      });
      if (!hit) return net;
      if (tetap) { net.catch(function () {}); return hit; }
      return Promise.race([net.catch(function () { return hit; }), new Promise(function (ok) { setTimeout(function () { ok(hit); }, 4000); })]);
    });
  }));
});
