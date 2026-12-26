# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Dev.SampleWorkflows do
  @moduledoc """
  What `MishkaAutomation.Dev.Samples` seeds: its people, its projects with each person's role, and
  its workflows, as data.

  ## The named workflows, one for each state the pages draw

  | workflow | project | what its page shows |
  | --- | --- | --- |
  | Fix an issue | Engineering | failing: its newest run stopped at "Check the code"; it dropped to level 1 |
  | Publish a post from a URL | Content | waits for a person at "Approve the post", in round 2: an editor sent the draft back |
  | Refund helper | Commerce | waits for a person on a refund above the limit; an older run was stopped |
  | Nightly CVE check | Engineering | running: its newest run is at "Wait for the advisories feed" |
  | Share a published post | Content | healthy; each run went round its check twice before its loop's cap |
  | Moderate new comments | Content | healthy; each run went through a for-each group of three comments |
  | Stock sync | Commerce | its newest run tries "Fetch the warehouse stock" again, then fails |
  | Changelog writer | Engineering | failing, after its newest run was started again from "Write the entry" |
  | Weekly site audit | Marketing | paused by its owner, with why |
  | Translate new docs pages | Content | a draft, never published |
  | Welcome email | Marketing | healthy, with a sandbox run among its runs |
  | Old newsletter signup | Marketing | archived, with why |
  | Open an issue from a ticket | Support | names the connection "GitHub · mishka-group"; its calls are kept by `connection_calls/0` |
  | Tell the team on Telegram | Operations | names the connection "Telegram bot", with its calls |
  | Read the billing totals | Commerce | a draft that names the paused "Internal billing API" |
  | Remove unused libraries | Engineering | its "Use a CMS tool" step calls `installer:library:uninstall`, which the site's blocklist refuses: every run is stopped there (healthy: a stopped run is no failure) |
  | Route a payment event | Commerce | runs in memory (ADR 0017): a webhook with a secret address that answers with the run's output, a check and a log line; it keeps no runs, so the Control room's Memory runs part lists it with no numbers until it is called |
  | Knowledge check | Content | never run: a person runs it in the Editor; its Search Knowledge step finds the editor's release note among the seeded notes and its Keep a note step keeps what it found, which waits for a person as the Content memory says |

  ## The workflows of the Decisions page

  | workflow | project | its cards |
  | --- | --- | --- |
  | Docs translator | Content | a question with three answers; picked by Mina or Lena, one rejected, one ended |
  | Digest writer | Operations | Alex approves the weekly summary; one ended after two reminders |
  | Fix a reported bug | Engineering | Owen gives one card to Ben, gives another and takes it back; one sent back, one rejected, one ended |
  | Close solved tickets | Support | Tara approves; one waits two days |
  | Newsletter issue | Marketing | Jonas approves, rejects one for "not now" |

  With "Publish a post from a URL" (Lena and Mina, a Public change) and "Refund helper" (Sara, a
  Risky action, one about to end) every kind of card waits, each with its own end time, and every
  sample person has answered some. Each run's input carries what its card shows under `"card"`
  (`title`, `subject`, `body`, `chips`, `look`, `proof`), read once by
  `MishkaAutomation.Decisions.Card` when the card opens.

  ## The workflows of Trust and budgets

  Each has run enough at its level to ask to go up, and its `trust` says what happened to its level
  then (`MishkaAutomation.Dev.Samples`):

  | workflow | project | its level |
  | --- | --- | --- |
  | Translate search terms | Content | Lena asked, Alex raised it from 2 to 3 with 8 of 8 lines on record |
  | Index failed payments | Commerce | raised from 2 to 3, ran the rule's runs again, then raised to 4 |
  | Summarize newsletter signups | Marketing | raised from 2 to 3; the raise ended, so it dropped back to 2 by itself |
  | Draft new products | Commerce | lowered from 2 to 1 by Alex: a check started to fail |
  | Refund small orders | Commerce | asked for 3; Alex refused: no tested undo for a refund |
  | Publish product pages | Content | asks for 3 with 6 of 8 lines on record |
  | Weekly link check | Marketing | asks for 3 with 8 of 8 lines on record |
  | Tag new comments | Content | asks for 2 from level 1 with 5 of 8 lines on record |
  | Sort support tickets | Support | may ask for 3: its record holds, nobody asked yet |

  Besides them, `all/2` makes `many` more from a list of verbs and things, as the design's list
  does: most healthy, some failing, waiting, running, paused or drafts, in every project and of
  every owner.

  ## A workflow

  `%{name:, description:, project:, owner:, level:, draft:, versions:, history:, now:, after:,
  by_hand?:}`: `versions` are the change notes of its published versions, oldest first (none for a
  draft); `history` and `now` are its runs, oldest first, `history` dated back over two weeks and
  `now` left at today; `after` is what happens once they ran (`{:lower, level, why}`,
  `{:pause, why}`, `{:archive, why}`); `trust` is what happens to its level after that
  (`{:ask, asker, lines}`, `{:raise, asker, lines}`, `{:refuse, asker, why}`, `:expire`,
  `{:runs, count}`, each a person's key or an action of the engine); `by_hand?` says whether its
  owner starts its runs (a workflow that starts by itself is started by the seed's master); an
  optional `limits` is merged into its draft's limits (`"run_mode" => "memory"`).

  A run is `{:run, input}`, `{:run, input, answers}`, `{:sandbox, input}` or `{:again, input}` (it
  fails, then it is started again from the step it failed at). Its answers are done to its open
  card in turn: an answer map (its owner answers at once), `:stop` (the run is stopped),
  `{:answer, who, seconds, answer}` (the card waits `seconds`, then `who`, a person's key or
  `:owner`, answers), `{:age, seconds}` (the card has waited that long), `{:give, from, to, note}`,
  `{:take_back, who}`, `{:remind, times}` and `:expire` (nobody answered in time). `pattern/2` turns a line of letters into runs, as the design
  draws the last 20: `g` ended well, `a` asked a person, `r` failed, `x` stopped, `s` sandbox.

  Its steps read under `input` only what its start hands, or a name its `inputs` ask for
  (`asking/2`): each with the value of its first run as the default, so a run started by itself, or by
  a person who fills nothing in, goes the way that run went. A name no run gave is needed, and a start
  without it says so.

  Only the steps meant to fail reach the network: they call an `.invalid` address (RFC 6761), so
  they fail the same way offline and online.
  """

  alias MishkaAutomation.Workflow.Definition

  @people [:lena, :owen, :sara, :jonas, :mina, :alex, :tara, :ben]
  @hour 3600

  @accounts %{
    lena: "lena.fischer",
    owen: "owen.ward",
    sara: "sara.nilsson",
    jonas: "jonas.weber",
    mina: "mina.park",
    alex: "alex.brandt",
    tara: "tara.singh",
    ben: "ben.okafor"
  }

  @projects [
    {"Engineering", [owen: :publisher, ben: :publisher, alex: :runner]},
    {"Content", [lena: :publisher, mina: :publisher, jonas: :runner]},
    {"Commerce", [sara: :publisher, alex: :runner]},
    {"Marketing", [jonas: :publisher, lena: :runner]},
    {"Operations", [alex: :publisher, owen: :runner]},
    {"Support", [tara: :publisher, sara: :runner]}
  ]

  @doc "The people's keys, each the account `account/1` names."
  @spec people() :: [atom()]
  def people, do: @people

  @doc """
  The account of a person's key, `<first>.<last>`, which the core makes `<first>.<last>@<site>.test`,
  so the pages read the person's whole name from it (`MishkaAutomation.People.display/1`).
  """
  @spec account(atom()) :: String.t()
  def account(key), do: Map.fetch!(@accounts, key)

  @doc "The projects, each with its members' roles."
  @spec projects() :: [{String.t(), keyword()}]
  def projects, do: @projects

  @doc """
  The site's sample connections, as the Settings page's Connections part shows them: each with
  its kind, where it may be sent, what it is for, and its state: `:new` (saved, never used yet),
  `{:used, seconds}` (healthy, last used that long ago), `{:ends, days, seconds}` (it ends in
  `days`), `{:refused, seconds}` (the other side refused it that long ago) or
  `{:paused, seconds}`.
  """
  @spec connections() :: [map()]
  def connections do
    [
      connection("Anthropic key", "api_key", "https://api.anthropic.com", :new,
        description: "The model provider of every AI step.",
        options: %{"header" => "x-api-key"}
      ),
      connection("GitHub · mishka-group", "bearer", "https://api.github.com", {:used, 300},
        description:
          "Reads issues and code, opens issues and pull requests, and sends signals when a label is added."
      ),
      connection("Telegram bot", "bearer", "https://api.telegram.org", {:used, 2 * @hour},
        description: "The Telegram bot account of the site."
      ),
      connection(
        "Slack workspace",
        "bearer",
        "https://slack.com/api",
        {:ends, 6, 22 * @hour},
        description: "The Slack app of the support team."
      ),
      connection("Discord application", "bearer", "https://discord.com/api", {:used, 3 * @hour},
        description: "Commands and buttons in the community server."
      ),
      connection("Help desk", "webhook_secret", nil, {:used, 2 * @hour + 1200},
        description: "Checks the tickets the help desk sends."
      ),
      connection(
        "Warehouse API",
        "api_key",
        "https://warehouse.example.invalid",
        {:refused, 3 * @hour},
        description: "Reads stock and tracking numbers for the shop."
      ),
      connection("CI", "webhook_secret", nil, {:used, 2 * @hour - 600},
        description: "Checks the build results the CI sends."
      ),
      connection(
        "Internal billing API",
        "basic",
        "https://billing.example.invalid",
        {:paused, 3 * 24 * @hour},
        description: "Invoices and refunds, until the new billing goes live.",
        options: %{"user" => "automation"}
      )
    ]
  end

  @doc """
  The site's sample blocklist (`MishkaAutomation.BlockRule`), as the design's Trust board lists it
  under "Blocked at run time": each rule's `pattern` and `why`. They name tools the site has (the
  core's library tools, the Blog's removal of a post), and "Remove unused libraries" calls one, so
  Never allowed shows real refusals.
  """
  @spec block_rules() :: [%{pattern: String.t(), why: String.t()}]
  def block_rules do
    [
      %{
        pattern: "installer:library:uninstall",
        why:
          "Removing a library stops every page and workflow that uses it. A person does it from Plugins."
      },
      %{
        pattern: "installer:library:install",
        why: "New code reaches the site only from Plugins, after a person reads what it does."
      },
      %{
        pattern: "blog:*:destroy",
        why: "A post is removed by an editor in the Blog, never by a workflow or a bot."
      }
    ]
  end

  @doc """
  What a sample trigger of `type` hears once when the samples are made, as `:fire` takes it: where
  it came from, its id and what arrived, so the Signals log reads every kind. A blog post's
  publish hands the post's own fields, the ones the sample steps on that event read.
  """
  @spec signal(String.t(), map(), non_neg_integer()) :: map()
  def signal("webhook", _settings, index),
    do: %{
      source: "webhook",
      event_id: "ticket-#{88_213 + index}",
      payload: %{"ticket" => 88_213 + index, "from" => "help desk"}
    }

  def signal("event", %{"event" => "blog:post:published" = event}, index),
    do: %{
      source: "cms",
      event_id: "post-#{1_200 + index}",
      payload: %{"event" => event, "post" => record("Post", index)}
    }

  def signal("event", settings, index),
    do: %{
      source: "cms",
      event_id: "page-#{1_200 + index}",
      payload: Map.put(record("Page", index), "event", settings["event"])
    }

  def signal(_signal, settings, index),
    do: %{
      source: "signal",
      event_id: "#{settings["name"]}-#{2_291 + index}",
      payload: %{"name" => settings["name"], "id" => 2_291 + index}
    }

  defp record(kind, index) do
    number = 1_200 + index

    %{
      "id" => "#{number}",
      "title" => "#{kind} #{number}",
      "slug" => "#{String.downcase(kind)}-#{number}"
    }
  end

  defp connection(name, kind, base_url, state, opts) do
    %{
      name: name,
      kind: kind,
      base_url: base_url,
      state: state,
      description: Keyword.get(opts, :description),
      options: Keyword.get(opts, :options, %{}),
      secret: "sample-secret-" <> String.duplicate("x", 24)
    }
  end

  @doc "Why the stopped sample run was stopped."
  @spec stop_reason() :: String.t()
  def stop_reason, do: "The customer took the request back."

  @doc "The names of the named workflows, in the order they are made."
  @spec names() :: [String.t()]
  def names, do: Enum.map(named(%{}), & &1.name)

  @doc "The names of the workflows made for the Decisions page, in the order they are made."
  @spec decision_names() :: [String.t()]
  def decision_names, do: Enum.map(decisions(%{}), & &1.name)

  @doc """
  Every workflow: the named ones, the ones of the Decisions page, then `many` generated ones;
  `people` names the answerers.
  """
  @spec all(map(), non_neg_integer()) :: [map()]
  def all(people, many),
    do:
      named(people) ++
        decisions(people) ++ trusted(people) ++ Enum.map(0..(many - 1)//1, &generated(&1, people))

  defp named(people) do
    [
      fix_an_issue(people),
      publish_post(people),
      refund_helper(people),
      nightly_cve(),
      share_post(),
      moderate_comments(),
      stock_sync(),
      changelog_writer(people),
      weekly_audit(),
      translate_docs(people),
      welcome_email(),
      newsletter_signup(),
      issue_from_ticket(),
      tell_the_team(),
      billing_totals(),
      remove_libraries(),
      route_payment(),
      knowledge_check()
    ]
  end

  defp spec(name, description, project, owner, fields) do
    Map.merge(
      %{
        name: name,
        description: description,
        project: project,
        owner: owner,
        level: 2,
        versions: ["First version"],
        history: [],
        now: [],
        after: [],
        trust: [],
        by_hand?: true
      },
      fields
    )
    |> then(&Map.put(&1, :draft, draft(&1)))
  end

  defp draft(%{draft_parts: {groups, pipes, triggers}} = spec) do
    %{
      "meta" => %{"name" => spec.name, "description" => spec.description},
      "limits" => Map.merge(%{"level" => spec.level}, Map.get(spec, :limits, %{})),
      "triggers" => triggers,
      "groups" => Enum.map(groups, &elem(&1, 0)),
      "steps" => Enum.flat_map(groups, &elem(&1, 1)),
      "pipes" => pipes
    }
    |> asking(first_input(spec))
  end

  defp draft(_spec), do: nil

  @doc "What the first run of the sample `spec` is given, an `item` for one that is never run."
  @spec first_input(map()) :: map()
  def first_input(%{history: history, now: now}) do
    case history ++ now do
      [run | _later] -> elem(run, 1)
      [] -> %{"item" => "1"}
    end
  end

  @doc """
  `draft` with an input shape for what its steps read and its start does not hand: each name with
  the value `input` holds as its default, and needed when it holds none. A draft whose start hands
  all of them, or that asks for the rest already, is left as it is.
  """
  @spec asking(map(), map()) :: map()
  def asking(draft, input) do
    names = Definition.input_names(draft)
    fields = List.wrap(draft["inputs"]["fields"])
    known = given(draft["triggers"]) ++ Enum.map(fields, & &1["name"])

    case names -- known do
      [] ->
        draft

      _missing ->
        missing = names -- Enum.map(fields, & &1["name"])
        fields = fields ++ Enum.map(missing, &asked(&1, input[&1]))
        Map.put(draft, "inputs", %{"fields" => fields})
    end
  end

  defp asked(name, nil),
    do: %{"name" => name, "label" => label(name), "type" => "string", "required" => true}

  defp asked(name, value), do: name |> typed(value) |> Map.put("default", value)

  defp typed(name, value) when is_integer(value),
    do: %{"name" => name, "label" => label(name), "type" => "integer"}

  defp typed(name, [%{} = row | _rows]) do
    fields = for {name, value} <- row, do: typed(name, value)
    %{"name" => name, "label" => label(name), "type" => "list", "fields" => fields}
  end

  defp typed(name, _text), do: %{"name" => name, "label" => label(name), "type" => "string"}

  defp label("url"), do: "Link"
  defp label(name), do: String.capitalize(name)

  # The names the start of a draft hands its run; a person who starts one hands what they are asked.
  defp given([%{"type" => "manual"}]), do: []
  defp given([%{"type" => "schedule"}]), do: Map.keys(due())
  defp given([%{"type" => type} = start]), do: Map.keys(heard(type, start["settings"], 0))

  # What a schedule hands (`MishkaAutomation.TriggerType.Schedule.gives/0`).
  defp due, do: %{"since" => "2026-01-04T06:00:00Z", "scheduled_for" => "2026-01-05T06:00:00Z"}

  defp heard(type, settings, index), do: signal(type, settings || %{}, index).payload

  @doc """
  `draft`, the stored one of a sample made before, as `all/2` makes it now: a step that read `item`
  reads what its start hands, and it asks for the rest (`asking/2`) with `input`, what its first run
  was given.
  """
  @spec renewed(map(), map()) :: map()
  def renewed(%{"triggers" => [_start] = triggers} = draft, input) do
    {path, handed} = handed(triggers, 0)

    case Definition.input_names(draft) == ["item"] and path != "input.item" do
      true -> draft |> reading("input.item", path) |> asking(handed)
      false -> asking(draft, input)
    end
  end

  def renewed(draft, _input), do: draft

  defp reading(value, path, path_now) when is_map(value),
    do: Map.new(value, fn {key, inner} -> {key, reading(inner, path, path_now)} end)

  defp reading(value, path, path_now) when is_list(value),
    do: Enum.map(value, &reading(&1, path, path_now))

  defp reading(path, path, path_now), do: path_now
  defp reading(value, _path, _path_now), do: value

  @doc """
  The runs a line of letters stands for, oldest first: each letter is looked up in `runs`, a map of
  a letter to a run.
  """
  @spec pattern(String.t(), %{integer() => tuple()}) :: [tuple()]
  def pattern(line, runs), do: for(<<letter <- line>>, do: Map.fetch!(runs, letter))

  ## The named workflows

  defp fix_an_issue(people) do
    later = {:run, %{"issue" => "412", "fix" => "later"}}
    ready = {:run, %{"issue" => "418", "fix" => "ready"}}

    spec(
      "Fix an issue",
      "Takes an issue, checks the fix and opens a pull request after a person says yes.",
      "Engineering",
      :owen,
      %{
        versions: [
          "First version",
          "The plan step reads the stack trace",
          "Checks run the formatter too",
          "The approval card shows the diff",
          "Opens a draft pull request first"
        ],
        history: pattern("gggrggggggrggggrr", %{?g => later, ?r => ready}),
        now: [ready],
        after: [{:lower, 1, "Three runs in a row stopped at \"Check the code\"."}],
        draft_parts:
          {[
             group("work", "Fix it", [
               has("auto_read", "Read the issue", "input.issue"),
               has("ai_find", "Find the code", "input.issue", "searches the repository"),
               equals("ai_plan", "Plan the fix", "input.fix", "ready"),
               has("agent_write", "Write the fix", "input.issue", "Claude Code on the server"),
               call(
                 "check_code",
                 "Check the code",
                 "https://ci.example.invalid/checks",
                 1,
                 "tests, format, a judge"
               ),
               approval(
                 "ask",
                 "Ask before the pull request",
                 "Open the pull request?",
                 people[:owen]
               ),
               call(
                 "tool_open",
                 "Open the pull request",
                 "https://code.example.invalid/pulls",
                 1,
                 "an outside action"
               ),
               has("auto_report", "Report", "input.issue")
             ])
           ], [], manual()}
      }
    )
  end

  @posts [
    "What is new in the installer",
    "How we test extensions",
    "Five things about Gervaz tables",
    "Installer events, explained",
    "A CMS without a build step",
    "What a site admin can change",
    "Faster tables with streams"
  ]

  defp publish_post(people) do
    back = %{
      "answer" => "changes",
      "back_to" => "ai_write",
      "note" => "One link returns 404. Fix it and send it again."
    }

    now =
      post(
        "Why we built a multi-site CMS",
        "One install that serves many sites, each with its own domain, pages and users. The draft explains the choice, the cost of the alternatives, and what we would do differently.",
        ["1,180 words", "5 sources", "Draft 4183"],
        "Most teams that run more than one site end up with more than one install. Each install has its own users, its own updates and its own bugs.\n\nWe wanted one install that serves many sites. Each site keeps its own domain, pages, media and people, and a master can see all of them."
      )

    spec(
      "Publish a post from a URL",
      "Drafts a post from a link, checks it, and publishes after an editor approves.",
      "Content",
      :lena,
      %{
        versions: [
          "First version",
          "New step: check the draft",
          "The approval card shows the post's title",
          "Shorter prompt for the draft",
          "Shares to the channel after publishing",
          "The check reads every link"
        ],
        history: Enum.map(0..15, &post_run/1),
        now: [{:run, now, [{:answer, :mina, 2460, back}, {:age, 7 * @hour + 6 * 60}]}],
        draft_parts:
          {[
             group("post", "Write and publish", [
               has("auto_url", "A URL arrives", "input.url"),
               has("tool_fetch", "Fetch the page", "input.url"),
               has("ai_outline", "Research and outline", "input.url"),
               has("ai_write", "Write the draft", "input.url"),
               has("check_draft", "Check the draft", "input.url", "links, grammar, a judge"),
               approval(
                 "approve",
                 "Approve the post",
                 "Publish \"Why we built a multi-site CMS\"?",
                 people[:lena],
                 8
               ),
               has(
                 "tool_publish",
                 "Publish on Mishka Blog as you",
                 "input.url",
                 "a public change"
               ),
               has(
                 "tool_share",
                 "Send the link to the Telegram channel",
                 "input.url",
                 "an outside action"
               ),
               has("auto_learn", "Save what was learned", "input.url")
             ])
           ], [], manual()}
      }
    )
  end

  # One older run of "Publish a post from a URL": most approved by Lena or Mina after a few
  # minutes, two rejected with their reason, one sent back once.
  defp post_run(index) do
    title = Enum.at(@posts, rem(index, length(@posts)))
    who = if rem(index, 3) == 1, do: :mina, else: :lena
    waited = (2 + rem(index * 5, 37)) * 60
    input = post(title, nil, ["#{900 + index * 37} words"], nil)

    case index do
      4 ->
        {:run, input,
         [
           {:answer, :mina, 7200,
            rejected("Too early. The release is not tagged yet.", "not_now")}
         ]}

      11 ->
        {:run, input, [{:answer, :lena, 1500, rejected("The title promises too much.", "wrong")}]}

      7 ->
        back = %{
          "answer" => "changes",
          "back_to" => "ai_write",
          "note" => "Shorter, and without the exclamation mark."
        }

        {:run, input, [{:answer, :lena, 900, back}, {:answer, :lena, 300, approved()}]}

      _approved ->
        {:run, input, [{:answer, who, waited, approved()}]}
    end
  end

  defp post(title, summary, facts, draft) do
    %{"url" => "https://example.com/" <> slug(title)}
    |> carded(%{
      "title" => ~s(Approve the post "#{title}"),
      "subject" => title,
      "body" => summary,
      "chips" => facts,
      "risk" => "It will be public on mishka.tools/blog.",
      "card_class" => "pub",
      "look" =>
        draft && %{"label" => "Read the draft", "title" => "Draft: " <> title, "text" => draft},
      "proof" => [
        {"Links resolve", "passed", "ok"},
        {"Grammar and spelling", "passed", "ok"},
        {"Rubric judge, another model", "8.6 of 10", "ok"},
        {"Fix rounds used", "1 of 2", "warn"}
      ]
    })
  end

  # What the run's card shows, under "card" in its input (`MishkaAutomation.Decisions.Card`):
  # each check of `proof` a `{text, value, tone}`.
  defp carded(input, card) do
    proof =
      for {text, value, tone} <- card["proof"] || [],
          do: %{"text" => text, "value" => value, "tone" => tone}

    shown =
      card
      |> Map.put("proof", proof)
      |> Map.reject(fn {_key, value} -> value in [nil, []] end)

    Map.put(input, "card", shown)
  end

  defp slug(title),
    do: title |> String.downcase() |> String.replace(~r/[^a-z0-9]+/, "-") |> String.trim("-")

  defp approved, do: %{"answer" => "approved"}

  defp rejected(note, reason),
    do: %{"answer" => "rejected", "note" => note, "reason_kind" => reason}

  defp refund_helper(people) do
    small = {:run, refund("88190", "20376", 40, nil)}

    spec(
      "Refund helper",
      "Reads a ticket that asks for money back and finds the order. Above $100 a person decides.",
      "Commerce",
      :sara,
      %{
        versions: ["First version", "The limit is $100", "The card shows the order"],
        history:
          Enum.map(0..13, fn index ->
            refund_run(index, small)
          end),
        now: [
          {:run,
           refund(
             "88205",
             "20391",
             138,
             "Arrived late, the customer asks for the delivery fee back."
           ), [{:age, 22 * @hour}, {:answer, :sara, 720, approved()}]},
          {:run,
           refund(
             "88229",
             "20433",
             180,
             "Two of the three cups arrived broken. Photos attached."
           ), [{:age, 21 * @hour}]},
          {:run,
           refund(
             "88213",
             "20418",
             240,
             "The lamp arrived with a cracked base. Photos attached. I would like my money back."
           ), [{:age, 19 * @hour}]}
        ],
        draft_parts:
          {[
             group("refund", "Refund", [
               has("auto_ticket", "Read the ticket", "input.ticket"),
               has("tool_order", "Find the order", "input.ticket"),
               rule("ai_decide", "Decide", "input.amount", "gt", 100),
               approval(
                 "ask",
                 "Ask about a refund above the limit",
                 "Refund $240.00 for order 20418?",
                 people[:sara],
                 24
               ),
               "tool_refund"
               |> has("Refund through the payment provider", "input.ticket", "a risky action")
               |> Map.put("risk_class", "payments"),
               has("ai_answer", "Answer the customer", "input.ticket", "an outside action")
             ])
           ], [], manual()}
      }
    )
  end

  # The older runs of "Refund helper": small ones go on alone; above the limit Sara approves,
  # rejects one, one is stopped and one ended with nobody answering.
  defp refund_run(index, _small) when index in [2, 5, 8, 10, 12] do
    order = "#{20_300 + index * 7}"
    amount = 120 + rem(index * 37, 200)

    case index do
      5 ->
        {:run, refund("#{88_100 + index}", order, amount, nil), [:stop]}

      8 ->
        {:run, refund("#{88_100 + index}", order, amount, nil),
         [
           {:answer, :sara, 2400,
            rejected("The refund is right, but the customer already got a replacement.", "wrong")}
         ]}

      10 ->
        {:run, refund("#{88_100 + index}", order, amount, nil), [{:remind, 2}, :expire]}

      _approved ->
        {:run, refund("#{88_100 + index}", order, amount, nil),
         [{:answer, :sara, 300 + index * 140, approved()}]}
    end
  end

  defp refund_run(_index, small), do: small

  defp refund(ticket, order, amount, words) do
    above? = amount > 100

    carded(%{"ticket" => ticket, "amount" => amount}, %{
      "title" => "Refund above the limit: order #{order}",
      "subject" => "Refund $#{amount}.00 to the customer",
      "body" =>
        (words || "The customer asks for the money back.") <>
          " The limit for refunds without a person is $100.",
      "chips" => ["$#{amount}.00", "photos attached", "order #{order}"],
      "risk" => "A refund of $#{amount}.00. The limit of the workflow is $100.00.",
      "look" =>
        words &&
          %{
            "label" => "See the ticket",
            "title" => "Ticket #{ticket}",
            "text" => ~s("#{words}"\n\nOrder #{order} · 1 item · $#{amount}.00 · paid by card.)
          },
      "proof" => [
        {"Order found", "yes", "ok"},
        {"Within policy", if(above?, do: "above the limit", else: "yes"),
         if(above?, do: "warn", else: "ok")},
        {"Photos match the product", "yes", "ok"}
      ]
    })
  end

  defp nightly_cve do
    spec(
      "Nightly CVE check",
      "Lists the dependencies of each repository, waits for the advisories and reports each match.",
      "Engineering",
      :owen,
      %{
        level: 2,
        by_hand?: false,
        versions: ["First version", "Reads the advisories feed", "Reports each match once"],
        history: pattern("gggggggggggggg", %{?g => {:run, %{"feed" => "quiet"}}}),
        now: [{:run, %{"feed" => "new"}}],
        draft_parts:
          {[
             group("check", "Check", [
               equals("auto_list", "List the dependencies", "input.feed", "new"),
               delay("wait", "Wait for the advisories feed", 43_200),
               has("ai_match", "Match advisories", "input.feed"),
               has("tool_issues", "Open issues", "input.feed", "an outside action"),
               has("auto_report", "Report", "input.feed")
             ])
           ], [], schedule("0 2 * * *")}
      }
    )
  end

  defp share_post do
    tone = %{"value" => "steps.check_tone.output.holds", "is" => "eq", "compared_with" => "true"}
    post = {:run, %{"post" => %{"title" => "Release notes 0.0.5"}}}

    spec(
      "Share a published post",
      "Writes a teaser for a new post, checks its tone up to twice, and posts it.",
      "Content",
      :lena,
      %{
        by_hand?: false,
        versions: ["First version", "The tone check sends it back, at most twice"],
        history: pattern("gggggggggggg", %{?g => post}),
        now: [post],
        draft_parts:
          {[
             group("write", "Write", [has("ai_write", "Write the teaser", "input.post.title")]),
             group("check", "Check the tone", [
               has(
                 "check_tone",
                 "Check the tone",
                 "input.post.title",
                 "a judge with written rules"
               )
             ]),
             group("post", "Post", [
               has("tool_post", "Post to the channels", "input.post.title")
             ])
           ],
           [
             %{"from" => "write", "to" => "check"},
             %{
               "from" => "check",
               "to" => "write",
               "on" => "true",
               "max_visits" => 3,
               "at_cap" => "pipe",
               "label" => "Write it again",
               "condition" => tone
             },
             %{"from" => "check", "to" => "post", "on" => "true"}
           ], post_published()}
      }
    )
  end

  defp moderate_comments do
    comments = %{
      "comments" => [
        %{"text" => "Thanks, this helped."},
        %{"text" => "Does it run on Windows?"},
        %{"text" => "Great release."}
      ]
    }

    spec(
      "Moderate new comments",
      "Checks each new comment against the site's rules, one at a time.",
      "Content",
      :mina,
      %{
        level: 2,
        versions: ["First version", "Each comment on its own", "Holds a doubtful comment"],
        history: pattern("gggggggggg", %{?g => {:run, comments}}),
        now: [{:run, comments}],
        draft_parts:
          {[
             {%{
                "key" => "each",
                "name" => "Each comment",
                "mode" => "for_each",
                "rules" => %{"items" => "input.comments"}
              },
              [
                in_group(
                  has("ai_rules", "Check it against the rules", "input.comments"),
                  "each"
                ),
                in_group(has("tool_keep", "Publish or hold", "input.comments"), "each")
              ]},
             group("report", "Report", [has("auto_report", "Report", "input.comments")])
           ], [%{"from" => "each", "to" => "report"}], manual()}
      }
    )
  end

  defp stock_sync do
    spec(
      "Stock sync",
      "Keeps the stock of the shop in step with the warehouse.",
      "Commerce",
      :sara,
      %{
        level: 2,
        versions: ["First version", "Flags low stock", "Tries the warehouse three times"],
        history: pattern("gggggggggggg", %{?g => {:run, %{"warehouse" => "closed"}}}),
        now: [{:run, %{"warehouse" => "main"}}],
        draft_parts:
          {[
             group("sync", "Sync", [
               equals("auto_open", "Is the warehouse open?", "input.warehouse", "main"),
               call(
                 "fetch",
                 "Fetch the warehouse stock",
                 "https://warehouse.example.invalid/v2/stock",
                 3
               ),
               has("auto_compare", "Compare with the shop", "input.warehouse"),
               has("tool_update", "Update the products", "input.warehouse"),
               has("auto_flag", "Flag low stock", "input.warehouse"),
               has("auto_report", "Report", "input.warehouse")
             ])
           ], [], schedule("*/15 * * * *")}
      }
    )
  end

  defp changelog_writer(people) do
    spec(
      "Changelog writer",
      "Writes the changelog entry of a release from its commits.",
      "Engineering",
      :ben,
      %{
        versions: ["First version", "Groups the commits by kind"],
        history:
          pattern("ggggggggg", %{?g => {:run, %{"tag" => "v0.0.4", "kind" => "patch"}}}) ++
            [{:again, %{"tag" => "v0.0.5", "kind" => "release"}}],
        draft_parts:
          {[
             group("write", "Write", [
               has("tool_commits", "Read the commits", "input.tag"),
               equals("ai_group", "Group them", "input.kind", "release"),
               call("ai_entry", "Write the entry", "https://writer.example.invalid/entries", 1),
               has("check_entry", "Check the entry", "input.tag", "a judge with written rules"),
               approval("ask", "Ask before the commit", "Commit the changelog?", people[:ben]),
               has("tool_commit", "Commit the changelog", "input.tag", "an outside action")
             ])
           ], [], manual()}
      }
    )
    |> then(fn spec ->
      %{spec | now: [List.last(spec.history)], history: Enum.drop(spec.history, -1)}
    end)
  end

  defp weekly_audit do
    site = {:run, %{"site" => "mishka.tools"}}

    spec(
      "Weekly site audit",
      "Checks links, titles and images every Monday, and writes a report.",
      "Marketing",
      :jonas,
      %{
        by_hand?: false,
        versions: ["First version", "Checks the images too", "Writes one report"],
        history: pattern("gggggg", %{?g => site}),
        after: [{:pause, "The site is being redesigned. Turn it on again after the launch."}],
        draft_parts:
          {[
             group("audit", "Audit", [
               has("tool_crawl", "Crawl the site", "input.site"),
               has("auto_links", "Check the links", "input.site"),
               has("ai_titles", "Check the titles", "input.site"),
               has("auto_images", "Check the images", "input.site"),
               has("ai_report", "Write the report", "input.site"),
               has("tool_send", "Send the report", "input.site", "an outside action")
             ])
           ], [], schedule("0 7 * * 1")}
      }
    )
  end

  defp translate_docs(people) do
    spec(
      "Translate new docs pages",
      "Translates a new docs page into the other languages of the site and saves each as a draft.",
      "Content",
      :mina,
      %{
        versions: [],
        draft_parts:
          {[
             group("translate", "Translate", [
               has("auto_read", "Read the page", "input.slug"),
               has("ai_translate", "Translate it", "input.slug"),
               has("check_terms", "Check the terms", "input.slug", "the site's word list"),
               approval("tag", "Ask which tag fits", "Which tag fits this page?", people[:mina]),
               has("tool_save", "Save as a draft", "input.slug")
             ])
           ], [], docs_page_added()}
      }
    )
  end

  defp welcome_email do
    person = %{"email" => "new.person@example.com", "language" => "en"}

    spec(
      "Welcome email",
      "Greets a new person in their language and records it.",
      "Marketing",
      :jonas,
      %{
        versions: ["First version", "Picks the person's language"],
        history: pattern("ggggsggggggggggsgg", %{?g => {:run, person}, ?s => {:sandbox, person}}),
        now: [{:run, person}, {:run, person}],
        draft_parts:
          {[
             group("welcome", "Welcome", [
               has("auto_person", "Read the person", "input.email"),
               has("auto_language", "Pick the language", "input.language"),
               has("tool_send", "Send the email", "input.email"),
               has("auto_record", "Record it", "input.email")
             ])
           ], [], manual()}
      }
    )
  end

  defp newsletter_signup do
    spec(
      "Old newsletter signup",
      "Adds a person who signed up to the newsletter list.",
      "Marketing",
      :jonas,
      %{
        history: pattern("gggg", %{?g => {:run, %{"email" => "reader@example.com"}}}),
        after: [{:archive, "Replaced by the newsletter extension."}],
        draft_parts:
          {[group("add", "Add", [has("tool_add", "Add to the list", "input.email")])], [],
           schedule("0 7 * * 1")}
      }
    )
  end

  ## The workflows that use a connection

  # Each names a sample connection in an HTTP step, so the connection's Used by lists it. They are
  # not run: their calls are kept from `connection_calls/0`, since a sample run would send a sample
  # secret to a real service.

  defp issue_from_ticket do
    spec(
      "Open an issue from a ticket",
      "Opens a GitHub issue when a ticket names a bug.",
      "Support",
      :tara,
      %{
        draft_parts:
          {[
             group("open", "Open", [
               has("auto_bug", "Is it a bug?", "input.ticket"),
               connected(
                 "github_issue",
                 "Open the issue",
                 "GitHub · mishka-group",
                 "POST",
                 "/repos/mishka-group/mishka_cms/issues"
               )
             ])
           ], [], manual()}
      }
    )
  end

  defp tell_the_team do
    spec(
      "Tell the team on Telegram",
      "Sends the team a short note when a release is out.",
      "Operations",
      :alex,
      %{
        draft_parts:
          {[
             group("tell", "Tell", [
               connected("telegram_send", "Send the note", "Telegram bot", "POST", "/sendMessage")
             ])
           ], [], manual()}
      }
    )
  end

  defp billing_totals do
    spec(
      "Read the billing totals",
      "Reads the month's invoices and refunds for the report.",
      "Commerce",
      :sara,
      %{
        versions: [],
        draft_parts:
          {[
             group("read", "Read", [
               connected(
                 "billing_totals",
                 "Read the totals",
                 "Internal billing API",
                 "GET",
                 "/v1/totals"
               )
             ])
           ], [], manual()}
      }
    )
  end

  ## The workflow the blocklist refuses

  defp remove_libraries do
    library = %{"library" => "old_charts"}

    spec(
      "Remove unused libraries",
      "Removes a library nothing on the site has used for a month.",
      "Engineering",
      :owen,
      %{
        history: pattern("rrrr", %{?r => {:run, library}}),
        now: [{:run, library}, {:run, library}],
        draft_parts:
          {[
             group("tidy", "Tidy", [
               has("auto_library", "Is a library named?", "input.library"),
               tool("tool_uninstall", "Remove the library", "installer:library:uninstall", %{
                 "name" => "{{input.library}}"
               })
             ])
           ], [], manual()}
      }
    )
  end

  ## The workflow that runs in memory

  defp route_payment do
    spec(
      "Route a payment event",
      "Reads a payment provider's event and answers which queue takes it.",
      "Commerce",
      :sara,
      %{
        by_hand?: false,
        limits: %{"run_mode" => "memory"},
        draft_parts:
          {[
             group("route", "Route", [
               has("auto_event", "Is it a payment event?", "input.type"),
               log("log_event", "Note the event", "Payment event {{input.id}} ({{input.type}})"),
               answer("tell_provider", "Tell the provider", %{
                 "event" => "{{input.id}}",
                 "queue" => "payments"
               })
             ])
           ], [],
           [
             %{
               "type" => "webhook",
               "settings" => %{"verify" => "address", "respond" => "output"}
             }
           ]}
      }
    )
  end

  ## The workflow that reads and keeps Knowledge

  defp knowledge_check do
    spec(
      "Knowledge check",
      "Finds when the release post goes out in Knowledge and keeps a note of what it found.",
      "Content",
      :lena,
      %{
        draft_parts:
          {[
             group("check", "Check", [
               knowledge_search("find_release", "Search Knowledge", "release post day noon"),
               keep_note(
                 "keep_found",
                 "Keep a note",
                 "Knowledge check found {{steps.find_release.output.count}} notes",
                 "Search Knowledge found {{steps.find_release.output.count}} notes on when the release post goes out."
               )
             ])
           ], [], manual()}
      }
    )
  end

  @doc """
  The calls kept for the sample connections, as the HTTP steps of the workflows that name them
  would make them: each `{connection, workflow, step_id, method, path, calls}`, every call
  `{minutes_ago, status, ms}` (a status of nil got no answer). Every call is under 23 hours old:
  the 24 bars of `MishkaAutomation.Connection.Calls.numbers/2` start 23 hours before the current
  hour began, so an older call would leave them early in an hour.
  """
  @spec connection_calls() :: [tuple()]
  def connection_calls do
    [
      {"GitHub · mishka-group", "Open an issue from a ticket", "github_issue", "POST",
       "/repos/mishka-group/mishka_cms/issues",
       for(n <- 0..27, do: {div(n * 1300, 28) + 6, github_status(n), 180 + rem(n * 37, 260)})},
      {"Telegram bot", "Tell the team on Telegram", "telegram_send", "POST", "/sendMessage",
       for(n <- 0..11, do: {n * 115 + 20, telegram_status(n), 90 + rem(n * 23, 120)})}
    ]
  end

  defp github_status(n) when n in [9, 10], do: 401
  defp github_status(17), do: 422
  defp github_status(_n), do: 201

  defp telegram_status(7), do: nil
  defp telegram_status(_n), do: 200

  ## The workflows of the Decisions page

  defp decisions(people) do
    [
      docs_translator(people),
      digest_writer(people),
      fix_a_bug(people),
      close_tickets(people),
      newsletter_issue(people)
    ]
  end

  @tags [
    {"Install on Coolify", "guides"},
    {"The settings of a site", "reference"},
    {"Move from WordPress", "guides"},
    {"Every installer event", "reference"},
    {"Make your first workflow", "guides"},
    {"What a master may do", "reference"}
  ]

  # Of two people, the one whose turn the `index`-th run of a history is: the first on even ones.
  defp in_turn(index, first, _second) when rem(index, 2) == 0, do: first
  defp in_turn(_index, _first, second), do: second

  defp docs_translator(people) do
    tag = %{
      "name" => "tag",
      "label" => "Tag",
      "type" => "select",
      "required" => true,
      "options" => [
        %{"value" => "guides", "label" => "Guides", "note" => "Step by step, for a task"},
        %{"value" => "reference", "label" => "Reference", "note" => "Facts to look up"},
        %{
          "value" => "none",
          "label" => "Neither",
          "note" => "Leave it without a tag and tell the owner"
        }
      ]
    }

    history =
      for {{page, pick}, index} <- Enum.with_index(@tags ++ @tags) do
        input = docs_page(page, 0.4 + rem(index * 7, 30) / 100)

        case index do
          3 ->
            {:run, input,
             [
               {:answer, :lena, 5400,
                rejected("This page is a draft. Leave it until it is reviewed.", "not_now")}
             ]}

          8 ->
            {:run, input, [{:remind, 1}, :expire]}

          _picked ->
            answer = %{"answer" => %{"tag" => pick}}
            {:run, input, [{:answer, in_turn(index, :mina, :lena), 240 + index * 410, answer}]}
        end
      end

    spec(
      "Docs translator",
      "Translates a new docs page, and asks a person for its tag when it is unsure.",
      "Content",
      :mina,
      %{
        versions: ["First version", "Asks for the tag when unsure"],
        history: history,
        now: [{:run, docs_page("Install on Coolify", 0.52), [{:age, 3 * @hour}]}],
        draft_parts:
          {[
             group("translate", "Translate", [
               has("auto_read", "Read the page", "input.slug"),
               has("ai_translate", "Translate it", "input.slug"),
               has("ai_classify", "Pick a tag", "input.slug", "a classifier"),
               question(
                 "tag",
                 "Which tag fits this page?",
                 "Pick one tag for this page.",
                 people[:mina],
                 12,
                 tag
               ),
               has("auto_save", "Save the tag and go on", "input.slug", "a change")
             ])
           ], [], docs_page_added()}
      }
    )
  end

  defp docs_page(page, confidence) do
    sure = :erlang.float_to_binary(confidence, decimals: 2)

    carded(%{"slug" => slug(page)}, %{
      "title" => ~s(Which tag fits "#{page}"?),
      "subject" => ~s(Pick one tag for "#{page}"),
      "body" => "The classifier was not sure (#{sure}). It asks rather than guess.",
      "chips" => ["low confidence"],
      "proof" => [{"Confidence", sure, "warn"}]
    })
  end

  defp digest_writer(people) do
    history =
      for index <- 0..7 do
        week = digest(index)

        case index do
          5 -> {:run, week, [{:remind, 2}, :expire]}
          _approved -> {:run, week, [{:answer, :alex, 600 + index * 1300, approved()}]}
        end
      end

    spec(
      "Digest writer",
      "Writes the weekly summary of the runs and posts it to the team's channel after a person says yes.",
      "Operations",
      :alex,
      %{
        by_hand?: false,
        versions: ["First version", "Counts the spend too"],
        history: history,
        now: [{:run, digest(8), [{:age, 2 * @hour}]}],
        draft_parts:
          {[
             group("digest", "Digest", [
               has("auto_count", "Count the week's runs", "input.week"),
               has("ai_write", "Write the summary", "input.week"),
               has("check_numbers", "Check the numbers", "input.week", "against the ledger"),
               approval(
                 "ask",
                 "Post the weekly summary",
                 "Post the weekly summary to Slack #general?",
                 people[:alex],
                 24
               ),
               has("tool_post", "Post the message", "input.week", "an outside action")
             ])
           ], [], schedule("0 8 * * 1")}
      }
    )
  end

  defp digest(index) do
    runs = 26_000 + index * 310

    carded(%{"week" => "#{index + 1}"}, %{
      "title" => "Post the weekly summary to Slack #general",
      "subject" => "Weekly summary, week #{index + 1}",
      "body" =>
        "#{runs} runs, #{80 + index * 2} failed, $#{90 + index}.20 spent. Three workflows ask for a higher level.",
      "chips" => ["Slack #general"],
      "look" => %{
        "label" => "Read the message",
        "title" => "Message for Slack #general",
        "text" =>
          "Weekly summary, week #{index + 1}\n#{runs} runs finished, #{80 + index * 2} failed.\n$#{90 + index}.20 spent of $150."
      },
      "proof" => [{"Numbers match the ledger", "yes", "ok"}]
    })
  end

  defp fix_a_bug(people) do
    back = %{
      "answer" => "changes",
      "back_to" => "agent_write",
      "note" => "The test only covers the signed-out reader. Add one for an editor."
    }

    history =
      for index <- 0..9 do
        input = bug(200 + index * 3, 2, 10 + index)

        case index do
          2 ->
            {:run, input, [{:answer, :owen, 2460, back}, {:answer, :ben, 600, approved()}]}

          4 ->
            {:run, input,
             [{:answer, :owen, 3000, rejected("It touches the release workflow.", "should_not")}]}

          6 ->
            {:run, input, [{:remind, 3}, :expire]}

          7 ->
            {:run, input,
             [
               {:give, :owen, :ben, "You know the feed better than I do."},
               {:answer, :ben, 1800, approved()}
             ]}

          _approved ->
            {:run, input, [{:answer, in_turn(index, :owen, :ben), 360 + index * 290, approved()}]}
        end
      end

    spec(
      "Fix a reported bug",
      "A coding agent reproduces a bug with a failing test, fixes it, and opens a draft pull request after a person says yes.",
      "Engineering",
      :ben,
      %{
        versions: ["First version", "The agent writes the failing test first"],
        history: history,
        now: [
          {:run, bug(212, 2, 17, "Let the coding agent open a draft pull request"),
           [
             {:give, :owen, :ben, "You know the feed better than I do."},
             {:age, 3 * @hour}
           ]},
          {:run, bug(338, 2, 22),
           [{:give, :owen, :ben, nil}, {:take_back, :owen}, {:age, 2 * @hour}]}
        ],
        draft_parts:
          {[
             group("fix", "Fix it", [
               has("auto_read", "Read the report", "input.issue"),
               has("agent_write", "Write the fix and a test", "input.issue", "a coding agent"),
               has("check_code", "Run the checks", "input.issue", "tests, format, a reviewer"),
               approval(
                 "ask",
                 "Let the coding agent open a pull request",
                 "Push the branch and open a draft pull request?",
                 people[:ben],
                 6
               ),
               has("tool_push", "Push the branch", "input.issue", "an outside action"),
               has("tool_open", "Open a draft pull request", "input.issue", "an outside action")
             ])
           ], [], manual()}
      }
    )
  end

  defp bug(issue, files, lines, title \\ "Let the coding agent open a pull request") do
    carded(%{"issue" => "#{issue}"}, %{
      "title" => title,
      "subject" => "mishka_blog #{issue}: the feed shows drafts to signed-out readers",
      "body" =>
        "The agent reproduced the bug with a failing test, changed #{files} files and #{lines} lines, and all 5 server checks pass.",
      "chips" => ["#{files} files", "+#{lines - 3} −3", "5 of 5 checks"],
      "look" => %{
        "label" => "See the changes",
        "title" => "Branch auto/fix-#{issue}",
        "code" =>
          "lib/mishka_blog/feed.ex   +9 −2\n- |> Ash.Query.filter(status != :archived)\n+ |> Ash.Query.filter(status == :published)\n+ |> Ash.Query.filter(published_at <= now())\n\ntest/mishka_blog/feed_test.exs   +5 −1\n+ test \"a signed-out reader never sees a draft\""
      },
      "proof" => [
        {"Failing test first", "yes", "ok"},
        {"Server checks", "5 of 5 passed", "ok"},
        {"Reviewer on another model", "no findings", "ok"}
      ]
    })
  end

  defp close_tickets(people) do
    history =
      for index <- 0..6 do
        {:run, ticket(88_250 + index * 9), [{:answer, :tara, 900 + index * 2100, approved()}]}
      end

    spec(
      "Close solved tickets",
      "Finds tickets the customer has not answered for a week and closes them after a person says yes.",
      "Support",
      :tara,
      %{
        versions: ["First version"],
        history: history,
        now: [{:run, ticket(88_301), [{:age, 20 * @hour}]}],
        draft_parts:
          {[
             group("close", "Close", [
               has("auto_read", "Read the ticket", "input.ticket"),
               has("ai_check", "Check the customer's last reply", "input.ticket"),
               approval(
                 "ask",
                 "Close the ticket",
                 "Close this ticket and tell the customer?",
                 people[:tara],
                 72
               ),
               has("tool_send", "Tell the customer", "input.ticket", "an outside action"),
               has("auto_close", "Close it", "input.ticket")
             ])
           ], [], manual()}
      }
    )
  end

  defp ticket(number) do
    carded(%{"ticket" => "#{number}"}, %{
      "title" => "Close ticket #{number} and tell the customer",
      "subject" => "Close ticket #{number}",
      "body" =>
        "The customer said thanks eight days ago and wrote nothing since. The answer was marked as the solution.",
      "chips" => ["8 days quiet", "marked solved"],
      "proof" => [{"Last reply", "a thank-you", "ok"}, {"Days quiet", "8", "ok"}]
    })
  end

  defp newsletter_issue(people) do
    history =
      for index <- 0..5 do
        case index do
          3 ->
            {:run, issue(40 + index),
             [
               {:answer, :jonas, 9000,
                rejected("Not this week. The campaign starts on Monday.", "not_now")}
             ]}

          _approved ->
            {:run, issue(40 + index), [{:answer, :jonas, 1200 + index * 3000, approved()}]}
        end
      end

    spec(
      "Newsletter issue",
      "Picks the week's posts, writes the newsletter and sends it after a person approves.",
      "Marketing",
      :jonas,
      %{
        by_hand?: false,
        versions: ["First version", "Checks every link"],
        history: history,
        now: [{:run, issue(48), [{:age, 23 * @hour}]}],
        draft_parts:
          {[
             group("issue", "Issue", [
               has("ai_pick", "Pick this week's posts", "input.issue"),
               has("ai_write", "Write the issue", "input.issue"),
               has("check_links", "Check the links", "input.issue"),
               approval(
                 "ask",
                 "Send the newsletter",
                 "Send this issue to 4,210 readers?",
                 people[:jonas],
                 48
               ),
               has("tool_send", "Send it to the readers", "input.issue", "an outside action")
             ])
           ], [], schedule("0 9 * * 4")}
      }
    )
  end

  defp issue(number) do
    carded(%{"issue" => "#{number}"}, %{
      "title" => "Send newsletter issue #{number} to 4,210 readers",
      "subject" => "Newsletter issue #{number}",
      "body" => "Four posts of this week, one release note and the events of next month.",
      "chips" => ["4,210 readers", "4 posts"],
      "proof" => [{"Links resolve", "passed", "ok"}, {"Unsubscribe link", "present", "ok"}]
    })
  end

  ## The generated workflows

  @verbs ~w(Tag Summarize Translate Check Sync Archive Report Clean Answer Draft Review Index)
  @things [
    "new products",
    "support tickets",
    "old drafts",
    "broken links",
    "abandoned carts",
    "release notes",
    "media files",
    "newsletter signups",
    "price changes",
    "failed payments",
    "redirects",
    "search terms",
    "invoices",
    "reviews"
  ]
  @kinds [
    :healthy,
    :healthy,
    :failing,
    :healthy,
    :waiting,
    :healthy,
    :running,
    :healthy,
    :paused,
    :healthy,
    :draft,
    :healthy
  ]
  @schedules ["0 6 * * *", "*/15 * * * *", "0 2 * * *", "30 7 * * 1", "0 * * * *"]
  @signals ["issue.labeled", "build.passed", "order.paid"]

  defp generated(index, people) do
    {project, members} = Enum.at(@projects, rem(index, length(@projects)))
    publishers = for {key, :publisher} <- members, do: key
    owner = Enum.at(publishers, rem(div(index, length(@projects)), length(publishers)))
    kind = Enum.at(@kinds, rem(index, length(@kinds)))
    verb = Enum.at(@verbs, rem(index, length(@verbs)))
    thing = Enum.at(@things, rem(index * 5 + 3, length(@things)))
    runs = 6 + rem(index * 7, 9)

    spec("#{verb} #{thing}", describe(verb, thing), project, owner, %{
      level: 1 + rem(index, 2),
      versions:
        Enum.take(
          ["First version", "Clearer step names", "One step fewer", "A check on the result"],
          1 + rem(index, 4)
        )
    })
    |> Map.merge(kind(kind, runs, people[owner], index, thing))
    |> then(&Map.put(&1, :draft, draft(&1)))
  end

  @doc """
  A workflow of the design's scale (`MishkaAutomation.Dev.DesignSamples`), from `given`:
  `%{name:, thing:, project:, owner:, kind:, level:, index:}`, owned by `owner` (a person's key),
  at `level` (1 or 2, the levels a workflow is made at), shaped as a generated workflow of `kind`
  (`:healthy`, `:asks`, `:failing`, `:running`, `:paused` or `:draft`; `:asks` is the shape of a
  waiting one, a step that asks a person). Its `history` and `now` say which inputs its runs take;
  the design scale writes most of its runs itself. A schedule among its starts runs once a day at
  most (a running one once a week), so a site of a thousand workflows stays quiet between them
  and a running workflow keeps waiting for its batch.
  """
  @spec design(map(), map()) :: map()
  def design(given, people) do
    shape = if given.kind == :asks, do: :waiting, else: given.kind

    given.name
    |> spec(describe_design(given), given.project, given.owner, %{level: given.level})
    |> Map.merge(kind(shape, 2, people[given.owner], given.index, given.thing))
    |> Map.update!(:draft_parts, fn {groups, pipes, triggers} ->
      {groups, pipes, design_triggers(shape, given.index, triggers)}
    end)
    |> then(&Map.put(&1, :draft, draft(&1)))
  end

  defp design_triggers(:running, _index, _triggers), do: schedule("30 7 * * 1")

  defp design_triggers(_shape, index, [%{"type" => "schedule"}]),
    do: schedule(Enum.at(["0 6 * * *", "0 2 * * *", "30 7 * * 1"], rem(div(index, 6), 3)))

  defp design_triggers(_shape, _index, triggers), do: triggers

  @doc "The sentence of a workflow `design/2` makes for `thing`, read from its name."
  @spec describe_design(map()) :: String.t()
  def describe_design(%{name: name, thing: thing}) do
    case String.split(name, " #{thing}", parts: 2) do
      [verb, _scope] -> describe(verb, thing)
      [_name] -> "Works through the #{thing} of the site and reports what it did."
    end
  end

  ## The workflows of Trust and budgets

  @all_lines ~w(scope failures silent undo expiry)

  defp trusted(people) do
    [
      trusted(people, "Translate search terms", "Content", :lena, 2, "search terms", [
        {:raise, :lena, @all_lines}
      ]),
      trusted(people, "Index failed payments", "Commerce", :sara, 2, "failed payments", [
        {:raise, :sara, @all_lines},
        {:runs, MishkaAutomation.Workflow.Trust.rule(nil).runs + 1},
        {:raise, :sara, @all_lines}
      ]),
      trusted(people, "Summarize newsletter signups", "Marketing", :jonas, 2, "signups", [
        {:raise, :jonas, @all_lines},
        :expire
      ]),
      trusted(people, "Draft new products", "Commerce", :sara, 2, "products", [
        {:lower, 1, "A check started to fail."}
      ]),
      trusted(people, "Refund small orders", "Commerce", :sara, 2, "small orders", [
        {:refuse, :sara, "No tested undo for a refund. It stays at level 2."}
      ]),
      trusted(people, "Publish product pages", "Content", :lena, 2, "product pages", [
        {:ask, :lena, ~w(scope failures silent)}
      ]),
      trusted(people, "Weekly link check", "Marketing", :jonas, 2, "links", [
        {:ask, :jonas, @all_lines}
      ]),
      trusted(people, "Tag new comments", "Content", :mina, 1, "comments", [
        {:ask, :mina, ~w(scope failures)}
      ]),
      trusted(people, "Sort support tickets", "Support", :tara, 2, "tickets", [])
    ]
  end

  # The path a step reads and the input of a run: what the start hands, or the `item` a person is
  # asked for. A published post stands under `post`.
  defp handed([%{"type" => "event"} = start], index) do
    case heard("event", start["settings"], index) do
      %{"post" => _fields} = heard -> {"input.post.id", heard}
      heard -> {"input.id", heard}
    end
  end

  defp handed([%{"type" => "webhook"} = start], index),
    do: {"input.ticket", heard("webhook", start["settings"], index)}

  defp handed([%{"type" => "signal"} = start], index),
    do: {"input.id", heard("signal", start["settings"], index)}

  defp handed([%{"type" => "schedule"}], _index), do: {"input.scheduled_for", due()}
  defp handed(_triggers, index), do: {"input.item", %{"item" => "#{index}"}}

  # A healthy workflow started by hand, then what `trust` says. One that asks to go up first ran
  # just enough at its level for the rule of `MishkaAutomation.Workflow.Trust` (its last run is the
  # one `now` starts); the others ran a few times.
  defp trusted(people, name, project, owner, level, thing, trust) do
    spec(
      name,
      "Works through the #{thing} of the site and reports what it did.",
      project,
      owner,
      %{
        level: level,
        trust: trust
      }
    )
    |> Map.merge(kind(:healthy, trusted_runs(trust), people[owner], 0, thing))
    |> then(&Map.put(&1, :draft, draft(&1)))
  end

  defp trusted_runs([{step, _who, _lines} | _steps]) when step in [:ask, :raise, :refuse],
    do: MishkaAutomation.Workflow.Trust.rule(nil).runs - 1

  defp trusted_runs(_trust), do: 2

  @doc "What a person puts on record for each line of the gate a person records, as the seed does."
  @spec evidence_line(String.t()) :: map()
  def evidence_line("scope"),
    do: %{text: "It reads and changes its own records only. Pages, payments and people stay out."}

  def evidence_line("failures"),
    do: %{
      text:
        "3 listed: a wrong match, a missing record, a timeout. Each stops the run and tells the owner."
    }

  def evidence_line("silent"),
    do: %{text: "No. A missing proof counts as unknown and stops the run."}

  def evidence_line("undo"),
    do: %{
      text: "Restored the last version of a changed record. It was back in 4 seconds.",
      link: "its newest run"
    }

  def evidence_line("expiry"), do: %{until_days: 60}

  defp describe(verb, thing),
    do: "#{verb_s(verb)} the #{thing} of the site and reports what it did."

  defp verb_s("Index"), do: "Indexes"
  defp verb_s("Archive"), do: "Archives"
  defp verb_s("Clean up"), do: "Cleans up"
  defp verb_s("Notify about"), do: "Notifies about"
  defp verb_s(verb), do: verb <> "s"

  defp trigger_of(index) do
    case rem(index, 6) do
      0 -> manual()
      1 -> schedule(Enum.at(@schedules, rem(div(index, 6), length(@schedules))))
      2 -> post_published()
      3 -> webhook()
      4 -> schedule(Enum.at(@schedules, rem(div(index, 6) + 2, length(@schedules))))
      5 -> signal(Enum.at(@signals, rem(div(index, 6), length(@signals))))
    end
  end

  defp kind(:healthy, runs, _owner, index, thing) do
    triggers = trigger_of(index)
    {read, input} = handed(triggers, index)
    item = {:run, input}

    %{
      by_hand?: triggers == manual(),
      history: List.duplicate(item, runs),
      now: [item],
      draft_parts:
        {[
           group("main", "Main", [
             has("auto_read", "Read the #{thing}", read),
             has("ai_decide", "Decide what to change", read),
             has("check_result", "Check the result", read, "a judge with written rules"),
             has("tool_save", "Save it", read)
           ])
         ], [], triggers}
    }
  end

  defp kind(:failing, runs, _owner, index, thing) do
    hold = {:run, %{"item" => "#{index}", "mode" => "hold"}}
    send = {:run, %{"item" => "#{index}", "mode" => "send"}}

    %{
      history: pattern(String.duplicate("g", runs - 1) <> "r", %{?g => hold, ?r => send}),
      now: [send],
      draft_parts:
        {[
           group("main", "Main", [
             has("auto_read", "Read the #{thing}", "input.item"),
             equals("ai_gate", "Is there something to send?", "input.mode", "send"),
             call(
               "tool_send",
               "Send it",
               "https://service.example.invalid/items",
               1,
               "an outside action"
             ),
             has("auto_record", "Record it", "input.item")
           ])
         ], [], manual()}
    }
  end

  defp kind(:waiting, runs, owner, index, thing) do
    %{
      history:
        Enum.map(1..runs//1, fn run ->
          {:run, changes(index, thing, run),
           [{:answer, :owner, 120 + rem(run * index * 613, 5400), approved()}]}
        end),
      now: [{:run, changes(index, thing, 0), [{:age, rem(index * 7, 20) * @hour + 1800}]}],
      draft_parts:
        {[
           group("main", "Main", [
             has("auto_read", "Read the #{thing}", "input.item"),
             has("ai_decide", "Decide what to change", "input.item"),
             approval(
               "ask",
               "Ask before the change",
               "Change the #{thing} now?",
               owner,
               Enum.at([30, 48, 72], rem(index, 3))
             ),
             has("tool_save", "Save it", "input.item", "an outside action")
           ])
         ], [], manual()}
    }
  end

  defp kind(:running, runs, _owner, index, thing) do
    idle = {:run, %{"item" => "#{index}", "mode" => "idle"}}

    %{
      by_hand?: false,
      history: List.duplicate(idle, runs),
      now: [{:run, %{"item" => "#{index}", "mode" => "go"}}],
      draft_parts:
        {[
           group("main", "Main", [
             has("auto_read", "Read the #{thing}", "input.item"),
             equals("auto_gate", "Is there a batch?", "input.mode", "go"),
             delay("wait", "Wait for the batch", 43_200),
             has("ai_report", "Write the report", "input.item")
           ])
         ], [], schedule("0 * * * *")}
    }
  end

  defp kind(:paused, runs, owner, index, thing) do
    kind(:healthy, runs, owner, index, thing)
    |> Map.merge(%{now: [], after: [{:pause, "Paused until the next season."}]})
  end

  defp kind(:draft, _runs, owner, index, thing) do
    kind(:healthy, 0, owner, index, thing) |> Map.merge(%{versions: [], history: [], now: []})
  end

  defp changes(index, thing, run) do
    count = 3 + rem(index * 5 + run * 3, 19)

    carded(%{"item" => "#{index}"}, %{
      "title" => "Save #{count} changes to the #{thing}",
      "subject" => "#{count} changes to the #{thing}",
      "body" =>
        "The step read the #{thing} and wants to change #{count} of them. Nothing is saved until a person says yes.",
      "chips" => ["#{count} changes"],
      "proof" => [{"Read the #{thing}", "done", "ok"}, {"Changes", "#{count}", "ok"}]
    })
  end

  ## Steps and triggers

  defp manual, do: [%{"type" => "manual"}]
  defp schedule(cron), do: [%{"type" => "schedule", "settings" => %{"cron" => cron}}]

  # A post that goes live in every way: a button, a post saved as published, its schedule.
  defp post_published, do: event("blog:post:published")
  defp docs_page_added, do: event("document:section:any_create")
  defp event(key), do: [%{"type" => "event", "settings" => %{"event" => key}}]

  defp webhook, do: [%{"type" => "webhook", "settings" => %{"verify" => "hmac_sha256"}}]
  defp signal(name), do: [%{"type" => "signal", "settings" => %{"name" => name}}]

  defp group(key, name, steps),
    do: {%{"key" => key, "name" => name}, Enum.map(steps, &in_group(&1, key))}

  defp in_group(step, key), do: Map.put(step, "group", key)

  defp has(id, name, path, note \\ nil),
    do: id |> rule(name, path, "not_empty", nil) |> noted(note)

  defp equals(id, name, path, value), do: rule(id, name, path, "eq", value)

  defp rule(id, name, path, op, nil),
    do: condition(id, name, %{"path" => path, "op" => op})

  defp rule(id, name, path, op, value),
    do: condition(id, name, %{"path" => path, "op" => op, "value" => value})

  defp condition(id, name, rule),
    do: %{"id" => id, "type" => "condition", "name" => name, "settings" => %{"rules" => [rule]}}

  defp connected(id, name, connection, method, path),
    do: %{
      "id" => id,
      "type" => "http",
      "name" => name,
      "settings" => %{"connection" => connection, "method" => method, "url" => path},
      "retry" => %{"max_attempts" => 1}
    }

  # A condition standing in for a step type Automation has no type of yet says what it does
  # through the step's own, stricter effect (`MishkaAutomation.Trust.Gate.facts/2`).
  @stand_in_effects %{
    "a public change" => %{"effect" => "undoable", "publishes" => true},
    "a risky action" => %{"effect" => "permanent"},
    "an outside action" => %{"effect" => "outside"},
    "a change" => %{"effect" => "undoable"}
  }

  defp noted(step, nil), do: step

  defp noted(step, note),
    do: step |> Map.put("note", note) |> Map.merge(Map.get(@stand_in_effects, note, %{}))

  defp tool(id, name, tool, args),
    do: %{
      "id" => id,
      "type" => "cms.tool_call",
      "name" => name,
      "settings" => %{"tool" => tool, "args" => args}
    }

  defp answer(id, name, values),
    do: %{
      "id" => id,
      "name" => name,
      "type" => "flow.answer",
      "settings" => %{"values" => values}
    }

  defp log(id, name, message),
    do: %{
      "id" => id,
      "type" => "flow.log",
      "name" => name,
      "settings" => %{"level" => "info", "message" => message}
    }

  defp knowledge_search(id, name, query),
    do: %{
      "id" => id,
      "type" => "knowledge.search",
      "name" => name,
      "settings" => %{"query" => query}
    }

  defp keep_note(id, name, title, text),
    do: %{
      "id" => id,
      "type" => "knowledge.save",
      "name" => name,
      "settings" => %{"title" => title, "text" => text}
    }

  defp delay(id, name, seconds),
    do: %{"id" => id, "type" => "delay", "name" => name, "settings" => %{"seconds" => seconds}}

  defp approval(id, name, prompt, owner, hours \\ 72) do
    %{
      "id" => id,
      "type" => "approval",
      "name" => name,
      "settings" => %{"prompt" => prompt, "answered_by" => asked(owner), "timeout_hours" => hours}
    }
  end

  defp question(id, name, prompt, owner, hours, field) do
    %{
      "id" => id,
      "type" => "question",
      "name" => name,
      "settings" => %{
        "prompt" => prompt,
        "answered_by" => asked(owner),
        "timeout_hours" => hours,
        "on_timeout" => "reject",
        "form" => %{"fields" => [field]}
      }
    }
  end

  defp asked(nil), do: ["role:publisher"]
  defp asked(owner), do: ["user:#{owner.id}", "role:publisher"]

  defp call(id, name, url, tries, note \\ nil) do
    %{
      "id" => id,
      "type" => "http",
      "name" => name,
      "settings" => %{"method" => "GET", "url" => url},
      "retry" => %{"max_attempts" => tries, "backoff_seconds" => 1}
    }
    |> noted(note)
  end
end
