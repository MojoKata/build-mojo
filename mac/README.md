# build-mojo's Mac runner

GitHub Actions jobs that need a Mac's own desktop (Accessibility, Screen Recording, keys and clicks
as a person's) run on a Mac of your own: `mac/runner.sh` runs each job in a fresh macOS 26 virtual
machine made for it and deleted after it, with GitHub's runner in it registered for that one job.
An Apple silicon Mac runs the VMs with [Tart](https://tart.run), an Intel Mac with VMware Fusion
(below, "An Intel Mac"). It is free software under the GPL, version 3 ([`LICENSE`](../LICENSE)). [build-mojo](../README.md)
says what else this repository holds.

**What it serves.** The Mac jobs of the MojoKata organization's projects, each with its file in
build-mojo's [`projects/`](../projects) (today [MojoKata/HudKata](https://github.com/MojoKata/HudKata)'s
`unit` and `macos`), which a project's workflow sends here by build-mojo's routing action
([build-mojo](../README.md), "The routing action"). The Mac's runners are registered with the
organization (`BUILD_MOJO_ORG`, `MojoKata` by default), in its runner group `build-mojo`, and the
script writes nothing to GitHub but those runners and that group: no repository's variable, no
switch (below, "The organization and its token", "No switch").

The script's header says each step in full (`mac/runner.sh --help` prints it).

## An Apple silicon Mac

