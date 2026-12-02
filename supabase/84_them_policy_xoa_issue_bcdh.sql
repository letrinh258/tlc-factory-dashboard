-- =====================================================================
-- GĐ84 (02/12): Báo lỗi tiếp GĐ82/83 — "Đã có nút mà không xóa được"
-- ở mục "Hành động tuần tới" (Báo cáo điều hành).
--
-- NGUYÊN NHÂN: bảng issues có RLS (Row Level Security) bật sẵn, nhưng
-- CHỈ có policy cho INSERT (issue_insert), SELECT (issue_read) và
-- UPDATE (issue_update) — KHÔNG có policy nào cho DELETE. Với RLS,
-- không có policy cho thao tác nào thì thao tác đó bị chặn hoàn toàn,
-- nên nút "Xóa" ở GĐ82 gọi đúng lệnh nhưng Supabase/Postgres âm thầm
-- không xóa được dòng nào (không báo lỗi rõ ràng).
--
-- SỬA: thêm policy issue_delete — chỉ admin (is_admin()) được xóa, và
-- CHỈ xóa được vấn đề có source='bcdh' (tự nhập tại Báo cáo điều hành)
-- — khớp đúng phạm vi đã chốt ở GĐ82, không cho xóa vấn đề nguồn khác
-- dù có lỡ gọi delete trực tiếp.
-- =====================================================================

CREATE POLICY issue_delete ON public.issues
  FOR DELETE TO authenticated
  USING (public.is_admin() AND source = 'bcdh');
