#!/bin/sh
# mac/runner.sh [--status | --stop | --remove [--force] | --probe]: the Mac CI jobs of the MojoKata
# organization's projects (build-mojo's projects/*.json: MojoKata/HudKata's `unit` and `macos`) on a
# Mac of your own, each in a fresh macOS 26 virtual machine made for it and deleted after it, when
# GitHub's own Mac runners are short (README.md). Run it in Terminal, in a clone of build-mojo, on an
# Apple silicon Mac on macOS 26, logged in (Tart needs the login session and its keychain), with gh
# logged in by the organization's token (the organization, below). It needs nothing else: macOS's
# own curl, shasum, ssh and jq, and your password for sudo once (step 2). On an Intel Mac it runs
# the VMs with VMware Fusion instead (Intel, below).
#
#     mac/runner.sh            set it up, or again after a change (the projects files' too): each
#                              step below checks first
#     mac/runner.sh --status   a table of the golden VM, its projects, the network, the loop, its
#                              clones and runners, and each runner's health: its slot's process
#                              running, and its runner online on GitHub in the last 10 minutes; the
#                              newest diagnostics bundle (step 7, f); each row marked
#     mac/runner.sh --stop     the loop stopped, its clones and their runners deleted (the jobs that
#                              the routing sends to this Mac wait for it meanwhile)
#     mac/runner.sh --remove   the same, then this Mac's runners in the organization, the golden VM
#                              and the image (if the script made the one and pulled the other), the
#                              diagnostics bundles (with the rest of ~/.build-mojo/mac),
#                              Softnet, its key and the script's Tart deleted (on Intel, the pf
#                              anchor, its NAT and its LaunchDaemon in Softnet's place, and
#                              build-mojo's network in Fusion); the runner group stays, as others'
#                              use it, and so does build-mojo's gh login (~/.build-mojo/gh)
#     mac/runner.sh --probe    the golden VM set up (steps 3 to 6), or the one there if it's ready,
#                              then a clone of it started headless and checked, each step ok or FAIL
#                              with what to do, and deleted: its IP, its SSH, what step 5 put in it,
#                              the grants as the jobs' shell sees them, and the network
#     mac/runner.sh --loop     the loop (step 7: its LaunchAgent runs it)
#     mac/runner.sh --slot=K   one of the loop's slots, 1 or 2 (two runners at once: the loop runs it)
#     mac/runner.sh --fix-legacy   TEMPORARY, once, on an Intel Mac set up before build-mojo#15 (the
#                              owner's): what it has from then made as setting it up now expects
#                              (--fix-legacy, near the end); then mac/runner.sh, then --probe
#
# Setting it up, --stop and --remove each delete the loop's idle runners on GitHub first, so no job
# lands on one while they work, then refuse while a clone's runner is running a job (GitHub won't
# delete that one), unless --force, leaving the loop as it was.
#
# Each job runs in a clone of one prepared VM, the golden VM, made for that job and deleted after it:
# nothing a job does reaches a later one, as the guard (below), the grants and all the rest come
# from the golden VM each time, and no job runs in that.
#
# The organization: BUILD_MOJO_ORG (MojoKata by default), whose projects the Mac serves. Its runners
# are registered there, in its runner group build-mojo, which setting it up makes (or finds) for
# selected repositories alone, every projects file's (whichever Macs it lists), public ones allowed
# (HudKata is public: safe here, as the routing and the guard admit no job but a trusted login's),
# and keeps in step with the projects files (on GitHub's Free plan too: MojoKata's group was made
# there). Only when GitHub refuses a group of the script's own (a plan or policy that doesn't allow
# one), by a 403 or 422 naming the plan (that alone, not any other failure, which stops it), do the
# runners go in the organization's Default group instead; the plan GitHub says the organization is
# on doesn't decide it, as the group is always tried first. The Default group is found by GitHub's default: true, and made to
# allow public repositories (when GitHub refuses that too, it stops, saying what to check in the
# organization's Settings > Actions > Runner groups > Default). With the Default group, every
# repository in the organization can target the runners' labels, so the guard in the VM is the only
# barrier: a job from a repository that isn't a project's, or from an untrusted login, is refused by
# its job-started hook before any of its steps run, which costs that job's clone and nothing more
# (--probe checks, in a clone, that it refuses a repository that isn't a project's). Setting it up,
# --status and --probe say which group it is (~/.build-mojo/mac/group), and it tries its own group
# first each time, so once GitHub allows it the runners move there. gh signs in with a fine-grained token for the
# organization whose only permission is the organization's "Self-hosted runners: Read and write"
# (mac/README.md, "The token"), in a gh config folder of build-mojo's own, ~/.build-mojo/gh, which
# every gh call of the script's uses, whatever GH_CONFIG_DIR says, and the loop too: the token in its
# hosts.yml (gh auth login --insecure-storage), so neither your own gh login nor its keychain entry,
# for the same account, is replaced. Setting it up checks it lists the runner groups and makes a
# just-in-time runner (one for the check, deleted at once). The script writes nothing to GitHub but
# its runners and that group, and no repository's variable. A Mac serves one organization: setting
# it up and --probe record it (~/.build-mojo/mac/org), with this Mac's ID (~/.build-mojo/mac/mac-id:
# its name, below, and a random part), which its runners' names start with, so no two Macs' clash
# and --remove deletes its own alone; a run naming another organization stops.
#
# The projects: build-mojo's projects/*.json, each a project's repository, its trusted logins, the
# Macs that take its jobs (`macs`: apple-silicon, intel; this Mac's name by its chip), each Mac's
# labels, and what the guard admits (its workflow file, its jobs, its branch; README.md, "The
# projects"). Setting it up checks them as build-mojo's CI does (the routing action's rule,
# .github/actions/mac-runner/route.sh, check --strict), stops if none lists this Mac, and sets the
# golden VM up with them (step 5, the guard) and records them as its (~/.build-mojo/mac/projects),
# which the loop reads: a clone's runner's labels are the union of the labels for this Mac of every
# project that lists it. So a project added or changed needs mac/runner.sh run again (it says so, as
# do --status and --probe, when the files differ from the golden VM's). Who's routed to a Mac is the
# routing action's: it reads master's files at each run, so a Mac is taken out of service at once by
# a commit to build-mojo that takes it out of `macs`, and while a Mac is down (asleep, stopped) the
# jobs routed to it wait (GitHub fails them after a day). There's no switch.
#
# The job needs: the golden VM has what the projects' jobs need, so the fastest build loads the Mac
# least and no job downloads its toolchain each time. Each project that lists this Mac says it in
# its own repository, .build-mojo/project.json at its branch (its projects file's `branch`), read
# through GitHub's API by gh's login (a 404: it needs nothing): rust.toolchain-file, the path of its
# rust-toolchain.toml, and cargo-install, crates as CRATE@VERSION (README.md, "Job needs"). It's
# checked strictly (no other key, every entry of its shape), and one that isn't stops the setting
# up, naming the project and the file, before anything changes. It grants no trust, which is the
# projects files' alone. Step 5 copies each toolchain file into a folder of its own in the VM, where
# `rustup toolchain install` reads it itself (its channel, components and profile), then builds each
# crate with that toolchain (cargo install --locked CRATE --version VERSION) as a user of the VM's
# own without sudo or admin (its build scripts can't change the golden VM), and copies only the
# binaries into ~/.cargo/bin, on the jobs' PATH, refusing one that shadows a command already there. It's recorded (~/.build-mojo/mac/needs: each project's needs file and toolchain
# file by their SHA-256), and given again only when that changes, or to a golden VM made anew: else
# nothing new is installed. --status and --probe read them again and say when they differ from what
# the golden VM has, which mac/runner.sh then gives it; meanwhile those jobs still work, installing
# what they need themselves (rustup reads their rust-toolchain.toml), only slower.
#
# Two runners at once: BUILD_MOJO_RUNNER_COUNT, 1 (the default) or 2, is how many clones the loop
# keeps at once, each with its own just-in-time runner, so two jobs run at once (two runners online
# with the same labels take two jobs; nothing in a project changes). Setting it up writes it
# into the loop's LaunchAgent, as it does BUILD_MOJO_ORG, where it stays until
# setting it up again names another (BUILD_MOJO_RUNNER_COUNT=1 mac/runner.sh goes back to one);
# --status shows it. Any other count is refused: macOS's licence lets a Mac run two macOS VMs at
# once, and the golden VM counts while it runs. So each VM the script runs holds one of two slots
# while it's there (the slots, in the code below): each of the loop's clones, --probe's, and the
# golden VM, which holds both while it's set up, so it never runs beside a clone. The loop runs a
# process for each of its slots, each doing step 7, with files of its own: slot K's end in -K, as do
# its clones' names. --probe takes the slot the loop doesn't use,
# or, with two, waits for the first a slot gives up between jobs (at once, if its runner has no
# job). Each clone has BUILD_MOJO_VM_CPUS and BUILD_MOJO_VM_MEMORY: with two, setting it up warns
# when the Mac's memory is under twice that and 8 GB for itself, or its physical cores under twice
# the CPUs.
#
# Setting it up:
#   1. Tart (Cirrus Labs, now OpenAI; Apple's Virtualization framework), the version below: the one
#      on PATH if it is that version, else its release, checked by its SHA-256, in ~/.build-mojo/mac.
#   2. Softnet (github.com/openai/softnet), Tart's network isolation (the network, below), the version
#      below, its release checked by its SHA-256, into /usr/local/libexec/build-mojo-softnet-<version>:
#      root's and set-user-ID root, as Tart itself sets it, since it makes the VM's network as root
#      before it drops to you. sudo asks for your password for that, once. The loop checks it (its
#      owner, mode and SHA-256) before each clone.
#   3. The golden VM, $BUILD_MOJO_VM, cloned from Cirrus Labs' macOS 26 (Tahoe) base image, pinned by its
#      digest (about 27 GB to download, once): auto-login as admin, passwordless sudo, Homebrew and its
#      tools, and SIP off, as their image templates make it (github.com/cirruslabs/macos-image-templates).
#      Its size is set from the variables below; its disk only ever grows. The script records the VM
#      it clones (~/.build-mojo/mac/vm) and configures, resizes, stops or deletes no other: a VM
#      of that name it didn't make stops it. --remove deletes the image from Tart's cache only if the
#      script's clone pulled it.
#   4. The golden VM started headless (`tart run --no-graphics`, on Softnet), its IP (`tart ip`), then
#      SSH as the image's documented user, admin (password admin): once with the password, to put a
#      key of the script's own in, then with that key; step 5 then turns off the VM's password and
#      keyboard-interactive SSH login, so the key alone gets in.
#   5. In it: what the image has, checked, and added where it isn't (on Intel, below): passwordless
#      sudo for admin, FileVault off, sleep and the screen lock off, the command line tools (from
#      Apple's software update, as Homebrew's installer gets them), and python.org's Python, its
#      installer checked by its SHA-256, if there's no Python of 3.11 or later; the disk grown to the
#      VM's size; rustup, its release checked by its SHA-256, and what the projects' jobs need (the
#      job needs, above) when it doesn't have that yet; GitHub's runner (actions/runner), its
#      release checked by its SHA-256, with no runner registered (each clone gets its own, step 7),
#      its .env giving the jobs the PATH of the provisioning, ~/.cargo/bin first;
#      a LaunchAgent in admin's GUI session that, at login, waits for a just-in-time configuration
#      and starts the runner with it, for one job; a job-started hook (the guard, below); and the
#      grants the end-to-end tests need, written to the system's and admin's TCC databases as Cirrus
#      Labs' and GitHub's images write theirs (SIP being off): Accessibility, Screen Recording and
#      posting events for /bin/bash, the runner's own programs and osascript, and Apple Events from
#      them to System Events, Finder and TextEdit.
#   6. The golden VM shut down from inside (so what step 5 wrote is on its disk) and recorded as
#      ready, which the loop waits for: it runs only while this sets it up, holding both slots once
#      the loop is stopped and a --probe's clone gone, so it and a clone never run at once (macOS
#      lets a Mac run two macOS VMs at a time, and Tart counts only running ones).
#   7. The loop, a LaunchAgent of yours, com.mojokata.build-mojo.mac.runner, a copy of this script in
#      ~/.build-mojo/mac run from your login on and again whenever it stops: a process for each of
#      its slots, $BUILD_MOJO_RUNNER_COUNT (two runners at once, above), each over and over, holding
#      its slot from before a. to after g.:
#      a. `tart clone` of the golden VM to a throwaway name, $BUILD_MOJO_VM-job-<time>-K (its slot,
#         K);
#      b. the clone started headless, on Softnet (the network, below);
#      c. its IP and its SSH (by the golden VM's host key), each within 5 minutes, else it didn't boot;
#      d. a just-in-time runner for one job from GitHub (REST, "Create configuration for a just-in-time
#         runner for an organization": named for this Mac's ID and the clone, labelled self-hosted,
#         macOS and ARM64, and with the projects' labels for this Mac, in the runner group
#         build-mojo), its configuration put in the clone over SSH, where the LaunchAgent of step 5
#         starts the runner with it in admin's GUI session;
#      e. waiting for that runner's one job, which GitHub deregisters it after; it ends too when the
#         runner is online with no job for $BUILD_MOJO_JIT_IDLE minutes (60: a fresh clone then), its
#         job passes $BUILD_MOJO_JOB_LIMIT minutes (60), it never comes online within 10 minutes, or it
#         goes offline for 5 (the Mac slept, say, and GitHub gave up on the job);
#      f. when its runner was seen running a job, however it ended (the loop stopping too), the
#         clone's diagnostics bundle, ~/.build-mojo/mac/diag/<clone>.tgz (the folder 700, its files
#         600), the newest $BUILD_MOJO_DIAG_KEEP kept (10; 0: none made, none kept) and the older
#         deleted. From the clone, over SSH: its crash reports since it booted (the system's and
#         admin's DiagnosticReports, by sudo), the system log from a minute before the job's start
#         (log show, compact, gzipped), the runner's logs (its _diag and its LaunchAgent's output,
#         never its configuration or credentials) and its state at the end (its uptime, who's logged
#         in, its processes by name, its displays), each step within a time limit (60 seconds, the
#         log 120), as the VM may be wedged, and none stopping the next. From the Mac, kept when the
#         VM is dead or unreachable (and alone when the loop stops): Fusion's vmware.log of the clone,
#         the slot's clone-K.log, and its loop-K.log's lines that name the clone. The VM's archives
#         stay archives in it, never unpacked on the Mac. It holds the job's output (its step logs,
#         which the runner masks secrets in), and it stays on the Mac: nothing sends it anywhere.
#         Nothing in it keeps the clone from being deleted, nor the loop from going on;
#      g. the runner deleted on GitHub if it's still there, so no job lands on it, then the clone
#         stopped and deleted, and again from a. A failure waits a minute more each time, up to 10.
#      The Mac is kept from sleeping when idle while the loop runs (caffeinate -i; BUILD_MOJO_VM_AWAKE=0
#      not; a closed laptop lid still sleeps it). Its log is ~/.build-mojo/mac/loop.log, each slot's
#      loop-K.log, and its clones' Tart's clone-K.log. Setting it up writes BUILD_MOJO_DIAG_KEEP into
#      the loop's LaunchAgent, where it stays until setting it up again names another, as
#      BUILD_MOJO_RUNNER_COUNT does; --status names the newest bundle. launchd starts it again
#      whenever it stops (its KeepAlive), and nothing else does; while it's down, the jobs routed to
#      this Mac wait for it.
#
# The network: each clone, and the golden VM while it's set up, runs on Softnet, a packet filter
# between the VM and the Mac's network that, by default, lets the VM send only to globally routable
# IPv4 addresses and to the Mac's side of the VM network (Tart's `tart run --help`, Softnet's
# README). Softnet filters by address, not by host name, so the policy can't be cut down to the hosts
# the jobs use (GitHub, its actions, artifact and cache storage, crates.io, static.rust-lang.org,
# PyPI), which are served from CDNs' and clouds' shared ranges. It keeps the VM off what isn't the
# internet instead: on top of that default, the VM may open no connection to the Mac but for DNS,
# which the Mac answers for it, nor to 10/8, 172.16/12, 192.168/16, 169.254/16, 100.64/10 (carrier-
# grade NAT, and Tailscale's addresses), multicast (224/4) or any of the Mac's own addresses; the
# Mac's SSH into it stays open. Softnet passes no IPv6 at all.
#
# On Fusion (Intel, below), which has no Softnet, the Mac's own kernel stands in for it: pf filters
# and NATs the VMs, and routes them. Not on Fusion's NAT network (vmnet8): there VMware's own NAT,
# vmnet-natd, root's, is the VMs' gateway (the subnet's .2, not the Mac's .1), takes their frames
# off the bridge itself and opens its own connections from the Mac, so pf sees only the Mac's own
# traffic, and the owner's clones reached his router through it (Dec 24). The VMs are on a host-only
# network instead, which has no vmnet-natd: build-mojo's own, which setting it up makes in Fusion's
# networking file ($BUILD_MOJO_FUSION_NETWORKING, /Library/Preferences/VMware Fusion/networking), as
# Fusion writes a host-only network's lines (DHCP on, a /24, a UUID of its own, a virtual adapter),
# with sudo: the first number free from vmnet77 (no line of that number in the file), and the lowest
# /24 from 172.22.0.0 to 172.31.255.0 that no network in the file, no address of the Mac's and no
# route of its has; then Fusion's vmnet-cli --configure (which writes its DHCP's file) and its
# networking restarted. If Fusion refuses it, it stops with Fusion's message, the file as it was.
# Its lines are recorded (~/.build-mojo/mac/network), and every run after uses that network alone,
# and stops (the loop runs no job) when its lines aren't as recorded, as it never takes over a
# network someone else changed; Fusion's own networks (vmnet1, vmnet8) it leaves alone. The Mac's
# side of it is the subnet's first address, and its interface the one with that address in ifconfig
# (vmnet's bridge, named on each Mac as vmnet makes it). Each packet of a VM's then enters the Mac's kernel on that bridge and is routed
# by it: IP forwarding on, and pf's anchor com.apple/build-mojo, under the nat-anchor, rdr-anchor
# and anchor "com.apple/*" that macOS's /etc/pf.conf already names (so that file isn't edited),
# NATs it out of the interface of the Mac's default route (Wi-Fi, Ethernet, as it moves) and filters
# it, in on the bridge, before it's forwarded. Fusion's DHCP for a host-only network gives a VM its
# address and the Mac's side for DNS, but no route: a block of the script's in that network's
# dhcpd.conf, outside the section Fusion writes, adds the Mac's side as the route and as DNS, and pf
# sends DNS asked of the Mac's side on to $BUILD_MOJO_FUSION_DNS (1.1.1.1), through the NAT, so
# nothing of the Mac's answers it. From the VMs, the rules pass DHCP to the Mac's side, DNS that way,
# and the internet (GitHub, crates.io, PyPI and the rest, by address as Softnet's are); they refuse
# at once (a reset, so a job fails fast) anything else to the Mac's side or to any of the Mac's own
# addresses, and anything to 10/8, 172.16/12, 192.168/16, 169.254/16, 100.64/10, loopback,
# multicast, broadcast and the rest of IANA's ranges that aren't the internet (Softnet's default);
# and they drop IPv6, any packet from an address that isn't a VM's, and any from a VM's address
# that comes from outside (so the NAT is the VMs' alone). The Mac's own connections to the VMs (its
# SSH) pass, their replies by pf's state, and nothing from the local network reaches a VM. Every VM
# on that network is under these rules, which keep it off the Mac's own services too.
# A LaunchDaemon of root's, com.mojokata.build-mojo.mac.pf, which setting it up and --probe install
# with sudo once (step 2), keeps it so: at load and every 60 s it finds the network and the default
# route as above, loads the rules again if pf's differ, keeps pf enabled by a hold of its own
# (pfctl -E's token), turns IP forwarding on (recording that it did, so --remove turns it off again,
# and off again itself when anything here fails), checks Fusion's DHCP still has the route and DNS,
# and writes what it did, readable by all, to /var/run/build-mojo-pf.status (the time, the network,
# the interface, the subnet, the gateway, the NAT's interface, the rules' SHA-256, pf enabled,
# forwarding on, the DHCP ok; or an error). The block in dhcpd.conf is written, and Fusion's
# networking restarted for its DHCP to read it (vmnet-cli --stop, --start), by that program run with
# the same sudo, not by launchd, and again only if Fusion writes the file again without it. Its
# program, a copy of the script's own text, is root's in /Library/Application Support/build-mojo (not
# /usr/local, which Homebrew gives you) and checked by its SHA-256, as Softnet is. The loop clones
# only while that status is under 3 minutes old, has no error, and is for the network and the
# default route as they are now, with the rules this script makes for them; and before a clone's
# runner, it checks from inside the clone that the clone can't connect to the Mac (at its side of
# Fusion's network and at its address on the local network, on SSH's port and on another it listens
# on) nor to the local network's router, and that it reaches the internet (api.github.com, by its
# DNS), else the clone gets no runner. `sudo pfctl -a com.apple/build-mojo -s rules` and `-s nat`
# show the rules as pf has them, `sysctl net.inet.ip.forwarding` the forwarding, and --probe checks
# them from a clone.
#
# The guard: the runner runs a job only of a project that lists this Mac, its repository the job's
# (GITHUB_REPOSITORY), from the project's workflow file, its job one of the project's `jobs`, and on
# a push to the project's branch, a run by hand by its trusted logins, or a pull request by a
# trusted login whose head is in the project's repository or a trusted login's (the owner's pull
# requests to MojoKata/HudKata come from the fork donclaudio777/HudKata, his agent's), its run's
# actor and triggering actor trusted too (who pushed to it, and who re-ran it); any other fails at
# its start. It's the routing action's own rule (route.sh guard), so the guard admits what
# the routing sends, and lives in the golden VM with the projects files it was set up with, so
# neither a pull request nor a job can change it.
#
# Intel: the script picks the tool by the Mac's chip (sysctl hw.optional.arm64, which Rosetta
# doesn't hide): Tart on Apple silicon, as above, and VMware Fusion on an Intel Mac, as Apple's
# Virtualization framework runs macOS guests only on Apple silicon, and Fusion only on Intel. Fusion
# is free (Broadcom's; its vmrun, in $BUILD_MOJO_FUSION_APP, /Applications/VMware Fusion.app), and
# yours to install: the script stops without it, saying where it's from. All but the tool is the
# same, from step 4 on: the runner, the guard, the grants and the loop, for the Intel
# Mac's jobs (macos-26-intel), its name in the projects files intel and its runners labelled X64
# (and with the projects' labels for intel). Its steps differ in these:
#   1, 2. VMware Fusion, opened once (it asks for your password for its helpers); in Softnet's place,
#      build-mojo's network in Fusion, the pf anchor's LaunchDaemon and the route and DNS in that
#      network's DHCP (the network, above), sudo asking for your password once.
#   3. The golden VM, made from Apple's installer, /Applications/Install macOS Tahoe.app (or
#      $BUILD_MOJO_MACOS_INSTALLER; softwareupdate --fetch-full-installer --full-installer-version 26.x
#      downloads it), as there's no pinned Intel image like Cirrus Labs': an install image from it
#      (createinstallmedia, which sudo asks your password for), a disk of $BUILD_MOJO_VM_DISK GB (set as
#      it's made: the disk of a VM with clones linked to it can't grow) and a .vmx of the VM's size,
#      in ~/.build-mojo/mac/fusion. It starts in a window of Fusion's, where you do once by hand
#      what Cirrus Labs' image templates did for Tart, which the script prints (and README.md says):
#      SIP off at the installer (csrutil disable), macOS installed, the account admin with the
#      password admin, and Remote Login on; it waits up to 3 hours for the VM's SSH.
#   3, 4. The golden VM's adapter on build-mojo's network (the network, above), as it's made (one
#      found on another stops it, which moves no VM); in it, over SSH, its route checked to be the
#      Mac's side, from Fusion's DHCP. The VM's IP from VMware Tools in it (`vmrun
#      getGuestIPAddress`), else from Fusion's DHCP lease for its MAC (that network's leases), and the
#      golden VM started headless (`vmrun start ... nogui`) once it's been set up.
#   6. Once it's shut down, the install image detached and deleted, and a snapshot of it taken,
#      build-mojo-ready, which each clone is linked to: a clone takes only what its job writes.
#   7. a. `vmrun clone ... linked -snapshot=build-mojo-ready`; b. `vmrun start ... nogui`; c. then the
#      pf anchor for the clone's network, and the clone's checks of it (the network, above), before
#      its runner; g. `vmrun stop ... hard`, then `vmrun deleteVM`.
# Fusion has no Softnet: its clones are on a host-only network, NATed by the Mac and kept off its
# local network and its own services by the pf anchor (the network, above). While that can't be
# shown, setting it up stops once the golden VM is ready, the loop runs no job, and --probe and
# --status say why; the guard would still refuse any job not of the projects' trusted logins.
#
# A failed download stops it, naming the host that refused it.
set -eu

# --- what it pins and makes ---------------------------------------------------------------------
# The organization whose projects it serves (the organization, above), and the runner group its
# runners are in there
ORG=${BUILD_MOJO_ORG:-MojoKata}
GROUP_NAME=build-mojo
TART_VERSION=2.43.0
TART_URL=https://github.com/openai/tart/releases/download/$TART_VERSION/tart.tar.gz
TART_SHA256=5816bc7d7c292bea1255a0f6a394d3765b07fe776ed899cf8e8de4459a2c1411
# Softnet, the release current when that Tart was (Nov 17, 2026), and its program in the archive
SOFTNET_VERSION=0.26.0
SOFTNET_URL=https://github.com/openai/softnet/releases/download/$SOFTNET_VERSION/softnet.tar.gz
SOFTNET_SHA256=8469759f9cdfaaba52a150b629877985129308461702bc074c3ad7727837db82
SOFTNET_BIN_SHA256=2ea5572268f814317bc3944d1352032f1f4dafe00bfe453eefc64e9dc32627a3
SOFTNET_DIR=/usr/local/libexec/build-mojo-softnet-$SOFTNET_VERSION
SOFTNET=$SOFTNET_DIR/softnet
# ghcr.io/cirruslabs/macos-tahoe-base:latest as it was on Dec 22, 2026 (built Dec 5)
IMAGE=ghcr.io/cirruslabs/macos-tahoe-base@sha256:f747a1980f560701c3f91ea5559371df4d12d2ff78a4b0bf34ba2d48135bb51a
# The runner's version as installed: it updates itself from GitHub past this (README.md); its
# Apple silicon (arm64) and Intel (x64) releases
RUNNER_VERSION=2.339.1
RUNNER_SHA256_arm64=7858ee3f0b31047857e4d2a5ab1858ac57dc585152033cc3c806434376826962
RUNNER_SHA256_x64=f959dbe3ace5e5a606cddbdd3ea71f0fedaffcb9b65e1d1e12732a4282287c35
RUSTUP_VERSION=1.29.4
RUSTUP_SHA256_arm64=217d1f3386b158fa54c14e234bf59b060abfb955d511e2603e94ace0467796f8
RUSTUP_SHA256_x64=f97e49b1b02ec47930267463c8f1167971e1cef8b664ef98eabb891cdd420d40
# The golden VM's user for the projects' crates, without sudo (the job needs, above): its name, its
# home, and the system's folders its builds see (the C compiler and linker, in /usr/bin)
BUILD_USER=_buildmojo
BUILD_HOME=/private/var/build-mojo-build
BUILD_PATH=/usr/bin:/bin:/usr/sbin:/sbin
# python.org's macOS installer (universal2), for a VM with no Python of 3.11 or later (step 5)
PYTHON_VERSION=3.14.11
PYTHON_SHA256=ce89b7aaf6567e80fb08ff2e99626c5779ebf40cba81bcae477060a4b7eefbf9
# VMware Fusion (Intel, above): where it's installed, the macOS installer its golden VM is made
# from, the guest type its .vmx names (Fusion's for macOS 26), and the snapshot the clones link to
FUSION_APP=${BUILD_MOJO_FUSION_APP:-/Applications/VMware Fusion.app}
VMRUN=$FUSION_APP/Contents/Library/vmrun
VDISK=$FUSION_APP/Contents/Library/vmware-vdiskmanager
INSTALLER=${BUILD_MOJO_MACOS_INSTALLER:-/Applications/Install macOS Tahoe.app}
GUEST_OS=${BUILD_MOJO_FUSION_GUEST_OS:-darwin25-64}
SNAPSHOT=build-mojo-ready

# The tool, by the Mac's chip: Tart on Apple silicon (sysctl says so under Rosetta too, where uname
# -m says x86_64), VMware Fusion on Intel
backend() {
    if [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = 1 ]; then
        echo tart
    elif [ "$(uname -m)" = x86_64 ]; then
        echo fusion
    else
        echo none
    fi
}
BACKEND=$(backend)
# What differs by the chip: the Mac, its name in the projects files (`macs`, `labels`), the runner's
# and rustup's releases, a clone's runner's labels of its own, and the VM's memory by default
# (Fusion's 16 GB: two fit in 64 GB)
if [ "$BACKEND" = fusion ]; then
    CHIP=Intel MAC_NAME=intel ARCH=x86_64 ARCH_LABEL=X64 MEMORY_MB=16384
    RUNNER_ARCH=x64 RUNNER_SHA256=$RUNNER_SHA256_x64
    RUSTUP_TRIPLE=x86_64-apple-darwin RUSTUP_SHA256=$RUSTUP_SHA256_x64
else
    CHIP="Apple silicon" MAC_NAME=apple-silicon ARCH=arm64 ARCH_LABEL=ARM64 MEMORY_MB=8192
    RUNNER_ARCH=arm64 RUNNER_SHA256=$RUNNER_SHA256_arm64
    RUSTUP_TRIPLE=aarch64-apple-darwin RUSTUP_SHA256=$RUSTUP_SHA256_arm64
fi
# The VM's size: CPUs, memory in MB, disk in GB, display in points
CPUS=${BUILD_MOJO_VM_CPUS:-4}
MEMORY=${BUILD_MOJO_VM_MEMORY:-$MEMORY_MB}
DISK=${BUILD_MOJO_VM_DISK:-100}
DISPLAY_SIZE=${BUILD_MOJO_VM_DISPLAY:-1920x1080}
case $DISPLAY_SIZE in
    [1-9]*x[1-9]*) case ${DISPLAY_SIZE%x*}${DISPLAY_SIZE#*x} in *[!0-9]*) DISPLAY_SIZE=bad ;; esac ;;
    *) DISPLAY_SIZE=bad ;;
