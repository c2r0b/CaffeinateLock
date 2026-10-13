# CaffeinateLock

A tiny native macOS menu bar app (Swift/AppKit, no dependencies) with two independent toggles:

- **Stay Awake**: keeps the Mac (display and system) from idle-sleeping, like `caffeinate -di`. It uses an in-process IOKit power assertion (`PreventUserIdleDisplaySleep`), which is released when you toggle it off or quit the app.
- **Lock Input**: blocks **all** keyboard and mouse input system-wide, except a secret **unlock key** (default **F**, configurable). While locked, a semi-transparent full-screen overlay on every display just reads **"LOCKED"**. It doesn't say how to unlock.

The menu bar icon shows the current state:

| Icon | State |
|------|-------|
| `cup.and.saucer` (outline) | idle |
| `cup.and.saucer.fill` | Stay Awake on |
| `lock.fill` | input locked |

The menu has: **Stay Awake** (checkmark when on), **Lock Input**, **Set Unlock Key…**, and **Quit CaffeinateLock**.

## Requirements

- macOS 13 or later
- Xcode command line tools / Swift 5.9+

## Build

Dev build (plain executable, handy for compile checks):

```sh
swift build
.build/debug/CaffeinateLock
```

App bundle (**use this for real use**, since permissions are granted to the app bundle):

```sh
./scripts/build_app.sh
open build/CaffeinateLock.app
```

