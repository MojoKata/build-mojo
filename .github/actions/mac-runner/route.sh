#!/bin/sh
# .github/actions/mac-runner/route.sh: who may use build-mojo's Macs, decided once for each place
# that asks (README.md, "The routing action"):
#
#     route.sh [route]                    the action (action.yml): where this run's Mac jobs go
#     route.sh guard                      a clone's guard: the runner's job-started hook in the
#                                         golden VM (mac/runner.sh copies this script there)
#     route.sh check [--strict] FILE...   whether each is a projects file it can use
#
# The trust, the same in the action and in the guard, from the run's own environment (GITHUB_*, as
# GitHub sets it for every step and hook, and the pull request's fields from $GITHUB_EVENT_PATH):
# the run is in the project's repository (`repo`), from its workflow file (`workflow`), and is
#   - a push to the project's branch (`branch`);
#   - a run by hand (workflow_dispatch) started and run by trusted logins (`trusted`: its actor and
#     its triggering actor, who differ on a re-run);
#   - a pull request by a trusted login whose head is in the project's repository itself or in a
#     repository of a trusted login's (his fork), its actor and its triggering actor trusted too
#     (who opened it or pushed to it, and who re-ran it, say);
# and nothing else is (another event, a fork's own runs, a pull request's head repository deleted,
# another login's push to a trusted login's pull request or re-run of its run).
# Logins and repositories compare without case, as GitHub's do; the workflow's path with it.
#
# route: projects/$PROJECT.json read from build-mojo's master at run time, through GitHub's API with
# the run's own token ($GH_TOKEN: a fork's pull request's run has one too, and it reads a public
# repository); else, when the API doesn't answer, the file in the action's own checkout (the
# project's build-mojo submodule), saying which. A 404 is an answer, not a failure: the project isn't
# on master, so nothing is trusted. Then, for each Mac (apple-silicon, intel), its `runs-on` as JSON:
# the project's labels for that Mac when the project lists it (`macs`) and the run is trusted, else
# GitHub's image (macos-26, macos-26-intel); with `trusted` (true or false) and `why`, written to
# $GITHUB_OUTPUT (stdout, without it), and each said in the log. No secret, no write but that file.
#
# guard: the project found by the job's repository among $PROJECTS/*.json (the projects files
# mac/runner.sh copied into the golden VM), which must list this Mac ($MAC_NAME) and the job
# ($GITHUB_JOB) among its `jobs`, then the trust; a nonzero exit fails the job before it starts.
#
# check: each FILE read as route and guard read it (the fields they need, of the shapes they need;
# other fields are left alone, so a newer file still reads); --strict, as build-mojo's CI and
# mac/runner.sh's setup check them: also the file's name, no field but these, the Macs by their
# names, each one's labels with self-hosted and one of the project's own, and no repository twice.
set -eu

# build-mojo itself, whose master the projects files are read from
SOURCE=MojoKata/build-mojo
SOURCE_REF=master
# The Macs, by name, and GitHub's image for each
MACS="apple-silicon intel"
image() { case $1 in apple-silicon) echo macos-26 ;; intel) echo macos-26-intel ;; esac; }
FIELDS="repo trusted macs labels workflow jobs branch"

lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }
# in_list WORD LIST...: whether WORD is one of LIST
in_list() { w=$1; shift; for x in "$@"; do [ "$x" = "$w" ] && return 0; done; return 1; }

# The fields, a line each ("repo NAME", "trusted LOGIN", "mac NAME", "label MAC LABEL", ...), each
# string checked to be a name: letters, digits and ._/- only (so no line holds two); "bad WHY" for
# a field that isn't there or isn't of its shape, "extra KEY" for a field this script doesn't read.
# `macs` may be empty: the project's Macs all out of service
# shellcheck disable=SC2016 # jq's variables
JQ_FIELDS='
def safe: type == "string" and length > 0 and length <= 200
    and (explode | all(.[]; (. >= 48 and . <= 57) or (. >= 65 and . <= 90) or (. >= 97 and . <= 122)
        or . == 45 or . == 46 or . == 47 or . == 95));
def one(k): if (.[k] | safe) then "\(k) \(.[k])" else "bad \(k): not a name" end;
def list(k; tag; least): if (.[k] | type) == "array" and (.[k] | length) >= least and all(.[k][]; safe)
    then .[k][] | "\(tag) \(.)" else "bad \(k): not a list of names" end;
if type != "object" then "bad not a JSON object" else
    one("repo"), list("trusted"; "trusted"; 1), list("macs"; "mac"; 0),
    (if (.labels | type) == "object" then
        .labels | to_entries[] | .key as $m
        | if ($m | safe) and (.value | type) == "array" and (.value | length) > 0 and all(.value[]; safe)
          then .value[] | "label \($m) \(.)"
          else "bad labels: for \(if $m | safe then $m else "a Mac" end), not a list of names" end
    else "bad labels: not an object of lists" end),
    one("workflow"), list("jobs"; "job"; 1), one("branch"),
    (keys[] | . as $k | select(["repo", "trusted", "macs", "labels", "workflow", "jobs", "branch"] | any(. == $k) | not)
        | "extra \(if safe then . else "?" end)")
