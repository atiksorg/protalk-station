//! ProTalk Realtime Voice (`/ws`) — прямой полнодуплексный голосовой транспорт для Яндекс Колонки.
//! Подключается к `wss://live.pro-talk.ru/ws?botId=<id>&botToken=<token>&waitTools=1`:
//! ждёт `tools_required`, регистрирует реальные клиентские инструменты Jarvis (музыка, умный дом,
//! таймеры, плагины), после `status: connected` отправляет поток PCM16 mono LE (16 кГц),
//! принимает аудио ответа (`audio` base64 + `sampleRate` или бинарный PCM16 LE) и выполняет
//! `tool_call` с возвратом `tool_result` в том же соединении.

use crate::{
    journal::Journal,
    music::MusicTurnTracker,
    session::{Dialog, Session, queue_mic, take_mic},
    tools::Tools,
    voice_error::{Stage, VoiceFailure, classify},
    vpn::{Proxy, Route},
};
use base64::{Engine as _, engine::general_purpose::STANDARD as B64};
use futures_util::{SinkExt, StreamExt};
use jarvis_cloud::Message;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::{
    collections::HashSet,
    sync::{
        Arc, Mutex,
        atomic::{AtomicBool, AtomicUsize, Ordering},
        mpsc::{Receiver, SyncSender, TrySendError, sync_channel},
    },
    time::Duration,
};
use tokio::task::JoinSet;

pub const DEFAULT_PROTALK_WS_BASE: &str = "wss://live.pro-talk.ru/ws";
pub const PROTALK_INPUT_RATE: usize = 16_000;
pub const PROTALK_OUT_RATE: usize = 24_000;
pub const READY_TIMEOUT: Duration = Duration::from_secs(20);

const TOOL_TIMEOUT_DEFAULT: Duration = Duration::from_secs(14);
const TOOL_TIMEOUT_MUSIC: Duration = Duration::from_secs(30);
const RESERVED_TOOL_NAMES: &[&str] = &["send_signal", "request_camera_snapshot"];

/// Страж отмены загрузки музыки, если разговор оборвался до завершения `play_music`.
struct MusicLoadGuard {
    tools: Option<Arc<Tools>>,
    pending: Arc<AtomicUsize>,
}

impl Drop for MusicLoadGuard {
    fn drop(&mut self) {
        if self.pending.load(Ordering::SeqCst) == 0 {
            return;
        }
        let Some(tools) = self.tools.clone() else {
            return;
        };
        log::warn!("protalk: разговор закончился, пока грузилась музыка — отменяю запуск");
        if let Ok(rt) = tokio::runtime::Handle::try_current() {
            rt.spawn(async move { tools.cancel_loading_music().await });
        }
    }
}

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
    #[serde(default)]
    pub provider: String,
    #[serde(default)]
    pub voice: String,
    #[serde(default = "default_wait_tools")]
    pub wait_tools: bool,
}

fn default_ws_base() -> String {
    DEFAULT_PROTALK_WS_BASE.to_string()
}

fn default_sample_rate() -> usize {
    PROTALK_INPUT_RATE
}

fn default_wait_tools() -> bool {
    true
}

