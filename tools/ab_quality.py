#!/usr/bin/env python3
"""
VOXIS A/B speed-vs-quality benchmark.

Runs the Trinity engine on a set of test clips once per configuration
(current defaults vs. faster candidate settings), times each run, and
measures how far each candidate's output is from the default output.

Because diffusion on some devices is not bit-for-bit repeatable even with a
fixed seed, the default settings are run twice. The difference between those
two runs is the "noise floor". A candidate passes only if it is no further
from the default output than (floor x --tolerance), so a pass means "you
would not be able to tell this apart from simply running the default again".

Every output WAV is kept so you can also listen to them side by side.

Usage (from the VOXIS repo root, in the engine's Python env):

    python tools/ab_quality.py --clips ../AUDIO-HONEY --limit 4 --clip-seconds 30

Needs: numpy, ffmpeg on PATH (both already required by VOXIS).
"""
import argparse
import json
import os
import shutil
import subprocess
import sys
import time

import numpy as np

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ENGINE_DIR = os.path.join(ROOT, "trinity_engine")
ENGINE = os.path.join(ENGINE_DIR, "trinity_core.py")
AUDIO_EXT = (".wav", ".mp3", ".m4a", ".flac", ".aac", ".ogg")

# name -> extra CLI flags. "baseline" and "baseline_repeat" must stay flagless.
CONFIGS = {
    "baseline":         [],
    "baseline_repeat":  [],
    "no_post_denoise":  ["--no-post-denoise"],
    "upscale_50":       ["--upscale-steps", "50"],
    "upscale_70":       ["--upscale-steps", "70"],
    "denoise_16":       ["--denoise-steps", "16"],
    "no_post+up_70":    ["--no-post-denoise", "--upscale-steps", "70"],
}

SR = 48000


# ── audio helpers ───────────────────────────────────────────────────────────

def ffmpeg_trim(src, dst, seconds):
    cmd = ["ffmpeg", "-y", "-v", "error", "-i", src]
    if seconds:
        cmd += ["-t", str(seconds)]
    cmd += ["-c:a", "pcm_s16le", dst]
    subprocess.run(cmd, check=True)


def load_mono(path):
    """Decode any file to mono float32 @ 48 kHz via ffmpeg."""
    raw = subprocess.run(
        ["ffmpeg", "-v", "error", "-i", path, "-f", "f32le", "-ac", "1", "-ar", str(SR), "-"],
        check=True, capture_output=True,
    ).stdout
    return np.frombuffer(raw, dtype=np.float32).copy()


def _stft_mag(x, n_fft, hop):
    if len(x) < n_fft:
        x = np.pad(x, (0, n_fft - len(x)))
    win = np.hanning(n_fft).astype(np.float32)
    frames = 1 + (len(x) - n_fft) // hop
    idx = np.arange(n_fft)[None, :] + hop * np.arange(frames)[:, None]
    return np.abs(np.fft.rfft(x[idx] * win, axis=1))


