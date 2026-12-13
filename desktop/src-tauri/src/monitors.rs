//! Multi-monitor support and fullscreen overlay positioning
//! (native NSScreen on macOS, Tauri monitors elsewhere).

use serde::Serialize;

#[derive(Debug, Clone, Serialize)]
pub(crate) struct MonitorInfo {
    pub(crate) index: usize,
    pub(crate) id: String,
    pub(crate) name: String,
    pub(crate) width: u32,
    pub(crate) height: u32,
    pub(crate) x: i32,
    pub(crate) y: i32,
    pub(crate) scale_factor: f64,
    pub(crate) is_primary: bool,
    pub(crate) is_current: bool,
}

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
            let is_current = current_frame
                .map(|cf| rects_match(cf, frame))
                .unwrap_or(false);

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

        let (idx, target_frame, name, scale) =
            chosen.ok_or_else(|| "指定されたディスプレイが見つかりません".to_string())?;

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
                .and_then(|p| {
                    monitors
                        .iter()
                        .enumerate()
                        .find(|(_, m)| same_monitor(m, p))
                })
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

pub(crate) use platform_monitors::{apply_overlay_level, list_monitors, set_monitor};