impl ProTalkRealtimeConfig {
    /// Собирает URL `wss://live.pro-talk.ru/ws?botId=...&botToken=...&waitTools=1`
    /// и при необходимости добавляет `&provider=...` и `&voice=...`.
    /// Никогда не включает Direct Mode (`email` + `role`/`prompt`), чтобы функции бота
    /// и настройки карточки бота загрузились штатно.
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
        if !(base.starts_with("wss://") || base.starts_with("ws://")) {
            return Err("Адрес ProTalk WebSocket должен начинаться с wss:// или ws://".into());
        }
        let sep = if base.contains('?') { '&' } else { '?' };
        let mut url = format!(
            "{base}{sep}botId={}&botToken={}",
            url_encode(bot_id),
            url_encode(bot_token)
        );
        if self.wait_tools {
            url.push_str("&waitTools=1");
        }
        let provider = self.provider.trim();
        if !provider.is_empty() {
            url.push_str("&provider=");
            url.push_str(&url_encode(provider));
        }
        let voice = self.voice.trim();
        if !voice.is_empty() {
            url.push_str("&voice=");
            url.push_str(&url_encode(voice));
        }
        Ok(url)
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

/// Проверка имени инструмента по спецификации ProTalk Realtime:
/// 1–64 латинских буквы, цифры, `_` или `-`; запрещённые системные имена пропускаются.
pub fn is_valid_tool_name(name: &str) -> bool {
    if name.is_empty() || name.len() > 64 {
        return false;
    }
    if RESERVED_TOOL_NAMES.contains(&name) {
        return false;
    }
    name.bytes()
        .all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')
}

/// Преобразует определения `Tools::definitions()` в клиентский список для `{"type":"tools","tools":[...]}`:
/// оставляет только `{name, description, parameters}`, фильтрует имена и убирает дубликаты.
pub fn build_client_tools(defs: &[Value]) -> (Vec<Value>, HashSet<String>) {
    let mut out = Vec::with_capacity(defs.len());
    let mut seen = HashSet::with_capacity(defs.len());
    for def in defs {
        let name = def
            .get("name")
            .or_else(|| def.pointer("/function/name"))
            .and_then(Value::as_str)
            .unwrap_or("")
            .trim();
        if !is_valid_tool_name(name) || !seen.insert(name.to_string()) {
            continue;
        }
        let description = def
            .get("description")
            .or_else(|| def.pointer("/function/description"))
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_string();
        let parameters = def
            .get("parameters")
            .or_else(|| def.pointer("/function/parameters"))
            .filter(|v| v.is_object())
            .cloned()
            .unwrap_or_else(|| json!({"type": "object", "properties": {}}));
        out.push(json!({
            "name": name,
            "description": description,
            "parameters": parameters,
        }));
    }
    (out, seen)
}

/// Линейный ресемплер PCM16 mono с произвольной частоты `from_rate` на `to_rate`.
pub fn resample_pcm(samples: &[i16], from_rate: usize, to_rate: usize) -> Vec<i16> {
    if samples.is_empty() || from_rate == 0 || to_rate == 0 || from_rate == to_rate {
        return samples.to_vec();
    }
    let out_len = ((samples.len() as u64 * to_rate as u64) / from_rate as u64).max(1) as usize;
    let ratio = from_rate as f64 / to_rate as f64;
    let last = samples.len() - 1;
    let mut out = Vec::with_capacity(out_len);
    for i in 0..out_len {
        let pos = i as f64 * ratio;
        let idx = (pos as usize).min(last);
        let next = (idx + 1).min(last);
        let frac = pos - idx as f64;
        let v = samples[idx] as f64 + (samples[next] as f64 - samples[idx] as f64) * frac;
        out.push(v.round().clamp(i16::MIN as f64, i16::MAX as f64) as i16);
    }
    out
}

fn decode_pcm16_le(bytes: &[u8]) -> Vec<i16> {
    let mut samples = Vec::with_capacity(bytes.len() / 2);
    for chunk in bytes.chunks_exact(2) {
        samples.push(i16::from_le_bytes([chunk[0], chunk[1]]));
    }
    samples
}

fn outcome_looks_like_error(outcome: &str) -> bool {
    let t = outcome.trim();
    if t.is_empty() {
        return false;
    }
    let lower = t.to_lowercase();
    lower.starts_with("ошибка")
        || lower.starts_with("не удалось")
        || lower.starts_with("не могу")
        || lower.starts_with("не найден")
        || lower.starts_with("не подключен")
        || lower.starts_with("неизвестный инструмент")
        || lower.starts_with("команда не")
        || lower.starts_with("устройство не")
        || lower.starts_with("таймаут")
        || lower.starts_with("плагин ") && lower.contains("не ")
}

/// Формирует JSON-объект поля `result` для сообщения `{"type":"tool_result","call_id":...,"result":...}`.
pub fn format_tool_result_payload(name: &str, outcome: &str, ok: bool) -> Value {
    let trimmed = outcome.trim();
    if !ok {
        return json!({
            "ok": false,
            "error": if trimmed.is_empty() { "tool_failed" } else { trimmed }
        });
    }
    if name == "play_music" {
        return json!({
            "ok": true,
            "playing": true,
            "message": trimmed
        });
    }
    json!({
        "ok": true,
        "message": trimmed
    })
}

struct ToolOutcome {
    call_id: String,
    name: String,
    args_json: String,
    outcome: String,
    ok: bool,
}

/// Сессия живого общения с ИИ-ботом ProTalk через Realtime Voice (`/ws`).
pub struct ProTalkRealtimeSession {
    config: ProTalkRealtimeConfig,
    dialog: Arc<Dialog>,
    pending: Mutex<Vec<i16>>,
    output: Mutex<Option<SyncSender<Vec<i16>>>>,
    audio: Mutex<Option<Receiver<Vec<i16>>>>,
    ready: Mutex<Option<Receiver<Result<(), String>>>>,
    commands: tokio::sync::mpsc::Sender<String>,
    closed: AtomicBool,
    close: tokio::sync::Notify,
    interrupted: AtomicBool,
    last_failure: Mutex<Option<VoiceFailure>>,
}

impl ProTalkRealtimeSession {
    pub fn open(
        rt: &tokio::runtime::Handle,
        tools: Option<Arc<Tools>>,
        journal: Arc<Journal>,
        config: ProTalkRealtimeConfig,
        proxy: Option<Arc<Proxy>>,
    ) -> Arc<Self> {
        let (audio_tx, audio_rx) = sync_channel::<Vec<i16>>(128);
        let (ready_tx, ready_rx) = sync_channel::<Result<(), String>>(1);
        let (commands, command_rx) = tokio::sync::mpsc::channel(16);

        let model_label = if config.bot_name.trim().is_empty() {
            format!("protalk:{}", config.bot_id.trim())
        } else {
            config.bot_name.trim().to_string()
        };
        let dialog = Arc::new(Dialog::new(journal, "protalk", &model_label));

        let session = Arc::new(Self {
            config,
            dialog,
            pending: Mutex::new(Vec::new()),
            output: Mutex::new(Some(audio_tx)),
            audio: Mutex::new(Some(audio_rx)),
            ready: Mutex::new(Some(ready_rx)),
            commands,
            closed: AtomicBool::new(false),
            close: tokio::sync::Notify::new(),
            interrupted: AtomicBool::new(false),
            last_failure: Mutex::new(None),
        });

        let run = session.clone();
        rt.spawn(async move {
            let ws_url = match run.config.build_ws_url() {
                Ok(url) => url,
                Err(err) => {
                    run.set_failure(classify("protalk", Stage::Config, &err, None, false));
                    let _ = ready_tx.try_send(Err(err));
                    run.output.lock().unwrap().take();
                    run.closed.store(true, Ordering::SeqCst);
                    return;
                }
            };
            let result = tokio::select! {
                res = run.run(ws_url, tools, proxy, ready_tx.clone(), command_rx) => res,
                _ = run.close.notified() => Ok(()),
            };
            if let Err(err) = result {
                let safe_err = redact_token(&err, &run.config.bot_token);
                if ready_tx.try_send(Err(safe_err.clone())).is_err() {
                    run.dialog.finish_turn(&safe_err);
                }
            }
            run.output.lock().unwrap().take();
            run.closed.store(true, Ordering::SeqCst);
        });

        session
    }

