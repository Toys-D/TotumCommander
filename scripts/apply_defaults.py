#!/usr/bin/env python3
"""Вшить в программу набор, записанный кнопкой «Определить по умолчанию».

Кнопка (Настройки ▸ любой раздел, только в сборке автора) складывает нынешние настройки
раздела в один файл:

    ~/Library/Application Support/TotumCommander/defaults-capture.json

Здесь он читается и кладётся ПОВЕРХ вшитого набора: записанное Totum — в
DefaultStyle.plist, записанное выдвижной панелью — в DrawerStyle.plist (её собственный
набор, ложится у неё поверх общего). Ключ, которого в файле нет, остаётся как был. Личное
(пути, язык, окна) не проходит — список тот же, что в capture_style.py и в
DefaultStyle.personalPrefixes. Если записан раздел «Цвета» у Totum, вместе с ним
берётся и свой рисунок курсора (DefaultCursorMask*.png).

После вшивания файл откладывается рядом (defaults-capture.applied-<дата>.json): сборка
автора читает только defaults-capture.json, и вшитое больше не лежит поверх набора.

    python3 scripts/apply_defaults.py            # вшить
    python3 scripts/apply_defaults.py --dry-run  # только показать отличия
    python3 scripts/apply_defaults.py --file путь/к/defaults-capture.json
"""
import base64
import datetime
import json
import pathlib
import plistlib
import shutil
import sys

from capture_style import is_personal, short

COMMANDER = "com.fcxl.filecommander"
DRAWER = "com.fcxl.filecommander.drawer"
SUPPORT = pathlib.Path.home() / "Library/Application Support/TotumCommander"
DATA_TAG = "$data"


def decode(value):
    """JSON не знает двоичных значений: они едут строкой base64 под меткой $data."""
    if isinstance(value, dict):
        if set(value) == {DATA_TAG} and isinstance(value[DATA_TAG], str):
            return base64.b64decode(value[DATA_TAG])
        return {k: decode(v) for k, v in value.items()}
    if isinstance(value, list):
        return [decode(v) for v in value]
    return value


def captured(root: dict, program: str):
    """Все записанные разделы программы одним словарём и их названия."""
    sections = root.get("programs", {}).get(program, {}).get("sections", {})
    values = {}
    for name in sorted(sections):
        for key, value in sections[name].get("values", {}).items():
            values[key] = decode(value)
    return values, sorted(sections)


def same(a, b) -> bool:
    """1 и 1.0 — одно и то же значение: JSON пишет целое там, где в наборе дробное."""
    if isinstance(a, bool) or isinstance(b, bool):
        return type(a) is type(b) and a == b
    return a == b


def overlay(plist_path: pathlib.Path, values: dict, root: pathlib.Path, dry: bool) -> int:
    shipped = plistlib.load(open(plist_path, "rb")) if plist_path.exists() else {}
    merged = dict(shipped)
    touched = 0
    for key in sorted(values):
        value = values[key]
        if is_personal(key):
            print(f"  - {key}: личное, не вшивается")
            continue
        if key not in shipped:
            print(f"  + {key}: {short(value)}")
        elif not same(shipped[key], value):
            print(f"  ~ {key}: {short(shipped[key])} -> {short(value)}")
        else:
            continue
        # Дробное в наборе остаётся дробным: 1 из JSON не должно стать целым «1».
        if key in shipped and isinstance(shipped[key], float) and isinstance(value, int) \
                and not isinstance(value, bool):
            value = float(value)
        merged[key] = value
        touched += 1
    print(f"{plist_path.relative_to(root)}: изменится ключей {touched} из {len(values)} записанных")
    if touched and not dry:
        with open(plist_path, "wb") as out:
            plistlib.dump(merged, out, sort_keys=True)
    return touched


def main() -> int:
    dry = "--dry-run" in sys.argv
    default_capture = SUPPORT / "defaults-capture.json"
    capture = default_capture
    if "--file" in sys.argv:
        capture = pathlib.Path(sys.argv[sys.argv.index("--file") + 1])
    root = pathlib.Path(__file__).resolve().parent.parent
    resources = root / "app/TotumComXL/Resources"
    if not capture.exists():
        print(f"нет файла набора: {capture}\n"
              "Сначала нажмите «Определить по умолчанию» в нужных разделах настроек.")
        return 1
    data = json.load(open(capture, encoding="utf-8"))

    total = 0
    for program, plist_name, title in ((COMMANDER, "DefaultStyle.plist", "Totum"),
                                       (DRAWER, "DrawerStyle.plist", "выдвижная панель")):
        values, sections = captured(data, program)
        if not sections:
            print(f"{title}: разделов не записано")
            continue
        print(f"{title}: разделы {', '.join(sections)}")
        total += overlay(resources / plist_name, values, root, dry)
        if program == COMMANDER and "colors" in sections:
            for own, shipped in (("cursor-mask.png", "DefaultCursorMask.png"),
                                 ("cursor-mask-artwork.png", "DefaultCursorMaskArtwork.png")):
                source, target = SUPPORT / own, resources / shipped
                if source.exists() and (not target.exists()
                                        or source.read_bytes() != target.read_bytes()):
                    print(f"  ~ {shipped}: свой рисунок курсора")
                    total += 1
                    if not dry:
                        shutil.copyfile(source, target)
    if dry:
        print("ничего не записано (--dry-run)")
        return 0
    print(f"готово, изменений: {total}")
    # Вшитое больше не должно действовать из файла: сборка автора при запуске кладёт его
    # поверх набора программы, и правка набора другим путём (capture_style.py, руками) была
    # бы у автора не видна — он проверял бы не тот вид, что получат люди. Файл не стирается,
    # а откладывается рядом: что вшито и когда, видно и потом.
    if capture == default_capture:
        applied = applied_name(capture)
        capture.rename(applied)
        print(f"файл набора отложен: {applied.name} — сборка автора его больше не читает")
    return 0


def applied_name(capture: pathlib.Path) -> pathlib.Path:
    """defaults-capture.json → defaults-capture.applied-2026-12-17-153000.json, без затирания."""
    stamp = datetime.datetime.now().strftime("%Y-%m-%d-%H%M%S")
    candidate = capture.with_name(f"{capture.stem}.applied-{stamp}{capture.suffix}")
    number = 2
    while candidate.exists():
        candidate = capture.with_name(f"{capture.stem}.applied-{stamp}-{number}{capture.suffix}")
        number += 1
    return candidate


if __name__ == "__main__":
    sys.exit(main())
