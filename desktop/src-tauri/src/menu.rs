//! Native app menu (macOS) and system tray menu (macOS / Windows).

use tauri::menu::{CheckMenuItem, Menu, MenuBuilder, MenuItem, Submenu, SubmenuBuilder};
use tauri::tray::TrayIconBuilder;
use tauri::{AppHandle, Emitter, Manager};

use crate::monitors::{self, MonitorInfo};
use crate::server::ServerState;
use crate::shortcuts::shortcut_accel;

pub(crate) const TRAY_ID: &str = "main-tray";
pub(crate) const MENU_OPEN_SETTINGS: &str = "menu_open_settings";
pub(crate) const MENU_OPEN_LOGS: &str = "menu_open_logs";
pub(crate) const MENU_OPEN_SYSTEM_LOGS: &str = "menu_open_system_logs";
pub(crate) const MENU_CHECK_UPDATE: &str = "menu_check_update";
pub(crate) const MENU_TOGGLE_HUD: &str = "menu_toggle_hud";
pub(crate) const MENU_REFRESH_MONITORS: &str = "menu_refresh_monitors";
pub(crate) const MENU_QUIT: &str = "menu_quit";
pub(crate) const MENU_MONITOR_PREFIX: &str = "monitor::";

pub(crate) fn format_monitor_menu_label(m: &MonitorInfo) -> String {
    let mut label = format!("{} ({}×{})", m.name, m.width, m.height);
    if m.is_primary {
        label.push_str(" [メイン]");
    }
    label
}

pub(crate) fn build_display_submenu(
    app: &AppHandle,
    monitors: &[MonitorInfo],
) -> tauri::Result<Submenu<tauri::Wry>> {
    let mut sub = SubmenuBuilder::new(app, "表示ディスプレイ");

    for m in monitors {
        let item_id = format!("{MENU_MONITOR_PREFIX}{}", m.id);
        let item = CheckMenuItem::with_id(
            app,
            item_id,
            format_monitor_menu_label(m),
            true,
            m.is_current,
            None::<&str>,
        )?;
        sub = sub.item(&item);
    }

    if !monitors.is_empty() {
        sub = sub.separator();
    }

    let refresh_item = MenuItem::with_id(
        app,
        MENU_REFRESH_MONITORS,
        "ディスプレイを再検出",
        true,
        None::<&str>,
    )?;
    sub = sub.item(&refresh_item);

    sub.build()
}

pub(crate) fn build_tray_menu(app: &AppHandle, monitors: &[MonitorInfo]) -> tauri::Result<Menu<tauri::Wry>> {
    let settings_item = MenuItem::with_id(
        app,
        MENU_OPEN_SETTINGS,
        "設定を開く...",
        true,
        Some(shortcut_accel('S').as_str()),
    )?;
    let logs_item = MenuItem::with_id(
        app,
        MENU_OPEN_LOGS,
        "ログ一覧を開く...",
        true,
        Some(shortcut_accel('L').as_str()),
    )?;
    let sys_logs_item = MenuItem::with_id(
        app,
        MENU_OPEN_SYSTEM_LOGS,
        "システム実行ログを開く...",
        true,
        None::<&str>,
    )?;
    let update_item = MenuItem::with_id(
        app,
        MENU_CHECK_UPDATE,
        "アップデートを確認...",
        true,
        None::<&str>,
    )?;
    let hud_item = MenuItem::with_id(
        app,
        MENU_TOGGLE_HUD,
        "QRコードパネル (HUD) 表示切替",
        true,
        Some(shortcut_accel('H').as_str()),
    )?;
    let display_sub = build_display_submenu(app, monitors)?;
    let quit_item = MenuItem::with_id(
        app,
        MENU_QUIT,
        "BeamPop を終了",
        true,
        Some("CmdOrCtrl+Q"),
    )?;

    MenuBuilder::new(app)
        .item(&settings_item)
        .item(&logs_item)
        .item(&sys_logs_item)
        .item(&update_item)
        .item(&hud_item)
        .separator()
        .item(&display_sub)
        .separator()
        .item(&quit_item)
        .build()
}

