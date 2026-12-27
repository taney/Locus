# Locus Shortcuts

`Locus Cellular Connect.shortcut` is the unified event-driven Shortcut. `Locus OpenWrt Handoff.shortcut` contains the same workflow so older links still import. The filenames use spaces so iOS imports them as **Locus Cellular Connect** and **Locus OpenWrt Handoff**, which is the name Locus runs.

These files are the crash-free iOS 27 version. They do not include a placeholder VPN object or an import question, which made Shortcuts crash on **Add Shortcut** and when opening the shortcut for editing.

Locus passes Shortcut Input:

| Input | Actions |
| --- | --- |
| `phase1` or empty | Set On Demand Off and Disconnect the WireGuard profile → Cellular Data Off → `localdevvpn://enable?scheme=shortcuts` → Wait 8s → `locus://connect?stage=blinked`. Turning `td-home` On Demand off first keeps it from fighting LocalDevVPN for the VPN slot. The longer wait gives LocalDevVPN time to finish connecting before Shortcuts returns to Locus. |
| `phase1_keep_vpn` | Cellular Data Off → Wait 2s → `locus://connect?stage=blinked` (keeps OpenWrt WireGuard, including when the badge is `Cellular • VPN`). Locus then runs `restore_cellular` so Cellular Data is back on before it retries the developer tunnel. |
| `restore_cellular` | Cellular Data On → `locus://connect?stage=done` |
| `restore_vpn` | Cellular Data On → Set On Demand Off and Disconnect **LocalDevVPN** → `localdevvpn://disable?scheme=shortcuts` → Wait 6s → Set On Demand **On** for the WireGuard profile → `locus://connect?stage=done`. Do not use **Connect** for `td-home`: after LocalDevVPN takes the slot, iOS disables that configuration and Connect fails with `NEVPNErrorDomain` error 2. Set On Demand On brings `td-home` back. Locus sends this after the location is set, or once if the attempt fails. |
| any other input | Cellular Data On → `locus://connect?stage=done`. Does **not** open LocalDevVPN. |

Locus 1.1.9 keeps these four inputs. If **Locus Cellular Connect** is already imported from the build 16 file, you do not need to re-import it. Re-import only if Shortcuts still shows the dashed name **Locus-Cellular-Connect**.

## After importing

1. Keep the imported name **Locus Cellular Connect**.
2. On `phase1`, choose your WireGuard profile (`td-home`) on the first **Set On Demand** Off and **Disconnect** lines. On `restore_vpn`, choose **LocalDevVPN** on Set On Demand Off and Disconnect, then choose `td-home` on the final **Set On Demand** On line.
3. In iOS **Settings → VPN → LocalDevVPN (i)**, turn **OFF Connect On Demand**. If it stays on, iOS reconnects LocalDevVPN immediately after `restore_vpn` disconnects it, and `td-home` cannot take over.
4. If iOS 27 shows **Shortcut Input** on an **If** line instead of the expected text, set **Shortcut Input** type to **Text**. The three **If** values, top to bottom, are `restore_cellular`, `restore_vpn`, and `phase1_keep_vpn`.

Start Connect from Locus. Running the shortcut by hand has no Shortcut Input, so it takes the `phase1` path and turns Cellular Data off.

## Signed or unsigned

The committed `.shortcut` files are already Apple Encrypted Archives (`AEA1`). The IPA workflow keeps those signed files and checks that the files inside the IPA start with `AEA1`.

iOS 15+ refuses unsigned shortcut files. Import the signed copy from this folder or from the IPA. If a later edit replaces a file with an unsigned plist, sign it on a Mac that is signed into iCloud:

```bash
shortcuts sign --mode anyone \
  --input "shortcuts/Locus Cellular Connect.shortcut" \
  --output "Locus Cellular Connect.shortcut"
```

Then AirDrop or open the signed file on the iPhone. GitHub-hosted runners cannot run that command, because they are not signed into iCloud.
