-- =====================================================================
-- GĐ91: Bảo hành tại nhà (trang bao-hanh.html, mở từ module Bảo hành)
-- Chạy 1 lần trong Supabase SQL Editor. Chạy lại không mất dữ liệu.
-- CHỈ THÊM MỚI: 2 bảng bhtn_*, 3 hàm bhtn_*, kho ảnh "bhtn".
-- Không sửa bảng, hàm hay quyền nào đang có của Dashboard.
--
-- Quyền (hàm bhtn_quyen):
--   3 = Admin (GĐNM): làm tất cả, người duy nhất được xóa
--   2 = Bộ phận Bảo hành tại nhà (BHN), Bảo hành nhà máy (BHM): thêm, sửa
--   1 = Vị trí KTV-BHN: chỉ sửa ca và phiếu chi, không thấy số tài khoản
--   0 = Kế toán giá thành (KTGT): chỉ xem
--  -1 = người khác: không xem được
-- Mọi thao tác ghi đi qua hàm bhtn_luu, không ghi thẳng vào bảng.
-- =====================================================================

create table if not exists public.bhtn_docs(
  kind text not null check (kind in ('ca','tram','tk','dm','cap','ung','chi','khac','dn','nhom','ct','nhac')),
  id text not null check (length(id) between 1 and 200),
  data jsonb not null default '{}'::jsonb,
  ver int not null default 1,
  deleted boolean not null default false,
  updated_at timestamptz not null default clock_timestamp(),
  updated_by uuid references public.profiles(id),
  primary key (kind, id)
);
create index if not exists idx_bhtn_docs_upd on public.bhtn_docs(updated_at, kind, id);
comment on table public.bhtn_docs is 'Bảo hành tại nhà. kind: ca=ca bảo hành, tram=thợ, tk=tài khoản và phí cố định của thợ, dm=danh mục vật tư, cap=phiếu cấp vật tư, ung=tạm ứng, chi=phiếu chi ngày, khac=khoản khác, dn=thông tin phiếu tháng, nhom=thiết lập nhóm thợ, ct=thông tin in phiếu, nhac=ngày đã nhắc trả linh kiện';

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
    when public.is_admin() then 3
    when coalesce(public.is_head_of(public.dept_id_of('BHN')), false) or coalesce(public.is_head_of(public.dept_id_of('BHM')), false) then 2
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
  truong := q = 3 or coalesce(public.is_head_of(public.dept_id_of('BHN')), false) or coalesce(public.is_head_of(public.dept_id_of('BHM')), false);
  for d in select value from jsonb_array_elements(p_docs) loop
    k := d->>'kind'; i := d->>'id'; v := coalesce((d->>'ver')::int, 0); xoa := coalesce((d->>'deleted')::boolean, false); dt := coalesce(d->'data', '{}'::jsonb); loi := null; cur := null;
    select * into cur from bhtn_docs where kind = k and id = i for update;
    if q = 1 and k not in ('ca','chi') then loi := 'KTV chỉ sửa được ca và phiếu chi';
    elsif k in ('nhom','ct') and not truong then loi := 'Chỉ GĐNM hoặc trưởng bộ phận Bảo hành được sửa thiết lập';
    elsif length(dt::text) > 200000 then loi := 'Nội dung quá dài';
    elsif xoa and q < 3 and not (k = 'cap' and coalesce(cur.data->>'ca','') <> '') then loi := 'Chỉ GĐNM được xóa';
    end if;
    if loi is null and cur.id is null and v = 0 and not xoa then
      insert into bhtn_docs(kind,id,data,updated_by) values (k,i,dt,auth.uid()) on conflict do nothing returning ver, updated_at into nv, t;
      if nv is not null then
        if k in ('ca','tk','nhom','ung','chi','dn') then insert into bhtn_log(kind,doc_id,ver,new_data,by) values (k,i,1,dt,auth.uid()); end if;
        res := res || jsonb_build_object('kind',k,'id',i,'ok',true,'ver',nv,'at',t); nv := null; continue;
      end if;
      select * into cur from bhtn_docs where kind = k and id = i for update;
    end if;
    if loi is null and cur.id is not null and cur.ver = v then
      update bhtn_docs set data = case when xoa then data else dt end, deleted = xoa, ver = ver + 1, updated_at = clock_timestamp(), updated_by = auth.uid()
        where kind = k and id = i returning ver, updated_at into nv, t;
      if k in ('ca','tk','nhom','ung','chi','dn') then insert into bhtn_log(kind,doc_id,ver,old_data,new_data,deleted,by) values (k,i,nv,cur.data,case when xoa then null else dt end,xoa,auth.uid()); end if;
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
    n as (select c.data->>'tho' tho, (date_trunc('month', (c.data->>'xong')::date) + interval '1 month - 1 day')::date han, coalesce((x->>'sl')::numeric, 0) sl
          from c, jsonb_array_elements(case when jsonb_typeof(c.data->'dung') = 'array' then c.data->'dung' else '[]'::jsonb end) x
          where c.st > 2 and coalesce(c.data->>'xong','') <> '' and coalesce(x->>'nhan','') = '' and coalesce(x->>'kth','') = '')
    select json_build_object('quyen', public.bhtn_quyen(),
      'moi', (select count(*) from c where st = 0), 'cho_giao', (select count(*) from c where st = 1),
      'dang', (select count(*) from c where st = 2), 'cho_ho_so', (select count(*) from c where st = 3),
      'qua_han', (select count(*) from c where st < 3 and h - (data->>'ngay')::date > 3),
      'no_tra', (select coalesce(sum(sl), 0) from n where han <= h), 'no_nguoi', (select count(distinct tho) from n where han <= h)));
