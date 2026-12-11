use std::collections::VecDeque;
use std::fs::OpenOptions;
use std::io::{BufRead, BufReader, Write};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::Mutex;
use std::time::{SystemTime, UNIX_EPOCH};

use serde::Serialize;
use tauri::menu::{CheckMenuItem, Menu, MenuBuilder, MenuItem, Submenu, SubmenuBuilder};
use tauri::tray::TrayIconBuilder;
use tauri::{AppHandle, Emitter, Manager, RunEvent, WebviewWindow};
use tauri_plugin_global_shortcut::{Code, GlobalShortcutExt, Modifiers, Shortcut, ShortcutState};
use tauri_plugin_updater::UpdaterExt;

#[cfg(target_os = "windows")]
use std::os::windows::process::CommandExt;

#[cfg(unix)]
use std::os::unix::process::CommandExt as UnixCommandExt;

#[cfg(unix)]
extern "C" {
    fn kill(pid: i32, sig: i32) -> i32;
}

#[cfg(unix)]
const SIGTERM: i32 = 15;
#[cfg(unix)]
const SIGKILL: i32 = 9;

#[cfg(target_os = "windows")]
const CREATE_NO_WINDOW: u32 = 0x0800_0000;

const MAX_APP_LOG_LINES: usize = 600;
const DEFAULT_SERVER_PORT: u16 = 4000;
const MAX_PORT_ATTEMPTS: u16 = 100;

const TRAY_ID: &str = "main-tray";
const MENU_OPEN_SETTINGS: &str = "menu_open_settings";
const MENU_OPEN_LOGS: &str = "menu_open_logs";
const MENU_OPEN_SYSTEM_LOGS: &str = "menu_open_system_logs";
const MENU_CHECK_UPDATE: &str = "menu_check_update";
const MENU_TOGGLE_HUD: &str = "menu_toggle_hud";
const MENU_REFRESH_MONITORS: &str = "menu_refresh_monitors";
const MENU_QUIT: &str = "menu_quit";
const MENU_MONITOR_PREFIX: &str = "monitor::";

#[derive(Debug, Clone, Serialize)]
struct MonitorInfo {
    index: usize,
    id: String,
    name: String,
    width: u32,
    height: u32,
    x: i32,
    y: i32,
    scale_factor: f64,
    is_primary: bool,
    is_current: bool,
}

#[derive(Debug, Clone, Serialize)]
struct AppLogPayload {
    lines: Vec<String>,
    log_file: String,
}

#[derive(Debug, Clone, Serialize)]
struct UpdateCheckResult {
    current_version: String,
    configured: bool,
    available: bool,
    version: Option<String>,
    body: Option<String>,
    pub_date: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
struct UpdateProgressPayload {
    downloaded: u64,
    total: Option<u64>,
}

struct AppLogState {
    lines: Mutex<VecDeque<String>>,
    log_file: Mutex<Option<PathBuf>>,
}

impl AppLogState {
    fn new() -> Self {
        Self {
            lines: Mutex::new(VecDeque::with_capacity(MAX_APP_LOG_LINES)),
            log_file: Mutex::new(None),
        }
    }

    fn set_log_file(&self, path: PathBuf) {
        if let Ok(mut guard) = self.log_file.lock() {
            *guard = Some(path);
        }
    }

    fn get_log_file(&self) -> String {
        self.log_file
            .lock()
            .ok()
            .and_then(|g| g.as_ref().map(|p| p.to_string_lossy().to_string()))
            .unwrap_or_default()
    }

    fn push(&self, line: String) {
        if let Ok(mut guard) = self.lines.lock() {
            if guard.len() >= MAX_APP_LOG_LINES {
                guard.pop_front();
            }
            guard.push_back(line.clone());
        }

        if let Ok(guard) = self.log_file.lock() {
            if let Some(ref path) = *guard {
                if let Some(parent) = path.parent() {
                    let _ = std::fs::create_dir_all(parent);
                }
                if let Ok(mut file) = OpenOptions::new().create(true).append(true).open(path) {
                    let _ = writeln!(file, "{line}");
                }
            }
        }
    }

    fn snapshot(&self) -> Vec<String> {
        self.lines
            .lock()
            .map(|g| g.iter().cloned().collect())
            .unwrap_or_default()
    }

    fn clear(&self) {
        if let Ok(mut guard) = self.lines.lock() {
            guard.clear();
        }
    }
}

fn format_timestamp() -> String {
    let secs = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0);
    let s = secs % 60;
    let m = (secs / 60) % 60;
    let h = (secs / 3600) % 24;
    format!("{h:02}:{m:02}:{s:02}Z")
}

