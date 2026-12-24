#!/usr/bin/env python3
"""Platform-independent unit tests for scripts/probe-runtime-cycles.py."""

import importlib.util
import unittest
from pathlib import Path
from types import SimpleNamespace

SCRIPT = Path(__file__).with_name("probe-runtime-cycles.py")
spec = importlib.util.spec_from_file_location("probe_runtime_cycles", SCRIPT)
probe = importlib.util.module_from_spec(spec)
spec.loader.exec_module(probe)


class FakeProc:
    pid = 4242


def make_args(**overrides):
    base = {
        "cycles": 0,
        "warmup": 0,
        "basket_warmup": 0,
        "basket_present_delay": 0.32,
        "basket_dismiss_delay": 0.10,
        "window_surfaces": "settings",
        "window_cycles": 2,
        "window_warmup": 1,
        "window_present_delay": 0.01,
        "window_dismiss_delay": 0.005,
        "window_settle": 5.0,
        "allow_incomplete": False,
    }
    base.update(overrides)
    return SimpleNamespace(**base)


def make_harness(drop_action=None, omit_commit=None):
    events = []
    sleeps = []
    sent = []
    tick = [0.0]
    metric_calls = [0]

    def sleep_fn(seconds):
        sleeps.append(seconds)
        tick[0] += seconds

    def send_action_fn(_root, _events_path, _poster, action):
        sent.append(action)
        tick[0] += 0.001
        if action != drop_action:
            events.append({"event": probe.rt.ACTION_EVENT, "time": tick[0], "fields": {"action": action}})
        if action == "page:agents" and omit_commit != "island-open-committed":
            events.append({"event": "island-open-committed", "time": tick[0] + 0.002, "fields": {}})
        elif action == "collapse" and omit_commit != "island-close-committed":
            events.append({"event": "island-close-committed", "time": tick[0] + 0.002, "fields": {}})
        elif action.startswith("page:") and omit_commit != "page-switch-committed":
            tab = action.split(":", 1)[1]
            events.append({"event": "page-switch-committed", "time": tick[0] + 0.002, "fields": {"tab": tab}})

    def metric_fn(_pid):
        idx = metric_calls[0]
        metric_calls[0] += 1
        return {
            "footprint_mib": 40.0 + idx * 0.5,
            "resident_mib": 100.0 + idx * 0.25,
            "cpu_time_s": 0.1 * idx,
            "interrupt_wakeups": 10 * idx,
            "package_idle_wakeups": 2 * idx,
            "billed_energy": 100 * idx,
            "threads": 8,
            "file_descriptors": 40,
        }

    return events, sleeps, sent, send_action_fn, metric_fn


