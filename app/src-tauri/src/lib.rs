// VOXIS V4.0.0 DENSE — Trinity V8.2 Tauri Host
// Copyright © 2026 Glass Stone LLC. All Rights Reserved.
// CEO: Gabriel B. Rodriguez

mod license;
mod supervisor;

use std::path::{Path, PathBuf};
use std::process::Command as StdCommand;
use std::sync::Mutex;
use tauri::{Emitter, Manager, State};

use command_group::GroupChild;
use std::sync::Arc;

// ── App State ─────────────────────────────────────────────────────────────

struct AppState {
    active_child: Mutex<Option<Arc<Mutex<Option<GroupChild>>>>>,
}

// ── Helpers ───────────────────────────────────────────────────────────────

fn home_dir() -> PathBuf {
    dirs::home_dir().unwrap_or_else(|| PathBuf::from("/tmp"))
}

fn restored_dir() -> PathBuf {
    home_dir().join("Music").join("Voxis Restored")
}

fn derive_output_path(file_path: &str, format: &str) -> String {
    let path = Path::new(file_path);
    let stem = path
        .file_stem()
        .unwrap_or(std::ffi::OsStr::new("audio"))
        .to_string_lossy();
    let out_ext = match format {
        "FLAC" => "flac",
        "MP3" => "mp3",
        _ => "wav",
    };
    let dir = restored_dir();
    let _ = std::fs::create_dir_all(&dir);

    let base = dir.join(format!("{}_voxis_mastered.{}", stem, out_ext));
    if !base.exists() {
        return base.to_string_lossy().to_string();
    }

    let mut collision = 1u32;
    loop {
        let candidate = dir.join(format!(
            "{}_voxis_mastered_{}.{}",
            stem, collision, out_ext
        ));
        if !candidate.exists() {
            return candidate.to_string_lossy().to_string();
        }
        collision += 1;
    }
}

/// Stderr lines matching these patterns are suppressed (noisy but harmless)
const STDERR_SUPPRESS: &[&str] = &[
    "FutureWarning",
    "torch.cuda.amp.autocast",
    "torch.amp.autocast",
    "torch.nn.utils.weight_norm",
    "WeightNorm.apply",
    "rotary_embedding_torch",
    "warnings.warn",
    "% |",
    "it/s]",
    "it, ",
    "the following arguments are required",
];

fn is_suppressed(line: &str) -> bool {
    STDERR_SUPPRESS.iter().any(|pat| line.contains(pat))
}

// ── Commands ──────────────────────────────────────────────────────────────