fn log_app(app: &AppHandle, level: &str, message: impl AsRef<str>) {
    let line = format!("[{}] [{}] {}", format_timestamp(), level, message.as_ref());
    eprintln!("[BeamPop] {line}");
    app.state::<AppLogState>().push(line.clone());
    let _ = app.emit("app-log", line);
}

/// Removes Windows extended-length verbatim path prefix (`\\?\`) so `cmd.exe`
/// and Elixir release `.bat` scripts can resolve paths cleanly.
fn normalize_path(path: &Path) -> PathBuf {
    #[cfg(target_os = "windows")]
    {
        let s = path.to_string_lossy();
        if let Some(stripped) = s.strip_prefix(r"\\?\UNC\") {
            return PathBuf::from(format!(r"\\{stripped}"));
        }
        if let Some(stripped) = s.strip_prefix(r"\\?\") {
            return PathBuf::from(stripped);
        }
    }
    path.to_path_buf()
}

struct ManagedServer {
    child: Child,
    #[allow(dead_code)]
    release_bin: Option<PathBuf>,
}

struct ServerState {
    server: Mutex<Option<ManagedServer>>,
    port: Mutex<u16>,
}

impl Drop for ServerState {
    fn drop(&mut self) {
        self.stop();
    }
}

impl ServerState {
    fn new() -> Self {
        Self {
            server: Mutex::new(None),
            port: Mutex::new(DEFAULT_SERVER_PORT),
        }
    }

    fn set(&self, server: ManagedServer) {
        if let Ok(mut guard) = self.server.lock() {
            *guard = Some(server);
        }
    }

    fn set_port(&self, port: u16) {
        if let Ok(mut guard) = self.port.lock() {
            *guard = port;
        }
    }

    fn get_port(&self) -> u16 {
        self.port
            .lock()
            .map(|g| *g)
            .unwrap_or(DEFAULT_SERVER_PORT)
    }

    fn stop(&self) {
        if let Ok(mut guard) = self.server.lock() {
            if let Some(mut server) = guard.take() {
                terminate_server_process(&mut server.child);
            }
        }
    }
}

fn terminate_server_process(child: &mut Child) {
    let pid = child.id();

    #[cfg(unix)]
    {
        let pgid = pid as i32;
        if pgid > 1 {
            // Send SIGTERM to the entire process group (beampop shell + erlexec + beam.smp)
            unsafe {
                kill(-pgid, SIGTERM);
            }

            // Wait briefly for graceful BEAM shutdown
            for _ in 0..30 {
                if let Ok(Some(_)) = child.try_wait() {
                    return;
                }
                std::thread::sleep(std::time::Duration::from_millis(50));
            }

            // Force-kill any remaining descendants in the process group
            unsafe {
                kill(-pgid, SIGKILL);
            }
        }
    }

    #[cfg(target_os = "windows")]
    {
        let _ = Command::new("taskkill")
            .args(["/F", "/T", "/PID", &pid.to_string()])
            .creation_flags(CREATE_NO_WINDOW)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status();
    }

    let _ = child.kill();
    let _ = child.wait();
}

fn find_available_port(start_port: u16) -> u16 {
    let end_port = start_port.saturating_add(MAX_PORT_ATTEMPTS - 1);
    for candidate in start_port..=end_port {
        let loop_ok = std::net::TcpListener::bind(("127.0.0.1", candidate)).is_ok();
        if !loop_ok {
            continue;
        }
        let any_ok = std::net::TcpListener::bind(("0.0.0.0", candidate)).is_ok();
        if any_ok {
            return candidate;
        }
    }
    start_port
}

// ============================================================================
// Multi-monitor & fullscreen overlay positioning (macOS native NSScreen / others)
// ============================================================================

#[cfg(target_os = "macos")]
mod platform_monitors {
    use super::MonitorInfo;
    use objc2_app_kit::{NSScreen, NSScreenSaverWindowLevel, NSWindow, NSWindowCollectionBehavior};
    use objc2_foundation::{MainThreadMarker, NSRect};
    use std::sync::mpsc;
    use tauri::WebviewWindow;

    fn rects_match(a: NSRect, b: NSRect) -> bool {
        (a.origin.x - b.origin.x).abs() < 2.0
            && (a.origin.y - b.origin.y).abs() < 2.0
            && (a.size.width - b.size.width).abs() < 2.0
            && (a.size.height - b.size.height).abs() < 2.0
    }

    fn screen_id(name: &str, frame: NSRect) -> String {
        format!(
            "{}@{}x{}@{},{}",
            name,
            frame.size.width.round() as i32,
            frame.size.height.round() as i32,
            frame.origin.x.round() as i32,
            frame.origin.y.round() as i32
        )
    }

