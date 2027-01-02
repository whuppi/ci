#!/usr/bin/env python3
"""Proves the decisions of mac-runner/runner.py offline: whether the host has room
for a VM (a quiet host, memory pressure, too little free memory, the exact floor,
the CPU limit), which queued jobs ask for this machine, how many VMs to start for
them, which runs and repositories are worth asking GitHub about, and that the
demand count asks a quiet repository rarely and keeps its repository list when
GitHub fails, and that the machine's names carry no owner word and `--org` is
required. GitHub is a stub that serves fixture answers. Run by `make check`.
"""

import argparse
import subprocess
import sys
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
import runner

QUIET = dict(free_percent=60, pressure_level=1, total_mb=49152, load1=2.0, ncpu=12,
             vm_memory_mb=12288, vm_cpu=5, keep_free_percent=15)


class JobCommand(unittest.TestCase):
    def test_the_runner_is_started_as_thrown_away(self) -> None:
        self.assertEqual(runner.job_command("r", "c"), "cd r && CI_THROWAWAY=true ./run.sh --jitconfig 'c'")


class RoomForVm(unittest.TestCase):
    def test_room_on_a_quiet_host(self) -> None:
        self.assertEqual(runner.room_for_vm(**QUIET), (True, "room"))

    def test_pressure_level_two_fails_even_when_memory_is_free(self) -> None:
        self.assertEqual(runner.room_for_vm(**{**QUIET, "pressure_level": 2}), (False, "memory pressure level 2"))

    def test_too_little_free_memory_names_its_three_numbers(self) -> None:
        self.assertEqual(
            runner.room_for_vm(**{**QUIET, "free_percent": 18}),
            (False, "memory: 8847 MB free, a VM takes 12288 and 7372 stay free"),
        )

    def test_exactly_at_the_floor_passes(self) -> None:
        self.assertEqual(runner.room_for_vm(**{**QUIET, "free_percent": 40}), (True, "room"))

    def test_load_over_the_cores_fails(self) -> None:
        self.assertEqual(
            runner.room_for_vm(**{**QUIET, "load1": 7.1}),
            (False, "cpu: load 7.1 plus 5 over 12 cores"),
        )

    def test_load_exactly_filling_the_cores_passes(self) -> None:
        self.assertEqual(runner.room_for_vm(**{**QUIET, "load1": 7.0}), (True, "room"))


class WantedJobs(unittest.TestCase):
    def test_counts_a_queued_job_with_our_label(self) -> None:
        self.assertEqual(runner.wanted_jobs([{"status": "queued", "labels": runner.LABELS}]), 1)

    def test_ignores_a_queued_job_of_a_hosted_label(self) -> None:
        self.assertEqual(runner.wanted_jobs([{"status": "queued", "labels": ["macos-15"]}]), 0)

    def test_ignores_an_in_progress_job_with_our_label(self) -> None:
        self.assertEqual(runner.wanted_jobs([{"status": "in_progress", "labels": runner.LABELS}]), 0)

    def test_ignores_an_entry_with_no_labels(self) -> None:
        self.assertEqual(runner.wanted_jobs([{"status": "queued"}]), 0)


class VmsToStart(unittest.TestCase):
    def test_table(self) -> None:
        for args, expected in [
            ((0, 0, 2, 1), 0),
            ((1, 0, 2, 1), 1),
            ((5, 0, 2, 1), 2),
            ((5, 0, 2, 4), 2),
            ((4, 0, 2, 4), 1),
            ((3, 3, 2, 1), 0),
            ((3, 1, 0, 1), 0),
        ]:
            with self.subTest(args=args):
                self.assertEqual(runner.vms_to_start(*args), expected)


class ActiveRunIds(unittest.TestCase):
    def test_keeps_queued_and_in_progress_and_drops_completed(self) -> None:
        runs = [
            {"id": 1, "status": "queued"},
            {"id": 2, "status": "in_progress"},
            {"id": 3, "status": "completed"},
        ]
        self.assertEqual(runner.active_run_ids(runs), [1, 2])


class ReposWithOpenPrs(unittest.TestCase):
    def test_distinct_ordered_and_only_pull_requests(self) -> None:
        issues = [
            {"repository": {"name": "b"}, "pull_request": {}},
            {"repository": {"name": "a"}},
            {"repository": {"name": "a"}, "pull_request": {}},
            {"repository": {"name": "b"}, "pull_request": {}},
        ]
        self.assertEqual(runner.repos_with_open_prs(issues), ["b", "a"])


