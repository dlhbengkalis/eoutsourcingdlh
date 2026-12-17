-- Bagian 1 dari 2. Tempel bagian 1 lalu bagian 2 dalam SATU kueri, baru dijalankan.
-- e-Outsourcing: pengajuan izin/sakit/cuti, notifikasi, penilaian presensi, laporan pekerjaan regu, kontak bantuan.
-- Satu transaksi: bila satu bagian gagal, tidak ada yang berubah. Tidak memuat data pribadi.
begin;
do $$ begin
  if to_regclass('public.audit_arsip') is null then raise exception 'Jalankan dulu migrasi audit log.'; end if;
  if to_regclass('public.pengajuan') is not null then raise exception 'Migrasi ini sudah pernah dijalankan.'; end if;
end $$;

/* ---------- cadangan ---------- */
create schema cadangan_20261217b;
revoke all on schema cadangan_20261217b from public, anon, authenticated;
do $$ declare t text; begin
  foreach t in array array['presensi', 'pengaturan', 'tenaga', 'pengawas_regu', 'ringkasan'] loop
  execute format('create table cadangan_20261217b.%I as table public.%I', t, t);
  end loop;
  create table cadangan_20261217b._fungsi as
  select p.oid::regprocedure::text nama, pg_get_functiondef(p.oid) isi from pg_proc p where p.pronamespace = 'public'::regnamespace and p.prokind = 'f'
   and (p.proname like 'eo\_%' or p.proname = 'api');
end $$;
create function pg_temp.ganti(f regprocedure, a text, b text) returns void language plpgsql as $f$
declare d text := pg_get_functiondef(f);
begin
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'Potongan tidak cocok di %: %', f, a; end if;
  execute replace(d, a, b);
end $f$;

/* ---------- pengaturan ---------- */
insert into public.pengaturan (kunci, nilai, keterangan) values
  ('izin_pengawas_setuju', 'YA', 'Pengawas boleh menyetujui pengajuan anggota regunya'),
  ('foto_acak_persen', '30', 'Peluang (%) diminta foto tambahan sesuai instruksi acak'),
  ('foto_kamera_bawaan', 'YA', 'Boleh memakai kamera bawaan bila kamera langsung tidak tersedia'),
  ('bantuan_nama', '', 'Lupa PIN: nama petugas'), ('bantuan_wa', '', 'Lupa PIN: nomor WhatsApp/telepon'),
  ('bantuan_ket', '', 'Lupa PIN: jam layanan atau keterangan') on conflict (kunci) do nothing;
select pg_temp.ganti('public.eo_public_cfg()', $$'tempat_tugas', 'kecamatan')$$, $$'tempat_tugas', 'kecamatan', 'izin_pengawas_setuju', 'foto_acak_persen', 'foto_kamera_bawaan')$$);
select pg_temp.ganti('public.eo_pengaturan_simpan(jsonb)', $$  if o ? 'zona_waktu' and$$, $$  if o ? 'foto_acak_persen' and (o->>'foto_acak_persen') !~ '^(\d|[1-9]\d|100)$' then perform public.eo_fail('Peluang foto acak harus 0 sampai 100.'); end if;
  if coalesce(o->>'bantuan_wa', '') <> '' and (o->>'bantuan_wa') !~ '^\+?[0-9][0-9 -]{7,18}$' then perform public.eo_fail('Nomor bantuan tidak valid.'); end if;
  if o ? 'zona_waktu' and$$);

/* ---------- pembantu ---------- */
create function public.eo_kerja(t public.tenaga, jd jsonb, d date) returns boolean language sql stable as $$
  select extract(isodow from d)::int = any (public.eo_hk(jd->>'hari_kerja'))
  and not exists (select 1 from jsonb_array_elements_text(coalesce(jd->'libur', '[]'::jsonb)) x where x = to_char(d, 'YYYY-MM-DD'))
  and not (to_char(d, 'YYYY-MM-DD') = any (array(select trim(v) from unnest(string_to_array(coalesce(public.eo_set('hari_libur'), ''), ',')) v)))
  and left(coalesce(t.dibuat, ''), 10) <= to_char(d, 'YYYY-MM-DD') $$;
create function public.eo_anggota(p_pengawas text, p_no_id text) returns boolean language sql stable as $$
  select exists (select 1 from public.pengawas_regu where pengawas = p_pengawas and no_id = p_no_id) $$;
create function public.eo_hari_ini() returns date language sql stable as $$ select (now() at time zone public.eo_tz())::date $$;
create function public.eo_waktu(t timestamptz) returns text language sql stable as $$ select coalesce(to_char(t at time zone public.eo_tz(), 'YYYY-MM-DD HH24:MI'), '') $$;

create table public.riwayat_status (
  seq bigint generated always as identity primary key, jenis text not null, ref text not null, waktu timestamptz not null default clock_timestamp(),
  oleh text not null, nama text not null default '', dari text not null default '', ke text not null, catatan text not null default '');
create index riwayat_status_ref_idx on public.riwayat_status (jenis, ref, seq);
create function public.eo_riw(u jsonb, p_jenis text, p_ref text, p_dari text, p_ke text, p_cat text) returns void language plpgsql as $$
begin
  insert into public.riwayat_status (jenis, ref, oleh, nama, dari, ke, catatan) values (p_jenis, p_ref, u->>'id', coalesce(u->>'nama', ''), coalesce(p_dari, ''), p_ke, coalesce(p_cat, ''));
  perform public.eo_audit(u || jsonb_build_object('peran', coalesce(u->>'peran', 'TENAGA')), p_jenis || '_STATUS', p_ref,
  case when coalesce(p_dari, '') <> '' then p_dari || ' -> ' else '' end || p_ke || case when coalesce(p_cat, '') <> '' then ': ' || p_cat else '' end);
end $$;
create function public.eo_riw_json(p_jenis text, p_ref text) returns jsonb language sql stable as $$
  select coalesce(jsonb_agg(jsonb_build_object('waktu', public.eo_waktu(waktu), 'nama', coalesce(nullif(nama, ''), oleh), 'dari', dari, 'ke', ke, 'catatan', catatan) order by seq), '[]'::jsonb)
  from public.riwayat_status where jenis = p_jenis and ref = p_ref $$;

