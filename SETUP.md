# Locus — install & first teleport

This fork of [ChrisMack32/Locus](https://github.com/ChrisMack32/Locus) keeps the original pairing and teleport flow, and adds a built-in loopback VPN plus one-tap Connect.

Bundle ID: `co.taney.locus`

## 1. Sideload the IPA

Install the IPA from this fork (or build from source) with Feather, SideStore, AltStore, Sideloadly, or LiveContainer.

The built-in VPN extension (`LocusTunnel`) needs a signing certificate that includes the Network Extension packet-tunnel entitlement. If install or VPN start fails, open **Settings → Tunnel** and switch to **External VPN**.

### LiveContainer

File pickers often break inside LiveContainer. Do one of the following:

1. Long-press **Locus** in LiveContainer → **Settings** → enable **Fix File Picker**, then try Import again.
2. Share / open the pairing file **into LiveContainer → Locus** (iOS share sheet).
3. Copy the RPPairing plist contents, open Locus → **Paste RPPairing from clipboard** (setup or Settings).

## 2. Pairing

### On iOS 27 — no computer

1. Open Locus → **Settings → Pair on this iPhone** → **Start pairing**.
2. Allow **Local Network** (and Location / Notifications if asked).
3. Leave Locus open. Go to **Settings › Privacy & Security › Developer Mode › Pair with Host**.
4. Pick **Locus** → **Pair**.
5. Enter your **iPhone unlock passcode** first (authorizes pairing).
6. When the second prompt appears, type the **6-digit code** Locus shows (also sent as a notification).
7. Done — RPPairing file is saved on-device.

### On iOS 18–26

1. On a computer, download [idevice_pair](https://github.com/jkcoxson/idevice_pair/releases).
2. Plug in your iPhone, unlock, Trust.
3. Generate an **RPPairing** file (not lockdown / SideStore `.mobiledevicepairing`).
4. AirDrop / Share → Open in **Locus**, **Import**, or **Paste from clipboard**.

## 3. Connect

Leave **Auto-Connect on Launch** on (the default after pairing), or tap **Connect** on the map.

Locus then:

1. Uses an existing developer daemon if `10.7.0.1:49152` already accepts connections.
2. On Wi‑Fi, starts the built-in tunnel or LocalDevVPN.
3. On Cellular, runs **Locus Cellular Connect** even if OpenWrt VPN is already up. A green OpenWrt badge only means the WireGuard path exists; `remotepairingd` still has to wake.

Advanced VPN mode stays in **Settings → Tunnel**. Default peer IP is `10.7.0.1`.

## 4. Import the Cellular Shortcut

The files committed in [`shortcuts/`](shortcuts/) are unsigned. The IPA build signs them before packaging. To sign a repo copy yourself, then import:

```bash
shortcuts sign --mode anyone \
  --input shortcuts/Locus-Cellular-Connect.shortcut \
  --output Locus-Cellular-Connect.shortcut
```

Import the signed **Locus Cellular Connect** from the build 15 IPA. It handles `phase1`, `phase1_keep_vpn`, `restore_cellular`, and `restore_vpn`. Re-import this copy so `restore_vpn` can turn LocalDevVPN Connect On Demand off and disconnect it before reconnecting WireGuard. On import, choose **LocalDevVPN** on the Set On Demand and Disconnect lines, and choose your OpenWrt WireGuard profile on Connect to VPN. Then open iOS **Settings → VPN → LocalDevVPN (i)** and turn **OFF Connect On Demand**. If that stays on, iOS reconnects LocalDevVPN immediately and `td-home` cannot take over. Settings → **Cellular Setup** can share the bundled file.

If Cellular Data is left off after a failed blink or a force-kill, reopen Locus. Auto-heal restores Cellular Data. You can also tap the status pill or Settings → **Restart / Heal Connection**.

## 5. Teleport

Drop a pin → **Teleport**. Then joystick / routes / GPX work. After the first successful tunnel handshake, the session can continue on cellular.
