"""Offline orchestration contracts: no device, sockets, or keyboard."""
from dataclasses import replace
from types import SimpleNamespace
import json
from pathlib import Path
import argparse

from .heard_melody import MemoryState
from .predictive_memory import HeardMemoryController


class Memory:
    def __init__(self):
        self.state = MemoryState("locked", 2, "a" * 32, 12, .99, 4., 9, 1600., 250., 12)
        self.observations = []
        self.resets = 0
        self.last_error = ""

    def tick(self, _now):
        return self.state

    def reset_context(self, save=True):
        self.resets += 1

    def observe(self, *args, **kwargs):
        self.observations.append((args, kwargs))
        return self.state

    def close(self):
        pass


class Reporter:
    def __init__(self):
        self.messages = []

    def send(self, *args):
        self.messages.append(args)


def ref(note=5, sent=1050., delay=35., matched=True):
    return SimpleNamespace(note=note, sent_ms=sent, matched=matched, onset_ms=sent+delay,
                           correlation=.999, gain=.65, calibrated=False,
                           provisional_started_ms=sent+delay+10, provisional_gain=.65,
                           provisional_until_ms=sent+delay+40, provisional_onset_ms=sent+delay)


def event(note=7, source=0):
    return (1 << note, note, .8, .9, 1 << note, [note], [.8], .25, source)


def setup():
    clock = [1000.]
    memory, reporter = Memory(), Reporter()
    controller = HeardMemoryController(memory, reporter, clock_ms=lambda: clock[0])
    inference = SimpleNamespace(echo=SimpleNamespace(references=[ref(sent=t) for t in (1040., 1080., 1120.)]))
    return clock, memory, reporter, controller, inference


def run():
    checks = []
    clock, memory, reporter, controller, inference = setup()
    controller.observe(event(), 1000., 1, inference)
    assert not memory.observations and not any(m[0] == "FORECAST" for m in reporter.messages)
    controller.control(1, True, True, True)
    controller.observe(event(), 1010., 1, inference)
    assert not any(m[0] == "FORECAST" for m in reporter.messages)
    checks.append("missing focus heartbeat or unmeasured own sound cannot forecast")

    clock[0] = 1200.
    controller.tick(inference, 1200.)
    assert controller.own_delay_ms() == 35.
    controller.observe(event(), 1200., 8, inference)
    proposals = [m for m in reporter.messages if m[0] == "FORECAST"]
    assert len(proposals) == 1
    proposal = proposals[0]
    assert proposal[4] == 9 and proposal[5] == 1600 and proposal[6] == 1545
    assert proposal[3] == 8 and proposal[-1] == 250
    original_id = proposal[2]
    checks.append("one proposal uses detector-frame minus 20ms minus measured 35ms render delay")

    for now in (1220., 1240., 1260.):
        clock[0] = now
        controller.tick(inference, now)
    assert len([m for m in reporter.messages if m[0] == "FORECAST"]) == 1
    checks.append("ticks and outputs alone never create a second predicted note")

    clock[0] = 1545.
    controller.control(1, True, True, True)
    actual_reference = ref(note=9, sent=1545., matched=False)
    actual_reference.provisional_started_ms = -1.
    inference.echo.references.append(actual_reference)
    controller.output_ack(inference, 9, 1545., original_id)
    controller.tick(inference, 1550.)
    assert not any(m[0] == "RENDER" for m in reporter.messages)
    actual_reference.provisional_started_ms = 1590.
    actual_reference.provisional_until_ms = 1620.
    controller.tick(inference, 1590.)
    assert [m for m in reporter.messages if m[0] == "RENDER"][-1][3] == 1
    actual_reference.matched = True
    controller.tick(inference, 1610.)
    assert [m for m in reporter.messages if m[0] == "RENDER"][-1][3] == 2
    checks.append("PLAY produces no render acknowledgement; short and full acoustic proofs remain distinct")

    controller.observe(event(9), 1600., 9, inference)
    assert memory.observations[-1][1]["learn"] is False
    checks.append("live observations near a predicted output cannot teach the persistent library")

    controller.discontinuity()
    assert not controller.issued and controller.own_delay_ms() is None
    assert any(m == ("CANCEL", 1, 0, "gap") for m in reporter.messages)
    controller.control(2, False, True, True)
    count = len(memory.observations)
    controller.control(1, True, True, True)
    controller.observe(event(), 1700., 10, inference)
    assert controller.epoch == 2 and len(memory.observations) == count
    checks.append("stream gaps and old control epochs cannot reuse alignment or render proof")

    clock, memory, reporter, controller, inference = setup()
    controller.control(1, True, True, True)
    clock[0] = 1400.
    controller.tick(inference, 1400.)
    assert not controller.active() and not controller.issued
    assert any(m == ("CANCEL", 1, 0, "controls") for m in reporter.messages)
    checks.append("missing 350ms heartbeat cancels scheduling and learning")

    for source in (2, 3):
        clock, memory, reporter, controller, inference = setup()
        controller.control(1, True, True, True)
        clock[0] = 1200.
        controller.tick(inference, 1200.)
        controller.observe(event(source=source), 1200., 1, inference)
        assert memory.observations[-1][1]["source"] == 3
        assert not any(m[0] == "FORECAST" for m in reporter.messages)
    checks.append("Session/score-prior-owned events do not validate a forecast")

    clock, memory, reporter, controller, inference = setup()
    controller.control(1, True, True, True)
    clock[0] = 1200.
    inference.echo.references[-1].onset_ms += 35
    controller.tick(inference, 1200.)
    assert controller.own_delay_ms() is None
    controller.observe(event(), 1200., 8, inference)
    assert not any(m[0] == "FORECAST" for m in reporter.messages)
    checks.append("unstable measured own delays keep direct following")

    return {"ok": True, "checks": checks, "audio_opened": False, "keys_sent": False}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    result = run()
    output = json.dumps(result, indent=2) + "\n"
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(output, encoding="utf-8")
    print(output)


if __name__ == "__main__":
    main()
