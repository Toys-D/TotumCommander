#!/bin/bash
set -e
cd "$(dirname "$0")/.."

# The user-facing app bundle. The DISPLAY name is "Totum Commander"; the INTERNAL executable is
# still "TotumComXL" and the SwiftPM product "TotumComXLApp" — invisible codenames, kept so the
# build, the resource bundle name (<package>_<target>.bundle) and pkill by process name all keep
# working. Bundle identifier is also unchanged (see below).
APP="Totum Commander.app"
# debug for the everyday run; release.sh sets FCXL_CONFIG=release and FCXL_NO_LAUNCH=1.
CONFIG="${FCXL_CONFIG:-debug}"
APP_VERSION="1.3.1"
# One-time migration from the previous bundle name, so the skeleton (icon, entitlements) carries over.
[ -d "$APP" ] || { [ -d "TotumComXL.app" ] && mv "TotumComXL.app" "$APP"; } || true
# A fresh clone has no bundle yet: lay down the skeleton the steps below fill in.
if [ ! -f "$APP/Contents/Info.plist" ]; then
    mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
    cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>TotumComXL</string>
    <key>CFBundleIdentifier</key><string>com.fcxl.filecommander</string>
    <key>CFBundleName</key><string>Totum Commander</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>15.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
fi

# Номер сборки поднимается ЗДЕСЬ, а не руками.
#
# Правило «увеличить APP_BUILD перед запуском» выполнялось заменой конкретного числа на
# следующее — и стоило номеру разойтись (слияние веток, откат), как замена переставала
# находить своё число и молча ничего не делала: sed возвращает 0 и в этом случае. Программа
# собиралась и запускалась со старым номером, а в отчётах стоял новый — расхождение,
# которое видно только по заголовку окна.
BUILD_FILE="app/TotumComXL/App/TotumComXLApp.swift"
NEW_BUILD=$(python3 - "$BUILD_FILE" <<'PYBUMP'
import io, re, sys
path = sys.argv[1]
text = io.open(path, encoding="utf-8").read()
match = re.search(r"let APP_BUILD: Int = (\d+)", text)
if not match:
    sys.exit("APP_BUILD не найден в " + path)
number = int(match.group(1)) + 1
io.open(path, "w", encoding="utf-8").write(
    text[:match.start(1)] + str(number) + text[match.end(1):])
print(number)
PYBUMP
)
echo "=== Build number $NEW_BUILD ==="

echo "=== Building ($CONFIG) ==="
# Прежняя система сборки SwiftPM — явно. Swift 6.4 (Xcode под macOS 27) по умолчанию собирает
# новой (swiftbuild), а та компилирует шейдер SwiftTerm заранее и требует отдельно скачанного
# Metal Toolchain: без него сборка падает на Shaders.metal. Прежняя кладёт исходник шейдера
# как есть, и SwiftTerm компилирует его сам при запуске — так собирались все выпуски до 1.8.7.
SWIFT_BUILD_SYSTEM=(--build-system native)
swift build "${SWIFT_BUILD_SYSTEM[@]}" -c "$CONFIG"

# Папка со собранным — у самого SwiftPM, а не строкой в скрипте. Было вписано имя папки для
# Apple Silicon: на Intel-Mac она называется иначе, и сборка на таком копировала бы ничего —
# из того же семейства, что и личный сертификат ниже.
BIN="$(swift build "${SWIFT_BUILD_SYSTEM[@]}" -c "$CONFIG" --show-bin-path 2>/dev/null)"

echo "=== Updating bundle ==="
cp "$BIN/TotumComXLApp" "$APP/Contents/MacOS/TotumComXL"
# Copy resource bundle (includes HTML, localization files).
# MUST remove the old copy first: `cp -R src dst` with an EXISTING dst directory
# copies src INTO dst (nested bundle-in-bundle) and never refreshes dst's own
# files — the app's resource copy had been stale since April because of this.
rm -rf "$APP/Contents/Resources/TotumComXL_TotumComXLApp.bundle"
cp -R "$BIN/TotumComXL_TotumComXLApp.bundle" "$APP/Contents/Resources/TotumComXL_TotumComXLApp.bundle"
# Ensure Local Network permission keys exist (macOS 14/15 silently block
# Bonjour/NWBrowser without these — the app would see no network hosts).
# Idempotent: delete-then-add so re-runs don't fail. MUST run before codesign
# so the signature covers the updated Info.plist.
# App icon. Kept in the repo as a rendered .icns so a fresh clone builds a bundle that already
# looks right; scripts/make-icon.sh regenerates it from the SVG.
if [ -f design/icon/AppIcon.icns ]; then
    cp design/icon/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi
