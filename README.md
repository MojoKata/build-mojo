# build-mojo

Self-hosted CI runners for the MojoKata organization's projects: GitHub Actions jobs that GitHub's
own runners can't take well (a Mac's own desktop, say) run on machines of the organization's own,
each job in a fresh virtual machine made for it and deleted after it. It is free software under the
GPL, version 3 ([`LICENSE`](LICENSE)).

- [`mac/`](mac/README.md): a Mac's runner, `mac/runner.sh`, for an Apple silicon Mac (by
  [Tart](https://tart.run)) or an Intel Mac (by VMware Fusion). Today it serves one repository,
  [MojoKata/HudKata](https://github.com/MojoKata/HudKata).
- Windows: to come, in a `windows/` beside `mac/`.

**To come, not built yet:** the step from one repository per machine to the organization. A
project's trust and routing items (whose jobs a runner takes, and which of its jobs go to it) are
to live here, in build-mojo, and its jobs' needs (the tools, the grants, the platforms) in the
project's own `.build-mojo/project.json`. Until then, `mac/runner.sh` serves the one repository it
is set up for, and that repository's workflow chooses the runner (`mac/README.md` says how).

Each platform's folder holds its script, its README and its tests; CI (`.github/workflows/ci.yml`)
checks them on every pull request and push to `master`.
