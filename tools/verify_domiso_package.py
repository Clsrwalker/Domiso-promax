"""Read-only release verification; never launches the AHK application.

PE resources are parsed as bytes; the executable is not loaded or executed.
The optional compiled follower self-check is performed by the host build
script, not by this package verifier. pefile is a PyInstaller build dependency.
"""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path


def digest(path: Path) -> str:
    with path.open("rb") as source:
        return hashlib.file_digest(source, "sha256").hexdigest()


def embedded_follower(executable: Path, expected_hash: str) -> list[dict]:
    import pefile
    pe = pefile.PE(str(executable), fast_load=True)
    records = []
    try:
        pe.parse_data_directories(directories=[pefile.DIRECTORY_ENTRY["IMAGE_DIRECTORY_ENTRY_RESOURCE"]])
        for kind in pe.DIRECTORY_ENTRY_RESOURCE.entries:
            if kind.id != 10:  # RT_RCDATA
                continue
            for name in kind.directory.entries:
                for language in name.directory.entries:
                    location = language.data.struct
                    data = pe.get_data(location.OffsetToData, location.Size)
                    value = hashlib.sha256(data).hexdigest()
                    if value == expected_hash.lower():
                        records.append({"resource": str(name.name) if name.name else str(name.id),
                                        "size": len(data), "sha256": value})
    finally:
        pe.close()
    if len(records) != 1:
        raise ValueError(f"Expected exactly one embedded host matching its manifest; found {len(records)}")
    return records


def verify(folder: Path) -> dict:
    folder = folder.resolve(strict=True)
    manifest_path = folder / "build-manifest.json"
    manifest = json.loads(manifest_path.read_text(encoding="utf-8-sig"))
    expected = {"build-manifest.json"}
    for item in manifest["files"]:
        path = (folder / item["path"]).resolve(strict=True)
        if not path.is_relative_to(folder) or not path.is_file() or path.is_symlink():
            raise ValueError(f"Unsafe package manifest path: {item['path']}")
        if path.stat().st_size != item["size"] or digest(path) != item["sha256"].lower():
            raise ValueError(f"Package hash/size mismatch: {item['path']}")
        if item["path"] in expected:
            raise ValueError(f"Duplicate package manifest path: {item['path']}")
        expected.add(item["path"])
    actual = {str(path.relative_to(folder)).replace("\\", "/") for path in folder.rglob("*") if path.is_file()}
    if actual != expected:
        raise ValueError(f"Package whitelist mismatch: missing={expected - actual}, unexpected={actual - expected}")
    entry = folder / manifest["entry"]
    if entry.read_bytes()[:2] != b"MZ":
        raise ValueError("Main executable has no MZ header")
    embedded = manifest["embedded_follower"]
    if not embedded["self_check"]["ok"] or embedded["self_check"]["audio_opened"] or embedded["self_check"]["keys_sent"]:
        raise ValueError("Follower safe self-check is absent or did not pass")
    if embedded["version"] != manifest["version"]:
        raise ValueError("Application and follower versions differ")
    host_resources = embedded_follower(entry, embedded["sha256"])
    return {"ok": True, "package": str(folder), "version": manifest["version"],
            "entry": str(entry), "entry_sha256": digest(entry),
            "manifest_sha256": digest(manifest_path), "files_verified": len(expected),
            "embedded_follower": host_resources, "application_launched": False,
            "audio_opened": False, "keys_sent": False}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    parser.add_argument("--report", type=Path, required=True)
    args = parser.parse_args()
    result = verify(args.folder)
    args.report.parent.mkdir(parents=True, exist_ok=True)
    with args.report.open("x", encoding="utf-8") as target:
        json.dump(result, target, ensure_ascii=False, indent=2)
        target.write("\n")
    print(json.dumps(result, ensure_ascii=False, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
