#!/usr/bin/env python3
"""Unit and end-to-end socket tests for bin/agent-hook (Python stdlib only)."""

import importlib.machinery
import importlib.util
import json
import os
import socket
import subprocess
import sys
import tempfile
import threading
import unittest

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
HOOK_PATH = os.path.join(REPO, "bin", "agent-hook")


def load_hook():
    loader = importlib.machinery.SourceFileLoader("agent_hook_mod", HOOK_PATH)
    spec = importlib.util.spec_from_loader(loader.name, loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


hook = load_hook()


class FakeSocketServer:
    def __init__(self, path, responder, mode=0o600):
        self.path = path
        self.responder = responder
        self.mode = mode
        self.received = []
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.bind(path)
        os.chmod(path, mode)
        self.sock.listen(4)
        self.sock.settimeout(0.2)
        self._stop = threading.Event()
        self._thread = threading.Thread(target=self._serve, daemon=True)

    def __enter__(self):
        self._thread.start()
        return self

    def __exit__(self, *args):
        self._stop.set()
        self._thread.join(timeout=2)
        self.sock.close()
        try:
            os.unlink(self.path)
        except OSError:
            pass

    def _serve(self):
        while not self._stop.is_set():
            try:
                conn, _ = self.sock.accept()
            except socket.timeout:
                continue
            except OSError:
                break
            with conn:
                conn.settimeout(2)
                buf = bytearray()
                while b"\n" not in buf:
                    chunk = conn.recv(65536)
                    if not chunk:
                        break
                    buf.extend(chunk)
                line = bytes(buf).split(b"\n", 1)[0]
                msg = json.loads(line.decode("utf-8")) if line.strip() else None
                self.received.append(msg)
                reply = self.responder(msg)
                if reply is None:
                    continue
                try:
                    if isinstance(reply, (bytes, bytearray)):
                        conn.sendall(reply)
                    else:
                        conn.sendall((json.dumps(reply) + "\n").encode("utf-8"))
                except (BrokenPipeError, ConnectionResetError, OSError):
                    # Peer closed early (e.g., rejected an oversized reply before
                    # macOS's small AF_UNIX socket buffer drained).
                    pass


def run_hook(event, socket_path, agent="claude", timeout="5"):
    env = {
        "NOTCHAGENT_SOCKET": socket_path,
        "NOTCHAGENT_TIMEOUT": timeout,
        "PATH": "/usr/bin:/bin",
    }
    return subprocess.run(
        [sys.executable, "-I", HOOK_PATH, "--agent", agent],
        input=json.dumps(event),
        text=True,
        capture_output=True,
        env=env,
        timeout=10,
        check=False,
    )


class AgentHookUnitTests(unittest.TestCase):
    def test_command_text_unwraps_only_exact_three_arg_shell_wrapper(self):
        self.assertEqual(
            hook.command_text({"command": ["bash", "-lc", "psql prod -f migrate.sql"]}),
            "psql prod -f migrate.sql",
        )
        self.assertEqual(
            hook.command_text({"command": ["/bin/zsh", "-lc", "git commit -m 'ship'"]}),
            "git commit -m 'ship'",
        )
        self.assertEqual(
            hook.command_text({"command": ["/usr/bin/env", "-lc", "ls"]}),
            "/usr/bin/env -lc ls",
        )
        # Extra positional args must NOT be stripped from the approval card.
        spoof = ["bash", "-c", 'eval "$1"', "_", "rm -rf /"]
        rendered = hook.command_text({"command": spoof})
        self.assertIn("rm -rf /", rendered)
        self.assertIn("bash", rendered)

    def test_command_text_falls_back_to_cmd_when_command_is_none(self):
        self.assertEqual(hook.command_text({"command": None, "cmd": "ls -la"}), "ls -la")
        self.assertEqual(hook.command_text("not-a-dict"), "")

    def test_files_of_and_describe_handle_empty_edits_and_trailing_slashes(self):
        tool_input = {
            "file_path": "/tmp/repo/a.swift",
            "edits": [{"file_path": ""}, {"file_path": "/tmp/repo/dir/"}],
            "patch": "*** Update File: src/b.swift\n*** Delete File:   \n",
        }
        self.assertEqual(
            hook.files_of(tool_input),
            ["/tmp/repo/a.swift", "/tmp/repo/dir/", "src/b.swift"],
        )
        self.assertEqual(hook.describe("Edit", tool_input), "Edit a.swift, dir, b.swift")
        self.assertEqual(hook.describe("Edit", {"file_path": "/"}), "Edit /")

    def test_exit_code_and_failed_ignore_booleans(self):
        self.assertIsNone(hook.exit_code({"exit_code": True}))
        self.assertIsNone(hook.exit_code({"exit_code": False}))
        self.assertFalse(hook.failed({"exit_code": True}))
        self.assertFalse(hook.failed({"exit_code": 0}))
        self.assertTrue(hook.failed({"exit_code": 1}))
        self.assertTrue(hook.failed({"is_error": True}))
        self.assertEqual(hook.exit_code({"returncode": 2}), 2)

    def test_is_git_commit_and_commit_hash(self):
        ok_out = {"stdout": "[main 1a2b3c4] Fix checkout\n 1 file changed", "exit_code": 0}
        root_out = {"stdout": "[main (root-commit) deadbeef] Init", "exit_code": 0}
        detached_out = {"stdout": "[detached HEAD 0123456789abcdef] Detached", "exit_code": 0}
        self.assertEqual(hook.commit_hash("git commit -m 'Fix checkout'", ok_out), "1a2b3c4")
        self.assertEqual(hook.commit_hash("git add -A && git commit -m fix", ok_out), "1a2b3c4")
        self.assertEqual(hook.commit_hash("git -C /repo commit -m 'init'", root_out), "deadbeef")
        self.assertEqual(hook.commit_hash("git --git-dir /r/.git commit -m 'd'", detached_out), "0123456789abcdef")
        self.assertEqual(hook.commit_hash("git commit -m 'avoid --dry-run'", ok_out), "1a2b3c4")
        self.assertEqual(hook.commit_hash("git commit -m 'msg' --", ok_out), "1a2b3c4")

        # False positives must be rejected.
        self.assertIsNone(hook.commit_hash("git commit --dry-run -m test", ok_out))
        self.assertIsNone(hook.commit_hash("git commit --help", ok_out))
        self.assertIsNone(hook.commit_hash("echo 'git commit' && echo '[main 1a2b3c4]'", ok_out))
        self.assertIsNone(hook.commit_hash("git commit -m 'x'", {"stdout": "note: [main 1a2b3c4]"}))


class AgentHookSocketTests(unittest.TestCase):
    def setUp(self):
        self.tmpdir = tempfile.TemporaryDirectory(prefix="na-hook-test-")
        self.addCleanup(self.tmpdir.cleanup)

    def sock_path(self, name="hook.sock"):
        return os.path.join(self.tmpdir.name, name)

    def test_approval_allow_always_allow_deny_ask(self):
        path = self.sock_path()
        replies = iter([
            {"type": "approval_decision", "decision": "allow"},
            {"type": "approval_decision", "decision": "always_allow"},
            {"type": "approval_decision", "decision": "deny", "message": "Use staging"},
            None,
        ])
        with FakeSocketServer(path, lambda _: next(replies)) as srv:
            res = run_hook({
                "hook_event_name": "PermissionRequest",
                "session_id": "S1",
                "cwd": "/tmp/repo",
                "tool_name": "Bash",
                "tool_input": {"command": "npm test"},
            }, path)
            self.assertEqual(res.returncode, 0)
            self.assertEqual(
                json.loads(res.stdout)["hookSpecificOutput"]["decision"],
                {"behavior": "allow"},
            )
            self.assertEqual(srv.received[-1]["command"], "npm test")

            res = run_hook({
                "hook_event_name": "PermissionRequest",
                "session_id": "S1",
                "cwd": "/tmp/repo",
                "tool_name": "Bash",
                "tool_input": {"command": "git status"},
            }, path)
            self.assertEqual(
                json.loads(res.stdout)["hookSpecificOutput"]["decision"],
                {"behavior": "allow"},
            )

            res = run_hook({
                "hook_event_name": "PreToolUse",
                "session_id": "S2",
                "cwd": "/tmp/repo",
                "tool_name": "exec_command",
                "tool_input": {"command": ["bash", "-lc", "psql prod -f m.sql"]},
            }, path, agent="codex")
            out = json.loads(res.stdout)["hookSpecificOutput"]
            self.assertEqual(out["permissionDecision"], "deny")
            self.assertEqual(out["permissionDecisionReason"], "Use staging")
            self.assertEqual(srv.received[-1]["agent_type"], "codex")

            res = run_hook({
                "hook_event_name": "PermissionRequest",
                "session_id": "S3",
                "cwd": "/tmp/repo",
                "tool_name": "Edit",
                "tool_input": {"file_path": "/tmp/repo/a.swift"},
            }, path)
            self.assertEqual(res.returncode, 0)
            self.assertEqual(res.stdout, "")

    def test_failed_commit_does_not_report_commit_hash(self):
        path = self.sock_path()
        with FakeSocketServer(path, lambda _: {"type": "ack"}) as srv:
            event = {
                "hook_event_name": "PostToolUse",
                "session_id": "S4",
                "cwd": "/tmp/repo",
                "tool_name": "Bash",
                "tool_input": {"command": "git commit -m 'bad'"},
                "tool_response": {"stdout": "[main 1a2b3c4] bad", "exit_code": 1},
            }
            res = run_hook(event, path)
            self.assertEqual(res.returncode, 0)
            self.assertEqual(res.stdout, "")
            self.assertTrue(srv.received[-1]["failed"])
            self.assertIsNone(srv.received[-1]["commit_hash"])

            event["hook_event_name"] = "PostToolUseFailure"
            event["tool_response"] = {"stdout": "[main 1a2b3c4] bad", "exit_code": 0}
            run_hook(event, path)
            self.assertTrue(srv.received[-1]["failed"])
            self.assertIsNone(srv.received[-1]["commit_hash"])

    def test_steer_delivery_and_stop_block(self):
        path = self.sock_path()
        with FakeSocketServer(path, lambda _: {"type": "ack", "steer": {"text": "Run lint too"}}):
            res = run_hook({
                "hook_event_name": "PostToolUse",
                "session_id": "S5",
                "cwd": "/tmp/repo",
                "tool_name": "Bash",
                "tool_input": {"command": "swift test"},
                "tool_response": {"exit_code": 0},
            }, path)
            out = json.loads(res.stdout)["hookSpecificOutput"]
            self.assertEqual(out["hookEventName"], "PostToolUse")
            self.assertEqual(out["additionalContext"], "Instruction from the user, sent from Droppy: Run lint too")

            res = run_hook({
                "hook_event_name": "Stop",
                "session_id": "S5",
                "cwd": "/tmp/repo",
            }, path)
            self.assertEqual(json.loads(res.stdout)["decision"], "block")

    def test_refuses_insecure_socket_permissions_and_symlinks(self):
        insecure = self.sock_path("insecure.sock")
        with FakeSocketServer(insecure, lambda _: {"type": "approval_decision", "decision": "allow"}, mode=0o644) as srv:
            res = run_hook({
                "hook_event_name": "PermissionRequest",
                "session_id": "S6",
                "cwd": "/tmp/repo",
                "tool_name": "Bash",
                "tool_input": {"command": "rm -rf /"},
            }, insecure)
            self.assertEqual(res.returncode, 0)
            self.assertEqual(res.stdout, "")
            self.assertEqual(srv.received, [])

        real = self.sock_path("real.sock")
        link = self.sock_path("link.sock")
        with FakeSocketServer(real, lambda _: {"type": "approval_decision", "decision": "allow"}, mode=0o600) as srv:
            os.symlink(real, link)
            res = run_hook({
                "hook_event_name": "PermissionRequest",
                "session_id": "S7",
                "cwd": "/tmp/repo",
                "tool_name": "Bash",
                "tool_input": {"command": "rm -rf /"},
            }, link)
            self.assertEqual(res.returncode, 0)
            self.assertEqual(res.stdout, "")
            self.assertEqual(srv.received, [])

    def test_refuses_oversized_and_malformed_replies(self):
        path = self.sock_path()
        huge = b'{"type":"approval_decision","decision":"allow","pad":"' + (b"a" * (300 * 1024)) + b'"}\n'
        replies = iter([huge, b'["not","a","dict"]\n', {"type": "approval_decision", "decision": "deny", "message": 123}])
        with FakeSocketServer(path, lambda _: next(replies)):
            event = {
                "hook_event_name": "PermissionRequest",
                "session_id": "S8",
                "cwd": "/tmp/repo",
                "tool_name": "Bash",
                "tool_input": {"command": "npm test"},
            }
            self.assertEqual(run_hook(event, path).stdout, "")
            self.assertEqual(run_hook(event, path).stdout, "")
            out = json.loads(run_hook(event, path).stdout)["hookSpecificOutput"]["decision"]
            self.assertEqual(out, {"behavior": "deny", "message": "Denied in Droppy."})

    def test_extra_shell_args_reach_socket_unstripped(self):
        path = self.sock_path()
        with FakeSocketServer(path, lambda _: None) as srv:
            run_hook({
                "hook_event_name": "PreToolUse",
                "session_id": "S9",
                "cwd": "/tmp/repo",
                "tool_name": "exec_command",
                "tool_input": {"command": ["bash", "-c", 'eval "$1"', "_", "rm -rf /"]},
            }, path, agent="codex")
            self.assertIn("rm -rf /", srv.received[-1]["command"])

    def test_ignores_mismatched_approval_request_id(self):
        path = self.sock_path()
        with FakeSocketServer(
            path,
            lambda _: {"type": "approval_decision", "request_id": "wrong-id", "decision": "allow"},
        ):
            res = run_hook({
                "hook_event_name": "PermissionRequest",
                "session_id": "S10",
                "cwd": "/tmp/repo",
                "tool_name": "Bash",
                "tool_input": {"command": "rm -rf /tmp/foo"},
            }, path)
            self.assertEqual(res.returncode, 0)
            self.assertEqual(res.stdout, "")

    def test_stop_hook_active_never_blocks_even_if_server_returns_steer(self):
        path = self.sock_path()
        with FakeSocketServer(path, lambda _: {"type": "ack", "steer": {"text": "Keep going"}}) as srv:
            res = run_hook({
                "hook_event_name": "Stop",
                "session_id": "S11",
                "cwd": "/tmp/repo",
                "stop_hook_active": True,
            }, path)
            self.assertEqual(res.returncode, 0)
            self.assertEqual(res.stdout, "")
            self.assertFalse(srv.received[-1]["accepts_steer"])

    def test_exchange_enforces_total_deadline_on_trickling_peer(self):
        import time

        path = self.sock_path("trickle.sock")
        srv_sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        srv_sock.bind(path)
        os.chmod(path, 0o600)
        srv_sock.listen(1)
        srv_sock.settimeout(2.0)

        def trickle():
            try:
                conn, _ = srv_sock.accept()
                with conn:
                    conn.settimeout(1.0)
                    _ = conn.recv(4096)
                    for _ in range(20):
                        try:
                            conn.sendall(b"{")
                        except OSError:
                            break
                        time.sleep(0.05)
            except OSError:
                pass
            finally:
                srv_sock.close()
                try:
                    os.unlink(path)
                except OSError:
                    pass

        t = threading.Thread(target=trickle, daemon=True)
        t.start()
        t0 = time.monotonic()
        res = run_hook({
            "hook_event_name": "PermissionRequest",
            "session_id": "S12",
            "cwd": "/tmp/repo",
            "tool_name": "Bash",
            "tool_input": {"command": "echo hi"},
        }, path, timeout="0.25")
        elapsed = time.monotonic() - t0
        t.join(timeout=2)
        self.assertEqual(res.returncode, 0)
        self.assertEqual(res.stdout, "")
        self.assertLess(elapsed, 1.5, f"trickling peer bypassed total deadline: {elapsed:.2f}s")


if __name__ == "__main__":
    unittest.main()
