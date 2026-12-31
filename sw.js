// GĐ34: Service Worker cho Web Push — nhận thông báo cả khi không mở app.
self.addEventListener("install", () => self.skipWaiting());
self.addEventListener("activate", (e) => e.waitUntil(self.clients.claim()));

self.addEventListener("push", (event) => {
  let data = { title: "TLC Dashboard", body: "Có cập nhật mới", tag: "tlc-push", url: "./" };
  try {
    if (event.data) data = Object.assign(data, event.data.json());
  } catch (e) {}
  event.waitUntil(
    self.registration.showNotification(data.title, {
      body: data.body,
      tag: data.tag,
      renotify: true,
      vibrate: [200, 100, 200],
      icon: "icons/icon-192.png",
      badge: "icons/icon-192.png",
      data: { url: data.url || "./" },
    }),
  );
});

self.addEventListener("notificationclick", (event) => {
  event.notification.close();
  const url = (event.notification.data && event.notification.data.url) || "./";
  event.waitUntil(
    self.clients.matchAll({ type: "window", includeUncontrolled: true }).then((list) => {
      // Trang thợ (bao-hanh.html): chỉ chuyển tới đúng trang đó, không nhầm sang tab Dashboard
      const trang = url.replace(/^\.\//, "").split("#")[0];
      for (const c of list) {
        if ("focus" in c && (!trang || c.url.includes(trang))) return c.focus();
      }
      if (self.clients.openWindow) return self.clients.openWindow(url);
    }),
  );
});