The script runs `swift build -c release`, then packages the binary into `build/CaffeinateLock.app` with `Resources/Info.plist` (bundle id `com.local.caffeinatelock`, `LSUIElement = true`, so there's no Dock icon or app menu) and signs it.

Optional environment variables:

- `CODESIGN_IDENTITY`: signing identity (default `-` = ad-hoc). For example `CODESIGN_IDENTITY="Apple Development: Your Name (TEAMID)" ./scripts/build_app.sh`.
- `CAFFEINATELOCK_OUT_DIR`: output folder (default `build/`).

You can copy `build/CaffeinateLock.app` to `/Applications` if you want it there.

## Permissions (required for Lock Input)

Stay Awake needs no permissions. **Lock Input** uses a global `CGEventTap`, which macOS only allows after you grant **both**:

1. **System Settings → Privacy & Security → Accessibility**: add `CaffeinateLock.app` and enable it. This is required to *modify/swallow* events.
2. **System Settings → Privacy & Security → Input Monitoring**: add `CaffeinateLock.app` and enable it. This is required to *observe* keyboard events system-wide.

After granting, quit and relaunch CaffeinateLock. If the permissions are missing, turning on the lock does **not** lock anything. Instead, an alert explains what to grant and offers to open the Accessibility pane.

**Why a stable bundle id matters:** macOS stores these grants per app identity (bundle id + code signature). The build script always uses `com.local.caffeinatelock`. With the default ad-hoc signature, the signature changes on every rebuild, so macOS may stop honouring the grant. If the lock stops working after a rebuild, remove CaffeinateLock from both lists (the `–` button) and add it again. Signing with a real certificate via `CODESIGN_IDENTITY` avoids this.

## Keyboard shortcuts

| Shortcut | Action |
|----------|--------|
| **⌃⌥⌘A** (Control+Option+Command+A) | Toggle Stay Awake |
| **⌃⌥⌘L** (Control+Option+Command+L) | Toggle Lock Input |

These are global (Carbon `RegisterEventHotKey`) and don't need any permissions. To change them, edit the constants at the top of `Sources/CaffeinateLock/HotKeys.swift` (`toggleStayAwakeKeyCode`, `toggleStayAwakeModifiers`, `toggleLockKeyCode`, `toggleLockModifiers`; key codes are `kVK_*` values, modifiers are `controlKey | optionKey | cmdKey | shiftKey`). Then rebuild.

## Unlock key

The unlock key defaults to **F** and the app never shows it on screen. To change it:

- **Menu bar → Set Unlock Key…**: type one character and click **Save** (or **Reset to Default**). The change applies the next time you lock.
- Or from Terminal:
  ```sh
  defaults write com.local.caffeinatelock unlockKey -string g   # set to G
  defaults delete com.local.caffeinatelock unlockKey            # back to the default (F)
  ```
  (For the unbundled dev binary `.build/debug/CaffeinateLock`, the defaults domain is `CaffeinateLock`.)

Use exactly one visible character that you can type **with a single key press** on your keyboard layout. Matching ignores case, and Shift is allowed. Invalid or empty values fall back to F. Remember the key you pick: the lock screen won't remind you.

## How lock / unlock works

- **Lock:** use the menu item **Lock Input** or press ⌃⌥⌘L. The app installs a session-level event tap covering key down/up, modifier changes, all mouse buttons, mouse movement/drags, scroll and media keys. It then shows the overlay.
- **While locked:** every event is swallowed. That includes the CaffeinateLock menu itself: by design this is a full input lock, so you can't click the menu bar icon to unlock. Don't count on the ⌃⌥⌘L shortcut either while locked.
- **Unlock:** press your unlock key (default **F**, either case). It's matched by the character it types, not a fixed key position, so it works on non-US layouts too. That keypress is swallowed too, then the tap is removed and the overlay disappears.
- If macOS disables the tap (it does this when a callback is slow, or during secure input), the app re-enables it right away so the lock can't silently leak.

## Safety: how you can never get stuck

The lock can't outlive the app:

- The event tap belongs to the CaffeinateLock process. **If the process ends for any reason (quit, crash, `kill`), input is restored immediately**, because macOS removes the tap with the process. The power assertion is released the same way.
- On a normal quit, `applicationWillTerminate` explicitly tears down the tap and releases the power assertion. `SIGTERM`/`SIGINT` (e.g. `killall CaffeinateLock`, Ctrl+C in a terminal) go through the same path and exit with status 0.
- The app never persists the lock state. Relaunching it always starts unlocked.

**If the unlock key does not work** (e.g. you forgot which key you set, your layout can't type it, or a hardware issue), end the process:

- From another machine over SSH: `ssh you@your-mac 'killall CaffeinateLock'`
- Force-quitting from Activity Monitor won't work while locked (input is blocked), but the SSH route always does.
- As a last resort, a hard power-off (hold the power button) also ends it. The lock is never re-applied on next launch.

If you depend on the SSH escape hatch, enable **System Settings → General → Sharing → Remote Login** beforehand.

## Testing

`swift build` and `./scripts/build_app.sh` were verified to compile and package. The lock feature **cannot be verified automatically**: it needs a real interactive GUI session and the Accessibility + Input Monitoring grants above. After building, test it by hand:

1. Grant both permissions to `build/CaffeinateLock.app` and relaunch it.
2. Toggle Stay Awake and check with `pmset -g assertions | grep CaffeinateLock`.
3. Lock, confirm keys/clicks/scrolling do nothing and the "LOCKED" overlay shows on all screens, then press your unlock key (default F).
4. Ideally, have an SSH session ready the first time so you can `killall CaffeinateLock` if anything goes wrong.

## Project layout

```
Package.swift
Resources/Info.plist                     bundle metadata (LSUIElement, bundle id)
scripts/build_app.sh                     release build + .app packaging + signing
Sources/CaffeinateLock/
  main.swift                             NSApplication bootstrap (accessory, no Dock icon)
  AppDelegate.swift                      status item, menu, icon state, unlock-key dialog, permission alert
  StayAwake.swift                        IOKit power assertion
  InputLock.swift                        CGEventTap lock, unlock-key check
  Settings.swift                         unlock key preference (UserDefaults, default "f")
  LockOverlay.swift                      full-screen "LOCKED" panels
  HotKeys.swift                          Carbon global shortcuts (defaults at top)
```