#[tauri::command]
async fn run_trinity_engine(
    app: tauri::AppHandle,
    state: State<'_, AppState>,
    file_path: String,
    mode: String,
    stereo_width: f64,
    output_format: String,
    ram_limit: Option<u32>,
    denoise_steps: Option<u32>,
    denoise_strength: Option<f64>,
) -> Result<String, String> {
    // Guard: reject if already processing
    {
        let guard = state.active_child.lock().map_err(|e| e.to_string())?;
        if guard.is_some() {
            return Err("Engine is already running. Wait for the current job to finish.".to_string());
        }
    }

    // Validate inputs
    let safe_mode = if mode == "EXTREME" { "EXTREME" } else { "HIGH" };
    let safe_format = match output_format.as_str() {
        "WAV" | "FLAC" | "MP3" => output_format.as_str(),
        _ => "WAV",
    };
    let safe_width = stereo_width.clamp(0.0, 1.0);
    let safe_ram = ram_limit.unwrap_or(75).clamp(25, 100);
    let safe_cfg = denoise_strength.unwrap_or(0.55).clamp(0.1, 1.0);
    let safe_steps = denoise_steps.unwrap_or(32).clamp(8, 256);

    // Derive output path (~/Music/Voxis Restored/)
    let needs_mp3 = safe_format == "MP3";
    let engine_format = if needs_mp3 { "WAV" } else { safe_format };
    let out_path = derive_output_path(&file_path, safe_format);
    let engine_out_path = if needs_mp3 {
        out_path.replace(".mp3", ".wav")
    } else {
        out_path.clone()
    };

    let port = 9999;
    let mut args = vec![
        "--input".to_string(),
        file_path.clone(),
        "--output".to_string(),
        engine_out_path.clone(),
        "--stereo-width".to_string(),
        format!("{:.2}", safe_width),
        "--format".to_string(),
        engine_format.to_string(),
        "--ram-limit".to_string(),
        safe_ram.to_string(),
        "--denoise-steps".to_string(),
        safe_steps.to_string(),
        "--denoise-strength".to_string(),
        format!("{:.2}", safe_cfg),
    ];
    if safe_mode == "EXTREME" {
        args.push("--extreme".to_string());
    }

    println!(
        "[VOXIS] Trinity V8.2 | file={} mode={} width={:.2} fmt={} steps={} str={:.2}",
        file_path, safe_mode, safe_width, safe_format, safe_steps, safe_cfg
    );

    let _ = app.emit(
        "trinity-log",
        ">> [VOXIS] Trinity V8.2 Engine starting...".to_string(),
    );

    let system_path = std::env::var("PATH").unwrap_or_default();
    let extended_path = format!(
        "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:{}",
        system_path
    );

    // Resolve sidecar path manually
    let sidecar_name = if cfg!(target_os = "windows") {
        "trinity_v8_core.exe"
    } else {
        "trinity_v8_core"
    };

    // Note: To robustly resolve sidecar paths, we should dynamically get it, but 
    // Tauri resolves it via app.path().resource_dir().
    // Actually, tauri_plugin_shell resolves it exactly. Since we don't have its 
    // internal resolution, we will use `app.shell().sidecar()` just to GET the Command, 
    // then export it to std::process::Command? No, it's not possible.
    // Let's resolve sidecar path manually:
    // It's usually alongside the binary or in Resources on mac.
    let exe_dir = std::env::current_exe()
        .ok()
        .and_then(|p| p.parent().map(|parent| parent.to_path_buf()))
        .unwrap_or_else(|| PathBuf::from("."));
    // Resolve the sidecar across the known install layouts:
    //   1. alongside the app binary (Tauri externalBin staging / dev)
    //   2. the bundled Resources dir (packaged macOS .app / Windows)
    //   3. ~/.voxis/bin (side-loaded engine)
    // If none exist, fail fast with an actionable message instead of spawning a
    // non-existent path and surfacing a cryptic OS error later.
    let resource_dir = app.path().resource_dir().unwrap_or_else(|_| PathBuf::from("."));
    let candidates = [
        exe_dir.join(sidecar_name),
        resource_dir.join(sidecar_name),
        home_dir().join(".voxis").join("bin").join(sidecar_name),
    ];
    let target_bin = match candidates.iter().find(|p| p.exists()) {
        Some(p) => p.clone(),
        None => {
            let searched = candidates
                .iter()
                .map(|p| p.display().to_string())
                .collect::<Vec<_>>()
                .join(", ");
            let msg = format!(
                "Trinity engine binary '{}' was not found. Searched: {}. \
                 Reinstall Voxis or rebuild the sidecar (see build_scripts/).",
                sidecar_name, searched
            );
            let _ = app.emit("trinity-log", format!(">> [ERROR] {}", msg));
            return Err(msg);
        }
    };

    // Probe binary capabilities — older packaged builds may not accept --health-port.
    // Run `<binary> --help` and grep for the flag so we can be forward/backward compatible.
    let supports_health_port = {
        let help = StdCommand::new(&target_bin)
            .arg("--help")
            .env("PATH", &extended_path)
            .output();
        match help {
            Ok(out) => {
                let combined = format!(
                    "{}{}",
                    String::from_utf8_lossy(&out.stdout),
                    String::from_utf8_lossy(&out.stderr)
                );
                combined.contains("--health-port")
            }
            Err(_) => false,
        }
    };
    if supports_health_port {
        args.push("--health-port".to_string());
        args.push(port.to_string());
    } else {
        let _ = app.emit(
            "trinity-log",
            ">> [VOXIS] (Compatibility) Trinity engine predates health-port API. Using process-exit supervision only.".to_string(),
        );
    }

    use command_group::CommandGroup;
    use std::process::Stdio;
    use std::io::{BufRead, BufReader};
    use std::sync::Arc;

    let mut command = StdCommand::new(&target_bin);
    command.args(&args)
        .envs([
            // MPS (Apple Silicon GPU):
            //   - ENABLE_MPS_FALLBACK=1: unimplemented ops fall back to CPU instead of hard-erroring.
            //   - HIGH/LOW_WATERMARK_RATIO=0.0: disables PyTorch's preemptive OOM-guard kill.
            //     Without this, MPS will SIGKILL the process as soon as it thinks memory is tight,
            //     even if the OS could page. This is the main cause of stage-5 crashes on 32GB Macs.
            ("PYTORCH_ENABLE_MPS_FALLBACK", "1"),
            ("PYTORCH_MPS_HIGH_WATERMARK_RATIO", "0.0"),
            ("PYTORCH_MPS_LOW_WATERMARK_RATIO", "0.0"),
            // Python:
            ("PYTHONUNBUFFERED", "1"),
            ("PYTHONFAULTHANDLER", "1"),
            // HuggingFace cache: silence DEBUG urllib3 noise, keep telemetry off, no progress bars.
            // (Leaving HF_HUB_OFFLINE unset so first-run still works — cache hits are free HEAD requests.)
            ("HF_HUB_DISABLE_TELEMETRY", "1"),
            ("HF_HUB_DISABLE_PROGRESS_BARS", "1"),
            ("TRANSFORMERS_VERBOSITY", "error"),
            ("TRANSFORMERS_NO_ADVISORY_WARNINGS", "1"),
            ("TOKENIZERS_PARALLELISM", "false"),
            ("PATH", &extended_path),
        ])
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());

    let mut child = command.group_spawn()
        .map_err(|e| format!("Failed to launch Trinity Engine: {}", e))?;

    let stdout = child.inner().stdout.take().ok_or("Failed to capture stdout")?;
    let stderr = child.inner().stderr.take().ok_or("Failed to capture stderr")?;

    let child_arc = Arc::new(Mutex::new(Some(child)));
    let supervisor = supervisor::SidecarSupervisor::new(child_arc.clone());
    
    // Store child for cancellation
    {
        let mut guard = state.active_child.lock().map_err(|e| e.to_string())?;
        *guard = Some(child_arc.clone());
    }
    
    supervisor.spawn_watcher(app.clone());
    if supports_health_port {
        supervisor.spawn_http_health_check(app.clone(), port as u16);
    }

    // Persistent log file: mirror stdout+stderr to ~/.voxis/logs/trinity.log so failed
    // runs can be diagnosed after the fact. The UI still receives the same lines via
    // the `trinity-log` event stream; this just adds durability for post-mortem debugging.
    let log_path = home_dir().join(".voxis").join("logs").join("trinity.log");
    if let Some(parent) = log_path.parent() { let _ = std::fs::create_dir_all(parent); }
    let log_file = std::sync::Arc::new(std::sync::Mutex::new(
        std::fs::OpenOptions::new()
            .create(true)
            .append(true)
            .open(&log_path)
            .ok()
    ));
    {
        use std::io::Write as _;
        if let Ok(mut guard) = log_file.lock() {
            if let Some(f) = guard.as_mut() {
                // Use seconds-since-epoch — chrono isn't a dep and this is enough for post-mortem.
                let ts = std::time::SystemTime::now()
                    .duration_since(std::time::UNIX_EPOCH)
                    .map(|d| d.as_secs())
                    .unwrap_or(0);
                let _ = writeln!(f, "\n===== ts={} ===== RUN START =====", ts);
                let _ = writeln!(f, "input={} out={} mode={} fmt={} ram={} steps={} cfg={:.2}",
                    file_path, engine_out_path, safe_mode, safe_format, safe_ram, safe_steps, safe_cfg);
            }
        }
    }

    let app_for_thread = app.clone();
    let log_file_out = log_file.clone();
    std::thread::spawn(move || {
        use std::io::Write as _;
        let out_reader = BufReader::new(stdout);
        for line in out_reader.lines().flatten() {
            let msg = line.trim().to_string();
            if !msg.is_empty() {
                let _ = app_for_thread.emit("trinity-log", msg.clone());
                if let Ok(mut guard) = log_file_out.lock() {
                    if let Some(f) = guard.as_mut() {
                        let _ = writeln!(f, "{}", msg);
                    }
                }
            }
        }
    });

    let app_for_thread2 = app.clone();
    let log_file_err = log_file.clone();
    std::thread::spawn(move || {
        use std::io::Write as _;
        let err_reader = BufReader::new(stderr);
        for line in err_reader.lines().flatten() {
            let msg = line.trim().to_string();
            if msg.is_empty() { continue; }
            // Always write to file so we can see suppressed noise during post-mortem.
            if let Ok(mut guard) = log_file_err.lock() {
                if let Some(f) = guard.as_mut() {
                    let _ = writeln!(f, "[STDERR] {}", msg);
                }
            }
            if !is_suppressed(&msg) {
                let _ = app_for_thread2.emit("trinity-log", format!("[STDERR] {}", msg));
            }
        }
    });

    // Wait for the engine to exit WITHOUT pinning a Tokio worker for the whole
    // (multi-minute) job. The blocking poll runs on a dedicated blocking thread,
    // keeping the async runtime free to service cancellation and other commands.
    let wait_child = child_arc.clone();
    let exit_code = tokio::task::spawn_blocking(move || {
        loop {
            std::thread::sleep(std::time::Duration::from_millis(300));
            let mut guard = wait_child.lock().unwrap_or_else(|e| e.into_inner());
            if let Some(child_mut) = guard.as_mut() {
                if let Ok(Some(status)) = child_mut.try_wait() {
                    return status.code();
                }
            } else {
                // Cancelled (child taken by cancel_engine)
                return Some(-9);
            }
        }
    })
    .await
    .unwrap_or(Some(-1));

    // Clear active child
    {
        let mut guard = state.active_child.lock().map_err(|e| e.to_string())?;
        *guard = None;
    }

    match exit_code {
        Some(0) => {
            // Post-process: WAV → MP3 if requested
            if needs_mp3 && Path::new(&engine_out_path).exists() {
                let _ = app.emit(
                    "trinity-log",
                    ">> [VOXIS] Converting to MP3 (320kbps)...".to_string(),
                );

                // The macOS UI bundle runs with a severely truncated PATH,
                // so we must inject `extended_path` for `ffmpeg` to resolve correctly.
                let system_path = std::env::var("PATH").unwrap_or_default();
                let extended_path = format!(
                    "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:{}",
                    system_path
                );

                let ffmpeg_result = StdCommand::new("ffmpeg")
                    .env("PATH", extended_path)
                    .args([
                        "-y",
                        "-hide_banner",
                        "-loglevel",
                        "error",
                        "-i",
                        &engine_out_path,
                        "-c:a",
                        "libmp3lame",
                        "-b:a",
                        "320k",
                        "-q:a",
                        "0",
                        &out_path,
                    ])
                    .output();

                match ffmpeg_result {
                    Ok(output) if output.status.success() => {
                        let _ = std::fs::remove_file(&engine_out_path);
                        let _ = app.emit(
                            "trinity-log",
                            ">> [VOXIS] MP3 export complete.".to_string(),
                        );
                        let _ = app.emit("trinity-done", out_path.clone());
                        Ok(out_path)
                    }
                    _ => {
                        let _ = app.emit(
                            "trinity-log",
                            "[WARN] MP3 conversion failed — returning WAV.".to_string(),
                        );
                        let _ = app.emit("trinity-done", engine_out_path.clone());
                        Ok(engine_out_path)
                    }
                }
            } else {
                let _ = app.emit("trinity-done", out_path.clone());
                Ok(out_path)
            }
        }
        Some(code) => Err(format!(
            "Trinity Engine exited with code {}. Check the activity log.",
            code
        )),
        None => Err(
            "Trinity Engine was killed by the OS (exit code None = terminated by signal). \
             This is almost always macOS/Linux OOM — the pipeline ran out of RAM while a neural \
             model was loaded. Try: (1) lower the RAM limit (Settings → RAM%), \
             (2) close other apps, or (3) pick a lighter mode (HIGH or FAST instead of EXTREME).".to_string()
        ),
    }
}

