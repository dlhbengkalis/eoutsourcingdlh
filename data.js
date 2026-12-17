/* e-Outsourcing: antrean kirim, status sambungan, mode offline, ekspor lengkap, log, dan identitas pejabat.
 * Dipanggil satu kali oleh index.html: EOK(C), C = fungsi bersama dari berkas itu. */
window.EOK = function (C) {
  'use strict';
  var $ = C.$, $$ = C.$$, esc = C.esc, S = C.S, toast = C.toast, api = C.api, openModal = C.openModal, ask = C.ask;
  var HARI = 86400000, BATAS_OFFLINE = 7 * HARI;      // sesi offline paling lama 7 hari sejak terakhir diperiksa server
  var Q = { l: [], off: false, sibuk: false, pulih: false, timer: null, ikat: false, snap: false, terakhir: 0, beres: 0 };

  /* ============ pesan ============ */
  var QMSG = 'Tidak ada koneksi. Data sudah tersimpan di perangkat ini dan BELUM terkirim. Pengiriman otomatis saat sinyal kembali.';
  function gagalSimpan(e) {
    var x = new Error((e && e.penuh ? 'Penyimpanan perangkat penuh.' : 'Penyimpanan perangkat tidak dapat dipakai.') +
      ' Data ini BELUM tersimpan dan BELUM terkirim. Jangan tutup halaman ini. ' +
      (e && e.penuh ? 'Kosongkan ruang (hapus foto atau aplikasi yang tidak dipakai), lalu tekan Kirim lagi.' : 'Cari sinyal, lalu tekan Kirim lagi. Jika memakai mode penyamaran, buka lewat mode biasa.'));
    x.simpan = true; return x;
  }
  function uidBaru() { var a = new Uint8Array(12), s = ''; crypto.getRandomValues(a); a.forEach(function (n) { s += ('0' + n.toString(16)).slice(-2); }); return Date.now().toString(36) + s; }

  /* ============ antrean ============ */
  function qKey() { return (S.user && (S.user.no_id || (C.isPengawas() ? 'pw_' + S.user.username : ''))) || ''; }
  function aktif(x) { return x.status === 'tunda' || x.status === 'kirim'; }
  function qLoad() { return Q.l.filter(aktif); }
  function masalah() { return Q.l.filter(function (x) { return !aktif(x); }); }
  function qMuat() {
    var k = qKey(); if (!k) { Q.l = []; return Promise.resolve(); }
    return pindahLama(k).then(function () { return EOL.antre.semua(k); }).then(function (l) { Q.l = l; qInd(); }, function () { qInd(); });
  }
  // antrean versi lama (localStorage) dipindah; teks lama baru dihapus setelah semuanya tersimpan
  function pindahLama(k) {
    var l; try { l = JSON.parse(localStorage.getItem('eo_q_' + k) || '[]'); } catch (e) { l = []; }
    if (!l.length) return Promise.resolve();
    return l.reduce(function (p, x, i) {
      return p.then(function () { if (!x.payload.uid) x.payload.uid = 'lama' + (x.at || 0).toString(36) + i; x.payload.offline = true; return EOL.antre.simpan({ id: x.payload.uid, pemilik: k, fn: x.fn, payload: x.payload, at: x.at || Date.now(), status: 'tunda' }); });
    }, Promise.resolve()).then(function () { localStorage.removeItem('eo_q_' + k); }).catch(function () {});
  }
  function ganti(it) { var i = Q.l.map(function (x) { return x.id; }).indexOf(it.id); if (i < 0) Q.l.push(it); else Q.l[i] = it; qInd(); }
  function buang(it) { return EOL.antre.hapus(it.id).then(function () { Q.l = Q.l.filter(function (x) { return x.id !== it.id; }); qInd(); }); }

  /* Tulis dulu ke perangkat, baru kirim. {done:false} hanya dikembalikan bila data terbukti tersimpan. */
  function sendOrQueue(fn, payload) {
    if (!payload.uid) payload.uid = uidBaru();
    if (Q.l.length >= 100) return Promise.reject(new Error('Antrean penuh (100 data). Hubungkan ke internet, lalu kirim ulang.'));
    var it = { id: payload.uid, pemilik: qKey(), fn: fn, payload: payload, at: payload.tsKlien || Date.now(), status: 'kirim', sewa: Date.now() + 180000, coba: 0 }, tulis = null, ada = false;
    function tunda() {
      if (!ada) throw gagalSimpan(tulis);
      var b = {}, k; for (k in it) b[k] = it[k];
      b.status = 'tunda'; b.sewa = 0;
      // salinan pertama sudah terbukti tersimpan; bila pembaruan status gagal, salinan itu tetap dikirim nanti
      return EOL.antre.simpan(b).then(function () { it = b; }, function () {}).then(function () { ganti(it); return { done: false }; });
    }
    return EOL.antre.simpan(it).then(function () { ada = true; ganti(it); EOL.tahan(); }, function (e) { tulis = e; }).then(function () {
      var lain = qLoad().filter(function (x) { return x.id !== it.id; });
      return lain.length ? qFlush(true).then(function () { return qLoad().some(function (x) { return x.id !== it.id; }); }) : false;
    }).then(function (masihAda) {
      if (masihAda && ada) return tunda();              // urutan dijaga: masuk harus terkirim sebelum pulang
      return api(fn, payload).then(function (r) {
        return (ada ? buang(it).catch(function () {}) : Promise.resolve()).then(function () { Q.beres = Date.now(); return { done: true, r: r }; });
      }, function (e) {
        if (e.net) return tunda();
        if (ada && (e.code === 'AUTH' || e.code === 'MUSTCHANGE')) return tunda().then(function () { throw e; });
        return (ada ? buang(it).catch(function () {}) : Promise.resolve()).then(function () { throw e; });
      });
    });
  }

  function jeda(n) { return Math.min(900000, 30000 * Math.pow(2, Math.max(0, n - 1))) * (0.8 + Math.random() * 0.4); }  // 30 dtk, 1, 2, 4, 8, lalu 15 menit
  function nama(it) { return (it.fn === 'apiPengajuanBuat' ? 'Pengajuan ' + String(it.payload.jenis || '').toLowerCase() : it.fn === 'apiLapReguSimpan' ? 'Laporan regu' : it.fn === 'apiLaporanSimpan' ? (it.payload.id ? 'Perubahan laporan' : 'Laporan') : 'Presensi ' + String(it.payload.aksi || '').toLowerCase() + (it.payload.ids ? ' regu (' + it.payload.ids.length + ' orang)' : '')); }
  function qFlush(paksa) {
    if (Q.sibuk) return Q.sibuk;
    if (!(S.role === 'tenaga' || C.isPengawas()) || !S.token || !qLoad().length) { qInd(); return Promise.resolve(); }
    var jalan = function () { return kirimSemua(paksa); };
    Q.sibuk = (navigator.locks && navigator.locks.request ? navigator.locks.request('eo_kirim', { ifAvailable: true }, function (l) { return l ? jalan() : null; }) : jalan())
      .catch(function () {}).then(function () { Q.sibuk = false; qInd(); });
    return Q.sibuk;
  }
  function kirimSemua(paksa) {
    var kirim = 0, tolak = [], k = qKey();
    function catat(it) { return EOL.antre.simpan(it).then(function () { ganti(it); }, function () { ganti(it); }); }
    function next() {
      var it = qLoad().filter(function (x) { return !(x.status === 'kirim' && x.sewa > Date.now()); })[0];
      if (!it || !S.token || qKey() !== k || (!paksa && it.berikut > Date.now())) return Promise.resolve();
      it.payload.offline = true;
      return window.EO_SIAP(it.payload).then(function (p) {
        // foto yang sudah terunggah dicatat agar percobaan berikutnya tidak mengunggah ulang
        var ubah = JSON.stringify(p) !== JSON.stringify(it.payload); it.payload = p;
        return ubah ? EOL.antre.simpan(it).catch(function () {}) : null;
      }).then(function () { return api(it.fn, it.payload); }).then(function (r) {
        kirim++; Q.beres = Date.now();
        return buang(it).then(function () { if (it.fn === 'apiReguPresensi' && r.gagal && r.gagal.length) C.pwHasil(r); return next(); });
      }, function (e) {
        if (e.code === 'AUTH' || e.code === 'MUSTCHANGE') return null;                   // tetap di antrean, dikirim setelah login
        it.coba++; it.galat = e.message;
        if (e.net || (!e.code && it.coba < 4)) { it.status = 'tunda'; it.sewa = 0; it.berikut = Date.now() + jeda(it.coba); return catat(it); }
        // ditolak server: disimpan sebagai "perlu diperiksa", tidak dibuang
        it.status = e.code === 'KONFLIK' || /sudah (mencatat|presensi|tercatat)/i.test(e.message) ? 'konflik' : 'gagal';
        tolak.push(it); return catat(it).then(next);
      });
    }
    return EOL.antre.semua(k).then(function (l) { Q.l = l; }, function () {}).then(next).then(function () {
      if (kirim) toast(kirim + ' data tertunda berhasil dikirim.', 'ok');
      if (tolak.length) toast(tolak.length + ' data perlu diperiksa. Ketuk tanda merah di atas untuk melihat alasannya.', 'err');
      if (!kirim && !tolak.length) return;
      if (S.token) return C.segarkan();
    });
  }

  /* ============ status sambungan ============ */
  function qInd() {
    var b = $('#qind'), n = qLoad().length, m = masalah().length;
    if (!b && S.user && $('#app.admin')) { b = document.createElement('button'); b.id = 'qind'; b.type = 'button'; b.onclick = qPanel; $('#app').appendChild(b); }
    if (!b) return;
    var t = [], baru = !Q.off && !n && !m && Date.now() - Q.beres < 6000;
    if (Q.off) t.push('Offline');
    if (n) t.push(n + ' belum terkirim');
    if (m) t.push(m + ' perlu diperiksa');
    if (baru) { t.push('Online, semua terkirim'); setTimeout(qInd, 6200); }
    b.className = 't2-q' + (t.length ? '' : ' hidden') + (m ? ' bad' : Q.off ? ' off' : n ? '' : ' on');
    b.textContent = t.join(' · '); b.title = 'Ketuk untuk melihat status kirim';
  }
  var ST = { tunda: ['Belum terkirim', ''], kirim: ['Sedang dikirim', 'info'], gagal: ['Ditolak server', 'bad'], konflik: ['Bentrok dengan data server', 'warn'] };
  function waktu(ms) { try { return new Intl.DateTimeFormat('id-ID', { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit', timeZone: S.cfg.zona_waktu || 'Asia/Jakarta' }).format(new Date(ms)); } catch (e) { return new Date(ms).toLocaleString(); } }
  function qPanel() {
    var m = openModal('Status pengiriman', '<div id="qp"></div>');
    function gambar() {
      var el = $('#qp', m.el); if (!el) return;
      el.innerHTML = '<div class="qp-s ' + (Q.off ? 'off' : 'on') + '"><b>' + (Q.off ? 'Offline' : 'Online') + '</b><span>' + (Q.off ? 'Belum tersambung ke server. Data baru disimpan di perangkat ini.' : qLoad().length ? 'Tersambung. Data di bawah sedang menunggu giliran kirim.' : 'Tersambung. Semua data sudah terkirim.') +
        (Q.snap && Q.terakhir ? '<br>Data yang tampil: ' + esc(waktu(Q.terakhir)) : '') + '</span></div>' +
        Q.l.map(function (x, i) {
          return '<div class="qp-i"><div><b>' + esc(nama(x)) + '</b><span class="t2-chip ' + ST[x.status][1] + '">' + ST[x.status][0] + '</span></div><small>Dibuat ' + esc(waktu(x.at)) + (x.coba ? ' · dicoba ' + x.coba + ' kali' : '') + '</small>' +
            (x.payload.uraian || x.payload.ket || x.payload.alasan ? '<p>' + esc(x.payload.uraian || x.payload.ket || x.payload.alasan) + '</p>' : '') + (x.galat ? '<p class="qp-g">' + esc(x.galat) + '</p>' : '') +
            (aktif(x) ? '' : '<div class="row"><button type="button" class="btn btn-sm" data-u="' + i + '">Kirim ulang</button><button type="button" class="btn btn-sm btn-dl" data-h="' + i + '">Hapus</button></div>') + '</div>';
        }).join('') + (qLoad().length || Q.off ? '<button type="button" class="btn btn-primary btn-block mt" id="qp-k">' + (qLoad().length ? 'Kirim sekarang' : 'Periksa sambungan') + '</button>' : '');
      if ($('#qp-k', el)) $('#qp-k', el).onclick = function () { this.disabled = true; this.textContent = 'Mencoba…'; (Q.off ? pulih() : qFlush(true)).then(function () { if (Q.off) toast('Masih belum tersambung.', 'err'); gambar(); }); };
      $$('[data-u]', el).forEach(function (b) { b.onclick = function () { var x = Q.l[+b.getAttribute('data-u')]; x.status = 'tunda'; x.coba = 0; x.berikut = 0; x.galat = ''; EOL.antre.simpan(x).catch(function () {}).then(function () { return qFlush(true); }).then(gambar); }; });
      $$('[data-h]', el).forEach(function (b) { b.onclick = function () { var x = Q.l[+b.getAttribute('data-h')]; ask('Hapus ' + nama(x).toLowerCase() + ' yang dibuat ' + waktu(x.at) + '? Data ini belum ada di server dan tidak dapat dikembalikan.', 'Hapus', true).then(function (y) { if (y) buang(x).then(gambar, C.onErr); }); }; });
    }
    gambar();
  }
  // dipanggil setiap ada jawaban server (true) atau kegagalan jaringan (false)
  function setNet(ada) {
    if (ada === !Q.off) return;
    Q.off = !ada; qInd();
    if (ada) pulih(); else if (S.role === 'admin' && !C.isPengawas() && S.user) toast('Koneksi terputus. Perubahan tidak dapat disimpan sampai tersambung lagi.', 'err');
  }
  // sambungan kembali: periksa ulang sesi dan hak akses, perbarui data, lalu kirim antrean
  function pulih() {
    if (Q.pulih || !S.token) return Q.pulih || Promise.resolve();
    Q.pulih = C.apiRaw('apiBootstrap', []).then(function (d) {
      var beda = Q.snap || !S.user || d.role !== S.role || (d.user.peran || '') !== (S.user.peran || '');
      Q.off = false; simpanSnap(d);
      if (beda && !$('.modal-bg')) return C.masuk(d).then(function () { toast('Tersambung kembali.', 'ok'); });
      if (beda) { Q.snap = true; C.terapkan(d); } else { C.terapkan(d); }
      return qFlush(true);
    }).catch(function () {}).then(function () { Q.pulih = false; qInd(); });
    return Q.pulih;
  }
  function qStart() {
    qInd();
    if (!Q.ikat) {
      Q.ikat = true;
      window.addEventListener('online', function () { if (S.token) pulih(); });
      window.addEventListener('offline', function () { if (S.token) setNet(false); });
      document.addEventListener('visibilitychange', function () { if (!document.hidden && S.token) { if (Q.off) pulih(); else qFlush(); } });
    }
    if (Q.timer) clearInterval(Q.timer);
    Q.timer = setInterval(function () { if (Q.off) pulih(); else qFlush(); }, 30000);
    if (!Q.off) qFlush(true);
  }
  function qStop() { if (Q.timer) clearInterval(Q.timer); Q.timer = null; Q.l = []; Q.snap = false; Q.off = false; }

  /* ============ profil, hak akses, dan jadwal terakhir untuk dibuka tanpa internet ============ */
  function simpanSnap(d) {
    Q.snap = false; Q.terakhir = Date.now();
    if (d.role === 'admin' && d.user.peran !== 'PENGAWAS') d = { role: d.role, user: d.user, cfg: { nama_app: d.cfg.nama_app }, serverMs: d.serverMs, tanggal: d.tanggal };
    if (d.user.wajib_ganti) return EOL.hapus('snap');
    return EOL.simpan('snap', { sub: window.EO_SUB(), at: Date.now(), off: d.serverMs - Date.now(), d: d }).catch(function () {});
  }
  function bacaSnap() {
    return EOL.ambil('snap').then(function (x) {
      if (!x || !x.sub || x.sub !== window.EO_SUB()) return null;
      var umur = Date.now() - x.at; if (umur > BATAS_OFFLINE || umur < -300000) return null;
      var d = x.d; d.serverMs = Date.now() + x.off;
      Q.terakhir = x.at; return d;
    });
  }
  function hapusSnap() { ['snap', 'riw', 'regu', 'foto'].forEach(function (k) { EOL.hapus(k); }); }
  // simpan salinan daftar terakhir; bila jaringan gagal, pakai salinan milik akun yang sama
  function denganSalinan(k, tanda, muat, kosong) {
    return muat().then(function (d) { EOL.simpan(k, { siapa: qKey(), tanda: tanda, d: d }).catch(function () {}); return d; }, function (e) {
      if (!e.net) throw e;
      return EOL.ambil(k).then(function (x) {
        if (x && x.siapa === qKey() && (tanda === null || x.tanda === tanda)) return x.d;
        if (kosong) return kosong;
        throw e;
      });
    });
  }
  function layarTunggu(adaSnap) {
    var admin = adaSnap && adaSnap.role === 'admin';
    $('#app').className = '';
    $('#app').innerHTML = '<div class="login"><div class="login-card"><div class="logo">' + C.LOGO + '</div><h1>Tidak ada koneksi</h1><p class="muted">' +
      (admin ? 'Anda masih masuk sebagai <b>' + esc(adaSnap.user.nama) + '</b>. Menu admin memerlukan data langsung dari server, jadi akan terbuka otomatis saat koneksi kembali.' :
        'Anda belum keluar. Sesi ini perlu diperiksa server dulu karena sudah lebih dari 7 hari tidak tersambung atau data profil belum tersimpan di perangkat ini.') +
      '</p><button class="btn btn-primary btn-block mt" id="ltu">Coba sambungkan</button><button class="btn btn-block mt" id="ltk">Keluar</button></div></div>';
    $('#ltu').onclick = function () { clearInterval(Q.timer); C.boot(); };
    $('#ltk').onclick = function () { C.logout(); };
    if (Q.timer) clearInterval(Q.timer);
    Q.timer = setInterval(function () { C.apiRaw('apiBootstrap', []).then(function (d) { clearInterval(Q.timer); Q.off = false; simpanSnap(d); return C.masuk(d); }).catch(function () {}); }, 20000);
  }

  /* ============ ekspor & cetak: seluruh data sesuai filter ============ */
  var EK = { pres: ['apiPresensiEkspor', 'apiPresensiList'], lap: ['apiLaporanEkspor', 'apiLaporanList'], log: ['apiAuditList', 'apiAuditList'] };
  function ulangi(f, n) { return f().catch(function (e) { if (!e.net || n <= 0) throw e; return new Promise(function (r) { setTimeout(r, 1500); }).then(function () { return ulangi(f, n - 1); }); }); }
  function salin(f, x) { var q = {}, k; for (k in f) q[k] = f[k]; for (k in x) q[k] = x[k]; return q; }
  function tarik(jenis, f, info) {
    var peta = {}, n = 0, total = 0, kunci = jenis === 'log' ? 'urut' : 'id';
    function masukkan(rows) { rows.forEach(function (x) { var k = x[kunci]; if (k == null) k = 'x' + n; if (!(k in peta)) { peta[k] = x; n++; } }); if (info) info(n, total); }
    function hasil() { return { rows: Object.keys(peta).map(function (k) { return peta[k]; }), total: total }; }
    function tahap(cur) {
      return ulangi(function () { return C.apiRaw(EK[jenis][0], [salin(f, { kursor: cur })]); }, 3).then(function (r) { total = +r.total; masukkan(r.rows); return r.kursor ? tahap(r.kursor) : hasil(); });
    }
    // server lama (tanpa ekspor bertahap): pecah rentang tanggal, lalu bidang / status, sampai setiap bagian utuh
    function pecah(g, inti) {
      return ulangi(function () { return C.apiRaw(EK[jenis][1], [g]); }, 3).then(function (r) {
        if (inti) total = +r.total;
        if (+r.total <= r.rows.length) { masukkan(r.rows); return; }
        var b = [], a = new Date(g.dari + 'T00:00:00Z'), z = new Date(g.sampai + 'T00:00:00Z'), iso = function (d) { return d.toISOString().substr(0, 10); };
        if (g.dari && g.sampai && a < z) { var t = new Date((+a + +z) / 2); t = new Date(Math.floor(+t / HARI) * HARI); b = [salin(g, { sampai: iso(t) }), salin(g, { dari: iso(new Date(+t + HARI)) })]; }
        else if (!g.bidang) b = (S.opsi.bidang || []).map(function (x) { return salin(g, { bidang: x }); });
        else if (!g.tt) b = (S.opsi.tt || []).map(function (x) { return salin(g, { tt: x }); });
        else if (jenis === 'pres' && !g.status) b = ['Hadir', 'Terlambat', 'Izin', 'Sakit', 'Cuti', 'Dinas'].map(function (x) { return salin(g, { status: x }); });
        masukkan(r.rows);
        return b.reduce(function (p, x) { return p.then(function () { return pecah(x); }); }, Promise.resolve());
      });
    }
    return tahap('').catch(function (e) {
      if (jenis === 'log' || !/tidak dikenal/i.test(e.message)) throw e;
      var h = new Date(Date.now() + S.off).toISOString().substr(0, 10);
      return pecah(salin(f, { dari: f.dari || '2024-01-01', sampai: f.sampai || h }), true).then(hasil);
    });
  }
  // jumlah baris dicocokkan dengan jumlah di server; bila data berubah di tengah jalan, diulang sekali dari awal
  function ambilSemua(jenis, f, info) {
    return tarik(jenis, f, info).then(function (r) { return r.rows.length === r.total ? r : tarik(jenis, f, info); });
  }
  function catatEkspor(judul, bentuk, n, ket) { return C.apiRaw('apiEksporCatat', [judul, bentuk, String(n), ket || '']).catch(function () {}); }
  /* o: {jenis, filter, judul, bentuk:'EKSPOR'|'CETAK', ket, urut(a,b), baris(r,i), jadi(baris)} */
  function ekspor(o) {
    return C.busy(function () { return ambilSemua(o.jenis, salin(o.filter, {}), function (n, t) { C.loading(true, 'Mengambil ' + n.toLocaleString('id-ID') + (t ? ' dari ' + t.toLocaleString('id-ID') : '') + ' baris…'); }); }, 'Mengambil data…').then(function (r) {
      var rusak = 0, rows = r.rows; if (o.urut) rows.sort(o.urut);
      rows = rows.map(function (x, i) { try { return o.baris(x, i); } catch (e) { rusak++; return null; } }).filter(Boolean);
      if (!r.total) { toast('Tidak ada data pada filter ini.', 'err'); return; }
      var kurang = r.total - rows.length, aman = Promise.resolve(true);
      if (kurang !== 0) aman = ask('Jumlah tidak cocok: ' + rows.length.toLocaleString('id-ID') + ' dari ' + r.total.toLocaleString('id-ID') + ' baris yang berhasil diambil' + (rusak ? ' (' + rusak + ' baris gagal diolah)' : '') + '. Hasilnya tidak lengkap. Tetap lanjutkan?', 'Lanjutkan', true);
      else if (o.bentuk === 'CETAK' && rows.length > 3000) aman = ask('Cetakan berisi ' + rows.length.toLocaleString('id-ID') + ' baris dan dapat memakan waktu lama. Untuk data sebanyak ini, XLSX lebih ringan. Tetap cetak?', 'Cetak', false);
      return aman.then(function (y) {
        if (!y) return;
        o.jadi(rows);
        catatEkspor(o.judul, o.bentuk, rows.length, (kurang ? 'TIDAK LENGKAP (' + r.total + ' di server); ' : '') + (o.ket || ''));
        toast(rows.length.toLocaleString('id-ID') + ' baris ' + (o.bentuk === 'CETAK' ? 'siap dicetak' : 'diekspor') + (kurang ? ' (tidak lengkap).' : ', sama dengan jumlah data pada filter.'), kurang ? 'err' : 'ok');
      });
    }).catch(C.onErr);
  }

  /* ============ log aktivitas (SUPER): tidak dapat dihapus ============ */
  function aAudit() {
    var v = $('#view'), data = [], total = 0, tmr = null;
    var f = { dari: S.tanggal.substr(0, 8) + '01', sampai: S.tanggal, aktor: '', aksi: '', sumber: 'AKTIF' };
    var HD = ['No', 'Waktu', 'Pengguna', 'Peran', 'Aksi', 'Objek', 'Keterangan'];
    v.innerHTML = '<div class="row mb"><h2 style="margin:0">Log</h2><span class="spacer"></span><button class="btn btn-sm" id="per" style="white-space:nowrap">Periksa keutuhan</button><button class="btn btn-sm" id="exx">' + C.ic('download') + ' XLSX</button></div>' +
      '<div class="filters"><div><label>Dari</label><input type="date" id="a_d" value="' + esc(f.dari) + '"></div><div><label>Sampai</label><input type="date" id="a_s" value="' + esc(f.sampai) + '"></div>' +
      '<div><label>Pengguna</label><input id="a_u" autocomplete="off"></div><div><label>Aksi</label><input id="a_a" autocomplete="off" placeholder="mis. LOGIN"></div>' +
      '<div><label>Sumber</label><select id="a_x"><option value="AKTIF">Log aktif</option><option value="ARSIP">Arsip</option><option value="SEMUA">Aktif dan arsip</option></select></div></div><div id="res"></div>' +
      '<small class="muted">Mencatat login, keluar, perubahan data, akun dan peran, pengaturan, ekspor, serta penolakan akses. Catatan tidak dapat diubah atau dihapus; yang lama dipindah otomatis ke Arsip.</small>';
    function brs(r) { return [r.urut == null ? '' : r.urut, r.waktu, r.aktor, r.peran, r.aksi, r.target, r.detail]; }
    function baca() { f.dari = $('#a_d').value; f.sampai = $('#a_s').value; f.aktor = $('#a_u').value.trim(); f.aksi = $('#a_a').value.trim(); f.sumber = $('#a_x').value; }
    function load() {
      baca(); $('#res').innerHTML = '<div class="empty">Memuat…</div>';
      api('apiAuditList', salin(f, {})).then(function (r) {
        data = r.rows; total = r.total;
        $('#res').innerHTML = '<small class="muted">' + total + ' catatan' + (total > data.length ? ' (ditampilkan ' + data.length + ' terbaru; XLSX memuat semuanya)' : '') + '</small><div id="resh"></div>';
        C.ptbl('#resh', 'audit', HD, data.map(function (x) { return '<tr>' + brs(x).map(function (c) { return '<td>' + esc(c) + '</td>'; }).join('') + '</tr>'; }), 'Tidak ada catatan pada filter ini.');
      }).catch(function (e) { $('#res').innerHTML = '<div class="empty">' + esc(e.message) + ' <button class="btn btn-sm" id="rt">Coba lagi</button></div>'; if ($('#rt')) $('#rt').onclick = load; if (e.code === 'AUTH') C.onErr(e); });
    }
    ['a_u', 'a_a', 'a_d', 'a_s', 'a_x'].forEach(function (id) { $('#' + id).oninput = function () { clearTimeout(tmr); tmr = setTimeout(load, 350); }; });
    $('#exx').onclick = function () {
      baca();
      ekspor({ jenis: 'log', filter: f, judul: 'Log', bentuk: 'EKSPOR', ket: f.dari + ' s.d. ' + f.sampai + ' ' + f.sumber, urut: function (a, b) { return b.urut - a.urut; }, baris: brs, jadi: function (r) { C.downloadXlsx('log_' + f.dari + '_' + f.sampai + '.xlsx', 'Log', HD, r); } });
    };
    $('#per').onclick = function () {
      C.busy(function () { return api('apiAuditPeriksa'); }, 'Memeriksa seluruh catatan…').then(function (r) {
        openModal('Keutuhan log', '<div class="qp-s ' + (r.utuh ? 'on' : 'off') + '"><b>' + (r.utuh ? 'Utuh' : 'Tidak utuh') + '</b><span>' + (r.utuh ? (+r.jumlah).toLocaleString('id-ID') + ' catatan saling terhubung, tidak ada yang diubah atau hilang.' : 'Catatan ke-' + esc(r.rusak) + ' tidak cocok dengan rantainya. Ada catatan yang diubah atau hilang langsung di database. Hubungi pengelola sistem.') + '</span></div>' +
          '<p class="sub">Termasuk ' + (+r.arsip).toLocaleString('id-ID') + ' catatan di arsip. Segel saat ini: <b>' + esc(r.segel) + '</b>. Catat segel ini di berita acara bila perlu bukti bahwa log tidak berubah sampai hari ini.</p>');
      }).catch(C.onErr);
    };
    load();
  }

  /* ============ identitas pejabat: satu sumber di Pengaturan ============ */
  var PJ = [['Instansi', [['nama_instansi', 'Nama instansi'], ['kota', 'Kota pada dokumen']]],
    ['Kepala dinas', [['kepala_jabatan', 'Jabatan'], ['kepala_nama', 'Nama dan gelar'], ['kepala_nip', 'NIP']], 'Tanda tangan rekap bulanan dan surat pergantian.'],
    ['Penanda tangan kiri', [['ttd_kiri_pre', 'Kalimat pembuka'], ['ttd_kiri_jab', 'Jabatan', 1], ['ttd_kiri_nama', 'Nama dan gelar'], ['ttd_kiri_nip', 'NIP']], 'Blanko absensi per pengawas.'],
    ['Penanda tangan kanan', [['ttd_kanan_jab', 'Jabatan', 1], ['ttd_kanan_nama', 'Nama dan gelar'], ['ttd_kanan_nip', 'NIP'], ['ttd_admin', 'Nama admin (baris ADMIN)']], 'Blanko absensi per pengawas.']];
  function pejabatHtml(s) {
    if (s.ttd_kiri_nama === undefined) return '<div class="scard"><h3>Identitas pejabat</h3><p class="sub">Bagian ini aktif setelah pembaruan database dijalankan.</p></div>';
    var lama = {}; try { lama = JSON.parse(localStorage.getItem('eo_ttd_pw') || '{}'); } catch (e) { /* abaikan */ }
    if (!s.ttd_admin && lama.admin) s.ttd_admin = lama.admin; else if (s.ttd_admin) localStorage.removeItem('eo_ttd_pw');
    var bl = s.audit_simpan_bulan || '12';
    return PJ.map(function (g) {
      return '<div class="scard"><h3>' + g[0] + '</h3>' + (g[2] ? '<p class="sub">' + g[2] + '</p>' : '') + g[1].map(function (x) {
        return '<label>' + x[1] + '</label>' + (x[2] ? '<textarea name="' + x[0] + '" rows="2" maxlength="160">' + esc(s[x[0]]) + '</textarea>' : '<input name="' + x[0] + '" maxlength="120" value="' + esc(s[x[0]]) + '">');
      }).join('') + '</div>';
    }).join('') + C.setelanHtml(s) + '<div class="scard"><h3>Penyimpanan log</h3><p class="sub">Catatan log yang lebih lama dipindah ke arsip. Arsip tetap dapat dibuka di menu Log.</p><label>Pindahkan ke arsip setelah</label><select name="audit_simpan_bulan">' +
      ['6', '12', '24', '36', '60'].concat(['6', '12', '24', '36', '60'].indexOf(bl) < 0 ? [bl] : []).map(function (x) { return '<option value="' + x + '"' + (x === bl ? ' selected' : '') + '>' + x + ' bulan</option>'; }).join('') + '</select></div>';
  }
  function pejabat() { return api('apiPejabat').catch(function (e) { if (/tidak dikenal/i.test(e.message)) return {}; throw e; }); }

  return { Q: Q, QMSG: QMSG, qLoad: qLoad, qMuat: qMuat, qInd: qInd, qPanel: qPanel, qFlush: qFlush, qStart: qStart, qStop: qStop, sendOrQueue: sendOrQueue, setNet: setNet, simpanSnap: simpanSnap, bacaSnap: bacaSnap, hapusSnap: hapusSnap,
    denganSalinan: denganSalinan, layarTunggu: layarTunggu, ambilSemua: ambilSemua, ekspor: ekspor, catatEkspor: catatEkspor, aAudit: aAudit, pejabatHtml: pejabatHtml, pejabat: pejabat, uidBaru: uidBaru, qKey: qKey };
};
