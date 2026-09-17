"""No audio/keys: verify legacy memory import without modifying old databases."""
import os
import sqlite3
import tempfile
from contextlib import closing
from pathlib import Path
from unittest.mock import patch
from .heard_melody import HeardMelodyMemory


def main():
    with tempfile.TemporaryDirectory(prefix="lyrio-migration-test-") as directory:
        root = Path(directory)
        with patch.dict(os.environ, {"LOCALAPPDATA": str(root)}):
            old = root / "Domiso/F4/heard-melodies.sqlite3"
            memory = HeardMelodyMemory(old)
            for i in range(16):
                memory.observe(i % 21, 1000+i*250, .99, .99)
            memory.close()
            assert not memory.last_error
            before = old.read_bytes()
            new = root / "Lyrio/F4/heard-melodies.sqlite3"
            restored = HeardMelodyMemory(new)
            assert not restored.last_error and restored.state.stored_phrases == 1
            restored.close()
            assert old.read_bytes() == before
            # Existing destination takes precedence over the legacy library.
            with closing(sqlite3.connect(new)) as db, db:
                db.execute("DELETE FROM phrases")
            restored = HeardMelodyMemory(new)
            assert restored.state.stored_phrases == 0
            restored.close()
            isolated = HeardMelodyMemory(root / "isolated.sqlite3")
            assert isolated.state.stored_phrases == 0
            isolated.close()
        with patch.dict(os.environ, {"LOCALAPPDATA": str(root / "corrupt")}):
            bad = root / "corrupt/Domiso/F4/heard-melodies.sqlite3"
            bad.parent.mkdir(parents=True)
            bad.write_bytes(b"not a database")
            target = root / "corrupt/Lyrio/F4/heard-melodies.sqlite3"
            rejected = HeardMelodyMemory(target)
            assert rejected.last_error and not target.exists()
            rejected.close()
            assert bad.read_bytes() == b"not a database"
    print("PASS: legacy migration, source preservation, existing target priority, isolated DB, corrupt-source safety")


if __name__ == "__main__":
    main()