    fn apply_overlay_level_on_main(window: &WebviewWindow) {
        let _ = window.set_visible_on_all_workspaces(true);
        if let Ok(ns_win_ptr) = window.ns_window() {
            let ns_win = unsafe { &*(ns_win_ptr as *const NSWindow) };
            ns_win.setLevel(NSScreenSaverWindowLevel);
            ns_win.setCollectionBehavior(
                NSWindowCollectionBehavior::CanJoinAllSpaces
                    | NSWindowCollectionBehavior::FullScreenAuxiliary
                    | NSWindowCollectionBehavior::Stationary,
            );
            ns_win.orderFrontRegardless();
        }
    }

    fn list_on_main(window: &WebviewWindow, mtm: MainThreadMarker) -> Vec<MonitorInfo> {
        let screens = NSScreen::screens(mtm);
        let current_frame = window.ns_window().ok().and_then(|ptr| {
            let ns_win = unsafe { &*(ptr as *const NSWindow) };
            ns_win.screen().map(|s| s.frame())
        });

        let mut list = Vec::new();
        for (idx, screen) in screens.iter().enumerate() {
            let frame = screen.frame();
            let scale = screen.backingScaleFactor();
            let raw_name = screen.localizedName().to_string();
            let name = if raw_name.trim().is_empty() {
                format!("ディスプレイ {}", idx + 1)
            } else {
                raw_name
            };
            let is_primary = idx == 0;
            let is_current = current_frame.map(|cf| rects_match(cf, frame)).unwrap_or(false);

            list.push(MonitorInfo {
                index: idx,
                id: screen_id(&name, frame),
                name,
                width: (frame.size.width * scale).round() as u32,
                height: (frame.size.height * scale).round() as u32,
                x: frame.origin.x.round() as i32,
                y: frame.origin.y.round() as i32,
                scale_factor: scale,
                is_primary,
                is_current,
            });
        }
        list
    }

    fn set_on_main(
        window: &WebviewWindow,
        target_id: &str,
        mtm: MainThreadMarker,
    ) -> Result<MonitorInfo, String> {
        let screens = NSScreen::screens(mtm);
        if screens.is_empty() {
            return Err("ディスプレイが検出されませんでした".to_string());
        }

        let mut chosen: Option<(usize, NSRect, String, f64)> = None;
        for (idx, screen) in screens.iter().enumerate() {
            let frame = screen.frame();
            let scale = screen.backingScaleFactor();
            let raw_name = screen.localizedName().to_string();
            let name = if raw_name.trim().is_empty() {
                format!("ディスプレイ {}", idx + 1)
            } else {
                raw_name
            };
            let id = screen_id(&name, frame);

            if (target_id == "primary" && idx == 0) || id == target_id {
                chosen = Some((idx, frame, name, scale));
                break;
            }
        }

        let (idx, target_frame, name, scale) = chosen
            .ok_or_else(|| "指定されたディスプレイが見つかりません".to_string())?;

        let ns_win_ptr = window.ns_window().map_err(|err| err.to_string())?;
        let ns_win = unsafe { &*(ns_win_ptr as *const NSWindow) };

        ns_win.setFrame_display(target_frame, true);
        let _ = window.set_always_on_top(true);
        apply_overlay_level_on_main(window);

        Ok(MonitorInfo {
            index: idx,
            id: screen_id(&name, target_frame),
            name,
            width: (target_frame.size.width * scale).round() as u32,
            height: (target_frame.size.height * scale).round() as u32,
            x: target_frame.origin.x.round() as i32,
            y: target_frame.origin.y.round() as i32,
            scale_factor: scale,
            is_primary: idx == 0,
            is_current: true,
        })
    }

    pub fn list_monitors(window: &WebviewWindow) -> Result<Vec<MonitorInfo>, String> {
        if let Some(mtm) = MainThreadMarker::new() {
            return Ok(list_on_main(window, mtm));
        }

        let (tx, rx) = mpsc::sync_channel(1);
        let win = window.clone();
        window
            .run_on_main_thread(move || {
                let res = MainThreadMarker::new()
                    .map(|mtm| list_on_main(&win, mtm))
                    .ok_or_else(|| "メインスレッドの取得に失敗しました".to_string());
                let _ = tx.send(res);
            })
            .map_err(|err| err.to_string())?;

        rx.recv().map_err(|err| err.to_string())?
    }

    pub fn set_monitor(window: &WebviewWindow, target_id: &str) -> Result<MonitorInfo, String> {
        if let Some(mtm) = MainThreadMarker::new() {
            return set_on_main(window, target_id, mtm);
        }

        let (tx, rx) = mpsc::sync_channel(1);
        let win = window.clone();
        let id = target_id.to_string();
        window
            .run_on_main_thread(move || {
                let res = MainThreadMarker::new()
                    .ok_or_else(|| "メインスレッドの取得に失敗しました".to_string())
                    .and_then(|mtm| set_on_main(&win, &id, mtm));
                let _ = tx.send(res);
            })
            .map_err(|err| err.to_string())?;

        rx.recv().map_err(|err| err.to_string())?
    }