esac
[ "$DISPLAY_SIZE" != bad ] || { echo "mac/runner.sh: BUILD_MOJO_VM_DISPLAY: WIDTHxHEIGHT, as 1920x1080" >&2; exit 2; }
# Fusion's display memory for it: 4 bytes a pixel, rounded up to MB, twice over. Without svga.autodetect
# Fusion gives 4 MB, room for no more than 1024 x 768 at 32 bits, all a macOS guest then offers (Dec 24)
VRAM=$(( ( (${DISPLAY_SIZE%x*} * ${DISPLAY_SIZE#*x} * 4 + 1048575) / 1048576 ) * 2 * 1048576 ))
# 1 (the default): keep the Mac from sleeping when idle while the loop runs (caffeinate -i), as a
# sleeping Mac takes no job; its display still sleeps, and a closed laptop lid still sleeps the Mac.
# 0: let it sleep
AWAKE=${BUILD_MOJO_VM_AWAKE:-1}
VM=${BUILD_MOJO_VM:-build-mojo-mac}
# The loop's limits, in minutes: a clone's runner online with no job, and its job
IDLE=${BUILD_MOJO_JIT_IDLE:-60}
JOB_LIMIT=${BUILD_MOJO_JOB_LIMIT:-60}
# The slots: the two macOS VMs macOS's licence lets a Mac run at once (two runners at once, above)
SLOTS=2
# Each clone's runner's labels: the ones config.sh gives a Mac's runner, then the projects' for this
# Mac (the projects, above)
BASE_LABELS="self-hosted macOS $ARCH_LABEL"
STATE=$HOME/.build-mojo/mac
# gh's config folder, build-mojo's own (the organization, above), for every gh call, the loop's too
# (its LaunchAgent has it); outside $STATE, so --remove leaves its login
GH_CONFIG_DIR=$HOME/.build-mojo/gh
export GH_CONFIG_DIR
SIGN_IN='GH_CONFIG_DIR=~/.build-mojo/gh gh auth login --with-token --insecure-storage < token.txt && rm token.txt'
# The projects (above): the checkout's projects files and the routing action's rule, route.sh, which
# checks them and is the guard; or, in the script's copy the loop runs, none (it reads what the
# golden VM was set up with, $SET_UP). BUILD_MOJO_PROJECTS is the tests' stand-in for
# the checkout's projects/, and nothing else's.
HERE=$(cd "$(dirname "$0")" && pwd)
if [ -f "$HERE/../.github/actions/mac-runner/route.sh" ]; then
    PROJECTS=${BUILD_MOJO_PROJECTS:-$(cd "$HERE/.." && pwd)/projects}
    ROUTE=$(cd "$HERE/.." && pwd)/.github/actions/mac-runner/route.sh
else
    PROJECTS='' ROUTE=''
fi
SET_UP=$STATE/projects
# Fusion's VMs, each in its own folder: the golden VM, its clones and the install image
FUSION_VMS=$STATE/fusion
ISO=$FUSION_VMS/install-macos.iso
# The loop's LaunchAgent, by its label
AGENT=com.mojokata.build-mojo.mac.runner
AGENT_PLIST=$HOME/Library/LaunchAgents/$AGENT.plist
# A setting's value as the loop's LaunchAgent has it, by its variable's name (setting it up writes it there)
agent_env() {
    sed -n "s|^ *<key>$1</key><string>\\(.*\\)</string>\$|\\1|p" "$AGENT_PLIST" 2>/dev/null | head -n 1
}
# How many clones the loop keeps at once, each with its runner (two runners at once, above):
# BUILD_MOJO_RUNNER_COUNT, else what the loop's LaunchAgent has, else 1
RUNNER_COUNT=${BUILD_MOJO_RUNNER_COUNT:-}
COUNT_FROM=BUILD_MOJO_RUNNER_COUNT
if [ -z "$RUNNER_COUNT" ]; then RUNNER_COUNT=$(agent_env BUILD_MOJO_RUNNER_COUNT) COUNT_FROM="the loop's LaunchAgent, $AGENT_PLIST,"; fi
if [ -z "$RUNNER_COUNT" ]; then RUNNER_COUNT=1 COUNT_FROM=default; fi
# How many diagnostics bundles the loop keeps, the newest (step 7, f): BUILD_MOJO_DIAG_KEEP,
# else what the loop's LaunchAgent has, else 10; 0, none made. Each step of a bundle's in the VM has
# DIAG_LIMIT seconds (the system log's twice that); BUILD_MOJO_DIAG_LIMIT is the tests' stand-in
# for 60, and nothing else's.
DIAG=$STATE/diag
DIAG_KEEP=${BUILD_MOJO_DIAG_KEEP:-}
KEEP_FROM=BUILD_MOJO_DIAG_KEEP
if [ -z "$DIAG_KEEP" ]; then DIAG_KEEP=$(agent_env BUILD_MOJO_DIAG_KEEP) KEEP_FROM="the loop's LaunchAgent, $AGENT_PLIST,"; fi
if [ -z "$DIAG_KEEP" ]; then DIAG_KEEP=10 KEEP_FROM=default; fi
DIAG_LIMIT=${BUILD_MOJO_DIAG_LIMIT:-60}
# The network (above), as Softnet's rules (its `softnet --help`): what the VM may and may not reach
NET_ALLOW='in proto tcp @host port 22,out proto udp @host port 53,out proto tcp @host port 53'
NET_BLOCK='out @host,out 10.0.0.0/8,out 172.16.0.0/12,out 192.168.0.0/16,out 169.254.0.0/16,out 100.64.0.0/10,out 224.0.0.0/4'
# Fusion's stand-in for Softnet (Intel, below): the pf anchor, the LaunchDaemon that keeps it loaded,
# its program (a root's copy of pf_program, below), the hold on pf it keeps, the record that it
# turned the Mac's IP forwarding on, its status and its log; Fusion's networking file, and the public
# DNS server the VMs' DNS goes to. BUILD_MOJO_PF_ROOT is the tests' stand-in for /, and nothing
# else's.
PF_ANCHOR=com.apple/build-mojo
PF_LABEL=com.mojokata.build-mojo.mac.pf
PF_ROOT=${BUILD_MOJO_PF_ROOT:-}
PF_DIR="$PF_ROOT/Library/Application Support/build-mojo"
PF_PROGRAM=$PF_DIR/pf.sh
PF_TOKEN=$PF_DIR/token
PF_FORWARDING=$PF_DIR/forwarding
PF_PLIST=$PF_ROOT/Library/LaunchDaemons/$PF_LABEL.plist
PF_STATUS=$PF_ROOT/var/run/build-mojo-pf.status
PF_LOG=$PF_ROOT/var/log/build-mojo-pf.log
NETWORKING=${BUILD_MOJO_FUSION_NETWORKING:-/Library/Preferences/VMware Fusion/networking}
VMNET_CLI=$FUSION_APP/Contents/Library/vmnet-cli
# build-mojo's own host-only network in Fusion (the network, below), which setting it up makes: the
# first number free from NET_FIRST, and the first /24 free in NET_FROM to NET_TO; recorded as its
# lines in Fusion's networking file, as they were written ($NET_RECORD), which every run reads (net_vars)
NET_RECORD=$STATE/network
NET_FIRST=77
NET_FROM=172.22.0.0
NET_TO=172.31.255.0
DNS=${BUILD_MOJO_FUSION_DNS:-1.1.1.1}
# ------------------------------------------------------------------------------------------------

say() { echo "mac/runner.sh: $*" >&2; }
# --probe's report: a step ok, failed (with what to do), or a note
PROBING=
report() { printf '%-5s %s\n' "$1" "$2"; }
die() { if [ -n "$PROBING" ]; then report FAIL "$*"; else say "$*"; fi; exit 1; }
usage() { sed -n '2,/^set -eu/p' "$0" | sed -e '$d' -e 's/^# \{0,1\}//'; exit 2; }
now() { date +%s; }
log() { say "$(date '+%F %T'): $*"; }

case $ORG in
    '' | -* | *[!A-Za-z0-9-]*) die "BUILD_MOJO_ORG: a GitHub organization's login, as MojoKata, not '$ORG'" ;;
esac
case $IDLE$JOB_LIMIT in
    *[!0-9]*) die "BUILD_MOJO_JIT_IDLE, BUILD_MOJO_JOB_LIMIT: minutes, not '$IDLE' and '$JOB_LIMIT'" ;;
esac
case $RUNNER_COUNT in
    1 | 2) ;;
    *) die "BUILD_MOJO_RUNNER_COUNT ($COUNT_FROM): 1 or 2 clones at once, not '$RUNNER_COUNT': macOS's licence lets a Mac run two macOS VMs at once, and the golden VM counts while it runs, so setting it up and the loop never run more than two together" ;;
esac
case $DIAG_KEEP in
    [0-9] | [1-9][0-9] | [1-9][0-9][0-9]) ;;
    *) die "BUILD_MOJO_DIAG_KEEP ($KEEP_FROM): how many diagnostics bundles the loop keeps, 0 to 999 (0: none made), not '$DIAG_KEEP'" ;;
esac
case $DIAG_LIMIT in
    [1-9] | [1-9][0-9] | [1-9][0-9][0-9]) ;;
    *) die "BUILD_MOJO_DIAG_LIMIT: seconds, 1 to 999, not '$DIAG_LIMIT'" ;;
esac
# (pf_program writes them into its program, in single quotes)
case $PF_ROOT$NETWORKING$FUSION_APP in
    *[!A-Za-z0-9\ ._/-]*) die "BUILD_MOJO_FUSION_NETWORKING, BUILD_MOJO_FUSION_APP: paths of letters, digits, spaces and ._/-, not '$NETWORKING' and '$FUSION_APP'" ;;
esac
# An IPv4 address, as four numbers of 0 to 255
dotted_ok() {
    case $1 in *[!0-9.]* | *..* | .* | *. | *.*.*.*.*) return 1 ;; *.*.*.*) ;; *) return 1 ;; esac
    rest=$1
    while [ -n "$rest" ]; do
        [ "${rest%%.*}" -le 255 ] || return 1
        case $rest in *.*) rest=${rest#*.} ;; *) rest= ;; esac
    done
}
dotted_ok "$DNS" || die "BUILD_MOJO_FUSION_DNS: a public DNS server's IPv4 address, as 1.1.1.1, not '$DNS'"
# build-mojo's network, from its record: VNET (vmnet77, say), NET_SUBNET (its /24's address), its
# DHCP's file beside Fusion's networking file (DHCPD_CONF) and its leases (LEASES); none before it's
# made
net_vars() {
    VNET='' NET_SUBNET='' DHCPD_CONF=''
    if [ -f "$NET_RECORD" ]; then
        nv_n=$(sed -n 's/^answer VNET_\([0-9]*\)_HOSTONLY_SUBNET .*$/\1/p' "$NET_RECORD")
        NET_SUBNET=$(sed -n 's/^answer VNET_[0-9]*_HOSTONLY_SUBNET \(.*\)$/\1/p' "$NET_RECORD")
        case $nv_n in
            [1-9] | [1-9][0-9] | [1-9][0-9][0-9]) ;;
            *) die "$NET_RECORD, build-mojo's network as setting it up recorded it, has no one network's HOSTONLY_SUBNET line: is it the script's?" ;;
        esac
        dotted_ok "$NET_SUBNET" || die "$NET_RECORD: its subnet, '$NET_SUBNET', isn't an IPv4 address"
        VNET=vmnet$nv_n DHCPD_CONF=$(dirname "$NETWORKING")/vmnet$nv_n/dhcpd.conf
    fi
    # Fusion's DHCP leases for it, where a VM without VMware Tools is found by its MAC
    LEASES=${BUILD_MOJO_FUSION_LEASES:-/var/db/vmware/vmnet-dhcpd-$VNET.leases}
}
net_vars

ACTION=setup FORCE='' SLOT_ARG=''
for arg in "$@"; do
    case $arg in
        --status) ACTION=status ;;
        --stop) ACTION=stop ;;
        --remove) ACTION=remove ;;
        --loop) ACTION=loop ;;
        --slot=1 | --slot=2) ACTION=slot SLOT_ARG=${arg#--slot=} ;;
        --probe) ACTION=probe ;;
        --fix-legacy) ACTION=fix-legacy ;; # (TEMPORARY: --fix-legacy, below)
        --force) FORCE=1 ;;
        *) usage ;;
    esac
done

# fetch URL FILE SHA256: URL to FILE, failing on its HTTP status, naming the host that refused it,
# and checked by its SHA-256. (The VM's provisioning, below, has its own copy.)
fetch() {
    if ! got=$(curl -fsSL --retry 3 --connect-timeout 20 -w '%{url_effective}' -o "$2" "$1"); then
        host=$(printf '%s\n' "${got:-$1}" | sed -n 's|^[a-z]*://\([^/:]*\).*|\1|p')
        die "the download of $1 failed at $host (curl, above)"
    fi
    sum=$(shasum -a 256 "$2" | cut -d' ' -f1)
    [ "$sum" = "$3" ] || die "$1: SHA-256 $sum, not the pinned $3"
}

on_this_mac() {
    [ "$(uname -s)" = Darwin ] || die "this runs on a Mac"
    v=$(sw_vers -productVersion)
    case $BACKEND in
        tart)
            [ "$(uname -m)" = arm64 ] ||
                die "this shell runs under Rosetta ($(uname -m)): run it in a Terminal that doesn't (Get Info on Terminal, 'Open using Rosetta' off)"
            [ "${v%%.*}" -ge 26 ] || die "macOS $v: a macOS 26 VM needs macOS 26 or later on the Mac" ;;
        fusion) fusion_ok ;;
        *) die "this runs on an Apple silicon or an Intel Mac, not $(uname -m)" ;;
    esac
    launchctl print "gui/$(id -u)" >/dev/null 2>&1 ||
        die "no login session: run it in Terminal on the Mac, logged in, not over SSH"
    [ "${1:-}" = no-gh ] || gh_ok || die "$GH_PROBLEM"
}

# How to make the token gh signs in with, for what says it's missing
TOKEN_HOW="the token is a fine-grained one for $ORG with the organization permission Self-hosted runners: Read and write and nothing else, signed in to build-mojo's own gh folder with   $SIGN_IN   (mac/README.md, \"The token\")"

# gh, logged in by its own login with a token that reads the organization's runner groups, or
# GH_PROBLEM says what's wrong (setting it up then checks it makes a just-in-time runner, jit_check)
gh_ok() {
    GH_PROBLEM=
    if ! command -v gh >/dev/null; then
        GH_PROBLEM="gh isn't installed (https://cli.github.com)"
    elif [ ! -s "$GH_CONFIG_DIR/hosts.yml" ]; then
        GH_PROBLEM="gh has no login in build-mojo's own gh folder, $GH_CONFIG_DIR (your own gh login is left alone): sign in there with the token,   $SIGN_IN   ($TOKEN_HOW)"
    # signed in without --insecure-storage: the token went to the keychain, whose entry is gh's for
    # that account in every folder, so your own gh login may now be this token
    elif ! grep -q '^ *oauth_token:' "$GH_CONFIG_DIR/hosts.yml"; then
        GH_PROBLEM="the login in build-mojo's own gh folder, $GH_CONFIG_DIR, keeps its token in the keychain, not in the folder (signed in without --insecure-storage), and gh's keychain entry for an account is the same in every folder, so your own gh login for that account may now be this token: rm -rf $GH_CONFIG_DIR, sign in again with   $SIGN_IN   , then your own gh login again (gh auth login)"
    elif ! gh api "orgs/$ORG/actions/runner-groups" --jq .total_count >/dev/null 2>&1; then
        GH_PROBLEM="gh can't list $ORG's runner groups: $TOKEN_HOW"
    # the loop reads gh's stored login, not a GH_TOKEN of this shell's
    elif ! env -i HOME="$HOME" PATH="$PATH" GH_CONFIG_DIR="$GH_CONFIG_DIR" \
        gh api "orgs/$ORG/actions/runner-groups" --jq .total_count >/dev/null 2>&1; then
        GH_PROBLEM="gh works here only by this shell's environment (GH_TOKEN?): the loop needs the login in build-mojo's own gh folder, $GH_CONFIG_DIR,   $SIGN_IN   (mac/README.md, \"The token\")"
    fi
    [ -z "$GH_PROBLEM" ]
}

# VMware Fusion (Intel, above), installed by you: the script doesn't install it
fusion_ok() {
    { [ -x "$VMRUN" ] && [ -x "$VDISK" ]; } ||
        die "VMware Fusion isn't at $FUSION_APP (no $VMRUN): it's free from Broadcom (https://www.vmware.com/products/desktop-hypervisor/workstation-and-fusion, a Broadcom account's downloads); install it, open it once, then again (BUILD_MOJO_FUSION_APP names another place)"
}
fusion_version() { defaults read "$FUSION_APP/Contents/Info" CFBundleShortVersionString 2>/dev/null || echo "version unknown"; }

# Tart, the pinned version: the one on PATH, or the script's own copy
tart_path() {
    if command -v tart >/dev/null && [ "$(tart --version 2>/dev/null)" = "$TART_VERSION" ]; then
        command -v tart
    else
        echo "$STATE/tart-$TART_VERSION/tart.app/Contents/MacOS/tart"
    fi
}
TART=
if [ "$BACKEND" = tart ]; then TART=$(tart_path); fi

install_tart() {
    [ -x "$TART" ] && return
    say "Tart $TART_VERSION, into $STATE/tart-$TART_VERSION"
    mkdir -p "$STATE/tart-$TART_VERSION"
    fetch "$TART_URL" "$STATE/tart.tar.gz" "$TART_SHA256"
    tar -xzf "$STATE/tart.tar.gz" -C "$STATE/tart-$TART_VERSION"
    rm -f "$STATE/tart.tar.gz"
    [ "$("$TART" --version)" = "$TART_VERSION" ] || die "$TART isn't Tart $TART_VERSION"
}

# Softnet as step 2 installs it: the pinned program, root's, set-user-ID, in a folder of root's
softnet_ok() {
    [ -f "$SOFTNET" ] && [ "$(stat -f '%u %Mp%Lp' "$SOFTNET")" = "0 4755" ] &&
        [ "$(stat -f '%u' "$SOFTNET_DIR")" = 0 ] &&
        [ "$(shasum -a 256 "$SOFTNET" | cut -d' ' -f1)" = "$SOFTNET_BIN_SHA256" ]
}

install_softnet() {
    softnet_ok && return
    say "Softnet $SOFTNET_VERSION, into $SOFTNET_DIR, root's and set-user-ID (it makes the VMs' network as root, then drops to you): sudo asks for your password"
    mkdir -p "$STATE"
    rm -rf "$STATE/softnet.x"
    mkdir "$STATE/softnet.x"
    fetch "$SOFTNET_URL" "$STATE/softnet.tar.gz" "$SOFTNET_SHA256"
    tar -xzf "$STATE/softnet.tar.gz" -C "$STATE/softnet.x" softnet
    sum=$(shasum -a 256 "$STATE/softnet.x/softnet" | cut -d' ' -f1)
    [ "$sum" = "$SOFTNET_BIN_SHA256" ] || die "softnet in $SOFTNET_URL: SHA-256 $sum, not the pinned $SOFTNET_BIN_SHA256"
    sudo install -d -o root -g wheel -m 755 "$SOFTNET_DIR"
    sudo install -o root -g wheel -m 4755 "$STATE/softnet.x/softnet" "$SOFTNET"
    rm -rf "$STATE/softnet.x" "$STATE/softnet.tar.gz"
    echo "$SOFTNET_DIR" > "$STATE/softnet"
    softnet_ok || die "$SOFTNET isn't root's, set-user-ID and the pinned one after its install"
}

# What the VM may not reach (the network, above): the rules, and the Mac's own addresses
net_block() {
    printf '%s' "$NET_BLOCK"
    ifconfig | awk '$1 == "inet" && $2 !~ /^127\./ { printf ",out %s/32", $2 }'
}

# tart run NAME, headless, on Softnet (Tart finds it on PATH), in place of the shell it's run in
# (run in the background, $! is tart's own PID). `tart stop` stops it (SIGINT, a hard stop)
tart_run() {
    PATH=$SOFTNET_DIR:$PATH exec "$TART" run --no-graphics \
        --net-softnet-allow="$NET_ALLOW" --net-softnet-block="$(net_block)" "$1"
}

# --- Fusion's network: a pf anchor and the Mac's own NAT in Softnet's place (the network, above) -
# The LaunchDaemon's program, as root runs it, its paths written in: with no argument (launchd's
# run, at load and every 60 s), the anchor's rules made for Fusion's host-only network and the Mac's
# default route as they are now and loaded if what pf has differs, pf enabled (by a hold of its
# own, its token kept), IP forwarding on (recorded, when it turned it on), Fusion's DHCP checked for
# the VMs' route and DNS, and the status written; "expect", what that status should say now (anyone
# may run it); "rules", the rules; "dhcp-ok", whether Fusion's DHCP has the route and DNS (anyone);
# "dhcp", run by sudo from the script, the route and DNS written into Fusion's DHCP, which is then
# restarted; "net-make UUID" and "net-remove", run by sudo from the script, build-mojo's network made
# in Fusion's networking file and taken out of it; "remove", forwarding off again if it turned it
# on, the anchor emptied and the hold given back. The script checks the installed copy against this text by its
# SHA-256, so no job, and no change to the script not installed again, changes it.
pf_program() {
    sed -e "s|@ANCHOR@|$PF_ANCHOR|g" -e "s|@NETWORKING@|$NETWORKING|g" -e "s|@STATUS@|$PF_STATUS|g" \
        -e "s|@TOKEN@|$PF_TOKEN|g" -e "s|@LABEL@|$PF_LABEL|g" -e "s|@VNET@|$VNET|g" \
        -e "s|@DHCPD@|$DHCPD_CONF|g" -e "s|@VMNET_CLI@|$VMNET_CLI|g" -e "s|@DNS@|$DNS|g" \
        -e "s|@SUBNET@|$NET_SUBNET|g" \
        -e "s|@FORWARDING@|$PF_FORWARDING|g" <<'PF_EOF'
#!/bin/sh
# Written by mac/runner.sh (github.com/MojoKata/build-mojo), run as root by its LaunchDaemon
# @LABEL@: the pf anchor @ANCHOR@, which keeps VMware Fusion's VMs off the Mac's
# local network and its own services and gives them the internet by the Mac's own NAT (the
# network, in mac/runner.sh's header). mac/runner.sh --remove takes it away.
set -u
ANCHOR='@ANCHOR@'
NETWORKING='@NETWORKING@'
VNET='@VNET@'
SUBNET='@SUBNET@'
DHCPD='@DHCPD@'
VMNET_CLI='@VMNET_CLI@'
DNS='@DNS@'
STATUS='@STATUS@'
TOKEN='@TOKEN@'
FORWARDING='@FORWARDING@'
# What isn't the internet, which a VM may not reach: IANA's IPv4 ranges that aren't globally
# reachable (as Softnet's default): "this network", 10/8, carrier-grade NAT (and Tailscale's), loopback,
# link-local, 172.16/12, IETF and documentation ranges, 192.168/16, benchmarking (proxies' made-up
# addresses), multicast, and the reserved ranges with broadcast
NOT_INTERNET='0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12 192.0.0.0/24 192.0.2.0/24 192.88.99.0/24 192.168.0.0/16 198.18.0.0/15 198.51.100.0/24 203.0.113.0/24 224.0.0.0/4 240.0.0.0/4'
NUM='function num(s,   a, i, v) {
    if (split(s, a, ".") != 4) return -1
    v = 0
    for (i = 1; i <= 4; i++) { if (a[i] !~ /^[0-9]+$/ || a[i] + 0 > 255) return -1; v = v * 256 + a[i] }
    return v
}'
log() { echo "$(date '+%F %T'): $*"; }

# build-mojo's host-only network VNET, from Fusion's networking file: NET (SUBNET/BITS), MAC (its
# first address, the Mac's side of it) and MASK; fails, WHY saying why. Its subnet SUBNET, as
# mac/runner.sh made it; not a NAT network: there VMware's vmnet-natd, not the Mac's kernel, carries
# the VMs' traffic, which pf then never sees.
host_net() {
    if [ -z "$VNET" ]; then WHY="build-mojo has no network of its own in Fusion yet: mac/runner.sh makes it"; return 1; fi
    if [ ! -r "$NETWORKING" ]; then WHY="no Fusion networking file, $NETWORKING: open VMware Fusion once"; return 1; fi
    if n=$(awk -v p="VNET_${VNET#vmnet}_" -v want="$SUBNET" "$NUM"'
        function dot(v) { return sprintf("%d.%d.%d.%d", int(v / 16777216), int(v / 65536) % 256, int(v / 256) % 256, v % 256) }
        NF >= 2 && $(NF - 1) == p "NAT" { nat = $NF }
        NF >= 2 && $(NF - 1) == p "DHCP" { dhcp = $NF }
        NF >= 2 && $(NF - 1) == p "HOSTONLY_SUBNET" { net = $NF }
        NF >= 2 && $(NF - 1) == p "HOSTONLY_NETMASK" { mask = $NF }
        END {
            if (nat == "yes") { print "nat"; exit 1 }
            if (net != want) { print "moved"; exit 1 }
            n = num(net); m = num(mask)
            if (n < 0 || m < 0) { print "none"; exit 1 }
            if (dhcp != "yes") { print "dhcp"; exit 1 }
            size = 4294967296 - m
            for (b = 0; 2 ^ b < size; b++) ;
            if (2 ^ b != size || b < 2 || b > 24 || n % size != 0) { print "none"; exit 1 }
            print dot(n) "/" (32 - b), dot(n + 1), mask
        }' "$NETWORKING"); then
        set -- $n
        NET=$1 MAC=$2 MASK=$3
        return 0
    fi
    case $n in
        nat) WHY="$VNET is a NAT network in Fusion's networking file, $NETWORKING: VMware's vmnet-natd carries its VMs' traffic, which pf can't filter (mac/runner.sh made it host-only)" ;;
        moved) WHY="$VNET's subnet in Fusion's networking file, $NETWORKING, isn't $SUBNET, as mac/runner.sh made it" ;;
        dhcp) WHY="$VNET has no DHCP in Fusion's networking file, $NETWORKING, which the VMs get their addresses from: Fusion's Settings > Network, its DHCP on" ;;
        *) WHY="no host-only network $VNET (VNET_${VNET#vmnet}_HOSTONLY_SUBNET and _NETMASK) in Fusion's networking file, $NETWORKING" ;;
    esac
    return 1
}

# The interfaces with the address GATEWAY: the bridge vmnet makes for the network, whose name
# differs from Mac to Mac, and which may be there only while a VM runs
net_ifs() {
    ifconfig | awk -v gw="$1" '/^[^ \t]/ { i = $1; sub(/:$/, "", i) } $1 == "inet" && $2 == gw { print i }'
}

# The interface of the Mac's default route (Wi-Fi, Ethernet, a VPN's), which the VMs' NAT goes out
# on, or none
ext_if() {
    e=$(route -n get default 2>/dev/null | awk '$1 == "interface:" { print $2; exit }')
    case $e in '' | *[!A-Za-z0-9]*) echo none ;; *) echo "$e" ;; esac
}

# The Mac's own addresses that aren't in NOT_INTERNET, which the rules block too
own() {
    ifconfig | awk -v r="$NOT_INTERNET" "$NUM"'
    BEGIN { k = split(r, rs, " "); for (j = 1; j <= k; j++) { split(rs[j], p, "/"); base[j] = num(p[1]); size[j] = 2 ^ (32 - p[2]) } }
    $1 == "inet" {
        v = num($2)
        if (v < 0 || (v in seen)) next
        seen[v] = 1
        for (j = 1; j <= k; j++) if (int(v / size[j]) == int(base[j] / size[j])) next
        print $2
    }'
}

# The network now: NET, MAC (the gateway), MASK, IFACE (none while there's no interface with the
# gateway), EXT (the default route's interface, or none), OWN; fails, WHY saying why, when it can't
# be told
now_net() {
    host_net || return 1
    i=$(net_ifs "$MAC" | tr '\n' ' ')
    case $i in
        '') IFACE=none ;;
        *' '?*) WHY="more than one interface has $MAC, the gateway of Fusion's $VNET: $i"; return 1 ;;
        *) IFACE=${i% } ;;
    esac
    EXT=$(ext_if)
    if [ "$EXT" != none ] && [ "$EXT" = "$IFACE" ]; then WHY="the Mac's default route is on $EXT, Fusion's $VNET itself"; return 1; fi
    OWN=$(own | tr '\n' ' ')
}

# The rules, for the network now_net found: translation first, as pf requires, then the filter.
# Every packet of a VM's enters the Mac's kernel on the bridge and is routed (no VMware NAT), so
# the filter sees each one, in on the bridge, before it's forwarded; pf's state lets back what the
# Mac starts (its SSH into a VM) and the replies to what the rules pass.
rules() {
    macs=$MAC
    for a in $OWN; do macs="$macs, $a"; done
    not=$(echo "$NOT_INTERNET" | sed 's/ /, /g')
    echo "# $ANCHOR, by mac/runner.sh: VMware Fusion's host-only network $VNET, $NET, the Mac's side $MAC, on $IFACE; its NAT on $EXT"
    if [ "$EXT" != none ]; then
        echo "# The VMs' internet: the Mac's own NAT, out of its default route's interface"
        echo "nat on $EXT inet from $NET to any -> ($EXT)"
    fi
    echo "# DNS, which Fusion's DHCP has the VMs ask of the Mac's side: answered by $DNS, through the NAT"
    echo "rdr on ! lo0 inet proto { udp, tcp } from $NET to $MAC port 53 -> $DNS port 53"
    echo "# What the Mac starts to the VMs (its SSH), and its replies, by its state; nothing else to them"
    echo "pass out quick on ! lo0 inet from $MAC to $NET keep state"
    echo "block return out quick on ! lo0 inet from ! $MAC to $NET"
    if [ "$IFACE" != none ]; then
        echo "# No IPv6 from the VMs (Softnet passes none either)"
        echo "block drop in quick on $IFACE inet6 all"
    fi
    echo "# DHCP to the Mac's side, broadcast as a VM asks before it has an address"
    echo "pass in quick on ! lo0 inet proto udp from { 0.0.0.0, $NET } port 68 to { $MAC, 255.255.255.255 } port 67 keep state"
    if [ "$IFACE" != none ]; then
        echo "# Nothing else from an address that isn't a VM's"
        echo "block drop in quick on $IFACE inet from ! $NET to any"
    fi
    if [ "$EXT" != none ]; then
        echo "# Nothing from the VMs' addresses from outside, so the NAT is theirs alone"
        echo "block drop in quick on $EXT inet from $NET to any"
    fi
    echo "# Nothing else to the Mac's own addresses (its side of the network too), nor to what isn't"
    echo "# the internet"
    echo "block return in quick on ! lo0 inet from $NET to { $macs }"
    echo "block return in quick on ! lo0 inet from $NET to { $not }"
    echo "# The rest, the internet, which the NAT carries"
    echo "pass in quick on ! lo0 inet from $NET to any keep state"
}

sha() { shasum -a 256 | cut -d' ' -f1; }
field() { sed -n "s/^$1 //p" "$STATUS" 2>/dev/null; }

