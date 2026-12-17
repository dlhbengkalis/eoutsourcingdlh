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

-- (lanjutan)
/* daftar pemeriksaan dan putusan manual */
create function public.eo_boleh_periksa(u jsonb, r public.presensi) returns boolean language sql stable as $$
  select case public.eo_peran(u->>'peran') when 'SUPER' then true when 'VERIFIKATOR' then true
  when 'PENGAWAS' then public.eo_anggota(u->>'id', r.no_id) and not exists (select 1 from public.presensi_bukti b where b.presensi = r.id and b.akun = (u->>'auth')::uuid) else false end $$;
create function public.eo_periksa_list(f jsonb) returns jsonb language plpgsql stable as $$
declare u jsonb := public.eo_auth('admin'); pr text := public.eo_peran(u->>'peran'); d1 date; d2 date; v_q text; n int; h jsonb; r jsonb;
begin
  if pr = '' then perform public.eo_fail('Akses ditolak.', 'FORBIDDEN'); end if;
  f := coalesce(f, '{}'::jsonb); d1 := public.eo_tgl(f->>'dari'); d2 := public.eo_tgl(f->>'sampai'); v_q := lower(trim(coalesce(f->>'q', '')));
  with x as (
  select p.*, coalesce(t.kategori, '') kategori, coalesce(t.tempat_tugas, '') tt, case when p.verifikasi in ('Valid', 'Tidak Valid') then 'selesai' else 'terbuka' end tindak
   from public.presensi p left join public.tenaga t on t.no_id = p.no_id
  where p.jenis = 'HADIR' and p.nilai <> '' and (pr <> 'PENGAWAS' or public.eo_anggota(u->>'id', p.no_id)) and (coalesce(f->>'id', '') = '' or p.id = f->>'id')
   and (coalesce(f->>'id', '') <> '' or ((d1 is null or p.tanggal >= d1) and (d2 is null or p.tanggal <= d2)))
   and (coalesce(f->>'bidang', '') = '' or p.bidang = f->>'bidang') and (v_q = '' or lower(p.nama) like '%' || v_q || '%' or lower(p.no_id) like '%' || v_q || '%')),
  s as (select * from x where (coalesce(f->>'nilai', '') = '' or nilai = f->>'nilai') and (coalesce(f->>'tindak', '') = '' or tindak = f->>'tindak')),
  l as (select * from s order by (tindak = 'terbuka') desc, risiko desc, tanggal desc, seq desc limit 500)
  select (select count(*) from s), (select jsonb_build_object('Valid', count(*) filter (where nilai = 'Valid'), 'Perlu Pemeriksaan', count(*) filter (where nilai = 'Perlu Pemeriksaan'),
   'Terindikasi Anomali', count(*) filter (where nilai = 'Terindikasi Anomali'), 'terbuka', count(*) filter (where nilai <> 'Valid' and tindak = 'terbuka')) from x),
  coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'tanggal', to_char(l.tanggal, 'YYYY-MM-DD'), 'no_id', l.no_id, 'nama', l.nama, 'bidang', l.bidang, 'tt', l.tt, 'status', l.status, 'jam_masuk', coalesce(to_char(l.jam_masuk, 'HH24:MI'), ''),
   'jam_pulang', coalesce(to_char(l.jam_pulang, 'HH24:MI'), ''), 'nilai', l.nilai, 'risiko', l.risiko, 'indikator', l.indikator, 'verifikasi', l.verifikasi, 'catatan', l.catatan_admin, 'oleh', l.diperiksa_oleh, 'waktu_periksa', l.tgl_periksa, 'dicatat_oleh', l.dicatat_oleh,
   'boleh', public.eo_boleh_periksa(u, (select p from public.presensi p where p.id = l.id))) || case when coalesce(f->>'id', '') = '' then '{}'::jsonb else jsonb_build_object('riwayat', public.eo_riw_json('PERIKSA', l.id),
   'bukti', (select coalesce(jsonb_agg(jsonb_build_object('tahap', b.tahap, 'waktu', to_char(b.waktu at time zone public.eo_tz(), 'YYYY-MM-DD HH24:MI:SS'), 'lat', b.lat, 'lng', b.lng, 'akurasi', round(b.akurasi::numeric, 1), 'sumber', b.sumber, 'wajah', b.wajah, 'kode', b.kode,
   'foto', b.foto, 'foto2', b.foto2, 'perangkat', left(b.perangkat, 8), 'indikator', b.indikator) order by b.id), '[]'::jsonb) from public.presensi_bukti b where b.presensi = l.id)) end
   order by (l.tindak = 'terbuka') desc, l.risiko desc, l.tanggal desc, l.seq desc), '[]'::jsonb) into n, h, r from l;
  return jsonb_build_object('total', n, 'hitung', h, 'rows', r);