    pub fn apply_overlay_level(window: &WebviewWindow) {
        if MainThreadMarker::new().is_some() {
            apply_overlay_level_on_main(window);
        } else {
            let win = window.clone();
            let _ = window.run_on_main_thread(move || {
                apply_overlay_level_on_main(&win);
            });
        }
    }
}

#[cfg(not(target_os = "macos"))]
mod platform_monitors {
    use super::MonitorInfo;
    use tauri::{Monitor, WebviewWindow};

    fn monitor_id(monitor: &Monitor, index: usize) -> String {
        let name = monitor
            .name()
            .cloned()
            .unwrap_or_else(|| format!("Display {}", index + 1));
        let pos = monitor.position();
        let size = monitor.size();
        format!("{name}@{}x{}@{},{}", size.width, size.height, pos.x, pos.y)
    }

    fn same_monitor(a: &Monitor, b: &Monitor) -> bool {
        a.position() == b.position() && a.size() == b.size()
    }

    fn to_info(
        monitor: &Monitor,
        index: usize,
        primary: Option<&Monitor>,
        current: Option<&Monitor>,
    ) -> MonitorInfo {
        let name = monitor
            .name()
            .cloned()
            .unwrap_or_else(|| format!("ディスプレイ {}", index + 1));
        let size = monitor.size();
        let pos = monitor.position();
        MonitorInfo {
            index,
            id: monitor_id(monitor, index),
            name,
            width: size.width,
            height: size.height,
            x: pos.x,
            y: pos.y,
            scale_factor: monitor.scale_factor(),
            is_primary: primary.map(|p| same_monitor(monitor, p)).unwrap_or(false),
            is_current: current.map(|c| same_monitor(monitor, c)).unwrap_or(false),
        }
    }

    pub fn list_monitors(window: &WebviewWindow) -> Result<Vec<MonitorInfo>, String> {
        let monitors = window.available_monitors().map_err(|err| err.to_string())?;
        let primary = window.primary_monitor().ok().flatten();
        let current = window.current_monitor().ok().flatten();

        Ok(monitors
            .iter()
            .enumerate()
            .map(|(idx, m)| to_info(m, idx, primary.as_ref(), current.as_ref()))
            .collect())
    }

    pub fn set_monitor(window: &WebviewWindow, target_id: &str) -> Result<MonitorInfo, String> {
        let monitors = window.available_monitors().map_err(|err| err.to_string())?;
        let primary = window.primary_monitor().ok().flatten();

        let found = if target_id == "primary" {
            primary
                .as_ref()
                .and_then(|p| monitors.iter().enumerate().find(|(_, m)| same_monitor(m, p)))
                .or_else(|| monitors.first().map(|m| (0, m)))
        } else {
            monitors
                .iter()
                .enumerate()
                .find(|(idx, m)| monitor_id(m, *idx) == target_id)
        };

        let (idx, target) =
            found.ok_or_else(|| "指定されたディスプレイが見つかりません".to_string())?;

        let pos = *target.position();
        let size = *target.size();

        for _ in 0..2 {
            window
                .set_position(tauri::Position::Physical(pos))
                .map_err(|err| err.to_string())?;
            window
                .set_size(tauri::Size::Physical(size))
                .map_err(|err| err.to_string())?;
        }

        let _ = window.set_always_on_top(true);
        apply_overlay_level(window);

        Ok(to_info(target, idx, primary.as_ref(), Some(target)))
    }

    pub fn apply_overlay_level(window: &WebviewWindow) {
        let _ = window.set_visible_on_all_workspaces(true);
    }
}

// ============================================================================
// Native App Menu (macOS) & System Tray Menu (macOS / Windows)
// ============================================================================

fn format_monitor_menu_label(m: &MonitorInfo) -> String {
    let mut label = format!("{} ({}×{})", m.name, m.width, m.height);
    if m.is_primary {
        label.push_str(" [メイン]");
    }
    label
}

