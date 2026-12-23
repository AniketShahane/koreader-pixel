#!/usr/bin/env python3
"""Drives the real, shrunk release build on an emulator: tools/emulator-test.py signed.apk"""
import re, subprocess, sys, time
import xml.etree.ElementTree as ET


def adb(*a, check=True):
    return subprocess.run(["adb", *a], capture_output=True, text=True, check=check, timeout=120).stdout


def screen():
    for _ in range(5):
        adb("shell", "uiautomator", "dump", "/sdcard/ui.xml", check=False)
        try:
            return [(n.get("text") or "", [int(x) for x in re.findall(r"\d+", n.get("bounds"))], n.get("class"))
                    for n in ET.fromstring(adb("shell", "cat", "/sdcard/ui.xml", check=False)).iter("node")]
        except ET.ParseError:
            time.sleep(2)
    raise SystemExit("no screen")


def words():
    return " | ".join(t for t, _, _ in screen() if t)


def find(text, scroll=True):
    for _ in range(20):
        hits = [(t.lower() != text.lower(), b) for t, b, _ in screen() if text.lower() in t.lower()]
        if hits:
            return min(hits)[1]  # the whole text before a part of one
        if not scroll:
            break
        adb("shell", "input", "swipe", "500", "1200", "500", "700", "300")
    raise SystemExit(f"'{text}' isn't on the screen: {words()}")


def tap(text, scroll=True):
    x0, y0, x1, y1 = find(text, scroll)
    adb("shell", "input", "tap", str((x0 + x1) // 2), str((y0 + y1) // 2))
    time.sleep(2)


def expect(text, wait=30):
    for _ in range(wait // 3):
        if text.lower() in words().lower():
            print("ok:", text)
            return
        time.sleep(3)
    raise SystemExit(f"expected '{text}', got: {words()}\n{adb('logcat', '-d', '-t', '200', 'AndroidRuntime:E', '*:S')}")


def post(tag, title, text):
    adb("shell", f"cmd notification post -t '{title}' {tag} '{text}'")


adb("install", "-r", sys.argv[1])
adb("shell", "input", "keyevent", "KEYCODE_WAKEUP")
adb("shell", "wm", "dismiss-keyguard")
adb("shell", "cmd", "notification", "allow_listener", "app.quiet/app.quiet.notify.Listener")
post("a", "Parcel", "Your package is out for delivery")
post("b", "Login", "Your code is 482913")
post("c", "Shop", "Sale: 40% off everything")
adb("shell", "am", "start", "-W", "-n", "app.quiet/.MainActivity")
time.sleep(4)
expect("Setup isn't finished")
expect("sorted on this phone")
tap("Sorting", scroll=False)
expect("Parcel")
expect("Delivery today")
expect("Promotion")
expect("stays on this phone")
if "482913" in words():
    raise SystemExit("the login code is on the screen")
print("ok: the login code is nowhere")
tap("Setup", scroll=False)
# The key store, the shrunk SDK and TLS, all the way to a real "no" from Anthropic
tap("Anthropic API key")
adb("shell", "input", "text", "sk-ant-not-a-real-key")
if "mInputShown=true" in adb("shell", "dumpsys", "input_method"):
    adb("shell", "input", "keyevent", "KEYCODE_BACK")
time.sleep(2)
tap("Save key")
adb("shell", "input", "swipe", "500", "700", "500", "2000", "100")
adb("shell", "input", "swipe", "500", "700", "500", "2000", "100")
expect("didn't accept that key", 60)
log = adb("logcat", "-d")
for secret in ("482913", "sk-ant-not", "out for delivery"):
    mine = [l for l in log.splitlines() if secret in l and "app.quiet" in l]
    if mine:
        raise SystemExit("in the log: " + mine[0])
print("ok: nothing in the log")
if "FATAL EXCEPTION" in adb("logcat", "-d", "AndroidRuntime:E", "*:S"):
    raise SystemExit("it crashed")
