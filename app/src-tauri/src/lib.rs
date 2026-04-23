// VOXIS V4.0.0 DENSE — Trinity V8.2 Tauri Host
// Copyright © 2026 Glass Stone LLC. All Rights Reserved.
// CEO: Gabriel B. Rodriguez

mod license;
mod supervisor;

use std::path::{Path, PathBuf};
use std::process::Command as StdCommand;
use std::sync::Mutex;
use tauri::{Emitter, Manager, State};
use tauri_plugin_shell::process::{CommandChild, CommandEvent};
use tauri_plugin_shell::ShellExt;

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
    let exe_dir = std::env::current_exe().unwrap().parent().unwrap().to_path_buf();
    let m_path = exe_dir.join(sidecar_name);
    let mut target_bin = m_path;
    if !target_bin.exists() {
        let resource_dir = app.path().resource_dir().unwrap_or_else(|_| PathBuf::from("."));
        target_bin = resource_dir.join(sidecar_name);
    }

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

    let stdout = child.inner().stdout.take().unwrap();
    let stderr = child.inner().stderr.take().unwrap();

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

    // Wait for process to exit
    let exit_code;
    loop {
        std::thread::sleep(std::time::Duration::from_millis(500));
        let mut guard = child_arc.lock().unwrap();
        if let Some(child_mut) = guard.as_mut() {
            if let Ok(Some(status)) = child_mut.try_wait() {
                exit_code = status.code();
                break;
            }
        } else {
            // Cancelled
            exit_code = Some(-9);
            break;
        }
    }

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
        if let Some(mut child) = arc.lock().unwrap().take() {
            let _ = child.kill();
        }
    }
    Ok(())
}

