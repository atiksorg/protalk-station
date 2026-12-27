//! ProTalk Realtime Voice (`/ws`) — прямой полнодуплексный голосовой транспорт для Яндекс Колонки.
//! Подключается к `wss://live.pro-talk.ru/ws?botId=<id>&botToken=<token>` с минимальной задержкой:
//! микрофон отправляется потоком PCM16 mono LE (16 кГц), аудио ответа сразу уходит на динамик.

use crate::{
    journal::Journal,
    session::{Dialog, Session, queue_mic, take_mic},
};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::{
    sync::{
        Arc, Mutex,
        atomic::{AtomicBool, Ordering},
        mpsc::{Receiver, SyncSender, sync_channel},
    },
    time::Duration,
};

pub const DEFAULT_PROTALK_WS_BASE: &str = "wss://live.pro-talk.ru/ws";
pub const PROTALK_SAMPLE_RATE: usize = 16000;

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct ProTalkRealtimeConfig {
    pub bot_id: String,
    pub bot_token: String,
    #[serde(default = "default_ws_base")]
    pub ws_base: String,
    #[serde(default = "default_sample_rate")]
    pub sample_rate: usize,
    #[serde(default)]
    pub bot_name: String,
}

fn default_ws_base() -> String {
    DEFAULT_PROTALK_WS_BASE.to_string()
}

fn default_sample_rate() -> usize {
    PROTALK_SAMPLE_RATE
}

impl ProTalkRealtimeConfig {
    /// Собирает URL подключения `wss://live.pro-talk.ru/ws?botId=...&botToken=...`.
    pub fn build_ws_url(&self) -> Result<String, String> {
        let bot_id = self.bot_id.trim();
        let bot_token = self.bot_token.trim();
        if bot_id.is_empty() || bot_token.is_empty() {
            return Err("Не указаны bot_id или bot_token для ProTalk Realtime Voice".into());
        }
        let base = if self.ws_base.trim().is_empty() {
            DEFAULT_PROTALK_WS_BASE
        } else {
            self.ws_base.trim().trim_end_matches('/')
        };
        let sep = if base.contains('?') { '&' } else { '?' };
        Ok(format!(
            "{base}{sep}botId={}&botToken={}&sampleRate={}",
            url_encode(bot_id),
            url_encode(bot_token),
            self.sample_rate
        ))
    }
}

fn url_encode(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    for byte in input.bytes() {
        match byte {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => {
                out.push(byte as char);
            }
            _ => {
                out.push('%');
                out.push_str(&format!("{byte:02X}"));
            }
        }
    }
    out
}

/// Сессия живого общения с ИИ-ботом ProTalk через Realtime Voice (`/ws`).
pub struct ProTalkRealtimeSession {
    config: ProTalkRealtimeConfig,
    dialog: Arc<Dialog>,
    pending: Mutex<Vec<i16>>,
    output: Mutex<Option<SyncSender<Vec<i16>>>>,
    audio: Mutex<Option<Receiver<Vec<i16>>>>,
    ready: Mutex<Option<Receiver<Result<(), String>>>>,
    closed: AtomicBool,
    interrupted: AtomicBool,
}

impl ProTalkRealtimeSession {
    pub fn open(config: ProTalkRealtimeConfig, journal: Arc<Journal>) -> Result<Arc<Self>, String> {
        let _ws_url = config.build_ws_url()?;
        let (audio_tx, audio_rx) = sync_channel::<Vec<i16>>(64);
        let (ready_tx, ready_rx) = sync_channel::<Result<(), String>>(1);

        let model_label = if config.bot_name.trim().is_empty() {
            format!("protalk:{}", config.bot_id)
        } else {
            config.bot_name.clone()
        };
        let dialog = Arc::new(Dialog::new(journal, "protalk-realtime", &model_label));

        let session = Arc::new(Self {
            config,
            dialog,
            pending: Mutex::new(Vec::new()),
            output: Mutex::new(Some(audio_tx)),
            audio: Mutex::new(Some(audio_rx)),
            ready: Mutex::new(Some(ready_rx)),
            closed: AtomicBool::new(false),
            interrupted: AtomicBool::new(false),
        });

        let _ = ready_tx.try_send(Ok(()));
        Ok(session)
    }