PLIST="$APP/Contents/Info.plist"
# Naming: display name is "Totum Commander"; binary/CFBundleExecutable stay "TotumComXL". Only
# CFBundleIdentifier (com.fcxl.filecommander) is kept unchanged on purpose, so saved
# settings, remote bookmarks and Keychain items keep working — the OS still sees the
# same app. CFBundleExecutable must match the renamed binary or the app won't launch.
/usr/libexec/PlistBuddy -c "Set :CFBundleExecutable TotumComXL" "$PLIST" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Add :CFBundleExecutable string TotumComXL" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleName 'Totum Commander'" "$PLIST" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Add :CFBundleName string 'Totum Commander'" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName 'Totum Commander'" "$PLIST" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Add :CFBundleDisplayName string 'Totum Commander'" "$PLIST"

# Version and the floor: the code needs macOS 15, and a lower number here let the app crash on
# an older system instead of being refused politely.
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $APP_VERSION" "$PLIST" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Add :CFBundleShortVersionString string $APP_VERSION" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $NEW_BUILD" "$PLIST" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Add :CFBundleVersion string $NEW_BUILD" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :LSMinimumSystemVersion 15.0" "$PLIST" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Add :LSMinimumSystemVersion string 15.0" "$PLIST"
# Соглашение для заменителей Launchpad и прочих, кто держит голые F-клавиши глобально: пока
# эта программа впереди, F-клавиши — её (FKeyCapture.infoPlistKey).
/usr/libexec/PlistBuddy -c "Set :UsesFunctionKeys true" "$PLIST" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Add :UsesFunctionKeys bool true" "$PLIST"

# Copyright: the standard About panel (app menu ▸ About) and Finder's Get Info show it. The same
# line as AppIdentity.copyright, which "About" in Settings shows; a test keeps them equal.
/usr/libexec/PlistBuddy -c "Set :NSHumanReadableCopyright '© 2026 Pixmap Labs'" "$PLIST" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Add :NSHumanReadableCopyright string '© 2026 Pixmap Labs'" "$PLIST"

# Папки, которые программа принимает от системы: «Показать в Finder» при NSFileViewer и
# open -a с папкой (FileViewerRequest). Объявление — в scripts/document-types.plist; прежнее
# снимается, чтобы правка файла доходила до бандла, а не копилась поверх.
/usr/libexec/PlistBuddy -c "Delete :CFBundleDocumentTypes" "$PLIST" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Merge scripts/document-types.plist" "$PLIST"

# Localizations the OS should know about. Without them the bundle counted as English-only,
# and every SYSTEM menu — PDFKit's context menu, a text field's Cut/Copy/Paste — came up in
# English on a Russian Mac, whatever language the app's own strings spoke. Mixed
# localizations let the frameworks follow the system language even where the app has none.
/usr/libexec/PlistBuddy -c "Set :CFBundleDevelopmentRegion en" "$PLIST" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Add :CFBundleDevelopmentRegion string en" "$PLIST"
/usr/libexec/PlistBuddy -c "Delete :CFBundleLocalizations" "$PLIST" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Add :CFBundleLocalizations array" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :CFBundleLocalizations:0 string en" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :CFBundleLocalizations:1 string ru" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleAllowMixedLocalizations true" "$PLIST" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Add :CFBundleAllowMixedLocalizations bool true" "$PLIST"
mkdir -p "$APP/Contents/Resources/en.lproj" "$APP/Contents/Resources/ru.lproj"

