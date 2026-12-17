/* e-Outsourcing: halaman masuk dan kontak bantuan. Dipakai oleh harian.js: EOM(C, baris). */
window.EOM = function (C, baris) {
  'use strict';
  var $ = C.$, $$ = C.$$, esc = C.esc, S = C.S, busy = C.busy, openModal = C.openModal, onErr = C.onErr;
  function login(msg) {
    var role = 'tenaga', app = $('#app'); app.className = '';
    app.innerHTML = '<main class="login"><div class="login-card"><div class="logo">' + C.LOGO + '</div><h1>' + esc(C.appName()) + '</h1><p class="muted" style="margin:6px 0 0;font-size:13px">Presensi dan laporan harian tenaga outsourcing</p>' +
      '<div class="seg" role="group" aria-label="Masuk sebagai"><button data-r="tenaga" class="on" type="button" aria-pressed="true">Tenaga</button><button data-r="admin" type="button" aria-pressed="false">Admin</button></div><div id="lmsg" role="status">' + (msg ? '<div class="warnbox">' + esc(msg) + '</div>' : '') + '</div>' +
      '<form id="lf" autocomplete="on" novalidate><label id="l1" for="lid">NIK</label><input id="lid" name="username" autocomplete="username" autocapitalize="off" inputmode="numeric" maxlength="16" required aria-describedby="e1"><p class="hr-e" id="e1"></p><label id="l2" for="lpw">PIN</label><input id="lpw" name="password" type="password" autocomplete="current-password" inputmode="numeric" required aria-describedby="e2"><p class="hr-e" id="e2"></p><p class="hr-e" id="e0" role="alert"></p>' +
      '<button class="btn btn-primary btn-block mt" type="submit">Masuk</button></form><button type="button" class="hr-lp" id="lpn">Lupa PIN? Hubungi Admin</button><div class="infobox"><i aria-hidden="true">i</i><span>Presensi memerlukan izin kamera dan lokasi (GPS) pada perangkat Anda.</span></div></div></main>';
    C.pwEye($('#lf')); var id = $('#lid'), pw = $('#lpw'), adm = function () { return role === 'admin'; };
    function mata() { var e = $('.eye', $('#lf')); if (e) e.setAttribute('aria-label', (pw.type === 'password' ? 'Tampilkan ' : 'Sembunyikan ') + (adm() ? 'password' : 'PIN')); } mata(); if ($('.eye')) $('.eye').addEventListener('click', mata);
    function salah(a, b, c) { [[id, '#e1', a], [pw, '#e2', b]].forEach(function (x) { $(x[1]).textContent = x[2] || ''; if (x[2]) x[0].setAttribute('aria-invalid', 'true'); else x[0].removeAttribute('aria-invalid'); }); $('#e0').textContent = c || ''; var g = a ? id : b ? pw : null; if (g) g.focus(); return !!(a || b || c); }
    id.oninput = pw.oninput = function () { salah(); };
    $$('.seg button', app).forEach(function (b) {
      b.onclick = function () {
        role = b.getAttribute('data-r'); $$('.seg button', app).forEach(function (x) { x.classList.toggle('on', x === b); x.setAttribute('aria-pressed', x === b); });
        $('#l1').textContent = adm() ? 'Username' : 'NIK'; $('#l2').textContent = adm() ? 'Password' : 'PIN'; id.setAttribute('inputmode', adm() ? 'text' : 'numeric'); pw.setAttribute('inputmode', adm() ? 'text' : 'numeric');
        if (adm()) id.removeAttribute('maxlength'); else id.setAttribute('maxlength', '16'); $('#lpn').textContent = adm() ? 'Lupa password? Hubungi Admin' : 'Lupa PIN? Hubungi Admin'; salah(); mata();
      };
    });
    $('#lf').onsubmit = function (e) {
      e.preventDefault(); var v = id.value.trim(), n = adm() ? 'Username' : 'NIK';
      if (salah(!v ? n + ' wajib diisi.' : !adm() && !/^\d{16}$/.test(v) ? 'NIK harus 16 digit angka. Anda mengisi ' + v.length + ' karakter.' : '', !pw.value ? (adm() ? 'Password' : 'PIN') + ' wajib diisi.' : '')) return;
      busy(function () { return C.call('apiLogin', role, v, pw.value); }, 'Masuk…').then(function (r) { S.token = r.token; C.store('eo2_token', r.token); return C.boot(r.boot); })
        .catch(function (x) { if (!$('#e0')) { onErr(x); return; } salah('', '', x.net ? 'Tidak dapat terhubung ke server. Periksa koneksi internet, lalu coba lagi.' : /salah/.test(x.message) ? x.message + ' Periksa kembali, atau hubungi admin bila lupa.' : x.message); if (!x.net && /salah/.test(x.message)) { id.setAttribute('aria-invalid', 'true'); pw.setAttribute('aria-invalid', 'true'); pw.focus(); pw.select(); } });
    };
    $('#lpn').onclick = bantuan;
  }
  function bantuan() {
    var lama = {}; try { lama = JSON.parse(C.store('eo_bantuan') || '{}'); } catch (e) { /* abaikan */ }
    busy(function () { return window.EO_BANTUAN(); }, 'Memuat kontak…').then(function (r) { C.store('eo_bantuan', JSON.stringify(r)); return r; }, function () { return lama; }).then(function (r) {
      r = r || {}; var no = String(r.wa || '').replace(/\D/g, '').replace(/^0/, '62');
      openModal('Lupa PIN atau password', (no || r.nama || r.ket ? baris([['Hubungi', r.nama], ['Nomor', r.wa], ['Keterangan', r.ket]]) + (no ? '<div class="row mt"><a class="btn btn-primary" target="_blank" rel="noopener" href="https://wa.me/' + no + '">Chat WhatsApp</a><a class="btn" href="tel:+' + no + '">Telepon</a></div>' : '') : '<p>Nomor kontak admin belum diisi. Hubungi pengawas lapangan Anda atau datang ke kantor Dinas Lingkungan Hidup.</p>') + '<p class="muted mt">Siapkan KTP. Admin memastikan identitas Anda lebih dulu, lalu memberikan PIN baru. Jangan pernah memberikan PIN lama Anda kepada siapa pun.</p>');
    });
  }
  return login;
};
