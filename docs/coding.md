# Coding agents

Claude Code, Codex and OpenCode take work from a site and do it on a machine that is not the CMS
(`MishkaAutomation.Coding`, [ADR 0059](adr/0059-the-site-decides-and-a-machine-only-works.md)).
**Built today:** the three kinds of plugin, the plugin with its switch and settings, the two shapes, the
machines with their pairing and pages, the tasks with the tools of an agent, GitHub as a code host, the
runner with its three agents, its container and its checks, the page Coding agents with its factory floor, what
a site makes of the checks, with the page of a task, the step "Coding agent" of a workflow, and the AI steps a
person's own agent or the server runner does.

```text
the site ── a signed envelope ──▶ the machine ▶ a box ▶ the agent ── tools ──▶ the hub of the site
the site ◀── a report: lines, turn, cost ── the machine
```

## Who does what

| | Does | Never |
|---|---|---|
| **The site** | makes the task and its branch, signs the work, runs the checks, asks a person, opens the pull request | runs a command of a repository, calls a machine |
| **The machine** | keeps its own keys, starts the agent in a box, pushes the branch | decides that a task passed |
| **The agent** | reads, reproduces, changes, commits on its branch, hands in, runs the push command after a person's yes | pushes before that, opens a pull request, answers its own question |

## The plugins

| Kind | Contract | Automation's own |
|---|---|---|
| `:coding_agents`, `"automation:coding:agents"` | `Coding.Agent`: the ways work reaches it, `:pull` and `:push`, and the lines that add the hub to it | Claude Code, Codex and OpenCode, all both ways |
| `:coding_boxes`, `"automation:coding:boxes"` | `Coding.Box`: whether untrusted work may run in it, and what is missing while no runner has it | container, gVisor, microVM |
| `:coding_checks`, `"automation:coding:checks"` | `Coding.Check`: the command, its time, its options, what it needs, a hint for the agent and the places it names when it fails | the packs Elixir, and JS and TypeScript |
| `:coding_hosts`, `"automation:coding:hosts"` | `Coding.Host`: repositories, the work of an issue, a commit's tree, a pull request, its checks | GitHub |

The program that starts an agent or a box is the runner's, never the site's.

## GitHub

A site signs in with a connection of the kind `github`: a fine-grained token that reads issues, code and
commit statuses and writes pull requests. It needs no right to change code, since the machine pushes with
its own. "Test it" says whether GitHub takes the token. When GitHub shows that the token may push, it does not
pass until a person ticks "It may push"; when it shows nothing, the page says that it can't tell.

`GitHub.propose/3` opens a pull request only when the pushed branch holds the tree it is handed, never for a
branch the repository keeps for itself, and answers the open one when the branch has it. The text of a run is
only read there: it tells nobody, closes no issue but the one it is handed for, and shows no HTML.

The step "Open a pull request" (`github.pull_request`) does the same in a workflow. It is an outside action, so
it asks a person at levels 1 to 3, at 3 unless a confidence source says that the step is sure
(`MishkaAutomation.Trust.Gate`), and runs alone at level 4. Its Repository list is read from GitHub, searched and paged.

**From the yes to the pull request** (`Coding.Opening`). With the setting "Coding task"
(`{{steps.<id>.output.task_id}}`) the step looks after the push as well:

1. A person says yes on its card. The task is `opening`, and the step waits, for `hours` at most.
2. `tasks.list` shows the task to its agent as its own, `tasks.context` gives the one command, and the agent
   runs it with the git login of its machine. The task's page shows the command too, so a person may push. Work
   from outside is pushed by a person only.
3. The agent calls `tasks.submit`: the site reads the branch. The step also looks by itself, after two
   minutes and then ever more seldom.
4. The branch holds the tree the checks ran on: the pull request is opened, and the task ends with its address.
   Anything else opens nothing, and the right commits may still be pushed.

A person who refuses stops the task. The step ends on `late` when nobody pushed in time, and on `stopped` when a
person stopped the task.

The step "Look for open work" (`github.open_work`) compares a title with the open issues and pull requests of
a repository, the 300 touched last, and with the site's own tasks for it that are not over
(`Coding.Alike`: two titles that share half of their words). With the number of an issue it finds what is
for that issue whatever its title. It asks no model, so the words of a stranger are only compared.

The step "Look for flaky tests" (`github.flaky_tests`) reads the builds of the last `hours` (GitHub Actions) and
lists the tests that failed and passed on the same commit, because somebody ran the build again or it ran for two
events. The log of the failed job names its tests (ExUnit, pytest, Jest, Go, RSpec and others,
`GitHub.FailedTests`); a job whose log names none counts only when it passed later. A build of a copy of the
repository is left out: its names are a stranger's. It reads at most 300 builds, 20 commits and 20 logs, and
says when there was more. The token needs Actions, read.

GitHub's answers in the tests (`MishkaAutomation.Test.CodeShelf`) are written from its docs; the build of the flaky
test is a real one of a public repository.

## The factory templates

`MishkaAutomation.Hooks.CodingTemplates` adds them to the gallery, and `Coding.Factory` reads the cards of
the page Coding agents: a card counts the runs of the last seven days of the workflows made from it.

| Template | Starts on | Ends in |
|---|---|---|
| De-duplicate first (`dedupe`) | GitHub's webhook, an issue that opens | a notice of the open work it is like, or a line |
| Check new issues first (`check_issues`) | GitHub's webhook, an issue or a pull request that opens, or whose words are edited | the site's "Issue to pull request" after a yes, one that is closed after a yes, or a line |
| Post-deploy check (`post_deploy`) | the address the deploy calls | the signal `deploy.failed` and a notice, or a line |
| CVE watch (`cve_watch`) | a schedule | a draft pull request for GitHub's own Dependabot alerts, or a line |
| Find flaky tests (`flaky_tests`) | a schedule | a notice with the list, or an issue after a yes, or a line |
| Issue to pull request (`issue_to_pr`) | "New task", or by hand | a draft pull request, or a line |
| Pull request babysitter (`pr_babysitter`) | GitHub's webhook: a comment on a pull request, a workflow that ended | a pull request into its branch, an answer, or a line |

"Issue to pull request" is the whole road: read the issue (`github.issue`), look for open work, a Coding
agent step, a model that reads the change (it may send it back once, and can be left out), a person's yes, the
push and the draft pull request. "CVE watch" ends the same way.

"Find flaky tests" asks a model only which of them to look at first; the list under its words is the step's own, so
a model that refuses keeps nothing back. It opens no issue while one of its own is open. That needs a token that
may write Issues.

"Check new issues first" keeps spam and harmful issues from spending the site's model calls and from a coding
agent, in this order:

