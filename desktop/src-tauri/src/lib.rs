use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::Mutex;

use tauri::{AppHandle, Emitter, Manager, RunEvent};
use tauri_plugin_global_shortcut::{Code, GlobalShortcutExt, Modifiers, Shortcut, ShortcutState};

#[cfg(target_os = "windows")]
use std::os::windows::process::CommandExt;

#[cfg(target_os = "windows")]
const CREATE_NO_WINDOW: u32 = 0x0800_0000;

struct ManagedServer {
    child: Child,
    release_bin: Option<PathBuf>,
}

struct ServerState(Mutex<Option<ManagedServer>>);

impl ServerState {
    fn new() -> Self {
        Self(Mutex::new(None))
    }

    fn set(&self, server: ManagedServer) {
        if let Ok(mut guard) = self.0.lock() {
            *guard = Some(server);
        }
    }

    fn stop(&self) {
        if let Ok(mut guard) = self.0.lock() {
            if let Some(mut server) = guard.take() {
                if let Some(ref bin) = server.release_bin {
                    let _ = run_release_stop(bin);
                }

                #[cfg(target_os = "windows")]
                {
                    let pid = server.child.id();
                    let _ = Command::new("taskkill")
                        .args(["/F", "/T", "/PID", &pid.to_string()])
                        .creation_flags(CREATE_NO_WINDOW)
                        .stdin(Stdio::null())
                        .stdout(Stdio::null())
                        .stderr(Stdio::null())
                        .status();
                }

                let _ = server.child.kill();
                let _ = server.child.wait();
            }
        }
    }
}

#[tauri::command]
fn set_click_through(window: tauri::WebviewWindow, ignore: bool) -> Result<(), String> {
    window
        .set_ignore_cursor_events(ignore)
        .map_err(|err| err.to_string())?;

    if !ignore {
        let _ = window.set_focus();
    }

    Ok(())
}

fn resolve_log_dir(app: &AppHandle) -> PathBuf {
    if let Ok(doc_dir) = app.path().document_dir() {
        return doc_dir.join("BeamPop").join("logs");
    }
    if let Ok(data_dir) = app.path().app_local_data_dir() {
        return data_dir.join("logs");
    }
    std::env::temp_dir().join("beampop-logs")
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

fn run_release_stop(bin: &Path) -> std::io::Result<()> {
    #[cfg(target_os = "windows")]
    {
        Command::new("cmd")
            .args(["/C", &bin.to_string_lossy(), "stop"])
            .creation_flags(CREATE_NO_WINDOW)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status()?;
    }

    #[cfg(not(target_os = "windows"))]
    {
        Command::new(bin)
            .arg("stop")
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status()?;
    }

    Ok(())
}

fn configure_overlay_window(app: &AppHandle) -> Result<(), Box<dyn std::error::Error>> {
    let window = app
        .get_webview_window("main")
        .ok_or("main webview window not found")?;

    if let Ok(Some(monitor)) = window.primary_monitor() {
        let pos = *monitor.position();
        let size = *monitor.size();
        let _ = window.set_position(tauri::Position::Physical(pos));
        let _ = window.set_size(tauri::Size::Physical(size));
    }

    let _ = window.set_always_on_top(true);
    window.set_ignore_cursor_events(true)?;

    Ok(())
}

fn register_global_shortcuts(app: &AppHandle) {
    // Toggle HUD visibility: Cmd/Ctrl + Shift + H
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
            eprintln!("[BeamPop] Failed to register HUD shortcut {shortcut}: {err}");
        }
    }

    // Toggle Settings panel: Cmd/Ctrl + Shift + S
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
            eprintln!("[BeamPop] Failed to register settings shortcut {shortcut}: {err}");
        }
    }

    // Toggle Logs panel: Cmd/Ctrl + Shift + L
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
            eprintln!("[BeamPop] Failed to register logs shortcut {shortcut}: {err}");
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

    if let Ok(res_dir) = app.path().resource_dir() {
        let candidates = [
            res_dir.join("resources").join("server").join("bin").join(bin_name),
            res_dir.join("server").join("bin").join(bin_name),
        ];
        for path in candidates {
            if path.is_file() {
                return Some(path);
            }
        }
    }

    if let Some(server_dir) = find_dev_server_dir() {
        let local_rel = server_dir
            .join("_build")
            .join("prod")
            .join("rel")
            .join("beampop")
            .join("bin")
            .join(bin_name);
        if local_rel.is_file() {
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
            return Some(path);
        }
    }

    if let Ok(exe) = std::env::current_exe() {
        for ancestor in exe.ancestors().take(7) {
            let candidate = ancestor.join("server");
            if candidate.join("mix.exs").exists() {
                return Some(candidate);
            }
        }
    }

    None
}

