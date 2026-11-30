#!/usr/bin/env python3
"""Mute or unmute the Devin's Zoom microphone at the virtual-device level (Linux).

  scripts/mute.py            # status: prints "muted" or "live"
  scripts/mute.py on         # mute: the meeting hears silence, whatever speak.py / converse.py play
  scripts/mute.py off        # unmute
  scripts/mute.py toggle

Mutes the PulseAudio remap source DevinMicSrc (`devin_mic_src`, created by linux_audio.sh), which is the
device Zoom uses as its microphone. Zoom's own mute button is not touched, so Zoom keeps showing the mic
as on while the line is silent; `off` restores audio instantly without a click in the Zoom window.
speak.py warns on stderr when it plays into a muted mic. ZOOM_MIC_SOURCE overrides the source name.

Linux only for now: macOS (BlackHole 2ch) and Windows (CABLE Output) exit with an error. Stdlib only.
"""
from __future__ import annotations

import argparse
import os
import platform
import shutil
import subprocess
import sys

LINUX_SOURCE = os.environ.get("ZOOM_MIC_SOURCE", "devin_mic_src")
ACTIONS = {"on": "1", "off": "0", "toggle": "toggle"}


def supported() -> bool:
    return platform.system() == "Linux" and shutil.which("pactl") is not None


def muted() -> bool | None:
    """True/False for the Zoom mic source; None when it cannot be read (other OS, no pactl, no source)."""
    if not supported():
        return None
    r = subprocess.run(["pactl", "get-source-mute", LINUX_SOURCE], capture_output=True, text=True)
    if r.returncode or not r.stdout.startswith("Mute:"):
        return None
    return r.stdout.split(":", 1)[1].strip() == "yes"


def set_mute(action: str) -> bool:
    r = subprocess.run(["pactl", "set-source-mute", LINUX_SOURCE, ACTIONS[action]], capture_output=True, text=True)
    if r.returncode:
        sys.exit(f"pactl set-source-mute {LINUX_SOURCE} failed: {r.stderr.strip()} (run scripts/linux_audio.sh first)")
    state = muted()
    if state is None:
        sys.exit(f"cannot read the mute state of {LINUX_SOURCE} after setting it")
    return state


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("action", nargs="?", default="status", choices=["status", *ACTIONS])
    a = ap.parse_args()

    if platform.system() != "Linux":
        sys.exit(f"mute.py supports Linux (PulseAudio) only; on {platform.system()} use Zoom's own mute button")
    if not shutil.which("pactl"):
        sys.exit("pactl not found: sudo apt-get install -y pulseaudio pulseaudio-utils, then scripts/linux_audio.sh")

    if a.action == "status":
        state = muted()
        if state is None:
            sys.exit(f"no PulseAudio source {LINUX_SOURCE!r}; run scripts/linux_audio.sh first")
    else:
        state = set_mute(a.action)
    print("muted" if state else "live")


if __name__ == "__main__":
    main()
