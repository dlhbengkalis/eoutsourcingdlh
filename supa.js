/* e-Outsourcing: penghubung ke Supabase (tanpa pustaka tambahan).
 * Menggantikan call() lama (Apps Script) dengan antarmuka yang sama: call(fn, ...args) -> Promise(data)
 * Galat: Error dengan .code ('AUTH','MUSTCHANGE','FORBIDDEN','USER') atau .net=true bila koneksi gagal. */
(function () {
  var C = window.EO_CONFIG, KEY = 'eo2_sess';
  var base = C.SUPABASE_URL.replace(/\/+$/, '');
  var sess = null, refreshing = null;

  /* Sesi (token) disimpan terenkripsi di IndexedDB lewat lokal.js, bukan sebagai teks di localStorage.
   * Tetap masuk setelah aplikasi ditutup; hilang hanya saat Keluar atau dicabut server. */
  var bc = null; try { bc = new BroadcastChannel('eo_sesi'); bc.onmessage = function () { read().then(function (x) { sess = x; }); }; } catch (e) { /* peramban lama */ }
  function read() { return window.EOL ? EOL.ambil(KEY) : Promise.resolve(null); }
  function load() { return sess; }
  function save(s) {
    sess = s;
    try { localStorage.removeItem(KEY); } catch (e) { /* abaikan */ }
    if (!window.EOL) return Promise.resolve(false);
    return (s ? EOL.simpan(KEY, s) : EOL.hapus(KEY)).then(function () { if (bc) bc.postMessage(1); return true; }, function () { window.EO_SESI_SEMENTARA = !!s; return false; });
  }
  // muat sesi saat aplikasi dibuka; sesi lama berbentuk teks dipindah lalu dihapus
  var siapS = read().then(function (x) {
    if (x) { sess = x; try { localStorage.removeItem(KEY); } catch (e) { /* abaikan */ } return true; }
    var lama = null; try { lama = JSON.parse(localStorage.getItem(KEY) || 'null'); } catch (e) { /* abaikan */ }
    if (!lama) return false;
    return save(lama).then(function () { return true; });
  }).catch(function () { return false; });
  function mkErr(msg, code, net) { var e = new Error(msg); if (code) e.code = code; if (net) e.net = true; return e; }
  function hdr(tok, extra) { var h = { apikey: C.SUPABASE_ANON_KEY }; if (tok) h.Authorization = 'Bearer ' + tok; for (var k in extra) h[k] = extra[k]; return h; }

  function fx(url, opt) {
    var ctl = ('AbortController' in window) ? new AbortController() : null;
    var tm = setTimeout(function () { if (ctl) ctl.abort(); }, 60000);
    opt.signal = ctl ? ctl.signal : undefined;
    return fetch(url, opt).then(function (r) { clearTimeout(tm); return r; }, function () { clearTimeout(tm); throw mkErr('Koneksi ke server gagal.', '', true); });
  }

  function setSession(j) {
    return save({ access_token: j.access_token, refresh_token: j.refresh_token, exp: Math.floor(Date.now() / 1000) + (j.expires_in || 3600) });
  }
  function kunciTab(f) { return navigator.locks && navigator.locks.request ? navigator.locks.request('eo_token', f) : f(); }
  function refresh() {
    if (refreshing) return refreshing;
    var s0 = load();
    if (!s0 || !s0.refresh_token) return Promise.reject(mkErr('Sesi berakhir. Silakan login kembali.', 'AUTH'));
    refreshing = kunciTab(function () {
      return read().then(function (latest) {
        if (latest && latest.refresh_token !== s0.refresh_token && latest.exp - 60 > Date.now() / 1000) { sess = latest; return sess; } // tab lain sudah memperbarui
        var s = latest || s0;
        return fx(base + '/auth/v1/token?grant_type=refresh_token', {
          method: 'POST', headers: hdr(null, { 'Content-Type': 'application/json' }), body: JSON.stringify({ refresh_token: s.refresh_token })
        }).then(function (r) {
          if (r.status >= 400 && r.status < 500 && r.status !== 429) {
            return save(null).then(function () { throw mkErr('Sesi berakhir. Silakan login kembali.', 'AUTH'); });
          }
          if (!r.ok) throw mkErr('Koneksi ke server gagal.', '', true);
          return isi(r).then(function (j) { return setSession(j); }).then(function () { return sess; });
        });
      });
    }).then(function (v) { refreshing = null; return v; }, function (e) { refreshing = null; throw e; });
    return refreshing;
  }
  // jawaban yang bukan JSON (mis. halaman login Wi-Fi) dianggap belum tersambung
  function isi(r) { return r.json().catch(function () { throw mkErr('Koneksi ke server gagal.', '', true); }); }
  function token() {
    return siapS.then(function () {
      var s = load();
      if (!s) throw mkErr('Sesi berakhir. Silakan login kembali.', 'AUTH');
      if (s.exp - 60 > Date.now() / 1000) return s.access_token;
      return refresh().then(function (v) { return v.access_token; });
    });
  }
  // permintaan berotorisasi; bila token ditolak (401) segarkan sekali lalu ulangi
  function authed(url, mk) {
    return token().then(function (t) {
      return fx(url, mk(t)).then(function (r) {
        if (r.status !== 401) return r;
        return refresh().then(function (v) { return fx(url, mk(v.access_token)); });
      });
    });
  }

  function rpc(fn, args) {
    return authed(base + '/rest/v1/rpc/api', function (t) {
      return { method: 'POST', headers: hdr(t, { 'Content-Type': 'application/json' }), body: JSON.stringify({ fn: fn, args: args }) };
    }).then(function (r) {
      if (r.status === 401) throw mkErr('Sesi berakhir. Silakan login kembali.', 'AUTH');
      if (r.status === 429) throw mkErr('Server sedang sibuk. Coba lagi beberapa saat.', '', true);
      if (r.status >= 500) throw mkErr('Server sedang bermasalah. Coba lagi.', '', true);
      return isi(r).then(function (j) {
        if (j && j.ok) return j.data;
        throw mkErr((j && (j.error || j.message)) || 'Terjadi kesalahan.', j && j.code);
      });
    });
  }

  /* ---------- foto ---------- */
  function uid() { var s = load(); try { return JSON.parse(atob(s.access_token.split('.')[1].replace(/-/g, '+').replace(/_/g, '/'))).sub; } catch (e) { return ''; } }
  function dataToBlob(d) {
    var m = /^data:([^;]+);base64,(.*)$/.exec(d); if (!m) throw mkErr('Format foto tidak valid.', 'USER');
    var bin = atob(m[2]), a = new Uint8Array(bin.length); for (var i = 0; i < bin.length; i++) a[i] = bin.charCodeAt(i);
    return new Blob([a], { type: m[1] });
  }
  function upload(dataUrl) {
    return token().then(function () {
      var d = new Date(), ym = d.getFullYear() + ('0' + (d.getMonth() + 1)).slice(-2);
      var name = uid() + '/' + ym + '/' + Date.now().toString(36) + Math.random().toString(36).substr(2, 8) + (/^data:application\/pdf/.test(dataUrl) ? '.pdf' : '.jpg');
      var blob = dataToBlob(dataUrl);
      return authed(base + '/storage/v1/object/' + C.BUCKET + '/' + name, function (t) {
        return { method: 'POST', headers: hdr(t, { 'Content-Type': blob.type, 'x-upsert': 'false' }), body: blob };
      }).then(function (r) {
        if (r.status === 401 || r.status === 403) throw mkErr('Sesi berakhir. Silakan login kembali.', 'AUTH');
        if (r.status === 429 || r.status >= 500) throw mkErr('Server sedang sibuk. Coba lagi.', '', true);
        if (!r.ok) throw mkErr('Unggah foto gagal.', '', true);
        return name;
      });
    });
  }
  function fotoSrc(id) {
    id = String(id || '');
    if (id.indexOf('/') < 0) return Promise.resolve('https://drive.google.com/thumbnail?id=' + encodeURIComponent(id) + '&sz=w800'); // foto lama (Google Drive)
    return authed(base + '/storage/v1/object/' + C.BUCKET + '/' + id.split('/').map(encodeURIComponent).join('/'), function (t) {
      return { method: 'GET', headers: hdr(t) };
    }).then(function (r) {
      if (!r.ok) throw mkErr('Foto tidak ditemukan.', 'USER');
      return r.blob();
    }).then(function (b) {
      return new Promise(function (res) { var fr = new FileReader(); fr.onload = function () { res(fr.result); }; fr.readAsDataURL(b); });
    });
  }
  function isData(s) { return typeof s === 'string' && /^data:(image\/|application\/pdf)/.test(s); }
  // ganti setiap berkas base64 di payload (foto, foto2, fotos, lampiran, ...) dengan jalur Storage sebelum dikirim
  function prepPayload(p) {
    if (!p || typeof p !== 'object') return Promise.resolve(p);
    var q = {}, jobs = [];
    Object.keys(p).forEach(function (k) {
      q[k] = p[k];
      if (isData(q[k])) jobs.push(upload(q[k]).then(function (n) { q[k] = n; }));
      else if (Array.isArray(q[k])) { q[k] = q[k].slice(); q[k].forEach(function (f, i) { if (isData(f)) jobs.push(upload(f).then(function (n) { q[k][i] = n; })); }); }
    });
    return Promise.all(jobs).then(function () { return q; });
  }

  /* ---------- login / logout ---------- */
  function login(role, id, pw) {
    id = String(id || '').trim(); pw = String(pw || '');
    if (role !== 'admin' && !/^\d{16}$/.test(id)) return Promise.reject(mkErr('NIK harus 16 digit angka.', 'USER'));
    if (!id || !pw) return Promise.reject(mkErr('Lengkapi data login.', 'USER'));
    var email = (role === 'admin' ? id.toLowerCase().replace(/[^a-z0-9._-]/g, '') + '@a.' : id + '@t.') + C.EMAIL_DOMAIN;
    return fx(base + '/auth/v1/token?grant_type=password', {
      method: 'POST', headers: hdr(null, { 'Content-Type': 'application/json' }), body: JSON.stringify({ email: email, password: pw })
    }).then(function (r) {
      if (r.status === 429) throw mkErr('Terlalu banyak percobaan login. Tunggu beberapa menit lalu coba lagi.', 'USER');
      if (r.status >= 500) throw mkErr('Server sedang bermasalah. Coba lagi.', '', true);
      if (!r.ok) throw mkErr(role === 'admin' ? 'Username atau password salah.' : 'NIK atau PIN salah.', 'USER');
      return isi(r);
    }).then(function (j) { return setSession(j); }).then(function () {
      return rpc('apiBootstrap', []).then(function (boot) {
        if (role === 'admin' && boot.role !== 'admin' || role !== 'admin' && boot.role !== 'tenaga') { save(null); throw mkErr('Akun tidak sesuai dengan jenis login.', 'USER'); }
        return { token: 'sb', boot: boot };
      }, function (e) { save(null); throw e; });
    });
  }
  function logout() {
    var s = load(), p = save(null);
    if (s && s.access_token) {
      var tutup = function () { return fx(base + '/auth/v1/logout?scope=local', { method: 'POST', headers: hdr(s.access_token) }); };
      fx(base + '/rest/v1/rpc/api', { method: 'POST', headers: hdr(s.access_token, { 'Content-Type': 'application/json' }), body: JSON.stringify({ fn: 'apiKeluar', args: [] }) })  // dicatat di log
        .then(tutup, tutup).catch(function () {});
    }
    return p.then(function () { return true; });
  }

  // pembuatan/ubah akun login lewat Edge Function (kunci service_role hanya ada di server)
  function akun(fn, args) {
    return authed(base + '/functions/v1/akun', function (t) {
      return { method: 'POST', headers: hdr(t, { 'Content-Type': 'application/json' }), body: JSON.stringify({ fn: fn, args: args }) };
    }).then(function (r) {
      if (r.status === 429 || r.status >= 500 && r.status !== 546) throw mkErr('Server sedang sibuk. Coba lagi.', '', true);
      return r.json().then(function (j) {
        if (j && j.ok) return j.data;
        throw mkErr((j && (j.error || j.message)) || 'Terjadi kesalahan.', j && j.code);
      }, function () { throw mkErr('Layanan akun belum terpasang (Edge Function "akun").', 'USER'); });
    });
  }

  /* ---------- antarmuka lama ---------- */
  window.call = function (fn) {
    var a = Array.prototype.slice.call(arguments, 1);
    if (fn === 'apiLogin') return login(a[0], a[1], a[2]);
    if (fn === 'apiLogout') return logout();
    var args = a.slice(1);                       // buang argumen pertama (token lama)
    if (fn === 'apiFoto') return fotoSrc(args[0]);
    if (fn === 'apiTenagaSimpan' || fn === 'apiTenagaResetPin' || fn === 'apiTenagaHapus' || fn === 'apiAdminSimpan') return akun(fn, args);
    if (fn === 'apiPresensi' || fn === 'apiReguPresensi' || fn === 'apiLaporanSimpan' || fn === 'apiLaporanAdminSimpan' || fn === 'apiPengajuanBuat' || fn === 'apiLapReguSimpan') {
      return prepPayload(args[0]).then(function (p) { return rpc(fn, [p]); });
    }
    return rpc(fn, args);
  };
  // kontak bantuan di halaman masuk: satu-satunya data yang dibaca tanpa login
  window.EO_BANTUAN = function () { return fx(base + '/rest/v1/rpc/eo_bantuan', { method: 'POST', headers: hdr(null, { 'Content-Type': 'application/json' }), body: '{}' }).then(function (r) { if (!r.ok) throw mkErr('Kontak tidak dapat dimuat.', '', true); return isi(r); }); };
  window.EO_SESI = siapS;                       // true bila ada sesi tersimpan
  window.EO_SUB = uid;                          // identitas akun pada sesi ini
  window.EO_LUPA = function () { return save(null); };
  window.EO_SIAP = prepPayload;                 // unggah foto lebih dulu, lalu kembalikan payload berisi jalurnya
  window.EO_HAS_SESSION = function () { try { return !!load() || !!localStorage.getItem('eo2_token'); } catch (e) { return !!load(); } };
})();