end'

# project_read FILE: its fields in P_REPO, P_TRUSTED (lower case), P_MACS, P_LABELS ("MAC LABEL"
# lines), P_WORKFLOW, P_JOBS, P_BRANCH and P_EXTRA, or a failure, WHY saying why
project_read() {
    P_REPO='' P_TRUSTED='' P_MACS='' P_LABELS='' P_WORKFLOW='' P_JOBS='' P_BRANCH='' P_EXTRA=''
    if ! lines=$(jq -r "$JQ_FIELDS" "$1" 2>/dev/null); then WHY="$1: not JSON"; return 1; fi
    bad=
    while IFS=' ' read -r tag v; do
        case $tag in
            repo) P_REPO=$v ;;
            trusted) P_TRUSTED="$P_TRUSTED $(lower "$v")" ;;
            mac) P_MACS="$P_MACS $v" ;;
            label) P_LABELS="$P_LABELS$v
" ;;
            workflow) P_WORKFLOW=$v ;;
            job) P_JOBS="$P_JOBS $v" ;;
            branch) P_BRANCH=$v ;;
            extra) P_EXTRA="$P_EXTRA $v" ;;
            bad) bad="${bad:+$bad; }$v" ;;
            '') ;;
            *) bad="${bad:+$bad; }a field jq couldn't read" ;;
        esac
    done <<EOF
$lines
EOF
    case $P_REPO in
        '' | */*/* | /* | */) bad="${bad:+$bad; }repo: OWNER/NAME, not '$P_REPO'" ;;
    esac
    case $P_REPO in */*) ;; ?*) bad="${bad:+$bad; }repo: OWNER/NAME, not '$P_REPO'" ;; esac
    for l in $P_TRUSTED; do
        case $l in -* | *[!a-z0-9-]*) bad="${bad:+$bad; }trusted: '$l' isn't a GitHub login" ;; esac
    done
    for m in $P_MACS; do
        case $m in -* | *[!a-z0-9-]*) bad="${bad:+$bad; }macs: '$m' isn't a Mac's name" ;; esac
        # a Mac this script knows, listed, has its labels (one it doesn't know is a newer file's)
        # shellcheck disable=SC2086 # its words
        if in_list "$m" $MACS && [ -z "$(labels "$m")" ]; then bad="${bad:+$bad; }labels: none for $m, which macs lists"; fi
    done
    for l in $(printf '%s' "$P_LABELS" | sed 's/^[^ ]* //'); do
        case $l in *[!A-Za-z0-9._-]*) bad="${bad:+$bad; }labels: '$l' isn't a runner's label" ;; esac
    done
    case $P_WORKFLOW in
        .github/workflows/*/* | *..*) bad="${bad:+$bad; }workflow: a file in .github/workflows, not '$P_WORKFLOW'" ;;
        .github/workflows/?*.yml | .github/workflows/?*.yaml) ;;
        *) bad="${bad:+$bad; }workflow: a file in .github/workflows, not '$P_WORKFLOW'" ;;
    esac
    for j in $P_JOBS; do
        case $j in *[!A-Za-z0-9_-]*) bad="${bad:+$bad; }jobs: '$j' isn't a job's ID" ;; esac
    done
    case $P_BRANCH in
        '' | /* | */ | -* | *..* | *//* | *.lock) bad="${bad:+$bad; }branch: a branch's name, not '$P_BRANCH'" ;;
    esac
    if [ -n "$bad" ]; then WHY="$1: $bad"; return 1; fi
}

# The labels project_read read for the Mac MAC, a line each
labels() { printf '%s' "$P_LABELS" | awk -v m="$1" '$1 == m { print $2 }'; }
# A runs-on value: the labels for MAC as a JSON list
labels_json() { labels "$1" | jq -R . | jq -sc .; }

