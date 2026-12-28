import crypto from "node:crypto";
import fs from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";
import {
  createSessionToken,
  extractBearerToken,
  revokeSessionToken,
  verifySessionToken,
} from "./auth.js";
import {
  createInstallToken,
  deleteDeviceBinding,
  getDbMode,
  getInstallTokenRecord,
  listUserBindings,
  saveBotConfig,
  updateInstallTokenStatus,
  updateUserLocale,
  upsertDeviceBinding,
  upsertUser,
} from "./db.js";
import { fetchUserBots, toPublicBot } from "./protalk.js";
import { uploadConfigToS3f } from "./s3f.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, "..");
const YANDEX_INSTALLER_DIR = path.resolve(REPO_ROOT, "devices", "yandex", "installer");
const DEFAULT_PUBLIC_URL = "https://station.pro-talk.ru";
const DEFAULT_WIN_INSTALLER_URL =
  "https://gitverse.ru/atiks/protalk-station-win-client/content/master/ProTalkStationSetup-windows-amd64.exe";
const DEFAULT_FIRMWARE_REPO = "atiksorg/protalk-station";
const REALTIME_WS_URL = (process.env.PROTALK_REALTIME_WS_URL || "wss://live.pro-talk.ru/ws").trim();
const MAX_BODY_BYTES = 64 * 1024;

function sendJson(res, statusCode, data, extraHeaders = {}) {
  const payload = JSON.stringify(data);
  res.writeHead(statusCode, {
    "Content-Type": "application/json; charset=utf-8",
    "Cache-Control": "no-store",
    "X-Content-Type-Options": "nosniff",
    ...extraHeaders,
  });
  res.end(payload);
}

async function readJsonBody(req) {
  let size = 0;
  const chunks = [];
  for await (const chunk of req) {
    size += chunk.length;
    if (size > MAX_BODY_BYTES) {
      const err = new Error("Слишком большой размер запроса");
      err.statusCode = 413;
      throw err;
    }
    chunks.push(chunk);
  }
  if (!chunks.length) return {};
  try {
    return JSON.parse(Buffer.concat(chunks).toString("utf8"));
  } catch {
    const err = new Error("Некорректный JSON в теле запроса");
    err.statusCode = 400;
    throw err;
  }
}

function safeSlug(input, fallback = "bot") {
  const slug = String(input || "")
    .toLowerCase()
    .replace(/[^a-z0-9_-]+/g, "-")
    .replace(/^-+|-+$/g, "")
    .slice(0, 40);
  return slug || fallback;
}

function getPublicBaseUrl(req) {
  if (process.env.PROTALK_PUBLIC_URL) {
    return process.env.PROTALK_PUBLIC_URL.replace(/\/+$/, "");
  }
  const host = String(req.headers["x-forwarded-host"] || req.headers.host || "").split(",")[0].trim();
  if (!host) {
    return DEFAULT_PUBLIC_URL;
  }
  const proto = String(req.headers["x-forwarded-proto"] || "https").split(",")[0].trim();
  return `${proto}://${host}`;
}

function requireAuth(req, res) {
  const token = extractBearerToken(req);
  const session = verifySessionToken(token);
  if (!session) {
    sendJson(res, 401, { error: "Требуется авторизация через ProTalk" });
    return null;
  }
  return { session, token };
}

/**
 * Основной обработчик всех маршрутов `/api/*` платформы ProTalk Station.
 * Возвращает `true`, если маршрут был обработан, иначе `false`.
 */
