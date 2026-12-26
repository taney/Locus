# Locus Shortcuts

`Locus-Cellular-Connect.shortcut` is the unified event-driven Shortcut. `Locus-OpenWrt-Handoff.shortcut` contains the same workflow so older links still import.

These files are the crash-free iOS 27 version. They do not include a placeholder VPN object or an import question, which made Shortcuts crash on **Add Shortcut** and when opening the shortcut for editing.

Locus passes Shortcut Input:

| Input | Actions |
| --- | --- |
| `phase1` or empty | Cellular Data Off → `localdevvpn://enable?scheme=shortcuts` → Wait 8s → `locus://connect?stage=blinked`. The longer wait gives LocalDevVPN time to finish connecting before Shortcuts returns to Locus. Locus then waits specifically for the on-device LocalDevVPN tunnel before it decides the blink failed. An already-imported Shortcut that still opens `localdevvpn://enable` remains compatible. |
| `phase1_keep_vpn` | Cellular Data Off → Wait 2s → `locus://connect?stage=blinked` (keeps OpenWrt WireGuard, including when the badge is `Cellular • VPN`). Locus then runs `restore_cellular` so Cellular Data is back on before it retries the developer tunnel. |
| `restore_cellular` | Cellular Data On → `locus://connect?stage=done` |
| `restore_vpn` | Cellular Data On → `localdevvpn://disable?scheme=shortcuts` → Wait 3s → Connect the WireGuard profile selected in the shortcut → `locus://connect?stage=done`. Locus sends this only after it started LocalDevVPN. |
| any other input | Cellular Data On → `locus://connect?stage=done`. Does **not** open LocalDevVPN. |

Locus 1.1.6 keeps these four inputs. If **Locus Cellular Connect** is already imported, you do not need to edit or re-import it.

## After importing

1. Keep the imported name **Locus Cellular Connect**.
2. Tap the empty **VPN** slot on the **Connect to VPN** line and choose your WireGuard profile.
3. If iOS 27 shows **Shortcut Input** on an **If** line instead of the expected text, set **Shortcut Input** type to **Text**. The three **If** values, top to bottom, are `restore_cellular`, `restore_vpn`, and `phase1_keep_vpn`.

Start Connect from Locus. Running the shortcut by hand has no Shortcut Input, so it takes the `phase1` path and turns Cellular Data off.

## Signed or unsigned

This build environment has no iCloud / Apple ID session, so `shortcuts sign --mode anyone` cannot sign the file here. The committed `.shortcut` files are **unsigned binary plists**.

iOS 15+ normally refuses unsigned shortcut files. Sign on a Mac that is signed into iCloud:

```bash
shortcuts sign --mode anyone \
  --input shortcuts/Locus-Cellular-Connect.shortcut \
  --output "Locus Cellular Connect.shortcut"
```

Then AirDrop or open the signed file on the iPhone.
