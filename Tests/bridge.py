import hashlib
import json
import os
import select
import struct
import subprocess
import sys
import tempfile
import time
import uuid
from base64 import b64decode
from pathlib import Path

app = Path(sys.argv[1]).resolve()
manifest = json.loads((app.parents[1] / "Resources/Browser Extension/manifest.json").read_text())
digest = hashlib.sha256(b64decode(manifest["key"])).digest()[:16]
origin = "chrome-extension://" + "".join(chr(97 + nibble) for byte in digest for nibble in divmod(byte, 16)) + "/"


def account(provider, identity):
    return {
        "id": str(uuid.uuid4()).upper(),
        "pairCode": str(uuid.uuid4()).upper(),
        "provider": provider,
        "identity": identity,
    }


gemini = account("gemini", "sample@example.com")
workbuddy = account("workbuddy", "138****6543")
claude = account("claude", "")
profile = str(uuid.uuid4())

with tempfile.TemporaryDirectory(prefix="token-board-bridge-") as directory:
    root = Path(directory)
    (root / "accounts.json").write_text(json.dumps({"accounts": [gemini, workbuddy, claude]}))
    environment = dict(os.environ, TOKEN_BOARD_DATA_DIR=directory)

    def send(record, source, **extra):
        data = {"profile": profile, "source": source}
        if record:
            data.update(accountID=record["id"], pairCode=record["pairCode"], identity=record["identity"])
        data.update(extra)
        message = json.dumps(data).encode()
        result = subprocess.run(
            [app, origin], input=struct.pack("<I", len(message)) + message,
            env=environment, capture_output=True, check=True,
        )
        size, = struct.unpack("<I", result.stdout[:4])
        assert size == len(result.stdout[4:])
        return json.loads(result.stdout[4:])

    assert send(gemini, "gemini", windows={"fiveHour": {"used": 28}, "weekly": {"used": 9}})["ok"]
    assert send(gemini, "googleOne", credits=1240)["ok"]
    assert send(workbuddy, "workbuddy", credits=2480, plan="标准版", expiration="2026-12-20")["ok"]
    assert "error" in send(gemini, "workbuddy", credits=1)
    assert "error" in send(gemini, "gemini", identity="other@example.com", windows={"fiveHour": {"used": 0}})
    assert "error" in send(gemini, "gemini", profile=str(uuid.uuid4()), windows={"fiveHour": {"used": 0}})
    assert "error" in send(gemini, "gemini", pairCode=str(uuid.uuid4()), windows={"fiveHour": {"used": 0}})
    assert "error" in send(gemini, "gemini", windows={"weekly": {"used": -10}})
    stored = json.loads((root / "Incoming" / gemini["id"] / "gemini.json").read_text())
    assert [window["remaining"] for window in stored["windows"]] == [72, 91]

    new_account = account("gemini", "new@example.com")
    new_usage = {"autoPair": True, "identity": new_account["identity"],
                 "windows": {"weekly": {"used": 36}}, "plan": "Google AI Ultra 5X", "accountType": "personal"}
    assert "error" in send(None, "gemini", **new_usage)
    link_file = root / "gemini-link.json"
    now = time.time()
    flow = str(uuid.uuid4()).upper()
    link = {"accountID": new_account["id"], "pairCode": new_account["pairCode"],
            "startedAt": now, "expiresAt": now + 1200, "flowID": flow}
    link_file.write_text(json.dumps(link))
    assert send(None, "gemini", flowID=str(uuid.uuid4()), state="ready") == {"inactive": True}
    assert send(None, "workbuddy", flowID=flow, state="ready") == {"inactive": True}
    assert send(None, "gemini", flowID=flow, state="ready") == {"ok": True}
    assert send(None, "gemini", flowID=flow, state="usage") == {"ok": True}
    state = json.loads((root / "Incoming" / new_account["id"] / "browserLinkState.json").read_text())
    assert state == {"flowID": flow, "state": "usage"}
    assert "error" in send(None, "gemini", **dict(new_usage, identity=gemini["identity"]))
    assert send(None, "gemini", flowID=flow, **new_usage) == {
        "ok": True, "accountID": new_account["id"], "pairCode": new_account["pairCode"],
    }
    assert "error" in send(None, "gemini", **dict(new_usage, identity="other@example.com"))
    assert "error" in send(None, "gemini", **dict(new_usage, profile=str(uuid.uuid4())))
    accounts_file = root / "accounts.json"
    assert len(json.loads(accounts_file.read_text())["accounts"]) == 3
    reading = json.loads((root / "Incoming" / new_account["id"] / "gemini.json").read_text())
    assert reading["plan"] == "Google AI Ultra 5X" and reading["accountType"] == "personal"
    assert reading["windows"][0]["remaining"] == 64

    link["expiresAt"] = now - 1
    link_file.write_text(json.dumps(link))
    assert send(None, "gemini", flowID=flow, **new_usage) == {"inactive": True}
    assert "error" in send(None, "gemini", **new_usage)
    accounts_file.write_text(json.dumps({"accounts": [gemini, new_account, workbuddy, claude]}))
    link_file.unlink()
    assert send(None, "googleOne", autoPair=True, identity=new_account["identity"], credits=1240)["ok"]
    assert "error" in send(None, "googleOne", autoPair=True, identity="other@example.com", credits=1)
    assert "error" in send(None, "googleOne", autoPair=True, identity=new_account["identity"],
                           profile=str(uuid.uuid4()), credits=1)

    next_workbuddy = account("workbuddy", "139****7890")
    wb_flow = str(uuid.uuid4()).upper()
    wb_link = {"accountID": next_workbuddy["id"], "pairCode": next_workbuddy["pairCode"],
               "startedAt": now, "expiresAt": now + 1200, "flowID": wb_flow}
    (root / "workbuddy-link.json").write_text(json.dumps(wb_link))
    assert send(None, "workbuddy", flowID=wb_flow, state="ready") == {"ok": True}
    assert "error" in send(None, "workbuddy", flowID=wb_flow, autoPair=True, identity="unknown", credits=8)
    assert "error" in send(None, "workbuddy", flowID=wb_flow, autoPair=True, identity=workbuddy["identity"], credits=8)
    assert send(None, "workbuddy", flowID=wb_flow, autoPair=True, identity=next_workbuddy["identity"],
                credits=480, plan="企业旗舰版", accountType="workspace", expiration="2027-01-10")["ok"]
    wb_reading = json.loads((root / "Incoming" / next_workbuddy["id"] / "workbuddy.json").read_text())
    assert wb_reading["identity"] == next_workbuddy["identity"] and wb_reading["accountType"] == "workspace"
    assert wb_reading["amounts"][0]["value"] == "480" and wb_reading["expiration"] == "2027-01-10"
    assert "error" in send(None, "workbuddy", flowID=wb_flow, autoPair=True, identity="139****4567", credits=9)

    cursor = account("cursor", "cursor@example.com")
    cursor_flow = str(uuid.uuid4()).upper()
    (root / "cursor-link.json").write_text(json.dumps({
        "accountID": cursor["id"], "pairCode": cursor["pairCode"], "flowID": cursor_flow,
        "startedAt": now, "expiresAt": now + 1200,
    }))
    assert send(None, "cursor", flowID=cursor_flow, state="ready") == {"ok": True}
    assert send(None, "cursor", flowID=cursor_flow, autoPair=True, identity=cursor["identity"], plan="Pro",
                windows={"cursorModels": {"used": 24, "resetDate": "2026-12-15"},
                         "otherModels": {"used": 19}}, onDemand=3.21)["ok"]
    cursor_reading = json.loads((root / "Incoming" / cursor["id"] / "cursor.json").read_text())
    assert [row["remaining"] for row in cursor_reading["windows"]] == [76, 81]
    assert cursor_reading["windows"][0]["resetDate"] == "2026-12-15"
    assert cursor_reading["amounts"][0]["unit"] == "USD"

    accounts = json.loads(accounts_file.read_text())
    accounts["accounts"].append(cursor)
    accounts_file.write_text(json.dumps(accounts))
    (root / "cursor-link.json").unlink()
    requests = root / "Cursor Refresh" / profile
    requests.mkdir(parents=True, exist_ok=True)
    request = requests / f"{cursor['id']}.json"
    request_id = str(uuid.uuid4())

    def write_frame(stream, message):
        data = json.dumps(message).encode()
        stream.write(struct.pack("<I", len(data)) + data)
        stream.flush()

    with subprocess.Popen([app, origin], stdin=subprocess.PIPE, stdout=subprocess.PIPE, env=environment) as watcher:
        write_frame(watcher.stdin, {"kind": "watchCursorRefresh", "profile": profile})
        assert not select.select([watcher.stdout], [], [], 0.15)[0]
        staging = request.with_suffix(".tmp")
        staging.write_text(json.dumps({"requestID": request_id, "expiresAt": time.time() + 30}))
        staging.replace(request)
        assert select.select([watcher.stdout], [], [], 3)[0], "The Chrome port missed the new refresh request"
        size, = struct.unpack("<I", watcher.stdout.read(4))
        assert json.loads(watcher.stdout.read(size)) == {
            "kind": "cursorRefresh", "accountID": cursor["id"], "requestID": request_id,
        }
        result = {"kind": "cursorRefreshResult", "requestID": request_id, "state": "login"}
        assert not send(cursor, "cursor", **result, profile=str(uuid.uuid4())).get("ok")
        assert not send(cursor, "cursor", **dict(result, requestID=str(uuid.uuid4()))).get("ok")
        assert send(cursor, "cursor", **result)["ok"]
        assert json.loads(request.read_text())["state"] == "login"
        assert not select.select([watcher.stdout], [], [], 0.15)[0]
        watcher.stdin.close()
        watcher.wait(timeout=3)

    status = {"transcript_path": "/private/example", "rate_limits": {
        "five_hour": {"used_percentage": 38, "resets_at": int(time.time()) + 500},
        "seven_day": {"used_percentage": 21, "resets_at": int(time.time()) + 1000},
    }}
    subprocess.run([app, "--claude-statusline", claude["id"]],
                   input=json.dumps(status).encode(), env=environment, check=True)
    payload = json.loads((root / "Incoming" / claude["id"] / "claude.json").read_text())
    assert "transcript_path" not in payload and [window["remaining"] for window in payload["windows"]] == [62, 79]
    denied = subprocess.run([app, "--claude-statusline", gemini["id"]],
                            input=json.dumps(status).encode(), env=environment)
    assert denied.returncode != 0
    print("Verified browser native messaging, linking, Cursor refresh delivery, account isolation, and Claude statusline ingestion.")