GitHub's Apple silicon runners (`macos-26`) are often not given, so HudKata's end-to-end tests
rarely run. An Apple silicon Mac of your own can take those jobs: `mac/runner.sh` prepares a
macOS 26 virtual machine on it with [Tart](https://tart.run) (Apple's Virtualization framework),
from Cirrus Labs' Tahoe base image, the *golden VM*, and runs each job in a clone of it made for
that job and deleted after it, with GitHub's runner in the clone registered for that one job. The
VM has its own display, keyboard and permissions, so the tests' keys, clicks and screen recordings
stay in it, and the Mac's own session is untouched but for the load. It takes the Apple silicon runs
of `unit` and `macos` (`unit (macos-26)`, `macos (macos-26)`, the names HudKata's
[`scripts/ci_gate.py`](https://github.com/MojoKata/HudKata/blob/master/scripts/ci_gate.py) groups); the Intel runs and every other job stay on
GitHub.

In Terminal on that Mac (macOS 26, logged in), in the top folder of a clone of this repository,
with `gh` logged in by the organization's token in build-mojo's own gh folder (below, "The token"):

```sh
mac/runner.sh            # set it up, or again after a change (its header says each step)
mac/runner.sh --status   # the golden VM, its projects, the loop, its clones and runners, each one's health, the newest diagnostics bundle
mac/runner.sh --stop     # the loop and its clones gone (the jobs routed here wait for it)
mac/runner.sh --remove   # the same, then the golden VM, Softnet (Intel: the pf anchor) and the script's Tart gone
mac/runner.sh --probe    # the golden VM set up (or the one there), then a clone checked
```

For another organization, each run names it, `BUILD_MOJO_ORG=NAME mac/runner.sh --probe`; the loop
keeps the one the setting up named. A Mac serves one organization at a time
(`~/.build-mojo/mac/org`): a run naming another stops, saying which it serves (`--remove` first).

The script picks its tool by the Mac's chip: Tart on Apple silicon, VMware Fusion on an Intel Mac
(below, "An Intel Mac"), and the rest the same on both.

Tart, Softnet, the image (by its digest), GitHub's runner and rustup are pinned in the script and
each download checked by its SHA-256. The golden VM grants Accessibility, Screen Recording and Apple
Events as GitHub's image does, writing them to its TCC databases, which Cirrus Labs' image allows by
having SIP off (if it ever doesn't, the script stops and says what to click, once, in the VM). It
has GitHub's runner installed but none registered, and runs only while the script sets it up, then
shuts down, so it never runs beside a clone (macOS lets a Mac run two macOS VMs at a time; below,
"Two runners at once").

**The loop**, a LaunchAgent of yours, `com.mojokata.build-mojo.mac.runner`, from your login on and
again whenever it stops, over and over: clones the golden VM (`tart clone`, to
`build-mojo-mac-job-<time>-1`) and starts it headless; once it has an IP and SSH (5 minutes each, else it
didn't boot), asks GitHub for a just-in-time runner for one job (the REST API's
["Create configuration for a just-in-time runner for an organization"](https://docs.github.com/en/rest/actions/self-hosted-runners#create-configuration-for-a-just-in-time-runner-for-an-organization):
in the runner group `build-mojo`, named for this Mac's ID and the clone, labelled `self-hosted`,
`macOS` and `ARM64`, and with the labels for this Mac of every project that lists it, as
`hudkata-mac`)
and puts its configuration in the clone over SSH, where a LaunchAgent in admin's GUI session starts
the runner with it (`run.sh --jitconfig`); waits for that runner's one job, after which GitHub
deregisters it; then deletes the runner on GitHub if it's still there, and stops and deletes the
clone. A clone whose runner is online with no job for an hour (`BUILD_MOJO_JIT_IDLE`, minutes) is
replaced by a fresh one, and so is one whose job runs past an hour (`BUILD_MOJO_JOB_LIMIT`), whose
runner never comes online within 10 minutes, or goes offline for 5 (the Mac slept, say, and GitHub
gave up on the job); a failure waits a minute more each time, up to 10. Its log is
`~/.build-mojo/mac/loop-1.log` (each slot's its own, below, "Two runners at once"). Nothing a job does reaches a later one: the guard, the grants and
everything else come from the golden VM each time, which no job runs in.

**Diagnostics bundles.** A clone is deleted after its job, and what the job left in its VM with it,
so before the loop deletes a clone whose runner ran a job (however the job ended, the loop stopping
too), it saves a bundle of it, `~/.build-mojo/mac/diag/<clone>.tgz` (the folder yours alone, 700,
its files 600). From the clone, over SSH: its crash reports since it booted (the system's and
admin's `DiagnosticReports`), the system log from a minute before the job's start (`log show
--style compact`, gzipped), the runner's own logs (its `_diag` and its LaunchAgent's output, never
its configuration or credentials), and its state at the end: uptime, who's logged in (`who`,
`last`), its processes by name, its displays (`system_profiler SPDisplaysDataType`). Each of those
has a time limit (a minute, the log two), as a wedged VM may never answer, and one that fails or
runs out doesn't stop the next. From the Mac, kept when the VM is already dead or unreachable (and
all there is when the loop stops during a job): Fusion's `vmware.log` of the clone, the slot's
`clone-1.log`, and its `loop-1.log`'s lines that name the clone. Nothing about a bundle keeps the
clone from being deleted or the loop from going on; a clone whose runner never ran a job leaves
none. The VM's own archives stay archives inside it, never unpacked on the Mac. **A bundle holds the
job's output** (its steps' logs, in which the runner masks the job's secrets) and stays on the Mac:
nothing sends it anywhere. The newest 10 are kept, the older deleted (`BUILD_MOJO_DIAG_KEEP`, 0 to
999; 0 makes none and keeps none). Setting it up writes it into the loop's LaunchAgent, where it
stays when `mac/runner.sh` runs again without it, as `BUILD_MOJO_RUNNER_COUNT` does. `--status`
names the newest bundle and when it was made, or says there's none; `--remove` deletes them with the
rest of `~/.build-mojo/mac`. `tar -xzf` one into a folder of its own to read it: `bundle.txt` says
what each part is and how its step went, and `errors.txt` what a step's commands said.

**The runner updates itself** past its pin: when GitHub has a newer one, a clone's runner downloads
it from GitHub and restarts on it before its job, a download the script's SHA-256 doesn't check, so
the pin is only the version it starts from. The script leaves that on, as a runner kept back
(`--disableupdate`) gets no jobs from GitHub once it is 30 days behind a release; but the golden VM
keeps the pinned one, so until the pin is raised (and the script run again) every job pays for that
download first. A newer runner's own programs (its Node.js) get no grants of their own; the jobs'
`/bin/bash`, the LaunchAgent's program, has them.

**No switch.** Routing is static: the routing action sends a trusted run's jobs for a Mac to that
Mac's labels whenever the project lists it, whether the Mac is up or not, so while it's down (a
laptop asleep, the loop stopped, `--stop`) they wait for it, and GitHub fails them after a day.
Nothing on the Mac changes that: to send a project's jobs to GitHub's runners instead, take the Mac
out of the project's `macs` by a commit to build-mojo (its README, "The projects"), which the next
run reads. launchd starts the loop again whenever it stops (its LaunchAgent's `KeepAlive`), and
nothing else does. `--status` says how many of the loop's runners are healthy now (`healthy  ✓ 1 of 1
runners`), and of one that isn't, why: the loop or its slot not running, no clone, or its runner not
online on GitHub in the last 10 minutes (more than a clone's start takes). It names the newest
diagnostics bundle (above), and when it was made.

**`--status` is a table**: a section each for this Mac, the network and the loop, and a row for
each fact: its field, a mark, and its value. A row that's fine is brief, one line; a warning's or
a problem's says what's needed to fix it (a log's path, the command, a setting of this shell's
that the loop's LaunchAgent doesn't have), wrapped onto lines of its own under its text so no line
reaches 100 columns. The marks are each one column wide in any terminal, and none is an emoji
(`⚠` and `✖` are, and some terminals draw them two columns wide): `✓` fine, `!` a warning, `✗` a
problem, or `+`, `!` and `x` where the locale isn't UTF-8. A check is only on a row that's fine by
itself: in a slot that isn't healthy, its rows that are part of why (no clone, what it did last,
its runner last online over 10 minutes ago) carry its warning, and only the PID holding it, a clone
running, a runner online (or gone, its job done) and an online in the last 10 minutes keep theirs. On a terminal (not with `NO_COLOR` set,
nor when its output is piped or saved) the check is green, a warning yellow, a problem red, and the
headings bold. `~` is your home folder, and times are the time of day (with the date when it isn't
today). With two clones at once, the loop's section ends with a block for each slot, as it does
for a `--probe`'s. On an Intel Mac, say:

```
build-mojo on this Mac
  Mac            ✓ Intel, VMware Fusion 13.6.2
  organization   ✓ MojoKata, runner group build-mojo
  runners' name  ✓ intel-7ed125c5-<clone>
  projects       ✓ HudKata
  labels         ✓ self-hosted, macOS, X64, hudkata-mac-intel
  golden VM      ✓ build-mojo-mac: ready, shut down
  job needs      ✓ hudkata: rust-toolchain.toml, cargo-llvm-cov 0.9.4

network
  Fusion         ✓ vmnet77, 172.22.0.0/24, build-mojo's own
  pf             ✓ isolated, NAT on en0, loaded 23 s ago
  LaunchDaemon   ✓ installed

loop
  loop           ✓ running, 1 clone at once
  healthy        ✓ 1 of 1 runners
  clone          ✓ build-mojo-mac-job-20261225-094652-1, at 172.22.0.130
  runner 1120    ✓ online, busy
  last           ✓ 09:47:10  runner 1120 running a job
  last online    ✓ 09:47:30
  bundles        ✓ none yet; the newest 10 kept, in ~/.build-mojo/mac/diag
```

The golden VM running when no setup run has it (started by hand, say, or left so by one that
stopped) is a problem there, `build-mojo-mac: running; no clone starts until it's shut down (from
inside it)`, which the loop's log and `--probe` say too: shut it down from inside it.

**What it costs the Mac:** each job's cold start, a minute or two before its first step: the clone
(seconds, as APFS copies on write), macOS booting and logging in, the runner registering, and the
runner's update when the pin is behind; the job then finds its toolchain and tools in the golden VM
already (below, "Job needs on a Mac"), and restores its cache from GitHub as on GitHub's own runners. 4 CPUs and 8 GB of memory while a clone runs
(`BUILD_MOJO_VM_CPUS`, `BUILD_MOJO_VM_MEMORY` in MB), busy only during a job. Disk: the golden VM, a
100 GB disk (`BUILD_MOJO_VM_DISK`) filled only as far as macOS and its tools fill it, plus one clone at
a time (two with `BUILD_MOJO_RUNNER_COUNT=2`, below), which takes only what its job writes (its toolchain, its build) and gives it back when it's
deleted, on top of the image Tart keeps in `~/.tart` (about 27 GB to download, more on disk), and
the newest diagnostics bundles (above, `BUILD_MOJO_DIAG_KEEP`), each as large as its job's logs. The
loop keeps the Mac from sleeping when idle (`caffeinate -i`; its display still sleeps;
`BUILD_MOJO_VM_AWAKE=0` lets the Mac sleep, and the jobs wait for it). A laptop's closed lid still
sleeps it: `--stop` first, or the job running then is likely lost and the ones started meanwhile
wait for it to wake. The size variables apply when the script runs; the disk only grows.

**Two runners at once.** `BUILD_MOJO_RUNNER_COUNT=2 mac/runner.sh` has the loop keep two clones at
once, each with its own just-in-time runner, so two jobs run at once: two runners online with the
same labels take two jobs, and nothing in a project changes. Setting it up writes the count
into the loop's LaunchAgent, as it does `BUILD_MOJO_ORG`, where it stays when
`mac/runner.sh` runs again without it; `BUILD_MOJO_RUNNER_COUNT=1 mac/runner.sh` goes back to one, and
`--status` shows which. It is 1 or 2, nothing else: macOS's licence lets a Mac run two macOS VMs
at once, and the golden VM counts while it runs. So every VM the script runs holds one of two
*slots* while it's there (`~/.build-mojo/mac/slot-1.lock`, `slot-2.lock`): each of the loop's clones,
`--probe`'s, and the golden VM, which holds both while it's set up, so it never runs beside a clone.
Each slot's files end in its number (`clone-1`, `runners-1`, `loop-1.log`, `clone-1.log`; slot 2's
`-2`), as do its clones' names; the loop's own log is `loop.log`. `--probe` takes the slot the loop
doesn't use, or with two waits for the first one free: a slot gives it up between jobs, and at once
when its runner has no job. Each clone keeps `BUILD_MOJO_VM_CPUS` and `BUILD_MOJO_VM_MEMORY`, so two
want twice those: setting it up warns (and goes on) when the Mac's memory is under twice the VM's
and 8 GB for itself, or its physical cores under twice the VM's CPUs.

**The network:** each clone, and the golden VM while it's set up, runs on Tart's
[Softnet](https://github.com/openai/softnet), a packet filter between the VM and the Mac's network
that by default lets the VM send only to globally routable IPv4 addresses and to the Mac's side of
the VM network. Softnet filters by address, not by host name, and the hosts the jobs use (GitHub,
its actions, artifact and cache storage, crates.io, `static.rust-lang.org`, PyPI) are served from
CDNs' and clouds' shared ranges, so the policy can't be cut down to them. It keeps the VM off what
isn't the internet instead: on top of that default, the VM may open no connection to the Mac but
for DNS, which the Mac answers for it, nor to `10/8`, `172.16/12`, `192.168/16`, `169.254/16`,
`100.64/10` (carrier-grade NAT, and Tailscale's addresses), multicast (`224/4`) or any of the
Mac's own addresses, so no job reaches your local network, the Mac's own services or a tailnet;
the Mac's SSH into it stays open. Softnet passes no IPv6 at all. It has to run as root to make the
VM's network: the script installs it once, with your password for `sudo`, root's and set-user-ID in
a folder of root's (`/usr/local/libexec/build-mojo-softnet-<version>`), as Tart itself would, and the
loop checks it (its owner, mode and SHA-256) before each clone. Softnet also shortens macOS's DHCP
leases for VMs to 10 minutes, a setting of the Mac's.

**The guards:** the Macs are trusted to the logins each project's file lists (`trusted`: for
HudKata, the owner, `dongryphon`, and his agent's account, `donclaudio777`, whose fork his pull
requests come from), and two checks keep them so, by the one rule
([`route.sh`](../.github/actions/mac-runner/route.sh)): the routing action, which sends a run's jobs
to a Mac only when the run is trusted, and the runner's own job-started hook, the guard, in the
golden VM, which no job can change and which fails any job that isn't of a project that lists this
Mac, from its repository and its workflow file, one of its `jobs`, and on a push to its branch, a
run by hand by trusted logins, or a pull request by a trusted login whose head is the project's
repository or a trusted login's, its run's actor and triggering actor trusted too (who pushed to it,
and who re-ran it). Were the runners in the organization's Default group
(below, "When GitHub refuses the group"), any repository there could ask for their labels, and the
guard would be the only barrier. An organization's member or a collaborator is not enough. An
admin's approval before a fork's pull request runs is no barrier to count on: GitHub's default asks
it only of a first-time contributor, and HudKata's setting
([`scripts/repo-admin.sh`](https://github.com/MojoKata/HudKata/blob/master/scripts/repo-admin.sh)) of anyone outside the organization. As a pull request runs its own copy of
its workflow, and could ask for a Mac's labels itself, the barrier is the guard. The runner group
`build-mojo` is for the projects' repositories alone and allows public ones, as HudKata is: safe
here, as neither the routing nor the guard admits a job but a trusted login's. A job runs as the
clone's admin, with sudo, but with nothing of yours in it: no
secrets but its own runner's one-job registration and what the workflow gives it, nothing left by
the job before it, and only the network above. The VMs' SSH takes the script's own key alone
(`~/.build-mojo/mac/id_ed25519`), its password and keyboard-interactive login turned off once
that key is in, so the image's documented `admin`/`admin` gets no one in over the network.

**Turning it off:** `mac/runner.sh --stop` (back on with `mac/runner.sh`), or
`--remove` to take it all away, `~/.build-mojo/mac` with it, its diagnostics bundles too (and
`~/.build-mojo`, if nothing else is in it); Tart itself stays if it was yours. The script records the golden VM
it clones (`~/.build-mojo/mac/vm`) and configures, resizes, stops or deletes no other, stopping
at a VM of that name it didn't make (`BUILD_MOJO_VM` names another), and deletes only the clones and
runners it made; `--remove` deletes the image from Tart's cache only if that clone pulled it, not
one that was there already.

## The organization and its token

**The runner group.** Setting it up makes the organization's runner group `build-mojo`, or finds
it: for selected repositories (every projects file's, whichever Macs it lists, as each Mac's runners
take only the jobs for their labels and its guard only its projects'), public ones allowed, and
keeps its repositories in step with the projects files each time it runs. It does so on GitHub's
Free plan too: MojoKata's `build-mojo` group was made there. `--remove` deletes this
Mac's runners (by their names, which start with its ID, `~/.build-mojo/mac/mac-id`) and leaves the
group, as other Macs' runners are in it: the organization's Settings > Actions > Runner groups
deletes it once no Mac is left.

**When GitHub refuses the group** (a plan or policy that allows an organization no runner group but
its Default one), the runners fall back to that group. Setting it up tries `build-mojo` first each
time, whatever plan GitHub says the organization is on, and only when GitHub refuses the group with
a 403 or 422 that names the plan does it use the **Default group** instead: found by
GitHub's `default: true` (not by its name), made to allow public repositories (HudKata's jobs need
it). If GitHub refuses that too, setting it up stops and says what to do: in the organization's
Settings > Actions > Runner groups > Default, check *Allow public repositories*, then run it again.
Any other failure to make the group (the token's permission, anything else) stops it, and doesn't
fall back. Setting it up, `--status` and `--probe` say which group the runners are in
(`~/.build-mojo/mac/group`), and `--remove` leaves the Default group, the organization's own.

**What the Default group means:** every repository in the organization, not only the projects',
can target the runners' labels, so **the guard in the VM is the only barrier**. A job from a
repository that isn't a project's, or from an untrusted login, is refused by the runner's
job-started hook before any of its steps run: it costs that job's clone, and nothing more (no secret
is on the Mac or in the clone, and the clone is deleted after it). `--probe` checks, in a clone,
that the guard refuses a job of a repository that isn't a project's. Once GitHub allows the group,
the runners move to `build-mojo`, for the projects' repositories alone, the next time it's set up.

**The token.** Each Mac signs in with a fine-grained personal access token for the organization
whose only permission is the organization's *Self-hosted runners: Read and write*, which registers
and deletes its runners and keeps the runner group; nothing on a Mac needs a repository's
Administration or Variables. An owner of the organization makes it (its runners and groups are an
owner's to change):

1. Once, if the organization doesn't allow them yet: the organization's Settings > Personal access
   tokens > Settings, *Allow access via fine-grained personal access tokens* (and, if it asks for
   an administrator's approval of each, approve this one under *Pending requests* once it's made).
2. Your Settings > Developer settings > Personal access tokens > Fine-grained tokens > Generate new
   token: a name (`build-mojo, <the Mac>`), an expiration, **Resource owner: MojoKata**;
   **Repository access: Public repositories** (read-only, which reads the projects' repositories'
   IDs for the group, and their job needs, "Job needs on a Mac"; a private project's repository
   needs *Only select repositories* with it, Metadata and Contents read-only); **Permissions > Organization permissions > Self-hosted runners: Read and
   write**; nothing else. Generate it, and save it to a file, `token.txt`.
3. On the Mac, sign gh in with it, in build-mojo's own gh folder, and delete the file:

   ```sh
   GH_CONFIG_DIR=~/.build-mojo/gh gh auth login --with-token --insecure-storage < token.txt && rm token.txt
   GH_CONFIG_DIR=~/.build-mojo/gh gh auth status   # github.com: logged in, the token in hosts.yml
   ```

**build-mojo's own gh folder.** The token is a token of your own account, so signing gh in with it
in your usual gh config would replace your own login for that account; and gh keeps a token in
the keychain by host and account, not by config folder, so a second folder with the keychain would
replace that entry too. So `mac/runner.sh` uses a gh config folder of its own, `~/.build-mojo/gh`,
for every gh call it makes (whatever `GH_CONFIG_DIR` your shell has), and the loop's LaunchAgent
has it too; `--insecure-storage` keeps the token in that folder's `hosts.yml` (mode 0600, yours
alone) instead of the keychain. Your own gh login and its keychain entry stay as they are, and the
token there can do nothing but manage the organization's self-hosted runners. `GH_TOKEN` in a
LaunchAgent's environment instead would put the token in `~/Library/LaunchAgents` (a file other
programs of yours, and your backups, read) and in the environment of every program the loop
starts. Setting it up stops, printing the command above, while that folder has no login; `--remove`
leaves it, for setting a Mac up again (`rm -rf ~/.build-mojo/gh` deletes it). Setting it up checks
that gh lists the organization's runner groups by that folder's login (not only by a `GH_TOKEN` of
the shell it runs in), then that it makes a just-in-time runner in the group (one for the check, with a label
no job asks for, deleted at once), and stops with what to do when it can't. When the token
expires, the loop gets no runner (`~/.build-mojo/mac/loop-1.log`: "GitHub gave no just-in-time
runner"): make another and sign in with it again.


## The projects on a Mac

A Mac serves the projects whose files list it (`macs`, by its name: `apple-silicon`, `intel`).
Setting it up checks every projects file as build-mojo's CI does, stops if none lists this Mac, and
sets the golden VM up with them: the routing action's rule, `route.sh`, is its guard, with the files
beside it, and the files it was set up with are recorded (`~/.build-mojo/mac/projects`). The loop
reads that record: each clone's runner carries the labels of every project that lists this Mac, for
it. So **a project added or changed needs `mac/runner.sh` run again**, on each Mac it lists (and on
one Mac when a repository is added or removed, for the group). Setting it up says which files
changed since the golden VM was set up; `--status` and `--probe` say when the checkout's differ from
the golden VM's. Taking a Mac out of service needs no run on the Mac: the routing action reads
`master`'s files at each run, so a commit that takes it out of `macs` sends that project's next
jobs to GitHub's runners (`--stop` then frees the Mac itself).

## Job needs on a Mac

The golden VM carries what the jobs of the projects that list this Mac need, as each project says
in its own `.build-mojo/project.json` ([build-mojo](../README.md), "Job needs"), so a job builds at
once instead of downloading its toolchain first, and the Mac does that work once, not for each job.
Setting it up reads each of those files from the project's repository at its `branch`, through
GitHub's API by build-mojo's gh login (a 404: the project needs nothing), and the toolchain file it
names from the same branch. A file it can't use stops it, naming the project and the file, before
anything on the Mac changes.

In the golden VM, after rustup (pinned, its `rustup-init` checked by its SHA-256): each project's
toolchain file copied into a folder of its own, where admin's `rustup toolchain install` reads it
itself (its channel, components and profile; `--no-self-update`, so rustup stays at its pin), for
the jobs. A toolchain is rustup's signed download, with no build script to run. The same on Tart
and on Fusion: it's part of step 5's provisioning, over SSH.

**The crates are built by a user without sudo.** A crate's build scripts are code of the crate's
and its dependencies', so they run as `_buildmojo`, a user the provisioning makes once in the
golden VM with `dscl` (which needs only admin's sudo over SSH, headless, where `sysadminctl
-addUser` wants a password and may ask for a secure token): hidden (a UID under 500), no password,
no shell (`/usr/bin/false`: sudo runs its builds directly), in no admin group and with no sudo, which
the provisioning checks, along with its not being able to write admin's home, `~/.cargo`,
`~/.cargo/bin` or `~/.rustup`. Its home, `/private/var/build-mojo-build`, holds its own rustup (from
the same pinned `rustup-init`) and its own copy of each project's toolchain, installed from the
same file, rather than read access to admin's: so the builds never need admin's home opened to
them. Each crate is built as it, `sudo -u _buildmojo -H env -i ... cargo install --locked CRATE
--version VERSION --root <its own folder>`, with a clean environment and the system's folders for
the compiler and linker. Then admin copies only the binaries into its own `~/.cargo/bin`, which the
build user can't write, each recorded in `~/.build-mojo-crates` (the binary, its crate and
version). A binary whose name is already a command on the jobs' `PATH`, rustup's own `cargo` or the
system's `cat`, say, other than an earlier copy of the same crate's, stops the setting up, naming
the project, the crate and the binary, before anything is copied.

**The jobs' `PATH`.** The runner's `.env` gives every job the provisioning's `PATH`,
`~/.cargo/bin` first, then Homebrew's and the system's. A clone's just-in-time runner starts by
`run.sh`, which reads no `.path` (only the runner's service does), but its listener sets each line
of `.env` in its environment, which every step inherits. `--probe` checks, in its clone, that
`PATH` and what's on it: rustup, cargo, git, jq, the compiler, Python, each project's toolchain
(installed, so rustup installs nothing) and each of its crates' binaries, as recorded, the ones the
jobs' `PATH` finds.

**When the needs change.** What the golden VM was given is recorded (`~/.build-mojo/mac/needs`: for
each project, its needs file and its toolchain file by their SHA-256, or `none`). Setting it up
gives them again only when they differ from that record, or when the golden VM is made anew, and
otherwise installs nothing new. `--status` and `--probe` read them again and say when they differ
from what the golden VM has, and that `mac/runner.sh` gives it them. Until then the jobs still
work: rustup installs the toolchain their `rust-toolchain.toml` names, and they install their own
tools, as on GitHub's runners, which is slower.

## An Intel Mac

Tart can't run a macOS VM on an Intel Mac (Apple's Virtualization framework runs macOS guests only
on Apple silicon), so there the script uses [VMware Fusion](https://www.vmware.com/products/desktop-hypervisor/workstation-and-fusion),
free from Broadcom, which runs macOS 26 (Tahoe) guests only on Intel. Everything but the tool is
the same: the golden VM's setting up over SSH, the just-in-time runner, the guard, the grants and
the loop. The jobs it takes are the Intel ones (`macos-26-intel`), its name in the
projects files `intel`, and its runners labelled `X64` and with the projects' labels for it
(`hudkata-mac-intel`). Fusion has no Softnet, so **pf keeps its clones off
the Mac's local network and its own services** instead (below, "The network on Intel"). While that
can't be shown, setting it up stops once the golden VM is ready, the loop refuses to run a job on
Fusion, and `--status` and `--probe` both say why. The guard would still refuse any job that isn't
from the projects' trusted logins.

What to install first, on the Intel Mac (macOS 26, 64 GB is room for two VMs):

1. VMware Fusion, from Broadcom's support portal (a free Broadcom account), into `/Applications`
   (`BUILD_MOJO_FUSION_APP` names another place). Open it once, and give it the permissions it asks
   for. The script doesn't install it, and stops without it, saying where to get it.
2. Apple's installer for macOS 26: in Terminal, `softwareupdate --list-full-installers` lists them,
   and `softwareupdate --fetch-full-installer --full-installer-version 26.x` (the newest 26 it
   lists) puts *Install macOS Tahoe* in `/Applications` (`BUILD_MOJO_MACOS_INSTALLER` names another).
3. `gh`, logged in by the organization's token (above, "The token"), as on Apple silicon.

The script installs one thing as root itself, with your password for `sudo`, once: the pf anchor's
LaunchDaemon, with the route and DNS it adds to Fusion's DHCP (below, "The network on Intel"), as on
Apple silicon it installs Softnet.

Then run `mac/runner.sh --probe` in Terminal. There is no pinned Intel image like Cirrus
Labs', so the first time, the script makes the golden VM itself in `~/.build-mojo/mac/fusion`:

- **An install image**, made from the installer with `createinstallmedia` (sudo asks for your
  password, and macOS may ask to let Terminal reach a removable volume). It is a little larger than
  the installer, and deleted once the golden VM is ready.
- **A disk**, `BUILD_MOJO_VM_DISK` GB (100 by default), set when it's made: once clones link to the VM
  its disk can't grow.
- **A `.vmx`** for macOS (guest type `darwin25-64`; `BUILD_MOJO_FUSION_GUEST_OS=darwin24-64` if your
  Fusion doesn't know it) of `BUILD_MOJO_VM_CPUS` CPUs (4) and `BUILD_MOJO_VM_MEMORY` MB (16384, so two VMs
  fit in 64 GB). It is on build-mojo's own host-only network (`vmnet77`, say: below, "The network on Intel"), with
  no shared folders, drag and drop or clipboard.

It then starts the VM in Fusion's window, for what Cirrus Labs' image templates did for Tart. You
do this once, by hand, as the script also prints it. The VM is slow to draw (macOS guests get no
graphics acceleration in Fusion), so give each click a few seconds.

**In the installer, before installing:**

1. Choose your language, then in the menu bar **Utilities > Terminal**, and type `csrutil disable`
   (SIP off, so the grants can be written). Answer `y`, wait for "System Integrity Protection is
   off", and quit Terminal.
2. **Disk Utility:** View > Show All Devices, select the VMware disk at the top, and **Erase** it:
   name `Macintosh HD`, format **APFS** or **APFS (Case-sensitive)**, scheme GUID Partition Map.
   Quit Disk Utility. (Either works. Cirrus Labs' image on Apple silicon is case-insensitive, like most
   users' Macs, so a case-sensitive Intel VM has CI cover both. `--probe` says which each VM has.)
3. **Install macOS Tahoe**, onto Macintosh HD. It restarts by itself (30 to 60 minutes).

**In Setup Assistant,** skip everything you can (Apple Account: Set Up Later; Siri, Screen Time and
the like: Not Now; Location Services and analytics off), and:

4. Create the account: full name `admin`, account name `admin`, password `admin`, the image's
   documented user on Apple silicon too. The script turns SSH by password off once its key is in,
   and logs admin in by itself.
5. Leave FileVault off. If a screen hangs (Update Mac Automatically has, waiting on Apple's servers),
   restart the VM from Fusion's menu, Virtual Machine > Restart: the account is already made, so it
   comes back at the desktop or the remaining screens.

**In macOS:**

6. **System Settings > General > Sharing:** turn **Remote Login** on.
7. Optional, for a slow VM: **System Settings > Accessibility > Display > Reduce transparency**.
8. **VMware Tools, for the screen's size.** macOS has no VMware display driver, so without Tools it
   stays at 1024 × 768. Fusion's Virtual Machine > Install VMware Tools offers the Tools disc image's
   download (no sign-in needed): put it in the VM's CD/DVD drive (Virtual Machine > Settings >
   CD/DVD), run its installer in the VM, allow its system software in System Settings > Privacy &
   Security, and restart. The setup then sets the screen to `BUILD_MOJO_VM_DISPLAY` (1920 × 1080)
   at each login, by Tools' `vmware-resolutionSet`, and `--probe` reports each clone's.

Once these are done the script restarts the VM headless and carries on over SSH. To change the
golden VM by hand afterwards (its resolution, say): start it from Fusion's Window > Virtual Machine
Library, make the change, shut it down from inside, then run `mac/runner.sh`, which sets it up again
and takes its snapshot again, so the clones get the change.

Without VMware Tools the VM still works at 1024 × 768: the script finds the VM's address from VMware
Tools if it's there, else from Fusion's DHCP lease for
the VM's MAC address (`/var/db/vmware/vmnet-dhcpd-vmnet77.leases`, for its network; `BUILD_MOJO_FUSION_LEASES` names
another). The VM's memory isn't backed by a file on the Mac's disk (`mainMem.useNamedFile = "FALSE"`),
which Fusion does by default and which slows the VM.

The script waits up to 3 hours for the VM's SSH, then goes on by itself. Stopped, it leaves the VM
running, and picks up from there when run again. Next it sets the VM up over SSH, as on Apple
silicon:

- passwordless sudo for admin
- a check that FileVault is off
- sleep and the screen lock off
- the time zone UTC, as GitHub's runners keep it
- automatic updates off, so a clone runs the golden VM as it was set up
- the command line tools, from Apple's software update
- python.org's Python (pinned by its SHA-256, as the macOS Python is too old for the packaging)
- the Intel builds of rustup and GitHub's runner, and what the projects' jobs need (above, "Job
  needs on a Mac")
- the guard, the LaunchAgent and the grants

Then it shuts the VM down from inside, detaches and deletes the install image, takes the snapshot
`build-mojo-ready` that each clone links to (`vmrun clone ... linked`: a clone takes only what its job
writes), and records it as ready. A later `--probe` reuses it, and `mac/runner.sh` sets it
up again.

**The network on Intel.** Fusion's clones are on a host-only network of build-mojo's own, not on
Fusion's NAT network, `vmnet8`, nor on its own host-only one, `vmnet1` ("Private to my Mac"), which
the script leaves as Fusion has it.

*build-mojo's network.* The first `mac/runner.sh` (or `--probe`) makes it in Fusion's networking
file (`/Library/Preferences/VMware Fusion/networking`), with `sudo`, as Fusion writes a host-only
network's lines: DHCP on, a /24, a UUID of its own, a virtual adapter. Its number is the first from
`vmnet77` with no line in that file, and its subnet the lowest /24 from `172.22.0.0` to
`172.31.255.0` that no network in the file, no address of the Mac's and no route of its has. Then
Fusion's `vmnet-cli --configure` writes its DHCP's file, and Fusion's networking restarts. If
Fusion refuses it, the script stops with Fusion's message, and the file is as it was. Its lines are
recorded (`~/.build-mojo/mac/network`), and every run after uses that network alone: if its lines
are gone or changed (Fusion's Settings > Network, say), the script stops and says so, and the loop
runs no job, as it never takes over a network someone else changed. `--status` names it (`Fusion
vmnet77, 172.22.0.0/24, build-mojo's own`), and `--remove` takes it out of the
file, with its folder, and restarts Fusion's networking.

*When the networking file needs a cleanup.* What the script won't touch, it leaves for you, and
says so: setting it up, `--probe`, `--status`, the loop's log and `--remove` name the file, the
network's number and its lines, and give the commands that delete them and its folder
(`sudo sed -i '' '/^answer VNET_77_/d' ...`, `sudo rm -rf .../vmnet77`) and restart Fusion's
networking as the script does (`vmnet-cli --configure`, `--stop`, `--start`, under sudo). That's
its own network's lines once someone else changed them (setting it up stops; `--remove` leaves
them), its folder if its lines are gone, and the lines of a network like build-mojo's that no run
recorded (`vmnet77` or later, its subnet in `172.16.0.0/12`: a run stopped between Fusion's taking
it and its record), which is a warning only: the script carries on with the next number free.

*Why not Fusion's NAT.* On `vmnet8` the VMs' gateway is VMware's own NAT, `vmnet-natd`, which runs
as root at the subnet's second address (`.2`), not the Mac's side at `.1`. It takes the VMs' frames
off vmnet's bridge itself and opens its own connections from the Mac, so pf only ever sees the
Mac's own traffic. A pf anchor on `vmnet8` (as the script first had) blocked the clones from the Mac,
but the owner's clones still reached his router, through `vmnet-natd`.

*What replaces it.* A host-only network has no `vmnet-natd`: every packet from a VM enters the Mac's
own kernel on vmnet's bridge (`bridge100`, say; its name differs from Mac to Mac) and is routed by
it. So the Mac does the NAT itself, and pf sees each packet in on the bridge before it's forwarded:

- **IP forwarding** on (`sysctl net.inet.ip.forwarding=1`), recorded when the script turned it on,
  so `--remove` turns it off again (and never when it was on already).
- **NAT**, in the anchor `com.apple/build-mojo`, under the `nat-anchor "com.apple/*"` that macOS's
  own `/etc/pf.conf` already has (so that file isn't edited): `nat on <the default route's
  interface> inet from <the subnet> to any -> (<that interface>)`, following the default route as it
  moves between Wi-Fi and Ethernet.
- **A route and DNS** for the VMs. Fusion's DHCP for a host-only network gives a VM its address and
  the Mac's side for DNS, but no route. Its `dhcpd.conf` (`/Library/Preferences/VMware
  Fusion/vmnet77/dhcpd.conf`, for build-mojo's network) says it may be changed outside its "DO NOT MODIFY SECTION", which Fusion
  writes again, keeping the rest. The script adds a block before that section,
  `option routers <the Mac's side>;` and `option domain-name-servers <the Mac's side>;`, then
  restarts Fusion's networking (`vmnet-cli --stop`, `--start`) so its DHCP reads it. DNS asked of
  the Mac's side is sent on by pf (`rdr`, under `rdr-anchor "com.apple/*"`) to `1.1.1.1`
  (`BUILD_MOJO_FUSION_DNS`), through the NAT, so nothing of the Mac's answers it.

Nothing changes in the VMs themselves: they stay on DHCP. The golden VM's setup checks, over SSH,
that its route is the Mac's side and that it reaches GitHub. The script makes the golden VM with its
adapter on that network (`ethernet0.connectionType` `custom`, `ethernet0.vnet` its vmnet, as Fusion
writes a network that isn't one of its own), and the clones get the same adapter. It moves no VM: a
golden VM found on another network (its adapter changed by hand) stops `mac/runner.sh` and
`--probe`.

*The rules*, for traffic the VMs start:

- **Pass:** DHCP (UDP 68 to 67) to the Mac's side, DNS to the Mac's side (sent on to `1.1.1.1`), and
  everything else to the internet, which is what the jobs need (GitHub, its actions, artifact and
  cache storage, crates.io, `static.rust-lang.org`, PyPI). As with Softnet, these are served from
  CDNs' and clouds' shared ranges, so the rules go by what isn't the internet, not by host name.
- **Refuse at once** (a reset, so a job fails fast rather than waits): anything else to the Mac's
  side, or to any of the Mac's own addresses; anything to `10/8`, `172.16/12`, `192.168/16`,
  `169.254/16`, `100.64/10` (carrier-grade NAT, and Tailscale's addresses), loopback, multicast
  (`224/4`), broadcast and the rest of IANA's ranges that aren't the internet (`0/8`, `192.0.0/24`,
  the documentation ranges, `198.18/15`, `240/4`), as Softnet's default refuses them. So no job
  reaches your local network, your router, the Mac's own services or a tailnet.
- **Drop:** IPv6 from the VMs (Softnet passes none either), any packet whose source isn't a VM's
  address on the network, and any packet from a VM's address that comes in from outside, so the NAT
  is the VMs' alone.
- **The Mac's own connections** to the VMs (its SSH into each clone) pass, and their replies come
  back by pf's state; nothing from your local network reaches a VM.

Every VM on that network is under these rules; your own VMs on Fusion's networks aren't.

A LaunchDaemon of root's, `com.mojokata.build-mojo.mac.pf`, keeps it so, since the script itself
runs as you and can't run `pfctl`. At load and every 60 seconds it finds the network (its subnet in
`/Library/Preferences/VMware Fusion/networking`, its interface by the subnet's first address in
`ifconfig`, as vmnet makes and deletes the bridge as VMs start and stop) and the default route,
loads the rules again when pf's differ from them, keeps pf enabled by a hold of its own (`pfctl -E`'s
token, given back by `--remove`), keeps IP forwarding on, checks that Fusion's DHCP still has the
route and DNS, and writes what it did to `/var/run/build-mojo-pf.status`, readable by all: the time,
the network, the interface, the subnet, the gateway, the NAT's interface and the rules' SHA-256, or
an error (its log, `/var/log/build-mojo-pf.log`). When anything fails it turns forwarding off again,
if it turned it on, so nothing is routed while the rules may not hold. Its program is a copy of the
script's own text, root's, in `/Library/Application Support/build-mojo` (not `/usr/local`, which
Homebrew makes yours, so that nothing running as you can have root run another program), and its
plist is in `/Library/LaunchDaemons`. The block in `dhcpd.conf` and Fusion's restart are done by that
program run with your `sudo` as the script installs it, not by the LaunchDaemon, so Fusion's
networking restarts only when you run the script; if Fusion writes the file again without the block
(a change in its Settings > Network), the LaunchDaemon says so, the loop runs no job, and
`mac/runner.sh` puts it back (sudo again).

The loop clones the golden VM only while the LaunchDaemon's program is the script's (by its SHA-256)
and its status is under 3 minutes old, has no error, says pf is enabled and forwarding on, and is for
the network and the default route as they are now, with the rules the script makes for them. Then,
before a clone gets its runner, it checks from inside the clone that the clone can't connect to the
Mac (at its side of Fusion's network and at its address on your local network, on SSH's port and on
another port it listens on) nor to your router, and that it does reach the internet
(`api.github.com` port 443, by its DNS), so a broken NAT stops it too; a clone that fails any gets no
runner. `--status` shows the anchor's state.

What's by hand: nothing but your password for `sudo`, as the script asks.

To check it by hand on the Mac:

```sh
sudo pfctl -a com.apple/build-mojo -s rules   # the filter, as pf has it
sudo pfctl -a com.apple/build-mojo -s nat     # the NAT, and DNS sent on
sudo pfctl -s nat                             # nat-anchor and rdr-anchor "com.apple/*", macOS's own
sysctl net.inet.ip.forwarding                 # 1
sudo pfctl -s info | head -n 1                # Status: Enabled
cat /var/run/build-mojo-pf.status             # what the LaunchDaemon last did
sudo launchctl print system/com.mojokata.build-mojo.mac.pf
grep VNET_77_ '/Library/Preferences/VMware Fusion/networking'   # build-mojo's network (its number: --status)
grep -A6 'build-mojo: begin' '/Library/Preferences/VMware Fusion/vmnet77/dhcpd.conf'
```

and from inside a running clone (`--probe` does this): `route -n get default` names the Mac's side
of build-mojo's network (`172.22.0.1`, say), `nc -z -G 5 <the Mac's side> 22` and `nc -z -G 5 <your router> 80` both
fail, and `curl -fsS https://api.github.com/zen` works.

**What `--probe` reports**, a line for each step, `ok`, `FAIL` with what to do, or `WARN`:

1. The Mac: its chip, macOS, the login session, and Fusion's version and `vmrun`. The pf anchor's
   LaunchDaemon is installed first, if it isn't (sudo asks for your password).
2. `gh`: it lists the organization's runner groups, by its own login, the projects that list
   this Mac, what their jobs need (`FAIL` for a needs file setting it up would stop on), and,
   while its runners are in the organization's Default group, what that means. A FAIL here
   doesn't stop the probe, which changes nothing on GitHub.
3. The golden VM: ready from before, or set up as above.
4. A clone of it, linked to the snapshot: cloned, started headless (`vmrun start ... nogui`), its
   IP (from VMware Tools, else Fusion's DHCP lease) and its SSH, each within 5 minutes, by the
   script's key and the golden VM's host key.
5. In the clone: macOS 26 on `x86_64`, SIP off, admin logged in by itself, SSH by key alone, the
   jobs' `PATH` from the runner's `.env` and the tools the jobs use on it, what the projects' jobs
   need (when it's what the golden VM was given; else a `WARN` that it differs), GitHub's runner with none registered, the guard with the routing rule and the
   projects files, that the guard refuses a job of a repository that isn't a project's (the only
   barrier, with the Default group), and the runner's LaunchAgent in admin's GUI session.
6. The 30 grants in each of TCC's two databases, and the grants as macOS applies them. A one-shot
   LaunchAgent in admin's GUI session runs `/bin/bash`, as the runner's does, and asks for
   Accessibility, Screen Recording and Apple Events to System Events.
7. That the clone reaches GitHub.
8. The network: `ok`, the pf anchor on the clone's interface and its NAT's, then a line for each
   place the clone can't connect to (`ok`), or can (`FAIL`), each saying whether the Mac itself
   reaches it there (else the check shows little), and one for the internet, which it must reach
   (`FAIL` if the NAT doesn't carry it); or `WARN`, not isolated, saying why, while the
   LaunchDaemon's status doesn't show it.
9. The clone stopped (`vmrun stop ... hard`) and deleted (`vmrun deleteVM`).

It ends with `ok the probe: every step ok`, or a `FAIL` and exit status 1. `--status` shows the
golden VM (and whether it's waiting for you in its window), its projects, build-mojo's network, the LaunchDaemon, the network (isolated,
on which interface and subnet, its NAT's interface, or not and why), and the loop and each runner's health. `--remove` deletes
the golden VM, its clones and the install image; unloads the LaunchDaemon, turns IP forwarding off
if it turned it on, empties the anchor and its NAT (`pfctl -a com.apple/build-mojo -F all`), gives
back its hold on pf, deletes its program, plist, status and log, and takes build-mojo's network out of
Fusion's networking file, with its folder, restarting Fusion's networking (sudo asks for your
password); deletes this Mac's runners in the organization; and
leaves Fusion, the installer and the runner group.

## A Mac set up before build-mojo#15 (temporary)

`mac/runner.sh --fix-legacy` is for the one Mac set up before build-mojo had a network of its own
in Fusion (the owner's Intel MacBook), run once, and goes in a later pull request. On that Mac,
`mac/runner.sh` and `--probe` stop and point at it. It does only what that Mac needs to be as
setting it up now expects, each step checked first, so running it again is harmless:

1. The golden VM's record, if there's none and the VM is clearly the script's (its key reached it,
   and the loop's LaunchAgent names it).
2. build-mojo's network in Fusion, as setting it up makes it (above, "The network on Intel").
3. The golden VM's network adapter moved from `vmnet1` onto it, while the VM is shut down, and its
   snapshot taken again.
4. `vmnet1`'s `dhcpd.conf` as Fusion had it: the block the earlier setup wrote taken out, and
   Fusion's networking restarted (sudo asks for your password).
5. The old layout's records nothing reads any more deleted (`repo`, `golden`, `health`,
   `watchdog.log`), each if it's there.
6. Slot 1's files renamed to their `-1` names (`phase-1`, `healthy-1`, `clone-1.log`, ...).

It stops while the loop or the golden VM runs. Then `mac/runner.sh` sets the Mac up, and
`mac/runner.sh --probe` checks it.

## Its own checks

On any machine with a POSIX shell and Python 3, from this repository's top folder:

```sh
sh -n mac/runner.sh                          # its syntax
shellcheck -s sh mac/runner.sh               # its lints
python3 -m unittest discover -s mac/tests    # against stand-ins for macOS's, gh's, ssh's, pf's and Fusion's commands
TEST_SH=bash python3 -m unittest discover -s mac/tests   # the same, by bash as sh (dash: TEST_SH=dash)
TEST_SH=bash python3 tests.py                # every part's tests, each in a process of its own, several at once
```

gh's stand-in, `mac/tests/fake_gh.py`, is GitHub's API for the organization's runner groups and
runners, and for the projects' repositories' files, as a state file the tests set and read.

The tests check what the script asks of each command, not what the commands do on a Mac, which is
for a Mac to show (`--probe`). CI (`.github/workflows/ci.yml`) runs the same on every pull request
and push to `master`; its `ci` job passes only when they did.
