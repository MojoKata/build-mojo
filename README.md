# build-mojo

Self-hosted CI runners for the MojoKata organization's projects: GitHub Actions jobs that GitHub's
own runners can't take well (a Mac's own desktop, say) run on machines of the organization's own,
each job in a fresh virtual machine made for it and deleted after it. It is free software under the
GPL, version 3 ([`LICENSE`](LICENSE)).

- [`mac/`](mac/README.md): a Mac's runner, `mac/runner.sh`, for an Apple silicon Mac (by
  [Tart](https://tart.run)) or an Intel Mac (by VMware Fusion), registered with the organization,
  in its runner group `build-mojo` for the projects' repositories alone (made on MojoKata's Free
  plan too), or, only if GitHub refuses a group of its own (a plan or policy that doesn't allow
  one), in its Default group, where every repository in the organization can target the runners'
  labels and the guard in each VM is the only barrier ([`mac/README.md`](mac/README.md), "When
  GitHub refuses the group").
- [`projects/`](projects): who may use the Macs, a file for each project (below, "The projects").
- [`.github/actions/mac-runner`](.github/actions/mac-runner/action.yml): the routing action a
  project's workflow uses to send its Mac jobs to the Macs or to GitHub's (below, "The routing
  action").
- Windows: to come, in a `windows/` beside `mac/`.

Each part holds its script, its README or header, and its tests; CI (`.github/workflows/ci.yml`)
checks them on every pull request and push to `master`: the scripts' syntax and lints, every
projects file, and the tests, each by dash and by bash. [`tests.py`](tests.py) runs every part's
tests, each in a process of its own, several at once (`TEST_SH=dash python3 tests.py`: by dash).

## The projects

A project the Macs serve has a file here, `projects/<name>.json`, its name of `a-z`, `0-9` and `-`
(the name the routing action's `project` input takes). It says who may use the Macs, and which of
its jobs go to which Mac. [`projects/hudkata.json`](projects/hudkata.json):

```json
{
  "repo": "MojoKata/HudKata",
  "trusted": ["dongryphon", "donclaudio777"],
  "macs": ["apple-silicon", "intel"],
  "labels": {
    "apple-silicon": ["self-hosted", "hudkata-mac"],
    "intel": ["self-hosted", "hudkata-mac-intel"]
  },
  "workflow": ".github/workflows/ci.yml",
  "jobs": ["unit", "macos"],
  "branch": "master"
}
```

- `repo`: the project's repository, `OWNER/NAME`, one file each.
- `trusted`: the GitHub logins trusted with the Macs: here the owner and his agent's account, whose
  fork his pull requests come from.
- `macs`: the Macs that take its jobs, by name: `apple-silicon`, `intel`. Empty, none does. Only the
  Macs listed get its jobs, so a Mac is **taken out of service** by a commit here that takes it out
  of `macs`: the routing action reads `master`'s file at each run, so the next run's jobs go to
  GitHub's runners at once, whatever the Mac or the project's submodule has. HudKata lists both. A
  listed Mac that's down holds its jobs until it's back: they don't fall back to GitHub's runners.
- `labels`: each Mac's runner labels for the project, `self-hosted` and at least one of the
  project's own: what its jobs' `runs-on` asks for when they go to that Mac, and what that Mac's
  runners carry (a Mac serving several projects carries the labels of each that lists it).
- `workflow`, `jobs`, `branch`: what the Macs' guard admits, as the routing does: runs of that
  workflow file, those of its jobs (by their IDs), and pushes to that branch.

The trust, the same in the routing action and in the Macs' guard: a run in the project's repository,
from its workflow file, that is a push to its branch; a run by hand (`workflow_dispatch`) started and
run by trusted logins; or a pull request by a trusted login whose head is in the project's
repository or in a trusted login's (a fork of his), its run's actor and triggering actor trusted too
(who opened it or pushed to it, and who re-ran it). Logins and repositories compare without case.
Nothing else is trusted: another login's pull request, another login's push to a trusted login's
pull request or re-run of its run, a fork's own runs, another event.

CI checks every file strictly (`.github/actions/mac-runner/route.sh check --strict projects/*.json`:
the fields there and of their shapes, no other, the Macs by their names, each one's labels with
`self-hosted` and one of the project's own, no repository twice), as `mac/runner.sh` does before it
sets a Mac up. A file added or changed needs `mac/runner.sh` run again on the Macs it names (and on
any one Mac for a repository added or removed, which the organization's runner group follows): the
golden VM's guard and the runners' labels come from the files the Mac was set up with
([`mac/README.md`](mac/README.md), "The projects on a Mac").

## Job needs

The Macs' rule is the fastest build with the least load on the Mac: a Mac's golden VM carries
whatever the jobs of the projects that list it need, so no job downloads its toolchain each time. A
project says what its jobs need in its own repository, beside its code, in `.build-mojo/project.json`
on its `branch` (its projects file's). HudKata's:

```json
{ "rust": { "toolchain-file": "rust-toolchain.toml" }, "cargo-install": ["cargo-llvm-cov@0.9.4"] }
```

- `rust.toolchain-file`: the path, in the project's repository, of its `rust-toolchain.toml` (or
  `rust-toolchain`), so the version is written once. The golden VM gets that toolchain as rustup
  reads the file itself: its channel, components and profile.
- `cargo-install`: crates as `CRATE@VERSION`, an exact version, each built by that toolchain
  (`cargo install --locked CRATE --version VERSION`), and its binaries put in `~/.cargo/bin`, on the
  jobs' `PATH`. It needs `rust.toolchain-file`.

Every key is optional (`{}` needs nothing), and no file at all (a 404) needs nothing too.
`mac/runner.sh` reads each file through GitHub's API with the Mac's token (which reads public
repositories), only for the projects that list that Mac, and checks it strictly: a key it doesn't
know, or an entry not of its shape, stops the Mac's setting up, naming the project and the file,
before anything on the Mac changes. A needs file grants no trust: who may use the Macs is this
repository's projects files' alone. A toolchain comes from rustup's own signed downloads, with no
build script. A crate's build scripts do run in the golden VM as it's set up, but as a user of its
own with no sudo and in no admin group, which can write nothing of the jobs' user's or the
system's, so they can't change the golden VM. What's shared with the jobs is only the
binaries they built, copied out into `~/.cargo/bin`; one whose name is already a command on the
jobs' `PATH` (other than an earlier copy of the same crate's) stops the setting up instead.

A change to a project's needs needs `mac/runner.sh` run again on the Macs that list it, as a
projects file's does; `--status` and `--probe` say when a Mac's golden VM has other needs than the
project's branch. Until then its jobs still work, slower: they install what they need themselves, as
on GitHub's runners (rustup reads their `rust-toolchain.toml`). [`mac/README.md`](mac/README.md),
"Job needs on a Mac", says how a Mac gives them to its golden VM.

## The routing action

A project takes build-mojo as a git submodule (at `build-mojo/`, say), and a job of its workflow
uses the action from the submodule's path, then its Mac jobs' `runs-on` read its outputs:

```yaml
jobs:
  macs:
    runs-on: ubuntu-24.04
    permissions:
      contents: read
    outputs:
      apple-silicon: ${{ steps.macs.outputs.apple-silicon }}
      intel: ${{ steps.macs.outputs.intel }}
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          persist-credentials: false
      - run: git submodule update --init --depth 1 build-mojo
      - id: macs
        uses: ./build-mojo/.github/actions/mac-runner
        with:
          project: hudkata

  unit:
    needs: macs
    strategy:
      matrix:
        os: [ubuntu-24.04, macos-26, macos-26-intel]
    runs-on: ${{ matrix.os == 'macos-26' && fromJSON(needs.macs.outputs.apple-silicon) || matrix.os == 'macos-26-intel' && fromJSON(needs.macs.outputs.intel) || matrix.os }}
```

**Inputs:**

- `project` (required): the projects file's name, `hudkata` for `projects/hudkata.json`.
- `github-token` (the run's own `github.token` by default): reads that file from build-mojo's
  `master` through GitHub's API. A fork's pull request's run has a token too, read-only, and it
  reads a public repository; it needs no secret and no repository variable, which a fork's run
  doesn't get.

**Outputs:**

- `apple-silicon`, `intel`: each Mac's `runs-on`, as JSON for `fromJSON`: the project's labels for
  that Mac (`["self-hosted","hudkata-mac-intel"]`) when the project lists that Mac and the run is
  trusted, else GitHub's image, `"macos-26"` or `"macos-26-intel"`.
- `trusted`: `true` or `false`, the run's trust (above).
- `why`: a line for the log: why the run is trusted or not, and where the projects file came from.

It reads `projects/<project>.json` from build-mojo's `master` at run time, so a change here applies
to the next run of every project, whatever their submodules pin. When GitHub's API doesn't answer,
it reads the file in its own checkout (the project's submodule) instead, says so (a warning), and
goes on; a 404 is an answer (the project isn't on `master`), so its jobs go to GitHub's runners.
With neither file, the step fails rather than guess. It decides the trust from the run's own
environment (the event, the repository, the workflow, the actor and the triggering actor, and the
pull request's author and head repository) as the Macs' guard does: both are its one rule,
[`route.sh`](.github/actions/mac-runner/route.sh), whose header says it in full, with its tests
beside it. It has shell steps only, uses no other action, and writes nothing but its outputs.

**Static routing:** a trusted run's jobs for a listed Mac always go to that Mac. While the Mac is
down (asleep, its loop stopped) they wait for it, and GitHub fails them after a day; there's no
switch that sends them to GitHub's runners meanwhile. Taking a Mac out of `macs` is the switch.

## The contract

A project's workflow depends on the labels, the projects files' fields and the action's inputs and
outputs, at whatever build-mojo its submodule pins, while the action reads `master`'s files; and
its `.build-mojo/project.json` on the keys of the job needs. So each of these changes only by adding
beside the old (a new label, field, input, output or key), and the old is removed only once every
project has moved off it. A new key of the job needs is first allowed by `mac/runner.sh`, and a
project uses it only once the Macs that list it have that `mac/runner.sh`, as an older one stops on
a key it doesn't know. The action reads a field it doesn't know as
nothing (a newer file still reads with an older action), and the strict check, build-mojo's own, is
where a new field is first allowed.
