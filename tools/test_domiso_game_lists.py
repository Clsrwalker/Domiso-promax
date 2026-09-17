#!/usr/bin/env python3
from __future__ import annotations

import configparser
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "Domiso" / "DoMiSo.ahk"
SETTING = ROOT / "Domiso" / "dist" / "setting.ini"


def explicit_game(path: str) -> str:
    name = Path(path).name.lower()
    if "_domiso_script_sky" in name:
        return "sky"
    if "_domiso_script_yihuan" in name:
        return "yihuan"
    if any(
        marker in name
        for marker in (
            "_domiso_script_guitar",
            "_domiso_script_horn",
            "_domiso_script_literal_arranged",
        )
    ):
        return "other"
    return ""


def migration_game(path: str) -> str:
    game = explicit_game(path)
    return game if game in {"yihuan", "genshin", "sky"} else "genshin"


def read_ini(path: Path) -> configparser.ConfigParser:
    parser = configparser.ConfigParser(interpolation=None, strict=False)
    parser.optionxform = str
    raw = path.read_bytes()
    text = None
    for encoding in ("utf-16", "utf-8-sig", "utf-8", "gbk", "mbcs"):
        try:
            text = raw.decode(encoding)
            break
        except (UnicodeDecodeError, LookupError):
            continue
    assert text is not None
    parser.read_string(text)
    return parser


def assert_source_contract() -> None:
    source = SOURCE.read_text(encoding="utf-8-sig")
    for section in ("txtlist_yihuan", "txtlist_genshin", "txtlist_sky"):
        assert section in source
    assert "txt_list_game_ddl_options(gameChoose)" in source
    assert (
        'Return "x78 y18 w180 h120 AltSubmit r3 '
        'vtxt_list_game_select gtxt_list_game_select Choose" gameChoose'
    ) in source
    assert "txt_list_gui_control_self_test()" in source
    assert "txt_list_save_settings()" in source
    assert "txt_list_load_settings(newGame)" in source
    assert "txt_list_path_matches_game(A_LoopFileFullPath, gameId)" in source
    assert "txtlist_profiles, migrationVersion" in source
    assert "IniDelete, %iniFile%, txtlist" not in source
    assert "--txt-list-self-test" in source


def inspect_legacy_list() -> dict[str, int]:
    counts = {"yihuan": 0, "genshin": 0, "sky": 0, "missing": 0}
    if not SETTING.exists():
        return counts
    parser = read_ini(SETTING)
    if not parser.has_section("txtlist"):
        return counts
    total = parser.getint("txtlist", "count", fallback=0)
    seen: dict[str, set[str]] = {game: set() for game in ("yihuan", "genshin", "sky")}
    for index in range(1, total + 1):
        path = parser.get("txtlist", f"item{index}", fallback="").strip()
        if not path or not Path(path).is_file():
            counts["missing"] += 1
            continue
        game = migration_game(path)
        key = path.casefold()
        if key not in seen[game]:
            seen[game].add(key)
            counts[game] += 1
    return counts


def main() -> None:
    assert explicit_game("x_domiso_script_sky8_handpan_v1.txt") == "sky"
    assert explicit_game("x_domiso_script_yihuan_ballad36_v1.txt") == "yihuan"
    assert explicit_game("x_domiso_script_guitar_v1.txt") == "other"
    assert migration_game("x_domiso_script_literal_v1.txt") == "genshin"
    assert_source_contract()
    counts = inspect_legacy_list()
    print("PASS: per-game TXT List source/UI/migration contract")
    print(
        "Legacy preview: "
        f"Yihuan={counts['yihuan']} "
        f"Genshin={counts['genshin']} "
        f"Sky={counts['sky']} "
        f"missing={counts['missing']}"
    )


if __name__ == "__main__":
    main()