1. **What costs nothing** (`github.new_issue`). Only an issue or a pull request of the picked repository that opened,
   or whose title or text was edited, is looked at. Its words are read again from GitHub. Who may write to the
   repository needs no check. One person has so many checks a day, and the whole repository too, since many accounts
   get around the first limit (`MishkaAutomation.Arrivals`). Over a limit no model is asked: one card for all that
   waits, whose "Approve" checks them all the same and whose "Reject" leaves them alone. The repository's card is
   urgent, and while it is open no card for one person opens.
2. **One small model call** (`ai.classify`), the words between fences, with a cap on its cost: fine, spam, harmful or
   unsure. A refusal, no answer, or more letters than the model read counts as unsure, never as fine.
3. **A person.** Nothing goes to an agent or to GitHub without one. A fine issue asks "Give this issue to a coding
   agent?", and a yes starts the workflow picked in the setup, whose task counts as work from outside. Spam and
   harmful ones ask with an urgent card, and a yes puts the admin's own sentence under it, as the card shows it, and
   closes it. No model writes a word there. An unsure one asks what it is.
4. **After the yes** the issue is read once more (`github.issue` with `seen`). When its words changed or it was closed
   meanwhile, nothing is done and the run says so. The edit has its own check.

A fine pull request ends on a line: a person reads it, and no agent gets it. The webhook sends the events "Issues" and
"Pull requests", and the token may write Issues and Pull requests. A card shows a stranger's words as plain text, and its
title, which goes to the bell and into emails, holds none of them.

"Pull request babysitter" looks at what a webhook tells of (`github.pull_news`): GitHub is asked again for every
word, and only a comment of somebody who may write to the repository, and a failed workflow of the last commit,
are news. A model sorts the comment. A question gets an answer as a comment. A change, or the failure, goes to a
Coding agent step that starts from the pull request's own branch (its setting `from`), and the fix opens as a
pull request into that branch after a person's yes.

**"New task" starts it.** The window offers the live workflows made from "Issue to pull request" and starts a
run of the one that is picked, with `issue`, or `title` and `text`, and `how`: the agent, the machine, the rounds
and the budget (`Coding.Step.Choices`), which the step reads through its setting `choices`. Without a workflow it
makes one task, and nothing follows its checks. The site reads the issue, with its comments, for that task too
(`Coding.Repositories.work/2`), or the issue or pull request its link leads to. One it cannot read makes no task.
A site with no connection to the code host leaves the reading to the agent, as it does with any other link.
The window says so, with the way to Settings, Connections, and it says when no connection is for the picked project.

Both ways ask the same of a person: beside `automation:agents:write`, a role in the project that holds `run`, or all
of Automation. The window offers only those projects (`Pickers.run_projects/2`). Everybody who may open Coding
agents still reads every task of the site.

**Who may do what with a task.** Whatever has an agent or a machine work, or sends its work out (make, give, run
again, check again, push again), asks for that role in the task's project. What stops it (stop, free, take over)
asks only for `automation:agents:write`, so stopping is never harder than starting.

**A project with a task at work is not deleted**, by a site's admin or a master: the task would go with it, under its
agent's hands. The refusal names the task (`Validations.NoTaskAtWork`), and a person stops it first. A task nobody took,
or one that is over, goes with its project, and the window counts it (`Project.Losses`).

**Whose words.** `github.issue` says with `outside` whether a stranger wrote the issue or a comment of it. The
step's setting `outside` takes that, and the task then waits for a machine with a strict sandbox. So does a
task "New task" made from such an issue, and the
task of every run a webhook started: who may write to a repository may push to it, which is no leave to start an
agent on somebody's computer.

**A person's yes for one task.** Who may give work to machines can give such a task to one machine by name,
on the task's page. That machine may then take it without a strict sandbox, and no other may (`Coding.Tasks.Vouch`).
The task says who gave it, to which machine and when. It stays work from outside: its agent is not asked to push.
Its commits are still checked only by a server runner with a strict sandbox (gVisor or a microVM).
Agents of the hub cannot give work away.

## A machine from nothing

What a person does so that the site can start an agent on a computer. It takes about half an hour, most of it
downloads.

**The computer** runs Linux on x86_64 or arm64, with Docker and git. Its user may
use Docker without `sudo` and is not `root`. On a Mac or on Windows the runner builds, but Docker keeps its
containers in another machine there, so no agent has a way out: use a Linux computer, or for a try the machine in
one container of `runner/test/rig/Dockerfile`.

**The site** has Automation set up: until then its Overview offers "Set up", and the page of a machine says so. It
also needs a project, made on the page Projects, since a machine works for the projects it is given.