end $$;
create function public.eo_periksa_putus(p_id text, p_hasil text, p_catatan text) returns jsonb language plpgsql as $$
declare u jsonb := public.eo_auth('admin'); r public.presensi; c text := trim(coalesce(p_catatan, ''));
begin
  if p_hasil not in ('Valid', 'Tidak Valid', 'Perlu Pemeriksaan') then perform public.eo_fail('Hasil pemeriksaan tidak dikenal.'); end if;
  select * into r from public.presensi where id = p_id for update;
  if not found or (public.eo_peran(u->>'peran') = 'PENGAWAS' and not public.eo_anggota(u->>'id', r.no_id)) then perform public.eo_fail('Data presensi tidak ditemukan.'); end if;
  if not public.eo_boleh_periksa(u, r) then perform public.eo_fail('Anda tidak berwenang memeriksa presensi ini. Presensi yang Anda catat sendiri diperiksa administrator.', 'FORBIDDEN'); end if;
  if length(c) < 5 or length(c) > 300 then perform public.eo_fail('Catatan pemeriksaan wajib diisi, 5 sampai 300 karakter.'); end if;
  update public.presensi set verifikasi = case when p_hasil = 'Perlu Pemeriksaan' then 'Menunggu' else p_hasil end, catatan_admin = c, diperiksa_oleh = u->>'id', tgl_periksa = to_char(now() at time zone public.eo_tz(), 'YYYY-MM-DD HH24:MI:SS') where id = r.id;
  perform public.eo_riw(u, 'PERIKSA', r.id, coalesce(nullif(r.verifikasi, ''), r.nilai), p_hasil, c);
  if p_hasil = 'Tidak Valid' then perform public.eo_notif('T:' || r.no_id, 'PRESENSI', 'Presensi Anda dinyatakan tidak valid', to_char(r.tanggal, 'DD-MM-YYYY') || '. Catatan: ' || c, 'riwayat', 'periksa:' || r.id || ':' || txid_current()); end if;
  return to_jsonb(true);
end $$;

/* ---------- laporan pekerjaan regu ---------- */
create table public.laporan_regu (
  seq bigint generated always as identity, id text primary key, tanggal date not null, pengawas text not null, nama_pengawas text not null, jenis text not null default '', uraian text not null default '', lokasi text not null default '',
  anggota text[] not null default '{}', regu text[] not null default '{}', dijadwalkan text[] not null default '{}', hasil text not null default '', volume numeric, satuan text not null default '', capaian int check (capaian between 0 and 100), kendala text not null default '',
  foto_sebelum text not null default '', foto_sesudah text not null default '', status text not null default 'Draft' check (status in ('Draft', 'Terkirim', 'Diperiksa', 'Perlu Perbaikan')),
  dibuat timestamptz not null default now(), dikirim timestamptz, diperiksa_oleh text not null default '', diperiksa_pada timestamptz, catatan text not null default '');
create index laporan_regu_tanggal_idx on public.laporan_regu (tanggal desc, pengawas);

