# Locus Shortcuts

`Locus-Cellular-Connect.shortcut` is the unified event-driven Shortcut. `Locus-OpenWrt-Handoff.shortcut` contains the same workflow so older links still import.

Locus passes Shortcut Input:

| Input | Actions |
| --- | --- |
| `phase1` or empty | Cellular Data Off → `localdevvpn://enable` → Wait 2s → `locus://connect?stage=blinked` |
| `phase1_keep_vpn` | Cellular Data Off → Wait 2s → `locus://connect?stage=blinked` (keeps OpenWrt WireGuard) |
| `restore_cellular` | Cellular Data On → `locus://connect?stage=done` |
| `restore_vpn` | Cellular Data On → Wait 2s → Connect the WireGuard profile chosen on import → `locus://connect?stage=done` |

On import, answer the question **Choose your OpenWrt WireGuard VPN** once. Keep the imported name **Locus Cellular Connect**.

## Signed or unsigned

This build environment has no iCloud / Apple ID session, so `shortcuts sign --mode anyone` failed with “you must be signed into iCloud.” The committed `.shortcut` files are **unsigned binary plists**.

iOS 15+ normally refuses unsigned shortcut files. Sign on a Mac that is signed into iCloud:

```bash
shortcuts sign --mode anyone \
  --input shortcuts/Locus-Cellular-Connect.shortcut \
  --output Locus-Cellular-Connect.shortcut
```

Then AirDrop or open the signed file on the iPhone.