# --strict's checks of FILE, after project_read; WHY says why not
strict_ok() {
    bad=
    n=${1##*/}
    case ${n%.json} in '' | -* | *[!a-z0-9-]*) bad="its name: a project's, of a-z, 0-9 and -, then .json" ;; esac
    case $n in *.json) ;; *) bad="its name: a project's, of a-z, 0-9 and -, then .json" ;; esac
    if [ -n "$P_EXTRA" ]; then bad="${bad:+$bad; }fields this script doesn't read:$P_EXTRA (only $FIELDS)"; fi
    for m in $P_MACS $(printf '%s' "$P_LABELS" | cut -d' ' -f1 | sort -u); do
        # shellcheck disable=SC2086 # its words
        in_list "$m" $MACS || bad="${bad:+$bad; }'$m' isn't a Mac of build-mojo's ($MACS)"
    done
    for m in $(printf '%s' "$P_LABELS" | cut -d' ' -f1 | sort -u); do
        # shellcheck disable=SC2046 # its words
        in_list self-hosted $(labels "$m") || bad="${bad:+$bad; }labels: $m's without self-hosted, so its jobs could go to GitHub's runners"
        own=
        for l in $(labels "$m"); do
            in_list "$(lower "$l")" self-hosted macos linux windows x64 arm64 arm || own=1
        done
        [ -n "$own" ] || bad="${bad:+$bad; }labels: $m's with none of the project's own, so any self-hosted Mac would take its jobs"
    done
    if [ -n "$bad" ]; then WHY="$1: $bad"; return 1; fi
}

# Whether LOGIN is one of the project's trusted logins
trusted() {
    t_l=$(lower "${1:-}")
    [ -n "$t_l" ] || return 1
    # shellcheck disable=SC2086 # its words
    in_list "$t_l" $P_TRUSTED
}

# The trust (above), for the project project_read read, from the run's environment: TRUST true or
# false, and WHY
trust() {
    TRUST=false
    repo=$(lower "$P_REPO")
    if [ "$(lower "${GITHUB_REPOSITORY:-}")" != "$repo" ]; then
        WHY="the run is in ${GITHUB_REPOSITORY:-?}, not $P_REPO"
        return 1
    fi
    # OWNER/NAME/PATH@REF: the repository without case, the path with it
    wf=${GITHUB_WORKFLOW_REF:-}
    path=${wf#*/}
    path=${path#*/}
    case $path in
        "$P_WORKFLOW@"*) [ "$(lower "${wf%"/$path"}")" = "$repo" ] || path= ;;
        *) path= ;;
    esac
    if [ -z "$path" ]; then
        WHY="its workflow is ${wf:-?}, not $P_REPO's $P_WORKFLOW"
        return 1
    fi
    case ${GITHUB_EVENT_NAME:-} in
        push)
            if [ "${GITHUB_REF:-}" != "refs/heads/$P_BRANCH" ]; then
                WHY="a push to ${GITHUB_REF:-?}, not to $P_BRANCH"
                return 1
            fi
            WHY="a push to $P_BRANCH" ;;
        workflow_dispatch)
            if ! trusted "${GITHUB_ACTOR:-}" || ! trusted "${GITHUB_TRIGGERING_ACTOR:-}"; then
                WHY="a run by hand by ${GITHUB_TRIGGERING_ACTOR:-?} (started by ${GITHUB_ACTOR:-?}), not by trusted logins"
                return 1
            fi
            WHY="a run by hand by ${GITHUB_TRIGGERING_ACTOR}" ;;
        pull_request)
            user=$(event .pull_request.user.login)
            head=$(event .pull_request.head.repo.full_name)
            owner=$(event .pull_request.head.repo.owner.login)
            if ! trusted "$user"; then
                WHY="a pull request by ${user:-?}, not a trusted login"
                return 1
            elif ! trusted "${GITHUB_ACTOR:-}"; then
                WHY="a pull request by $user, its run's actor ${GITHUB_ACTOR:-?} (who opened it or pushed to it, say), not a trusted login"
                return 1
            elif ! trusted "${GITHUB_TRIGGERING_ACTOR:-}"; then
                WHY="a pull request by $user, its run started by ${GITHUB_TRIGGERING_ACTOR:-?} (a re-run, say), not a trusted login"
                return 1
            elif [ -n "$head" ] && [ "$(lower "$head")" = "$repo" ]; then
                WHY="a pull request by $user from $P_REPO itself"
            elif [ -n "$head" ] && trusted "$owner"; then
                WHY="a pull request by $user from $head, a trusted login's"
            else
                WHY="a pull request by $user from ${head:-a deleted repository}, neither $P_REPO nor a trusted login's"
                return 1
            fi ;;
        *)
            WHY="the event ${GITHUB_EVENT_NAME:-?}, not a push, a run by hand or a pull request"
            return 1 ;;
    esac
    TRUST=true
}

# The pull request's field PATH from the event, or nothing
event() {
    [ -f "${GITHUB_EVENT_PATH:-}" ] || return 0
    jq -r "$1 // \"\" | tostring" "$GITHUB_EVENT_PATH" 2>/dev/null | head -n 1 || true
}

# An output, to $GITHUB_OUTPUT (stdout without it), on one line
out() {
    v=$(printf '%s' "$2" | tr '\n' ' ')
    if [ -n "${GITHUB_OUTPUT:-}" ]; then echo "$1=$v" >> "$GITHUB_OUTPUT"; else echo "$1=$v"; fi
}

