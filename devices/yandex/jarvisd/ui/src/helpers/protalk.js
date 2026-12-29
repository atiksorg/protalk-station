const MAX_CONFIG_BYTES = 64 * 1024;

export const PROTALK_PROVIDERS = [
  { id: "beatapi", label: "BeatAPI (Gemini Live)" },
  { id: "google", label: "Google (Gemini Live)" },
  { id: "openai", label: "OpenAI Realtime" },
  { id: "grok", label: "Grok Voice" },
  { id: "elevenlabs", label: "ElevenLabs" },
  { id: "yandex", label: "Yandex" },
  { id: "duplex", label: "Duplex" },
];

const GEMINI_VOICES = [
  "Aoede",
  "Charon",
  "Fenrir",
  "Lark",
  "Puck",
  "Kore",
  "Zephyr",
  "Algieba",
  "Arcas",
];

const GROK_VOICES = ["Ara", "Rex", "Sal", "Eve", "Una", "Leo"];

const OPENAI_VOICES = [
  "alloy",
  "ash",
  "ballad",
  "coral",
  "echo",
  "fable",
  "nova",
  "onyx",
  "sage",
  "shimmer",
];

export const PROTALK_VOICES_BY_PROVIDER = {
  beatapi: GEMINI_VOICES,
  google: GEMINI_VOICES,
  grok: GROK_VOICES,
  openai: OPENAI_VOICES,
};

export function isPresetProTalkProvider(value) {
  const id = String(value || "").trim().toLowerCase();
  return PROTALK_PROVIDERS.some((item) => item.id === id);
}

export function protalkProviderLabel(value) {
  const raw = String(value || "").trim();
  if (!raw) return "";
  const match = PROTALK_PROVIDERS.find((item) => item.id === raw.toLowerCase());
  return match ? match.label : raw;
}

export function protalkVoicesFor(provider) {
  const key = String(provider || "").trim().toLowerCase();
  return PROTALK_VOICES_BY_PROVIDER[key] || [];
}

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
  const provider = String(raw.provider ?? raw.protalk_provider ?? "").trim();
  const voice = String(raw.voice ?? raw.protalk_voice ?? "").trim();

  if (!bot_id || /\s/.test(bot_id)) {
    throw new Error("В файле .protalk отсутствует корректный bot_id.");
  }
  if (!bot_token) {
    throw new Error("В файле .protalk отсутствует bot_token.");
  }
  if (ws_url && !/^wss?:\/\/\S+$/i.test(ws_url)) {
    throw new Error("Адрес WebSocket в файле .protalk должен начинаться с wss:// или ws://.");
  }
  if (provider && !/^[A-Za-z0-9._-]{1,64}$/.test(provider)) {
    throw new Error("Некорректный провайдер в файле .protalk.");
  }
  return { bot_id, bot_token, ws_url, bot_name, provider, voice };
}
