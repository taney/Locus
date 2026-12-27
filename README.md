<p align="center">
  <img src="docs/images/hero.png" alt="Locus 1.1.10 hero: Apple Park map teleport and spoofing, with Cellular Connect" width="920" />
</p>

# Locus

Free and open-source iPhone location teleport. Tap the map, search a place, or drive a route — Locus injects coordinates through Apple’s **developer location service** into `locationd`, so Maps and other apps see the spoofed GPS (not just a Wi‑Fi lookup that outdoor GPS will overwrite).

This repository is a fork of **[ChrisMack32/Locus](https://github.com/ChrisMack32/Locus)**. Version **1.1.10** (build **20**) keeps that app, adds a built-in loopback VPN and one-tap Connect, and can start the developer connection on cellular without joining Wi‑Fi. Locus still talks to Apple’s `remotepairingd`. The Cellular Shortcut wakes that daemon by switching networks and using LocalDevVPN.

<p align="center">
  <img src="docs/images/map.png" alt="Locus map with a pin at Apple Park" width="180" />
  <img src="docs/images/spoofing.png" alt="Locus spoofing at Apple Park" width="180" />
  <img src="docs/images/settings.png" alt="Locus Settings with built-in loopback VPN" width="180" />
  <img src="docs/images/cellular-setup.png" alt="Locus Cellular Setup guide" width="180" />
</p>

## Credit

Code this fork includes or was derived from:

| Project | Role |
| --- | --- |
| **[ChrisMack32/Locus](https://github.com/ChrisMack32/Locus)** | Direct upstream. Original SwiftUI app, pairing flow, map teleport, joystick, routes, GPX, and the DVT location engine. |
| **[jkcoxson/idevice](https://github.com/jkcoxson/idevice)** | MIT-licensed FFI vendored in `Vendor/idevice`. RPPairing, the developer tunnel, and DVT location simulation. |

Projects [idevice](https://github.com/jkcoxson/idevice) says inspired that library. Their code is not vendored in this repository:

| Project | Role |
| --- | --- |
| **[libimobiledevice](https://github.com/libimobiledevice/libimobiledevice)** | Earlier iOS protocol library named by idevice. |
| **[pymobiledevice3](https://github.com/doronz88/pymobiledevice3)** | Python iOS tooling named by idevice. |
| **[go-ios](https://github.com/danielpaulus/go-ios)** | Go iOS tooling named by idevice. |

Companion tools and design references. This fork does not republish these apps:

| Project | Role |
| --- | --- |
| **[jkcoxson/LocalDevVPN](https://github.com/jkcoxson/LocalDevVPN)** | Loopback packet-tunnel design the built-in VPN follows (peer `10.7.0.1`, on-device rewrite). GitHub lists this repository as a fork of [SideStore/StosVPN](https://github.com/SideStore/StosVPN). |
| **[SideStore/StosVPN](https://github.com/SideStore/StosVPN)** | Upstream of jkcoxson/LocalDevVPN. |
| **[SiamSadik/LocalDevVPN](https://github.com/SiamSadik/LocalDevVPN)** | `/32` peer-route fix used so iOS 26.4+ / iOS 27 lockdown checks do not treat the peer as an on-link LAN host. |
| **[idevice_pair](https://github.com/jkcoxson/idevice_pair)** | Companion tool that generates an RPPairing file on iOS 18–26. Not bundled. |

Locus is an independent open-source project and is not affiliated with Mirage / Wapixel, Apple, or the LocalDevVPN authors beyond the credit above.

## Features

Everything from upstream Locus, plus this fork’s additions:

- One-tap teleport (map pin or place search)
- Live joystick — walk / run / cycle / drive with light speed variation
- Walk/Drive routing on real roads & footpaths (MapKit)
- Draw a path or import / export GPX
- Background keep-alive + live status bar + drop alerts
- Favorites & recents
- First-run setup walkthrough
- Fully on-device — no analytics, nothing uploaded
- **One-tap Connect** that probes for an existing loopback, then uses Wi‑Fi VPN start or the Cellular Shortcut automatically
- **Auto-Connect on Launch** (on by default once a pairing file is imported)
- **Built-in loopback VPN** (`NEPacketTunnelProvider`) with live status
- **External VPN fallback** for LocalDevVPN or AmneziaWG when the signing certificate cannot run Network Extensions
- **Cellular Connect** Shortcut workflow for iOS 27.1+ (no Wi‑Fi required to start the daemon)
- Ready-to-import Shortcut files in [`shortcuts/`](shortcuts/)
- iOS 27 **Pair on this iPhone** (no computer)
- iPhone Duo / resizable layouts: all orientations, `UIRequiresFullScreen = false`, size-class chrome

## What this fork adds

### Built-in loopback VPN

Locus embeds `LocusTunnel.appex` (`co.taney.locus.tunnel`). The tunnel:

- Assigns `10.7.1.1/32` on the utun
- Routes only the peer `10.7.0.1/32`
- Sets `excludedRoutes = [.default()]` so no external traffic enters the VPN
- Swaps IPv4 source and destination so packets sent to the peer come back on-device

Settings can switch between **Built-in Loopback VPN** and **External VPN (LocalDevVPN / AmneziaWG)**. If `NETunnelProviderManager` cannot load or start — common when the sideload certificate lacks `com.apple.developer.networking.networkextension` / `packet-tunnel-provider` — Locus shows a clear message and lets you switch to External VPN without breaking teleport.

The app bundle ID is `co.taney.locus` so this fork can sit next to upstream Locus (`com.chrismack.locus`) when both are sideloaded.

### Snapshot → event-driven Connect → smart revert

The map screen has a single **Connect** button. The status pill shows a live badge such as `Wi-Fi • Loopback`, `Cellular • OpenWrt VPN`, or `Cellular • No Loopback`. Tap the pill when it says **Needs Heal**, or use Settings → **Restart / Heal Connection**.

1. **Snapshot.** Before leaving the app, Locus records Wi‑Fi (`en0`), Cellular (`pdp_ip*`), and VPN/loopback (`utun*` plus a TCP probe to `10.7.0.1:49152`) in a persisted `BootstrapSession`. A WireGuard route to `10.7.0.1` is **not** treated as a local loopback VPN, and a TCP reset is **not** treated as daemon-ready.
2. **Connect.** If `remotepairingd` already accepts `49152`, Locus connects immediately. On Wi‑Fi with no daemon it starts the VPN only. On Cellular with no daemon it runs the unified Shortcut (`phase1`, or `phase1_keep_vpn` when OpenWrt already reflects `10.7.0.1`).
3. **Event-driven daemon.** The Shortcut returns at `locus://connect?stage=blinked`. On the LocalDevVPN path, Locus waits until LocalDevVPN is connected, then connects the developer tunnel. On the OpenWrt keep-VPN path, Locus restores Cellular Data first, then retries after `stage=done`.
4. **Smart revert.** The existing 4-input Shortcut stays compatible (`phase1`, `phase1_keep_vpn`, `restore_cellular`, `restore_vpn`). If this blink kept OpenWrt, Locus runs `restore_cellular` and leaves that VPN up. If LocalDevVPN was started and no location is chosen yet, Locus runs `restore_cellular` and keeps LocalDevVPN only until the location is set. After the location is set, or if the attempt fails, Locus runs `restore_vpn`, which disconnects LocalDevVPN and turns `td-home` On Demand back on. The simulated location stays in `locationd`.
5. **Auto-heal.** The journal survives a force-kill and stores a process-launch identifier. On the next launch Locus reconciles immediately against live radios: clear the leftover session if Cellular or Wi‑Fi is already up, or restore Cellular Data if it is actually off. Foregrounding does not fire `healIfNeeded` twice, and Locus does not invent `stage=blinked` while the Shortcut is still running. If a Shortcut callback never arrives, a watchdog inspects live network state and recovers instead of leaving **Needs Heal**.

### Cellular Connect (iOS 27.1+)

Locus still uses `remotepairingd`. On iOS 27.1 that daemon will not start a developer session over cellular by itself, and this build does not require Wi‑Fi to wake it. The Shortcut briefly turns Cellular Data off while LocalDevVPN is connected, Locus sets the location through the developer tunnel, then the Shortcut turns Cellular Data back on and restores the VPN profile selected in the Shortcut.

The bundled Shortcut restores `td-home` because that is the profile written into those actions. It does not look up whichever VPN happened to be connected. If your VPN has a different name, edit the Shortcut after import. Locus cannot edit a Shortcut that is already saved in Apple Shortcuts. Do not add import questions: on iOS 27 those questions crashed Shortcuts during import and when opening the editor.

Import the signed [`shortcuts/Locus Cellular Connect.shortcut`](shortcuts/Locus%20Cellular%20Connect.shortcut) from the build 20 IPA. The filename uses spaces so Shortcuts imports it as **Locus Cellular Connect**, which is the name Locus runs. Keep that name. Re-import this signed copy so the waits are 2 seconds.

The six actions that name `td-home`, verified in the bundled file:

1. `phase1`: Set On Demand **Off** for `td-home`
2. `phase1`: **Disconnect** `td-home`
3. Empty Shortcut Input, the same start path: Set On Demand **Off** for `td-home`
4. Empty Shortcut Input: **Disconnect** `td-home`
5. `restore_vpn`: Set On Demand **Off** for `td-home`, then Disconnect **LocalDevVPN**
6. `restore_vpn`: Set On Demand **On** for `td-home`

Change those six actions to your own VPN profile. If you do not use another VPN, delete those six actions and leave the LocalDevVPN actions alone. Leave every LocalDevVPN action unchanged, including `localdevvpn://enable?scheme=shortcuts`, Disconnect LocalDevVPN, and `localdevvpn://disable?scheme=shortcuts`.

Other inputs stay as they are:

- `phase1_keep_vpn`: Cellular Data Off → Wait 2s → `locus://connect?stage=blinked`
- `restore_cellular`: Cellular Data On → `locus://connect?stage=done`
- `restore_vpn` also turns Cellular Data on, waits 2 seconds after disabling LocalDevVPN, and returns `locus://connect?stage=done`. Do not use Connect for the restored VPN: iOS disables that configuration while LocalDevVPN holds the slot, and Connect fails with `NEVPNErrorDomain` error 2.

Turn **OFF Connect On Demand** on LocalDevVPN in iOS Settings → VPN → LocalDevVPN (i). If that stays on, iOS reconnects LocalDevVPN as soon as `restore_vpn` disconnects it, and the other VPN cannot take the slot. If iOS 27 shows **Shortcut Input** on an **If** line, set its type to **Text**.

[`shortcuts/Locus OpenWrt Handoff.shortcut`](shortcuts/Locus%20OpenWrt%20Handoff.shortcut) is the same signed workflow, kept so older links still import. Locus runs the Shortcut named **Locus Cellular Connect**.

**Shortcut signing:** the files committed in [`shortcuts/`](shortcuts/) are already Apple Encrypted Archives (`AEA1`). The IPA workflow leaves those signed files alone. iOS refuses unsigned shortcut files. After you edit the imported Shortcut on the iPhone, you do not need to re-sign it. Import the signed file from the repo or from the build 20 IPA first.

See [`shortcuts/README.md`](shortcuts/README.md) and [SETUP.md](SETUP.md).

### iPhone Duo

The app supports every orientation, does not set a full-screen compatibility lock, and sizes chrome from the available width so folded and unfolded layouts stay usable without a rotate button.

## Install

See [SETUP.md](SETUP.md) for full steps.

Bundle ID: `co.taney.locus`  
Tunnel bundle ID: `co.taney.locus.tunnel`  
Version: **1.1.10** (build **20**)

Sideload with Feather, SideStore, AltStore, Sideloadly, or LiveContainer. The built-in VPN needs a signing identity that can carry the Network Extension entitlement (typically a paid Apple Developer account). Free / personal-team sideloads should switch Settings → Tunnel to **External VPN** and use LocalDevVPN or AmneziaWG.

### LiveContainer

File pickers often don’t work inside LiveContainer. Use one of these:

1. Long-press **Locus** → **Settings** → enable **Fix File Picker**, then try Import again.
2. Share the pairing file **into LiveContainer → Locus**.
3. Copy the RPPairing plist contents → in Locus use **Paste RPPairing from clipboard** (setup or Settings).

## How it works

Locus uses the MIT-licensed [idevice](https://github.com/jkcoxson/idevice) FFI to talk to Apple’s DVT location simulation over an on-device developer tunnel (the same class of mechanism Xcode uses).

**iOS 27:** Settings → **Pair on this iPhone** advertises `_remotepairing-pairable-host._tcp`. Confirm the 6-digit code under Settings › Privacy & Security › Developer Mode › Pair with Host — no computer.

**iOS 18–26:** import an **RPPairing** file once from [idevice_pair](https://github.com/jkcoxson/idevice_pair/releases).

Tap **Connect**. Locus uses an existing loopback if one is already up, starts the VPN on Wi‑Fi, or runs the Cellular Shortcut when needed. Then drop a pin and teleport.

After the developer tunnel is up, the session can keep working on cellular.

### Pokémon GO & similar games

Locus spoofs location the same way Xcode’s developer tools do: it tells iOS “you’re here,” and other apps read that from the system. Apps that just trust GPS (Apple Maps, etc.) will follow it.

**Pokémon GO is different.** It runs its own location checks and often rejects developer / simulated GPS (e.g. “Failed to detect location”). That’s expected with this method, not a Locus bug, and there’s no supported fix for it in this app.

Tools like **iPogo** (and similar modified clients such as SpooferPro) work differently: they’re a **modified Pokémon GO app**, not a system-wide location spoof. Features live *inside* that altered game client, instead of feeding coordinates through iOS for every app. Locus never patches or replaces Pokémon GO; it only changes what the system reports. So those tools can appear to “work in Pokémon GO” while Locus correctly drives Maps but still gets blocked by Pokémon GO’s checks.

Locus is for system-level teleporting. It isn’t a Pokémon GO client or an anti-cheat bypass.

## Build

Building from source needs an Apple Developer account for code signing. Network Extension entitlements generally need a paid team.

1. Install [XcodeGen](https://github.com/yonaskolb/XcodeGen) if needed: `brew install xcodegen`
2. Set your **Team ID** in `project.yml` (`DEVELOPMENT_TEAM`), *or* pick your team under Xcode → Signing & Capabilities after generating the project.
3. Generate and open:

```bash
xcodegen generate
open Locus.xcodeproj
```

Or build from the CLI (replace with your Team ID from [developer.apple.com/account](https://developer.apple.com/account) → Membership):

```bash
xcodegen generate
xcodebuild -project Locus.xcodeproj -scheme Locus -configuration Release \
  -destination 'generic/platform=iOS' DEVELOPMENT_TEAM=YOUR_TEAM_ID build
```

Unsigned Release build (what CI / this fork uses for the `.ipa`):

```bash
xcodegen generate
xcodebuild -project Locus.xcodeproj -scheme Locus -configuration Release \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

Tests (Xcode 27.2):

```bash
xcodebuild -project Locus.xcodeproj -scheme Locus \
  -destination 'platform=iOS Simulator,name=iPhone 27.2' \
  CODE_SIGNING_ALLOWED=NO test
```

## Changelog

### 1.1.10 (20)

- The bundled **Locus Cellular Connect** Shortcut is the signed copy whose waits are 2 seconds. **Locus OpenWrt Handoff** is the same file.
- `restore_vpn` turns On Demand off for `td-home`, then disconnects LocalDevVPN, waits 2 seconds, and turns `td-home` On Demand back on.
- Re-import the Shortcut from this build so the installed copy uses the 2-second waits. The connection flow is unchanged: set the location, then restore Cellular Data and `td-home`.

### 1.1.9 (19)

- Connect still waits until LocalDevVPN and the developer tunnel are actually ready, then sets the location before restoring `td-home`.
- The ready-poll now checks every 0.15s instead of backing off up to 1s, and an unanswered loopback probe gives up after 0.4s instead of 1.0s. Fallback timeouts are unchanged.
- The Shortcut waits are unchanged, so the installed Shortcut does not need to be re-imported.

### 1.1.8 (18)

- If the developer tunnel is already up, Locus reuses it and sets the location without running the Shortcut.
- On cellular, Locus starts LocalDevVPN once, waits until that tunnel is connected, and sets the selected location before restoring the network.
- If the daemon is still asleep after the blink, Locus turns Cellular Data back on once while LocalDevVPN stays connected, then retries. Only after the location is set does it disconnect LocalDevVPN and restore `td-home`.
- A failed step restores the network, shows which step failed, and stops. The existing Shortcut does not need to be re-imported.

### 1.1.7 (17)

- Connect, or one explicit location selection, starts the cellular flow once. Map panning, launch, and foreground return do not open Shortcuts or LocalDevVPN.
- If Connect runs before a location is chosen, Locus restores Cellular Data promptly and leaves LocalDevVPN up only until the location is set.
- After the location is set, Locus disconnects LocalDevVPN and turns `td-home` On Demand back on. `locationd` keeps the simulated coordinate.
- A failed attempt restores Cellular Data and the previous VPN, then stops. Locus does not relaunch the Shortcut on its own.
- The build 16 Shortcut files are unchanged. Re-import only if Shortcuts still has the older dashed name **Locus-Cellular-Connect**.

### 1.1.6 (16)

- Bundled Shortcuts are named `Locus Cellular Connect.shortcut` and `Locus OpenWrt Handoff.shortcut`, so an import from Cellular Setup matches the name Locus runs.
- A manual Shortcuts launch that returns `locus://connect?stage=blinked` now runs `restore_vpn` after the developer tunnel comes up. `phase1` does the same. `phase1_keep_vpn` still runs `restore_cellular`.
- **Switching networks…** hides as soon as Cellular Data or Wi-Fi is reachable, even if `stage=done` is late.

### 1.1.6 (15)

- The committed Shortcuts are `AEA1`-signed. The IPA build keeps those signed files, signs any unsigned `.shortcut` only when the runner can reach iCloud, and rejects the IPA if either packaged file is still an unsigned `bplist00` or XML plist. Manual IPA dispatches default to the `xcode-27` runner.
- `phase1` turns `td-home` On Demand off and disconnects it before LocalDevVPN starts, so the two VPNs do not fight for the slot.
- `restore_vpn` turns LocalDevVPN On Demand off, disconnects it, waits 6s, then sets `td-home` On Demand On. It does not call Connect, which fails with `NEVPNErrorDomain` error 2 after LocalDevVPN has disabled that configuration.
- A failed cellular Connect stops after `restore_vpn`. Locus clears **Switching networks…** and does not launch `phase1` again until the user taps Connect.
- After LocalDevVPN was used and `td-home` was up, Stop still sends `restore_vpn`. That pending restore now survives an app relaunch, so WireGuard is put back even if Locus was killed while spoofing.

### 1.1.6 (14)

- Bundled `restore_vpn` waits 6s after `localdevvpn://disable?scheme=shortcuts` before reconnecting the WireGuard profile.
- If the restore Shortcut stops before `stage=done`, returning to Locus retries the restore or finishes from the live network.
- While Cellular Data is off during the handoff, the map is replaced so MapKit does not raise **Cellular Data is Turned Off**.

### 1.1.6 (13)

- Connect no longer calls `SimulateLocation` while `remotepairingd` is asleep. After selecting a place, Locus runs the Cellular Shortcut instead of immediately showing `device socket io failed`.
- If the daemon is asleep on OpenWrt, or a keep-VPN blink already failed, Locus escalates to `phase1` so LocalDevVPN takes the slot and wakes the daemon. The existing 4-input Shortcut is unchanged.
- After that handoff, Locus set the location while LocalDevVPN was up, then restored `td-home`. Build 17 keeps that restore, and it waits until the location is set.
- VPN classification requires a live `utun`. Turning the VPN off in Control Center no longer leaves a stale `Cellular • OpenWrt VPN` badge. Connect and foreground refresh take a fresh interface snapshot.

### 1.1.6 (12)

- Selecting a search result now teleports when the developer tunnel is ready, and otherwise runs Connect first. Dropping a pin at Disneyland no longer looks finished while Apple Maps still shows the real location.
- `stage=done` is no longer discarded when it arrives within a second of `stage=blinked`. OpenWrt `restore_cellular` can return that quickly; dropping `done` left the journal unfinished until the 18s watchdog flashed **Needs Heal**.
- Connect / Teleport succeed only when `remotepairingd` is actually listening. An OpenWrt path with the daemon asleep shows `daemon asleep` and keeps **Connect**. A pending pin is spoofed only after `SimulateLocation` succeeds.
- If the daemon is still down after restore, or teleport fails, Locus retries Connect once and then surfaces the real error.

### 1.1.6 (11)

- OpenWrt / `phase1_keep_vpn`: after `stage=blinked`, Locus restores Cellular Data with `restore_cellular` **before** retrying the developer tunnel. It no longer probes `10.7.0.1` for 10 seconds while Cellular Data is still off.
- After `stage=done`, Locus waits for the live loopback path and retries the developer tunnel before surfacing a socket error such as `device socket io failed`.
- `restore_vpn` (which opens `localdevvpn://disable`) runs only when this session started LocalDevVPN or LocalDevVPN is currently active, and a remote VPN was up. Keeping OpenWrt no longer disables LocalDevVPN.
- Force-kill / cold launch reconciles a leftover connect journal against live Cellular/Wi‑Fi immediately instead of blocking Connect for 25–90 seconds. Foreground heal runs once.
- If the Shortcut never returns `blinked` or `done`, a watchdog inspects live network state and recovers. Returning to Locus no longer invents `blinked` while the Shortcut is still running.
- Waiting for LocalDevVPN looks specifically for the on-device `10.7.x` tunnel, not a generic loopback path that OpenWrt can satisfy.
- Existing **Locus Cellular Connect** Shortcuts with the four inputs `phase1`, `phase1_keep_vpn`, `restore_cellular`, and `restore_vpn` keep working. No re-import is required.

### 1.1.5 (10)

- Download: [Locus v1.1.5 (Build 10)](https://github.com/taney/Locus/releases/tag/v1.1.5-b10) — `Locus-v1.1.5-b10-unsigned.ipa`

- A second Connect while `td-home` is still the active remote VPN no longer sends `phase1`. `Cellular • VPN` (remote utun, loopback probe not confirmed) keeps that VPN with `phase1_keep_vpn` instead of opening LocalDevVPN.
- A second Connect while a blink or restore is already running is ignored, so it cannot overwrite the journal and start LocalDevVPN.
- `restore_vpn` stops LocalDevVPN with `localdevvpn://disable?scheme=shortcuts` before **Connect to VPN**, so `td-home` is not left disabled (`NEVPNErrorDomain` error 2).
- Unknown Shortcut Input restores Cellular Data and does not fall through to `localdevvpn://enable`. Empty input (manual run) still uses the `phase1` path, and Locus now creates a journal so Cellular Data is restored.
- After `localdevvpn://enable`, the Shortcut waits 8 seconds instead of 2. On `stage=blinked`, if this blink started LocalDevVPN, Locus waits up to 15 seconds for the local loopback tunnel (`10.7.x` / path ready) before the daemon retry and restore.

### 1.1.4 (9)

- Always turn Cellular Data back on after a cellular blink, including when the developer tunnel retry times out or fails (previously a timeout left Cellular Data off and showed **Needs Heal**)
- After a blink, a stale “Cellular was off” snapshot no longer skips the restore while Wi‑Fi is off
- WireGuard without loopback (`Cellular • VPN`) hands off to the loopback tunnel instead of being kept like OpenWrt; if the built-in loopback can take the VPN slot, the Shortcut does not also open LocalDevVPN over it
- On cellular-only, a WireGuard tunnel that makes the network path look like “other” still runs the Cellular Shortcut instead of opening LocalDevVPN while WireGuard holds the slot
- Returning from the restore Shortcut is no longer treated as another blink
- Settings explains **Restore Previous VPN** (off by default): Cellular Data is always restored; enable the toggle to also reconnect a WireGuard VPN that does not provide loopback
- Replaced the bundled Shortcut files with the crash-free iOS 27 version (no placeholder VPN object or import question). After import, tap the empty **VPN** slot on **Connect to VPN** and choose your WireGuard profile
- Download: [Locus v1.1.4 (Build 9)](https://github.com/taney/Locus/releases/tag/v1.1.4-b9) — `Locus-v1.1.4-b9-unsigned.ipa`

### 1.1.3 (8)

- Stop treating an OpenWrt / WireGuard route to `10.7.0.1` as a connected local loopback VPN
- Probe RemotePairing `49152`; TCP reset means the path is up but `remotepairingd` is asleep
- On cellular, show **Connect** and run the blink Shortcut until the daemon accepts, even when the status pill says OpenWrt VPN
- Keep OpenWrt connected during the cellular blink (`phase1_keep_vpn`) instead of starting LocalDevVPN over it
- Surface the underlying idevice tunnel error instead of only the generic loopback alert

### 1.1.2 (7)

- Network snapshot of Wi‑Fi, Cellular, and VPN/loopback, with a live status badge
- Persisted connect journal, smart revert, and auto-heal after a stuck blink or force-kill
- Restart / Heal Connection from the status pill and Settings
- Unified event-driven Shortcut (`phase1` / `restore_cellular` / `restore_vpn`) with `stage=blinked` and `stage=done`
- Daemon handshake retries for up to 10 seconds after the blink

### 1.1.1 (6)

- One-tap **Connect** and **Auto-Connect on Launch**
- Smart flow: existing loopback → Wi‑Fi VPN start → Cellular Shortcut
- Status chip: `Loopback Ready` / `Wi-Fi` / `Cellular`
- Bundled Shortcut files for Cellular Connect and OpenWrt WireGuard handoff (unsigned; sign on a Mac with iCloud)
- `locus://connect` ignores duplicate callbacks while a handshake is running

### 1.1.0 (5) — this fork

- Built-in `NEPacketTunnelProvider` loopback VPN (`LocusTunnel`) with `/32` peer route and `excludedRoutes = [.default()]`
- Settings toggle: Built-in Loopback VPN vs External VPN (LocalDevVPN / AmneziaWG), with entitlement / start-failure fallback
- Live VPN status and one-tap connect / disconnect
- Cellular Connect Shortcut workflow, `locus://connect`, and in-app Cellular Setup guide
- iPhone Duo / all-orientation layout; version and build shown in Settings → About
- Bundle ID `co.taney.locus` so the fork can install beside upstream Locus
- Unit tests for tunnel routing, Cellular Connect state, and VPN fallback

### Upstream

See [ChrisMack32/Locus](https://github.com/ChrisMack32/Locus) for the original 1.0.x history (map teleport, joystick, routes, GPX, iOS 27 pairing, LocalDevVPN status).

## License

MIT. See [LICENSE](LICENSE).

- Original Locus: Copyright Locus contributors / [ChrisMack32/Locus](https://github.com/ChrisMack32/Locus)
- `Vendor/idevice` contains the idevice FFI (MIT), [jkcoxson/idevice](https://github.com/jkcoxson/idevice)
- idevice credits [libimobiledevice](https://github.com/libimobiledevice/libimobiledevice), [pymobiledevice3](https://github.com/doronz88/pymobiledevice3), and [go-ios](https://github.com/danielpaulus/go-ios) as inspiration. Those projects are not vendored here.
- Built-in tunnel behavior is modeled after [jkcoxson/LocalDevVPN](https://github.com/jkcoxson/LocalDevVPN) (a fork of [SideStore/StosVPN](https://github.com/SideStore/StosVPN)) and [SiamSadik/LocalDevVPN](https://github.com/SiamSadik/LocalDevVPN). Those projects keep their own licenses and names.
- [idevice_pair](https://github.com/jkcoxson/idevice_pair) is the companion pairing tool for iOS 18–26.

This fork does not rebrand or republish LocalDevVPN. It embeds a loopback tunnel so Locus can run without a second app when the signing certificate allows it.
