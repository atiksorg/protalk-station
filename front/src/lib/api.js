// Токен сессии хранится строго в памяти SPA (без localStorage/sessionStorage).
let bearerToken = "";

export function setSessionToken(token) {
  bearerToken = token || "";
}

export function getSessionToken() {
  return bearerToken;
}

export function detectClientOs() {
  if (typeof navigator === "undefined") return "windows";
  const ua = `${navigator.userAgent || ""} ${navigator.platform || ""}`.toLowerCase();
  if (ua.includes("mac")) return "macos";
  if (ua.includes("linux") && !ua.includes("android")) return "linux";
  return "windows";
}

async function request(method, path, body) {
  const headers = { Accept: "application/json" };
  if (bearerToken) {
    headers.Authorization = `Bearer ${bearerToken}`;
  }
  if (body !== undefined) {
    headers["Content-Type"] = "application/json";
  }

  const response = await fetch(path, {
    method,
    headers,
    body: body !== undefined ? JSON.stringify(body) : undefined,
  });

  const data = await response.json().catch(() => ({}));
  if (!response.ok) {
    throw new Error(data?.error || `HTTP ${response.status}`);
  }
  return data;
}

export function loginWithProTalkPayload(payload, locale) {
  return request("POST", "/api/auth/protalk", { ...payload, locale });
}

export function logoutSession() {
  return request("POST", "/api/auth/logout");
}

export function saveUserLocale(locale) {
  if (!bearerToken) return Promise.resolve({ locale });
  return request("PATCH", "/api/auth/locale", { locale });
}

export function fetchBots() {
  return request("GET", "/api/bots");
}

export function prepareBotInstall({ botId, deviceType = "yandex", wakeWord = "protalk", locale = "ru" }) {
  return request("POST", "/api/install/prepare", { botId, deviceType, wakeWord, locale });
}

export function fetchInstallStatus(token) {
  return request("GET", `/api/install/status/${encodeURIComponent(token)}`);
}

export function completeInstall({ token, deviceModel, deviceName }) {
  return request("POST", "/api/install/complete", { token, deviceModel, deviceName });
}

export function removeDeviceBinding(bindingId) {
  return request("DELETE", `/api/bindings/${encodeURIComponent(bindingId)}`);
}

export function getInstallerDownloadUrl(os) {
  return `/api/installer/download?os=${encodeURIComponent(os)}`;
}
