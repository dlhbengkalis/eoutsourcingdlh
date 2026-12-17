/* e-Outsourcing: fungsi harian. Notifikasi, pengajuan izin/sakit/cuti, bukti dan pemeriksaan presensi, laporan pekerjaan regu, halaman masuk.
 * Dipanggil satu kali oleh index.html: EOH(C), C = fungsi bersama dari berkas itu. Aturan kewenangan selalu diperiksa ulang di server. */
window.EOH = function (C) {
  'use strict';
  var $ = C.$, $$ = C.$$, esc = C.esc, S = C.S, K = C.K, nv = C.nv, ic = C.ic, toast = C.toast, onErr = C.onErr, openModal = C.openModal, busy = C.busy, optsHtml = C.optsHtml, tglId = C.tglId;
  function baca(fn) { return C.apiRaw(fn, Array.prototype.slice.call(arguments, 1)); }
  function tulis(fn) { var a = Array.prototype.slice.call(arguments, 1); return busy(function () { return C.apiRaw(fn, a); }, 'Menyimpan…').then(function (r) { C.segar(); setTimeout(cek, 300); return r; }); }
  function tenaga() { return S.role === 'tenaga'; }
  function hp() { return tenaga() || C.isPengawas(); }
  function sempit() { return window.matchMedia('(max-width:700px)').matches; }
  function chip(t, c) { return '<span class="t2-chip ' + (c || '') + '">' + esc(t) + '</span>'; }
  function muatGagal(el, e, ulang) { if (!el) return; el.innerHTML = '<div class="empty">' + esc(e.message) + ' <button type="button" class="btn btn-sm">Coba lagi</button></div>'; $('button', el).onclick = ulang; }
  function wkt(s) { return s ? tglId(s.substr(0, 10)) + ' ' + s.substr(11, 5) : ''; }
  function riwayatHtml(l) { return l && l.length ? '<h3 class="hr-h">Riwayat</h3><ol class="hr-r">' + l.map(function (x) { return '<li><b>' + esc(LBL[x.ke] || x.ke) + '</b><small>' + esc(wkt(x.waktu)) + ' · ' + esc(x.nama) + '</small>' + (x.catatan ? '<p>' + esc(x.catatan) + '</p>' : '') + '</li>'; }).join('') + '</ol>' : ''; }
  function baris(l) { return '<dl class="hr-d">' + l.filter(function (x) { return x[1] !== '' && x[1] != null; }).map(function (x) { return '<dt>' + esc(x[0]) + '</dt><dd>' + (x[2] ? x[1] : esc(x[1])) + '</dd>'; }).join('') + '</dl>'; }
  var LBL = { Menunggu: 'Menunggu Persetujuan' }, WRN = { Menunggu: 'warn', Disetujui: 'ok', Ditolak: 'bad', Dibatalkan: '', Draft: '', Terkirim: 'info', Diperiksa: 'ok', 'Perlu Perbaikan': 'warn', Valid: 'ok', 'Perlu Pemeriksaan': 'warn', 'Terindikasi Anomali': 'bad', 'Tidak Valid': 'bad' };
  function st(s) { return chip(LBL[s] || s, WRN[s]); }
  function tabSt(id, hit, list, on) { return '<div class="hr-t" role="group" id="' + id + '">' + list.map(function (x) { return '<button type="button" data-v="' + esc(x[0]) + '" aria-pressed="' + (x[0] === on) + '"><b>' + (hit[x[0]] == null ? (x[0] === '' ? Object.keys(hit).reduce(function (a, k) { return a + (k === 'terbuka' ? 0 : +hit[k]); }, 0) : 0) : hit[x[0]]) + '</b>' + esc(x[1]) + '</button>'; }).join('') + '</div>'; }

  /* ============ notifikasi ============ */
  var N = { n: 0, t: null, rows: [], kursor: '', kat: '', belum: '' };
  var KAT = { PENGINGAT: ['Pengingat', 'late'], PENGAJUAN: ['Pengajuan', 'cal'], JADWAL: ['Jadwal & penempatan', 'pin'], INSTRUKSI: ['Instruksi', 'bell'], PRESENSI: ['Presensi', 'pres'], REGU: ['Presensi regu', 'ten'], LAPORAN: ['Laporan regu', 'lap'], ANOMALI: ['Presensi tidak wajar', 'warn'], ADMINISTRASI: ['Administrasi', 'audit'] };
  function bel() { return '<button type="button" class="hr-b" data-bel aria-label="Notifikasi">' + nv('bell') + '<span class="hr-n" hidden></span></button>'; }
  function tanda() {
    var t = N.n > 99 ? '99+' : String(N.n);
    $$('[data-bel]').forEach(function (b) { b.setAttribute('aria-label', N.n ? 'Notifikasi, ' + N.n + ' belum dibaca' : 'Notifikasi'); });
    $$('[data-bel] .hr-n').forEach(function (x) { x.hidden = !N.n; x.textContent = t; });
  }
  function cek() {
    if (!S.token || !S.user || document.hidden || K.Q.off) return Promise.resolve();
    return baca('apiNotifList', { kursor: '1' }).then(function (r) { N.n = r.belum; tanda(); }).catch(function () {});
  }
  function mulai() { if (N.t) clearInterval(N.t); N.n = 0; N.t = setInterval(cek, 90000); cek(); }
  document.addEventListener('visibilitychange', function () { if (!document.hidden) cek(); });
  document.addEventListener('click', function (e) { var b = e.target.closest && e.target.closest('[data-bel]'); if (b) panel(); });
  function buka(t) {
    var p = String(t || '').split(':'), id = p.slice(1).join(':');
    $$('.modal-bg').forEach(function (m) { m.remove(); });
    if (p[0] === 'pengajuan') return ajuanDetail(id);
    if (p[0] === 'periksa') return periksaDetail(id);
    if (p[0] === 'lapregu') { if (C.isPengawas()) C.pwGo('lap'); else if (!tenaga()) C.aGo('lapregu'); if (id) regDetail(id); return; }
    if (tenaga()) return C.tGo(p[0] === 'riwayat' ? 'riw' : 'home');
    if (C.isPengawas()) return C.pwGo('regu');
    if (p[0] === 'audit' && !C.isSuper()) return;
    C.aGo({ pres: 'pres', audit: 'audit', ganti: 'ganti' }[p[0]] || 'dash');
  }
  function panel() {
    var m = openModal('Notifikasi', '<div class="hr-nf"><select id="nk" aria-label="Kategori notifikasi">' + '<option value="">Semua kategori</option>' + Object.keys(KAT).map(function (k) { return '<option value="' + k + '">' + KAT[k][0] + '</option>'; }).join('') + '</select><label class="hr-c"><input type="checkbox" id="nb"> Belum dibaca saja</label></div><div id="nl" aria-live="polite"></div><div class="row mt" id="na"></div>');
    var L = [], kur = '';
    function muat(lagi) {
      if (!lagi) $('#nl', m.el).innerHTML = '<div class="empty">Memuat…</div>';
      baca('apiNotifList', { kategori: $('#nk', m.el).value, belum: $('#nb', m.el).checked ? 'YA' : '', kursor: lagi ? kur : '' }).then(function (r) { L = lagi ? L.concat(r.rows) : r.rows; kur = r.kursor; N.n = r.belum; tanda(); gambar(); }).catch(function (e) { muatGagal($('#nl', m.el), e, function () { muat(); }); });
    }
    function gambar() {
      $('#nl', m.el).innerHTML = L.length ? L.map(function (x, i) {
        var k = KAT[x.kategori] || ['', 'bell'];
        return '<button type="button" class="hr-i' + (x.baca ? '' : ' baru') + '" data-i="' + i + '"><span class="t2-ic">' + nv(k[1]) + '</span><span class="hr-x"><b>' + esc(x.judul) + '</b><em>' + esc(x.isi) + '</em><small>' + esc(k[0]) + ' · ' + esc(wkt(x.waktu)) + ' · ' + (x.baca ? 'Sudah dibaca' : 'Belum dibaca') + '</small></span></button>';
      }).join('') : '<div class="empty">' + ($('#nb', m.el).checked ? 'Semua notifikasi sudah dibaca.' : 'Belum ada notifikasi.') + '</div>';
      $('#na', m.el).innerHTML = (N.n ? '<button type="button" class="btn btn-sm" id="ns">Tandai semua sudah dibaca</button>' : '') + (kur ? '<button type="button" class="btn btn-sm" id="nm">Muat lebih lama</button>' : '') + (C.canVerif() || C.isPengawas() ? '<span class="spacer"></span><button type="button" class="btn btn-sm" id="ni">Kirim instruksi</button>' : '');
      if ($('#ns', m.el)) $('#ns', m.el).onclick = function () { baca('apiNotifBaca', 'SEMUA').then(function (r) { N.n = r.belum; tanda(); L.forEach(function (x) { x.baca = true; }); gambar(); }).catch(onErr); };
      if ($('#nm', m.el)) $('#nm', m.el).onclick = function () { muat(true); };
      if ($('#ni', m.el)) $('#ni', m.el).onclick = instruksi;
      $$('[data-i]', m.el).forEach(function (b) {
        b.onclick = function () {
          var x = L[+b.getAttribute('data-i')];
          if (!x.baca) { x.baca = true; baca('apiNotifBaca', [x.id]).then(function (r) { N.n = r.belum; tanda(); }).catch(function () {}); }
          if (x.tautan) { m.close(); buka(x.tautan); } else { gambar(); }
        };
      });
    }
    $('#nk', m.el).onchange = $('#nb', m.el).onchange = function () { muat(); };
    muat();
  }
  function instruksi() {
    var pw = C.isPengawas(), m = openModal('Kirim instruksi', '<form id="inf">' + (pw ? '<p class="muted">Dikirim ke semua anggota regu Anda.</p>' : '<label for="ins">Penerima</label><select name="sasaran" id="ins"><option value="SEMUA">Semua tenaga kerja aktif</option><option value="PENGAWAS">Semua pengawas</option><option value="BIDANG">Satu bidang</option><option value="TT">Satu tempat tugas</option></select><div id="inw" class="hidden"><label for="inn">Pilihan</label><select name="nilai" id="inn"></select></div>') +
      '<label for="int">Isi instruksi</label><textarea name="isi" id="int" required minlength="5" maxlength="400" rows="4"></textarea><button class="btn btn-primary btn-block mt">Kirim</button></form>');
    if (!pw) $('#ins', m.el).onchange = function () { var v = this.value, p = v === 'BIDANG' || v === 'TT'; $('#inw', m.el).classList.toggle('hidden', !p); if (p) $('#inn', m.el).innerHTML = optsHtml(v === 'TT' ? C.ttList(S.opsi.tt) : S.opsi.bidang, '', ''); };
    $('#inf', m.el).onsubmit = function (e) { e.preventDefault(); tulis('apiInstruksi', C.formVals(m.el)).then(function (r) { m.close(); toast('Instruksi terkirim ke ' + r.jumlah + ' penerima.', 'ok'); }).catch(onErr); };
  }

  /* ============ pengajuan izin, sakit, cuti ============ */
  var JN = { IZIN: 'Izin', SAKIT: 'Sakit', CUTI: 'Cuti' };
  function periode(r) { return tglId(r.mulai) + (r.selesai !== r.mulai ? ' s.d. ' + tglId(r.selesai) : ''); }
  function bacaBerkas(f) {
    if (f.type === 'application/pdf') {
      if (f.size > 3145728) return Promise.reject(new Error('PDF ' + f.name + ' lebih dari 3 MB.'));
      return new Promise(function (ok, no) { var r = new FileReader(); r.onload = function () { ok({ n: f.name, d: r.result }); }; r.onerror = function () { no(new Error('Berkas tidak dapat dibaca.')); }; r.readAsDataURL(f); });
    }
    if (!/^image\//.test(f.type)) return Promise.reject(new Error('Lampiran harus berupa foto atau PDF.'));
    return C.readImage(f, 1400).then(function (c) { return { n: f.name, d: c.toDataURL('image/jpeg', 0.72) }; });
  }
  /* o.P = daftar tenaga (pengawas / administrator); tanpa o.P = untuk diri sendiri */
  function ajukan(o) {
    o = o || {}; var h = C.dateIso(), LP = [], atas = !tenaga() && !o.P;
    var m = openModal('Pengajuan izin, sakit, atau cuti', (o.P ? '<div class="pw-nm"><b>' + o.P.length + ' anggota</b><br>' + o.P.map(function (r) { return esc(r.nama); }).join(', ') + '</div>' : '') +
      '<form id="pj" novalidate>' + (atas ? '<label for="pjn">Tenaga kerja</label><input id="pjn" list="pjl" autocomplete="off" placeholder="Ketik nama atau No. ID"><datalist id="pjl"></datalist>' : '') +
      '<label for="pjj">Jenis pengajuan</label><select id="pjj" name="jenis">' + Object.keys(JN).map(function (k) { return '<option value="' + k + '"' + (k === o.jenis ? ' selected' : '') + '>' + JN[k] + '</option>'; }).join('') + '</select>' +
      '<div class="hr-2"><div><label for="pjm">Tanggal mulai</label><input type="date" id="pjm" name="mulai" value="' + h + '" required></div><div><label for="pjs">Tanggal selesai</label><input type="date" id="pjs" name="selesai" value="' + h + '" required></div></div><small class="muted" id="pjh"></small>' +
      '<label for="pja">Alasan</label><textarea id="pja" name="alasan" rows="3" maxlength="500" required></textarea>' +
      '<label for="pjf">Lampiran (opsional)</label><input type="file" id="pjf" accept="image/*,application/pdf" multiple><small class="muted">Foto atau PDF surat dokter, surat izin, atau dokumen lain. Paling banyak 3 berkas.</small><div id="pjv"></div>' +
      '<p class="hr-e" role="alert" id="pje"></p><button class="btn btn-primary btn-block">Kirim pengajuan</button></form>');
    var el = m.el, TL = [];
    if (atas) C.api('apiTenagaList').then(function (r) { TL = (r.rows || r).filter(function (t) { return t.status !== 'Nonaktif'; }); if ($('#pjl', el)) $('#pjl', el).innerHTML = TL.map(function (t) { return '<option value="' + esc(t.no_id + ' — ' + t.nama) + '">'; }).join(''); }).catch(onErr);
    function lama() { var a = $('#pjm', el).value, b = $('#pjs', el).value, n = a && b ? Math.round((Date.parse(b) - Date.parse(a)) / 864e5) + 1 : 0; $('#pjh', el).textContent = n > 0 ? n + ' hari kalender. Hari libur kerja tidak dihitung di rekap.' : ''; }
    $('#pjm', el).onchange = function () { if ($('#pjs', el).value < this.value) $('#pjs', el).value = this.value; lama(); }; $('#pjs', el).onchange = lama; lama();
    function lampir() { $('#pjv', el).innerHTML = LP.map(function (x, i) { return '<span class="hr-l">' + esc(x.n) + '<button type="button" data-x="' + i + '" aria-label="Hapus lampiran ' + esc(x.n) + '">✕</button></span>'; }).join(''); $$('[data-x]', el).forEach(function (b) { b.onclick = function () { LP.splice(+b.getAttribute('data-x'), 1); lampir(); }; }); }
    $('#pjf', el).onchange = function () {
      var fs = [].slice.call(this.files || []); this.value = '';
      if (LP.length + fs.length > 3) { toast('Lampiran paling banyak 3 berkas.', 'err'); fs = fs.slice(0, 3 - LP.length); }
      busy(function () { return Promise.all(fs.map(bacaBerkas)); }, 'Menyiapkan lampiran…').then(function (r) { LP = LP.concat(r); lampir(); }).catch(onErr);
    };
    $('#pj', el).onsubmit = function (e) {
      e.preventDefault(); var v = C.formVals(el), g = '', id = null, p = { jenis: v.jenis, mulai: v.mulai, selesai: v.selesai, alasan: String(v.alasan).trim(), lampiran: LP.map(function (x) { return x.d; }), tsKlien: C.srvDate().getTime() };
      if (atas) { id = $('#pjn', el).value.split(' — ')[0].trim(); if (!TL.some(function (t) { return t.no_id === id; })) g = 'Pilih tenaga kerja dari daftar.'; p.ids = [id]; }
      if (o.P) p.ids = o.P.map(function (r) { return r.no_id; });
      if (!g && (!p.mulai || !p.selesai)) g = 'Tanggal mulai dan selesai wajib diisi.';
      if (!g && p.selesai < p.mulai) g = 'Tanggal selesai tidak boleh sebelum tanggal mulai.';
      if (!g && p.alasan.length < 5) g = 'Tuliskan alasan, minimal 5 karakter.';
      $('#pje', el).textContent = g; if (g) return;
      (hp() ? busy(function () { return C.sendOrQueue('apiPengajuanBuat', p); }, 'Mengirim pengajuan…') : tulis('apiPengajuanBuat', p).then(function (r) { return { done: true, r: r }; })).then(function (x) {
        m.close(); if (!x.done) { toast(C.QMSG, 'tunda'); } else if (x.r.gagal && x.r.gagal.length) {
          openModal(x.r.gagal.length + ' pengajuan tidak dibuat', (x.r.ok.length ? '<div class="warnbox">' + x.r.ok.length + ' pengajuan lain terkirim.</div>' : '') + x.r.gagal.map(function (g) { return '<div class="t2-info"><div><b>' + esc(g.nama) + '</b><small>' + esc(g.sebab) + '</small></div></div>'; }).join(''));
        } else toast('Pengajuan terkirim. Menunggu persetujuan.', 'ok');
        if (o.selesai) o.selesai(); else if (tenaga()) C.tHome();
      }).catch(function (e) { if (e.simpan) onErr(e); else if ($('#pje', el)) $('#pje', el).textContent = e.message; else onErr(e); });
    };
  }
  function ajuanBaris(r) { return '<button type="button" class="hr-i" data-aj="' + esc(r.id) + '"><span class="hr-x"><b>' + (tenaga() ? '' : esc(r.nama) + ' · ') + esc(JN[r.jenis]) + '</b><em>' + esc(periode(r)) + '</em><small>Diajukan ' + esc(wkt(r.dibuat)) + '</small></span>' + st(r.status) + '</button>'; }
  function ikatAjuan(el, selesai) { $$('[data-aj]', el).forEach(function (b) { b.onclick = function () { ajuanDetail(b.getAttribute('data-aj'), selesai); }; }); }
  /* kartu di beranda tenaga */
  function kartuSaya(el) {
    if (!el) return;
    var t = C.qLoad().filter(function (x) { return x.fn === 'apiPengajuanBuat'; });
    function g(rows) {
      el.innerHTML = '<div class="kph"><h3>Pengajuan saya</h3><button type="button" class="btn btn-sm" id="pjb">Ajukan</button></div>' + t.map(function (x) { return '<div class="hr-i"><span class="hr-x"><b>' + esc(JN[x.payload.jenis]) + '</b><em>' + esc(periode(x.payload)) + '</em></span>' + chip('Belum terkirim', 'warn') + '</div>'; }).join('') +
        (rows === null ? '<small class="muted">Riwayat pengajuan tampil saat tersambung internet.</small>' : rows.length ? rows.slice(0, 2).map(ajuanBaris).join('') + (rows.length > 2 ? '<button type="button" class="t2-btn" id="pjsm">Lihat semua (' + rows.length + ')</button>' : '') : t.length ? '' : '<small class="muted">Belum ada pengajuan izin, sakit, atau cuti.</small>');
      $('#pjb', el).onclick = function () { ajukan(); }; ikatAjuan(el, C.tHome);
      if ($('#pjsm', el)) $('#pjsm', el).onclick = function () { var m = openModal('Pengajuan saya', rows.map(ajuanBaris).join('')); ikatAjuan(m.el, C.tHome); };
    }
    baca('apiPengajuanList', {}).then(function (r) { g(r.rows); }, function () { g(null); });
  }
  function lampiranHtml(s) { return String(s || '').split(',').filter(String).map(function (x, i) { return /\.pdf$/.test(x) ? '<button type="button" class="btn btn-sm" data-pdf="' + esc(x) + '">' + ic('download') + ' Lampiran ' + (i + 1) + ' (PDF)</button>' : '<img class="photo" data-fid="' + esc(x) + '" alt="Lampiran ' + (i + 1) + '">'; }).join(''); }
  function ikatPdf(el) {
    $$('[data-pdf]', el).forEach(function (b) { b.onclick = function () { busy(function () { return C.getFoto(b.getAttribute('data-pdf')); }, 'Membuka lampiran…').then(function (d) { return fetch(d); }).then(function (r) { return r.blob(); }).then(function (x) { var a = document.createElement('a'); a.href = URL.createObjectURL(x); a.download = 'lampiran.pdf'; a.click(); setTimeout(function () { URL.revokeObjectURL(a.href); }, 60000); }).catch(onErr); }; });
  }
  function ajuanDetail(id, selesai) {
    busy(function () { return baca('apiPengajuanList', { id: id }); }).then(function (d) {
      var r = d.rows[0]; if (!r) throw new Error('Pengajuan tidak ditemukan atau bukan kewenangan Anda.');
      var bt = (r.boleh ? '<button type="button" class="btn btn-primary" data-p="SETUJU">Setujui</button><button type="button" class="btn btn-danger" data-p="TOLAK">Tolak</button>' : '') + (r.tarik ? '<button type="button" class="btn" data-p="TARIK">Tarik pengajuan</button>' : '') + (r.status === 'Disetujui' && C.canVerif() ? '<button type="button" class="btn" data-p="BATAL">Batalkan persetujuan</button>' : '');
      var m = openModal('Pengajuan ' + JN[r.jenis].toLowerCase(), '<div class="row mb">' + st(r.status) + '</div>' + baris([['Nama', r.nama], ['Penempatan', [r.bidang, r.tt].filter(Boolean).join(' · ')], ['Periode', periode(r)], ['Hari kerja', r.status === 'Disetujui' ? r.hari + ' hari masuk rekap' : ''], ['Tanggal pengajuan', wkt(r.dibuat)], ['Diajukan oleh', r.pengaju !== r.nama ? r.pengaju : ''], ['Alasan', r.alasan], [r.status === 'Ditolak' ? 'Alasan penolakan' : 'Catatan', r.catatan], ['Diputus oleh', r.pemutus && r.status !== 'Menunggu' ? r.pemutus + ', ' + wkt(r.diputus) : '']]) +
        (r.lampiran ? '<h3 class="hr-h">Lampiran</h3><div class="photos">' + lampiranHtml(r.lampiran) + '</div>' : '') + riwayatHtml(r.riwayat) + (bt ? '<div class="row mt">' + bt + '</div>' : ''));
      C.lazyImgs(m.el); ikatPdf(m.el);
      function beres(t) { m.close(); toast(t, 'ok'); if (selesai) selesai(); else if (tenaga()) C.tHome(); else if (C.isPengawas()) { if (C.pwPg() === 'tinjau') C.pwGo('tinjau'); } else if (C.aPg() === 'izin') C.aGo('izin'); }
      $$('[data-p]', m.el).forEach(function (b) {
        b.onclick = function () {
          var p = b.getAttribute('data-p');
          if (p === 'TARIK') { C.ask('Tarik pengajuan ini? Anda dapat mengajukan lagi nanti.', 'Tarik', true).then(function (y) { if (y) return tulis('apiPengajuanTarik', r.id).then(function () { beres('Pengajuan ditarik.'); }); }).catch(onErr); return; }
          (p === 'SETUJU' ? C.ask('Setujui ' + JN[r.jenis].toLowerCase() + ' ' + r.nama + ', ' + periode(r) + '? Hari kerjanya langsung masuk rekap presensi.', 'Setujui').then(function (y) { return y ? '' : null; }) : alasan(p === 'TOLAK' ? 'Tolak pengajuan' : 'Batalkan persetujuan', p === 'TOLAK' ? 'Alasan penolakan' : 'Alasan pembatalan', p === 'TOLAK' ? 'Tolak' : 'Batalkan persetujuan')).then(function (c) {
            if (c === null) return;
            return tulis('apiPengajuanPutus', r.id, p, c).then(function (x) { beres('Pengajuan ' + x.status.toLowerCase() + '.' + (p === 'SETUJU' ? ' ' + x.hari + ' hari kerja masuk rekap.' : '') + (x.bentrok ? ' Sudah ada presensi pada ' + x.bentrok + ', tidak diubah.' : '')); });
          }).catch(onErr);
        };
      });
    }).catch(onErr);
  }
  function alasan(judul, label, ok, min) {
    return new Promise(function (res) {
      var m = openModal(judul, '<form id="alf" novalidate><label for="alt">' + esc(label) + '</label><textarea id="alt" rows="3" maxlength="300"></textarea><p class="hr-e" role="alert"></p><div class="row"><span class="spacer"></span><button type="button" class="btn" id="alb">Kembali</button><button class="btn btn-primary">' + esc(ok) + '</button></div></form>', { noClose: true });
      $('#alb', m.el).onclick = function () { m.close(); res(null); };
      $('#alf', m.el).onsubmit = function (e) { e.preventDefault(); var v = $('#alt', m.el).value.trim(); if (min !== 0 && v.length < 5) { $('.hr-e', m.el).textContent = label + ' wajib diisi, minimal 5 karakter.'; $('#alt', m.el).focus(); return; } m.close(); res(v); };
      $('#alt', m.el).focus();
    });
  }

  var AF = { izin: null, periksa: null, lr: null };
  function awalBulan() { return S.tanggal.substr(0, 8) + '01'; }
  function akhirBulan(ym) { var p = ym.split('-'); return ym + '-' + ('0' + new Date(+p[0], +p[1], 0).getDate()).slice(-2); }
  function ikatFilter(v, load) { var t = null; $$('.filters input,.filters select', v).forEach(function (x) { x.addEventListener(x.type === 'search' ? 'input' : 'change', function () { clearTimeout(t); t = setTimeout(load, x.type === 'search' ? 350 : 0); }); }); }
  function fil(f, k) { $$('[data-f]', $('#view')).forEach(function (x) { f[x.getAttribute('data-f')] = x.value; }); return f; }
  function inp(k, l, v, t) { return '<div><label for="hf_' + k + '">' + l + '</label><input id="hf_' + k + '" data-f="' + k + '" type="' + (t || 'date') + '" value="' + esc(v || '') + '"></div>'; }
  function sel(k, l, v, o) { return '<div><label for="hf_' + k + '">' + l + '</label><select id="hf_' + k + '" data-f="' + k + '">' + o.map(function (x) { return '<option value="' + esc(x[0]) + '"' + (x[0] === v ? ' selected' : '') + '>' + esc(x[1]) + '</option>'; }).join('') + '</select></div>'; }
  function lengkap(r) { return r.total > r.rows.length ? ' (ditampilkan ' + r.rows.length + '; persempit filter untuk sisanya)' : ''; }

  function aPengajuan() {
    var f = AF.izin = AF.izin || { dari: awalBulan(), sampai: '', q: '', jenis: '', bidang: '', status: '' }, v = $('#view'), D = null, mode = 'daftar', ym = S.tanggal.substr(0, 7);
    v.innerHTML = '<div class="row mb"><h2 style="margin:0">Pengajuan</h2><span class="spacer"></span>' + C.seg2('ijm', mode, [['daftar', 'Daftar'], ['kal', 'Kalender']]) + (C.canVerif() ? '<button type="button" class="btn btn-sm" id="ijb">' + ic('plus') + ' Ajukan atas nama</button>' : '') + '<button type="button" class="btn btn-sm" id="ijx">' + ic('download') + ' XLSX</button></div><div id="ijd"><div id="ijt"></div><div class="filters">' + inp('q', 'Cari', f.q, 'search') + inp('dari', 'Dari', f.dari) + inp('sampai', 'Sampai', f.sampai) + sel('jenis', 'Jenis', f.jenis, [['', 'Semua'], ['IZIN', 'Izin'], ['SAKIT', 'Sakit'], ['CUTI', 'Cuti']]) + sel('bidang', 'Bidang', f.bidang, [['', 'Semua']].concat((S.opsi.bidang || []).map(function (x) { return [x, x]; }))) + '</div></div><div id="res"></div>';
    function load() {
      fil(f); $('#res').innerHTML = '<div class="empty">Memuat…</div>';
      C.api('apiPengajuanList', f).then(function (r) {
        D = r; $('#ijt').innerHTML = tabSt('ijs', r.hitung, [['', 'Semua'], ['Menunggu', 'Menunggu'], ['Disetujui', 'Disetujui'], ['Ditolak', 'Ditolak'], ['Dibatalkan', 'Dibatalkan']], f.status);
        $$('#ijs button').forEach(function (b) { b.onclick = function () { f.status = b.getAttribute('data-v'); load(); }; });
        $('#res').innerHTML = '<small class="muted">' + r.total + ' pengajuan' + lengkap(r) + '</small><div id="resh"></div>';
        if (sempit()) { $('#resh').innerHTML = r.rows.map(ajuanBaris).join('') || '<div class="empty">Tidak ada pengajuan pada filter ini.</div>'; ikatAjuan($('#res'), load); return; }
        C.ptbl('#resh', 'izin', ['Nama', 'Jenis', 'Periode', 'Diajukan', 'Status', ''], r.rows.map(function (x) { return '<tr><td><b>' + esc(x.nama) + '</b><br><small class="muted">' + esc(x.bidang) + '</small></td><td>' + JN[x.jenis] + '</td><td>' + esc(periode(x)) + '</td><td>' + esc(wkt(x.dibuat)) + '</td><td>' + st(x.status) + '</td><td><button type="button" class="btn btn-sm" data-aj="' + esc(x.id) + '">' + (x.boleh ? 'Periksa' : 'Lihat') + '</button></td></tr>'; }), 'Tidak ada pengajuan pada filter ini.', function () { ikatAjuan($('#res'), load); });
      }).catch(function (e) { muatGagal($('#res'), e, load); });
    }
    function kal() {
      $('#res').innerHTML = '<div class="empty">Memuat…</div>';
      C.api('apiPengajuanList', { dari: ym + '-01', sampai: akhirBulan(ym), status: 'Disetujui' }).then(function (r) {
        var n = +akhirBulan(ym).substr(8), aw = (new Date(ym + '-01T00:00:00').getDay() + 6) % 7, h = '<div class="row mb"><button type="button" class="btn btn-sm" id="kp" aria-label="Bulan sebelumnya">‹</button><b>' + esc(C.blnId(ym)) + '</b><button type="button" class="btn btn-sm" id="kn" aria-label="Bulan berikutnya">›</button><small class="muted">Pengajuan yang disetujui</small></div><div class="hr-k">' + ['Sen', 'Sel', 'Rab', 'Kam', 'Jum', 'Sab', 'Min'].map(function (x) { return '<b>' + x + '</b>'; }).join('') + new Array(aw + 1).join('<i></i>');
        for (var d = 1; d <= n; d++) { var t = ym + '-' + ('0' + d).slice(-2), L = r.rows.filter(function (x) { return x.mulai <= t && x.selesai >= t; }); h += '<div' + (t === S.tanggal ? ' class="kini"' : '') + '><em>' + d + '</em>' + L.slice(0, 3).map(function (x) { return '<button type="button" data-aj="' + esc(x.id) + '" class="j' + x.jenis + '" title="' + esc(x.nama + ', ' + JN[x.jenis]) + '">' + esc(x.nama) + '</button>'; }).join('') + (L.length > 3 ? '<button type="button" data-hr="' + t + '">+' + (L.length - 3) + ' lagi</button>' : '') + '</div>'; }
        $('#res').innerHTML = h + '</div><p class="hr-g"><span class="jIZIN">Izin</span><span class="jSAKIT">Sakit</span><span class="jCUTI">Cuti</span></p>'; ikatAjuan($('#res'), kal);
        $$('[data-hr]').forEach(function (b) { b.onclick = function () { var t = b.getAttribute('data-hr'), m = openModal(tglId(t), r.rows.filter(function (x) { return x.mulai <= t && x.selesai >= t; }).map(ajuanBaris).join('')); ikatAjuan(m.el, kal); }; });
        function geser(k) { var p = ym.split('-'), x = new Date(+p[0], +p[1] - 1 + k, 1); ym = x.getFullYear() + '-' + ('0' + (x.getMonth() + 1)).slice(-2); kal(); }
        $('#kp').onclick = function () { geser(-1); }; $('#kn').onclick = function () { geser(1); };
      }).catch(function (e) { muatGagal($('#res'), e, kal); });
    }
    C.segOn('ijm', function (x) { mode = x; $('#ijd').hidden = x === 'kal'; $('#ijx').hidden = x === 'kal'; if (x === 'kal') kal(); else load(); });
    if ($('#ijb')) $('#ijb').onclick = function () { ajukan({ selesai: load }); };
    $('#ijx').onclick = function () {
      if (!D) return; if (D.total > D.rows.length) { toast('Data lebih dari ' + D.rows.length + ' baris. Persempit tanggal agar ekspor lengkap.', 'err'); return; }
      K.catatEkspor('Pengajuan', 'EKSPOR', D.rows.length, f.dari + ' s.d. ' + (f.sampai || 'seterusnya'));
      C.downloadXlsx('pengajuan_' + f.dari + '.xlsx', 'Pengajuan', ['Nomor', 'No. ID', 'Nama', 'Bidang', 'Tempat tugas', 'Jenis', 'Mulai', 'Selesai', 'Alasan', 'Diajukan', 'Oleh', 'Status', 'Hari kerja', 'Diputus oleh', 'Waktu putusan', 'Catatan'], D.rows.map(function (x) { return [x.id, x.no_id, x.nama, x.bidang, x.tt, JN[x.jenis], x.mulai, x.selesai, x.alasan, x.dibuat, x.pengaju, LBL[x.status] || x.status, x.hari, x.pemutus, x.diputus, x.catatan]; }));
    };
    ikatFilter(v, load); load();
  }

  /* ============ bukti foto & instruksi acak ============ */
  var INS = { KIRI: 'Palingkan wajah ke kiri', KANAN: 'Palingkan wajah ke kanan', ATAS: 'Dongakkan kepala sedikit ke atas', JARI1: 'Angkat 1 jari di samping wajah', JARI2: 'Angkat 2 jari di samping wajah', JARI3: 'Angkat 3 jari di samping wajah', JARI5: 'Angkat 5 jari di samping wajah', DEKAT: 'Dekatkan wajah ke kamera' };
  function perangkat() { var k = C.store('eo_dev'); if (!/^[0-9a-f-]{20,40}$/.test(k || '')) { var a = new Uint8Array(16), s = ''; crypto.getRandomValues(a); a.forEach(function (n) { s += ('0' + n.toString(16)).slice(-2); }); k = s; C.store('eo_dev', k); } return k; }
  function tantang(aksi) {
    return baca('apiTantangan', aksi).then(function (r) { return { t: r.id, kode: r.kode }; }, function (e) {
      if (e.code === 'AUTH') throw e;
      var k = Object.keys(INS); return { t: '', kode: Math.random() * 100 < (+S.cfg.foto_acak_persen || 0) ? k[Math.floor(Math.random() * k.length)] : '' };
    });
  }
  /* sidik kemiripan foto (dHash 64 bit), dihitung sebelum cap waktu ditempel */
  function sidik(c) {
    try {
      var x = document.createElement('canvas'); x.width = 9; x.height = 8; var g = x.getContext('2d'); g.drawImage(c, 0, 0, 9, 8); var p = g.getImageData(0, 0, 9, 8).data, o = '', b = 0, n = 0;
      function l(i) { return p[i * 4] * 0.299 + p[i * 4 + 1] * 0.587 + p[i * 4 + 2] * 0.114; }
      for (var r = 0; r < 8; r++) for (var k = 0; k < 8; k++) { b = b * 2 + (l(r * 9 + k) < l(r * 9 + k + 1) ? 1 : 0); if (++n % 4 === 0) { o += b.toString(16); b = 0; } }
      return /^(0|f)+$/.test(o) ? '' : o;
    } catch (e) { return ''; }
  }
  function segarFoto(f) { var mn = 10; return !f.lastModified || Math.abs(Date.now() - f.lastModified) < mn * 60000; }
  /* Kamera langsung. Yang diperiksa hanya ada/tidaknya satu wajah (bila peramban mendukung) dan terang gambar; BUKAN pencocokan identitas. */
  function kamera(judul, ins) {
    return new Promise(function (res, rej) {
      if (!navigator.mediaDevices || !navigator.mediaDevices.getUserMedia) { rej(new Error('nocam')); return; }
      navigator.mediaDevices.getUserMedia({ video: { facingMode: 'user', width: { ideal: 1280 }, height: { ideal: 960 } }, audio: false }).then(function (stream) {
        var bg = document.createElement('div'); bg.className = 'lc';
        bg.innerHTML = '<div class="lc-top"><b>' + esc(judul) + '</b><button type="button" class="lc-x" aria-label="Tutup kamera">✕</button></div>' + (ins ? '<div class="hr-ins" role="status"><small>Ikuti instruksi, lalu ambil foto</small>' + esc(ins) + '</div>' : '') +
          '<div class="lc-main"><div class="lc-stage"><video autoplay playsinline muted></video><svg aria-hidden="true"></svg></div></div><div class="lc-msg" role="status">Menyalakan kamera…</div><div class="lc-bar"><button type="button" class="lc-shot" disabled aria-label="Ambil foto"></button></div>';
        document.body.appendChild(bg);
        var vid = $('video', bg), stage = $('.lc-stage', bg), svg = $('svg', bg), msg = $('.lc-msg', bg), shot = $('.lc-shot', bg), done = false, tm = 0, det = null, ok = false, wajah = 'tidak', ov = { cx: 0.5, cy: 0.46, rw: 0.3, rh: 0.4 }, kc = document.createElement('canvas');
        vid.srcObject = stream; try { if (window.FaceDetector && !ins) det = new window.FaceDetector({ fastMode: true, maxDetectedFaces: 2 }); } catch (e) { det = null; }
        function stop(v) { if (done) return; done = true; clearTimeout(tm); window.removeEventListener('resize', layout); stream.getTracks().forEach(function (t) { t.stop(); }); bg.remove(); res(v || null); }
        function say(t, b) { if (msg.textContent !== t) msg.textContent = t; msg.className = 'lc-msg' + (b === true ? ' ok' : b === false ? ' bad' : ''); ok = b !== false; shot.disabled = !ok; var e = $('.lce', bg); if (e) e.setAttribute('stroke', b === true ? '#5df08c' : b === false ? '#ffd166' : '#fff'); }
        function layout() {
          var vw = vid.videoWidth, vh = vid.videoHeight; if (!vw) return;
          var k = Math.min(bg.clientWidth / vw, (bg.clientHeight - (ins ? 250 : 170)) / vh, 1.5), w = Math.round(vw * k), h = Math.round(vh * k), ry = 0.4 * h, rx = Math.min(0.34 * w, ry * 0.78);
          stage.style.width = w + 'px'; stage.style.height = h + 'px'; ov.rw = rx / w; ov.rh = ry / h; svg.setAttribute('viewBox', '0 0 ' + w + ' ' + h);
          svg.innerHTML = ins ? '' : '<ellipse class="lce" cx="' + w * ov.cx + '" cy="' + h * ov.cy + '" rx="' + rx + '" ry="' + ry + '" fill="none" stroke="#fff" stroke-width="3"/>';
        }
        function gelap() { kc.width = 32; kc.height = 24; var g = kc.getContext('2d', { willReadFrequently: true }); g.drawImage(vid, 0, 0, 32, 24); var p = g.getImageData(0, 0, 32, 24).data, s = 0, q = 0, n = p.length / 4; for (var i = 0; i < p.length; i += 4) { var y = (p[i] + p[i + 1] + p[i + 2]) / 3; s += y; q += y * y; } s /= n; return s < 28 || Math.sqrt(Math.max(0, q / n - s * s)) < 5; }
        function cekGambar() {
          if (done) return; tm = setTimeout(cekGambar, 350); if (!vid.videoWidth) return;
          try { if (gelap()) { say('Gambar terlalu gelap atau kamera tertutup.', false); return; } } catch (e) { /* lanjut */ }
          if (!det) { say(ins ? 'Sudah sesuai? Tekan tombol bulat.' : 'Posisikan wajah di dalam bingkai, lalu tekan tombol bulat.'); return; }
          det.detect(vid).then(function (F) {
            if (done) return; wajah = 'tidak';
            if (!F.length) return say('Wajah belum terlihat. Hadapkan wajah ke kamera.', false);
            if (F.length > 1) return say('Hanya satu wajah yang boleh ada di bingkai.', false);
            var b = F[0].boundingBox, vw = vid.videoWidth, fw = b.width / vw, ow = ov.rw * 2;
            if (Math.abs((b.x + b.width / 2) / vw - ov.cx) > 0.13 || Math.abs((b.y + b.height / 2) / vid.videoHeight - ov.cy) > 0.13) return say('Geser wajah ke tengah bingkai.', false);
            if (fw < ow * 0.5) return say('Dekatkan wajah ke kamera.', false); if (fw > ow * 1.05) return say('Jauhkan sedikit dari kamera.', false);
            wajah = 'ada'; say('Pas. Tekan tombol bulat untuk mengambil foto.', true);
          }, function () { det = null; });
        }
        vid.onloadedmetadata = function () { layout(); vid.play().catch(function () {}); cekGambar(); }; window.addEventListener('resize', layout);
        shot.onclick = function () { var vw = vid.videoWidth, vh = vid.videoHeight; if (!vw || !ok) return; var k = Math.min(1, (ins ? 560 : 720) / Math.max(vw, vh)), c = document.createElement('canvas'); c.width = Math.round(vw * k); c.height = Math.round(vh * k); c.getContext('2d').drawImage(vid, 0, 0, c.width, c.height); c.wajah = det ? wajah : 'takdicek'; stop(c); };
        $('.lc-x', bg).onclick = function () { stop(null); }; $('.lc-x', bg).focus();
      }, function (e) { rej(new Error(e && e.name === 'NotAllowedError' ? 'izin' : 'nocam')); });
    });
  }
  function absen(aksi) {
    var maks = Number(S.cfg.maks_akurasi_m) || 100, sT = { c: null, c2: null, ts: 0, last: null, b: { t: '', kode: '' }, sumber: 'kamera', siap: false }, gps, lb = aksi === 'MASUK' ? 'masuk' : 'pulang';
    var m = openModal('Absen ' + lb, '<div class="gps wait" id="gbox" role="status">📍 Mencari lokasi…</div><div class="slot" id="slot" role="button" tabindex="0" style="aspect-ratio:3/4;max-height:52vh">' + nv('cam') + '<b>Ketuk untuk membuka kamera</b><small>Swafoto: pasang wajah di dalam bingkai</small></div><input type="file" id="fi" accept="image/*" capture="user" class="hidden"><div id="slot2"></div>' +
      '<button class="btn btn-primary btn-lg btn-block mt" id="send" disabled>Kirim presensi</button><p class="muted" style="font-size:12.5px;margin-bottom:0">Waktu dicatat otomatis oleh server. Foto menjadi bukti presensi dan dapat diperiksa petugas.</p>', { onClose: function () { if (gps) gps.stop(); } });
    var gb = $('#gbox', m.el), kirim = $('#send', m.el), slot = $('#slot', m.el), fi = $('#fi', m.el);
    function gate() { kirim.disabled = !(sT.last && sT.last.accuracy <= maks && sT.c && sT.siap && (!sT.b.kode || sT.c2)); }
    tantang(aksi).then(function (b) { sT.b = b; sT.siap = true; if (sT.c) lanjut(); gate(); }).catch(onErr);
    gps = C.watchGps(function (g) { var ok = g.accuracy <= maks; sT.last = g; gb.className = 'gps ' + (ok ? 'ok' : 'wait'); gb.textContent = (ok ? '✅ ' : '⏳ ') + 'Lokasi: ' + g.lat.toFixed(5) + ', ' + g.lng.toFixed(5) + ' · akurasi ±' + Math.round(g.accuracy) + ' m' + (ok ? '' : ' (menunggu ≤ ' + maks + ' m)'); gate(); }, function (t) { gb.className = 'gps bad'; gb.textContent = '⚠️ ' + t; });
    function lanjut() {
      slot.innerHTML = '<img alt="Foto wajah Anda" src="' + sT.c.toDataURL('image/jpeg', 0.6) + '">'; gate();
      if (!sT.siap || !sT.b.kode) return;
      $('#slot2', m.el).innerHTML = '<button type="button" class="hr-in2" id="sl2">' + (sT.c2 ? '<img alt="Foto sesuai instruksi" src="' + sT.c2.toDataURL('image/jpeg', 0.5) + '">' : nv('cam')) + '<span><small>' + (sT.c2 ? 'Foto kedua sudah diambil. Ketuk untuk mengulang.' : 'Satu foto lagi sesuai instruksi:') + '</small><b>' + esc(INS[sT.b.kode]) + '</b></span></button>';
      $('#sl2', m.el).onclick = kedua;
    }
    function bawaan(e) {
      if (S.cfg.foto_kamera_bawaan === 'TIDAK') { openModal('Kamera tidak dapat dibuka', '<div class="warnbox">' + (e && e.message === 'izin' ? 'Izin kamera ditolak. Buka pengaturan aplikasi atau browser, izinkan Kamera untuk aplikasi ini, lalu coba lagi.' : 'Kamera langsung tidak tersedia di perangkat ini.') + '</div><p class="muted">Bila tetap tidak bisa, minta pengawas mencatat presensi Anda lewat absen regu.</p>'); return; }
      toast('Kamera langsung tidak tersedia. Ambil foto dengan kamera bawaan; presensi akan diberi tanda untuk diperiksa.', 'err'); fi.click();
    }
    function satu() { kamera(aksi === 'MASUK' ? 'Foto absen masuk' : 'Foto absen pulang').then(function (c) { if (!c) return; sT.c = c; sT.c2 = null; sT.ts = Date.now(); sT.sumber = 'kamera'; lanjut(); if (sT.b.kode) kedua(); }, function (e) { fi.ke = 1; bawaan(e); }); }
    function kedua() { kamera('Foto sesuai instruksi', INS[sT.b.kode]).then(function (c) { if (c) { sT.c2 = c; lanjut(); } }, function (e) { fi.ke = 2; bawaan(e); }); }
    slot.onclick = satu; slot.onkeydown = function (e) { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); satu(); } };
    fi.onchange = function () {
      var f = this.files && this.files[0]; this.value = ''; if (!f) return;
      if (!segarFoto(f)) { toast('Foto ini bukan foto baru. Ambil foto sekarang dengan kamera.', 'err'); return; }
      C.readImage(f, 720).then(function (c) { c.wajah = 'takdicek'; sT.sumber = 'bawaan'; if (fi.ke === 2) sT.c2 = c; else { sT.c = c; sT.c2 = null; sT.ts = f.lastModified || Date.now(); } lanjut(); }).catch(onErr);
    };
    kirim.onclick = function () {
      var g = sT.last; if (!g || !sT.c) return;
      var cap = [S.user.nama + ' · ' + aksi, C.stampTime(), g.lat.toFixed(6) + ', ' + g.lng.toFixed(6) + ' (±' + Math.round(g.accuracy) + ' m)'];
      var p = { aksi: aksi, lat: g.lat, lng: g.lng, akurasi: g.accuracy, foto: C.stamp(sT.c, cap), foto_ts: sT.ts, tsKlien: C.srvDate().getTime(), bukti: { t: sT.b.t, kode: sT.b.kode, sumber: sT.sumber, wajah: sT.c.wajah, perangkat: perangkat(), sidik: sidik(sT.c) } };
      if (sT.c2) p.foto2 = C.stamp(sT.c2, cap.concat('Instruksi: ' + INS[sT.b.kode]));
      busy(function () { return C.sendOrQueue('apiPresensi', p); }, 'Mengirim presensi…').then(function (x) {
        m.close(); if (x.done) { S.presensi = x.r.presensi; S.off = x.r.serverMs - Date.now(); toast('Presensi berhasil dicatat.', 'ok'); } else toast(C.QMSG, 'tunda'); C.tHome();
      }).catch(onErr);
    };
  }

  /* ============ pemeriksaan presensi ============ */
  function nilaiEf(r) { return r.verifikasi === 'Valid' || r.verifikasi === 'Tidak Valid' ? r.verifikasi : r.nilai; }
  function periksaBaris(x) { return '<button type="button" class="hr-i" data-pr="' + esc(x.id) + '"><span class="hr-x"><b>' + esc(x.nama) + '</b><em>' + esc(tglId(x.tanggal)) + ' · ' + esc(x.jam_masuk) + (x.jam_pulang ? ' – ' + esc(x.jam_pulang) : '') + '</em><small>' + esc(x.indikator || 'Tidak ada indikator') + '</small></span>' + st(nilaiEf(x)) + '</button>'; }
  function periksaDetail(id, selesai) {
    busy(function () { return baca('apiPeriksaList', { id: id }); }).then(function (d) {
      var r = d.rows[0]; if (!r) throw new Error('Data presensi tidak ditemukan atau bukan kewenangan Anda.');
      var WJ = { ada: 'Satu wajah terlihat (bukan pencocokan identitas)', tidak: 'Wajah tidak terdeteksi', takdicek: 'Tidak dicek, peramban tidak mendukung' };
      var m = openModal('Pemeriksaan presensi', '<div class="row mb"><b>' + esc(r.nama) + '</b>' + st(nilaiEf(r)) + '</div>' + baris([['Tanggal', tglId(r.tanggal) + ', ' + r.jam_masuk + (r.jam_pulang ? ' – ' + r.jam_pulang : '')], ['Penempatan', [r.bidang, r.tt].filter(Boolean).join(' · ')], ['Penilaian sistem', r.nilai + ' (skor risiko ' + r.risiko + ')'], ['Dicatat oleh', r.dicatat_oleh], ['Hasil pemeriksaan', r.verifikasi && r.verifikasi !== 'Menunggu' ? r.verifikasi + ', oleh ' + r.oleh : ''], ['Catatan', r.catatan]]) +
        '<div class="warnbox">Sistem belum melakukan verifikasi wajah biometrik. Bandingkan foto dengan foto profil dan instruksi di bawah, lalu putuskan.</div><h3 class="hr-h">Foto profil</h3><div id="pfp"><small class="muted">Memuat…</small></div>' +
        r.bukti.map(function (b) {
          return '<div class="card"><h3>' + (b.tahap === 'MASUK' ? 'Masuk' : 'Pulang') + ' · ' + esc(b.waktu.substr(11, 8)) + '</h3><div class="hr-f"><figure>' + (b.foto ? '<img class="photo" data-fid="' + esc(b.foto) + '" alt="Foto presensi">' : '') + '<figcaption>Foto presensi</figcaption></figure>' + (b.kode ? '<figure>' + (b.foto2 ? '<img class="photo" data-fid="' + esc(b.foto2) + '" alt="Foto instruksi">' : '<div class="empty">Tidak dikirim</div>') + '<figcaption>Instruksi: ' + esc(INS[b.kode] || b.kode) + '</figcaption></figure>' : '') + '</div>' +
            baris([['Lokasi', b.lat != null ? '<a target="_blank" rel="noopener" href="' + C.mapLink(b.lat, b.lng) + '">' + b.lat + ', ' + b.lng + '</a> (±' + b.akurasi + ' m)' : '', 1], ['Sumber foto', { kamera: 'Kamera langsung', bawaan: 'Kamera bawaan' }[b.sumber] || 'Tidak diketahui'], ['Cek wajah', WJ[b.wajah] || ''], ['Perangkat', b.perangkat]]) +
            (b.indikator.length ? '<ul class="hr-u">' + b.indikator.map(function (i) { return '<li>' + esc(i.n) + (i.s ? ' <small>+' + i.s + '</small>' : '') + '</li>'; }).join('') + '</ul>' : '<small class="muted">Tidak ada indikator.</small>') + '</div>';
        }).join('') + riwayatHtml(r.riwayat) + (r.boleh ? '<div class="row mt"><button type="button" class="btn btn-primary" data-h="Valid">Nyatakan valid</button><button type="button" class="btn" data-h="Perlu Pemeriksaan">Perlu diperiksa lagi</button><button type="button" class="btn btn-danger" data-h="Tidak Valid">Nyatakan tidak valid</button></div>' : C.isPengawas() ? '<p class="muted">Presensi yang Anda catat sendiri diperiksa administrator.</p>' : ''), { wide: true });
      C.lazyImgs(m.el);
      baca('apiTenagaFoto', r.no_id).then(function (f) { f = f && (f.foto || f); $('#pfp', m.el).innerHTML = typeof f === 'string' && f ? '<img class="hr-p" alt="Foto profil ' + esc(r.nama) + '" src="' + esc(f) + '">' : '<small class="muted">Belum ada foto profil.</small>'; }).catch(function () { $('#pfp', m.el).innerHTML = '<small class="muted">Foto profil tidak tersedia.</small>'; });
      $$('[data-h]', m.el).forEach(function (b) { b.onclick = function () { var h = b.getAttribute('data-h'); alasan(b.textContent, 'Catatan pemeriksaan', 'Simpan').then(function (c) { if (c === null) return; return tulis('apiPeriksaPutus', r.id, h, c).then(function () { m.close(); toast('Hasil pemeriksaan tersimpan.', 'ok'); if (selesai) selesai(); }); }).catch(onErr); }; });
    }).catch(onErr);
  }
  function periksaHal(host, kecil) {
    var f = AF.periksa = AF.periksa || { dari: new Date(Date.parse(S.tanggal) - 6 * 864e5).toISOString().substr(0, 10), sampai: S.tanggal, q: '', nilai: '', tindak: 'terbuka' };
    host.innerHTML = '<div id="pkt"></div><div class="filters">' + inp('q', 'Cari nama', f.q, 'search') + inp('dari', 'Dari', f.dari) + inp('sampai', 'Sampai', f.sampai) + sel('tindak', 'Tindak lanjut', f.tindak, [['', 'Semua'], ['terbuka', 'Belum diperiksa'], ['selesai', 'Sudah diperiksa']]) + '</div><div id="pkr"></div><small class="muted">Penilaian berdasarkan pola lokasi, waktu, perangkat, dan foto. Presensi tidak pernah dihapus otomatis; keputusan tetap pada petugas.</small>';
    function load() {
      fil(f); $('#pkr').innerHTML = '<div class="empty">Memuat…</div>';
      C.api('apiPeriksaList', f).then(function (r) {
        $('#pkt').innerHTML = tabSt('pks', r.hitung, [['', 'Semua'], ['Terindikasi Anomali', 'Terindikasi Anomali'], ['Perlu Pemeriksaan', 'Perlu Pemeriksaan'], ['Valid', 'Valid']], f.nilai);
        $$('#pks button').forEach(function (b) { b.onclick = function () { f.nilai = b.getAttribute('data-v'); load(); }; });
        var ikat = function () { $$('#pkr [data-pr]').forEach(function (b) { b.onclick = function () { periksaDetail(b.getAttribute('data-pr'), load); }; }); };
        $('#pkr').innerHTML = '<small class="muted">' + r.total + ' presensi' + lengkap(r) + '</small><div id="pkh"></div>';
        if (kecil || sempit()) { $('#pkh').innerHTML = r.rows.map(periksaBaris).join('') || '<div class="empty">Tidak ada presensi pada filter ini.</div>'; ikat(); return; }
        C.ptbl('#pkh', 'periksa', ['Tanggal', 'Nama', 'Jam', 'Indikator', 'Status', ''], r.rows.map(function (x) { return '<tr><td>' + esc(tglId(x.tanggal)) + '</td><td><b>' + esc(x.nama) + '</b><br><small class="muted">' + esc(x.bidang) + '</small></td><td>' + esc(x.jam_masuk) + (x.jam_pulang ? ' – ' + esc(x.jam_pulang) : '') + '</td><td>' + esc(x.indikator || '-') + '</td><td>' + st(nilaiEf(x)) + '</td><td><button type="button" class="btn btn-sm" data-pr="' + esc(x.id) + '">' + (x.boleh ? 'Periksa' : 'Lihat') + '</button></td></tr>'; }), 'Tidak ada presensi pada filter ini.', ikat);
      }).catch(function (e) { muatGagal($('#pkr'), e, load); });
    }
    ikatFilter(host, load); load();
  }
  function aPeriksa() { $('#view').innerHTML = '<div class="row mb"><h2 style="margin:0">Pemeriksaan presensi</h2></div><div id="pk"></div>'; periksaHal($('#pk')); }

  /* ============ pengawas: menu Tinjau ============ */
  var TJ = 'izin';
  function pwTinjau() {
    $('#view').innerHTML = C.t2Page('Tinjau', 'Pengajuan dan presensi regu Anda'); $('#tb').className = 'pw-pad';
    $('#tb').innerHTML = '<div class="t2-seg"><button type="button" data-m="izin" aria-pressed="' + (TJ === 'izin') + '"' + (TJ === 'izin' ? ' class="on"' : '') + '>Pengajuan</button><button type="button" data-m="pres" aria-pressed="' + (TJ === 'pres') + '"' + (TJ === 'pres' ? ' class="on"' : '') + '>Pemeriksaan presensi</button></div><div id="tj"></div>';
    $$('[data-m]', $('#tb')).forEach(function (b) { b.onclick = function () { TJ = b.getAttribute('data-m'); pwTinjau(); }; });
    var h = $('#tj'); if (TJ === 'pres') { periksaHal(h, true); return; }
    h.innerHTML = '<div class="empty">Memuat…</div>';
    baca('apiPengajuanList', {}).then(function (r) {
      var A = r.rows.filter(function (x) { return x.status === 'Menunggu'; }), B = r.rows.filter(function (x) { return x.status !== 'Menunggu'; }).slice(0, 50);
      h.innerHTML = '<div class="t2-sh">Menunggu persetujuan<span>' + A.length + '</span></div>' + (A.map(ajuanBaris).join('') || '<div class="t2-card t2-mini">Tidak ada pengajuan yang menunggu.</div>') + (B.length ? '<div class="t2-sh">Sudah diputus<span>' + B.length + '</span></div>' + B.map(ajuanBaris).join('') : '') + '<p class="muted t2-mini">Untuk mengajukan atas nama anggota, pilih namanya di menu Presensi lalu tekan Izin, sakit, cuti.</p>'; ikatAjuan(h, pwTinjau);
    }).catch(function (e) { muatGagal(h, e, pwTinjau); });
  }

  function regDetail(id, s) { return R.regDetail(id, s); }
  var R, H = { bel: bel, mulai: mulai, tanda: tanda, cek: cek, panel: panel, buka: buka, ajukan: ajukan, kartuSaya: kartuSaya, aPengajuan: aPengajuan, aPeriksa: aPeriksa, periksaDetail: periksaDetail, pwTinjau: pwTinjau, absen: absen, perangkat: perangkat, sidik: sidik, segarFoto: segarFoto };
  R = window.EOR(C, { sempit: sempit, baca: baca, tulis: tulis, tenaga: tenaga, chip: chip, muatGagal: muatGagal, wkt: wkt, riwayatHtml: riwayatHtml, baris: baris, st: st, tabSt: tabSt, alasan: alasan, awalBulan: awalBulan, ikatFilter: ikatFilter, fil: fil, inp: inp, sel: sel, AF: AF });
  H.aLapRegu = R.aLapRegu; H.pwLaporan = R.pwLaporan; H.login = window.EOM(C, baris); H.setelanHtml = R.setelanHtml;
  return H;
};