/* ---------- notifikasi ---------- */
create table public.notifikasi (
  id bigint generated always as identity primary key, penerima text not null, kategori text not null, judul text not null, isi text not null default '',
  tautan text not null default '', kunci text not null, dibuat timestamptz not null default now(), dibaca timestamptz, unique (penerima, kunci));
create index notifikasi_penerima_idx on public.notifikasi (penerima, id desc);
create index notifikasi_belum_idx on public.notifikasi (penerima) where dibaca is null;
create index notifikasi_dibuat_idx on public.notifikasi (dibuat);
create function public.eo_notif(p_ke text, p_kat text, p_judul text, p_isi text, p_tautan text, p_kunci text) returns void language sql as $$
  insert into public.notifikasi (penerima, kategori, judul, isi, tautan, kunci) values (p_ke, p_kat, left(p_judul, 120), left(coalesce(p_isi, ''), 400), coalesce(p_tautan, ''), left(p_kunci, 160))
  on conflict (penerima, kunci) do nothing $$;
create function public.eo_notif_peran(p_peran text[], p_kecuali text, p_kat text, p_judul text, p_isi text, p_tautan text, p_kunci text) returns void language sql as $$
  select public.eo_notif('A:' || username, p_kat, p_judul, p_isi, p_tautan, p_kunci) from public.admin_akun
  where status = 'Aktif' and public.eo_peran(peran) = any (p_peran) and username is distinct from p_kecuali $$;
create function public.eo_notif_pengawas(p_no_id text, p_kecuali text, p_kat text, p_judul text, p_isi text, p_tautan text, p_kunci text) returns void language sql as $$
  select public.eo_notif('A:' || a.username, p_kat, p_judul, p_isi, p_tautan, p_kunci) from public.pengawas_regu g join public.admin_akun a on a.username = g.pengawas
  where g.no_id = p_no_id and a.status = 'Aktif' and public.eo_peran(a.peran) = 'PENGAWAS' and a.username is distinct from p_kecuali $$;
create function public.eo_notif_saya(u jsonb) returns text language sql immutable as $$ select case when u->>'role' = 'tenaga' then 'T:' else 'A:' end || (u->>'id') $$;
create function public.eo_notif_list(f jsonb) returns jsonb language plpgsql as $$
declare u jsonb := public.eo_auth(null); k text := public.eo_notif_saya(u); cur bigint; r jsonb; akhir bigint;
begin
  cur := case when f->>'kursor' ~ '^\d{1,18}$' then (f->>'kursor')::bigint end;
  with l as (select * from public.notifikasi where penerima = k and (cur is null or id < cur) and (coalesce(f->>'kategori', '') = '' or kategori = f->>'kategori')
   and (coalesce(f->>'belum', '') <> 'YA' or dibaca is null) order by id desc limit 40)
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'kategori', kategori, 'judul', judul, 'isi', isi, 'tautan', tautan, 'waktu', public.eo_waktu(dibuat), 'baca', dibaca is not null) order by id desc), '[]'::jsonb), min(id)
  into r, akhir from l;
  return jsonb_build_object('belum', (select count(*) from public.notifikasi where penerima = k and dibaca is null), 'rows', r,
   'kursor', case when jsonb_array_length(r) = 40 then akhir::text else '' end);
end $$;
create function public.eo_notif_baca(p_ids jsonb) returns jsonb language plpgsql as $$
declare u jsonb := public.eo_auth(null); k text := public.eo_notif_saya(u);
begin
  if jsonb_typeof(p_ids) = 'array' then
  update public.notifikasi set dibaca = now() where penerima = k and dibaca is null and id in (select x::bigint from jsonb_array_elements_text(p_ids) x where x ~ '^\d{1,18}$');
  elsif p_ids = '"SEMUA"'::jsonb then update public.notifikasi set dibaca = now() where penerima = k and dibaca is null;
  else perform public.eo_fail('Pilih notifikasi terlebih dahulu.'); end if;
  return jsonb_build_object('belum', (select count(*) from public.notifikasi where penerima = k and dibaca is null));
end $$;

/* kegiatan administratif penting: diturunkan dari log, jadi tidak ada kejadian yang dibuat-buat */
create function public.eo_audit_notif() returns trigger language plpgsql security definer set search_path to 'public' as $$
declare j text;
begin
  j := case new.aksi when 'ADMIN_TAMBAH' then 'Akun admin ditambahkan' when 'ADMIN_UBAH' then 'Akun admin diubah' when 'PENGATURAN' then 'Pengaturan diubah'
   when 'JADWAL_SIMPAN' then 'Jadwal kerja diubah' when 'LOKASI_SIMPAN' then 'Lokasi kerja diubah' when 'PRESENSI_HAPUS' then 'Presensi dihapus' when 'LAPORAN_HAPUS' then 'Laporan dihapus'
   when 'TENAGA_HAPUS' then 'Data tenaga dihapus' when 'GANTI_SETUJU' then 'Pergantian disetujui' when 'GANTI_TOLAK' then 'Pergantian ditolak' when 'AKSES_DITOLAK' then 'Percobaan akses ditolak' end;
  if j is not null and not (new.aksi = 'PENGATURAN' and new.target like '0 %') then
  perform public.eo_notif_peran(array['SUPER'], new.aktor, 'ADMINISTRASI', j, new.aktor || ': ' || concat_ws(' · ', nullif(new.target, ''), nullif(new.detail, '')), case when new.aksi like 'GANTI%' then 'ganti' else 'audit' end, 'audit:' || new.urut);
  elsif new.aksi = 'GANTI_AJUKAN' then
  perform public.eo_notif_peran(array['KEPALA'], new.aktor, 'ADMINISTRASI', 'Pergantian menunggu persetujuan', new.detail, 'ganti', 'audit:' || new.urut);
  end if;
  return null;
