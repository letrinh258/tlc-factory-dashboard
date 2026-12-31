-- GĐ105 (31/12/2026): ảnh biên bản chỉ giữ 1 ảnh, thợ gửi ảnh mới thì thay ảnh cũ. Đã gộp vào file 91; chạy riêng được, chạy lại được. Chỉ thay 2 hàm.
-- Thợ báo ca: chỉ từ chối khi trùng y hệt số điện thoại, địa chỉ và lỗi với ca mình vừa báo.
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
      -- Biên bản chỉ giữ 1 ảnh: gửi ảnh mới thì thay ảnh cũ
      if a ~ '-bb[a-z0-9]{6,}$' and not coalesce(d->'anh','[]') ? a then
        d := d || jsonb_build_object('anh', (select coalesce(jsonb_agg(k order by o), '[]') from jsonb_array_elements_text(coalesce(d->'anh','[]')) with ordinality z(k, o)
          where coalesce(d->'bbx'->>k, case when k ~ '-bb[a-z0-9]{6,}$' then '1' else '0' end) <> '1'));
      end if;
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
  if exists(select 1 from bhtn_docs where kind = 'bao' and not deleted and data->>'tram' = m and data->>'tt' = 'cho' and regexp_replace(data->>'sdt', '\D', '', 'g') = so and data->>'loi' = loi and data->>'dc' = dc) then raise exception 'Ca này bạn đã báo, đang chờ tiếp nhận'; end if;
  if (select count(*) from bhtn_docs where kind = 'bao' and data->>'tram' = m and data->>'ngay' = to_char(public.tlc_today(), 'YYYY-MM-DD')) >= 50 then raise exception 'Hôm nay đã báo quá 50 ca. Liên hệ bộ phận Bảo hành'; end if;
  d := jsonb_build_object('id', i, 'ten', ten, 'sdt', sdt, 'dc', dc, 'loi', loi, 'tho', n, 'tram', m, 'tt', 'cho',
    'ngay', to_char(public.tlc_today(), 'YYYY-MM-DD'), 'tg', to_char(now() at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'));
  insert into bhtn_docs(kind, id, data) values ('bao', i, d);
  return d;
end $$;

select position('chỉ giữ 1 ảnh' in pg_get_functiondef('public.bhtn_tho_bao(text,text,jsonb)'::regprocedure)) > 0 as da_cap_nhat;
