"""mac/runner.sh's choice of tool by the Mac's chip (Tart on Apple silicon, VMware Fusion on Intel),
--probe's calls to Fusion's vmrun on an Intel Mac, Fusion's pf anchor and its LaunchDaemon (its
rules, its status, what makes the clones isolated, and the loop's refusal while they aren't), and
the repository it serves (BUILD_MOJO_REPO), one per Mac, against stand-ins for macOS's, gh's,
ssh's, pf's and Fusion's commands that log how they're called. What the commands do on a Mac is for
the owner's Mac to show (`--probe`)."""

import hashlib
import os
import signal
import subprocess
import tempfile
import time
import unittest

SCRIPT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "runner.sh")
VM = "build-mojo-mac"
PF_LABEL = "com.mojokata.build-mojo.mac.pf"
TOKEN = "18446744073709551615"

# The owner's Intel Mac, Dec 24: Fusion's networking file, its NAT network (VNET_8) on vmnet's
# bridge101, its host-only one on bridge100, and the Mac on its local network at en0
NETWORKING = """VERSION=1,0
answer VNET_1_DHCP yes
answer VNET_1_HOSTONLY_NETMASK 255.255.255.0
answer VNET_1_HOSTONLY_SUBNET 192.168.193.0
answer VNET_1_VIRTUAL_ADAPTER yes
answer VNET_8_DHCP yes
answer VNET_8_HOSTONLY_NETMASK 255.255.255.0
answer VNET_8_HOSTONLY_SUBNET 192.168.106.0
answer VNET_8_NAT yes
answer VNET_8_VIRTUAL_ADAPTER yes
"""
IFCONFIG = """lo0: flags=8049<UP,LOOPBACK,RUNNING,MULTICAST> mtu 16384
\toptions=1203<RXCSUM,TXCSUM,TXSTATUS,SW_TIMESTAMP>
\tinet 127.0.0.1 netmask 0xff000000
\tinet6 ::1 prefixlen 128
en0: flags=8863<UP,BROADCAST,SMART,RUNNING,SIMPLEX,MULTICAST> mtu 1500
\tether 3c:22:fb:00:00:01
\tinet 192.168.86.30 netmask 0xffffff00 broadcast 192.168.86.255
bridge100: flags=8863<UP,BROADCAST,SMART,RUNNING,SIMPLEX,MULTICAST> mtu 1500
\tinet 192.168.193.1 netmask 0xffffff00 broadcast 192.168.193.255
bridge101: flags=8863<UP,BROADCAST,SMART,RUNNING,SIMPLEX,MULTICAST> mtu 1500
\tinet 192.168.106.1 netmask 0xffffff00 broadcast 192.168.106.255
"""
# The anchor's rules for them, as the LaunchDaemon loads them
RULES = """\
# com.apple/build-mojo, by mac/runner.sh: VMware Fusion's NAT network 192.168.106.0/24, the Mac's side 192.168.106.1, on bridge101
# What the Mac starts to the VMs (its SSH), and its replies, by its state; nothing else to them
pass out quick on ! lo0 inet from 192.168.106.1 to 192.168.106.0/24 keep state
block return out quick on ! lo0 inet from ! 192.168.106.1 to 192.168.106.0/24
# No IPv6 from the VMs (Softnet passes none either)
block drop in quick on bridge101 inet6 all
# DHCP to the Mac's side, broadcast as a VM asks before it has an address
pass in quick on ! lo0 inet proto udp from { 0.0.0.0, 192.168.106.0/24 } port 68 to { 192.168.106.1, 255.255.255.255 } port 67 keep state
# Nothing else from an address that isn't a VM's
block drop in quick on bridge101 inet from ! 192.168.106.0/24 to any
# DNS to the Mac's side, which answers for the VMs; nothing else to the Mac's own addresses,
# nor to what isn't the internet
pass in quick on ! lo0 inet proto { udp, tcp } from 192.168.106.0/24 to 192.168.106.1 port 53 keep state
block return in quick on ! lo0 inet from 192.168.106.0/24 to { 192.168.106.1 }
block return in quick on ! lo0 inet from 192.168.106.0/24 to { 0.0.0.0/8, 10.0.0.0/8, 100.64.0.0/10, 127.0.0.0/8, \
169.254.0.0/16, 172.16.0.0/12, 192.0.0.0/24, 192.0.2.0/24, 192.88.99.0/24, 192.168.0.0/16, 198.18.0.0/15, 198.51.100.0/24, \
203.0.113.0/24, 224.0.0.0/4, 240.0.0.0/4 }
# The rest, the internet, which vmnet's NAT carries
pass in quick on ! lo0 inet from 192.168.106.0/24 to any keep state
"""