create function public.eo_lapregu_simpan(p jsonb) returns jsonb language plpgsql as $$
declare u jsonb := public.eo_adm('pengawas'); r public.laporan_regu; baru boolean := coalesce(p->>'id', '') = ''; kirim boolean := coalesce(p->>'kirim', '') = 'true'; d date; ang text[]; rg text[]; jdw text[]; x text; fa text[]; fb text[]; v numeric; c int; lama text;
begin
  if not baru then
  select * into r from public.laporan_regu where id = p->>'id' and pengawas = u->>'id' for update;
  if not found then perform public.eo_fail('Laporan tidak ditemukan.'); end if;
  if r.status not in ('Draft', 'Perlu Perbaikan') then perform public.eo_fail('Laporan berstatus ' || r.status || ' tidak dapat diubah.', 'KONFLIK'); end if;
  end if;
  lama := coalesce(r.status, ''); d := public.eo_tgl(p->>'tanggal');
  if d is null then perform public.eo_fail('Tanggal pelaksanaan wajib diisi.'); end if;
  if d > public.eo_hari_ini() or (baru and d < public.eo_hari_ini() - 31) then perform public.eo_fail('Tanggal pelaksanaan harus dalam 31 hari terakhir.'); end if;
  select coalesce(array_agg(distinct y), '{}') into ang from jsonb_array_elements_text(case when jsonb_typeof(p->'anggota') = 'array' then p->'anggota' else '[]'::jsonb end) y;
  foreach x in array ang loop
  if not (x = any (coalesce(r.regu, '{}'))) and not public.eo_anggota(u->>'id', x) then perform public.eo_fail('Ada petugas yang bukan anggota regu Anda.'); end if;
  end loop;
  select coalesce(array_agg(y), '{}') into fa from jsonb_array_elements_text(case when jsonb_typeof(p->'foto_sebelum') = 'array' then p->'foto_sebelum' else '[]'::jsonb end) y;
  select coalesce(array_agg(y), '{}') into fb from jsonb_array_elements_text(case when jsonb_typeof(p->'foto_sesudah') = 'array' then p->'foto_sesudah' else '[]'::jsonb end) y;
  if cardinality(fa) > 4 or cardinality(fb) > 4 then perform public.eo_fail('Foto paling banyak 4 untuk tiap bagian.'); end if;
  foreach x in array fa || fb loop if left(x, 37) <> (u->>'auth') || '/' or x !~ '^[A-Za-z0-9/_-]+\.jpg$' then perform public.eo_fail('Foto tidak valid.'); end if; end loop;
  if trim(coalesce(p->>'volume', '')) <> '' then v := public.eo_num(replace(p->>'volume', ',', '.')); if v is null or v <= 0 or v > 1000000 then perform public.eo_fail('Volume harus berupa angka lebih dari 0.'); end if; end if;
  if v is not null and trim(coalesce(p->>'satuan', '')) = '' then perform public.eo_fail('Satuan volume wajib dipilih.'); end if;
  if trim(coalesce(p->>'capaian', '')) <> '' then if (p->>'capaian') !~ '^(\d|[1-9]\d|100)$' then perform public.eo_fail('Capaian harus 0 sampai 100 persen.'); end if; c := (p->>'capaian')::int; end if;
  foreach x in array array['jenis', 'lokasi'] loop if length(coalesce(p->>x, '')) > 150 then perform public.eo_fail('Isian ' || x || ' maksimal 150 karakter.'); end if; end loop;
  foreach x in array array['uraian', 'hasil', 'kendala'] loop if length(coalesce(p->>x, '')) > 1500 then perform public.eo_fail('Isian ' || x || ' maksimal 1.500 karakter.'); end if; end loop;
  if kirim then
  if trim(coalesce(p->>'jenis', '')) = '' then perform public.eo_fail('Jenis pekerjaan wajib diisi.'); end if;
  if length(trim(coalesce(p->>'uraian', ''))) < 10 then perform public.eo_fail('Uraian pekerjaan minimal 10 karakter.'); end if;
  if trim(coalesce(p->>'lokasi', '')) = '' then perform public.eo_fail('Lokasi pekerjaan wajib diisi.'); end if;
  if length(trim(coalesce(p->>'hasil', ''))) < 5 then perform public.eo_fail('Hasil pekerjaan wajib diisi.'); end if;
  if cardinality(ang) = 0 then perform public.eo_fail('Pilih tenaga kerja yang terlibat.'); end if;
  end if;
  -- potret regu dan jadwal pada tanggal laporan
  select coalesce(array_agg(t.no_id), '{}'), coalesce(array_agg(t.no_id) filter (where public.eo_kerja(t, public.eo_jadwal_for(t), d)), '{}') into rg, jdw
  from public.pengawas_regu g join public.tenaga t on t.no_id = g.no_id where g.pengawas = u->>'id' and t.status <> 'Nonaktif';
  select coalesce(array_agg(distinct y), '{}') into rg from unnest(rg || ang) y;
  if baru then r.id := 'LR' || to_char(d, 'YYYYMMDD') || '-' || upper(substr(md5(random()::text || clock_timestamp()::text), 1, 6));
  insert into public.laporan_regu (id, tanggal, pengawas, nama_pengawas) values (r.id, d, u->>'id', u->>'nama'); end if;
  update public.laporan_regu set tanggal = d, nama_pengawas = u->>'nama', jenis = trim(coalesce(p->>'jenis', '')), uraian = trim(coalesce(p->>'uraian', '')), lokasi = trim(coalesce(p->>'lokasi', '')), anggota = ang, regu = rg, dijadwalkan = jdw,
  hasil = trim(coalesce(p->>'hasil', '')), volume = v, satuan = case when v is null then '' else trim(p->>'satuan') end, capaian = c, kendala = trim(coalesce(p->>'kendala', '')), foto_sebelum = array_to_string(fa, ','), foto_sesudah = array_to_string(fb, ','),
  status = case when kirim then 'Terkirim' else status end, dikirim = case when kirim then now() else dikirim end where id = r.id;
  if kirim or baru then perform public.eo_riw(u, 'LAPREGU', r.id, lama, case when kirim then 'Terkirim' else 'Draft' end, trim(coalesce(p->>'jenis', '')) || ' ' || to_char(d, 'DD-MM-YYYY')); end if;
  if kirim then perform public.eo_notif_peran(array['SUPER', 'VERIFIKATOR'], null, 'LAPORAN', case when lama = 'Perlu Perbaikan' then 'Laporan regu sudah diperbaiki' else 'Laporan regu baru' end, (u->>'nama') || ': ' || trim(p->>'jenis') || ', ' || to_char(d, 'DD-MM-YYYY'), 'lapregu:' || r.id, 'lapregu:' || r.id || ':' || txid_current()); end if;
  return jsonb_build_object('id', r.id, 'status', case when kirim then 'Terkirim' else coalesce(nullif(lama, ''), 'Draft') end);
