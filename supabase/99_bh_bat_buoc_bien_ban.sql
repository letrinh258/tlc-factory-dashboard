-- GĐ99 (31/12/2026): thợ phải gửi ảnh biên bản mới báo xong được (GĐNM chốt). Đã gộp vào file 91; file này để chạy riêng, chạy lại được.
create or replace function public.bhtn_so_bb(d jsonb) returns int
language sql immutable set search_path = public as $$
  select count(*)::int from jsonb_array_elements_text(case when jsonb_typeof(d->'anh') = 'array' then d->'anh' else '[]'::jsonb end) k
   where coalesce(d->'bbx'->>k, case when k ~ '-bb[a-z0-9]{6,}$' then '1' else '0' end) = '1'
$$;
revoke execute on function public.bhtn_so_bb(jsonb) from public, anon, authenticated;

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
select public.bhtn_so_bb('{"anh":["BH-1-bbabcdef","BH-1-mabcdef"],"bbx":{"BH-1-mabcdef":1}}') as phai_la_2;