# Fusion's DHCP for VNET, given what it doesn't give a host-only network's VMs: a route, and DNS
# (the Mac's side, which pf sends on to DNS), by a block of the program's own in its dhcpd.conf.
# That file may be changed outside its "DO NOT MODIFY SECTION", which Fusion writes again from its
# networking file, keeping the rest, as its own comments say. The block goes before that section,
# at the top level, where the subnet's own options leave it in effect: a host-only subnet's name the
# Mac's side for DNS, as the block does, and give no route. ISC's vmnet-dhcpd reads it only as it
# starts.
DHCP_BEGIN='# build-mojo: begin'
DHCP_END='# build-mojo: end'
DHCP_SECTION='Start of "DO NOT MODIFY SECTION"'
dhcp_block() {
    echo "$DHCP_BEGIN. Written by mac/runner.sh (github.com/MojoKata/build-mojo), whose LaunchDaemon"
    echo "# @LABEL@ NATs the VMs and answers their DNS at the Mac's side; its --remove"
    echo "# takes it out."
    echo "option routers $MAC;"
    echo "option domain-name-servers $MAC;"
    echo "$DHCP_END"
}
# dhcpd.conf without the block
dhcp_without() {
    awk -v b="$DHCP_BEGIN" -v e="$DHCP_END" 'index($0, b) == 1 { skip = 1 } !skip { print } skip && $0 == e { skip = 0 }' "$DHCPD"
}
# Whether Fusion's own section of dhcpd.conf is as the block needs it: for the subnet host_net
# found, with no route or DNS of its own but the Mac's side; else WHY says why
dhcp_fusion_ok() {
    if [ ! -r "$DHCPD" ]; then WHY="no $DHCPD, Fusion's DHCP for $VNET: open VMware Fusion once"; return 1; fi
    if s=$(awk -v s="$DHCP_SECTION" -v net="${NET%/*}" -v mask="$MASK" -v gw="$MAC" '
        index($0, s) { sec = 1; seen = 1; next }
        /End of "DO NOT MODIFY SECTION"/ { sec = 0; next }
        !sec { next }
        $1 == "subnet" { blk = "subnet"; if ($2 == net && $4 == mask) mine = 1; else other = other " " $2 "/" $4; next }
        $1 == "host" { blk = "host"; next }
        $1 == "}" { blk = ""; next }
        blk == "subnet" && $1 == "option" && ($2 == "routers" || $2 == "domain-name-servers") {
            v = $0; sub(/^[ \t]*option[ \t]+[a-z-]+[ \t]+/, "", v); sub(/[ \t]*;.*$/, "", v)
            if (v != gw) bad = bad " " $2 " " v
        }
        END {
            if (!seen) { print "it has no DO NOT MODIFY SECTION, as Fusion writes it"; exit 1 }
            if (!mine) { print "its subnet is" other ", not " net "/" mask; exit 1 }
            if (bad != "") { print "its subnet has option" bad ", not the Mac side " gw; exit 1 }
        }' "$DHCPD"); then
        return 0
    fi
    WHY="Fusion's DHCP for $VNET, $DHCPD: $s"
    return 1
}
# dhcpd.conf as it should be: as it is, with the block once, before Fusion's section
dhcp_text() {
    dhcp_without | awk -v s="$DHCP_SECTION" 'index($0, s) { stop = 1 } !stop { print }'
    dhcp_block
    dhcp_without | awk -v s="$DHCP_SECTION" 'index($0, s) { go = 1 } go { print }'
}
dhcp_in() { dhcp_text | cmp -s - "$DHCPD"; }
# Fusion's networking stopped and started again, as Fusion's own vmnet-cli does it, so its DHCP
# reads dhcpd.conf (run from the script's sudo, not by launchd: the Mac's own password says when)
vmnet_restart() {
    [ -x "$VMNET_CLI" ] || { echo "no $VMNET_CLI, Fusion's" >&2; return 1; }
    "$VMNET_CLI" --stop >/dev/null 2>&1
    if ! o=$("$VMNET_CLI" --start 2>&1); then echo "$VMNET_CLI --start failed: $o" >&2; return 1; fi
}
# build-mojo's network made in Fusion's networking file, its UUID UUID: VNET's lines, as Fusion
# writes a host-only network's (Fusion adds its DHCP's hash), then Fusion's vmnet-cli --configure,
# which writes its DHCP's file, and its networking restarted. Refused while the file has any line of
# VNET's number (another's network); if Fusion refuses it, the file and the folders as they were,
# Fusion's networking restarted on them, and Fusion's message said
net_make() {
    n=${VNET#vmnet}
    [ -n "$n" ] && [ -n "$SUBNET" ] || { echo "no network to make" >&2; return 1; }
    [ -r "$NETWORKING" ] || { echo "no Fusion networking file, $NETWORKING: open VMware Fusion once" >&2; return 1; }
    if grep -q "^answer VNET_${n}_" "$NETWORKING"; then echo "$VNET is in Fusion's networking file, $NETWORKING, already: not the script's to make" >&2; return 1; fi
    d=$(dirname "$NETWORKING")/$VNET
    had=
    if [ -e "$d" ]; then had=1; fi
    umask 022
    cp -p "$NETWORKING" "$NETWORKING.build-mojo" || return 1
    printf 'answer VNET_%s_%s\n' "$n" "DHCP yes" "$n" "HOSTONLY_NETMASK 255.255.255.0" "$n" "HOSTONLY_SUBNET $SUBNET" \
        "$n" "HOSTONLY_UUID $1" "$n" "VIRTUAL_ADAPTER yes" >> "$NETWORKING" || { cat "$NETWORKING.build-mojo" > "$NETWORKING"; rm -f "$NETWORKING.build-mojo"; return 1; }
    why=
    if ! o=$("$VMNET_CLI" --configure 2>&1); then why="$VMNET_CLI --configure refused it: $o"
    elif [ ! -f "$d/dhcpd.conf" ]; then why="$VMNET_CLI --configure wrote no $d/dhcpd.conf for it${o:+: $o}"
    elif ! o=$(vmnet_restart 2>&1); then why=$o
    fi
    if [ -n "$why" ]; then
        cat "$NETWORKING.build-mojo" > "$NETWORKING"
        if [ -z "$had" ]; then rm -rf "${d:?}"; fi
        "$VMNET_CLI" --configure >/dev/null 2>&1
        vmnet_restart >/dev/null 2>&1
        rm -f "$NETWORKING.build-mojo"
        echo "Fusion didn't take build-mojo's network $VNET, $SUBNET/24: $why" >&2
        return 1
    fi
    rm -f "$NETWORKING.build-mojo"
}
# build-mojo's network taken out of Fusion: VNET's lines, its folder, and Fusion's networking
# configured and restarted without it
net_remove() {
    n=${VNET#vmnet}
    [ -n "$n" ] || return 0
    if [ -f "$NETWORKING" ] && grep -q "^answer VNET_${n}_" "$NETWORKING"; then
        umask 022
        grep -v "^answer VNET_${n}_" "$NETWORKING" > "$NETWORKING.build-mojo" &&
            cat "$NETWORKING.build-mojo" > "$NETWORKING" && rm -f "$NETWORKING.build-mojo" || return 1
    fi
    rm -rf "$(dirname "$NETWORKING")/${VNET:?}"
    "$VMNET_CLI" --configure >/dev/null 2>&1 || true
    vmnet_restart
}

# The status, from KEY VALUE lines on stdin, written whole
status() {
    cat > "$STATUS.new" && mv "$STATUS.new" "$STATUS"
}
# A failure: IP forwarding off again if this turned it on (so nothing is routed while the rules
# may not hold), the status says it (and so the loop runs no job), and the log, when it's new
fail() {
    if [ -f "$FORWARDING" ] && [ "$(sysctl -n net.inet.ip.forwarding 2>/dev/null)" = 1 ]; then
        sysctl -w net.inet.ip.forwarding=0 >/dev/null 2>&1 && log "IP forwarding off, until this works again"
    fi
    if [ "$(field error)" != "$1" ]; then log "$1"; fi
    printf 'time %s\nerror %s\n' "$(date +%s)" "$1" | status
    exit 1
}

apply() {
    umask 022
    now_net || fail "$WHY"
    r=$(rules)
    sum=$(printf '%s\n' "$r" | sha)
    shown=$(pfctl -a "$ANCHOR" -s rules 2>/dev/null | sha)
    shownat=$(pfctl -a "$ANCHOR" -s nat 2>/dev/null | sha)
    if [ "$sum" != "$(field rules)" ] || [ "$shown" != "$(field shown)" ] || [ "$shownat" != "$(field shownat)" ]; then
        out=$(printf '%s\n' "$r" | pfctl -a "$ANCHOR" -f - 2>&1) || fail "pfctl didn't load the rules: $(echo "$out" | tr '\n' ' ')"
        shown=$(pfctl -a "$ANCHOR" -s rules 2>/dev/null | sha)
        shownat=$(pfctl -a "$ANCHOR" -s nat 2>/dev/null | sha)
        log "loaded, for $VNET $NET on $IFACE, its NAT on $EXT: $sum"
    fi
    # the anchor's translation takes effect only under the main ruleset's nat-anchor and rdr-anchor
    # "com.apple/*", which macOS's /etc/pf.conf has, as its anchor "com.apple/*"
    main=$(pfctl -s nat 2>/dev/null)
    for a in nat-anchor rdr-anchor; do
        printf '%s\n' "$main" | awk -v a="$a" '$1 == a && $2 == "\"com.apple/*\"" { found = 1 } END { exit !found }' ||
            fail "pf's main ruleset has no $a \"com.apple/*\", which macOS's /etc/pf.conf has, so the VMs' NAT can't take effect: was it loaded from another file? (sudo pfctl -s nat)"
    done
    # a hold of its own on pf, so it stays enabled when others give theirs back
    if [ ! -s "$TOKEN" ] || ! pfctl -s info 2>/dev/null | grep -q '^Status: Enabled'; then
        t=$(pfctl -E 2>&1 | sed -n 's/^Token : *//p')
        [ -n "$t" ] || fail "pfctl -E gave no token"
        echo "$t" > "$TOKEN"
        log "pf enabled, its token $t"
    fi
    pfctl -s info 2>/dev/null | grep -q '^Status: Enabled' || fail "pf isn't enabled, after pfctl -E"
    # the VMs' packets routed, now that the rules are in place: recorded when this turned it on, so
    # --remove turns it off again
    f=$(sysctl -n net.inet.ip.forwarding 2>/dev/null)
    if [ "$f" != 1 ]; then
        sysctl -w net.inet.ip.forwarding=1 >/dev/null 2>&1 || fail "sysctl didn't turn IP forwarding on"
        [ -f "$FORWARDING" ] || log "IP forwarding was ${f:-unknown}, now on" > "$FORWARDING"
        log "IP forwarding on"
    fi
    [ "$(sysctl -n net.inet.ip.forwarding 2>/dev/null)" = 1 ] || fail "IP forwarding isn't on, after sysctl -w net.inet.ip.forwarding=1"
    dhcp_fusion_ok || fail "$WHY"
    dhcp_in || fail "Fusion's DHCP for $VNET doesn't give the VMs their route and DNS ($DHCPD has no block of build-mojo's for $MAC; did Fusion write it again?): mac/runner.sh puts it back (sudo)"
    printf 'time %s\nvnet %s\ninterface %s\nsubnet %s\ngateway %s\nnat %s\nrules %s\nshown %s\nshownat %s\npf enabled\nforwarding on\ndhcp ok\n' \
        "$(date +%s)" "$VNET" "$IFACE" "$NET" "$MAC" "$EXT" "$sum" "$shown" "$shownat" | status
}

case ${1:-} in
    '') apply ;;
    expect)
        now_net || { echo "$WHY"; exit 1; }
        printf 'interface %s\nsubnet %s\ngateway %s\nnat %s\nrules %s\n' "$IFACE" "$NET" "$MAC" "$EXT" "$(rules | sha)" ;;
    rules) now_net || { echo "$WHY" >&2; exit 1; }; rules ;;
    dhcp-ok) host_net && dhcp_fusion_ok && dhcp_in ;;
    net-make) net_make "${2:?}" ;;
    net-remove) net_remove ;;
    dhcp)
        host_net || { echo "$WHY" >&2; exit 1; }
        dhcp_fusion_ok || { echo "$WHY" >&2; exit 1; }
        dhcp_in && exit 0
        umask 022
        { dhcp_text > "$DHCPD.build-mojo" && mv "$DHCPD.build-mojo" "$DHCPD"; } || { rm -f "$DHCPD.build-mojo"; exit 1; }
        echo "$DHCPD: the VMs' route and DNS, $MAC, written in; Fusion's networking restarted (vmnet-cli), for its DHCP to read it" >&2
        vmnet_restart ;;
    remove)
        if [ -f "$FORWARDING" ]; then sysctl -w net.inet.ip.forwarding=0 >/dev/null 2>&1; fi
        pfctl -a "$ANCHOR" -F all 2>/dev/null
        if [ -s "$TOKEN" ]; then pfctl -X "$(cat "$TOKEN")" 2>/dev/null; fi
        rm -f "$TOKEN" "$FORWARDING" "$STATUS" "$STATUS.new" ;;
    *) echo "$0: [expect | rules | dhcp-ok | dhcp | net-make UUID | net-remove | remove]" >&2; exit 2 ;;
esac
PF_EOF
}

# The LaunchDaemon's plist: root's, at load and every 60 s
pf_plist() {
    cat <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$PF_LABEL</string>
    <key>ProgramArguments</key><array><string>/bin/sh</string><string>$PF_PROGRAM</string></array>
    <key>RunAtLoad</key><true/>
    <key>StartInterval</key><integer>60</integer>
    <key>StandardOutPath</key><string>$PF_LOG</string>
    <key>StandardErrorPath</key><string>$PF_LOG</string>
</dict>
</plist>
EOF
}

sha256() { shasum -a 256 | cut -d' ' -f1; }
# root's, and not writable by anyone else: "0 755" or "0 644", as stat says it
root_mode() { [ -e "$1" ] && [ "$(stat -f '%u %Lp' "$1" 2>/dev/null)" = "0 $2" ]; }

# The LaunchDaemon as install_pf installs it: its plist and its program root's, in folders only
# root can change (else whoever could would have root's daemon run a program of theirs: not in
# /usr/local, which Homebrew gives you), and its program this script's pf_program
pf_installed() {
    for d in "$PF_ROOT/Library" "$PF_ROOT/Library/Application Support" "$PF_DIR" "$(dirname "$PF_PLIST")"; do
        root_mode "$d" 755 || return 1
    done
    root_mode "$PF_PROGRAM" 755 && root_mode "$PF_PLIST" 644 &&
        [ "$(sha256 < "$PF_PROGRAM")" = "$(pf_program | sha256)" ] && pf_plist | cmp -s - "$PF_PLIST"
}

# KEY's value in the text TEXT of KEY VALUE lines
kv() { printf '%s\n' "$2" | sed -n "s/^$1 //p"; }

# Whether pf keeps Fusion's VMs off the Mac's network now, and the Mac's NAT carries them to the
# internet: the LaunchDaemon installed, and its status under 3 minutes old, with no error, pf
# enabled, IP forwarding on, Fusion's DHCP giving the VMs their route and DNS, for the network as
# Fusion and the Mac have it now (the host-only network's subnet, the interface with its gateway, or
# none while there's none, and the default route's interface the NAT goes out on) and with the
# rules' SHA-256 this script makes for it; and the Mac with a default route, for the NAT. Else
# PF_PROBLEM says why, and PF_SOON is set when the LaunchDaemon is to catch up within a minute (the
# network changed: vmnet makes and deletes its bridge as VMs start and stop, and the default route
# moves between Wi-Fi and Ethernet). PF_IF, PF_NET, PF_GW and PF_EXT are the network's.
PF_PROBLEM='' PF_SOON='' PF_IF='' PF_NET='' PF_GW='' PF_EXT='' PF_AT=''
pf_isolated() {
    PF_PROBLEM='' PF_SOON='' PF_IF='' PF_NET='' PF_GW='' PF_EXT='' PF_AT=''
    if ! net_ok; then PF_PROBLEM=$WHY; return 1; fi
    if ! pf_installed; then
        PF_PROBLEM="its pf LaunchDaemon, $PF_LABEL, isn't installed as this script installs it ($PF_PLIST, $PF_PROGRAM, root's, in folders only root can change): mac/runner.sh installs it (sudo, once)"
        return 1
    fi
    if ! root_mode "$PF_STATUS" 644; then
        PF_PROBLEM="$PF_LABEL has written no status, root's, at $PF_STATUS (its log: $PF_LOG)"
        return 1
    fi
    st=$(cat "$PF_STATUS")
    e=$(kv error "$st")
    if [ -n "$e" ]; then PF_PROBLEM="$PF_LABEL says: $e"; return 1; fi
    t=$(kv time "$st")
    case $t in '' | *[!0-9]*) PF_PROBLEM="$PF_STATUS has no time"; return 1 ;; esac
    age=$(($(now) - t))
    if [ "$age" -ge 180 ] || [ "$age" -lt -60 ]; then
        # (launchd runs it late after the Mac sleeps)
        PF_PROBLEM="$PF_LABEL's status is $age seconds old, not under 180 (it writes it every 60): is it running? (sudo launchctl print system/$PF_LABEL; its log: $PF_LOG)"
        PF_SOON=1
        return 1
    fi
    if [ "$(kv pf "$st")" != enabled ]; then PF_PROBLEM="$PF_LABEL doesn't say pf is enabled"; return 1; fi
    if [ "$(kv forwarding "$st")" != on ]; then PF_PROBLEM="$PF_LABEL doesn't say IP forwarding is on, which the VMs' NAT needs (sysctl net.inet.ip.forwarding)"; return 1; fi
    if [ "$(kv dhcp "$st")" != ok ]; then PF_PROBLEM="$PF_LABEL doesn't say Fusion's DHCP gives the VMs their route and DNS ($DHCPD_CONF)"; return 1; fi
    if ! want=$(pf_program | sh -s expect); then PF_PROBLEM=$want; return 1; fi
    for k in subnet interface nat rules; do
        [ "$(kv "$k" "$st")" = "$(kv "$k" "$want")" ] && continue
        case $k in
            subnet) PF_PROBLEM="$PF_LABEL's rules are for $(kv subnet "$st"), and Fusion's $VNET is $(kv subnet "$want") now" ;;
            interface) PF_PROBLEM="$PF_LABEL's rules are on $(kv interface "$st"), and Fusion's $VNET is on $(kv interface "$want") now" ;;
            nat) PF_PROBLEM="$PF_LABEL's NAT is on $(kv nat "$st"), and the Mac's default route is on $(kv nat "$want") now" ;;
            rules) PF_PROBLEM="the rules $PF_LABEL loaded aren't the ones this script makes for the network now" ;;
        esac
        PF_PROBLEM="$PF_PROBLEM (it loads them again within a minute; sudo pfctl -a $PF_ANCHOR -s rules, and -s nat, show what pf has)"
        PF_SOON=1
        return 1
    done
    if [ "$(kv nat "$want")" = none ]; then
        PF_PROBLEM="the Mac has no default route, so no NAT carries the VMs to the internet (route -n get default)"
        return 1
    fi
    PF_IF=$(kv interface "$want") PF_NET=$(kv subnet "$want") PF_GW=$(kv gateway "$want") PF_EXT=$(kv nat "$want") PF_AT=$t
}

# isolated_within SECONDS: isolated, or on Fusion within SECONDS while its LaunchDaemon catches up
isolated_within() {
    deadline=$(($(now) + $1))
    until isolated; do
        { [ "$BACKEND" = fusion ] && [ -n "$PF_SOON" ] && [ "$(now)" -lt "$deadline" ]; } || return 1
        nap 5
    done
}

# pf_wait SECONDS: pf_isolated with the host-only network's interface there, as it is while a clone
# runs, within SECONDS, while the LaunchDaemon catches up with the bridge vmnet made for the clone
pf_wait() {
    deadline=$(($(now) + $1))
    while :; do
        if pf_isolated; then
            [ "$PF_IF" = none ] || return 0
            PF_PROBLEM="no interface has $PF_GW, the gateway of Fusion's $VNET, while a clone runs: is the clone on $VNET?"
        elif [ -z "$PF_SOON" ]; then
            return 1
        fi
        [ "$(now)" -lt "$deadline" ] || return 1
        nap 5
    done
}

# The LaunchDaemon's first status, within 30 seconds of its start
pf_first_status() {
    deadline=$(($(now) + 30))
    until [ -f "$PF_STATUS" ] && [ "$(sed -n 's/^time //p' "$PF_STATUS")" -ge $((deadline - 30)) ] 2>/dev/null; do
        [ "$(now)" -lt "$deadline" ] || { say "$PF_LABEL has written no status in 30 seconds (its log: $PF_LOG)"; return 0; }
        sleep 1
    done
}

# --- build-mojo's own network in Fusion (the network, above) -------------------------------------
# Its lines in Fusion's networking file now, but the hash of its DHCP's file, which Fusion writes
net_now() {
    grep "^answer VNET_${VNET#vmnet}_" "$NETWORKING" 2>/dev/null | grep -v '^answer VNET_[0-9]*_DHCP_CFG_HASH ' | sort
}
# Whether its lines are the ones setting it up wrote (its record), else WHY says how not: it's never
# taken over, or written again, once someone else changed it
net_ok() {
    if [ -z "$VNET" ]; then WHY="build-mojo has no network of its own in Fusion yet: mac/runner.sh makes it"; return 1; fi
    if [ ! -r "$NETWORKING" ]; then WHY="no Fusion networking file, $NETWORKING: open VMware Fusion once"; return 1; fi
    no_now=$(net_now)
    [ "$no_now" != "$(sort "$NET_RECORD")" ] || return 0
    if [ -z "$no_now" ]; then
        WHY="build-mojo's network $VNET is gone from Fusion's networking file, $NETWORKING (by Fusion's Settings > Network?)$(net_folder_left "${VNET#vmnet}"): mac/runner.sh --remove, then mac/runner.sh, makes another"
    else
        WHY="build-mojo's network $VNET isn't in Fusion's networking file as setting it up wrote it ($NET_RECORD): changed by hand, or by Fusion's Settings > Network, and the script won't take it over or write it again. $(net_cleanup "${VNET#vmnet}") Then mac/runner.sh --remove, and mac/runner.sh makes another"
    fi
    return 1
}
# What's left of vmnet N in Fusion's networking file that the script won't touch, as a cleanup by
# hand: its lines named, the command that deletes them and its folder, then Fusion's networking
# configured and restarted as the script does it (vmnet-cli --configure, --stop, --start)
net_cleanup() {
    nc_l=$(grep "^answer VNET_${1}_" "$NETWORKING" 2>/dev/null | awk 'NR > 1 { printf " | " } { printf "%s", $0 }')
    echo "Fusion's networking file, $NETWORKING, needs a cleanup: delete vmnet$1's lines there ($nc_l), and its folder, with   sudo sed -i '' '/^answer VNET_$1_/d' '$NETWORKING' && sudo rm -rf '$(dirname "$NETWORKING")/vmnet$1'   , then restart Fusion's networking with   sudo '$VMNET_CLI' --configure; sudo '$VMNET_CLI' --stop; sudo '$VMNET_CLI' --start  ."
}
# vmnet N's folder beside Fusion's networking file, if it's left with its lines gone: how to delete it
net_folder_left() {
    nf_d=$(dirname "$NETWORKING")/vmnet$1
    if [ -e "$nf_d" ]; then echo "; its folder is left, $nf_d, a cleanup by hand: sudo rm -rf '$nf_d'"; fi
}
# The numbers of lines in Fusion's networking file that look like a network of build-mojo's that no
# run recorded (one stopped between Fusion's taking it and its record): vmnet NET_FIRST or later,
# its subnet in 172.16.0.0/12, and not the recorded one. They're never touched, nor taken over: the
# next number free is build-mojo's
net_strays() {
    [ -r "$NETWORKING" ] || return 0
    awk -v mine="${VNET#vmnet}" -v first="$NET_FIRST" '$1 == "answer" && $2 ~ /^VNET_[0-9]+_HOSTONLY_SUBNET$/ {
        split($2, p, "_"); n = p[2] + 0; split($3, a, ".")
        if (n >= first && n "" != mine && a[1] == 172 && a[2] >= 16 && a[2] <= 31) print n }' "$NETWORKING"
}
# Each, said as a cleanup: a warning, as nothing of the script's is on it
net_stray_said() {
    echo "vmnet$1 in Fusion's networking file looks like a network of build-mojo's that no run recorded (one stopped before it did?), which the script leaves as it is and doesn't use. $(net_cleanup "$1")"
}
# The lowest /24 from NET_FROM to NET_TO that no network in Fusion's networking file, no address of
# the Mac's and no route of its (of a /12 or narrower: a VPN's catch-all isn't a network here) has
net_free() {
    {
        awk '$1 == "answer" && $2 ~ /^VNET_[0-9]+_HOSTONLY_(SUBNET|NETMASK)$/ {
                split($2, p, "_"); if ($2 ~ /SUBNET$/) s[p[2]] = $3; else m[p[2]] = $3 }
            END { for (k in s) print "net", s[k], (k in m ? m[k] : "255.255.255.0") }' "$NETWORKING"
        ifconfig | awk '$1 == "inet" { print "net", $2, "255.255.255.255" }'
        netstat -rn -f inet 2>/dev/null | awk '$1 ~ /^[0-9]/ { print "route", $1 }'
    } | awk -v from="$NET_FROM" -v to="$NET_TO" '
        function num(s,   a, i, n, v) {
            n = split(s, a, ".")
            if (n < 1 || n > 4) return -1
            v = 0
            for (i = 1; i <= 4; i++) {
                if (i > n) { v = v * 256; continue }
                if (a[i] !~ /^[0-9]+$/ || a[i] + 0 > 255) return -1
                v = v * 256 + a[i]
            }
            return v
        }
        function bits(m,   v, b) { v = num(m); for (b = 0; b < 32 && v >= 2 ^ (31 - b); b++) v -= 2 ^ (31 - b); return b }
        function dot(v) { return sprintf("%d.%d.%d.%d", int(v / 16777216), int(v / 65536) % 256, int(v / 256) % 256, v % 256) }
        function add(v, b) { if (v >= 0) { k++; base[k] = v; len[k] = b } }
        $1 == "net" { add(num($2), bits($3)) }
        $1 == "route" {
            r = $2; b = -1
            if (index(r, "/")) { b = substr(r, index(r, "/") + 1) + 0; r = substr(r, 1, index(r, "/") - 1) }
            if (b < 0) b = 8 * split(r, x, ".")
            if (b >= 12) add(num(r), b)
        }
        END {
            for (c = num(from); c <= num(to); c += 256) {
                free = 1
                for (i = 1; i <= k; i++) {
                    p = len[i] < 24 ? len[i] : 24
                    if (int(c / 2 ^ (32 - p)) == int(base[i] / 2 ^ (32 - p))) { free = 0; break }
                }
                if (free) { print dot(c); exit 0 }
            }
            exit 1
        }'
}
# build-mojo's network: made, once, if there's none (the first number from NET_FIRST with no line in
# Fusion's networking file, and net_free's /24), by the program's net-make, with sudo, and recorded;
# Fusion's refusal stops it, saying Fusion's message, with its networking file as it was. Then, made
# now or before, its lines as recorded, else it stops (net_ok)
fusion_net() {
    for fn_x in $(net_strays); do
        if [ -n "$PROBING" ]; then report WARN "$(net_stray_said "$fn_x")"; else say "warning: $(net_stray_said "$fn_x")"; fi
    done
    if [ -z "$VNET" ]; then
        [ -r "$NETWORKING" ] || die "no Fusion networking file, $NETWORKING: open VMware Fusion once"
        fn_n=$NET_FIRST
        while grep -q "^answer VNET_${fn_n}_" "$NETWORKING"; do
            fn_n=$((fn_n + 1))
            [ "$fn_n" -le 999 ] || die "no number free for build-mojo's network in Fusion's networking file, $NETWORKING, from vmnet$NET_FIRST to vmnet999"
        done
        fn_s=$(net_free) ||
            die "no /24 free for build-mojo's network from $NET_FROM to $NET_TO: each is a network's in Fusion's networking file ($NETWORKING), or an address or a route of the Mac's (ifconfig, netstat -rn)"
        fn_u=$(uuidgen) || die "uuidgen didn't make the network's UUID"
        VNET=vmnet$fn_n NET_SUBNET=$fn_s
        say "build-mojo's own host-only network in Fusion, $VNET, $NET_SUBNET/24, in Fusion's networking file ($NETWORKING), then Fusion's networking restarted: sudo asks for your password"
        if ! pf_program | sudo sh -s net-make "$fn_u"; then
            die "build-mojo's network isn't made (above): Fusion's networking file is as it was"
        fi
        mkdir -p "$STATE"
        net_now > "$NET_RECORD.new" && mv "$NET_RECORD.new" "$NET_RECORD"
        net_vars
    fi
    net_ok || die "$WHY"
}
# --remove's: build-mojo's network taken out of Fusion if its lines are as setting it up wrote them,
# else left, saying so; then its record deleted
fusion_net_off() {
    [ -n "$VNET" ] || return 0
    if net_ok; then
        say "build-mojo's network $VNET, from Fusion's networking file, then Fusion's networking restarted: sudo asks for your password"
        pf_program | sudo sh -s net-remove || die "build-mojo's network $VNET isn't taken out of Fusion's networking file (above)"
    elif [ -z "$(net_now)" ]; then
        say "build-mojo's network $VNET was gone from Fusion's networking file already"
    else
        say "build-mojo's network $VNET isn't in Fusion's networking file as setting it up wrote it, so the script leaves it as it is. $(net_cleanup "${VNET#vmnet}")"
    fi
    rm -f "$NET_RECORD"
}

# The VMs' route and DNS in Fusion's DHCP for the network (the program's "dhcp"), by sudo, from the
# root's copy of the program: Fusion's networking restarted for its DHCP to read them
pf_dhcp() {
    say "Fusion's DHCP for $VNET, the VMs' route and DNS ($DHCPD_CONF), then Fusion's networking restarted (vmnet-cli): sudo asks for your password"
    sudo sh "$PF_PROGRAM" dhcp || die "Fusion's DHCP for $VNET couldn't be given the VMs' route and DNS (above)"
}

# The LaunchDaemon installed (step 2, on Intel): its program and plist root's, Fusion's DHCP given
# the VMs' route and DNS, then loaded, which runs it at once. sudo asks for your password for it,
# once, and again when the script changes it or Fusion writes its DHCP's file again.
install_pf() {
    if pf_installed; then
        pf_program | sh -s dhcp-ok 2>/dev/null && return
        pf_dhcp
        # run again at once; loaded first, if a failed install never loaded it
        sudo launchctl kickstart -k "system/$PF_LABEL" 2>/dev/null || sudo launchctl bootstrap system "$PF_PLIST" ||
            die "launchctl didn't start $PF_LABEL (above)"
        pf_first_status
        return
    fi
    say "the pf anchor $PF_ANCHOR, which keeps Fusion's VMs off your network and NATs them to the internet, and its LaunchDaemon $PF_LABEL, root's (it runs pfctl and sysctl): sudo asks for your password"
    x=$STATE/pf.x
    rm -rf "${x:?}"
    mkdir -p "$x"
    pf_program > "$x/pf.sh"
    pf_plist > "$x/pf.plist"
    if [ -f "$PF_PLIST" ]; then sudo launchctl bootout "system/$PF_LABEL" 2>/dev/null || true; fi
    sudo install -d -o root -g wheel -m 755 "$PF_DIR"
    sudo install -o root -g wheel -m 755 "$x/pf.sh" "$PF_PROGRAM"
    sudo install -o root -g wheel -m 644 "$x/pf.plist" "$PF_PLIST"
    rm -rf "${x:?}"
    pf_installed || die "$PF_PLIST or $PF_PROGRAM isn't root's and this script's after its install"
    pf_dhcp
    sudo launchctl bootstrap system "$PF_PLIST" || die "launchctl didn't load $PF_PLIST (above)"
    # its first status, at once (RunAtLoad)
    pf_first_status
}

# --remove's: the LaunchDaemon unloaded; IP forwarding off if it turned it on, the anchor emptied and
# pf's hold given back (by this script's copy of the program); then its program, plist, status and
# log deleted (build-mojo's network, with its DHCP's file, goes next: fusion_net_off)
remove_pf() {
    [ -e "$PF_PLIST" ] || [ -e "$PF_DIR" ] || [ -e "$PF_STATUS" ] || return 0
    say "the pf anchor $PF_ANCHOR, the VMs' NAT and its LaunchDaemon $PF_LABEL: sudo asks for your password"
    sudo launchctl bootout "system/$PF_LABEL" 2>/dev/null || true
    pf_program | sudo sh -s remove
    sudo rm -f "$PF_PLIST" "$PF_STATUS" "$PF_LOG"
    sudo rm -rf "${PF_DIR:?}"
}

# The Mac's address on the interface IFACE, from ifconfig
if_addr() { ifconfig | awk -v want="$1" '/^[^ \t]/ { i = $1; sub(/:$/, "", i) } i == want && $1 == "inet" { print $2; exit }'; }
dotted() { case $1 in *[!0-9.]* | '' | *..* | .* | *.) return 1 ;; *.*.*.*) return 0 ;; *) return 1 ;; esac; }

# What a clone must not reach, and must, "WANT HOST PORT WHAT" a line, WANT refused or connected:
# not the Mac at its side of Fusion's network (PF_GW) nor at its own address on the local network,
# on SSH's port and on the first other port it listens on for any address (DNS's goes on to the DNS
# server), nor the local network's router, on DNS's and HTTP's; and the internet, by GitHub's API,
# which only the Mac's NAT, its forwarding, and the route and DNS from Fusion's DHCP carry it to
net_targets() {
    port=$(netstat -an -p tcp 2>/dev/null | awk '$NF == "LISTEN" && $4 ~ /^\*\.[0-9]+$/ { p = substr($4, 3); if (p != 22 && p != 53) print p }' | sort -n | head -n 1)
    lanif=$(route -n get default 2>/dev/null | awk '$1 == "interface:" { print $2 }')
    router=$(route -n get default 2>/dev/null | awk '$1 == "gateway:" { print $2 }')
    lan=
    if [ -n "$lanif" ]; then lan=$(if_addr "$lanif"); fi
    for p in 22 $port; do
        echo "refused $PF_GW $p the Mac, at its side of Fusion's network,"
        if dotted "$lan"; then echo "refused $lan $p the Mac, at its address on $lanif,"; fi
    done
    if dotted "$router"; then
        for p in 53 80; do echo "refused $router $p the local network's router,"; done
    fi
    echo "connected api.github.com 443 the internet, GitHub's API,"
}

# Whether a clone at IP can't reach what net_targets says it mustn't, and reaches what it must, from
# inside it (nc, 5 seconds each, a host name by the clone's DNS): an ok line for each as it should
# be, FAIL for each that isn't; when PROBING, whether the Mac itself reaches what the clone mustn't
net_checks() {
    targets=$(net_targets)
    out=$(printf '%s\n' "$targets" | awk 'BEGIN { print "# build-mojo-net-checks"
            print "check() { if nc -z -G 5 -w 5 \"$1\" \"$2\" < /dev/null > /dev/null 2>&1; then echo \"connected $1 $2\"; else echo \"refused $1 $2\"; fi; }" }
            { print "check " $2 " " $3 }' | vm_ssh 'sh -s' 2>/dev/null) || true
    bad=0
    while read -r want h p what; do
        [ -n "$h" ] || continue
        mac=
        if [ -n "${PROBING:-}" ] && [ "$want" = refused ]; then
            if nc -z -G 5 -w 5 "$h" "$p" < /dev/null > /dev/null 2>&1; then mac=" (the Mac itself reaches it)"; else mac=" (nothing answers the Mac there either: a weak check)"; fi
        fi
        case $want/$(printf '%s\n' "$out" | grep -xF -e "connected $h $p" -e "refused $h $p") in
            "refused/refused $h $p") echo "ok    the network: the clone can't reach $what $h port $p$mac" ;;
            "refused/connected $h $p") echo "FAIL  the network: the clone reaches $what $h port $p: pf doesn't keep it off (sudo pfctl -a $PF_ANCHOR -s rules; sudo pfctl -s rules)"; bad=1 ;;
            "connected/connected $h $p") echo "ok    the network: the clone reaches $what $h port $p, through the Mac's NAT" ;;
            "connected/refused $h $p") echo "FAIL  the network: the clone doesn't reach $what $h port $p: the Mac's NAT doesn't carry it (sudo pfctl -a $PF_ANCHOR -s nat; sysctl net.inet.ip.forwarding; in the clone, route -n get default and scutil --dns, from Fusion's DHCP, $DHCPD_CONF)"; bad=1 ;;
            *) echo "FAIL  the network: the check of $what $h port $p didn't run in the clone"; bad=1 ;;
        esac
    done <<EOF
$targets
EOF
    [ "$bad" = 0 ]
}

# Whether the clones are kept off the Mac's local network (the network, above): on Tart, by
# Softnet as step 2 installs it; on Fusion, by the pf anchor as its LaunchDaemon keeps it
isolated() {
    case $BACKEND in
        tart) softnet_ok ;;
        fusion) pf_isolated ;;
        *) return 1 ;;
    esac
}
not_isolated() {
    if [ "$BACKEND" = fusion ]; then
        [ -n "${PF_PROBLEM:-}" ] || pf_isolated || true
        echo "Fusion's clones are NOT isolated from the Mac's local network: ${PF_PROBLEM:-?}; so the loop runs no job on Fusion"
    else
        echo "$SOFTNET isn't the pinned Softnet, root's and set-user-ID: mac/runner.sh installs it"
    fi
}

# --- the VMs, by the tool: Tart's by name, Fusion's by their .vmx, named for the VM ------------
vmx() { echo "$FUSION_VMS/$1.vmwarevm/$1.vmx"; }
fusion() { "$VMRUN" -T fusion "$@"; }
# vmx_set FILE KEY VALUE: KEY = "VALUE" in the .vmx FILE, in place of what it had (not while it
# runs); vmx_unset FILE KEY: no KEY; vmx_get FILE KEY: its value. Keys in any case, as Fusion
# reads them
vmx_unset() {
    awk -v k="$2 =" 'tolower(substr($0, 1, length(k))) != tolower(k)' "$1" > "$1.new" && mv "$1.new" "$1"
}
vmx_set() {
    vmx_unset "$1" "$2" && printf '%s = "%s"\n' "$2" "$3" >> "$1"
}
vmx_get() {
    awk -v k="$2 =" 'tolower(substr($0, 1, length(k))) == tolower(k) { v = substr($0, length(k) + 1); sub(/^[ \t]*"/, "", v); sub(/"[ \t]*$/, "", v) } END { print v }' "$1" 2>/dev/null
}
# The VM's network adapter on build-mojo's network VNET (the network, above), as Fusion's own
# settings write a network that isn't one of its three: "custom", and the vmnet
vmx_net() {
    vmx_set "$1" ethernet0.connectionType custom && vmx_set "$1" ethernet0.vnet "$VNET"
}
vmx_on_net() {
    [ -n "$VNET" ] && [ "$(vmx_get "$1" ethernet0.connectionType)" = custom ] && [ "$(vmx_get "$1" ethernet0.vnet)" = "$VNET" ]
}
# The VM's size (above) in its .vmx, which Fusion reads as it starts it
vmx_size() {
    vmx_set "$1" numvcpus "$CPUS" && vmx_set "$1" cpuid.coresPerSocket "$CPUS" &&
        vmx_set "$1" memsize "$MEMORY" && vmx_set "$1" svga.autodetect FALSE &&
        vmx_set "$1" svga.maxWidth "${DISPLAY_SIZE%x*}" && vmx_set "$1" svga.maxHeight "${DISPLAY_SIZE#*x}" &&
        vmx_set "$1" svga.vramSize "$VRAM" && vmx_set "$1" mainMem.useNamedFile FALSE
}

