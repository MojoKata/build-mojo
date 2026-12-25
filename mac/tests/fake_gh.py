"""A stand-in for `gh api` as mac/runner.sh calls it: GitHub's REST API for an organization's runner
groups and self-hosted runners, and a repository's runners and ID, kept in a JSON state file (its
first argument) that the tests set and read. Its errors are gh's ("... (HTTP 404)" on stderr, exit 1);
its --jq is jq's own. Anything else it's asked (a repository's variables, say) is a 404, so a test
sees it in the calls the wrapper logs.

The state: "groups", each {"id", "name", "default", "visibility", "allows_public_repositories",
"repos": [IDs]}; "plan", the organization's plan as GET orgs/ORG shows it, which the script no longer asks (none: not shown, as to a
token that isn't an owner's classic one);
"repo_ids", {"OWNER/NAME": ID}; "runners", {"orgs/ORG" or "repos/OWNER/NAME": {ID: {"name",
"status", "busy", "labels", "group"}}}; "deny", the prefixes ("repos/OWNER/NAME/actions/runners")
it answers 403 to, as for a token without that repository's administration; "no_groups", that
making a runner group is refused, with a 403 naming the plan (a plan that allows no group but the Default one), or "post_error",
with that 403's message instead; "default_locked", that the Default group can't be changed. With $STUB_JIT, a clone's just-in-time runner is
given (the token check's always is); with $STUB_JIT_JOB=1 too, it is seen running a job (busy) the
first time it's asked for, idle after, and with $STUB_JIT_JOB=running, running one until the end. "contents", {"OWNER/NAME": {"BRANCH": {"PATH": text}}}: a
repository's files, as GET repos/OWNER/NAME/contents/PATH?ref=BRANCH gives them, raw with gh's
-H 'Accept: application/vnd.github.raw+json' (else only its type and path; a file not there, a 404)."""

import fcntl
import json
import os
import subprocess
import sys


class Raw(str):
    """A body given as it is, not as JSON: a file's text, for the raw media type."""


def fail(code, message):
    sys.stderr.write(f"gh: {message} (HTTP {code})\n")
    sys.exit(1)


