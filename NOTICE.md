# Third-party credit

## Code in this repository

This fork is based on [ChrisMack32/Locus](https://github.com/ChrisMack32/Locus) (MIT).

Location simulation uses the MIT-licensed [jkcoxson/idevice](https://github.com/jkcoxson/idevice) FFI in `Vendor/idevice`.

idevice says it was inspired by [libimobiledevice](https://github.com/libimobiledevice/libimobiledevice), [pymobiledevice3](https://github.com/doronz88/pymobiledevice3), and [go-ios](https://github.com/danielpaulus/go-ios). This repository does not vendor those projects.

## Design references and companion tools

The built-in loopback VPN is modeled after:

- [jkcoxson/LocalDevVPN](https://github.com/jkcoxson/LocalDevVPN), which GitHub lists as a fork of [SideStore/StosVPN](https://github.com/SideStore/StosVPN)
- [SiamSadik/LocalDevVPN](https://github.com/SiamSadik/LocalDevVPN) (`/32` peer route for iOS 26.4+ / iOS 27)

[idevice_pair](https://github.com/jkcoxson/idevice_pair) generates an RPPairing file on iOS 18–26. It is a companion tool and is not bundled.

Those projects keep their own licenses and names. This repository does not republish LocalDevVPN as a standalone app.
