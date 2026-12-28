<div align="center">

<picture><source media="(prefers-color-scheme: dark)" srcset=".github/readme/header-en-dark.svg"><img src=".github/readme/header-en-light.svg" width="100%" alt="Verqis. Your own VPN, on your own server, set up from the app in a few minutes."></picture>

<p>
<a href="#download"><picture><source media="(prefers-color-scheme: dark)" srcset=".github/readme/nav-en-download-dark.svg"><img src=".github/readme/nav-en-download-light.svg" height="34" alt="Download"></picture></a>
<a href="#how-it-works"><picture><source media="(prefers-color-scheme: dark)" srcset=".github/readme/nav-en-route-dark.svg"><img src=".github/readme/nav-en-route-light.svg" height="34" alt="How it works"></picture></a>
<a href="#what-it-does"><picture><source media="(prefers-color-scheme: dark)" srcset=".github/readme/nav-en-sparkles-dark.svg"><img src=".github/readme/nav-en-sparkles-light.svg" height="34" alt="Features"></picture></a>
<a href="#protocols"><picture><source media="(prefers-color-scheme: dark)" srcset=".github/readme/nav-en-shield-check-dark.svg"><img src=".github/readme/nav-en-shield-check-light.svg" height="34" alt="Protocols"></picture></a>
<a href="#privacy"><picture><source media="(prefers-color-scheme: dark)" srcset=".github/readme/nav-en-lock-dark.svg"><img src=".github/readme/nav-en-lock-light.svg" height="34" alt="Privacy"></picture></a>
</p>

<p>
<picture><source media="(prefers-color-scheme: dark)" srcset=".github/readme/language-en-current-dark.svg"><img src=".github/readme/language-en-current-light.svg" height="34" alt="English"></picture>
<a href="README.ru.md"><picture><source media="(prefers-color-scheme: dark)" srcset=".github/readme/language-ru-link-dark.svg"><img src=".github/readme/language-ru-link-light.svg" height="34" alt="Русский"></picture></a>
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/preview-en-dark.webp">
  <img src=".github/preview-en-light.webp" width="100%" alt="Verqis on a desktop and on a phone">
</picture>

</div>

---

## <picture><source media="(prefers-color-scheme: dark)" srcset=".github/icons/dark/route.svg"><img src=".github/icons/light/route.svg" width="24" height="24" align="absmiddle" alt=""></picture>&nbsp;How it works

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/steps-en-dark.webp">
  <img src=".github/steps-en-light.webp" width="100%" alt="Three steps: set up the server, connect, share access">
</picture>

1. **Set it up**<br>
   Any clean Linux VPS you can reach over SSH will do. Give Verqis an address and a password or a key, and pick a protocol. It installs Docker, brings the protocol up in a container and checks that it answers. No commands to type on the server.

2. **Connect**<br>
   One tap. The client config is already there, no copying keys around.

3. **Share**<br>
   Hand out personal keys to friends and family as a QR code, a file or a link, and take them back when you like.

The server is yours: there is no Verqis account and no Verqis server in
between.

## <picture><source media="(prefers-color-scheme: dark)" srcset=".github/icons/dark/sparkles.svg"><img src=".github/icons/light/sparkles.svg" width="24" height="24" align="absmiddle" alt=""></picture>&nbsp;What it does

<picture><source media="(prefers-color-scheme: dark)" srcset=".github/icons/dark/server-cog.svg"><img src=".github/icons/light/server-cog.svg" width="18" height="18" align="top" alt=""></picture> **Sets up the server for you**<br>
Mainstream Linux, NixOS, podman instead of Docker, even FreeBSD. Checks that the machine can run a tunnel before installing anything.

<picture><source media="(prefers-color-scheme: dark)" srcset=".github/icons/dark/key-round.svg"><img src=".github/icons/light/key-round.svg" width="18" height="18" align="top" alt=""></picture> **Takes whatever SSH key you have**<br>
OpenSSH, PKCS#8, PuTTY and the rest, jump hosts too, and if you like, looks exactly like OpenSSH on the wire.

