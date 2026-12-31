-- =====================================================================
-- GĐ91: Bảo hành tại nhà (trang bao-hanh.html, mở từ module Bảo hành)
-- Chạy 1 lần trong Supabase SQL Editor. Chạy lại không mất dữ liệu.
-- CHỈ THÊM MỚI: 3 bảng bhtn_*, 11 hàm bhtn_*, kho ảnh "bhtn".
-- Không sửa bảng, hàm hay quyền nào đang có của Dashboard.
--
-- Quyền (hàm bhtn_quyen):
--   3 = Admin (GĐNM), Trưởng BH tại nhà (BHN), Trưởng BH nhà máy (BHM): làm tất cả, kể cả xóa và tạo tài khoản thợ
--   2 = Nhân viên khác của BHN, BHM: thêm, sửa
--   1 = Vị trí KTV-BHN: chỉ sửa ca và phiếu chi, không thấy số tài khoản
--   0 = Kế toán giá thành (KTGT): chỉ xem
--  -1 = người khác: không xem được
--  Thợ có tài khoản riêng (bảng bhtn_tho, không có hồ sơ nhân viên): không đọc
--  được bảng nào của Dashboard, chỉ lấy việc, vật tư, tiền của chính mình qua
--  hàm bhtn_tho_du_lieu và báo kết quả qua bhtn_tho_bao.
-- Mọi thao tác ghi đi qua hàm bhtn_luu, bhtn_tho_bao, không ghi thẳng vào bảng.
-- =====================================================================

create table if not exists public.bhtn_docs(
  kind text not null check (kind in ('ca','tram','tk','dm','sp','cap','ung','chi','khac','thuong','doi','dn','nhom','ct','nhac','bao')),
  id text not null check (length(id) between 1 and 200),
  data jsonb not null default '{}'::jsonb,
  ver int not null default 1,
  deleted boolean not null default false,
  updated_at timestamptz not null default clock_timestamp(),
  updated_by uuid references public.profiles(id),
  primary key (kind, id)
);
-- Bản đầu chưa có 'sp' (danh mục sản phẩm): cập nhật lại điều kiện khi chạy lại
alter table public.bhtn_docs drop constraint if exists bhtn_docs_kind_check;
alter table public.bhtn_docs add constraint bhtn_docs_kind_check check (kind in ('ca','tram','tk','dm','sp','cap','ung','chi','khac','thuong','doi','dn','nhom','ct','nhac','bao'));
create index if not exists idx_bhtn_docs_upd on public.bhtn_docs(updated_at, kind, id);
comment on table public.bhtn_docs is 'Bảo hành tại nhà. kind: ca=ca bảo hành, tram=thợ, tk=tài khoản và phí cố định của thợ, dm=danh mục vật tư và giá, sp=danh mục sản phẩm và số tháng bảo hành, cap=phiếu cấp vật tư, ung=tạm ứng, chi=phiếu chi ngày, khac=khoản khác, dn=thông tin phiếu tháng, nhom=thiết lập nhóm thợ, ct=thông tin in phiếu, nhac=ngày đã nhắc trả linh kiện, bao=ca do thợ báo';

-- Lịch sử sửa các mục liên quan tới tiền
create table if not exists public.bhtn_log(
  id bigserial primary key,
  kind text not null, doc_id text not null, ver int not null,
  old_data jsonb, new_data jsonb, deleted boolean not null default false,
  at timestamptz not null default clock_timestamp(), by uuid
);
create index if not exists idx_bhtn_log_doc on public.bhtn_log(kind, doc_id, at desc);

create or replace function public.bhtn_quyen() returns int
language sql stable security definer set search_path = public as $$
  select case
    when auth.uid() is null or not coalesce(public.is_active_user(), false) then -1
    when public.is_admin() or coalesce(public.is_head_of(public.dept_id_of('BHN')), false) or coalesce(public.is_head_of(public.dept_id_of('BHM')), false) then 3
    when coalesce(public.in_dept(public.dept_id_of('BHN')), false) or coalesce(public.in_dept(public.dept_id_of('BHM')), false) then
      case when exists(select 1 from profiles p join positions s on s.id = p.position_id where p.id = auth.uid() and s.code = 'KTV-BHN') then 1 else 2 end
    when coalesce(public.in_dept(public.dept_id_of('KTGT')), false) then 0
    else -1 end
