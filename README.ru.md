<div align="center">

<picture><source media="(prefers-color-scheme: dark)" srcset=".github/readme/header-ru-dark.svg"><img src=".github/readme/header-ru-light.svg" width="100%" alt="Verqis. Свой VPN на своём сервере за несколько минут, прямо из приложения."></picture>

<p>
<a href="#скачать"><picture><source media="(prefers-color-scheme: dark)" srcset=".github/readme/nav-ru-download-dark.svg"><img src=".github/readme/nav-ru-download-light.svg" height="34" alt="Скачать"></picture></a>
<a href="#как-это-работает"><picture><source media="(prefers-color-scheme: dark)" srcset=".github/readme/nav-ru-route-dark.svg"><img src=".github/readme/nav-ru-route-light.svg" height="34" alt="Как это работает"></picture></a>
<a href="#что-умеет"><picture><source media="(prefers-color-scheme: dark)" srcset=".github/readme/nav-ru-sparkles-dark.svg"><img src=".github/readme/nav-ru-sparkles-light.svg" height="34" alt="Возможности"></picture></a>
<a href="#протоколы"><picture><source media="(prefers-color-scheme: dark)" srcset=".github/readme/nav-ru-shield-check-dark.svg"><img src=".github/readme/nav-ru-shield-check-light.svg" height="34" alt="Протоколы"></picture></a>
<a href="#приватность"><picture><source media="(prefers-color-scheme: dark)" srcset=".github/readme/nav-ru-lock-dark.svg"><img src=".github/readme/nav-ru-lock-light.svg" height="34" alt="Приватность"></picture></a>
</p>

<p>
<a href="README.md"><picture><source media="(prefers-color-scheme: dark)" srcset=".github/readme/language-en-link-dark.svg"><img src=".github/readme/language-en-link-light.svg" height="34" alt="English"></picture></a>
<picture><source media="(prefers-color-scheme: dark)" srcset=".github/readme/language-ru-current-dark.svg"><img src=".github/readme/language-ru-current-light.svg" height="34" alt="Русский"></picture>
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/preview-ru-dark.webp">
  <img src=".github/preview-ru-light.webp" width="100%" alt="Verqis на компьютере и на телефоне">
</picture>

</div>

---

## <picture><source media="(prefers-color-scheme: dark)" srcset=".github/icons/dark/route.svg"><img src=".github/icons/light/route.svg" width="24" height="24" align="absmiddle" alt=""></picture>&nbsp;Как это работает

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/steps-ru-dark.webp">
  <img src=".github/steps-ru-light.webp" width="100%" alt="Три шага: поставить сервер, подключиться, поделиться доступом">
</picture>

1. **Поставьте сервер**<br>
   Подойдёт любой чистый Linux-VPS, до которого можно достучаться по SSH. Укажите адрес и пароль или ключ и выберите протокол. Verqis поставит Docker, поднимет протокол в контейнере и проверит, что тот отвечает. Команд на сервере вводить не придётся.

2. **Подключитесь**<br>
   Одно нажатие. Клиентский конфиг уже на месте, перекладывать ключи руками не нужно.

3. **Поделитесь**<br>
   Личные ключи для друзей и семьи раздаются QR-кодом, файлом или ссылкой и отзываются, когда захочется.

Сервер ваш: ни учётной записи Verqis, ни сервера Verqis посередине нет.

## <picture><source media="(prefers-color-scheme: dark)" srcset=".github/icons/dark/sparkles.svg"><img src=".github/icons/light/sparkles.svg" width="24" height="24" align="absmiddle" alt=""></picture>&nbsp;Что умеет

<picture><source media="(prefers-color-scheme: dark)" srcset=".github/icons/dark/server-cog.svg"><img src=".github/icons/light/server-cog.svg" width="18" height="18" align="top" alt=""></picture> **Ставит сервер сам**<br>
Ходовые дистрибутивы Linux, NixOS, podman вместо Docker и даже FreeBSD. Пригодна ли машина для туннеля, проверяет до установки.

<picture><source media="(prefers-color-scheme: dark)" srcset=".github/icons/dark/key-round.svg"><img src=".github/icons/light/key-round.svg" width="18" height="18" align="top" alt=""></picture> **Берёт любой ключ SSH**<br>
OpenSSH, PKCS#8, PuTTY и остальные, промежуточные хосты тоже, а по желанию на проводе неотличим от OpenSSH.

