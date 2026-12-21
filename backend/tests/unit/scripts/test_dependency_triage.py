"""Run the workflow's actual issue-management script against a fake GitHub API."""

import json
import os
import shutil
import subprocess
import unittest
from pathlib import Path

import yaml

WORKFLOW = Path(__file__).resolve().parents[4] / ".github/workflows/ci.yml"
HARNESS = r"""
const input = JSON.parse(require('fs').readFileSync(0, 'utf8'));
const calls = [];
const issues = {};
for (const name of ['createComment', 'update', 'createLabel', 'create']) {
  issues[name] = async args => { calls.push({name, args}); return {data: {}}; };
}
issues.listForRepo = async () => ({data: input.firstPage || []});
issues.getLabel = async () => {
  if (input.labelError) throw Object.assign(new Error('label lookup failed'), {status: input.labelError});
  return {data: {name: 'dependency-advisories'}};
};
const github = {rest: {issues}, paginate: async (method, args) => {
  calls.push({name: 'paginate', method: method === issues.listForRepo ? 'listForRepo' : 'other', args});
  return input.existing || [];
}};
const summary = {addHeading() {return this;}, addRaw() {return this;}, async write() {}};
const core = {summary, info() {}, setFailed(message) {calls.push({name: 'failed', message});}};
const context = {repo: {owner: 'example', repo: 'app'}, serverUrl: 'https://github.com', runId: 1};
for (const [key, name] of [['uv', 'UV_STATUS'], ['bun', 'BUN_STATUS']]) {
  if (input[key] === null) delete process.env[name];
  else process.env[name] = input[key] || 'clean';
}
const fakeRequire = name => {
  if (name !== 'fs') throw new Error('unexpected require');
  return {readFileSync: () => input.audit || 'example audit'};
};
const AsyncFunction = Object.getPrototypeOf(async function() {}).constructor;
(async () => {
  try {
    await new AsyncFunction('github', 'core', 'context', 'require', input.script)(github, core, context, fakeRequire);
    console.log(JSON.stringify({calls}));
  } catch (error) {
    console.log(JSON.stringify({calls, error: error.message}));
  }
})();
"""


# CI must run these; only a local run without node skips them.
@unittest.skipUnless(shutil.which("node") or os.environ.get("CI"), "node not installed")
class DependencyTriageTests(unittest.TestCase):
    def run_workflow(self, **data):
        workflow = yaml.safe_load(WORKFLOW.read_text())
        steps = workflow["jobs"]["dependency-advisory-triage"]["steps"]
        step = next(
            item
            for item in steps
            if item.get("name") == "File or update advisory triage issue"
        )
        result = subprocess.run(
            ["node", "-e", HARNESS],
            input=json.dumps({**data, "script": step["with"]["script"]}),
            capture_output=True,
            text=True,
            check=True,
        )
        return json.loads(result.stdout)

    @staticmethod
    def names(result):
        return [c["name"] for c in result["calls"] if c["name"] != "paginate"]

    def test_clean_closes_all_issues_including_later_pages_but_not_prs(self):
        result = self.run_workflow(
            firstPage=[{"number": 1}],
            existing=[
                {"number": 1},
                {"number": 2},
                {"number": 3, "pull_request": {"url": "pr"}},
            ],
        )
        self.assertNotIn("error", result)
        for method in ["createComment", "update"]:
            self.assertEqual(
                [
                    call["args"]["issue_number"]
                    for call in result["calls"]
                    if call["name"] == method
                ],
                [1, 2],
            )
        for call in result["calls"]:
            if call["name"] == "update":
                self.assertEqual(call["args"]["state"], "closed")

    def test_lists_only_open_advisory_issues(self):
        result = self.run_workflow()
        [call] = [c for c in result["calls"] if c["name"] == "paginate"]
        self.assertEqual(call["method"], "listForRepo")
        self.assertEqual(call["args"]["labels"], "dependency-advisories")
        self.assertEqual(call["args"]["state"], "open")

    def test_unset_status_is_an_error_not_clean(self):
        result = self.run_workflow(uv=None, bun=None, existing=[{"number": 1}])
        self.assertEqual(self.names(result), ["failed"])

    def test_findings_comment_only_on_first_of_several_issues(self):
        result = self.run_workflow(
            bun="findings", existing=[{"number": 4}, {"number": 5}]
        )
        self.assertEqual(self.names(result), ["createComment"])
        [comment] = [c for c in result["calls"] if c["name"] == "createComment"]
        self.assertEqual(comment["args"]["issue_number"], 4)

    def test_clean_without_tickets_does_not_write(self):
        result = self.run_workflow()
        self.assertEqual(self.names(result), [])

    def test_missing_label_is_created_before_new_issue(self):
        result = self.run_workflow(bun="findings", labelError=404)
        self.assertEqual(self.names(result), ["createLabel", "create"])

    def test_existing_label_is_not_recreated(self):
        result = self.run_workflow(bun="findings")
        self.assertEqual(self.names(result), ["create"])

    def test_label_lookup_failure_is_not_treated_as_missing(self):
        result = self.run_workflow(bun="findings", labelError=500)
        self.assertIn("error", result)
        self.assertEqual(self.names(result), [])

    def test_tooling_error_leaves_existing_issues_open(self):
        result = self.run_workflow(uv="error", existing=[{"number": 1}])
        self.assertEqual(self.names(result), ["failed"])

    def test_findings_update_existing_ticket_and_sanitize_audit_text(self):
        result = self.run_workflow(
            bun="findings",
            firstPage=[{"number": 8}],
            existing=[{"number": 8}],
            audit="``` @someone",
        )
        comments = [
            call["args"] for call in result["calls"] if call["name"] == "createComment"
        ]
        self.assertEqual(len(comments), 1)
        self.assertEqual(comments[0]["issue_number"], 8)
        self.assertNotIn("@someone", comments[0]["body"])
        self.assertIn("' @\u200bsomeone", comments[0]["body"])
        self.assertNotIn("update", [call["name"] for call in result["calls"]])


if __name__ == "__main__":
    unittest.main()