#[tauri::command]
fn get_version() -> String {
    "VOXIS 4.0 DENSE | Trinity V8.2 | Glass Stone LLC © 2026".to_string()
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

// ── Model Management Commands ────────────────────────────────────────────

#[derive(serde::Serialize)]
struct ModelEntry {
    id: &'static str,
    name: &'static str,
    stage: &'static str,
    size_mb: u32,
    installed: bool,
    required: bool,
    description: &'static str,
}

#[derive(serde::Serialize)]
struct ModelCheckResponse {
    all_installed: bool,
    models: Vec<ModelEntry>,
    total_size_mb: u32,
    missing_size_mb: u32,
    models_dir: String,
}

fn check_hf_cache(base_dir: &Path, repo_id: &str) -> bool {
    let cache_name = format!("models--{}", repo_id.replace('/', "--"));
    let paths = [
        base_dir.join("huggingface").join("hub").join(&cache_name).join("snapshots"),
        base_dir.join("huggingface").join(&cache_name).join("snapshots")
    ];

    for snapshots_dir in paths {
        if snapshots_dir.is_dir() {
            if let Ok(entries) = std::fs::read_dir(snapshots_dir) {
                // Return true if any subdirectory (the hash) exists and contains files
                for entry in entries.flatten() {
                    if entry.path().is_dir() {
                        if let Ok(mut sub_entries) = std::fs::read_dir(entry.path()) {
                            if sub_entries.any(|_| true) {
                                return true;
                            }
                        }
                    }
                }
            }
        }
    }
    false
}

fn check_file(base_dir: &Path, subdir: &str, filename: &str) -> bool {
    base_dir.join(subdir).join(filename).exists()
}

/// Check which ML models are installed and which are missing.
/// Natively verified by traversing the local MacOS Bundle or generic Resources directory.
#[tauri::command]
async fn check_models(app: tauri::AppHandle) -> Result<String, String> {
    let resources_dir = app.path().resource_dir().unwrap_or_else(|_| PathBuf::from("."));
    let models_dir = resources_dir.join("models");

    let models_data = vec![
        ("gs_prism_bsroformer", "GS-PRISM (BS-RoFormer)", "SEPARATE", "model_bs_roformer_ep_317_sdr_12.9755.ckpt", "audio_separator", 610, "", "Band-Split RoFormer transformer for vocal isolation (SDR 12.97)"),
        ("gs_prism_bsroformer_yaml", "GS-PRISM Config", "SEPARATE", "model_bs_roformer_ep_317_sdr_12.9755.yaml", "audio_separator", 0, "", "BS-RoFormer model configuration YAML"),
        ("gs_refine_diffhier", "GS-REFINE (Diff-HierVC)", "REFINE", "model_diffhier.pth", "diff_hiervc", 70, "", "Hierarchical diffusion model for vocal refinement"),
        ("gs_refine_vocoder", "GS-REFINE Vocoder (BigvGAN 16kHz)", "REFINE", "voc_bigvgan.pth", "diff_hiervc", 592, "", "BigvGAN neural vocoder for Diff-HierVC (16kHz)"),
        ("gs_crystal_voicerestore", "GS-CRYSTAL (VoiceRestore)", "DENOISE", "pytorch_model.bin", "voicerestore", 1100, "jadechoghari/VoiceRestore", "Flow-matching transformer for voice restoration (301M params)"),
        ("gs_crystal_bigvgan", "GS-VOCODER (BigVGAN v2 24kHz)", "DENOISE", "bigvgan_generator.pt", "huggingface", 450, "nvidia/bigvgan_v2_24khz_100band_256x", "NVIDIA BigVGAN v2 vocoder for VoiceRestore output"),
        ("gs_ascend_audiosr", "GS-ASCEND (AudioSR Basic)", "UPSCALE", "pytorch_model.bin", "huggingface", 5800, "haoheliu/audiosr_basic", "Latent diffusion super-resolution (44.1kHz → 48kHz)"),
        ("xlsr_300m", "XLS-R-300M (Content Encoder)", "REFINE", "pytorch_model.bin", "huggingface", 1180, "facebook/wav2vec2-xls-r-300m", "Facebook XLS-R 300M frozen content encoder"),
    ];

    let mut total_size_mb = 0;
    let mut missing_size_mb = 0;
    let mut all_installed = true;
    let mut models_out = Vec::new();

    for (id, name, stage, filename, subdir, size_mb, repo_id, desc) in models_data {
        let is_hf = !repo_id.is_empty() && (subdir == "huggingface" || subdir == "voicerestore");
        let installed = if is_hf {
            check_hf_cache(&models_dir, repo_id)
                || check_hf_cache(&models_dir.join(subdir), repo_id) // check secondary path as well
                || check_file(&models_dir, subdir, filename)  // check direct path fallback
        } else {
            check_file(&models_dir, subdir, filename)
        };

        if !installed {
            all_installed = false;
            missing_size_mb += size_mb;
        }
        total_size_mb += size_mb;

        models_out.push(ModelEntry {
            id,
            name,
            stage,
            size_mb,
            installed,
            required: true,
            description: desc,
        });
    }

    let response = ModelCheckResponse {
        all_installed,
        models: models_out,
        total_size_mb,
        missing_size_mb,
        models_dir: models_dir.to_string_lossy().to_string(),
    };

    serde_json::to_string(&response).map_err(|e| format!("Serialization error: {}", e))
}

/// Verify all bundled ML models are present.
/// All models are hard-coded and bundled locally — no download required.
/// Delegates to check_models internally.
#[tauri::command]
async fn download_models(app: tauri::AppHandle, _state: State<'_, AppState>) -> Result<String, String> {
    // Models are bundled locally — just verify they exist
    check_models(app).await
}

/// Alias for check_models — models are bundled, no updates needed.
#[tauri::command]
async fn update_models(app: tauri::AppHandle, _state: State<'_, AppState>) -> Result<String, String> {
    check_models(app).await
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
            check_models,
            download_models,
            update_models,
            license_fingerprint,
            license_activate,
            license_validate,
            license_deactivate,
        ])
        .run(tauri::generate_context!())
        .expect("Error initializing Voxis 4.0 DENSE");
}
