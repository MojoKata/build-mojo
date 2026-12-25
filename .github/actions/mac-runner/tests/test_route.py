"""The routing action's rule, route.sh, as the action, the Macs' guard and the projects files' check
run it: where a project's Mac jobs go for each kind of run, which jobs the guard admits, and which
projects files it takes, against a stand-in gh that logs how it's called. $TEST_SH names the shell
that `sh` is for the script (bash or dash; the system's sh when not set)."""

import json
import os
import shutil
import subprocess
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROUTE = os.path.join(os.path.dirname(HERE), "route.sh")
TOP = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(HERE))))
HUDKATA = os.path.join(TOP, "projects", "hudkata.json")
API = "api -H Accept: application/vnd.github.raw+json repos/MojoKata/build-mojo/contents/projects/hudkata.json?ref=master"
INTEL = '["self-hosted","hudkata-mac-intel"]'
SILICON = '["self-hosted","hudkata-mac"]'

# gh: the projects file from $STUB_DIR/api.json; with $STUB_GH 404, none there; with fail, no answer
GH = """#!/bin/sh
echo "gh $*" >> "$STUB_DIR/calls.log"
case ${STUB_GH:-ok} in
    ok) cat "$STUB_DIR/api.json" ;;
    404) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
    *) echo "error connecting to api.github.com" >&2; exit 1 ;;
esac
"""


def read(path):
    with open(path) as f:
        return f.read()


def fixture():
    """The tests' projects file: HudKata's, listing only the Intel Mac whatever HudKata's lists, so
    the routing to GitHub's Apple silicon and to the Intel Mac are both tested. HudKata's own file is
    checked as it is (test_every_projects_file_passes_the_strict_check)."""
    return dict(json.loads(read(HUDKATA)), macs=["intel"])


def write_project(path, text=None):
    with open(path, "w") as f:
        f.write(json.dumps(fixture(), indent=2) if text is None else text)