export async function handleApiRequest(req, res) {
  const url = new URL(req.url || "/", "http://localhost");
  const pathname = url.pathname;
  if (!pathname.startsWith("/api/")) {
    return false;
  }

  const method = (req.method || "GET").toUpperCase();

  try {
    // 1. Health & capabilities
    if (method === "GET" && pathname === "/api/health") {
      sendJson(res, 200, {
        ok: true,
        product: "ProTalk Station",
        dbMode: getDbMode(),
        realtimeWsUrl: REALTIME_WS_URL,
        devices: [
          {
            id: "yandex",
            name: "Яндекс Станция",
            status: "ready",
            transport: "realtime_ws",
            installerPath: "/devices/yandex",
          },
        ],
      });
      return true;
    }

    // 2. Авторизация через ProTalk (приём данных из postMessage iframe account.pro-talk.ru)
    if (method === "POST" && pathname === "/api/auth/protalk") {
      const body = await readJsonBody(req);
      const ruid = String(body.ruid || "").trim();
      const email = String(body.email || "").trim();
      if (!/^[A-Za-z0-9_-]{4,64}$/.test(ruid) || !email.includes("@")) {
        sendJson(res, 400, { error: "Некорректные данные авторизации ProTalk" });
        return true;
      }

      // Проверяем валидность ruid на стороне сервера запросом к ProTalk API
      try {
        await fetchUserBots(ruid);
      } catch (err) {
        sendJson(res, 403, { error: `Не удалось подтвердить аккаунт ProTalk: ${err.message}` });
        return true;
      }

      const user = await upsertUser({
        ruid,
        email,
        partner_name: body.partner_name || "ProTalk",
        partner_domain: body.partner_domain || "pro-talk.ru",
        balance: Number(body.balance || 0),
        expiration: String(body.expiration || ""),
        preferred_locale: body.locale || "ru",
      });

      const sessionToken = createSessionToken({
        ...user,
        user_bot_id: body.user_bot_id || "",
      });

      sendJson(res, 200, {
        token: sessionToken,
        user: {
          ruid: user.ruid,
          email: user.email,
          partner_name: user.partner_name,
          partner_domain: user.partner_domain,
          balance: user.balance,
          expiration: user.expiration,
          preferred_locale: user.preferred_locale,
        },
      });
      return true;
    }

    // 3. Текущий пользователь
    if (method === "GET" && pathname === "/api/auth/me") {
      const auth = requireAuth(req, res);
      if (!auth) return true;
      const bindings = await listUserBindings(auth.session.ruid);
      sendJson(res, 200, {
        user: {
          ruid: auth.session.ruid,
          email: auth.session.email,
          partner_name: auth.session.partner_name,
          partner_domain: auth.session.partner_domain,
          balance: auth.session.balance,
          expiration: auth.session.expiration,
        },
        bindingsCount: bindings.length,
      });
      return true;
    }

    // 4. Сохранение предпочитаемого языка пользователя (ru / en / kk)
    if (method === "PATCH" && pathname === "/api/auth/locale") {
      const auth = requireAuth(req, res);
      if (!auth) return true;
      const body = await readJsonBody(req);
      const saved = await updateUserLocale(auth.session.ruid, String(body.locale || "ru"));
      sendJson(res, 200, { locale: saved });
      return true;
    }

    // 5. Выход из сессии
    if (method === "POST" && pathname === "/api/auth/logout") {
      const token = extractBearerToken(req);
      if (token) revokeSessionToken(token);
      sendJson(res, 200, { ok: true });
      return true;
    }

    // 6. Получение списка ИИ-ботов пользователя из ProTalk + привязки колонок
    if (method === "GET" && pathname === "/api/bots") {
      const auth = requireAuth(req, res);
      if (!auth) return true;
      const [bots, bindings] = await Promise.all([
        fetchUserBots(auth.session.ruid),
        listUserBindings(auth.session.ruid),
      ]);
      sendJson(res, 200, {
        bots: bots.map((bot) => toPublicBot(bot, bindings)),
        bindings,
        total: bots.length,
      });
      return true;
    }

    // 7. Подготовка установки бота на Яндекс Колонку (одноразовый токен + deep-link + .protalk конфиг)
    if (method === "POST" && pathname === "/api/install/prepare") {
      const auth = requireAuth(req, res);
      if (!auth) return true;
      const body = await readJsonBody(req);
      const botId = String(body.botId || "").trim();
      const deviceType = String(body.deviceType || "yandex").trim();
      const wakeWord = String(body.wakeWord || "protalk").trim().slice(0, 32) || "protalk";
      const locale = ["ru", "en", "kk"].includes(body.locale) ? body.locale : "ru";

      if (!botId) {
        sendJson(res, 400, { error: "Не указан botId" });
        return true;
      }
      if (deviceType !== "yandex") {
        sendJson(res, 400, { error: "Пока поддерживается только устройство yandex" });
        return true;
      }

      const bots = await fetchUserBots(auth.session.ruid);
      const targetBot = bots.find((b) => String(b.bot_id) === botId);
      if (!targetBot) {
        sendJson(res, 404, { error: "Бот не найден в вашем аккаунте ProTalk" });
        return true;
      }

      const rawToken = crypto.randomBytes(24).toString("base64url");
      const publicBase = getPublicBaseUrl(req);

      const configPayload = {
        version: 1,
        product: "ProTalk Station",
        device_type: deviceType,
        transport: "realtime_ws",
        bot_id: targetBot.bot_id,
        bot_token: targetBot.bot_token,
        bot_name: targetBot.name,
        ai_model: targetBot.ai_model,
        greeting: targetBot.hello,
        realtime_ws_url: REALTIME_WS_URL,
        realtime_endpoint: `${REALTIME_WS_URL}?botId=${encodeURIComponent(targetBot.bot_id)}&botToken=${encodeURIComponent(targetBot.bot_token)}`,
        wake_word: wakeWord,
        locale,
        install_token: rawToken,
        api_base: publicBase,
        owner_ruid: auth.session.ruid,
        generated_at: new Date().toISOString(),
      };

      const filename = `protalk-${safeSlug(targetBot.name, `bot-${targetBot.bot_id}`)}.protalk`;
      const s3fUpload = await uploadConfigToS3f(filename, JSON.stringify(configPayload, null, 2), "24h");

      const tokenRecord = await createInstallToken({
        rawToken,
        ruid: auth.session.ruid,
        botId: targetBot.bot_id,
        deviceType,
        payload: configPayload,
        s3fUrl: s3fUpload?.url || "",
        ttlSeconds: 900,
      });

      await saveBotConfig({
        ruid: auth.session.ruid,
        bot_id: targetBot.bot_id,
        bot_name: targetBot.name,
        device_type: deviceType,
        realtime_ws_url: REALTIME_WS_URL,
        wake_word: wakeWord,
        locale,
        config_file_url: s3fUpload?.url || "",
      });

      const deepLink = `protalk-station://install?token=${encodeURIComponent(rawToken)}&api=${encodeURIComponent(publicBase)}`;

      sendJson(res, 200, {
        installToken: rawToken,
        status: tokenRecord.status,
        expiresAt: tokenRecord.expires_at,
        deepLink,
        filename,
        configDownloadUrl: `/api/install/config/${encodeURIComponent(rawToken)}`,
        s3fUrl: s3fUpload?.url || "",
        bot: {
          bot_id: targetBot.bot_id,
          name: targetBot.name,
          ai_model: targetBot.ai_model,
          avatar: targetBot.avatar,
        },
        realtimeWsUrl: REALTIME_WS_URL,
      });
      return true;
    }

    // 8. Опрос статуса одноразового токена установки (для мастера в кабинете)
    if (method === "GET" && pathname.startsWith("/api/install/status/")) {
      const auth = requireAuth(req, res);
      if (!auth) return true;
      const rawToken = decodeURIComponent(pathname.slice("/api/install/status/".length)).trim();
      const record = await getInstallTokenRecord(rawToken);
      if (!record || record.ruid !== auth.session.ruid) {
        sendJson(res, 404, { error: "Токен установки не найден" });
        return true;
      }
      sendJson(res, 200, {
        status: record.status,
        expiresAt: record.expires_at,
        claimedAt: record.claimed_at,
        botId: record.bot_id,
        deviceType: record.device_type,
      });
      return true;
    }

    // 9. Скачивание файла конфигурации `<bot>.protalk` по одноразовому токену
    if (method === "GET" && pathname.startsWith("/api/install/config/")) {
      const rawToken = decodeURIComponent(pathname.slice("/api/install/config/".length)).trim();
      const record = await getInstallTokenRecord(rawToken);
      if (!record || record.status === "expired") {
        sendJson(res, 404, { error: "Срок действия конфигурации истёк. Нажмите «Установить» повторно." });
        return true;
      }
      const parsed = JSON.parse(record.payload_json);
      const filename = `protalk-${safeSlug(parsed.bot_name, `bot-${parsed.bot_id}`)}.protalk`;
      res.writeHead(200, {
        "Content-Type": "application/json; charset=utf-8",
        "Content-Disposition": `attachment; filename="${filename}"`,
        "Cache-Control": "no-store",
        "X-Content-Type-Options": "nosniff",
      });
      res.end(JSON.stringify(parsed, null, 2));
      return true;
    }

    // 10. Выдача полного конфига настольному установщику по одноразовому токену
    if (method === "POST" && pathname === "/api/install/claim") {
      const body = await readJsonBody(req);
      const rawToken = String(body.token || "").trim();
      const record = await getInstallTokenRecord(rawToken);
      if (!record) {
        sendJson(res, 404, { error: "Неверный или неизвестный токен установки" });
        return true;
      }
      if (record.status === "expired") {
        sendJson(res, 410, { error: "Срок действия токена истёк" });
        return true;
      }
      if (record.status === "installed") {
        sendJson(res, 409, { error: "Токен уже использован для установки" });
        return true;
      }
      await updateInstallTokenStatus(rawToken, "claimed");
      sendJson(res, 200, {
        ok: true,
        config: JSON.parse(record.payload_json),
      });
      return true;
    }

    // 11. Подтверждение завершённой установки (из настольного установщика или из кабинета)
    if (method === "POST" && pathname === "/api/install/complete") {
      const body = await readJsonBody(req);
      const rawToken = String(body.token || "").trim();
      const record = await getInstallTokenRecord(rawToken);
      if (!record) {
        sendJson(res, 404, { error: "Токен установки не найден" });
        return true;
      }
      const parsed = JSON.parse(record.payload_json);
      await updateInstallTokenStatus(rawToken, "installed");
      const binding = await upsertDeviceBinding({
        ruid: record.ruid,
        bot_id: record.bot_id,
        bot_name: parsed.bot_name || "",
        device_type: record.device_type || "yandex",
        device_model: String(body.deviceModel || "Яндекс Станция").slice(0, 80),
        device_name: String(body.deviceName || parsed.bot_name || "Яндекс Станция").slice(0, 80),
        speaker_uid: String(body.speakerUid || "").slice(0, 80),
        firmware_version: String(body.firmwareVersion || "1.0.0").slice(0, 32),
        status: "bound",
      });
      sendJson(res, 200, { ok: true, binding });
      return true;
    }

    // 12. Удаление привязки колонки
    if (method === "DELETE" && pathname.startsWith("/api/bindings/")) {
      const auth = requireAuth(req, res);
      if (!auth) return true;
      const bindingId = decodeURIComponent(pathname.slice("/api/bindings/".length)).trim();
      if (!bindingId) {
        sendJson(res, 400, { error: "Не указан идентификатор привязки" });
        return true;
      }
      await deleteDeviceBinding(bindingId, auth.session.ruid);
      sendJson(res, 200, { ok: true });
      return true;
    }

    // 13. Скачивание установщика ProTalk Station для Windows (.exe) / macOS / Linux
    if (method === "GET" && pathname === "/api/installer/download") {
      const os = String(url.searchParams.get("os") || "windows").toLowerCase();
      if (os === "windows") {
        const winUrl = (process.env.PROTALK_WIN_INSTALLER_URL || DEFAULT_WIN_INSTALLER_URL).trim();
        res.writeHead(302, {
          Location: winUrl,
          "Cache-Control": "no-store",
        });
        res.end();
        return true;
      }
      const fileMap = {
        macos: { source: "install.sh", downloadName: "protalk-station-yandex-install.sh", mime: "text/x-shellscript; charset=utf-8" },
        linux: { source: "install.sh", downloadName: "protalk-station-yandex-install.sh", mime: "text/x-shellscript; charset=utf-8" },
      };
      const entry = fileMap[os] || fileMap.linux;
      const resolved = path.resolve(YANDEX_INSTALLER_DIR, entry.source);
      if (!resolved.startsWith(YANDEX_INSTALLER_DIR + path.sep)) {
        sendJson(res, 400, { error: "Недопустимый путь к установщику" });
        return true;
      }
      const rawRepo = (process.env.PROTALK_FIRMWARE_REPO || DEFAULT_FIRMWARE_REPO).trim();
      const firmwareRepo = /^[a-zA-Z0-9._-]+\/[a-zA-Z0-9._-]+$/.test(rawRepo)
        ? rawRepo
        : DEFAULT_FIRMWARE_REPO;
      const rawScript = await fs.readFile(resolved, "utf8");
      const scriptContent = rawScript.replaceAll("__REPO__", firmwareRepo).replaceAll("\r\n", "\n");
      res.writeHead(200, {
        "Content-Type": entry.mime,
        "Content-Disposition": `attachment; filename="${entry.downloadName}"`,
        "Cache-Control": "no-store",
        "X-Content-Type-Options": "nosniff",
      });
      res.end(scriptContent);
      return true;
    }

    sendJson(res, 404, { error: "Маршрут API не найден" });
    return true;
  } catch (err) {
    const code = Number(err.statusCode || 500);
    sendJson(res, code, { error: err.message || "Внутренняя ошибка сервера" });
    return true;
  }
}
