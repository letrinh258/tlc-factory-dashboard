-- GĐ92: Chỉ lịch chạy đêm (cron, user postgres) được gọi hàm tự dời lệnh sản xuất.
-- Trước đây mọi tài khoản đã đăng nhập đều gọi được. Đã chạy ngày 30/12/2026.
-- Nếu tạo lại hàm bằng DROP + CREATE thì phải chạy lại file này.
revoke execute on function public.lsx_auto_defer_day(date) from public, anon, authenticated;
