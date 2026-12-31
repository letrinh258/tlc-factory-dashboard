-- GĐ98 (31/12/2026): thông báo đẩy của module Bảo hành tại nhà. Chạy sau file 91 và 39. Chạy lại được.
-- Hàm chỉ ĐỌC dữ liệu, trả về từng tin kèm máy nhận. Edge Function send-push (chạy 15 phút một lần) gửi và ghi push_alert_log để không gửi trùng.
--   1. Thợ: có đơn mới được giao (6h đến 21h).
--   2. Thợ: mỗi ngày một tin nhắc việc chưa xong (từ 7h đến 20h).
--   3. Trưởng BHN, trưởng BHM: mỗi ngày một tin tổng hợp việc chưa hoàn thành (từ 7h đến 20h).
--   4. Trưởng BHN, trưởng BHM: ngay khi có ca mới nhập và khi thợ báo xong (6h đến 21h).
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

-- Kiểm tra sau khi chạy: số tin đang chờ gửi
select count(distinct alert_key) as so_tin, count(*) as so_luot_gui from public.bhtn_push_viec();
