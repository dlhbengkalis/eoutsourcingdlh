-- Bagian 2 dari 2 (lanjutan)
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
