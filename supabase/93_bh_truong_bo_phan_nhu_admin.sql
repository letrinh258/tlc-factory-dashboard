-- =====================================================================
-- GĐ93: Trong module Bảo hành, Trưởng BH tại nhà (BHN) và Trưởng BH nhà máy
-- (BHM) có quyền như admin (yêu cầu của GĐNM 30/12/2026).
-- Thay quy tắc "chỉ admin được xóa" của GĐ12 RIÊNG cho module này, các module khác giữ nguyên.
-- Phần Bảo hành tại nhà: chạy lại file 91 (đã cập nhật). File này lo phần Bảo hành tại nhà máy.
-- Chạy sau file 91. Chạy lại được, không đổi dữ liệu.
-- =====================================================================
create or replace function public.tg_guard_warranty_delete() returns trigger language plpgsql as $$
begin
  if not (public.is_admin() or public.bhtn_quyen() = 3 or coalesce(current_setting('app.wh_batch_del', true), '') = '1') then
    raise exception 'Chỉ Admin hoặc trưởng bộ phận Bảo hành được xóa dữ liệu bảo hành. Dùng "Dán lại / cập nhật" để sửa tháng này.';
  end if;
  return old;
end $$;

create or replace function public.warranty_claim_set_status(p_claim_id bigint, p_status text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if public.bhtn_quyen() <> 3 then raise exception 'Chỉ GĐNM hoặc trưởng bộ phận Bảo hành được cập nhật trạng thái phiếu bảo hành'; end if;
  if p_status not in ('open','done') then raise exception 'Trạng thái không hợp lệ'; end if;
  update public.warranty_claims set status = p_status, done_at = case when p_status = 'done' then now() else null end where id = p_claim_id;
end $$;

create or replace function public.warranty_claim_set_received(p_claim_id bigint, p_received_at timestamptz)
returns void language plpgsql security definer set search_path = public as $$
begin
  if public.bhtn_quyen() <> 3 then raise exception 'Chỉ GĐNM hoặc trưởng bộ phận Bảo hành được sửa ngày nhận phiếu bảo hành'; end if;
  update public.warranty_claims set received_at = p_received_at where id = p_claim_id;
end $$;
notify pgrst, 'reload schema';

-- Kiểm tra: phải ra 3 hàm đã đổi
select count(*) as so_ham_da_doi from pg_proc where pronamespace = 'public'::regnamespace
  and proname in ('tg_guard_warranty_delete','warranty_claim_set_status','warranty_claim_set_received') and prosrc like '%bhtn_quyen%';
