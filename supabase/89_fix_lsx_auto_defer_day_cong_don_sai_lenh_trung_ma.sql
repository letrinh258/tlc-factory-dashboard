-- =====================================================================
-- GĐ89 (03/12): "lệnh 012 từ ngày 2/12. Chưa sản xuất xong phải chuyển
-- qua ngày 3/12. Tôi chưa thấy" — cùng gốc lỗi với GĐ88 (gộp theo mã
-- sản phẩm, không phân biệt lệnh), nhưng nằm ở hàm TỰ ĐỘNG chuyển
-- phần thiếu sang ngày mai (public.lsx_auto_defer_day), chạy bằng
-- pg_cron mỗi đêm lúc 00:05 giờ VN (job "lsx-auto-defer-shortfall").
--
-- DỮ LIỆU THỰC TẾ (02/12, mã TLC-BML-50W-01, line SXHN 01):
-- • LSX12/26-010: KH 765, đã làm đúng 765 — không thiếu.
-- • LSX12/26-012: KH 1.650, đã làm 1.530 — THIẾU 120.
--
-- NGUYÊN NHÂN: hàm cũ tính "actual" = tổng good_qty theo ĐÚNG MÃ SẢN
-- PHẨM cho CẢ NGÀY (765+1.530=2.295), rồi so với qty_planned của TỪNG
-- LỆNH RIÊNG LẺ. Với lệnh 012 (KH 1.650): remain = 1.650 − 2.295 =
-- −645 (ÂM) → hàm tưởng lệnh này đã làm VƯỢT kế hoạch, bỏ qua không
-- chuyển 120 sp còn thiếu thật sang ngày mai.
--
-- SỬA: lsx_auto_defer_day() — tách actual theo ĐÚNG order_batch_id khi
-- mã đó có >1 lệnh trong ngày VÀ mọi dòng báo cáo của mã đó đều đã gắn
-- rõ order_batch_id (không suy đoán khi có dòng chưa gắn lệnh — giữ
-- nguyên cách gộp cũ cho trường hợp đó, an toàn với dữ liệu cũ, đúng
-- tinh thần GĐ41/63/68).
--
-- ĐÃ CHẠY BÙ NGAY: vì cron đêm nay (rạng sáng 04/12) chỉ xử lý ngày
-- 03/12, không tự quay lại ngày 02/12 đã bị bỏ sót — gọi tay
-- select lsx_auto_defer_day('2026-12-02') ngay sau khi sửa. Kết quả:
-- lệnh LSX12/26-012 ngày 02/12 giảm KH còn 1.530 (đúng số đã làm), và
-- tự tạo lệnh LSX12/26-012 ngày 03/12 với KH 120 (đúng phần thiếu),
-- kèm ghi chú "Gồm 120 sp mã TLC-BML-50W-01 chuyển từ lệnh ngày 02/12
-- chưa sản xuất hết (KH 1.650, đã làm 1.530)."
-- =====================================================================

CREATE OR REPLACE FUNCTION public.lsx_auto_defer_day(p_date date)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_row record; v_remain numeric; v_moved int := 0;
begin
  for v_row in
    with code_batches as (
      select o2.item_code, count(*) cnt
      from production_orders o2 join production_order_batches b2 on b2.id = o2.batch_id
      where b2.order_date = p_date and o2.qty_planned > 0
      group by o2.item_code
    ),
    code_untagged as (
      select distinct product_code from production_reports
      where report_date = p_date and order_batch_id is null
    ),
    act_by_batch as (
      select order_batch_id, sum(good_qty) s from production_reports
      where report_date = p_date and order_batch_id is not null group by order_batch_id
    ),
    act_by_code as (
      select product_code, sum(good_qty) s from production_reports
      where report_date = p_date group by product_code
    )
    select o.id, o.qty_planned,
      case when coalesce(cb.cnt,0) > 1 and cu.product_code is null
        then coalesce(ab.s, 0)
        else coalesce(ac.s, 0)
      end as actual
    from production_orders o
    join production_order_batches b on b.id = o.batch_id
    left join code_batches cb on cb.item_code = o.item_code
    left join code_untagged cu on cu.product_code = o.item_code
    left join act_by_batch ab on ab.order_batch_id = b.id
    left join act_by_code ac on ac.product_code = o.item_code
    where b.order_date = p_date and b.kind = 'planned' and o.qty_planned > 0
  loop
    v_remain := v_row.qty_planned - v_row.actual;
    if v_remain > 0 then
      begin
        perform public._lsx_defer_core(v_row.id, v_remain, v_row.qty_planned, v_row.actual);
        v_moved := v_moved + 1;
      exception when others then
        raise warning 'lsx_auto_defer_day: bo qua item_id % (%, %)', v_row.id, p_date, sqlerrm;
      end;
    end if;
  end loop;
  return v_moved;
end
$function$;

-- Chạy bù ngay cho ngày 02/12 (đã bị bỏ sót vì lỗi trên):
-- select public.lsx_auto_defer_day('2026-12-02');