class Route(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        top = self.tmp.name
        self.stub = os.path.join(top, "stub")
        self.bin = os.path.join(top, "bin")
        # the action as a project's submodule has it: route.sh, and projects/ three folders up
        self.checkout = os.path.join(top, "build-mojo")
        action = os.path.join(self.checkout, ".github", "actions", "mac-runner")
        for d in (self.stub, self.bin, action, os.path.join(self.checkout, "projects")):
            os.makedirs(d)
        self.route = os.path.join(action, "route.sh")
        shutil.copy(ROUTE, self.route)
        write_project(os.path.join(self.checkout, "projects", "hudkata.json"))
        write_project(os.path.join(self.stub, "api.json"))
        with open(os.path.join(self.bin, "gh"), "w") as f:
            f.write(GH)
        os.chmod(os.path.join(self.bin, "gh"), 0o755)
        if os.environ.get("TEST_SH"):
            os.symlink(shutil.which(os.environ["TEST_SH"]), os.path.join(self.bin, "sh"))
        self.output = os.path.join(top, "output")
        self.event_path = os.path.join(top, "event.json")

    def tearDown(self):
        self.tmp.cleanup()

    def env(self, event, repo="MojoKata/HudKata", workflow=".github/workflows/ci.yml", ref="refs/heads/master",
            actor="dongryphon", triggering=None, pr=None, **more):
        """A run's environment, as GitHub sets it: PR is (author, head repository) for a pull request."""
        payload = {}
        if pr is not None:
            user, head = pr
            payload = {"pull_request": {"user": {"login": user},
                                        "head": {"repo": None if head is None else
                                                 {"full_name": head, "owner": {"login": head.split("/")[0]}}}}}
            ref = "refs/pull/7/merge"
        with open(self.event_path, "w") as f:
            json.dump(payload, f)
        env = {
            "PATH": f"{self.bin}:{os.environ['PATH']}",
            "STUB_DIR": self.stub,
            "TMPDIR": self.tmp.name,
            "GITHUB_EVENT_NAME": event,
            "GITHUB_REPOSITORY": repo,
            "GITHUB_WORKFLOW_REF": f"{repo}/{workflow}@{ref}",
            "GITHUB_REF": ref,
            "GITHUB_ACTOR": actor,
            "GITHUB_TRIGGERING_ACTOR": triggering or actor,
            "GITHUB_EVENT_PATH": self.event_path,
            "GITHUB_OUTPUT": self.output,
            "PROJECT": "hudkata",
            "GH_TOKEN": "the-runs-own",
        }
        env.update(more)
        return env

    def run_route(self, *args, **env):
        if os.path.exists(self.output):
            os.remove(self.output)
        return subprocess.run(["sh", self.route, *args], env=self.env(*env.pop("event_args", ()), **env),
                              capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=30)

    def routed(self, event, **kw):
        """The action's outputs for a run, and what it said."""
        out = self.run_route("route", event_args=(event,), **kw)
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        outputs = dict(line.split("=", 1) for line in read(self.output).splitlines())
        self.assertEqual(sorted(outputs), ["apple-silicon", "intel", "trusted", "why"])
        return outputs, out.stdout

    def calls(self):
        path = os.path.join(self.stub, "calls.log")
        return read(path).splitlines() if os.path.exists(path) else []

    # --- the action -------------------------------------------------------------------------------

    def test_a_fork_pull_request_by_a_trusted_login_goes_to_the_intel_mac(self):
        o, said = self.routed("pull_request", actor="donclaudio777", pr=("donclaudio777", "donclaudio777/HudKata"))
        self.assertEqual(o["intel"], INTEL)
        # the Apple silicon Mac isn't listed: GitHub's
        self.assertEqual(o["apple-silicon"], '"macos-26"')
        self.assertEqual(o["trusted"], "true")
        self.assertIn("a pull request by donclaudio777 from donclaudio777/HudKata, a trusted login's", o["why"])
        self.assertIn("projects/hudkata.json from MojoKata/build-mojo's master, by GitHub's API", o["why"])
        self.assertIn("apple-silicon: \"macos-26\", GitHub's, as hudkata doesn't list the apple-silicon Mac", said)
        # read with the run's token, and nothing written
        self.assertEqual(self.calls(), ["gh " + API])

    def test_trusted_runs(self):
        for event, kw, why in (
            ("push", {}, "a push to master"),
            ("workflow_dispatch", {"actor": "DonGryphon"}, "a run by hand by DonGryphon"),
            ("pull_request", {"pr": ("dongryphon", "MojoKata/HudKata")}, "from MojoKata/HudKata itself"),
            ("pull_request", {"pr": ("DonClaudio777", "DonGryphon/HudKata")}, "from DonGryphon/HudKata, a trusted login's"),
        ):
            o, _ = self.routed(event, **kw)
            self.assertEqual((o["trusted"], o["intel"]), ("true", INTEL), (event, kw))
            self.assertIn(why, o["why"], (event, kw))

    def test_untrusted_runs_go_to_githubs_images(self):
        for event, kw, why in (
            ("pull_request", {"actor": "stranger", "pr": ("stranger", "stranger/HudKata")},
             "a pull request by stranger, not a trusted login"),
            ("pull_request", {"pr": ("donclaudio777", "stranger/HudKata")},
             "from stranger/HudKata, neither MojoKata/HudKata nor a trusted login's"),
            ("pull_request", {"pr": ("donclaudio777", None)}, "from a deleted repository"),
            ("push", {"ref": "refs/heads/feature"}, "a push to refs/heads/feature, not to master"),
            ("workflow_dispatch", {"actor": "stranger"}, "a run by hand by stranger"),
            # a re-run, by hand, of a trusted login's run by someone else
            ("workflow_dispatch", {"triggering": "stranger"}, "a run by hand by stranger (started by dongryphon)"),
            # a fork's own run, of its own copy
            ("push", {"repo": "donclaudio777/HudKata"}, "the run is in donclaudio777/HudKata, not MojoKata/HudKata"),
            ("push", {"workflow": ".github/workflows/other.yml"}, "its workflow is MojoKata/HudKata/.github/workflows/other.yml"),
            ("push", {"workflow": ".github/workflows/CI.yml"}, "not MojoKata/HudKata's .github/workflows/ci.yml"),
            ("pull_request_target", {}, "the event pull_request_target"),
            ("schedule", {}, "the event schedule"),
        ):
            o, said = self.routed(event, **kw)
            self.assertEqual(o["trusted"], "false", (event, kw))
            self.assertEqual((o["apple-silicon"], o["intel"]), ('"macos-26"', '"macos-26-intel"'), (event, kw))
            self.assertIn(why, o["why"], (event, kw))
            self.assertIn("as the run isn't trusted", said)

    def test_a_pull_request_needs_its_actors_trusted(self):
        # a trusted login's pull request, from his fork
        pr = ("donclaudio777", "donclaudio777/HudKata")
        refused = (
            # another login's push to it (its run's actor, and so its triggering actor)
            ({"actor": "stranger"}, "a pull request by donclaudio777, its run's actor stranger (who opened it or "
                                    "pushed to it, say), not a trusted login"),
            # a re-run of its run by another login
            ({"actor": "donclaudio777", "triggering": "stranger"},
             "a pull request by donclaudio777, its run started by stranger (a re-run, say), not a trusted login"),
        )
        for kw, why in refused:
            o, said = self.routed("pull_request", pr=pr, **kw)
            self.assertEqual((o["trusted"], o["intel"]), ("false", '"macos-26-intel"'), kw)
            self.assertIn(why, o["why"], kw)
            self.assertIn("as the run isn't trusted", said)
            # and the guard, by the same rule
            out = self.guarded("pull_request", pr=pr, **kw)
            self.assertEqual(out.returncode, 1, kw)
            self.assertIn(why, out.stderr, kw)
        # both trusted, if not the author: admitted
        for kw in ({"actor": "donclaudio777"}, {"actor": "dongryphon", "triggering": "DonClaudio777"}):
            o, _ = self.routed("pull_request", pr=pr, **kw)
            self.assertEqual((o["trusted"], o["intel"]), ("true", INTEL), kw)
            self.assertIn("a pull request by donclaudio777 from donclaudio777/HudKata, a trusted login's", o["why"])
            out = self.guarded("pull_request", pr=pr, **kw)
            self.assertEqual(out.returncode, 0, (kw, out.stderr))

    def test_a_mac_the_project_lists(self):
        project = fixture()
        project["macs"] = ["apple-silicon", "intel"]
        with open(os.path.join(self.stub, "api.json"), "w") as f:
            json.dump(project, f)
        o, _ = self.routed("push")
        self.assertEqual((o["apple-silicon"], o["intel"]), (SILICON, INTEL))
        # out of service: neither listed
        project["macs"] = []
        with open(os.path.join(self.stub, "api.json"), "w") as f:
            json.dump(project, f)
        o, said = self.routed("push")
        self.assertEqual((o["trusted"], o["apple-silicon"], o["intel"]), ("true", '"macos-26"', '"macos-26-intel"'))
        self.assertIn("as hudkata doesn't list the intel Mac", said)

    def test_masters_file_rules_not_the_submodules(self):
        # the submodule's copy, older, lists the Apple silicon Mac; master's doesn't
        project = fixture()
        project["macs"] = ["apple-silicon", "intel"]
        with open(os.path.join(self.checkout, "projects", "hudkata.json"), "w") as f:
            json.dump(project, f)
        o, _ = self.routed("push")
        self.assertEqual(o["apple-silicon"], '"macos-26"')

    def test_no_answer_from_the_api_reads_the_checkouts_file(self):
        project = fixture()
        project["macs"] = ["apple-silicon", "intel"]
        with open(os.path.join(self.checkout, "projects", "hudkata.json"), "w") as f:
            json.dump(project, f)
        o, said = self.routed("pull_request", pr=("donclaudio777", "donclaudio777/HudKata"), STUB_GH="fail")
        self.assertEqual((o["apple-silicon"], o["intel"]), (SILICON, INTEL))
        self.assertIn("from the action's own checkout, as GitHub's API didn't answer "
                      "(error connecting to api.github.com)", o["why"])
        self.assertIn("::warning::", said)
        # and no checkout's file either: the step fails, rather than guess
        os.remove(os.path.join(self.checkout, "projects", "hudkata.json"))
        out = self.run_route("route", event_args=("push",), STUB_GH="fail")
        self.assertEqual(out.returncode, 1)
        self.assertIn("::error::", out.stdout)
        self.assertIn("is the build-mojo submodule checked out?", out.stdout)

    def test_none_on_master_is_an_answer(self):
        o, _ = self.routed("push", STUB_GH="404")
        self.assertEqual((o["trusted"], o["intel"]), ("false", '"macos-26-intel"'))
        self.assertIn("hudkata isn't a project on MojoKata/build-mojo's master", o["why"])

    def test_a_file_it_cant_use_trusts_nothing(self):
        for bad in ('{"repo": "MojoKata/HudKata"}', "not json",
                    # a line of its own smuggled into a login
                    json.dumps(fixture()).replace('"dongryphon"', '"x\\nrepo Evil/Repo"')):
            with open(os.path.join(self.stub, "api.json"), "w") as f:
                f.write(bad)
            o, said = self.routed("push")
            self.assertEqual((o["trusted"], o["intel"]), ("false", '"macos-26-intel"'), bad)
            self.assertIn("::warning::", said)

    def test_the_project_is_a_name(self):
        for bad in ("", "../x", "Hud", "a b"):
            out = self.run_route("route", event_args=("push",), PROJECT=bad)
            self.assertEqual(out.returncode, 1, bad)
            self.assertIn("project: a projects file's name", out.stdout)
        self.assertEqual(self.calls(), [])

    # --- the guard --------------------------------------------------------------------------------

    def guarded(self, event, mac="intel", job="unit", **kw):
        projects = os.path.join(self.tmp.name, "vm-projects")
        os.makedirs(projects, exist_ok=True)
        write_project(os.path.join(projects, "hudkata.json"))
        return self.run_route("guard", event_args=(event,), MAC_NAME=mac, PROJECTS=projects, GITHUB_JOB=job, **kw)

    def test_the_guard_admits_as_the_action_routes(self):
        ok = self.guarded("pull_request", pr=("donclaudio777", "donclaudio777/HudKata"))
        self.assertEqual(ok.returncode, 0, ok.stderr)
        self.assertIn("build-mojo-guard: MojoKata/HudKata's job unit: a pull request by donclaudio777 from "
                      "donclaudio777/HudKata, a trusted login's", ok.stdout)
        self.assertEqual(self.guarded("push", job="macos").returncode, 0)
        self.assertEqual(self.calls(), [])

    def test_the_guard_refuses(self):
        for kw, why in (
            ({"event": "pull_request", "pr": ("stranger", "stranger/HudKata")}, "a pull request by stranger, not a trusted login"),
            ({"event": "pull_request", "pr": ("donclaudio777", "stranger/HudKata")}, "neither MojoKata/HudKata nor"),
            ({"event": "push", "workflow": ".github/workflows/other.yml"}, "its workflow is"),
            ({"event": "push", "job": "linux"}, "the job linux, not one of unit macos"),
            ({"event": "push", "repo": "MojoKata/other"}, "the repository MojoKata/other is no project's"),
            ({"event": "push", "mac": "apple-silicon"}, "MojoKata/HudKata's project doesn't list this Mac"),
            ({"event": "push", "ref": "refs/heads/feature"}, "a push to refs/heads/feature"),
        ):
            event = kw.pop("event")
            out = self.guarded(event, **kw)
            self.assertEqual(out.returncode, 1, (kw, out.stdout))
            self.assertIn(why, out.stderr, kw)
            self.assertIn("this Mac (", out.stderr)

    # --- the check --------------------------------------------------------------------------------

    def check(self, text, *flags, name="hudkata.json"):
        path = os.path.join(self.tmp.name, name)
        with open(path, "w") as f:
            f.write(text if isinstance(text, str) else json.dumps(text))
        return subprocess.run(["sh", self.route, "check", *flags, path], env=self.env("push"),
                              capture_output=True, text=True, timeout=30)

    def test_every_projects_file_passes_the_strict_check(self):
        files = [os.path.join(TOP, "projects", f) for f in sorted(os.listdir(os.path.join(TOP, "projects")))]
        self.assertTrue(files)
        out = subprocess.run(["sh", self.route, "check", "--strict", *files], env=self.env("push"),
                             capture_output=True, text=True, timeout=30)
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)

    def test_the_check_refuses(self):
        good = fixture()
        for field in ("repo", "trusted", "macs", "labels", "workflow", "jobs", "branch"):
            p = dict(good)
            del p[field]
            out = self.check(p)
            self.assertEqual(out.returncode, 1, field)
            self.assertIn(f"FAIL  {self.tmp.name}/hudkata.json: ", out.stdout)
        for change, why in (
            ({"repo": "HudKata"}, "repo: OWNER/NAME"),
            ({"repo": "a/b/c"}, "repo: OWNER/NAME"),
            ({"trusted": []}, "trusted: not a list of names"),
            ({"trusted": ["a b"]}, "trusted: not a list of names"),
            ({"trusted": ["dg_x"]}, "isn't a GitHub login"),
            ({"macs": "intel"}, "macs: not a list of names"),
            ({"labels": {"apple-silicon": ["self-hosted", "hudkata-mac"]}}, "labels: none for intel"),
            ({"labels": {"intel": "self-hosted"}}, "labels: for intel, not a list of names"),
            ({"workflow": "ci.yml"}, "workflow: a file in .github/workflows"),
            ({"workflow": ".github/workflows/../x.yml"}, "workflow: a file in .github/workflows"),
            ({"jobs": ["a.b"]}, "isn't a job's ID"),
            ({"branch": "a..b"}, "branch: a branch's name"),
        ):
            p = dict(good, **change)
            out = self.check(p)
            self.assertEqual(out.returncode, 1, change)
            self.assertIn(why, out.stdout, change)

    def test_strict_is_build_mojos_own(self):
        good = fixture()
        for change, why in (
            ({"later": 1}, "fields this script doesn't read: later"),
            ({"macs": ["intel", "windows"], "labels": dict(good["labels"], windows=["self-hosted", "w"])},
             "'windows' isn't a Mac of build-mojo's"),
            ({"labels": {"intel": ["hudkata-mac-intel"]}}, "intel's without self-hosted"),
            ({"labels": {"intel": ["self-hosted", "macOS", "X64"]}}, "with none of the project's own"),
        ):
            p = dict(good, **change)
            # a newer file reads (route and guard leave a field or a Mac they don't know alone)...
            self.assertEqual(self.check(p).returncode, 0, change)
            # ...and only build-mojo's own check refuses it
            out = self.check(p, "--strict")
            self.assertEqual(out.returncode, 1, change)
            self.assertIn(why, out.stdout, change)
        out = self.check(good, "--strict", name="Hud_Kata.json")
        self.assertIn("its name: a project's", out.stdout)
        # a repository in two files
        a = os.path.join(self.tmp.name, "a.json")
        b = os.path.join(self.tmp.name, "b.json")
        for p in (a, b):
            write_project(p)
        out = subprocess.run(["sh", self.route, "check", "--strict", a, b], env=self.env("push"),
                             capture_output=True, text=True, timeout=30)
        self.assertEqual(out.returncode, 1)
        self.assertIn("is another projects file's too", out.stdout)


if __name__ == "__main__":
    unittest.main()
