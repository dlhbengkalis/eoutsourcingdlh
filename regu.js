/* e-Outsourcing: laporan pekerjaan regu dan setelan terkait. Dipakai oleh harian.js: EOR(C, H), H = pembantu dari sana. */
window.EOR = function (C, H) {
  'use strict';
  var $ = C.$, $$ = C.$$, esc = C.esc, S = C.S, K = C.K, nv = C.nv, ic = C.ic, toast = C.toast, onErr = C.onErr, openModal = C.openModal, busy = C.busy, optsHtml = C.optsHtml, tglId = C.tglId;
  var sempit = H.sempit, baca = H.baca, tulis = H.tulis, tenaga = H.tenaga, chip = H.chip, muatGagal = H.muatGagal, wkt = H.wkt, riwayatHtml = H.riwayatHtml, baris = H.baris, st = H.st, tabSt = H.tabSt, alasan = H.alasan, awalBulan = H.awalBulan, ikatFilter = H.ikatFilter, fil = H.fil, inp = H.inp, sel = H.sel, AF = H.AF;

  /* ============ laporan pekerjaan regu ============ */
  function regBaris(x, nama) { return '<button type="button" class="hr-i" data-lr="' + esc(x.id) + '"><span class="hr-x"><b>' + (nama === true ? esc(x.nama_pengawas) + ' · ' : '') + esc(x.jenis || 'Belum ada jenis pekerjaan') + '</b><em>' + esc([tglId(x.tanggal), x.lokasi].filter(Boolean).join(' · ')) + '</em><small>' + x.jumlah + ' dilaporkan, ' + x.hadir + ' hadir, ' + x.dijadwalkan + ' dijadwalkan</small></span>' + st(x.status) + '</button>'; }
  function pwLaporan() {
    $('#view').innerHTML = C.t2Page('Laporan Pekerjaan', 'Laporan regu Anda'); var tb = $('#tb'); tb.className = 'pw-pad';
    tb.innerHTML = '<button type="button" class="t2-btn pri" id="lrb">' + nv('lap') + 'Buat laporan regu</button><div id="lrt"></div><div id="lrl"><div class="empty">Memuat…</div></div>';
    $('#lrb').onclick = function () { regForm(null); };
    var t = C.qLoad().filter(function (x) { return x.fn === 'apiLapReguSimpan'; });
    $('#lrt').innerHTML = t.length ? '<div class="t2-sh">Belum terkirim<span>' + t.length + '</span></div>' + t.map(function (x) { return '<div class="t2-card t2-mini">⏳ ' + esc(x.payload.jenis || 'Laporan') + ', ' + esc(tglId(x.payload.tanggal)) + '</div>'; }).join('') : '';
    Promise.all([baca('apiLapReguList', { dari: new Date(Date.parse(S.tanggal) - 60 * 864e5).toISOString().substr(0, 10) }), baca('apiLapReguBanding', S.tanggal)]).then(function (r) {
      var b = r[1][0], el = $('#lrl'); if (!el) return;
      el.innerHTML = (b ? '<div class="t2-card"><h3>Hari ini</h3><div class="hr-3"><div><b>' + b.dijadwalkan + '</b>Dijadwalkan</div><div><b>' + b.hadir + '</b>Hadir</div><div><b>' + b.dilaporkan + '</b>Dilaporkan</div></div></div>' : '') + '<div class="t2-sh">60 hari terakhir<span>' + r[0].total + '</span></div>' + (r[0].rows.map(regBaris).join('') || '<div class="t2-card t2-mini">Belum ada laporan regu.</div>');
      $$('[data-lr]', el).forEach(function (x) { x.onclick = function () { regDetail(x.getAttribute('data-lr'), pwLaporan); }; });
    }).catch(function (e) { muatGagal($('#lrl'), e, pwLaporan); });
  }
  function regForm(r) {
    var baru = !r; r = r || { tanggal: C.dateIso(), jenis: '', uraian: '', lokasi: '', anggota: null, hasil: '', volume: '', satuan: '', capaian: '', kendala: '', foto_sebelum: '', foto_sesudah: '' };
    var F = { foto_sebelum: String(r.foto_sebelum || '').split(',').filter(String), foto_sesudah: String(r.foto_sesudah || '').split(',').filter(String) }, P = null;
    var m = openModal(baru ? 'Laporan pekerjaan regu' : 'Ubah laporan regu', '<form id="lf3" novalidate><label for="rt">Tanggal pelaksanaan</label><input type="date" id="rt" name="tanggal" value="' + esc(r.tanggal) + '" max="' + C.dateIso() + '">' +
      '<label for="rj">Jenis pekerjaan</label><input id="rj" name="jenis" list="rjl" maxlength="150" autocomplete="off" value="' + esc(r.jenis) + '"><datalist id="rjl">' + (S.opsi.jenis_pekerjaan || []).map(function (x) { return '<option value="' + esc(x) + '">'; }).join('') + '</datalist>' +
      '<label for="ru">Uraian pekerjaan</label><textarea id="ru" name="uraian" rows="3" maxlength="1500">' + esc(r.uraian) + '</textarea><label for="rl">Lokasi pekerjaan</label><input id="rl" name="lokasi" list="rll" maxlength="150" autocomplete="off" value="' + esc(r.lokasi) + '"><datalist id="rll">' + (S.cfg.lokasi || []).map(function (x) { return '<option value="' + esc(x.nama || x) + '">'; }).join('') + '</datalist>' +
      '<fieldset class="hr-fs"><legend>Tenaga kerja yang terlibat: <b id="rn">0</b> orang</legend><div id="ra"><small class="muted">Memuat anggota…</small></div></fieldset>' +
      '<label for="rh">Hasil pekerjaan</label><textarea id="rh" name="hasil" rows="2" maxlength="1500">' + esc(r.hasil) + '</textarea><div class="hr-2 hr-33"><div><label for="rv">Volume</label><input id="rv" name="volume" inputmode="decimal" value="' + esc(r.volume == null ? '' : r.volume) + '"></div><div><label for="rs">Satuan</label><select id="rs" name="satuan">' + optsHtml(C.listOpt(S.cfg.satuan), r.satuan, 'Pilih') + '</select></div><div><label for="rc">Capaian (%)</label><input id="rc" name="capaian" type="number" min="0" max="100" value="' + esc(r.capaian == null ? '' : r.capaian) + '"></div></div>' +
      '<label for="rk">Kendala di lapangan</label><textarea id="rk" name="kendala" rows="2" maxlength="1500" placeholder="Kosongkan bila tidak ada">' + esc(r.kendala) + '</textarea><div id="rf"></div><p class="hr-e" role="alert" id="re"></p><div class="row"><button type="button" class="btn" id="rd">' + (r.status === 'Perlu Perbaikan' ? 'Simpan dulu' : 'Simpan draft') + '</button><span class="spacer"></span><button class="btn btn-primary">Kirim laporan</button></div></form>');
    var el = m.el;
    function foto() {
      $('#rf', el).innerHTML = [['foto_sebelum', 'Foto sebelum'], ['foto_sesudah', 'Foto sesudah']].map(function (x) {
        return '<h3 class="hr-h">' + x[1] + ' (' + F[x[0]].length + ' dari 4)</h3><div class="photos">' + F[x[0]].map(function (f, i) { return '<div class="hr-ph"><img class="photo" ' + (/^data:/.test(f) ? 'src="' + f + '"' : 'data-fid="' + esc(f) + '"') + ' alt="' + x[1] + ' ' + (i + 1) + '"><button type="button" data-k="' + x[0] + '" data-i="' + i + '" aria-label="Hapus ' + x[1].toLowerCase() + ' ' + (i + 1) + '">✕</button></div>'; }).join('') + (F[x[0]].length < 4 ? '<label class="hr-add">' + nv('cam') + '<span>Tambah</span><input type="file" accept="image/*" data-add="' + x[0] + '" aria-label="Tambah ' + x[1].toLowerCase() + '"></label>' : '') + '</div>';
      }).join(''); C.lazyImgs($('#rf', el));
      $$('[data-k]', el).forEach(function (b) { b.onclick = function () { F[b.getAttribute('data-k')].splice(+b.getAttribute('data-i'), 1); foto(); }; });
      $$('[data-add]', el).forEach(function (b) { b.onchange = function () { var f = b.files && b.files[0], k = b.getAttribute('data-add'); if (!f) return; C.readImage(f, 1100).then(function (c) { F[k].push(C.stamp(c, [(k === 'foto_sebelum' ? 'Sebelum' : 'Sesudah') + ' · Regu ' + S.user.nama, C.stampTime()])); foto(); }).catch(onErr); }; });
    }
    foto();
    function hitung() { $('#rn', el).textContent = $$('#ra input:checked', el).length; }
    function anggota() {
      var hi = $('#rt', el).value === S.tanggal;
      $('#ra', el).innerHTML = P.length ? (hi ? '<button type="button" class="btn btn-sm" id="rx">Pilih yang hadir hari ini</button>' : '') + P.map(function (x) { var p = hi && x.presensi; return '<label class="hr-c"><input type="checkbox" value="' + esc(x.no_id) + '"' + (x.pilih ? ' checked' : '') + '> ' + esc(x.nama) + (hi ? ' <small>' + esc(p ? p.status : 'belum presensi') + '</small>' : '') + '</label>'; }).join('') : '<small class="muted">Regu Anda masih kosong. Isi dulu di menu Regu saya.</small>';
      $$('#ra input', el).forEach(function (c, i) { c.onchange = function () { P[i].pilih = c.checked; hitung(); }; });
      if ($('#rx', el)) $('#rx', el).onclick = function () { P.forEach(function (x) { x.pilih = !!(x.presensi && x.presensi.jenis === 'HADIR'); }); anggota(); };
      hitung();
    }
    K.denganSalinan('regu', null, function () { return baca('apiReguList'); }).then(function (d) {
      P = d.rows.slice(); var a = r.anggota;
      (r.petugas || []).forEach(function (x) { if (x.ikut && !P.some(function (y) { return y.no_id === x.no_id; })) P.push({ no_id: x.no_id, nama: x.nama }); });
      P.forEach(function (x) { x.pilih = a ? a.indexOf(x.no_id) >= 0 : !!(x.presensi && x.presensi.jenis === 'HADIR'); }); if ($('#ra', el)) anggota();
    }).catch(function (e) { muatGagal($('#ra', el), e, function () { m.close(); regForm(baru ? null : r); }); });
    $('#rt', el).onchange = function () { if (P) anggota(); };
    function simpan(kirim) {
      if (!P) return; var v = C.formVals(el), g = '';
      var p = { id: r.id || '', kirim: kirim, tanggal: v.tanggal, jenis: v.jenis.trim(), uraian: v.uraian.trim(), lokasi: v.lokasi.trim(), anggota: P.filter(function (x) { return x.pilih; }).map(function (x) { return x.no_id; }), hasil: v.hasil.trim(), volume: String(v.volume).trim(), satuan: v.satuan, capaian: String(v.capaian).trim(), kendala: v.kendala.trim(), foto_sebelum: F.foto_sebelum, foto_sesudah: F.foto_sesudah, tsKlien: C.srvDate().getTime() };
      if (!p.tanggal || p.tanggal > C.dateIso()) g = 'Isi tanggal pelaksanaan, tidak boleh setelah hari ini.';
      else if (p.volume && !p.satuan) g = 'Pilih satuan volume.';
      else if (kirim) g = !p.jenis ? 'Jenis pekerjaan wajib diisi.' : p.uraian.length < 10 ? 'Uraian pekerjaan minimal 10 karakter.' : !p.lokasi ? 'Lokasi pekerjaan wajib diisi.' : !p.anggota.length ? 'Pilih tenaga kerja yang terlibat.' : p.hasil.length < 5 ? 'Hasil pekerjaan wajib diisi.' : '';
      $('#re', el).textContent = g; if (g) return;
      busy(function () { return C.sendOrQueue('apiLapReguSimpan', p); }, kirim ? 'Mengirim laporan…' : 'Menyimpan…').then(function (x) { m.close(); if (x.done) toast(x.r.status === 'Terkirim' ? 'Laporan regu terkirim.' : 'Laporan tersimpan sebagai ' + x.r.status.toLowerCase() + '.', 'ok'); else toast(C.QMSG, 'tunda'); if (C.pwPg() === 'lap') pwLaporan(); }).catch(function (e) { if (e.simpan) onErr(e); else if ($('#re', el)) $('#re', el).textContent = e.message; });
    }
    $('#lf3', el).onsubmit = function (e) { e.preventDefault(); simpan(true); }; $('#rd', el).onclick = function () { simpan(false); };
  }
  function regDetail(id, selesai) {
    busy(function () { return baca('apiLapReguList', { id: id }); }).then(function (d) {
      var r = d.rows[0]; if (!r) throw new Error('Laporan tidak ditemukan atau bukan kewenangan Anda.');
      var pw = C.isPengawas(), ub = pw && (r.status === 'Draft' || r.status === 'Perlu Perbaikan'), pr = C.canVerif() && (r.status === 'Terkirim' || r.status === 'Diperiksa');
      var ikut = r.petugas.filter(function (x) { return x.ikut; }), tak = ikut.filter(function (x) { return !x.hadir; }), lupa = r.petugas.filter(function (x) { return x.hadir && !x.ikut; });
      var m = openModal('Laporan pekerjaan regu', '<div class="row mb">' + st(r.status) + '</div>' + (r.catatan && r.status === 'Perlu Perbaikan' ? '<div class="warnbox"><b>Yang perlu diperbaiki:</b> ' + esc(r.catatan) + '</div>' : '') + baris([['Tanggal', tglId(r.tanggal)], ['Pengawas', r.nama_pengawas], ['Jenis pekerjaan', r.jenis], ['Lokasi', r.lokasi], ['Uraian', r.uraian], ['Hasil', r.hasil], ['Volume', r.volume != null ? r.volume + ' ' + r.satuan : ''], ['Capaian', r.capaian != null ? r.capaian + '%' : ''], ['Kendala', r.kendala], ['Dikirim', wkt(r.dikirim)], ['Diperiksa', r.diperiksa ? wkt(r.diperiksa) + ' oleh ' + r.pemeriksa : ''], ['Catatan pemeriksa', r.status !== 'Perlu Perbaikan' ? r.catatan : '']]) +
        '<div class="hr-3"><div><b>' + r.dijadwalkan + '</b>Dijadwalkan</div><div><b>' + r.hadir + '</b>Hadir</div><div><b>' + r.jumlah + '</b>Dilaporkan</div></div>' + (tak.length ? '<div class="warnbox">Dilaporkan bekerja tetapi tidak tercatat hadir: ' + tak.map(function (x) { return esc(x.nama) + (x.status ? ' (' + esc(x.status) + ')' : ''); }).join(', ') + '</div>' : '') + (lupa.length ? '<p class="muted">Hadir tetapi tidak ada di laporan ini: ' + lupa.map(function (x) { return esc(x.nama); }).join(', ') + '</p>' : '') + '<p><small class="muted">Tenaga yang terlibat</small><br>' + (ikut.map(function (x) { return esc(x.nama); }).join(', ') || '-') + '</p>' +
        [['Foto sebelum', r.foto_sebelum], ['Foto sesudah', r.foto_sesudah]].map(function (x) { return x[1] ? '<h3 class="hr-h">' + x[0] + '</h3>' + C.fotoGrid(x[1], x[0]) : ''; }).join('') + riwayatHtml(r.riwayat) + '<div class="row mt">' + (ub ? '<button type="button" class="btn btn-primary" id="ru1">' + (r.status === 'Draft' ? 'Lanjutkan mengisi' : 'Perbaiki') + '</button>' + (r.status === 'Draft' ? '<button type="button" class="btn btn-dl" id="ru2">Hapus draft</button>' : '') : '') + (pr ? (r.status === 'Terkirim' ? '<button type="button" class="btn btn-primary" data-h="Diperiksa">Tandai diperiksa</button>' : '') + '<button type="button" class="btn" data-h="Perlu Perbaikan">Minta perbaikan</button>' : '') + '</div>', { wide: true });
      C.lazyImgs(m.el);
      if ($('#ru1', m.el)) $('#ru1', m.el).onclick = function () { m.close(); regForm(r); };
      if ($('#ru2', m.el)) $('#ru2', m.el).onclick = function () { C.ask('Hapus draft laporan ini?', 'Hapus', true).then(function (y) { if (y) return tulis('apiLapReguHapus', r.id).then(function () { m.close(); pwLaporan(); }); }).catch(onErr); };
      $$('[data-h]', m.el).forEach(function (b) { b.onclick = function () { var h = b.getAttribute('data-h'), pb = h === 'Perlu Perbaikan'; alasan(b.textContent, pb ? 'Yang perlu diperbaiki' : 'Catatan (opsional)', pb ? 'Kirim ke pengawas' : 'Simpan', pb ? 5 : 0).then(function (c) { if (c === null) return; return tulis('apiLapReguPeriksa', r.id, h, c).then(function () { m.close(); toast('Pemeriksaan laporan tersimpan.', 'ok'); if (selesai) selesai(); }); }).catch(onErr); }; });
    }).catch(onErr);
  }
  function semuaLap(f) { var A = []; return (function n(k) { var q = {}, x; for (x in f) q[x] = f[x]; q.kursor = k; return baca('apiLapReguList', q).then(function (r) { A = A.concat(r.rows); return r.kursor ? n(r.kursor) : { total: r.total, rows: A, hitung: r.hitung }; }); })(''); }
  function aLapRegu() {
    var f = AF.lr = AF.lr || { dari: awalBulan(), sampai: S.tanggal, q: '', pengawas: '', status: '', grup: 'tanggal', tgl: S.tanggal }, v = $('#view'), mode = 'lap', X = null;
    v.innerHTML = '<div class="row mb"><h2 style="margin:0">Laporan Regu</h2><span class="spacer"></span>' + C.seg2('lrm', mode, [['lap', 'Laporan'], ['banding', 'Perbandingan'], ['rekap', 'Rekap']]) + '<button type="button" class="btn btn-sm" id="lrx">' + ic('download') + ' XLSX</button><button type="button" class="btn btn-sm" id="lrp">' + ic('printer') + ' Cetak</button></div><div id="lrh"></div>';
    var PWL = [['', 'Semua']];
    function kepala() {
      $('#lrh').innerHTML = '<div id="lrt"></div><div class="filters">' + (mode === 'banding' ? inp('tgl', 'Tanggal', f.tgl) : inp('dari', 'Dari', f.dari) + inp('sampai', 'Sampai', f.sampai) + sel('pengawas', 'Pengawas', f.pengawas, PWL) + (mode === 'lap' ? inp('q', 'Cari', f.q, 'search') : sel('grup', 'Kelompokkan menurut', f.grup, [['tanggal', 'Tanggal'], ['regu', 'Regu / pengawas'], ['lokasi', 'Lokasi'], ['jenis', 'Jenis pekerjaan']]))) + '</div><div id="res"></div>';
      ikatFilter(v, load); load();
    }
    function load() {
      fil(f); X = null; $('#res').innerHTML = '<div class="empty">Memuat…</div>'; ({ lap: daftar, banding: banding, rekap: rekap })[mode]().catch(function (e) { muatGagal($('#res'), e, load); });
    }
    function daftar() {
      return semuaLap({ dari: f.dari, sampai: f.sampai, q: f.q, pengawas: f.pengawas, status: f.status }).then(function (r) {
        $('#lrt').innerHTML = tabSt('lrs', r.hitung, [['', 'Semua'], ['Terkirim', 'Terkirim'], ['Perlu Perbaikan', 'Perlu Perbaikan'], ['Diperiksa', 'Diperiksa']], f.status); $$('#lrs button').forEach(function (b) { b.onclick = function () { f.status = b.getAttribute('data-v'); load(); }; });
        X = { judul: 'Laporan Pekerjaan Regu', sub: tglId(f.dari) + ' s.d. ' + tglId(f.sampai), hd: ['Tanggal', 'Pengawas', 'Jenis', 'Lokasi', 'Uraian', 'Hasil', 'Volume', 'Satuan', 'Capaian (%)', 'Kendala', 'Dijadwalkan', 'Hadir', 'Dilaporkan', 'Tidak tercatat hadir', 'Status', 'Catatan'], rows: r.rows.map(function (x) { return [x.tanggal, x.nama_pengawas, x.jenis, x.lokasi, x.uraian, x.hasil, x.volume == null ? '' : x.volume, x.satuan, x.capaian == null ? '' : x.capaian, x.kendala, x.dijadwalkan, x.hadir, x.jumlah, x.tak_hadir, x.status, x.catatan]; }) };
        $('#res').innerHTML = '<small class="muted">' + r.total + ' laporan</small><div id="resh"></div>';
        var ikat = function () { $$('#res [data-lr]').forEach(function (b) { b.onclick = function () { regDetail(b.getAttribute('data-lr'), load); }; }); };
        if (sempit()) { $('#resh').innerHTML = r.rows.map(function (x) { return regBaris(x, true); }).join('') || '<div class="empty">Tidak ada laporan regu pada filter ini.</div>'; ikat(); return; }
        C.ptbl('#resh', 'lapregu', ['Tanggal', 'Pengawas', 'Pekerjaan', 'Jadwal / hadir / lapor', 'Status', ''], r.rows.map(function (x) { return '<tr><td>' + esc(tglId(x.tanggal)) + '</td><td><b>' + esc(x.nama_pengawas) + '</b></td><td>' + esc(x.jenis) + '<br><small class="muted">' + esc(x.lokasi) + '</small></td><td>' + x.dijadwalkan + ' / ' + x.hadir + ' / ' + x.jumlah + (x.tak_hadir ? ' ' + chip(x.tak_hadir + ' tidak hadir', 'bad') : '') + '</td><td>' + st(x.status) + '</td><td><button type="button" class="btn btn-sm" data-lr="' + esc(x.id) + '">' + (C.canVerif() && x.status === 'Terkirim' ? 'Periksa' : 'Lihat') + '</button></td></tr>'; }), 'Tidak ada laporan regu pada filter ini.', ikat);
      });
    }
    function banding() {
      return baca('apiLapReguBanding', f.tgl).then(function (L) {
        var hd = ['Pengawas', 'Anggota', 'Dijadwalkan', 'Hadir', 'Dilaporkan', 'Laporan', 'Keterangan'];
        function ket(x) { return !x.laporan ? (x.hadir ? 'Belum ada laporan' : 'Tidak ada yang hadir') : x.dilaporkan > x.hadir ? 'Dilaporkan lebih banyak dari yang hadir' : x.dilaporkan < x.hadir ? (x.hadir - x.dilaporkan) + ' hadir belum dilaporkan' : 'Sesuai'; }
        X = { judul: 'Perbandingan Jadwal, Kehadiran, dan Laporan Regu', sub: tglId(f.tgl), hd: hd, rows: L.map(function (x) { return [x.nama, x.regu, x.dijadwalkan, x.hadir, x.dilaporkan, x.laporan, ket(x)]; }) };
        $('#res').innerHTML = '<div id="resh"></div>'; C.ptbl('#resh', 'banding', hd, L.map(function (x) { var k = ket(x); return '<tr><td><b>' + esc(x.nama) + '</b></td><td>' + [x.regu, x.dijadwalkan, x.hadir, x.dilaporkan, x.laporan].join('</td><td>') + '</td><td>' + chip(k, k === 'Sesuai' ? 'ok' : x.hadir ? 'warn' : '') + '</td></tr>'; }), 'Belum ada pengawas yang memiliki regu.');
      });
    }
    function rekap() {
      return semuaLap({ dari: f.dari, sampai: f.sampai, pengawas: f.pengawas }).then(function (r) {
        var k = { tanggal: 'tanggal', regu: 'nama_pengawas', lokasi: 'lokasi', jenis: 'jenis' }[f.grup], G = {}, nm = { tanggal: 'Tanggal', regu: 'Regu / pengawas', lokasi: 'Lokasi', jenis: 'Jenis pekerjaan' }[f.grup];
        r.rows.forEach(function (x) { var g = G[x[k]] = G[x[k]] || { n: 0, d: 0, h: 0, l: 0, c: 0, nc: 0, v: {}, s: 0, u: {} }; g.n++; g.l += x.jumlah; var ky = x.tanggal + x.pengawas; if (!g.u[ky]) { g.u[ky] = 1; g.d += x.dijadwalkan; g.h += x.hadir; } if (x.capaian != null) { g.c += x.capaian; g.nc++; } if (x.volume != null) g.v[x.satuan] = (g.v[x.satuan] || 0) + +x.volume; if (x.status === 'Diperiksa') g.s++; });
        var hd = [nm, 'Laporan', 'Dijadwalkan', 'Hadir', 'Dilaporkan', 'Volume', 'Rata-rata capaian', 'Diperiksa'], R = Object.keys(G).sort().map(function (n) { var g = G[n]; return [k === 'tanggal' ? tglId(n) : n || '-', g.n, g.d, g.h, g.l, Object.keys(g.v).map(function (s) { return (Math.round(g.v[s] * 100) / 100).toLocaleString('id-ID') + ' ' + s; }).join(', '), g.nc ? Math.round(g.c / g.nc) + '%' : '', g.s + ' dari ' + g.n]; });
        X = { judul: 'Rekap Laporan Regu per ' + nm, sub: tglId(f.dari) + ' s.d. ' + tglId(f.sampai), hd: hd, rows: R };
        $('#res').innerHTML = '<small class="muted">' + r.rows.length + ' laporan. Dijadwalkan dan hadir dihitung satu kali per regu per hari.</small><div id="resh"></div>'; C.ptbl('#resh', 'rekapregu', hd, R.map(function (x) { return '<tr>' + x.map(function (c) { return '<td>' + esc(c) + '</td>'; }).join('') + '</tr>'; }), 'Tidak ada laporan regu pada periode ini.');
      });
    }
    C.segOn('lrm', function (x) { mode = x; kepala(); });
    $('#lrx').onclick = function () { if (!X) return; K.catatEkspor(X.judul, 'EKSPOR', X.rows.length, X.sub); C.downloadXlsx('laporan_regu_' + mode + '.xlsx', 'Laporan regu', X.hd, X.rows); };
    $('#lrp').onclick = function () { if (!X) return; K.catatEkspor(X.judul, 'CETAK', X.rows.length, X.sub); var i = mode === 'lap' ? [0, 1, 2, 3, 5, 10, 11, 12, 14] : X.hd.map(function (_, n) { return n; }); C.printDoc(X.judul, X.sub, ['No'].concat(i.map(function (n) { return X.hd[n]; })), X.rows.map(function (r, n) { return [n + 1].concat(i.map(function (c) { return mode === 'lap' && c === 0 ? tglId(r[c]) : r[c]; })); }), {}, false); };
    baca('apiLapReguBanding', S.tanggal).then(function (L) { PWL = PWL.concat(L.map(function (x) { return [x.pengawas, x.nama]; })); }).catch(function () {}).then(kepala);
  }

  /* ============ pengaturan (dalam tab Pejabat, kontak & log) ============ */
  function setelanHtml(s) {
    if (s.bantuan_wa === undefined) return '';
    function yt(k, a, b) { return '<select name="' + k + '" id="hs_' + k + '"><option value="YA"' + (s[k] !== 'TIDAK' ? ' selected' : '') + '>' + a + '</option><option value="TIDAK"' + (s[k] === 'TIDAK' ? ' selected' : '') + '>' + b + '</option></select>'; }
    return '<div class="scard"><h3>Kontak Lupa PIN</h3><p class="sub">Tampil di halaman masuk dan dapat dilihat siapa saja.</p>' + [['bantuan_nama', 'Nama petugas atau bagian'], ['bantuan_wa', 'Nomor WhatsApp / telepon'], ['bantuan_ket', 'Jam layanan']].map(function (x) { return '<label for="hs_' + x[0] + '">' + x[1] + '</label><input id="hs_' + x[0] + '" name="' + x[0] + '" maxlength="120" value="' + esc(s[x[0]]) + '">'; }).join('') + '</div>' +
      '<div class="scard"><h3>Pengajuan dan foto presensi</h3><label for="hs_izin_pengawas_setuju">Persetujuan izin, sakit, cuti</label>' + yt('izin_pengawas_setuju', 'Pengawas regu dan administrator', 'Administrator saja') + '<label for="hs_foto_acak_persen">Foto tambahan sesuai instruksi acak</label><select name="foto_acak_persen" id="hs_foto_acak_persen">' + ['0', '10', '30', '50', '100'].concat(['0', '10', '30', '50', '100'].indexOf(s.foto_acak_persen) < 0 ? [s.foto_acak_persen] : []).map(function (x) { return '<option value="' + esc(x) + '"' + (x === s.foto_acak_persen ? ' selected' : '') + '>' + (x === '0' ? 'Tidak pernah' : x === '100' ? 'Setiap presensi' : 'Sekitar ' + esc(x) + '% presensi') + '</option>'; }).join('') + '</select><label for="hs_foto_kamera_bawaan">Bila kamera langsung tidak tersedia</label>' + yt('foto_kamera_bawaan', 'Boleh kamera bawaan, diberi tanda', 'Presensi mandiri tidak bisa') + '</div>';
  }

  return { regDetail: regDetail, aLapRegu: aLapRegu, pwLaporan: pwLaporan, setelanHtml: setelanHtml };
};
