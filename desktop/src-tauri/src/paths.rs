//! Filesystem locations used by the app and the bundled server.

use std::path::{Path, PathBuf};

use tauri::{AppHandle, Manager};

/// Removes Windows extended-length verbatim path prefix (`\\?\`) so `cmd.exe`
/// and Elixir release `.bat` scripts can resolve paths cleanly.
pub(crate) fn normalize_path(path: &Path) -> PathBuf {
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

pub(crate) fn resolve_log_dir(app: &AppHandle) -> PathBuf {
    if let Ok(doc_dir) = app.path().document_dir() {
        return normalize_path(&doc_dir.join("BeamPop").join("logs"));
    }
    if let Ok(data_dir) = app.path().app_local_data_dir() {
        return normalize_path(&data_dir.join("logs"));
    }
    normalize_path(&std::env::temp_dir().join("beampop-logs"))
}

pub(crate) fn resolve_release_tmp_dir(app: &AppHandle) -> PathBuf {
    if let Ok(data_dir) = app.path().app_local_data_dir() {
        return normalize_path(&data_dir.join("release-tmp"));
    }
    normalize_path(&std::env::temp_dir().join("beampop-release-tmp"))
}
