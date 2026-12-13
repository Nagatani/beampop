//! In-app runtime log: kept in memory for the System tab, mirrored to
//! `app-runtime.log`, and streamed to the overlay as `app-log` events.

use std::collections::VecDeque;
use std::fs::{File, OpenOptions};
use std::io::Write;
use std::path::PathBuf;
use std::sync::Mutex;
use std::time::{SystemTime, UNIX_EPOCH};

use serde::Serialize;
use tauri::{AppHandle, Emitter, Manager};

pub(crate) const MAX_APP_LOG_LINES: usize = 600;
pub(crate) const MAX_APP_LOG_FILE_BYTES: u64 = 5 * 1024 * 1024;

#[derive(Debug, Clone, Serialize)]
pub(crate) struct AppLogPayload {
    pub(crate) lines: Vec<String>,
    pub(crate) log_file: String,
}

pub(crate) struct AppLogFile {
    path: PathBuf,
    file: File,
}

pub(crate) struct AppLogState {
    lines: Mutex<VecDeque<String>>,
    log_file: Mutex<Option<AppLogFile>>,
}

impl AppLogState {
    pub(crate) fn new() -> Self {
        Self {
            lines: Mutex::new(VecDeque::with_capacity(MAX_APP_LOG_LINES)),
            log_file: Mutex::new(None),
        }
    }

    /// Opens the runtime log once for appending. A log that has grown past
    /// `MAX_APP_LOG_FILE_BYTES` is rotated to `<name>.1` first, so the file
    /// cannot grow without bound across sessions.
    pub(crate) fn set_log_file(&self, path: PathBuf) -> std::io::Result<()> {
        if let Some(parent) = path.parent() {
            std::fs::create_dir_all(parent)?;
        }
        if std::fs::metadata(&path).map(|m| m.len()).unwrap_or(0) > MAX_APP_LOG_FILE_BYTES {
            let mut rotated = path.clone().into_os_string();
            rotated.push(".1");
            // std::fs::rename already replaces an existing destination (also on Windows);
            // removing it first is just defensive and keeps rotation best-effort.
            let _ = std::fs::remove_file(&rotated);
            let _ = std::fs::rename(&path, &rotated);
        }
        let file = OpenOptions::new().create(true).append(true).open(&path)?;
        if let Ok(mut guard) = self.log_file.lock() {
            *guard = Some(AppLogFile { path, file });
        }
        Ok(())
    }

    pub(crate) fn get_log_file(&self) -> String {
        self.log_file
            .lock()
            .ok()
            .and_then(|g| g.as_ref().map(|f| f.path.to_string_lossy().to_string()))
            .unwrap_or_default()
    }

    pub(crate) fn push(&self, line: String) {
        if let Ok(mut guard) = self.log_file.lock() {
            if let Some(log) = guard.as_mut() {
                let _ = writeln!(log.file, "{line}");
            }
        }

        if let Ok(mut guard) = self.lines.lock() {
            if guard.len() >= MAX_APP_LOG_LINES {
                guard.pop_front();
            }
            guard.push_back(line);
        }
    }

    pub(crate) fn snapshot(&self) -> Vec<String> {
        self.lines
            .lock()
            .map(|g| g.iter().cloned().collect())
            .unwrap_or_default()
    }

    pub(crate) fn clear(&self) {
        if let Ok(mut guard) = self.lines.lock() {
            guard.clear();
        }
    }
}

/// UTC timestamp such as `2026-12-14 02:15:00Z` (no date/time crate needed).
pub(crate) fn format_timestamp() -> String {
    let secs = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0);
    let (year, month, day) = civil_from_days((secs / 86_400) as i64);
    let s = secs % 60;
    let m = (secs / 60) % 60;
    let h = (secs / 3600) % 24;
    format!("{year:04}-{month:02}-{day:02} {h:02}:{m:02}:{s:02}Z")
}

/// Converts days since 1970-01-01 into a (year, month, day) civil date
/// (Howard Hinnant's `civil_from_days` algorithm).
pub(crate) fn civil_from_days(days: i64) -> (i64, u32, u32) {
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z.rem_euclid(146_097);
    let yoe = (doe - doe / 1_460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let day = (doy - (153 * mp + 2) / 5 + 1) as u32;
    let month = (if mp < 10 { mp + 3 } else { mp - 9 }) as u32;
    let year = yoe + era * 400 + i64::from(month <= 2);
    (year, month, day)
}

pub(crate) fn log_app(app: &AppHandle, level: &str, message: impl AsRef<str>) {
    let line = format!("[{}] [{}] {}", format_timestamp(), level, message.as_ref());
    eprintln!("[BeamPop] {line}");
    app.state::<AppLogState>().push(line.clone());
    let _ = app.emit("app-log", line);
}

#[cfg(test)]
mod tests {
    use super::civil_from_days;

    #[test]
    fn civil_from_days_matches_known_dates() {
        assert_eq!(civil_from_days(0), (1970, 1, 1));
        assert_eq!(civil_from_days(11_016), (2000, 2, 29));
        assert_eq!(civil_from_days(20_801), (2026, 12, 14));
    }
}