exception when others then raise warning 'eo_audit_notif: %', sqlerrm; return null;
end $$;
create trigger audit_notif after insert on public.audit for each row execute function public.eo_audit_notif();

/* perubahan penempatan */
create function public.eo_tenaga_notif() returns trigger language plpgsql security definer set search_path to 'public' as $$
declare s text := ''; k text := 'tempat:' || new.no_id || ':' || txid_current();
begin
  if new.status = 'Nonaktif' then return null; end if;
  if new.tempat_tugas is distinct from old.tempat_tugas then s := concat_ws('; ', nullif(s, ''), 'Tempat tugas: ' || coalesce(nullif(old.tempat_tugas, ''), '-') || ' -> ' || coalesce(nullif(new.tempat_tugas, ''), '-')); end if;
  if new.lokasi_kerja is distinct from old.lokasi_kerja then s := concat_ws('; ', nullif(s, ''), 'Lokasi kerja: ' || coalesce(nullif(old.lokasi_kerja, ''), '-') || ' -> ' || coalesce(nullif(new.lokasi_kerja, ''), '-')); end if;
  if new.bidang is distinct from old.bidang then s := concat_ws('; ', nullif(s, ''), 'Bidang: ' || coalesce(nullif(old.bidang, ''), '-') || ' -> ' || coalesce(nullif(new.bidang, ''), '-')); end if;
  if s = '' then return null; end if;
  perform public.eo_notif('T:' || new.no_id, 'JADWAL', 'Penempatan Anda berubah', s, 'home', k);
  perform public.eo_notif_pengawas(new.no_id, null, 'JADWAL', 'Penempatan ' || new.nama || ' berubah', s, 'regu', k);
  return null;
exception when others then raise warning 'eo_tenaga_notif: %', sqlerrm; return null;
end $$;
create trigger tenaga_notif after update of tempat_tugas, lokasi_kerja, bidang on public.tenaga for each row execute function public.eo_tenaga_notif();

/* perubahan jam / hari kerja: bandingkan jadwal tiap tenaga sebelum dan sesudah disimpan */
create function public.eo_jadwal_teks(t public.tenaga) returns text language sql stable as $$
  select concat_ws(' – ', j->>'jam_masuk', j->>'jam_pulang') || '|' || coalesce(j->>'hari_kerja', '') from (select public.eo_jadwal_for(t) j) q $$;
create function public.eo_dengan_jadwal(p_fn text, p jsonb) returns jsonb language plpgsql as $$
declare r jsonb; k text := 'jadwal:' || txid_current();
begin
  perform public.eo_adm('super');
  create temp table _jd on commit drop as select t.no_id, public.eo_jadwal_teks(t) s from public.tenaga t where t.status <> 'Nonaktif';
  r := case p_fn when 'JADWAL' then public.eo_jadwal_simpan(p) when 'PENGATURAN' then public.eo_pengaturan_simpan(p) end;
  create temp table _jb on commit drop as
  select t.no_id, split_part(public.eo_jadwal_teks(t), '|', 1) jam, g.pengawas from public.tenaga t join _jd on _jd.no_id = t.no_id left join public.pengawas_regu g on g.no_id = t.no_id
  where public.eo_jadwal_teks(t) <> _jd.s;
  perform public.eo_notif('T:' || no_id, 'JADWAL', 'Jadwal kerja Anda berubah', 'Jam kerja sekarang ' || jam || '. Periksa juga hari kerja Anda.', 'home', k) from _jb;
  perform public.eo_notif('A:' || pengawas, 'JADWAL', 'Jadwal regu berubah', count(*) || ' anggota regu memakai jadwal baru (' || min(jam) || ').', 'regu', k) from _jb where pengawas is not null group by pengawas;
  drop table _jd; drop table _jb;
  return r;
end $$;

/* instruksi pekerjaan dari pengawas (regunya) atau administrator */
create function public.eo_instruksi(p jsonb) returns jsonb language plpgsql as $$
declare u jsonb := public.eo_auth('admin'); pr text := public.eo_peran(u->>'peran'); v_isi text := trim(coalesce(p->>'isi', '')); s text := coalesce(p->>'sasaran', ''); v text := coalesce(p->>'nilai', ''); n int; k text := 'instruksi:' || txid_current();
begin
  if pr not in ('SUPER', 'VERIFIKATOR', 'PENGAWAS') then perform public.eo_fail('Peran Anda tidak berwenang mengirim instruksi.', 'FORBIDDEN'); end if;
  if length(v_isi) < 5 or length(v_isi) > 400 then perform public.eo_fail('Isi instruksi 5 sampai 400 karakter.'); end if;
  if pr = 'PENGAWAS' then s := 'REGU'; end if;
  if s not in ('REGU', 'SEMUA', 'BIDANG', 'TT', 'PENGAWAS') or (s in ('BIDANG', 'TT') and v = '') then perform public.eo_fail('Pilih penerima instruksi.'); end if;
  if s = 'PENGAWAS' then
  perform public.eo_notif_peran(array['PENGAWAS'], null, 'INSTRUKSI', 'Instruksi dari ' || (u->>'nama'), v_isi, '', k);
  else
  perform public.eo_notif('T:' || t.no_id, 'INSTRUKSI', 'Instruksi dari ' || (u->>'nama'), v_isi, '', k) from public.tenaga t
  where t.status <> 'Nonaktif' and case s when 'SEMUA' then pr <> 'PENGAWAS' when 'BIDANG' then t.bidang = v when 'TT' then t.tempat_tugas = v
   when 'REGU' then public.eo_anggota(u->>'id', t.no_id) else false end;
  end if;
  select count(*) into n from public.notifikasi where kunci = k;
  if n = 0 then perform public.eo_fail('Tidak ada penerima pada pilihan ini.'); end if;
  perform public.eo_audit(u, 'INSTRUKSI', s || case when s in ('BIDANG', 'TT') then ' ' || v else '' end || ' (' || n || ' penerima)', v_isi);
  return jsonb_build_object('jumlah', n);
end $$;