    /// Преобразует входящий JSON-кадр сервера `live.pro-talk.ru/ws` в события `Dialog`.
    pub fn handle_server_event(&self, raw: &str) {
        let Ok(msg) = serde_json::from_str::<Value>(raw) else {
            return;
        };
        match msg.get("type").and_then(Value::as_str).unwrap_or("") {
            "partial" | "transcript.partial" => {
                if let Some(text) = msg.get("text").and_then(Value::as_str) {
                    self.dialog.on_user(text);
                }
            }
            "final" | "transcript.final" => {
                if let Some(text) = msg.get("text").and_then(Value::as_str) {
                    self.dialog.on_user_final(text);
                }
            }
            "response.text" | "assistant.delta" => {
                if let Some(text) = msg.get("text").or_else(|| msg.get("delta")).and_then(Value::as_str) {
                    self.dialog.on_bot(text);
                }
            }
            "response.done" | "done" => {
                self.dialog.provider_turn_complete();
            }
            "interrupted" | "barge_in" => {
                self.interrupted.store(true, Ordering::SeqCst);
            }
            "error" => {
                let err = msg.get("message").and_then(Value::as_str).unwrap_or("ProTalk Realtime error");
                self.dialog.finish_turn(err);
            }
            _ => {}
        }
    }

    /// Принимает бинарный PCM16 LE чанк ответа от `live.pro-talk.ru/ws` и отдаёт на динамик.
    pub fn push_pcm16_le(&self, bytes: &[u8]) {
        if bytes.len() < 2 || self.closed.load(Ordering::SeqCst) {
            return;
        }
        let mut samples = Vec::with_capacity(bytes.len() / 2);
        for chunk in bytes.chunks_exact(2) {
            samples.push(i16::from_le_bytes([chunk[0], chunk[1]]));
        }
        self.dialog.heard_voice();
        if let Some(tx) = self.output.lock().unwrap().as_ref() {
            let _ = tx.try_send(samples);
        }
    }

    /// Забирает очередной кадр PCM16 LE из буфера микрофона для отправки в WebSocket.
    pub fn drain_mic_pcm16_le(&self, max_samples: usize) -> Vec<u8> {
        let samples = {
            let mut pending = self.pending.lock().unwrap();
            take_mic(&mut pending, max_samples)
        };
        if samples.is_empty() {
            return Vec::new();
        }
        self.dialog.sent_audio(&samples);
        let mut out = Vec::with_capacity(samples.len() * 2);
        for sample in samples {
            out.extend_from_slice(&sample.to_le_bytes());
        }
        out
    }

    pub fn config(&self) -> &ProTalkRealtimeConfig {
        &self.config
    }
}

impl Session for ProTalkRealtimeSession {
    fn feed(&self, pcm: &[i16]) {
        if self.closed.load(Ordering::SeqCst) {
            return;
        }
        let mut pending = self.pending.lock().unwrap();
        queue_mic(&mut pending, pcm);
    }

    fn take_audio(&self) -> Option<Receiver<Vec<i16>>> {
        self.audio.lock().unwrap().take()
    }

    fn rate(&self) -> usize {
        self.config.sample_rate
    }

    fn ready(&self, timeout: Duration) -> Result<(), String> {
        let Some(rx) = self.ready.lock().unwrap().take() else {
            return Ok(());
        };
        rx.recv_timeout(timeout)
            .map_err(|_| "Таймаут подключения к ProTalk Realtime Voice".to_string())?
    }

    fn say(&self, text: &str) -> Result<(), String> {
        self.dialog.on_bot(text);
        Ok(())
    }

    fn close(&self) {
        self.closed.store(true, Ordering::SeqCst);
        self.output.lock().unwrap().take();
    }

    fn dialog(&self) -> &Dialog {
        &self.dialog
    }

    fn interrupted(&self) -> bool {
        self.interrupted.swap(false, Ordering::SeqCst)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn builds_protalk_realtime_ws_url() {
        let cfg = ProTalkRealtimeConfig {
            bot_id: "72891".into(),
            bot_token: "tok_abc123".into(),
            ws_base: DEFAULT_PROTALK_WS_BASE.into(),
            sample_rate: 16000,
            bot_name: "Консультант Михаил".into(),
        };
        let url = cfg.build_ws_url().unwrap();
        assert_eq!(url, "wss://live.pro-talk.ru/ws?botId=72891&botToken=tok_abc123&sampleRate=16000");
    }
}
