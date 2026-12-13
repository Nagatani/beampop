//! Tauri commands invoked from the overlay frontend (`invoke(...)` in main.js).

use std::process::Command;

use serde::Serialize;
use tauri::{AppHandle, Emitter, Manager, WebviewWindow};
use tauri_plugin_updater::UpdaterExt;

use crate::app_log::{log_app, AppLogPayload, AppLogState};
use crate::menu::refresh_all_menus;
use crate::monitors::{self, MonitorInfo};
use crate::paths::resolve_log_dir;
use crate::server::{restart_managed_server, ServerState};

#[derive(Debug, Clone, Serialize)]
pub(crate) struct UpdateCheckResult {
    current_version: String,
    configured: bool,
    available: bool,
    version: Option<String>,
    body: Option<String>,
    pub_date: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
pub(crate) struct UpdateProgressPayload {
    downloaded: u64,
    total: Option<u64>,
}

#[tauri::command]
pub fn set_click_through(window: WebviewWindow, ignore: bool) -> Result<(), String> {
    window
        .set_ignore_cursor_events(ignore)
        .map_err(|err| err.to_string())?;

    if !ignore {
        let _ = window.set_focus();
    }

    Ok(())
}

#[tauri::command]
pub fn list_monitors(window: WebviewWindow) -> Result<Vec<MonitorInfo>, String> {
    monitors::list_monitors(&window)
}

#[tauri::command]
pub fn set_monitor(
    app: AppHandle,
    window: WebviewWindow,
    target_id: String,
) -> Result<MonitorInfo, String> {
    let moved = monitors::set_monitor(&window, &target_id)?;
    refresh_all_menus(&app);
    Ok(moved)
}

#[tauri::command]
pub fn get_app_version() -> String {
    env!("CARGO_PKG_VERSION").to_string()
}

pub fn updater_pubkey_configured(app: &AppHandle) -> bool {
    app.config()
        .plugins
        .0
        .get("updater")
        .and_then(|v| v.get("pubkey"))
        .and_then(|v| v.as_str())
        .map(|s| !s.trim().is_empty())
        .unwrap_or(false)
}

#[tauri::command]
pub async fn check_for_updates(app: AppHandle) -> Result<UpdateCheckResult, String> {
    let current_version = env!("CARGO_PKG_VERSION").to_string();

    if !updater_pubkey_configured(&app) {
        return Ok(UpdateCheckResult {
            current_version,
            configured: false,
            available: false,
            version: None,
            body: None,
            pub_date: None,
        });
    }

    let updater = app.updater().map_err(|err| err.to_string())?;
    match updater.check().await {
        Ok(Some(update)) => {
            log_app(
                &app,
                "INFO",
                format!(
                    "Update available: v{} -> v{}",
                    current_version, update.version
                ),
            );
            Ok(UpdateCheckResult {
                current_version,
                configured: true,
                available: true,
                version: Some(update.version),
                body: update.body,
                pub_date: update.date.map(|d| d.to_string()),
            })
        }
        Ok(None) => Ok(UpdateCheckResult {
            current_version,
            configured: true,
            available: false,
            version: None,
            body: None,
            pub_date: None,
        }),
        Err(err) => {
            log_app(&app, "WARN", format!("Update check failed: {err}"));
            Err(err.to_string())
        }
    }
}

#[tauri::command]
pub async fn install_update(app: AppHandle) -> Result<(), String> {
    if !updater_pubkey_configured(&app) {
        return Err("アップデート用の公開鍵が設定されていません".to_string());
    }

    let updater = app.updater().map_err(|err| err.to_string())?;
    let update = updater
        .check()
        .await
        .map_err(|err| err.to_string())?
        .ok_or_else(|| "利用可能なアップデートはありません".to_string())?;

    log_app(
        &app,
        "INFO",
        format!("Downloading and installing BeamPop v{}...", update.version),
    );

    let mut downloaded: u64 = 0;
    let app_for_progress = app.clone();
    let app_for_install = app.clone();

    update
        .download_and_install(
            move |chunk_len, content_len| {
                downloaded = downloaded.saturating_add(chunk_len as u64);
                let _ = app_for_progress.emit(
                    "update-progress",
                    UpdateProgressPayload {
                        downloaded,
                        total: content_len,
                    },
                );
            },
            move || {
                log_app(
                    &app_for_install,
                    "INFO",
                    "Update downloaded; applying update...",
                );
                let _ = app_for_install.emit("update-installing", ());
            },
        )
        .await
        .map_err(|err| {
            log_app(&app, "ERROR", format!("Update install failed: {err}"));
            err.to_string()
        })?;

    log_app(
        &app,
        "INFO",
        "Update installed; stopping server and restarting BeamPop",
    );
    app.state::<ServerState>().shutdown();
    app.restart();
}

#[tauri::command]
pub fn get_server_port(app: AppHandle) -> u16 {
    app.state::<ServerState>().get_port()
}

#[tauri::command]
pub fn get_app_logs(app: AppHandle) -> AppLogPayload {
    let state = app.state::<AppLogState>();
    AppLogPayload {
        lines: state.snapshot(),
        log_file: state.get_log_file(),
    }
}

#[tauri::command]
pub fn clear_app_logs(app: AppHandle) {
    app.state::<AppLogState>().clear();
}

#[tauri::command]
pub fn restart_server(app: AppHandle) -> Result<(), String> {
    log_app(&app, "INFO", "Restarting Elixir server by user request...");
    if restart_managed_server(&app) {
        Ok(())
    } else {
        Err("サーバーの起動に失敗しました。システム実行ログを確認してください。".to_string())
    }
}

#[tauri::command]
pub fn export_logs_csv(
    app: AppHandle,
    filename: String,
    content: String,
) -> Result<String, String> {
    let safe_name: String = filename
        .chars()
        .filter(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '_' | '.'))
        .collect();
    let final_name = if safe_name.is_empty() || !safe_name.ends_with(".csv") {
        "beampop-logs.csv".to_string()
    } else {
        safe_name
    };

    let target_dir = app
        .path()
        .download_dir()
        .unwrap_or_else(|_| resolve_log_dir(&app));

    std::fs::create_dir_all(&target_dir).map_err(|err| err.to_string())?;
    let target_path = target_dir.join(final_name);
    std::fs::write(&target_path, content.as_bytes()).map_err(|err| err.to_string())?;

    Ok(target_path.to_string_lossy().to_string())
}

#[tauri::command]
pub fn open_log_dir(app: AppHandle) -> Result<String, String> {
    let log_dir = resolve_log_dir(&app);
    std::fs::create_dir_all(&log_dir).map_err(|err| err.to_string())?;

    #[cfg(target_os = "macos")]
    {
        Command::new("open")
            .arg(&log_dir)
            .spawn()
            .map_err(|err| err.to_string())?;
    }

    #[cfg(target_os = "windows")]
    {
        Command::new("explorer")
            .arg(&log_dir)
            .spawn()
            .map_err(|err| err.to_string())?;
    }

    #[cfg(all(unix, not(target_os = "macos")))]
    {
        Command::new("xdg-open")
            .arg(&log_dir)
            .spawn()
            .map_err(|err| err.to_string())?;
    }

    Ok(log_dir.to_string_lossy().to_string())
}
