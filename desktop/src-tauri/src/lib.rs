mod app_log;
mod commands;
mod menu;
mod monitors;
mod paths;
mod server;
mod shortcuts;

use tauri::{AppHandle, Manager, RunEvent};

use crate::app_log::{log_app, AppLogState};
use crate::paths::resolve_log_dir;
use crate::server::{spawn_server_watcher, start_elixir_server, ServerState};

fn configure_overlay_window(app: &AppHandle) -> Result<(), Box<dyn std::error::Error>> {
    let window = app
        .get_webview_window("main")
        .ok_or("main webview window not found")?;

    if monitors::set_monitor(&window, "primary").is_err() {
        let _ = window.set_always_on_top(true);
        monitors::apply_overlay_level(&window);
    }

    window.set_ignore_cursor_events(true)?;

    Ok(())
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    let app = tauri::Builder::default()
        .plugin(tauri_plugin_global_shortcut::Builder::new().build())
        .plugin(tauri_plugin_updater::Builder::new().build())
        .manage(ServerState::new())
        .manage(AppLogState::new())
        .invoke_handler(tauri::generate_handler![
            commands::set_click_through,
            commands::export_logs_csv,
            commands::open_log_dir,
            commands::list_monitors,
            commands::set_monitor,
            commands::get_app_version,
            commands::check_for_updates,
            commands::install_update,
            commands::get_server_port,
            commands::get_app_logs,
            commands::clear_app_logs,
            commands::restart_server
        ])
        .setup(|app| {
            let handle = app.handle();
            let log_file = resolve_log_dir(handle).join("app-runtime.log");
            if let Err(err) = app.state::<AppLogState>().set_log_file(log_file.clone()) {
                eprintln!(
                    "[BeamPop] Failed to open runtime log {}: {err}",
                    log_file.display()
                );
            }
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
            shortcuts::register_global_shortcuts(handle);
            menu::setup_menus_and_tray(handle)?;

            if let Some(server) = start_elixir_server(handle) {
                app.state::<ServerState>().set(server);
            }
            spawn_server_watcher(handle.clone());

            Ok(())
        })
        .build(tauri::generate_context!())
        .expect("error while building BeamPop application");

    app.run(|app_handle, event| match event {
        RunEvent::ExitRequested { .. } | RunEvent::Exit => {
            log_app(
                app_handle,
                "INFO",
                "BeamPop exiting; stopping Elixir server",
            );
            app_handle.state::<ServerState>().shutdown();
        }
        _ => {}
    });
}
