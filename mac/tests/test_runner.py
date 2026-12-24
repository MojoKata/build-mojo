"""mac/runner.sh's choice of tool by the Mac's chip (Tart on Apple silicon, VMware Fusion on Intel),
--probe's calls to Fusion's vmrun on an Intel Mac, the loop's refusal there while Fusion's clones
aren't isolated, and the repository it serves (BUILD_MOJO_REPO), one per Mac, against stand-ins
for macOS's, gh's, ssh's and Fusion's commands that log how they're called. What the commands do
on a Mac is for the owner's Mac to show (`--probe`)."""

import os
import signal
import subprocess
import tempfile
import time
import unittest

SCRIPT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "runner.sh")
VM = "build-mojo-mac"

# Each stand-in logs its name and arguments to $STUB_LOG, then does as below. $STUB_ARCH is the
# Mac's chip as uname -m says it, $STUB_ARM64 sysctl's hw.optional.arm64 (empty: Intel's none).
STUBS = {
    "uname": 'case ${1:-} in -m) echo "$STUB_ARCH" ;; *) echo Darwin ;; esac',
    "sysctl": '[ -n "$STUB_ARM64" ] || exit 1; echo "$STUB_ARM64"',
    "sw_vers": "echo 26.2",
    # the login session is there; no LaunchAgent of the script's is loaded
    "launchctl": 'case $* in "print gui/"*/*) exit 1 ;; *) exit 0 ;; esac',
    "gh": 'case $* in *permissions.admin*) echo true ;; *) echo "HTTP 404" >&2; exit 1 ;; esac',
    "defaults": "echo 25H2",
    "nc": "exit 0",
    "caffeinate": "exit 0",
    "tart": 'case ${1:-} in --version) echo 2.43.0 ;; *) exit 1 ;; esac',
    # what it's given on stdin is kept; the probe's checks in the clone answer for themselves
    "ssh": (
        # asked without a key, as the check that sshd takes its key alone asks, it refuses as a
        # key-only sshd does
        'case " $* " in *" PubkeyAuthentication=no "*)\n'
        '    echo "admin@stand-in: Permission denied (publickey)." >&2; exit 255 ;;\n'
        'esac\n'
        'n=$(ls "$STUB_DIR" | grep -c "^ssh-stdin" || true)\n'
        'if [ ! -t 0 ]; then cat > "$STUB_DIR/ssh-stdin-$n"; fi\n'
        'if grep -q "build-mojo-provision: the end" "$STUB_DIR/ssh-stdin-$n" 2>/dev/null; then\n'
        '    echo "ok    in the clone: (stand-in) every check"\n'
        "fi"
    ),
    # Fusion's vmrun, keeping which VMs run in $STUB_DIR/running
    "vmrun": (
        '[ "$1" = -T ] && shift 2\n'
        'run=$STUB_DIR/running\n'
        'touch "$run"\n'
        "case $1 in\n"
        '    list) echo "Total running VMs: $(wc -l < "$run")"; cat "$run" ;;\n'
        '    listSnapshots) echo "Total snapshots: 1"; echo build-mojo-ready ;;\n'
        '    clone) mkdir -p "$(dirname "$3")"; echo \'displayName = "clone"\' > "$3" ;;\n'
        '    start) cp "$2" "$STUB_DIR/started.vmx"; echo "$2" >> "$run" ;;\n'
        '    getGuestIPAddress) grep -qxF "$2" "$run" && echo 192.168.86.20 ||'
        ' { echo "Error: The virtual machine is not powered on"; exit 255; } ;;\n'
        '    stop) grep -vxF "$2" "$run" > "$run.new" || true; mv "$run.new" "$run" ;;\n'
        '    deleteVM) rm -rf "$(dirname "$2")" ;;\n'
        "esac"
    ),
    "vmware-vdiskmanager": "exit 0",
}


def read(path):
    with open(path) as f:
        return f.read()