vm_exists() {
    if [ "$BACKEND" = fusion ]; then [ -f "$(vmx "$1")" ]; else [ -x "$TART" ] && "$TART" get "$1" >/dev/null 2>&1; fi
}
vm_running() {
    if [ "$BACKEND" = fusion ]; then
        vm_exists "$1" && [ -x "$VMRUN" ] && fusion list 2>/dev/null | grep -qxF "$(vmx "$1")"
    else
        vm_exists "$1" && [ "$("$TART" get "$1" --format json | jq -r .Running)" = true ]
    fi
}
# vm_alive NAME [PID]: whether the VM still runs: Tart's by its tart's PID (none: not known, so yes)
vm_alive() {
    if [ "$BACKEND" = fusion ]; then vm_running "$1"; else [ -z "${2:-}" ] || kill -0 "$2" 2>/dev/null; fi
}
# The IP of the newest lease Fusion's DHCP gave the MAC address of the .vmx VMX, if any
fusion_lease_ip() {
    mac=$(sed -n 's/^ethernet0\.generatedAddress = "\(.*\)"$/\1/p' "$1" 2>/dev/null | tr 'A-F' 'a-f')
    [ -n "$mac" ] && [ -r "$LEASES" ] || return 1
    awk -v mac="$mac" '$1 == "lease" { ip = $2 } $1 == "hardware" && tolower($3) == mac ";" { last = ip }
        END { if (last == "") exit 1; print last }' "$LEASES"
}
# The VM's IP, or a failure while it has none: Tart's; Fusion's from VMware Tools in the VM, else
# from Fusion's DHCP lease for its MAC (Tools isn't needed: Fusion's menu no longer installs it)
vm_ip() {
    if [ "$BACKEND" = fusion ]; then
        out=$(fusion getGuestIPAddress "$(vmx "$1")" 2>/dev/null) || out=
        case $out in '' | *[!0-9.]*) out=$(fusion_lease_ip "$(vmx "$1")") || return 1 ;; esac
        case $out in '' | *[!0-9.]*) return 1 ;; esac
        echo "$out"
    else
        "$TART" ip "$1" 2>/dev/null
    fi
}
# vm_clone GOLDEN NAME: a clone of the golden VM, its size the variables'; Fusion's linked to its
# snapshot (step 6)
vm_clone() {
    if [ "$BACKEND" = fusion ]; then
        mkdir -p "$(dirname "$(vmx "$2")")"
        fusion clone "$(vmx "$1")" "$(vmx "$2")" linked -snapshot="$SNAPSHOT" -cloneName="$2" &&
            vmx_size "$(vmx "$2")" && vmx_net "$(vmx "$2")"
    else
        # set, even empty, it keeps tart from pruning other images and VMs for room
        TART_NO_AUTO_PRUNE='' "$TART" clone "$1" "$2"
    fi
}
# vm_start NAME LOG: a clone started headless, its output to LOG; Tart's in the background, on
# Softnet, its PID in TART_PID
vm_start() {
    if [ "$BACKEND" = fusion ]; then
        TART_PID=
        fusion start "$(vmx "$1")" nogui >> "$2" 2>&1
    else
        tart_run "$1" >> "$2" 2>&1 &
        TART_PID=$!
    fi
}
# A VM stopped from outside, at once (as a clone is); Tart's tart_run then exits
vm_stop() {
    if [ "$BACKEND" = fusion ]; then fusion stop "$(vmx "$1")" hard; else "$TART" stop --timeout 30 "$1"; fi
}
vm_delete() {
    if [ "$BACKEND" = fusion ]; then
        d=$(dirname "$(vmx "$1")")
        fusion deleteVM "$(vmx "$1")" || return 1
        # what deleteVM leaves of the VM's folder (its logs): the script's own, by the VM's name
        rm -rf "${d:?}"
    else
        "$TART" delete "$1"
    fi
}

# ip_wait NAME SECONDS [PID]: the VM's IP, within SECONDS while it runs (Tart's: while tart's PID runs)
ip_wait() {
    deadline=$(($(now) + $2))
    until ip=$(vm_ip "$1"); do
        [ "$(now)" -lt "$deadline" ] || return 1
        vm_alive "$1" "${3:-}" || return 1
        nap 5
    done
    echo "$ip"
}

# A sleep that a signal ends, so the loop's trap runs at once
NAP=
nap() {
    sleep "$1" &
    NAP=$!
    wait "$NAP" || true
    NAP=
}

# The golden VM this script made, recorded in its state folder as it clones it: it configures,
# resizes, stops and deletes no other, as a VM of the same name may be someone else's. READY records
# that its setup finished and it shut down cleanly, so the loop clones it.
OWNED=$STATE/vm
READY=$STATE/ready
# On Fusion, BY_HAND records that what you do once in the golden VM's window (step 3) is done, as
# its SSH took the image's password.
BY_HAND=$STATE/by-hand
# The organization it serves (the organization, above), recorded as setup or --probe claims the VM;
# and this Mac's ID, which its runners' names start with, so no two Macs' clash in the organization
# and --remove deletes its own alone
ORG_RECORD=$STATE/org
MAC_ID_FILE=$STATE/mac-id
ours() { [ -f "$OWNED" ] && [ "$(cat "$OWNED")" = "$VM" ]; }
by_hand_done() { [ "$(cat "$BY_HAND" 2>/dev/null)" = "$VM" ]; }
golden_ok() { ours && [ "$(cat "$READY" 2>/dev/null)" = "$VM" ] && { [ "$BACKEND" = tart ] || { snapshot_ok && vmx_on_net "$(vmx "$VM")"; }; }; }
# Fusion's golden VM's snapshot, which its clones link to (step 6)
snapshot_ok() { [ -x "$VMRUN" ] && fusion listSnapshots "$(vmx "$VM")" 2>/dev/null | grep -qxF "$SNAPSHOT"; }
# The golden VM stopped from outside: Tart's by tart, Fusion's asked to shut down by VMware Tools first
golden_stop() {
    if [ "$BACKEND" = fusion ]; then
        fusion stop "$(vmx "$VM")" soft || fusion stop "$(vmx "$VM")" hard
    else
        "$TART" stop --timeout 60 "$VM"
    fi
}
same_vm() {
    if [ -f "$OWNED" ] && ! ours; then
        die "this script's VM is $(cat "$OWNED"), not $VM: run it with BUILD_MOJO_VM=$(cat "$OWNED")"
    fi
}
same_org() {
    if [ -f "$ORG_RECORD" ] && [ "$(cat "$ORG_RECORD")" != "$ORG" ]; then
        die "this Mac's runners serve the organization $(cat "$ORG_RECORD"), not $ORG: run it with BUILD_MOJO_ORG=$(cat "$ORG_RECORD") (its --remove first, to serve $ORG)"
    fi
}
# This Mac's ID: its name in the projects files and a random part, made once
mac_id() {
    if [ ! -s "$MAC_ID_FILE" ]; then
        mkdir -p "$STATE"
        echo "$MAC_NAME-$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n')" > "$MAC_ID_FILE"
    fi
    cat "$MAC_ID_FILE"
}
claim() {
    same_vm
    same_org
    if vm_exists "$VM" && ! ours; then
        die "a VM $VM is there that this script didn't make, which it won't configure: set BUILD_MOJO_VM to another name"
    fi
    mkdir -p "$STATE"
    echo "$ORG" > "$ORG_RECORD"
    mac_id > /dev/null
}

# --- the projects (above) ------------------------------------------------------------------------
# The checkout's projects files, each as build-mojo's CI checks them (route.sh check --strict), and
# at least one
projects_ok() {
    [ -n "$PROJECTS" ] || die "run it from a clone of build-mojo, whose projects/ and .github/actions/mac-runner/route.sh it reads, not from its copy in $STATE"
    set -- "$PROJECTS"/*.json
    [ -f "$1" ] || die "no projects file in $PROJECTS: each project the Macs serve has its own (README.md, \"The projects\")"
    if ! out=$(sh "$ROUTE" check --strict "$@" 2>&1); then
        die "the projects files aren't as build-mojo's CI checks them: $(printf '%s\n' "$out" | sed -n 's/^FAIL *//p' | tr '\n' ' ')"
    fi
}
# mac_labels DIR: the labels for this Mac of the projects in DIR that list it (`macs`), their union,
# a line each; nothing when none lists it
mac_labels() {
    for f in "$1"/*.json; do
        [ -f "$f" ] || continue
        jq -r --arg m "$MAC_NAME" 'select(.macs | index($m)) | .labels[$m][]' "$f"
    done | awk '!seen[tolower($0)]++'
}
# mac_repos DIR: the repositories of the projects in DIR that list this Mac, space separated
mac_repos() {
    for f in "$1"/*.json; do
        [ -f "$f" ] || continue
        jq -r --arg m "$MAC_NAME" 'select(.macs | index($m)) | .repo' "$f"
    done | tr '\n' ' ' | sed 's/ $//'
}
# A clone's runner's labels: config.sh's own for a Mac, then the projects' (from what the golden VM
# was set up with), each once
runner_labels() {
    # shellcheck disable=SC2086 # its words
    { printf '%s\n' $BASE_LABELS; mac_labels "$SET_UP"; } | awk '!seen[tolower($0)]++' | tr '\n' ' ' | sed 's/ $//'
}
# The projects files that differ between the checkout's and what the golden VM was set up with, by
# name, space separated
projects_changed() {
    for f in "$PROJECTS"/*.json "$SET_UP"/*.json; do
        [ -f "$f" ] || continue
        n=${f##*/}
        cmp -s "$PROJECTS/$n" "$SET_UP/$n" || echo "$n"
    done | sort -u | tr '\n' ' ' | sed 's/ $//'
}
# The checkout's projects files recorded as the golden VM's, once it's set up with them
projects_record() {
    rm -rf "${SET_UP:?}.new"
    mkdir -p "$SET_UP.new"
    cp "$PROJECTS"/*.json "$SET_UP.new/"
    rm -rf "${SET_UP:?}"
    mv "$SET_UP.new" "$SET_UP"
}

# --- what the projects' jobs need (the job needs, above) -----------------------------------------
# Each project's own NEEDS_FILE, in its repository at its branch (its projects file's repo and
# branch); NEEDS_RECORD, what the golden VM was given, a line for each project that lists this Mac:
# "NAME none" (it has no needs file), else "NAME PATH SHA-256" for its needs file and for its
# toolchain file, by their contents. NEEDS_DIR is where needs_get read them, once it has.
NEEDS_FILE=.build-mojo/project.json
NEEDS_RECORD=$STATE/needs
NEEDS_DIR=
# The needs file's fields, a line each ("toolchain PATH", "cargo CRATE VERSION"), each string checked
# to be of its shape (so no line holds two); "bad WHY" for a field that isn't, "extra KEY" for a key
# this script doesn't read. No key is required: {} needs nothing.
# shellcheck disable=SC2016 # jq's variables
JQ_NEEDS='
def safe: type == "string" and length > 0 and length <= 200
    and (explode | all(.[]; (. >= 48 and . <= 57) or (. >= 65 and . <= 90) or (. >= 97 and . <= 122)
        or . == 45 or . == 46 or . == 47 or . == 95));
def crate: type == "string"
    and test("^[A-Za-z][A-Za-z0-9_-]{0,63}@[0-9]+[.][0-9]+[.][0-9]+(-[0-9A-Za-z.-]+)?([+][0-9A-Za-z.-]+)?$");
if type != "object" then "bad not a JSON object" else
    (keys[] | select(. != "rust" and . != "cargo-install") | "extra \(if safe then . else "?" end)"),
    (if has("rust") | not then empty
     elif (.rust | type) != "object" then "bad rust: not an object"
     else (.rust | keys[] | select(. != "toolchain-file") | "extra rust.\(if safe then . else "?" end)"),
         (if (.rust["toolchain-file"] | safe) then "toolchain \(.rust["toolchain-file"])"
          else "bad rust.toolchain-file: not a path of letters, digits and ._/-" end)
     end),
    (if has("cargo-install") | not then empty
     elif (.["cargo-install"] | type) != "array" then "bad cargo-install: not a list"
     else .["cargo-install"][] | if crate then "cargo \(sub("@"; " "))"
         else "bad cargo-install: \(tojson | .[0:80]) is not CRATE@VERSION, as cargo-llvm-cov@0.9.4" end
     end)
end'

# needs_read FILE: its needs, NEED_TOOLCHAIN (the toolchain file's path in the project's repository,
# or nothing) and NEED_CARGO ("CRATE VERSION" lines), or a failure, WHY saying why
needs_read() {
    NEED_TOOLCHAIN='' NEED_CARGO=''
    if ! lines=$(jq -r "$JQ_NEEDS" "$1" 2>/dev/null); then WHY="not JSON"; return 1; fi
    bad=
    while IFS=' ' read -r tag v; do
        case $tag in
            toolchain) NEED_TOOLCHAIN=$v ;;
            cargo)
                case " $(printf '%s' "$NEED_CARGO" | cut -d' ' -f1 | tr '\n' ' ') " in
                    *" ${v%% *} "*) bad="${bad:+$bad; }cargo-install: ${v%% *} more than once" ;;
                    *) NEED_CARGO="$NEED_CARGO$v
" ;;
                esac ;;
            extra) bad="${bad:+$bad; }$v: a key this script doesn't read (only rust, its toolchain-file, and cargo-install)" ;;
            bad) bad="${bad:+$bad; }$v" ;;
            '') ;;
            *) bad="${bad:+$bad; }a key jq couldn't read" ;;
        esac
    done <<EOF
$lines
EOF
    # a file of the repository's, named as rustup reads it, so its copy in the VM is read the same
    case $NEED_TOOLCHAIN in
        '') ;;
        /* | -* | ./* | *..* | *//* | */./*) bad="${bad:+$bad; }rust.toolchain-file: a path in the project's repository to its rust-toolchain.toml (or rust-toolchain), not '$NEED_TOOLCHAIN'" ;;
        rust-toolchain.toml | rust-toolchain | */rust-toolchain.toml | */rust-toolchain) ;;
        *) bad="${bad:+$bad; }rust.toolchain-file: a path in the project's repository to its rust-toolchain.toml (or rust-toolchain), not '$NEED_TOOLCHAIN'" ;;
    esac
    if [ -n "$NEED_CARGO" ] && [ -z "$NEED_TOOLCHAIN" ]; then
        bad="${bad:+$bad; }cargo-install needs rust.toolchain-file, the toolchain its crates are built with"
    fi
    if [ -n "$bad" ]; then WHY=$bad; return 1; fi
}

# needs_one REPO PATH BRANCH FILE: REPO's PATH at BRANCH, through GitHub's API, to FILE; else a
# failure, GOT none for a 404 (no such file there), else gh's error
needs_one() {
    if gh api -H 'Accept: application/vnd.github.raw+json' "repos/$1/contents/$2?ref=$3" > "$4" 2> "$4.err"; then
        rm -f "$4.err"
        return 0
    fi
    if grep -q 'HTTP 404' "$4.err"; then GOT=none; else GOT=$(head -n 1 "$4.err"); fi
    rm -f "$4" "$4.err"
    return 1
}