end $$;
create function public.eo_lapregu_hapus(p_id text) returns jsonb language plpgsql as $$
declare u jsonb := public.eo_adm('pengawas');
begin
  delete from public.laporan_regu where id = p_id and pengawas = u->>'id' and status = 'Draft';
  if not found then perform public.eo_fail('Hanya draft milik Anda yang dapat dihapus.'); end if;
  perform public.eo_riw(u, 'LAPREGU', p_id, 'Draft', 'Dihapus', ''); return to_jsonb(true);
end $$;
create function public.eo_lapregu_periksa(p_id text, p_hasil text, p_catatan text) returns jsonb language plpgsql as $$
declare u jsonb := public.eo_adm('verif'); r public.laporan_regu; c text := trim(coalesce(p_catatan, ''));
begin
  if p_hasil not in ('Diperiksa', 'Perlu Perbaikan') then perform public.eo_fail('Status tidak dikenal.'); end if;
  select * into r from public.laporan_regu where id = p_id and status <> 'Draft' for update;
  if not found then perform public.eo_fail('Laporan tidak ditemukan.'); end if;
  if r.status = 'Perlu Perbaikan' then perform public.eo_fail('Laporan ini masih diperbaiki pengawas.', 'KONFLIK'); end if;
  if length(c) > 500 then perform public.eo_fail('Catatan maksimal 500 karakter.'); end if;
  if p_hasil = 'Perlu Perbaikan' and length(c) < 5 then perform public.eo_fail('Tuliskan apa yang perlu diperbaiki (min. 5 karakter).'); end if;
  update public.laporan_regu set status = p_hasil, catatan = c, diperiksa_oleh = u->>'id', diperiksa_pada = now() where id = r.id;
  perform public.eo_riw(u, 'LAPREGU', r.id, r.status, p_hasil, c);
  perform public.eo_notif('A:' || r.pengawas, 'LAPORAN', case p_hasil when 'Diperiksa' then 'Laporan regu sudah diperiksa' else 'Laporan regu perlu perbaikan' end, r.jenis || ', ' || to_char(r.tanggal, 'DD-MM-YYYY') || case when c <> '' then '. Catatan: ' || c else '' end, 'lapregu:' || r.id, 'lapperiksa:' || r.id || ':' || txid_current());
  return to_jsonb(true);
end $$;
create function public.eo_hadir_ids(p_ids text[], d date) returns text[] language sql stable as $$
  select coalesce(array_agg(no_id), '{}') from public.presensi where tanggal = d and no_id = any (p_ids) and status in ('Hadir', 'Terlambat', 'Dinas') $$;
