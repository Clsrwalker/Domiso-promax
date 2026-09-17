from __future__ import annotations

import contextlib
import importlib
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import mido
import domiso_midi_prepare as engine


def write_fixture(path: Path) -> None:
    mid = mido.MidiFile(type=1, ticks_per_beat=480)
    conductor = mido.MidiTrack()
    conductor.extend([mido.MetaMessage("set_tempo", tempo=500000),
                      mido.MetaMessage("set_tempo", tempo=1000000, time=1920),
                      mido.MetaMessage("end_of_track", time=5760)])
    mid.tracks.append(conductor)
    for index, pitch in enumerate((72, 60, 48)):
        track = mido.MidiTrack()
        track.append(mido.MetaMessage("track_name", name=("Violin", "Piano", "Bass")[index]))
        track.append(mido.Message("program_change", channel=index, program=(40, 0, 32)[index]))
        for n in range(16):
            note = pitch + (0, 2, 4, 5, 7, 5, 4, 2)[n % 8]
            track.append(mido.Message("note_on", note=note, velocity=75 + index * 10, channel=index))
            track.append(mido.Message("note_off", note=note, channel=index, time=360))
            track.append(mido.Message("control_change", control=1, value=0, channel=index, time=120))
        mid.tracks.append(track)
    mid.save(path)


class MidiPreparationTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.midi = self.root / "测试 melody.mid"
        write_fixture(self.midi)

    def test_original_variable_tempo_voice_and_velocity(self):
        result = engine.prepare(self.midi, "yihuan", "original")
        self.assertEqual(result["tempos"], [(0.0, 120.0), (2000.0, 60.0)])
        self.assertEqual(result["duration_ms"], 14000.0)
        self.assertEqual({n[4] for n in result["notes"]}, {"A", "B", "C"})
        lead = [n for n in result["notes"] if n[4] == "A"]
        self.assertEqual(lead[0], (0.0, 375.0, 72, 75, "A"))
        self.assertEqual(lead[4][0:2], (2000.0, 2750.0))
        self.assertEqual(len(result["notes"]), 48)

    def test_default_tempo_before_first_tempo_event(self):
        mid = mido.MidiFile()
        track = mido.MidiTrack([
            mido.Message("note_on", note=60, velocity=80),
            mido.MetaMessage("set_tempo", tempo=1000000, time=480),
            mido.Message("note_off", note=60, time=480),
        ])
        mid.tracks.append(track)
        mid.save(self.midi)
        result = engine.prepare(self.midi, "yihuan", "original")
        self.assertEqual(result["notes"][0][0:2], (0.0, 1500.0))
        self.assertEqual(result["tempos"], [(0.0, 120.0), (500.0, 60.0)])
        arranged = engine.prepare(self.midi, "genshin", "literal_melodylock")
        self.assertEqual(arranged["tempos"][0], (0.0, 120.0))

    def test_overlap_fifo_and_sustain(self):
        mid = mido.MidiFile(ticks_per_beat=480)
        track = mido.MidiTrack([
            mido.Message("note_on", note=60, velocity=70),
            mido.Message("note_on", note=60, velocity=90, time=120),
            mido.Message("note_off", note=60, time=120),
            mido.Message("control_change", control=64, value=127),
            mido.Message("note_on", note=60, velocity=0, time=120),
            mido.Message("control_change", control=64, value=0, time=120),
            mido.Message("note_on", note=60, velocity=80),
            mido.Message("note_off", note=60, time=120),
        ])
        mid.tracks.append(track)
        mid.save(self.midi)
        result = engine.prepare(self.midi, "genshin", "original")
        self.assertEqual(result["notes"], [(0.0, 250.0, 60, 70, "A"),
                                           (125.0, 500.0, 60, 90, "A"),
                                           (500.0, 625.0, 60, 80, "A")])

    def test_all_registered_recipes_use_numeric_path(self):
        specs = engine.recipes()
        self.assertEqual(len(specs), 31)
        modules = [importlib.import_module(Path(spec.args[0]).stem) for spec in specs]
        # A hook that serializes score tokens or creates an output path is not a
        # direct adapter. Forbid every existing exporter boundary in this test.
        forbidden = ("serialize_voice", "serialize_voice_yihuan", "serialize_voice_horn",
                     "next_script_output_path", "next_output_path", "next_output_paths",
                     "next_version_paths", "next_duet_output_paths", "next_smooth_version_paths",
                     "next_interpreted_version_paths", "next_ensemble_paths", "render_text")
        with contextlib.ExitStack() as stack:
            for mod in modules:
                for name in forbidden:
                    if hasattr(mod, name):
                        stack.enter_context(mock.patch.object(mod, name, side_effect=AssertionError(f"TXT boundary called: {mod.__name__}.{name}")))
            for spec in specs:
                with self.subTest(recipe=spec.name):
                    data = engine.prepare(self.midi, spec.target, spec.name)
                    self.assertEqual(data["recipe"], spec.name)
                    self.assertTrue(data["notes"])
                    self.assertGreater(data["duration_ms"], 0)
                    if spec.target in engine.PLAYABLE:
                        self.assertTrue(all(n[2] in engine.PLAYABLE[spec.target] for n in data["notes"]))
                    self.assertTrue(all(n[0] < n[1] and n[4] in "ABC" for n in data["notes"]))
        self.assertEqual(list(self.root.iterdir()), [self.midi])

    def test_sustain_on_separate_track_and_sysex(self):
        mid = mido.MidiFile(type=1, ticks_per_beat=480)
        mid.tracks.append(mido.MidiTrack([
            mido.Message("sysex", data=[1, 2, 3]),
            mido.Message("control_change", channel=0, control=64, value=127),
            mido.Message("control_change", channel=0, control=64, value=0, time=960),
        ]))
        mid.tracks.append(mido.MidiTrack([
            mido.Message("note_on", channel=0, note=60, velocity=80),
            mido.Message("note_off", channel=0, note=60, time=480),
        ]))
        mid.save(self.midi)
        result = engine.prepare(self.midi, "genshin", "original")
        self.assertEqual(result["notes"], [(0.0, 1000.0, 60, 80, "A")])

    def test_recipe_changes_result_and_default_is_melodylock(self):
        default = engine.prepare(self.midi, "genshin")
        original = engine.prepare(self.midi, "genshin", "original")
        self.assertEqual(default["recipe"], "literal_melodylock")
        self.assertNotEqual(default["notes"], original["notes"])
        with self.assertRaisesRegex(ValueError, "not available"):
            engine.prepare(self.midi, "sky", "literal_melodylock")

    def test_protocol_and_atomic_ready_error_cancel(self):
        output, status, cancel = (self.root / name for name in ("job.events", "job.ini", "job.cancel"))
        args = [str(self.midi), "--output", str(output), "--status-file", str(status), "--recipe", "original"]
        self.assertEqual(engine.main(args), 0)
        text = output.read_text(encoding="utf-8-sig")
        self.assertTrue(text.startswith("DOMISO_EVENTS\t1\n"))
        self.assertIn("META\tnote_count\t48\n", text)
        self.assertIn("TEMPO\t2000.000\t60\n", text)
        self.assertIn("status=ready", status.read_text(encoding="utf-16"))
        output.write_text("stale")
        self.assertEqual(engine.main(args + ["--recipe", "unknown"]), 2)
        self.assertFalse(output.exists())
        self.assertIn("status=failed", status.read_text(encoding="utf-16"))
        cancel.touch()
        self.assertEqual(engine.main(args + ["--cancel-file", str(cancel)]), 3)
        self.assertFalse(output.exists())
        self.assertIn("status=cancelled", status.read_text(encoding="utf-16"))

    def test_input_cannot_be_used_as_output(self):
        before = self.midi.read_bytes()
        self.assertEqual(engine.main([str(self.midi), "--output", str(self.midi)]), 2)
        self.assertEqual(before, self.midi.read_bytes())

    def test_export_remains_explicit(self):
        output = self.root / "export.txt"
        self.assertEqual(engine.main([str(self.midi), "--target", "yihuan", "--export-txt", str(output)]), 0)
        text = output.read_text(encoding="utf-8-sig")
        self.assertIn("Voice A", text)
        self.assertIn("rollback=9999", text)
        self.assertFalse(list(self.root.glob("*.events")))

    def test_each_recipe_explicit_export_serializer(self):
        for spec in engine.recipes():
            with self.subTest(recipe=spec.name):
                output = self.root / f"{spec.name}.txt"
                engine.export_txt(self.midi, spec.target, spec.name, "auto", output)
                self.assertIn("Voice A", output.read_text(encoding="utf-8-sig"))

    def test_reject_unsupported_independent_sequences(self):
        mid = mido.MidiFile(type=2)
        mid.tracks.append(mido.MidiTrack([mido.Message("note_on", note=60)]))
        mid.save(self.midi)
        with self.assertRaisesRegex(ValueError, "type 2"):
            engine.prepare(self.midi, "genshin")

    def test_generate_log_handles_shell_characters_without_shell(self):
        source = self.root / "音乐 & %PATH% (test).mid"
        source.write_bytes(self.midi.read_bytes())
        log = self.root / "导出 & 日志.log"
        out = self.root / "output & test"
        manifest = self.root / "manifest.json"
        result = engine.main(["--generate", str(source), "--target", "genshin", "--scripts", "literal_melodylock",
                              "--out-dir", str(out), "--report-dir", str(out), "--manifest-file", str(manifest),
                              "--generate-log", str(log)])
        self.assertEqual(result, 0)
        self.assertIn("STATUS=done", log.read_text(encoding="utf-8"))
        self.assertIn("OUTPUT=", log.read_text(encoding="utf-8"))
        self.assertEqual(len(list(out.rglob("*.txt"))), 1)


if __name__ == "__main__":
    unittest.main()
