//! Поддержка глубоких ссылок `protalk-station://install?token=...` и файлов конфигурации `.protalk`
//! в настольном установщике ProTalk Station для Яндекс Колонки.

use serde::{Deserialize, Deserializer, Serialize};
use std::{fs, path::Path};

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct ProTalkInstallPayload {
    #[serde(default = "default_version")]
    pub version: u32,
    #[serde(default)]
    pub device_type: String,
    #[serde(alias = "botId", deserialize_with = "deserialize_string_or_number")]
    pub bot_id: String,
    #[serde(alias = "botToken")]
    pub bot_token: String,
    #[serde(default, alias = "botName")]
    pub bot_name: String,
    #[serde(default)]
    pub ai_model: String,
    #[serde(default)]
    pub greeting: String,
    #[serde(default = "default_ws_url", alias = "ws_url", alias = "wsUrl")]
    pub realtime_ws_url: String,
    #[serde(default = "default_wake_word")]
    pub wake_word: String,
    #[serde(default = "default_locale")]
    pub locale: String,
    #[serde(default)]
    pub install_token: String,
    #[serde(default)]
    pub api_base: String,
}

fn default_version() -> u32 {
    1
}

fn deserialize_string_or_number<'de, D>(deserializer: D) -> Result<String, D::Error>
where
    D: Deserializer<'de>,
{
    let value = serde_json::Value::deserialize(deserializer)?;
    match value {
        serde_json::Value::String(s) => Ok(s),
        serde_json::Value::Number(n) => Ok(n.to_string()),
        _ => Err(serde::de::Error::custom("bot_id должен быть строкой или числом")),
    }
}

fn default_ws_url() -> String {
    "wss://live.pro-talk.ru/ws".to_string()
}

fn default_wake_word() -> String {
    "protalk".to_string()
}

fn default_locale() -> String {
    "ru".to_string()
}

/// Извлекает одноразовый токен и опциональный `api` из URI `protalk-station://install?token=...`.
pub fn parse_deep_link(uri: &str) -> Result<(String, Option<String>), String> {
    let trimmed = uri.trim();
    if !trimmed.starts_with("protalk-station://") {
        return Err("Ожидалась ссылка формата protalk-station://install?token=...".into());
    }
    let query = trimmed
        .split_once('?')
        .map(|(_, q)| q)
        .ok_or_else(|| "В ссылке protalk-station:// отсутствуют параметры установки".to_string())?;

    let mut token = None;
    let mut api = None;
    for pair in query.split('&') {
        let Some((k, v)) = pair.split_once('=') else { continue };
        let decoded = percent_decode(v);
        match k {
            "token" if !decoded.is_empty() => token = Some(decoded),
            "api" if decoded.starts_with("https://") || decoded.starts_with("http://") => {
                api = Some(decoded.trim_end_matches('/').to_string());
            }
            _ => {}
        }
    }

    let token = token.ok_or_else(|| "В ссылке protalk-station:// не найден параметр token".to_string())?;
    Ok((token, api))
}

/// Загружает и валидирует локальный файл конфигурации `<bot>.protalk`.
pub fn load_config_file(path: &Path) -> Result<ProTalkInstallPayload, String> {
    let raw = fs::read_to_string(path)
        .map_err(|err| format!("Не удалось прочитать файл конфигурации {}: {err}", path.display()))?;
    let payload: ProTalkInstallPayload = serde_json::from_str(&raw)
        .map_err(|err| format!("Некорректный формат файла .protalk: {err}"))?;
    if payload.bot_id.trim().is_empty() || payload.bot_token.trim().is_empty() {
        return Err("В файле .protalk отсутствуют обязательные поля bot_id или bot_token".into());
    }
    Ok(payload)
}

/// Обменивает одноразовый токен установки на полный пакет параметров бота с сервера `/back`.
pub async fn claim_install_token(api_base: &str, token: &str) -> Result<ProTalkInstallPayload, String> {
    let url = format!("{}/api/install/claim", api_base.trim_end_matches('/'));
    let client = reqwest::Client::new();
    let response = client
        .post(&url)
        .json(&serde_json::json!({ "token": token }))
        .send()
        .await
        .map_err(|err| format!("Ошибка подключения к серверу ProTalk Station: {err}"))?;

    if !response.status().is_success() {
        let status = response.status();
        let body = response.text().await.unwrap_or_default();
        return Err(format!("Сервер отклонил токен установки ({status}): {body}"));
    }

    let body: serde_json::Value = response
        .json()
        .await
        .map_err(|err| format!("Не удалось разобрать ответ сервера: {err}"))?;
    let config_value = body.get("config").cloned().unwrap_or(body);
    serde_json::from_value(config_value)
        .map_err(|err| format!("Некорректная структура конфигурации от сервера: {err}"))
}

fn percent_decode(input: &str) -> String {
    let bytes = input.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            if let Ok(hex_str) = std::str::from_utf8(&bytes[i + 1..i + 3]) {
                if let Ok(val) = u8::from_str_radix(hex_str, 16) {
                    out.push(val);
                    i += 3;
                    continue;
                }
            }
        }
        if bytes[i] == b'+' {
            out.push(b' ');
        } else {
            out.push(bytes[i]);
        }
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}