/usr/libexec/PlistBuddy -c "Delete :FCXLGitBranch" "$PLIST" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Delete :NSLocalNetworkUsageDescription" "$PLIST" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Add :NSLocalNetworkUsageDescription string 'Totum Commander ищет компьютеры в локальной сети для подключения к общим папкам.'" "$PLIST"
# Объяснения для окон «доступ к папке». macOS спрашивает про Рабочий стол, Документы,
# Загрузки, съёмные и сетевые тома при ПЕРВОМ обращении — это одинаково для всех файловых
# менеджеров, кроме Finder, и обойти это нельзя. Но можно не оставлять человека в
# неведении: если этих ключей нет, в окне стоит пустое казённое предложение, а с ними —
# наши слова о том, зачем программе папка. Языковые варианты лежат в InfoPlist.strings.
for pair in \
    "NSDesktopFolderUsageDescription:Totum Commander показывает файлы Рабочего стола в панели и работает с ними по вашей команде." \
    "NSDocumentsFolderUsageDescription:Totum Commander показывает файлы папки «Документы» в панели и работает с ними по вашей команде." \
    "NSDownloadsFolderUsageDescription:Totum Commander показывает файлы папки «Загрузки» в панели и работает с ними по вашей команде." \
    "NSRemovableVolumesUsageDescription:Totum Commander показывает содержимое подключённых дисков и карт памяти." \
    "NSNetworkVolumesUsageDescription:Totum Commander показывает содержимое сетевых папок, к которым вы подключились."
do
    key="${pair%%:*}"; text="${pair#*:}"
    /usr/libexec/PlistBuddy -c "Delete :$key" "$PLIST" 2>/dev/null || true
    /usr/libexec/PlistBuddy -c "Add :$key string '$text'" "$PLIST"
done

cat > "$APP/Contents/Resources/ru.lproj/InfoPlist.strings" <<'STRINGS'
"NSDesktopFolderUsageDescription" = "Totum Commander показывает файлы Рабочего стола в панели и работает с ними по вашей команде.";
"NSDocumentsFolderUsageDescription" = "Totum Commander показывает файлы папки «Документы» в панели и работает с ними по вашей команде.";
"NSDownloadsFolderUsageDescription" = "Totum Commander показывает файлы папки «Загрузки» в панели и работает с ними по вашей команде.";
"NSRemovableVolumesUsageDescription" = "Totum Commander показывает содержимое подключённых дисков и карт памяти.";
"NSNetworkVolumesUsageDescription" = "Totum Commander показывает содержимое сетевых папок, к которым вы подключились.";
"NSLocalNetworkUsageDescription" = "Totum Commander ищет компьютеры в локальной сети для подключения к общим папкам.";
STRINGS

cat > "$APP/Contents/Resources/en.lproj/InfoPlist.strings" <<'STRINGS'
"NSDesktopFolderUsageDescription" = "Totum Commander shows the files on your Desktop in its panel and works with them when you ask it to.";
"NSDocumentsFolderUsageDescription" = "Totum Commander shows the files in your Documents folder in its panel and works with them when you ask it to.";
"NSDownloadsFolderUsageDescription" = "Totum Commander shows the files in your Downloads folder in its panel and works with them when you ask it to.";
"NSRemovableVolumesUsageDescription" = "Totum Commander shows what is on the disks and cards you plug in.";
"NSNetworkVolumesUsageDescription" = "Totum Commander shows what is in the network folders you connect to.";
"NSLocalNetworkUsageDescription" = "Totum Commander looks for computers on your local network so you can open their shared folders.";
STRINGS

/usr/libexec/PlistBuddy -c "Delete :NSBonjourServices" "$PLIST" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Add :NSBonjourServices array" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :NSBonjourServices:0 string _smb._tcp" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :NSBonjourServices:1 string _afpovertcp._tcp" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :NSBonjourServices:2 string _sftp-ssh._tcp" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :NSBonjourServices:3 string _ftp._tcp" "$PLIST"

# Bundle every non-system dylib INTO the .app so it runs on a Mac WITHOUT Homebrew.
# Without this the binary hard-references /opt/homebrew/... (mupdf, libssh2 + ~26
# transitive deps) and dyld aborts the app at launch on any clean machine — it only
# ever worked here because this is a dev box. dylibbundler copies the whole dependency
# tree into Contents/Frameworks and rewrites the load commands to @executable_path.
# MUST run BEFORE codesign: it rewrites the binary and would invalidate a prior signature.