def main():
    state_path, args = sys.argv[1], sys.argv[2:]
    if not args or args[0] != "api":
        fail(404, "Not Found")
    args = args[1:]
    method, jq, path, fields, headers = "GET", None, None, [], []
    i = 0
    while i < len(args):
        a = args[i]
        if a == "-X":
            method = args[i + 1]
            i += 2
        elif a == "--jq":
            jq = args[i + 1]
            i += 2
        elif a == "--paginate":
            i += 1
        elif a == "-H":
            headers.append(args[i + 1])
            i += 2
        elif a in ("-f", "-F"):
            k, v = args[i + 1].split("=", 1)
            if a == "-F":
                v = {"true": True, "false": False}.get(v, int(v) if v.isdigit() else v)
            fields.append((k, v))
            i += 2
        else:
            path = a
            i += 1
    with open(state_path + ".lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        with open(state_path) as f:
            state = json.load(f)
        body = answer(state, method, path or "", fields, headers)
        with open(state_path + ".new", "w") as f:
            json.dump(state, f, indent=1)
        os.replace(state_path + ".new", state_path)
    if body is None:
        return
    if isinstance(body, Raw):
        sys.stdout.write(body)
        return
    text = json.dumps(body)
    if jq:
        out = subprocess.run(["jq", "-r", jq], input=text, capture_output=True, text=True)
        sys.stdout.write(out.stdout)
        sys.exit(out.returncode)
    print(text)


def group_view(g):
    return dict({k: g[k] for k in ("id", "name", "visibility", "allows_public_repositories")},
                default=g.get("default", False))


def answer(state, method, path, fields, headers=()):
    path, _, query = path.partition("?")
    parts = path.split("/")
    for prefix in state.get("deny", []):
        if path.startswith(prefix):
            fail(403, "Resource not accessible by personal access token")
    one = dict(fields)
    many = lambda k: [v for (f, v) in fields if f == k + "[]"]
    # orgs/ORG/actions/runner-groups[/ID[/repositories]]
    if parts[:1] == ["orgs"] and parts[2:4] == ["actions", "runner-groups"]:
        groups = state.setdefault("groups", [])
        if len(parts) == 4:
            if method == "GET":
                return {"total_count": len(groups), "runner_groups": [group_view(g) for g in groups]}
            if method == "POST":
                if state.get("post_error"):
                    fail(403, state["post_error"])
                if state.get("no_groups"):
                    fail(403, "Runner groups are not available on your organization's current plan")
                ids = [g["id"] for g in groups]
                g = {"id": 7 if 7 not in ids else max(ids) + 1, "name": one["name"], "default": False,
                     "visibility": one.get("visibility", "all"),
                     "allows_public_repositories": one.get("allows_public_repositories", False),
                     "repos": many("selected_repository_ids")}
                groups.append(g)
                return group_view(g)
        g = next((g for g in groups if str(g["id"]) == parts[4]), None)
        if g is None:
            fail(404, "Not Found")
        if len(parts) == 5 and method == "PATCH":
            if g.get("default") and state.get("default_locked"):
                fail(403, "Resource not accessible by personal access token")
            for k in ("name", "visibility", "allows_public_repositories"):
                if k in one:
                    g[k] = one[k]
            return group_view(g)
        if len(parts) == 6 and parts[5] == "repositories":
            if method == "GET":
                return {"total_count": len(g["repos"]), "repositories": [{"id": r} for r in g["repos"]]}
            if method == "PUT":
                g["repos"] = many("selected_repository_ids")
                return None
        fail(404, "Not Found")
    # repos/OWNER/NAME/contents/PATH?ref=BRANCH
    if parts[:1] == ["repos"] and parts[3:4] == ["contents"] and len(parts) > 4 and method == "GET":
        ref = dict(q.split("=", 1) for q in query.split("&") if "=" in q).get("ref", "master")
        name, file = "/".join(parts[1:3]), "/".join(parts[4:])
        text = state.get("contents", {}).get(name, {}).get(ref, {}).get(file)
        if text is None:
            fail(404, "Not Found")
        if any(h.lower() == "accept: application/vnd.github.raw+json" for h in headers):
            return Raw(text)
        return {"type": "file", "path": file}
    # orgs/ORG
    if parts[:1] == ["orgs"] and len(parts) == 2 and method == "GET":
        return dict({"login": parts[1]}, **({"plan": {"name": state["plan"]}} if "plan" in state else {}))
    # repos/OWNER/NAME
    if parts[:1] == ["repos"] and len(parts) == 3 and method == "GET":
        ids = state.setdefault("repo_ids", {})
        name = "/".join(parts[1:3])
        if name not in ids:
            fail(404, "Not Found")
        return {"id": ids[name], "full_name": name}
    # orgs/ORG/actions/runners..., repos/OWNER/NAME/actions/runners...
    scope_len = 2 if parts[:1] == ["orgs"] else 3
    scope, rest = "/".join(parts[:scope_len]), parts[scope_len:]
    if parts[:1] in (["orgs"], ["repos"]) and rest[:2] == ["actions", "runners"]:
        runners = state.setdefault("runners", {}).setdefault(scope, {})
        if rest == ["actions", "runners"] and method == "GET":
            return {"total_count": len(runners),
                    "runners": [dict(r, id=int(i)) for i, r in sorted(runners.items())]}
        if rest == ["actions", "runners", "generate-jitconfig"] and method == "POST":
            name = one["name"]
            if not (os.environ.get("STUB_JIT") or "-token-check-" in name):
                fail(422, "Validation Failed")
            if any(r["name"] == name for r in runners.values()):
                fail(409, "Already exists")
            rid = 102 if name.endswith("-2") else 101
            if "-token-check-" in name:
                rid = 900 + len(runners)
            runners[str(rid)] = {"name": name, "status": "online", "busy": False,
                                 "labels": many("labels"), "group": one.get("runner_group_id")}
            if "-token-check-" not in name:
                if os.environ.get("STUB_JIT_JOB") == "1":
                    runners[str(rid)]["job"] = True
                elif os.environ.get("STUB_JIT_JOB") == "running":
                    runners[str(rid)]["busy"] = True
            return {"runner": {"id": rid, "name": name}, "encoded_jit_config": f"jitconfig-{rid}"}
        if len(rest) == 3:
            r = runners.get(rest[2])
            if r is None:
                fail(404, "Not Found")
            if method == "GET":
                job = r.pop("job", False)
                return dict(r, id=int(rest[2]), busy=r["busy"] or job)
            if method == "DELETE":
                if r["busy"]:
                    fail(422, f"Bad request - Runner \"{r['name']}\" is still running a job")
                del runners[rest[2]]
                return None
    fail(404, "Not Found")


main()
