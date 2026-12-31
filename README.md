# TLC FACTORY OPERATION DASHBOARD

Hệ thống điều hành nhà máy TLC Lighting: Dashboard GĐNM, giao việc, báo cáo ngày 14 vị trí, báo cáo chuyên môn, KPI, cảnh báo.

- Trang chạy: https://letrinh258.github.io/tlc-factory-dashboard/
- Giao diện: một tệp `index.html` (HTML/CSS/JS thuần, không cần build)
- Máy chủ: Supabase (Auth, PostgreSQL + RLS, Edge Functions)

## Cấu trúc
| Đường dẫn | Nội dung |
|---|---|
| `index.html` | Toàn bộ giao diện |
| `supabase/01_tlc_schema.sql` | Bảng, hàm phân quyền, RLS, dữ liệu gốc (chạy trong SQL Editor) |
| `supabase/02_gd4.sql` | GĐ4: báo cáo ngày 5 mục, giao việc, ảnh minh chứng, khóa 23:59 (chạy sau file 01) |
| `supabase/09_vi_tri.sql` | GĐ6b: cập nhật vị trí theo danh sách nhân sự thực tế (Phó GĐNM, Phó phòng kế hoạch, Tổ trưởng Dãy A/B) — chạy 1 lần |
| `bao-hanh.html` | GĐ91: Bảo hành tại nhà (ca, thợ, vật tư, thanh toán, phiếu in), mở từ module Bảo hành, dùng chung đăng nhập |
| `tho.html` | GĐ91: link ngắn gửi cho thợ, chuyển sang `bao-hanh.html` để đăng nhập |
| `supabase/91_bao_hanh_tai_nha.sql` | GĐ91: bảng `bhtn_docs`, `bhtn_log`, `bhtn_tho`, hàm `bhtn_*`, kho ảnh `bhtn` (chỉ thêm mới, chạy lại được) |
| `supabase/functions/bhtn-tho/index.ts` | GĐ91: Edge Function tạo / khóa / cấp lại mật khẩu tài khoản thợ bảo hành (tắt Verify JWT) |
| `supabase/93_bh_truong_bo_phan_nhu_admin.sql` | GĐ93: trưởng BHN, BHM có quyền như admin trong module Bảo hành |
| `supabase/97_bh_moc_gio.sql` | GĐ97: bù giờ tạo ca, giờ báo xong cho ca cũ để tính thưởng 72 giờ |
| `supabase/functions/admin-users/index.ts` | Edge Function tạo / khóa / đặt lại mật khẩu tài khoản (tắt Verify JWT) |

## Bảo mật
- Trang web chỉ chứa *publishable key*; dữ liệu được bảo vệ bằng RLS trên máy chủ.
- Repo này công khai: không đưa danh sách thợ, khách hàng, số điện thoại, số tài khoản vào mã nguồn. Nhập qua trang Danh mục.
- Không bao giờ đưa secret key / service_role key vào repo này.

## Tiến độ
- GĐ1 Phân tích nghiệp vụ – xong
- GĐ2 Dashboard GĐNM – xong (số liệu sản xuất mẫu đến GĐ5)
- GĐ3 Đăng nhập, phân quyền – nghiệm thu đạt 01/11
- GĐ4 Giao việc, báo cáo ngày 14 vị trí – đang nghiệm thu
- GĐ6b Vị trí tự tạo (GĐNM tự thêm vị trí, không cần SQL) + nhập 1 lần 16 nhân sự theo danh sách 02/11 – chờ chạy `09_vi_tri.sql` rồi bấm nút trong Quản lý tài khoản

## Thông báo Bảo hành tại nhà (GĐ98)
- Chạy `supabase/98_bh_thong_bao_day.sql` (sau file 39, 91), rồi cập nhật Edge Function `send-push` bằng `supabase/functions/send-push/index.ts` (Verify JWT vẫn TẮT, hàm kiểm tra CRON_SECRET).
- Thợ bấm Thông báo → Bật thông báo trên máy này. iPhone phải thêm trang vào Màn hình chính trước.