# rclone — им работают облака: Google Drive, Dropbox, OneDrive и ещё десятки. Едет внутри
# бандла, чтобы человек НИЧЕГО не ставил руками и не открывал Терминал: он выбирает службу
# в нашем окне, разрешает доступ в браузере — и всё. Лицензия MIT, текст рядом.
echo "=== Embedding rclone ==="
"$(dirname "$0")/fetch-rclone.sh"
# Папка помощников собирается заново: снятый помощник (так было с мостом fcxl-mcp) не должен
# доживать в бандле от прошлой сборки и уезжать в выпуск — release.sh копирует этот бандл.
rm -rf "$APP/Contents/Helpers"
mkdir -p "$APP/Contents/Helpers"
cp third_party/rclone/rclone "$APP/Contents/Helpers/rclone"
chmod +x "$APP/Contents/Helpers/rclone"
cp third_party/rclone/LICENSE-rclone.txt "$APP/Contents/Resources/LICENSE-rclone.txt"

# ffmpeg — переводит звук, которого macOS не знает (WMA, APE, RealAudio, DTS, VOC), во FLAC
# для просмотрщика (AudioTranscoder). Собран только для звука, пара мегабайт; LGPL, текст рядом.
echo "=== Embedding ffmpeg (audio) ==="
"$(dirname "$0")/fetch-ffmpeg.sh"
cp third_party/ffmpeg/ffmpeg "$APP/Contents/Helpers/ffmpeg"
chmod +x "$APP/Contents/Helpers/ffmpeg"
cp third_party/ffmpeg/LICENSE-ffmpeg.txt "$APP/Contents/Resources/LICENSE-ffmpeg.txt"

# Standalone DjVu reader, shipped INSIDE our bundle so the commander can launch it as a
# separate program and the user still installs nothing. macOS has no DjVu support at all.
echo "=== Embedding DjVu viewer ==="
swift build "${SWIFT_BUILD_SYSTEM[@]}" -c "$CONFIG" --product FCXLDjVuViewer
VIEWER_APP="$APP/Contents/Library/FCXL DjVu Viewer.app"
mkdir -p "$VIEWER_APP/Contents/MacOS"
cp "$BIN/FCXLDjVuViewer" "$VIEWER_APP/Contents/MacOS/FCXLDjVuViewer"
cat > "$VIEWER_APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>FCXLDjVuViewer</string>
    <key>CFBundleIdentifier</key><string>com.fcxl.djvuviewer</string>
    <key>CFBundleName</key><string>FCXL DjVu Viewer</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>LSMinimumSystemVersion</key><string>15.0</string>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key><string>DjVu Document</string>
            <key>CFBundleTypeRole</key><string>Viewer</string>
            <key>LSItemContentTypes</key><array><string>com.lizardtech.djvu</string></array>
            <key>CFBundleTypeExtensions</key><array><string>djvu</string><string>djv</string></array>
        </dict>
    </array>
</dict>
</plist>
PLIST