# needs_get DIR: the needs of the checkout's projects that list this Mac, each read from its
# repository at its branch, into DIR as the golden VM gets them (NAME.json, its needs file; NAME/,
# its toolchain file and cargo-install, its crates as "CRATE VERSION" lines), and DIR/record, as
# NEEDS_RECORD would have them; else a failure, NEEDS_PROBLEM saying why: GitHub not answering, or
# a needs file this script can't use
needs_get() {
    NEEDS_PROBLEM=
    rm -rf "${1:?}"
    mkdir -p "$1"
    : > "$1/record"
    for f in "$PROJECTS"/*.json; do
        [ -f "$f" ] || continue
        rb=$(jq -r --arg m "$MAC_NAME" 'select(.macs | index($m)) | "\(.repo) \(.branch)"' "$f")
        [ -n "$rb" ] || continue
        n=${f##*/}
        n=${n%.json}
        repo=${rb% *} branch=${rb#* }
        at="$repo's $NEEDS_FILE, at its $branch (the project $n's job needs)"
        if ! needs_one "$repo" "$NEEDS_FILE" "$branch" "$1/$n.json"; then
            if [ "$GOT" = none ]; then echo "$n none" >> "$1/record"; continue; fi
            NEEDS_PROBLEM="GitHub didn't give $at: $GOT"
            return 1
        fi
        if ! needs_read "$1/$n.json"; then
            NEEDS_PROBLEM="$at isn't one this script can use: $WHY (README.md, \"Job needs\")"
            return 1
        fi
        echo "$n $NEEDS_FILE $(shasum -a 256 < "$1/$n.json" | cut -d' ' -f1)" >> "$1/record"
        [ -n "$NEED_TOOLCHAIN" ] || continue
        mkdir -p "$1/$n"
        tc=$1/$n/${NEED_TOOLCHAIN##*/}
        if ! needs_one "$repo" "$NEED_TOOLCHAIN" "$branch" "$tc"; then
            if [ "$GOT" = none ]; then
                NEEDS_PROBLEM="$at names the toolchain file $NEED_TOOLCHAIN (rust.toolchain-file), which isn't in $repo at its $branch"
            else
                NEEDS_PROBLEM="GitHub didn't give $repo's $NEED_TOOLCHAIN, at its $branch (the project $n's toolchain file): $GOT"
            fi
            return 1
        fi
        echo "$n $NEED_TOOLCHAIN $(shasum -a 256 < "$tc" | cut -d' ' -f1)" >> "$1/record"
        if [ -n "$NEED_CARGO" ]; then printf '%s' "$NEED_CARGO" > "$1/$n/cargo-install"; fi
    done
}
# needs_baked DIR: whether the needs needs_get read into DIR are what the golden VM was given
needs_baked() { [ -f "$NEEDS_RECORD" ] && cmp -s "$1/record" "$NEEDS_RECORD"; }
# needs_differ DIR: the projects whose needs in DIR differ from what the golden VM was given, space separated
needs_differ() {
    # shellcheck disable=SC2013 # the projects' names, a word each
    for n in $(cut -d' ' -f1 "$1/record" "$NEEDS_RECORD" 2>/dev/null | sort -u); do
        [ "$(grep "^$n " "$1/record")" = "$(grep "^$n " "$NEEDS_RECORD" 2>/dev/null)" ] || echo "$n"
    done | tr '\n' ' ' | sed 's/ $//'
}
# needs_said DIR: the needs in DIR, for what the script says: "hudkata: rust-toolchain.toml,
# cargo-llvm-cov 0.9.4", each project's, or none
needs_said() {
    ns=
    # shellcheck disable=SC2013 # the projects' names, a word each
    for n in $(cut -d' ' -f1 "$1/record" | sort -u); do
        w=$(awk -v n="$n" -v f="$NEEDS_FILE" '$1 == n && $2 != "none" && $2 != f { print $2 }' "$1/record")
        if [ -f "$1/$n/cargo-install" ]; then w="$w$(printf ', %s' "$(tr '\n' ',' < "$1/$n/cargo-install" | sed 's/,$//; s/,/, /g')")"; fi
        ns="${ns:+$ns; }$n: ${w:-nothing}"
    done
    echo "${ns:-none}"
}
# What --status and --probe say when the needs in DIR aren't what the golden VM has
needs_stale() {
    if [ -f "$NEEDS_RECORD" ]; then
        echo "what the projects' jobs need ($NEEDS_FILE in each one's repository) differs from what the golden VM has ($(needs_differ "$1")): mac/runner.sh gives it them; meanwhile those jobs install what they need themselves, which is slower"
    else
        echo "the golden VM has no record of what the projects' jobs need ($NEEDS_FILE in each one's repository; set up before the script read them): mac/runner.sh gives it them; meanwhile those jobs install what they need themselves, which is slower"
    fi
}
# The needs needs_get read recorded as the golden VM's, once it has them
needs_record() {
    if [ -n "$NEEDS_DIR" ]; then cp "$NEEDS_DIR/record" "$NEEDS_RECORD"; fi
}

# --- the organization's runner group and runners (the organization, above) ----------------------
# Where the runners are, for GitHub's API: the organization's
RUNNERS_AT=orgs/$ORG/actions
# The group the runners are in, as setting it up last found it (GROUP_RECORD): build-mojo, the
# script's own for the projects' repositories alone, or default, the organization's Default group,
# where they go only when GitHub won't have the script's own; build-mojo before it's set up
GROUP_RECORD=$STATE/group
group_kind() { if [ "$(cat "$GROUP_RECORD" 2>/dev/null)" = default ]; then echo default; else echo build-mojo; fi; }
# What the Default group means, said by setting it up, --status, the header and mac/README.md
DEFAULT_ONLY="with the Default group, every repository in $ORG can target the runners' labels, so the guard in the VM is the only barrier: a job from a repository that isn't a project's, or from an untrusted login, is refused by its job-started hook before any of its steps run, which costs that job's clone and nothing more (once GitHub allows a group of the script's own, setting it up makes $GROUP_NAME, for the projects' repositories alone, in its place)"
# The group, for what the script says: "its runner group build-mojo", or the Default one's
group_said() {
    if [ "$(group_kind)" = default ]; then
        echo "its Default runner group (GitHub allowed no group of the script's own: every repository in $ORG can target the runners' labels, and the guard in the VM is the only barrier)"
    else
        echo "its runner group $GROUP_NAME"
    fi
}
# group_get [KIND]: the group of KIND (build-mojo, by its name; default, by GitHub's default: true,
# whatever its name), "ID VISIBILITY ALLOWS-PUBLIC NAME", or nothing when there's none; fails when
# GitHub doesn't answer
group_get() {
    if [ "${1:-$(group_kind)}" = default ]; then sel='.default == true'; else sel=".name == \"$GROUP_NAME\""; fi
    gg=$(gh api --paginate "orgs/$ORG/actions/runner-groups" \
        --jq ".runner_groups[] | select($sel) | \"\\(.id) \\(.visibility) \\(.allows_public_repositories) \\(.name)\"") || return 1
    printf '%s\n' "$gg" | sed -n 1p
}
# The ID of the group the runners go in (group_kind); fails when there's none or GitHub doesn't answer
group_id() {
    g=$(group_get) || return 1
    [ -n "$g" ] || return 1
    echo "${g%% *}"
}

# The projects' repositories' IDs, sorted, space separated (WANT), and their -F arguments for
# GitHub's API (WANT_ARGS: set -- $WANT_ARGS is unsafe, so group_repos rebuilds them)
projects_repo_ids() {
    want=
    for repo in $(jq -r .repo "$PROJECTS"/*.json | sort -u); do
        id=$(gh api "repos/$repo" --jq .id 2>/dev/null) ||
            die "gh can't read the repository $repo (a projects file's repo): a private one needs the token's access to it (its Repository access, Metadata: read)"
        want="$want $id"
    done
    # shellcheck disable=SC2086 # its words
    WANT=$(printf '%s\n' $want | sort -n | tr '\n' ' ')
}
# group_repos ID NAME: the group's repositories, as the projects files have them
group_repos() {
    gr_id=$1 gr_name=$2
    have=$(gh api --paginate "orgs/$ORG/actions/runner-groups/$gr_id/repositories" --jq '.repositories[].id') ||
        die "gh can't list the runner group $gr_name's repositories (above)"
    # shellcheck disable=SC2086 # its words
    have=$(printf '%s\n' $have | sort -n | tr '\n' ' ')
    [ "$have" != "$WANT" ] || return 0
    set --
    for id in $WANT; do set -- "$@" -F "selected_repository_ids[]=$id"; done
    gh api -X PUT "orgs/$ORG/actions/runner-groups/$gr_id/repositories" "$@" > /dev/null ||
        die "GitHub didn't set the runner group $gr_name's repositories (gh, above)"
    say "the runner group $gr_name's repositories, as the projects files have them: $(jq -r .repo "$PROJECTS"/*.json | sort -u | tr '\n' ' ' | sed 's/ $//')"
}

# The runner group made, or found, and kept as the projects files say: build-mojo, for selected
# repositories alone, every projects file's (whichever Macs it lists: each Mac's runners take only
# the jobs for its labels, and its guard only its projects'), public ones allowed, as a public
# project's are (HudKata's), which is safe here as no job but a trusted login's gets past the routing
# and the guard. When GitHub refuses that group for the organization's plan (a plan or policy that
# allows no group but the Default one), and only then, the Default group in its place
# (default_group). GROUP_ID,
# its ID; GROUP_RECORD, which.
group_sync() {
    projects_repo_ids
    g=$(group_get build-mojo) || die "gh can't list $ORG's runner groups (above): $TOKEN_HOW"
    if [ -z "$g" ]; then
        # tried whatever plan GitHub says the organization is on (its Free plan allowed it for MojoKata)
        free=
        set --
        for id in $WANT; do set -- "$@" -F "selected_repository_ids[]=$id"; done
        if ! out=$(gh api -X POST "orgs/$ORG/actions/runner-groups" -f name="$GROUP_NAME" -f visibility=selected \
            -F allows_public_repositories=true "$@" \
            --jq '"\(.id) \(.visibility) \(.allows_public_repositories) \(.name)"' 2>&1); then
            out=$(printf '%s' "$out" | tr '\n' ' ' | sed 's/ *$//')
            # a refusal for the plan, precisely: GitHub's 403 or 422 naming the plan, not the
            # token's permission (which is the token's to fix) nor any other failure
            low=$(printf '%s' "$out" | tr '[:upper:]' '[:lower:]')
            case $low in
                *"http 403"* | *"http 422"*) ;;
                *) die "GitHub didn't make the runner group $GROUP_NAME in $ORG ($out): $TOKEN_HOW" ;;
            esac
            case $low in
                *"not accessible by"* | *"must have admin"* | *"permission"*)
                    die "GitHub didn't make the runner group $GROUP_NAME in $ORG ($out): $TOKEN_HOW" ;;
                *plan* | *upgrade*) free="GitHub refused the runner group $GROUP_NAME for $ORG's plan ($out)" ;;
                *) die "GitHub didn't make the runner group $GROUP_NAME in $ORG ($out): that isn't a refusal for the organization's plan, so the script doesn't fall back to its Default group" ;;
            esac
        else
            g=$out
            say "the runner group $GROUP_NAME, made in $ORG, for the projects' repositories alone"
        fi
        if [ -n "$free" ]; then
            default_group "$free"
            return
        fi
    fi
    GROUP_ID=${g%% *}
    case $GROUP_ID in '' | *[!0-9]*) die "GitHub's runner group $GROUP_NAME in $ORG has no ID ('$g')" ;; esac
    # shellcheck disable=SC2086 # its words
    set -- $g
    if [ "$2 $3" != "selected true" ]; then
        gh api -X PATCH "orgs/$ORG/actions/runner-groups/$GROUP_ID" -f name="$GROUP_NAME" -f visibility=selected \
            -F allows_public_repositories=true > /dev/null ||
            die "GitHub didn't set the runner group $GROUP_NAME for selected repositories, public ones allowed (gh, above)"
        say "the runner group $GROUP_NAME: for selected repositories, public ones allowed (it was: $2 $3)"
    fi
    group_repos "$GROUP_ID" "$GROUP_NAME"
    mkdir -p "$STATE"
    echo build-mojo > "$GROUP_RECORD"
}

# default_group WHY: the organization's Default group (GitHub's default: true, whatever its name) as
# the runners' group, public repositories allowed (a public project's jobs need it); its repositories
# the projects' when it's for selected ones. What that means is said ($DEFAULT_ONLY).
default_group() {
    d=$(group_get default) || die "gh can't list $ORG's runner groups (above): $TOKEN_HOW"
    [ -n "$d" ] || die "$1; but $ORG's runner groups have no Default group (default: true): gh api orgs/$ORG/actions/runner-groups"
    GROUP_ID=${d%% *}
    case $GROUP_ID in '' | *[!0-9]*) die "GitHub's Default runner group in $ORG has no ID ('$d')" ;; esac
    rest=${d#* }
    vis=${rest%% *}
    rest=${rest#* }
    pub=${rest%% *}
    dname=${rest#* }
    if [ "$pub" != true ]; then
        gh api -X PATCH "orgs/$ORG/actions/runner-groups/$GROUP_ID" -f name="$dname" -F allows_public_repositories=true > /dev/null ||
            die "$1, and GitHub didn't let its Default runner group allow public repositories (gh, above), which a public project's jobs need (HudKata's): in $ORG's Settings > Actions > Runner groups > Default, check Allow public repositories, then run mac/runner.sh again"
        say "$ORG's Default runner group ($dname): public repositories allowed"
    fi
    if [ "$vis" = selected ]; then group_repos "$GROUP_ID" "$dname"; fi
    mkdir -p "$STATE"
    echo default > "$GROUP_RECORD"
    say "$1: the runners go in $ORG's Default runner group ($dname, ID $GROUP_ID). Note: $DEFAULT_ONLY"
}

# The token makes a just-in-time runner in the group, as the loop does for each clone: one named for
# the check, with a label no job asks for, deleted at once; it never runs
jit_check() {
    n="$(mac_id)-token-check-$(date +%s)"
    r=$(gh api -X POST "orgs/$ORG/actions/runners/generate-jitconfig" -f name="$n" -F runner_group_id="$GROUP_ID" \
        -f work_folder=_work -f 'labels[]=build-mojo-token-check' --jq .runner.id) ||
        die "gh can't make a just-in-time runner in $ORG's runner group $(group_get | cut -d' ' -f4-) (above): $TOKEN_HOW"
    gh api -X DELETE "orgs/$ORG/actions/runners/$r" > /dev/null 2>&1 ||
        say "the token check's runner $n isn't deleted on GitHub: it never runs, and GitHub deletes it within a day"
}

# A runner by its ID as GitHub sees it, "STATUS BUSY", or "gone"; fails when GitHub doesn't answer
runner_state() {
    if out=$(gh api "$RUNNERS_AT/runners/$1" --jq '"\(.status) \(.busy)"' 2>&1); then
        echo "$out"
    else
        case $out in *"HTTP 404"*) echo gone ;; *) return 1 ;; esac
    fi
}

# The just-in-time runners a slot of the loop got from GitHub ($RUNNERS, the slot's, below), an ID
# a line, each deleted with its clone (one GitHub didn't delete stays, to be tried again)
runners_forget() {
    [ -s "$RUNNERS" ] || { rm -f "$RUNNERS"; return 0; }
    left=
    ids=$(cat "$RUNNERS")
    for id in $ids; do
        if ! out=$(gh api -X DELETE "$RUNNERS_AT/runners/$id" 2>&1); then
            case $out in
                *"HTTP 404"*) ;;
                *) left="$left $id"; say "the runner $id isn't deleted on GitHub, tried again later: $out" ;;
            esac
        fi
    done
    # shellcheck disable=SC2086 # its words
    if [ -n "$left" ]; then printf '%s\n' $left > "$RUNNERS"; else rm -f "$RUNNERS"; fi
}

# --remove's: every runner in the organization named for this Mac (its ID, then -), the loop's and
# the token check's, deleted; the runner group stays, as other Macs' runners are in it
org_runners_off() {
    if [ -s "$MAC_ID_FILE" ]; then
        p="$(cat "$MAC_ID_FILE")-"
        if rs=$(gh api --paginate "orgs/$ORG/actions/runners" \
            --jq ".runners[] | select(.name | startswith(\"$p\")) | .id" 2>&1); then
            for id in $rs; do
                gh api -X DELETE "orgs/$ORG/actions/runners/$id" > /dev/null 2>&1 ||
                    say "the runner $id isn't deleted on GitHub: GitHub deletes a just-in-time runner offline for a day by itself"
            done
            say "this Mac's runners in $ORG ($p...) are deleted"
        else
            say "GitHub didn't list $ORG's runners ($rs): any of this Mac's left there ($p...) go by themselves, as GitHub deletes a just-in-time runner offline for a day"
        fi
    fi
    if [ "$(group_kind)" = default ]; then
        say "$ORG's Default runner group stays, as it's the organization's own"
    else
        say "the runner group $GROUP_NAME stays in $ORG, as other Macs' runners are in it: its Settings > Actions > Runner groups deletes it once no Mac is left"
    fi
}

# Whether a runner of the script's, any slot's, is running a job. Each is deleted on GitHub first,
# which GitHub refuses while it runs one, so no job lands on it while this stops the loop (no switch
# keeps jobs away: they wait for a runner with their labels); one that isn't deleted for another
# reason counts too, as whether it runs a job can't be told.
busy() {
    k=1 busy_ids=
    while [ "$k" -le "$SLOTS" ]; do
        ids=$(cat "$STATE/runners$(slot_suffix "$k")" 2>/dev/null || true)
        for id in $ids; do
            out=$(gh api -X DELETE "$RUNNERS_AT/runners/$id" 2>&1) && continue
            case $out in *"HTTP 404"*) continue ;; esac
            busy_ids="$busy_ids $id"
            say "the runner $id isn't deleted on GitHub: $out"
        done
        k=$((k + 1))
    done
    [ -n "$busy_ids" ]
}

# The jobs held off the runner while this changes it: each idle runner deleted (busy, above). If a
# runner is running a job, or can't be deleted (and no --force), this stops, leaving the loop as it
# was.
hold() {
    if busy; then
        [ -n "$FORCE" ] && return
        die "a runner of this script's is running a job (its job fails if its clone stops), or GitHub didn't let it be deleted (above): again once it's done, or with --force"
    fi
}

# --- the slots (two runners at once, above) -----------------------------------------------------
# Each macOS VM the script runs holds a slot, 1 or 2, while it's there: a clone (the loop's, or
# --probe's) from before it's made until it's deleted, and the golden VM, while it's set up, both.
# So no more than two run at once, and none is cloned while the golden VM changes. A slot is held
# by a symbolic link, $STATE/slot-K.lock, naming the PID that holds it: made whole or not at all (ln
# fails when it's there), so two can't take one, and taken from a PID that has gone.
#
# A slot's own files, slot K's ending in -K: the clone it made, by name, until it's deleted ($CLONE);
# its runners ($RUNNERS, above); what it's doing, for --status ($PHASE); touched whenever it sees
# its runner online on GitHub ($HEALTHY); its log, and its clones' Tart's or vmrun's ($LOOP_LOG,
# $CLONE_LOG); and its clones' names, $BUILD_MOJO_VM-job-<time>-K. The
# loop's process for slot K, while it runs, records its PID ($SLOT_PIDF, slot-K.pid), for --status.
slot_suffix() { echo "-$1"; }
slot_files() {
    SLOT=$1
    SLOT_SUFFIX=$(slot_suffix "$1")
    CLONE=$STATE/clone$SLOT_SUFFIX
    RUNNERS=$STATE/runners$SLOT_SUFFIX
    PHASE=$STATE/phase$SLOT_SUFFIX
    HEALTHY=$STATE/healthy$SLOT_SUFFIX
    LOOP_LOG=$STATE/loop$SLOT_SUFFIX.log
    CLONE_LOG=$STATE/clone$SLOT_SUFFIX.log
    SLOT_PIDF=$STATE/slot-$1.pid
}
slot_files 1
clone_name() { echo "$VM-job-$(date +%Y%m%d-%H%M%S)$SLOT_SUFFIX"; }

# The PID holding slot K, if it still runs
slot_holder() {
    sh_p=$(readlink "$STATE/slot-$1.lock" 2>/dev/null) || return 0
    case $sh_p in '' | *[!0-9]*) return 0 ;; esac
    if kill -0 "$sh_p" 2>/dev/null; then echo "$sh_p"; fi
}
slot_mine() { [ "$(readlink "$STATE/slot-$1.lock" 2>/dev/null)" = "$$" ]; }
# slot_take K: slot K for this process, unless one that still runs has it
slot_take() {
    st_l=$STATE/slot-$1.lock
    mkdir -p "$STATE"
    ln -sn "$$" "$st_l" 2>/dev/null && return 0
    st_p=$(readlink "$st_l" 2>/dev/null) || return 1
    [ "$st_p" != "$$" ] || return 0
    [ -z "$(slot_holder "$1")" ] || return 1
    # its holder has gone (a loop killed past launchd's ExitTimeOut, say): set aside, then deleted
    # only if it's still that one's, else put back
    mv "$st_l" "$st_l.$$" 2>/dev/null || return 1
    if [ "$(readlink "$st_l.$$")" != "$st_p" ]; then
        ln -sn "$(readlink "$st_l.$$")" "$st_l" 2>/dev/null || true
        rm -f "$st_l.$$"
        return 1
    fi
    rm -f "$st_l.$$"
    ln -sn "$$" "$st_l" 2>/dev/null
}
slot_release() { if slot_mine "$1"; then rm -f "$STATE/slot-$1.lock"; fi; }
slots_release() {
    k=1
    while [ "$k" -le "$SLOTS" ]; do slot_release "$k"; k=$((k + 1)); done
}

# A process waiting for a slot (--probe, or setting it up for the golden VM) says so by a file,
# $STATE/waits-PID, so the loop's slots give theirs up between jobs, and an idle runner's clone
# goes, rather than take it again at once. Whether another does
waiting() {
    for w in "$STATE"/waits-*; do
        [ -e "$w" ] || continue
        wp=${w##*-}
        [ "$wp" != "$$" ] || continue
        if kill -0 "$wp" 2>/dev/null; then return 0; fi
        rm -f "$w"
    done
    return 1
}

# slots_take one|all SECONDS: a slot (the last free one, so --probe beside a loop of one takes the
# slot the loop doesn't use), or every slot, for this process, within SECONDS, each slot's clone
# left from before deleted; SLOT, and its files, the one taken (one) or the last (all). Fails when
# they aren't free in time, or a slot's clone can't be deleted, holding none it took.
slots_take() {
    mkdir -p "$STATE"
    deadline=$(($(now) + $2)) said=
    while :; do
        got=0 k=$SLOTS
        while [ "$k" -ge 1 ]; do
            if slot_take "$k"; then
                slot_files "$k"
                if clone_down; then
                    got=$((got + 1)) last=$k
                    [ "$1" = all ] || break
                else
                    say "slot $k's clone $(cat "$CLONE" 2>/dev/null) couldn't be deleted (above)"
                    slot_release "$k"
                fi
            fi
            k=$((k - 1))
        done
        if { [ "$1" = one ] && [ "$got" -ge 1 ]; } || [ "$got" = "$SLOTS" ]; then
            rm -f "$STATE/waits-$$"
            slot_files "$last"
            return 0
        fi
        if [ "$(now)" -ge "$deadline" ]; then
            rm -f "$STATE/waits-$$"
            [ "$1" = one ] || slots_release
            return 1
        fi
        : > "$STATE/waits-$$"
        if [ -z "$said" ]; then
            said=1
            m="$([ "$1" = one ] && echo "a free slot" || echo "every slot, for the golden VM"): $(slots_held), each until its clone is deleted (up to $(($2 / 60)) min)"
            if [ -n "$PROBING" ]; then report wait "$m"; else say "waiting for $m"; fi
        fi
        sleep 5
    done
}
# The PID of a setup run that has the golden VM, holding every slot (mac/runner.sh, or a --probe
# setting it up), if one does
golden_setup() {
    gs_k=1 gs_p=
    while [ "$gs_k" -le "$SLOTS" ]; do
        gs_h=$(slot_holder "$gs_k")
        [ -n "$gs_h" ] || return 1
        if [ -z "$gs_p" ]; then gs_p=$gs_h; elif [ "$gs_h" != "$gs_p" ]; then return 1; fi
        gs_k=$((gs_k + 1))
    done
    echo "$gs_p"
}
# Why no clone starts beside the golden VM while it runs, for the loop's log and --probe: a setup
# run's, or one started by hand (or left running by a setup run that stopped)
golden_running() {
    if gr_p=$(golden_setup) && [ "$gr_p" != "$$" ]; then
        echo "the golden VM $VM is running, as a setup run (PID $gr_p) sets it up: no clone beside it until it's done"
    else
        echo "the golden VM $VM is running, started by hand (or left so by a setup run that stopped): no clone starts until it's shut down (from inside it)"
    fi
}
# Who else holds the slots, for what's said while waiting for one
slots_held() {
    k=1 sh_out=
    while [ "$k" -le "$SLOTS" ]; do
        h=$(slot_holder "$k")
        if [ -n "$h" ] && [ "$h" != "$$" ]; then sh_out="$sh_out${sh_out:+, }slot $k held by PID $h"; fi
        k=$((k + 1))
    done
    echo "${sh_out:-none held}"
}

# --- the loop (step 7) --------------------------------------------------------------------------
LOOP_PID=$STATE/loop.pid
TART_PID=

phase() { echo "$(date '+%F %T') $*" > "$PHASE"; log "$*"; }
fresh() { [ -f "$1" ] && [ $(($(now) - $(stat -f %m "$1"))) -lt "$2" ]; }

# The clone gone, its runner first, so no job lands on a runner whose VM is going. Only the VM
# recorded, of the clones' names, is deleted; until it is, its record stays and no clone is made.
clone_down() {
    runners_forget
    [ -f "$CLONE" ] || return 0
    name=$(cat "$CLONE")
    case $name in "$VM"-job-*) ;; *) rm -f "$CLONE"; return 0 ;; esac
    if vm_running "$name"; then vm_stop "$name" || true; fi
    if [ -n "$TART_PID" ]; then
        deadline=$(($(now) + 30))
        while kill -0 "$TART_PID" 2>/dev/null; do
            if [ "$(now)" -ge "$deadline" ]; then kill -KILL "$TART_PID" 2>/dev/null || true; break; fi
            sleep 1
        done
        wait "$TART_PID" 2>/dev/null || true
    fi
    TART_PID=
    if vm_exists "$name"; then
        vm_delete "$name" || { say "the clone $name couldn't be deleted (above)"; return 1; }
    fi
    rm -f "$CLONE"
}

# SSH into the VM NAME at IP within SECONDS
ssh_up() {
    deadline=$(($(now) + $2))
    until nc -z -G 5 "$IP" 22 2>/dev/null && vm_ssh true < /dev/null 2>/dev/null; do
        [ "$(now)" -lt "$deadline" ] || return 1
        vm_alive "$1" "$TART_PID" || return 1
        nap 5
    done
}

# session_up NAME SECONDS: admin's GUI session up in the VM (logged in by itself, its Dock running),
# which the runner and the grants need; a slow VM (Fusion's draws without a GPU) logs in minutes
# after its SSH answers. Says each minute it waits, when PROBING
session_up() {
    deadline=$(($(now) + $2)) said=$(now)
    # shellcheck disable=SC2016 # expanded in the VM
    until vm_ssh '[ "$(stat -f %Su /dev/console)" = admin ] && pgrep -qx -u admin Dock' < /dev/null 2>/dev/null; do
        [ "$(now)" -lt "$deadline" ] || return 1
        vm_alive "$1" "$TART_PID" || return 1
        if [ -n "${PROBING:-}" ] && [ $(($(now) - said)) -ge 60 ]; then
            said=$(now)
            report wait "admin's session in the clone, $(((said - deadline + $2) / 60)) min so far"
        fi
        nap 5
    done
}

# One clone, for one job (step 7, a to e), in the slot this process holds: fails when it didn't get
# as far as a runner online. JOB is its job's start, once its runner is seen running one (none: no
# job), which its diagnostics bundle (below) reads
one_job() {
    job=
    name=$(clone_name)
    echo "$name" > "$CLONE"
    phase "$name: cloned from $VM"
    vm_clone "$VM" "$name" || { log "$name: the clone failed (above)"; return 1; }
    vm_start "$name" "$CLONE_LOG" || { log "$name: it didn't start ($CLONE_LOG)"; return 1; }
    phase "$name: booting"
    IP=$(ip_wait "$name" 300 "$TART_PID") || { log "$name: no IP within 5 minutes: it didn't boot ($CLONE_LOG)"; return 1; }
    ssh_up "$name" 300 || { log "$name: no SSH at $IP within 5 minutes: it didn't boot"; return 1; }
    # On Fusion, before any runner: pf's rules for the network as the clone has it, and the clone
    # unable to reach the Mac or the local network, from inside it (the network, above)
    if [ "$BACKEND" = fusion ]; then
        pf_wait 180 || { log "$name: no runner for it: $(not_isolated)"; return 1; }
        if ! checks=$(net_checks); then
            log "$name: no runner for it, as its network isn't as it must be: $(printf '%s\n' "$checks" | sed -n 's/^FAIL *the network: //p' | tr '\n' ' ')"
            return 1
        fi
    fi
    # at the organization, in its runner group, named for this Mac and the clone, with the labels of
    # the projects that list this Mac (as the golden VM was set up with them)
    gid=$(group_id) || { log "$name: no runner group for it in $ORG ($(group_kind)), or GitHub didn't answer (mac/runner.sh makes or finds it)"; return 1; }
    set --
    for l in $(runner_labels); do set -- "$@" -f "labels[]=$l"; done
    jit=$(gh api -X POST "orgs/$ORG/actions/runners/generate-jitconfig" -f name="$(mac_id)-$name" \
        -F runner_group_id="$gid" -f work_folder=_work "$@" \
        --jq '"\(.runner.id) \(.encoded_jit_config)"') ||
        { log "$name: GitHub gave no just-in-time runner (gh, above)"; return 1; }
    id=${jit%% *}
    echo "$id" >> "$RUNNERS"
    # its configuration, the runner's credentials for this one job, to admin alone
    # shellcheck disable=SC2016 # expanded in the VM
    printf '%s' "${jit#* }" | vm_ssh 'umask 077; cat > "$HOME/.build-mojo-jitconfig.new" &&
            mv "$HOME/.build-mojo-jitconfig.new" "$HOME/.build-mojo-jitconfig"' ||
        { jit=; log "$name: its runner's configuration didn't reach it"; return 1; }
    jit=
    phase "$name: runner $id, waiting for a job"
    start=$(now) seen='' job='' off=''
    while :; do
        if ! vm_alive "$name" "$TART_PID"; then
            log "$name: the VM stopped ($CLONE_LOG)"
            [ -n "$seen" ]; return
        fi
        if s=$(runner_state "$id"); then
            case $s in
                gone)
                    if [ -z "$seen" ]; then log "$name: its runner is gone from GitHub before it came online"; return 1; fi
                    log "$name: GitHub deregistered its runner: its job is done"
                    return 0 ;;
                "online true")
                    seen=1 off=
                    touch "$HEALTHY"
                    if [ -z "$job" ]; then job=$(now); phase "$name: runner $id running a job"; fi ;;
                "online false") seen=1 off=; touch "$HEALTHY" ;;
                *) if [ -n "$seen" ] && [ -z "$off" ]; then off=$(now); fi ;;
            esac
        fi
        # shellcheck disable=SC2016 # expanded in the VM
        if vm_ssh 'test -f "$HOME/.build-mojo-jit-done"' < /dev/null 2>/dev/null; then
            log "$name: its runner exited"
            return 0
        fi
        t=$(now)
        if [ -z "$seen" ] && [ $((t - start)) -ge 600 ]; then
            log "$name: its runner didn't come online within 10 minutes (in it: ~/build-mojo-runner/_diag)"
            return 1
        elif [ -n "$off" ] && [ $((t - off)) -ge 300 ]; then
            log "$name: its runner has been offline for 5 minutes (the Mac slept?)"
            return 0
        elif [ -z "$job" ] && [ $((t - start)) -ge $((IDLE * 60)) ]; then
            log "$name: no job within $IDLE minutes: a fresh clone"
            return 0
        elif [ -n "$job" ] && [ $((t - job)) -ge $((JOB_LIMIT * 60)) ]; then
            log "$name: its job ran past $JOB_LIMIT minutes"
            return 0
        elif [ -z "$job" ] && waiting; then
            log "$name: --probe, or setting it up, waits for a slot, and its runner has no job: it gives way"
            return 0
        fi
        nap 20
    done
}

# --- the diagnostics bundles (step 7, f) --------------------------------------------------------
# within SECONDS IN OUT ERR COMMAND...: COMMAND, its stdin IN, its output to OUT and its errors added
# to ERR, ended (it and what it started) once it has run SECONDS, as macOS has no timeout(1); its exit
# status, or 124 when it was ended. WITHIN is its PID while it runs, which the slot's trap ends
WITHIN=
within() {
    w_s=$1 w_in=$2 w_out=$3 w_err=$4
    shift 4
    rm -f "$w_out.rc"
    { w_rc=0; "$@" < "$w_in" > "$w_out" 2>> "$w_err" || w_rc=$?; echo "$w_rc" > "$w_out.rc"; } &
    WITHIN=$!
    w_t=$(($(now) + w_s))
    until [ -f "$w_out.rc" ]; do
        if [ "$(now)" -ge "$w_t" ]; then within_end; rm -f "$w_out.rc"; return 124; fi
        sleep 1
    done
    wait "$WITHIN" 2>/dev/null || true
    WITHIN=
    w_rc=$(cat "$w_out.rc" 2>/dev/null) || w_rc=1
    rm -f "$w_out.rc"
    case $w_rc in [0-9] | [0-9][0-9] | [0-9][0-9][0-9]) return "$w_rc" ;; *) return 1 ;; esac
}
within_end() {
    [ -n "$WITHIN" ] || return 0
    pkill -TERM -P "$WITHIN" 2>/dev/null || true
    kill -TERM "$WITHIN" 2>/dev/null || true
    wait "$WITHIN" 2>/dev/null || true
    WITHIN=
}

# What the bundle's steps run in the VM, each by sh as admin, sudo -n for what's root's (the
# provisioning gives admin passwordless sudo), its output what the Mac keeps. Archives of the VM's
# stay archives in the bundle, never unpacked on the Mac.
# The crash reports since the clone booted, the system's and admin's, and their list
diag_crashes() {
    cat <<'EOF'
# build-mojo-diag: the crash reports since the clone booted
t=$(mktemp -d -t build-mojo-diag) || exit 1
trap 'rm -rf "$t"' EXIT
b=$(sysctl -n kern.boottime | sed -n 's/^{ sec = \([0-9]*\),.*/\1/p')
for d in /Library/Logs/DiagnosticReports "$HOME/Library/Logs/DiagnosticReports"; do
    if [ -d "$d" ]; then sudo -n find "$d" -type f -exec stat -f '%m %N' {} +; fi
done | awk -v b="${b:-0}" '$1 >= b + 0 { sub(/^[0-9]+ /, ""); print }' > "$t/crash-reports.txt"
# -T before any file's name: macOS's tar reads its options up to the first, -C aside
sudo -n tar -czf - -T "$t/crash-reports.txt" -C "$t" crash-reports.txt
EOF
}
# The system log from a minute before the job's start ($1, its epoch seconds) to now, gzipped
diag_system_log() {
    cat <<'EOF'
# build-mojo-diag: the system log from a minute before the job's start
t=$(mktemp -d -t build-mojo-diag) || exit 1
trap 'rm -rf "$t"' EXIT
s=$(date -r "$1" '+%Y-%m-%d %H:%M:%S') || exit 1
{ sudo -n log show --start "$s" --style compact; echo "$?" > "$t/rc"; } | gzip -c
exit "$(cat "$t/rc")"
EOF
}
# The runner's own logs, its _diag (each job's step logs too, which the runner masks secrets in) and
# its LaunchAgent's output; never its configuration (.runner, .credentials*, the just-in-time one)
diag_runner_logs() {
    cat <<'EOF'
# build-mojo-diag: the runner's logs
cd "$HOME" || exit 1
set --
for d in build-mojo-runner/_diag Library/Logs/build-mojo-runner; do
    if [ -d "$d" ]; then set -- "$@" "$d"; fi
done
[ "$#" -gt 0 ] || { echo "neither ~/build-mojo-runner/_diag nor ~/Library/Logs/build-mojo-runner is there" >&2; exit 1; }
tar -czf - --exclude '.runner*' --exclude '.credentials*' --exclude '*jitconfig*' --exclude '.env' --exclude '.path' "$@"
EOF
}
# The VM's state at the end: its time, its uptime, who's logged in and was, who has its console, its
# processes by name (not their arguments, which may hold a job's secrets), its displays
diag_vm_state() {
    cat <<'EOF'
# build-mojo-diag: the VM's state at the end
show() { echo "== $*"; sh -c "$*" 2>&1; echo; }
show date
show uptime
show who
show 'last -20'
show 'stat -f %Su /dev/console'
show 'ps -axo user,pid,ppid,lstart,comm'
show 'system_profiler SPDisplaysDataType'
EOF
}

# diag_step WHAT FILE SECONDS SCRIPT [ARG]: SCRIPT's text, a function's above, run in the clone with
# ARG, its output to FILE in the bundle, within SECONDS; how it went to the bundle's bundle.txt, its
# errors to errors.txt
diag_step() {
    echo "== $1" >> "$DM_DIR/errors.txt"
    "$4" > "$DM_PART/step.sh"
    dst_rc=0
    within "$3" "$DM_PART/step.sh" "$DM_DIR/$2" "$DM_DIR/errors.txt" vm_ssh sh -s ${5:+"$5"} || dst_rc=$?
    case $dst_rc in
        0) echo "$1: $2" ;;
        124) echo "$1: not done within $3 seconds, ended (what it had: $2)" ;;
        *) echo "$1: failed, exit status $dst_rc (errors.txt; what it had: $2)" ;;
    esac >> "$DM_DIR/bundle.txt"
}

# diag_save all|mac: once a clone's job has ended (JOB, as one_job left it, its start), before the
# clone is deleted, its diagnostics bundle, $DIAG/<clone>.tgz (files 600, in a folder 700), unless
# DIAG_KEEP is 0; then each bundle past the newest DIAG_KEEP deleted (with 0, every one). From the
# clone over SSH, each step within its time limit and none stopping the next: the crash reports since
# it booted, the system log from a minute before the job's start, the runner's logs, and its state at
# the end. From the Mac, kept when the VM is dead or unreachable: Fusion's vmware.log of the clone,
# its Tart's or vmrun's log (clone-K.log), and the slot's log lines that name it. With mac (the slot
# stopping, by its trap), the Mac's alone, and a bundle the trap stopped is finished so. It never
# fails the loop: what failed is in the bundle, or the slot's log, and the clone is deleted after it.
DM_CLONE='' DM_JOB=''
diag_save() {
    ds_mode=$1
    if [ -n "$DM_CLONE" ]; then
        # a bundle being made when the trap came: what it has, finished with the Mac's side
        within_end
        echo "the slot stopped while this was made: what it had, then the Mac's side" >> "$DM_DIR/bundle.txt"
        ds_mode=rest
    elif [ -n "${job:-}" ] && [ "$DIAG_KEEP" -gt 0 ] && [ -f "$CLONE" ]; then
        DM_CLONE=$(cat "$CLONE") DM_JOB=$job
        DM_PART=$DIAG/part$SLOT_SUFFIX
        DM_DIR=$DM_PART/$DM_CLONE
    else
        job=
        diag_prune
        return 0
    fi
    job=
    ds_umask=$(umask)
    umask 077
    diag_make "$ds_mode" || log "$DM_CLONE: no diagnostics bundle in $DIAG (above)"
    umask "$ds_umask"
    DM_CLONE=
    rm -rf "${DM_PART:?}"
    diag_prune
}
# diag_make all|mac|rest: the bundle, from the clone and the Mac, or the Mac alone, or the rest of
# one stopped (its Mac's side)
diag_make() {
    if [ "$1" != rest ]; then
        # the slot's own folder for it, anything a stopped one left there deleted
        mkdir -p "$DIAG" && chmod 700 "$DIAG" && rm -rf "${DM_PART:?}" && mkdir -p "$DM_DIR" || return 1
        if [ "$1" = all ]; then phase "$DM_CLONE: its diagnostics bundle"; fi
        {
            echo "the clone: $DM_CLONE, slot $SLOT, on $BACKEND ($CHIP), its IP ${IP:-none}"
            echo "its job: seen running from $DM_JOB to $(now) (seconds since 1970; the loop's log, loop.log here, has their times)"
            echo "the bundle: made $(date '+%F %T %z')"
        } > "$DM_DIR/bundle.txt"
        if [ "$1" = mac ]; then
            echo "from the clone: nothing, as the slot stopped" >> "$DM_DIR/bundle.txt"
        elif vm_alive "$DM_CLONE" "$TART_PID"; then
            diag_step "the crash reports since the clone booted" crash-reports.tgz "$DIAG_LIMIT" diag_crashes
            diag_step "the system log from a minute before the job's start" system-log.txt.gz $((DIAG_LIMIT * 2)) \
                diag_system_log $((DM_JOB - 60))
            diag_step "the runner's logs" runner-logs.tgz "$DIAG_LIMIT" diag_runner_logs
            diag_step "the VM's state at the end" vm-state.txt "$DIAG_LIMIT" diag_vm_state
        else
            echo "from the clone: nothing, as the VM had stopped" >> "$DM_DIR/bundle.txt"
        fi
    fi
    [ -d "$DM_DIR" ] || return 1
    # the Mac's side
    if [ "$BACKEND" = fusion ]; then
        dm_v=$(dirname "$(vmx "$DM_CLONE")")/vmware.log
        if cp "$dm_v" "$DM_DIR/vmware.log" 2>/dev/null; then echo "Fusion's log of the clone: vmware.log"; else echo "Fusion's log of the clone: none at $dm_v"; fi
    fi >> "$DM_DIR/bundle.txt"
    if cp "$CLONE_LOG" "$DM_DIR/" 2>/dev/null; then echo "the slot's $([ "$BACKEND" = fusion ] && echo vmrun || echo Tart) log: ${CLONE_LOG##*/}"; else echo "the slot's ${CLONE_LOG##*/}: none"; fi >> "$DM_DIR/bundle.txt"
    grep -F "$DM_CLONE" "$LOOP_LOG" > "$DM_DIR/loop.log" 2>/dev/null || true
    echo "the slot's log lines that name the clone: loop.log" >> "$DM_DIR/bundle.txt"
    tar -czf "$DM_PART/bundle.tgz" -C "$DM_PART" "$DM_CLONE" && chmod 600 "$DM_PART/bundle.tgz" &&
        mv "$DM_PART/bundle.tgz" "$DIAG/$DM_CLONE.tgz" || return 1
    log "$DM_CLONE: its diagnostics bundle, $DIAG/$DM_CLONE.tgz"
}
# The bundles past the newest DIAG_KEEP deleted
diag_prune() {
    [ -d "$DIAG" ] || return 0
    # shellcheck disable=SC2010 # by their times, the newest first (the clones' names have no newline)
    ls -t "$DIAG" | grep '\.tgz$' | tail -n +"$((DIAG_KEEP + 1))" | while IFS= read -r dp_f; do
        rm -f "$DIAG/${dp_f:?}"
    done
}

# The loop (step 7): a process for each slot, 1 to $RUNNER_COUNT (each the script again, as
# --slot=K), started again if it stops; launchd's SIGTERM passed on to them, and waited for, so each
# deletes its clone. They stay in the loop's process group: launchd's SIGKILL, past ExitTimeOut,
# kills them too. Slot K's log is loop-K.log; the loop's own, loop.log.
loop() {
    echo $$ > "$LOOP_PID"
    if [ "$AWAKE" = 1 ]; then caffeinate -i -w $$ & fi
    trap 'trap "" TERM INT HUP; if [ -n "$NAP" ]; then kill "$NAP" 2>/dev/null || true; fi
        log "stopping"; slots_stop; rm -f "$LOOP_PID"; exit 0' TERM INT HUP
    if [ "$RUNNER_COUNT" -gt 1 ]; then log "$RUNNER_COUNT clones at once, each in its slot (BUILD_MOJO_RUNNER_COUNT)"; fi
    while :; do
        if [ -f "$STATE/loop.log" ] && [ "$(wc -c < "$STATE/loop.log")" -gt 1000000 ]; then : > "$STATE/loop.log"; fi
        k=1
        while [ "$k" -le "$RUNNER_COUNT" ]; do
            eval "pid=\${SLOT_PID_$k:-}"
            if [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null; then
                rc=0
                wait "$pid" || rc=$?
                log "slot $k stopped (exit status $rc): started again"
                pid=
            fi
            if [ -z "$pid" ]; then slot_start "$k"; fi
            k=$((k + 1))
        done
        nap 30
    done
}
slot_start() {
    BUILD_MOJO_RUNNER_COUNT=$RUNNER_COUNT sh "$0" "--slot=$1" >> "$STATE/loop$(slot_suffix "$1").log" 2>&1 &
    eval "SLOT_PID_$1=\$!"
}
slots_stop() {
    for pass in term wait; do
        k=1
        while [ "$k" -le "$RUNNER_COUNT" ]; do
            eval "pid=\${SLOT_PID_$k:-}"
            if [ -n "$pid" ]; then
                if [ "$pass" = term ]; then kill -TERM "$pid" 2>/dev/null || true; else wait "$pid" 2>/dev/null || true; fi
            fi
            k=$((k + 1))
        done
    done
}

# One slot of the loop, K (--slot=K): over and over, its slot taken, then a clone for one job made
# in it and deleted, as the loop of one slot always did; the slot given up whenever it has no
# clone, so --probe may take it, and not taken again while one waits for it
slot_loop() {
    slot_files "$SLOT_ARG"
    mkdir -p "$STATE"
    echo $$ > "$SLOT_PIDF"
    # (no second signal ends it while it deletes its clone; a clone's job, or its bundle, left: the
    # bundle from the Mac's side, before the clone goes)
    trap 'trap "" TERM INT HUP; if [ -n "$NAP" ]; then kill "$NAP" 2>/dev/null || true; fi
        log "stopping"; diag_save mac || true; if slot_mine "$SLOT" && clone_down; then slot_release "$SLOT"; fi
        rm -f "$SLOT_PIDF"; exit 0' TERM INT HUP
    SSH_STRICT=yes # a clone has the golden VM's host key
    diag_prune
    fails=0 why=
    while :; do
        for f in "$LOOP_LOG" "$CLONE_LOG"; do
            if [ -f "$f" ] && [ "$(wc -c < "$f")" -gt 1000000 ]; then : > "$f"; fi
        done
        if ! slot_mine "$SLOT"; then
            if waiting; then
                now_why="--probe, or setting it up, waits for a slot: this one gives way"
            elif ! slot_take "$SLOT"; then
                now_why="slot $SLOT is held by PID $(slot_holder "$SLOT") (--probe's clone, or the golden VM's setup)"
            else
                now_why=
            fi
            if [ -n "$now_why" ]; then
                if [ "$now_why" != "$why" ]; then log "$now_why: no clone until it's free"; fi
                why=$now_why
                nap 20
                continue
            fi
        fi
        why=
        if ! clone_down; then
            fails=$((fails + 1))
        elif ! vm_exists "$VM" || ! golden_ok; then
            log "no golden VM $VM of this script's, set up: mac/runner.sh sets it up"
            slot_release "$SLOT"
            nap 300; continue
        elif vm_running "$VM"; then
            log "$(golden_running)"
            slot_release "$SLOT"
            nap 30; continue
        elif ! isolated_within 180; then
            log "$(not_isolated)"
            slot_release "$SLOT"
            nap 300; continue
        elif [ -z "$(mac_labels "$SET_UP")" ]; then
            log "no project the golden VM was set up with lists this Mac, $MAC_NAME ($SET_UP): mac/runner.sh sets it up with the projects files"
            slot_release "$SLOT"
            nap 300; continue
        elif one_job; then
            fails=0
            diag_save all || true
            clone_down || fails=1
        else
            fails=$((fails + 1))
            diag_save all || true
            clone_down || true
        fi
        # the slot kept while its clone couldn't be deleted, so no other VM takes its place
        if [ ! -f "$CLONE" ]; then slot_release "$SLOT"; fi
        if [ "$fails" -gt 0 ]; then
            w=$((fails * 60))
            [ "$w" -le 600 ] || w=600
            log "again in $w seconds"
            nap "$w"
        fi
    done
}

# The script's copy, which the loop runs, so it doesn't hang on a checkout that moves or changes
# branch; it reads gh's stored login (on_this_mac checks it)
script_copy() {
    mkdir -p "$STATE"
    cp "$0" "$STATE/runner.sh.new" && mv "$STATE/runner.sh.new" "$STATE/runner.sh"
}
xml() { printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }
# A LaunchAgent's plist: LABEL, ACTION and what follows ProgramArguments
agent_plist() {
    cat <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$1</string>
    <key>ProgramArguments</key>
    <array><string>/bin/sh</string><string>$STATE/runner.sh</string><string>$2</string></array>
    <key>EnvironmentVariables</key>
    <dict>
        <key>PATH</key><string>$(xml "$PATH")</string>
        <key>BUILD_MOJO_ORG</key><string>$ORG</string>
        <key>BUILD_MOJO_VM</key><string>$VM</string>
        <key>BUILD_MOJO_VM_AWAKE</key><string>$(xml "$AWAKE")</string>
        <key>BUILD_MOJO_JIT_IDLE</key><string>$IDLE</string>
        <key>BUILD_MOJO_JOB_LIMIT</key><string>$JOB_LIMIT</string>
        <key>BUILD_MOJO_RUNNER_COUNT</key><string>$RUNNER_COUNT</string>
        <key>BUILD_MOJO_DIAG_KEEP</key><string>$DIAG_KEEP</string>
        <key>GH_CONFIG_DIR</key><string>$(xml "$GH_CONFIG_DIR")</string>
    </dict>
$3
    <key>RunAtLoad</key><true/>
    <key>StandardOutPath</key><string>$STATE/$4</string>
    <key>StandardErrorPath</key><string>$STATE/$4</string>
</dict>
</plist>
EOF
}

loop_loaded() { launchctl print "gui/$(id -u)/$AGENT" >/dev/null 2>&1; }
loop_running() { launchctl print "gui/$(id -u)/$AGENT" 2>/dev/null | grep -q '^[[:space:]]*pid = '; }

# The loop's LaunchAgent: started again whenever it exits (KeepAlive); launchd's SIGTERM has it
# delete its clone, within ExitTimeOut. tart stays in the agent's process group (no `set -m`), so if
# launchd kills the shell (SIGKILL, past ExitTimeOut) it kills tart and caffeinate with it rather
# than leave them running unseen, and the next start deletes the clone.
loop_on() {
    isolated_within 180 || die "the loop isn't started: $(not_isolated)"
    script_copy
    mkdir -p "$(dirname "$AGENT_PLIST")"
    agent_plist "$AGENT" --loop '    <key>KeepAlive</key><true/>
    <key>ExitTimeOut</key><integer>150</integer>
    <key>ProcessType</key><string>Interactive</string>' loop.log > "$AGENT_PLIST"
    launchctl bootstrap "gui/$(id -u)" "$AGENT_PLIST"
}

# The loop stopped, and anything it left in every slot, whatever its count: its clone, its runner;
# each slot then this process's, but one a --probe has, whose clone is its own.
loop_off() {
    if loop_loaded; then launchctl bootout "gui/$(id -u)/$AGENT" || true; fi
    deadline=$(($(now) + 180))
    while loop_running || { [ -f "$LOOP_PID" ] && kill -0 "$(cat "$LOOP_PID")" 2>/dev/null; }; do
        [ "$(now)" -lt "$deadline" ] || die "the loop hasn't stopped after 3 minutes"
        sleep 3
    done
    rm -f "$LOOP_PID"
    free=1 k=1
    while [ "$k" -le "$SLOTS" ]; do
        rm -f "$STATE/slot-$k.pid"
        if slot_take "$k"; then
            slot_files "$k"
            clone_down || die "the loop's clone $(cat "$CLONE" 2>/dev/null), slot $k's, couldn't be deleted (above)"
        else
            say "slot $k is held by PID $(slot_holder "$k") (a --probe?): its clone is its own to delete"
            free=
        fi
        k=$((k + 1))
    done
    slot_files 1
    # (on Fusion, not while you set it up in its window: step 3; nor while a --probe has a slot, as
    # it may be setting the golden VM up)
    if [ -n "$free" ] && ours && vm_running "$VM" && { [ "$BACKEND" = tart ] || by_hand_done; }; then golden_stop || true; fi
}

# Whether a slot of the loop's, 1 to $RUNNER_COUNT, has seen its runner online in the last 10
# minutes (more than a clone's start takes), which setting it up waits for: one is enough, as it
# takes the jobs in turn
slots_healthy() {
    k=1
    while [ "$k" -le "$RUNNER_COUNT" ]; do
        fresh "$STATE/healthy$(slot_suffix "$k")" 600 && return 0
        k=$((k + 1))
    done
    return 1
}

# Whether the loop's process for slot K runs (its PID, as it recorded it)
slot_runs() {
    sr_p=$(cat "$STATE/slot-$1.pid" 2>/dev/null) || return 1
    case $sr_p in '' | *[!0-9]*) return 1 ;; esac
    kill -0 "$sr_p" 2>/dev/null
}
# slot_health K, for --status: slot K of the loop's healthy now, its process running and its runner
# online on GitHub in the last 10 minutes (as slots_healthy sees it), or NOT, and why
slot_health() {
    sh_s=$(slot_suffix "$1")
    if slot_runs "$1" && fresh "$STATE/healthy$sh_s" 600; then
        echo "healthy: its process runs, and its runner was online in the last 10 minutes"
        return 0
    fi
    if ! slot_runs "$1" && ! loop_running; then
        echo "NOT healthy: the loop isn't running (launchctl print gui/$(id -u)/$AGENT)"
    elif ! slot_runs "$1"; then
        echo "NOT healthy: its process isn't running, though the loop is, which starts it again ($STATE/loop.log)"
    elif [ ! -f "$STATE/clone$sh_s" ]; then
        echo "NOT healthy: it has no clone ($STATE/loop$sh_s.log)"
    else
        echo "NOT healthy: its runner wasn't online in the last 10 minutes ($STATE/loop$sh_s.log)"
    fi
    return 1
}

