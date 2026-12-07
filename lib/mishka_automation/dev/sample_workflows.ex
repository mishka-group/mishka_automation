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

  Besides them, `all/2` makes `many` more from a list of verbs and things, as the design's list
  does: most healthy, some failing, waiting, running, paused or drafts, in every project and of
  every owner.

  ## A workflow

  `%{name:, description:, project:, owner:, level:, draft:, versions:, history:, now:, after:,
  by_hand?:}`: `versions` are the change notes of its published versions, oldest first (none for a
  draft); `history` and `now` are its runs, oldest first, `history` dated back over two weeks and
  `now` left at today; `after` is what happens once they ran (`{:lower, level, why}`,
  `{:pause, why}`, `{:archive, why}`); `by_hand?` says whether its owner starts its runs (a
  workflow that starts by itself is started by the seed's master).

  A run is `{:run, input}`, `{:run, input, answers}` (each answer given to its open card in turn,
  or `:stop` to stop it), `{:sandbox, input}` or `{:again, input}` (it fails, then it is started
  again from the step it failed at). `pattern/2` turns a line of letters into runs, as the design
  draws the last 20: `g` ended well, `a` asked a person, `r` failed, `x` stopped, `s` sandbox.

  Only the steps meant to fail reach the network: they call an `.invalid` address (RFC 6761), so
  they fail the same way offline and online.
  """

  @people [:lena, :omid, :sara, :jonas, :mina, :alex, :tara, :ben]

  @accounts %{
    lena: "lena.fischer",
    omid: "omid.rahimi",
    sara: "sara.nilsson",
    jonas: "jonas.weber",
    mina: "mina.park",
    alex: "alex.brandt",
    tara: "tara.singh",
    ben: "ben.okafor"
  }

  @projects [
    {"Engineering", [omid: :publisher, ben: :publisher, alex: :runner]},
    {"Content", [lena: :publisher, mina: :publisher, jonas: :runner]},
    {"Commerce", [sara: :publisher, alex: :runner]},
    {"Marketing", [jonas: :publisher, lena: :runner]},
    {"Operations", [alex: :publisher, omid: :runner]},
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

  @doc "Why the stopped sample run was stopped."
  @spec stop_reason() :: String.t()
  def stop_reason, do: "The customer took the request back."

  @doc "The names of the named workflows, in the order they are made."
  @spec names() :: [String.t()]
  def names, do: Enum.map(named(%{}), & &1.name)

  @doc "Every workflow: the named ones, then `many` generated ones; `people` names the answerers."
  @spec all(map(), non_neg_integer()) :: [map()]
  def all(people, many), do: named(people) ++ Enum.map(0..(many - 1)//1, &generated(&1, people))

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
      newsletter_signup()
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
        by_hand?: true
      },
      fields
    )
    |> then(&Map.put(&1, :draft, draft(&1)))
  end

  defp draft(%{draft_parts: {groups, pipes, triggers}} = spec) do
    %{
      "meta" => %{"name" => spec.name, "description" => spec.description},
      "triggers" => triggers,
      "groups" => Enum.map(groups, &elem(&1, 0)),
      "steps" => Enum.flat_map(groups, &elem(&1, 1)),
      "pipes" => pipes
    }
  end

  defp draft(_spec), do: nil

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
      :omid,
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
                 people[:omid]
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

  defp publish_post(people) do
    url = %{"url" => "https://example.com/multi-site"}
    approve = {:run, url, [%{"answer" => "approved", "note" => "Good to go."}]}
    reject = {:run, url, [%{"answer" => "rejected", "note" => "The title promises too much."}]}

    back = %{
      "answer" => "changes",
      "back_to" => "ai_write",
      "note" => "One link returns 404. Fix it and send it again."
    }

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
        history: pattern("aaaaxaaaaaaxaaaa", %{?a => approve, ?x => reject}),
        now: [{:run, url, [back]}],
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
                 people[:lena]
               ),
               has("tool_publish", "Publish on the blog", "input.url", "an outside action"),
               has("tool_share", "Share to the channel", "input.url", "an outside action"),
               has("auto_learn", "Save what was learned", "input.url")
             ])
           ], [], manual()}
      }
    )
  end

  defp refund_helper(people) do
    small = {:run, %{"ticket" => "88190", "amount" => 40}}
    above = %{"ticket" => "88213", "amount" => 240}
    approved = {:run, above, [%{"answer" => "approved"}]}

    spec(
      "Refund helper",
      "Reads a ticket that asks for money back and finds the order. Above $100 a person decides.",
      "Commerce",
      :sara,
      %{
        versions: ["First version", "The limit is $100", "The card shows the order"],
        history:
          pattern("ggaggxggagggag", %{?g => small, ?a => approved, ?x => {:run, above, [:stop]}}),
        now: [{:run, above}],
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
                 people[:sara]
               ),
               has("tool_refund", "Refund", "input.ticket", "a risky action"),
               has("ai_answer", "Answer the customer", "input.ticket")
             ])
           ], [], manual()}
      }
    )
  end

  defp nightly_cve do
    spec(
      "Nightly CVE check",
      "Lists the dependencies of each repository, waits for the advisories and reports each match.",
      "Engineering",
      :omid,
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
    post = {:run, %{"post" => "release-notes-0-0-5"}}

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
             group("write", "Write", [has("ai_write", "Write the teaser", "input.post")]),
             group("check", "Check the tone", [
               has("check_tone", "Check the tone", "input.post", "a judge with written rules")
             ]),
             group("post", "Post", [
               has("tool_post", "Post to the channels", "input.post", "an outside action")
             ])
           ],
           [
             %{"from" => "write", "to" => "check"},
             %{
               "from" => "check",
               "to" => "write",
               "on" => "true",
               "max_visits" => 2,
               "at_cap" => "pipe",
               "label" => "Write it again",
               "condition" => tone
             },
             %{"from" => "check", "to" => "post", "on" => "true"}
           ], event()}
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
               has("auto_read", "Read the page", "input.page"),
               has("ai_translate", "Translate it", "input.page"),
               has("check_terms", "Check the terms", "input.page", "the site's word list"),
               approval("tag", "Ask which tag fits", "Which tag fits this page?", people[:mina]),
               has("tool_save", "Save as a draft", "input.page")
             ])
           ], [], event()}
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
               has("tool_send", "Send the email", "input.email", "an outside action"),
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

  defp describe(verb, thing),
    do: "#{verb_s(verb)} the #{thing} of the site and reports what it did."

  defp verb_s("Index"), do: "Indexes"
  defp verb_s("Archive"), do: "Archives"
  defp verb_s(verb), do: verb <> "s"

  defp trigger_of(index) do
    case rem(index, 4) do
      0 -> manual()
      1 -> schedule(Enum.at(@schedules, rem(div(index, 4), length(@schedules))))
      2 -> event()
      3 -> schedule(Enum.at(@schedules, rem(div(index, 4) + 2, length(@schedules))))
    end
  end

  defp kind(:healthy, runs, _owner, index, thing) do
    item = {:run, %{"item" => "#{index}"}}
    triggers = trigger_of(index)

    %{
      by_hand?: triggers == manual(),
      history: List.duplicate(item, runs),
      now: [item],
      draft_parts:
        {[
           group("main", "Main", [
             has("auto_read", "Read the #{thing}", "input.item"),
             has("ai_decide", "Decide what to change", "input.item"),
             has("check_result", "Check the result", "input.item", "a judge with written rules"),
             has("tool_save", "Save it", "input.item")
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
    item = %{"item" => "#{index}"}
    approved = {:run, item, [%{"answer" => "approved"}]}

    %{
      history: List.duplicate(approved, runs),
      now: [{:run, item}],
      draft_parts:
        {[
           group("main", "Main", [
             has("auto_read", "Read the #{thing}", "input.item"),
             has("ai_decide", "Decide what to change", "input.item"),
             approval("ask", "Ask before the change", "Change the #{thing} now?", owner),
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

  ## Steps and triggers

  defp manual, do: [%{"type" => "manual"}]
  defp schedule(cron), do: [%{"type" => "schedule", "settings" => %{"cron" => cron}}]

  defp event,
    do: [%{"type" => "event", "settings" => %{"event" => "blog:blog_post:after_publish"}}]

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

  defp noted(step, nil), do: step
  defp noted(step, note), do: Map.put(step, "note", note)

  defp delay(id, name, seconds),
    do: %{"id" => id, "type" => "delay", "name" => name, "settings" => %{"seconds" => seconds}}

  defp approval(id, name, prompt, owner) do
    who = if owner, do: ["user:#{owner.id}", "role:publisher"], else: ["role:publisher"]

    %{
      "id" => id,
      "type" => "approval",
      "name" => name,
      "settings" => %{"prompt" => prompt, "answered_by" => who, "timeout_hours" => 72}
    }
  end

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