<picture><source media="(prefers-color-scheme: dark)" srcset=".github/icons/dark/share-2.svg"><img src=".github/icons/light/share-2.svg" width="18" height="18" align="top" alt=""></picture> **Shares access**<br>
Personal keys with expiry dates and speed limits, revoked in one tap.

<picture><source media="(prefers-color-scheme: dark)" srcset=".github/icons/dark/shield-check.svg"><img src=".github/icons/light/shield-check.svg" width="18" height="18" align="top" alt=""></picture> **Gets through**<br>
AmneziaWG obfuscation with automatic tuning, XRay with VLESS and REALITY, port hopping, cover traffic and a DPI bypass.

<picture><source media="(prefers-color-scheme: dark)" srcset=".github/icons/dark/split.svg"><img src=".github/icons/light/split.svg" width="18" height="18" align="top" alt=""></picture> **Decides what goes where**<br>
Split tunnelling by app, rules by domain, address or country, and a kill switch that means it.

<picture><source media="(prefers-color-scheme: dark)" srcset=".github/icons/dark/link.svg"><img src=".github/icons/light/link.svg" width="18" height="18" align="top" alt=""></picture> **Chains servers**<br>
Traffic through two of your own servers in a row.

<picture><source media="(prefers-color-scheme: dark)" srcset=".github/icons/dark/stethoscope.svg"><img src=".github/icons/light/stethoscope.svg" width="18" height="18" align="top" alt=""></picture> **Explains itself**<br>
One cause instead of five symptoms, a step-by-step network check, and diagnostics that do not leak addresses.

<picture><source media="(prefers-color-scheme: dark)" srcset=".github/icons/dark/save.svg"><img src=".github/icons/light/save.svg" width="18" height="18" align="top" alt=""></picture> **Keeps your stuff**<br>
Backup to a file or to your own WebDAV.

<picture><source media="(prefers-color-scheme: dark)" srcset=".github/icons/dark/import.svg"><img src=".github/icons/light/import.svg" width="18" height="18" align="top" alt=""></picture> **Gets along with what you have**<br>
WireGuard and AmneziaWG configs, XRay links and subscriptions, AmneziaVPN servers and backups.

<picture><source media="(prefers-color-scheme: dark)" srcset=".github/icons/dark/terminal.svg"><img src=".github/icons/light/terminal.svg" width="18" height="18" align="top" alt=""></picture> **Works without a window**<br>
A console client with a TUI, and an MCP server for AI agents.

<picture><source media="(prefers-color-scheme: dark)" srcset=".github/icons/dark/languages.svg"><img src=".github/icons/light/languages.svg" width="18" height="18" align="top" alt=""></picture> **Speaks 19 languages**<br>
Right-to-left included, and works from a keyboard or a TV remote. Only English and Russian have been checked by native speakers, so [fixes](CONTRIBUTING.md) to the rest are welcome.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/wall-en-dark.webp">
  <img src=".github/wall-en-light.webp" width="100%" alt="Screens of Verqis in different themes and accents">
</picture>

## <picture><source media="(prefers-color-scheme: dark)" srcset=".github/icons/dark/shield-check.svg"><img src=".github/icons/light/shield-check.svg" width="24" height="24" align="absmiddle" alt=""></picture>&nbsp;Protocols

| Protocol | Notes |
| --- | --- |
| AmneziaWG | WireGuard with obfuscation that DPI does not recognise, the main one |
| WireGuard | plain and fast, for networks that leave it alone |
| XRay | VLESS with REALITY, XHTTP and friends. `ss://` and other share links import as XRay outbounds |
| IKEv2 | connect only, Android 13+, using the system's own IPsec |

## <picture><source media="(prefers-color-scheme: dark)" srcset=".github/icons/dark/download.svg"><img src=".github/icons/light/download.svg" width="24" height="24" align="absmiddle" alt=""></picture>&nbsp;Download

