mod installer;
mod protalk_config;

use std::path::PathBuf;

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut skip_panel_check = false;
    let mut deep_link: Option<String> = None;
    let mut config_path: Option<PathBuf> = None;

    let mut args = std::env::args().skip(1);
    while let Some(argument) = args.next() {
        match argument.as_str() {
            "--skip-panel-check" => skip_panel_check = true,
            "--uri" => {
                deep_link = Some(args.next().ok_or("Укажите URI после --uri")?);
            }
            "--config" => {
                config_path = Some(PathBuf::from(args.next().ok_or("Укажите путь к .protalk файлу после --config")?));
            }
            "-h" | "--help" => {
                println!("Использование: protalk-station-setup [--skip-panel-check] [--uri protalk-station://...] [--config bot.protalk]");
                println!("  --skip-panel-check  Пропустить HTTP-проверку панели с компьютера");
                println!("  --uri               Передать deep-link protalk-station://install?token=...");
                println!("  --config            Загрузить файл конфигурации бота (.protalk)");
                return Ok(());
            }
            value if value.starts_with("protalk-station://") => {
                deep_link = Some(value.to_string());
            }
            value if value.ends_with(".protalk") => {
                config_path = Some(PathBuf::from(value));
            }
            _ => return Err(format!("Неизвестный аргумент {argument:?}. См. --help.").into()),
        }
    }

    let mut protalk_payload: Option<protalk_config::ProTalkInstallPayload> = None;
    if let Some(uri) = deep_link {
        let (token, api_base) = protalk_config::parse_deep_link(&uri)?;
        let api = api_base.unwrap_or_else(|| "https://station.pro-talk.ru".to_string());
        match protalk_config::claim_install_token(&api, &token).await {
            Ok(payload) => {
                println!(
                    "ProTalk Station: загружена конфигурация бота «{}» (bot_id={})",
                    payload.bot_name, payload.bot_id
                );
                protalk_payload = Some(payload);
            }
            Err(err) => {
                eprintln!("Предупреждение: не удалось загрузить токен установки: {err}");
            }
        }
    } else if let Some(path) = config_path {
        let payload = protalk_config::load_config_file(&path)?;
        println!(
            "ProTalk Station: загружен файл конфигурации бота «{}» (bot_id={})",
            payload.bot_name, payload.bot_id
        );
        protalk_payload = Some(payload);
    }

    installer::run(skip_panel_check, protalk_payload).await
}
