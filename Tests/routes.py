"""Summarize audio routes without printing names, IDs or other device data."""
import datetime
import json
import re
import subprocess
import sys


def summarize(rows):
    roles = {}
    for dev in rows:
        name = dev.get("_name", "")
        if re.fullmatch(r"DJI Mic Mini 2-[a-fA-F0-9]{6}", name):
            kind = "DJI Mic Mini 2"
        elif name == "Mini2 Lab Input":
            roles["virtual_hz"] = dev.get("coreaudio_device_srate")
            kind = name
        else:
            kind = "other"
        for key in ("input", "output", "system"):
            if dev.get("coreaudio_default_audio_" + key + "_device") == "spaudio_yes":
                roles[key] = kind
                roles[key + "_hz"] = dev.get("coreaudio_device_srate")
    return roles


def inspect(roles):
    ok = True
    if roles.get("input") != "DJI Mic Mini 2":
        print("系统默认输入未识别为 DJI Mic Mini 2，请检查蓝牙连接与默认输入。")
        ok = False
    else:
        print("默认输入名称匹配 DJI Mic Mini 2。尚未检查串口。")
    for key, title in (("output", "播放"), ("system", "提示音")):
        if key not in roles:
            print("无法确认" + title + "设备，请手动核对。")
            ok = False
        elif roles[key] == "DJI Mic Mini 2":
            print(title + "正在指向 DJI，请先选择耳机或内置扬声器。")
            ok = False
    if str(roles.get("virtual_hz")) not in {"48000", "48000.0"}:
        print("未找到 48 kHz Mini2 Lab Input。首次安装前属于正常情况。")
        ok = False
    else:
        print("发现同名 48 kHz 虚拟输入，还需由匹配的应用核对驱动标识。")
    return ok


def main():
    try:
        raw = subprocess.check_output(
            ["/usr/sbin/system_profiler", "-json", "SPAudioDataType"],
            stderr=subprocess.DEVNULL, timeout=15)
        roles = summarize(json.loads(raw)["SPAudioDataType"][0]["_items"])
    except (OSError, subprocess.SubprocessError, KeyError, IndexError, ValueError, TypeError, AttributeError):
        print("无法取得声音设备清单，请在系统设置中核对。", file=sys.stderr)
        return 2
    if sys.argv[1:] == ["--doctor"]:
        return 0 if inspect(roles) else 2
    roles["time"] = datetime.datetime.now().astimezone().isoformat(timespec="seconds")
    print(json.dumps(roles, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
