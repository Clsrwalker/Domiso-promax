"""Hardware-free packaged calibration host tests; no keys/audio are opened."""
from __future__ import annotations
import argparse
from dataclasses import replace
import json
from pathlib import Path
import queue
import shutil
import sys
import tempfile
from unittest.mock import patch
import numpy as np

from . import calibration_job as jobs
from .audio_capture import AudioPacket, CallbackCapture
from .common import INSTRUMENTS
from .self_calibration import SelfCalibration

ROOT = Path(__file__).resolve().parents[2]
ROUND2 = ROOT/"artifacts/f4-optimization-round2-20260915"
ENDPOINT = {"device_name": "hardware-free endpoint", "device_index": 7,
            "capture_sample_rate": 16000, "channels_averaged": 1}


def throws(kind, function):
    try:
        function()
    except kind:
        return
    raise AssertionError(f"expected {kind.__name__}")


def raw_job(folder, mode="record", **changes):
    return {"mode": mode, "instrument": "HarmonicKey", "game_pid": "1234",
            "output_dir": str(folder/"recording"), "profile_path": str(folder/"profile.json"),
            "result_path": str(folder/"result.json"), "progress_path": str(folder/"progress.json"),
            "cancel_path": str(folder/"cancel"), **changes}


class FakeBackend:
    def __init__(self, job, *, focus_until=float("inf"), f8_at=float("inf"), stall=False, waiting=False):
        self.job, self.now = job, 1000.0
        self.focus_until, self.f8_at, self.stall, self.waiting = focus_until, f8_at, stall, waiting
        self.device = {"name": "hardware-free endpoint", "index": 7}
        self.sample_rate, self.channels = 16000, 1
        self.opened = self.closed = False
    def now_ms(self): return self.now
    def foreground_matches(self): return not self.waiting and self.now < self.focus_until
    def f8_down(self): return self.now >= self.f8_at
    def keys_down(self): return [note == 0 and any(t <= self.now < t+10 for t in (1300.,7300.)) for note in range(21)]
    def idle(self): self.now += 10
    def __enter__(self): self.opened = True; return self
    def __exit__(self, *args): self.closed = True
    def get(self):
        start = self.now
        self.now += 10
        if self.stall: raise queue.Empty
        return AudioPacket(np.full(160,.01,np.float32),16000,start,False,"portaudio_adc",clock_uncertainty_ms=.1)


def fixture_recorder(job, target_notes, publish):
    """Independent prerecorded fixture supplies no devices or key events."""
    job.output_dir.mkdir(parents=True,exist_ok=True)
    source = ROUND2/"calibration_recordings/HarmonicKey_dry35"
    shutil.copyfile(source.with_suffix(".wav"),job.output_dir/"recording.wav")
    data = json.loads(source.with_suffix(".json").read_text(encoding="utf-8"))
    data.update(sample_clock="wav_relative_ms",own_only=True,metadata=dict(ENDPOINT))
    data["trials"] = [row for row in data["trials"] if row["note"] in target_notes]
    jobs.atomic_json(job.output_dir/"annotations.json",data)
    publish("recording","模拟录音已完成。",accepted_notes=len(target_notes),accepted_trials=2*len(target_notes))
    return data


