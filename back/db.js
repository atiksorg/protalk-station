import crypto from "node:crypto";

const DB_ENDPOINT = process.env.PROTALK_DB_API_URL || "https://db.pro-talk.ru/api/proxy/query";
const DB_NAME = process.env.PROTALK_DB_NAME || "protalk_station";

function getDbUserId() {
  return (process.env.PROTALK_DB_USER_ID || "").trim();
}

// Безопасный in-memory фолбэк используется только если PROTALK_DB_USER_ID не задан
// или внешний DB-прокси временно недоступен в изолированном окружении.
const memoryStore = {
  users: new Map(),
  configs: new Map(),
  tokens: new Map(),
  bindings: new Map(),
};

let schemaInitialized = false;
let lastDbMode = getDbUserId() ? "protalk_db" : "memory_fallback";

export function getDbMode() {
  return lastDbMode;
}

export function hashToken(rawToken) {
  return crypto.createHash("sha256").update(String(rawToken)).digest("hex");
}

/**
 * Выполняет параметризованный SQL-запрос к базе protalk_station через ProTalk DB Proxy.
 */
export async function queryProTalkDb(sql, params = [], safeMode = true) {
  const userId = getDbUserId();
  if (!userId) {
    lastDbMode = "memory_fallback";
    return null;
  }

  const response = await fetch(DB_ENDPOINT, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "X-User-Id": userId,
    },
    body: JSON.stringify({
      database: DB_NAME,
      query: sql,
      params,
      safeMode,
    }),
    signal: AbortSignal.timeout(8000),
  });

  if (!response.ok) {
    const text = await response.text().catch(() => "");
    throw new Error(`ProTalk DB HTTP ${response.status}: ${text.slice(0, 200)}`);
  }

  const data = await response.json();
  if (data && data.error) {
    throw new Error(String(data.error));
  }
  lastDbMode = "protalk_db";
  return data;
}

function extractRows(result) {
  if (!result) return [];
  if (Array.isArray(result)) return result;
  if (Array.isArray(result.rows)) return result.rows;
  if (Array.isArray(result.data?.rows)) return result.data.rows;
  if (Array.isArray(result.data)) return result.data;
  return [];
}

export async function ensureSchema() {
  if (schemaInitialized || !getDbUserId()) return;
  try {
    await queryProTalkDb(
      `CREATE TABLE IF NOT EXISTS station_users (
        ruid TEXT PRIMARY KEY,
        email TEXT NOT NULL,
        partner_name TEXT DEFAULT '',
        partner_domain TEXT DEFAULT '',
        balance NUMERIC DEFAULT 0,
        expiration TEXT DEFAULT '',
        preferred_locale TEXT DEFAULT 'ru',
        created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
        updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
      );`,
      [],
      false,
    );

    await queryProTalkDb(
      `CREATE TABLE IF NOT EXISTS station_bot_configs (
        id TEXT PRIMARY KEY,
        ruid TEXT NOT NULL,
        bot_id TEXT NOT NULL,
        bot_name TEXT NOT NULL,
        device_type TEXT NOT NULL DEFAULT 'yandex',
        realtime_ws_url TEXT NOT NULL,
        wake_word TEXT NOT NULL DEFAULT 'protalk',
        locale TEXT NOT NULL DEFAULT 'ru',
        config_file_url TEXT DEFAULT '',
        updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
      );`,
      [],
      false,
    );

    await queryProTalkDb(
      `CREATE TABLE IF NOT EXISTS station_install_tokens (
        token_hash TEXT PRIMARY KEY,
        ruid TEXT NOT NULL,
        bot_id TEXT NOT NULL,
        device_type TEXT NOT NULL DEFAULT 'yandex',
        payload_json TEXT NOT NULL,
        s3f_url TEXT DEFAULT '',
        status TEXT NOT NULL DEFAULT 'pending',
        expires_at TIMESTAMPTZ NOT NULL,
        created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
        claimed_at TIMESTAMPTZ
      );`,
      [],
      false,
    );

    await queryProTalkDb(
      `CREATE TABLE IF NOT EXISTS station_device_bindings (
        id TEXT PRIMARY KEY,
        ruid TEXT NOT NULL,
        bot_id TEXT NOT NULL,
        bot_name TEXT DEFAULT '',
        device_type TEXT NOT NULL DEFAULT 'yandex',
        device_model TEXT DEFAULT 'Яндекс Станция',
        device_name TEXT DEFAULT '',
        speaker_uid TEXT DEFAULT '',
        firmware_version TEXT DEFAULT '1.0.0',
        status TEXT NOT NULL DEFAULT 'bound',
        last_seen_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
        created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
      );`,
      [],
      false,
    );

    schemaInitialized = true;
  } catch (err) {
    console.warn("[db] Не удалось инициализировать схему protalk_station, включён memory fallback:", err.message);
    lastDbMode = "memory_fallback";
  }
}