    fn set_failure(&self, failure: VoiceFailure) {
        *self.last_failure.lock().unwrap() = Some(failure);
    }

    async fn run(
        &self,
        ws_url: String,
        tools: Option<Arc<Tools>>,
        proxy: Option<Arc<Proxy>>,
        ready: SyncSender<Result<(), String>>,
        mut commands: tokio::sync::mpsc::Receiver<String>,
    ) -> Result<(), String> {
        let vpn_blocked = || {
            proxy
                .as_ref()
                .is_some_and(|p| matches!(p.route("protalk"), Route::Blocked(_)))
        };
        let network = proxy
            .as_ref()
            .map(|p| p.network_reply("protalk"))
            .unwrap_or_else(|| json!({}));

        let prepare_tools = async {
            if !self.config.wait_tools {
                return (Vec::new(), HashSet::new());
            }
            match &tools {
                Some(t) => {
                    let defs = t.definitions().await;
                    build_client_tools(&defs)
                }
                None => (Vec::new(), HashSet::new()),
            }
        };

        let ((client_tools, declared_tools), socket_res) = tokio::join!(
            prepare_tools,
            jarvis_cloud::connect_websocket(&ws_url, &network, &self.config.bot_token)
        );

        let mut socket = match socket_res {
            Ok(s) => s,
            Err(err) => {
                let safe = redact_token(&err, &self.config.bot_token);
                self.set_failure(classify("protalk", Stage::Connect, &safe, None, vpn_blocked()));
                return Err(safe);
            }
        };

        log::info!(
            "protalk: WebSocket открыт (bot_id={}, provider={}, voice={}, wait_tools={}, инструментов={})",
            self.config.bot_id.trim(),
            if self.config.provider.trim().is_empty() { "default" } else { self.config.provider.trim() },
            if self.config.voice.trim().is_empty() { "default" } else { self.config.voice.trim() },
            self.config.wait_tools,
            client_tools.len()
        );

        // Поток PCM16 mono LE 16000 Гц отправляем каждые 40 мс (640 семплов), догоняя буфер до 2560 семплов.
        const TICK_MS: u64 = 40;
        const SAMPLES_PER_TICK: usize = PROTALK_INPUT_RATE * TICK_MS as usize / 1000;
        const MAX_SAMPLES_PER_TICK: usize = SAMPLES_PER_TICK * 4;

        let mut interval = tokio::time::interval(Duration::from_millis(TICK_MS));
        interval.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);

