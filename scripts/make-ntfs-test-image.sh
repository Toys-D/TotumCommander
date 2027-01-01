#!/bin/bash
# Пустой том NTFS в обычном файле — для проверок записи на NTFS (tests/filesystem/ntfs_writer_test.cpp).
# Форматирует утилита из macOS, которой нужен диск, поэтому образ на время подключается без
# монтирования. Форматируется только устройство, подключённое именно из этого файла.
set -euo pipefail
IMG="${1:-$(cd "$(dirname "$0")/.." && pwd)/build/tests/ntfs-empty.img}"
FORMATTER=/System/Library/Filesystems/ntfs.fs/Contents/Resources/BootCampFormatter
[ -x "$FORMATTER" ] || { echo "В этой macOS нет форматировщика NTFS: $FORMATTER" >&2; exit 1; }
mkdir -p "$(dirname "$IMG")"
IMG="$(cd "$(dirname "$IMG")" && pwd -P)/$(basename "$IMG")"
rm -f "$IMG"
mkfile -n 8m "$IMG"
DEV=$(hdiutil attach -nomount -imagekey diskimage-class=CRawDiskImage "$IMG" 2>/dev/null | awk 'NR==1{print $1}')
trap 'hdiutil detach "$DEV" >/dev/null 2>&1 || true; rm -f "$IMG.plist"' EXIT
hdiutil info -plist > "$IMG.plist"
python3 -I - "$IMG" "$DEV" "$(stat -f %z "$IMG")" <<'PY' || { echo "Устройство $DEV — не этот образ, не форматирую" >&2; exit 1; }
import os, plistlib, re, sys
image, device, size = sys.argv[1:]
with open(image + ".plist", "rb") as f:
    images = plistlib.load(f)["images"]
mine = any(os.path.realpath(i.get("image-path", "")) == image
           and i.get("blockcount", 0) * i.get("blocksize", 512) == int(size)
           and any(e.get("dev-entry") == device for e in i["system-entities"]) for i in images)
sys.exit(0 if mine and re.fullmatch(r"/dev/disk\d+", device) else 1)
PY
"$FORMATTER" -v TEST "$DEV"
echo "$IMG"
