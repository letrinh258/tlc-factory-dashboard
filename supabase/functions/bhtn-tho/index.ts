// =====================================================================
// TLC DASHBOARD · Edge Function "bhtn-tho" (GĐ91)
// GĐNM, trưởng BH tại nhà, trưởng BH nhà máy tạo, khóa, mở khóa, cấp lại mật khẩu
// cho tài khoản THỢ bảo hành tại nhà. Quyền do hàm bhtn_quyen (= 3) quyết định.
// Tài khoản thợ chỉ nằm ở bảng bhtn_tho, không có hồ sơ trong profiles, nên
// không có quyền nào ở Dashboard nhà máy.
// Khóa bí mật chỉ nằm ở máy chủ Supabase.
// Cài đặt: Supabase → Edge Functions → Deploy a new function → Via Editor
//          Tên: bhtn-tho · dán toàn bộ file này · TẮT "Verify JWT" (hàm tự kiểm tra người gọi)
// =====================================================================
import { createClient } from "npm:@supabase/supabase-js@2.49.4";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const DOMAIN = "tlc.local";
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...CORS, "Content-Type": "application/json" } });
function secretKey(): string {
  try {
    const keys = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}");
    if (keys.default) return keys.default;
  } catch (_) { /* dùng khóa cũ bên dưới */ }
  return Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
}
// Mật khẩu tạm 10 ký tự chữ thường và số, bỏ ký tự dễ nhầm, dễ gõ trên điện thoại
function tempPassword(): string {
  const a = "abcdefghjkmnpqrstuvwxyz", d = "23456789", all = a + d;
  const buf = new Uint32Array(10); crypto.getRandomValues(buf);
  return a[buf[0] % a.length] + d[buf[1] % d.length] + [...buf.slice(2)].map((n) => all[n % all.length]).join("");
}
const khongDau = (s: string) =>
  s.normalize("NFD").replace(/[\u0300-\u036f]/g, "").replace(/[đĐ]/g, "d").toLowerCase().replace(/[^a-z0-9 ]/g, " ").trim().split(/\s+/);

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ error: "Chỉ nhận POST" }, 405);
  const admin = createClient(Deno.env.get("SUPABASE_URL")!, secretKey(), { auth: { persistSession: false, autoRefreshToken: false } });

  const token = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
  if (!token) return json({ error: "Chưa đăng nhập" }, 401);
  const { data: who, error: werr } = await admin.auth.getUser(token);
  if (werr || !who?.user) return json({ error: "Phiên đăng nhập không hợp lệ, hãy đăng nhập lại" }, 401);
  const { data: me } = await admin.from("profiles").select("id, status").eq("id", who.user.id).maybeSingle();
  // Hỏi quyền bằng chính phiên của người gọi, không dùng quyền máy chủ
  const caller = createClient(Deno.env.get("SUPABASE_URL")!, secretKey(), {
    auth: { persistSession: false, autoRefreshToken: false }, global: { headers: { Authorization: `Bearer ${token}` } },
  });
  const { data: quyen, error: qerr } = await caller.rpc("bhtn_quyen");
  if (!me || me.status !== "active" || qerr || quyen !== 3) return json({ error: "Chỉ GĐNM hoặc trưởng bộ phận Bảo hành được quản lý tài khoản thợ" }, 403);

  let body: Record<string, unknown>;
  try { body = await req.json(); } catch { return json({ error: "Dữ liệu gửi lên không đúng định dạng" }, 400); }
  const tram = String(body.tram ?? "");
  const log = (action: string, target: string, data: unknown) =>
    admin.from("audit_logs").insert({ actor: me.id, table_name: "bhtn_tho", row_id: target, action, new_data: data });

  try {
    const { data: co } = await admin.from("bhtn_tho").select("uid, username, status").eq("tram", tram).maybeSingle();
    if (body.action === "create") {
      if (co) return json({ error: "Người này đã có tài khoản " + co.username }, 400);
      const { data: t } = await admin.from("bhtn_docs").select("data, deleted").eq("kind", "tram").eq("id", tram).maybeSingle();
      if (!t || t.deleted) return json({ error: "Không tìm thấy thợ này. Đợi web báo Đã lưu rồi thử lại" }, 400);
      const ten = String(t.data.ten ?? ""), sdt = String(t.data.sdt ?? "").replace(/\D/g, ""), w = khongDau(ten);
      // Tên đăng nhập là số điện thoại; chưa có số thì lấy tên + chữ cái đầu của họ, đệm
      const goc = /^0\d{9}$/.test(sdt) ? sdt : "tho" + w[w.length - 1] + w.slice(0, -1).map((x) => x[0]).join("");
      const password = tempPassword();
      for (let n = 1; n < 10; n++) {
        const username = goc + (n > 1 ? (/^\d+$/.test(goc) ? "b" : "") + n : "");
        const { data: c, error } = await admin.auth.admin.createUser({
          email: `${username}@${DOMAIN}`, password, email_confirm: true, user_metadata: { username, full_name: ten, loai: "tho-bhtn" },
        });
        if (error || !c.user) {
          if (/already|exist/i.test(error?.message ?? "")) continue;
          return json({ error: "Không tạo được tài khoản: " + (error?.message ?? "") }, 400);
        }
        const { error: e2 } = await admin.from("bhtn_tho").insert({ uid: c.user.id, tram, username, created_by: me.id });
        if (e2) { await admin.auth.admin.deleteUser(c.user.id); return json({ error: "Không lưu được tài khoản: " + e2.message }, 400); }
        await log("THO_CREATE", c.user.id, { username, tram });
        return json({ ok: true, username, password });
      }
      return json({ error: "Không tìm được tên đăng nhập còn trống" }, 400);
    }
    if (!co) return json({ error: "Người này chưa có tài khoản" }, 400);
    if (body.action === "reset_password") {
      const password = tempPassword();
      const { error } = await admin.auth.admin.updateUserById(co.uid, { password });
      if (error) return json({ error: error.message }, 400);
      await admin.from("bhtn_tho").update({ must_change_pw: true }).eq("uid", co.uid);
      await log("THO_RESET_PASSWORD", co.uid, {});
      return json({ ok: true, username: co.username, password });
    }
    if (body.action === "set_status") {
      const status = body.status === "locked" ? "locked" : "active";
      const { error } = await admin.auth.admin.updateUserById(co.uid, { ban_duration: status === "locked" ? "876000h" : "none" });
      if (error) return json({ error: error.message }, 400);
      const { error: e2 } = await admin.from("bhtn_tho").update({ status }).eq("uid", co.uid);
      if (e2) return json({ error: e2.message }, 400);
      await log(status === "locked" ? "THO_LOCK" : "THO_UNLOCK", co.uid, {});
      return json({ ok: true, status });
    }
    return json({ error: "Thao tác không hợp lệ" }, 400);
  } catch (e) {
    return json({ error: "Lỗi máy chủ: " + (e as Error).message }, 500);
  }
});
