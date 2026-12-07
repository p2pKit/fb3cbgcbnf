/* Minimal service worker used only to probe whether WKWebView registers one. */
self.addEventListener("install", function (event) {
  self.skipWaiting();
});
self.addEventListener("activate", function (event) {
  event.waitUntil(self.clients.claim());
});
self.addEventListener("fetch", function (event) {
  // Pass-through: the fixture never caches, it only proves the worker ran.
});