fn build_display_submenu(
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

fn build_tray_menu(app: &AppHandle, monitors: &[MonitorInfo]) -> tauri::Result<Menu<tauri::Wry>> {
    let settings_item = MenuItem::with_id(
        app,
        MENU_OPEN_SETTINGS,
        "設定を開く...",
        true,
        Some("CmdOrCtrl+Shift+S"),
    )?;
    let logs_item = MenuItem::with_id(
        app,
        MENU_OPEN_LOGS,
        "ログ一覧を開く...",
        true,
        Some("CmdOrCtrl+Shift+L"),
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
        Some("CmdOrCtrl+Shift+H"),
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
fn build_macos_app_menu(
    app: &AppHandle,
    monitors: &[MonitorInfo],
) -> tauri::Result<Menu<tauri::Wry>> {
    let settings_item = MenuItem::with_id(
        app,
        MENU_OPEN_SETTINGS,
        "設定を開く...",
        true,
        Some("Cmd+Shift+S"),
    )?;
    let logs_item = MenuItem::with_id(
        app,
        MENU_OPEN_LOGS,
        "ログ一覧を開く...",
        true,
        Some("Cmd+Shift+L"),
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
        Some("Cmd+Shift+H"),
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

fn refresh_all_menus(app: &AppHandle) {
    let monitors = app
        .get_webview_window("main")
        .and_then(|win| platform_monitors::list_monitors(&win).ok())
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

fn handle_menu_event(app: &AppHandle, menu_id: &str) {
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
            app.state::<ServerState>().stop();
            app.exit(0);
        }
        other => {
            if let Some(target_id) = other.strip_prefix(MENU_MONITOR_PREFIX) {
                if let Some(win) = app.get_webview_window("main") {
                    if let Ok(moved) = platform_monitors::set_monitor(&win, target_id) {
                        let _ = app.emit("monitor-changed", &moved);
                        refresh_all_menus(app);
                    }
                }
            }
        }
    }
}

fn setup_menus_and_tray(app: &AppHandle) -> Result<(), Box<dyn std::error::Error>> {
    let monitors = app
        .get_webview_window("main")
        .and_then(|win| platform_monitors::list_monitors(&win).ok())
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

// ============================================================================
// Tauri Commands
// ============================================================================

#[tauri::command]
fn set_click_through(window: WebviewWindow, ignore: bool) -> Result<(), String> {
    window
        .set_ignore_cursor_events(ignore)
        .map_err(|err| err.to_string())?;

    if !ignore {
        let _ = window.set_focus();
    }

    Ok(())
}

#[tauri::command]
fn list_monitors(window: WebviewWindow) -> Result<Vec<MonitorInfo>, String> {
    platform_monitors::list_monitors(&window)
}

#[tauri::command]
fn set_monitor(
    app: AppHandle,
    window: WebviewWindow,
    target_id: String,
) -> Result<MonitorInfo, String> {
    let moved = platform_monitors::set_monitor(&window, &target_id)?;
    refresh_all_menus(&app);
    Ok(moved)
}

#[tauri::command]
fn get_app_version() -> String {
    env!("CARGO_PKG_VERSION").to_string()
}

fn updater_pubkey_configured(app: &AppHandle) -> bool {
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
async fn check_for_updates(app: AppHandle) -> Result<UpdateCheckResult, String> {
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
                format!("Update available: v{} -> v{}", current_version, update.version),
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
async fn install_update(app: AppHandle) -> Result<(), String> {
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
                log_app(&app_for_install, "INFO", "Update downloaded; applying update...");
                let _ = app_for_install.emit("update-installing", ());
            },
        )
        .await
        .map_err(|err| {
            log_app(&app, "ERROR", format!("Update install failed: {err}"));
            err.to_string()
        })?;

    log_app(&app, "INFO", "Update installed; stopping server and restarting BeamPop");
    app.state::<ServerState>().stop();
    app.restart();
}

#[tauri::command]
fn get_server_port(app: AppHandle) -> u16 {
    app.state::<ServerState>().get_port()
}

#[tauri::command]
fn get_app_logs(app: AppHandle) -> AppLogPayload {
    let state = app.state::<AppLogState>();
    AppLogPayload {
        lines: state.snapshot(),
        log_file: state.get_log_file(),
    }
}

#[tauri::command]
fn clear_app_logs(app: AppHandle) {
    app.state::<AppLogState>().clear();
}

#[tauri::command]
fn restart_server(app: AppHandle) -> Result<(), String> {
    log_app(&app, "INFO", "Restarting Elixir server by user request...");
    app.state::<ServerState>().stop();
    if let Some(server) = start_elixir_server(&app) {
        app.state::<ServerState>().set(server);
        Ok(())
    } else {
        Err("サーバーの起動に失敗しました。システム実行ログを確認してください。".to_string())
    }
}

fn resolve_log_dir(app: &AppHandle) -> PathBuf {
    if let Ok(doc_dir) = app.path().document_dir() {
        return normalize_path(&doc_dir.join("BeamPop").join("logs"));
    }
    if let Ok(data_dir) = app.path().app_local_data_dir() {
        return normalize_path(&data_dir.join("logs"));
    }
    normalize_path(&std::env::temp_dir().join("beampop-logs"))
}

fn resolve_release_tmp_dir(app: &AppHandle) -> PathBuf {
    if let Ok(data_dir) = app.path().app_local_data_dir() {
        return normalize_path(&data_dir.join("release-tmp"));
    }
    normalize_path(&std::env::temp_dir().join("beampop-release-tmp"))
}

#[tauri::command]
fn export_logs_csv(app: AppHandle, filename: String, content: String) -> Result<String, String> {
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
fn open_log_dir(app: AppHandle) -> Result<String, String> {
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

// ============================================================================
// Elixir Server Lifecycle & Window Setup
// ============================================================================

fn configure_overlay_window(app: &AppHandle) -> Result<(), Box<dyn std::error::Error>> {
    let window = app
        .get_webview_window("main")
        .ok_or("main webview window not found")?;

    if platform_monitors::set_monitor(&window, "primary").is_err() {
        let _ = window.set_always_on_top(true);
        platform_monitors::apply_overlay_level(&window);
    }

    window.set_ignore_cursor_events(true)?;

    Ok(())
}

fn register_global_shortcuts(app: &AppHandle) {
    let hud_shortcuts = [
        #[cfg(target_os = "macos")]
        Shortcut::new(Some(Modifiers::SUPER | Modifiers::SHIFT), Code::KeyH),
        Shortcut::new(Some(Modifiers::CONTROL | Modifiers::SHIFT), Code::KeyH),
    ];

    for shortcut in hud_shortcuts {
        if let Err(err) = app.global_shortcut().on_shortcut(shortcut, |app, _sc, event| {
            if event.state() == ShortcutState::Pressed {
                let _ = app.emit("toggle-hud", ());
            }
        }) {
            log_app(
                app,
                "WARN",
                format!("Failed to register HUD shortcut {shortcut}: {err}"),
            );
        }
    }

    let settings_shortcuts = [
        #[cfg(target_os = "macos")]
        Shortcut::new(Some(Modifiers::SUPER | Modifiers::SHIFT), Code::KeyS),
        Shortcut::new(Some(Modifiers::CONTROL | Modifiers::SHIFT), Code::KeyS),
    ];

    for shortcut in settings_shortcuts {
        if let Err(err) = app.global_shortcut().on_shortcut(shortcut, |app, _sc, event| {
            if event.state() == ShortcutState::Pressed {
                let _ = app.emit("toggle-settings", ());
            }
        }) {
            log_app(
                app,
                "WARN",
                format!("Failed to register settings shortcut {shortcut}: {err}"),
            );
        }
    }

    let logs_shortcuts = [
        #[cfg(target_os = "macos")]
        Shortcut::new(Some(Modifiers::SUPER | Modifiers::SHIFT), Code::KeyL),
        Shortcut::new(Some(Modifiers::CONTROL | Modifiers::SHIFT), Code::KeyL),
    ];

    for shortcut in logs_shortcuts {
        if let Err(err) = app.global_shortcut().on_shortcut(shortcut, |app, _sc, event| {
            if event.state() == ShortcutState::Pressed {
                let _ = app.emit("toggle-logs", ());
            }
        }) {
            log_app(
                app,
                "WARN",
                format!("Failed to register logs shortcut {shortcut}: {err}"),
            );
        }
    }
}

fn release_bin_name() -> &'static str {
    #[cfg(target_os = "windows")]
    {
        "beampop.bat"
    }
    #[cfg(not(target_os = "windows"))]
    {
        "beampop"
    }
}

fn find_bundled_release_bin(app: &AppHandle) -> Option<PathBuf> {
    let bin_name = release_bin_name();

    if let Ok(raw_res_dir) = app.path().resource_dir() {
        let res_dir = normalize_path(&raw_res_dir);
        log_app(app, "INFO", format!("Resource dir: {}", res_dir.display()));

        let candidates = [
            res_dir.join("resources").join("server").join("bin").join(bin_name),
            res_dir.join("server").join("bin").join(bin_name),
        ];

        for path in candidates {
            let exists = path.is_file();
            log_app(
                app,
                "INFO",
                format!(
                    "Checking bundled server candidate: {} (exists={})",
                    path.display(),
                    exists
                ),
            );
            if exists {
                return Some(path);
            }
        }
    } else {
        log_app(app, "WARN", "Could not resolve Tauri resource_dir()");
    }

    if let Some(server_dir) = find_dev_server_dir() {
        let local_rel = normalize_path(
            &server_dir
                .join("_build")
                .join("prod")
                .join("rel")
                .join("beampop")
                .join("bin")
                .join(bin_name),
        );
        if local_rel.is_file() {
            log_app(
                app,
                "INFO",
                format!("Found local release binary: {}", local_rel.display()),
            );
            return Some(local_rel);
        }
    }

    None
}

fn find_dev_server_dir() -> Option<PathBuf> {
    let candidates = [
        PathBuf::from("../server"),
        PathBuf::from("../../server"),
        PathBuf::from("server"),
    ];

    for path in candidates {
        if path.join("mix.exs").exists() {
            return Some(normalize_path(&path));
        }
    }

    if let Ok(exe) = std::env::current_exe() {
        for ancestor in exe.ancestors().take(7) {
            let candidate = ancestor.join("server");
            if candidate.join("mix.exs").exists() {
                return Some(normalize_path(&candidate));
            }
        }
    }

    None
}

fn attach_output_loggers(app: &AppHandle, child: &mut Child) {
    if let Some(stdout) = child.stdout.take() {
        let app_clone = app.clone();
        std::thread::spawn(move || {
            let reader = BufReader::new(stdout);
            for line in reader.lines().map_while(Result::ok) {
                if !line.trim().is_empty() {
                    log_app(&app_clone, "SERVER", line);
                }
            }
            log_app(&app_clone, "WARN", "Elixir server stdout stream closed");
        });
    }

    if let Some(stderr) = child.stderr.take() {
        let app_clone = app.clone();
        std::thread::spawn(move || {
            let reader = BufReader::new(stderr);
            for line in reader.lines().map_while(Result::ok) {
                if !line.trim().is_empty() {
                    log_app(&app_clone, "ERROR", format!("server stderr: {line}"));
                }
            }
        });
    }
}

fn spawn_release(bin: &Path, log_dir: &Path, tmp_dir: &Path, port: u16) -> std::io::Result<Child> {
    let bin = normalize_path(bin);
    let release_root = bin
        .parent()
        .and_then(|p| p.parent())
        .map(normalize_path)
        .unwrap_or_else(|| normalize_path(log_dir));
    let port_str = port.to_string();
    let parent_pid = std::process::id().to_string();

    #[cfg(target_os = "windows")]
    {
        // On Windows, invoke the .bat directly (Rust's std::process::Command safely quotes
        // .bat/.cmd arguments via cmd.exe) and disable Erlang distribution (`epmd`) so
        // firewalls/permissions never block local startup.
        Command::new(&bin)
            .arg("start")
            .current_dir(&release_root)
            .env("BEAMPOP_PORT", &port_str)
            .env("BEAMPOP_PARENT_PID", &parent_pid)
            .env("BEAMPOP_LOG_DIR", log_dir)
            .env("RELEASE_DISTRIBUTION", "none")
            .env("RELEASE_TMP", tmp_dir)
            .creation_flags(CREATE_NO_WINDOW)
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
    }

    #[cfg(not(target_os = "windows"))]
    {
        let mut cmd = Command::new(&bin);
        cmd.arg("start")
            .current_dir(&release_root)
            .env("BEAMPOP_PORT", &port_str)
            .env("BEAMPOP_PARENT_PID", &parent_pid)
            .env("BEAMPOP_LOG_DIR", log_dir)
            .env("RELEASE_DISTRIBUTION", "none")
            .env("RELEASE_TMP", tmp_dir)
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped());

        #[cfg(unix)]
        {
            // Place the release shell and all BEAM descendants in their own process group
            // so shutdown cleanly signals the whole group at once.
            cmd.process_group(0);
        }

        cmd.spawn()
    }
}

fn spawn_dev_mix(server_dir: &Path, log_dir: &Path, port: u16) -> std::io::Result<Child> {
    let server_dir = normalize_path(server_dir);
    let port_str = port.to_string();
    let parent_pid = std::process::id().to_string();

    #[cfg(target_os = "windows")]
    {
        Command::new("cmd")
            .args(["/C", "mix", "run", "--no-halt"])
            .current_dir(&server_dir)
            .env("BEAMPOP_PORT", &port_str)
            .env("BEAMPOP_PARENT_PID", &parent_pid)
            .env("BEAMPOP_LOG_DIR", log_dir)
            .creation_flags(CREATE_NO_WINDOW)
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
    }

    #[cfg(not(target_os = "windows"))]
    {
        let mut cmd = Command::new("mix");
        cmd.args(["run", "--no-halt"])
            .current_dir(&server_dir)
            .env("BEAMPOP_PORT", &port_str)
            .env("BEAMPOP_PARENT_PID", &parent_pid)
            .env("BEAMPOP_LOG_DIR", log_dir)
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped());

        #[cfg(unix)]
        {
            cmd.process_group(0);
        }

        cmd.spawn()
    }
}

fn start_elixir_server(app: &AppHandle) -> Option<ManagedServer> {
    let log_dir = resolve_log_dir(app);
    let tmp_dir = resolve_release_tmp_dir(app);
    let _ = std::fs::create_dir_all(&log_dir);
    let _ = std::fs::create_dir_all(&tmp_dir);

    let preferred_port = std::env::var("BEAMPOP_PORT")
        .ok()
        .and_then(|v| v.parse::<u16>().ok())
        .filter(|&p| p > 0)
        .unwrap_or(DEFAULT_SERVER_PORT);
    let selected_port = find_available_port(preferred_port);
    app.state::<ServerState>().set_port(selected_port);
    let _ = app.emit("server-port-changed", selected_port);

    if selected_port != preferred_port {
        log_app(
            app,
            "WARN",
            format!(
                "Port {preferred_port} is already in use; automatically switched to port {selected_port}"
            ),
        );
    }

    log_app(
        app,
        "INFO",
        format!(
            "Starting server (os={}, arch={}, port={}, log_dir={}, release_tmp={})",
            std::env::consts::OS,
            std::env::consts::ARCH,
            selected_port,
            log_dir.display(),
            tmp_dir.display()
        ),
    );

    if let Some(bin) = find_bundled_release_bin(app) {
        log_app(
            app,
            "INFO",
            format!("Launching bundled Elixir release: {} start", bin.display()),
        );
        match spawn_release(&bin, &log_dir, &tmp_dir, selected_port) {
            Ok(mut child) => {
                log_app(
                    app,
                    "INFO",
                    format!(
                        "Spawned Elixir release process (pid={}, port={})",
                        child.id(),
                        selected_port
                    ),
                );
                attach_output_loggers(app, &mut child);
                return Some(ManagedServer {
                    child,
                    release_bin: Some(bin),
                });
            }
            Err(err) => {
                log_app(
                    app,
                    "ERROR",
                    format!(
                        "Failed to launch release binary ({}): {err}",
                        bin.display()
                    ),
                );
            }
        }
    } else {
        log_app(
            app,
            "WARN",
            "No bundled Elixir release found; trying development `mix run --no-halt` fallback",
        );
    }

    if let Some(server_dir) = find_dev_server_dir() {
        log_app(
            app,
            "INFO",
            format!("Launching `mix run --no-halt` in {}", server_dir.display()),
        );
        match spawn_dev_mix(&server_dir, &log_dir, selected_port) {
            Ok(mut child) => {
                log_app(
                    app,
                    "INFO",
                    format!(
                        "Spawned dev mix process (pid={}, port={})",
                        child.id(),
                        selected_port
                    ),
                );
                attach_output_loggers(app, &mut child);
                return Some(ManagedServer {
                    child,
                    release_bin: None,
                });
            }
            Err(err) => {
                log_app(
                    app,
                    "ERROR",
                    format!("Failed to start Elixir server via mix: {err}"),
                );
            }
        }
    } else {
        log_app(
            app,
            "ERROR",
            "Could not locate bundled Elixir release or local server/mix.exs",
        );
    }

    None
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    let app = tauri::Builder::default()
        .plugin(tauri_plugin_global_shortcut::Builder::new().build())
        .plugin(tauri_plugin_updater::Builder::new().build())
        .manage(ServerState::new())
        .manage(AppLogState::new())
        .invoke_handler(tauri::generate_handler![
            set_click_through,
            export_logs_csv,
            open_log_dir,
            list_monitors,
            set_monitor,
            get_app_version,
            check_for_updates,
            install_update,
            get_server_port,
            get_app_logs,
            clear_app_logs,
            restart_server
        ])
        .setup(|app| {
            let handle = app.handle();
            let log_file = resolve_log_dir(handle).join("app-runtime.log");
            app.state::<AppLogState>().set_log_file(log_file.clone());
            log_app(
                handle,
                "INFO",
                format!(
                    "BeamPop v{} starting (runtime log: {})",
                    env!("CARGO_PKG_VERSION"),
                    log_file.display()
                ),
            );

            configure_overlay_window(handle)?;
            register_global_shortcuts(handle);
            setup_menus_and_tray(handle)?;

            if let Some(server) = start_elixir_server(handle) {
                app.state::<ServerState>().set(server);
            }

            Ok(())
        })
        .build(tauri::generate_context!())
        .expect("error while building BeamPop application");

    app.run(|app_handle, event| match event {
        RunEvent::ExitRequested { .. } | RunEvent::Exit => {
            log_app(app_handle, "INFO", "BeamPop exiting; stopping Elixir server");
            app_handle.state::<ServerState>().stop();
        }
        _ => {}
    });
}
