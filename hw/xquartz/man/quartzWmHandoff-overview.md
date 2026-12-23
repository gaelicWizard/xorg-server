# XQuartz Backup Window Manager Handoff Bundle

## Architecture Overview

This feature lets XQuartz run a fallback ("backup") window manager on each server generation and immediately disconnect it when a primary window manager claims `SubstructureRedirectMask` on a root window—entirely inside `hw/xquartz` with zero patches to `dix/`.

- **Configuration (`NSUserDefaults`):** Reads `backup_wm_path` from `[NSUserDefaults standardUserDefaults]` (supporting both `defaults write org.xquartz.X11 backup_wm_path /path/to/wm` and Foundation's `-backup_wm_path /path/to/wm` launch argument). If `nil`, empty, or not an executable file, the feature stays disabled.
- **Zero-DIX Interception:** Wraps `ProcVector[X_ChangeWindowAttributes]` alongside `ClientStateCallback` (`ClientStateGone`), tracking the first root `SubstructureRedirectMask` claimant in each `serverGeneration` (`gBackupWmClient`).
- **Instant Kick & Save-Set Recovery:** When another client requests `SubstructureRedirectMask` on a root window held by `gBackupWmClient`, `CloseDownClient(holder)` disconnects the backup WM synchronously (triggering standard X11 save-set recovery and frame cleanup) and lets the incoming WM's request fall through immediately.
- **One-Slot Guard:** `gBackupWmSlotConsumed` stops a second real WM from kicking the first real WM. Calling `QuartzWmHandoffRearmForBackupWm()` resets the slot only when no client holds `SubstructureRedirectMask` on any screen.
- **Managed Launch (`NSTask`):** `QuartzWmHandoffLaunchBackupWm()` rearms the slot, injects `DISPLAY=:<display>` into the child environment, spawns the resolved executable via `NSTask`, and terminates any leftover instance on server reset.

## `hw/xquartz/meson.build` Entry

Add `quartzWmHandoff.m` (and `quartzWmHandoff.h` if headers are listed in your target) right next to `quartzPasteboard.m`:

```meson
srcs_xquartz = [
    # ... existing sources ...
    'quartzPasteboard.m',
    'quartzWmHandoff.m',
]
```

## Wiring Into Server Generation Startup

```objc
#import "quartzWmHandoff.h"

/* Inside per-generation initialization once the listening display socket is ready: */
QuartzWmHandoffSetupForGeneration();
QuartzWmHandoffLaunchBackupWm();
```

## Suggested Commit Messages

1. `xquartz: Add backup WM handoff via ProcVector[X_ChangeWindowAttributes]`
   - Intercept root `SubstructureRedirectMask` requests inside `hw/xquartz/quartzWmHandoff.m` without modifying `dix/`.
   - Track the initial `gBackupWmClient` per `serverGeneration` and disconnect it synchronously via `CloseDownClient` when another WM takes over.
   - Keep `gBackupWmSlotConsumed` latched so subsequent real WMs receive standard `BadAccess` instead of disconnecting each other.
2. `xquartz: Resolve backup_wm_path from NSUserDefaults and launch via NSTask`
   - Read `backup_wm_path` from `[NSUserDefaults standardUserDefaults]` (covering both persistent defaults and Foundation CLI arguments) and validate with `isExecutableFileAtPath:`.
   - Add `QuartzWmHandoffRearmForBackupWm()` and `QuartzWmHandoffLaunchBackupWm()` with `DISPLAY` environment propagation and server-reset cleanup.
3. `xquartz: Register quartzWmHandoff.m in hw/xquartz/meson.build`
   - Build `quartzWmHandoff.m` as part of the XQuartz target.

## Pull Request Description

### Summary
Adds optional backup window manager launching and instant handoff entirely within `hw/xquartz`, requiring no changes to `dix/`.

### Motivation
Users who want a lightweight fallback window manager ready at startup—without blocking or conflicting when they launch another X11 window manager—can configure `backup_wm_path` and let XQuartz hand off root `SubstructureRedirectMask` ownership automatically.

### Changes
- Added `hw/xquartz/quartzWmHandoff.h` and `hw/xquartz/quartzWmHandoff.m`:
  - Resolves `backup_wm_path` via `[NSUserDefaults standardUserDefaults]` and enables handoff only when it points to an executable file.
  - Wraps `ProcVector[X_ChangeWindowAttributes]` and registers a `ClientStateCallback` (`ClientStateGone`) to track `gBackupWmClient` per `serverGeneration`.
  - Calls `CloseDownClient()` on `gBackupWmClient` when a different client requests `SubstructureRedirectMask` on a root window, then lets the incoming request succeed immediately.
  - Provides `QuartzWmHandoffRearmForBackupWm()` (guarded by root redirect inspection across all screens) and `QuartzWmHandoffLaunchBackupWm()` (spawning via `NSTask` with `DISPLAY=:<display>`).
- Updated `hw/xquartz/meson.build` to compile `quartzWmHandoff.m`.

### Usage
```sh
# Enable persistently:
defaults write org.xquartz.X11 backup_wm_path /opt/X11/bin/quartz-wm

# Or pass via NSUserDefaults argument domain on X11.app launch:
open -a XQuartz --args -backup_wm_path /opt/X11/bin/quartz-wm

# Disable:
defaults delete org.xquartz.X11 backup_wm_path
```

### Testing Plan
1. Launch XQuartz with `backup_wm_path` unset and verify stock `SubstructureRedirectMask` (`BadAccess`) behavior.
2. Set `backup_wm_path` to an executable backup WM, verify it launches with `DISPLAY` set, and connect a primary WM; verify the backup WM exits immediately and the primary WM acquires `SubstructureRedirectMask`.
3. Connect a second primary WM while the first primary WM is active and verify it receives `BadAccess` without disconnecting the active WM.
4. Trigger a server reset and verify any running backup WM `NSTask` is terminated and cleanly relaunched for the new `serverGeneration`.