# --- the golden VM (steps 3 to 6) ---------------------------------------------------------------
KEY=$STATE/id_ed25519
SSH_STRICT=accept-new
# SSH as admin by the script's key; the host key is known by the golden VM's name, which its clones share
vm_ssh() {
    ssh -F /dev/null -i "$KEY" -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=10 \
        -o ServerAliveInterval=30 -o UserKnownHostsFile="$STATE/known_hosts" -o HostKeyAlias="$VM" \
        -o StrictHostKeyChecking="$SSH_STRICT" "admin@$IP" "$@"
}

# SSH as admin: the script's own key, put in once with the image's password, which the VM's sshd
# then refuses (the provisioning, below)
vm_reach() {
    [ -f "$KEY" ] || ssh-keygen -q -t ed25519 -N '' -C "build-mojo mac/runner.sh" -f "$KEY"
    deadline=$(($(now) + 300))
    until nc -z -G 5 "$IP" 22 2>/dev/null; do
        [ "$(now)" -lt "$deadline" ] || die "no SSH at admin@$IP after 5 minutes"
        sleep 5
    done
    vm_ssh true 2>/dev/null && return
    askpass=$STATE/askpass
    printf '#!/bin/sh\necho admin\n' > "$askpass"
    chmod 700 "$askpass"
    SSH_ASKPASS=$askpass SSH_ASKPASS_REQUIRE=force DISPLAY=none \
        ssh -F /dev/null -o PubkeyAuthentication=no -o PreferredAuthentications=keyboard-interactive,password \
        -o NumberOfPasswordPrompts=1 -o ConnectTimeout=10 -o HostKeyAlias="$VM" \
        -o UserKnownHostsFile="$STATE/known_hosts" -o StrictHostKeyChecking=accept-new "admin@$IP" \
        'mkdir -p ~/.ssh && chmod 700 ~/.ssh && cat >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys' \
        < "$KEY.pub"
    rm -f "$askpass"
    vm_ssh true || die "admin@$IP doesn't take the script's key, $KEY (and, once set up, no password)"
    # passwordless sudo for admin, which the provisioning needs, as Cirrus Labs' templates set it (a
    # VM made from Apple's installer, on Intel, has none): written by a script of admin's, run by
    # sudo with the password admin on its stdin
    vm_ssh 'sudo -n true' < /dev/null 2>/dev/null && return
    # shellcheck disable=SC2016 # expanded in the VM
    printf '%s\n' 'f=/etc/sudoers.d/admin-nopasswd' \
        'mkdir -p /etc/sudoers.d && echo "admin ALL=(ALL) NOPASSWD: ALL" > "$f.new" && chmod 440 "$f.new" &&' \
        '    visudo -c -q -f "$f.new" && mv "$f.new" "$f"' |
        vm_ssh 'umask 077; cat > "$HOME/.build-mojo-sudo.sh"' || die "admin@$IP: the sudo setting didn't reach it"
    # shellcheck disable=SC2016 # expanded in the VM
    printf 'admin\n' | vm_ssh 'sudo -S -p "" sh "$HOME/.build-mojo-sudo.sh"; rc=$?; rm -f "$HOME/.build-mojo-sudo.sh"; exit $rc' ||
        die "admin's sudo in the VM didn't take the password admin, or visudo refused (above)"
    vm_ssh 'sudo -n true' < /dev/null || die "admin's sudo in the VM still asks for a password"
}

# What runs in the golden VM, as admin, after the values the host gives it (a function, not a
# $(...): macOS's /bin/sh, bash 3.2, misreads quotes in a here-document inside one)
guest_script() {
    cat <<'GUEST_EOF'
set -eu
rm -f "$0"
say() { echo "mac/runner.sh, in the VM: $*" >&2; }
die() { say "$*"; exit 1; }
fetch() {
    if ! got=$(curl -fsSL --retry 3 --connect-timeout 20 -w '%{url_effective}' -o "$2" "$1"); then
        host=$(printf '%s\n' "${got:-$1}" | sed -n 's|^[a-z]*://\([^/:]*\).*|\1|p')
        die "the download of $1 failed at $host (curl, above)"
    fi
    sum=$(shasum -a 256 "$2" | cut -d' ' -f1)
    [ "$sum" = "$3" ] || die "$1: SHA-256 $sum, not the pinned $3"
}
PATH=$HOME/.cargo/bin:/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin
export PATH
[ "$(uname -m)" = "$ARCH" ] || die "the VM is $(uname -m), not $ARCH"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
# What changed, said at the end
CHANGED=
changed() { CHANGED="$CHANGED $*"; }
# put FILE NEW: NEW over FILE when they differ
put() { if ! cmp -s "$2" "$1"; then cp "$2" "$1"; changed "${1##*/}"; fi; }

# macOS 26, SIP off (exit 3: the host says how), admin logging in by itself
v=$(sw_vers -productVersion)
[ "${v%%.*}" = 26 ] || die "macOS $v, not 26"
csrutil status | grep -q disabled || exit 3
if [ "$(defaults read /Library/Preferences/com.apple.loginwindow autoLoginUser 2>/dev/null)" != admin ]; then
    # as Cirrus Labs' vanilla template does it: the password admin, obscured, in kcpassword
    echo '00000000: 1ced 3f4a bcbc ba2c caca 4e82' | sudo xxd -r - /etc/kcpassword
    sudo defaults write /Library/Preferences/com.apple.loginwindow autoLoginUser admin
    changed auto-login
    say "admin logs in by itself from the next start"
fi

# SSH by the host's key alone, now that it's in (this runs by it): no password or keyboard-interactive
# login, which would take the image's documented admin/admin from anyone who reaches the VM. sshd
# takes the first value it reads of each, and this file comes before macOS's own in
# sshd_config.d; it starts per connection, so the next one reads it.
conf=/etc/ssh/sshd_config.d/000-build-mojo.conf
printf '%s\n' "# Written by mac/runner.sh (github.com/MojoKata/build-mojo): SSH by key alone" \
    'PasswordAuthentication no' 'KbdInteractiveAuthentication no' > "$TMP/sshd.conf"
if ! sudo cmp -s "$TMP/sshd.conf" "$conf"; then
    sudo install -m 644 -o root -g wheel "$TMP/sshd.conf" "$conf"
    sudo /usr/sbin/sshd -t || { sudo rm -f "$conf"; die "sshd doesn't take $conf (above)"; }
fi
# What sshd says it would do, as a note: the Mac checks what it really offers once this ends
# (key_only), since on a VM made from Apple's installer sshd -T said "yes" while a password was
# already refused (Dec 24)
sshd_now=$(sudo /usr/sbin/sshd -T 2>&1 | grep -i -e '^passwordauthentication' -e '^kbdinteractiveauthentication' | tr '\n' ' ')
say "sshd -T: ${sshd_now:-nothing}"

# What Cirrus Labs' templates set, and a VM made from Apple's installer (on Intel) doesn't: FileVault
# off (else no auto-login), and the VM never asleep, its screen never locked
fdesetup status | grep -q 'FileVault is Off' ||
    die "FileVault is on in the VM, which keeps admin from logging in by itself: turn it off (System Settings > Privacy & Security)"
if ! pmset -g | awk '$1 == "sleep" || $1 == "displaysleep" { if ($2 != 0) bad = 1 } END { exit bad }'; then
    sudo pmset -a sleep 0 displaysleep 0
    changed sleep
fi
if [ "$(defaults -currentHost read com.apple.screensaver idleTime 2>/dev/null)" != 0 ]; then
    defaults -currentHost write com.apple.screensaver idleTime 0
    changed screensaver
fi
if ! sysadminctl -screenLock status 2>&1 | grep -q off; then
    sysadminctl -screenLock off -password admin 2>/dev/null || say "the screen lock couldn't be turned off"
    changed screen-lock
fi
# UTC, as GitHub's runners keep it, so a test that reads the time of day reads it the same
if [ "$(sudo systemsetup -gettimezone 2>/dev/null)" != "Time Zone: UTC" ]; then
    sudo systemsetup -settimezone UTC >/dev/null 2>&1 || say "the time zone couldn't be set to UTC"
    changed timezone
fi
# No updates behind the script's back: what a clone runs is the golden VM as it was set up
if softwareupdate --schedule 2>/dev/null | grep -q 'is on'; then
    sudo softwareupdate --schedule off >/dev/null 2>&1 || say "automatic updates couldn't be turned off"
    changed updates
fi

# On Fusion, the VM on its host-only network with the route and DNS its DHCP gives (the host's
# LaunchDaemon writes them in): the Mac's side, which NATs it and sends its DNS on. A network
# service of the VM's of its own (a manual address, a router) wouldn't follow the network
if [ -n "$GW" ]; then
    r=$(route -n get default 2>/dev/null | awk '$1 == "gateway:" { print $2; exit }')
    [ "$r" = "$GW" ] || die "the VM's default route is via ${r:-nothing}, not $GW, the Mac's side of Fusion's host-only network: its network service should be by DHCP (System Settings > Network > Ethernet > Details > TCP/IP), which gives it"
    curl -fsS -o /dev/null --max-time 20 https://api.github.com/zen ||
        die "the VM doesn't reach GitHub (api.github.com) by the Mac's NAT: sudo pfctl -a com.apple/build-mojo -s nat, and sysctl net.inet.ip.forwarding, on the Mac"
    say "on the Mac's NAT, by $GW"
fi

# The disk grown to what the VM has (Cirrus Labs' Packer plugin does the same over SSH)
store=$(diskutil info / | sed -n 's/^ *APFS Physical Store: *//p')
if [ -n "$store" ]; then
    yes | sudo diskutil repairDisk "${store%s*}" >/dev/null 2>&1 || true
    sudo diskutil apfs resizeContainer "$store" 0 >/dev/null 2>&1 ||
        say "the disk's container didn't grow: fine on a VM made from Apple's installer, whose container fills its disk; on Tart, its FAQ's 'Disk resizing' says how by hand"
fi
say "free on /: $(df -g / | awk 'NR == 2 { print $4 }') GB"

# What the jobs use beyond the image's own: jq, a Python with venv (3.11 or later, for the
# packaging's Pillow), the command line tools' compiler, git. Cirrus Labs' image has them all; a VM
# made from Apple's installer gets the command line tools from Apple's software update (signed by
# Apple, not pinned: as Homebrew's installer gets them) and python.org's Python, pinned
if ! xcrun --find clang >/dev/null 2>&1; then
    say "the command line tools, from Apple's software update"
    clt=/tmp/.com.apple.dt.CommandLineTools.installondemand.in-progress
    sudo touch "$clt"
    # Apple's list can take minutes and says nothing meanwhile: a line each minute while it's asked
    softwareupdate -l > "$TMP/updates" 2>/dev/null &
    asked=$! m=0
    while kill -0 "$asked" 2>/dev/null; do
        sleep 5
        m=$((m + 5))
        [ $((m % 60)) -ne 0 ] || say "still asking Apple's software update, $((m / 60)) min"
    done
    wait "$asked" || true
    label=$(sed -n 's/^[* ]*Label: *\(Command Line Tools.*\)$/\1/p' "$TMP/updates" | sort -V | tail -n 1)
    if [ -z "$label" ]; then sudo rm -f "$clt"; die "Apple's software update offers no command line tools (xcode-select --install, in the VM's window)"; fi
    say "installing $label (softwareupdate's progress below)"
    sudo softwareupdate -i "$label" >&2 || { sudo rm -f "$clt"; die "softwareupdate -i '$label' failed (above)"; }
    sudo rm -f "$clt"
    changed command-line-tools
fi
xcrun --find clang >/dev/null 2>&1 || die "no command line tools (xcode-select --install)"
if ! python3 -c 'import sys, venv; sys.exit(sys.version_info < (3, 11))' 2>/dev/null; then
    say "python.org's Python $PYTHON_VERSION, as $(command -v python3 || echo none) isn't 3.11 or later"
    fetch "https://www.python.org/ftp/python/$PYTHON_VERSION/python-$PYTHON_VERSION-macos11.pkg" \
        "$TMP/python.pkg" "$PYTHON_SHA256"
    sudo installer -pkg "$TMP/python.pkg" -target / >/dev/null || die "python.org's installer failed (above)"
    hash -r
    changed python
fi
for t in jq git python3; do command -v "$t" >/dev/null || die "no $t in the image"; done
python3 -c 'import sys, venv; sys.exit(sys.version_info < (3, 11))' ||
    die "$(command -v python3) is $(python3 --version 2>&1): the packaging needs 3.11 or later"

# rustup-init, the pinned release checked by its SHA-256, fetched once for whoever installs rustup
rustup_init() {
    [ -x "$TMP/rustup-init" ] && return
    fetch "https://static.rust-lang.org/rustup/archive/$RUSTUP_VERSION/$RUSTUP_TRIPLE/rustup-init" \
        "$TMP/rustup-init" "$RUSTUP_SHA256"
    chmod +x "$TMP/rustup-init"
}

# rustup, with no toolchain of its own: the projects' are below, and a job whose rust-toolchain.toml
# names another installs that one itself
if ! command -v rustup >/dev/null; then
    rustup_init
    "$TMP/rustup-init" -y --no-modify-path --default-toolchain none --profile minimal >/dev/null
fi

# The projects' crates are built as BUILD_USER, a user of the VM's own with no sudo and in no admin
# group, hidden, with no password and no shell (/usr/bin/false: sudo runs its builds directly),
# made by dscl, which needs nothing but admin's sudo, over SSH, headless (sysadminctl -addUser wants
# a password and may ask for a secure token's). Its home, BUILD_HOME, holds its own rustup, its own
# copy of each project's toolchain, and what cargo builds; it can write nothing of admin's (checked)
# or the system's, so a crate's build scripts change nothing that the jobs or the guard use. Only the binaries it built are copied out, by admin.
# as_build COMMAND...: COMMAND as the build user, in its home (so no tool of its finds a folder it
# can't read as its own), with nothing of admin's environment
as_build() {
    (cd "$BUILD_HOME" && sudo -u "$BUILD_USER" -H /usr/bin/env -i HOME="$BUILD_HOME" TMPDIR="$BUILD_HOME/tmp" \
        PATH="$BUILD_HOME/.cargo/bin:$BUILD_PATH" "$@")
}
# as_build_can SHELL-COMMAND ARG...: whether the build user can do it (the checks below)
as_build_can() { c=$1; shift; as_build /bin/sh -c "$c" build-mojo-check "$@" < /dev/null > /dev/null 2>&1; }
build_user() {
    [ -z "$BUILT_USER" ] || return 0
    if ! id "$BUILD_USER" >/dev/null 2>&1; then
        # a UID and GID free for both, under 500 (hidden, as macOS's own service users are)
        u=451
        while dscl . -list /Users UniqueID | awk '{ print $2 }' | grep -qx "$u" ||
            dscl . -list /Groups PrimaryGroupID | awk '{ print $2 }' | grep -qx "$u"; do
            u=$((u + 1))
            [ "$u" -lt 500 ] || die "no UID and GID free from 451 to 499 for the build user $BUILD_USER"
        done
        say "the build user $BUILD_USER (UID $u, no sudo, no admin), for the projects' crates"
        sudo dscl . -create "/Groups/$BUILD_USER"
        sudo dscl . -create "/Groups/$BUILD_USER" PrimaryGroupID "$u"
        sudo dscl . -create "/Groups/$BUILD_USER" Password '*'
        sudo dscl . -create "/Users/$BUILD_USER"
        sudo dscl . -create "/Users/$BUILD_USER" UniqueID "$u"
        sudo dscl . -create "/Users/$BUILD_USER" PrimaryGroupID "$u"
        sudo dscl . -create "/Users/$BUILD_USER" UserShell /usr/bin/false
        sudo dscl . -create "/Users/$BUILD_USER" NFSHomeDirectory "$BUILD_HOME"
        sudo dscl . -create "/Users/$BUILD_USER" RealName "build-mojo's crate builds"
        sudo dscl . -create "/Users/$BUILD_USER" Password '*'
        sudo dscl . -create "/Users/$BUILD_USER" IsHidden 1
        changed build-user
    fi
    # its home, its own, readable by admin (who copies the binaries out)
    sudo mkdir -p "$BUILD_HOME"
    sudo chown "$BUILD_USER:$BUILD_USER" "$BUILD_HOME"
    sudo chmod 755 "$BUILD_HOME"
    # never an admin, never with sudo, and writing nothing of admin's
    ! dseditgroup -o checkmember -m "$BUILD_USER" admin >/dev/null 2>&1 ||
        die "the build user $BUILD_USER is in the admin group: it mustn't be (sudo dseditgroup -o edit -d $BUILD_USER -t user admin)"
    ! as_build_can 'sudo -n true' || die "the build user $BUILD_USER has sudo: it mustn't (sudoers)"
    for w in "$HOME" "$HOME/.cargo" "$HOME/.cargo/bin" "$HOME/.rustup"; do
        ! as_build_can '[ -w "$1" ]' "$w" || die "the build user $BUILD_USER can write $w, admin's: it mustn't"
    done
    as_build mkdir -p "$BUILD_HOME/tmp" "$BUILD_HOME/needs" "$BUILD_HOME/root"
    # its own rustup, from the same pinned rustup-init
    if ! as_build_can 'command -v rustup'; then
        rustup_init
        as_build /bin/sh -c 'cat > "$1" && chmod 755 "$1"' sh "$BUILD_HOME/rustup-init" < "$TMP/rustup-init"
        as_build "$BUILD_HOME/rustup-init" -y --no-modify-path --default-toolchain none --profile minimal >/dev/null
        as_build rm -f "$BUILD_HOME/rustup-init"
    fi
    BUILT_USER=1
}
BUILT_USER=

# The crates' binaries copied into ~/.cargo/bin, each recorded (CRATES: "BINARY CRATE VERSION"), so
# a later setting up knows its own copies. shadows BINARY CRATE: the command of that name already on
# the jobs' PATH (this PATH), other than a copy of the same crate's, or a failure when there's none
CRATES=$HOME/.build-mojo-crates
shadows() {
    s_ifs=$IFS
    IFS=:
    for s_dir in $PATH; do
        IFS=$s_ifs
        [ -e "$s_dir/$1" ] || continue
        if [ "$s_dir" = "$HOME/.cargo/bin" ] &&
            awk -v b="$1" -v c="$2" '$1 == b && $2 == c { f = 1 } END { exit !f }' "$CRATES" 2>/dev/null; then
            continue
        fi
        echo "$s_dir/$1"
        return 0
    done
    IFS=$s_ifs
    return 1
}

# What the projects' jobs need (their .build-mojo/project.json, which the host read), when the host
# says the golden VM doesn't have it yet (NEEDS): for each project, its toolchain file in a folder of
# its own, where admin's rustup reads it itself (its channel, components and profile) and installs
# that toolchain for the jobs, kept at the pinned rustup (--no-self-update); then each crate it
# lists, built by the build user's rustup from the same file (cargo install --locked, into a root of
# its own), and only its binaries copied into admin's ~/.cargo/bin, on the jobs' PATH (below), once
# none shadows a command already there
if [ -n "$NEEDS" ]; then
    mkdir "$TMP/needs"
    needs_text "$TMP/needs"
    for d in "$TMP/needs"/*; do
        [ -d "$d" ] || continue
        p=${d##*/}
        tf=
        for t in rust-toolchain.toml rust-toolchain; do
            [ -f "$d/$t" ] || continue
            tf=$t
            say "$p's toolchain, as its $t names it (rustup toolchain install)"
            (cd "$d" && rustup toolchain install --no-self-update) < /dev/null >&2 ||
                die "rustup toolchain install, by $p's $t, failed (above)"
        done
        [ -f "$d/cargo-install" ] || continue
        build_user
        bd=$BUILD_HOME/needs/$p
        as_build rm -rf "$bd"
        as_build mkdir -p "$bd"
        as_build /bin/sh -c 'cat > "$1"' sh "$bd/$tf" < "$d/$tf"
        say "$p's toolchain for its crates, as the build user $BUILD_USER"
        as_build /bin/sh -c 'cd "$1" && rustup toolchain install --no-self-update' sh "$bd" < /dev/null >&2 ||
            die "rustup toolchain install, as the build user $BUILD_USER, by $p's $tf, failed (above)"
        while read -r c v; do
            [ -n "$c" ] || continue
            r=$BUILD_HOME/root/$c
            say "$p's $c $v (cargo install --locked, as the build user $BUILD_USER)"
            as_build rm -rf "$r"
            as_build /bin/sh -c 'cd "$1" && shift && exec "$@"' sh "$bd" \
                cargo install --locked "$c" --version "$v" --root "$r" < /dev/null >&2 ||
                die "cargo install --locked $c --version $v, for $p, as the build user $BUILD_USER, failed (above)"
            bins=
            for f in "$r"/bin/*; do
                [ -e "$f" ] || [ -L "$f" ] || continue
                b=${f##*/}
                case $b in
                    '' | .* | *[!A-Za-z0-9._+-]*) die "$p's crate $c $v has a binary '$b', which isn't a command's name" ;;
                esac
                [ -f "$f" ] && [ ! -L "$f" ] || die "$p's crate $c $v has a binary $b that isn't a file of its own (a link?)"
                if s=$(shadows "$b" "$c"); then
                    die "$p's crate $c $v has a binary $b, which would shadow $s on the jobs' PATH: the setting up stops (rename it, or take the crate out of $p's .build-mojo/project.json)"
                fi
                bins="$bins $b"
            done
            [ -n "$bins" ] || die "$p's crate $c $v installed no binary ($r/bin)"
            mkdir -p "$HOME/.cargo/bin"
            for b in $bins; do
                cp "$r/bin/$b" "$HOME/.cargo/bin/.$b.build-mojo"
                chmod 755 "$HOME/.cargo/bin/.$b.build-mojo"
                mv -f "$HOME/.cargo/bin/.$b.build-mojo" "$HOME/.cargo/bin/$b"
            done
            { awk -v c="$c" '$2 != c' "$CRATES" 2>/dev/null || true
              for b in $bins; do echo "$b $c $v"; done; } > "$TMP/crates"
            cp "$TMP/crates" "$CRATES"
            say "$p's $c $v: in ~/.cargo/bin,$bins"
        done < "$d/cargo-install"
    done
    changed needs
fi

# GitHub's runner, with no runner registered: each clone gets its own, for one job
ROOT=$HOME/build-mojo-runner
if [ ! -x "$ROOT/config.sh" ]; then
    fetch "https://github.com/actions/runner/releases/download/v$RUNNER_VERSION/actions-runner-osx-$RUNNER_ARCH-$RUNNER_VERSION.tar.gz" \
        "$TMP/runner.tar.gz" "$RUNNER_SHA256"
    mkdir -p "$ROOT"
    tar -xzf "$TMP/runner.tar.gz" -C "$ROOT"
    changed runner
fi
cd "$ROOT"
rm -rf .runner .credentials .credentials_rsaparams _work _diag "$HOME/.build-mojo-jitconfig" \
    "$HOME/.build-mojo-jitconfig.new" "$HOME/.build-mojo-jit-done"
echo "$PATH" > "$TMP/path"
put .path "$TMP/path"

# The guard: the job-started hook (docs.github.com, "Running scripts before or after a job"), the
# routing action's rule (route.sh, as the host has it) for this Mac, with the projects files the host
# has: a nonzero exit fails the job before it starts
route_text > "$TMP/route"
put build-mojo-route.sh "$TMP/route"
mkdir "$TMP/projects"
projects_text "$TMP/projects"
if ! diff -r "$TMP/projects" build-mojo-projects >/dev/null 2>&1; then
    rm -rf build-mojo-projects
    cp -R "$TMP/projects" build-mojo-projects
    changed projects
fi
cat > "$TMP/guard" <<EOF
#!/bin/sh
# Written by mac/runner.sh (github.com/MojoKata/build-mojo): this Mac's ($MAC_NAME) runner runs only
# the jobs that build-mojo's routing rule (build-mojo-route.sh) admits for the projects files in
# build-mojo-projects: a project's that lists this Mac, of its workflow and its jobs, by its trusted
# logins. A nonzero exit fails the job before it starts.
MAC_NAME='$MAC_NAME'
PROJECTS='$ROOT/build-mojo-projects'
export MAC_NAME PROJECTS
exec /bin/sh '$ROOT/build-mojo-route.sh' guard
EOF
put build-mojo-guard.sh "$TMP/guard"
chmod 755 build-mojo-guard.sh
touch .env
grep -v -e '^ACTIONS_RUNNER_HOOK_JOB_STARTED=' -e '^PATH=' .env > "$TMP/env" || true
echo "ACTIONS_RUNNER_HOOK_JOB_STARTED=$ROOT/build-mojo-guard.sh" >> "$TMP/env"
# The jobs' PATH, ~/.cargo/bin first (rustup, cargo and the projects' crates): the just-in-time
# runner's run.sh reads no .path (only the runner's service, runsvc.sh, does), but its listener sets
# each line of .env in its environment, which every job's steps inherit
echo "PATH=$PATH" >> "$TMP/env"
put .env "$TMP/env"

# In a clone, the runner for one job: at admin's login, a LaunchAgent in that GUI session (the
# runner's own svc.sh writes one too, but with a new security session; this one stays in the
# login's) waits for the just-in-time configuration the host puts in, then runs the runner with it
# (actions/runner's run.sh --jitconfig), which takes one job and exits. In the golden VM itself it
# waits for nothing, as the host puts none there.
cat > "$TMP/jit" <<'JIT_EOF'
#!/bin/bash
# Written by mac/runner.sh (github.com/MojoKata/build-mojo): the runner for one job, by the
# just-in-time configuration the host puts in ~/.build-mojo-jitconfig; ~/.build-mojo-jit-done once it has
# exited
cd "$(dirname "$0")" || exit 1
f=$HOME/.build-mojo-jitconfig
until [ -s "$f" ]; do sleep 2; done
jit=$(cat "$f")
rm -f "$f"
./run.sh --jitconfig "$jit"
echo "$?" > "$HOME/.build-mojo-jit-done"
JIT_EOF
put build-mojo-jit.sh "$TMP/jit"
chmod 755 build-mojo-jit.sh
mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs/build-mojo-runner"
cat > "$TMP/runner.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>com.mojokata.build-mojo.vm.runner</string>
    <key>ProgramArguments</key><array><string>/bin/bash</string><string>$ROOT/build-mojo-jit.sh</string></array>
    <key>WorkingDirectory</key><string>$ROOT</string>
    <key>RunAtLoad</key><true/>
    <key>LimitLoadToSessionType</key><string>Aqua</string>
    <key>ProcessType</key><string>Interactive</string>
    <key>StandardOutPath</key><string>$HOME/Library/Logs/build-mojo-runner/stdout.log</string>
    <key>StandardErrorPath</key><string>$HOME/Library/Logs/build-mojo-runner/stderr.log</string>
</dict>
</plist>
EOF
put "$HOME/Library/LaunchAgents/com.mojokata.build-mojo.vm.runner.plist" "$TMP/runner.plist"

# The screen at DISPLAY_SIZE at each login, where VMware Tools is in the VM (Fusion's): macOS has no
# VMware display driver, so it keeps the firmware's 1024 x 768 and offers nothing larger, but Tools'
# vmware-resolutionSet asks the VM's display for the size itself (Dec 24). Tart sets it from outside.
set_res="/Library/Application Support/VMware Tools/vmware-resolutionSet"
if [ -x "$set_res" ]; then
    # At login, Tools' own services may not be up yet, and the screen may come up at what macOS kept
    # (1680 x 1050 on the owner's clone, Dec 24): asked again until the screen is at it, for 2 minutes
    cat > "$TMP/display" <<EOF
#!/bin/sh
# Written by mac/runner.sh (github.com/MojoKata/build-mojo): the screen at $DISPLAY_SIZE, at login
i=0
while [ "\$i" -lt 60 ]; do
    "$set_res" ${DISPLAY_SIZE%x*} ${DISPLAY_SIZE#*x} >/dev/null 2>&1
    sleep 2
    system_profiler SPDisplaysDataType 2>/dev/null | grep -q "Resolution: ${DISPLAY_SIZE%x*} x ${DISPLAY_SIZE#*x}" && exit 0
    i=\$((i + 1))
done
exit 1
EOF
    put build-mojo-display.sh "$TMP/display"
    chmod 755 build-mojo-display.sh
    cat > "$TMP/display.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>com.mojokata.build-mojo.vm.display</string>
    <key>ProgramArguments</key><array><string>/bin/sh</string><string>$ROOT/build-mojo-display.sh</string></array>
    <key>RunAtLoad</key><true/>
    <key>LimitLoadToSessionType</key><string>Aqua</string>
</dict>
</plist>
EOF
    put "$HOME/Library/LaunchAgents/com.mojokata.build-mojo.vm.display.plist" "$TMP/display.plist"
    say "the screen at $DISPLAY_SIZE at each login (VMware Tools' vmware-resolutionSet)"
fi

# The grants, as Cirrus Labs' update-tcc-database.sh and GitHub's configure-tccdb-macos.sh write
# theirs: to the shell the jobs run (and the LaunchAgent's program), the runner's programs and
# osascript, by path
node=$ROOT/externals/$(sed -n 's/^nodever="\(.*\)"/\1/p' bin/runsvc.sh)/bin/node
clients="/bin/bash $node $ROOT/bin/Runner.Listener $ROOT/bin/Runner.Worker /usr/bin/osascript"
sql=$TMP/grants.sql
for c in $clients; do
    for s in Accessibility ScreenCapture PostEvent; do
        echo "INSERT OR REPLACE INTO access (service, client_type, client, auth_value, auth_reason, auth_version, indirect_object_identifier_type, indirect_object_identifier) VALUES ('kTCCService$s', 1, '$c', 2, 0, 1, NULL, 'UNUSED');"
    done
    for a in com.apple.systemevents com.apple.finder com.apple.TextEdit; do
        echo "INSERT OR REPLACE INTO access (service, client_type, client, auth_value, auth_reason, auth_version, indirect_object_identifier_type, indirect_object_identifier) VALUES ('kTCCServiceAppleEvents', 1, '$c', 2, 0, 1, 0, '$a');"
    done
done > "$sql"
grants() {
    for db in "/Library/Application Support/com.apple.TCC/TCC.db" "$HOME/Library/Application Support/com.apple.TCC/TCC.db"; do
        sudo sqlite3 "$db" "SELECT service, client, auth_value, indirect_object_identifier FROM access ORDER BY 1, 2, 4" 2>/dev/null || true
    done
}
grants > "$TMP/grants.before"
for db in "/Library/Application Support/com.apple.TCC/TCC.db" "$HOME/Library/Application Support/com.apple.TCC/TCC.db"; do
    # shellcheck disable=SC2024 # the SQL is admin's own file; only sqlite3 needs root
    sudo sqlite3 "$db" < "$sql" || die "the grants couldn't be written to $db"
done
grants | cmp -s - "$TMP/grants.before" || changed grants
# macOS 15 and later also ask again, now and then, before a screen capture outside ScreenCaptureKit's
# picker; GitHub's image puts that off for its agent, by the responsible program's path
approvals="$HOME/Library/Group Containers/group.com.apple.replayd/ScreenCaptureApprovals.plist"
mkdir -p "$(dirname "$approvals")" 2>/dev/null || true
before=$(defaults read "$approvals" 2>/dev/null || true)
for c in $clients; do
    defaults write "$approvals" "$c" -date "3024-01-01 00:00:00 +0000" 2>/dev/null ||
        { say "couldn't put off macOS's screen capture reminder for $c"; break; }
done
[ "$(defaults read "$approvals" 2>/dev/null || true)" = "$before" ] || changed screen-capture
say "Accessibility, Screen Recording and Apple Events granted"
if [ -n "$CHANGED" ]; then say "changed:$CHANGED"; else say "nothing changed"; fi
GUEST_EOF
}