#[tauri::command]
async fn cancel_engine(state: State<'_, AppState>) -> Result<(), String> {
    let mut guard = state.active_child.lock().map_err(|e| e.to_string())?;
    if let Some(arc) = guard.take() {
        if let Some(mut child) = arc.lock().unwrap_or_else(|e| e.into_inner()).take() {
            let _ = child.kill();
        }
    }
    Ok(())
}

#[tauri::command]
fn get_version() -> String {
    // Embed the real crate version (from Cargo.toml) so the About panel and
    // updater never drift from the shipped build.
    format!(
        "VOXIS {} DENSE | Trinity V8.2 | Glass Stone LLC © 2026",
        env!("CARGO_PKG_VERSION")
    )
}

#[tauri::command]
async fn open_file_dialog(app: tauri::AppHandle) -> Result<Option<String>, String> {
    use tauri_plugin_dialog::DialogExt;

    let file = app
        .dialog()
        .file()
        .add_filter(
            "Voice & Audio Files",
            &[
                "wav", "mp3", "flac", "aac", "ogg", "m4a", "aiff", "mp4", "mov", "mkv", "avi",
            ],
        )
        .blocking_pick_file();

    Ok(file.map(|f| f.to_string()))
}

#[tauri::command]
async fn save_file_dialog(
    app: tauri::AppHandle,
    default_name: String,
    ext: String,
) -> Result<Option<String>, String> {
    use tauri_plugin_dialog::DialogExt;

    let safe_ext = match ext.as_str() {
        "wav" | "flac" | "mp3" => ext.as_str(),
        _ => "wav",
    };
    let format_name = match safe_ext {
        "wav" => "WAV Audio",
        "flac" => "FLAC Audio",
        "mp3" => "MP3 Audio",
        _ => "Audio",
    };

    let music_dir = home_dir().join("Music");

    let file = app
        .dialog()
        .file()
        .add_filter(format_name, &[safe_ext])
        .add_filter("All Files", &["*"])
        .set_file_name(&default_name)
        .set_directory(&music_dir)
        .blocking_save_file();

    Ok(file.map(|f| f.to_string()))
}