# Each stand-in logs its name and arguments to $STUB_LOG, then does as below. $STUB_ARCH is the
# Mac's chip as uname -m says it, $STUB_ARM64 sysctl's hw.optional.arm64 (empty: Intel's none).
STUBS = {
    "uname": 'case ${1:-} in -m) echo "$STUB_ARCH" ;; *) echo Darwin ;; esac',
    "sysctl": '[ -n "$STUB_ARM64" ] || exit 1; echo "$STUB_ARM64"',
    "sw_vers": "echo 26.2",
    # the login session is there; no LaunchAgent of the script's is loaded; a LaunchDaemon loaded
    # runs its program once, as RunAtLoad has launchd do
    "launchctl": (
        "case $* in\n"
        '    "print gui/"*/*) exit 1 ;;\n'
        '    "bootstrap system "*)\n'
        '        prog=$(sed -n "s|.*<string>/bin/sh</string><string>\\(.*\\)</string></array>.*|\\1|p" "$3")\n'
        '        sh "$prog" >> "$STUB_DIR/pf.log" 2>&1 || true ;;\n'
        "esac"
    ),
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
        "fi\n"
        # the network's checks in the clone: each refused, but $STUB_NET_OPEN's "HOST PORT"
        'if grep -q "^# build-mojo-net-checks" "$STUB_DIR/ssh-stdin-$n" 2>/dev/null; then\n'
        '    awk -v open="${STUB_NET_OPEN:-}" \'$1 == "check" { print (($2 " " $3) == open ? "connected " : "refused ") $2 " " $3 }\' "$STUB_DIR/ssh-stdin-$n"\n'
        "fi"
    ),
    # pf: enabled once -E is run, until $STUB_DIR/pf-enabled is deleted; the anchor's rules as they
    # were loaded (all it was given in $STUB_DIR/anchor.loaded), without their comments
    "pfctl": (
        "a=$STUB_DIR/anchor.rules\n"
        "case $* in\n"
        '    "-s info") if [ -f "$STUB_DIR/pf-enabled" ]; then echo "Status: Enabled for 0 days 00:01:00"; else echo "Status: Disabled"; fi ;;\n'
        f'    -E) touch "$STUB_DIR/pf-enabled"; echo "pf enabled" >&2; echo "Token : {TOKEN}" >&2 ;;\n'
        '    "-a com.apple/build-mojo -f -") tee "$STUB_DIR/anchor.loaded" | grep -v "^#" > "$a" ;;\n'
        '    "-a com.apple/build-mojo -s rules") cat "$a" 2>/dev/null ;;\n'
        '    "-a com.apple/build-mojo -F all") rm -f "$a" ;;\n'
        "esac"
    ),
    "ifconfig": 'cat "$STUB_DIR/ifconfig"',
    "route": 'printf "   route to: default\\ndestination: default\\n    gateway: 192.168.86.1\\n  interface: en0\\n"',
    "netstat": (
        'printf "%s\\n" "Proto Recv-Q Send-Q  Local Address          Foreign Address        (state)" \\\n'
        '    "tcp4       0      0  *.22                   *.*                    LISTEN" \\\n'
        '    "tcp46      0      0  *.5000                 *.*                    LISTEN" \\\n'
        '    "tcp4       0      0  192.168.106.1.53       *.*                    LISTEN" \\\n'
        '    "tcp4       0      0  127.0.0.1.631          *.*                    LISTEN"'
    ),
    # sudo runs what it's given, as you; install, so, without its owner and group
    "sudo": 'exec "$@"',
    "install": (
        "skip=\n"
        "for a do\n"
        "    shift\n"
        '    if [ -n "$skip" ]; then skip=; continue; fi\n'
        '    case $a in -o | -g) skip=1 ;; *) set -- "$@" "$a" ;; esac\n'
        "done\n"
        'exec /usr/bin/install "$@"'
    ),
    # BSD stat's -f, for the formats the script uses, with every file root's ($STUB_UID: another's)
    "stat": (
        "exec python3 -c '\n"
        "import os, sys, time\n"
        "a = sys.argv[1:]\n"
        "fmt, tfmt = a[a.index(\"-f\") + 1], \"%b %d %H:%M:%S %Y\"\n"
        "if \"-t\" in a: tfmt = a[a.index(\"-t\") + 1]\n"
        "try: st = os.stat(a[-1])\n"
        "except OSError: sys.exit(1)\n"
        "out = (fmt.replace(\"%u\", os.environ.get(\"STUB_UID\", \"0\")).replace(\"%Mp\", \"\")\n"
        "       .replace(\"%Lp\", \"%o\" % (st.st_mode & 0o777)).replace(\"%Sm\", time.strftime(tfmt, time.localtime(st.st_mtime)))\n"
        "       .replace(\"%m\", str(int(st.st_mtime))))\n"
        "print(out)\n"
        "' \"$@\""
    ),
    "shasum": (
        "exec python3 -c '\n"
        "import hashlib, sys\n"
        "files = [f for f in sys.argv[1:] if f not in (\"-a\", \"256\")]\n"
        "for f in files or [\"-\"]:\n"
        "    data = sys.stdin.buffer.read() if f == \"-\" else open(f, \"rb\").read()\n"
        "    print(hashlib.sha256(data).hexdigest() + \"  \" + f)\n"
        "' \"$@\""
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
        '    getGuestIPAddress) grep -qxF "$2" "$run" && echo 192.168.106.128 ||'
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
        # the root folders the LaunchDaemon's files go in, the networking file and the interfaces
        self.root = os.path.join(top, "root")
        for d in ("var/run", "var/log", "Library/LaunchDaemons", "Library/Application Support"):
            os.makedirs(os.path.join(self.root, d))
        for d in ("Library", "Library/LaunchDaemons", "Library/Application Support"):
            os.chmod(os.path.join(self.root, d), 0o755)
        self.pf_dir = os.path.join(self.root, "Library/Application Support/build-mojo")
        self.pf_program = os.path.join(self.pf_dir, "pf.sh")
        self.pf_plist = os.path.join(self.root, "Library/LaunchDaemons", PF_LABEL + ".plist")
        self.pf_status = os.path.join(self.root, "var/run/build-mojo-pf.status")
        self.networking = os.path.join(top, "networking")
        self.write(self.networking, NETWORKING)
        self.write(os.path.join(self.stub_dir, "ifconfig"), IFCONFIG)

    @staticmethod
    def write(path, text):
        with open(path, "w") as f:
            f.write(text)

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
            "BUILD_MOJO_PF_ROOT": self.root,
            "BUILD_MOJO_FUSION_NETWORKING": self.networking,
        }

    def run_script(self, chip, *args, repo=None, **more):
        env = self.env(chip)
        if repo is not None:
            env["BUILD_MOJO_REPO"] = repo
        env.update(more)
        return subprocess.run(["sh", SCRIPT, *args], env=env, capture_output=True, text=True,
                              timeout=60)

    def pf_installed(self):
        """Fusion's golden VM ready, and the LaunchDaemon installed as --probe installs it, its first
        run done; the calls logged so far, and what ssh was given, forgotten."""
        self.golden_ready()
        probe = self.run_script("intel", "--probe")
        self.assertEqual(probe.returncode, 0, probe.stdout + probe.stderr)
        os.remove(self.log)
        for f in os.listdir(self.stub_dir):
            if f.startswith("ssh-stdin-"):
                os.remove(os.path.join(self.stub_dir, f))
        return probe

    def daemon(self, *args):
        """The LaunchDaemon's program, as launchd runs it."""
        return subprocess.run(["sh", self.pf_program, *args], env=self.env("intel"),
                              capture_output=True, text=True, timeout=30)

    def status_edit(self, key, value):
        """The LaunchDaemon's status with KEY's value VALUE (None: no KEY line)."""
        lines = [l for l in read(self.pf_status).splitlines() if not l.startswith(key + " ")]
        if value is not None:
            lines.append(f"{key} {value}")
        self.write(self.pf_status, "\n".join(lines) + "\n")

    def network(self):
        """--status's line for the network."""
        out = self.run_script("intel", "--status")
        self.assertEqual(out.returncode, 0, out.stderr)
        return next(l for l in out.stdout.splitlines() if l.startswith("the network: "))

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
        self.assertIn("ok    its IP: 192.168.106.128", probe.stdout)
        self.assertIn("ok    in the clone: (stand-in) every check", probe.stdout)
        self.assertIn("ok    the network: pf, the anchor com.apple/build-mojo on bridge101 for Fusion's NAT "
                      "network 192.168.106.0/24", probe.stdout)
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

    def test_the_loop_runs_no_job_on_fusion_until_isolated(self):
        # the LaunchDaemon not installed
        self.golden_ready()
        said = self.loop_until("NOT isolated")
        self.assertIn("NOT isolated from the Mac's local network", said)
        self.assertIn(f"its pf LaunchDaemon, {PF_LABEL}, isn't installed", said)
        self.assertIn("the loop runs no job on Fusion", said)
        self.assertFalse(any(c.split()[2] == "clone" for c in self.calls("vmrun")), self.calls("vmrun"))

    def test_probe_installs_the_launchdaemon_which_loads_the_anchor(self):
        probe = self.pf_installed()
        # its plist: the program, as root, at load and every minute
        self.assertEqual(read(self.pf_plist).count(f"<string>{self.pf_program}</string>"), 1)
        self.assertIn("<key>StartInterval</key><integer>60</integer>", read(self.pf_plist))
        self.assertIn("<key>RunAtLoad</key><true/>", read(self.pf_plist))
        # the rules, for the network as the Mac has it: found, not named in the script
        self.assertEqual(read(os.path.join(self.stub_dir, "anchor.loaded")), RULES)
        self.assertIn("NAT network 192.168.106.0/24", probe.stdout)
        status = dict(l.split(" ", 1) for l in read(self.pf_status).splitlines())
        self.assertEqual(status["interface"], "bridge101")
        self.assertEqual(status["subnet"], "192.168.106.0/24")
        self.assertEqual(status["gateway"], "192.168.106.1")
        self.assertEqual(status["pf"], "enabled")
        self.assertEqual(status["rules"], hashlib.sha256(RULES.encode()).hexdigest())
        self.assertLess(abs(int(status["time"]) - time.time()), 30)
        self.assertEqual(oct(os.stat(self.pf_status).st_mode & 0o777), "0o644")
        # pf enabled by a hold of its own, its token kept for --remove
        self.assertEqual(read(os.path.join(self.pf_dir, "token")), TOKEN + "\n")
        # what the clone can't reach, each checked from inside it and refused
        for what in ("the Mac, at its side of Fusion's network, 192.168.106.1 port 22",
                     "the Mac, at its side of Fusion's network, 192.168.106.1 port 5000",
                     "the Mac, at its address on en0, 192.168.86.30 port 22",
                     "the local network's router, 192.168.86.1 port 80"):
            self.assertIn(f"ok    the network: the clone can't reach {what} (the Mac itself reaches it)",
                          probe.stdout)

    def test_probe_calls_sudo_to_install_it(self):
        self.golden_ready()
        probe = self.run_script("intel", "--probe")
        self.assertEqual(probe.returncode, 0, probe.stdout + probe.stderr)
        sudo = self.calls("sudo")
        self.assertEqual(sudo[:4], [
            f"install -d -o root -g wheel -m 755 {self.pf_dir}",
            f"install -o root -g wheel -m 755 {self.state}/pf.x/pf.sh {self.pf_program}",
            f"install -o root -g wheel -m 644 {self.state}/pf.x/pf.plist {self.pf_plist}",
            f"launchctl bootstrap system {self.pf_plist}",
        ])
        self.assertIn("-a com.apple/build-mojo -f -", self.calls("pfctl"))
        self.assertIn("-E", self.calls("pfctl"))
        # installed, a second probe asks sudo for nothing
        os.remove(self.log)
        again = self.run_script("intel", "--probe")
        self.assertEqual(again.returncode, 0, again.stdout + again.stderr)
        self.assertEqual(self.calls("sudo"), [])

    def test_the_rules_follow_the_network(self):
        self.pf_installed()
        # another subnet, on bridge100, and the Mac with an address on the internet (a utun's in
        # carrier-grade NAT is blocked as that already)
        self.write(self.networking, NETWORKING.replace("192.168.106.0", "172.16.50.0"))
        self.write(os.path.join(self.stub_dir, "ifconfig"), IFCONFIG
                   .replace("192.168.193.1 ", "172.16.50.1 ").replace("192.168.106.1 ", "192.168.193.1 ")
                   + "en1: flags=8863<UP> mtu 1500\n\tinet 17.5.7.8 netmask 0xffffff00\n"
                   + "utun3: flags=8051<UP> mtu 1280\n\tinet 100.80.1.2 --> 100.80.1.2 netmask 0xffffffff\n")
        out = self.daemon()
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        rules = read(os.path.join(self.stub_dir, "anchor.loaded"))
        self.assertIn("172.16.50.0/24, the Mac's side 172.16.50.1, on bridge100\n", rules)
        self.assertIn("block drop in quick on bridge100 inet6 all\n", rules)
        self.assertIn("block return in quick on ! lo0 inet from 172.16.50.0/24 to { 172.16.50.1, 17.5.7.8 }\n", rules)
        self.assertNotIn("bridge101", rules)
        self.assertNotIn("192.168.106", rules)
        self.assertIn("isolated by pf, the anchor com.apple/build-mojo on bridge100 for Fusion's NAT network "
                      "172.16.50.0/24", self.network())
        # no interface with the gateway, as when no VM runs: the rules that need none
        self.write(os.path.join(self.stub_dir, "ifconfig"), IFCONFIG.replace("192.168.106.1 ", "10.9.9.9 "))
        self.write(self.networking, NETWORKING)
        self.assertEqual(self.daemon().returncode, 0)
        rules = read(os.path.join(self.stub_dir, "anchor.loaded"))
        self.assertIn(", on none\n", rules)
        self.assertNotIn(" on bridge", rules)
        self.assertIn("pass in quick on ! lo0 inet from 192.168.106.0/24 to any keep state\n", rules)
        self.assertIn("(no interface until a VM runs) for Fusion's NAT network 192.168.106.0/24",
                      self.network())

    def test_the_daemon_loads_the_rules_again_only_when_pfs_differ(self):
        self.pf_installed()
        self.assertEqual(self.daemon().returncode, 0)
        self.assertEqual(self.calls("pfctl"), ["-a com.apple/build-mojo -s rules", "-s info", "-s info"])
        # flushed by someone else, or pf disabled: loaded and enabled again
        os.remove(os.path.join(self.stub_dir, "anchor.rules"))
        os.remove(os.path.join(self.stub_dir, "pf-enabled"))
        os.remove(self.log)
        self.assertEqual(self.daemon().returncode, 0)
        self.assertIn("-a com.apple/build-mojo -f -", self.calls("pfctl"))
        self.assertIn("-E", self.calls("pfctl"))
        self.assertIn("isolated by pf", self.network())
        # no NAT network: the status says so, and the clones aren't isolated
        os.remove(self.networking)
        self.assertEqual(self.daemon().returncode, 1)
        self.assertIn("NOT isolated: Fusion's clones are NOT isolated from the Mac's local network: "
                      f"{PF_LABEL} says: no NAT network (VNET_8) in Fusion's networking file", self.network())

    def test_isolated_only_on_a_fresh_status_for_the_network_now(self):
        self.pf_installed()
        self.assertIn("the network: isolated by pf, the anchor com.apple/build-mojo on bridge101 for Fusion's "
                      "NAT network 192.168.106.0/24", self.network())
        original = read(self.pf_status)
        for key, value, why in (
            ("time", str(int(time.time()) - 200), "status is 200 seconds old, not under 180"),
            ("error", "pfctl failed", f"{PF_LABEL} says: pfctl failed"),
            ("pf", None, "doesn't say pf is enabled"),
            ("interface", "bridge100", "rules are on bridge100, and Fusion's NAT network is on bridge101 now"),
            ("subnet", "192.168.107.0/24", "rules are for 192.168.107.0/24, and Fusion's NAT network is "
                                           "192.168.106.0/24 now"),
            ("rules", "0" * 64, "loaded aren't the ones this script makes for the network now"),
        ):
            self.status_edit(key, value)
            line = self.network()
            self.assertIn("NOT isolated", line, key)
            self.assertIn(why, line, key)
            self.write(self.pf_status, original)
        self.assertIn("isolated by pf", self.network())
        # the network changed since the LaunchDaemon's last run: its NAT on another interface
        self.write(os.path.join(self.stub_dir, "ifconfig"), IFCONFIG.replace("bridge101", "bridge102"))
        self.assertIn("rules are on bridge101, and Fusion's NAT network is on bridge102 now", self.network())
        self.write(os.path.join(self.stub_dir, "ifconfig"), IFCONFIG)
        # its program not this script's, or not root's
        program = read(self.pf_program)
        self.write(self.pf_program, program + "# changed\n")
        self.assertIn("isn't installed as this script installs it", self.network())
        self.write(self.pf_program, program)
        out = self.run_script("intel", "--status", STUB_UID="501")
        self.assertIn("the network: NOT isolated", out.stdout)
        self.assertIn("isn't installed as this script installs it", out.stdout)
        # in a folder others can change, as /usr/local is yours with Homebrew
        os.chmod(os.path.join(self.root, "Library/Application Support"), 0o775)
        self.assertIn("isn't installed as this script installs it", self.network())
        os.chmod(os.path.join(self.root, "Library/Application Support"), 0o755)
        os.remove(self.pf_status)
        self.assertIn("has written no status", self.network())

    def loop_until(self, said, **more):
        """The loop, run until it says SAID (or 30 seconds), then stopped: what it said."""
        err = os.path.join(self.tmp.name, "loop.err")
        env = self.env("intel")
        env.update(more)
        with open(err, "w") as out:
            loop = subprocess.Popen(["sh", SCRIPT, "--loop"], env=env, stdout=out, stderr=out)
        try:
            deadline = time.monotonic() + 30
            while time.monotonic() < deadline and said not in read(err):
                time.sleep(0.2)
        finally:
            loop.send_signal(signal.SIGTERM)  # its trap stops its nap and deletes any clone
            loop.wait(timeout=30)
        return read(err)

    def test_the_loop_runs_jobs_on_fusion_once_isolated(self):
        self.pf_installed()
        said = self.loop_until("GitHub gave no just-in-time runner")
        # a clone, checked from inside, then a runner asked for (which the stand-in gh refuses)
        self.assertNotIn("NOT isolated", said)
        self.assertTrue(any(c.split()[2] == "clone" for c in self.calls("vmrun")), self.calls("vmrun"))
        self.assertTrue(any("generate-jitconfig" in c for c in self.calls("gh")), self.calls("gh"))
        checks = [f for f in os.listdir(self.stub_dir) if f.startswith("ssh-stdin-")
                  and read(os.path.join(self.stub_dir, f)).startswith("# build-mojo-net-checks")]
        self.assertEqual(len(checks), 1)
        self.assertIn("check 192.168.106.1 22\n", read(os.path.join(self.stub_dir, checks[0])))

    def test_the_loop_gives_no_runner_to_a_clone_that_reaches_the_mac(self):
        self.pf_installed()
        said = self.loop_until("no runner for it", STUB_NET_OPEN="192.168.106.1 22")
        self.assertIn("no runner for it, as it isn't kept off the Mac's network: the clone reaches the Mac, "
                      "at its side of Fusion's network, 192.168.106.1 port 22", said)
        self.assertFalse(any("generate-jitconfig" in c for c in self.calls("gh")), self.calls("gh"))
        # and --probe fails
        probe = self.run_script("intel", "--probe", STUB_NET_OPEN="192.168.106.1 22")
        self.assertEqual(probe.returncode, 1)
        self.assertIn("FAIL  the network: the clone reaches the Mac, at its side of Fusion's network, "
                      "192.168.106.1 port 22", probe.stdout)

    def test_remove_unloads_the_anchor_and_deletes_the_launchdaemon(self):
        self.pf_installed()
        out = self.run_script("intel", "--remove")
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        sudo = self.calls("sudo")
        self.assertEqual(sudo, [
            f"launchctl bootout system/{PF_LABEL}",
            "sh -s remove",
            f"rm -f {self.pf_plist} {self.pf_status} {self.root}/var/log/build-mojo-pf.log",
            f"rm -rf {self.pf_dir}",
        ])
        self.assertEqual(self.calls("pfctl"), ["-a com.apple/build-mojo -F all", f"-X {TOKEN}"])
        for f in (self.pf_plist, self.pf_status, self.pf_dir):
            self.assertFalse(os.path.exists(f), f)
        self.assertIn("NOT isolated", self.network())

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
