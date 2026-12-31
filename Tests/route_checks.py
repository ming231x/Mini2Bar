"""Offline fixtures. No system_profiler calls or raw session identifiers."""
import contextlib
import io
import runpy
from pathlib import Path

routes = runpy.run_path(str(Path(__file__).with_name("routes.py")))


def check(title, input_name, output, alert, rate, expected):
    rows = [
        {"_name": name, "coreaudio_default_audio_" + role + "_device": "spaudio_yes"}
        for name, role in ((input_name, "input"), (output, "output"), (alert, "system"))
        if name is not None
    ]
    rows.append({"_name": "Mini2 Lab Input", "coreaudio_device_srate": rate})
    buf = io.StringIO()
    with contextlib.redirect_stdout(buf):
        roles = routes["summarize"](rows)
        assert routes["inspect"](roles) is expected
    result = buf.getvalue() + str(roles)
    assert "ABCDEF" not in result and "Private" not in result
    print("PASS", title)


mic = "DJI Mic Mini 2-" + "ABCDEF"
speaker = "Private speaker"
check("route names redacted", mic, speaker, speaker, 48000, True)
check("headphones took over input", "Private headset", speaker, speaker, 48000, False)
check("playback on DJI", mic, mic, speaker, 48000, False)
check("alerts on DJI", mic, speaker, mic, 48000, False)
check("unavailable alert metadata", mic, speaker, None, 48000, False)
check("virtual format mismatch", mic, speaker, speaker, 16000, False)
