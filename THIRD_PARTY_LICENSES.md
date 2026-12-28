# Third-party components

Verqis is distributed under the GNU General Public License v3.0 or later, with
the additional permissions of [NOTICE](NOTICE). This file lists what it
ships that is not its own source code: drivers, native libraries, fonts and
data. Dart packages are listed in `pubspec.yaml`, and Flutter bundles their
licences itself.

The drivers and the native libraries are not committed here: scripts in `tool/`
download or build them. The fonts, the flags and the country names are, and so
is the source archive of `amnezia-libxray`, in `tool/libxray/`.

This file is for people. The full licence texts are collected by
`dart run tool/build_licenses.dart` into `assets/licenses/third_party.txt`,
which the app shows under About > Component licences together with the Dart
package licences, and which the Windows installer carries.

## Names of other projects

Verqis is an independent project. It is not affiliated with, endorsed by or
sponsored by the teams behind the projects it works with. AmneziaVPN and
AmneziaWG, WireGuard®, Xray and XTLS are names of their respective owners
and are used only to say what Verqis is compatible with. Container names,
server paths and the configuration format follow AmneziaVPN's on purpose, so
that Verqis and AmneziaVPN can manage the same servers and read each other's
keys and backups.

## Drivers

### Mullvad split tunnel driver

- Source: https://github.com/mullvad/win-split-tunnel
- Binaries: https://github.com/mullvad/mullvadvpn-app-binaries
- Licence: GNU General Public License v3.0 **or** Mozilla Public License 2.0,
  at the recipient's choice
- Texts: [LICENSE-GPL.md](https://github.com/mullvad/win-split-tunnel/blob/master/LICENSE-GPL.md),
  [LICENSE-MPL.txt](https://github.com/mullvad/win-split-tunnel/blob/master/LICENSE-MPL.txt)
- Fetched by `tool/fetch_split_tunnel.dart`

Not built: the signed binary is taken at a pinned commit and every file is
checked against its SHA-256. The `.sys` is signed with Mullvad VPN AB's EV
certificate and the `.cat` by Microsoft Windows Hardware Compatibility
Publisher. The driver is not modified, so Verqis takes it under the MPL-2.0.

### Wintun

- Source: https://www.wintun.net/
- Licence: Prebuilt Binaries License
- Text: https://github.com/WireGuard/wintun/blob/master/prebuilt-binaries-license.txt
- Fetched by `tool/fetch_wintun.dart`

The prebuilt binary is used, so its own licence applies rather than the
GPL-2.0 of the sources. It allows distribution beside a program that talks to
the driver only through the published `wintun.h` API, and forbids modifying
or reverse engineering the binary.

## Native libraries

| Component | Source | Licence |
| --- | --- | --- |
| `amneziawg-go` | `amnezia-vpn/amneziawg-go` | MIT |
| Client-side WireGuard chain | adapted from `wgtunnel/wgtunnel-core` (`bind/netstack.go`, `hop/outer.go`) | MIT |
| `amneziawg-windows` | `amnezia-vpn/amneziawg-windows`, the Linux service carries a copy of its `conf` parser | MIT (SPDX headers, no licence file in the module) |
| `amnezia-libxray` | `amnezia-vpn/amnezia-libxray`, a fork of `XTLS/libXray` | MIT |
| `xray-core` | `XTLS/Xray-core`, patched | MPL-2.0 |
| `xtls/reality` | comes with `xray-core` | MPL-2.0 |
| `amnezia-tun2socks` | `amnezia-vpn/amnezia-tun2socks`, a fork of `xjasonlyu/tun2socks` | MIT on tags `v2.5.6` and `v2.6.2`, the ones Verqis uses |
| `juju/ratelimit` | comes with `xtls/reality` | LGPL-3.0 with a static linking exception |
| gVisor | `google/gvisor`, through `xray-core` and `amnezia-tun2socks` | Apache-2.0 |
| `vishvananda/netlink`, `vishvananda/netns` | Linux service: addresses, routes and rules | Apache-2.0 |
| `google/nftables` | Linux service: kill switch and DNS guard | Apache-2.0 |
| `mdlayher/netlink`, `mdlayher/socket` | come with `google/nftables` | MIT |
| `godbus/dbus` | Linux service: `systemd-resolved` and NetworkManager | BSD-2-Clause |

The full list of Go modules, with versions, is in the licence asset.

**No GPL code from `sing` reaches the binaries.** `sagernet/sing` and
`sing-shadowsocks` (GPL-3.0-or-later, no linking exception) used to come in
with `xray-core` in two ways: through `main/distro/all` and through
`infra/conf`, which depended on them for one file, `shadowsocks.go`. The
protocol registry is curated instead (`tool/xray_registry.dart`), and the
patched copy of `infra/conf/shadowsocks.go` rejects the Shadowsocks 2022
method rather than building it (`tool/xray_core_patch.dart`, the MPL-2.0 of
`xray-core` allows the modified copy). The patch refuses a copy that still
mentions `github.com/sagernet/`, and the build fails if the module reappears
in the graph.

**The tun2socks fork changed its licence without renaming anything.** The
tags Verqis uses carry the MIT licence of the original, while the default branch of
the fork is GPL-3.0. The version is pinned, and the licence text is checked
against its SHA-256 before every build (`tool/go_licenses.dart`).

## Source code copied into this repository

Each directory carries the licence text of its origin.

| Directory | Source | Licence |
| --- | --- | --- |
| `packages/dartssh2` | `vicajilau/dartssh2`, modified | MIT |
| `packages/pointycastle` | `bcgit/pc-dart`, modified | MIT |
| `packages/zxing_qr/third_party/zxing-cpp` | `zxing-cpp/zxing-cpp`, the QR reader only | Apache-2.0 |
| `server/awg_engine` | `amnezia-vpn/amneziawg-go`, modified files | MIT |

## Installer

| Component | Source | Licence |
| --- | --- | --- |
| WiX Toolset 7.0.0: the Burn engine of the bundle, `balutil` and `dutil` in its window | `wixtoolset/wix` | Microsoft Reciprocal License, the text travels in the installer's `License.txt` |

## Data and resources

| Component | Source | Licence |
| --- | --- | --- |
| Inter 4.001 | `rsms/inter` | SIL Open Font License 1.1, text beside the file in `assets/fonts/` |
| JetBrains Mono 2.304 | `JetBrains/JetBrainsMono` | SIL Open Font License 1.1, text beside the file in `assets/fonts/` |
| Lucide icons | `lucide-icons/lucide` | ISC, and MIT for the icons from Feather. The text lies beside the file in `assets/fonts/` |
| `Lucide.ttf`, the same set built into a font | `lucide_icons_flutter` (`vqh2602`), taken once | MIT |
| Country names | Unicode CLDR | Unicode License v3 |
| Country flags | `flagcdn.com`, `tool/fetch_flags.dart` | public domain, as stated at https://flagpedia.net/about |

The app ships no GeoIP or geosite tables. When a country rule needs them, the
app downloads them from the source the user picks, and the download screen
names that source and its licence.

Licences were checked against the licence files in the Go module cache, the
source archives and the upstream pages. They are worth checking again on
every version bump: `sing` arrived together with XRay, and the tun2socks fork
changed its licence quietly.