/* ---------- pengajuan izin, sakit, cuti ---------- */
create table public.pengajuan (
  seq bigint generated always as identity, id text primary key, no_id text not null, nama text not null, bidang text not null default '',
  jenis text not null check (jenis in ('IZIN', 'SAKIT', 'CUTI')), mulai date not null, selesai date not null check (selesai >= mulai), alasan text not null,
  lampiran text not null default '', status text not null default 'Menunggu' check (status in ('Menunggu', 'Disetujui', 'Ditolak', 'Dibatalkan')),
  diajukan_oleh text not null, nama_pengaju text not null default '', dibuat timestamptz not null default now(), diputus_oleh text not null default '',
  diputus_pada timestamptz, catatan text not null default '', hari int not null default 0);
create index pengajuan_no_id_idx on public.pengajuan (no_id, mulai);
create index pengajuan_status_idx on public.pengajuan (status, seq desc);
alter table public.presensi add column pengajuan text not null default '';
create index presensi_pengajuan_idx on public.presensi (pengajuan) where pengajuan <> '';
create function public.eo_jenis_teks(j text) returns text language sql immutable as $$ select case j when 'IZIN' then 'Izin' when 'SAKIT' then 'Sakit' when 'CUTI' then 'Cuti' else j end $$;
create function public.eo_periode(a date, b date) returns text language sql stable as $$ select to_char(a, 'DD-MM-YYYY') || case when b <> a then ' s.d. ' || to_char(b, 'DD-MM-YYYY') else '' end $$;

create function public.eo_boleh_putus(u jsonb, r public.pengajuan) returns boolean language sql stable as $$
  select case public.eo_peran(u->>'peran') when 'SUPER' then true when 'VERIFIKATOR' then true when 'KEPALA' then true
  when 'PENGAWAS' then public.eo_set('izin_pengawas_setuju') = 'YA' and r.diajukan_oleh <> u->>'id' and public.eo_anggota(u->>'id', r.no_id) else false end $$;

create function public.eo_pengajuan_buat(p jsonb) returns jsonb language plpgsql as $$
declare u jsonb := public.eo_auth(null); pr text := public.eo_peran(u->>'peran'); ids text[]; t public.tenaga; jn text := upper(coalesce(p->>'jenis', '')); d1 date; d2 date; als text := trim(coalesce(p->>'alasan', ''));
  lamp text[]; x text; sebab text; b record; nid text; ok jsonb := '[]'::jsonb; gagal jsonb := '[]'::jsonb; ada text[] := '{}'; hi date := public.eo_hari_ini(); mundur int;
begin
  if u->>'role' = 'tenaga' then ids := array[u->>'id'];
  elsif pr in ('SUPER', 'VERIFIKATOR', 'PENGAWAS') then
  if jsonb_typeof(p->'ids') is distinct from 'array' then perform public.eo_fail('Pilih tenaga kerja terlebih dahulu.'); end if;
  select array_agg(distinct y) into ids from jsonb_array_elements_text(p->'ids') y;
  if ids is null then perform public.eo_fail('Pilih tenaga kerja terlebih dahulu.'); end if;
  if cardinality(ids) > 100 then perform public.eo_fail('Maksimal 100 tenaga sekali kirim.'); end if;
  else perform public.eo_fail('Peran Anda tidak berwenang membuat pengajuan.', 'FORBIDDEN'); end if;
  if jn not in ('IZIN', 'SAKIT', 'CUTI') then perform public.eo_fail('Pilih jenis pengajuan: Izin, Sakit, atau Cuti.'); end if;
  d1 := public.eo_tgl(p->>'mulai'); d2 := public.eo_tgl(p->>'selesai');
  if d1 is null or d2 is null then perform public.eo_fail('Tanggal mulai dan tanggal selesai wajib diisi.'); end if;
  if d2 < d1 then perform public.eo_fail('Tanggal selesai tidak boleh sebelum tanggal mulai.'); end if;
  if d2 - d1 > 92 then perform public.eo_fail('Satu pengajuan paling lama 93 hari.'); end if;
  mundur := case when pr in ('SUPER', 'VERIFIKATOR') then 60 else 7 end;
  if d1 < hi - mundur then perform public.eo_fail('Tanggal mulai paling lambat ' || mundur || ' hari yang lalu. Hubungi admin untuk tanggal yang lebih lama.'); end if;
  if d1 > hi + 180 then perform public.eo_fail('Tanggal mulai paling jauh 180 hari ke depan.'); end if;
  if length(als) < 5 or length(als) > 500 then perform public.eo_fail('Alasan wajib diisi, 5 sampai 500 karakter.'); end if;
  select coalesce(array_agg(y), '{}') into lamp from jsonb_array_elements_text(case when jsonb_typeof(p->'lampiran') = 'array' then p->'lampiran' else '[]'::jsonb end) y;
  if cardinality(lamp) > 3 then perform public.eo_fail('Lampiran paling banyak 3 berkas.'); end if;
  foreach x in array lamp loop
  if left(x, 37) <> (u->>'auth') || '/' or x !~ '^[A-Za-z0-9/_-]+\.(jpg|pdf)$' then perform public.eo_fail('Lampiran tidak valid.'); end if;
  end loop;
  for t in select * from public.tenaga where no_id = any (ids) and status <> 'Nonaktif' order by no_id loop
  if pr = 'PENGAWAS' and not public.eo_anggota(u->>'id', t.no_id) then continue; end if;
  ada := ada || t.no_id; sebab := null;
  perform pg_advisory_xact_lock(hashtext('pengajuan:' || t.no_id));
  select * into b from public.pengajuan where no_id = t.no_id and status in ('Menunggu', 'Disetujui') and mulai <= d2 and selesai >= d1 order by seq desc limit 1;
  if found then sebab := 'Sudah ada pengajuan ' || public.eo_jenis_teks(b.jenis) || ' ' || public.eo_periode(b.mulai, b.selesai) || ' (' || case b.status when 'Menunggu' then 'Menunggu Persetujuan' else b.status end || ').';
  else
   select string_agg(to_char(tanggal, 'DD-MM-YYYY') || ' (' || status || ')', ', ' order by tanggal) into sebab from public.presensi where no_id = t.no_id and tanggal between d1 and d2;
   if sebab is not null then sebab := 'Sudah ada presensi pada periode ini: ' || left(sebab, 200) || '.'; end if;
  end if;
  if sebab is not null then gagal := gagal || jsonb_build_object('no_id', t.no_id, 'nama', t.nama, 'sebab', sebab); continue; end if;
  nid := 'IZ' || to_char(now() at time zone public.eo_tz(), 'YYMMDD') || '-' || upper(substr(md5(random()::text || clock_timestamp()::text || t.no_id), 1, 6));
  insert into public.pengajuan (id, no_id, nama, bidang, jenis, mulai, selesai, alasan, lampiran, diajukan_oleh, nama_pengaju)
  values (nid, t.no_id, t.nama, t.bidang, jn, d1, d2, als, array_to_string(lamp, ','), u->>'id', u->>'nama');
  perform public.eo_riw(u, 'PENGAJUAN', nid, '', 'Menunggu', public.eo_jenis_teks(jn) || ' ' || public.eo_periode(d1, d2));
  perform public.eo_notif_peran(array['SUPER', 'VERIFIKATOR'], u->>'id', 'PENGAJUAN', 'Pengajuan ' || lower(public.eo_jenis_teks(jn)) || ' menunggu persetujuan', t.nama || ', ' || public.eo_periode(d1, d2), 'pengajuan:' || nid, 'pengajuan:' || nid);
  perform public.eo_notif_pengawas(t.no_id, u->>'id', 'PENGAJUAN', 'Pengajuan ' || lower(public.eo_jenis_teks(jn)) || ' anggota regu', t.nama || ', ' || public.eo_periode(d1, d2), 'pengajuan:' || nid, 'pengajuan:' || nid);
  if u->>'role' <> 'tenaga' then perform public.eo_notif('T:' || t.no_id, 'PENGAJUAN', 'Pengajuan ' || lower(public.eo_jenis_teks(jn)) || ' dibuat untuk Anda', 'Oleh ' || (u->>'nama') || ', ' || public.eo_periode(d1, d2), 'pengajuan:' || nid, 'pengajuan:' || nid); end if;
  ok := ok || jsonb_build_object('no_id', t.no_id, 'id', nid);
  end loop;
  select gagal || coalesce(jsonb_agg(jsonb_build_object('no_id', y, 'nama', y, 'sebab', case when pr = 'PENGAWAS' then 'Bukan anggota regu Anda.' else 'Tenaga tidak aktif atau tidak ditemukan.' end)), '[]'::jsonb) into gagal from unnest(ids) y where y <> all (ada);
  if u->>'role' = 'tenaga' and jsonb_array_length(ok) = 0 then perform public.eo_fail(gagal->0->>'sebab'); end if;
  return jsonb_build_object('ok', ok, 'gagal', gagal);