class ProbeRuntimeCyclesTests(unittest.TestCase):
    def test_selected_window_pairs_supports_all_none_and_each_surface(self):
        self.assertEqual(len(probe.WINDOW_PAIRS), 8)
        self.assertEqual(probe.selected_window_pairs("all"), probe.WINDOW_PAIRS)
        self.assertEqual(probe.selected_window_pairs("none"), [])
        for name, open_a, close_a in probe.WINDOW_PAIRS:
            self.assertEqual(probe.selected_window_pairs(name), [(name, open_a, close_a)])
        with self.assertRaises(ValueError):
            probe.selected_window_pairs("unknown")
        with self.assertRaises(ValueError):
            probe.selected_window_pairs("none,settings")

    def test_each_window_surface_runs_independently_and_skips_empty_phases(self):
        for name, open_a, close_a in probe.WINDOW_PAIRS:
            events, sleeps, sent, send_fn, metric_fn = make_harness()
            args = make_args(window_surfaces=name)
            row = probe.run_single_repetition(
                1, args, ".build/release/DroppyApp", "poster", "meter",
                fresh_root_fn=lambda: "/tmp/fake-root",
                launch_fn=lambda _exe, _root: (FakeProc(), "/tmp/fake-events"),
                wait_ready_fn=lambda _proc, _root: None,
                stop_fn=lambda _proc: None,
                send_action_fn=send_fn,
                read_events_fn=lambda _path: events,
                metric_fn=metric_fn,
                sleep_fn=lambda s: sleeps.append(s),
            )
            expected_actions = [open_a, close_a] * 3  # 1 warmup + 2 measured
            self.assertEqual(sent, expected_actions, name)
            self.assertEqual(row["window_surfaces"], [name])
            self.assertIsNone(row["basket_start"])
            self.assertIsNone(row["basket_wall_s"])
            self.assertEqual(row["basket_warmup_cycles"], 0)
            self.assertTrue(row["action_audit"]["complete"])
            self.assertEqual(row["action_audit"]["observed"], {close_a: 3, open_a: 3})
            # Only initial 2.0s ready wait + 2 window_settle waits (5.0s each);
            # empty Basket settle delays must NOT run.
            self.assertEqual(sleeps.count(5.0), 2, name)

    def test_probe_config_records_all_relevant_parameters(self):
        args = make_args(cycles=100, warmup=5, basket_warmup=100, window_surfaces="transform,lock", window_cycles=100, window_warmup=100)
        pairs = probe.selected_window_pairs(args.window_surfaces)
        cfg = probe.probe_config_dict(args, ".build/release/DroppyApp", pairs)
        for key in (
            "cycles", "warmup", "basket_warmup", "basket_present_delay", "basket_dismiss_delay",
            "window_surfaces", "selected_window_surfaces", "window_cycles", "window_warmup",
            "window_present_delay", "window_dismiss_delay", "window_settle", "executable_name",
            "require_complete_actions",
        ):
            self.assertIn(key, cfg)
        self.assertEqual(cfg["selected_window_surfaces"], ["lock", "transform"])
        self.assertTrue(cfg["require_complete_actions"])

    def test_dropped_action_raises_unless_allow_incomplete(self):
        events, sleeps, _sent, send_fn, metric_fn = make_harness(drop_action="transform-close")
        args = make_args(window_surfaces="transform")
        kwargs = dict(
            fresh_root_fn=lambda: "/tmp/fake-root",
            launch_fn=lambda _exe, _root: (FakeProc(), "/tmp/fake-events"),
            wait_ready_fn=lambda _proc, _root: None,
            stop_fn=lambda _proc: None,
            send_action_fn=send_fn,
            read_events_fn=lambda _path: events,
            metric_fn=metric_fn,
            sleep_fn=lambda s: sleeps.append(s),
        )
        with self.assertRaises(RuntimeError):
            probe.run_single_repetition(1, args, "DroppyApp", "poster", "meter", **kwargs)

        args_lenient = make_args(window_surfaces="transform", allow_incomplete=True)
        row = probe.run_single_repetition(1, args_lenient, "DroppyApp", "poster", "meter", **kwargs)
        self.assertFalse(row["action_audit"]["complete"])
        self.assertIn("actions", row["incomplete_phases"])
        self.assertEqual(row["action_audit"]["missing"]["transform-close"], {"expected": 3, "observed": 0})

    def test_full_island_page_and_basket_flow_audits_all_actions(self):
        events, sleeps, sent, send_fn, metric_fn = make_harness()
        args = make_args(cycles=2, warmup=1, basket_warmup=1, window_surfaces="none", window_cycles=0, window_warmup=0)
        row = probe.run_single_repetition(
            1, args, "DroppyApp", "poster", "meter",
            fresh_root_fn=lambda: "/tmp/fake-root",
            launch_fn=lambda _exe, _root: (FakeProc(), "/tmp/fake-events"),
            wait_ready_fn=lambda _proc, _root: None,
            stop_fn=lambda _proc: None,
            send_action_fn=send_fn,
            read_events_fn=lambda _path: events,
            metric_fn=metric_fn,
            sleep_fn=lambda s: sleeps.append(s),
        )
        self.assertEqual(row["open_close_count"], 2)
        self.assertEqual(row["close_count"], 2)
        self.assertEqual(row["page_switch_count"], 2)
        self.assertEqual(row["basket_warmup_cycles"], 1)
        self.assertEqual(row["window_surfaces"], [])
        self.assertTrue(row["action_audit"]["complete"])
        self.assertIn("page:files", sent)
        self.assertIn("basket-close", sent)


if __name__ == "__main__":
    unittest.main()
