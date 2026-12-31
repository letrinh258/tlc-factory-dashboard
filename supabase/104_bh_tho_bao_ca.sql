-- GĐ104 (31/12/2026): thợ báo ca từ tài khoản của mình, trưởng bảo hành tiếp nhận ở ô Tạo ca rồi tạo ca ở Nhập ca.
-- Đã gộp vào file 91, 98, 100; chạy riêng được, chạy lại được. Không đổi dữ liệu đang có, chỉ cho phép thêm loại 'bao'.
alter table public.bhtn_docs drop constraint if exists bhtn_docs_kind_check;
alter table public.bhtn_docs add constraint bhtn_docs_kind_check check (kind in ('ca','tram','tk','dm','sp','cap','ung','chi','khac','thuong','doi','dn','nhom','ct','nhac','bao'));

create or replace function public.bhtn_tho_du_lieu() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare m text := public.bhtn_tho_ma(); t jsonb; k jsonb; n text;
begin
  if m is null then return null; end if;
  select data into t from bhtn_docs where kind = 'tram' and id = m; n := t->>'ten';
  select data into k from bhtn_docs where kind = 'tk' and id = m and not deleted;
  return jsonb_build_object(
    'tram', jsonb_build_object('id', m, 'ten', n, 'loai', t->'loai', 'sdt', t->'sdt', 'bd', t->'bd', 'kr', t->'kr', 'cd', k->'cd', 'cds', k->'cds', 'nh', k->'nh', 'stk4', right(k->>'stk', 4)),
    'nhom', (select jsonb_object_agg(id, data) from bhtn_docs where kind = 'nhom' and id = t->>'loai' and not deleted),
    'ca', (select coalesce(jsonb_agg(data - 'tin' - 'giaT' order by id desc), '[]') from bhtn_docs where kind = 'ca' and not deleted and data->>'tho' = n and coalesce((data->>'st')::int, 0) >= 2),
    'cap', (select coalesce(jsonb_agg(data order by id), '[]') from bhtn_docs where kind = 'cap' and not deleted and data->>'tho' = n),
    'dn', (select coalesce(jsonb_object_agg(id, jsonb_build_object('cd', data->'cd')), '{}') from bhtn_docs where kind = 'dn' and not deleted and left(id, length(n) + 1) = n || '|'),
    'thuong', (select coalesce(jsonb_agg(data order by id), '[]') from bhtn_docs where kind = 'thuong' and not deleted and data->>'tho' = n),
    'doi', (select coalesce(jsonb_agg(data order by id), '[]') from bhtn_docs where kind = 'doi' and not deleted and data->>'tho' = n),
    'bao', (select coalesce(jsonb_agg(data order by data->>'tg' desc), '[]') from (select data from bhtn_docs where kind = 'bao' and not deleted and data->>'tram' = m order by data->>'tg' desc limit 50) b),
    'tg', (select data->'tg' from bhtn_docs where kind = 'ct' and not deleted limit 1),
    'dm', (select coalesce(jsonb_agg(data - 'gia' order by data->>'ten'), '[]') from bhtn_docs where kind = 'dm' and not deleted));
end $$;

create or replace function public.bhtn_tom_tat() returns json
language plpgsql stable security definer set search_path = public as $$
declare h date := public.tlc_today();
begin
  if public.bhtn_quyen() < 0 then return null; end if;
  return (with c as (select data, (data->>'st')::int st from bhtn_docs where kind = 'ca' and not deleted),
    n as (select c.data->>'tho' tho, (date_trunc('month', (c.data->>'xong')::date) + interval '24 days')::date han, coalesce((x->>'sl')::numeric, 0) sl
          from c, jsonb_array_elements(case when jsonb_typeof(c.data->'dung') = 'array' then c.data->'dung' else '[]'::jsonb end) x
          where c.st > 2 and coalesce(c.data->>'xong','') <> '' and coalesce(x->>'nhan','') = '' and coalesce(x->>'kth','') = '')
    select json_build_object('quyen', public.bhtn_quyen(), 'tho_bao', (select count(*) from bhtn_docs where kind = 'bao' and not deleted and data->>'tt' = 'cho'),
      'moi', (select count(*) from c where st = 0), 'cho_giao', (select count(*) from c where st = 1),
      'dang', (select count(*) from c where st = 2), 'cho_ho_so', (select count(*) from c where st = 3),
      'qua_han', (select count(*) from c where st < 3 and h - (data->>'ngay')::date > 3),
      'no_tra', (select coalesce(sum(sl), 0) from n where han <= h), 'no_nguoi', (select count(distinct tho) from n where han <= h)));