create function public.eo_lapregu_list(f jsonb) returns jsonb language plpgsql stable as $$
declare u jsonb := public.eo_auth('admin'); pr text := public.eo_peran(u->>'peran'); d1 date; d2 date; v_q text; n int; h jsonb; r jsonb; akhir bigint; cur bigint;
begin
  if pr = '' then perform public.eo_fail('Akses ditolak.', 'FORBIDDEN'); end if;
  f := coalesce(f, '{}'::jsonb); d1 := public.eo_tgl(f->>'dari'); d2 := public.eo_tgl(f->>'sampai'); v_q := lower(trim(coalesce(f->>'q', ''))); cur := case when f->>'kursor' ~ '^\d{1,18}$' then (f->>'kursor')::bigint end;
  with x as (select * from public.laporan_regu l where case when pr = 'PENGAWAS' then l.pengawas = u->>'id' else l.status <> 'Draft' end and (coalesce(f->>'id', '') = '' or l.id = f->>'id')
   and (coalesce(f->>'id', '') <> '' or ((d1 is null or l.tanggal >= d1) and (d2 is null or l.tanggal <= d2))) and (coalesce(f->>'pengawas', '') = '' or l.pengawas = f->>'pengawas')
   and (v_q = '' or lower(concat_ws(' ', l.jenis, l.uraian, l.lokasi, l.nama_pengawas)) like '%' || v_q || '%')),
  s as (select * from x where coalesce(f->>'status', '') = '' or status = f->>'status'),
  l as (select s.*, public.eo_hadir_ids(s.regu, s.tanggal) had from s where cur is null or s.seq < cur order by s.seq desc limit 500)
  select (select count(*) from s), (select coalesce(jsonb_object_agg(status, c), '{}'::jsonb) from (select status, count(*) c from x group by status) z), min(l.seq),
  coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'tanggal', to_char(l.tanggal, 'YYYY-MM-DD'), 'pengawas', l.pengawas, 'nama_pengawas', l.nama_pengawas, 'jenis', l.jenis, 'uraian', l.uraian, 'lokasi', l.lokasi, 'hasil', l.hasil, 'volume', l.volume, 'satuan', l.satuan,
   'capaian', l.capaian, 'kendala', l.kendala, 'foto_sebelum', l.foto_sebelum, 'foto_sesudah', l.foto_sesudah, 'status', l.status, 'catatan', l.catatan, 'dikirim', public.eo_waktu(l.dikirim), 'diperiksa', public.eo_waktu(l.diperiksa_pada), 'pemeriksa', l.diperiksa_oleh,
   'dijadwalkan', cardinality(l.dijadwalkan), 'hadir', cardinality(l.had), 'jumlah', cardinality(l.anggota), 'tak_hadir', (select count(*) from unnest(l.anggota) a where a <> all (l.had)), 'regu', cardinality(l.regu), 'anggota', to_jsonb(l.anggota))
   || case when coalesce(f->>'id', '') = '' then '{}'::jsonb else jsonb_build_object('riwayat', public.eo_riw_json('LAPREGU', l.id), 'petugas', (select coalesce(jsonb_agg(jsonb_build_object('no_id', y, 'nama', coalesce(t.nama, y), 'ikut', y = any (l.anggota),
   'jadwal', y = any (l.dijadwalkan), 'hadir', y = any (l.had), 'status', coalesce(p.status, '')) order by coalesce(t.nama, y)), '[]'::jsonb) from unnest(l.regu) y left join public.tenaga t on t.no_id = y left join public.presensi p on p.no_id = y and p.tanggal = l.tanggal)) end
   order by l.seq desc), '[]'::jsonb) into n, h, akhir, r from l;
  return jsonb_build_object('total', n, 'hitung', h, 'rows', r, 'kursor', case when jsonb_array_length(r) = 500 then akhir::text else '' end);
end $$;
/* perbandingan jadwal, hadir, dan dilaporkan per regu pada satu tanggal, termasuk regu yang belum melapor */
create function public.eo_lapregu_banding(p_tgl text) returns jsonb language plpgsql stable as $$
declare u jsonb := public.eo_auth('admin'); pr text := public.eo_peran(u->>'peran'); d date := coalesce(public.eo_tgl(p_tgl), public.eo_hari_ini());
begin
  if pr = '' then perform public.eo_fail('Akses ditolak.', 'FORBIDDEN'); end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('pengawas', q.username, 'nama', q.nama, 'regu', cardinality(q.ids), 'dijadwalkan', cardinality(q.jd), 'hadir', cardinality(public.eo_hadir_ids(q.ids, d)),
   'dilaporkan', (select count(distinct a) from public.laporan_regu l, unnest(l.anggota) a where l.pengawas = q.username and l.tanggal = d and l.status <> 'Draft'),
   'laporan', (select count(*) from public.laporan_regu l where l.pengawas = q.username and l.tanggal = d and l.status <> 'Draft')) order by q.nama), '[]'::jsonb)
  from (select a.username, a.nama, array_agg(t.no_id) ids, coalesce(array_agg(t.no_id) filter (where public.eo_kerja(t, public.eo_jadwal_for(t), d)), '{}') jd
   from public.admin_akun a join public.pengawas_regu g on g.pengawas = a.username join public.tenaga t on t.no_id = g.no_id and t.status <> 'Nonaktif'
   where a.status = 'Aktif' and public.eo_peran(a.peran) = 'PENGAWAS' and (pr <> 'PENGAWAS' or a.username = u->>'id') group by a.username, a.nama) q);
end $$;

