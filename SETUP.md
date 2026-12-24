# Locus — install & first teleport

This fork of [ChrisMack32/Locus](https://github.com/ChrisMack32/Locus) keeps the original pairing and teleport flow, and adds a built-in loopback VPN plus Cellular Connect.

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

## 3. Loopback VPN

### Built-in (default)

1. Open Locus → **Settings → Tunnel**.
2. Leave **Built-in Loopback VPN** selected.
3. Tap **Connect built-in VPN** and allow the VPN configuration if iOS asks.
4. Status should read connected. Default peer IP is `10.7.0.1`.

If Locus says the tunnel is unavailable, your certificate likely lacks `packet-tunnel-provider`. Tap **Switch to External VPN**.

### External VPN

Install [LocalDevVPN](https://github.com/jkcoxson/LocalDevVPN) or AmneziaWG, connect it (default tunnel IP `10.7.0.1`), then return to Locus.

## 4. Cellular Connect (optional, iOS 27.1+)

Use this when you need the developer tunnel without Wi‑Fi:

1. Settings → **Cellular Setup**.
2. In Apple Shortcuts, create **Locus Cellular Blink**:
   1. Set Cellular Data → Off
   2. Open Locus (or `locus://connect`)
   3. Wait 4 seconds, then Set Cellular Data → On
3. Back in Locus, tap **Cellular Connect**.

## 5. Teleport

Drop a pin → **Teleport**. Then joystick / routes / GPX work. After the first successful tunnel handshake, the session can continue on cellular.