<picture><source media="(prefers-color-scheme: dark)" srcset=".github/icons/dark/share-2.svg"><img src=".github/icons/light/share-2.svg" width="18" height="18" align="top" alt=""></picture> **Раздаёт доступ**<br>
Личные ключи со сроком и ограничением скорости, отзыв одним нажатием.

<picture><source media="(prefers-color-scheme: dark)" srcset=".github/icons/dark/shield-check.svg"><img src=".github/icons/light/shield-check.svg" width="18" height="18" align="top" alt=""></picture> **Проходит**<br>
Обфускация AmneziaWG с автоподбором, XRay с VLESS и REALITY, прыжки по портам, прикрытие трафика и обход DPI.

<picture><source media="(prefers-color-scheme: dark)" srcset=".github/icons/dark/split.svg"><img src=".github/icons/light/split.svg" width="18" height="18" align="top" alt=""></picture> **Решает, что куда идёт**<br>
Раздельное туннелирование по приложениям, правила по доменам, адресам и странам и kill switch, который правда блокирует.

<picture><source media="(prefers-color-scheme: dark)" srcset=".github/icons/dark/link.svg"><img src=".github/icons/light/link.svg" width="18" height="18" align="top" alt=""></picture> **Строит цепочки**<br>
Трафик через два своих сервера подряд.

<picture><source media="(prefers-color-scheme: dark)" srcset=".github/icons/dark/stethoscope.svg"><img src=".github/icons/light/stethoscope.svg" width="18" height="18" align="top" alt=""></picture> **Объясняет, что происходит**<br>
Одна причина вместо пяти следствий, пошаговая проверка сети и диагностика, которая не раскрывает адресов.

<picture><source media="(prefers-color-scheme: dark)" srcset=".github/icons/dark/save.svg"><img src=".github/icons/light/save.svg" width="18" height="18" align="top" alt=""></picture> **Бережёт настройки**<br>
Резервная копия в файл или на свой WebDAV.

<picture><source media="(prefers-color-scheme: dark)" srcset=".github/icons/dark/import.svg"><img src=".github/icons/light/import.svg" width="18" height="18" align="top" alt=""></picture> **Ладит с тем, что уже есть**<br>
Конфиги WireGuard и AmneziaWG, ссылки и подписки XRay, серверы и копии AmneziaVPN.

<picture><source media="(prefers-color-scheme: dark)" srcset=".github/icons/dark/terminal.svg"><img src=".github/icons/light/terminal.svg" width="18" height="18" align="top" alt=""></picture> **Обходится без окна**<br>
Консольный клиент с TUI и MCP-сервер для ИИ-агентов.

<picture><source media="(prefers-color-scheme: dark)" srcset=".github/icons/dark/languages.svg"><img src=".github/icons/light/languages.svg" width="18" height="18" align="top" alt=""></picture> **Говорит на 19 языках**<br>
Включая письмо справа налево, и проходится с клавиатуры или с пульта телевизора. Носители вычитали только русский и английский, [поправки](CONTRIBUTING.md) к остальным приветствуются.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/wall-ru-dark.webp">
  <img src=".github/wall-ru-light.webp" width="100%" alt="Экраны Verqis в разных темах и акцентах">
</picture>

## <picture><source media="(prefers-color-scheme: dark)" srcset=".github/icons/dark/shield-check.svg"><img src=".github/icons/light/shield-check.svg" width="24" height="24" align="absmiddle" alt=""></picture>&nbsp;Протоколы

| Протокол | Заметки |
| --- | --- |
| AmneziaWG | WireGuard с обфускацией, которую не узнаёт DPI, основной |
| WireGuard | простой и быстрый, для сетей, которые его не трогают |
| XRay | VLESS с REALITY, XHTTP и родственники. `ss://` и другие ссылки импортируются как outbound XRay |
| IKEv2 | только подключение, Android 13+, системным IPsec |

## <picture><source media="(prefers-color-scheme: dark)" srcset=".github/icons/dark/download.svg"><img src=".github/icons/light/download.svg" width="24" height="24" align="absmiddle" alt=""></picture>&nbsp;Скачать