export async function upsertUser(user) {
  await ensureSchema();
  const record = {
    ruid: String(user.ruid),
    email: String(user.email || ""),
    partner_name: String(user.partner_name || "ProTalk"),
    partner_domain: String(user.partner_domain || "pro-talk.ru"),
    balance: Number(user.balance || 0),
    expiration: String(user.expiration || ""),
    preferred_locale: ["ru", "en", "kk"].includes(user.preferred_locale) ? user.preferred_locale : "ru",
    updated_at: new Date().toISOString(),
  };

  const existingMem = memoryStore.users.get(record.ruid);
  memoryStore.users.set(record.ruid, {
    ...record,
    preferred_locale: existingMem?.preferred_locale || record.preferred_locale,
  });

  if (getDbUserId() && schemaInitialized) {
    try {
      await queryProTalkDb(
        `INSERT INTO station_users (ruid, email, partner_name, partner_domain, balance, expiration, preferred_locale, updated_at)
         VALUES ($1, $2, $3, $4, $5, $6, $7, NOW())
         ON CONFLICT (ruid) DO UPDATE SET
           email = EXCLUDED.email,
           partner_name = EXCLUDED.partner_name,
           partner_domain = EXCLUDED.partner_domain,
           balance = EXCLUDED.balance,
           expiration = EXCLUDED.expiration,
           updated_at = NOW();`,
        [
          record.ruid,
          record.email,
          record.partner_name,
          record.partner_domain,
          record.balance,
          record.expiration,
          record.preferred_locale,
        ],
        false,
      );
    } catch (err) {
      console.warn("[db] upsertUser fallback:", err.message);
    }
  }
  return memoryStore.users.get(record.ruid);
}

export async function updateUserLocale(ruid, locale) {
  const safeLocale = ["ru", "en", "kk"].includes(locale) ? locale : "ru";
  const existing = memoryStore.users.get(ruid);
  if (existing) {
    existing.preferred_locale = safeLocale;
    memoryStore.users.set(ruid, existing);
  }
  if (getDbUserId() && schemaInitialized) {
    try {
      await queryProTalkDb(
        `UPDATE station_users SET preferred_locale = $1, updated_at = NOW() WHERE ruid = $2;`,
        [safeLocale, ruid],
        false,
      );
    } catch (err) {
      console.warn("[db] updateUserLocale fallback:", err.message);
    }
  }
  return safeLocale;
}

export async function saveBotConfig(config) {
  await ensureSchema();
  const id = `${config.ruid}:${config.bot_id}:${config.device_type}`;
  const entry = {
    id,
    ruid: String(config.ruid),
    bot_id: String(config.bot_id),
    bot_name: String(config.bot_name || ""),
    device_type: String(config.device_type || "yandex"),
    realtime_ws_url: String(config.realtime_ws_url),
    wake_word: String(config.wake_word || "protalk"),
    locale: String(config.locale || "ru"),
    config_file_url: String(config.config_file_url || ""),
    updated_at: new Date().toISOString(),
  };
  memoryStore.configs.set(id, entry);

  if (getDbUserId() && schemaInitialized) {
    try {
      await queryProTalkDb(
        `INSERT INTO station_bot_configs
          (id, ruid, bot_id, bot_name, device_type, realtime_ws_url, wake_word, locale, config_file_url, updated_at)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, NOW())
         ON CONFLICT (id) DO UPDATE SET
           bot_name = EXCLUDED.bot_name,
           realtime_ws_url = EXCLUDED.realtime_ws_url,
           wake_word = EXCLUDED.wake_word,
           locale = EXCLUDED.locale,
           config_file_url = EXCLUDED.config_file_url,
           updated_at = NOW();`,
        [
          entry.id,
          entry.ruid,
          entry.bot_id,
          entry.bot_name,
          entry.device_type,
          entry.realtime_ws_url,
          entry.wake_word,
          entry.locale,
          entry.config_file_url,
        ],
        false,
      );
    } catch (err) {
      console.warn("[db] saveBotConfig fallback:", err.message);
    }
  }
  return entry;
}

export async function createInstallToken({ rawToken, ruid, botId, deviceType, payload, s3fUrl, ttlSeconds = 900 }) {
  await ensureSchema();
  const tokenHash = hashToken(rawToken);
  const expiresAt = new Date(Date.now() + ttlSeconds * 1000).toISOString();
  const payloadJson = JSON.stringify(payload);
  const entry = {
    token_hash: tokenHash,
    ruid: String(ruid),
    bot_id: String(botId),
    device_type: String(deviceType || "yandex"),
    payload_json: payloadJson,
    s3f_url: String(s3fUrl || ""),
    status: "pending",
    expires_at: expiresAt,
    created_at: new Date().toISOString(),
    claimed_at: null,
  };
  memoryStore.tokens.set(tokenHash, entry);

  if (getDbUserId() && schemaInitialized) {
    try {
      await queryProTalkDb(
        `INSERT INTO station_install_tokens
          (token_hash, ruid, bot_id, device_type, payload_json, s3f_url, status, expires_at)
         VALUES ($1, $2, $3, $4, $5, $6, 'pending', $7::timestamptz);`,
        [tokenHash, entry.ruid, entry.bot_id, entry.device_type, payloadJson, entry.s3f_url, expiresAt],
        false,
      );
    } catch (err) {
      console.warn("[db] createInstallToken fallback:", err.message);
    }
  }
  return entry;
}

