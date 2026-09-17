"""Actual DOM clicks in the desktop host, including delayed state delivery.

Runs with isolated settings, disabled output, and no seeded native self-test.
The stale snapshots deliberately reproduce a backend update arriving between
the user's input and its acknowledgement; no bridge commands are bypassed.
"""
from __future__ import annotations

import argparse
import ctypes
from ctypes import wintypes
import json
from pathlib import Path
import tempfile
import time
import traceback

from test_domiso_web_bridge import BridgeTest, ROOT, atomic_json

PAGES = {
    "library": ".dm-open-library", "file": ".dm-open-file",
    "midi": ".dm-open-midi", "encryption": ".dm-open-encryption",
    "settings": ".dm-settings-button", "play": ".dm-open-play",
}


class InteractionTest(BridgeTest):
    def run(self):
        self.start()
        self.script("window.uiErrors=[]; addEventListener('error',e=>uiErrors.push(e.message)); true")
        for page, selector in PAGES.items():
            self.check(self.script("""(() => {
                const button=document.querySelector(%s); button.scrollIntoView({block:'nearest'});
                const r=button.getBoundingClientRect();
                return button.contains(document.elementFromPoint(r.x+r.width/2,r.y+r.height/2));
            })()""" % json.dumps(selector)), f"{page}: mouse hit target is not covered by another element")
            observed = self.script("""(() => {
                const old = domisoUI.snapshot().state;
                document.querySelector(%s).click();
                const clicked = domisoUI.snapshot().page;
                domisoUI.render(old);
                return {clicked, afterStale:domisoUI.snapshot().page};
            })()""" % json.dumps(selector))
            self.check(observed["clicked"] == page, f"{page}: actual sidebar click changes the page")
            self.check(observed["afterStale"] == page, f"{page}: pending click survives an older state")
            self.wait(lambda: self.state().get("page") == page, f"native {page} navigation")
            time.sleep(.25)
            self.check(self.script("domisoUI.snapshot().page") == page, f"{page}: remains selected after native acknowledgement")

        # A quick sequence must not animate through all older selected pages.
        result = self.script("""(() => {
            const old=domisoUI.snapshot().state;
            for (const selector of ['.dm-open-library','.dm-open-file','.dm-settings-button']) {
                document.querySelector(selector).click(); domisoUI.render(old);
            }
            return domisoUI.snapshot().page;
        })()""")
        self.check(result == "settings", "rapid navigation retains the latest clicked page")
        self.wait(lambda: self.state().get("page") == "settings", "rapid navigation consumed")
        self.script("document.querySelector('.dm-open-play').click(); true")
        self.wait(lambda: self.state().get("page") == "play", "back to playback")
        time.sleep(.2)
        for selector, key in [(".dm-mute", "mute"), (".dm-human", "human"), (".dm-chord", "chord")]:
            for _ in range(2):
                observed = self.script("""(() => {
                    const node=document.querySelector(%s), old=domisoUI.snapshot().state;
                    node.click(); const chosen=node.checked; domisoUI.render(old);
                    return {chosen,afterStale:node.checked};
                })()""" % json.dumps(selector))
                self.check(observed["chosen"] == observed["afterStale"], f"{key}: switch does not bounce during synchronization")
                self.wait(lambda: str(self.state()["options"][key]) == str(int(observed["chosen"])), f"{key} acknowledged")
                time.sleep(.15)

        for selector, value, group, key in [
            (".dm-game-select", "sky", None, "game"),
            (".dm-game-select", "genshin", None, "game"),
            (".dm-voice", "melody", "options", "voiceTarget"),
            (".dm-speed", "120", "options", "speed"),
        ]:
            result = self.script("""(() => {
                const old=domisoUI.snapshot().state, node=document.querySelector(%s);
                node.value=%s; node.dispatchEvent(new Event('change',{bubbles:true}));
                domisoUI.render(old); return node.value;
            })()""" % (json.dumps(selector), json.dumps(value)))
            self.check(result == value, f"{key}: selection survives delayed state")
            self.wait(lambda: str((self.state()[group] if group else self.state())[key]) == value, f"{key} accepted")
            time.sleep(.15)

        # The player can reject an edit; its acknowledged value must then win.
        self.script("""(() => {
            window.staleBeforeEdit=domisoUI.snapshot().state;
            const node=document.querySelector('.dm-speed'); node.value='999';
            node.dispatchEvent(new Event('change',{bubbles:true})); return true;
        })()""")
        self.wait(lambda: self.script("document.querySelector('.dm-speed').value") == "120", "rejected speed returns to the accepted value")
        self.check(self.script("domisoUI.render(staleBeforeEdit); document.querySelector('.dm-speed').value") == "120", "older acknowledged state cannot undo the latest edit")
        self.script("document.querySelector('[data-mode=listen]').click(); true")
        self.wait(lambda: self.state()["playback"]["mode"] == "listen", "listen mode acknowledged")
        self.script("document.querySelector('[data-mode=game]').click(); true")
        self.wait(lambda: self.state()["playback"]["mode"] == "game", "game mode acknowledged")

        # Background updates must not close menus or replay page fades.
        result = self.script("""(() => {
            const menu=document.querySelector('.dm-menu'); menu.open=true;
            let fades=0; const panel=document.querySelector('.dm-performance');
            const original=panel.animate;
            panel.animate=function(...args){fades++;return original.apply(this,args)};
            const state=domisoUI.snapshot().state;
            for(let i=0;i<30;i++)domisoUI.render(state);
            panel.animate=original;
            return {fades,menuOpen:menu.open,errors:uiErrors};
        })()""")
        self.check(result == {"fades": 0, "menuOpen": True, "errors": []}, "repeated state updates preserve the menu and do not replay fades")
        self.script("document.querySelector('.dm-menu').open=false; true")
        layout = self.script("""(() => {
            const select=document.querySelector('.dm-game-select'), r=select.getBoundingClientRect();
            return {width:r.width,height:r.height,right:r.right,viewport:innerWidth};
        })()""")
        self.check(layout["width"] >= 140 and layout["height"] >= 32 and layout["right"] <= layout["viewport"], "target game selector has full width and fits the title bar")
        self.capture(self.args.out / "play.png")
        # Resize the owned test host, not an unrelated desktop window.
        native=ctypes.WinDLL("user32")
        native.SetWindowPos.argtypes=[wintypes.HWND,wintypes.HWND,ctypes.c_int,ctypes.c_int,ctypes.c_int,ctypes.c_int,wintypes.UINT]
        native.SetThreadDpiAwarenessContext.argtypes=[ctypes.c_void_p]
        native.SetThreadDpiAwarenessContext.restype=ctypes.c_void_p
        scale=self.metadata["dpi"]/96
        previous_context=native.SetThreadDpiAwarenessContext(ctypes.c_void_p(-4))
        try:
            self.check(native.SetWindowPos(self.metadata["hwnd"],0,0,0,round(660*scale),round(480*scale),0x16), "owned test host resized with physical DPI coordinates")
        finally:
            native.SetThreadDpiAwarenessContext(previous_context)
        self.wait(lambda: self.script("innerWidth") <= 661, "compact host viewport")
        compact=self.script("""(() => {
            const nodes=['.dm-brand','.dm-game-select','.dm-menu','.dm-window-controls'];
            const rects=nodes.map(s=>document.querySelector(s).getBoundingClientRect());
            return rects.every((r,i)=>r.x>=0 && r.right<=innerWidth && (!i || r.x>=rects[i-1].right));
        })()""")
        self.check(compact, "wider game selector fits the compact title bar without overlaps")
        self.capture(self.args.out / "compact.png")


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--exe", type=Path)
    parser.add_argument("--out", type=Path, default=ROOT / "artifacts/ui-interaction-test")
    args=parser.parse_args();args.out.mkdir(parents=True,exist_ok=True);args.no_seed=True
    failure=""
    with tempfile.TemporaryDirectory(prefix="domiso-click-test-",ignore_cleanup_errors=True) as temporary:
        test=InteractionTest(args,Path(temporary))
        try:
            test.run()
        except Exception:
            failure=traceback.format_exc()
        finally:
            test.close()
        result={"passed":not failure and all(c["passed"] for c in test.checks),"checks":test.checks,"failure":failure}
        atomic_json(args.out / "result.json", result)
    print(f"{'PASS' if result['passed'] else 'FAIL'}: {len(test.checks)} interaction assertions\n{failure}")
    return 0 if result["passed"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
