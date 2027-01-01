# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.PaymentCards do
  @moduledoc false
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [MishkaAutomation.Decisions.CardTest.Payment]}}
end

defmodule MishkaAutomation.Decisions.CardTest do
  # One test registers a card class plugin, which rebuilds a global event.
  use MishkaAutomation.Test.Case, async: false

  import Phoenix.Component, only: [sigil_H: 2]
  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias MishkaAutomation.CardClass
  alias MishkaAutomation.Decisions.{Card, Settings}
  alias MishkaAutomationWeb.Decisions.Parts

  defmodule Payment do
    use MishkaAutomation.CardClass,
      key: "test.payment",
      label: "Payment",
      summary: "Money leaves the site.",
      tone: :rose,
      confirm: %{title: "Send this payment?", ok: "Yes, pay"}

    @impl true
    def claims?(%{after: after_steps}), do: Enum.any?(after_steps, &(&1.key == "http"))
  end

  @workflow "admin:dashboard:automation:workflow"

  setup :automation_site

  setup %{site: site, admin: admin, project: project} do
    runner = create_user_with_permissions!([@workflow], site_id: site.id)

    MishkaAutomation.add_member!(%{project_id: project.id, user_id: runner.id, role: :runner},
      actor: admin,
      tenant: site.id
    )

    %{runner: runner}
  end

  defp card!(ctx, steps, paths, limits \\ %{}, input \\ %{}, settings \\ %{}) do
    draft = %{
      "meta" => %{"name" => "Cards"},
      "triggers" => [%{"type" => "manual"}],
      "limits" => limits,
      "groups" => Enum.map(steps, &%{"key" => &1["id"], "name" => &1["id"]}),
      "steps" => Enum.map(steps, &Map.put(&1, "group", &1["id"])),
      "pipes" => paths
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx, ctx.admin))
      |> settings!(ctx, settings)

    run = start_run!(%{workflow_id: workflow.id, input: input}, opts(ctx, ctx.runner))
    drain()

    MishkaAutomation.list_waits!(opts(ctx, ctx.admin))
    |> Enum.find(&(&1.run_id == run.id and &1.state == :open))
  end

  defp settings!(workflow, _ctx, settings) when map_size(settings) == 0, do: workflow

  defp settings!(workflow, ctx, settings),
    do: MishkaAutomation.update_workflow_settings!(workflow, settings, opts(ctx, ctx.admin))

  defp ask(id, type \\ "approval", settings \\ %{}),
    do: %{
      "id" => id,
      "type" => type,
      "name" => "Approve " <> id,
      "settings" =>
        Map.merge(%{"prompt" => "Send it?", "answered_by" => ["role:publisher"]}, settings)
    }

  defp check(id),
    do: %{
      "id" => id,
      "type" => "condition",
      "name" => "Check " <> id,
      "settings" => %{"rules" => [%{"path" => "input.topic", "op" => "eq", "value" => "x"}]}
    }

  defp http(id),
    do: %{
      "id" => id,
      "type" => "http",
      "name" => "Send " <> id,
      "settings" => %{"url" => "http://93.184.215.14/hook", "method" => "POST"}
    }

  test "the core classes follow the effect of the steps after the card" do
    out = %{key: "http", effect: :outside}
    permanent = %{key: "pay", effect: :permanent}
    publish = %{key: "post", effect: :undoable, publishes: true}
    own = %{key: "note", effect: :none}

    assert CardClass.classify(%{step: %{type: "question"}, after: [permanent]}) == "ask"
    assert CardClass.classify(%{step: %{type: "approval"}, after: [out, permanent]}) == "risk"
    assert CardClass.classify(%{step: %{type: "approval"}, after: [publish, out]}) == "pub"
    assert CardClass.classify(%{step: %{type: "approval"}, after: [out, own]}) == "out"
    assert CardClass.classify(%{step: %{type: "approval"}, after: [own, publish]}) == "pub"
    assert CardClass.classify(%{step: %{type: "approval"}, after: [own]}, "risk") == "risk"
  end

  test "an approval with only the site's own steps after it is an Approval, never an Outside action" do
    own = %{key: "note", effect: :none}
    change = %{key: "tag", effect: :undoable}

    assert CardClass.classify(%{step: %{type: "approval"}, after: []}) == "approval"
    assert CardClass.classify(%{step: %{type: "approval"}, after: [own, change]}) == "approval"
    assert CardClass.classify(%{step: %{type: "approval"}, after: [own]}, "nope") == "approval"
    assert CardClass.fetch("gone") == CardClass.Approval
  end

  test "a card is classed, titled and given its next steps when its wait opens", ctx do
    wait =
      card!(ctx, [check("first"), ask("ask"), http("send"), ask("again"), http("late")], [
        %{"from" => "first", "to" => "ask", "on" => "false"},
        %{"from" => "ask", "to" => "send", "on" => "approved"},
        %{"from" => "send", "to" => "again"},
        %{"from" => "again", "to" => "late", "on" => "approved"}
      ])

    assert wait.card_class == "out"
    assert wait.title == "Approve ask"
    assert wait.asked == ["role:publisher"]
    assert wait.decision["subject"] == "Send it?"
    assert [%{"text" => "Send send", "effect" => "outside"}] = wait.decision["next"]
    assert [%{"id" => "first"}] = wait.decision["back_to"]
    refute wait.decision["why"] =~ "level"
    assert wait.decision["step_number"] == 2
    assert wait.remind_at
  end

  test "the next steps are the ones an approval leads to, never those of a refusal or a failure",
       ctx do
    steps = for id <- ~w(yes no late again broke), do: check(id)

    paths =
      for {to, on} <- [
            {"yes", "approved"},
            {"no", "rejected"},
            {"again", "changes"},
            {"broke", "error"}
          ],
          do: %{"from" => "ask", "to" => to, "on" => on}

    wait = card!(ctx, [ask("ask") | steps], paths ++ [%{"from" => "yes", "to" => "late"}])

    assert Enum.map(wait.decision["next"], & &1["id"]) == ["yes", "late"]
    assert %{"on_reject" => "path", "reject_to" => "Check no"} = wait.decision
  end

  test "a run's input card gives the card its words, its look, its evidence and its risk, never its class",
       ctx do
    card = %{
      "title" => "Approve the post \"Hello\"",
      "subject" => "Hello",
      "body" => "A short post.",
      "chips" => ["4 min read"],
      "look" => %{"label" => "Read the draft", "title" => "Draft: Hello", "text" => "Hi."},
      "proof" => [%{"text" => "Links resolve", "value" => "passed", "tone" => "ok"}],
      "risk" => "It will be public on the blog.",
      "card_class" => "pub",
      "unknown" => "dropped"
    }

    wait = card!(ctx, [ask("ask")], [], %{}, %{"card" => card})

    assert wait.title == "Approve the post \"Hello\""
    assert wait.card_class == "approval"
    assert wait.decision["subject"] == "Hello"
    assert wait.decision["body"] == "A short post."
    assert wait.decision["chips"] == ["4 min read"]
    assert wait.decision["look"]["title"] == "Draft: Hello"
    assert [%{"text" => "Links resolve", "tone" => "ok"}] = wait.decision["proof"]

    assert MishkaAutomationWeb.Decisions.Parts.risk(wait.decision) ==
             "It will be public on the blog."

    refute Map.has_key?(wait.decision, "unknown")
  end

  test "an approval's own words are filled from the run and win over the input card", ctx do
    words = %{
      "prompt" => "Refund order {{input.order}}?",
      "title" => "Refund {{input.order}}",
      "subject" => "Send {{input.amount}} back to {{input.who}}",
      "body" => "Asked on {{input.missing}}.",
      "look_code" => "{{input.lines}}"
    }

    input = %{
      "order" => 42,
      "amount" => "12 EUR",
      "who" => "Sara",
      "lines" => [%{"sku" => "A1"}],
      "card" => %{"title" => "From the input", "body" => "Input body.", "chips" => ["kept"]}
    }

    wait = card!(ctx, [ask("ask", "approval", words)], [], %{}, input)

    assert wait.title == "Refund 42"
    assert wait.decision["prompt"] == "Refund order 42?"
    assert wait.decision["subject"] == "Send 12 EUR back to Sara"
    assert wait.decision["body"] == "Asked on ."
    assert wait.decision["chips"] == ["kept"]

    assert %{"label" => "Look at it", "code" => ~s([{"sku":"A1"}]), "text" => nil} =
             wait.decision["look"]
  end

  test "a card shows a picture of the site's own library, and no other address", ctx do
    words = %{"title" => "Is it right?", "picture" => "{{input.path}}"}
    mine = "/uploads/#{ctx.site.id}/media/mug.png"

    shown = fn path, card ->
      input = %{"path" => path, "card" => card}
      card!(ctx, [ask("ask", "approval", words)], [], %{}, input).decision["picture"]
    end

    assert shown.(mine, %{}) == mine

    for other <- [
          "https://example.com/mug.png",
          "//example.com/mug.png",
          "/uploads/#{Ash.UUID.generate()}/media/mug.png",
          "/uploads/#{ctx.site.id}/media/../../../secret.png",
          ""
        ] do
      assert shown.(other, %{"picture" => "https://example.com/mug.png"}) == nil, other
    end
  end

  test "the card before a coding task says its workflow, as every card does", ctx do
    code = %{
      "id" => "write",
      "type" => "agent.session",
      "name" => "Write it",
      "settings" => %{"task" => "Say hello"}
    }

    draft = %{
      "meta" => %{"name" => "Cards"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [Map.put(code, "group", "main")]
    }

    by = opts(ctx, ctx.admin)

    workflow =
      %{project_id: ctx.project.id, draft: draft} |> published_workflow!(by) |> at_level!(1)

    run = start_run!(%{workflow_id: workflow.id, input: %{}}, by)
    drain()
    wait = Enum.find(MishkaAutomation.list_waits!(by), &(&1.run_id == run.id))

    assert wait.decision["level_gate"]
    assert wait.decision["workflow_name"] == "Cards"
    assert [%{"text" => "Write it", "effect" => "agent"}] = wait.decision["next"]

    wait = card!(ctx, [ask("ask"), code], [link("ask", "write")])
    assert wait.decision["workflow_name"] == "Cards"
    assert [%{"text" => "Write it", "effect" => "agent"}] = wait.decision["next"]
    assert wait.decision["look"]["on_card"] == nil
  end

  describe "a card whose words name nothing of the run" do
    defp set(id, values),
      do: %{
        "id" => id,
        "type" => "data.transform",
        "name" => "Write it",
        "settings" => %{"set" => values}
      }

    defp link(from, to), do: %{"from" => from, "to" => to}
    defp rows(wait), do: Enum.map(wait.decision["look"]["rows"], &{&1["name"], &1["value"]})

    test "shows what the step before handed on, by name, with no empty value and no secret",
         ctx do
      long = String.duplicate("All about the kiln. ", 40) |> String.trim()

      made = %{
        "text" => long,
        "subject" => "{{input.subject}}",
        "api_key" => "k-12345",
        "missing" => "{{input.nothing}}"
      }

      steps = [set("write", made), ask("ask", "approval", %{"prompt" => "May it be sent?"})]
      wait = card!(ctx, steps, [link("write", "ask")], %{}, %{"subject" => "News of May"})

      assert %{"on_card" => true, "title" => title, "label" => "Show all"} = wait.decision["look"]
      assert MishkaCmsCore.Test.Text.unmarked(title) == ~s(From the step "Write it")

      assert [{"Subject", "News of May"}, {"Text", ^long}, {"Api key", hidden}] = rows(wait)
      assert hidden == "[hidden]"
    end

    test "looks past a step that hands nothing on, up to what started the run", ctx do
      steps = [set("write", %{"title" => "Kiln"}), ask("first"), ask("second")]
      paths = [link("write", "first"), link("first", "second")]
      wait = card!(ctx, steps, paths)
      assert rows(wait) == [{"Title", "Kiln"}]

      wait = card!(ctx, [ask("ask")], [], %{}, %{"order" => 42, "note" => ""})
      assert wait.decision["look"]["title"] == "What the run started with"
      assert rows(wait) == [{"Order", "42"}]

      wait = card!(ctx, [ask("ask", "approval", %{"prompt" => "Run {{run.number}}: go?"})], [])
      assert wait.decision["look"] == nil
    end

    test "says a picture or a file by its name, or by its size when none stands beside it", ctx do
      content = 3_000 |> :crypto.strong_rand_bytes() |> Base.encode64()
      picture = %{"filename" => "kiln.png", "data" => "data:image/png;base64," <> content}
      input = %{"photo" => picture, "scan" => content, "note" => String.duplicate("A word. ", 60)}
      wait = card!(ctx, [ask("ask")], [], %{}, input)

      said = Map.new(rows(wait))
      assert unmarked(said["Photo"]) =~ "data: kiln.png"
      assert unmarked(said["Scan"]) =~ "a file, 2.9 KB"
      assert said["Note"] =~ "A word. A word."
      refute inspect(wait.decision) =~ binary_part(content, 0, 40)
    end

    test "leaves the id of a record it calls by its title to the whole, and a bare id on the card",
         ctx do
      id = Ash.UUIDv7.generate()
      page = %{"id" => id, "title" => "Install it", "slug" => "install-it"}
      wait = card!(ctx, [ask("ask")], [], %{}, page)

      # The whole holds it, and so does what the page draws from.
      assert rows(wait) == [{"Title", "Install it"}, {"Slug", "install-it"}, {"Id", id}]
      assert [_title, _slug, %{"aside" => true}] = wait.decision["look"]["rows"]

      card = render_component(&handed_on/1, %{card: wait})
      assert card =~ "Install it"
      assert card =~ "install-it"
      refute card =~ id
      assert card =~ "Show all"

      wait = card!(ctx, [ask("ask")], [], %{}, %{"id" => id})
      assert render_component(&handed_on/1, %{card: wait}) =~ id

      # The step before is said the same way.
      steps = [set("write", %{"id" => id, "name" => "Kiln"}), ask("ask")]
      card = render_component(&handed_on/1, %{card: card!(ctx, steps, [link("write", "ask")])})
      assert card =~ "Kiln"
      refute card =~ id
    end

    defp handed_on(assigns) do
      ~H"""
      <Parts.handed_on card={@card}>
        <:all>Show all</:all>
      </Parts.handed_on>
      """
    end

    defp each!(ctx, inside, after_it, cities \\ ["Dubai", "Riyadh"]) do
      groups = [
        %{"key" => "before", "name" => "Before"},
        %{
          "key" => "each",
          "name" => "Each city",
          "mode" => "for_each",
          "rules" => %{"items" => "input.cities"}
        },
        %{"key" => "after", "name" => "After"}
      ]

      steps =
        [Map.put(set("first", %{"title" => "Before the cities"}), "group", "before")] ++
          Enum.map(inside, &Map.put(&1, "group", "each")) ++
          Enum.map(after_it, &Map.put(&1, "group", "after"))

      draft = %{
        "meta" => %{"name" => "Cities"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => groups,
        "steps" => steps,
        "pipes" => [link("before", "each"), link("each", "after")]
      }

      by = opts(ctx, ctx.admin)
      workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, by)
      run = start_run!(%{workflow_id: workflow.id, input: %{"cities" => cities}}, by)
      drain()

      by
      |> MishkaAutomation.list_waits!()
      |> Enum.filter(&(&1.run_id == run.id and &1.state == :open))
    end

    test "inside a For each shows its own branch: the step before it there, else its item", ctx do
      write = set("write", %{"text" => "All about {{item}}"})
      last = [ask("last", "approval", %{"prompt" => "Go on?"})]

      cards = each!(ctx, [write, ask("ask")], last)

      assert cards |> Enum.map(&rows/1) |> Enum.sort() == [
               [{"Text", "All about Dubai"}],
               [{"Text", "All about Riyadh"}]
             ]

      cards = each!(ctx, [ask("ask")], last)

      assert cards |> Enum.map(&rows/1) |> Enum.sort() == [
               [{"Item", "Dubai"}],
               [{"Item", "Riyadh"}]
             ]
    end

    test "after a For each shows what each item came to", ctx do
      write = set("write", %{"text" => "All about {{item}}"})
      assert [card] = each!(ctx, [write], [ask("ask")])
      assert rows(card) == [{"1", "text: All about Dubai"}, {"2", "text: All about Riyadh"}]
    end

    test "leaves a card that names a value as its author wrote it", ctx do
      words = %{"prompt" => "Send {{steps.write.output.title}}?"}

      steps = [
        set("write", %{"title" => "Kiln", "text" => "Long"}),
        ask("ask", "approval", words)
      ]

      wait = card!(ctx, steps, [link("write", "ask")])
      assert wait.decision["prompt"] == "Send Kiln?"
      assert wait.decision["look"] == nil
    end
  end

  test "an approval says its evidence and what a yes leads to, filled from the run", ctx do
    words = %{
      "evidence" => [
        %{"label" => "Checked by", "value" => "{{input.checked_by}}"},
        %{"label" => "Order {{input.order}}", "value" => "{{input.lost}}"},
        %{"label" => "Key", "value" => "{{input.api_key}}"}
      ],
      "risk" => "{{input.amount}} leaves the account."
    }

    input = %{
      "checked_by" => "Sara",
      "order" => 42,
      "amount" => "12 EUR",
      "api_key" => "sk-typed",
      "card" => %{"proof" => [%{"text" => "From the input", "value" => "x", "tone" => "ok"}]}
    }

    wait = card!(ctx, [ask("ask", "approval", words)], [], %{}, input)

    # What the run does not hold is said, never shown as if it were fine.
    assert [
             %{"text" => "Checked by", "value" => "Sara", "tone" => nil},
             %{"text" => "Order 42", "value" => "not in this run", "tone" => "warn"},
             %{"text" => "Key", "value" => "[hidden]"}
           ] = wait.decision["proof"]

    assert wait.decision["risk"] == "12 EUR leaves the account."
    assert MishkaAutomationWeb.Decisions.Parts.risk(wait.decision) == "12 EUR leaves the account."
  end

  test "a card never shows a value under a secret's name", ctx do
    words = %{
      "body" => "Use {{input.api_key}} for {{input.shop}}.",
      "look_code" => "{{input.lines}}"
    }

    input = %{
      "api_key" => "sk-typed",
      "shop" => "Berlin",
      "lines" => [%{"token" => "t0k", "tokens_in" => 12}]
    }

    wait = card!(ctx, [ask("ask", "approval", words)], [], %{}, input)

    assert wait.decision["body"] == "Use [hidden] for Berlin."

    assert JSON.decode!(wait.decision["look"]["code"]) ==
             [%{"token" => "[hidden]", "tokens_in" => 12}]
  end

  test "a step's words filled to nothing are left out, and the card reads them as before", ctx do
    words = %{"title" => "{{input.none}}", "subject" => " ", "look_text" => "{{input.none}}"}

    wait = card!(ctx, [ask("ask", "approval", words)], [], %{}, %{})

    assert wait.title == "Approve ask"
    assert wait.decision["subject"] == "Send it?"
    refute wait.decision["look"]
    refute wait.decision["body"]
  end

  test "the steps after a card class it by their own effect and risk class, never by a note",
       ctx do
    strict = fn fields -> Map.merge(check("then"), fields) end
    after_ask = [%{"from" => "ask", "to" => "then", "on" => "approved"}]

    risky = card!(ctx, [ask("ask"), strict.(%{"effect" => "permanent"})], after_ask)
    payment = card!(ctx, [ask("ask"), strict.(%{"risk_class" => "payments"})], after_ask)
    public = card!(ctx, [ask("ask"), strict.(%{"publishes" => true})], after_ask)
    outside = card!(ctx, [ask("ask"), strict.(%{"effect" => "outside"})], after_ask)

    both =
      card!(
        ctx,
        [ask("ask"), strict.(%{"publishes" => true}), http("send")],
        after_ask ++ [%{"from" => "then", "to" => "send"}]
      )

    noted = card!(ctx, [ask("ask"), strict.(%{"note" => "a risky action"})], after_ask)
    plain = card!(ctx, [ask("ask"), check("then")], after_ask)

    assert {risky.card_class, hd(risky.decision["next"])["effect"]} == {"risk", "risky"}

    assert {payment.card_class, hd(payment.decision["next"])["effect"],
            payment.decision["risk_class"]} == {"risk", "risky", "payments"}

    assert {public.card_class, hd(public.decision["next"])["effect"]} == {"pub", "public"}
    assert {outside.card_class, hd(outside.decision["next"])["effect"]} == {"out", "outside"}
    assert both.card_class == "pub"
    assert noted.decision["next"] |> hd() |> Map.get("effect") == "own"
    assert plain.decision["next"] |> hd() |> Map.get("effect") == "own"
    assert is_nil(plain.decision["risk_class"])
  end

  test "a step after a card says what it touches: a read, a model, nothing", ctx do
    page = %{"id" => "page", "type" => "http", "name" => "Get the page"}
    page = Map.put(page, "settings", %{"url" => "https://example.com"})

    write = %{"id" => "write", "type" => "ai.generate", "name" => "Write"}
    write = Map.put(write, "settings", %{"prompt" => "Write about tea"})

    pipes = [
      %{"from" => "ask", "to" => "page", "on" => "approved"},
      %{"from" => "page", "to" => "write"},
      %{"from" => "write", "to" => "then"}
    ]

    wait = card!(ctx, [ask("ask"), page, write, check("then")], pipes)

    assert Enum.map(wait.decision["next"], &{&1["text"], &1["effect"]}) == [
             {"Get the page", "read"},
             {"Write", "model"},
             {"Check then", "own"}
           ]
  end

  test "a step is never looser than its step type", ctx do
    after_ask = [%{"from" => "ask", "to" => "send", "on" => "approved"}]
    looser = Map.put(http("send"), "effect", "undoable")

    wait = card!(ctx, [ask("ask"), looser], after_ask)

    assert {wait.card_class, hd(wait.decision["next"])["effect"]} == {"out", "outside"}
  end

  test "a card waits as long as its workflow says: the step's own first, the site's last", ctx do
    MishkaCmsCore.Settings.put(Settings.keys().ends_after, 4, site_id: ctx.site.id)
    hour = %{card_wait_hours: 1}

    workflow_card = card!(ctx, [ask("ask")], [], %{}, %{}, hour)
    step_card = card!(ctx, [ask("ask", "approval", %{"timeout_hours" => 5})], [], %{}, %{}, hour)

    assert_in_delta DateTime.diff(workflow_card.until, DateTime.utc_now()), 3600, 60
    assert_in_delta DateTime.diff(step_card.until, DateTime.utc_now()), 5 * 3600, 60
    assert workflow_card.decision["expires_at"] == DateTime.to_iso8601(workflow_card.until)
  end

  test "a card of a workflow that keeps the site default waits the site's time", ctx do
    MishkaCmsCore.Settings.put(Settings.keys().ends_after, 4, site_id: ctx.site.id)

    site_card = card!(ctx, [ask("ask")], [])
    back_card = card!(ctx, [ask("ask")], [], %{}, %{}, %{card_wait_hours: nil})

    assert_in_delta DateTime.diff(site_card.until, DateTime.utc_now()), 4 * 3600, 60
    assert_in_delta DateTime.diff(back_card.until, DateTime.utc_now()), 4 * 3600, 60
  end

  test "a card is first reminded when its workflow says, never, or when its site says", ctx do
    MishkaCmsCore.Settings.put(Settings.keys().remind_after, 120, site_id: ctx.site.id)

    quarter = card!(ctx, [ask("ask")], [], %{}, %{}, %{remind_after_minutes: 15})
    never = card!(ctx, [ask("ask")], [], %{}, %{}, %{remind_after_minutes: 0})
    site = card!(ctx, [ask("ask")], [])

    assert_in_delta DateTime.diff(quarter.remind_at, DateTime.utc_now()), 15 * 60, 60
    assert is_nil(never.remind_at)
    assert_in_delta DateTime.diff(site.remind_at, DateTime.utc_now()), 120 * 60, 60
  end

  test "a question's card is a Question", ctx do
    form = %{"fields" => [%{"name" => "tag", "type" => "string", "label" => "Tag"}]}

    wait = card!(ctx, [ask("pick", "question", %{"form" => form, "on_timeout" => "reject"})], [])

    assert wait.card_class == "ask"
  end

  test "an extension's class wins for the steps it claims", ctx do
    :ok = plug_in(:card_classes, MishkaAutomation.Test.Hooks.PaymentCards)

    wait =
      card!(ctx, [ask("ask"), http("send")], [
        %{"from" => "ask", "to" => "send", "on" => "approved"}
      ])

    assert wait.card_class == "test.payment"
    assert CardClass.fetch("test.payment") == Payment
    assert CardClass.fetch("gone") == MishkaAutomation.CardClass.Approval
  end

  test "a step's card says the workflow asks a person there, never that its level asks", ctx do
    wait =
      card!(ctx, [ask("ask"), check("then")], [
        %{"from" => "ask", "to" => "then", "on" => "approved"}
      ])

    assert wait.card_class == "approval"
    refute wait.decision["why"] =~ "level"
    refute wait.decision["why"] =~ "outside"
  end

  test "a level card's answer says what came of the workflow, never of a run" do
    level = %{purpose: :level, decision: %{"from" => 2, "to" => 3}}

    assert unmarked(Card.answered_text(level, :approved)) ==
             "Approved. The workflow is raised to level 3."

    assert unmarked(Card.answered_text(level, :rejected)) ==
             "Refused. It stays at level 2, and the reason is in the ledger."

    for {class, sentence} <- [
          {"share", "The note stays where it is"},
          {"level", "The workflow stays at its level"},
          {"alert", "The alert's card is closed"},
          {"extension", "The extension that asked is told no"}
        ] do
      decision = %{"card_class" => class}
      assert Card.reject_text(decision) =~ sentence
      assert Card.reject_label(decision) == "Reject"
      refute Card.rejected_text(decision) =~ "run"

      refute Card.answered_text(
               %{purpose: String.to_existing_atom(class), decision: decision},
               :rejected
             ) =~ "run"
    end

    for class <- ["alert", "extension"],
        do: refute(Card.answered_text(%{decision: %{"card_class" => class}}, :approved) =~ "run")

    run_card = %{purpose: :approval, decision: %{}}
    assert unmarked(Card.answered_text(run_card, :approved)) == "Approved. The run goes on."
    assert unmarked(Card.answered_text(nil, :rejected)) =~ "The run was stopped"
  end

  describe "what a rejection does" do
    defp teams!(ctx) do
      draft = %{
        "meta" => %{"name" => "Three teams"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [
          %{
            "key" => "teams",
            "name" => "Teams",
            "mode" => "together",
            "rules" => %{"join" => "approvals", "count" => 2}
          }
        ],
        "steps" =>
          Enum.map(1..3, fn n ->
            "ask_#{n}"
            |> ask("approval", %{"answered_by" => ["role:admin"]})
            |> Map.put("group", "teams")
          end),
        "pipes" => []
      }

      workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
      run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
      drain()

      cards =
        ctx
        |> opts()
        |> MishkaAutomation.list_waits!()
        |> Enum.filter(&(&1.run_id == run.id and &1.kind == :decision))
        |> Enum.sort_by(& &1.step_id)

      {run, cards}
    end

    defp reject!(ctx, card) do
      done =
        MishkaAutomation.answer_wait!(
          card,
          %{"answer" => "rejected", "note" => "Not this one."},
          opts(ctx, ctx.admin)
        )

      drain()
      done
    end

    test "in a group that counts its answers, the group decides and the run goes on waiting",
         ctx do
      {run, [one | _rest] = cards} = teams!(ctx)

      assert [_, _, _] = cards
      assert Enum.all?(cards, &(&1.card_class == "approval"))
      assert one.decision["on_reject"] == "group"
      assert one.decision["reject_rule"] == "approvals"
      refute Card.reject_text(one.decision) =~ "stops"
      refute Card.reject_label(one.decision) =~ "stop"

      done = reject!(ctx, one)

      assert MishkaAutomation.get_run!(run.id, opts(ctx)).state == :waiting
      refute done.then_text =~ "Stopped"
      refute Card.rejected_text(done.decision) =~ "stopped"
    end

    test "a lone approval with nothing after it stops the run", ctx do
      wait = card!(ctx, [ask("ask")], [])

      assert wait.decision["on_reject"] == "stop"
      assert Card.reject_text(wait.decision) =~ "stops"
      assert Card.reject_label(wait.decision) =~ "stop"

      done = reject!(ctx, wait)

      assert MishkaAutomation.get_run!(wait.run_id, opts(ctx)).state == :cancelled
      assert done.then_text =~ "Stopped"
    end

    test "an approval with a pipe for a rejection takes that path", ctx do
      wait =
        card!(ctx, [ask("ask"), check("other")], [
          %{"from" => "ask", "to" => "other", "on" => "rejected"}
        ])

      assert wait.decision["on_reject"] == "path"
      assert wait.decision["reject_to"] == "Check other"
      assert Card.reject_text(wait.decision) =~ "Check other"
      refute Card.reject_label(wait.decision) =~ "stop"

      done = reject!(ctx, wait)

      run = MishkaAutomation.get_run!(wait.run_id, opts(ctx))
      assert run.state == :succeeded
      assert Map.has_key?(run.data["steps"], "other")
      refute done.then_text =~ "Stopped"
    end
  end

  describe "what an expired card does" do
    defp expire!(ctx, wait) do
      expired =
        wait
        |> Ash.Changeset.for_update(:expire, %{},
          tenant: ctx.site.id,
          context: %{private: %{ash_oban?: true}},
          authorize?: false
        )
        |> Ash.update!()

      drain()
      {expired, MishkaAutomation.get_run!(wait.run_id, opts(ctx))}
    end

    test "a card answered as its time came keeps its answer, and the run goes on with it", ctx do
      wait = card!(ctx, [ask("ask")], [])

      answered =
        MishkaAutomation.answer_wait!(wait, %{"answer" => "approved"}, opts(ctx, ctx.admin))

      assert answered.state == :answered

      assert {:error, %{errors: [%Ash.Error.Changes.StaleRecord{}]}} =
               wait
               |> Ash.Changeset.for_update(:expire, %{},
                 tenant: ctx.site.id,
                 context: %{private: %{ash_oban?: true}},
                 authorize?: false
               )
               |> Ash.update()

      drain()
      kept = Enum.find(MishkaAutomation.list_waits!(opts(ctx, ctx.admin)), &(&1.id == wait.id))
      assert kept.state == :answered
      assert kept.answer["answer"] == "approved"
      assert MishkaAutomation.get_run!(wait.run_id, opts(ctx)).state == :succeeded
    end

    test "with no pipe for it, the run stops", ctx do
      wait = card!(ctx, [ask("ask")], [])

      assert wait.decision["on_expire"] == "stop"
      assert Card.expired_text(wait.decision) =~ "Stopped"

      {_expired, run} = expire!(ctx, wait)
      assert run.state == :cancelled
    end

    test "an approval set to approve when nobody answers goes on, never says it stopped", ctx do
      wait =
        card!(ctx, [ask("ask", "approval", %{"on_timeout" => "approve"}), check("then")], [
          %{"from" => "ask", "to" => "then", "on" => "approved"}
        ])

      assert wait.decision["on_reject"] == "stop"
      assert wait.decision["on_expire"] == "approve"
      assert Card.expired_text(wait.decision) =~ "went on"
      refute Card.expired_text(wait.decision) =~ "Stopped"

      {_expired, run} = expire!(ctx, wait)
      assert run.state == :succeeded
      assert Map.has_key?(run.data["steps"], "then")
    end

    test "an approval with a pipe for a rejection takes it when nobody answers", ctx do
      wait =
        card!(ctx, [ask("ask"), check("other")], [
          %{"from" => "ask", "to" => "other", "on" => "rejected"}
        ])

      assert wait.decision["on_expire"] == "path"
      assert wait.decision["expire_to"] == "Check other"
      assert Card.expired_text(wait.decision) =~ "Check other"
      refute Card.expired_text(wait.decision) =~ "Stopped"

      {_expired, run} = expire!(ctx, wait)
      assert run.state == :succeeded
      assert Map.has_key?(run.data["steps"], "other")
    end

    test "a question takes its pipe for no answer, while a rejection of it stops the run", ctx do
      form = %{"fields" => [%{"name" => "tag", "type" => "string", "label" => "Tag"}]}

      wait =
        card!(ctx, [ask("ask", "question", %{"form" => form}), check("other")], [
          %{"from" => "ask", "to" => "other", "on" => "timed_out"}
        ])

      assert wait.decision["on_reject"] == "stop"
      assert wait.decision["on_expire"] == "path"
      assert Card.expired_text(wait.decision) =~ "Check other"

      {_expired, run} = expire!(ctx, wait)
      assert run.state == :succeeded
      assert Map.has_key?(run.data["steps"], "other")
    end

    test "an approval set to fail takes its failure path once its tries are used up",
         ctx do
      wait =
        card!(
          ctx,
          [
            "ask"
            |> ask("approval", %{"on_timeout" => "fail"})
            |> Map.put("retry", %{"max_attempts" => 1}),
            check("other")
          ],
          [%{"from" => "ask", "to" => "other", "on" => "error"}]
        )

      assert wait.decision["on_expire"] == "fail"
      assert wait.decision["expire_to"] == "Check other"
      assert Card.expired_text(wait.decision) =~ "Check other"
      refute Card.expired_text(wait.decision) =~ "Stopped"

      {_expired, run} = expire!(ctx, wait)
      assert run.state == :succeeded
      assert Map.has_key?(run.data["steps"], "other")
    end

    test "in a group, only its branch ends and the group counts it as refused", ctx do
      {run, [one | _rest]} = teams!(ctx)

      assert one.decision["on_expire"] == "group"
      assert one.decision["expire_rule"] == "approvals"
      assert Card.expired_text(one.decision) =~ "group"
      refute Card.expired_text(one.decision) =~ "Stopped"

      {_expired, after_expiry} = expire!(ctx, one)
      assert after_expiry.id == run.id
      assert after_expiry.state == :waiting
    end
  end
end