Все сборки — на странице [Releases](https://github.com/loklifay/verqis-client/releases/latest).

<table>
  <tr><th>Система</th><th colspan="2">Скачать</th></tr>
  <tr><td rowspan="1">Android 8+<br><sub>телефоны, планшеты, ТВ</sub></td><td align="right"><a href="https://github.com/loklifay/verqis-client/releases/latest/download/verqis-android-arm64.apk"><img src="https://img.shields.io/badge/APK-ARM64-2e7d32?style=for-the-badge&labelColor=2f2f36&logo=android&logoColor=white" alt="APK ARM64"></a></td><td align="right"><a href="https://github.com/loklifay/verqis-client/releases/latest/download/verqis-android-armv7.apk"><img src="https://img.shields.io/badge/APK-ARMv7-43a047?style=for-the-badge&labelColor=2f2f36&logo=android&logoColor=white" alt="APK ARMv7"></a></td></tr>
  <tr><td rowspan="3">Windows 10 / 11</td><td align="right"><a href="https://github.com/loklifay/verqis-client/releases/latest/download/verqis-windows-x64.exe"><img src="https://img.shields.io/badge/Setup-x64-0063b1?style=for-the-badge&labelColor=2f2f36&logo=data%3Aimage%2Fsvg%2Bxml%3Bbase64%2CPHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAyNCAyNCI%2BPHBhdGggZmlsbD0id2hpdGUiIGQ9Ik0wIDMuNCA5LjggMnY5LjVIMHptMTAuOS0xLjZMMjQgMHYxMS40SDEwLjl6TTAgMTIuNWg5LjhWMjJMMCAyMC42em0xMC45IDBIMjRWMjRsLTEzLjEtMS44eiIvPjwvc3ZnPg%3D%3D&logoColor=white" alt="Setup x64"></a></td><td align="right"><a href="https://github.com/loklifay/verqis-client/releases/latest/download/verqis-windows-arm64.exe"><img src="https://img.shields.io/badge/Setup-ARM64-1e88e5?style=for-the-badge&labelColor=2f2f36&logo=data%3Aimage%2Fsvg%2Bxml%3Bbase64%2CPHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAyNCAyNCI%2BPHBhdGggZmlsbD0id2hpdGUiIGQ9Ik0wIDMuNCA5LjggMnY5LjVIMHptMTAuOS0xLjZMMjQgMHYxMS40SDEwLjl6TTAgMTIuNWg5LjhWMjJMMCAyMC42em0xMC45IDBIMjRWMjRsLTEzLjEtMS44eiIvPjwvc3ZnPg%3D%3D&logoColor=white" alt="Setup ARM64"></a></td></tr>
  <tr><td align="right"><a href="https://github.com/loklifay/verqis-client/releases/latest/download/verqis-windows-x64.msi"><img src="https://img.shields.io/badge/MSI-x64-0063b1?style=for-the-badge&labelColor=2f2f36&logo=data%3Aimage%2Fsvg%2Bxml%3Bbase64%2CPHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAyNCAyNCI%2BPHBhdGggZmlsbD0id2hpdGUiIGQ9Ik0wIDMuNCA5LjggMnY5LjVIMHptMTAuOS0xLjZMMjQgMHYxMS40SDEwLjl6TTAgMTIuNWg5LjhWMjJMMCAyMC42em0xMC45IDBIMjRWMjRsLTEzLjEtMS44eiIvPjwvc3ZnPg%3D%3D&logoColor=white" alt="MSI x64"></a></td><td align="right"><a href="https://github.com/loklifay/verqis-client/releases/latest/download/verqis-windows-arm64.msi"><img src="https://img.shields.io/badge/MSI-ARM64-1e88e5?style=for-the-badge&labelColor=2f2f36&logo=data%3Aimage%2Fsvg%2Bxml%3Bbase64%2CPHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAyNCAyNCI%2BPHBhdGggZmlsbD0id2hpdGUiIGQ9Ik0wIDMuNCA5LjggMnY5LjVIMHptMTAuOS0xLjZMMjQgMHYxMS40SDEwLjl6TTAgMTIuNWg5LjhWMjJMMCAyMC42em0xMC45IDBIMjRWMjRsLTEzLjEtMS44eiIvPjwvc3ZnPg%3D%3D&logoColor=white" alt="MSI ARM64"></a></td></tr>
  <tr><td align="right"><a href="https://github.com/loklifay/verqis-client/releases/latest/download/verqis-windows-x64.zip"><img src="https://img.shields.io/badge/Portable-x64-0063b1?style=for-the-badge&labelColor=2f2f36&logo=data%3Aimage%2Fsvg%2Bxml%3Bbase64%2CPHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAyNCAyNCI%2BPHBhdGggZmlsbD0id2hpdGUiIGQ9Ik0wIDMuNCA5LjggMnY5LjVIMHptMTAuOS0xLjZMMjQgMHYxMS40SDEwLjl6TTAgMTIuNWg5LjhWMjJMMCAyMC42em0xMC45IDBIMjRWMjRsLTEzLjEtMS44eiIvPjwvc3ZnPg%3D%3D&logoColor=white" alt="Portable x64"></a></td><td align="right"><a href="https://github.com/loklifay/verqis-client/releases/latest/download/verqis-windows-arm64.zip"><img src="https://img.shields.io/badge/Portable-ARM64-1e88e5?style=for-the-badge&labelColor=2f2f36&logo=data%3Aimage%2Fsvg%2Bxml%3Bbase64%2CPHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAyNCAyNCI%2BPHBhdGggZmlsbD0id2hpdGUiIGQ9Ik0wIDMuNCA5LjggMnY5LjVIMHptMTAuOS0xLjZMMjQgMHYxMS40SDEwLjl6TTAgMTIuNWg5LjhWMjJMMCAyMC42em0xMC45IDBIMjRWMjRsLTEzLjEtMS44eiIvPjwvc3ZnPg%3D%3D&logoColor=white" alt="Portable ARM64"></a></td></tr>
  <tr><td rowspan="4">Linux</td><td align="right"><a href="https://github.com/loklifay/verqis-client/releases/latest/download/verqis-linux-x64.deb"><img src="https://img.shields.io/badge/DEB-x64-a81d33?style=for-the-badge&labelColor=2f2f36&logo=debian&logoColor=white" alt="DEB x64"></a></td><td align="right"><a href="https://github.com/loklifay/verqis-client/releases/latest/download/verqis-linux-arm64.deb"><img src="https://img.shields.io/badge/DEB-ARM64-c62a47?style=for-the-badge&labelColor=2f2f36&logo=debian&logoColor=white" alt="DEB ARM64"></a></td></tr>
  <tr><td align="right"><a href="https://github.com/loklifay/verqis-client/releases/latest/download/verqis-linux-x64.rpm"><img src="https://img.shields.io/badge/RPM-x64-294172?style=for-the-badge&labelColor=2f2f36&logo=fedora&logoColor=white" alt="RPM x64"></a></td><td align="right"><a href="https://github.com/loklifay/verqis-client/releases/latest/download/verqis-linux-arm64.rpm"><img src="https://img.shields.io/badge/RPM-ARM64-3c6eb4?style=for-the-badge&labelColor=2f2f36&logo=fedora&logoColor=white" alt="RPM ARM64"></a></td></tr>
  <tr><td align="right"><a href="https://github.com/loklifay/verqis-client/releases/latest/download/verqis-linux-x64.pkg.tar.zst"><img src="https://img.shields.io/badge/Arch-x64-1278b8?style=for-the-badge&labelColor=2f2f36&logo=archlinux&logoColor=white" alt="Arch x64"></a></td><td align="right"><a href="https://github.com/loklifay/verqis-client/releases/latest/download/verqis-linux-arm64.pkg.tar.zst"><img src="https://img.shields.io/badge/Arch-ARM64-1793d1?style=for-the-badge&labelColor=2f2f36&logo=archlinux&logoColor=white" alt="Arch ARM64"></a></td></tr>
  <tr><td align="right"><a href="https://github.com/loklifay/verqis-client/releases/latest/download/verqis-linux-x64.tar.zst"><img src="https://img.shields.io/badge/Portable-x64-b35900?style=for-the-badge&labelColor=2f2f36&logo=linux&logoColor=white" alt="Portable x64"></a></td><td align="right"><a href="https://github.com/loklifay/verqis-client/releases/latest/download/verqis-linux-arm64.tar.zst"><img src="https://img.shields.io/badge/Portable-ARM64-e07000?style=for-the-badge&labelColor=2f2f36&logo=linux&logoColor=white" alt="Portable ARM64"></a></td></tr>
  <tr><td rowspan="1">iOS · macOS</td><td colspan="2"><img src="https://img.shields.io/badge/%D0%B2%20%D0%BF%D0%BB%D0%B0%D0%BD%D0%B0%D1%85-6e6e78?style=for-the-badge&labelColor=2f2f36&logo=apple&logoColor=white" alt="в планах"></td></tr>
</table>

Сборки для Windows ещё не подписаны сертификатом, поэтому SmartScreen будет
на них коситься. Подпись в пути.

Каждый релиз собирает GitHub Actions из коммита с тегом и подписывает запись
об этом, поэтому происхождение файла можно проверить через
[GitHub CLI](https://cli.github.com):

```sh
gh attestation verify verqis-windows-x64.exe --repo loklifay/verqis-client
```

<details>
<summary><b>Сборка из исходников</b></summary>

<br>

Нужны Flutter 3.50.4, Go, а для Android — Android SDK с NDK. Привилегированная
служба для десктопа живёт в отдельном репозитории и должна лежать рядом:

```sh
git clone https://github.com/loklifay/verqis-client
git clone https://github.com/loklifay/verqis-service
cd verqis-client
flutter pub get
```

| Цель | Команды |
| --- | --- |
| Android | `dart run tool/build_engines.dart`, затем `flutter build apk --debug` |
| Windows | `dart run tool/fetch_wintun.dart --arch x64`, `dart run tool/fetch_split_tunnel.dart --arch x64`, `flutter build windows`, `dart run tool/build_service.dart --arch x64` |
| Linux | в Docker: `docker build -t verqis-linux-build:1 tool/linux`, затем внутри `tool/linux/build.sh` |

Всё, что должна пройти правка, гоняет гейт: `dart run tool/check.dart`.

</details>

## <picture><source media="(prefers-color-scheme: dark)" srcset=".github/icons/dark/lock.svg"><img src=".github/icons/light/lock.svg" width="24" height="24" align="absmiddle" alt=""></picture>&nbsp;Приватность

В Verqis нет аккаунтов, аналитики и рекламы. Серверы, ключи и настройки
остаются на устройстве, облачная копия Android для приложения выключена. Кроме
ваших серверов, выбранных вами резолверов и трафика, который вы пускаете через
туннель, приложение само выходит в сеть только чтобы:

- раз в сутки проверить обновления на GitHub. Выключатель в «О программе»
  убирает предложения, а проверка, не отозвана ли версия, остаётся
- обновить подписки, списки правил и таблицы стран, которые вы добавили,
  по их же адресам
- спросить через туннель `www.gstatic.com` (по умолчанию), пропускает ли трафик
  сервер XRay, и за сколько приходит ответ, если в уведомлении показан пинг
- взять на GitHub список релеев Telegram, пока включён общий список
- скачать с GitHub компонент обхода DPI на компьютере, когда вы его ставите
- обратиться к шлюзу Amnezia, если вы добавили подписку Amnezia Premium,
  и только после вашего согласия
- войти в Google Drive или записать копию на ваш WebDAV, если вы их настроили.

Проверка, которую вы запускаете сами, обращается и к сайтам, которые она
называет. Журналы остаются на устройстве, а в выгруженных скрыты адреса и ключи.

## <picture><source media="(prefers-color-scheme: dark)" srcset=".github/icons/dark/activity.svg"><img src=".github/icons/light/activity.svg" width="24" height="24" align="absmiddle" alt=""></picture>&nbsp;Состояние

**Бета.** Verqis делает один человек, и прогонялся он на ограниченном наборе
устройств, сетей и серверов. Шероховатости будут —
[сообщайте о них](https://github.com/loklifay/verqis-client/issues/new/choose).
Журнал, который просит форма, лежит в «Настройки › Диагностика › Логи».
Pull request принимаются редко, поэтому сначала откройте issue, см.
[CONTRIBUTING.md](CONTRIBUTING.md). Об уязвимостях — через
[SECURITY.md](SECURITY.md), а не в issues. Что изменилось в каждом выпуске,
написано в его описании на странице
[Releases](https://github.com/loklifay/verqis-client/releases).

## <picture><source media="(prefers-color-scheme: dark)" srcset=".github/icons/dark/scale.svg"><img src=".github/icons/light/scale.svg" width="24" height="24" align="absmiddle" alt=""></picture>&nbsp;Лицензия

Copyright © 2026 loklifay. Verqis — свободная программа под
[GNU General Public License v3.0 или новее](LICENSE) с дополнительными
разрешениями для Wintun, WiX Toolset и магазинов приложений, см.
[NOTICE](NOTICE). Сторонний код и его лицензии перечислены в [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md).
Вклад принимается по [соглашению CLA](CLA.md).

---

<div align="center">
<sub>Собрано на Flutter, Go, слишком большом количестве чая и глубоком недоверии к посредникам.<br>
Если Verqis вас выручил, ⭐ поможет другим его найти.</sub>
</div>
