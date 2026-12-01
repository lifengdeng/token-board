import hashlib
import json
import os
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


def account(provider, identity, profile):
    return {
        "id": str(uuid.uuid4()).upper(),
        "pairCode": str(uuid.uuid4()).upper(),
        "provider": provider,
        "identity": identity,
        "browserProfile": profile,
    }


profile = str(uuid.uuid4())
gemini = account("gemini", "sample@example.com", profile)
gemini_cli = account("gemini", "cli@example.com", profile)
gemini_cli["usageSource"] = "antigravity-cli"
workbuddy = account("workbuddy", "138****6543", profile)
grok = account("grok", "grok@example.com", profile)
claude = account("claude", "", "")

with tempfile.TemporaryDirectory(prefix="token-board-bridge-") as directory:
    root = Path(directory)
    (root / "accounts.json").write_text(json.dumps({"version": 2, "accounts": [gemini, gemini_cli, workbuddy, grok, claude]}))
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

    # Offline fallback verification (when GUI app socket is not running):
    # Paired accounts persist directly into Snapshots/<id>/snapshot.json and merge Gemini + Google One timestamps.
    assert send(gemini, "gemini", windows={"fiveHour": {"used": 28}, "weekly": {"used": 9}})["ok"]
    assert send(gemini, "googleOne", credits=1240)["ok"]
    assert send(workbuddy, "workbuddy", credits=2480, plan="标准版", expiration="2026-12-20")["ok"]
    assert send(grok, "grok", windows={"weekly": {"used": 22}}, prepaid=20, plan="SuperGrok")["ok"]

    # Isolation checks
    assert "error" in send(gemini, "workbuddy", credits=1)
    assert "error" in send(gemini, "gemini", identity="other@example.com", windows={"fiveHour": {"used": 0}})
    assert "error" in send(gemini, "gemini", profile=str(uuid.uuid4()), windows={"fiveHour": {"used": 0}})
    assert "error" in send(gemini, "gemini", pairCode=str(uuid.uuid4()), windows={"fiveHour": {"used": 0}})
    assert "error" in send(gemini, "gemini", windows={"weekly": {"used": -10}})
    assert "error" in send(None, "gemini", autoPair=True, identity="new@example.com", windows={"weekly": {"used": 10}})

    # Antigravity CLI Gemini accounts must reject offline browser updates without overwriting snapshots
    cli_snap_dir = root / "Snapshots" / gemini_cli["id"]
    cli_snap_dir.mkdir(parents=True, exist_ok=True)
    cli_snap_file = cli_snap_dir / "snapshot.json"
    cli_snap_file.write_text(json.dumps({"time": 1000, "source": "antigravity-cli", "windows": [{"label": "本周", "remaining": 88}]}))
    cli_reply = send(gemini_cli, "gemini", windows={"fiveHour": {"used": 10}, "weekly": {"used": 5}})
    assert cli_reply.get("error") == "该配对已失效。"
    assert json.loads(cli_snap_file.read_text())["source"] == "antigravity-cli"

    gemini_snap = json.loads((root / "Snapshots" / gemini["id"] / "snapshot.json").read_text())
    assert [w["remaining"] for w in gemini_snap["windows"]] == [72, 91]
    assert gemini_snap["amounts"][0]["value"] == "1240"

    grok_snap = json.loads((root / "Snapshots" / grok["id"] / "snapshot.json").read_text())
    assert grok_snap["windows"][0]["remaining"] == 78
    assert grok_snap["amounts"][0]["unit"] == "USD"

    # Claude statusline ingestion (offline direct write)
    status = {"transcript_path": "/private/example", "rate_limits": {
        "five_hour": {"used_percentage": 38, "resets_at": int(time.time()) + 500},
        "seven_day": {"used_percentage": 21, "resets_at": int(time.time()) + 1000},
    }}
    subprocess.run([app, "--claude-statusline", claude["id"]],
                   input=json.dumps(status).encode(), env=environment, check=True)
    claude_snap = json.loads((root / "Snapshots" / claude["id"] / "snapshot.json").read_text())
    assert "transcript_path" not in claude_snap and [w["remaining"] for w in claude_snap["windows"]] == [62, 79]

    denied = subprocess.run([app, "--claude-statusline", gemini["id"]],
                            input=json.dumps(status).encode(), env=environment)
    assert denied.returncode != 0
    print("Verified native messaging offline fallback, Gemini+GoogleOne merge, Grok isolation, and Claude statusline ingestion.")
