-- ============================================================
-- 08_pergantian_berhenti.sql
-- e-Outsourcing DLH Kab. Bengkalis
--   Pergantian dan pemberhentian tenaga outsourcing dengan otorisasi Kepala Dinas.
--   - Peran baru KEPALA (hanya melihat + memutuskan pengajuan; tidak dapat mengubah data lain)
--   - Tabel pergantian (pengajuan) + fungsi ajukan / batal / putus (setuju-tolak) / daftar
--   - Setujui = tenaga lama menjadi Nonaktif; (pergantian) tenaga pengganti menjadi Aktif dan
--     mewarisi kategori, bidang, tempat tugas, dan lokasi kerja tenaga lama.
--   - Persetujuan Kepala Dinas wajib konfirmasi password akun (diperiksa di server).
-- Aman dijalankan ulang. Tidak mengubah data tenaga/presensi/laporan yang ada.
-- ============================================================

-- ---------- 1. tabel pengajuan ----------
create table if not exists public.pergantian (
  seq            bigint generated always as identity,
  id             text primary key,
  jenis          text not null check (jenis in ('GANTI', 'BERHENTI')),
  no_id          text not null,                    -- tenaga yang berhenti / digantikan
  nama           text not null default '',
  kategori       text not null default '',
  bidang         text not null default '',
  tempat_tugas   text not null default '',
  lokasi_kerja   text not null default '',
  no_id_baru     text not null default '',         -- tenaga pengganti (jenis GANTI)
  nama_baru      text not null default '',
  tgl_efektif    date not null,
  alasan         text not null default '',
  status         text not null default 'Menunggu' check (status in ('Menunggu', 'Disetujui', 'Ditolak', 'Dibatalkan')),
  diajukan_oleh  text not null default '',
  waktu_ajuan    text not null default '',
  diputus_oleh   text not null default '',
  waktu_putus    text not null default '',
  catatan_kepala text not null default ''
);
alter table public.pergantian enable row level security;   -- akses hanya lewat fungsi api (SECURITY DEFINER)
create index if not exists pergantian_status_idx on public.pergantian (status, seq desc);

-- ---------- 2. peran KEPALA ----------
create or replace function public.eo_peran(v text) returns text
 language sql immutable
as $$ select case when upper(coalesce(v, '')) in ('SUPER', 'VERIFIKATOR', 'VIEWER', 'KEPALA') then upper(v) else 'SUPER' end $$;

create or replace function public.eo_adm(lvl text) returns jsonb
 language plpgsql stable
as $$
declare u jsonb := public.eo_auth('admin');
begin
  if (lvl = 'super'  and u->>'peran' <> 'SUPER')
  or (lvl = 'verif'  and u->>'peran' in ('VIEWER', 'KEPALA'))
  or (lvl = 'kepala' and u->>'peran' <> 'KEPALA') then
    perform public.eo_fail('Peran Anda (' || (u->>'peran') || ') tidak berwenang untuk tindakan ini.', 'FORBIDDEN');
  end if;
  return u;
end $$;

