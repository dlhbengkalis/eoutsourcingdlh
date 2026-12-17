/* e-Outsourcing: penyimpanan di perangkat (IndexedDB), isi selalu terenkripsi AES-GCM.
 * Kunci dibuat di perangkat ini, tidak dapat diekspor, dan tidak pernah ditulis sebagai teks.
 * Janji (Promise) simpan() baru selesai setelah transaksi tuntas DAN isinya berhasil dibaca ulang. */
(function () {
  'use strict';
  var NAMA = 'eo_lokal', db = null, membuka = null, kunci = null;

  function galat(e) {
    var penuh = e && (e.name === 'QuotaExceededError' || /quota|full|space/i.test(String(e.message)));
    var x = new Error(penuh ? 'Penyimpanan perangkat penuh.' : 'Penyimpanan di perangkat ini tidak dapat dipakai.');
    x.lokal = true; x.penuh = penuh; x.asal = String((e && (e.name + ': ' + e.message)) || e);
    return x;
  }
  function janji(r) { return new Promise(function (ok, no) { r.onsuccess = function () { ok(r.result); }; r.onerror = function () { no(r.error); }; }); }
  function buka() {
    if (db) return Promise.resolve(db);
    if (membuka) return membuka;
    membuka = new Promise(function (ok, no) {
      if (!window.indexedDB || !window.crypto || !crypto.subtle) { no(new Error('tidak didukung')); return; }
      var r = indexedDB.open(NAMA, 1);
      r.onupgradeneeded = function () {
        var d = r.result;
        d.createObjectStore('kunci'); d.createObjectStore('isi');
        d.createObjectStore('antrean', { keyPath: 'id' }).createIndex('pemilik', 'pemilik');
      };
      r.onsuccess = function () { db = r.result; db.onversionchange = db.onclose = function () { try { db.close(); } catch (e) { /* abaikan */ } db = null; }; ok(db); };
      r.onerror = function () { no(r.error); };
      r.onblocked = function () { no(new Error('terkunci')); };
    }).then(function (d) { membuka = null; return d; }, function (e) { membuka = null; throw e; });
    return membuka;
  }
  // jalankan satu transaksi; selesai hanya bila transaksi benar-benar tuntas
  function tx(toko, mode, f, ulang) {
    return buka().then(function (d) {
      return new Promise(function (ok, no) {
        var t, r;
        try { t = d.transaction(toko, mode, { durability: 'strict' }); } catch (e) { db = null; if (!ulang) { tx(toko, mode, f, true).then(ok, no); return; } no(e); return; }
        t.oncomplete = function () { ok(r && r.result); };
        t.onabort = function () { no(t.error || new Error('dibatalkan')); };
        t.onerror = function () { /* ditangani onabort */ };
        try { r = f(t.objectStore(toko)); } catch (e) { try { t.abort(); } catch (x) { /* abaikan */ } no(e); }
      });
    });
  }
  function ambilKunci() {
    if (kunci) return Promise.resolve(kunci);
    return tx('kunci', 'readonly', function (s) { return s.get('k1'); }).then(function (k) {
      if (k) { kunci = k; return k; }
      return crypto.subtle.generateKey({ name: 'AES-GCM', length: 256 }, false, ['encrypt', 'decrypt']).then(function (baru) {
        // tab lain bisa saja membuat kunci lebih dulu: yang pertama tersimpan yang dipakai
        return tx('kunci', 'readwrite', function (s) { var g = s.get('k1'); g.onsuccess = function () { if (!g.result) s.put(baru, 'k1'); }; return g; })
          .then(function () { return tx('kunci', 'readonly', function (s) { return s.get('k1'); }); })
          .then(function (x) { if (!x) throw new Error('kunci tidak tersimpan'); kunci = x; return x; });
      });
    });
  }
  function segel(nama, v) {
    return ambilKunci().then(function (k) {
      var iv = crypto.getRandomValues(new Uint8Array(12)), te = new TextEncoder();
      return crypto.subtle.encrypt({ name: 'AES-GCM', iv: iv, additionalData: te.encode(nama) }, k, te.encode(JSON.stringify(v))).then(function (d) { return { iv: iv, d: d }; });
    });
  }
  function bukaSegel(nama, x) {
    return ambilKunci().then(function (k) {
      return crypto.subtle.decrypt({ name: 'AES-GCM', iv: x.iv, additionalData: new TextEncoder().encode(nama) }, k, x.d);
    }).then(function (b) { return JSON.parse(new TextDecoder().decode(b)); });
  }

  function simpan(nama, v) {
    return segel(nama, v).then(function (x) { return tx('isi', 'readwrite', function (s) { return s.put(x, nama); }); })
      .then(function () { return ambil(nama, true); })
      .then(function (y) { if (JSON.stringify(y) !== JSON.stringify(v)) throw new Error('isi tidak sama'); return true; })
      .catch(function (e) { throw galat(e); });
  }
  function ambil(nama, ketat) {
    return tx('isi', 'readonly', function (s) { return s.get(nama); }).then(function (x) { return x ? bukaSegel(nama, x) : null; })
      .catch(function (e) { if (ketat) throw e; return null; });
  }
  function hapus(nama) { return tx('isi', 'readwrite', function (s) { return s.delete(nama); }).catch(function () {}); }

  /* antrean: satu baris per kiriman. Status dan waktu dapat dibaca untuk urutan; isi (payload) terenkripsi. */
  function aBaca(x) {
    return bukaSegel('q|' + x.id, x).then(function (p) {
      return { id: x.id, pemilik: x.pemilik, fn: x.fn, at: x.at, status: x.status, sewa: x.sewa || 0, coba: x.coba || 0, berikut: x.berikut || 0, galat: x.galat || '', payload: p };
    });
  }
  function aSimpan(it) {
    return segel('q|' + it.id, it.payload).then(function (s) {
      var b = { id: it.id, pemilik: it.pemilik, fn: it.fn, at: it.at, status: it.status, sewa: it.sewa || 0, coba: it.coba || 0, berikut: it.berikut || 0, galat: it.galat || '', iv: s.iv, d: s.d };
      return tx('antrean', 'readwrite', function (o) { return o.put(b); });
    }).then(function () { return tx('antrean', 'readonly', function (o) { return o.get(it.id); }); })
      .then(function (x) { if (!x) throw new Error('tidak ditemukan setelah disimpan'); return aBaca(x); })
      .then(function (y) { if (y.status !== it.status || JSON.stringify(y.payload) !== JSON.stringify(it.payload)) throw new Error('isi tidak sama'); return true; })
      .catch(function (e) { throw galat(e); });
  }
  function aSemua(pemilik) {
    return tx('antrean', 'readonly', function (o) { return o.index('pemilik').getAll(pemilik); }).then(function (l) {
      return Promise.all((l || []).map(function (x) { return aBaca(x).catch(function () { return { id: x.id, pemilik: x.pemilik, fn: x.fn, at: x.at, status: 'gagal', galat: 'Isi data di perangkat tidak dapat dibaca.', payload: {} }; }); }));
    }).then(function (l) { return l.sort(function (a, b) { return a.at - b.at || (a.id < b.id ? -1 : 1); }); });
  }
  function aHapus(id) { return tx('antrean', 'readwrite', function (o) { return o.delete(id); }).catch(function (e) { throw galat(e); }); }

  window.EOL = {
    simpan: simpan, ambil: ambil, hapus: hapus,
    antre: { simpan: aSimpan, semua: aSemua, hapus: aHapus },
    siap: function () { return ambilKunci().then(function () { return true; }, function () { return false; }); },
    // minta browser tidak membuang data ini saat ruang menipis
    tahan: function () { try { if (navigator.storage && navigator.storage.persist) navigator.storage.persist().catch(function () {}); } catch (e) { /* abaikan */ } }
  };
})();