end $$;

-- Thợ báo ca mới: tên khách, số điện thoại, địa chỉ, tình trạng lỗi. huy=true: rút lại khi chưa ai tiếp nhận.
create or replace function public.bhtn_tho_bao_ca(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare m text := public.bhtn_tho_ma(); n text; cur bhtn_docs; d jsonb; i text := p->>'id'; ten text := trim(coalesce(p->>'ten','')); sdt text := trim(coalesce(p->>'sdt',''));
  dc text := trim(coalesce(p->>'dc','')); loi text := trim(coalesce(p->>'loi','')); so text;
begin
  if m is null then raise exception 'Tài khoản không dùng được. Liên hệ nhà máy'; end if;
  if i is null or i !~ '^b[a-z0-9]{10,30}$' then raise exception 'Mã báo ca không hợp lệ'; end if;
  select data->>'ten' into n from bhtn_docs where kind = 'tram' and id = m;
  select * into cur from bhtn_docs where kind = 'bao' and id = i for update;
  if cur.id is not null and cur.data->>'tram' is distinct from m then raise exception 'Mã báo ca không hợp lệ'; end if;
  if coalesce((p->>'huy')::boolean, false) then
    if cur.id is null then raise exception 'Không tìm thấy ca đã báo'; end if;
    if cur.data->>'tt' <> 'cho' then raise exception 'Ca này đã được xử lý, không rút lại được'; end if;
    update bhtn_docs set data = data || '{"tt":"huy"}'::jsonb, ver = ver + 1, updated_at = clock_timestamp(), updated_by = null where kind = 'bao' and id = i returning data into d;
    return d;
  end if;
  if cur.id is not null then return cur.data; end if;   -- bấm gửi lại do mạng chậm
  so := regexp_replace(sdt, '\D', '', 'g');
  if length(ten) not between 2 and 120 then raise exception 'Điền tên khách hàng'; end if;
  if length(so) not between 9 and 12 then raise exception 'Số điện thoại chưa đúng'; end if;
  if length(dc) not between 3 and 300 then raise exception 'Điền địa chỉ'; end if;
  if length(loi) not between 2 and 1000 then raise exception 'Điền tình trạng lỗi, không quá 1000 ký tự'; end if;
  if exists(select 1 from bhtn_docs where kind = 'bao' and not deleted and data->>'tram' = m and data->>'tt' = 'cho' and regexp_replace(data->>'sdt', '\D', '', 'g') = so and data->>'loi' = loi) then raise exception 'Ca này bạn đã báo, đang chờ tiếp nhận'; end if;
  if (select count(*) from bhtn_docs where kind = 'bao' and data->>'tram' = m and data->>'ngay' = to_char(public.tlc_today(), 'YYYY-MM-DD')) >= 50 then raise exception 'Hôm nay đã báo quá 50 ca. Liên hệ bộ phận Bảo hành'; end if;
  d := jsonb_build_object('id', i, 'ten', ten, 'sdt', sdt, 'dc', dc, 'loi', loi, 'tho', n, 'tram', m, 'tt', 'cho',
    'ngay', to_char(public.tlc_today(), 'YYYY-MM-DD'), 'tg', to_char(now() at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'));
  insert into bhtn_docs(kind, id, data) values ('bao', i, d);
  return d;
end $$;
revoke all on function public.bhtn_tho_bao_ca(jsonb) from public, anon;
grant execute on function public.bhtn_tho_bao_ca(jsonb) to authenticated;

create or replace function public.bhtn_push_viec()
returns table(alert_key text, title text, body text, url text, sub_id bigint, endpoint text, p256dh text, auth_key text)
language sql stable security definer set search_path = public as $$
  with g as (select extract(hour from now() at time zone 'Asia/Ho_Chi_Minh')::int h, public.tlc_today() d),
  c as (
    select id, data, coalesce((data->>'st')::int, 0) st, data->>'tho' tho, coalesce(data->>'hen','') hen,
      exists(select 1 from jsonb_array_elements_text(case when jsonb_typeof(data->'anh') = 'array' then data->'anh' else '[]'::jsonb end) k
             where coalesce(data->'bbx'->>k, case when k ~ '-bb[a-z0-9]{6,}$' then '1' else '0' end) = '1') bb
    from bhtn_docs where kind = 'ca' and not deleted),
  lk as (
    select c.tho, sum(coalesce((x->>'sl')::numeric, 0)) sl, coalesce(sum((x->>'sl')::numeric) filter (where coalesce(x->>'gui','') = ''), 0) chua_gui
    from c, g, jsonb_array_elements(case when jsonb_typeof(c.data->'dung') = 'array' then c.data->'dung' else '[]'::jsonb end) x
    where c.st > 2 and coalesce(c.data->>'xong','') <> '' and coalesce(x->>'nhan','') = '' and coalesce(x->>'kth','') = ''
      and (date_trunc('month', (c.data->>'xong')::date) + interval '24 days')::date <= g.d
    group by c.tho),
  t as (select t.uid, m.data->>'ten' ten from bhtn_tho t join bhtn_docs m on m.kind = 'tram' and m.id = t.tram and not m.deleted where t.status = 'active'),
  moi as (
    select t.uid, 'bhtn|moi|'||c.id||'|'||t.uid||'|'||coalesce(c.data->>'tgG','') k, 'Có đơn bảo hành mới'::text ti,
      c.id||', '||concat_ws(', ', nullif(c.data->>'dc',''), nullif(c.data->>'tinh',''))||': '||coalesce(c.data->>'sp','')||coalesce(' '||lower(nullif(c.data->>'loi','')),'')
        ||case when c.hen <> '' then '. Hẹn '||to_char(c.hen::date,'DD/MM') else '' end b, './bao-hanh.html#tviec'::text u
    from t join c on c.tho = t.ten and c.st = 2, g where g.h between 6 and 20),
  nhac as (
    select t.uid, 'bhtn|nhac|'||t.uid||'|'||g.d k, 'Việc bảo hành chưa xong'::text ti,
      concat_ws(', ', case when n.qh > 0 then n.qh||' ca quá hẹn chưa báo kết quả' end, case when n.nay > 0 then n.nay||' ca hẹn hôm nay' end,
        case when n.tbb > 0 then n.tbb||' ca thiếu ảnh biên bản' end, case when coalesce(lk.chua_gui,0) > 0 then lk.chua_gui||' linh kiện cũ chưa trả về nhà máy' end, case when n.thu > 0 then n.thu||' khoản thu của khách chưa nộp về công ty' end) b, './bao-hanh.html#tviec'::text u
    from g, t left join lk on lk.tho = t.ten
      cross join lateral (select count(*) filter (where c.st = 2 and c.hen <> '' and c.hen < g2.d::text) qh, count(*) filter (where c.st = 2 and c.hen = g2.d::text) nay,
        count(*) filter (where c.st = 3 and not c.bb) tbb,
        count(*) filter (where c.st > 2 and coalesce(nullif(c.data->>'tkh','')::numeric, 0) > 0 and coalesce(c.data->>'thuXN','') = '' and coalesce(c.data->>'thuNop','') = '' and coalesce(c.data->>'thuG','tho') <> 'cty') thu from c, g g2 where c.tho = t.ten) n
    where g.h between 7 and 19),
  tr as (select distinct x.uid from (values (public.dept_approver(public.dept_id_of('BHN'))), (public.dept_approver(public.dept_id_of('BHM')))) x(uid) where x.uid is not null),
  -- GĐ101: báo ngay cho trưởng bảo hành khi có ca mới nhập (trừ chính người nhập) và khi thợ báo xong, chỉ xét 24 giờ gần nhất
  ev as (
    select tr.uid, 'bhtn|camoi|'||c.id||'|'||tr.uid k, 'Có ca bảo hành mới'::text ti,
      c.id||', '||concat_ws(', ', nullif(c.data->>'dc',''), nullif(c.data->>'tinh',''))||': '||coalesce(c.data->>'sp','')||coalesce(' '||lower(nullif(c.data->>'loi','')),'') b, './bao-hanh.html#ca'::text u
    from tr, c, g where g.h between 6 and 20 and c.st in (0, 1) and coalesce(c.data->>'tg0','') ~ '^\d{4}-\d\d-\d\dT' and (c.data->>'tg0')::timestamptz > now() - interval '24 hours'
      and not exists(select 1 from bhtn_log l where l.kind = 'ca' and l.doc_id = c.id and l.ver = 1 and l.by = tr.uid)
    union all
    select tr.uid, 'bhtn|xong|'||c.id||'|'||tr.uid||'|'||(c.data->>'tgX'), 'Thợ đã báo xong'::text,
      c.id||', '||coalesce(c.data->>'tinh','')||': '||c.tho||' báo xong. '||left(coalesce(c.data->>'kq',''), 120), './bao-hanh.html#ca'::text
    from tr, c, g where g.h between 6 and 20 and c.st = 3 and coalesce(c.data->>'thoBao','') = '1' and coalesce(c.data->>'tgX','') ~ '^\d{4}-\d\d-\d\dT' and (c.data->>'tgX')::timestamptz > now() - interval '24 hours'),
  tbao as (
    select tr.uid, 'bhtn|bao|'||b.id||'|'||tr.uid k, 'Thợ báo ca bảo hành mới'::text ti,
      coalesce(b.data->>'tho','')||' báo: '||coalesce(b.data->>'dc','')||'. '||left(coalesce(b.data->>'loi',''), 120) b, './bao-hanh.html#ca'::text u
    from tr, bhtn_docs b, g where b.kind = 'bao' and not b.deleted and b.data->>'tt' = 'cho' and g.h between 6 and 20),
  tong as (
    select tr.uid, 'bhtn|truong|'||tr.uid||'|'||g.d k, 'Bảo hành tại nhà: việc chưa hoàn thành'::text ti,
      concat_ws(', ', case when n.bao > 0 then n.bao||' ca thợ báo chờ tiếp nhận' end, case when n.moi > 0 then n.moi||' ca mới chưa sắp xếp' end, case when n.cho > 0 then n.cho||' ca chờ giao thợ' end,
        case when n.qh > 0 then n.qh||' ca quá hẹn thợ chưa báo' end, case when n.hs > 0 then n.hs||' ca chờ hồ sơ' end, case when n.tbb > 0 then n.tbb||' ca thiếu biên bản' end,
        case when n.sl > 0 then n.sl||' linh kiện cũ chưa trả về nhà máy' end, case when n.thu > 0 then n.thu||' khoản thu của khách chưa xác nhận' end) b, './'::text u
    from g, tr cross join lateral (select count(*) filter (where c.st = 0) moi, count(*) filter (where c.st = 1) cho, count(*) filter (where c.st = 2 and c.hen <> '' and c.hen < g2.d::text) qh,
        count(*) filter (where c.st = 3) hs, count(*) filter (where c.st > 2 and coalesce(nullif(c.data->>'tkh','')::numeric, 0) > 0 and coalesce(c.data->>'thuXN','') = '') thu, count(*) filter (where c.st = 3 and not c.bb) tbb, (select coalesce(sum(lk.sl), 0) from lk) sl, (select count(*) from bhtn_docs b where b.kind = 'bao' and not b.deleted and b.data->>'tt' = 'cho') bao from c, g g2) n
    where g.h between 7 and 19)
  select a.k, a.ti, a.b, a.u, s.id, s.endpoint, s.p256dh, s.auth_key
  from (select * from moi union all select * from nhac union all select * from ev union all select * from tbao union all select * from tong) a
  join push_subscriptions s on s.profile_id = a.uid and s.active
  where a.b <> '' and not exists(select 1 from push_alert_log l where l.alert_key = a.k)
$$;
revoke execute on function public.bhtn_push_viec() from public, anon, authenticated;
grant execute on function public.bhtn_push_viec() to service_role;

create or replace trigger bhtn_giao_tho_moi after insert on public.bhtn_docs
  for each row when (new.kind = 'bao' or new.kind = 'ca' and new.data->>'st' in ('0','1','2'))
  execute function public.bhtn_goi_day();

notify pgrst, 'reload schema';
select count(*) as so_ca_tho_bao from public.bhtn_docs where kind = 'bao';
