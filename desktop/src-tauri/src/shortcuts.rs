//! System-wide shortcuts for the HUD, settings and logs.

use tauri::{AppHandle, Emitter};
use tauri_plugin_global_shortcut::{Code, GlobalShortcutExt, Modifiers, Shortcut, ShortcutState};

use crate::app_log::log_app;

/// Global shortcuts: (key, frontend event, description used in warnings), registered
/// with `SHORTCUT_MODIFIERS`. They are captured system-wide while BeamPop runs, so
/// they deliberately avoid the Cmd/Ctrl+Shift combos that other apps use
/// (e.g. Cmd+Shift+S "Save As" in PowerPoint/Keynote).
pub(crate) const GLOBAL_SHORTCUTS: [(Code, &str, &str); 3] = [
    (Code::KeyH, "toggle-hud", "HUD"),
    (Code::KeyS, "toggle-settings", "settings"),
    (Code::KeyL, "toggle-logs", "logs"),
];

/// macOS: Ctrl+Option+Cmd+<key> / Windows & others: Ctrl+Alt+Shift+<key>.
#[cfg(target_os = "macos")]
pub(crate) const SHORTCUT_MODIFIERS: Modifiers = Modifiers::CONTROL
    .union(Modifiers::ALT)
    .union(Modifiers::SUPER);
#[cfg(not(target_os = "macos"))]
pub(crate) const SHORTCUT_MODIFIERS: Modifiers = Modifiers::CONTROL
    .union(Modifiers::ALT)
    .union(Modifiers::SHIFT);

/// Menu accelerator prefix matching `SHORTCUT_MODIFIERS`.
#[cfg(target_os = "macos")]
pub(crate) const SHORTCUT_ACCEL_PREFIX: &str = "Ctrl+Alt+Cmd+";
#[cfg(not(target_os = "macos"))]
pub(crate) const SHORTCUT_ACCEL_PREFIX: &str = "Ctrl+Alt+Shift+";

pub(crate) fn shortcut_accel(key: char) -> String {
    format!("{SHORTCUT_ACCEL_PREFIX}{key}")
}

pub(crate) fn register_global_shortcuts(app: &AppHandle) {
    for (code, event_name, description) in GLOBAL_SHORTCUTS {
        let shortcut = Shortcut::new(Some(SHORTCUT_MODIFIERS), code);
        let result = app
            .global_shortcut()
            .on_shortcut(shortcut, move |app, _sc, event| {
                if event.state() == ShortcutState::Pressed {
                    let _ = app.emit(event_name, ());
                }
            });
        if let Err(err) = result {
            log_app(
                app,
                "WARN",
                format!("Failed to register {description} shortcut {shortcut}: {err}"),
            );
        }
    }
}