def compare(ref, test):
    """Distance of `test` from `ref`. Lower = closer."""
    n = min(len(ref), len(test))
    ref, test = ref[:n], test[:n]
    eps = 1e-8

    # multi-resolution log-spectral distance (dB)
    lsd = []
    for n_fft in (512, 2048, 8192):
        R = _stft_mag(ref, n_fft, n_fft // 4)
        T = _stft_mag(test, n_fft, n_fft // 4)
        # floor both at -80 dB below the reference peak so near-silent bins
        # (dither, quantisation) don't dominate the distance
        fl = R.max() * 1e-4 + eps
        d = 20 * np.log10(np.maximum(T, fl) / np.maximum(R, fl))
        lsd.append(float(np.mean(np.sqrt(np.mean(d ** 2, axis=1)))))

    # waveform SNR of test vs ref (dB) — strict, phase-sensitive
    noise = np.sum((ref - test) ** 2) + eps
    snr = float(10 * np.log10(np.sum(ref ** 2) / noise + eps))

    # loudness difference (dB RMS)
    rms = lambda v: 20 * np.log10(np.sqrt(np.mean(v ** 2)) + eps)
    loud = float(rms(test) - rms(ref))

    # high-band (> 8 kHz) energy difference (dB) — does bandwidth extension still happen?
    R = _stft_mag(ref, 4096, 1024)
    T = _stft_mag(test, 4096, 1024)
    hb = int(8000 / (SR / 4096))
    hi = float(10 * np.log10((np.sum(T[:, hb:] ** 2) + eps) / (np.sum(R[:, hb:] ** 2) + eps)))

    return {"lsd_db": round(float(np.mean(lsd)), 3), "snr_db": round(snr, 2),
            "loudness_diff_db": round(loud, 2), "highband_diff_db": round(hi, 2)}


# ── engine runner ───────────────────────────────────────────────────────────

def run_engine(python, clip, out_wav, flags, log_path):
    cmd = [python, ENGINE, "--input", clip, "--output", out_wav] + flags
    t0 = time.perf_counter()
    with open(log_path, "w") as log:
        rc = subprocess.run(cmd, cwd=ENGINE_DIR, stdout=log, stderr=subprocess.STDOUT).returncode
    return rc, time.perf_counter() - t0


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--clips", required=True, help="Folder of test audio (e.g. AUDIO-HONEY)")
    ap.add_argument("--out", default="ab_results", help="Where outputs and the report go")
    ap.add_argument("--limit", type=int, default=4, help="Max number of clips")
    ap.add_argument("--clip-seconds", type=float, default=30, help="Trim each clip (0 = full length)")
    ap.add_argument("--configs", default=",".join(CONFIGS), help="Comma-separated config names")
    ap.add_argument("--tolerance", type=float, default=1.25,
                    help="Pass if candidate LSD <= max(noise floor x tolerance, --min-lsd)")
    ap.add_argument("--min-lsd", type=float, default=0.5,
                    help="Floor for the pass threshold in dB, for when repeats are bit-identical")
    ap.add_argument("--python", default=sys.executable, help="Python that runs the engine")
    args = ap.parse_args()
    # the engine runs with cwd=trinity_engine, so every path handed to it must be absolute
    args.clips, args.out = os.path.abspath(args.clips), os.path.abspath(args.out)

    if not shutil.which("ffmpeg"):
        sys.exit("ffmpeg not found on PATH")
    names = [c.strip() for c in args.configs.split(",") if c.strip()]
    for must in ("baseline", "baseline_repeat"):
        if must not in names:
            names.insert(0 if must == "baseline" else 1, must)
    unknown = [n for n in names if n not in CONFIGS]
    if unknown:
        sys.exit(f"unknown configs: {unknown}")

    clips = sorted(f for f in os.listdir(args.clips) if f.lower().endswith(AUDIO_EXT))[: args.limit]
    if not clips:
        sys.exit(f"no audio files in {args.clips}")
    os.makedirs(args.out, exist_ok=True)

    results = {}
    for ci, name in enumerate(clips):
        tag = f"clip{ci:02d}"
        cdir = os.path.join(args.out, tag)
        os.makedirs(cdir, exist_ok=True)
        src = os.path.join(cdir, "input.wav")
        ffmpeg_trim(os.path.join(args.clips, name), src, args.clip_seconds)
        results[tag] = {"file": name, "runs": {}}
        for cfg in names:
            out_wav = os.path.join(cdir, f"{cfg}.wav")
            print(f"[{tag}] {cfg} … ", end="", flush=True)
            rc, secs = run_engine(args.python, src, out_wav, CONFIGS[cfg], os.path.join(cdir, f"{cfg}.log"))
            ok = rc == 0 and os.path.exists(out_wav)
            print(f"{secs:.1f}s" + ("" if ok else f"  FAILED (rc={rc}, see {cfg}.log)"))
            results[tag]["runs"][cfg] = {"seconds": round(secs, 1), "ok": ok}

        runs = results[tag]["runs"]
        if not runs["baseline"]["ok"]:
            continue
        ref = load_mono(os.path.join(cdir, "baseline.wav"))
        for cfg in names[1:]:
            if runs[cfg]["ok"]:
                runs[cfg]["vs_baseline"] = compare(ref, load_mono(os.path.join(cdir, f"{cfg}.wav")))

    # ── summary ─────────────────────────────────────────────────────────────
    summary = {}
    for cfg in names:
        secs, lsd, snr, hi = [], [], [], []
        for r in results.values():
            run = r["runs"].get(cfg, {})
            if not run.get("ok"):
                continue
            secs.append(run["seconds"])
            if "vs_baseline" in run:
                lsd.append(run["vs_baseline"]["lsd_db"])
                snr.append(run["vs_baseline"]["snr_db"])
                hi.append(run["vs_baseline"]["highband_diff_db"])
        summary[cfg] = {
            "avg_seconds": round(float(np.mean(secs)), 1) if secs else None,
            "avg_lsd_db": round(float(np.mean(lsd)), 3) if lsd else None,
            "avg_snr_db": round(float(np.mean(snr)), 2) if snr else None,
            "avg_highband_diff_db": round(float(np.mean(hi)), 2) if hi else None,
        }

    base_t = summary["baseline"]["avg_seconds"]
    floor = summary["baseline_repeat"]["avg_lsd_db"] or 0.0
    threshold = max(floor * args.tolerance, args.min_lsd)
    lines = [
        "# VOXIS A/B speed vs quality",
        "",
        f"Clips: {len(clips)} from `{args.clips}`, {args.clip_seconds or 'full'} s each. "
        f"Noise floor (default vs. default re-run): {floor:.3f} dB LSD. Pass threshold: {threshold:.3f} dB.",
        "",
        "| Config | Avg time | Speed-up | LSD vs default (dB) | SNR vs default (dB) | High-band diff (dB) | Verdict |",
        "|---|---|---|---|---|---|---|",
    ]
    for cfg in names:
        s = summary[cfg]
        sp = f"{base_t / s['avg_seconds']:.2f}x" if base_t and s["avg_seconds"] else "—"
        if cfg == "baseline":
            verdict = "reference"
        elif cfg == "baseline_repeat":
            verdict = "noise floor"
        elif s["avg_lsd_db"] is None:
            verdict = "FAILED"
        else:
            verdict = "PASS" if s["avg_lsd_db"] <= threshold else "AUDIBLE? listen first"
        fmt = lambda v: "—" if v is None else str(v)
        lines.append(f"| {cfg} | {fmt(s['avg_seconds'])} s | {sp} | {fmt(s['avg_lsd_db'])} | "
                     f"{fmt(s['avg_snr_db'])} | {fmt(s['avg_highband_diff_db'])} | {verdict} |")
    lines += ["", "Outputs for listening are in each `clipNN/` folder (`baseline.wav` vs. `<config>.wav`)."]

    report = "\n".join(lines)
    with open(os.path.join(args.out, "report.md"), "w") as f:
        f.write(report + "\n")
    with open(os.path.join(args.out, "results.json"), "w") as f:
        json.dump({"clips": results, "summary": summary, "threshold_lsd_db": threshold}, f, indent=2)
    print("\n" + report)


if __name__ == "__main__":
    main()