# What the provisioning gets from the host before its script (guest_script): this Mac's name, the
# routing action's rule (route_text) and the checkout's projects files (projects_text DIR writes
# them in DIR), each as it is here, for the guard
guest_payload() {
    printf "MAC_NAME='%s'\n" "$MAC_NAME"
    echo 'route_text() {'
    echo "cat <<'BUILD_MOJO_ROUTE_EOF'"
    cat "$ROUTE"
    echo 'BUILD_MOJO_ROUTE_EOF'
    echo '}'
    echo 'projects_text() {'
    echo ':'
    for f in "$PROJECTS"/*.json; do
        echo "cat > \"\$1/${f##*/}\" <<'BUILD_MOJO_PROJECT_EOF'"
        cat "$f"
        [ -z "$(tail -c 1 "$f")" ] || echo
        echo 'BUILD_MOJO_PROJECT_EOF'
    done
    echo '}'
    needs_payload "$NEEDS_BAKE"
}

# needs_payload [WANT]: the projects' needs as needs_get read them (NEEDS_DIR), for the VM: NEEDS,
# WANT, and needs_text DIR, which writes each project's folder in DIR (its toolchain file, its
# cargo-install) when WANT is set, else nothing. Each file single-quoted whole, as a toolchain file
# is another repository's text: no line of it can end a here-document.
needs_payload() {
    printf "NEEDS='%s'\n" "${1:-}"
    echo 'needs_text() {'
    echo ':'
    if [ -n "${1:-}" ] && [ -n "$NEEDS_DIR" ]; then
        for d in "$NEEDS_DIR"/*; do
            [ -d "$d" ] || continue
            echo "mkdir -p \"\$1/${d##*/}\""
            for f in "$d"/*; do
                [ -f "$f" ] || continue
                printf "printf '%%s' '"
                sed "s/'/'\\\\''/g" "$f"
                printf "' > \"\$1/%s/%s\"\n" "${d##*/}" "${f##*/}"
            done
        done
    fi
    echo '}'
}

# guest_run: the script on stdin run in the VM as admin, after the values the host gives it; its
# exit status. Run from a file, not from its stdin, which a command in it could read; whole (its last
# line there), else not at all. The script deletes the file as it starts, and the shell around it on
# every way out, a signal or a dropped connection's SIGHUP included.
guest_run() {
    rc=0
    # shellcheck disable=SC2016 # expanded in the VM
    {
        printf "ARCH='%s' DISPLAY_SIZE='%s' GW='%s'\n" "$ARCH" "$DISPLAY_SIZE" "$GUEST_GW"
        printf "RUNNER_VERSION='%s' RUNNER_ARCH='%s' RUNNER_SHA256='%s'\n" "$RUNNER_VERSION" "$RUNNER_ARCH" "$RUNNER_SHA256"
        printf "RUSTUP_VERSION='%s' RUSTUP_TRIPLE='%s' RUSTUP_SHA256='%s'\n" "$RUSTUP_VERSION" "$RUSTUP_TRIPLE" "$RUSTUP_SHA256"
        printf "BUILD_USER='%s' BUILD_HOME='%s' BUILD_PATH='%s'\n" "$BUILD_USER" "$BUILD_HOME" "$BUILD_PATH"
        printf "PYTHON_VERSION='%s' PYTHON_SHA256='%s'\n" "$PYTHON_VERSION" "$PYTHON_SHA256"
        cat
        echo '# build-mojo-provision: the end'
    } | vm_ssh 'umask 077; f=$HOME/.build-mojo-provision.sh; trap "rm -f $f" EXIT; trap "rm -f $f; exit 129" HUP INT TERM PIPE
            cat > "$f" && tail -n 1 "$f" | grep -qx "# build-mojo-provision: the end" && sh "$f" < /dev/null; rc=$?
            rm -f "$f"; exit $rc' || rc=$?
    return "$rc"
}

# Whether the VM's sshd offers its key alone: asked without a key, it must refuse with publickey as the
# only method left, not password or keyboard-interactive
key_only() {
    out=$(ssh -F /dev/null -o BatchMode=yes -o PubkeyAuthentication=no \
        -o PreferredAuthentications=password,keyboard-interactive -o ConnectTimeout=10 \
        -o UserKnownHostsFile="$STATE/known_hosts" -o HostKeyAlias="$VM" -o StrictHostKeyChecking=yes \
        "admin@$IP" true 2>&1) && return 1
    case $out in *"Permission denied (publickey)"*) return 0 ;; *) return 1 ;; esac
}

# The route the golden VM must have, on Fusion: the gateway of its host-only network (the network,
# above); none on Tart
GUEST_GW=
provision() {
    if [ "$BACKEND" = fusion ]; then
        GUEST_GW=$(pf_program | sh -s expect | sed -n 's/^gateway //p')
        dotted "$GUEST_GW" || die "Fusion's host-only network $VNET: $(pf_program | sh -s expect)"
    fi
    rc=0
    { guest_payload; guest_script; } | guest_run || rc=$?
    case $rc in
        0) key_only || die "the golden VM's sshd still offers a password or keyboard-interactive login, with /etc/ssh/sshd_config.d/000-build-mojo.conf in place: does /etc/ssh/sshd_config Include sshd_config.d?"
            say "SSH takes the host's key alone" ;;
        3) if [ "$BACKEND" = fusion ]; then
                cat >&2 <<EOF
mac/runner.sh: SIP is on in the golden VM, so the grants can't be written: its csrutil disable, at
  the installer (step 3, by hand), didn't take. Start again: mac/runner.sh --remove, then
  mac/runner.sh --probe, and at the installer's first screen: Utilities > Terminal, csrutil disable.
EOF
            else
                cat >&2 <<EOF
mac/runner.sh: SIP is on in the golden VM, so the grants can't be written. Turn it off once, by hand,
  once this has shut the VM down:
    $TART run --recovery $VM
  In its window: Options, Continue; Utilities > Terminal; type   csrutil disable   then y, and the
  password admin; then   halt. Then run mac/runner.sh again.
EOF
            fi
            exit 1 ;;
        *) die "the golden VM's provisioning failed (above)" ;;
    esac
}

# The golden VM (step 3): Tart's cloned from the image, Fusion's made from Apple's installer
golden_make() {
    if [ "$BACKEND" = fusion ]; then golden_make_fusion; else golden_make_tart; fi
}

# Tart's: cloned from the image, unless it's there
golden_make_tart() {
    if ! vm_exists "$VM"; then
        say "the golden VM $VM, from $IMAGE (about 27 GB to download, unless Tart has it)"
        mkdir -p "$STATE"
        # a new VM: none of what the projects' jobs need is in it yet
        rm -f "$STATE/known_hosts" "$NEEDS_RECORD"
        # the image is the script's to delete (--remove) only if it pulls it now
        pulled=
        if list=$("$TART" list --source oci --format json 2>/dev/null) &&
            [ "$(printf '%s' "$list" | jq -r --arg i "$IMAGE" 'any(.[]; .Name == $i)')" = false ]; then
            pulled=yes
        fi
        # set, even empty, it keeps tart from pruning other images from its cache for room
        TART_NO_AUTO_PRUNE='' "$TART" clone "$IMAGE" "$VM" ||
            die "tart clone failed (above): the image comes from ghcr.io"
        echo "$VM" > "$OWNED"
        if [ -n "$pulled" ]; then echo "$IMAGE" > "$STATE/image"; fi
    fi
    "$TART" set "$VM" --cpu "$CPUS" --memory "$MEMORY" --display "$DISPLAY_SIZE"
    now_gb=$("$TART" get "$VM" --format json | jq -r '.Disk | tostring | split(".")[0]')
    if [ "$DISK" -gt "$now_gb" ]; then "$TART" set "$VM" --disk-size "$DISK"; fi
}

# Fusion's install image, from Apple's installer: made once, deleted once the golden VM is ready.
# createinstallmedia writes the installer to a disk image of the script's, which becomes a CD's
# image, as Fusion boots it.
fusion_iso() {
    [ -f "$ISO" ] && return
    media=$INSTALLER/Contents/Resources/createinstallmedia
    [ -x "$media" ] ||
        die "no macOS installer at $INSTALLER: in Terminal,   softwareupdate --list-full-installers   lists Apple's, and   softwareupdate --fetch-full-installer --full-installer-version 26.x   (the newest 26 it lists) puts Install macOS Tahoe.app in /Applications (BUILD_MOJO_MACOS_INSTALLER names another)"
    # The installer's apparent size (du -A), not the blocks it takes: APFS keeps some of its files
    # compressed or cloned, so its blocks undercount what createinstallmedia copies. 4 GB more for
    # HFS+'s own and the boot files createinstallmedia adds: on Tahoe 26, 2 GB over the blocks fell
    # 25.1 MB short (Dec 23). The CD image it becomes is the volume's full size, deleted once the
    # golden VM is ready.
    mb=$(($(du -skA "$INSTALLER" | cut -f1) / 1024 + 4096))
    say "the install image, from $INSTALLER: about $((mb / 1024)) GB, deleted once the golden VM is ready (createinstallmedia: sudo asks for your password)"
    x=$FUSION_VMS/iso.x
    rm -rf "${x:?}"
    mkdir -p "$x/mnt"
    hdiutil create -quiet -size "${mb}m" -fs HFS+J -volname build-mojo-install -type SPARSE -layout SPUD \
        -o "$x/install" || die "hdiutil create failed (above)"
    disk=$(hdiutil attach "$x/install.sparseimage" -nobrowse -noverify -mountpoint "$x/mnt" | awk 'NR == 1 { print $1 }')
    [ -n "$disk" ] || die "hdiutil attach failed (above)"
    if ! sudo "$media" --volume "$x/mnt" --nointeraction; then
        hdiutil detach -force "$disk" >/dev/null 2>&1 || true
        die "createinstallmedia failed (above)"
    fi
    # by its device: createinstallmedia renames and mounts it again
    hdiutil detach "$disk" >/dev/null || hdiutil detach -force "$disk" >/dev/null ||
        die "hdiutil detach $disk failed (above)"
    hdiutil convert -quiet "$x/install.sparseimage" -format UDTO -o "$x/install.cdr" ||
        die "hdiutil convert failed (above)"
    mv "$x/install.cdr" "$ISO"
    rm -rf "${x:?}"
}

# The golden VM's .vmx, NAME's, as Fusion makes one for macOS: EFI, Apple's SMC, USB, a SATA disk and
# the install image as its CD, and vmxnet3 (vmx_net puts it on the host-only network). Nothing
# shared with the Mac: no shared folders, drag and drop or clipboard; dialogs answered by
# themselves, as no one sees them headless.
fusion_vmx() {
    cat <<EOF
.encoding = "UTF-8"
config.version = "8"
virtualHW.version = "21"
displayName = "$1"
guestOS = "$GUEST_OS"
firmware = "efi"
smc.present = "TRUE"
hpet0.present = "TRUE"
ich7m.present = "TRUE"
board-id.reflectHost = "TRUE"
pciBridge0.present = "TRUE"
pciBridge4.present = "TRUE"
pciBridge4.virtualDev = "pcieRootPort"
pciBridge4.functions = "8"
vmci0.present = "TRUE"
usb.present = "TRUE"
ehci.present = "TRUE"
usb_xhci.present = "TRUE"
keyboard.vusb.enable = "TRUE"
mouse.vusb.enable = "TRUE"
mouse.vusb.useBasicMouse = "FALSE"
sata0.present = "TRUE"
sata0:0.present = "TRUE"
sata0:0.fileName = "$1.vmdk"
sata0:1.present = "TRUE"
sata0:1.deviceType = "cdrom-image"
sata0:1.fileName = "$ISO"
sata0:1.startConnected = "TRUE"
ethernet0.present = "TRUE"
ethernet0.virtualDev = "vmxnet3"
ethernet0.addressType = "generated"
tools.syncTime = "TRUE"
mainMem.useNamedFile = "FALSE"
tools.upgrade.policy = "manual"
msg.autoAnswer = "TRUE"
isolation.tools.hgfs.disable = "TRUE"
isolation.tools.dnd.disable = "TRUE"
isolation.tools.copy.disable = "TRUE"
isolation.tools.paste.disable = "TRUE"
sharedFolder.maxNum = "0"
EOF
}

# Fusion's: made from the installer, with the install image as its CD, its adapter on the host-only
# network (the network, above); its snapshot deleted, so what setup writes goes to its own disk, and
# taken again once it's ready (step 6)
golden_make_fusion() {
    f=$(vmx "$VM")
    if ! vm_exists "$VM"; then
        fusion_iso
        d=$(dirname "$f")
        say "the golden VM $VM, a disk of $DISK GB (set now: it can't grow once clones link to it), in $d"
        # what a make that stopped left: the script's own folder, by the VM's name
        rm -rf "${d:?}"
        mkdir -p "$d"
        rm -f "$STATE/known_hosts" "$BY_HAND" "$NEEDS_RECORD"
        "$VDISK" -c -s "${DISK}GB" -a lsilogic -t 0 "$d/$VM.vmdk" >/dev/null ||
            die "vmware-vdiskmanager couldn't make the disk (above)"
        fusion_vmx "$VM" > "$f.new" && vmx_net "$f.new" && mv "$f.new" "$f"
        echo "$VM" > "$OWNED"
    fi
    if snapshot_ok; then
        fusion deleteSnapshot "$f" "$SNAPSHOT" || die "vmrun deleteSnapshot failed (above)"
    fi
    if ! vm_running "$VM"; then vmx_size "$f"; fi
}

# Fusion's golden VM of the script's, there, on build-mojo's network as golden_make_fusion makes it,
# else it stops: a VM's adapter elsewhere was changed by hand, and the script moves no VM
golden_net_ok() {
    if [ "$BACKEND" != fusion ] || ! ours || ! vm_exists "$VM"; then return 0; fi
    f=$(vmx "$VM")
    # (TEMPORARY: --fix-legacy, below) on vmnet1, as a Mac set up before build-mojo#15 has it
    if [ "$(vmx_get "$f" ethernet0.connectionType)" = hostonly ] && [ -z "$(vmx_get "$f" ethernet0.vnet)" ]; then
        die "the golden VM $VM is on Fusion's vmnet1, as on a Mac set up before build-mojo had a network of its own: mac/runner.sh --fix-legacy, once, moves it and the rest, then mac/runner.sh"
    fi
    vmx_on_net "$f" ||
        die "the golden VM $VM isn't on build-mojo's network in Fusion, ${VNET:-not made yet}, as the script makes it (its .vmx, $f: ethernet0.connectionType $(vmx_get "$f" ethernet0.connectionType)$([ -z "$(vmx_get "$f" ethernet0.vnet)" ] || echo ", ethernet0.vnet $(vmx_get "$f" ethernet0.vnet)")), and the script moves no VM: mac/runner.sh --remove, then mac/runner.sh, makes it again"
}

# Fusion's golden VM in its window, for what you do in it once by hand (step 3), until its SSH
# answers. Stopped, this leaves it running, and goes on from where it is when run again.
by_hand() {
    if ! vm_running "$VM"; then
        fusion start "$(vmx "$VM")" gui >> "$STATE/vm.log" 2>&1 ||
            die "vmrun start failed ($STATE/vm.log; if Fusion doesn't know the guest type $GUEST_OS, BUILD_MOJO_FUSION_GUEST_OS=darwin24-64)"
    fi
    cat >&2 <<EOF
mac/runner.sh: the golden VM $VM is in a window of VMware Fusion's. In it, once, by hand
(mac/README.md has these with more detail):
  In the installer, before installing:
    1. Your language; then, in the menu bar, Utilities > Terminal, and type   csrutil disable
       (SIP off, for the grants); answer y, then quit Terminal.
    2. Disk Utility: View > Show All Devices; the VMware disk at the top; Erase, as APFS (or
       APFS (Case-sensitive)), named Macintosh HD, GUID Partition Map; quit Disk Utility.
    3. Install macOS Tahoe, onto Macintosh HD. It restarts by itself (30 to 60 minutes).
  In Setup Assistant, skip everything you can (Apple Account: Set Up Later), and:
    4. The account: full name admin, account name admin, password admin.
    5. FileVault off. If a screen hangs (Update Mac Automatically, say), restart the VM:
       Fusion's Virtual Machine > Restart.
  In macOS:
    6. System Settings > General > Sharing: Remote Login on.
    7. Optional, for a slow VM: System Settings > Accessibility > Display > Reduce transparency.
    8. VMware Tools, for a screen larger than 1024 x 768: Fusion's Virtual Machine > Install VMware
       Tools offers its disc image; put it in the CD/DVD drive (Virtual Machine > Settings), run its
       installer, allow its software (Privacy & Security), restart. The setup sets the screen.
  Without Tools, the VM is found by its address on Fusion's network, at 1024 x 768.
  This waits up to 3 hours for the VM's SSH, then goes on by itself. Stopped, it leaves the VM
  running: run it again to go on.
EOF
    deadline=$(($(now) + 10800))
    until ip=$(vm_ip "$VM") && nc -z -G 5 "$ip" 22 2>/dev/null; do
        [ "$(now)" -lt "$deadline" ] || die "no SSH from the golden VM in 3 hours: once what's above is done, run it again"
        vm_running "$VM" || die "the golden VM isn't running: run it again, which starts it"
        sleep 15
    done
}

# The golden VM running while this sets it up, and shut down on every way out (step 6). GOLDEN_ON
# says it's this script's to shut down: on Fusion, not until what you do in it by hand is done.
GOLDEN_PID=
GOLDEN_ON=
golden_up() {
    if [ "$BACKEND" = fusion ]; then
        if ! by_hand_done; then
            by_hand
        elif ! vm_running "$VM"; then
            fusion start "$(vmx "$VM")" nogui >> "$STATE/vm.log" 2>&1 || die "vmrun start failed ($STATE/vm.log)"
            GOLDEN_ON=1
        else
            GOLDEN_ON=1
        fi
    else
        tart_run "$VM" >> "$STATE/vm.log" 2>&1 &
        GOLDEN_PID=$!
        GOLDEN_ON=1
    fi
    trap golden_down EXIT
    trap 'exit 130' INT TERM HUP
    IP=$(ip_wait "$VM" 300 "$GOLDEN_PID") ||
        die "the golden VM has no IP after 5 minutes ($STATE/vm.log)$([ "$BACKEND" = tart ] || echo ": its address comes from VMware Tools, else Fusion's DHCP lease ($LEASES): is Remote Login on, and is the VM on Fusion's $VNET?")"
}
# shut down from inside, so what it wrote is on its disk (tart's SIGINT is a hard stop); fails when
# it had to be stopped from outside
golden_down() {
    [ -n "$GOLDEN_ON" ] || return 0
    rc=0
    if vm_alive "$VM" "$GOLDEN_PID" && [ -n "${IP:-}" ]; then
        vm_ssh 'sudo shutdown -h now' < /dev/null >/dev/null 2>&1 || true
    fi
    deadline=$(($(now) + 120))
    while vm_alive "$VM" "$GOLDEN_PID"; do
        if [ "$(now)" -ge "$deadline" ]; then
            say "the golden VM didn't shut down within 2 minutes: stopped"
            vm_stop "$VM" || true
            rc=1
            break
        fi
        sleep 3
    done
    GOLDEN_PID='' GOLDEN_ON=''
    return "$rc"
}

# Steps 3 to 6: the golden VM made or set up again, then shut down and recorded as ready; on Fusion,
# its install image detached and deleted, and its snapshot taken. What the projects' jobs need, as
# needs_get read it, goes in only when the golden VM doesn't have it yet (NEEDS_BAKE), and is
# recorded with the rest; with nothing read (--probe without gh), nothing of it is.
NEEDS_BAKE=
golden_build() {
    golden_make
    rm -f "$READY"
    NEEDS_BAKE=
    if [ -z "$NEEDS_DIR" ]; then
        :
    elif needs_baked "$NEEDS_DIR"; then
        say "what the projects' jobs need, as the golden VM has it, so nothing new: $(needs_said "$NEEDS_DIR")"
    else
        NEEDS_BAKE=1
        say "what the projects' jobs need, which the golden VM doesn't have yet ($(needs_differ "$NEEDS_DIR")), goes in now: $(needs_said "$NEEDS_DIR")"
    fi
    golden_up
    say "the golden VM is at $IP"
    vm_reach
    if [ "$BACKEND" = fusion ]; then
        echo "$VM" > "$BY_HAND"
        GOLDEN_ON=1
    fi
    provision
    golden_down || die "the golden VM didn't shut down by itself, so what was written in it may not be on its disk: again"
    if [ "$BACKEND" = fusion ]; then
        vmx_set "$(vmx "$VM")" sata0:1.present FALSE
        fusion snapshot "$(vmx "$VM")" "$SNAPSHOT" || die "vmrun snapshot failed (above)"
        rm -f "$ISO"
    fi
    echo "$VM" > "$READY"
    projects_record
    needs_record
    say "the golden VM is ready, and shut down"
}

# With two clones at once, a warning when the Mac looks short for them: its memory under twice each
# clone's and 8 GB for itself, or its physical cores under twice each clone's CPUs
count_check() {
    [ "$RUNNER_COUNT" -gt 1 ] || return 0
    case $CPUS$MEMORY in *[!0-9]* | '') return 0 ;; esac
    mem=$(sysctl -n hw.memsize 2>/dev/null) || mem=
    cores=$(sysctl -n hw.physicalcpu 2>/dev/null) || cores=
    want=$((RUNNER_COUNT * MEMORY + 8192))
    case $mem in
        '' | *[!0-9]*) say "warning: the Mac's memory couldn't be told (sysctl hw.memsize): $RUNNER_COUNT clones at once want $want MB" ;;
        *) if [ $((mem / 1048576)) -lt "$want" ]; then
               say "warning: the Mac has $((mem / 1048576)) MB of memory, under the $want MB that $RUNNER_COUNT clones of $MEMORY MB (BUILD_MOJO_VM_MEMORY) and 8 GB for the Mac want: BUILD_MOJO_RUNNER_COUNT=1 mac/runner.sh goes back to one"
           fi ;;
    esac
    case $cores in
        '' | *[!0-9]*) say "warning: the Mac's physical cores couldn't be told (sysctl hw.physicalcpu)" ;;
        *) if [ "$cores" -lt $((RUNNER_COUNT * CPUS)) ]; then
               say "warning: the Mac has $cores physical cores, under the $((RUNNER_COUNT * CPUS)) that $RUNNER_COUNT clones of $CPUS CPUs (BUILD_MOJO_VM_CPUS) want: their jobs share them"
           fi ;;
    esac
}

# The projects this Mac serves, from the checkout's: none stops it, as its runners would take nothing
mac_served() {
    [ -n "$(mac_labels "$PROJECTS")" ] ||
        die "no projects file lists this Mac, $MAC_NAME (projects/*.json, their macs): there's nothing for it to serve; mac/runner.sh --stop, or --remove, takes it down"
}

setup() {
    same_org
    projects_ok
    mac_served
    on_this_mac
    count_check
    # what the projects' jobs need, read before anything changes: a needs file it can't use stops it
    needs_get "$STATE/needs.x" ||
        die "$NEEDS_PROBLEM: setting it up stops here, with nothing changed"
    NEEDS_DIR=$STATE/needs.x
    if [ "$BACKEND" = tart ]; then
        install_tart
        install_softnet
    else
        golden_net_ok
        fusion_net
        install_pf
    fi
    claim # before the loop is stopped: a VM not this script's leaves it as it is
    if [ -d "$SET_UP" ] && c=$(projects_changed) && [ -n "$c" ]; then
        say "the projects files changed since the golden VM was set up ($c): it's set up again with them"
    fi
    # the token's checks, and the group as the projects say, before the loop stops
    group_sync
    jit_check
    hold
    loop_off
    # the golden VM alone while it's set up: every slot, once a --probe's clone is gone
    slots_take all 3600 || die "a --probe still has a slot after an hour: $(slots_held)"
    golden_build
    slots_release
    rm -rf "${NEEDS_DIR:?}"
    isolated_within 180 || die "the golden VM is ready, but the loop isn't started: $(not_isolated). mac/runner.sh --probe checks a clone of it meanwhile"
    k=1
    while [ "$k" -le "$SLOTS" ]; do rm -f "$STATE/healthy$(slot_suffix "$k")"; k=$((k + 1)); done
    loop_on
    if [ "$RUNNER_COUNT" = 1 ]; then
        say "the loop clones it for a job: waiting for that clone's runner to come online"
    else
        say "the loop clones it for $RUNNER_COUNT jobs at once (BUILD_MOJO_RUNNER_COUNT): waiting for a clone's runner to come online"
    fi
    deadline=$(($(now) + 900))
    until loop_running && slots_healthy; do
        [ "$(now)" -lt "$deadline" ] ||
            die "the loop's runner isn't online after 15 minutes ($STATE/loop-1.log)"
        sleep 20
    done
    if [ "$(group_kind)" = default ]; then say "Note: $DEFAULT_ONLY"; fi
    say "a clone's runner is online in $ORG, $(group_said), labelled $(runner_labels): the $CHIP Mac jobs of $(mac_repos "$SET_UP") that the routing action sends to those labels run here, each in its own clone"
    if [ "$RUNNER_COUNT" -gt 1 ]; then
        say "$RUNNER_COUNT clones at once, each in its slot, with its own log ($STATE/loop-1.log, loop-2.log); mac/runner.sh --status shows each"
    fi
    say "a project added or changed in projects/ needs mac/runner.sh run again, for the golden VM's guard and the runners' labels; while this Mac is down, its jobs wait for it (the loop's logs: $STATE/loop.log, and each slot's, loop-1.log)"
}

# What --probe checks in its clone, as admin: what step 5 put in it, and the grants as the jobs'
# shell sees them, by a one-shot LaunchAgent in admin's GUI session as the runner's is (/bin/bash,
# which the grants name, its program); each line ok or FAIL, and its exit status the FAILs
guest_checks() {
    cat <<'CHECKS_EOF'
set -u
rm -f "$0"
PATH=$HOME/.cargo/bin:/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin
export PATH
fails=0
ok() { printf '%-5s %s\n' ok "in the clone: $*"; }
no() { printf '%-5s %s\n' FAIL "in the clone: $*"; fails=$((fails + 1)); }
# check WHAT FIX COMMAND: ok WHAT when the shell COMMAND passes, else FAIL with what to do
check() { if sh -c "$3" >/dev/null 2>&1; then ok "$1"; else no "$1: $2"; fi; }
again="mac/runner.sh sets the golden VM up again"
R=$HOME/build-mojo-runner

v=$(sw_vers -productVersion) a=$(uname -m)
if [ "${v%%.*}" = 26 ] && [ "$a" = "$ARCH" ]; then ok "macOS $v, $a"; else no "macOS $v, $a: not macOS 26 on $ARCH"; fi
check "SIP off" "SIP is on, so the grants can't be written: $again (it says how)" 'csrutil status | grep -q disabled'
# The disk's case, which differs between the Macs (Cirrus Labs' image: case-insensitive; Intel's: as
# made by hand), reported, not judged
if diskutil info / 2>/dev/null | grep -qi 'case-sensitive'; then ok "the disk: APFS, case-sensitive"; else ok "the disk: APFS, case-insensitive"; fi
ok "the time zone: $(sudo -n systemsetup -gettimezone 2>/dev/null | sed 's/^Time Zone: //')"
# The screen at DISPLAY_SIZE, as the tests measure windows against it: given 2 minutes after login
# (on Fusion, its LaunchAgent sets it once Tools is up; Tart's is set from outside)
screen=''
i=0
while [ "$i" -lt 60 ]; do
    screen=$(system_profiler SPDisplaysDataType 2>/dev/null | sed -n 's/^ *Resolution: *//p' | head -n 1)
    case $screen in "${DISPLAY_SIZE%x*} x ${DISPLAY_SIZE#*x}"*) break ;; esac
    sleep 2
    i=$((i + 1))
done
case $screen in
    "${DISPLAY_SIZE%x*} x ${DISPLAY_SIZE#*x}"*) ok "the screen: $screen" ;;
    *) no "the screen: ${screen:-none}, not $DISPLAY_SIZE (on Fusion, VMware Tools in the golden VM sets it: is it installed?): $again" ;;
esac
# shellcheck disable=SC2016 # expanded by the check
check "admin logged in by itself (auto-login): the GUI session the runner runs in" \
    "no one is logged in at its screen (FileVault on, or admin's password not admin?): $again" \
    '[ "$(stat -f %Su /dev/console)" = admin ]'
# The jobs' PATH, as the runner's listener sets it from its .env, and what the jobs find on it
jp=$(sed -n 's/^PATH=//p' "$R/.env" 2>/dev/null | tail -n 1)
case :$jp: in
    *":$HOME/.cargo/bin:"*) ok "the jobs' PATH, from the runner's .env: $jp" ;;
    *) no "the jobs' PATH, from the runner's .env, is ${jp:-not there}, without $HOME/.cargo/bin: $again" ;;
esac
check "rustup, cargo, git, jq, the command line tools, a Python of 3.11 or later, on the jobs' PATH" "$again" \
    "PATH='$jp'; command -v rustup && command -v cargo && command -v git && command -v jq && xcrun --find clang &&
        python3 -c 'import sys, venv; sys.exit(sys.version_info < (3, 11))'"
# crate_ok CRATE VERSION: its binaries, as the setting up recorded them, each in ~/.cargo/bin and the
# one the jobs' PATH finds
crate_ok() {
    bins=$(awk -v c="$1" -v v="$2" '$2 == c && $3 == v { print $1 }' "$HOME/.build-mojo-crates" 2>/dev/null)
    [ -n "$bins" ] || return 1
    for b in $bins; do
        [ "$(PATH=$jp; command -v "$b")" = "$HOME/.cargo/bin/$b" ] || return 1
    done
}
# What the projects' jobs need, when the host says it's what the golden VM was given (NEEDS): each
# project's toolchain, as its toolchain file names it, installed (rustup installs nothing here), and
# each of its crates, as cargo lists what it installed
needs_again="mac/runner.sh gives the golden VM what the projects' jobs need again once its record of them, ~/.build-mojo/mac/needs on the Mac, is deleted"
if [ -n "$NEEDS" ]; then
    nd=$(mktemp -d)
    needs_text "$nd"
    for d in "$nd"/*; do
        [ -d "$d" ] || continue
        for t in rust-toolchain.toml rust-toolchain; do
            [ -f "$d/$t" ] || continue
            check "${d##*/}'s toolchain, as its $t names it" "$needs_again" \
                "cd '$d' && PATH='$jp' RUSTUP_AUTO_INSTALL=0 rustc --version < /dev/null"
        done
        [ -f "$d/cargo-install" ] || continue
        while read -r c v; do
            [ -n "$c" ] || continue
            if crate_ok "$c" "$v"; then
                ok "${d##*/}'s $c $v: its binaries in ~/.cargo/bin, as the jobs' PATH finds them"
            else
                no "${d##*/}'s $c $v: not in ~/.cargo/bin as the jobs' PATH finds it (~/.build-mojo-crates): $needs_again"
            fi
        done < "$d/cargo-install"
    done
    rm -rf "$nd"
fi
check "GitHub's runner, with none registered" "$again" "[ -x '$R/config.sh' ] && [ ! -e '$R/.runner' ]"
check "the guard, the runner's job-started hook, with the routing rule and the projects files" "$again" \
    "[ -x '$R/build-mojo-guard.sh' ] && [ -f '$R/build-mojo-route.sh' ] && ls '$R'/build-mojo-projects/*.json &&
        grep -qx 'ACTIONS_RUNNER_HOOK_JOB_STARTED=$R/build-mojo-guard.sh' '$R/.env'"
check "the guard refuses a job of no project's" "$again" \
    "! env GITHUB_REPOSITORY=nobody/nothing GITHUB_JOB=unit GITHUB_EVENT_NAME=push '$R/build-mojo-guard.sh'"
check "the runner's LaunchAgent, in admin's GUI session, waiting for its just-in-time configuration" \
    "$again" "launchctl print gui/$(id -u)/com.mojokata.build-mojo.vm.runner"

# The grants in TCC's databases: each service, by path, for each client step 5 names
node=$R/externals/$(sed -n 's/^nodever="\(.*\)"/\1/p' "$R/bin/runsvc.sh" 2>/dev/null)/bin/node
clients="'/bin/bash','$node','$R/bin/Runner.Listener','$R/bin/Runner.Worker','/usr/bin/osascript'"
q="SELECT count(*) FROM access WHERE auth_value = 2 AND client IN ($clients) AND
    (service IN ('kTCCServiceAccessibility', 'kTCCServiceScreenCapture', 'kTCCServicePostEvent') OR
    (service = 'kTCCServiceAppleEvents' AND indirect_object_identifier IN ('com.apple.systemevents', 'com.apple.finder', 'com.apple.TextEdit')))"
for db in "/Library/Application Support/com.apple.TCC/TCC.db" "$HOME/Library/Application Support/com.apple.TCC/TCC.db"; do
    n=$(sudo -n sqlite3 "$db" "$q" 2>/dev/null || echo 0)
    if [ "$n" = 30 ]; then ok "the 30 grants in $db"; else no "$n of the 30 grants in $db: $again"; fi
done