# Ghostscript, shipped INSIDE the bundle so EPS/PS preview works with nothing installed.
# macOS dropped its own PostScript rasteriser in 10.15, so there is no system fallback.
# We ship the BINARY (not the library) and run it as a child process: PostScript is a full
# programming language, so a malformed file can loop forever — a child can be killed on a
# timeout, an in-process interpreter could not. Resource/ carries the init files and the
# base-35 fonts; without it the interpreter refuses to start.
echo "=== Embedding Ghostscript ==="
GS_BIN="$(command -v gs || true)"
if [ -n "$GS_BIN" ]; then
    GS_PREFIX="$(cd "$(dirname "$GS_BIN")/.." && pwd)"
    GS_DEST="$APP/Contents/Library/Ghostscript"
    GS_RES_SRC="$(/bin/ls -d "$GS_PREFIX"/share/ghostscript/*/Resource 2>/dev/null | head -1)"
    [ -d "$GS_RES_SRC" ] || GS_RES_SRC="$GS_PREFIX/share/ghostscript/Resource"
    if [ -d "$GS_RES_SRC" ]; then
        rm -rf "$GS_DEST"
        mkdir -p "$GS_DEST/bin" "$GS_DEST/share/ghostscript"
        cp "$GS_BIN" "$GS_DEST/bin/gs"
        cp -R "$GS_RES_SRC" "$GS_DEST/share/ghostscript/Resource"
        # Цветовые профили. Замер на нашей отрисовке (png16m) разницы не дал: CMYK выходит
        # побайтово одинаково с ними и без них. Но лежат они 256 КБ, а файлу, который
        # ССЫЛАЕТСЯ на профиль, без них рисовать нечем — кладём, раз есть.
        GS_ICC_SRC="$(/bin/ls -d "$GS_PREFIX"/share/ghostscript/*/iccprofiles 2>/dev/null | head -1)"
        [ -d "$GS_ICC_SRC" ] || GS_ICC_SRC="$GS_PREFIX/share/ghostscript/iccprofiles"
        if [ -d "$GS_ICC_SRC" ]; then
            cp -R "$GS_ICC_SRC" "$GS_DEST/share/ghostscript/iccprofiles"
        else
            echo "    (no iccprofiles beside Ghostscript — a colour-managed EPS falls back)"
        fi
        dylibbundler -od -b \
            -x "$GS_DEST/bin/gs" \
            -d "$GS_DEST/lib" \
            -p @executable_path/../lib
        # freetype из Homebrew с 2.15 собрана под новые macOS и ссылается на /usr/lib/libhvf.dylib,
        # которой в macOS 15 нет: gs там не запустится, а release.sh такой выпуск не пустит.
        # Ghostscript берёт из freetype только то, что было и в 2.14, — встраиваем сборку без
        # libhvf: свою копию из third_party/freetype-nohvf (её не унесёт уборка Homebrew), иначе
        # прежний кег Homebrew без неё.
        GS_FT="$GS_DEST/lib/libfreetype.6.dylib"
        if [ -f "$GS_FT" ] && otool -L "$GS_FT" | grep -q '/usr/lib/libhvf.dylib'; then
            FT_OLD=""
            for cand in third_party/freetype-nohvf/libfreetype.6.dylib \
                        /opt/homebrew/Cellar/freetype/*/lib/libfreetype.6.dylib; do
                [ -f "$cand" ] || continue
                otool -L "$cand" | grep -q '/usr/lib/libhvf.dylib' && continue
                FT_OLD="$cand"
                break
            done
            if [ -n "$FT_OLD" ]; then
                cp "$FT_OLD" "$GS_FT"
                chmod u+w "$GS_FT"
                install_name_tool -id @executable_path/../lib/libfreetype.6.dylib "$GS_FT" 2>/dev/null
                for dep in $(otool -L "$GS_FT" | awk 'NR > 1 { print $1 }' | grep '^/opt/homebrew/'); do
                    install_name_tool -change "$dep" "@executable_path/../lib/$(basename "$dep")" "$GS_FT" 2>/dev/null
                done
                codesign --force --sign - "$GS_FT" 2>/dev/null
                echo "    freetype without libhvf: $FT_OLD"
            else
                echo "    WARNING: freetype needs libhvf (macOS 26+) and no build without it was found —"
                echo "             put one into third_party/freetype-nohvf/ or the release will refuse"
            fi
        fi
        echo "    Ghostscript embedded ($(du -sh "$GS_DEST" | cut -f1))"
    else
        echo "    WARNING: Ghostscript Resource dir not found — EPS preview will not work"
    fi
else
    echo "    WARNING: gs not installed (brew install ghostscript) — EPS preview will not work"
fi

echo "=== Bundling libraries ==="
dylibbundler -od -b \
    -x "$APP/Contents/MacOS/TotumComXL" \
    -d "$APP/Contents/Frameworks" \
    -p @executable_path/../Frameworks

# The embedded viewer gets its OWN Frameworks folder. Sharing the commander's would save a
# few MB but cannot work: @executable_path resolves against whichever executable is running,
# so one shared libdjvulibre cannot reference its neighbours correctly for two executables
# at different bundle depths — pointing it at the viewer (4 levels up) made the commander
# look outside the bundle and abort at launch with "Library not loaded".
dylibbundler -od -b \
    -x "$VIEWER_APP/Contents/MacOS/FCXLDjVuViewer" \
    -d "$VIEWER_APP/Contents/Frameworks" \
    -p @executable_path/../Frameworks

# Каждый путь поиска библиотек — один раз. dylibbundler вписывает @executable_path/../Frameworks/
# на каждую зависимость, которая ищется через @rpath, и в программе и в просмотрщике DjVu их
# оказывалось по три. Прежние macOS это терпели, macOS 27 такую программу не запускает вовсе —
# «duplicate LC_RPATH» ещё до первой строки (так не открывались выпуски 1.8.7 и раньше).
# Лишние копии убираются по одной, пока не останется одна. До подписи: правка меняет файл.
rpaths_of() {
    otool -l "$1" | awk '/cmd LC_RPATH/ { getline; getline; print $2 }'
}
dedupe_rpaths() {
    local bin="$1" rp
    rpaths_of "$bin" | sort | uniq -d | while IFS= read -r rp; do
        while [ "$(rpaths_of "$bin" | grep -cxF "$rp")" -gt 1 ]; do
            install_name_tool -delete_rpath "$rp" "$bin" 2>/dev/null || break
        done
    done
}
echo "=== One copy of each library search path ==="
while IFS= read -r -d '' f; do
    if file "$f" | grep -q 'Mach-O'; then dedupe_rpaths "$f"; fi
done < <(find "$APP" -type f \( -perm -u+x -o -name '*.dylib' \) -print0)

# Запустится ли сборка на всех системах, начиная с Sequoia. Здесь — только предупреждение,
# чтобы библиотеки Homebrew, собранные под новую систему, были видны сразу, а не в день
# выпуска; release.sh с такой сборкой выпуск не делает.
echo "=== Checking it runs on macOS 15 and later ==="
python3 scripts/check_macos_compat.py "$APP" || echo "    WARNING: this build would not start on every macOS from 15 on"

# Выдвижная панель — вторая программа внутри этой (см. AppMode.swift).
# Собирается ЗДЕСЬ, после правки библиотек и до подписи: её исполняемый файл и её Frameworks
# — копии уже готовых, а своя папка библиотек нужна по той же причине, что у просмотрщика
# DjVu: @executable_path у каждой программы свой. Ресурсы и помощников (rclone, ffmpeg,
# Ghostscript) она берёт из внешней программы и копий не возит.
echo "=== Embedding the drawer program ==="
DRAWER_APP="$APP/Contents/Library/LoginItems/Totum Drawer.app"
rm -rf "$DRAWER_APP"
mkdir -p "$DRAWER_APP/Contents/MacOS" "$DRAWER_APP/Contents/Resources"
cp "$APP/Contents/MacOS/TotumComXL" "$DRAWER_APP/Contents/MacOS/TotumDrawer"
cp -R "$APP/Contents/Frameworks" "$DRAWER_APP/Contents/Frameworks"
cp "$APP/Contents/Resources/AppIcon.icns" "$DRAWER_APP/Contents/Resources/AppIcon.icns" 2>/dev/null || true
# Язык системных меню и окон — как у самой программы.
for lproj in "$APP/Contents/Resources/"*.lproj; do
    [ -d "$lproj" ] && cp -R "$lproj" "$DRAWER_APP/Contents/Resources/"
done
# Info.plist — от самой программы: версия, языки, объяснения запросов доступа те же. Своё:
# имя, идентификатор, «я — выдвижная панель», без значка в Dock и без приёма папок от системы.
DRAWER_PLIST="$DRAWER_APP/Contents/Info.plist"
cp "$APP/Contents/Info.plist" "$DRAWER_PLIST"
MAIN_ID="$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$APP/Contents/Info.plist")"
/usr/libexec/PlistBuddy -c "Set :CFBundleExecutable TotumDrawer" "$DRAWER_PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $MAIN_ID.drawer" "$DRAWER_PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleName 'Totum Drawer'" "$DRAWER_PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName 'Totum Drawer'" "$DRAWER_PLIST"
/usr/libexec/PlistBuddy -c "Add :FCXLAppMode string drawer" "$DRAWER_PLIST"
/usr/libexec/PlistBuddy -c "Add :LSUIElement bool true" "$DRAWER_PLIST"
/usr/libexec/PlistBuddy -c "Delete :CFBundleDocumentTypes" "$DRAWER_PLIST" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Delete :UsesFunctionKeys" "$DRAWER_PLIST" 2>/dev/null || true

# Signing. A STABLE identity is a convenience for the developer: macOS then remembers the
# permissions and firewall rules it granted, instead of asking again after every build.
#
# It used to be one unconditional line with the author's own certificate — under `set -e`.
# That certificate exists in no other keychain, so on any other Mac the build died exactly
# here, and release.sh (which runs this script) died with it: nobody but the author could
# build the program from this repository at all. Now the identity is CHOSEN: the one asked
# for, the author's if this machine really has it, ad hoc otherwise — and a refusal of the
# stable identity falls back instead of ending the build.
SIGN_ID="${FCXL_SIGN_ID:-}"
if [ -z "$SIGN_ID" ]; then
    PREFERRED="Apple Development: toysappleid@gmail.com (3P8J62VT66)"
    if security find-identity -v -p codesigning 2>/dev/null | grep -qF "$PREFERRED"; then
        SIGN_ID="$PREFERRED"
    else
        SIGN_ID="-"
    fi
fi
# Ad hoc — с правилом «узнавать выдвижную панель по имени», см. sign_app.sh.
if ! bash scripts/sign_app.sh "$APP" "$SIGN_ID"; then
    echo "    signing with '$SIGN_ID' failed — falling back to ad hoc"
    bash scripts/sign_app.sh "$APP" -
fi

if [ -n "${FCXL_NO_LAUNCH:-}" ]; then
    echo "=== Built, not launched ==="
    exit 0
fi
echo "=== Launching ==="
# Номера процессов программы, запущенной из бандла $1, — и только из него.
#
# Чья копия, решает файловая система (-ef — «тот же файл»), а не сравнение строк. Шаблон
# pkill -f с именем или путём бандла подводил трижды:
#   • скобки в «Totum Commander (новый).app» для шаблона — группа, а не сами скобки;
#   • шаблон без полного пути совпал с /Applications/Totum Commander.app, и копию, в которой
#     человек работал, закрыло посреди набора (2026-11-04);
#   • Launch Services отдаёт процессу путь с разложенными буквами: «й» там — «и» и отдельная
#     кратка (байты D0 B8 CC 86), а в скрипте и на диске она одна (D0 B9). Шаблон со словом
#     «новый» не совпадал никогда: прежняя копия оставалась жить, `open` выводил её вперёд,
#     и «новый пользователь» смотрел на старую сборку (2026-11-12). С путём сборки в шаблоне
#     было бы то же в папке с «й» или «ё», а «(» или «+» в её имени шаблон попросту ломают.
# Поэтому в шаблоне только хвост пути — общий для всех копий, без единой буквы вне ASCII.
# LC_ALL=C: под UTF-8 pgrep не ищет вовсе, если в аргументах любого процесса в системе
# попались байты, из которых буква не складывается (код 3, пустой список).
# Второй довод — хвост пути исполняемого файла: у выдвижной панели (вторая программа внутри
# бандла) он свой.
DRAWER_INSIDE="/Contents/Library/LoginItems/Totum Drawer.app/Contents/MacOS/TotumDrawer"
running_from() {
    local pid args exe inside="${2:-/Contents/MacOS/TotumComXL}"
    LC_ALL=C pgrep -lf "$inside" 2>/dev/null | while read -r pid args; do
        exe="${args%%"$inside"*}$inside"            # путь без аргументов запуска
        case "$exe" in /*) ;; *) continue ;; esac   # относительный путь — неизвестно чей
        if [ "$exe" -ef "$1$inside" ]; then echo "$pid"; fi
    done
}
# --fresh: the program as a NEW USER sees it. A second bundle with its own bundle identifier
# and therefore its own, always-empty settings: the developer's tabs, paths and colours stay
# untouched, both copies can stand side by side, and "first launch" can be looked at any time.
if [ "${1:-}" = "--fresh" ]; then
    FRESH="Totum Commander (новый).app"
    echo "=== Fresh copy: $FRESH ==="
    rsync -a --delete "$APP/" "$FRESH/"
    FP="$FRESH/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.fcxl.filecommander.fresh" "$FP"
    /usr/libexec/PlistBuddy -c "Set :CFBundleName 'Totum Commander (новый)'" "$FP"
    /usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName 'Totum Commander (новый)'" "$FP"
    # У выдвижной панели новой копии идентификатор тоже свой: с прежним система сочла бы её
    # той же программой, что панель основной копии, и вторую не запустила бы.
    FDP="$FRESH/Contents/Library/LoginItems/Totum Drawer.app/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.fcxl.filecommander.fresh.drawer" "$FDP"
    bash scripts/sign_app.sh "$FRESH" - 2>/dev/null
    # Every launch is a first launch.
    defaults delete com.fcxl.filecommander.fresh 2>/dev/null || true
    defaults delete com.fcxl.filecommander.fresh.drawer 2>/dev/null || true
    kill $(running_from "$FRESH" "$DRAWER_INSIDE") 2>/dev/null || true
    # Прежнюю копию закрыть: иначе `open` просто выведет её вперёд — со старой сборкой.
    # Ищется по самому бандлу, а не по имени: и скобки, и «й» в нём шаблону не по зубам
    # (см. running_from).
    kill $(running_from "$FRESH") 2>/dev/null || true
    sleep 0.3
    open "$FRESH"
    echo "=== Done (fresh) ==="
    exit 0
fi
# Kill the running copy of THIS build (and the .build app wrapper).
# By bundle, not by name: the fresh copy (--fresh) and the installed one share the executable
# name and must live on (see running_from).
kill $(running_from "$APP") 2>/dev/null || true
# И выдвижную панель этой сборки: она — отдельная программа и сама вместе с Totum не уходит,
# а её исполняемый файл только что заменён. Totum запустит новую, если панель включена.
kill $(running_from "$APP" "$DRAWER_INSIDE") 2>/dev/null || true
pkill -f "TotumComXLApp.app/Contents/MacOS/TotumComXL" 2>/dev/null || true
# A copy from elsewhere (the installed one) shares the settings, so it cannot run alongside —
# but it is asked to quit the ordinary way, never killed.
for other in $(pgrep -f "Totum Commander.app/Contents/MacOS/TotumComXL" 2>/dev/null); do
    bundle="$(ps -o command= -p "$other" | sed 's#/Contents/MacOS/TotumComXL.*##')"
    [ "$bundle" -ef "$APP" ] && continue           # this build's own copy, already on its way out
    echo "=== Asking the copy at $bundle to quit ==="
    osascript -e "tell application \"$bundle\" to quit" 2>/dev/null || echo "    it refused to quit — left running"
done
# То же с выдвижной панелью копии из другого места: идентификатор у них один, и пока та
# работает, панель этой сборки система не запустит.
for other in $(pgrep -f "Totum Drawer.app/Contents/MacOS/TotumDrawer" 2>/dev/null); do
    bundle="$(ps -o command= -p "$other" | sed 's#/Contents/MacOS/TotumDrawer.*##')"
    [ "$bundle" -ef "$APP/Contents/Library/LoginItems/Totum Drawer.app" ] && continue
    echo "=== Asking the drawer at $bundle to quit ==="
    osascript -e "tell application \"$bundle\" to quit" 2>/dev/null || echo "    it refused to quit — left running"
done
sleep 0.3
# Brought to the front, so it has keyboard focus and is usable at once. This does NOT drag the
# user to another desktop any more: the main window carries .moveToActiveSpace, so activating
# brings the window to whichever desktop is in front instead of switching to the window.
# --background launches without taking focus at all.
if [ "${1:-}" = "--background" ]; then
    open -g "$APP"
else
    open "$APP"
fi
echo "=== Done ==="
