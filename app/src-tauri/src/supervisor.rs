use command_group::GroupChild;
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tauri::{AppHandle, Emitter};

pub struct SidecarSupervisor {
    child: Arc<Mutex<Option<GroupChild>>>,
    status: Arc<Mutex<SidecarStatus>>,
}

#[derive(Clone, Debug, PartialEq)]
pub enum SidecarStatus {
    Starting,
    Running,
    Crashed { code: Option<i32> },
    Shutdown,
}

impl SidecarSupervisor {
    pub fn new(child: Arc<Mutex<Option<GroupChild>>>) -> Self {
        Self {
            child,
            status: Arc::new(Mutex::new(SidecarStatus::Starting)),
        }
    }

    pub fn spawn_watcher(&self, app: AppHandle) {
        let child_arc = self.child.clone();
        let status_arc = self.status.clone();
        
        std::thread::spawn(move || loop {
            std::thread::sleep(Duration::from_millis(500));

            {
                let status = status_arc.lock().unwrap_or_else(|e| e.into_inner());
                // Stop watching once we've already observed Shutdown or Crashed.
                // Keep watching during Starting so hard import-time crashes surface immediately.
                if *status == SidecarStatus::Shutdown { break; }
                if matches!(*status, SidecarStatus::Crashed { .. }) { break; }
            }

            let mut guard = child_arc.lock().unwrap_or_else(|e| e.into_inner());
            if let Some(child) = guard.as_mut() {
                match child.try_wait() {
                    Ok(Some(exit)) => {
                        let code = exit.code();
                        *status_arc.lock().unwrap_or_else(|e| e.into_inner()) = SidecarStatus::Crashed { code };
                        let _ = app.emit("trinity-log", format!(">> [VOXIS] Engine exited (code {})", code.unwrap_or(-1)));
                        let _ = app.emit("sidecar-crashed", code);
                        break;
                    }
                    Ok(None) => continue, // still running
                    Err(_) => break,
                }
            } else {
                break;
            }
        });
    }

    pub fn spawn_http_health_check(&self, app: AppHandle, port: u16) {
        let status_arc = self.status.clone();
        let child_arc = self.child.clone();
        let timeout = Duration::from_secs(5);

        // Trinity loads multi-GB models (DiffHierVC, VoiceRestore, AudioSR, DFN, MSS-ONNX).
        // First boot on a cold disk can take 60–180s. We therefore separate two phases:
        //   1. Startup phase  — no strict timeout; allow up to STARTUP_MAX_FAILURES consecutive
        //      misses (~6 minutes). The process-exit watcher still catches hard crashes.
        //   2. Zombie phase   — after the first successful /health, treat 3 consecutive misses
        //      as a hung process and kill it.
        const STARTUP_GRACE_SECS: u64 = 15;
        const POLL_INTERVAL_SECS: u64 = 3;
        const STARTUP_MAX_FAILURES: u32 = 120; // 120 * 3s = 6 minutes of slow boot allowed
        const ZOMBIE_MAX_FAILURES: u32 = 3;

        std::thread::spawn(move || {
            let client = reqwest::blocking::Client::builder().timeout(timeout).build().unwrap_or_else(|_| reqwest::blocking::Client::new());
            let mut failures: u32 = 0;
            let mut ever_healthy = false;

            // Grace period for Python interpreter + initial imports.
            std::thread::sleep(Duration::from_secs(STARTUP_GRACE_SECS));

            loop {
                std::thread::sleep(Duration::from_secs(POLL_INTERVAL_SECS));

                {
                    let status = status_arc.lock().unwrap_or_else(|e| e.into_inner());
                    if matches!(*status, SidecarStatus::Shutdown | SidecarStatus::Crashed { .. }) { break; }
                }

                let url = format!("http://127.0.0.1:{}/health", port);
                match client.get(&url).send() {
                    Ok(r) if r.status().is_success() => {
                        if !ever_healthy {
                            let _ = app.emit("trinity-log", ">> [VOXIS] Trinity engine online.");
                            ever_healthy = true;
                        }
                        failures = 0;
                        *status_arc.lock().unwrap_or_else(|e| e.into_inner()) = SidecarStatus::Running;
                    }
                    _ => failures += 1,
                }

                let limit = if ever_healthy { ZOMBIE_MAX_FAILURES } else { STARTUP_MAX_FAILURES };
                if failures >= limit {
                    let msg = if ever_healthy {
                        "[CRITICAL] Trinity Watchdog: engine hung (3+ consecutive checks). Aborting zombie process..."
                    } else {
                        "[CRITICAL] Trinity Watchdog: engine never became healthy within the boot window. Aborting..."
                    };
                    let _ = app.emit("trinity-log", msg);
                    *status_arc.lock().unwrap_or_else(|e| e.into_inner()) = SidecarStatus::Crashed { code: Some(-9) };
                    let _ = app.emit("sidecar-crashed", -9);

                    if let Some(child) = child_arc.lock().unwrap_or_else(|e| e.into_inner()).as_mut() {
                        let _ = child.kill();
                    }
                    break;
                }
            }
        });
    }
}