export async function getInstallTokenRecord(rawToken) {
  await ensureSchema();
  const tokenHash = hashToken(rawToken);
  let record = memoryStore.tokens.get(tokenHash) || null;

  if (!record && getDbUserId() && schemaInitialized) {
    try {
      const res = await queryProTalkDb(
        `SELECT token_hash, ruid, bot_id, device_type, payload_json, s3f_url, status, expires_at, created_at, claimed_at
         FROM station_install_tokens WHERE token_hash = $1 LIMIT 1;`,
        [tokenHash],
        true,
      );
      const rows = extractRows(res);
      if (rows[0]) {
        record = rows[0];
        memoryStore.tokens.set(tokenHash, record);
      }
    } catch (err) {
      console.warn("[db] getInstallTokenRecord fallback:", err.message);
    }
  }

  if (!record) return null;
  if (new Date(record.expires_at).getTime() < Date.now() && record.status === "pending") {
    record.status = "expired";
  }
  return record;
}

export async function updateInstallTokenStatus(rawToken, status) {
  const tokenHash = hashToken(rawToken);
  const existing = memoryStore.tokens.get(tokenHash);
  if (existing) {
    existing.status = status;
    if (status === "claimed" || status === "installed") {
      existing.claimed_at = new Date().toISOString();
    }
    memoryStore.tokens.set(tokenHash, existing);
  }

  if (getDbUserId() && schemaInitialized) {
    try {
      await queryProTalkDb(
        `UPDATE station_install_tokens
         SET status = $1, claimed_at = COALESCE(claimed_at, NOW())
         WHERE token_hash = $2;`,
        [status, tokenHash],
        false,
      );
    } catch (err) {
      console.warn("[db] updateInstallTokenStatus fallback:", err.message);
    }
  }
}

export async function listUserBindings(ruid) {
  await ensureSchema();
  if (getDbUserId() && schemaInitialized) {
    try {
      const res = await queryProTalkDb(
        `SELECT id, ruid, bot_id, bot_name, device_type, device_model, device_name, speaker_uid, firmware_version, status, last_seen_at, created_at
         FROM station_device_bindings
         WHERE ruid = $1
         ORDER BY created_at DESC;`,
        [String(ruid)],
        true,
      );
      const rows = extractRows(res);
      for (const row of rows) {
        memoryStore.bindings.set(row.id, row);
      }
      return rows;
    } catch (err) {
      console.warn("[db] listUserBindings fallback:", err.message);
    }
  }

  return [...memoryStore.bindings.values()]
    .filter((b) => b.ruid === String(ruid))
    .sort((a, b) => String(b.created_at).localeCompare(String(a.created_at)));
}

export async function upsertDeviceBinding(binding) {
  await ensureSchema();
  const id = binding.id || crypto.randomUUID();
  const entry = {
    id,
    ruid: String(binding.ruid),
    bot_id: String(binding.bot_id),
    bot_name: String(binding.bot_name || ""),
    device_type: String(binding.device_type || "yandex"),
    device_model: String(binding.device_model || "Яндекс Станция"),
    device_name: String(binding.device_name || "Яндекс Станция"),
    speaker_uid: String(binding.speaker_uid || ""),
    firmware_version: String(binding.firmware_version || "1.0.0"),
    status: String(binding.status || "bound"),
    last_seen_at: new Date().toISOString(),
    created_at: new Date().toISOString(),
  };

  memoryStore.bindings.set(id, entry);

  if (getDbUserId() && schemaInitialized) {
    try {
      await queryProTalkDb(
        `INSERT INTO station_device_bindings
          (id, ruid, bot_id, bot_name, device_type, device_model, device_name, speaker_uid, firmware_version, status, last_seen_at)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, NOW())
         ON CONFLICT (id) DO UPDATE SET
           bot_id = EXCLUDED.bot_id,
           bot_name = EXCLUDED.bot_name,
           device_model = EXCLUDED.device_model,
           device_name = EXCLUDED.device_name,
           firmware_version = EXCLUDED.firmware_version,
           status = EXCLUDED.status,
           last_seen_at = NOW();`,
        [
          entry.id,
          entry.ruid,
          entry.bot_id,
          entry.bot_name,
          entry.device_type,
          entry.device_model,
          entry.device_name,
          entry.speaker_uid,
          entry.firmware_version,
          entry.status,
        ],
        false,
      );
    } catch (err) {
      console.warn("[db] upsertDeviceBinding fallback:", err.message);
    }
  }
  return entry;
}

export async function deleteDeviceBinding(id, ruid) {
  await ensureSchema();
  const existing = memoryStore.bindings.get(id);
  if (existing && existing.ruid === String(ruid)) {
    memoryStore.bindings.delete(id);
  }

  if (getDbUserId() && schemaInitialized) {
    try {
      await queryProTalkDb(
        `DELETE FROM station_device_bindings WHERE id = $1 AND ruid = $2;`,
        [String(id), String(ruid)],
        false,
      );
    } catch (err) {
      console.warn("[db] deleteDeviceBinding fallback:", err.message);
    }
  }
  return true;
}
