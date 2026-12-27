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

## 4. Import and edit the Cellular Shortcut

The files committed in [`shortcuts/`](shortcuts/) are already `AEA1`-signed. Import **Locus Cellular Connect** from the repo or from the build 20 IPA. The file is `Locus Cellular Connect.shortcut`, so Shortcuts keeps the spaced name Locus runs. Keep that name. Do not add import questions; they crashed Shortcuts on iOS 27.

Locus cannot change a Shortcut after it is saved. The bundled file restores `td-home` because those actions name `td-home`. It does not detect whichever VPN was connected.

After import, open **Locus Cellular Connect** in Apple Shortcuts and edit the six actions that say `td-home`:

1. In the `phase1` branch, **Set On Demand** Off for `td-home`.
2. In that same branch, **Disconnect** `td-home`.
3. In the empty-input branch at the bottom, **Set On Demand** Off for `td-home`.
4. In that same branch, **Disconnect** `td-home`.
5. In the `restore_vpn` branch, **Set On Demand** Off for `td-home`. The next VPN action disconnects LocalDevVPN. Leave that LocalDevVPN action alone.
6. At the end of `restore_vpn`, **Set On Demand** On for `td-home`.

Point all six at your own VPN profile. If you do not use another VPN, delete those six actions. Leave LocalDevVPN actions unchanged. Do not replace the restore step with **Connect** for your VPN; iOS rejects that with `NEVPNErrorDomain` error 2 while LocalDevVPN holds the slot.

Also open iOS **Settings → VPN → LocalDevVPN (i)** and turn **OFF Connect On Demand**. Settings → **Cellular Setup** can share the bundled file.

If Cellular Data is left off after a failed blink or a force-kill, reopen Locus. Auto-heal restores Cellular Data. You can also tap the status pill or Settings → **Restart / Heal Connection**.

## 5. Teleport

Drop a pin → **Teleport**. Then joystick / routes / GPX work. After the first successful tunnel handshake, the session can continue on cellular.
