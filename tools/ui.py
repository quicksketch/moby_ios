#!/usr/bin/env python3
"""
Drives the iPhone's UI through WebDriverAgent (start it with tools/wda.sh).

    ui.py launch BUNDLE_ID        Launch (or relaunch) an app.
    ui.py activate BUNDLE_ID      Bring an app to the front without relaunching.
    ui.py tap SELECTOR            Tap an element.
    ui.py type SELECTOR TEXT      Tap a field and type into it.
    ui.py text SELECTOR           Print an element's text or label.
    ui.py exists SELECTOR         Exit 0 if the element exists, 1 if not.
    ui.py tree                    Print the screen's element tree.
    ui.py alert [accept|dismiss|text]
                                  Handle a system alert, such as a permission
                                  prompt.
    ui.py tapxy X Y               Tap a point, in points from the top left.
    ui.py swipe X1 Y1 X2 Y2       Swipe between points.
    ui.py screenshot FILE         Save a screenshot.

SELECTOR is one of:
    id:NAME          The accessibility identifier.
    label:TEXT       The exact label.
    contains:TEXT    A label containing the text.
    pred:PREDICATE   An NSPredicate, such as "type == 'XCUIElementTypeButton'".
    xpath:XPATH      An XPath over the element tree (slow).

Elements are waited for up to WAIT seconds (default 10).
"""
import base64
import json
import os
import sys
import time
import urllib.error
import urllib.request

BASE = os.environ.get("WDA_URL", "http://localhost:8100")
WAIT = float(os.environ.get("WAIT", "10"))
SESSION_FILE = os.path.join(os.environ.get("TMPDIR", "/tmp"), "moby-wda", "session")


def call(method, path, body=None):
    data = json.dumps(body).encode() if body is not None else None
    request = urllib.request.Request(BASE + path, data=data, method=method, headers={"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(request, timeout=60) as response:
            return json.load(response)
    except urllib.error.HTTPError as e:
        return json.load(e)


def session(bundle_id=None):
    """Returns the current session, creating one if needed."""
    if bundle_id is None and os.path.exists(SESSION_FILE):
        sid = open(SESSION_FILE).read().strip()
        if "error" not in call("GET", f"/session/{sid}").get("value", {}):
            return sid
    caps = {"shouldWaitForQuiescence": False}
    if bundle_id:
        caps["bundleId"] = bundle_id
    result = call("POST", "/session", {"capabilities": {"alwaysMatch": caps}})
    sid = result.get("sessionId") or result["value"]["sessionId"]
    os.makedirs(os.path.dirname(SESSION_FILE), exist_ok=True)
    open(SESSION_FILE, "w").write(sid)
    return sid


def locator(selector):
    kind, _, value = selector.partition(":")
    quoted = value.replace("'", "\\'")
    return {
        "id": ("accessibility id", value),
        "label": ("predicate string", f"label == '{quoted}'"),
        "contains": ("predicate string", f"label CONTAINS '{quoted}'"),
        "pred": ("predicate string", value),
        "xpath": ("xpath", value),
    }.get(kind) or sys.exit(f"Unknown selector: {selector}")


def find(sid, selector, wait=WAIT):
    using, value = locator(selector)
    deadline = time.time() + wait
    while True:
        result = call("POST", f"/session/{sid}/element", {"using": using, "value": value})["value"]
        element = result.get("ELEMENT") or result.get("element-6066-11e4-a52e-4f735466cecf")
        if element:
            return element
        if time.time() >= deadline:
            return None
        time.sleep(0.5)


def require(sid, selector):
    return find(sid, selector) or sys.exit(f"Not found: {selector}")


def main(args):
    if not args:
        sys.exit(__doc__)
    command, rest = args[0], args[1:]
    if command == "launch":
        session(rest[0])
    elif command == "activate":
        call("POST", f"/session/{session()}/wda/apps/activate", {"bundleId": rest[0]})
    elif command == "tap":
        sid = session()
        call("POST", f"/session/{sid}/element/{require(sid, rest[0])}/click", {})
    elif command == "type":
        sid = session()
        element = require(sid, rest[0])
        call("POST", f"/session/{sid}/element/{element}/click", {})
        call("POST", f"/session/{sid}/element/{element}/value", {"text": rest[1]})
    elif command == "text":
        sid = session()
        print(call("GET", f"/session/{sid}/element/{require(sid, rest[0])}/text")["value"])
    elif command == "exists":
        sys.exit(0 if find(session(), rest[0], wait=float(os.environ.get("WAIT", "0"))) else 1)
    elif command == "tree":
        print(call("GET", "/source?format=description")["value"])
    elif command == "alert":
        sid = session()
        action = rest[0] if rest else "text"
        if action == "text":
            print(call("GET", f"/session/{sid}/alert/text")["value"])
        else:
            call("POST", f"/session/{sid}/alert/{action}", {})
    elif command == "tapxy":
        call("POST", f"/session/{session()}/wda/tap", {"x": float(rest[0]), "y": float(rest[1])})
    elif command == "swipe":
        x1, y1, x2, y2 = map(float, rest)
        call("POST", f"/session/{session()}/wda/dragfromtoforduration",
             {"fromX": x1, "fromY": y1, "toX": x2, "toY": y2, "duration": 0.1})
    elif command == "screenshot":
        open(rest[0], "wb").write(base64.b64decode(call("GET", "/screenshot")["value"]))
    else:
        sys.exit(__doc__)


main(sys.argv[1:])