end $$;

create function public.eo_pengajuan_putus(p_id text, p_putusan text, p_catatan text) returns jsonb language plpgsql as $$
declare u jsonb := public.eo_auth('admin'); pr text := public.eo_peran(u->>'peran'); r public.pengajuan; c text := trim(coalesce(p_catatan, '')); t public.tenaga; jd jsonb; d date; n int := 0; m int; ke text; bentrok text := '';
begin
  select * into r from public.pengajuan where id = p_id for update;
  if not found or (pr = 'PENGAWAS' and not public.eo_anggota(u->>'id', r.no_id)) then perform public.eo_fail('Pengajuan tidak ditemukan.'); end if;
  if p_putusan not in ('SETUJU', 'TOLAK', 'BATAL') then perform public.eo_fail('Putusan tidak dikenal.'); end if;
  if not public.eo_boleh_putus(u, r) or (p_putusan = 'BATAL' and pr not in ('SUPER', 'VERIFIKATOR')) then
  perform public.eo_fail(case when r.diajukan_oleh = u->>'id' and pr = 'PENGAWAS' then 'Pengajuan yang Anda buat sendiri harus diputus administrator.' else 'Peran Anda tidak berwenang memutus pengajuan ini.' end, 'FORBIDDEN'); end if;
  if length(c) > 300 then perform public.eo_fail('Catatan maksimal 300 karakter.'); end if;
  if p_putusan <> 'SETUJU' and length(c) < 5 then perform public.eo_fail(case p_putusan when 'TOLAK' then 'Alasan penolakan wajib diisi (min. 5 karakter).' else 'Alasan pembatalan wajib diisi (min. 5 karakter).' end); end if;
  if (p_putusan = 'BATAL' and r.status <> 'Disetujui') or (p_putusan <> 'BATAL' and r.status <> 'Menunggu') then perform public.eo_fail('Pengajuan ini sudah berstatus ' || r.status || '. Muat ulang halaman.', 'KONFLIK'); end if;
  ke := case p_putusan when 'SETUJU' then 'Disetujui' when 'TOLAK' then 'Ditolak' else 'Dibatalkan' end;
  if p_putusan = 'SETUJU' then
  select * into t from public.tenaga where no_id = r.no_id;
  if not found or t.status = 'Nonaktif' then perform public.eo_fail('Tenaga ini sudah tidak aktif.'); end if;
  jd := public.eo_jadwal_for(t);
  for d in select g::date from generate_series(r.mulai, r.selesai, interval '1 day') g loop
   continue when not public.eo_kerja(t, jd, d);
   insert into public.presensi (id, tanggal, no_id, nama, bidang, jenis, status, ket, pengajuan)
   values ('P' || to_char(d, 'YYYYMMDD') || '-' || r.no_id, d, r.no_id, t.nama, t.bidang, r.jenis, public.eo_jenis_teks(r.jenis), r.alasan, r.id) on conflict (id) do nothing;
   get diagnostics m = row_count; n := n + m;
   if m = 0 then bentrok := concat_ws(', ', nullif(bentrok, ''), to_char(d, 'DD-MM-YYYY')); end if;
   perform public.eo_ringkas_segarkan(d);
  end loop;
  elsif p_putusan = 'BATAL' then
  for d in delete from public.presensi where pengajuan = r.id and jenis <> 'HADIR' returning tanggal loop n := n + 1; perform public.eo_ringkas_segarkan(d); end loop;
  end if;
  update public.pengajuan set status = ke, diputus_oleh = u->>'id', diputus_pada = now(), catatan = c, hari = case when p_putusan = 'SETUJU' then n else 0 end where id = r.id;
  perform public.eo_riw(u, 'PENGAJUAN', r.id, r.status, ke, concat_ws(' ', nullif(c, ''), case when p_putusan = 'SETUJU' then '(' || n || ' hari kerja masuk rekap)' when p_putusan = 'BATAL' then '(' || n || ' hari dihapus dari rekap)' end));
  perform public.eo_notif('T:' || r.no_id, 'PENGAJUAN', 'Pengajuan ' || lower(public.eo_jenis_teks(r.jenis)) || ' ' || lower(ke), public.eo_periode(r.mulai, r.selesai) || case when c <> '' then '. Catatan: ' || c else '' end, 'pengajuan:' || r.id, 'putus:' || r.id || ':' || ke);
  perform public.eo_notif_pengawas(r.no_id, u->>'id', 'PENGAJUAN', 'Pengajuan ' || r.nama || ' ' || lower(ke), public.eo_jenis_teks(r.jenis) || ' ' || public.eo_periode(r.mulai, r.selesai), 'pengajuan:' || r.id, 'putus:' || r.id || ':' || ke);
  return jsonb_build_object('status', ke, 'hari', n, 'bentrok', bentrok);
