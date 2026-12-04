"""What the merge queue relies on in ios.yml and agent.yml, checked on the files of the PR being tested.

The queue verifies a PR that changes ios.yml with the PR's own definition first (workflow_dispatch), but that
run cannot show the parts only the queue's path uses: a PR that drops them would pass and leave every later
verification, its own repair included, unable to start or to report. The merge queue runs these tests with
the PR's definition too (agent-tests.yml, scripts/ci/merge_queue.py SELF_TESTS).

    python3 -m unittest discover -s scripts/ci -p 'test_*.py' -v
"""
from __future__ import annotations

import pathlib
import re
import unittest

ROOT: pathlib.Path = pathlib.Path(__file__).resolve().parents[2]
IOS: str = (ROOT / ".github/workflows/ios.yml").read_text()
AGENT: str = (ROOT / ".github/workflows/agent.yml").read_text()


def job(text: str, name: str) -> str:
    """The text of one top-level job (two-space indented key) of a workflow."""
    match = re.search(rf"^  {re.escape(name)}:\n(.*?)(?=^  [A-Za-z0-9_-]+:\n|\Z)", text, re.S | re.M)
    if not match:
        raise AssertionError(f"job `{name}` is missing")
    return match[1]


class IosWorkflowContractTests(unittest.TestCase):
    def test_the_queue_can_start_a_verification(self) -> None:
        # scripts/ci/merge_queue.py: POST /dispatches {"event_type": "verify", "client_payload": {pr, sha}}
        self.assertRegex(IOS, r"(?m)^  repository_dispatch:\n    types: \[verify\]")

    def test_the_queue_can_start_the_prs_own_definition(self) -> None:
        # merge_queue.py self_test: workflow_dispatch with {"ui_tier": "pr"}
        self.assertRegex(IOS, r"(?m)^  workflow_dispatch:\n    inputs:\n      ui_tier:")
        self.assertRegex(IOS, r"options: \[[^\]]*\bpr\b")

    def test_the_run_name_carries_the_pr_and_the_commit(self) -> None:
        # scripts/agent/verify_report.py parses "Verify PR #<n> <40-hex sha>" from the run's title.
        self.assertIn("format('Verify PR #{0} {1}", IOS)
        self.assertIn("github.event.client_payload.pr, github.event.client_payload.sha", IOS)

    def test_pending_and_report_run_for_the_queues_verification(self) -> None:
        pending: str = job(IOS, "pending")
        self.assertIn("if: github.event_name == 'repository_dispatch'", pending)
        self.assertIn("context='Struis / verify'", pending)
        report: str = job(IOS, "report")
        self.assertIn("if: always() && github.event_name == 'repository_dispatch'", report)
        self.assertIn("uses: ./.github/workflows/agent.yml", report)
        self.assertIn("verify_conclusion:", report)
        self.assertIn("statuses: write", report)


class AgentWorkflowContractTests(unittest.TestCase):
    def test_the_report_writes_the_status(self) -> None:
        self.assertRegex(AGENT, r"(?m)^  workflow_call:\n    inputs:")
        self.assertIn("verify_conclusion:", AGENT)
        self.assertIn("python3 scripts/agent/verify_report.py", AGENT)


if __name__ == "__main__":
    unittest.main()


class WakeUpContractTests(unittest.TestCase):
    """Runs started with GITHUB_TOKEN trigger no workflow_run: the queue's own runs wake it at their end."""

    def test_the_queue_listens_for_the_wake_up(self) -> None:
        queue = (ROOT / ".github/workflows/merge-queue.yml").read_text()
        self.assertRegex(queue, r"(?m)^  repository_dispatch:\n    types: \[merge-queue\]")

    def test_a_pull_request_wakes_the_queue_without_pull_request_target(self) -> None:
        """GitHub blocks pull_request_target in public repositories (2026-12-02): such a run starts no job."""
        queue: str = (ROOT / ".github/workflows/merge-queue.yml").read_text()
        triggers: str = queue.split("\non:\n", 1)[1].split("\npermissions:\n", 1)[0]
        self.assertNotRegex(triggers, r"(?m)^  pull_request_target:")
        self.assertRegex(
            triggers,
            r"(?m)^  pull_request:\n    types: \[auto_merge_enabled, auto_merge_disabled, synchronize, closed, "
            r"reopened, ready_for_review\]\n    branches: \[main\]",
        )
        self.assertIn("github.event.pull_request.head.repo.full_name == github.repository", job(queue, "queue"))

    def test_the_script_reads_only_events_that_start_the_queue(self) -> None:
        queue: str = (ROOT / ".github/workflows/merge-queue.yml").read_text()
        triggers: str = queue.split("\non:\n", 1)[1].split("\npermissions:\n", 1)[0]
        script: str = (ROOT / "scripts/ci/merge_queue.py").read_text()
        names: list[str] = re.findall(r'"GITHUB_EVENT_NAME"\) == "([a-z_]+)"', script)
        self.assertIn("pull_request", names)
        for name in names:
            with self.subTest(event=name):
                self.assertRegex(triggers, rf"(?m)^  {name}:")

    def test_the_queues_runs_wake_it_when_they_end(self) -> None:
        for name in ("ios.yml", "agent-tests.yml"):
            with self.subTest(workflow=name):
                body = job((ROOT / ".github/workflows" / name).read_text(), "wake-queue")
                self.assertIn("always()", body)
                self.assertIn("github.triggering_actor == 'github-actions[bot]'", body)
                self.assertIn("event_type=merge-queue", body)
                self.assertIn("client_payload[run_id]=$GITHUB_RUN_ID", body)
                self.assertIn("contents: write", body)

    def test_the_wake_up_in_ios_yml_waits_for_every_job(self) -> None:
        jobs = set(re.findall(r"(?m)^  ([A-Za-z0-9_-]+):\n", IOS.split("\njobs:\n", 1)[1])) - {"wake-queue"}
        needs = re.search(r"needs: \[([^\]]*)\]", job(IOS, "wake-queue"))
        assert needs is not None
        self.assertEqual({name.strip() for name in needs[1].split(",")}, jobs)