        let mut connected = false;
        let mut tools_sent = false;
        let mut tasks: JoinSet<ToolOutcome> = JoinSet::new();
        let mut seen_call_ids: HashSet<String> = HashSet::new();
        let mut timed_out_calls: HashSet<String> = HashSet::new();
        let mut music_turn = MusicTurnTracker::default();
        let mut music_turn_id = 0i64;
        let music_loading = Arc::new(AtomicUsize::new(0));
        let _music_guard = MusicLoadGuard {
            tools: tools.clone(),
            pending: music_loading.clone(),
        };

        loop {
            tokio::select! {
                biased;

                res = tasks.join_next(), if !tasks.is_empty() => {
                    self.dialog.working(-1);
                    let outcome = match res.ok_or("Вызов инструмента завершился")? {
                        Ok(item) => item,
                        Err(e) if e.is_cancelled() => continue,
                        Err(e) => return Err(e.to_string()),
                    };
                    if timed_out_calls.remove(&outcome.call_id) {
                        log::info!(
                            "protalk: поздний результат инструмента {} (call_id={}) пропущен после tool_timeout",
                            outcome.name,
                            outcome.call_id
                        );
                        continue;
                    }
                    let turn_id = self.dialog.utterance().0;
                    if turn_id != music_turn_id {
                        music_turn = MusicTurnTracker::default();
                        music_turn_id = turn_id;
                    }
                    music_turn.observe_tool(&outcome.name, &outcome.args_json, &outcome.outcome);
                    if self.dialog.stop_requested() {
                        return Ok(());
                    }
                    if tasks.is_empty()
                        && music_turn.should_close(&outcome.outcome)
                        && !crate::music::wants_keep_talking(&self.dialog.utterance().1)
                    {
                        self.dialog.on_bot_note(&outcome.outcome);
                        self.dialog.request_close_after_reply();
                    } else if tasks.is_empty()
                        && self.dialog.user_turns() == 1
                        && matches!(
                            outcome.name.as_str(),
                            "set_lamp" | "set_speaker_volume" | "bluetooth" | "schedule" | "delayed_action" | "smart_home" | "alice_command"
                        )
                        && !outcome.outcome.starts_with("Команду обрабатывает")
                        && !outcome.outcome.ends_with('?')
                        && !crate::music::wants_keep_talking(&self.dialog.utterance().1)
                    {
                        self.dialog.request_close_after_reply();
                    }

                    let payload = json!({
                        "type": "tool_result",
                        "call_id": outcome.call_id,
                        "result": format_tool_result_payload(&outcome.name, &outcome.outcome, outcome.ok),
                    });
                    if let Err(err) = socket.send(Message::Text(payload.to_string().into())).await {
                        let safe = redact_token(&err.to_string(), &self.config.bot_token);
                        self.set_failure(classify("protalk", Stage::Stream, &safe, None, vpn_blocked()));
                        return Err(safe);
                    }
                }

                Some(text) = commands.recv(), if connected => {
                    let payload = json!({"type": "text", "text": text});
                    if let Err(err) = socket.send(Message::Text(payload.to_string().into())).await {
                        let safe = redact_token(&err.to_string(), &self.config.bot_token);
                        self.set_failure(classify("protalk", Stage::Stream, &safe, None, vpn_blocked()));
                        return Err(safe);
                    }
                }

                _ = interval.tick(), if connected => {
                    let bytes = self.drain_mic_pcm16_le(MAX_SAMPLES_PER_TICK);
                    if !bytes.is_empty()
                        && let Err(err) = socket.send(Message::Binary(bytes.into())).await
                    {
                        let safe = redact_token(&err.to_string(), &self.config.bot_token);
                        self.set_failure(classify("protalk", Stage::Stream, &safe, None, vpn_blocked()));
                        return Err(safe);
                    }
                }

                incoming = socket.next() => {
                    let Some(frame) = incoming else {
                        if !connected {
                            let msg = "ProTalk закрыл соединение до готовности сессии".to_string();
                            self.set_failure(classify("protalk", Stage::Connect, &msg, None, vpn_blocked()));
                            return Err(msg);
                        }
                        log::warn!("protalk: сервер закрыл WebSocket (EOF)");
                        return Ok(());
                    };
                    let msg = match frame {
                        Ok(m) => m,
                        Err(err) => {
                            let safe = redact_token(&err.to_string(), &self.config.bot_token);
                            let st = if connected { Stage::Stream } else { Stage::Connect };
                            self.set_failure(classify("protalk", st, &safe, None, vpn_blocked()));
                            return Err(safe);
                        }
                    };
                    match msg {
                        Message::Ping(payload) => {
                            let _ = socket.send(Message::Pong(payload)).await;
                        }
                        Message::Pong(_) => {}
                        Message::Close(frame) => {
                            let (code, reason) = frame
                                .map(|f| (u16::from(f.code), redact_token(&f.reason, &self.config.bot_token)))
                                .unwrap_or((1000, String::new()));
                            let abnormal = code != 1000 || !reason.is_empty();
                            log::info!("protalk: сервер прислал Close (code={code}, reason={reason})");
                            if !connected || abnormal {
                                let err = if reason.is_empty() {
                                    format!("ProTalk закрыл голосовое соединение (код {code})")
                                } else {
                                    format!("protalk: {reason}")
                                };
                                let st = if connected { Stage::Stream } else { Stage::Connect };
                                self.set_failure(classify("protalk", st, &err, Some(code), vpn_blocked()));
                                return Err(err);
                            }
                            return Ok(());
                        }
                        Message::Binary(bytes) => {
                            self.push_pcm16_le_with_rate(bytes.as_ref(), self.config.sample_rate).await?;
                        }
                        Message::Text(text) => {
                            let Ok(ev) = serde_json::from_str::<Value>(text.as_str()) else {
                                continue;
                            };
                            let kind = ev.get("type").and_then(Value::as_str).unwrap_or("");
                            match kind {
                                "tools_required" => {
                                    if !tools_sent {
                                        tools_sent = true;
                                        let payload = json!({
                                            "type": "tools",
                                            "tools": client_tools,
                                        });
                                        if let Err(err) = socket.send(Message::Text(payload.to_string().into())).await {
                                            let safe = redact_token(&err.to_string(), &self.config.bot_token);
                                            self.set_failure(classify("protalk", Stage::Connect, &safe, None, vpn_blocked()));
                                            return Err(safe);
                                        }
                                        log::info!("protalk: отправлен список из {} клиентских инструментов", client_tools.len());
                                    }
                                }
                                "tools_registered" => {
                                    let count = ev
                                        .get("names")
                                        .and_then(Value::as_array)
                                        .map(Vec::len)
                                        .unwrap_or(0);
                                    log::info!("protalk: сервер принял {count} клиентских инструментов");
                                }
                                "status" => {
                                    let status = ev
                                        .get("status")
                                        .or_else(|| ev.get("state"))
                                        .and_then(Value::as_str)
                                        .unwrap_or("");
                                    if status == "connected" && !connected {
                                        connected = true;
                                        self.dialog.touch();
                                        let _ = ready.try_send(Ok(()));
                                        log::info!("protalk: голосовая сессия подключена (status=connected)");
                                    } else if matches!(status, "disconnected" | "closed") && connected {
                                        log::warn!("protalk: сервер завершил сессию (status={status})");
                                        return Ok(());
                                    }
                                }
                                "ready" => {
                                    if !connected {
                                        connected = true;
                                        self.dialog.touch();
                                        let _ = ready.try_send(Ok(()));
                                        log::info!("protalk: голосовая сессия готова (ready)");
                                    }
                                }
                                "audio" => {
                                    let b64 = ev
                                        .get("data")
                                        .or_else(|| ev.get("audio"))
                                        .and_then(Value::as_str)
                                        .unwrap_or("");
                                    let rate = ev
                                        .get("sampleRate")
                                        .or_else(|| ev.get("sample_rate"))
                                        .and_then(Value::as_u64)
                                        .map(|r| r as usize)
                                        .unwrap_or(PROTALK_OUT_RATE);
                                    if !b64.is_empty()
                                        && let Ok(bytes) = B64.decode(b64)
                                    {
                                        self.push_pcm16_le_with_rate(&bytes, rate).await?;
                                    }
                                }
                                "tool_call" => {
                                    let call_id = ev
                                        .get("call_id")
                                        .or_else(|| ev.get("id"))
                                        .and_then(Value::as_str)
                                        .unwrap_or("")
                                        .trim()
                                        .to_string();
                                    let name = ev
                                        .get("name")
                                        .and_then(Value::as_str)
                                        .unwrap_or("")
                                        .trim()
                                        .to_string();
                                    if call_id.is_empty() || name.is_empty() {
                                        continue;
                                    }
                                    if !seen_call_ids.insert(call_id.clone()) {
                                        log::warn!("protalk: повторный call_id={call_id} пропущен");
                                        continue;
                                    }
                                    if !declared_tools.contains(&name) {
                                        let payload = json!({
                                            "type": "tool_result",
                                            "call_id": call_id,
                                            "result": {
                                                "ok": false,
                                                "error": format!("tool_not_allowed:{name}")
                                            }
                                        });
                                        let _ = socket.send(Message::Text(payload.to_string().into())).await;
                                        continue;
                                    }
                                    let args_json = match ev.get("arguments") {
                                        Some(Value::String(s)) => {
                                            if s.trim().is_empty() { "{}".to_string() } else { s.clone() }
                                        }
                                        Some(v) if v.is_object() => v.to_string(),
                                        _ => "{}".to_string(),
                                    };
                                    let Some(tools_ref) = tools.clone() else {
                                        let payload = json!({
                                            "type": "tool_result",
                                            "call_id": call_id,
                                            "result": {
                                                "ok": false,
                                                "error": "tools_unavailable"
                                            }
                                        });
                                        let _ = socket.send(Message::Text(payload.to_string().into())).await;
                                        continue;
                                    };

                                    self.dialog.note_tool_call();
                                    self.dialog.working(1);
                                    let loading_counter = music_loading.clone();
                                    tasks.spawn(async move {
                                        let is_music = name == "play_music";
                                        if is_music {
                                            loading_counter.fetch_add(1, Ordering::SeqCst);
                                        }
                                        let timeout = if is_music {
                                            TOOL_TIMEOUT_MUSIC
                                        } else {
                                            TOOL_TIMEOUT_DEFAULT
                                        };
                                        let res = tokio::time::timeout(
                                            timeout,
                                            tools_ref.call(&name, &args_json),
                                        )
                                        .await;
                                        if is_music {
                                            loading_counter.fetch_sub(1, Ordering::SeqCst);
                                        }
                                        match res {
                                            Ok(outcome) => {
                                                let ok = !outcome_looks_like_error(&outcome);
                                                ToolOutcome {
                                                    call_id,
                                                    name,
                                                    args_json,
                                                    outcome,
                                                    ok,
                                                }
                                            }
                                            Err(_) => {
                                                if is_music {
                                                    tools_ref.cancel_loading_music().await;
                                                }
                                                ToolOutcome {
                                                    call_id,
                                                    name,
                                                    args_json,
                                                    outcome: "Таймаут выполнения инструмента на колонке".into(),
                                                    ok: false,
                                                }
                                            }
                                        }
                                    });
                                }
                                "tool_timeout" => {
                                    if let Some(call_id) = ev
                                        .get("call_id")
                                        .or_else(|| ev.get("id"))
                                        .and_then(Value::as_str)
                                    {
                                        log::warn!(
                                            "protalk: сервер сообщил tool_timeout для call_id={call_id}; действие не прерываем, поздний ответ не отправим"
                                        );
                                        timed_out_calls.insert(call_id.to_string());
                                    }
                                }
                                "error" => {
                                    let raw_err = ev
                                        .get("message")
                                        .or_else(|| ev.pointer("/error/message"))
                                        .and_then(Value::as_str)
                                        .unwrap_or("ProTalk Realtime error");
                                    let safe = redact_token(raw_err, &self.config.bot_token);
                                    let st = if connected { Stage::Stream } else { Stage::Connect };
                                    self.set_failure(classify("protalk", st, &safe, None, vpn_blocked()));
                                    return Err(safe);
                                }
                                _ => {
                                    self.handle_server_event_value(&ev);
                                }
                            }
                        }
                        Message::Frame(_) => {}
                    }
                }
            }
        }
    }