end $$;

create function public.eo_pengajuan_tarik(p_id text) returns jsonb language plpgsql as $$
declare u jsonb := public.eo_auth(null); r public.pengajuan;
begin
  select * into r from public.pengajuan where id = p_id and (diajukan_oleh = u->>'id' or (u->>'role' = 'tenaga' and no_id = u->>'id')) for update;
  if not found then perform public.eo_fail('Pengajuan tidak ditemukan.'); end if;
  if r.status <> 'Menunggu' then perform public.eo_fail('Pengajuan ini sudah ' || lower(r.status) || ', tidak dapat ditarik.', 'KONFLIK'); end if;
  update public.pengajuan set status = 'Dibatalkan', diputus_oleh = u->>'id', diputus_pada = now(), catatan = 'Ditarik oleh pengaju' where id = r.id;
  perform public.eo_riw(u, 'PENGAJUAN', r.id, 'Menunggu', 'Dibatalkan', 'Ditarik oleh pengaju');
  return to_jsonb(true);
end $$;

create function public.eo_pengajuan_list(f jsonb) returns jsonb language plpgsql stable as $$
declare u jsonb := public.eo_auth(null); pr text := public.eo_peran(u->>'peran'); d1 date; d2 date; v_q text; r jsonb; n int; h jsonb;
begin
  f := coalesce(f, '{}'::jsonb); d1 := public.eo_tgl(f->>'dari'); d2 := public.eo_tgl(f->>'sampai'); v_q := lower(trim(coalesce(f->>'q', '')));
  if u->>'role' <> 'tenaga' and pr = '' then perform public.eo_fail('Akses ditolak.', 'FORBIDDEN'); end if;
  with x as (
  select g.*, coalesce(t.kategori, '') kategori, coalesce(t.tempat_tugas, '') tt from public.pengajuan g left join public.tenaga t on t.no_id = g.no_id
  where case when u->>'role' = 'tenaga' then g.no_id = u->>'id' when pr = 'PENGAWAS' then public.eo_anggota(u->>'id', g.no_id) or g.diajukan_oleh = u->>'id' else true end
   and (coalesce(f->>'id', '') = '' or g.id = f->>'id')
   and (d1 is null or g.selesai >= d1) and (d2 is null or g.mulai <= d2) and (coalesce(f->>'jenis', '') = '' or g.jenis = f->>'jenis')
   and (coalesce(f->>'bidang', '') = '' or g.bidang = f->>'bidang') and (v_q = '' or lower(g.nama) like '%' || v_q || '%' or lower(g.no_id) like '%' || v_q || '%')),
  s as (select * from x where coalesce(f->>'status', '') = '' or status = f->>'status'),
  l as (select * from s order by (status = 'Menunggu') desc, seq desc limit 1000)
  select (select count(*) from s), (select coalesce(jsonb_object_agg(status, c), '{}'::jsonb) from (select status, count(*) c from x group by status) z),
  coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'no_id', l.no_id, 'nama', l.nama, 'bidang', l.bidang, 'kategori', l.kategori, 'tt', l.tt, 'jenis', l.jenis, 'mulai', to_char(l.mulai, 'YYYY-MM-DD'), 'selesai', to_char(l.selesai, 'YYYY-MM-DD'),
   'alasan', l.alasan, 'lampiran', l.lampiran, 'status', l.status, 'pengaju', l.nama_pengaju, 'dibuat', public.eo_waktu(l.dibuat), 'pemutus', coalesce((select a.nama from public.admin_akun a where a.username = l.diputus_oleh), l.diputus_oleh),
   'diputus', public.eo_waktu(l.diputus_pada), 'catatan', l.catatan, 'hari', l.hari,
   'boleh', u->>'role' = 'admin' and l.status = 'Menunggu' and public.eo_boleh_putus(u, (select g from public.pengajuan g where g.id = l.id)),
   'tarik', l.status = 'Menunggu' and (l.diajukan_oleh = u->>'id' or u->>'role' = 'tenaga'),
   'riwayat', case when coalesce(f->>'id', '') <> '' or u->>'role' = 'tenaga' then public.eo_riw_json('PENGAJUAN', l.id) end) order by (l.status = 'Menunggu') desc, l.seq desc), '[]'::jsonb)
  into n, h, r from l;
  return jsonb_build_object('total', n, 'hitung', h, 'rows', r);
end $$;

