<p align="center">
  <img src="docs/images/hero.png" alt="Locus hero showcase: map teleport, spoofing, and built-in VPN settings" width="920" />
</p>

# Locus

Free and open-source iPhone location teleport. Tap the map, search a place, or drive a route — Locus injects coordinates through Apple’s **developer location service** into `locationd`, so Maps and other apps see the spoofed GPS (not just a Wi‑Fi lookup that outdoor GPS will overwrite).

This repository is a fork of the official **[ChrisMack32/Locus](https://github.com/ChrisMack32/Locus)**. All upstream features, the `idevice` DVT location simulation engine, and iOS 27 on-device pairing are preserved. Credit and the MIT license stay with the original project.

<p align="center">
  <img src="docs/images/map.png" alt="Locus map with a pin at Apple Park" width="180" />
  <img src="docs/images/spoofing.png" alt="Locus spoofing at Apple Park" width="180" />
  <img src="docs/images/settings.png" alt="Locus Settings with built-in loopback VPN" width="180" />
  <img src="docs/images/cellular-setup.png" alt="Locus Cellular Setup guide" width="180" />
</p>

## Credit

| Project | Role |
| --- | --- |
| **[ChrisMack32/Locus](https://github.com/ChrisMack32/Locus)** | Original app, UI, pairing flow, and DVT teleport engine. This fork starts from that work. |
| **[jkcoxson/idevice](https://github.com/jkcoxson/idevice)** | MIT-licensed FFI used for RPPairing, the developer tunnel, and DVT location simulation. |
| **[jkcoxson/LocalDevVPN](https://github.com/jkcoxson/LocalDevVPN)** | Loopback packet-tunnel design this fork’s built-in VPN is modeled after (peer `10.7.0.1`, on-device rewrite, no external traffic). |
| **[SiamSadik/LocalDevVPN](https://github.com/SiamSadik/LocalDevVPN)** | `/32` peer-route fix used so iOS 26.4+ / iOS 27 lockdown subnet checks do not treat the peer as an on-link LAN host. |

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
- **Built-in loopback VPN** (`NEPacketTunnelProvider`) with live status and one-tap connect / disconnect
- **External VPN fallback** for LocalDevVPN or AmneziaWG when the signing certificate cannot run Network Extensions
- **Cellular Connect** Shortcut workflow for iOS 27.1+ (no Wi‑Fi required to start the daemon)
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

### Cellular Connect (iOS 27.1+)

On iOS 27.1+, briefly turning Cellular Data **off** while the loopback VPN is connected lets `remotepairingd` / DVT come up without Wi‑Fi. Cellular Data can then go back **on**.

iOS has no public API for a third-party app to toggle Cellular Data, so Locus ships a first-class **Cellular Connect** workflow:

1. Starts the built-in loopback VPN (when that mode is selected)
2. Arms an auto-handshake
3. Opens a configurable Shortcut via `shortcuts://run-shortcut?name=<ShortcutName>` (default **Locus Cellular Blink**)
4. When the Shortcut returns through `locus://connect` or the app becomes active, Locus establishes the DVT tunnel and applies any pending teleport

Create this Shortcut once (Settings → **Cellular Setup** also shows the steps and can open Apple Shortcuts):

1. **Set Cellular Data** → Off  
2. **Open Locus** (or open `locus://connect`)  
3. **Wait 4 seconds**, then **Set Cellular Data** → On  

Name the Shortcut exactly `Locus Cellular Blink`, or change the name in Cellular Setup.

### iPhone Duo

The app supports every orientation, does not set a full-screen compatibility lock, and sizes chrome from the available width so folded and unfolded layouts stay usable without a rotate button.

## Install

See [SETUP.md](SETUP.md) for full steps.

Bundle ID: `co.taney.locus`  
Tunnel bundle ID: `co.taney.locus.tunnel`  
Version: **1.1.0** (build **5**)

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

Connect the built-in loopback VPN, or an external LocalDevVPN / AmneziaWG tunnel (default peer `10.7.0.1`), then teleport.

Start a teleport on Wi‑Fi, or use **Cellular Connect** on iOS 27.1+. After the developer tunnel is up, the session can keep working on cellular.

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
- Built-in tunnel behavior is modeled after [jkcoxson/LocalDevVPN](https://github.com/jkcoxson/LocalDevVPN) and [SiamSadik/LocalDevVPN](https://github.com/SiamSadik/LocalDevVPN); those projects keep their own licenses and names

This fork does not rebrand or republish LocalDevVPN. It embeds a loopback tunnel so Locus can run without a second app when the signing certificate allows it.