# The grants as macOS applies them, to /bin/bash started by launchd in admin's GUI session (as the
# runner is) and what it runs: Accessibility, Screen Recording, Apple Events to System Events
p=$HOME/.build-mojo-probe
rm -rf "$p"
mkdir -p "$p"
cat > "$p/check.sh" <<'PROBE_EOF'
o=$(dirname "$0")
{
    echo "accessibility $(osascript -l JavaScript -e 'ObjC.import("ApplicationServices"); $.AXIsProcessTrusted()' 2>&1)"
    # CoreGraphics' bridge to JavaScript lacks CGPreflightScreenCaptureAccess (macOS 26, Dec 24): bound by hand
    echo "screen $(osascript -l JavaScript -e 'ObjC.import("CoreGraphics"); ObjC.bindFunction("CGPreflightScreenCaptureAccess", ["bool", []]); $.CGPreflightScreenCaptureAccess()' 2>&1)"
    echo "events $(osascript -e 'tell application "System Events" to count processes' 2>&1)"
} > "$o/out"
touch "$o/done"
PROBE_EOF
cat > "$p/probe.plist" <<PLIST_EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>com.mojokata.build-mojo.vm.probe</string>
    <key>ProgramArguments</key><array><string>/bin/bash</string><string>$p/check.sh</string></array>
    <key>RunAtLoad</key><true/>
</dict>
</plist>
PLIST_EOF
# from SSH, launchd may take the GUI session's agent only from root, which puts it there as admin's
launchctl bootstrap "gui/$(id -u)" "$p/probe.plist" 2>/dev/null ||
    sudo -n launchctl bootstrap "gui/$(id -u)" "$p/probe.plist" 2>/dev/null
i=0
while [ ! -f "$p/done" ] && [ "$i" -lt 90 ]; do sleep 2; i=$((i + 1)); done
launchctl bootout "gui/$(id -u)/com.mojokata.build-mojo.vm.probe" 2>/dev/null ||
    sudo -n launchctl bootout "gui/$(id -u)/com.mojokata.build-mojo.vm.probe" 2>/dev/null
got() { sed -n "s/^$1 //p" "$p/out" 2>/dev/null; }
if [ ! -f "$p/done" ]; then
    no "the grants as macOS applies them: its LaunchAgent didn't finish within 3 minutes (a prompt waiting at its screen?): $again"
else
    a=$(got accessibility) s=$(got screen) e=$(got events)
    if [ "$a" = true ]; then ok "Accessibility, as the jobs' /bin/bash has it"; else no "Accessibility not granted to the jobs' /bin/bash ($a): $again"; fi
    if [ "$s" = true ]; then ok "Screen Recording, as the jobs' /bin/bash has it"; else no "Screen Recording not granted to the jobs' /bin/bash ($s): $again"; fi
    case $e in '' | *[!0-9]*) no "Apple Events to System Events not granted to the jobs' /bin/bash ($e): $again" ;;
        *) ok "Apple Events to System Events, as the jobs' /bin/bash has them" ;; esac
fi
rm -rf "$p"

if curl -fsS -o /dev/null --max-time 20 https://api.github.com/zen; then
    ok "it reaches GitHub (api.github.com)"
else
    no "it doesn't reach GitHub (api.github.com): the Mac's network, or on Intel its NAT for the VMs (mac/README.md, The network on Intel)"
fi
[ "$fails" = 0 ]
CHECKS_EOF
}

# --probe: the golden VM set up (or the one there, if ready), then a clone of it started headless,
# checked and deleted, each step ok or FAIL with what to do; it needs no gh, and changes nothing on
# GitHub
probe() {
    PROBING=1
    fails=0
    same_org
    projects_ok
    on_this_mac no-gh
    if [ "$BACKEND" = fusion ]; then tool="VMware Fusion $(fusion_version), $VMRUN"; else tool="Tart $TART_VERSION"; fi
    report ok "the Mac: $CHIP, macOS $(sw_vers -productVersion), logged in; its VMs by $tool"
    if gh_ok; then report ok "gh: lists $ORG's runner groups, by its own login"; else report FAIL "$GH_PROBLEM"; fails=$((fails + 1)); fi
    if [ "$(group_kind)" = default ]; then report note "the runners are in $ORG's Default runner group: $DEFAULT_ONLY"; fi
    if [ -n "$(mac_labels "$PROJECTS")" ]; then
        report ok "the projects that list this Mac, $MAC_NAME: $(mac_repos "$PROJECTS")"
    else
        report WARN "no projects file lists this Mac, $MAC_NAME (projects/*.json, their macs): setting it up stops"
    fi
    # what their jobs need, from each one's repository, which setting it up gives the golden VM
    if [ -n "$GH_PROBLEM" ]; then
        report WARN "what the projects' jobs need: not read, as gh can't (above), so a golden VM set up now gets none of it"
    elif needs_get "$STATE/needs.x"; then
        NEEDS_DIR=$STATE/needs.x
        report ok "what the projects' jobs need ($NEEDS_FILE in each one's repository): $(needs_said "$NEEDS_DIR")"
    else
        report FAIL "$NEEDS_PROBLEM: setting it up stops on it"
        fails=$((fails + 1))
    fi
    if [ "$BACKEND" = tart ]; then
        install_tart
        install_softnet
    else
        golden_net_ok
        fusion_net
        install_pf
    fi
    claim
    # a slot for its clone, beside the loop's (the slots, above): with one clone of the loop's, the
    # other at once; with two, the first to finish its job, or whose runner has none, gives way
    slots_take one $(((JOB_LIMIT + 30) * 60)) ||
        die "no slot free after $((JOB_LIMIT + 30)) minutes: $(slots_held) (mac/runner.sh --status)"
    report ok "slot $SLOT, for its clone ($([ "$SLOT" -le "$RUNNER_COUNT" ] && echo "the loop's, which waits for it" || echo "one the loop doesn't use"); BUILD_MOJO_RUNNER_COUNT $RUNNER_COUNT)"
    if golden_ok; then
        report ok "the golden VM $VM: ready, from before (mac/runner.sh sets it up again)"
        c=$(projects_changed)
        if [ -n "$c" ]; then report WARN "the golden VM's projects files differ from projects/ ($c): its guard has the old ones until mac/runner.sh sets it up again"; fi
        if [ -n "$NEEDS_DIR" ] && ! needs_baked "$NEEDS_DIR"; then report WARN "$(needs_stale "$NEEDS_DIR")"; fi
    else
        # alone while it's set up: every slot, then all but the one for the clone given back
        mine=$SLOT
        slots_take all $(((JOB_LIMIT + 30) * 60)) ||
            die "the golden VM needs every slot, and they aren't free after $((JOB_LIMIT + 30)) minutes: $(slots_held)"
        golden_build
        trap - EXIT INT TERM HUP
        k=1
        while [ "$k" -le "$SLOTS" ]; do
            if [ "$k" != "$mine" ]; then slot_release "$k"; fi
            k=$((k + 1))
        done
        slot_files "$mine"
        report ok "the golden VM $VM: set up (steps 3 to 6), shut down, ready"
    fi
    if vm_running "$VM"; then die "$(golden_running)"; fi
    name=$(clone_name)
    echo "$name" > "$CLONE"
    # the slot given back once its clone is deleted, else kept, so nothing takes its place
    trap 'if clone_down; then slot_release "$SLOT"; fi' EXIT
    trap 'exit 130' INT TERM HUP
    vm_clone "$VM" "$name" >> "$CLONE_LOG" 2>&1 || die "the clone $name failed ($CLONE_LOG)"
    report ok "cloned: $name$([ "$BACKEND" = tart ] || echo ", linked to the golden VM's snapshot $SNAPSHOT")"
    vm_start "$name" "$CLONE_LOG" || die "it didn't start ($CLONE_LOG)"
    report ok "started headless"
    IP=$(ip_wait "$name" 300 "$TART_PID") ||
        die "no IP within 5 minutes ($CLONE_LOG)$([ "$BACKEND" = tart ] || echo ": its address comes from VMware Tools, else Fusion's DHCP lease ($LEASES)")"
    report ok "its IP: $IP"
    SSH_STRICT=yes # a clone has the golden VM's host key
    ssh_up "$name" 300 ||
        die "no SSH at $IP within 5 minutes, by the script's key and the golden VM's host key: mac/runner.sh sets the golden VM up again"
    report ok "SSH as admin, by the script's key and the golden VM's host key"
    if session_up "$name" 600; then
        report ok "admin's session in the clone, logged in by itself"
    else
        report FAIL "admin's session in the clone: not up within 10 minutes (auto-login, as the golden VM's start shows?)"
        fails=$((fails + 1))
    fi
    # what the projects' jobs need checked in it too, when it's what the golden VM was given
    if [ -n "$NEEDS_DIR" ] && needs_baked "$NEEDS_DIR"; then want=1; else want=; fi
    { needs_payload "$want"; guest_checks; } | guest_run || fails=$((fails + 1))
    if key_only; then
        report ok "in the clone: SSH by the script's key alone, no password login"
    else
        report FAIL "in the clone: SSH still offers a password or keyboard-interactive login: mac/runner.sh sets the golden VM up again"
        fails=$((fails + 1))
    fi
    if [ "$BACKEND" = fusion ]; then
        if pf_wait 180; then
            report ok "the network: pf, the anchor $PF_ANCHOR on $PF_IF for Fusion's host-only network $VNET, $PF_NET, its NAT on $PF_EXT, kept by $PF_LABEL (the network, in the script's header; sudo pfctl -a $PF_ANCHOR -s rules, and -s nat, show it)"
            net_checks || fails=$((fails + 1))
        else
            report WARN "the network: NOT isolated. $(not_isolated); the guard would still refuse any job not of the projects' trusted logins"
        fi
    elif isolated; then
        report ok "the network: Softnet, as the loop runs its clones (the network, in the script's header)"
    else
        report WARN "the network: NOT isolated. $(not_isolated); the guard would still refuse any job not of the projects' trusted logins"
    fi
    clone_down || die "the clone $name couldn't be deleted (above)"
    trap - EXIT INT TERM HUP
    slot_release "$SLOT"
    report ok "the clone stopped and deleted"
    if [ -n "$NEEDS_DIR" ]; then rm -rf "${NEEDS_DIR:?}"; fi
    if [ "$fails" -gt 0 ]; then
        report FAIL "the probe: what failed is above, with what to do"
        exit 1
    fi
    report ok "the probe: every step ok"
}

# --- --status: a table --------------------------------------------------------------------------
# A section's heading, then a row for each fact: its field, 14 wide, its mark, and its value from
# column 19, wrapped at spaces onto lines of their own indented to it, so no line is 100 columns or
# more ($HOME as ~). A row that's fine is brief; one with a problem or a warning says what's needed
# to fix it. The marks, each one column wide in any terminal: fine ✓ (U+2713), a warning !, a
# problem ✗ (U+2717), none of them emoji (⚠ and ✖ are, and some terminals draw them two wide);
# where the locale isn't UTF-8 (LC_ALL, else LC_CTYPE, else LANG), + ! x. On a terminal, with no
# NO_COLOR, the check is green, a warning's value yellow, a problem's red, and headings bold.
st_style() {
    case ${LC_ALL:-${LC_CTYPE:-${LANG:-}}} in
        *[Uu][Tt][Ff]-8* | *[Uu][Tt][Ff]8*) ST_OK=$(printf '\342\234\223') ST_WARN='!' ST_BAD=$(printf '\342\234\227') ;;
        *) ST_OK='+' ST_WARN='!' ST_BAD='x' ;;
    esac
    if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
        ST_GREEN=$(printf '\033[32m') ST_RED=$(printf '\033[31m') ST_YELLOW=$(printf '\033[33m')
        ST_BOLD=$(printf '\033[1m') ST_OFF=$(printf '\033[0m')
    else
        ST_GREEN='' ST_RED='' ST_YELLOW='' ST_BOLD='' ST_OFF=''
    fi
    ST_ANY=
}
heading() {
    if [ -n "$ST_ANY" ]; then echo; fi
    ST_ANY=1
    printf '%s%s%s\n' "$ST_BOLD" "$1" "$ST_OFF"
}
# row FIELD VALUE [warn|bad]; subrow, the same in a slot's block (slot_rows), indented 2 more; and
# subheading, a slot's block's heading
row() { st_row '  ' 14 "$@"; }
subrow() { st_row '    ' 12 "$@"; }
subheading() { printf '  %s%s%s\n' "$ST_BOLD" "$1" "$ST_OFF"; }
st_row() {
    case ${5:-} in
        bad) sw_m=$ST_RED$ST_BAD$ST_OFF sw_c=$ST_RED ;;
        warn) sw_m=$ST_YELLOW$ST_WARN$ST_OFF sw_c=$ST_YELLOW ;;
        *) sw_m=$ST_GREEN$ST_OK$ST_OFF sw_c='' ;;
    esac
    sw_lead="$1$(printf "%-$2s" "$3") "
    printf '%s\n' "$4" | awk -v lead="$sw_lead$sw_m " -v w=$((99 - ${#sw_lead} - 2)) -v ind=$((${#sw_lead} + 2)) \
        -v c="$sw_c" -v off="$ST_OFF" '
        function out(l) {
            printf "%s%s%s%s\n", (first ? lead : sprintf("%" ind "s", "")), c, l, (c != "" ? off : "")
            first = 0
        }
        { s = s (NR > 1 ? " " : "") $0 }
        END {
            h = ENVIRON["HOME"] "/"
            if (h != "/") { t = ""; while ((i = index(s, h)) > 0) { t = t substr(s, 1, i - 1) "~/"; s = substr(s, i + length(h)) } s = t s }
            first = 1
            # (split at each space, so a run of them, as around a command to copy, stays)
            n = split(s, a, / /)
            line = ""; words = 0
            for (i = 1; i <= n; i++) {
                wd = a[i]
                if (words == 0 && wd == "" && !first) continue
                while (length(wd) > w) { if (words) out(line); line = ""; words = 0; out(substr(wd, 1, w)); wd = substr(wd, w + 1) }
                if (words == 0) { line = wd; words = 1 }
                else if (length(line) + 1 + length(wd) <= w) { line = line " " wd; words++ }
                else { out(line); line = wd; words = (wd != "") }
            }
            if (words || first) out(line)
        }'
}
# A time as --status shows it: the time of day, its date too when that isn't today ("%F %T" in);
# st_mtime FILE [short], a file's, short without its seconds
st_when() {
    case $1 in "$(date +%F) "*) echo "${1#* }" ;; *) echo "$1" ;; esac
}
st_mtime() {
    if [ -n "${2:-}" ]; then st_when "$(stat -f '%Sm' -t '%F %H:%M' "$1")"; else st_when "$(stat -f '%Sm' -t '%F %T' "$1")"; fi
}
# A setting this shell has (VAR, its value) that isn't what the loop's LaunchAgent has, as a warning
# for its row: the two, and how the loop gets this one; none when they're the same, or either isn't set
st_differs() {
    sd_a=$(agent_env "$1")
    eval "sd_set=\${$1:-}"
    if [ -n "$sd_set" ] && [ -n "$sd_a" ] && [ "$sd_a" != "$2" ]; then
        echo "; this shell's $1, $2, isn't the loop's LaunchAgent's, $sd_a (mac/runner.sh with it writes it there)"
    fi
}

# slot_rows ROW HOLDER [warn]: the slot's rows, by ROW (row or subrow): the PID holding it (HOLDER),
# its clone, its runners on GitHub, what it did last, and when its runner was last online. With warn
# (the slot isn't healthy), a row that's part of why is a warning too: no clone, what it did last,
# its runner last online over 10 minutes ago; a row fine by itself (the PID, a clone running, a
# runner online or gone, online in the last 10 minutes) keeps its check
slot_rows() {
    sr_row=$1 sr_held=$2 sr_k=${3:-}
    if [ -n "$sr_held" ]; then "$sr_row" "held by" "PID $sr_held"; fi
    sr_c=
    if [ -f "$CLONE" ]; then
        sr_c=$(cat "$CLONE")
        if vm_running "$sr_c"; then
            "$sr_row" clone "$sr_c, at $(vm_ip "$sr_c" || echo "no IP yet")"
        else
            "$sr_row" clone "$sr_c, not running (the slot's log, $LOOP_LOG)" warn
        fi
    else
        "$sr_row" clone "none" "$sr_k"
    fi
    for sr_id in $(cat "$RUNNERS" 2>/dev/null || true); do
        if sr_s=$(runner_state "$sr_id" 2>/dev/null); then
            case $sr_s in
                "online true") "$sr_row" "runner $sr_id" "online, busy" ;;
                "online false") "$sr_row" "runner $sr_id" "online, idle" ;;
                gone) "$sr_row" "runner $sr_id" "gone from GitHub" ;;
                *) "$sr_row" "runner $sr_id" "${sr_s% *} (the slot's log, $LOOP_LOG)" warn ;;
            esac
        else
            "$sr_row" "runner $sr_id" "GitHub didn't answer for it" warn
        fi
    done
    if [ -f "$PHASE" ]; then
        sr_p=$(cat "$PHASE")
        sr_t=$(printf '%s' "$sr_p" | cut -c 1-19) sr_w=$(printf '%s' "$sr_p" | cut -c 21-)
        if [ -n "$sr_c" ]; then sr_w=${sr_w#"$sr_c: "}; fi
        "$sr_row" last "$(st_when "$sr_t")  $sr_w" "$sr_k"
    fi
    if [ -f "$HEALTHY" ]; then
        if fresh "$HEALTHY" 600; then "$sr_row" "last online" "$(st_mtime "$HEALTHY")"
        else "$sr_row" "last online" "$(st_mtime "$HEALTHY"), over 10 minutes ago" warn; fi
    fi
}

status() {
    same_org
    st_style
    heading "build-mojo on this Mac"
    if [ "$BACKEND" = fusion ]; then
        if [ -x "$VMRUN" ]; then row Mac "Intel, VMware Fusion $(fusion_version)"
        else row Mac "Intel; VMware Fusion isn't at $FUSION_APP: it's yours to install (BUILD_MOJO_FUSION_APP names another place)" bad; fi
    elif [ -x "$TART" ]; then
        row Mac "$CHIP, Tart $TART_VERSION"
    else
        row Mac "$CHIP; Tart $TART_VERSION isn't at $TART: mac/runner.sh installs it" bad
    fi
    if [ "$(group_kind)" = default ]; then
        row organization "$ORG, its Default runner group: GitHub allowed no group of the script's own, so every repository in $ORG can target the runners' labels, and the guard in the VM is the only barrier" warn
    else
        row organization "$ORG, runner group $GROUP_NAME"
    fi
    if [ -s "$MAC_ID_FILE" ]; then row "runners' name" "$(cat "$MAC_ID_FILE")-<clone>"
    else row "runners' name" "none yet: setting it up names them for this Mac, $MAC_NAME, and an ID of its own" warn; fi
    if [ -d "$SET_UP" ]; then
        r=$(mac_repos "$SET_UP")
        if [ -n "$r" ]; then row projects "$(printf '%s' "$r" | sed 's|[^ ]*/||g; s/ /, /g')"
        else row projects "none of the golden VM's lists this Mac, $MAC_NAME: mac/runner.sh sets it up with the projects files" bad; fi
        # the projects' labels alone when all of them don't fit on a line (config.sh's own are always there)
        l=$(runner_labels | sed 's/ /, /g')
        if [ "${#l}" -gt 80 ]; then l="$(mac_labels "$SET_UP" | tr '\n' ' ' | sed 's/ $//; s/ /, /g'), with $(printf '%s' "$BASE_LABELS" | sed 's/ /, /g')"; fi
        row labels "$l"
    else
        row projects "the golden VM has no projects files yet: mac/runner.sh sets it up with them" bad
    fi
    if [ -n "$PROJECTS" ]; then
        c=$(projects_changed)
        if [ -n "$c" ]; then row "projects files" "projects/ differs from the golden VM's ($c): mac/runner.sh sets it up again with them" warn; fi
    fi
    if ! vm_exists "$VM"; then
        row "golden VM" "$VM: none yet (mac/runner.sh makes it)" bad
    elif ! ours; then
        row "golden VM" "$VM: not this script's, which leaves it alone (BUILD_MOJO_VM names another)" bad
    else
        gk=
        if golden_ok; then g=ready
        elif [ "$BACKEND" = fusion ] && ! by_hand_done; then g="waiting for what you do in its window (mac/runner.sh says what)" gk=warn
        elif [ "$BACKEND" = fusion ] && ! vmx_on_net "$(vmx "$VM")"; then g="not on build-mojo's network in Fusion, ${VNET:-not made yet}, as the script makes it (mac/runner.sh says what to do)" gk=bad
        else g="not set up (mac/runner.sh)" gk=bad; fi
        if ! vm_running "$VM"; then
            row "golden VM" "$VM: $g, shut down" "$gk"
        elif gr=$(golden_setup) && [ "$gr" != "$$" ]; then
            row "golden VM" "$VM: $g, running, as a setup run (PID $gr) sets it up" "$gk"
        else
            row "golden VM" "$VM: $([ "$g" = ready ] || echo "$g, ")running; no clone starts until it's shut down (from inside it)" bad
        fi
        # what the projects' jobs need, from each one's repository, against what the golden VM has
        if [ -n "$PROJECTS" ]; then
            if ! needs_get "$STATE/needs.x"; then
                row "job needs" "$NEEDS_PROBLEM (setting it up stops on it)" bad
            elif needs_baked "$STATE/needs.x"; then
                row "job needs" "$(needs_said "$STATE/needs.x")"
            else
                row "job needs" "$(needs_stale "$STATE/needs.x")" warn
            fi
            rm -rf "${STATE:?}/needs.x"
        fi
    fi

    heading network
    if [ "$BACKEND" = fusion ]; then
        if [ -z "$VNET" ]; then row Fusion "build-mojo's network: none yet (mac/runner.sh makes it)" bad
        elif net_ok; then row Fusion "$VNET, $NET_SUBNET/24, build-mojo's own"
        else row Fusion "$VNET, $NET_SUBNET/24, build-mojo's own: NOT as setting it up wrote it: $WHY" bad; fi
        for st_x in $(net_strays); do row networking "$(net_stray_said "$st_x")" warn; done
        if isolated; then
            row pf "isolated, NAT on $PF_EXT, loaded $(($(now) - PF_AT)) s ago"
        else
            row pf "NOT isolated: $(not_isolated) (the LaunchDaemon's log, $PF_LOG; sudo pfctl -a $PF_ANCHOR -s rules shows the anchor's rules)" bad
        fi
        if pf_installed; then row LaunchDaemon "installed"
        else row LaunchDaemon "$PF_LABEL isn't installed as this script installs it ($PF_PLIST, $PF_PROGRAM, root's): mac/runner.sh installs it (its log, $PF_LOG)" bad; fi
    elif isolated; then row Softnet "$SOFTNET_VERSION, installed"
    else row Softnet "$(not_isolated)" bad; fi

    heading loop
    at_once="$RUNNER_COUNT clone$([ "$RUNNER_COUNT" = 1 ] || echo s) at once"
    cd_said=$(st_differs BUILD_MOJO_RUNNER_COUNT "$RUNNER_COUNT")
    if loop_running; then row loop "running, $at_once$cd_said" "$([ -z "$cd_said" ] || echo warn)"
    elif loop_loaded; then row loop "loaded, not running, $at_once (launchctl print gui/$(id -u)/$AGENT; its log, $STATE/loop.log)$cd_said" bad
    else row loop "not loaded, $at_once ($AGENT: mac/runner.sh starts it)$cd_said" bad; fi
    # each slot of the loop's, and one a --probe has: with one, slot 1's rows in the loop's own
    n=0 k=1 why=
    while [ "$k" -le "$RUNNER_COUNT" ]; do
        if slot_health "$k" > /dev/null; then n=$((n + 1)); else why=$(slot_health "$k") || true; fi
        k=$((k + 1))
    done
    one=1 k=2
    if [ "$RUNNER_COUNT" != 1 ]; then one=; fi
    while [ -n "$one" ] && [ "$k" -le "$SLOTS" ]; do
        slot_files "$k"
        if [ -f "$CLONE" ] || [ -n "$(slot_holder "$k")" ]; then one=; fi
        k=$((k + 1))
    done
    if [ "$n" = "$RUNNER_COUNT" ]; then row healthy "$n of $RUNNER_COUNT runners"
    elif [ "$RUNNER_COUNT" = 1 ]; then row healthy "$n of 1 runners: ${why#NOT healthy: }" warn
    else row healthy "$n of $RUNNER_COUNT runners" warn; fi
    if [ -n "$one" ]; then
        slot_files 1
        h=$(slot_holder 1)
        if [ -n "$h" ] && loop_running; then h=; fi
        slot_rows row "$h" "$([ "$n" = 1 ] || echo warn)"
    fi
    # the diagnostics bundles (step 7, f): the newest, and how many are kept
    kd_said=$(st_differs BUILD_MOJO_DIAG_KEEP "$DIAG_KEEP")
    # shellcheck disable=SC2010 # by their times, the newest first (the clones' names have no newline)
    b=$(ls -t "$DIAG" 2>/dev/null | grep '\.tgz$' | head -n 1) || b=
    if [ "$DIAG_KEEP" = 0 ]; then
        row bundles "none made (BUILD_MOJO_DIAG_KEEP is 0)$kd_said" "$([ -z "$kd_said" ] || echo warn)"
    elif [ -n "$b" ]; then
        # (its path, which names it, so the row fits on a line)
        row bundles "$DIAG/$b, $(st_mtime "$DIAG/$b" short); $DIAG_KEEP kept$kd_said" "$([ -z "$kd_said" ] || echo warn)"
    else
        row bundles "none yet; the newest $DIAG_KEEP kept, in $DIAG$kd_said" "$([ -z "$kd_said" ] || echo warn)"
    fi
    if [ -z "$one" ]; then
        k=1
        while [ "$k" -le "$SLOTS" ]; do
            slot_files "$k"
            h=$(slot_holder "$k")
            if [ "$k" -le "$RUNNER_COUNT" ] || [ -f "$CLONE" ] || [ -n "$h" ]; then
                if [ "$k" -le "$RUNNER_COUNT" ]; then subheading "slot $k"; else subheading "slot $k, not the loop's (a --probe's)"; fi
                sk=
                if [ "$k" -le "$RUNNER_COUNT" ] && ! slot_health "$k" > /dev/null; then
                    sk=warn
                    subrow health "$(slot_health "$k" | sed 's/^NOT healthy: //')" warn
                fi
                slot_rows subrow "$h" "$sk"
            fi
            k=$((k + 1))
        done
    fi
    slot_files 1
}

stop() {
    same_vm
    same_org
    hold
    loop_off
    slots_release
    say "the loop is stopped and its clones deleted; mac/runner.sh starts it again"
}

remove() {
    same_vm
    same_org
    hold
    loop_off
    # nothing deleted from under a --probe's clone
    slots_take all 0 || die "a --probe has a slot ($(slots_held)): the loop is stopped; --remove again once it's done"
    org_runners_off
    rm -f "$AGENT_PLIST"
    if vm_exists "$VM" && ours; then
        if [ "$BACKEND" = fusion ] && vm_running "$VM"; then vm_stop "$VM" || true; fi
        vm_delete "$VM" || die "the golden VM $VM couldn't be deleted (above)"
        say "the golden VM $VM is deleted"
    elif vm_exists "$VM"; then
        say "the VM $VM isn't this script's: left as it is"
    fi
    # the image in Tart's cache, if this script pulled it
    if [ -x "$TART" ] && [ "$(cat "$STATE/image" 2>/dev/null)" = "$IMAGE" ]; then
        "$TART" delete "$IMAGE" 2>/dev/null || true
        say "the image $IMAGE is deleted from Tart's cache"
    fi
    # Softnet, if this script installed it
    if [ "$(cat "$STATE/softnet" 2>/dev/null)" = "$SOFTNET_DIR" ] && [ -d "$SOFTNET_DIR" ]; then
        say "Softnet, from $SOFTNET_DIR: sudo asks for your password"
        sudo rm -rf "$SOFTNET_DIR"
    fi
    # Fusion's pf anchor and its LaunchDaemon
    if [ "$BACKEND" = fusion ]; then remove_pf; fusion_net_off; fi
    # Fusion's install image, the golden VM's folder and the clones', all the script's (in $STATE),
    # then ~/.build-mojo if nothing else is in it
    rm -rf "$STATE"
    say "build-mojo's gh login, $GH_CONFIG_DIR, stays, for setting a Mac up again: rm -rf ~/.build-mojo/gh deletes it (and the token itself is deleted in GitHub's Settings > Developer settings > Personal access tokens)"
    rmdir "$(dirname "$STATE")" 2>/dev/null || true
    if [ "$BACKEND" = fusion ]; then
        say "removed; VMware Fusion and the macOS installer stay"
    else
        say "removed; a Tart of your own, if any, stays"
    fi
}

# --- --fix-legacy: TEMPORARY -----------------------------------------------------------------------
# For the one Mac set up before build-mojo#15, the owner's Intel MacBook, run once by him; a later
# pull request deletes this block, the two lines marked for it (its argument, its action), the
# vmnet1 case in golden_net_ok, and its tests (mac/tests, FixLegacy). That Mac has, as the script at
# master left it: the golden VM on Fusion's vmnet1, whose dhcpd.conf has the block of #13's setup;
# slot 1's files by their old names; its records as that script wrote them; its loop stopped and its
# runner deleted by its --stop, and the watchdog's plist removed by hand. This does what it needs to
# be as setting it up now expects, and nothing more, each step checked first, so a rerun is
# harmless: the VM record, if there's none and the VM is clearly the script's (its key reached it,
# and its loop's LaunchAgent names it); build-mojo's network (as setting it up makes it); the golden
# VM's adapter moved onto it while it's shut down, and its snapshot taken again; vmnet1's dhcpd.conf
# as Fusion had it (the block out, Fusion's networking restarted, sudo); the old layout's records
# nothing reads deleted (repo, golden, health, watchdog.log); slot 1's files renamed. Then
# mac/runner.sh sets it up, and mac/runner.sh --probe checks it.
LEGACY_DHCPD=$(dirname "$NETWORKING")/vmnet1/dhcpd.conf
fix_legacy() {
    [ "$BACKEND" = fusion ] || die "--fix-legacy is for the Intel Mac set up before build-mojo#15; there's nothing of it on $CHIP"
    on_this_mac no-gh
    same_vm
    ! loop_running || die "the loop is running: mac/runner.sh --stop first"
    if vm_exists "$VM" && ! ours; then
        if [ -f "$KEY" ] && [ -f "$STATE/known_hosts" ] && [ -f "$AGENT_PLIST" ] &&
            grep -qF "<string>$VM</string>" "$AGENT_PLIST"; then
            mkdir -p "$STATE"
            echo "$VM" > "$OWNED"
            say "the golden VM $VM recorded as the script's ($OWNED): its key reached it, and its loop's LaunchAgent names it"
        else
            die "a VM $VM is there that isn't clearly the script's (no record, $OWNED, and not its key and its loop's LaunchAgent): left as it is"
        fi
    fi
    fusion_net
    if ours && vm_exists "$VM"; then
        f=$(vmx "$VM")
        if ! vmx_on_net "$f"; then
            ! vm_running "$VM" || die "the golden VM $VM is running: shut it down from inside it, then --fix-legacy again"
            snap=
            if snapshot_ok; then
                snap=1
                fusion deleteSnapshot "$f" "$SNAPSHOT" || die "vmrun deleteSnapshot failed (above)"
            fi
            vmx_net "$f"
            if [ -n "$snap" ]; then fusion snapshot "$f" "$SNAPSHOT" || die "vmrun snapshot failed (above)"; fi
            say "the golden VM $VM: its network adapter on build-mojo's network $VNET (from $(vmx_get "$f" ethernet0.connectionType)), its snapshot $SNAPSHOT taken again"
        fi
    fi
    if [ -f "$LEGACY_DHCPD" ] && grep -q '^# build-mojo: begin' "$LEGACY_DHCPD"; then
        say "Fusion's vmnet1 as Fusion had it: the block of #13's setup out of $LEGACY_DHCPD, then Fusion's networking restarted: sudo asks for your password"
        sudo sh -s "$LEGACY_DHCPD" "$VMNET_CLI" <<'LEGACY_EOF' || die "$LEGACY_DHCPD isn't as Fusion had it (above)"
f=$1
awk 'index($0, "# build-mojo: begin") == 1 { skip = 1 } !skip { print } skip && $0 == "# build-mojo: end" { skip = 0 }' "$f" > "$f.build-mojo" &&
    cat "$f.build-mojo" > "$f" && rm -f "$f.build-mojo" || exit 1
"$2" --stop >/dev/null 2>&1
"$2" --start
LEGACY_EOF
    fi
    # the records of the old layout nothing reads now: the repository it served, the golden VM's
    # GOLDEN, and the watchdog's health and its log
    for lf in repo golden health watchdog.log; do
        if [ -e "$STATE/$lf" ]; then
            rm -f "$STATE/$lf"
            say "$lf, a record of the old layout nothing reads: deleted"
        fi
    done
    for lf in clone runners phase healthy clone.log; do
        case $lf in *.log) to=${lf%.log}-1.log ;; *) to=$lf-1 ;; esac
        if [ -e "$STATE/$lf" ] && [ ! -e "$STATE/$to" ]; then
            mv "$STATE/$lf" "$STATE/$to"
            say "slot 1's $lf: $to"
        fi
    done
    say "this Mac is as setting it up expects: now mac/runner.sh, then mac/runner.sh --probe"
}
# --- end of --fix-legacy --------------------------------------------------------------------------

case $ACTION in
    setup) setup ;;
    status) status ;;
    stop) stop ;;
    remove) remove ;;
    probe) probe ;;
    fix-legacy) fix_legacy ;; # (TEMPORARY: --fix-legacy, above)
    loop) loop ;;
    slot) slot_loop ;;
esac