/* ---------- penilaian presensi ---------- */
alter table public.presensi add column risiko int not null default 0, add column nilai text not null default '', add column indikator text not null default '';
create table public.tantangan (id uuid primary key default gen_random_uuid(), akun uuid not null, aksi text not null, kode text not null default '', dibuat timestamptz not null default now(), dipakai timestamptz);
create index tantangan_akun_idx on public.tantangan (akun, dibuat desc);
create table public.presensi_bukti (
  id bigint generated always as identity primary key, presensi text not null, no_id text not null, tahap text not null, akun uuid not null, waktu timestamptz not null, tgl date not null,
  lat double precision, lng double precision, akurasi double precision, perangkat text not null default '', sidik text not null default '', sumber text not null default '', wajah text not null default '',
  kode text not null default '', foto text not null default '', foto2 text not null default '', skor int not null default 0, indikator jsonb not null default '[]'::jsonb);
create index presensi_bukti_presensi_idx on public.presensi_bukti (presensi);
create index presensi_bukti_akun_idx on public.presensi_bukti (akun, waktu desc);
create index presensi_bukti_perangkat_idx on public.presensi_bukti (perangkat, waktu desc) where perangkat <> '';

create function public.eo_tantangan(p_aksi text) returns jsonb language plpgsql as $$
declare u jsonb := public.eo_auth('tenaga'); k text := ''; i uuid; pilih text[] := array['KIRI', 'KANAN', 'ATAS', 'JARI1', 'JARI2', 'JARI3', 'JARI5', 'DEKAT'];
begin
  if p_aksi not in ('MASUK', 'PULANG') then perform public.eo_fail('Aksi tidak dikenal.'); end if;
  if random() * 100 < coalesce(public.eo_num(public.eo_set('foto_acak_persen')), 30) then k := pilih[1 + floor(random() * cardinality(pilih))::int]; end if;
  insert into public.tantangan (akun, aksi, kode) values (auth.uid(), p_aksi, k) returning id into i;
  return jsonb_build_object('id', i, 'kode', k);
end $$;

create function public.eo_nilai_presensi(u jsonb, p jsonb, p_aksi text, p_ids text[]) returns void language plpgsql as $$
declare b jsonb := coalesce(p->'bukti', '{}'::jsonb); k jsonb := '[]'::jsonb; i jsonb; a uuid := auth.uid(); w timestamptz; v_tgl date; la double precision; lo double precision; ac double precision; sd text; dev text; n int; h record; tt public.tantangan;
  regu boolean := u->>'role' = 'admin'; x text; r public.presensi; s int; t public.tenaga; jd jsonb; jm int; nm int; ind text; sk int; jml int; nl text; lama text; offl boolean := coalesce(p->>'offline', '') = 'true'; v_foto text := coalesce(p->>'foto', '');
