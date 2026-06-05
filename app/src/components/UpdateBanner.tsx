// VOXIS v5 Dense — Update banner
// Copyright © 2026 Glass Stone LLC. All Rights Reserved.
//
// Self-contained auto-update UX: a silent check on launch surfaces a banner when
// a newer signed build is available; the header "version" line dispatches
// CHECK_UPDATES_EVENT for a manual check (with "up to date" feedback). Keeps the
// main App component free of updater state.

import { useCallback, useEffect, useRef, useState } from 'react';
import type { Update } from '@tauri-apps/plugin-updater';
import { checkForUpdate, checkForUpdateQuietly, installUpdate } from '../updater';

type Phase =
  | 'hidden'
  | 'checking'
  | 'available'
  | 'uptodate'
  | 'downloading'
  | 'installing'
  | 'error';

/** Fire `window.dispatchEvent(new Event(CHECK_UPDATES_EVENT))` to trigger a manual check. */
export const CHECK_UPDATES_EVENT = 'voxis:check-updates';

export default function UpdateBanner() {
  const [update, setUpdate] = useState<Update | null>(null);
  const [phase, setPhase] = useState<Phase>('hidden');
  const [pct, setPct] = useState(0);
  const [err, setErr] = useState<string | null>(null);
  const busy = useRef(false);

  // Silent check on launch (no UI unless something is actually available).
  useEffect(() => {
    let cancelled = false;
    (async () => {
      const u = await checkForUpdateQuietly();
      if (!cancelled && u) {
        setUpdate(u);
        setPhase('available');
      }
    })();
    return () => {
      cancelled = true;
    };
  }, []);

  // Manual check — surfaces "checking…" then either the update or "up to date".
  const runManualCheck = useCallback(async () => {
    if (busy.current) return;
    busy.current = true;
    setErr(null);
    setPhase('checking');
    try {
      const u = await checkForUpdate();
      if (u) {
        setUpdate(u);
        setPhase('available');
      } else {
        setPhase('uptodate');
        window.setTimeout(
          () => setPhase((p) => (p === 'uptodate' ? 'hidden' : p)),
          3200,
        );
      }
    } catch (e) {
      setErr(messageOf(e));
      setPhase('error');
    } finally {
      busy.current = false;
    }
  }, []);

  useEffect(() => {
    const handler = () => void runManualCheck();
    window.addEventListener(CHECK_UPDATES_EVENT, handler);
    return () => window.removeEventListener(CHECK_UPDATES_EVENT, handler);
  }, [runManualCheck]);

  const onInstall = async () => {
    if (!update) return;
    setErr(null);
    setPhase('downloading');
    try {
      await installUpdate(update, ({ downloaded, total }) => {
        if (total) setPct(Math.min(100, Math.round((downloaded / total) * 100)));
      });
      setPhase('installing'); // relaunch typically takes over before this renders
    } catch (e) {
      setErr(messageOf(e));
      setPhase('error');
    }
  };

  if (phase === 'hidden') return null;

  return (
    <div className={`update-banner phase-${phase}`} role="status" aria-live="polite">
      <span className="update-banner-glyph" aria-hidden>
        ⤓
      </span>
      <div className="update-banner-text">
        {phase === 'checking' && <>Checking for updates…</>}
        {phase === 'available' && (
          <>
            <strong>Voxis {update?.version}</strong> is available
            {update?.body ? ` — ${firstLine(update.body)}` : ''}.
          </>
        )}
        {phase === 'uptodate' && <>Voxis is up to date.</>}
        {phase === 'downloading' && <>Downloading update… {pct}%</>}
        {phase === 'installing' && <>Installing &amp; relaunching…</>}
        {phase === 'error' && <>Update failed: {err}</>}
      </div>
      <div className="update-banner-actions">
        {phase === 'available' && (
          <>
            <button className="update-btn primary" onClick={onInstall}>
              Install &amp; Relaunch
            </button>
            <button className="update-btn ghost" onClick={() => setPhase('hidden')}>
              Later
            </button>
          </>
        )}
        {phase === 'downloading' && (
          <div className="update-progress" aria-hidden>
            <span className="update-progress-fill" style={{ width: `${pct}%` }} />
          </div>
        )}
        {(phase === 'error' || phase === 'uptodate') && (
          <button className="update-btn ghost" onClick={() => setPhase('hidden')}>
            Dismiss
          </button>
        )}
      </div>
    </div>
  );
}

function firstLine(s: string): string {
  const line = s.split('\n').map((x) => x.trim()).find(Boolean) ?? '';
  return line.length > 110 ? `${line.slice(0, 107)}…` : line;
}

function messageOf(e: unknown): string {
  if (e instanceof Error) return e.message;
  if (typeof e === 'string') return e;
  return String(e);
}