def run_checks():
    checks=[]
    with tempfile.TemporaryDirectory(prefix="domiso-calibration-host-") as temporary:
        root=Path(temporary)
        folder=root/"controller"
        job=jobs.CalibrationJob.parse(raw_job(folder),folder/"job.json")
        assert job.game_pid == 1234
        throws(ValueError,lambda:jobs.CalibrationJob.parse(raw_job(folder,game_pid="1.5"),folder/"job.json"))
        throws(ValueError,lambda:jobs.CalibrationJob.parse(raw_job(folder,profile_path="relative.json"),folder/"job.json"))
        throws(ValueError,lambda:jobs.CalibrationJob.parse(raw_job(folder,result_path=str(folder/"profile.json")),folder/"job.json"))
        checks.append("absolute paths, AHK string PID and conflicting outputs validated")
        backend=FakeBackend(job)
        progress=[]
        report=jobs.capture_recording(job,(0,),lambda state,message,**kw:progress.append({"state":state,**kw}),backend_factory=lambda _:backend)
        assert backend.opened and backend.closed
        assert len(report["trials"])==2 and backend.now >= 12800 and backend.now < 13000
        assert any(row.get("accepted_notes")==1 for row in progress)
        checks.append("controller automatically stops only after two isolated accepted notes and full5.5s tail")
        for name,options,error in (("focus",{"focus_until":1400},jobs.JobCancelled),
                                   ("F8",{"f8_at":1400},jobs.JobCancelled),
                                   ("audio_stall",{"stall":True},RuntimeError)):
            next_job=replace(job,output_dir=root/name)
            fake=FakeBackend(next_job,**options)
            throws(error,lambda:jobs.capture_recording(next_job,(0,),lambda *a,**k:None,backend_factory=lambda _:fake))
            assert fake.closed
        wait_job=replace(job,wait_seconds=.1)
        waiting=FakeBackend(wait_job,waiting=True)
        throws(RuntimeError,lambda:jobs.capture_recording(wait_job,(0,),lambda *a,**k:None,backend_factory=lambda _:waiting))
        assert not waiting.opened and waiting.now<=1110
        jobs.atomic_json(job.cancel_path,{"cancel":True})
        throws(jobs.JobCancelled,lambda:jobs.capture_recording(job,(0,),lambda *a,**k:None,backend_factory=FakeBackend))
        checks.append("F8/focus loss/cancel file/audio starvation/focus wait are bounded and close capture")

        source=SelfCalibration.load(ROUND2/"derived_profiles/HarmonicKey_dry35.json")
        source.metadata["source"]["recording_metadata"]=dict(ENDPOINT)
        source_path=jobs.save_profile_atomic(source,root/"source.json")
        import_dir=root/"import"
        import_dir.mkdir()
        input_data=raw_job(import_dir,"import",input_profile=str(source_path),instrument="Lyre")
        input_data.pop("game_pid")
        path=import_dir/"job.json"
        jobs.atomic_json(path,input_data)
        assert jobs.run_job(path)==0
        result=json.loads((import_dir/"result.json").read_text(encoding="utf-8"))
        assert result["ok"] and result["instrument"]=="HarmonicKey"
        imported=SelfCalibration.load(result["profile_path"])
        assert len(imported.notes)==21
        assert "校准" in (import_dir/"result.json").read_text(encoding="utf-8")
        prior=Path(result["profile_path"]).read_bytes()
        with patch.object(jobs.os,"replace",side_effect=OSError("simulated publish failure")):
            throws(OSError,lambda:jobs.save_profile_atomic(source,Path(result["profile_path"])))
        assert Path(result["profile_path"]).read_bytes()==prior
        SelfCalibration.load(result["profile_path"])
        checks.append("import derives instrument from bank-validated profile; atomic publication preserves previous profile on failure")

        record_dir=root/"record"
        record_dir.mkdir()
        record_data=raw_job(record_dir)
        jobs.atomic_json(record_dir/"job.json",record_data)
        assert jobs.run_job(record_dir/"job.json",recorder=fixture_recorder)==0
        recorded=SelfCalibration.load(record_dir/"profile.json")
        assert len(recorded.notes)==21
        verify_dir=root/"verify"
        verify_dir.mkdir()
        verify_data=raw_job(verify_dir,"verify",profile_path=str(record_dir/"profile.json"))
        jobs.atomic_json(verify_dir/"job.json",verify_data)
        before=(record_dir/"profile.json").read_bytes()
        assert jobs.run_job(verify_dir/"job.json",recorder=fixture_recorder)==0
        verify_report=json.loads((verify_dir/"recording/calibration_report.json").read_text(encoding="utf-8"))
        assert verify_report["passed"] and verify_report["checked_notes"]==[0,10,20]
        assert verify_report["profile_updated"] is False and (record_dir/"profile.json").read_bytes()==before
        checks.append("record builds all21-note profile; verify uses three fresh fixture notes twice and never updates profile")

        changed_dir=root/"changed-volume"
        changed_dir.mkdir()
        changed=raw_job(changed_dir,"verify",profile_path=str(record_dir/"profile.json"))
        jobs.atomic_json(changed_dir/"job.json",changed)
        def quieter_recorder(*args):
            from scipy.io import wavfile
            result=fixture_recorder(*args)
            wav=args[0].output_dir/"recording.wav"
            rate,audio=wavfile.read(wav)
            wavfile.write(wav,rate,audio*.7)
            return result
        assert jobs.run_job(changed_dir/"job.json",recorder=quieter_recorder)==2
        failure=json.loads((changed_dir/"result.json").read_text(encoding="utf-8"))
        assert not failure["ok"] and Path(failure["report_path"]).is_file()
        assert (record_dir/"profile.json").read_bytes()==before
        checks.append("fresh volume mismatch publishes failed verification report without replacing profile")

        mismatch_dir=root/"mismatch"
        mismatch_dir.mkdir()
        mismatch=raw_job(mismatch_dir,"verify",instrument="Lyre",profile_path=str(record_dir/"profile.json"))
        jobs.atomic_json(mismatch_dir/"job.json",mismatch)
        assert jobs.run_job(mismatch_dir/"job.json",recorder=lambda *a:(_ for _ in ()).throw(AssertionError("must not record")))==2
        assert not json.loads((mismatch_dir/"result.json").read_text(encoding="utf-8"))["ok"]
        cancelled_dir=root/"cancelled"
        cancelled_dir.mkdir()
        cancelled=raw_job(cancelled_dir)
        jobs.atomic_json(cancelled_dir/"job.json",cancelled)
        Path(cancelled["cancel_path"]).touch()
        assert jobs.run_job(cancelled_dir/"job.json",recorder=lambda *a:(_ for _ in ()).throw(AssertionError("must not record")))==2
        assert json.loads((cancelled_dir/"progress.json").read_text(encoding="utf-8"))["state"]=="error"
        malformed=root/"malformed.json"
        malformed.write_text("{broken",encoding="utf-8")
        assert jobs.run_job(malformed)==2
        assert not json.loads((root/"malformed.result.json").read_text(encoding="utf-8"))["ok"]
        checks.append("instrument mismatch, cancellation and malformed job publish terminal failure without recording")

        assert jobs.self_check(root/"self-check.json")==0
        selfcheck=json.loads((root/"self-check.json").read_text(encoding="utf-8"))
        assert selfcheck["ok"] and not selfcheck["audio_opened"] and not selfcheck["keys_sent"]
        from . import runtime_entry, runtime
        original_argv=sys.argv
        def normal_main():
            assert "--use-bundled-bank" not in sys.argv and "--template-bank" in sys.argv
            assert str(jobs.bundled_bank_path()) in sys.argv
            return 17
        with patch.object(runtime,"main",side_effect=normal_main):
            assert runtime_entry.main(["--use-bundled-bank","--instrument","Lyre"])==17
        assert sys.argv is original_argv
        assert runtime_entry.main(["--use-bundled-bank","--template-bank","anything"])==2
        assert runtime_entry.main(["--calibration-job","relative.json"])==2
        assert runtime_entry.main(["--self-check-json",str(root/"entry-check.json")])==0
        checks.append("source self-check validates model hashes/bank/modules; entry dispatch resolves bundled bank and restores argv")
    return {"scope":"hardware-free controller plus local synthetic fixtures; no devices/game keys/cloud",
            "checks":checks,"checks_passed":True}


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output",type=Path)
    args=parser.parse_args()
    with patch.object(CallbackCapture,"__enter__",side_effect=AssertionError("no audio allowed")), \
         patch.object(jobs.WindowsRecordingBackend,"__init__",side_effect=AssertionError("no keyboard adapter allowed")):
        result=run_checks()
    if args.output:
        jobs.atomic_json(args.output,result)
    print(json.dumps(result,ensure_ascii=False,indent=2))
    return 0


if __name__=="__main__":
    raise SystemExit(main())