$$;

-- p_docs: mảng [{kind,id,ver,data,deleted}]. ver = phiên bản người dùng đang có, 0 = mục mới.
-- Trả về từng mục: ok=true kèm ver mới; hoặc ok=false kèm lý do và bản đang có trên máy chủ.
create or replace function public.bhtn_luu(p_docs jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare q int := public.bhtn_quyen(); truong boolean; d jsonb; k text; i text; v int; xoa boolean; dt jsonb;
  cur public.bhtn_docs; res jsonb := '[]'::jsonb; loi text; nv int; t timestamptz;
begin
  if q < 1 then raise exception 'Tài khoản này chỉ được xem phần Bảo hành tại nhà'; end if;
  if jsonb_typeof(p_docs) is distinct from 'array' or jsonb_array_length(p_docs) > 500 then raise exception 'Dữ liệu gửi lên không hợp lệ'; end if;
  truong := q = 3;
  for d in select value from jsonb_array_elements(p_docs) loop
    k := d->>'kind'; i := d->>'id'; v := coalesce((d->>'ver')::int, 0); xoa := coalesce((d->>'deleted')::boolean, false); dt := coalesce(d->'data', '{}'::jsonb); loi := null; cur := null;
    select * into cur from bhtn_docs where kind = k and id = i for update;
    if q = 1 and k not in ('ca','chi') then loi := 'KTV chỉ sửa được ca và phiếu chi';
    elsif k in ('nhom','ct','thuong','doi') and not truong then loi := 'Chỉ GĐNM hoặc trưởng bộ phận Bảo hành được sửa thiết lập';
    elsif length(dt::text) > 200000 then loi := 'Nội dung quá dài';
    elsif xoa and q < 3 and not (k = 'cap' and coalesce(cur.data->>'ca','') <> '') then loi := 'Chỉ GĐNM hoặc trưởng bộ phận Bảo hành được xóa';
    end if;
    if loi is null and cur.id is null and v = 0 and not xoa then
      insert into bhtn_docs(kind,id,data,updated_by) values (k,i,dt,auth.uid()) on conflict do nothing returning ver, updated_at into nv, t;
      if nv is not null then
        if k in ('ca','tk','nhom','ung','chi','dn','dm','sp','thuong','doi','ct') then insert into bhtn_log(kind,doc_id,ver,new_data,by) values (k,i,1,dt,auth.uid()); end if;
        res := res || jsonb_build_object('kind',k,'id',i,'ok',true,'ver',nv,'at',t); nv := null; continue;
      end if;
      select * into cur from bhtn_docs where kind = k and id = i for update;
    end if;
    if loi is null and cur.id is not null and cur.ver = v then
      update bhtn_docs set data = case when xoa then data else dt end, deleted = xoa, ver = ver + 1, updated_at = clock_timestamp(), updated_by = auth.uid()
        where kind = k and id = i returning ver, updated_at into nv, t;
      if k in ('ca','tk','nhom','ung','chi','dn','dm','sp','thuong','doi','ct') then insert into bhtn_log(kind,doc_id,ver,old_data,new_data,deleted,by) values (k,i,nv,cur.data,case when xoa then null else dt end,xoa,auth.uid()); end if;
      res := res || jsonb_build_object('kind',k,'id',i,'ok',true,'ver',nv,'at',t); nv := null; continue;
    end if;
    res := res || jsonb_build_object('kind',k,'id',i,'ok',false,'loi',loi,'sv', case when cur.id is null then null
      when k = 'tk' and q = 1 then null else jsonb_build_object('data',cur.data,'ver',cur.ver,'deleted',cur.deleted) end);
  end loop;
  return res;
end $$;

-- Số liệu cho màn chọn nhánh trong module Bảo hành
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

-- ---------- Tài khoản thợ ----------
-- GĐNM, trưởng BHN, trưởng BHM tạo, khóa, cấp lại mật khẩu qua Edge Function "bhtn-tho".
create table if not exists public.bhtn_tho(
  uid uuid primary key references auth.users(id) on delete cascade,
  tram text not null unique,                 -- id của thợ trong bhtn_docs kind = 'tram'
  username text not null unique,
  status text not null default 'active' check (status in ('active','locked')),
  must_change_pw boolean not null default true,
  created_at timestamptz not null default now(), created_by uuid
);
comment on table public.bhtn_tho is 'Tài khoản đăng nhập của thợ bảo hành tại nhà. Không nằm trong profiles nên không có quyền gì ở Dashboard';

-- Mã thợ của người đang đăng nhập; null nếu không phải thợ, đã khóa hoặc đã bị xóa khỏi danh sách
create or replace function public.bhtn_tho_ma() returns text
language sql stable security definer set search_path = public as $$
  select t.tram from bhtn_tho t join bhtn_docs d on d.kind = 'tram' and d.id = t.tram and not d.deleted
   where t.uid = auth.uid() and t.status = 'active' and not exists(select 1 from profiles p where p.id = t.uid)
$$;
create or replace function public.bhtn_tho_toi() returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('username', t.username, 'status', t.status, 'must_change_pw', t.must_change_pw, 'ma', public.bhtn_tho_ma())
    from bhtn_tho t where t.uid = auth.uid()
$$;
create or replace function public.bhtn_tho_doi_mk() returns void
language sql security definer set search_path = public as $$ update bhtn_tho set must_change_pw = false where uid = auth.uid() $$;

-- Số ảnh biên bản của ca: mã ảnh bắt đầu bằng "bb", hoặc bộ phận Bảo hành đã chuyển loại (bbx)
create or replace function public.bhtn_so_bb(d jsonb) returns int
language sql immutable set search_path = public as $$
  select count(*)::int from jsonb_array_elements_text(case when jsonb_typeof(d->'anh') = 'array' then d->'anh' else '[]'::jsonb end) k
   where coalesce(d->'bbx'->>k, case when k ~ '-bb[a-z0-9]{6,}$' then '1' else '0' end) = '1'
$$;
-- Toàn bộ dữ liệu của riêng người thợ đang đăng nhập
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

-- Thợ báo kết quả. Chỉ sửa được ca của mình và chỉ các mục dưới đây; tiền công do máy chủ
-- tính từ mức đã giao, thợ không sửa được. Số km, số lượng khác thực tế thì ghi vào đề nghị.
--   xong: kq, dung[{vt,sl}], khacT, khacN, tkh, thuN, thuG, dn{km,sua[],ghi}
--   hen: hen, ly   ·   anh: them | bo   ·   gui: i (thứ tự linh kiện), bo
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

-- Thợ chỉ thêm, xem ảnh của ca mình; chỉ xóa được ảnh mình gửi khi ca chưa đóng
create or replace function public.bhtn_tho_anh(p_ten text, p_ghi boolean) returns boolean
language sql stable security definer set search_path = public as $$
  select exists(select 1 from bhtn_docs c join bhtn_docs t on t.kind = 'tram' and t.id = public.bhtn_tho_ma()
    where c.kind = 'ca' and not c.deleted and c.id = substring(p_ten from '^(BH-[0-9]+)-') and c.data->>'tho' = t.data->>'ten'
      and case when p_ghi then (c.data->>'st')::int in (2, 3) else (c.data->>'st')::int >= 2 end)
$$;

-- Quyền đọc: chỉ đọc qua RLS, KTV không thấy số tài khoản và phí cố định
alter table public.bhtn_docs enable row level security;
alter table public.bhtn_log enable row level security;
alter table public.bhtn_tho enable row level security;
drop policy if exists bhtn_tho_doc on public.bhtn_tho;
create policy bhtn_tho_doc on public.bhtn_tho for select to authenticated using ((select public.bhtn_quyen()) >= 2);
drop policy if exists bhtn_doc on public.bhtn_docs;
create policy bhtn_doc on public.bhtn_docs for select to authenticated
  using ((select public.bhtn_quyen()) >= 0 and (kind <> 'tk' or (select public.bhtn_quyen()) <> 1));
drop policy if exists bhtn_log_doc on public.bhtn_log;
create policy bhtn_log_doc on public.bhtn_log for select to authenticated using ((select public.bhtn_quyen()) = 3);
revoke all on public.bhtn_docs, public.bhtn_log, public.bhtn_tho from anon, authenticated;
grant select on public.bhtn_docs, public.bhtn_log, public.bhtn_tho to authenticated;
grant select on public.bhtn_docs to service_role;
grant select, insert, update, delete on public.bhtn_tho to service_role;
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
  if exists(select 1 from bhtn_docs where kind = 'bao' and not deleted and data->>'tram' = m and data->>'tt' = 'cho' and regexp_replace(data->>'sdt', '\D', '', 'g') = so and data->>'loi' = loi and data->>'dc' = dc) then raise exception 'Ca này bạn đã báo, đang chờ tiếp nhận'; end if;
  if (select count(*) from bhtn_docs where kind = 'bao' and data->>'tram' = m and data->>'ngay' = to_char(public.tlc_today(), 'YYYY-MM-DD')) >= 50 then raise exception 'Hôm nay đã báo quá 50 ca. Liên hệ bộ phận Bảo hành'; end if;
  d := jsonb_build_object('id', i, 'ten', ten, 'sdt', sdt, 'dc', dc, 'loi', loi, 'tho', n, 'tram', m, 'tt', 'cho',
    'ngay', to_char(public.tlc_today(), 'YYYY-MM-DD'), 'tg', to_char(now() at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'));
  insert into bhtn_docs(kind, id, data) values ('bao', i, d);
  return d;
end $$;
revoke all on function public.bhtn_tho_bao_ca(jsonb), public.bhtn_so_bb(jsonb), public.bhtn_quyen(), public.bhtn_luu(jsonb), public.bhtn_tom_tat(),
  public.bhtn_tho_ma(), public.bhtn_tho_toi(), public.bhtn_tho_doi_mk(), public.bhtn_tho_du_lieu(), public.bhtn_tho_bao(text,text,jsonb), public.bhtn_tho_anh(text,boolean) from public, anon;
grant execute on function public.bhtn_tho_bao_ca(jsonb), public.bhtn_quyen(), public.bhtn_luu(jsonb), public.bhtn_tom_tat(),
  public.bhtn_tho_ma(), public.bhtn_tho_toi(), public.bhtn_tho_doi_mk(), public.bhtn_tho_du_lieu(), public.bhtn_tho_bao(text,text,jsonb), public.bhtn_tho_anh(text,boolean) to authenticated;

-- Kho ảnh riêng tư "bhtn", tối đa 2 MB mỗi ảnh (trang tự nén trước khi gửi)
do $$ begin
  if exists (select 1 from information_schema.tables where table_schema = 'storage' and table_name = 'buckets') then
    insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
    values ('bhtn', 'bhtn', false, 2097152, array['image/jpeg'])
    on conflict (id) do update set public = false, file_size_limit = 2097152, allowed_mime_types = array['image/jpeg'];
    execute 'drop policy if exists bhtn_anh_xem on storage.objects';
    execute 'drop policy if exists bhtn_anh_them on storage.objects';
    execute 'drop policy if exists bhtn_anh_xoa on storage.objects';
    execute $p$create policy bhtn_anh_xem on storage.objects for select to authenticated using (bucket_id = 'bhtn' and ((select public.bhtn_quyen()) >= 0 or public.bhtn_tho_anh(name, false)))$p$;
    execute $p$create policy bhtn_anh_them on storage.objects for insert to authenticated with check (bucket_id = 'bhtn' and ((select public.bhtn_quyen()) >= 1 or public.bhtn_tho_anh(name, true)))$p$;
    execute $p$create policy bhtn_anh_xoa on storage.objects for delete to authenticated using (bucket_id = 'bhtn' and ((select public.bhtn_quyen()) = 3 or (owner_id = auth.uid()::text and ((select public.bhtn_quyen()) >= 1 or public.bhtn_tho_anh(name, true)))))$p$;
  end if;
end $$;

notify pgrst, 'reload schema';

-- Kiểm tra sau khi chạy (phải ra 3 bảng, 11 hàm):
select (select count(*) from pg_tables where schemaname = 'public' and tablename like 'bhtn\_%') as so_bang,
       (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'bhtn\_%') as so_ham;