fn spawn_release(bin: &Path, log_dir: &Path) -> std::io::Result<Child> {
    #[cfg(target_os = "windows")]
    {
        Command::new("cmd")
            .args(["/C", &bin.to_string_lossy(), "start"])
            .env("BEAMPOP_LOG_DIR", log_dir)
            .creation_flags(CREATE_NO_WINDOW)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
    }

    #[cfg(not(target_os = "windows"))]
    {
        Command::new(bin)
            .arg("start")
            .env("BEAMPOP_LOG_DIR", log_dir)
            .stdin(Stdio::null())
            .stdout(Stdio::inherit())
            .stderr(Stdio::inherit())
            .spawn()
    }
}

fn spawn_dev_mix(server_dir: &Path, log_dir: &Path) -> std::io::Result<Child> {
    #[cfg(target_os = "windows")]
    {
        Command::new("cmd")
            .args(["/C", "mix", "run", "--no-halt"])
            .current_dir(server_dir)
            .env("BEAMPOP_LOG_DIR", log_dir)
            .creation_flags(CREATE_NO_WINDOW)
            .stdin(Stdio::null())
            .stdout(Stdio::inherit())
            .stderr(Stdio::inherit())
            .spawn()
    }

    #[cfg(not(target_os = "windows"))]
    {
        Command::new("mix")
            .args(["run", "--no-halt"])
            .current_dir(server_dir)
            .env("BEAMPOP_LOG_DIR", log_dir)
            .stdin(Stdio::null())
            .stdout(Stdio::inherit())
            .stderr(Stdio::inherit())
            .spawn()
    }
}

fn start_elixir_server(app: &AppHandle) -> Option<ManagedServer> {
    let log_dir = resolve_log_dir(app);
    let _ = std::fs::create_dir_all(&log_dir);

    if let Some(bin) = find_bundled_release_bin(app) {
        match spawn_release(&bin, &log_dir) {
            Ok(child) => {
                eprintln!("[BeamPop] Started bundled Elixir release: {}", bin.display());
                return Some(ManagedServer {
                    child,
                    release_bin: Some(bin),
                });
            }
            Err(err) => {
                eprintln!(
                    "[BeamPop] Failed to start release binary ({}): {err}",
                    bin.display()
                );
            }
        }
    }

    let server_dir = find_dev_server_dir()?;
    match spawn_dev_mix(&server_dir, &log_dir) {
        Ok(child) => {
            eprintln!(
                "[BeamPop] Started Elixir server via `mix run --no-halt` in {}",
                server_dir.display()
            );
            Some(ManagedServer {
                child,
                release_bin: None,
            })
        }
        Err(err) => {
            eprintln!("[BeamPop] Failed to start Elixir server: {err}");
            None
        }
    }
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    let app = tauri::Builder::default()
        .plugin(tauri_plugin_global_shortcut::Builder::new().build())
        .manage(ServerState::new())
        .invoke_handler(tauri::generate_handler![
            set_click_through,
            export_logs_csv,
            open_log_dir
        ])
        .setup(|app| {
            let handle = app.handle();
            configure_overlay_window(handle)?;
            register_global_shortcuts(handle);

            if let Some(server) = start_elixir_server(handle) {
                app.state::<ServerState>().set(server);
            }

            Ok(())
        })
        .build(tauri::generate_context!())
        .expect("error while building BeamPop application");

    app.run(|app_handle, event| match event {
        RunEvent::ExitRequested { .. } | RunEvent::Exit => {
            app_handle.state::<ServerState>().stop();
        }
        _ => {}
    });
}
