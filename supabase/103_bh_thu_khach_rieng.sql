-- GĐ103 (31/12/2026): tiền thu của khách hạch toán riêng. Thợ báo đã nộp (việc 'nop'), nhắc cho tới khi trưởng bảo hành xác nhận.
-- Đã gộp vào file 91, 98; chạy riêng được, chạy lại được. Chỉ thay 2 hàm.
create or replace function public.bhtn_tho_bao(p_ca text, p_viec text, p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare m text := public.bhtn_tho_ma(); n text; cur bhtn_docs; d jsonb; x jsonb; v jsonb; dung jsonb := '[]'; s numeric; i int; st int; a text; de jsonb; kt boolean;
begin
  if m is null then raise exception 'Tài khoản không dùng được. Liên hệ nhà máy'; end if;
  if length(p::text) > 20000 then raise exception 'Nội dung quá dài'; end if;
  select data->>'ten' into n from bhtn_docs where kind = 'tram' and id = m;
  select * into cur from bhtn_docs where kind = 'ca' and id = p_ca and not deleted for update;
  if cur.id is null or cur.data->>'tho' is distinct from n then raise exception 'Ca này không còn giao cho bạn'; end if;
  d := cur.data; st := coalesce((d->>'st')::int, 0); kt := d->>'pt' = 'KTV';
  if p_viec = 'xong' then
    if st <> 2 then raise exception 'Ca này đã báo xong hoặc chưa giao'; end if;
    if length(trim(coalesce(p->>'kq',''))) < 2 then raise exception 'Ghi ngắn gọn đã làm gì'; end if;
    if public.bhtn_so_bb(d) < 1 then raise exception 'Phải có ảnh biên bản xử lý tại công trình. Tải lại trang rồi gửi ở ô Biên bản'; end if;
    if jsonb_array_length(coalesce(d->'anh','[]')) - public.bhtn_so_bb(d) < 1 then raise exception 'Phải có ít nhất 1 ảnh sau khi sửa'; end if;
    for x in select value from jsonb_array_elements(coalesce(p->'dung','[]')) loop
      select data into v from bhtn_docs where kind = 'dm' and not deleted and data->>'ten' = x->>'vt' limit 1;
      s := (x->>'sl')::numeric;
      if v is null then raise exception 'Vật tư % không có trong danh mục', x->>'vt'; end if;
      if s is null or s <= 0 or s > 1000 or s <> trunc(s) then raise exception 'Số lượng vật tư phải là số nguyên lớn hơn 0'; end if;
      dung := dung || jsonb_build_array(jsonb_build_object('vt', x->>'vt', 'sl', s, 'nhan', '') || case when v->'thu' = 'false'::jsonb then '{"kth":1}'::jsonb else '{}'::jsonb end);
    end loop;
    s := case when kt then 0 else coalesce((p->>'khacT')::numeric, 0) end;
    if s < 0 or coalesce((p->>'tkh')::numeric, 0) < 0 then raise exception 'Số tiền không được âm'; end if;
    if s > 0 and coalesce(trim(p->>'khacN'),'') = '' then raise exception 'Ghi rõ nội dung chi phí khác'; end if;
    if coalesce((p->>'tkh')::numeric, 0) > 0 and coalesce(trim(p->>'thuN'),'') = '' then raise exception 'Ghi rõ thu của khách về khoản gì'; end if;
    d := d || jsonb_build_object('st', 3, 'kq', trim(p->>'kq'), 'xong', to_char(public.tlc_today(), 'YYYY-MM-DD'), 'tgX', to_jsonb(clock_timestamp()), 'dung', dung,
      'khacT', s, 'khacN', case when s > 0 then trim(p->>'khacN') else '' end,
      'tkh', coalesce((p->>'tkh')::numeric, 0), 'thuN', coalesce(trim(p->>'thuN'),''), 'thuG', case when p->>'thuG' = 'cty' then 'cty' else 'tho' end,
      'ct', false, 'cp', coalesce(nullif(d->>'gia','')::numeric, 0) + coalesce(nullif(d->>'pth','')::numeric, 0) + s, 'thoBao', 1);
    de := p->'dn';
    if jsonb_typeof(de) = 'object' then d := d || jsonb_build_object('dn', jsonb_build_object('km', de->'km', 'sua', de->'sua', 'ghi', left(de->>'ghi', 500))); end if;
  elsif p_viec = 'hen' then
    if st <> 2 then raise exception 'Ca này đã báo xong'; end if;
    if (p->>'hen')::date < public.tlc_today() then raise exception 'Ngày hẹn phải từ hôm nay trở đi'; end if;
    d := d || jsonb_build_object('hen', to_char((p->>'hen')::date, 'YYYY-MM-DD'), 'henLy', left(coalesce(trim(p->>'ly'),''), 300));
  elsif p_viec = 'anh' then
    if st not in (2, 3) then raise exception 'Ca đã đóng, không đổi ảnh được'; end if;
    a := p->>'them';
    if a is not null then
      if a !~ ('^' || p_ca || '-[a-z0-9]{6,40}$') then raise exception 'Mã ảnh không hợp lệ'; end if;
      if not exists(select 1 from storage.objects o where o.bucket_id = 'bhtn' and o.name = a || '.jpg') then raise exception 'Ảnh chưa gửi được lên máy chủ'; end if;
      if not coalesce(d->'anh','[]') ? a then d := d || jsonb_build_object('anh', coalesce(d->'anh','[]') || to_jsonb(a)); end if;
    else
      if st = 3 and jsonb_array_length(coalesce(d->'anh','[]')) < 2 then raise exception 'Ca đã báo xong phải giữ ít nhất 1 ảnh'; end if;
      i := public.bhtn_so_bb(d);
      d := d || jsonb_build_object('anh', coalesce(d->'anh','[]') - (p->>'bo'));
      if st = 3 and i > 0 and public.bhtn_so_bb(d) = 0 then raise exception 'Ca đã báo xong phải giữ ít nhất 1 ảnh biên bản'; end if;
    end if;
  elsif p_viec = 'nop' then
    if st < 3 or coalesce((d->>'tkh')::numeric, 0) <= 0 then raise exception 'Ca này không có tiền thu của khách'; end if;
    if coalesce(d->>'thuXN','') <> '' then raise exception 'Khoản này đã được xác nhận rồi'; end if;
    d := case when coalesce((p->>'bo')::boolean, false) then d - 'thuNop' else d || jsonb_build_object('thuNop', to_char(public.tlc_today(), 'YYYY-MM-DD')) end;
  elsif p_viec = 'gui' then
    i := (p->>'i')::int; x := d->'dung'->i;
    if x is null or st < 3 then raise exception 'Không tìm thấy linh kiện này'; end if;
    if coalesce(x->>'nhan','') <> '' then raise exception 'Nhà máy đã nhận linh kiện này rồi'; end if;
    d := jsonb_set(d, array['dung', i::text], case when coalesce((p->>'bo')::boolean, false) then x - 'gui' else x || jsonb_build_object('gui', to_char(public.tlc_today(), 'YYYY-MM-DD')) end);
  else raise exception 'Thao tác không hợp lệ'; end if;
  update bhtn_docs set data = d, ver = ver + 1, updated_at = clock_timestamp(), updated_by = null where kind = 'ca' and id = p_ca returning ver into i;
  insert into bhtn_log(kind,doc_id,ver,old_data,new_data,by) values ('ca', p_ca, i, cur.data, d, auth.uid());
  return d - 'tin' - 'giaT';
end $$;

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
  tong as (
    select tr.uid, 'bhtn|truong|'||tr.uid||'|'||g.d k, 'Bảo hành tại nhà: việc chưa hoàn thành'::text ti,
      concat_ws(', ', case when n.moi > 0 then n.moi||' ca mới chưa sắp xếp' end, case when n.cho > 0 then n.cho||' ca chờ giao thợ' end,
        case when n.qh > 0 then n.qh||' ca quá hẹn thợ chưa báo' end, case when n.hs > 0 then n.hs||' ca chờ hồ sơ' end, case when n.tbb > 0 then n.tbb||' ca thiếu biên bản' end,
        case when n.sl > 0 then n.sl||' linh kiện cũ chưa trả về nhà máy' end, case when n.thu > 0 then n.thu||' khoản thu của khách chưa xác nhận' end) b, './'::text u
    from g, tr cross join lateral (select count(*) filter (where c.st = 0) moi, count(*) filter (where c.st = 1) cho, count(*) filter (where c.st = 2 and c.hen <> '' and c.hen < g2.d::text) qh,
        count(*) filter (where c.st = 3) hs, count(*) filter (where c.st > 2 and coalesce(nullif(c.data->>'tkh','')::numeric, 0) > 0 and coalesce(c.data->>'thuXN','') = '') thu, count(*) filter (where c.st = 3 and not c.bb) tbb, (select coalesce(sum(lk.sl), 0) from lk) sl from c, g g2) n
    where g.h between 7 and 19)
  select a.k, a.ti, a.b, a.u, s.id, s.endpoint, s.p256dh, s.auth_key
  from (select * from moi union all select * from nhac union all select * from ev union all select * from tong) a
  join push_subscriptions s on s.profile_id = a.uid and s.active
  where a.b <> '' and not exists(select 1 from push_alert_log l where l.alert_key = a.k)
$$;
revoke execute on function public.bhtn_push_viec() from public, anon, authenticated;
grant execute on function public.bhtn_push_viec() to service_role;


select count(distinct alert_key) as so_tin from public.bhtn_push_viec();