class MacRunner(unittest.TestCase):
    def guest_script(self):
        """What the probe sent the clone to run: the one ssh stdin that ends as the script does."""
        for f in sorted(os.listdir(self.stub_dir)):
            if f.startswith("ssh-stdin-"):
                text = read(os.path.join(self.stub_dir, f))
                if "build-mojo-provision: the end" in text:
                    return text
        return ""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        top = self.tmp.name
        self.bin = os.path.join(top, "bin")
        self.stub_dir = os.path.join(top, "stub")
        self.home = os.path.join(top, "home")
        self.fusion_app = os.path.join(top, "VMware Fusion.app")
        self.log = os.path.join(top, "calls.log")
        lib = os.path.join(self.fusion_app, "Contents", "Library")
        for d in (self.bin, self.stub_dir, self.home, lib):
            os.makedirs(d)
        for name, body in STUBS.items():
            where = lib if name in ("vmrun", "vmware-vdiskmanager") else self.bin
            path = os.path.join(where, name)
            with open(path, "w") as f:
                f.write(f'#!/bin/sh\necho "{name} $*" >> "$STUB_LOG"\n{body}\n')
            os.chmod(path, 0o755)
        self.state = os.path.join(self.home, ".build-mojo", "mac")
        self.golden = os.path.join(self.state, "fusion", f"{VM}.vmwarevm", f"{VM}.vmx")

    def tearDown(self):
        self.tmp.cleanup()

    def env(self, chip):
        arch, arm64 = {"intel": ("x86_64", ""), "arm": ("arm64", "1"), "rosetta": ("x86_64", "1")}[chip]
        return {
            "PATH": f"{self.bin}:{os.environ['PATH']}",
            "HOME": self.home,
            "STUB_LOG": self.log,
            "STUB_DIR": self.stub_dir,
            "STUB_ARCH": arch,
            "STUB_ARM64": arm64,
            "BUILD_MOJO_FUSION_APP": self.fusion_app,
            "BUILD_MOJO_VM_AWAKE": "0",
        }

    def run_script(self, chip, *args, repo=None):
        env = self.env(chip)
        if repo is not None:
            env["BUILD_MOJO_REPO"] = repo
        return subprocess.run(["sh", SCRIPT, *args], env=env, capture_output=True, text=True,
                              timeout=60)

    def calls(self, tool):
        with open(self.log) as f:
            return [line.split(" ", 1)[1].rstrip("\n") for line in f if line.startswith(tool + " ")]

    def golden_ready(self):
        """Fusion's golden VM as setting it up leaves it: made, set up, shut down, its snapshot taken."""
        os.makedirs(os.path.dirname(self.golden))
        with open(self.golden, "w") as f:
            f.write('displayName = "build-mojo-mac"\n')
        for record in ("vm", "golden", "ready", "by-hand"):
            with open(os.path.join(self.state, record), "w") as f:
                f.write(VM + "\n")
        for f in ("id_ed25519", "id_ed25519.pub", "known_hosts"):
            open(os.path.join(self.state, f), "w").close()

    def test_apple_silicon_is_tarts_and_intel_fusions(self):
        arm = self.run_script("arm", "--status")
        self.assertEqual(arm.returncode, 0, arm.stderr)
        self.assertIn("the Mac: Apple silicon; Tart 2.43.0", arm.stdout)
        self.assertIn("HUDKATA_MAC_RUNNER: not set (GitHub's macos-26)", arm.stdout)
        self.assertEqual(self.calls("vmrun"), [])
        intel = self.run_script("intel", "--status")
        self.assertEqual(intel.returncode, 0, intel.stderr)
        self.assertIn("the Mac: Intel; VMware Fusion 25H2", intel.stdout)
        self.assertIn("the network: NOT isolated", intel.stdout)
        self.assertIn("HUDKATA_MAC_RUNNER_INTEL: not set (GitHub's macos-26-intel", intel.stdout)

    def test_rosetta_is_still_apple_silicon(self):
        status = self.run_script("rosetta", "--status")
        self.assertIn("the Mac: Apple silicon; Tart", status.stdout)
        probe = self.run_script("rosetta", "--probe")
        self.assertEqual(probe.returncode, 1)
        self.assertIn("FAIL  this shell runs under Rosetta", probe.stdout)

    def test_no_fusion_says_where_it_is_from(self):
        os.remove(os.path.join(self.fusion_app, "Contents", "Library", "vmrun"))
        probe = self.run_script("intel", "--probe")
        self.assertEqual(probe.returncode, 1)
        self.assertIn("FAIL  VMware Fusion isn't at", probe.stdout)
        self.assertIn("free from Broadcom", probe.stdout)

    def test_probe_clones_starts_checks_and_deletes_a_linked_clone(self):
        self.golden_ready()
        probe = self.run_script("intel", "--probe")
        self.assertEqual(probe.returncode, 0, probe.stdout + probe.stderr)
        self.assertIn("ok    the golden VM build-mojo-mac: ready, from before", probe.stdout)
        self.assertIn("ok    its IP: 192.168.86.20", probe.stdout)
        self.assertIn("ok    in the clone: (stand-in) every check", probe.stdout)
        self.assertIn("WARN  the network: NOT isolated", probe.stdout)
        self.assertIn("ok    the probe: every step ok", probe.stdout)
        vmrun = [c for c in self.calls("vmrun") if not c.endswith((" list", " listSnapshots " + self.golden))]
        clone = next(c for c in vmrun if c.startswith("-T fusion clone ")).split()[4]
        name = os.path.basename(clone)[: -len(".vmx")]
        self.assertTrue(name.startswith(f"{VM}-job-"), name)
        self.assertEqual(clone, os.path.join(self.state, "fusion", f"{name}.vmwarevm", f"{name}.vmx"))
        self.assertEqual(vmrun, [
            f"-T fusion clone {self.golden} {clone} linked -snapshot=build-mojo-ready -cloneName={name}",
            f"-T fusion start {clone} nogui",
            f"-T fusion getGuestIPAddress {clone}",
            f"-T fusion stop {clone} hard",
            f"-T fusion deleteVM {clone}",
        ])
        # the clone started with the VM's size, Fusion's defaults: 4 CPUs, 16 GB
        started = read(os.path.join(self.stub_dir, "started.vmx"))
        self.assertIn('numvcpus = "4"', started)
        self.assertIn('memsize = "16384"', started)
        # the checks went to the clone with Intel's values, and the clone and its record are gone
        checks = self.guest_script()
        self.assertIn("ARCH='x86_64'", checks)
        self.assertIn("RUNNER_ARCH='x64'", checks)
        self.assertFalse(os.path.exists(os.path.dirname(clone)))
        self.assertFalse(os.path.exists(os.path.join(self.state, "clone")))

    def test_the_loop_runs_no_job_on_fusion(self):
        self.golden_ready()
        err = os.path.join(self.tmp.name, "loop.err")
        with open(err, "w") as out:
            loop = subprocess.Popen(["sh", SCRIPT, "--loop"], env=self.env("intel"),
                                    stdout=out, stderr=out)
        try:
            deadline = time.monotonic() + 30
            while time.monotonic() < deadline and "NOT isolated" not in read(err):
                time.sleep(0.2)
        finally:
            loop.send_signal(signal.SIGTERM)  # its trap stops its nap and deletes any clone
            loop.wait(timeout=30)
        said = read(err)
        self.assertIn("NOT isolated from the Mac's local network", said)
        self.assertIn("the loop runs no job on Fusion", said)
        self.assertFalse(any(c.split()[2] == "clone" for c in self.calls("vmrun")), self.calls("vmrun"))

    def test_remove_takes_its_state_folder_and_an_empty_build_mojo(self):
        top = os.path.dirname(self.state)
        self.golden_ready()
        out = self.run_script("intel", "--remove")
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        self.assertIn(f"-T fusion deleteVM {self.golden}", self.calls("vmrun"))
        self.assertFalse(os.path.exists(top))
        # ~/.build-mojo stays while something else is in it
        self.golden_ready()
        os.makedirs(os.path.join(top, "other"))
        out = self.run_script("intel", "--remove")
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        self.assertFalse(os.path.exists(self.state))
        self.assertEqual(os.listdir(top), ["other"])

    def test_the_repository_is_a_setting(self):
        default = self.run_script("arm", "--status")
        self.assertEqual(default.returncode, 0, default.stderr)
        self.assertIn("the repository: MojoKata/HudKata", default.stdout)
        self.assertIn("api repos/MojoKata/HudKata/actions/variables/HUDKATA_MAC_RUNNER --jq .value",
                      self.calls("gh"))
        os.remove(self.log)
        other = self.run_script("intel", "--status", repo="Example/other.repo")
        self.assertEqual(other.returncode, 0, other.stderr)
        self.assertIn("the repository: Example/other.repo", other.stdout)
        self.assertEqual(self.calls("gh"), [
            "api repos/Example/other.repo/actions/variables/HUDKATA_MAC_RUNNER_INTEL --jq .value"])

    def test_probe_gives_the_vm_and_the_record_the_repository(self):
        self.golden_ready()
        with open(os.path.join(self.state, "repo"), "w") as f:
            f.write("Example/other\n")
        probe = self.run_script("intel", "--probe", repo="Example/other")
        self.assertEqual(probe.returncode, 0, probe.stdout + probe.stderr)
        self.assertIn("ok    gh: an admin of Example/other", probe.stdout)
        self.assertIn("api repos/Example/other --jq .permissions.admin", self.calls("gh"))
        self.assertIn("REPO='Example/other'", self.guest_script())
        self.assertEqual(read(os.path.join(self.state, "repo")), "Example/other\n")

    def test_a_repository_not_owner_slash_name_is_refused(self):
        for bad in ("HudKata", "a/b/c", "/HudKata", "MojoKata/", "Mojo Kata/HudKata", "a/b|c",
                    "a/b&c"):
            out = self.run_script("arm", "--status", repo=bad)
            self.assertEqual(out.returncode, 1, bad)
            self.assertIn(f"BUILD_MOJO_REPO: a repository as OWNER/NAME, not '{bad}'", out.stderr)
        self.assertEqual(self.calls("gh"), [])

    def test_a_mac_serves_one_repository_until_removed(self):
        # set up before the record: MojoKata/HudKata's
        self.golden_ready()
        for action in ("--status", "--stop", "--remove", "--probe"):
            out = self.run_script("intel", action, repo="Example/other")
            self.assertEqual(out.returncode, 1, action)
            self.assertIn("this Mac's runner serves MojoKata/HudKata, not Example/other: run it with "
                          "BUILD_MOJO_REPO=MojoKata/HudKata", out.stdout + out.stderr)
        self.assertFalse(any(" -X " in c or c.startswith("variable ") for c in self.calls("gh")),
                         self.calls("gh"))
        self.assertTrue(os.path.exists(self.golden))
        # recorded: that one's, and the default refused
        with open(os.path.join(self.state, "repo"), "w") as f:
            f.write("Example/other\n")
        out = self.run_script("intel", "--status")
        self.assertEqual(out.returncode, 1)
        self.assertIn("serves Example/other, not MojoKata/HudKata", out.stderr)
        self.assertEqual(self.run_script("intel", "--status", repo="Example/other").returncode, 0)


if __name__ == "__main__":
    unittest.main()
