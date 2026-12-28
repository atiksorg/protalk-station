const MAX_CONFIG_BYTES = 64 * 1024;

export async function parseProTalkConfigFile(file) {
  if (!file) throw new Error("Файл конфигурации не выбран.");
  if (!file.size || file.size > MAX_CONFIG_BYTES) {
    throw new Error("Выберите непустой файл .protalk размером до 64 КиБ.");
  }
  let raw;
  try {
    raw = JSON.parse(await file.text());
  } catch {
    throw new Error("Файл .protalk должен быть в формате JSON.");
  }
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) {
    throw new Error("Некорректная структура файла .protalk.");
  }
  const bot_id = String(raw.bot_id ?? raw.botId ?? "").trim();
  const bot_token = String(raw.bot_token ?? raw.botToken ?? "").trim();
  const ws_url = String(raw.ws_url ?? raw.realtime_ws_url ?? raw.wsUrl ?? "").trim();
  const bot_name = String(raw.bot_name ?? raw.botName ?? "").trim();

  if (!bot_id || /\s/.test(bot_id)) {
    throw new Error("В файле .protalk отсутствует корректный bot_id.");
  }
  if (!bot_token) {
    throw new Error("В файле .protalk отсутствует bot_token.");
  }
  if (ws_url && !/^wss?:\/\/\S+$/i.test(ws_url)) {
    throw new Error("Адрес WebSocket в файле .protalk должен начинаться с wss:// или ws://.");
  }
  return { bot_id, bot_token, ws_url, bot_name };
}
