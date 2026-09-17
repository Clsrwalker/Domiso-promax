"""Packaged local calibration jobs. Importing this module opens no hardware.

Record/verify are explicit own-only workflows; keys are observed, never sent.
Progress and results are atomic UTF-8 JSON. Normal capture loops are bounded;
the host may terminate the helper if a native driver blocks during open/close.
"""
from __future__ import annotations

from collections import Counter
from contextlib import ExitStack
from dataclasses import dataclass
import importlib
import json
import math
import os
from pathlib import Path
import queue
import sys
import time
import uuid

from .common import INSTRUMENTS, SAMPLE_RATE


def atomic_json(path: Path, value: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(path.name + "." + uuid.uuid4().hex + ".tmp")
    try:
        with temporary.open("x", encoding="utf-8") as stream:
            json.dump(value, stream, ensure_ascii=False, allow_nan=False, indent=2)
            stream.write("\n")
        os.replace(temporary, path)
    finally:
        temporary.unlink(missing_ok=True)


def bundled_bank_path() -> Path:
    if hasattr(sys, "_MEIPASS"):
        return Path(sys._MEIPASS) / "follower_assets" / "acoustic_templates.npz"
    return Path(__file__).resolve().parents[2] / "artifacts/f4-optimization-20260915/acoustic_templates.npz"


def bundled_manifest_path() -> Path:
    if hasattr(sys, "_MEIPASS"):
        return Path(sys._MEIPASS) / "follower_models" / "manifest.json"
    return Path(__file__).resolve().parents[2] / "Domiso/follower_runtime/models/manifest.json"


def absolute_path(value, name: str) -> Path:
    if not isinstance(value, str) or not value.strip() or not Path(value).is_absolute():
        raise ValueError(f"{name} must be an absolute path")
    return Path(value).resolve()


def positive_integer(value, name: str) -> int:
    if isinstance(value, bool):
        raise ValueError(f"{name} must be a positive integer")
    try:
        number = int(str(value))
    except (TypeError, ValueError):
        raise ValueError(f"{name} must be a positive integer") from None
    if number <= 0:
        raise ValueError(f"{name} must be a positive integer")
    return number


@dataclass(frozen=True)
class CalibrationJob:
    mode: str
    instrument: str | None
    game_pid: int | None
    output_dir: Path
    profile_path: Path
    result_path: Path
    progress_path: Path
    bank_path: Path
    input_profile: Path | None = None
    cancel_path: Path | None = None
    keys: str = "zxcvbnmasdfghjqwertyu"
    device_index: int | None = None
    wait_seconds: float = 45.0
    max_seconds: float = 360.0

    @classmethod
    def parse(cls, value: dict, job_path: Path):
        if not isinstance(value, dict) or value.get("mode") not in {"record", "verify", "import", "validate"}:
            raise ValueError("mode must be record, verify, import or validate")
        mode = value["mode"]
        paths = {name: absolute_path(value.get(name), name) for name in
                 ("output_dir", "profile_path", "result_path", "progress_path")}
        bank = absolute_path(value["bank_path"], "bank_path") if value.get("bank_path") else bundled_bank_path().resolve()
        input_profile = absolute_path(value["input_profile"], "input_profile") if mode == "import" else None
        cancel = absolute_path(value["cancel_path"], "cancel_path") if value.get("cancel_path") else None
        protected = {job_path, bank, paths["profile_path"], paths["profile_path"].with_suffix(".npz")}
        if input_profile:
            protected.update((input_profile, input_profile.with_suffix(".npz")))
        output_files = [paths["result_path"], paths["progress_path"], paths["output_dir"] / "calibration_report.json"]
        if cancel:
            output_files.append(cancel)
        if len(set(output_files)) != len(output_files) or set(output_files) & protected:
            raise ValueError("job outputs/cancellation must differ from profile, bank and job inputs")
        if paths["profile_path"].suffix.lower() != ".json":
            raise ValueError("profile_path must end in .json")
        instrument = value.get("instrument") or None
        if mode in {"record", "verify"} and instrument not in INSTRUMENTS:
            raise ValueError("record/verify require an explicit own instrument")
        pid = positive_integer(value.get("game_pid"), "game_pid") if mode in {"record", "verify"} else None
        keys = str(value.get("keys", "zxcvbnmasdfghjqwertyu")).lower().replace(",", "").replace(" ", "")
        if len(keys) != 21 or len(set(keys)) != 21 or not keys.isascii() or not keys.isalpha():
            raise ValueError("keys must contain21 distinct ASCII letters in low-to-high order")
        device = None
        if value.get("device_index") not in (None, ""):
            device = 0 if str(value["device_index"]) == "0" else positive_integer(value["device_index"], "device_index")
        wait, duration = float(value.get("wait_seconds", 45)), float(value.get("max_seconds", 360))
        if not math.isfinite(wait) or not .1 <= wait <= 300 or not math.isfinite(duration) or not 10 <= duration <= 600:
            raise ValueError("invalid bounded capture time limits")
        return cls(mode, instrument, pid, **paths, bank_path=bank, input_profile=input_profile,
                   cancel_path=cancel, keys=keys, device_index=device, wait_seconds=wait, max_seconds=duration)


class JobCancelled(RuntimeError):
    pass


def check_cancel(job: CalibrationJob) -> None:
    if job.cancel_path is not None and job.cancel_path.exists():
        raise JobCancelled("cancel_requested")


class WindowsRecordingBackend:
    """Hardware adapter created only by an explicit record/verify action."""
    def __init__(self, job: CalibrationJob):
        import ctypes
        from ctypes import wintypes
        if os.name != "nt":
            raise RuntimeError("Windows foreground recording is required")
        self.job, self.ctypes, self.wintypes = job, ctypes, wintypes
        self.user32 = ctypes.WinDLL("user32", use_last_error=True)
        self.user32.GetForegroundWindow.restype = wintypes.HWND
        self.user32.GetWindowThreadProcessId.argtypes = (wintypes.HWND, ctypes.POINTER(wintypes.DWORD))
        self.user32.GetAsyncKeyState.argtypes = (ctypes.c_int,)
        self.user32.GetAsyncKeyState.restype = ctypes.c_short
        self.stack = ExitStack()
        self.capture = None

    def now_ms(self):
        return time.perf_counter_ns() / 1_000_000.0

    def foreground_matches(self):
        pid = self.wintypes.DWORD()
        self.user32.GetWindowThreadProcessId(self.user32.GetForegroundWindow(), self.ctypes.byref(pid))
        return pid.value == self.job.game_pid

    def f8_down(self):
        return bool(self.user32.GetAsyncKeyState(0x77) & 0x8000)

    def keys_down(self):
        return [bool(self.user32.GetAsyncKeyState(ord(key.upper())) & 0x8000) for key in self.job.keys]

    def idle(self):
        time.sleep(.01)

    def __enter__(self):
        import pyaudiowpatch as pyaudio
        from .audio_capture import CallbackCapture
        try:
            manager = self.stack.enter_context(pyaudio.PyAudio())
            self.device = manager.get_default_wasapi_loopback() if self.job.device_index is None else manager.get_device_info_by_index(self.job.device_index)
            rate = int(round(float(self.device["defaultSampleRate"])))
            if rate not in (SAMPLE_RATE, 48000):
                raise ValueError("capture endpoint must use16000 or48000Hz")
            if not self.foreground_matches():
                raise JobCancelled("foreground_lost_before_audio_open")
            self.capture = self.stack.enter_context(CallbackCapture(manager, self.device, max_packets=64))
            self.sample_rate, self.channels = self.capture.sample_rate, self.capture.channels
            return self
        except BaseException:
            self.stack.close()
            raise

    def get(self):
        return self.capture.get(timeout=.002)

    def __exit__(self, *args):
        return self.stack.__exit__(*args)


def capture_recording(job: CalibrationJob, target_notes: tuple[int, ...], publish,
                      *, backend_factory=WindowsRecordingBackend) -> dict:
    """Bounded consumer/controller, injectable for hardware-free host tests."""
    from .calibration_recording import OwnOnlyRecording, RecordingConfig
    backend = backend_factory(job)
    wait_until = backend.now_ms() + job.wait_seconds * 1000
    publish("waiting", "请切换到游戏，只弹自己的乐器；F8可取消。", accepted_notes=0, accepted_trials=0)
    while not backend.foreground_matches():
        check_cancel(job)
        if backend.f8_down():
            raise JobCancelled("F8_cancelled")
        if backend.now_ms() >= wait_until:
            raise RuntimeError("game_foreground_timeout")
        backend.idle()
    check_cancel(job)
    if backend.f8_down():
        raise JobCancelled("F8_cancelled")
    config = RecordingConfig(max_seconds=job.max_seconds)
    with backend:
        opened = backend.now_ms()
        session = OwnOnlyRecording(backend.sample_rate, job.instrument, own_only=True, config=config,
            metadata={"device_name": str(backend.device["name"]), "device_index": int(backend.device["index"]),
                      "channels_averaged": backend.channels, "game_pid": job.game_pid,
                      "key_order_low_to_high": job.keys, "timestamp_source": "foreground_key_poll", "poll_ms": 2.0,
                      "job_mode": job.mode})
        session.capture_opened(opened)
        if not backend.foreground_matches():
            raise JobCancelled("foreground_lost_before_arming")
        previous, last_poll = backend.keys_down(), opened
        session.arm(opened)
        last_audio, last_status, evaluated_event = opened, -math.inf, 0
        counts, report = Counter(), None
        def status(now, message=None):
            remaining = [n for n in target_notes if counts[n] < 2]
            next_note = remaining[0] if remaining else -1
            ready_at = (session.events[-1]["sent_ms"]+config.pre_ms+config.post_ms+200
                        if session.events else opened+config.pre_ms)
            ready = now >= ready_at
            hint = (f"请按 {job.keys[next_note].upper()}，每次隔至少5.9秒；每个音录两遍。" if ready
                    else f"请先保持安静，约{max(1, math.ceil((ready_at-now)/1000))}秒后再弹下一个音。") if remaining else "录音完成，正在保存。"
            publish("recording", message or hint,
                    accepted_notes=sum(counts[n] >= 2 for n in target_notes), accepted_trials=sum(counts.values()),
                    notes_with_two_trials=[n for n in target_notes if counts[n] >= 2],
                    required_notes=len(target_notes), required_trials=2*len(target_notes),
                    next_note=next_note, next_key=job.keys[next_note].upper() if remaining and ready else "",
                    ready_for_note=bool(remaining and ready))
        status(opened, "请先安静等待0.2秒，再按提示弹奏；此程序不会自动按键。")
        try:
            while True:
                now = backend.now_ms()
                check_cancel(job)
                complete = all(counts[n] >= 2 for n in target_notes)
                if complete:
                    break
                if not backend.foreground_matches():
                    raise JobCancelled("foreground_lost")
                if backend.f8_down():
                    raise JobCancelled("F8_before_required_trials")
                if now-opened >= job.max_seconds*1000:
                    raise RuntimeError("recording_timeout_incomplete")
                if now-last_audio > 3000:
                    raise RuntimeError("audio_packet_timeout")
                current = backend.keys_down()
                for note, down in enumerate(current):
                    if down and not previous[note]:
                        session.note_down(note, now, uncertainty_ms=max(0, now-last_poll), timestamp_kind="manual_key_poll_observed")
                previous, last_poll = current, now
                try:
                    packet = backend.get()
                    session.consume(packet)
                    last_audio = now
                except queue.Empty:
                    pass
                # Validate only after a newly played note's entire isolated
                # tail was captured. Avoid repeatedly copying a growing WAV.
                if (session.events and len(session.events) != evaluated_event and session.packets
                        and session.packets[-1]["end_ms"] >= session.events[-1]["sent_ms"]+config.post_ms+1):
                    report = session.annotations()
                    counts = Counter(row["note"] for row in report["trials"])
                    evaluated_event = len(session.events)
                    status(now)
                    last_status = now
                elif now-last_status >= 1000:
                    status(now)
                    last_status = now
            session.finish(backend.now_ms())
        except BaseException:
            session.disarm(backend.now_ms(), "job_stopped")
            session.finish(backend.now_ms())
            raise
    check_cancel(job)
    return session.save(job.output_dir)


def save_profile_atomic(profile, target: Path) -> Path:
    """Publish manifest last; an old valid JSON/NPZ pair survives failures."""
    target.parent.mkdir(parents=True, exist_ok=True)
    staging = target.with_name(target.stem + "." + uuid.uuid4().hex + ".json")
    try:
        profile.save(staging)
        os.replace(staging, target)
    except BaseException:
        staging.unlink(missing_ok=True)
        staging.with_suffix(".npz").unlink(missing_ok=True)
        raise
    return target


def run_job(job_path: Path | str, *, recorder=capture_recording) -> int:
    job_path = absolute_path(str(job_path), "job_path")
    result_path = job_path.with_name(job_path.stem + ".result.json")
    progress_path = job_path.with_name(job_path.stem + ".progress.json")
    mode, instrument, profile_path, report_path = "unknown", "", "", ""
    try:
        raw = json.loads(job_path.read_text(encoding="utf-8-sig"))
        # Discover valid output paths first so schema failures are visible to
        # the caller. Never overwrite the input JSON with an error result.
        if isinstance(raw, dict):
            if raw.get("result_path") == raw.get("progress_path") and raw.get("result_path"):
                raise ValueError("result_path and progress_path must differ")
            for field in ("result_path", "progress_path"):
                if raw.get(field):
                    candidate = absolute_path(raw[field], field)
                    forbidden = {job_path}
                    for protected in ("profile_path", "input_profile", "bank_path"):
                        if isinstance(raw.get(protected), str) and Path(raw[protected]).is_absolute():
                            forbidden.update((Path(raw[protected]).resolve(), Path(raw[protected]).resolve().with_suffix(".npz")))
                    if candidate in forbidden:
                        raise ValueError("job status output conflicts with input files")
                    if field == "result_path":
                        result_path = candidate
                    else:
                        progress_path = candidate
            mode = str(raw.get("mode", "unknown"))
        job = CalibrationJob.parse(raw, job_path)
        instrument = job.instrument or ""
        profile_path, report_path = str(job.profile_path), str(job.output_dir / "calibration_report.json")
        progress_fields = {"accepted_notes": 0, "accepted_trials": 0}
        def publish(state, message, **fields):
            progress_fields.update(fields)
            atomic_json(progress_path, {"state": state, "message": message, "mode": job.mode,
                                      "instrument": instrument, **progress_fields})
        publish("waiting", "正在准备本地校准任务。")
        check_cancel(job)
        from .acoustic_frontend import TemplateBank
        from .self_calibration import SelfCalibration, build_from_wav
        bank = TemplateBank.load(job.bank_path)
        reference = None
        if job.mode in {"import", "validate", "verify"}:
            reference = SelfCalibration.load(job.input_profile if job.mode == "import" else job.profile_path)
            reference.validate(bank, instrument_index=INSTRUMENTS.index(job.instrument) if job.mode == "verify" else None,
                               required_notes=range(21))
            instrument = INSTRUMENTS[reference.instrument_index]
        if job.mode in {"import", "validate"}:
            check_cancel(job)
            if job.mode == "import":
                save_profile_atomic(reference, job.profile_path)
            report = {"passed": True, "mode": job.mode, "instrument": instrument, "calibrated_notes": len(reference.notes),
                      "scope": "profile integrity and source bank checked; current audio settings not measured", "fresh_audio_checked": False}
        else:
            target_notes = tuple(range(21)) if job.mode == "record" else (0, 10, 20)
            recorder(job, target_notes, publish)
            check_cancel(job)
            publish("building", "正在检查录音并建立校准。")
            measured = build_from_wav(job.output_dir/"recording.wav", job.output_dir/"annotations.json", bank,
                                      required_notes=target_notes)
            check_cancel(job)
            if job.mode == "record":
                save_profile_atomic(measured, job.profile_path)
                report = {"passed": True, "mode": "record", "instrument": instrument, "calibrated_notes": len(measured.notes),
                          "scope": "explicit own-only calibration; future game volume is not continuously validated"}
            else:
                from .calibration_check import compare_profiles
                report = compare_profiles(reference, measured, bank=bank)
                report.update(mode="verify", instrument=instrument)
                if report["endpoint_validation"]["status"] != "declared_endpoint_matched":
                    report["passed"] = False
                    report["status"] = "endpoint_not_verified"
        check_cancel(job)
        atomic_json(Path(report_path), report)
        passed = bool(report["passed"])
        message = ("校准完成。" if job.mode == "record" else "验证通过。" if job.mode == "verify" else "校准文件已导入。" if job.mode == "import" else "校准文件检查通过。") if passed else "验证未通过，请检查音量、乐器和输出设备后重新校准。"
        atomic_json(result_path, {"ok": passed, "mode": job.mode, "instrument": instrument, "profile_path": profile_path,
                                 "report_path": report_path, "message": message, "error": "" if passed else str(report.get("status", "verification_failed"))})
        publish("done" if passed else "error", message)
        return 0 if passed else 2
    except (Exception, KeyboardInterrupt) as error:
        cancelled = isinstance(error, (JobCancelled, KeyboardInterrupt))
        message = "已取消，未完成的校准不会启用。" if cancelled else "校准任务未完成，请查看错误详情后重试。"
        value = {"ok": False, "mode": mode, "instrument": instrument, "profile_path": profile_path,
                 "report_path": report_path, "message": message, "error": f"{type(error).__name__}: {error}"}
        try:
            atomic_json(result_path, value)
            atomic_json(progress_path, {"state": "error", "message": message, "error": value["error"], "mode": mode})
        except OSError as output_error:
            print(f"Could not publish calibration failure: {output_error}", file=sys.stderr)
        print(value["error"], file=sys.stderr)
        return 2


def self_check(path: Path | str) -> int:
    """Packaged smoke action: imports + artifact integrity, never audio/keys."""
    target = absolute_path(str(path), "self_check_json")
    bank_path, manifest_path = bundled_bank_path(), bundled_manifest_path()
    if target in {bank_path.resolve(), manifest_path.resolve()}:
        print("self-check output conflicts with bundled artifacts", file=sys.stderr)
        return 2
    try:
        modules = ("calibration_job", "calibration_recording", "self_calibration", "calibration_check", "audio_capture", "joint_echo",
                   "heard_melody", "predictive_memory")
        for name in modules:
            importlib.import_module("tools.follower_ml." + name)
        importlib.import_module("scipy.io.wavfile")
        from .acoustic_frontend import TemplateBank
        from .runtime import load_runtime_manifest
        bank = TemplateBank.load(bank_path)
        for instrument in INSTRUMENTS:
            load_runtime_manifest(manifest_path, instrument)
            for note in range(21):
                if len(bank.reference_waveform(INSTRUMENTS.index(instrument), note)) < 160:
                    raise ValueError("incomplete bundled acoustic bank")
        # Exercise the packaged SQLite extension and new memory module in an
        # isolated build artifact. Never touch the user's live melody database.
        from .heard_melody import HeardMelodyMemory
        import uuid
        memory_path = target.with_name(target.stem + ".memory-" + uuid.uuid4().hex + ".sqlite3")
        memory = HeardMelodyMemory(memory_path, namespace="self-check")
        for index in range(16):
            memory.observe(index % 21, 1000.0 + index * 250.0, .99, .99)
        memory.close()
        if memory.last_error:
            raise ValueError(memory.last_error)
        restored = HeardMelodyMemory(memory_path, namespace="self-check")
        memory_count = restored.tick(0).stored_phrases
        restored.close()
        if memory_count != 1 or restored.last_error:
            raise ValueError("packaged heard-memory persistence check failed")
        result = {"ok": True, "message": "模型、音色库和校准模块检查通过。", "modules": list(modules),
                  "bank_path": str(bank_path), "manifest_path": str(manifest_path), "instruments": list(INSTRUMENTS),
                  "heard_memory_round_trip": True, "memory_test_path": str(memory_path),
                  "audio_opened": False, "keys_sent": False}
    except Exception as error:
        result = {"ok": False, "message": "运行组件检查失败。", "error": f"{type(error).__name__}: {error}",
                  "audio_opened": False, "keys_sent": False}
    atomic_json(target, result)
    return 0 if result["ok"] else 2