#[tauri::command]
async fn copy_file(src: String, dest: String) -> Result<(), String> {
    std::fs::copy(&src, &dest)
        .map(|_| ())
        .map_err(|e| format!("Copy failed: {}", e))
}

#[tauri::command]
async fn reveal_in_folder(path: String) -> Result<(), String> {
    #[cfg(target_os = "macos")]
    {
        StdCommand::new("open")
            .args(["-R", &path])
            .spawn()
            .map_err(|e| e.to_string())?;
    }
    #[cfg(target_os = "windows")]
    {
        StdCommand::new("explorer")
            .args(["/select,", &path])
            .spawn()
            .map_err(|e| e.to_string())?;
    }
    #[cfg(target_os = "linux")]
    {
        StdCommand::new("xdg-open")
            .arg(Path::new(&path).parent().unwrap_or(Path::new("/")))
            .spawn()
            .map_err(|e| e.to_string())?;
    }
    Ok(())
}

#[tauri::command]
async fn open_file_native(path: String) -> Result<(), String> {
    open::that(&path).map_err(|e| format!("Failed to open file: {}", e))
}

// ── License Commands ──────────────────────────────────────────────────────

#[tauri::command]
fn license_fingerprint() -> String {
    license::get_machine_fingerprint()
}

#[tauri::command]
async fn license_activate(key: String, email: String) -> Result<license::ActivateResult, String> {
    Ok(license::activate_license(&key, &email).await)
}

#[tauri::command]
async fn license_validate() -> Result<license::LicenseStatus, String> {
    Ok(license::validate_license().await)
}

#[tauri::command]
async fn license_deactivate() -> Result<(), String> {
    license::deactivate_license().await;
    Ok(())
}

// ── Entry Point ───────────────────────────────────────────────────────────

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .plugin(tauri_plugin_fs::init())
        .plugin(tauri_plugin_shell::init())
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_opener::init())
        .plugin(tauri_plugin_updater::Builder::new().build())
        .plugin(tauri_plugin_process::init())
        .manage(AppState {
            active_child: Mutex::new(None),
        })
        .invoke_handler(tauri::generate_handler![
            run_trinity_engine,
            cancel_engine,
            get_version,
            open_file_dialog,
            save_file_dialog,
            copy_file,
            reveal_in_folder,
            open_file_native,
            license_fingerprint,
            license_activate,
            license_validate,
            license_deactivate,
        ])
        .run(tauri::generate_context!())
        .expect("Error initializing Voxis 4.0 DENSE");
}
