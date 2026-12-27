const ACCOUNT_BASE = (process.env.PROTALK_ACCOUNT_URL || "https://account.pro-talk.ru").replace(/\/+$/, "");

function sanitizeImageUrl(url) {
  if (typeof url !== "string") return "";
  const trimmed = url.trim();
  if (!trimmed) return "";
  try {
    const parsed = new URL(trimmed);
    if (parsed.protocol === "https:" || parsed.protocol === "http:") {
      return parsed.toString();
    }
  } catch {
    return "";
  }
  return "";
}

/**
 * Запрашивает актуальный список ИИ-ботов пользователя с платформы ProTalk:
 * POST https://account.pro-talk.ru/get_user_bots  { ruid }
 */
export async function fetchUserBots(ruid) {
  if (!ruid || typeof ruid !== "string" || !/^[A-Za-z0-9_-]{4,64}$/.test(ruid.trim())) {
    throw new Error("Некорректный идентификатор пользователя ruid");
  }

  const response = await fetch(`${ACCOUNT_BASE}/get_user_bots`, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      Accept: "application/json",
    },
    body: JSON.stringify({ ruid: ruid.trim() }),
    signal: AbortSignal.timeout(12000),
  });

  if (!response.ok) {
    const text = await response.text().catch(() => "");
    throw new Error(`ProTalk API HTTP ${response.status}: ${text.slice(0, 180)}`);
  }

  const raw = await response.json();
  const list = Array.isArray(raw) ? raw : Array.isArray(raw?.bots) ? raw.bots : [];

  return list
    .filter((item) => item && item.bot_id != null)
    .map((item) => ({
      bot_id: String(item.bot_id),
      bot_token: String(item.bot_token || ""),
      bot_record_id: String(item.bot_record_id || ""),
      edit_record_id: String(item.edit_record_id || ""),
      name: String(item.name || `Bot #${item.bot_id}`).trim(),
      ai_model: String(item.ai_model || ""),
      api_host: String(item.api_host || ""),
      avatar: sanitizeImageUrl(item.avatar),
      hello: String(item.hello || "").trim(),
      sex: String(item.sex || ""),
      tarif: String(item.tarif || ""),
      active: Boolean(item.active),
      favorite: Boolean(item.favorite),
    }));
}

/**
 * Публичное представление бота для браузера — без лишнего экспонирования секретного bot_token в списке.
 */
export function toPublicBot(bot, bindings = []) {
  return {
    bot_id: bot.bot_id,
    bot_record_id: bot.bot_record_id,
    name: bot.name,
    ai_model: bot.ai_model,
    api_host: bot.api_host,
    avatar: bot.avatar,
    hello: bot.hello,
    sex: bot.sex,
    tarif: bot.tarif,
    active: bot.active,
    favorite: bot.favorite,
    bindings: bindings.filter((b) => String(b.bot_id) === String(bot.bot_id)),
  };
}