end $$;

-- Quyền đọc: chỉ đọc qua RLS, KTV không thấy số tài khoản và phí cố định
alter table public.bhtn_docs enable row level security;
alter table public.bhtn_log enable row level security;
drop policy if exists bhtn_doc on public.bhtn_docs;
create policy bhtn_doc on public.bhtn_docs for select to authenticated
  using ((select public.bhtn_quyen()) >= 0 and (kind <> 'tk' or (select public.bhtn_quyen()) <> 1));
drop policy if exists bhtn_log_doc on public.bhtn_log;
create policy bhtn_log_doc on public.bhtn_log for select to authenticated using ((select public.is_admin()));
revoke all on public.bhtn_docs, public.bhtn_log from anon, authenticated;
grant select on public.bhtn_docs, public.bhtn_log to authenticated;
revoke all on function public.bhtn_quyen(), public.bhtn_luu(jsonb), public.bhtn_tom_tat() from public, anon;
grant execute on function public.bhtn_quyen(), public.bhtn_luu(jsonb), public.bhtn_tom_tat() to authenticated;

-- Kho ảnh riêng tư "bhtn", tối đa 2 MB mỗi ảnh (trang tự nén trước khi gửi)
do $$ begin
  if exists (select 1 from information_schema.tables where table_schema = 'storage' and table_name = 'buckets') then
    insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
    values ('bhtn', 'bhtn', false, 2097152, array['image/jpeg'])
    on conflict (id) do update set public = false, file_size_limit = 2097152, allowed_mime_types = array['image/jpeg'];
    execute 'drop policy if exists bhtn_anh_xem on storage.objects';
    execute 'drop policy if exists bhtn_anh_them on storage.objects';
    execute 'drop policy if exists bhtn_anh_xoa on storage.objects';
    execute $p$create policy bhtn_anh_xem on storage.objects for select to authenticated using (bucket_id = 'bhtn' and (select public.bhtn_quyen()) >= 0)$p$;
    execute $p$create policy bhtn_anh_them on storage.objects for insert to authenticated with check (bucket_id = 'bhtn' and (select public.bhtn_quyen()) >= 1)$p$;
    execute $p$create policy bhtn_anh_xoa on storage.objects for delete to authenticated using (bucket_id = 'bhtn' and ((select public.bhtn_quyen()) = 3 or ((select public.bhtn_quyen()) >= 1 and owner_id = auth.uid()::text)))$p$;
  end if;
end $$;

notify pgrst, 'reload schema';

-- Kiểm tra sau khi chạy (phải ra 2 bảng, 3 hàm):
select (select count(*) from pg_tables where schemaname = 'public' and tablename like 'bhtn\_%') as so_bang,
       (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'bhtn\_%') as so_ham;
