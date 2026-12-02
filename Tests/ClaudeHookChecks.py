"""Exercise the embedded Claude Code helper without reading Claude settings."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time


source = Path(__file__).resolve().parents[1] / "boringNotch/NotchifyAgents.swift"
script = re.search(r'private static let hookScript = """\n(.*?)\n    """', source.read_text(), re.S)[1]
script = "\n".join(line[4:] for line in script.splitlines())

with tempfile.TemporaryDirectory() as workdir:
    root = Path(workdir)
    helper = root / "hook.py"
    heartbeat = root / "heartbeat"
    helper.write_text(script)

    def call(kind, tool=None):
        proc = subprocess.Popen([sys.executable, str(helper)], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        request = {"hook_event_name": kind, "session_id": "fixture", "tool_name": tool, "transcript_path": "private"}
        proc.stdin.write(json.dumps(request))
        proc.stdin.close()
        return proc

    def find_requests(count):
        for _ in range(100):
            paths = list(root.glob("*.request"))
            if len(paths) == count:
                return paths
            time.sleep(0.02)
        raise AssertionError("Expected request count did not arrive")

    def finish(proc):
        assert proc.wait(timeout=2) == 0
        with proc.stdout:
            return proc.stdout.read().strip()

    assert finish(call("PermissionRequest", "Bash")) == ""
    assert not list(root.glob("*.request"))
    heartbeat.touch()
    lifecycle = call("UserPromptSubmit")
    assert finish(lifecycle) == ""
    [notification] = find_requests(1)
    assert "transcript_path" not in json.loads(notification.read_text())
    notification.unlink()

    assert finish(call("PermissionRequest", "AskUserQuestion")) == ""
    assert not list(root.glob("*.request"))
    pending = {tool: call("PermissionRequest", tool) for tool in ("Bash", "ExitPlanMode")}
    paths = find_requests(2)
    for path in paths:
        tool = json.loads(path.read_text())["tool_name"]
        expected = "allow" if tool == "ExitPlanMode" else "deny"
        path.with_suffix(".response").write_text(json.dumps({"decision": expected}))
    for tool, proc in pending.items():
        assert json.loads(finish(proc))["decision"] == ("allow" if tool == "ExitPlanMode" else "deny")
    assert not list(root.glob("*.request")) and not list(root.glob("*.response"))

    pending = call("PreToolUse", "AskUserQuestion")
    find_requests(1)
    expired_at = time.time() - 4
    os.utime(heartbeat, (expired_at, expired_at))
    assert finish(pending) == ""
    assert not list(root.glob("*.request"))

print("Claude hook checks passed")