#[cfg(target_os = "macos")]
pub(crate) fn build_macos_app_menu(
    app: &AppHandle,
    monitors: &[MonitorInfo],
) -> tauri::Result<Menu<tauri::Wry>> {
    let settings_item = MenuItem::with_id(
        app,
        MENU_OPEN_SETTINGS,
        "設定を開く...",
        true,
        Some(shortcut_accel('S').as_str()),
    )?;
    let logs_item = MenuItem::with_id(
        app,
        MENU_OPEN_LOGS,
        "ログ一覧を開く...",
        true,
        Some(shortcut_accel('L').as_str()),
    )?;
    let sys_logs_item = MenuItem::with_id(
        app,
        MENU_OPEN_SYSTEM_LOGS,
        "システム実行ログを開く...",
        true,
        None::<&str>,
    )?;
    let update_item = MenuItem::with_id(
        app,
        MENU_CHECK_UPDATE,
        "アップデートを確認...",
        true,
        None::<&str>,
    )?;
    let quit_item = MenuItem::with_id(app, MENU_QUIT, "BeamPop を終了", true, Some("Cmd+Q"))?;

    let app_sub = SubmenuBuilder::new(app, "BeamPop")
        .item(&settings_item)
        .item(&logs_item)
        .item(&sys_logs_item)
        .item(&update_item)
        .separator()
        .item(&quit_item)
        .build()?;

    let hud_item = MenuItem::with_id(
        app,
        MENU_TOGGLE_HUD,
        "QRコードパネル (HUD) 表示切替",
        true,
        Some(shortcut_accel('H').as_str()),
    )?;
    let display_sub = build_display_submenu(app, monitors)?;

    let view_sub = SubmenuBuilder::new(app, "表示")
        .item(&hud_item)
        .separator()
        .item(&display_sub)
        .build()?;

    MenuBuilder::new(app)
        .item(&app_sub)
        .item(&view_sub)
        .build()
}

pub(crate) fn refresh_all_menus(app: &AppHandle) {
    let monitors = app
        .get_webview_window("main")
        .and_then(|win| monitors::list_monitors(&win).ok())
        .unwrap_or_default();

    if let Some(tray) = app.tray_by_id(TRAY_ID) {
        if let Ok(menu) = build_tray_menu(app, &monitors) {
            let _ = tray.set_menu(Some(menu));
        }
    }

    #[cfg(target_os = "macos")]
    {
        if let Ok(app_menu) = build_macos_app_menu(app, &monitors) {
            let _ = app.set_menu(app_menu);
        }
    }
}

pub(crate) fn handle_menu_event(app: &AppHandle, menu_id: &str) {
    match menu_id {
        MENU_OPEN_SETTINGS => {
            let _ = app.emit("open-settings", ());
        }
        MENU_OPEN_LOGS => {
            let _ = app.emit("open-logs", ());
        }
        MENU_OPEN_SYSTEM_LOGS => {
            let _ = app.emit("open-system-logs", ());
        }
        MENU_CHECK_UPDATE => {
            let _ = app.emit("check-update-requested", ());
        }
        MENU_TOGGLE_HUD => {
            let _ = app.emit("toggle-hud", ());
        }
        MENU_REFRESH_MONITORS => {
            refresh_all_menus(app);
            let _ = app.emit("monitors-refreshed", ());
        }
        MENU_QUIT => {
            app.state::<ServerState>().shutdown();
            app.exit(0);
        }
        other => {
            if let Some(target_id) = other.strip_prefix(MENU_MONITOR_PREFIX) {
                if let Some(win) = app.get_webview_window("main") {
                    if let Ok(moved) = monitors::set_monitor(&win, target_id) {
                        let _ = app.emit("monitor-changed", &moved);
                        refresh_all_menus(app);
                    }
                }
            }
        }
    }
}

pub(crate) fn setup_menus_and_tray(app: &AppHandle) -> Result<(), Box<dyn std::error::Error>> {
    let monitors = app
        .get_webview_window("main")
        .and_then(|win| monitors::list_monitors(&win).ok())
        .unwrap_or_default();

    let tray_menu = build_tray_menu(app, &monitors)?;
    let mut tray_builder = TrayIconBuilder::with_id(TRAY_ID)
        .menu(&tray_menu)
        .tooltip("BeamPop — 右クリックでディスプレイ切替・設定")
        .show_menu_on_left_click(true)
        .on_menu_event(|app, event| {
            handle_menu_event(app, event.id().as_ref());
        });

    if let Some(icon) = app.default_window_icon() {
        tray_builder = tray_builder.icon(icon.clone());
    }

    tray_builder.build(app)?;

    #[cfg(target_os = "macos")]
    {
        let app_menu = build_macos_app_menu(app, &monitors)?;
        app.set_menu(app_menu)?;
        app.on_menu_event(|app, event| {
            handle_menu_event(app, event.id().as_ref());
        });
    }

    Ok(())
}
