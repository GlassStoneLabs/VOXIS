// VOXIS — Auto-update client (Tauri v2 updater)
// Copyright © 2026 Glass Stone LLC. All Rights Reserved.
//
// Thin, UI-agnostic wrapper around @tauri-apps/plugin-updater so the React
// layer only deals with a small, well-typed surface. Updates are served from
// GitHub Releases (latest.json) and verified against the public key baked into
// tauri.conf.json — see Phase 4 of the v5 Dense rebuild.

import { check, type Update } from '@tauri-apps/plugin-updater';
import { relaunch } from '@tauri-apps/plugin-process';

export type UpdateProgress = { downloaded: number; total: number | null };

/**
 * Check GitHub Releases for a newer signed build.
 * Returns the pending `Update` (with `.version`, `.body`) or `null` when current.
 * Throws on transport/verification errors (callers may swallow these on the
 * silent launch-time check, but should surface them for a manual check).
 */
export async function checkForUpdate(): Promise<Update | null> {
  const update = await check();
  return update ?? null;
}

/**
 * Download + install a pending update, reporting byte progress, then relaunch
 * into the new version. Resolves only if relaunch fails to take over first.
 */
export async function installUpdate(
  update: Update,
  onProgress?: (p: UpdateProgress) => void,
): Promise<void> {
  let downloaded = 0;
  let total: number | null = null;

  await update.downloadAndInstall((event) => {
    switch (event.event) {
      case 'Started':
        total = event.data.contentLength ?? null;
        onProgress?.({ downloaded: 0, total });
        break;
      case 'Progress':
        downloaded += event.data.chunkLength;
        onProgress?.({ downloaded, total });
        break;
      case 'Finished':
        onProgress?.({ downloaded: total ?? downloaded, total });
        break;
    }
  });

  // Swap to the freshly installed build.
  await relaunch();
}

/** Best-effort, non-throwing check for the silent check on app launch. */
export async function checkForUpdateQuietly(): Promise<Update | null> {
  try {
    return await checkForUpdate();
  } catch {
    // Offline, no release yet, or running unpackaged (dev) — stay silent.
    return null;
  }
}
