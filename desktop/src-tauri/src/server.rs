//! Lifecycle of the bundled Elixir server: locating the release (or the
//! `mix run` dev fallback), spawning it, watching it, and shutting it down.

use std::collections::VecDeque;
use std::io::{BufRead, BufReader};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Mutex;
use std::time::{Duration, Instant};

use tauri::{AppHandle, Emitter, Manager};

use crate::app_log::log_app;
use crate::paths::{normalize_path, resolve_log_dir, resolve_release_tmp_dir};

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

pub(crate) const DEFAULT_SERVER_PORT: u16 = 4000;
pub(crate) const MAX_PORT_ATTEMPTS: u16 = 100;
pub(crate) const SERVER_WATCH_INTERVAL: Duration = Duration::from_secs(2);
/// Automatic restarts allowed within `AUTO_RESTART_WINDOW` before giving up
/// (a server that keeps crashing needs the user to look at the system log).
pub(crate) const MAX_AUTO_RESTARTS: usize = 3;
pub(crate) const AUTO_RESTART_WINDOW: Duration = Duration::from_secs(60);

pub(crate) struct ManagedServer {
    child: Child,
}

pub(crate) struct ServerState {
    server: Mutex<Option<ManagedServer>>,
    port: Mutex<u16>,
    /// Serialises stop/start sequences (user restart vs. automatic restart) so two
    /// servers are never spawned concurrently.
    lifecycle: Mutex<()>,
    /// Set once the app is quitting or updating: the watcher must not respawn.
    shutting_down: AtomicBool,
}

impl Drop for ServerState {
    fn drop(&mut self) {
        self.stop();
    }
}

impl ServerState {
    pub(crate) fn new() -> Self {
        Self {
            server: Mutex::new(None),
            port: Mutex::new(DEFAULT_SERVER_PORT),
            lifecycle: Mutex::new(()),
            shutting_down: AtomicBool::new(false),
        }
    }

    /// Stores the running server, terminating any server it replaces.
    pub(crate) fn set(&self, server: ManagedServer) {
        if let Ok(mut guard) = self.server.lock() {
            if let Some(mut previous) = guard.replace(server) {
                terminate_server_process(&mut previous.child);
            }
        }
    }

    pub(crate) fn set_port(&self, port: u16) {
        if let Ok(mut guard) = self.port.lock() {
            *guard = port;
        }
    }

    pub(crate) fn get_port(&self) -> u16 {
        self.port.lock().map(|g| *g).unwrap_or(DEFAULT_SERVER_PORT)
    }

    pub(crate) fn stop(&self) {
        if let Ok(mut guard) = self.server.lock() {
            if let Some(mut server) = guard.take() {
                terminate_server_process(&mut server.child);
            }
        }
    }

    /// Stops the server for good (quit / update): disables automatic restarts first.
    pub(crate) fn shutdown(&self) {
        self.shutting_down.store(true, Ordering::SeqCst);
        self.stop();
    }

    pub(crate) fn is_shutting_down(&self) -> bool {
        self.shutting_down.load(Ordering::SeqCst)
    }

    /// If the managed server process has exited on its own, removes it and returns
    /// a description of its exit status.
    pub(crate) fn take_if_exited(&self) -> Option<String> {
        let mut guard = self.server.lock().ok()?;
        let exited = match guard.as_mut()?.child.try_wait() {
            Ok(Some(status)) => status.to_string(),
            Ok(None) => return None,
            Err(err) => format!("unknown status ({err})"),
        };
        guard.take();
        Some(exited)
    }
}

/// Stops any running server and starts a fresh one, serialised with other restarts.
pub(crate) fn restart_managed_server(app: &AppHandle) -> bool {
    let state = app.state::<ServerState>();
    let _lifecycle = state.lifecycle.lock();
    if state.is_shutting_down() {
        return false;
    }
    state.stop();
    match start_elixir_server(app) {
        Some(server) => {
            state.set(server);
            true
        }
        None => false,
    }
}