**1. Get the runner.** Download it from the
[releases page](https://github.com/mishka-group/mishka_automation/releases), where it is called `runner-v…`; the window
"Pair a machine" shows the same commands. It brings its own Erlang and needs no Elixir. It is for a system as new as
Ubuntu 22.04 or Debian 12, with glibc, so not for Alpine:

```sh
VERSION=0.0.1
FILES=https://github.com/mishka-group/mishka_automation/releases/download/runner-v$VERSION
cd ~
curl -fLO $FILES/mishka-runner-$VERSION-linux-$(uname -m).tar.gz
curl -fLO $FILES/SHA256SUMS
sha256sum --check --ignore-missing SHA256SUMS &&
  tar -xzf mishka-runner-$VERSION-linux-$(uname -m).tar.gz &&
  mkdir -p ~/.local/bin &&
  ln -sfn ~/mishka-runner-$VERSION/bin/mishka-runner ~/.local/bin/mishka-runner
export PATH="$HOME/.local/bin:$PATH"
mishka-runner status
```

`sha256sum` says "OK" behind the name of the file; if it does not, nothing is unpacked. The runner uses OpenSSL 3 and the
certificates of the computer and names the package when one is missing. A line about `libsctp.so.1` does no harm; on
Debian and Ubuntu it goes away with `sudo apt install libsctp1`.

For a newer version do the same with its number, then stop the runner and start it again: its key stays.

To build it yourself you need Elixir 1.20 with OTP 29:

```sh
git clone https://github.com/mishka-group/mishka_automation
cd mishka_automation/runner
mix local.hex --force && mix local.rebar --force
MIX_ENV=prod mix deps.get --only prod
MIX_ENV=prod mix release --path ~/mishka-runner-0.0.1
mkdir -p ~/.local/bin
ln -sfn ~/mishka-runner-0.0.1/bin/mishka-runner ~/.local/bin/mishka-runner
export PATH="$HOME/.local/bin:$PATH"
mishka-runner status
```

Either way it says "This machine is not paired yet."

**2. Build the image of the sandbox.** It holds the agents, and the tools your repositories need. The second one
adds Elixir; for another language write one like it. Both together take about 2 GB of the disk:

```sh
docker build --tag my-runner ~/mishka-runner-0.0.1/image
docker build --tag my-elixir --file ~/mishka-runner-0.0.1/image/elixir.Dockerfile ~/mishka-runner-0.0.1/image
```

**3. Write the settings into a file** only you can read, with the image, the model and its key. The key is one made
for this, with a limit at its maker. It never leaves the runner: neither the site nor the agent gets it. The
names for each agent are under [The runner](#the-runner). For Claude Code:

```sh
(umask 077 && cat > ~/mishka-runner.env) <<'END'
MISHKA_RUNNER_IMAGE=my-elixir
MISHKA_RUNNER_CLAUDE_CODE_MODEL=claude-haiku-5-5
ANTHROPIC_API_KEY=your-key
END
```

**4. Pair it.** On the site open Automation, Coding agents, and press "Pair a machine". Give it a name, pick
"A runner takes signed tasks" and its agent, and pick **every project whose workflows may use
it**: a task of another project never reaches it. Press "Make the pairing code": the window shows a command with a code
that works for ten minutes. Run it:

```sh
mishka-runner pair --site https://cms.example.com --code ABCD-1234
```

**5. Start it.** To look at it once:

```sh
set -a; . ~/mishka-runner.env; set +a
mishka-runner run
```

To keep it running, and have it back after a restart of the computer, make it a service of systemd that reads the
same file:

```sh
sudo tee /etc/systemd/system/mishka-runner.service <<END
[Unit]
Description=Mishka runner
Wants=network-online.target
After=network-online.target docker.service

[Service]
User=$USER
EnvironmentFile=$HOME/mishka-runner.env
ExecStart=$HOME/.local/bin/mishka-runner run
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
END
sudo systemctl daemon-reload
sudo systemctl enable --now mishka-runner
sudo journalctl --unit mishka-runner --follow
```

**6. Look at the page of the machine.** It is "Connected", and as long as something is missing a box
says "It gets no tasks yet" and in one sentence why. After a change in the settings start the runner again.

**7. Give it work.** Press "New task". If a workflow is picked there already, clear it. The window starts with a project
a machine works for, and says so of a project no machine takes. Pick "No repository", and say what you want back. On the tab "Who does it" pick the agent and the machine. The
task goes there within seconds, and its page shows each turn, the cost, and what came back.

### For work on a repository

Three more things are needed, and the page says which one is missing:

- **A connection of the kind GitHub,** in Settings, Connections: the address `https://api.github.com` and a
  fine-grained token for the repository that reads Contents, Issues and Commit statuses and writes Pull requests.
  Test it there.
- **A server runner,** which runs the checks on what an agent hands in. It is a second machine for the site: on
  the page Coding agents, "Where agents run" has the row "Server runner" with "Pair it", until there is one. A site has one server runner:
  "Pair a machine" names the row that holds the place, and "Unpair" on that machine's page frees it, also for one
  that never paired. It needs
  the image, and no model and no key. It may be on the same computer, with a folder of its own:

  ```sh
  export MISHKA_RUNNER_HOME=~/.mishka-server MISHKA_RUNNER_IMAGE=my-elixir
  mishka-runner pair --site https://cms.example.com --code EFGH-5678
  mishka-runner run
  ```

  To keep it running, give it a service of its own, `mishka-server-runner.service`, like the one above, with this
  line in the place of `EnvironmentFile`:

  ```ini
  Environment=MISHKA_RUNNER_HOME=/home/you/.mishka-server MISHKA_RUNNER_IMAGE=my-elixir
  ```

- **The leave to push,** in the settings of the first machine, and a git login of its user that may push there. The
  command `git ls-remote` with the address must answer without a question. The login must be one for https, such as
  a token in git's credential helper: this version of the runner takes no ssh address, and no setting of git that turns
  an https address into one (`insteadOf`). A runner that finds one for a repository named here says so when it is
  paired or started, and takes no work:

  ```sh
  MISHKA_RUNNER_PUSHES_TO=https://github.com/acme/shop
  ```

Then make a workflow from the template "Issue to pull request", in a project both machines may take work from, and
tick only the checks the repository has the tools for: Format, Compile and Tests need nothing but Elixir. Publish it,
and start it with "New task" and the number of an issue. At level 1 it asks for a yes before each thing it does
outside the site; the last card is for the pull request, which opens as a draft.

## The runner

`runner/` is the program on the machine, a Mix project of its own. `mishka-runner pair` exchanges a code for
the machine's key, `run` asks the site every few seconds and does its work, `status`, `unpair` and `version` say what
they do. `MishkaRunner` lists its parts; an agent and a box are modules there (`MishkaRunner.Agent`,
`MishkaRunner.Box`).

Its work is an agent's task, or a round of checks of what an agent handed in.

**No box, no work.** An agent is a program that runs commands, on a repository somebody else wrote. So the
runner starts one only inside a box. A machine that has none says so when it is paired and refuses every
task, with that reason on the task. Work that names a box the machine lacks is refused too: it never gets
another one. This is about work the site sends to a machine. An agent in a person's
own terminal, which takes tasks over MCP, is that person's program and is not touched by it.

**The container** (`MishkaRunner.Boxes.Container`) has no network, no rights, a read-only root and only the
folders it is given. The machine needs Docker and an image that holds the tools of the repositories, `git`,
a shell and the agents, named in `MISHKA_RUNNER_IMAGE`. `runner/priv/image/Dockerfile` is one to begin with, and
`elixir.Dockerfile` beside it adds Elixir.
Docker's usual seccomp profile is on. There is no user namespace of its own, and `/tmp` may hold programs,
since builds need that; work from outside therefore waits for a strict sandbox.

At each start of Claude Code its log says once `The box asked the site: 400`. That is no fault: the client first asks
`server/discover` of the MCP revision 2026-07-28, which the hub refuses, and goes on with `initialize`.

**The way out** (`MishkaRunner.Door`) is for the setup, the checks and the agents, to the hosts the signed work
lists and to nothing else: whole names, port 443, no address of the machine's own network. A tunnel carries TLS
for the name it was asked for: the door reads the name in the first words of TLS and closes for another one, for
none, and for one that is hidden (Encrypted Client Hello). The container still
has no network. It gets a socket, the image needs `socat` for it, and the programs find it as their HTTPS proxy.
The runner keeps the list for the round and tells the site which other names were asked for. Without a way out,
as on macOS, work that lists hosts has no result, and no agent runs. What is sent to a listed host leaves the
box: the list is the fence.

**The door's three other addresses** (`MishkaRunner.Door.Route`, [ADR 0073](adr/0073-the-door-asks-the-model-for-the-box.md))
are for an agent: `/model` asks the model of the task, `/hub` the site's tools, and `/submits/…` takes its commits
to the site, at the one address the site gave this box last and nowhere else. The box holds no key and no
token; the runner puts them on outside. Only a model of the task is asked, at the paths of one way of asking
(`MishkaRunner.Door.Wire`; the config `:mishka_runner, :wires` takes more). For chat completions, which many
gateways speak with words of their own, only the known words of a question go on. The door counts the tokens and
the dollars of each question in a file of the task and stops at the limit, for every agent alike. A cached token
without a price counts at the dearest there is. A question that is cut off before its answer says what it used, by a
stop, a lost line or a restart of the runner, counts at the most it could have cost: the maker may have taken the money, so
a task can show more than the bill does. No agent starts without a limit in dollars, a price for its model
and a token to hand in with.

**The agents** (`MishkaRunner.Agents.ClaudeCode`, `Codex`, `OpenCode`) take nothing from the repository:
its settings, hooks, plugins, servers and rules are not read. Each module says how, and the oldest version that
works. An agent may only read the settings it was started with, and what it writes beside them is gone at its
next start, but for its conversations. It is done when its program ends well and it handed in with
`tasks.submit`; one that ends without that is told to, once.

**The model of an agent** is named by the task, or else by the machine, in the runner's environment
(`MishkaRunner.Agent.Setting`). Claude Code and Codex need `MISHKA_RUNNER_CLAUDE_CODE_MODEL` or
`MISHKA_RUNNER_CODEX_MODEL` and their key, `ANTHROPIC_API_KEY` or `CODEX_API_KEY`. OpenCode works with many
makers, so it needs the address too:

```sh
MISHKA_RUNNER_OPENCODE_MODEL=maker/some-model
MISHKA_RUNNER_OPENCODE_ADDRESS=https://api.maker.example/v1
MISHKA_RUNNER_OPENCODE_KEY=MAKER_API_KEY
```

`…_KEY` is the name of the variable that holds the key. Give the runner a key of its own, with a limit at the
provider. The site needs a price for the model: one it does not know is typed on the page of the machine.

An address with `http://` is for a model on the machine's own network; one out in the world needs `https://`.

**The copy of the repository** is fetched with the git login of the machine's user and written without that user's
git settings, so no filter they name runs on it. Its commits are made as "Mishka", never in that user's name. A file of Git LFS stays the pointer it is in the repository.

**A push** (`MishkaRunner.Push`) comes as an order once the checks passed and a person said yes. The machine's
owner names the repositories it may go to in the runner's environment, each by its whole address:

```sh
MISHKA_RUNNER_PUSHES_TO="https://github.com/acme/shop https://github.com/acme/site"
```

There are no patterns, and without the variable the machine pushes nowhere. A server runner has no use for
it: the site orders no push there, and without the variable it refuses one. The site cannot change it: a push
to any other repository is refused, logged, and told to the site. The commits are made again from the patch, and
their files must have the hash the checks passed on. The runner makes one new branch, `auto/…`, with the git
login of the machine's user. It never pushes to the default branch, and never over a branch that holds
something else. The login stays with git on the machine.

**The room on the disk.** A task or a round of checks ends once its folder holds more than 10 GB. The config
`:mishka_runner, :folder` changes it: `[bytes: 10_000_000_000, look: 10]`, looked at every ten seconds.

**A round of checks** (`MishkaRunner.Check`) clones the commit the work started from, applies the patch in
the box, and runs each check on the files as they were committed. A check passes, fails, or has no result
when it could not say anything (its tool is missing, its time was up); no result never counts as passed.
The site signs the size and the hash of the patch, and gets the tree that was checked, to compare it with
what is pushed.

### A release of the runner

`.github/workflows/runner-release.yml` makes one file for each processor and `SHA256SUMS`. Each file is a `mix release` with
its own Erlang, so a computer needs neither Elixir nor Erlang for it; an escript would need Erlang. It is built in one
fixed image on the oldest system it is for (`runner/rel/Dockerfile`), and the same commit gives the same bytes, so
anybody can build it again and compare. Every file is started on plain systems before it is kept.

Everything in the file has its licence in `licenses/`: a package brings its own text, and `runner/rel/licenses` holds those of
Erlang, of what is built into it, of Elixir and of the runner. `rel/try.sh` fails when one is missing. With another version
of Erlang, compare that folder with the `vendor.info` files in Erlang's source.

1. Set the version in `runner/mix.exs`, commit it and wait until CI is green.
2. Start the workflow by hand. It makes and tries the files, keeps them as an artifact and releases nothing.
3. Push the tag `runner-v<version>` on that commit. The workflow refuses a tag that names another version.
4. Set `runner_release` in the root `mix.exs` to that version. That one value turns on the download on the pages
   (`MishkaAutomation.Coding.Machines.Download`); while it is nil they say that nothing is released.

A runner says its version when it pairs and with every poll. One older than the site needs (`@least_runner` in
`Coding.Dispatch.Ready`) gets no task: the machine's page says so and, once there is a release, shows how to get the new one.

## The settings

On the page of the plugin, Settings, Plugins, Coding agents, for each site; `Coding.settings/1` reads them:
the sandbox by default (container), the fix rounds after a failed check (2, at most 5), the dollars a task that
names no limit may cost when a runner starts its agent (5) and the hours a step waits for a machine (2, at most 72). Off, the three pages say so and nothing takes work.

### Workspace rules

The page Coding agents shows the box a new run starts in and the names it may reach
(`Coding.Workspace`); whoever holds `automation:settings` changes them, with a reason for a new name.

- A name is exact and lower case, like `registry.npmjs.org`. An address, a port, a path, and a name of the
  machine's own network are refused. A site has at most 200.
- Every site starts from the list of All sites, which a master changes. A site's own changes come after it.
- What runs keeps the list and the box it started with.
- Each change is a row (`CodingHostChange`) and a line of the activity log.

## Machines and pairing

A machine (`MishkaAutomation.CodingMachine`) is one site's. How work reaches it is its kind: `:mcp`, a person
starts the agent and it takes work through the hub; `:runner`, the runner on that computer takes signed work;
`:server`, the runner beside the CMS, one for a site.

```text
Pair a machine ▶ a code, shown once ▶ the agent calls machines.pair   ▶ paired: its hub client is the machine
                                    ▶ the runner posts it to its door ▶ paired: the answer holds its own key
```

The window writes the sentence for the agent, "Pair this machine with the code … on the mishka-<site>-dev server.",
where `mishka-<site>-dev` is the name the hub's own lines give the MCP in the agent's settings. Without the name of the server an agent may not look for the
tool. When no machine takes a ready task, the page of its run and its own page say why, with the way to the machine's
settings for whoever may change them (`Coding.Machines.Open.held/2`). The page of a task also says when a runner takes it
by itself, or what keeps the runner from it (`next/2`). The agent hears why too, and the name of a project
only when the person it works for may see it.

The agent's hub key must be one that may change things: a key that only reads finds neither `machines.pair`
nor `tasks.claim`, and `tasks.list` tells it so.

A code works once, for ten minutes, on its site and for its kind; a person's machine is paired only by that
person's own agent. Only a hash is kept, of the code and of a runner's key. A code that is wrong, used, late or
another person's gets one answer, which names all of these and tells nobody whether a code exists; wrong ones are
counted (`Coding.Machines`). So the window says before it as whom the agent must act, by name.

The window's connect lines never hold a key: they read `MISHKA_MCP_KEY`, and `read -rs` sets it without the shell's
history (`Hub.Connect.key_line/0`, the same line on the hub's own page). Once the code is used the window changes by
itself: "Paired", with the way to the machine and the sentence that gives an agent the work.

| State | When |
|---|---|
| `:waiting`, `:not_paired` | its code still works, or ended before it was used |
| `:connected`, `:idle` | it called in the last five minutes, or not. An agent that a person starts says nothing when it leaves, so its pill says "Connected" for a minute after a call, then when the last one was |
| `:paused` | a person paused it: it takes no new work |
| `:key_ended` | the hub key its agent signs in with was revoked or ended: it cannot call until it gets a new key |
| `:unpaired` | its key does nothing; Undo gives it back for ten minutes, then the `close` trigger ends it for good. The server runner has no Undo: it ends for good at once, so its place is free |

"New key" ends the old key at once and shows a new code. A machine whose code was never used goes after a day.
A master changes any site's machine on that site; its owner may unpair it without the permission.

### Its hours, and a step that waits for it

`Coding.Machines.Open` reads what the machine's Settings tab says, on the clock of its site:

| Setting | What it does |
|---|---|
| When it may work | outside these hours it is given no task, and no time a step waits is lost |
| When it is off, a step waits | the hours a step waits for it, from when its task was ready, or from when the machine opens again. 0: none at all for a machine that is off |
| Then | whether the site's model may do an AI step no machine took. A Coding agent step ends as `late` |

The machine's page says the same of these two in its facts, its pause and its banner (`Coding.MachineWords.off/1`).

The hours a step's author gave come first. A task any machine may take waits as long as the most patient one. A
machine that is on and busy is waited for at least as long as the site says. A step looks again when its task is
freed or given, and when a machine's limits or pause change.

### The runner's door

`RunnerController` is all a runner may call, with a key that opens nothing else:

| Call | Sends | Gets |
|---|---|---|
| `POST /automation/runner/pair` | `Hello` and the code | the machine's id and name, its key, the public key its work is signed with, the hub's address |
| `POST /automation/runner/poll` | `Hello`, with the key as a bearer | whether it is paused, its limit, its work and orders, when to call again |
| `POST /automation/runner/report` | `Coding.Report`: how far the agent of a task is, or `Coding.Push.Told`: why it could not push | an order to stop when the machine has the task no more |
| `POST /automation/runner/patch` | which round | the bytes an agent handed in, for the server runner that checks them and the machine that pushes them |
| `POST /automation/runner/checked` | `Coding.Checks.Told`: what each check said so far | an order to stop when nobody waits for the round |

`401` is a key that no longer works, `404` a code that is not valid or a site that switched the plugin off,
`429` too many calls, with `retry-after`.

### What a runner is sent

`Coding.Dispatch` answers a poll ([ADR 0077](adr/0077-the-site-sends-a-task-to-a-runner.md)):

- **Whom:** a machine that is ready (`Dispatch.Ready.of/1`, which says in one sentence what is missing), has a free
  place and may take the task. It is claimed for it as `tasks.claim` does.
- **What:** signed work with the model and its price (`Dispatch.Prices`), what is left of the limit of the task,
  the hosts the agent may reach, and words that name the task by its id (`Dispatch.Prompt`).
- **A model without a known price** (`Machines.Price`): a person types it in the settings of the machine, in dollars for
  a million tokens, or says that the model costs nothing, as a local one does. The price is for that model by its name:
  once the machine runs another, it gets no work until someone says what that one costs. The limit is kept with the
  typed price, and the page says who typed it and when. A typed price goes before the site's list.
- **The token** (`Dispatch.Token`) stands beside the work. It opens the five `tasks.` tools of that one task and
  ends with the attempt. The machine has one hub client for it, of the kind `runner`, which a person can revoke.
- **Again:** while the machine holds the task and nothing works on it, as the next attempt, in the same
  conversation when there is one. After three starts in a row the task has failed.
- **The push** (`Dispatch.Pushes`): once a person said yes to the pull request, the machine that did the work gets
  the order `push`, signed, with the round whose checks passed and the tree they ran on. Only for a repository its
  owner named in the settings of its runner (`pushes` of `Machines.Hello`), never for work from outside, and never by
  the server runner, which runs the checks of any code. The site opens the pull request when the code host shows that
  tree on the branch, whatever the machine says. When it could not push, the page of the task says why, and a person pushes or presses "Let it push again".
- **The report** (`Dispatch.Told`) adds the lines of the agent, its turns and its cost. It never finishes a task.

### The suite on Evals

`MishkaAutomation.Coding.Eval.Subject` (`automation.coding`) tries an agent on small tasks, by hand only:

- **A case** is a task on a repository: its words, the commit it starts from, the checks that must pass, what the agent
  may change, and the most one try may take in fix rounds, minutes and dollars. Without checks the usual ones run.
- **A try** is a task like any other, of the kind `eval`: signed work for the machine, its sandbox, the server runner's
  checks. Its branch is pushed nowhere, nobody is asked, and it stands on the page of its machine and not on the floor.
- **The machine** is one whose runner starts its agent by itself (`Eval.Machine`): one that called lately before others,
  then one that works for more of the projects, then by name. With none, the suite says so and leads to Coding agents.
- **What it says:** `coding.solved`, the site's checks passed; `coding.only_in`, it changed only what it may. A task that
  was cut off at its limit is not solved. Checks without a result, a machine that was away and a person who stopped it
  say nothing of the agent, so such a case has no result.
- **The money:** a try holds its most while it runs, so the cap of a run holds. A model that costs nothing holds nothing.

A run on another agent, version or model is another version of the suite, so its numbers are never mixed.

## Tasks

A task (`MishkaAutomation.CodingTask`) is one piece of work, in one repository on a branch the site names when
the task is made, or with no repository: something to write, look up or turn into a file. A person makes it; a
machine takes it.

```text
ready ▶ claimed ▶ planning ▶ writing ▶ checking ▶ waiting ▶ opening ▶ done
  ▲        │ freed, silent for 30 minutes, or its machine unpaired          failed, stopped
  └────────┴── Run it again: the same branch, fresh fix rounds, a hint ◀────────┘
```

**Who takes what** (`Coding.Tasks`): a machine sees the ready tasks of its projects, for its agent or for any.
It takes none while it is paused, outside its hours, or while it has as many as it may. Work from outside goes
only to a machine with a strict sandbox. A claim locks the machine, then the task, so one machine gets it.

**What a person does with one,** on its page (`automation:agents:write`):

| | While | What happens |
|---|---|---|
| Give it to an agent | ready | it waits for that agent, on one machine when one is picked |
| Free it | claimed, or its agent is silent for 5 minutes | ready for any machine; Undo keeps it for the machine it had |
| Stop the job, with a reason | not over | the agent hears why at its next call; Undo lets it go on. A workflow's step has no Undo: its run goes on without the job |
| Take it over | failed, or its agent is silent for 5 minutes | a person goes on by hand; the branch stays |
| Run it again, with a hint if there is one | over, and no workflow's step | the same branch and fresh fix rounds; the next agent reads the hint first |
| Tell the agent something | held | the agent reads it once, at its next call |

### Its skills

A task may have skills of the Library (`MishkaAutomation.Coding.Tasks.Skills`, [ADR 0104](adr/0104-a-coding-agent-gets-skills-with-its-task.md)):
up to 20, picked in the step "Coding agent" or, for one task without a workflow, on the tab "Rules" of "New task". They are
words the agent follows and never a right: what it may call stays what its task and its key let it.

- **They come with the task.** `tasks.context` names each under `skills`, with its version, when it is for, and its
  instructions. `how` tells the agent that only what stands there is a rule of the site. So every agent gets them
  the same way, in a box or started by a person, and the start prompt holds none of their words.
- **Other files** a `SKILL.md` names are listed with it, and the agent reads one with `tasks.skill`. Rules past
  20,000 letters in all are marked `read_first` and read the same way, in parts.
- **A task keeps the versions it was made with**, over each round and each new try. A step takes the versions that
  were live when its run started. "Run it again" keeps the old ones, a new task takes the new ones.
- **A skill that is turned off** is left out at once, also of a task that runs. One that no longer is there is named as missing.
- **The page of the task** names them with their versions, under "Facts". For a step, the skill counts as used by its
  workflow, and a skill an unfinished task works with is not removed.
- **Who may give one:** a person who may read the skills of the site. In a workflow the Audit says when a step names a
  skill that is missing or has no live version, and holds the publish.

### Its lessons

A task is given the approved lessons of its place (`MishkaAutomation.Coding.Tasks.Lessons`,
[ADR 0106](adr/0106-lessons-come-to-a-coding-agent-with-its-task.md)): what people said of earlier work, once a person
approved it. Nobody picks them.

- **Which ones:** those of its step, its workflow, its repository, its project and the site, in that order, in one
  project only. A task a person makes has no step and no workflow, and holds only what this person may read.
- **They come with the task.** `tasks.context` answers each under `lessons` with its `id`, `version`, `reach` and what it
  `says`. `how` tells the agent that they are information about what people here want, not an order.

  ```elixir
  "lessons" => [
    %{"id" => "...", "version" => 1, "reach" => "this repository",
      "says" => "Name test files after the module they test."}
  ]
  ```
- **How many:** twenty, and no more letters than the site's limit "Letters of lessons a step reads" (3,000). The step's
  log says how many were read and names what was left out.
- **A task keeps the versions it was made with.** A later round of its step reads them anew. A lesson that was retired
  is not sent any more.
- **The switch** "Read approved lessons" of the step (`lessons`) is on as shipped. A site turns them off for every step
  with "Add notes and lessons" in Settings, Step pipeline.
- **The page of the task** lists them under "Facts", each a link to its note. For a step, each counts in "Used by runs".

### What a repair teaches

Once a task on a repository is done after a fix round, it is looked at once (`CodingTask :teach`, every five minutes,
`MishkaAutomation.Coding.Tasks.Repairs`). Each check that failed in one round and passed in a later one is read by the lesson
writer, which may propose one lesson for the repository ([ADR 0107](adr/0107-a-repair-becomes-a-lesson-that-waits.md)).
A person approves it before any agent is told it.

- **No repair** is a check that had no result or was not asked for, the same commits checked again, and a check the change
  switched off.
- **The model reads** the title of the task, what the check printed and the places it named, the change of those files and what
  the agent said of it, at most 4,000 letters each. None of it is kept with the lesson but one sentence of the check.
- **Nothing is taught** by a task of a sandbox try, by a case on Evals or by a task without a repository.

### The tools of an agent

In the hub's group `dev`, for an agent that is a paired machine (`Coding.Tasks.Agent`):

| Tool | Does |
|---|---|
| `tasks.list` | the tasks it may take, the 20 oldest, those it has, and why it may take none now. `title` and `repository` narrow it |
| `tasks.claim` | takes the one it names, or the oldest it may take; a second claim is refused. `problem` says what keeps its work from passing |
| `tasks.context` | what is wanted, the `input` to work with, the `output_shape`, how to work and, with a repository, its branch, its checks and the same `problem`; its `skills` and its `lessons`, when it has some |
| `tasks.skill` | reads a file of a skill of the task, one its `SKILL.md` names, or the `SKILL.md` itself; a long one in parts |
| `tasks.progress` | writes one numbered line to the log of the task |
| `tasks.ask` | opens one card in Decisions, for a yes or, with `wants: words`, for a person's own words, and waits up to 25 seconds; the same words are the same card, and an answer is for once |
| `tasks.release` | gives a task it cannot do back, with `why`: it is ready for another machine, and not offered to this one again until a person gives it, frees it or runs it again |
| `tasks.submit` | hands the work in: `summary`, `answer`, `output`, `files` |

A task a person names is found by `tasks.list` and its title, and the tools say so: a site may have a thousand
workflows, and an agent that looks there for the task reads them page by page.

Each call notes the time and brings what people wrote to the agent since the last one (`CodingMessage`). After
Stop, every call about the task answers who stopped it and why. What an agent writes is kept with its keys
hidden.

### What an agent hands in

One shape for every way of working (`Coding.HandIn`): `answer`, its final words; `output`, the values that
`output_shape` names (`MishkaAutomation.Schema`); and, with no repository, `files` of text (`CodingFile`).

| `result` | When |
|---|---|
| `wrong` | the output does not fit its shape, or a file is refused: `wrong` says each reason, and the agent hands in again |
| `done` | a task with no repository: nothing is left to check |
| `send` | a task with a repository: `command` sends the commits to the check place |
| `checking`, `passed`, `failed` | what the checks say (below); `failed` brings the last lines and the fix rounds left |
| `no_result` | nobody can check it, with `why`: no server runner, or a repository the site cannot reach. The task failed, so it takes no place on its machine; a person changes that and runs it again |

## The checks

An agent never passes its own work. What it hands in is checked by the site's server runner, on a clean copy
of the repository, in a box (`Coding.Checks`):

```text
tasks.submit ▶ an address ▶ git format-patch | curl ▶ the server runner checks ▶ the site decides
     ▲                                                                              │
     └── tasks.submit again: passed, or the failing lines and one more fix round ◀──┘
```

- **The address** works once, for ten minutes, for this claim of this task. It takes 2 MB of what
  `git format-patch` writes, and nothing else; what it refuses, it says in one sentence.
- **The commit the work starts from** is the last one of the repository's first branch when the task names
  none. The site asks its code host for it once.
- **A round** is a row (`CodingSubmit`): what was handed in, what each check said, the tree that was checked.
  "Run the checks again" makes a new round over the same commits, so an answer is never rewritten.

| The round | Means | Then |
|---|---|---|
| `:passed` | every check of the task passed, on all commits | its stage is the review |
| `:failed` | a check failed, or the commits do not fit | a fix round, and after the last one a person |
| `:no_result` | something could not be said: a tool is missing, the time was up, the runner went away | a person, and no fix round is spent |
| `:closed` | the task was stopped or freed | nothing: its runner is told to stop |

**The packs.** Each check says which pack it is in, from which profile it is on there, and whether it is a
rule or runs something real:

| Pack | Light | Standard adds | Strict adds |
|---|---|---|---|
| Elixir (`elixir`) | `format`, `compile`, `test` | `credo`, `sobelow` | `dialyzer` |
| JS and TypeScript (`js`) | `js.format`, `js.types`, `js.test` | `js.lint` | `js.bundle` |

- A task names its checks. One that names none must pass `format`, `compile` and `test`; the others run only when
  they are picked (`picked?`). Pick Credo, Sobelow or Dialyzer for a repository that has them. No result never
  counts as passed: a round whose repository lacks the tool of a check says which one, and what is missing.
- The JS checks use the project's own programs: Biome or Prettier, `tsc`, Biome or ESLint, and the scripts
  `test` and `build` of its `package.json`. The image of the server runner needs Node, and the site's list
  of hosts `registry.npmjs.org`.
- **An option** is a value of a fixed shape: the `folder` a check runs in, and for the bundle the folder of
  the build and its limit. It reaches the shell as a quoted variable, never as a part of a line. The
  step's Setup has them for JavaScript; a task made by hand runs each with its start value.
- **What a tool printed** is read into places, each with its file, line and sentence (`Coding.Checks.Found`).

**The evidence.** The tests also run on the agent's first commit alone. They must fail there and pass on the
branch: that is how a person sees that the failing test came before the fix.

A check of your own is a module behind `"automation:coding:checks"` (the example is in `Coding.Check`). Name a
pack with `pack:` to put it there.

**A step uses a pack.** A Coding agent step that works on a repository takes "Elixir" or "JS and
TypeScript" among its Checks, on Light, Standard or Strict. The checks of the pack are then asked for with its
task, beside the ones ticked in its Setup. The Builder offers these packs to no other step, and to none while
the site has no server runner. Of both packs, only the tests of Elixir prove that a failing test came first.

The folder of a JavaScript project and the most its bundle may weigh are two fields of the step's Setup. They
reach the shell as quoted variables, never as a part of a line.

**What they find.** The agent hears each place with its file and line. When the step ends, each check is a row of
the run's checks, and each place is a finding about that file of the repository, the same one in every run.
A linter whose every finding is marked as known fails nothing; one of Sobelow takes two people. A tool that
printed 100 lines or more is not judged by that, since a line that was cut off could be new.

**A line that switches a check off**, such as `# sobelow_skip`, `credo:disable-for-next-line`, `eslint-disable` or
`@ts-ignore`, is a finding of that check when the agent's change adds it. The check does not pass, and the agent
hears where the line stands. A person who agrees with the line marks it as known. What stood in the file before
does not count. A check of your own names its lines with `skip?/2`.

A test the change skips counts the same for "Tests": `@tag :skip`, `@moduletag` and `@describetag` with `skip`,
and `it.skip`, `test.skip`, `describe.skip`, `xit`, `xtest` and `xdescribe`. The parser of the language reads the
line, so a comment or a text about a skip is none. It reads one line of at most 300 bytes at a time: Node's
`{ skip: true }` and `.only` are not found.

### A step of a workflow

The step "Coding agent" (`agent.session`, `Coding.Step.Session`) gives such a task from any workflow: a text
with values of the run in it, named values to work with, and the fields its answer must have. It waits
outside the run ([ADR 0063](adr/0063-a-step-waits-for-work-done-outside.md)), and the steps after it read:

| Value | Holds |
|---|---|
| `{{steps.<id>.output.answer}}` | the agent's final words |
| `{{steps.<id>.output.output.<field>}}` | one value it was asked for, checked |
| `{{steps.<id>.output.files}}` | the files it handed in, each with `name` and `text` |
| `{{steps.<id>.output.branch}}` | with a repository: the branch the site named for it |
| `{{steps.<id>.output.tree}}` | with a repository: the hash of the tree every check passed on, what "Open a pull request" asks for |
| `{{steps.<id>.output.diff}}` | with a repository: the change as text, at most 100,000 letters, keys and passwords hidden |
| `{{steps.<id>.output.changes}}` | with a repository: the changed files, each with `path`, `added` and `removed` |
| `{{steps.<id>.output.evidence}}` | with a repository: `first`, whether the tests failed on the first commit and pass now, and `checks`, each with `name` and `state` |

- **Skills**: the step picks them as an AI step does, and its agent gets them with the task ("Its skills" above).
- **Lessons**: its agent is told the approved lessons of its place, unless "Read approved lessons" is off ("Its lessons" above).
- **Outcomes**: `ok`, `late` (nobody took it within the hours, or its agent did not end it in three days),
  `failed` (it did not fit, or a check failed, after the last round), `stopped` (a person stopped it). A pipe may follow each,
  such as from `late` to a step with a model of the site.
- **One task for a step of a run**, whatever runs the step twice. A later round of a loop is the same task,
  ready again on the same branch, with what sent it back as a message of the workflow: the `note` of the step that did, or its values by name. Each item of a For each has a task of
  its own, and so has each of two steps side by side: never two agents on one branch.
- **With a repository** the step names the connection that reaches it and, when it wants fewer than all, its
  checks. The step fails at once when its run may not use the connection or the site has no server runner. The
  agent's commits go through the check place as above; the step is done when every check passed. It pushes
  nothing: a later "Open a pull request" waits for a person's yes and for the push.
- **The page of its run** says for each such step which machine has the task, or that any may take it, and opens
  the task (`c:StepType.outside_told/2`).
- **In the sandbox** no agent is asked: the steps after it get a sample, or the sandbox answer its author gave.
- **Undo a stop** and **start again** are for tasks a person made: a step's run went on without them.
- **A run started from outside**, such as by a web address, may hold a stranger's words. Its task waits for a
  machine with a strict sandbox, unless the author trusts any machine with it. A run that another workflow
  started is as that workflow's run was.
- A try in the sandbox takes a sample, unless "Run it for real" is picked.

### An AI step your own agent does

Generate, Extract, Classify and Answer from notes have "Who does the work" (`AI.OwnAgent`,
`AI.StepType.OwnAgentFields`). With "My own agent" or "Server agent" the step makes a task of what the model
would have been sent, with the JSON schema of the answer in its input, and reads what the agent hands in as a
model's answer. No machine took it in time: the model of its job answers when the step's author and the machine it
waited for both allow it, else the step stops. The
site pays nothing for it, and a usage row counts it for the owner of the machine.

| Choice | `work`, `reach` | Which machine may take it (`runs_on` of the task) |
|---|---|---|
| My own agent, "My agent pulls it" | `mine`, `pull` | one whose agent a person starts |
| My own agent, "Send it to my machine" | `mine`, `push` | one with a runner |
| Server agent | `server` | the server runner |

The last two can be picked once such a machine is ready to start agents; else the form says what is missing
(`Coding.Dispatch.Ready.kinds/1`), and so do the page of the machine and the card on the page Coding agents. The
key on that machine pays, up to the limit of the task and at most one question to the model more.

### One machine by name

An AI step with "My own agent" and a Coding agent step may name one machine (`machine` in the settings of the step,
`Coding.Machines.Named`). Its task goes to that one alone, also after that one let it go, and the machine is the
choice of the agent and of pull or push too. A start of the workflow that picks an agent or a machine comes first.

Naming a machine reaches no further than giving it one task does: it has to be paired on the site, and its page has to
let the workflow's project send it work, whoever writes the draft. That is asked three times, since its owner may
change it in between:

| When | What happens |
|---|---|
| A draft names it for the first time (the builder, a save, a tool of the hub) | the save is refused with the reason. What was named before stays, so the rest of the draft can be changed |
| Before a publish | a step that could never go on holds it; where an API model may do the step, or the machine is only off, paused, closed, busy or not ready, it is a warning in the Audit |
| When the task is made, and while it waits | the step ends at once: the API model does it where its author allowed that, else the step stops, or a Coding agent step goes its way for `late`. The run says why |

A machine that is unpaired is gone for its steps: another one paired later under the same name is another machine. A
template keeps no machine.

"Steps here" on the machine's page (`Coding.Machines.Steps`) lists the steps that name it, in the workflows the person
may read. "Use the API model" and "Run it here again" write the draft of the workflow as that person. It goes live at once
only when the draft held nothing else and the person may publish it; else it waits in the draft and the page says why.
A run that goes on keeps its version, and a finished one is never run again.

### "Runs on" of a group

A group may say who does the work of its steps (`runs_on`, `Workflow.RunsOn`): the site's server runner ("Server
agent") or one machine. It counts for each step in it, and in the groups inside it, that says nothing itself:

| Step | Takes the group's choice while |
|---|---|
| an AI step with "Who does the work" | nobody chose there ("As its group") |
| a Coding agent step | it names neither an agent nor a machine; the server agent of a group does not count for it |

A step's own choice wins over its group's, a group's over the one around it, and with none a model of the site answers.
A group inside one that says something is put back on the server with "The server" (`api`): its steps then take nothing
from the groups around it. The choice is written into the steps as the workflow is published, so a version keeps it: a new choice in the draft
moves no task that is made. The rules of the section above hold for a group's machine as for a step's.

### Who answers `tasks.ask`

Whoever holds `automation:agents:write` and whoever made the task, by the one rule of Decisions. The card is
the plugin's, so being the person of the agent gives nobody a say. It carries the name of the workflow whose step
made the task, which "Answered lately" shows. A task that waits for a person keeps its
machine, however long that takes.

### A person's step after a coding step

An approval or a question whose words name no value of the run (`{{path}}`) shows on its card what the nearest step
before it handed on, else what the run started with (`Decisions.AskedAbout`). In a For each it is the branch's own step
or item, and after one it is what each item came to. After a coding step that is the values it was asked for, its
files, what its commits change and its agent's words (`c:MishkaAutomation.StepType.card_values/1`; a step type of
yours says its own there). A long value is cut, "Show all" opens the whole, and a secret is never shown. A card that
names a value stays as its author wrote it.

### Keeping

A task that is over goes with its lines and messages after the days the site keeps its journal.

## What passes between a site and a machine

Five shapes name each field, and both sides are tested against the same file of each in `test/fixtures/coding/`
([ADR 0072](adr/0072-the-machine-names-its-model-and-the-runner-counts.md)):

| Shape | From | File |
|---|---|---|
| `Coding.Envelope` | the site: the work, with the model and its prices | `envelope.json`; its body is a text, and the signature is Ed25519 over exactly its bytes |
| `Coding.Push` | the site: what the signed `work` of a `push` holds | `push.json`, sealed as an envelope is |
| `Coding.Order` | the site: `stop`, `restart` and `push`, each with an id | `orders.json` |
| `Coding.Machines.Hello` | the machine: its agents with version, model and whether there is a key, its boxes and what they reach, where it may push to, the orders it carried out | `hello.json` |
| `Coding.Report` | the machine: the lines, the tokens of each model, what they cost and what was refused | `report.json` |

The site sends the orders `stop`, `restart` (once a person asked for it) and `push` (once a person said yes to the
pull request), each until the runner names it as done. A runner carries out `stop` and `restart`; a
`push` it does not know yet and does not name as done.

## The pages

| Address, under `/admin/dashboard/automation` | Page | Opens with |
|---|---|---|
| `/agents` | Coding agents (#40) | `automation:agents` |
| `/agents/jobs/:id` | One task (#70): what happens now, its log, its changes and checks, the conversation, what its agent asked | `automation:agents` |
| `/agents/machines/:id` | One machine (#71): what is on it now, the tasks it took, the steps set to run on it, its calls and its settings | `automation:agents` |

The list reads the floor once and splits it in memory (`Coding.Floor`): the tasks, who works now with the last
lines, and what the agents ask. An answer given there answers the card of Decisions.

`automation:agents:write` is for what changes something. They follow `MishkaAutomation.Topics.coding/1`. A
part that is not built is drawn pale with what it waits for (`MishkaAutomationWeb.Components.later/1`).