class MayDelete(unittest.TestCase):
    def test_a_vm_whose_runners_all_wait_with_nothing_queued_may_go(self) -> None:
        self.assertTrue(runner.may_delete([False, False], 2, 0))

    def test_a_vm_with_a_job_queued_for_it_stays(self) -> None:
        self.assertFalse(runner.may_delete([False], 1, 1))

    def test_no_answer_from_github_is_not_idle(self) -> None:
        # A failed call shows no runner at all; a job may be running.
        self.assertFalse(runner.may_delete([False], 0, 0))
        self.assertFalse(runner.may_delete([True, False], 0, 0))

    def test_a_used_vm_whose_other_runners_wait_may_go_even_with_jobs_queued(self) -> None:
        self.assertTrue(runner.may_delete([True, False], 1, 3))

    def test_a_vm_with_a_busy_runner_stays(self) -> None:
        self.assertFalse(runner.may_delete([True, False, False], 1, 0))


class NamesCarryNoOwner(unittest.TestCase):
    def test_the_runner_names_are_neutral(self) -> None:
        self.assertEqual(runner.LABEL, "mac-vm")
        self.assertEqual(runner.VM_PREFIX, "mac-job-")
        self.assertEqual(str(runner.STATE), str(Path.home() / ".mac-runner"))
        self.assertEqual(str(runner.SOFTNET_DIR), "/usr/local/mac-runner/bin")

    def test_org_is_required_before_anything_runs(self) -> None:
        # `status` without --org must stop with the parser error, reaching no API.
        proc = subprocess.run(
            [sys.executable, str(Path(__file__).parent / "runner.py"), "status"],
            capture_output=True,
            text=True,
        )
        self.assertEqual(proc.returncode, 2, proc.stderr)
        self.assertIn("--org is required", proc.stderr)

    def test_a_machine_never_takes_the_name_of_the_people_variable(self) -> None:
        # Its heartbeat would overwrite OWN_RUNNER_AUTHORS, which actions/plan reads.
        proc = subprocess.run(
            [sys.executable, str(Path(__file__).parent / "runner.py"), "--org", "o", "--name", "Authors", "off"],
            capture_output=True,
            text=True,
        )
        self.assertEqual(proc.returncode, 2, proc.stderr)
        self.assertIn("--name authors is taken", proc.stderr)


class DemandCount(unittest.TestCase):
    def setUp(self) -> None:
        self.calls: list[str] = []
        self.answers: dict = {}
        self.original = runner.gh
        runner.gh = self.fake_gh
        self.args = argparse.Namespace(org="o", watch=[])

    def tearDown(self) -> None:
        runner.gh = self.original

    def fake_gh(self, method: str, path: str, body: dict | None = None, check: bool = True) -> dict | list:
        self.calls.append(path)
        for prefix, answer in self.answers.items():
            if path.startswith(prefix):
                return answer
        return {}

    def fixtures(self) -> None:
        self.answers = {
            "/orgs/o/issues": [{"repository": {"name": "r"}, "pull_request": {}}],
            "/repos/o/r/actions/runs?": {"workflow_runs": [{"id": 7, "status": "queued"}]},
            "/repos/o/r/actions/runs/7/jobs": {
                "jobs": [
                    {"status": "queued", "labels": runner.LABELS},
                    {"status": "queued", "labels": runner.LABELS},
                    {"status": "queued", "labels": ["macos-15"]},
                ]
            },
        }

    def test_two_queued_jobs_of_ours_in_an_active_run(self) -> None:
        self.fixtures()
        self.assertEqual(runner.Demand(self.args).count(), 2)

    def test_a_cold_repository_is_not_asked_again_within_the_poll_time(self) -> None:
        self.fixtures()
        self.answers["/repos/o/r/actions/runs?"] = {"workflow_runs": [{"id": 7, "status": "completed"}]}
        demand = runner.Demand(self.args)
        self.assertEqual(demand.count(), 0)
        before = len(self.calls)
        self.assertEqual(demand.count(), 0)
        self.assertEqual(len(self.calls), before)

    def test_a_hot_repository_is_asked_again_after_the_poll_time(self) -> None:
        self.fixtures()
        demand = runner.Demand(self.args)
        demand.count()
        demand.repos["r"] = time.time() - 1
        before = len(self.calls)
        demand.count()
        self.assertGreater(len(self.calls), before)

    def test_a_failed_runs_call_keeps_the_last_count(self) -> None:
        self.fixtures()
        demand = runner.Demand(self.args)
        self.assertEqual(demand.count(), 2)
        self.answers["/repos/o/r/actions/runs?"] = {}
        demand.repos["r"] = 0.0
        self.assertEqual(demand.count(), 2)

    def test_a_failed_jobs_call_keeps_the_last_count(self) -> None:
        self.fixtures()
        demand = runner.Demand(self.args)
        self.assertEqual(demand.count(), 2)
        self.answers["/repos/o/r/actions/runs/7/jobs"] = {}
        demand.repos["r"] = 0.0
        self.assertEqual(demand.count(), 2)

    def test_a_failed_issues_call_keeps_the_earlier_repositories(self) -> None:
        self.fixtures()
        demand = runner.Demand(self.args)
        demand.count()
        self.answers["/orgs/o/issues"] = {}
        demand.next_discover = 0.0
        demand.count()
        self.assertEqual(list(demand.repos), ["r"])


if __name__ == "__main__":
    unittest.main()
