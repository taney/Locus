# Locus Shortcuts

These are Apple Shortcuts workflow plists for the Cellular Connect flow.

| File | What it does |
| --- | --- |
| `Locus-Cellular-Connect.shortcut` | Cellular Data Off → `localdevvpn://enable` → Wait 2s → `locus://connect` → Wait 3s → Cellular Data On |
| `Locus-OpenWrt-Handoff.shortcut` | Same sequence, then Wait 2s → Connect OpenWrt WireGuard (pick the profile on import) |

## Signed or unsigned

This build environment has no iCloud / Apple ID session, so `shortcuts sign --mode anyone` failed with “you must be signed into iCloud.” The committed `.shortcut` files are **unsigned binary plists**.

iOS 15+ normally refuses unsigned shortcut files. To import them:

1. On a Mac signed into iCloud:

```bash
shortcuts sign --mode anyone \
  --input shortcuts/Locus-Cellular-Connect.shortcut \
  --output shortcuts/Locus-Cellular-Connect-signed.shortcut
```

2. AirDrop or open the signed file on the iPhone, or share it with an iCloud link.

After import, keep the shortcut name **Locus Cellular Connect** (or set the same name in Locus → Settings → Cellular Setup).
