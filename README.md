# CaffeinateLock

A tiny native macOS menu bar app (Swift/AppKit, no dependencies) with three independent toggles:

- **Stay Awake**: keeps the Mac (display and system) from idle-sleeping, like `caffeinate -di`. It uses an in-process IOKit power assertion (`PreventUserIdleDisplaySleep`), which is released when you toggle it off or quit the app.
- **Lock Input**: blocks **all** keyboard and mouse input system-wide, except a secret **unlock key or key combination** (default plain **F**, configurable, e.g. ⌘⇧L). On Macs with Touch ID you can also unlock with your fingerprint (see [Touch ID unlock](#touch-id-unlock)). While locked, a full-screen overlay on every display blurs and darkens everything behind it (open apps, desktop, windows are not readable) and reads **"LOCKED"**, plus an **Unlock with Touch ID** button when Touch ID is on. It never shows your unlock key.
- **VPN**: connects and disconnects an [openconnect](https://www.infradead.org/openconnect/) VPN, so you don't need a Terminal window running it (see [VPN](#vpn)).

The menu bar icon shows the current state:

| Icon | State |
|------|-------|
| `cup.and.saucer` (outline) | idle |
| `cup.and.saucer.fill` | Stay Awake on |
| `lock.fill` | input locked |

While the VPN is up, a small **VPN** label appears next to the icon.

The menu has: **Stay Awake** (checkmark when on), **Lock Input**, **Set Lock Shortcut…**, **Set Unlock Key…**, **Unlock with Touch ID** (checkmark when on; only shown on Macs with a Touch ID sensor), **VPN** (checkmark when connected), **Set Up VPN…**, **Launch at Login** (checkmark when on, off by default), and **Quit CaffeinateLock**.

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

## Install

```sh
make install
```

`make install` runs `make build` (the same as `./scripts/build_app.sh`), then `scripts/install_app.sh`, which:

1. quits a running CaffeinateLock, wherever it was started from (a normal quit: input is unlocked, Stay Awake released, a VPN started from the app disconnected);
2. copies the bundle to `/Applications/CaffeinateLock.app` with `ditto`, replacing the old one, and clears any quarantine flag (so Gatekeeper doesn't run it from a translocated path, where Launch at Login is unreliable);
3. launches it and reminds you to re-grant permissions.

Options: `make install INSTALL_DIR=~/Applications` installs elsewhere (a literal `~`, as fish passes it, is expanded); `make install RESET_PERMISSIONS=1` also removes the old Accessibility and Input Monitoring entries (`tccutil reset`), which stop working after an ad-hoc signed rebuild anyway, so you re-grant from a clean list. `make clean` deletes `build/` and `.build/`.

After installing an ad-hoc signed build, re-grant **Accessibility** and **Input Monitoring** to `/Applications/CaffeinateLock.app` (see [Permissions](#permissions-required-for-lock-input)), and allow Keychain access again the first time the VPN reads its password.

## Launch at Login

CaffeinateLock can open automatically when you log in. It is **off by default**; nothing is registered until you turn it on.

- **Turn it on/off:** menu bar → **Launch at Login**. The checkmark shows the current state as reported by macOS.
- It uses the modern login item API (`SMAppService.mainApp`, macOS 13+), so the app appears under **System Settings → General → Login Items** and you can also remove it there.
- If macOS needs your approval first, the item shows a dash (–) and the app offers to open the Login Items settings. Allow CaffeinateLock there.
- Your choice is saved (`defaults read com.local.caffeinatelock launchAtLogin`). If macOS drops the login item (e.g. after you move the app or rebuild with a new signature), CaffeinateLock re-registers itself the next time you open it while the option is on. Turning it off in the menu unregisters it and stops that.
- Only works from the app bundle (`./scripts/build_app.sh`). With the plain `swift build` binary the menu item is greyed out. Register the copy you actually use: if you move the app to `/Applications`, open it from there and toggle the option on (off and on again if it was already on).
- Launching at login always starts with Stay Awake off and input **unlocked**; the lock is never re-applied automatically.

## VPN

**VPN** runs `sudo -n openconnect <server> --user=<username> --passwd-on-stdin [--servercert=<pin>]` as a child process, writes the password (and an optional second line) to its stdin, and shows the state in the menu: *connecting…*, connected (checkmark), *disconnecting…*.

1. Open **Set Up VPN…** and fill in **Server**, **Username** and **Password**. **Server cert** (see [Server certificate](#server-certificate)) and **Second answer** (an extra stdin line after the password, for servers that ask a second question such as a group or MFA choice) are optional. Clicking **VPN** before setting it up opens the same dialog.
2. With **Remember password in Keychain** on (the default), the password goes into your login Keychain (service `com.local.caffeinatelock.vpn`) and you never type it again. Turn it off and the saved password is deleted, and a password prompt appears on every connection (it has the same checkbox, so you can switch back from there). The **Second answer** (e.g. `1`) is saved and sent automatically after the password on every connection. Everything except the password is in `defaults read com.local.caffeinatelock`. An ad-hoc signed rebuild has a new signature, so macOS may ask once whether CaffeinateLock can read that Keychain item again.
3. A menu bar app has no terminal to type a sudo password into, so `sudo -n` needs a **NOPASSWD rule for the exact openconnect path**. Check with `sudo -n -l`. If it's missing, add one with `sudo visudo -f /etc/sudoers.d/openconnect`:

   ```
   yourname ALL=(root) NOPASSWD: /opt/homebrew/bin/openconnect
   ```

   This rule lets any process running as you start openconnect as root, with any arguments (including `--script`). To narrow it, list the full command line instead of just the binary.

### Server certificate

openconnect only accepts a server certificate it can verify (a full chain to a CA it trusts) or one pinned with `--servercert pin-sha256:…`. A common reason for needing the pin is a server that sends its certificate without the intermediate CA.

You don't have to find the pin yourself: leave **Server cert** empty and, on **Save**, CaffeinateLock runs `openconnect --non-inter --authenticate` against the server (no root, no tunnel, no password sent). It reads the pin openconnect suggests and asks you to confirm it before saving. If the server's certificate already verifies, nothing is pinned.

If the pin later stops matching (the server got a new key), connecting stops at the certificate check, before any password is sent, and a **"The certificate of … has changed"** popup shows the **old** and the **new** pin:

- **Use New Certificate** saves the new pin and connects.
- **Decline** keeps the old pin and doesn't connect. Every later connection hits the same check and shows the same popup again: you can't connect until you accept the new certificate.

A changed certificate is also what an interception looks like, so only accept it when you know it was renewed. If no pin was ever set, the same check shows a **Trust / Decline** popup with just the new pin. The app never trusts a pin without asking.

The app looks for openconnect at `/run/current-system/sw/bin/openconnect` (nix-darwin), `/opt/homebrew/bin/openconnect` and `/usr/local/bin/openconnect`, in that order. Override with `defaults write com.local.caffeinatelock vpnOpenconnectPath -string /path/to/openconnect`.

**Disconnect** sends SIGINT to `sudo`, which relays it to openconnect (the same as Ctrl-C in Terminal), so it logs off cleanly. If openconnect is still running 6 seconds later, it gets SIGTERM. Quitting CaffeinateLock disconnects too.

If the tunnel drops on its own, or connecting fails (wrong password, missing sudoers rule…), you get a macOS notification with openconnect's last output lines.

**Two-factor prompts (e.g. Duo).** After the password, a Duo-protected server asks `Passcode or option (1-1):`, where `1` is "Duo Push" to your phone. The **Second answer** (e.g. `1`) is sent ahead for that prompt. stdin stays open, so if the server asks and there is no saved answer (or asks again), CaffeinateLock shows the prompt and its options in a dialog, pre-filled with the first option. Continue sends it. **Always use this option** saves an option number as the Second answer, so you're only asked once. A passcode is one-time, so it is never saved. Cancel stops the connection. Then approve the push on your phone.

Everything about each connection goes to `~/Library/Logs/CaffeinateLock/vpn.log` (menu: **Show VPN Log**, opens in Console): the command line, what is sent on stdin (described, never the password itself), every line openconnect prints (including prompts without a newline), state changes and the exit status. Past 2 MB it rotates to `vpn.log.1`.

If openconnect is already running but wasn't started from the app (e.g. from Terminal), the item reads **VPN (started outside CaffeinateLock)** and is disabled. The app won't start a second tunnel, and it can't stop one it doesn't own.

## Permissions (required for Lock Input)

Stay Awake needs no permissions. **Lock Input** uses a global `CGEventTap`, which macOS only allows after you grant **both**:

1. **System Settings → Privacy & Security → Accessibility**: add `CaffeinateLock.app` and enable it. This is required to *modify/swallow* events.
2. **System Settings → Privacy & Security → Input Monitoring**: add `CaffeinateLock.app` and enable it. This is required to *observe* keyboard events system-wide.

After granting, quit and relaunch CaffeinateLock. If the permissions are missing, turning on the lock does **not** lock anything. Instead, an alert explains what to grant and offers to open the Accessibility pane.

**Why a stable bundle id matters:** macOS stores these grants per app identity (bundle id + code signature). The build script always uses `com.local.caffeinatelock`. With the default ad-hoc signature, the signature changes on every rebuild, so macOS may stop honouring the grant. If the lock stops working after a rebuild, remove CaffeinateLock from both lists (the `–` button) and add it again. Signing with a real certificate via `CODESIGN_IDENTITY` avoids this.

## Keyboard shortcuts

| Shortcut | Action | How to change |
|----------|--------|---------------|
| **⌃⌥⌘A** (Control+Option+Command+A) | Toggle Stay Awake | constants at the top of `Sources/CaffeinateLock/HotKeys.swift` (`toggleStayAwakeKeyCode`, `toggleStayAwakeModifiers`), then rebuild |
| **⌃⌥⌘L** (default) | **Turn the lock on** | **Menu bar → Set Lock Shortcut…** or `defaults write` (see below) |

These are global (Carbon `RegisterEventHotKey`), work from any app, and don't need any permissions. The menu shows them next to **Stay Awake** and **Lock Input**.

### Lock shortcut

The lock shortcut only **engages** the lock; pressing it while already locked does nothing (unlocking is only done with the unlock key). To change it:

- **Menu bar → Set Lock Shortcut…**: click the box, press the new combination, then **Save** (or **Reset to Default** for ⌃⌥⌘L). It takes effect immediately.
- Or from Terminal (same text format as the [unlock key](#unlock-key)), then relaunch the app:
  ```sh
  defaults write com.local.caffeinatelock lockShortcut -string "cmd+shift+k"   # ⌘⇧K
  defaults delete com.local.caffeinatelock lockShortcut                        # back to ⌃⌥⌘L
  ```

Rules:

- It must include at least one of **⌃, ⌥ or ⌘** (Shift may be added). A global shortcut without them would swallow ordinary typing in every app, so the dialog rejects it and an invalid stored value falls back to ⌃⌥⌘L.
- If macOS refuses to register the combination (e.g. already taken), the app tells you and keeps the previous shortcut. Shortcuts already used by other apps or by the system may take precedence; pick something unusual.
- The base key is matched by the character on your current keyboard layout, and the shortcut is re-registered automatically when you switch input source.
- It may be the same combination as the unlock key. Then one combo toggles: it locks when unlocked, and while locked the event tap sees it first and unlocks.

## Unlock key

The unlock key can be a single key or a **key combination with modifiers** (e.g. `F`, `⌘F`, `⌘⇧L`). It defaults to plain **F**, and the app never shows it on screen. To change it:

- **Menu bar → Set Unlock Key…**: click the box, press the combination you want (for example hold ⌘ and ⇧ and press L), and click **Save** (or **Reset to Default**). Plain Return, Escape and Tab keep their usual meaning in the dialog, so they can't be recorded on their own. The change applies the next time you lock.
- Or from Terminal, using the text format below:
  ```sh
  defaults write com.local.caffeinatelock unlockKey -string "cmd+shift+l"   # ⌘⇧L
  defaults write com.local.caffeinatelock unlockKey -string g               # plain G
  defaults delete com.local.caffeinatelock unlockKey                        # back to the default (F)
  ```
  (For the unbundled dev binary `.build/debug/CaffeinateLock`, the defaults domain is `CaffeinateLock`.)

**Format:** zero or more modifiers followed by the base key, joined with `+` and case-insensitive.

| Modifier | Accepted names |
|----------|----------------|
| Control ⌃ | `ctrl`, `control`, `⌃` |
| Option ⌥ | `opt`, `option`, `alt`, `⌥` |
| Shift ⇧ | `shift`, `⇧` |
| Command ⌘ | `cmd`, `command`, `⌘` |

The base key is exactly one visible character: the one the key types **with no modifiers** on your current keyboard layout (e.g. `l`, `1`, `-`, `+`). So ⇧1 is written `shift+1`, not `!`. Function keys, arrows, Space, Return, etc. aren't supported. Examples: `f`, `cmd+f`, `cmd+shift+l`, `ctrl+opt+u`, `cmd++`. An invalid or empty value falls back to plain F.

**Matching rules:**

- ⌃ ⌥ ⇧ ⌘ must match **exactly**: `cmd+f` doesn't fire on plain F or on ⌥⌘F, and the plain default `f` doesn't fire on ⇧F. Caps Lock and Fn are ignored.
- The base key is matched by the character it produces on the active layout, not a fixed key position, so it works on non-US layouts too.

Remember the combination you pick: the lock screen won't remind you. Avoid system-wide shortcuts handled before apps see input (e.g. ⌃⌥⌘ combos used by accessibility features), and test your choice once with an SSH session at hand.

## Touch ID unlock

Touch ID is an **extra** way to unlock; your unlock key always keeps working too.

- **Default:** on, if the Mac has a Touch ID sensor (built-in or a Magic Keyboard with Touch ID). On Macs without one, the menu item is hidden and only the unlock key is used.
- **Turn it on/off:** menu bar → **Unlock with Touch ID**, or `defaults write com.local.caffeinatelock touchIDUnlock -bool false` (`true` / `defaults delete …` to re-enable). Takes effect the next time you lock.
- **How to use it while locked:** Touch ID can't listen passively, so you start it explicitly: **click the "Unlock with Touch ID" button** on the overlay, or press **Return** (or Space / keypad Enter). Then touch the sensor. On success input unlocks exactly like the unlock key. Press **Esc** to cancel the prompt; it also gives up by itself after 30 seconds. A failed match leaves the lock on and you can try again.
- **Fingerprint only, no password fallback:** the prompt uses biometrics only (`LAContext` `.deviceOwnerAuthenticationWithBiometrics`), because typing a password is impossible while every key is blocked.
- **When Touch ID can't be used** (no fingerprints enrolled, locked out after too many failed attempts, lid closed / Touch ID keyboard disconnected): the overlay shows the reason and says to use the unlock key; the menu item reads **"Unlock with Touch ID (unavailable)"** (hover for the reason), and turning it on shows an explanation. Nothing else changes: the unlock key still works.

Notes:

- Return, Space, Enter and Esc are swallowed like every other key; they only start or cancel the Touch ID prompt. Clicks are swallowed too: the app checks whether a click landed on the button itself, so no click ever reaches another app. If your pointer doesn't move on screen while locked, just use Return.
- While the Touch ID prompt is open, the overlay drops to a lower window level so the system prompt is visible above it. Input stays fully blocked by the event tap.
- The overlay's blur is a standard macOS vibrancy material. If **Reduce transparency** is on (System Settings → Accessibility → Display), macOS draws it as a solid dark backdrop instead, which hides the screen completely.
- Touch ID needs no extra permissions beyond the two below.

## How lock / unlock works

- **Lock:** use the menu item **Lock Input** or press your lock shortcut (default ⌃⌥⌘L). The app installs a session-level event tap covering key down/up, modifier changes, all mouse buttons, mouse movement/drags, scroll and media keys. It then shows the overlay.
- **While locked:** every event is swallowed. That includes the CaffeinateLock menu itself: by design this is a full input lock, so you can't click the menu bar icon to unlock, and the lock shortcut doesn't unlock either.
- **Unlock:** press your unlock key or combination (default plain **F**), or use [Touch ID](#touch-id-unlock) (button or Return, then touch the sensor). Modifiers must match exactly, and the base key is matched by the character it types on the active layout (see [Unlock key](#unlock-key)). That keypress is swallowed too, then the tap is removed and the overlay disappears.
- If macOS disables the tap (it does this when a callback is slow, or during secure input), the app re-enables it right away so the lock can't silently leak.

## Safety: how you can never get stuck

The lock can't outlive the app:

- The event tap belongs to the CaffeinateLock process. **If the process ends for any reason (quit, crash, `kill`), input is restored immediately**, because macOS removes the tap with the process. The power assertion is released the same way.
- On a normal quit, `applicationWillTerminate` explicitly tears down the tap and releases the power assertion. `SIGTERM`/`SIGINT` (e.g. `killall CaffeinateLock`, Ctrl+C in a terminal) go through the same path and exit with status 0.
- The app never persists the lock state. Relaunching it (including via Launch at Login) always starts unlocked.

**If the unlock key does not work** (and Touch ID isn't available) (e.g. you forgot the combination you set, your layout can't type it, a system shortcut grabs it first, or a hardware issue), end the process:

- From another machine over SSH: `ssh you@your-mac 'killall CaffeinateLock'`
- Force-quitting from Activity Monitor won't work while locked (input is blocked), but the SSH route always does.
- As a last resort, a hard power-off (hold the power button) also ends it. The lock is never re-applied on next launch.

If you depend on the SSH escape hatch, enable **System Settings → General → Sharing → Remote Login** beforehand.

## Testing

`swift build` and `./scripts/build_app.sh` were verified to compile and package. The lock feature **cannot be verified automatically**: it needs a real interactive GUI session and the Accessibility + Input Monitoring grants above. After building, test it by hand:

1. Grant both permissions to `build/CaffeinateLock.app` and relaunch it.
2. Toggle Stay Awake and check with `pmset -g assertions | grep CaffeinateLock`.
3. Lock, confirm keys/clicks/scrolling do nothing and the "LOCKED" overlay shows on all screens, then press your unlock key or combination (default F). Also try a custom combo like ⌘⇧L via **Set Unlock Key…**, and a custom lock shortcut via **Set Lock Shortcut…**.
4. On a Touch ID Mac: lock, press Return (and separately click the **Unlock with Touch ID** button), touch the sensor and confirm it unlocks. Also try Esc to cancel, a wrong finger, and turning **Unlock with Touch ID** off in the menu (the button should disappear).
5. Turn on **Launch at Login**, check it appears in System Settings → General → Login Items, log out and back in, and confirm the app starts unlocked. Turn it off and confirm it disappears from the list.
6. VPN: with no other openconnect running, use **Set Up VPN…**, then click **VPN**. Confirm it goes *connecting…* → checkmark, the **VPN** label appears, and your network is reachable. Click it again to disconnect, and confirm `pgrep -x openconnect` finds nothing. Also try a wrong password (you should get a notification).
7. Ideally, have an SSH session ready the first time so you can `killall CaffeinateLock` if anything goes wrong.

## Project layout

```
Package.swift
Resources/Info.plist                     bundle metadata (LSUIElement, bundle id)
scripts/build_app.sh                     release build + .app packaging + signing
scripts/install_app.sh                   quit running copy, install into /Applications, launch
Makefile                                 make build / make install / make clean
Sources/CaffeinateLock/
  main.swift                             NSApplication bootstrap (accessory, no Dock icon)
  AppDelegate.swift                      status item, menu (incl. Launch at Login), icon state, lock-shortcut / unlock-key dialogs, permission alert
  KeyRecorderView.swift                  key-combination capture field used by both Set … dialogs
  StayAwake.swift                        IOKit power assertion
  InputLock.swift                        CGEventTap lock, unlock-combo check, Touch ID trigger (Return/Space/click, Esc cancels)
  TouchID.swift                          Touch ID hardware/enrolment detection and user-facing reasons
  Settings.swift                         KeyCombo (parse/format/match), layout-aware key lookup, UserDefaults (unlockKey default "f", lockShortcut default "ctrl+opt+cmd+l", touchIDUnlock default true)
  LockOverlay.swift                      full-screen "LOCKED" panels with Touch ID button and status line
  LaunchAtLogin.swift                    SMAppService login item register/unregister + saved choice (launchAtLogin default false)
  HotKeys.swift                          Carbon global shortcuts (stay-awake default at top, lock shortcut from Settings)
  VPN.swift                              openconnect via sudo -n: start/stop, state from its output, VPN settings (UserDefaults) + password (Keychain)
  Notifier.swift                         macOS notifications via osascript (VPN dropped / failed)
  VPNLog.swift                           ~/Library/Logs/CaffeinateLock/vpn.log writer (rotates at 2 MB)
```