begin
  w := case when offl and (p->>'tsKlien') ~ '^\d+(\.\d+)?$' then to_timestamp((p->>'tsKlien')::numeric / 1000.0) else clock_timestamp() end; v_tgl := (w at time zone public.eo_tz())::date;
  la := round(public.eo_num(p->>'lat')::numeric, 6); lo := round(public.eo_num(p->>'lng')::numeric, 6); ac := public.eo_num(p->>'akurasi');
  sd := case when b->>'sidik' ~ '^[0-9a-f]{16}$' then b->>'sidik' else '' end; dev := left(regexp_replace(coalesce(b->>'perangkat', ''), '[^A-Za-z0-9-]', '', 'g'), 40);
  -- koordinat persis sama pada beberapa hari berbeda (GPS asli selalu bergeser sedikit)
  select count(distinct z.tgl) into n from public.presensi_bukti z where z.akun = a and z.waktu > w - interval '30 days' and z.tgl <> v_tgl and z.lat = la and z.lng = lo;
  if n >= 2 then k := k || jsonb_build_object('n', 'Koordinat GPS persis sama pada ' || (n + 1) || ' hari berbeda', 's', least(40, 15 + n * 5)); end if;
  if ac is not null and ac < 1 then k := k || jsonb_build_object('n', 'Akurasi GPS tidak wajar (' || round(ac::numeric, 2) || ' m)', 's', 20); end if;
  -- foto berulang
  if v_foto <> '' and exists (select 1 from public.presensi_bukti z where z.foto = v_foto and z.waktu < w - interval '10 minutes') then k := k || jsonb_build_object('n', 'Berkas foto yang sama sudah pernah dipakai', 's', 50);
  elsif sd <> '' then
  select z.tgl into h from public.presensi_bukti z where z.akun = a and z.sidik <> '' and z.waktu > w - interval '60 days' and z.waktu < w - interval '10 minutes' and bit_count(('x' || z.sidik)::bit(64) # ('x' || sd)::bit(64)) <= 3 order by z.waktu desc limit 1;
  if found then k := k || jsonb_build_object('n', 'Foto sangat mirip dengan foto tanggal ' || to_char(h.tgl, 'DD-MM-YYYY'), 's', 40); end if;
  end if;
  if b->>'sumber' = 'bawaan' then k := k || jsonb_build_object('n', 'Foto dari kamera bawaan, bukan kamera langsung aplikasi', 's', case when regu then 0 else 15 end); end if;
  -- perpindahan mustahil
  select z.lat, z.lng, z.waktu into h from public.presensi_bukti z where z.akun = a and z.waktu < w and z.waktu > w - interval '24 hours' and z.lat is not null order by z.waktu desc limit 1;
  if found and la is not null then
  n := round(public.eo_jarak(la, lo, h.lat, h.lng));
  if n > 5000 and n / 1000.0 / (greatest(extract(epoch from w - h.waktu), 1) / 3600) > 150 then k := k || jsonb_build_object('n', 'Berpindah ' || round(n / 1000.0) || ' km dalam ' || round(extract(epoch from w - h.waktu) / 60) || ' menit', 's', 40); end if;
  end if;
  -- perangkat
  if dev <> '' then
  if not regu then
   select count(distinct z.akun) into n from public.presensi_bukti z where z.perangkat = dev and z.akun <> a and z.tahap = p_aksi and z.waktu between w - interval '12 hours' and w + interval '12 hours';
   if n >= 1 then k := k || jsonb_build_object('n', 'Perangkat yang sama dipakai ' || (n + 1) || ' akun hari ini', 's', least(45, 20 + n * 10)); end if;
  end if;
  select count(*) filter (where z.perangkat = dev) sama, count(*) semua into h from (select perangkat from public.presensi_bukti where akun = a and perangkat <> '' order by waktu desc limit 20) z;
  if h.semua >= 4 and h.sama = 0 then k := k || jsonb_build_object('n', 'Perangkat baru, berbeda dari biasanya', 's', 15); end if;
  end if;
  -- instruksi foto dan percobaan berulang (hanya presensi mandiri)
  if not regu then
  if (b->>'t') ~ '^[0-9a-f-]{36}$' then select * into tt from public.tantangan where id = (b->>'t')::uuid and akun = a; end if;
  if tt.id is null then
   k := k || jsonb_build_object('n', case when offl then 'Instruksi foto dibuat saat offline' else 'Tanpa instruksi foto dari server (aplikasi versi lama atau dilewati)' end, 's', case when offl then 5 else 20 end);
  else
   if tt.dipakai is not null or tt.aksi <> p_aksi or tt.dibuat < w - interval '30 minutes' then k := k || jsonb_build_object('n', 'Instruksi foto tidak berlaku lagi', 's', 20); end if;
   if tt.kode <> '' and left(coalesce(p->>'foto2', ''), 37) <> a::text || '/' then k := k || jsonb_build_object('n', 'Foto sesuai instruksi tidak dikirim', 's', 30); end if;
   update public.tantangan set dipakai = clock_timestamp() where id = tt.id;
  end if;
  select count(*) into n from public.tantangan where akun = a and aksi = p_aksi and dibuat > clock_timestamp() - interval '10 minutes';
  if n >= 5 then k := k || jsonb_build_object('n', 'Percobaan presensi berulang (' || n || ' kali dalam 10 menit)', 's', 20); end if;
  end if;
  if offl then k := k || jsonb_build_object('n', 'Dikirim setelah offline, waktu dari perangkat', 's', 10); end if;

  foreach x in array p_ids loop
  select * into r from public.presensi where no_id = x and jenis = 'HADIR' and tanggal >= v_tgl - 1 and tanggal <= v_tgl and (p_aksi = 'MASUK' or jam_pulang is not null) order by tanggal desc limit 1;
  continue when not found; i := k;
  select * into t from public.tenaga where no_id = x; jd := public.eo_jadwal_for(t);
  s := case p_aksi when 'MASUK' then r.jarak_masuk else r.jarak_pulang end;
  if r.flag ~* (case p_aksi when 'MASUK' then '(^|; )Di luar area' else 'Pulang di luar area' end) then i := i || jsonb_build_object('n', case p_aksi when 'MASUK' then 'Masuk' else 'Pulang' end || ' di luar area penugasan (' || coalesce(s, 0) || ' m)', 's', case when coalesce(s, 0) > 5000 then 40 else 25 end); end if;
  if p_aksi = 'MASUK' then
   jm := public.eo_tomin(jd->>'jam_masuk'); nm := public.eo_tomin(r.jam_masuk::text);
   if jm is not null and nm < jm - 180 then i := i || jsonb_build_object('n', 'Masuk lebih dari 3 jam sebelum jadwal', 's', 20); end if;
  elsif r.jam_masuk is not null then
   nm := (extract(epoch from r.jam_pulang - r.jam_masuk) / 60)::int; if nm < 0 then nm := nm + 1440; end if;
   if nm < 60 then i := i || jsonb_build_object('n', 'Masuk dan pulang hanya berselang ' || nm || ' menit', 's', 30); end if;
  end if;
  select coalesce(sum((e->>'s')::int), 0) into sk from jsonb_array_elements(i) e;
  insert into public.presensi_bukti (presensi, no_id, tahap, akun, waktu, tgl, lat, lng, akurasi, perangkat, sidik, sumber, wajah, kode, foto, foto2, skor, indikator)
  values (r.id, x, p_aksi, a, w, v_tgl, la, lo, ac, dev, sd, left(coalesce(b->>'sumber', ''), 10), left(coalesce(b->>'wajah', ''), 10), coalesce(tt.kode, case when b->>'kode' ~ '^[A-Z0-9]{0,8}$' then b->>'kode' else '' end), v_foto, case when left(coalesce(p->>'foto2', ''), 37) = a::text || '/' then p->>'foto2' else '' end, sk, i);
  select sum(q.skor), sum(q.j), string_agg(q.teks, '; ' order by q.id) into sk, jml, ind from (
   select z.id, z.skor, (select count(*) from jsonb_array_elements(z.indikator) e where (e->>'s')::int > 0) j, (select string_agg(e->>'n', '; ') from jsonb_array_elements(z.indikator) e where (e->>'s')::int > 0) teks
   from public.presensi_bukti z where z.presensi = r.id) q;
  -- satu indikator saja tidak pernah cukup untuk disebut anomali
  nl := case when sk >= 60 and jml >= 2 then 'Terindikasi Anomali' when sk >= 20 then 'Perlu Pemeriksaan' else 'Valid' end; lama := r.nilai;
  update public.presensi set risiko = sk, nilai = nl, indikator = left(coalesce(ind, ''), 900),
   verifikasi = case when verifikasi = 'Valid' and nl <> 'Valid' and nl is distinct from lama then '' else verifikasi end where id = r.id;
  if nl = 'Terindikasi Anomali' and lama <> nl then
   perform public.eo_notif_peran(array['SUPER', 'VERIFIKATOR'], null, 'ANOMALI', 'Presensi tidak wajar: ' || r.nama, ind, 'periksa:' || r.id, 'anomali:' || r.id);
   perform public.eo_notif_pengawas(x, null, 'ANOMALI', 'Presensi tidak wajar: ' || r.nama, ind, 'periksa:' || r.id, 'anomali:' || r.id);
  end if;
  end loop;
end $$;

