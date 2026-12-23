#!/usr/bin/env python3
"""Drives the real, shrunk release build on an emulator:
tools/emulator-test.py this.apk next.apk next-signed-by-a-stranger.apk next-version"""
import base64, re, subprocess, sys, time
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


def expect(text, wait=30, last=True):
    for _ in range(wait // 3):
        if text.lower() in words().lower():
            print("ok:", text)
            return True
        time.sleep(3)
    if not last:
        return False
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
expect("Order or parcel")
expect("Promotion")
expect("stays on this phone")
if "482913" in words():
    raise SystemExit("the login code is on the screen")
print("ok: the login code is nowhere")
# Battery: once it's sorted, nothing of ours may keep the phone awake
time.sleep(5)
if "quiet:send" in adb("shell", "dumpsys", "power").split("Wake Locks:")[-1].split("Suspend Blockers:")[0]:
    raise SystemExit("still keeping the phone awake")
print("ok: the phone may sleep")
# Silent notifications (music, downloads, maps) must not even reach the app: only 1, conversations, and 2, alerting
policy = adb("shell", "su 0 abx2xml /data/system/notification_policy.xml - || su 0 cat /data/system/notification_policy.xml", check=False)
types = re.search(r'app\.quiet/[^>]*>\s*<allowed[^>]*types="(\d+)"', policy)
if not types or types[1] != "3":
    raise SystemExit("silent notifications reach the app: " + str(re.findall(r"<[^>]*app\.quiet[^>]*>[^>]*>", policy)))
print("ok: silent notifications don't reach the app")
# The log, behind the phone's lock when it has one
adb("shell", "locksettings", "set-pin", "2580")
tap("Open the log")
time.sleep(2)
if any(w in words().lower() for w in ("delete and stop", "waited")):
    raise SystemExit("the log opens without the PIN: " + words())
print("ok: the log asks for the PIN")
adb("shell", "input", "text", "2580")
adb("shell", "input", "keyevent", "KEYCODE_ENTER")
time.sleep(4)
expect("stays on this phone")
expect("Parcel")
if "482913" in words() or "| login |" in words().lower():
    raise SystemExit("the login code is in the log: " + words())
adb("shell", "locksettings", "clear", "--old", "2580")
disk = base64.b64decode(adb("shell", "su 0 sh -c 'cat /data/data/app.quiet/no_backup/log/* | base64'"))
if len(disk) < 100 or any(w in disk for w in (b"Parcel", b"package", b"482913", b"Shop")):
    raise SystemExit(f"the log isn't locked on disk: {disk[:300]}")
print("ok: the log is there, and unreadable on disk")
tap("Close")
tap("Setup", scroll=False)
# The key store, the shrunk SDK and TLS, all the way to a real "no" from Anthropic
for attempt in range(3):  # letters typed through adb can get lost while the keyboard slides in
    tap("Anthropic API key")
    adb("shell", "input", "text", "sk-ant-not-a-real-key")
    if "mInputShown=true" in adb("shell", "dumpsys", "input_method"):
        adb("shell", "input", "keyevent", "KEYCODE_BACK")
    time.sleep(2)
    before = words()
    tap("Save key")
    adb("shell", "input", "swipe", "500", "700", "500", "2000", "100")
    adb("shell", "input", "swipe", "500", "700", "500", "2000", "100")
    if expect("didn't accept that key", 30, last=attempt == 2):
        break
    print("no answer about the key. Before the tap:", before, "\nNow:", words())
log = adb("logcat", "-d")
for secret in ("482913", "sk-ant-not", "out for delivery"):
    mine = [l for l in log.splitlines() if secret in l and "app.quiet" in l]
    if mine:
        raise SystemExit("in the log: " + mine[0])
print("ok: nothing in the log")
if "FATAL EXCEPTION" in adb("logcat", "-d", "AndroidRuntime:E", "*:S"):
    raise SystemExit("it crashed")

# Updating itself, from a file that's already downloaded (GitHub only ever has the real key's versions)
this, following, stranger, number = sys.argv[1:5]
HOME = "/data/data/app.quiet"


def downloaded(apk, name):
    adb("shell", "am", "force-stop", "app.quiet")
    adb("push", apk, "/data/local/tmp/u.apk")
    adb("shell", f"su 0 sh -c 'mkdir -p {HOME}/cache/update && cp /data/local/tmp/u.apk {HOME}/cache/update/{name}.apk && "
                 f"chown -R $(stat -c %u:%g {HOME}) {HOME}/cache/update && restorecon -R {HOME}/cache'")
    adb("shell", "am", "start", "-W", "-n", "app.quiet/.MainActivity")
    time.sleep(12)


def version():
    return re.search(r"versionCode=(\d+)", adb("shell", "dumpsys", "package", "app.quiet"))[1]


before = version()
if "Success" in adb("install", "-r", stranger, check=False):
    raise SystemExit("Android took an app signed by someone else")
for apk, name, what in ((stranger, number, "signed by someone else"), (this, number, "an old version under a new number")):
    downloaded(apk, name)
    if "is here" in words().lower() or version() != before:
        raise SystemExit(f"offers an update that's {what}: {words()}")
    print("ok: refuses an update that's", what)
downloaded(following, number)
expect(f"Quiet 1.{number} is here")
tap("Allow updates")
if "app.quiet" in adb("shell", "dumpsys activity activities | grep -m1 topResumedActivity"):
    raise SystemExit("Android's settings didn't open: " + words())
adb("shell", "appops", "set", "app.quiet", "REQUEST_INSTALL_PACKAGES", "allow")  # the switch on that page
adb("shell", "am", "start", "-W", "-n", "app.quiet/.MainActivity")
time.sleep(12)
tap("Update now")
for _ in range(20):
    time.sleep(3)
    if version() == number:
        break
else:
    raise SystemExit(f"it didn't update: {words()}\n{adb('logcat', '-d', '-t', '300', 'PackageInstallerSession:*', 'PackageManager:*', 'AndroidRuntime:E', '*:S')}")
print("ok: updated itself with one tap, to", version())
adb("shell", "am", "start", "-W", "-n", "app.quiet/.MainActivity")
time.sleep(8)
if "is here" in words().lower():
    raise SystemExit("still offers the version it has")
if "FATAL EXCEPTION" in adb("logcat", "-d", "AndroidRuntime:E", "*:S"):
    raise SystemExit("it crashed")
print("ok: the new version runs")
tap("Sorting", scroll=False)
post("d", "Florist", "Your order is ready for pickup")
adb("shell", "input", "keyevent", "KEYCODE_HOME")
time.sleep(2)
adb("shell", "am", "start", "-W", "-n", "app.quiet/.MainActivity")  # the list is read when you open the app
expect("Florist")
print("ok: still gets notifications after the update")
tap("Open the log")
expect("Florist")
for _ in range(4):
    if "out for delivery" in words():
        break
    adb("shell", "input", "swipe", "500", "1500", "500", "700", "300")
else:
    raise SystemExit("the update lost the log: " + words())
print("ok: the log is still there after the update")