    fn handle_server_event_value(&self, msg: &Value) {
        match msg.get("type").and_then(Value::as_str).unwrap_or("") {
            "partial" | "transcript.partial" | "user_transcript_partial" => {
                if let Some(text) = msg.get("text").and_then(Value::as_str) {
                    self.dialog.on_user(text);
                }
            }
            "final" | "transcript.final" | "user_transcript" | "transcript" => {
                if let Some(text) = msg.get("text").and_then(Value::as_str) {
                    let role = msg.get("role").and_then(Value::as_str).unwrap_or("user");
                    if role == "assistant" || role == "bot" {
                        self.dialog.on_bot(text);
                    } else {
                        self.dialog.on_user_final(text);
                    }
                }
            }
            "response.text" | "assistant.delta" | "assistant_transcript" | "text" => {
                if let Some(text) = msg
                    .get("text")
                    .or_else(|| msg.get("delta"))
                    .and_then(Value::as_str)
                {
                    self.dialog.on_bot(text);
                }
            }
            "response.done" | "turn_complete" | "done" => {
                self.dialog.provider_turn_complete();
            }
            "interrupted" | "barge_in" => {
                self.interrupted.store(true, Ordering::SeqCst);
            }
            "error" => {
                let err = msg
                    .get("message")
                    .and_then(Value::as_str)
                    .unwrap_or("ProTalk Realtime error");
                self.dialog.finish_turn(&redact_token(err, &self.config.bot_token));
            }
            _ => {}
        }
    }