/* ---------- pengingat berkala (pg_cron tiap 10 menit) ---------- */
create function public.eo_notif_berkala(p_now timestamptz default now()) returns int language plpgsql security definer set search_path to 'public' as $$
declare v_lok timestamp := p_now at time zone public.eo_tz(); d date := v_lok::date; nm int := extract(hour from v_lok)::int * 60 + extract(minute from v_lok)::int; ds text := to_char(d, 'YYYY-MM-DD'); gm int; gp int; n0 bigint; n1 bigint; teks text; jml int;
begin
  select coalesce(max(id), 0) into n0 from public.notifikasi;
  create temp table _nb on commit drop as
  select t.no_id, t.nama, (t.auth_id is not null and t.ganti_pin <> 'YA') aktif, g.pengawas, public.eo_tomin(j.jd->>'jam_masuk') jm, public.eo_tomin(j.jd->>'jam_pulang') jp, coalesce(public.eo_num(j.jd->>'toleransi_menit'), 0)::int tol,
   coalesce((j.jd->>'lintas')::boolean, false) lintas, public.eo_kerja(t, j.jd, d) kerja, p.status, p.jenis, p.jam_masuk, p.jam_pulang, y.id kemarin,
   exists (select 1 from public.pengajuan z where z.no_id = t.no_id and z.status = 'Menunggu' and d between z.mulai and z.selesai) ajuan, j.jd->>'jam_masuk' tjm, j.jd->>'jam_pulang' tjp
   from public.tenaga t cross join lateral (select public.eo_jadwal_for(t) jd) j
   left join public.pengawas_regu g on g.no_id = t.no_id and exists (select 1 from public.admin_akun a where a.username = g.pengawas and a.status = 'Aktif' and public.eo_peran(a.peran) = 'PENGAWAS')
   left join public.presensi p on p.no_id = t.no_id and p.tanggal = d
   left join public.presensi y on y.no_id = t.no_id and y.tanggal = d - 1 and y.jenis = 'HADIR' and y.jam_pulang is null and coalesce((j.jd->>'lintas')::boolean, false)
  where t.status <> 'Nonaktif' and (g.no_id is not null or (t.auth_id is not null and t.ganti_pin <> 'YA'));
  -- tenaga: hanya yang akunnya sudah dipakai
  perform public.eo_notif('T:' || no_id, 'PENGINGAT', 'Waktunya presensi masuk', 'Jam masuk Anda ' || tjm || '. Anda belum presensi masuk hari ini.', 'home', 'masuk:' || ds) from _nb
  where aktif and kerja and not ajuan and status is null and nm between jm - 20 and jm + tol + 30;
  perform public.eo_notif('T:' || no_id, 'PENGINGAT', 'Waktunya presensi pulang', 'Jam pulang Anda ' || tjp || '. Anda belum presensi pulang.', 'home', 'pulang:' || ds) from _nb
  where aktif and nm between jp and jp + 120 and ((not lintas and jenis = 'HADIR' and jam_masuk is not null and jam_pulang is null) or (lintas and kemarin is not null));
  -- pengawas
  perform public.eo_notif('A:' || pengawas, 'REGU', count(*) || ' anggota regu belum presensi', 'Jadwal masuk ' || min(tjm) || ': ' || string_agg(nama, ', ' order by nama), 'regu', 'belum:' || ds || ':' || jm) from _nb
  where pengawas is not null and kerja and status is null and nm between jm + tol + 10 and jm + tol + 59 group by pengawas, jm;
  perform public.eo_notif('A:' || pengawas, 'REGU', concat_ws(', ', nullif(count(*) filter (where status = 'Terlambat'), 0) || ' terlambat', nullif(count(*) filter (where status is null), 0) || ' belum presensi'),
   string_agg(nama || case when status is null then ' (belum)' else ' (terlambat)' end, ', ' order by status nulls first, nama), 'regu', 'telat:' || ds || ':' || jm) from _nb
  where pengawas is not null and kerja and (status is null or status = 'Terlambat') and nm between jm + tol + 60 and jm + tol + 180 group by pengawas, jm;
  perform public.eo_notif('A:' || pengawas, 'REGU', count(*) || ' anggota regu tidak presensi hari ini', string_agg(nama, ', ' order by nama), 'regu', 'absen:' || ds || ':' || jp) from _nb
  where pengawas is not null and kerja and status is null and not lintas and nm between jp + 30 and jp + 150 group by pengawas, jp;
  perform public.eo_notif('A:' || q.pengawas, 'LAPORAN', 'Laporan pekerjaan regu belum dikirim', q.n || ' anggota hadir hari ini. Kirim laporan pekerjaan sebelum selesai bertugas.', 'lapregu', 'lapor:' || ds)
  from (select pengawas, count(*) n from _nb where pengawas is not null and jenis = 'HADIR' and not lintas and nm between jp - 30 and jp + 180 group by pengawas) q
  where not exists (select 1 from public.laporan_regu l where l.pengawas = q.pengawas and l.tanggal = d and l.status <> 'Draft');
  -- administrator: satu ringkasan per hari
  gm := public.eo_tomin(public.eo_set('jam_masuk')) + coalesce(public.eo_num(public.eo_set('toleransi_menit')), 0)::int; gp := public.eo_tomin(public.eo_set('jam_pulang'));
  if nm between gm + 60 and gm + 240 then
  select count(*), string_agg(a.nama || ' (' || q.n || ')', ', ' order by q.n desc) into jml, teks from (select pengawas, count(*) n from _nb where pengawas is not null and kerja and status is null and jm + tol + 60 <= nm group by pengawas) q join public.admin_akun a on a.username = q.pengawas;
  if jml > 0 then perform public.eo_notif_peran(array['SUPER', 'VERIFIKATOR'], null, 'REGU', jml || ' regu belum menyelesaikan presensi', 'Jumlah belum presensi: ' || teks, 'pres', 'regu:' || ds); end if;
  end if;
  if nm between gp + 60 and gp + 240 then
  select count(*), string_agg(a.nama, ', ' order by a.nama) into jml, teks from (select distinct pengawas from _nb where pengawas is not null and jenis = 'HADIR') q join public.admin_akun a on a.username = q.pengawas
  where not exists (select 1 from public.laporan_regu l where l.pengawas = q.pengawas and l.tanggal = d and l.status <> 'Draft');
  if jml > 0 then perform public.eo_notif_peran(array['SUPER', 'VERIFIKATOR'], null, 'LAPORAN', jml || ' regu belum mengirim laporan', teks, 'lapregu', 'laporan:' || ds); end if;
  end if;
  drop table _nb;
  delete from public.notifikasi where dibuat < p_now - interval '90 days' or (kategori = 'PENGINGAT' and dibuat < p_now - interval '14 days');
  delete from public.tantangan where dibuat < p_now - interval '2 days';
  select count(*) into n1 from public.notifikasi where id > n0;
  return n1;