CREATE OR REPLACE FUNCTION public.eo_x_admin_simpan(p_actor uuid, a jsonb, p_ada_password boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
declare u jsonb := public.eo_x_actor(p_actor); un text := trim(coalesce(a->>'username', '')); nm text := trim(coalesce(a->>'nama', ''));
  pin text := case when a ? 'peran' and a->>'peran' is not null then upper(a->>'peran') else '' end;
  ex public.admin_akun; st text := case when a->>'status' = 'Nonaktif' then 'Nonaktif' else 'Aktif' end; pb text; sisa int;
begin
  if un !~ '^[A-Za-z0-9._\-]{3,30}$' then perform public.eo_fail('Username 3-30 karakter (huruf, angka, titik, strip, garis bawah).'); end if;
  if nm = '' then perform public.eo_fail('Nama wajib diisi.'); end if;
  if pin <> '' and pin not in ('SUPER', 'VERIFIKATOR', 'VIEWER', 'KEPALA') then perform public.eo_fail('Peran tidak dikenal.'); end if;
  perform pg_advisory_xact_lock(hashtext('eo_admin'));
  select * into ex from public.admin_akun where lower(username) = lower(un);
  pb := coalesce(nullif(pin, ''), case when found then public.eo_peran(ex.peran) else 'VIEWER' end);
  select count(*) into sisa from public.admin_akun r
   where (not found or r.username <> ex.username) and r.status <> 'Nonaktif' and public.eo_peran(r.peran) = 'SUPER';
  if st <> 'Nonaktif' and pb = 'SUPER' then sisa := sisa + 1; end if;
  if sisa < 1 then perform public.eo_fail('Minimal harus ada satu admin aktif dengan peran SUPER.'); end if;
  if pb = 'KEPALA' and st <> 'Nonaktif' and exists (select 1 from public.admin_akun r
        where r.status <> 'Nonaktif' and public.eo_peran(r.peran) = 'KEPALA' and (ex.username is null or r.username <> ex.username)) then
    perform public.eo_fail('Hanya boleh ada satu akun KEPALA yang aktif. Nonaktifkan akun KEPALA yang lama lebih dulu.');
  end if;
  if ex.username is not null then
    update public.admin_akun set nama = nm, status = st, peran = pb, ganti_pass = case when p_ada_password then 'YA' else ganti_pass end
     where username = ex.username;
  else
    if not p_ada_password then perform public.eo_fail('Password minimal 8 karakter.'); end if;
    insert into public.admin_akun (username, nama, status, ganti_pass, peran) values (lower(un), nm, st, 'YA', pb);
  end if;
  perform public.eo_audit(u, case when ex.username is not null then 'ADMIN_UBAH' else 'ADMIN_TAMBAH' end, un,
                          'peran ' || pb || ', status ' || st || case when p_ada_password then ', password diatur ulang' else '' end);
  return jsonb_build_object('username', coalesce(ex.username, lower(un)), 'auth_id', ex.auth_id, 'baru', ex.username is null);
end $function$;

-- ---------- 3. fungsi pengajuan ----------
create or replace function public.eo_pj_json(r public.pergantian) returns jsonb
 language sql immutable
as $$
  select jsonb_build_object('id', r.id, 'jenis', r.jenis, 'no_id', r.no_id, 'nama', r.nama, 'kategori', r.kategori, 'bidang', r.bidang,
    'tempat_tugas', r.tempat_tugas, 'lokasi_kerja', r.lokasi_kerja, 'no_id_baru', r.no_id_baru, 'nama_baru', r.nama_baru,
    'tgl_efektif', to_char(r.tgl_efektif, 'YYYY-MM-DD'), 'alasan', r.alasan, 'status', r.status, 'diajukan_oleh', r.diajukan_oleh,
    'waktu_ajuan', r.waktu_ajuan, 'diputus_oleh', r.diputus_oleh, 'waktu_putus', r.waktu_putus, 'catatan_kepala', r.catatan_kepala)
$$;

create or replace function public.eo_ganti_list() returns jsonb
 language plpgsql stable
as $$
begin
  perform public.eo_adm(null);
  return (select coalesce(jsonb_agg(public.eo_pj_json(r) order by (r.status = 'Menunggu') desc, r.seq desc), '[]'::jsonb) from public.pergantian r);
end $$;

create or replace function public.eo_ganti_ajukan(p jsonb) returns jsonb
 language plpgsql
as $$
declare u jsonb := public.eo_adm('super'); jn text := upper(coalesce(p->>'jenis', '')); lama public.tenaga; baru public.tenaga;
  tgl date; alasan text := trim(coalesce(p->>'alasan', '')); nid text; n int; r public.pergantian;
  tz text := public.eo_tz();
begin
  if jn not in ('GANTI', 'BERHENTI') then perform public.eo_fail('Jenis pengajuan tidak valid.'); end if;
  select * into lama from public.tenaga where no_id = trim(coalesce(p->>'no_id', ''));
  if not found then perform public.eo_fail('Tenaga tidak ditemukan.'); end if;
  if lama.status = 'Nonaktif' then perform public.eo_fail('Tenaga ini sudah berstatus Nonaktif.'); end if;
  begin tgl := (p->>'tgl_efektif')::date; exception when others then tgl := null; end;
  if tgl is null then perform public.eo_fail('Tanggal berlaku wajib diisi.'); end if;
  if length(alasan) < 5 then perform public.eo_fail('Alasan wajib diisi (min. 5 karakter).'); end if;
  if length(alasan) > 500 then perform public.eo_fail('Alasan maksimal 500 karakter.'); end if;
  perform pg_advisory_xact_lock(hashtext('eo_pergantian'));
  if exists (select 1 from public.pergantian x where x.status = 'Menunggu' and (x.no_id = lama.no_id or x.no_id_baru = lama.no_id)) then
    perform public.eo_fail('Masih ada pengajuan yang menunggu persetujuan untuk tenaga ini.');
  end if;
  if jn = 'GANTI' then
    select * into baru from public.tenaga where no_id = trim(coalesce(p->>'no_id_baru', ''));
    if not found then perform public.eo_fail('Tenaga pengganti belum dipilih / tidak ditemukan.'); end if;
    if baru.no_id = lama.no_id then perform public.eo_fail('Tenaga pengganti tidak boleh sama dengan tenaga yang digantikan.'); end if;
    if baru.status <> 'Nonaktif' then perform public.eo_fail('Tenaga pengganti harus berstatus Nonaktif (belum bertugas). Daftarkan lebih dulu di Data Tenaga dengan status Nonaktif.'); end if;
    if exists (select 1 from public.pergantian x where x.status = 'Menunggu' and (x.no_id_baru = baru.no_id or x.no_id = baru.no_id)) then
      perform public.eo_fail('Tenaga pengganti sudah dipakai pada pengajuan lain yang menunggu.');
    end if;
  end if;
  select count(*) + 1 into n from public.pergantian where left(id, 11) = 'GP-' || to_char(now() at time zone tz, 'YYYYMMDD');
  nid := 'GP-' || to_char(now() at time zone tz, 'YYYYMMDD') || '-' || lpad(n::text, 3, '0');
  insert into public.pergantian (id, jenis, no_id, nama, kategori, bidang, tempat_tugas, lokasi_kerja, no_id_baru, nama_baru,
                                 tgl_efektif, alasan, diajukan_oleh, waktu_ajuan)
  values (nid, jn, lama.no_id, lama.nama, lama.kategori, lama.bidang, lama.tempat_tugas, lama.lokasi_kerja,
          case when jn = 'GANTI' then baru.no_id else '' end, case when jn = 'GANTI' then baru.nama else '' end,
          tgl, alasan, u->>'id', to_char(now() at time zone tz, 'YYYY-MM-DD HH24:MI:SS'))
  returning * into r;
  perform public.eo_audit(u, 'GANTI_AJUKAN', nid, jn || ' ' || lama.no_id || ' ' || lama.nama
                          || case when jn = 'GANTI' then ' -> ' || baru.no_id || ' ' || baru.nama else '' end);
  return public.eo_pj_json(r);
end $$;

create or replace function public.eo_ganti_batal(p_id text) returns jsonb
 language plpgsql
as $$
declare u jsonb := public.eo_adm('super'); r public.pergantian;
begin
  select * into r from public.pergantian where id = p_id for update;
  if not found then perform public.eo_fail('Pengajuan tidak ditemukan.'); end if;
  if r.status <> 'Menunggu' then perform public.eo_fail('Hanya pengajuan yang menunggu yang dapat dibatalkan.'); end if;
  update public.pergantian set status = 'Dibatalkan', diputus_oleh = u->>'id',
         waktu_putus = to_char(now() at time zone public.eo_tz(), 'YYYY-MM-DD HH24:MI:SS') where id = r.id returning * into r;
  perform public.eo_audit(u, 'GANTI_BATAL', r.id, r.nama);
  return public.eo_pj_json(r);
end $$;

-- keputusan Kepala Dinas: p_putusan = 'SETUJU' | 'TOLAK'; password akun KEPALA diperiksa di server
create or replace function public.eo_ganti_putus(p_id text, p_putusan text, p_catatan text, p_pw text) returns jsonb
 language plpgsql
as $$
declare u jsonb := public.eo_adm('kepala'); r public.pergantian; lama public.tenaga; baru public.tenaga;
  ok boolean; cat text := trim(coalesce(p_catatan, '')); wkt text := to_char(now() at time zone public.eo_tz(), 'YYYY-MM-DD HH24:MI:SS');
begin
  if p_putusan not in ('SETUJU', 'TOLAK') then perform public.eo_fail('Keputusan tidak valid.'); end if;
  select exists (select 1 from auth.users x where x.id = auth.uid() and x.encrypted_password = crypt(coalesce(p_pw, ''), x.encrypted_password)) into ok;
  if not ok then perform public.eo_fail('Password salah. Keputusan tidak disimpan.'); end if;
  if p_putusan = 'TOLAK' and length(cat) < 5 then perform public.eo_fail('Alasan penolakan wajib diisi (min. 5 karakter).'); end if;
  if length(cat) > 500 then perform public.eo_fail('Catatan maksimal 500 karakter.'); end if;
  select * into r from public.pergantian where id = p_id for update;
  if not found then perform public.eo_fail('Pengajuan tidak ditemukan.'); end if;
  if r.status <> 'Menunggu' then perform public.eo_fail('Pengajuan ini sudah diputuskan (' || r.status || ').'); end if;

  if p_putusan = 'SETUJU' then
    select * into lama from public.tenaga where no_id = r.no_id for update;
    if not found or lama.status = 'Nonaktif' then perform public.eo_fail('Tenaga yang berhenti sudah tidak aktif / tidak ditemukan. Tolak atau minta admin membatalkan pengajuan ini.'); end if;
    if r.jenis = 'GANTI' then
      select * into baru from public.tenaga where no_id = r.no_id_baru for update;
      if not found or baru.status <> 'Nonaktif' then perform public.eo_fail('Tenaga pengganti sudah tidak berstatus Nonaktif / tidak ditemukan. Tolak atau minta admin membatalkan pengajuan ini.'); end if;
      update public.tenaga set status = 'Aktif', kategori = lama.kategori, bidang = lama.bidang,
             tempat_tugas = lama.tempat_tugas, lokasi_kerja = lama.lokasi_kerja where no_id = baru.no_id;
    end if;
    update public.tenaga set status = 'Nonaktif' where no_id = lama.no_id;
  end if;

  update public.pergantian set status = case p_putusan when 'SETUJU' then 'Disetujui' else 'Ditolak' end,
         diputus_oleh = u->>'id', waktu_putus = wkt, catatan_kepala = cat where id = r.id returning * into r;
  perform public.eo_audit(u, case p_putusan when 'SETUJU' then 'GANTI_SETUJU' else 'GANTI_TOLAK' end, r.id,
                          r.jenis || ' ' || r.no_id || ' ' || r.nama || case when r.no_id_baru <> '' then ' -> ' || r.no_id_baru else '' end
                          || case when cat <> '' then ' | ' || cat else '' end);
  return public.eo_pj_json(r);
end $$;

-- ---------- 4. pintu masuk api ----------
CREATE OR REPLACE FUNCTION public.api(fn text, args jsonb DEFAULT '[]'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare r jsonb;
begin
  args := case when jsonb_typeof(coalesce(args, '[]'::jsonb)) = 'array' then coalesce(args, '[]'::jsonb) else '[]'::jsonb end;
  case fn
    when 'apiBootstrap'        then r := public.eo_bootstrap_for(public.eo_auth(null, true));
    when 'apiPresensi'         then r := public.eo_presensi(args->0);
    when 'apiLaporanSimpan'    then r := public.eo_laporan_simpan(args->0);
    when 'apiRiwayat'          then r := public.eo_riwayat(args->>0);
    when 'apiGantiPin'         then r := public.eo_ganti_pin(args->>0, args->>1);
    when 'apiAdminDashboard'   then perform public.eo_adm(null); r := public.eo_dash();
    when 'apiTenagaList'       then r := public.eo_tenaga_list();
    when 'apiPresensiList'     then r := public.eo_presensi_list(args->0);
    when 'apiPresensiVerif'    then r := public.eo_presensi_verif(args->0, args->>1, args->>2);
    when 'apiPresensiKoreksi'  then r := public.eo_presensi_koreksi(args->0);
    when 'apiLaporanList'      then r := public.eo_laporan_list(args->0);
    when 'apiLaporanVerif'     then r := public.eo_laporan_verif(args->0, args->>1, args->>2);
    when 'apiRekap'            then r := public.eo_rekap(args->>0, args->>1, args->>2, args->>3);
    when 'apiRekapVolume'      then r := public.eo_rekap_volume(args->>0, args->>1, args->>2, args->>3);
    when 'apiPengaturanGet'    then r := public.eo_pengaturan_get();
    when 'apiPengaturanSimpan' then r := public.eo_pengaturan_simpan(args->0);
    when 'apiLokasiSimpan'     then r := public.eo_lokasi_simpan(args->0);
    when 'apiJadwalSimpan'     then r := public.eo_jadwal_simpan(args->0);
    when 'apiGantiPassword'    then r := public.eo_ganti_password(args->>0, args->>1);
    when 'apiPeriodeKunci'     then perform public.eo_adm('super'); r := '[]'::jsonb;
    when 'apiAuditList'        then r := public.eo_audit_list(args->0);
    when 'apiAuditKosongkan'   then r := public.eo_audit_kosongkan();
    when 'apiRingkasan'        then r := public.eo_ringkasan(args->>0);
    when 'apiAkunCek'          then r := to_jsonb(public.eo_adm('super') is not null);
    when 'apiTenagaLokasi'      then r := public.eo_tenaga_lokasi(args->>0, args->>1);
    when 'apiPresensiHapus'     then r := public.eo_presensi_hapus(args->>0, args->>1);
    when 'apiLaporanAdminSimpan' then r := public.eo_laporan_admin_simpan(args->0);
    when 'apiLaporanHapus'      then r := public.eo_laporan_hapus(args->>0, args->>1);
    when 'apiGantiList'         then r := public.eo_ganti_list();
    when 'apiGantiAjukan'       then r := public.eo_ganti_ajukan(args->0);
    when 'apiGantiBatal'        then r := public.eo_ganti_batal(args->>0);
    when 'apiGantiPutus'        then r := public.eo_ganti_putus(args->>0, args->>1, args->>2, args->>3);
    else return jsonb_build_object('ok', false, 'error', 'Perintah tidak dikenal.', 'code', '');
  end case;
  return jsonb_build_object('ok', true, 'data', r);
exception
  when sqlstate 'EO001' then return jsonb_build_object('ok', false, 'error', sqlerrm, 'code', 'USER');
  when sqlstate 'EO002' then return jsonb_build_object('ok', false, 'error', sqlerrm, 'code', 'AUTH');
  when sqlstate 'EO003' then return jsonb_build_object('ok', false, 'error', sqlerrm, 'code', 'FORBIDDEN');
  when sqlstate 'EO004' then return jsonb_build_object('ok', false, 'error', sqlerrm, 'code', 'MUSTCHANGE');
  when others then
    raise warning 'api(%) gagal: % %', fn, sqlstate, sqlerrm;
    return jsonb_build_object('ok', false, 'error', 'Permintaan tidak valid.', 'code', '');
end $function$;