    /// Преобразует входящий JSON-кадр сервера `live.pro-talk.ru/ws` в события `Dialog`.
    pub fn handle_server_event(&self, raw: &str) {
        let Ok(msg) = serde_json::from_str::<Value>(raw) else {
            return;
        };
        self.handle_server_event_value(&msg);
    }

    async fn push_pcm16_le_with_rate(&self, bytes: &[u8], sample_rate: usize) -> Result<(), String> {
        if bytes.len() < 2 || self.closed.load(Ordering::SeqCst) {
            return Ok(());
        }
        let raw_samples = decode_pcm16_le(bytes);
        let mut samples = resample_pcm(&raw_samples, sample_rate, PROTALK_OUT_RATE);
        self.dialog.heard_voice();
        loop {
            let Some(tx) = self.output.lock().unwrap().clone() else {
                return Ok(());
            };
            match tx.try_send(samples) {
                Ok(()) => return Ok(()),
                Err(TrySendError::Disconnected(_)) => return Ok(()),
                Err(TrySendError::Full(returned)) => {
                    samples = returned;
                    if self.closed.load(Ordering::SeqCst) {
                        return Ok(());
                    }
                    tokio::time::sleep(Duration::from_millis(10)).await;
                }
            }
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

fn redact_token(input: &str, token: &str) -> String {
    let tok = token.trim();
    if tok.is_empty() {
        return input.to_string();
    }
    let encoded = url_encode(tok);
    input.replace(tok, "***").replace(&encoded, "***")
}

impl Session for ProTalkRealtimeSession {
    fn local_stop_and_volume_only(&self) -> bool {
        true
    }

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
        PROTALK_OUT_RATE
    }

    fn ready(&self, timeout: Duration) -> Result<(), String> {
        let Some(rx) = self.ready.lock().unwrap().take() else {
            return Ok(());
        };
        rx.recv_timeout(timeout)
            .map_err(|_| "Таймаут подключения к ProTalk Realtime Voice".to_string())?
    }

    fn say(&self, text: &str) -> Result<(), String> {
        self.commands
            .try_send(text.to_string())
            .map_err(|_| "Голосовой канал ProTalk уже закрыт".to_string())
    }

    fn close(&self) {
        self.closed.store(true, Ordering::SeqCst);
        self.close.notify_one();
        self.output.lock().unwrap().take();
    }

    fn dialog(&self) -> &Dialog {
        &self.dialog
    }

    fn speech_onset(&self) {
        if self.dialog.is_turn_complete() {
            self.interrupted.store(true, Ordering::SeqCst);
        }
    }

    fn interrupted(&self) -> bool {
        self.interrupted.swap(false, Ordering::SeqCst)
    }

    fn last_failure(&self) -> Option<VoiceFailure> {
        self.last_failure.lock().unwrap().clone()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn builds_protalk_realtime_ws_url() {
        let cfg = ProTalkRealtimeConfig {
            bot_id: "72891".into(),
            bot_token: "tok_abc/123+=".into(),
            ws_base: DEFAULT_PROTALK_WS_BASE.into(),
            sample_rate: 16000,
            bot_name: "Консультант Михаил".into(),
            provider: String::new(),
            voice: String::new(),
            wait_tools: true,
        };
        let url = cfg.build_ws_url().unwrap();
        assert_eq!(
            url,
            "wss://live.pro-talk.ru/ws?botId=72891&botToken=tok_abc%2F123%2B%3D&waitTools=1"
        );
        assert!(!url.contains("provider="));
        assert!(!url.contains("voice="));
        assert!(!url.contains("email="));
        assert!(!url.contains("prompt="));
    }

    #[test]
    fn builds_protalk_realtime_ws_url_with_provider_and_voice() {
        let cfg = ProTalkRealtimeConfig {
            bot_id: "23141".into(),
            bot_token: "tok_secret".into(),
            ws_base: DEFAULT_PROTALK_WS_BASE.into(),
            sample_rate: 16000,
            bot_name: "Джарвис".into(),
            provider: "beatapi".into(),
            voice: "Algieba".into(),
            wait_tools: true,
        };
        let url = cfg.build_ws_url().unwrap();
        assert_eq!(
            url,
            "wss://live.pro-talk.ru/ws?botId=23141&botToken=tok_secret&waitTools=1&provider=beatapi&voice=Algieba"
        );
    }

    #[test]
    fn filters_and_deduplicates_client_tools() {
        let defs = vec![
            json!({"type":"function","name":"play_music","description":"Музыка","parameters":{"type":"object","properties":{"query":{"type":"string"}},"required":["query"]}}),
            json!({"type":"function","name":"play_music","description":"Дубль","parameters":{"type":"object"}}),
            json!({"type":"function","name":"send_signal","description":"Запрещённый"}),
            json!({"type":"function","name":"request_camera_snapshot","description":"Запрещённый"}),
            json!({"type":"function","name":"bad name!","description":"Некорректное имя"}),
            json!({"type":"function","name":"home_assistant","description":"Умный дом","parameters":{"type":"object","properties":{"text":{"type":"string"}}}}),
        ];
        let (tools, names) = build_client_tools(&defs);
        assert_eq!(tools.len(), 2);
        assert!(names.contains("play_music"));
        assert!(names.contains("home_assistant"));
        assert!(!names.contains("send_signal"));
        assert!(!names.contains("request_camera_snapshot"));
        assert_eq!(tools[0].get("type"), None);
        assert_eq!(tools[0]["name"], "play_music");
    }

    #[test]
    fn resamples_16k_to_24k_and_preserves_24k() {
        let pcm16 = vec![0i16, 1000, 2000, 3000];
        let resampled = resample_pcm(&pcm16, 16_000, 24_000);
        assert_eq!(resampled.len(), 6);
        assert_eq!(resampled[0], 0);
        assert_eq!(resample_pcm(&pcm16, 24_000, 24_000), pcm16);
    }

    #[test]
    fn formats_tool_result_ok_and_error() {
        let music_ok = format_tool_result_payload("play_music", "Включил: Джаз", true);
        assert_eq!(music_ok["ok"], true);
        assert_eq!(music_ok["playing"], true);
        assert_eq!(music_ok["message"], "Включил: Джаз");

        let home_ok = format_tool_result_payload("home_assistant", "Свет включён", true);
        assert_eq!(home_ok["ok"], true);
        assert!(home_ok.get("playing").is_none());

        let err = format_tool_result_payload("set_lamp", "offline", false);
        assert_eq!(err["ok"], false);
        assert_eq!(err["error"], "offline");
    }

    #[test]
    fn redacts_raw_and_encoded_bot_token() {
        let err = "ws failed: wss://live.pro-talk.ru/ws?botId=7&botToken=sec%2Fret (sec/ret)";
        let safe = redact_token(err, "sec/ret");
        assert!(!safe.contains("sec/ret"));
        assert!(!safe.contains("sec%2Fret"));
        assert!(safe.contains("***"));
    }
}