end $$;

/* ---------- kontak bantuan untuk halaman masuk (satu-satunya data yang terbuka tanpa login) ---------- */
create function public.eo_bantuan() returns jsonb language sql stable security definer set search_path to 'public' as $$
  select jsonb_build_object('nama', public.eo_set('bantuan_nama'), 'wa', public.eo_set('bantuan_wa'), 'ket', public.eo_set('bantuan_ket')) $$;

/* ---------- sambungkan ke jalur yang sudah ada ---------- */
create or replace function public.eo_sekali(p_fn text, p jsonb) returns jsonb language plpgsql as $$
declare k text := left(coalesce(p->>'uid', ''), 60); r jsonb; u jsonb := public.eo_auth(null); d text; ids text[];
begin
  if k <> '' then
  k := auth.uid()::text || ':' || p_fn || ':' || k;
  perform pg_advisory_xact_lock(hashtext(k));
  select hasil into r from public.kiriman where kunci = k;
  if found then return r || jsonb_build_object('ulang', true, 'serverMs', floor(extract(epoch from clock_timestamp()) * 1000)); end if;
  end if;
  if p_fn in ('apiPresensi', 'apiReguPresensi') and p->>'aksi' in ('IZIN', 'SAKIT', 'CUTI') then
  -- aplikasi versi lama / antrean lama: diarahkan ke alur persetujuan, bukan langsung tercatat
  perform public.eo_auth(case p_fn when 'apiPresensi' then 'tenaga' else 'admin' end);
  if p_fn = 'apiReguPresensi' then perform public.eo_adm('pengawas'); end if;
  d := to_char((select v_now from public.eo_now_for(p, 48)) at time zone public.eo_tz(), 'YYYY-MM-DD');
  r := public.eo_pengajuan_buat(p || jsonb_build_object('jenis', p->>'aksi', 'mulai', d, 'selesai', d, 'alasan', p->>'ket', 'lampiran', '[]'::jsonb));
  r := jsonb_build_object('serverMs', floor(extract(epoch from clock_timestamp()) * 1000), 'presensi', null, 'pengajuan', true, 'gagal', r->'gagal', 'ok', (select coalesce(jsonb_agg(x->>'no_id'), '[]'::jsonb) from jsonb_array_elements(r->'ok') x));
  else
  r := case p_fn when 'apiPresensi' then public.eo_presensi(p) when 'apiReguPresensi' then public.eo_regu_presensi(p)
   when 'apiPengajuanBuat' then public.eo_pengajuan_buat(p) when 'apiLapReguSimpan' then public.eo_lapregu_simpan(p) end;
  if p_fn in ('apiPresensi', 'apiReguPresensi') and p->>'aksi' in ('MASUK', 'PULANG') then
   ids := case p_fn when 'apiPresensi' then array[u->>'id'] else array(select jsonb_array_elements_text(r->'ok')) end;
   begin perform public.eo_nilai_presensi(u, p, p->>'aksi', ids);    -- penilaian tidak boleh menggagalkan presensi
   exception when others then raise warning 'eo_nilai_presensi: % %', sqlstate, sqlerrm; end;
  end if;
  end if;
  if k <> '' then
  insert into public.kiriman (kunci, hasil) values (k, r);
  delete from public.kiriman where dibuat < now() - interval '30 days';
  end if;
  return r;