Every build is on the [Releases](https://github.com/loklifay/verqis-client/releases/latest) page.

<table>
  <tr><th>System</th><th colspan="2">Download</th></tr>
  <tr><td rowspan="1">Android 8+<br><sub>phones, tablets, TV</sub></td><td align="right"><a href="https://github.com/loklifay/verqis-client/releases/latest/download/verqis-android-arm64.apk"><img src="https://img.shields.io/badge/APK-ARM64-2e7d32?style=for-the-badge&labelColor=2f2f36&logo=android&logoColor=white" alt="APK ARM64"></a></td><td align="right"><a href="https://github.com/loklifay/verqis-client/releases/latest/download/verqis-android-armv7.apk"><img src="https://img.shields.io/badge/APK-ARMv7-43a047?style=for-the-badge&labelColor=2f2f36&logo=android&logoColor=white" alt="APK ARMv7"></a></td></tr>
  <tr><td rowspan="3">Windows 10 / 11</td><td align="right"><a href="https://github.com/loklifay/verqis-client/releases/latest/download/verqis-windows-x64.exe"><img src="https://img.shields.io/badge/Setup-x64-0063b1?style=for-the-badge&labelColor=2f2f36&logo=data%3Aimage%2Fsvg%2Bxml%3Bbase64%2CPHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAyNCAyNCI%2BPHBhdGggZmlsbD0id2hpdGUiIGQ9Ik0wIDMuNCA5LjggMnY5LjVIMHptMTAuOS0xLjZMMjQgMHYxMS40SDEwLjl6TTAgMTIuNWg5LjhWMjJMMCAyMC42em0xMC45IDBIMjRWMjRsLTEzLjEtMS44eiIvPjwvc3ZnPg%3D%3D&logoColor=white" alt="Setup x64"></a></td><td align="right"><a href="https://github.com/loklifay/verqis-client/releases/latest/download/verqis-windows-arm64.exe"><img src="https://img.shields.io/badge/Setup-ARM64-1e88e5?style=for-the-badge&labelColor=2f2f36&logo=data%3Aimage%2Fsvg%2Bxml%3Bbase64%2CPHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAyNCAyNCI%2BPHBhdGggZmlsbD0id2hpdGUiIGQ9Ik0wIDMuNCA5LjggMnY5LjVIMHptMTAuOS0xLjZMMjQgMHYxMS40SDEwLjl6TTAgMTIuNWg5LjhWMjJMMCAyMC42em0xMC45IDBIMjRWMjRsLTEzLjEtMS44eiIvPjwvc3ZnPg%3D%3D&logoColor=white" alt="Setup ARM64"></a></td></tr>
  <tr><td align="right"><a href="https://github.com/loklifay/verqis-client/releases/latest/download/verqis-windows-x64.msi"><img src="https://img.shields.io/badge/MSI-x64-0063b1?style=for-the-badge&labelColor=2f2f36&logo=data%3Aimage%2Fsvg%2Bxml%3Bbase64%2CPHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAyNCAyNCI%2BPHBhdGggZmlsbD0id2hpdGUiIGQ9Ik0wIDMuNCA5LjggMnY5LjVIMHptMTAuOS0xLjZMMjQgMHYxMS40SDEwLjl6TTAgMTIuNWg5LjhWMjJMMCAyMC42em0xMC45IDBIMjRWMjRsLTEzLjEtMS44eiIvPjwvc3ZnPg%3D%3D&logoColor=white" alt="MSI x64"></a></td><td align="right"><a href="https://github.com/loklifay/verqis-client/releases/latest/download/verqis-windows-arm64.msi"><img src="https://img.shields.io/badge/MSI-ARM64-1e88e5?style=for-the-badge&labelColor=2f2f36&logo=data%3Aimage%2Fsvg%2Bxml%3Bbase64%2CPHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAyNCAyNCI%2BPHBhdGggZmlsbD0id2hpdGUiIGQ9Ik0wIDMuNCA5LjggMnY5LjVIMHptMTAuOS0xLjZMMjQgMHYxMS40SDEwLjl6TTAgMTIuNWg5LjhWMjJMMCAyMC42em0xMC45IDBIMjRWMjRsLTEzLjEtMS44eiIvPjwvc3ZnPg%3D%3D&logoColor=white" alt="MSI ARM64"></a></td></tr>
  <tr><td align="right"><a href="https://github.com/loklifay/verqis-client/releases/latest/download/verqis-windows-x64.zip"><img src="https://img.shields.io/badge/Portable-x64-0063b1?style=for-the-badge&labelColor=2f2f36&logo=data%3Aimage%2Fsvg%2Bxml%3Bbase64%2CPHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAyNCAyNCI%2BPHBhdGggZmlsbD0id2hpdGUiIGQ9Ik0wIDMuNCA5LjggMnY5LjVIMHptMTAuOS0xLjZMMjQgMHYxMS40SDEwLjl6TTAgMTIuNWg5LjhWMjJMMCAyMC42em0xMC45IDBIMjRWMjRsLTEzLjEtMS44eiIvPjwvc3ZnPg%3D%3D&logoColor=white" alt="Portable x64"></a></td><td align="right"><a href="https://github.com/loklifay/verqis-client/releases/latest/download/verqis-windows-arm64.zip"><img src="https://img.shields.io/badge/Portable-ARM64-1e88e5?style=for-the-badge&labelColor=2f2f36&logo=data%3Aimage%2Fsvg%2Bxml%3Bbase64%2CPHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAyNCAyNCI%2BPHBhdGggZmlsbD0id2hpdGUiIGQ9Ik0wIDMuNCA5LjggMnY5LjVIMHptMTAuOS0xLjZMMjQgMHYxMS40SDEwLjl6TTAgMTIuNWg5LjhWMjJMMCAyMC42em0xMC45IDBIMjRWMjRsLTEzLjEtMS44eiIvPjwvc3ZnPg%3D%3D&logoColor=white" alt="Portable ARM64"></a></td></tr>
  <tr><td rowspan="4">Linux</td><td align="right"><a href="https://github.com/loklifay/verqis-client/releases/latest/download/verqis-linux-x64.deb"><img src="https://img.shields.io/badge/DEB-x64-a81d33?style=for-the-badge&labelColor=2f2f36&logo=debian&logoColor=white" alt="DEB x64"></a></td><td align="right"><a href="https://github.com/loklifay/verqis-client/releases/latest/download/verqis-linux-arm64.deb"><img src="https://img.shields.io/badge/DEB-ARM64-c62a47?style=for-the-badge&labelColor=2f2f36&logo=debian&logoColor=white" alt="DEB ARM64"></a></td></tr>
  <tr><td align="right"><a href="https://github.com/loklifay/verqis-client/releases/latest/download/verqis-linux-x64.rpm"><img src="https://img.shields.io/badge/RPM-x64-294172?style=for-the-badge&labelColor=2f2f36&logo=fedora&logoColor=white" alt="RPM x64"></a></td><td align="right"><a href="https://github.com/loklifay/verqis-client/releases/latest/download/verqis-linux-arm64.rpm"><img src="https://img.shields.io/badge/RPM-ARM64-3c6eb4?style=for-the-badge&labelColor=2f2f36&logo=fedora&logoColor=white" alt="RPM ARM64"></a></td></tr>
  <tr><td align="right"><a href="https://github.com/loklifay/verqis-client/releases/latest/download/verqis-linux-x64.pkg.tar.zst"><img src="https://img.shields.io/badge/Arch-x64-1278b8?style=for-the-badge&labelColor=2f2f36&logo=archlinux&logoColor=white" alt="Arch x64"></a></td><td align="right"><a href="https://github.com/loklifay/verqis-client/releases/latest/download/verqis-linux-arm64.pkg.tar.zst"><img src="https://img.shields.io/badge/Arch-ARM64-1793d1?style=for-the-badge&labelColor=2f2f36&logo=archlinux&logoColor=white" alt="Arch ARM64"></a></td></tr>
  <tr><td align="right"><a href="https://github.com/loklifay/verqis-client/releases/latest/download/verqis-linux-x64.tar.zst"><img src="https://img.shields.io/badge/Portable-x64-b35900?style=for-the-badge&labelColor=2f2f36&logo=linux&logoColor=white" alt="Portable x64"></a></td><td align="right"><a href="https://github.com/loklifay/verqis-client/releases/latest/download/verqis-linux-arm64.tar.zst"><img src="https://img.shields.io/badge/Portable-ARM64-e07000?style=for-the-badge&labelColor=2f2f36&logo=linux&logoColor=white" alt="Portable ARM64"></a></td></tr>
  <tr><td rowspan="1">iOS · macOS</td><td colspan="2"><img src="https://img.shields.io/badge/planned-6e6e78?style=for-the-badge&labelColor=2f2f36&logo=apple&logoColor=white" alt="planned"></td></tr>
</table>

Windows builds are not code-signed yet, so SmartScreen will squint at them.
Signing is on the way.

GitHub Actions builds every release from a tagged commit and signs a record of
it, so a file can be checked against its source with the
[GitHub CLI](https://cli.github.com):

```sh
gh attestation verify verqis-windows-x64.exe --repo loklifay/verqis-client
```

<details>
<summary><b>Building from source</b></summary>

<br>

You need Flutter 3.50.4, Go, and for Android the Android SDK with an NDK.
The privileged desktop service lives in its own repository and is expected
right beside this one:

```sh
git clone https://github.com/loklifay/verqis-client
git clone https://github.com/loklifay/verqis-service
cd verqis-client
flutter pub get
```

| Target | Commands |
| --- | --- |
| Android | `dart run tool/build_engines.dart`, then `flutter build apk --debug` |
| Windows | `dart run tool/fetch_wintun.dart --arch x64`, `dart run tool/fetch_split_tunnel.dart --arch x64`, `flutter build windows`, `dart run tool/build_service.dart --arch x64` |
| Linux | in Docker: `docker build -t verqis-linux-build:1 tool/linux`, then `tool/linux/build.sh` inside it |

The gate runs everything a change has to pass: `dart run tool/check.dart`.

</details>

## <picture><source media="(prefers-color-scheme: dark)" srcset=".github/icons/dark/lock.svg"><img src=".github/icons/light/lock.svg" width="24" height="24" align="absmiddle" alt=""></picture>&nbsp;Privacy

Verqis has no accounts, no analytics and no advertising. Servers, keys and
settings stay on the device, and Android's cloud backup is switched off for the
app. Apart from your servers, the resolvers you choose and the traffic you send
through the tunnel, the app goes online on its own only to:

- check GitHub for updates once a day. The switch in About stops the offers,
  and the check for a withdrawn version goes on
- refresh the subscriptions, rule lists and country tables you add, at the
  addresses you add them from
- ask `www.gstatic.com` (the default) through the tunnel whether an XRay server passes
  traffic, and how long the answer takes when the notification shows a ping
- fetch the list of Telegram relays from GitHub, while the shared list is on
- download the DPI bypass component from GitHub on a desktop, when you install it
- talk to the Amnezia gateway, if you add an Amnezia Premium subscription, after
  asking you first
- sign in to Google Drive or write a backup to your WebDAV, if you set them up.

A check you start by hand also reaches the sites it names. Logs stay on the
device, and exported ones have addresses and keys redacted.

## <picture><source media="(prefers-color-scheme: dark)" srcset=".github/icons/dark/activity.svg"><img src=".github/icons/light/activity.svg" width="24" height="24" align="absmiddle" alt=""></picture>&nbsp;Status

**Beta.** Verqis is developed by one person and has run on a limited set of
devices, networks and servers. Expect rough edges, and please
[report them](https://github.com/loklifay/verqis-client/issues/new/choose). The
log the form asks for is under Settings › Diagnostics › Logs. Pull requests are
rarely accepted, so open an issue first, see [CONTRIBUTING.md](CONTRIBUTING.md).
Security issues go to [SECURITY.md](SECURITY.md), not the tracker. What changed
in each release is in its notes on the
[Releases](https://github.com/loklifay/verqis-client/releases) page.

## <picture><source media="(prefers-color-scheme: dark)" srcset=".github/icons/dark/scale.svg"><img src=".github/icons/light/scale.svg" width="24" height="24" align="absmiddle" alt=""></picture>&nbsp;License

Copyright © 2026 loklifay. Verqis is free software under the
[GNU General Public License v3.0 or later](LICENSE), with additional
permissions for Wintun, the WiX Toolset and application stores, see
[NOTICE](NOTICE). Third-party code and its licences are listed in [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md).
Contributions are made under the [Contributor License Agreement](CLA.md).

---

<div align="center">
<sub>Built with Flutter, Go, too much tea and a deep distrust of middlemen.<br>
If Verqis got you through, a ⭐ helps others find it.</sub>
</div>