route() {
    project=${PROJECT:-}
    case $project in
        '' | -* | *[!a-z0-9-]*)
            echo "::error::build-mojo's mac-runner: project: a projects file's name, as hudkata, not '$project'"
            exit 1 ;;
    esac
    here=$(cd "$(dirname "$0")" && pwd)
    local_file=$here/../../../projects/$project.json
    tmp=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/build-mojo-route.XXXXXX")
    trap 'rm -rf "$tmp"' EXIT
    file='' from=''
    if gh api -H 'Accept: application/vnd.github.raw+json' \
        "repos/$SOURCE/contents/projects/$project.json?ref=$SOURCE_REF" > "$tmp/project.json" 2> "$tmp/err"; then
        file=$tmp/project.json from="$SOURCE's $SOURCE_REF, by GitHub's API"
    elif grep -q 'HTTP 404' "$tmp/err"; then
        from="$SOURCE's $SOURCE_REF, by GitHub's API: there's none (404)"
    elif [ -f "$local_file" ]; then
        file=$local_file from="the action's own checkout, as GitHub's API didn't answer ($(head -n 1 "$tmp/err"))"
        echo "::warning::build-mojo's mac-runner: projects/$project.json from $from"
    else
        echo "::error::build-mojo's mac-runner: no projects/$project.json: GitHub's API didn't answer ($(head -n 1 "$tmp/err")), and the action's checkout has none ($local_file: is the build-mojo submodule checked out?)"
        exit 1
    fi
    TRUST=false
    if [ -z "$file" ]; then
        WHY="$project isn't a project on $SOURCE's $SOURCE_REF"
    elif ! project_read "$file"; then
        WHY="projects/$project.json isn't one this action can use (${WHY#"$file": })"
        echo "::warning::build-mojo's mac-runner: $WHY"
    else
        trust || true
    fi
    echo "build-mojo: projects/$project.json from $from"
    echo "build-mojo: trusted: $TRUST: $WHY"
    for m in $MACS; do
        # shellcheck disable=SC2086 # its words
        if [ "$TRUST" = true ] && in_list "$m" $P_MACS; then
            v=$(labels_json "$m")
            echo "build-mojo: $m: $v, the project's Mac"
        elif [ "$TRUST" = true ]; then
            v="\"$(image "$m")\""
            echo "build-mojo: $m: $v, GitHub's, as $project doesn't list the $m Mac"
        else
            v="\"$(image "$m")\""
            echo "build-mojo: $m: $v, GitHub's, as the run isn't trusted"
        fi
        out "$m" "$v"
    done
    out trusted "$TRUST"
    out why "$WHY (projects/$project.json from $from)"
}

guard() {
    mac=${MAC_NAME:?}
    no() {
        echo "build-mojo-guard: $*: this Mac ($mac) runs only the jobs of build-mojo's projects that list it, by their trusted logins" >&2
        exit 1
    }
    found=
    for f in "${PROJECTS:?}"/*.json; do
        [ -f "$f" ] || continue
        # (a file it can't read admits nothing)
        project_read "$f" || continue
        if [ "$(lower "$P_REPO")" = "$(lower "${GITHUB_REPOSITORY:-}")" ]; then found=$f; break; fi
    done
    [ -n "$found" ] || no "the repository ${GITHUB_REPOSITORY:-?} is no project's"
    # shellcheck disable=SC2086 # its words
    in_list "$mac" $P_MACS || no "$P_REPO's project doesn't list this Mac"
    # shellcheck disable=SC2086 # its words
    in_list "${GITHUB_JOB:-}" $P_JOBS || no "the job ${GITHUB_JOB:-?}, not one of$P_JOBS"
    trust || no "$WHY"
    echo "build-mojo-guard: $P_REPO's job $GITHUB_JOB: $WHY"
}

check() {
    strict=
    if [ "${1:-}" = --strict ]; then strict=1; shift; fi
    [ $# -gt 0 ] || { echo "route.sh check: no files" >&2; exit 2; }
    fails=0 repos=' '
    for f do
        if project_read "$f" && { [ -z "$strict" ] || strict_ok "$f"; }; then
            r=$(lower "$P_REPO")
            if [ -n "$strict" ] && case $repos in *" $r "*) true ;; *) false ;; esac; then
                echo "FAIL  $f: repo: $P_REPO is another projects file's too"
                fails=$((fails + 1))
                continue
            fi
            repos="$repos$r "
            echo "ok    $f: $P_REPO, its Macs:$P_MACS"
        else
            echo "FAIL  $WHY"
            fails=$((fails + 1))
        fi
    done
    [ "$fails" = 0 ]
}

case ${1:-route} in
    route) route ;;
    guard) guard ;;
    check) shift; check "$@" ;;
    *) echo "route.sh [route | guard | check [--strict] FILE...]" >&2; exit 2 ;;
esac