end $$;
select pg_temp.ganti('public.api(text,jsonb)', $$  case fn
$$, $$  case fn
  when 'apiNotifList' then r := public.eo_notif_list(args->0);
  when 'apiNotifBaca' then r := public.eo_notif_baca(args->0);
  when 'apiInstruksi' then r := public.eo_instruksi(args->0);
  when 'apiPengajuanBuat' then r := public.eo_sekali('apiPengajuanBuat', args->0);
  when 'apiPengajuanList' then r := public.eo_pengajuan_list(args->0);
  when 'apiPengajuanPutus' then r := public.eo_pengajuan_putus(args->>0, args->>1, args->>2);
  when 'apiPengajuanTarik' then r := public.eo_pengajuan_tarik(args->>0);
  when 'apiTantangan' then r := public.eo_tantangan(args->>0);
  when 'apiPeriksaList' then r := public.eo_periksa_list(args->0);
  when 'apiPeriksaPutus' then r := public.eo_periksa_putus(args->>0, args->>1, args->>2);
  when 'apiLapReguSimpan' then r := public.eo_sekali('apiLapReguSimpan', args->0);
  when 'apiLapReguHapus' then r := public.eo_lapregu_hapus(args->>0);
  when 'apiLapReguList' then r := public.eo_lapregu_list(args->0);
  when 'apiLapReguPeriksa' then r := public.eo_lapregu_periksa(args->>0, args->>1, args->>2);
  when 'apiLapReguBanding' then r := public.eo_lapregu_banding(args->>0);
$$);
select pg_temp.ganti('public.api(text,jsonb)', 'public.eo_pengaturan_simpan(args->0)', $$public.eo_dengan_jadwal('PENGATURAN', args->0)$$);
select pg_temp.ganti('public.api(text,jsonb)', 'public.eo_jadwal_simpan(args->0)', $$public.eo_dengan_jadwal('JADWAL', args->0)$$);

/* ---------- penyimpanan berkas ---------- */
create function public.eo_foto_regu(p_nama text) returns boolean language sql stable security definer set search_path to 'public' as $$
  select exists (select 1 from public.admin_akun a join public.pengawas_regu g on g.pengawas = a.username join public.tenaga t on t.no_id = g.no_id
   where a.auth_id = auth.uid() and a.status = 'Aktif' and public.eo_peran(a.peran) = 'PENGAWAS' and t.auth_id::text = split_part(p_nama, '/', 1)) $$;
create policy eo_foto_select_regu on storage.objects for select to authenticated using (bucket_id = 'foto' and public.eo_foto_regu(name));
create policy eo_foto_insert_admin on storage.objects for insert to authenticated with check (bucket_id = 'foto' and (storage.foldername(name))[1] = auth.uid()::text and public.eo_is_admin());
do $$ begin
  if to_regclass('storage.buckets') is not null then
  execute $q$update storage.buckets set allowed_mime_types = allowed_mime_types || array['application/pdf'] where id = 'foto' and allowed_mime_types is not null and not ('application/pdf' = any (allowed_mime_types))$q$;
  end if;
end $$;

/* ---------- hak akses ---------- */
do $$ declare f regprocedure; t text; begin
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace and (p.proname like 'eo\_%' or p.proname = 'api') loop
  execute format('revoke execute on function %s from public, anon, authenticated', f); execute format('grant execute on function %s to service_role', f);
  end loop;
  foreach t in array array['riwayat_status', 'notifikasi', 'pengajuan', 'tantangan', 'presensi_bukti', 'laporan_regu'] loop
  execute format('alter table public.%I enable row level security', t); execute format('revoke all on public.%I from public, anon, authenticated', t);
  end loop;
end $$;
grant execute on function public.api(text, jsonb), public.eo_is_admin(), public.eo_is_tenaga(), public.eo_is_pengawas(), public.eo_foto_regu(text) to authenticated;
grant execute on function public.eo_bantuan() to anon, authenticated;
do $$ begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then perform cron.schedule('eo-notif-berkala', '*/10 * * * *', 'select public.eo_notif_berkala()');
  else raise notice 'pg_cron tidak aktif: pengingat berkala belum terjadwal.'; end if;
end $$;
select public.eo_audit('{"id":"sistem","peran":"SISTEM"}', 'MIGRASI', 'Fungsi harian', 'Pengajuan, notifikasi, penilaian presensi, laporan regu, kontak bantuan');
-- pemeriksaan akhir: isi seluruh fungsi harus sama dengan yang sudah diuji, bila tidak semuanya dibatalkan
do $$ begin
  if (select md5(string_agg(replace(prosrc, chr(13), ''), '|' order by proname collate "C", pronargs)) from pg_proc where pronamespace = 'public'::regnamespace and (proname like 'eo\_%' or proname = 'api') and proname <> 'eo_dash') <> '0b23e4f182a3409cce743e6f414e98dc' then
    raise exception 'Isi fungsi tidak sama dengan yang diuji. Semua dibatalkan.';
  end if;
end $$;
commit;