/// Background watcher: restarts the Elixir server if it exits unexpectedly (crash,
/// killed by the OS, ...). Students' phones and the overlay reconnect on their own,
/// and the overlay re-pushes its saved config on reconnect.
pub(crate) fn spawn_server_watcher(app: AppHandle) {
    std::thread::spawn(move || {
        let mut recent_restarts: VecDeque<Instant> = VecDeque::new();
        loop {
            std::thread::sleep(SERVER_WATCH_INTERVAL);
            let state = app.state::<ServerState>();
            if state.is_shutting_down() {
                break;
            }

            let status = {
                let _lifecycle = state.lifecycle.lock();
                state.take_if_exited()
            };
            let Some(status) = status else { continue };

            if state.is_shutting_down() {
                break;
            }
            log_app(
                &app,
                "WARN",
                format!("Elixir server exited unexpectedly: {status}"),
            );

            let now = Instant::now();
            while recent_restarts
                .front()
                .is_some_and(|t| now.duration_since(*t) > AUTO_RESTART_WINDOW)
            {
                recent_restarts.pop_front();
            }
            if recent_restarts.len() >= MAX_AUTO_RESTARTS {
                log_app(
                    &app,
                    "ERROR",
                    format!(
                        "Server keeps exiting (already restarted {MAX_AUTO_RESTARTS} times within {}s); automatic restart paused. Use 'サーバー再起動' in the System tab.",
                        AUTO_RESTART_WINDOW.as_secs()
                    ),
                );
                continue;
            }

            recent_restarts.push_back(now);
            log_app(&app, "INFO", "Restarting Elixir server automatically...");
            if !restart_managed_server(&app) {
                log_app(&app, "ERROR", "Automatic server restart failed");
            }
        }
    });
}

pub(crate) fn terminate_server_process(child: &mut Child) {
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

pub(crate) fn find_available_port(start_port: u16) -> u16 {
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

pub(crate) fn release_bin_name() -> &'static str {
    #[cfg(target_os = "windows")]
    {
        "beampop.bat"
    }
    #[cfg(not(target_os = "windows"))]
    {
        "beampop"
    }
}

pub(crate) fn find_bundled_release_bin(app: &AppHandle) -> Option<PathBuf> {
    let bin_name = release_bin_name();

    if let Ok(raw_res_dir) = app.path().resource_dir() {
        let res_dir = normalize_path(&raw_res_dir);
        log_app(app, "INFO", format!("Resource dir: {}", res_dir.display()));

        let candidates = [
            res_dir
                .join("resources")
                .join("server")
                .join("bin")
                .join(bin_name),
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

pub(crate) fn find_dev_server_dir() -> Option<PathBuf> {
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

pub(crate) fn attach_output_loggers(app: &AppHandle, child: &mut Child) {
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

/// Builds a server command with the environment and stdio shared by the bundled
/// release and the `mix run` development fallback. On Unix the child gets its own
/// process group so shutdown can signal the release shell and every BEAM
/// descendant at once; on Windows no console window is opened.
pub(crate) fn server_command(program: &Path, cwd: &Path, log_dir: &Path, port: u16) -> Command {
    let mut cmd = Command::new(program);
    cmd.current_dir(cwd)
        .env("BEAMPOP_PORT", port.to_string())
        .env("BEAMPOP_PARENT_PID", std::process::id().to_string())
        .env("BEAMPOP_LOG_DIR", log_dir)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());

    #[cfg(target_os = "windows")]
    {
        cmd.creation_flags(CREATE_NO_WINDOW);
    }

    #[cfg(unix)]
    {
        cmd.process_group(0);
    }

    cmd
}

pub(crate) fn spawn_release(
    bin: &Path,
    log_dir: &Path,
    tmp_dir: &Path,
    port: u16,
) -> std::io::Result<Child> {
    let bin = normalize_path(bin);
    let release_root = bin
        .parent()
        .and_then(|p| p.parent())
        .map(normalize_path)
        .unwrap_or_else(|| normalize_path(log_dir));

    // On Windows the .bat is invoked directly (std::process::Command quotes .bat/.cmd
    // arguments safely via cmd.exe). Erlang distribution (epmd) is disabled so
    // firewalls/permissions never block local startup.
    server_command(&bin, &release_root, log_dir, port)
        .arg("start")
        .env("RELEASE_DISTRIBUTION", "none")
        .env("RELEASE_TMP", tmp_dir)
        .spawn()
}

pub(crate) fn spawn_dev_mix(
    server_dir: &Path,
    log_dir: &Path,
    port: u16,
) -> std::io::Result<Child> {
    let server_dir = normalize_path(server_dir);

    #[cfg(target_os = "windows")]
    let mut cmd = {
        let mut cmd = server_command(Path::new("cmd"), &server_dir, log_dir, port);
        cmd.args(["/C", "mix"]);
        cmd
    };

    #[cfg(not(target_os = "windows"))]
    let mut cmd = server_command(Path::new("mix"), &server_dir, log_dir, port);

    cmd.args(["run", "--no-halt"]).spawn()
}

pub(crate) fn start_elixir_server(app: &AppHandle) -> Option<ManagedServer> {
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
                return Some(ManagedServer { child });
            }
            Err(err) => {
                log_app(
                    app,
                    "ERROR",
                    format!("Failed to launch release binary ({}): {err}", bin.display()),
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
                return Some(ManagedServer { child });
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
