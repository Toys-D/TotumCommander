# Totum Commander

[![Latest release](https://img.shields.io/github/v/release/Toys-D/TotumCommander?label=release)](https://github.com/Toys-D/TotumCommander/releases/latest)
![macOS 15+](https://img.shields.io/badge/macOS-15%2B-informational)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-native-informational)
![Languages: English, Russian](https://img.shields.io/badge/languages-English%20%7C%20%D0%A0%D1%83%D1%81%D1%81%D0%BA%D0%B8%D0%B9-informational)
[![License: GPL v3](https://img.shields.io/badge/license-GPL%20v3-green)](LICENSE)

**A Total Commander alternative for macOS:** a dual-pane file manager you drive from the keyboard, with F-keys, Tab between panels and the shortcuts your fingers already know.
A C++20 core with a SwiftUI and AppKit interface, built for people who live in their file manager.

**[Download the latest release](https://github.com/Toys-D/TotumCommander/releases/latest)** · macOS 15 (Sequoia) or newer · Apple Silicon · free and open source

**Install:** drag **Totum Commander** from the DMG into Applications. The app carries no Apple certificate, so open it the first time with **right-click ▸ Open**. If macOS 15 still refuses, go to **System Settings ▸ Privacy & Security** and press **Open Anyway**. From then on it opens like any other app.

**First steps:** **Tab** jumps to the other panel · **⇧+arrows** select files · **F5** copies them to the other panel · **F3** views a file · **⌘P** finds any command · **⌘,** opens Settings.

<img src=".github/screenshots/banner.png" alt="Totum Commander, a Total Commander alternative for macOS: a keyboard-driven dual-pane file manager">

<img src=".github/screenshots/demo.gif" alt="Totum Commander in action: three photos selected with Shift+Down, copied to the other panel with F5, then Tab jumps to that panel">

*⇧↓ selects, F5 copies to the other panel, Tab jumps across.*

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/screenshots/main-dark.png">
  <img src=".github/screenshots/main-light.png" alt="Totum Commander: documents in the left panel, photo thumbnails in the right one">
</picture>

| | |
|:---:|:---:|
| <img src=".github/screenshots/viewer.png" alt="The built-in viewer showing a picture"> | <img src=".github/screenshots/archive.png" alt="A zip archive opened as a folder"> |
| **The viewer:** pictures, text, PDF, audio and video, quick image fixes | **Archives as folders:** walk into a zip as into any folder |

## Totum Drawer: your files over any app

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/screenshots/drawer-dark.png">
  <img src=".github/screenshots/drawer-light.png" alt="Totum Drawer: a file panel slid out from the right edge of the screen, photo thumbnails inside">
</picture>

Press a hotkey (Control+Option+T by default) or, once you turn the gesture on, swipe two fingers in from the left edge of the trackpad, and a Totum panel slides out from the edge of the screen, over whatever you are doing. Drag a photo into a chat, a PDF into mail, a folder into the browser, then send the panel away with the same key or Esc. It keeps its tabs, tunnel and view, moves to the other edge with one button, and runs on its own, even when Totum is closed. Turn it on in **Settings ▸ Drawer**.

## Feels like Total Commander

The keys you already know: **F3** view, **F4** edit, **F5** copy, **F6** move, **F7** new folder, **F8** delete, **Tab** to the other panel, **Ctrl+B** for every file of a branch in one list. Built-in key sets of Total Commander and Midnight Commander, or your own. Marking by mask, a quick filter, the cursor that stays where you left it.

## What it does

- **Two panels, done properly.** Tabs with pinning and colours, a file shelf for gathering files across folders, history and bookmarks, a quick filter by mask, marking by mask the Total Commander way.
- **File operations you can trust.** Copy and move with an operation queue, batch rename, undo for file operations (Cmd+Z), a Trash with restore. Folder rules (“if a PDF, then here, otherwise there”) sort new files by themselves, even when Totum is closed.
- **Archives as folders.** zip, 7z, tar with every compression (gzip, bzip2, xz, zstd, lzip, lz4), rar (read), iso. Create, add, delete, test integrity, AES-256 password zips.
- **Disk images and vaults.** Mount images straight from the panel; encrypted vaults (sparsebundle, AES-256) open with Touch ID and lock back into a single file.
- **Network.** SMB, AFP, FTP, SFTP, WebDAV, cloud storage through rclone or the clouds’ own apps (Google Drive, Dropbox, OneDrive, S3 and more; several accounts of one cloud), a browser for the local network that signs in the way Finder does — a password saved in Finder opens the shares with no extra window.
- **A viewer for nearly everything.** Text and code with syntax highlighting in 194 languages (found by name, extension, first line or content), Markdown, PDF with bookmarks, DjVu, images, video and audio (WMA, APE, RealAudio and DTS too) with full stream details, PostScript and EPS, DXF drawings, e-books.
- **Editor and terminal.** An embedded code editor and an external editor of your choice. A terminal in a panel or at the bottom of the window, split into parts, each part with its own tabs (Option+1…9), search in the output, your own colours; Cmd+] walks through every terminal of the window.
- **Search.** By name and text at once, including inside PDF and Word; instant answers from the Spotlight index; a duplicate finder; Unicode-aware for every language.
- **A drawer over any app.** Totum Drawer is a file panel that slides out from the edge of the screen on a hotkey or a two-finger swipe from the edge of the trackpad — drag a file into the browser or a messenger without switching windows. It runs on its own, with its own settings.
- **Trackpad and mouse.** Pinch to resize the list in every view, a drag rectangle to select files as in Explorer.
- **Git marks** in the file list, colour rules for files, Finder tags.
- **NTFS** read and write.
- **Your look.** Dark and light themes, custom interface colours that keep text readable, a configurable toolbar and context menu, its own set of controls.
- **Languages.** English and Russian, the interface and the built-in help alike. It follows your Mac's language; to switch, go to **Settings ▸ General ▸ Application language**.

## Build from source

Requires Xcode 16+, CMake 3.25+, and from Homebrew: `libarchive`, `libssh2`, `djvulibre`, `ghostscript`, `dylibbundler`.

```bash
bash scripts/launch.sh
```

Builds the Swift package, assembles `Totum Commander.app` and launches it. A release DMG: `bash scripts/release.sh`, the result lands in `dist/`.

Tests: `swift test` for the Swift side, `bash scripts/run_tests.sh` for the core.

## Support the project

Totum Commander is free and open source. I build it alone, in my spare time, because the Mac deserves a file manager of Total Commander's calibre. If it saves you time, support it: that is what lets me spend more of mine on it.

**[Support via PayPal](https://www.paypal.com/cgi-bin/webscr?cmd=_xclick&business=pixmap1981%40gmail.com&item_name=Totum+Commander&currency_code=USD)** · Support is voluntary; nothing in the program depends on it.

## Get in touch

Bugs, questions, wishes: **[pixmap1981@gmail.com](mailto:pixmap1981@gmail.com?subject=Totum%20Commander)**, or open an [issue](https://github.com/Toys-D/TotumCommander/issues). To ask something, suggest an idea or just talk, come to [Discussions](https://github.com/Toys-D/TotumCommander/discussions).

## License

Copyright © 2026 Pixmap Labs.

GNU GPL v3, see [LICENSE](LICENSE). The app bundles third-party components: rclone (MIT), Ghostscript (AGPL v3), DjVuLibre (GPL v2+), ntfs-3g (GPL v2+), libarchive, minizip-ng, libssh2, OpenSSL and others. Their licence texts ship inside the app in `Contents/Resources/Licenses`.

---

## По-русски

**Аналог Total Commander для Mac (macOS):** двухпанельный файловый менеджер, которым управляют с клавиатуры: F-клавиши, Tab между панелями, привычные сочетания.
Своё ядро на C++20, интерфейс на SwiftUI и AppKit.

**[Скачать последнюю версию](https://github.com/Toys-D/TotumCommander/releases/latest)** · macOS 15 (Sequoia) и новее, Apple Silicon · бесплатно и с открытым кодом.

**Установка:** перетащите **Totum Commander** из DMG в «Программы». У программы нет сертификата Apple, поэтому в первый раз откройте её через **правый щелчок ▸ Открыть**. Если macOS 15 всё равно не пускает, зайдите в **Системные настройки ▸ Конфиденциальность и безопасность** и нажмите **«Всё равно открыть»**. Дальше она открывается как обычная программа.

**Первые шаги:** **Tab** — в другую панель · **⇧+стрелки** — выбрать файлы · **F5** — скопировать их в другую панель · **F3** — просмотр · **⌘P** — найти любую команду · **⌘,** — настройки.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/screenshots/drawer-ru-dark.png">
  <img src=".github/screenshots/drawer-ru-light.png" alt="Выдвижная панель Totum Drawer у правого края экрана, внутри эскизы фотографий">
</picture>

**Выдвижная панель Totum Drawer — ваши файлы поверх любой программы.** Сочетание клавиш (по умолчанию ⌃⌥T) или, если включить жест, два пальца с левого края трекпада — и панель Totum выезжает от края экрана поверх того, чем вы заняты. Перетащите фото в чат, PDF в письмо, папку в браузер и уберите панель тем же сочетанием или Esc. Она хранит свои вкладки, туннель и вид, одной кнопкой переезжает к другому краю и работает сама, даже когда Totum закрыт. Включается в **Настройках ▸ Выдвижная панель**.

Клавиши как в Total Commander: **F3** просмотр, **F4** правка, **F5** копировать, **F6** перенести, **F7** новая папка, **F8** удалить, **Tab** в другую панель, **Ctrl+B** — все файлы ветки одним списком. Встроенные наборы клавиш Total Commander и Midnight Commander или свой.

Две панели с вкладками и полкой, очередь операций, переименование группой, Cmd+Z для файловых операций, Корзина с восстановлением; правила для папок («если PDF — сюда, иначе — туда»), которые сами раскладывают новые файлы, даже когда Totum закрыт; архивы как папки (zip, 7z, tar со всеми сжатиями, rar, iso); образы дисков и зашифрованные хранилища; сеть SMB, AFP, FTP, SFTP, WebDAV, облака через rclone и программы самих облаков (несколько аккаунтов одного облака) и обзор локальной сети со входом, как в Finder; просмотрщик текста и кода с раскраской на 194 языках (язык по имени, расширению, первой строке и содержимому), Markdown, PDF, DjVu, изображений, видео и звука (в том числе WMA, APE, RealAudio, DTS) с подробными сведениями о дорожках, PostScript, DXF и книг; встроенный редактор; терминал в панели или внизу окна — с частями, у каждой свои вкладки (⌥1…⌥9), поиском по выводу и своими цветами; поиск по имени и содержимому; выдвижная панель Totum Drawer — выезжает от края экрана по сочетанию или жесту двумя пальцами с края трекпада поверх любой программы; щипок меняет размер списка, рамка выделяет файлы, как в Проводнике; Git-пометки, цветовые правила, NTFS на чтение и запись; тёмная и светлая темы.

**Языки:** русский и английский — и интерфейс, и встроенная справка. Программа берёт язык системы, переключить можно в **Настройки ▸ Основные ▸ Язык приложения**.

**Сборка из исходников:** Xcode 16+, CMake 3.25+, из Homebrew `libarchive`, `libssh2`, `djvulibre`, `ghostscript`, `dylibbundler`; затем `bash scripts/launch.sh`. Релизный DMG: `bash scripts/release.sh`.

**Поддержать.** Программа бесплатная и с открытым кодом, я делаю её один, в свободное время. Если она экономит вам время, **[поддержите через PayPal](https://www.paypal.com/cgi-bin/webscr?cmd=_xclick&business=pixmap1981%40gmail.com&item_name=Totum+Commander&currency_code=USD)**. Поддержка добровольная, ничего в программе от неё не зависит.

**Связь.** Ошибки, вопросы, пожелания: **[pixmap1981@gmail.com](mailto:pixmap1981@gmail.com?subject=Totum%20Commander)** или [issue на GitHub](https://github.com/Toys-D/TotumCommander/issues). Спросить, предложить идею или просто поговорить можно в [обсуждениях](https://github.com/Toys-D/TotumCommander/discussions).

**Лицензия:** © 2026 Pixmap Labs, GNU GPL v3. Тексты лицензий встроенных компонентов лежат в `Contents/Resources/Licenses` внутри программы.
