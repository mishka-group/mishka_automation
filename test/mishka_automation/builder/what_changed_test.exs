# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.WhatChangedTest do
  @moduledoc """
  What differs from the live version is said by the part and the field, with its value there and here: a step's
  settings, where it runs, a start, the limits; a long text around the place it differs, and never a
  secret.
  """
  use MishkaAutomation.Test.Case, async: true

  alias MishkaAutomation.Builder.{Publishing, WhatChanged}
  alias MishkaAutomation.{CheckPack, Version, Workflow}
  alias MishkaAutomation.Evals.Packs
  alias MishkaAutomation.Workflow.{Definition, Draft}

  doctest WhatChanged

  @long String.duplicate("The mugs are blue. ", 60)

  @draft %{
    "meta" => %{"name" => "Shop"},
    "triggers" => [%{"type" => "schedule", "settings" => %{"cron" => "0 9 * * *"}}],
    "limits" => %{"max_run_seconds" => 600},
    "groups" => [%{"key" => "main", "name" => "Main"}, %{"key" => "last", "name" => "The end"}],
    "steps" => [
      %{
        "id" => "ask",
        "group" => "main",
        "type" => "http",
        "name" => "Ask the shop",
        "settings" => %{
          "url" => "https://shop.example/orders",
          "headers" => %{"Accept" => "text/plain"}
        }
      },
      %{
        "id" => "tell",
        "group" => "main",
        "type" => "cms.notify",
        "name" => "Tell us",
        "settings" => %{"to" => ["role:editor"], "title" => "Look", "text" => @long}
      },
      %{
        "id" => "wait",
        "group" => "last",
        "type" => "delay",
        "name" => "Wait",
        "settings" => %{"seconds" => 5}
      }
    ],
    "pipes" => [%{"from" => "main", "to" => "last"}]
  }

  setup do
    site = create_site!()
    {:ok, built} = Draft.definition(@draft, site.id, run_mode: :durable)
    stored = built |> Definition.dump() |> JSON.encode!() |> JSON.decode!()

    %{
      workflow: %Workflow{
        id: Ash.UUID.generate(),
        site_id: site.id,
        run_mode: :durable,
        draft: @draft,
        live_version: %Version{number: 1, definition: stored}
      }
    }
  end

  defp told(workflow, draft), do: Publishing.changed_fields(%{workflow | draft: draft})
  defp step(draft, at, path, value), do: put_in(draft, ["steps", Access.at(at) | path], value)

  test "the same draft has nothing to tell", %{workflow: workflow} do
    assert told(workflow, @draft) == []
  end

  test "who answers, memories and machines go by their name, or are said to be gone", ctx do
    admin =
      create_user_with_permissions!(["admin:dashboard:automation:*"],
        site_id: ctx.workflow.site_id
      )

    gone = Ash.UUID.generate()

    draft =
      @draft
      |> put_in(["metadata"], %{"cards" => %{"answered_by" => [admin.id, gone]}})
      |> put_in(["knowledge"], %{"reads" => [gone]})
      |> step(1, ["settings", "to"], ["user:" <> admin.id, "role:editor"])

    changes = Publishing.changed_fields(%{ctx.workflow | draft: draft}, admin)
    name = MishkaAutomation.People.display(admin)

    assert [%{label: "Knowledge it reads"} = reads, %{label: "Who answers its cards"} = cards] =
             Enum.find(changes, &(&1.kind == :settings_changed)).fields

    assert {cards.before, unmarked(cards.now)} == {nil, "#{name}, a person who is gone"}
    assert reads.now == "a memory that is gone or not open to you"

    assert [%{now: now}] = Enum.find(changes, &(&1.name == "Tell us")).fields
    assert unmarked(now) == "#{name}, Anyone in the project who is at least editor"
    refute inspect(changes) =~ admin.id or inspect(changes) =~ gone
  end

  test "a pack of checks that was taken off a step goes by its name, and so does a check", ctx do
    actor = create_user_with_permissions!(["admin:dashboard:*"])

    given = %{name: "House", site_id: ctx.workflow.site_id}

    pack =
      CheckPack
      |> Ash.Changeset.for_create(:master_make, given, actor: actor)
      |> Ash.create!()

    lines = [
      Packs.ref("content", "light"),
      Packs.ref(pack.key, "light"),
      %{"check" => "text.links"}
    ]

    before = %{"id" => "ask", "name" => "Ask", "type" => "http", "checks" => lines}
    apart = [%{kind: :steps_changed, items: [{before, Map.delete(before, "checks")}]}]
    reader = %{actor: actor, site_id: ctx.workflow.site_id}

    assert [%{fields: fields}] = WhatChanged.told(apart, reader)
    said = for %{before: "" <> was, now: nil} <- fields, do: unmarked(was)

    for name <- [~s(the pack "Content"), ~s(the pack "House"), "Links resolve"],
        do: assert(Enum.any?(said, &(&1 =~ name)), inspect(said))
  end

  test "how a draft was made is no change, and what else it keeps is said without its path", %{
    workflow: workflow
  } do
    made = %{
      "started" => "empty",
      "template" => "shop",
      "template_name" => "Shop",
      "budgets" => [%{"amount" => 5}],
      "step_type_try" => "mine"
    }

    assert told(workflow, Map.put(@draft, "metadata", made)) == []

    kept = %{
      "sandbox_first" => false,
      "extra" => %{"colour_code" => "red", "owner" => Ash.UUID.generate()}
    }

    assert [%{fields: fields}] = told(workflow, Map.put(@draft, "metadata", kept))

    assert Enum.map(fields, &{&1.label, &1.now}) == [
             {"Kept with it · Colour code", "red"},
             {"Kept with it · Owner", "something that is gone"},
             {"Try it in the sandbox first", "no"}
           ]
  end

  test "every limit is named in words" do
    limits = MishkaAutomation.Workflow.Definition.Limits
    memory = GuardedStruct.Info.describe(limits).fields |> Enum.map(&to_string(&1.name))
    set = memory |> Kernel.--(~w(level run_mode memory)) |> Map.new(&{&1, 7})

    [%{fields: fields}] =
      WhatChanged.told([%{kind: :settings_changed, items: [{%{}, %{"limits" => set}}]}], %{
        actor: nil,
        site_id: nil
      })

    assert length(fields) == map_size(set)
    for %{label: label} <- fields, do: refute(label =~ ~r/Limits|^Max |seconds$/)
  end

  test "a step names its field with the value before and now", %{workflow: workflow} do
    draft =
      @draft
      |> step(0, ["settings", "url"], "https://shop.example/all")
      |> step(2, ["settings", "seconds"], 9)

    assert [ask, wait] = told(workflow, draft)
    assert %{kind: :steps_changed, how: :changed, name: "Ask the shop"} = ask

    assert [%{before: "https://shop.example/orders", now: "https://shop.example/all"} = url] =
             ask.fields

    assert unmarked(url.label) == "Address"
    assert %{name: "Wait", fields: [%{before: "5", now: "9"}]} = wait
  end

  test "a choice is told in the words its own form gives it", %{workflow: workflow} do
    ask = %{"name" => "who", "label" => "Who", "type" => "string", "required" => true}
    asks = fn field -> %{"fields" => [Map.merge(ask, field)]} end

    was = Map.put(@draft, "inputs", asks.(%{}))
    {:ok, built} = Draft.definition(was, workflow.site_id, run_mode: :durable)

    live = %Version{
      number: 1,
      definition: built |> Definition.dump() |> JSON.encode!() |> JSON.decode!()
    }

    now =
      was
      |> Map.put("inputs", asks.(%{"type" => "integer", "required" => false}))
      |> put_in(["groups", Access.at(0), "mode"], "together")
      |> put_in(["steps", Access.at(0), "review"], "before")
      |> put_in(["steps", Access.at(0), "fallback"], "carry_on")
      |> put_in(["steps", Access.at(0), "effect"], "permanent")

    said =
      for change <- told(%{workflow | live_version: live, run_mode: :memory}, now),
          field <- change.fields,
          into: %{},
          do: {field.label, {field.before, field.now}}

    assert [{"Short text", "Whole number"}] =
             for({label, words} <- said, String.ends_with?(label, "Fields · 1 · Type"), do: words)

    assert {"yes", "no"} in Map.values(said)
    assert said["How its steps run"] == {"In order", "Together"}

    assert {_level, "Before: a person approves before it runs, at every level"} =
             said["Asks a person"]

    raw = ~w(string integer durable memory together in_order before carry_on permanent outside)

    assert [] =
             for({before, now} <- Map.values(said), word <- [before, now], word in raw, do: word)
  end

  test "a start's choices and a type are told in the words their own form gives them", ctx do
    missed = ["triggers", Access.at(0), "settings", "missed"]
    zone = ["triggers", Access.at(0), "settings", "timezone"]

    draft =
      @draft
      |> put_in(missed, "each")
      |> put_in(zone, "Europe/Berlin")
      |> put_in(["steps", Access.at(2), "type"], "http")

    said =
      for change <- told(ctx.workflow, draft),
          field <- change.fields,
          into: %{},
          do: {unmarked(field.label), {field.before, field.now}}

    assert said["Missed"] == {"Run once, as soon as it is back", "Run every missed time"}
    assert said["Timezone"] == {"Same as the site", "Europe/Berlin"}
    assert said["Type"] == {"Wait", "Call a web address"}
  end

  test "a secret that changed is named and never shown", %{workflow: workflow} do
    [first, second] =
      for word <- ~w(first-one second-one),
          do: step(@draft, 1, ["settings", "text"], "password: #{word}")

    {:ok, built} = Draft.definition(first, workflow.site_id, run_mode: :durable)
    stored = built |> Definition.dump() |> JSON.encode!() |> JSON.decode!()
    workflow = %{workflow | live_version: %Version{number: 1, definition: stored}}

    assert [%{fields: [%{hidden?: true, before: nil, now: nil}]} = change] =
             told(workflow, second)

    refute inspect(change) =~ "one"

    # A header is hidden by its name alone.
    keyed = step(first, 0, ["settings", "headers", "X-Api-Key"], "second-one")
    assert [%{fields: [%{hidden?: true, before: nil, now: nil}]}] = told(workflow, keyed)
  end

  test "a long text is cut around the place where it differs", %{workflow: workflow} do
    draft = step(@draft, 1, ["settings", "text"], @long <> "Not red.")
    assert [%{fields: [%{before: before, now: now}]}] = told(workflow, draft)
    assert now =~ "Not red."
    refute before =~ "Not red."
    assert String.starts_with?(now, "…") and String.length(now) < 260
  end

  test "a start, the limits, a pipe, a new step and one that moved are told alike", ctx do
    one = fn draft -> ctx.workflow |> told(draft) |> hd() end

    start = one.(put_in(@draft, ["triggers", Access.at(0), "settings", "cron"], "0 7 * * *"))
    assert %{kind: :trigger_changed, fields: [%{before: "0 9 * * *", now: "0 7 * * *"}]} = start

    limits = one.(put_in(@draft, ["limits", "max_run_seconds"], 60))
    assert %{kind: :settings_changed, name: nil, fields: [%{before: "600", now: "60"}]} = limits

    pipe = one.(Map.put(@draft, "pipes", []))
    assert %{kind: :pipes_changed, how: :removed, name: name} = pipe
    assert unmarked(name) == "Main to The end"

    added = %{"id" => "new", "group" => "last", "type" => "delay", "name" => "Rest"}
    added = Map.put(added, "settings", %{"seconds" => 1})
    new = one.(Map.update!(@draft, "steps", &(&1 ++ [added])))
    assert %{kind: :steps_added, how: :added, name: "Rest", fields: []} = new

    [ask, tell, wait] = @draft["steps"]
    moved = told(ctx.workflow, Map.put(@draft, "steps", [tell, ask, wait]))

    assert [
             %{name: "Tell us", fields: [%{before: "Ask the shop", now: nil}]},
             %{name: "Ask the shop", fields: [%{before: nil, now: "Tell us"}]}
           ] = moved
  end

  test "a draft that does not build tells the field that was emptied, not its defaults", ctx do
    assert [%{name: "Tell us", fields: [%{label: label, now: nil}]}] =
             told(ctx.workflow, step(@draft, 1, ["settings", "title"], ""))

    assert unmarked(label) == "Title"

    # Beside another change of the same step each is told, and what nobody wrote is not.
    draft =
      @draft
      |> step(0, ["settings", "url"], "")
      |> step(0, ["settings", "headers", "Accept"], "text/html")

    assert [%{name: "Ask the shop", fields: fields}] = told(ctx.workflow, draft)

    assert fields |> Enum.map(&unmarked(&1.label)) |> Enum.sort() == [
             "Address",
             "Headers · Accept"
           ]
  end

  describe "a live version whose labels ended the run where they go on now" do
    setup %{workflow: workflow} do
      labels =
        for key <- ~w(question praise), do: %{"key" => key, "means" => "It is a #{key}."}

      sort = %{
        "id" => "ask",
        "group" => "main",
        "type" => "ai.classify",
        "name" => "Sort it",
        "settings" => %{"prompt" => "Hello", "labels" => labels}
      }

      draft = put_in(@draft, ["steps", Access.at(0)], sort)
      {:ok, built} = Draft.definition(draft, workflow.site_id, run_mode: :durable)

      stored =
        built
        |> Definition.dump()
        |> JSON.encode!()
        |> JSON.decode!()
        |> Map.update!("edges", fn edges ->
          Enum.reject(edges, &(&1["from"] == "ask" and &1["on"] in ~w(question praise)))
        end)

      version = %Version{number: 1, definition: stored}
      %{workflow: %{workflow | draft: draft, live_version: version}, draft: draft}
    end

    test "is not the draft, and each new way is told in words", %{workflow: workflow} = ctx do
      assert Publishing.changed?(workflow)
      assert [%{kind: :ways_changed, names: ["Sort it"]} = named] = Publishing.changes(workflow)
      assert named.ways == [%{step: "Sort it", on: ["praise", "question"], to: "Tell us"}]

      assert named |> MishkaAutomationWeb.Builder.Parts.change_line() |> unmarked() ==
               "After Sort it a run now goes on to Tell us on praise and question too."

      assert [%{kind: :ways_changed, name: "Sort it", fields: fields}] = told(workflow, ctx.draft)

      assert for(field <- fields, do: unmarked(field.label)) == [
               ~s(When it ends with "praise"),
               ~s(When it ends with "question")
             ]

      assert for(field <- fields, do: {field.before, unmarked(field.now)}) ==
               List.duplicate({"The run ends", "Goes on to Tell us"}, 2)

      today = %{workflow | live_version: nil}
      assert Publishing.mark(workflow) == Publishing.mark(today)
    end

    test "stays out of a change of the steps or the pipes themselves", ctx do
      {:ok, built} = Draft.definition(ctx.draft, ctx.workflow.site_id, run_mode: :durable)
      stored = built |> Definition.dump() |> JSON.encode!() |> JSON.decode!()
      workflow = %{ctx.workflow | live_version: %Version{number: 1, definition: stored}}
      assert Publishing.changes(workflow) == []

      without = Map.update!(ctx.draft, "steps", &List.delete_at(&1, 1))
      assert [%{kind: :steps_removed}] = Publishing.changes(%{workflow | draft: without})
    end

    # A group that runs its steps together is a place of its own on the way, with or without steps.
    defp to_a_group(draft) do
      together = %{"mode" => "together", "rules" => %{"join" => "all"}}

      draft
      |> Map.update!("steps", &List.delete_at(&1, 1))
      |> update_in(["groups", Access.at(1)], &Map.merge(&1, together))
    end

    defp live_of(draft, ctx) do
      {:ok, built} = Draft.definition(draft, ctx.workflow.site_id, run_mode: :durable)
      stored = built |> Definition.dump() |> JSON.encode!() |> JSON.decode!()
      %{ctx.workflow | draft: draft, live_version: %Version{number: 1, definition: stored}}
    end

    test "is not told when a person takes out or puts in the only step it leads to", ctx do
      first = %{
        "id" => "first",
        "group" => "main",
        "type" => "delay",
        "name" => "First",
        "settings" => %{"seconds" => 1}
      }

      alone = to_a_group(ctx.draft)

      for full <- [alone, Map.update!(alone, "steps", &[first | &1])] do
        empty = Map.update!(full, "steps", &List.delete_at(&1, -1))

        assert [%{kind: :steps_removed, names: ["Wait"]}] =
                 Publishing.changes(%{live_of(full, ctx) | draft: empty})

        assert [%{kind: :steps_added, names: ["Wait"]}] =
                 Publishing.changes(%{live_of(empty, ctx) | draft: full})
      end
    end

    test "is told of a live version where no step led to another one at all", ctx do
      workflow = live_of(Map.update!(ctx.draft, "steps", &Enum.take(&1, 2)), ctx)
      assert Publishing.changes(workflow) == []

      workflow = put_in(workflow.live_version.definition["edges"], [])
      assert [%{kind: :ways_changed, ways: [way]}] = Publishing.changes(workflow)
      assert %{step: "Sort it", to: "Tell us"} = way
      assert Enum.sort(way.on) == ["praise", "question", "unsure"]
    end

    test "is told of a group whose step stays, in the group itself or in one inside it", ctx do
      inside = %{"key" => "in", "name" => "Inside", "parent" => "last"}

      nested =
        ctx.draft
        |> to_a_group()
        |> Map.update!("groups", &(&1 ++ [inside]))
        |> put_in(["steps", Access.at(-1), "group"], "in")

      for draft <- [to_a_group(ctx.draft), nested] do
        workflow = live_of(draft, ctx)
        assert Publishing.changes(workflow) == []

        edges =
          Enum.reject(
            workflow.live_version.definition["edges"],
            &(&1["from"] == "ask" and &1["on"] in ~w(question praise))
          )

        workflow = put_in(workflow.live_version.definition["edges"], edges)
        assert [%{kind: :ways_changed, ways: ways}] = Publishing.changes(workflow)
        assert ways == [%{step: "Sort it", on: ["praise", "question"], to: "The end"}]
      end
    end
  end
end
