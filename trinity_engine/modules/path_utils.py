import os
import sys

def get_engine_base_dir():
    """Return a WRITABLE base directory for caches and temp files.
    When frozen (installed .app), the bundle is read-only on macOS, so we use ~/.voxis/.
    """
    if getattr(sys, 'frozen', False):
        writable = os.path.join(os.path.expanduser("~"), ".voxis")
        os.makedirs(writable, exist_ok=True)
        return writable
    else:
        return os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

def get_models_base():
    """
    Canonical models directory — all weights are pre-installed here.

    Search order (first existing directory wins):
      0. VOXIS_MODELS_DIR env var (explicit override)
      1. Tauri macOS bundle: Contents/Resources/models/
      2. Tauri Windows/Linux: models/ next to the sidecar binary
      3. Dev source tree: trinity_engine/dependencies/models/ (for Tauri dev mode)
      4. User home: ~/.voxis/dependencies/models/
    """
    # Explicit override — always wins
    env_override = os.environ.get("VOXIS_MODELS_DIR")
    if env_override and os.path.isdir(env_override):
        return env_override

    if getattr(sys, 'frozen', False):
        exe_dir = os.path.dirname(sys.executable)
        # macOS .app bundle: Contents/MacOS/../Resources/models/
        bundle_models = os.path.normpath(os.path.join(exe_dir, "..", "Resources", "models"))
        if os.path.isdir(bundle_models):
            return bundle_models
        # Windows / Linux: models/ directory next to binary
        local_models = os.path.join(exe_dir, "models")
        if os.path.isdir(local_models):
            return local_models
        # Dev mode (Tauri dev): sidecar sits in app/src-tauri/binaries/
        # Walk up to project root and check trinity_engine/dependencies/models/
        for ancestor in [
            os.path.normpath(os.path.join(exe_dir, "..", "..", "..", "trinity_engine", "dependencies", "models")),
            os.path.normpath(os.path.join(exe_dir, "..", "..", "trinity_engine", "dependencies", "models")),
        ]:
            if os.path.isdir(ancestor):
                return ancestor
        # CWD-relative (Tauri sets CWD to app/)
        cwd_models = os.path.normpath(os.path.join(os.getcwd(), "..", "trinity_engine", "dependencies", "models"))
        if os.path.isdir(cwd_models):
            return cwd_models
        # Fallback: user home
        return os.path.join(os.path.expanduser("~"), ".voxis", "dependencies", "models")
    else:
        return os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "dependencies", "models")


def download_file_with_debug(url: str, dest_path: str, name: str):
    """
    Offline Mode Enforced: Blocks JIT downloads.
    Models must be bundled with the application.
    """
    if os.path.exists(dest_path):
        print(f"[DEBUG] Model '{name}' verified at {dest_path}")
        return True

    if os.environ.get("VOXIS_ALLOW_JIT") != "1":
        print(f"[DEBUG] [ERROR] Model '{name}' missing. JIT download blocked by offline mode.")
        raise RuntimeError(f"Offline Mode Enforced: Cannot download '{name}' from {url}. Please reinstall the models bundle.")
        
    print(f"[DEBUG] Model '{name}' missing. Downloading JIT from: {url}")
    os.makedirs(os.path.dirname(dest_path), exist_ok=True)
    tmp_path = dest_path + ".downloading"
    
    import requests
    try:
        response = requests.get(url, stream=True, timeout=15)
        response.raise_for_status()
        
        total_size = int(response.headers.get('content-length', 0))
        downloaded = 0
        block_size = 1024 * 1024
        
        with open(tmp_path, 'wb') as file:
            for data in response.iter_content(block_size):
                file.write(data)
                downloaded += len(data)
                if total_size > 0:
                    percent = (downloaded / total_size) * 100
                    print(f"[DEBUG] '{name}' download progress: {percent:.1f}% ({downloaded/(1024*1024):.1f}MB)")
        
        os.rename(tmp_path, dest_path)
        print(f"[DEBUG] [SUCCESS] Downloaded '{name}' to {dest_path}")
        return True
    except Exception as e:
        print(f"[DEBUG] [ERROR] Failed to download '{name}': {e}")
        if os.path.exists(tmp_path):
            os.remove(tmp_path)
        return False


def snapshot_download_with_debug(repo_id: str, cache_dir: str, name: str):
    """
    Offline Mode Enforced: Blocks JIT downloads.
    Models must be bundled with the application.
    """
    import glob
    if glob.glob(os.path.join(cache_dir, "*")):
        print(f"[DEBUG] Repo '{name}' verified at {cache_dir}")
        return True

    if os.environ.get("VOXIS_ALLOW_JIT") != "1":
        print(f"[DEBUG] [ERROR] Repo '{name}' missing. JIT download blocked by offline mode.")
        raise RuntimeError(f"Offline Mode Enforced: Cannot sync HuggingFace repo '{repo_id}' for '{name}'. Please reinstall the models bundle.")
        
    try:
        from huggingface_hub import snapshot_download
    except ImportError:
        print(f"[DEBUG] [ERROR] huggingface_hub not installed. Cannot download '{name}' ({repo_id})")
        return False
        
    print(f"[DEBUG] Syncing HuggingFace repo '{repo_id}' for '{name}' to {cache_dir}...")
    os.makedirs(cache_dir, exist_ok=True)
    try:
        snapshot_download(
            repo_id=repo_id,
            cache_dir=cache_dir,
            local_files_only=False
        )
        print(f"[DEBUG] [SUCCESS] Synced HuggingFace repo '{repo_id}' for '{name}'")
        return True
    except Exception as e:
        print(f"[DEBUG] [ERROR] Failed HuggingFace sync for '{name}': {e}")
        return False
