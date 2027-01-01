# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.CodeTest do
  @moduledoc """
  The workflow builder's Code view: the draft as JSON, read back through the workflow's guarded
  shape, with each finding on its line and its part.
  """
  use MishkaAutomation.Test.Case, async: true

  alias MishkaAutomation.Template.{CallAfterApproval, CheckAddresses, WatchSite}
  alias MishkaAutomationWeb.Builder.{Code, Document}
  alias MishkaCmsBuilder.Graph

  @draft %{
    "meta" => %{"name" => "Publish a post"},
    "triggers" => [%{"type" => "manual"}],
    "groups" => [
      %{"key" => "collect", "name" => "Collect", "x" => 40, "y" => 40},
      %{"key" => "decide", "name" => "Decide", "x" => 400, "y" => 40}
    ],
    "steps" => [
      %{
        "id" => "fetch",
        "group" => "collect",
        "type" => "http",
        "name" => "Fetch the page",
        "settings" => %{"url" => "https://example.com"}
      },
      %{"id" => "wait", "group" => "decide", "type" => "delay", "name" => "Wait"}
    ],
    "pipes" => [
      %{"from" => "collect", "to" => "decide", "label" => "Go on"},
      %{
        "from" => "decide",
        "to" => "collect",
        "label" => "Redo",
        "tone" => "loop",
        "max_visits" => 2
      }
    ],
    "metadata" => %{"placed" => true}
  }

  defp document(draft) do
    {:ok, graph} = draft |> Document.to_graph() |> Graph.builder()
    Graph.dump(graph)
  end

  defp edit(text, from, to), do: String.replace(text, from, to, global: false)

  test "the code read back is the same draft, for the sample and every template" do
    drafts =
      for template <- [WatchSite, CallAfterApproval, CheckAddresses] do
        {:ok, answers} = template.info().settings |> then(&(&1 && &1.builder(%{}))) |> answers()
        template.draft(answers)
      end

    for draft <- [@draft | drafts] do
      document = document(draft)
      text = Code.code(document, %{})

      assert {:ok, read} = Code.from_code(text, document, %{})
      assert Document.to_draft(read) == Document.to_draft(document)
      assert Code.code(read, %{}) == text
      refute_received {:kind_flash, _kind, _said}
    end
  end

  defp answers(nil), do: {:ok, %{}}
  defp answers(result), do: result

  test "the code is the draft as JSON, keys in a fixed order, metadata included" do
    text = Code.code(document(@draft), %{})

    assert {:ok, %{"groups" => [_, _], "metadata" => %{"placed" => true, "pipe_ids" => _}}} =
             Jason.decode(text)

    assert text =~ ~r/"key": "collect",\s+"name": "Collect"/
  end

  test "a changed name comes back on the canvas, the rest as it was" do
    document = document(@draft)
    text = document |> Code.code(%{}) |> edit(~s("Fetch the page"), ~s("Read the page"))

    assert {:ok, read} = Code.from_code(text, document, %{})
    assert %{label: "Read the page"} = Enum.find(read.nodes, &(&1.id == "fetch"))
    assert Enum.map(read.edges, & &1.id) == Enum.map(document.edges, & &1.id)
    assert Enum.map(read.containers, &{&1.x, &1.y}) == [{40, 40}, {400, 40}]
  end

  test "a step that asks may name nobody where the workflow names its people" do
    ask = fn prompt ->
      %{
        "id" => "ask",
        "group" => "collect",
        "type" => "approval",
        "name" => "Ask",
        "settings" => %{"prompt" => prompt, "answered_by" => []}
      }
    end

    # The step is on the canvas with another prompt: what changed is checked.
    drawn = fn prompt, metadata ->
      steps = [ask.(prompt) | @draft["steps"]]
      @draft |> Map.merge(%{"steps" => steps, "metadata" => metadata}) |> document()
    end

    read = &Code.from_code("Go?" |> drawn.(&1) |> Code.code(%{}), drawn.("Go", &1), %{})

    assert {:ok, now} = read.(%{"cards" => %{"answered_by" => [Ash.UUID.generate()]}})
    steps = Document.to_draft(now)["steps"]

    assert %{"settings" => %{"prompt" => "Go?"} = settings} =
             Enum.find(steps, &(&1["id"] == "ask"))

    assert settings["answered_by"] in [nil, []]

    assert {:error, [%{target: {:node, "ask"}, message: message}]} = read.(%{})
    assert unmarked(message) =~ "Who answers its cards"
  end

  test "text that is not JSON is one finding on the line where reading stopped" do
    document = document(@draft)
    text = Code.code(document, %{})

    line =
      text |> String.split("\n") |> Enum.find_index(&(&1 =~ ~s("name": "Collect"))) |> Kernel.+(1)

    broken = edit(text, ~s("name": "Collect"), ~s("name": "Collect" "oops": 1))

    assert {:error, [%{line: ^line, message: message, target: nil}]} =
             Code.from_code(broken, document, %{})

    refute message =~ "Line"
    assert {:error, [%{line: 1}]} = Code.from_code("[1, 2]", document, %{})
  end

  test "a bare word is said where it stands, and only text cut short ends before it is closed" do
    document = document(@draft)
    text = Code.code(document, %{})

    line =
      text |> String.split("\n") |> Enum.find_index(&(&1 =~ ~s("name": "Collect"))) |> Kernel.+(1)

    word = edit(text, ~s("name": "Collect"), ~s("name": Collect))
    assert {:error, [%{line: ^line, message: said}]} = Code.from_code(word, document, %{})
    assert said =~ "not JSON from here on"
    refute said =~ "Line"

    cut = binary_part(text, 0, div(byte_size(text), 2))
    assert {:error, [%{message: short}]} = Code.from_code(cut, document, %{})
    assert short =~ "ends before it is closed"
  end

  test "a step type that is not installed names the step, on the line of its id" do
    document = document(@draft)
    text = document |> Code.code(%{}) |> edit(~s("type": "delay"), ~s("type": "nope"))

    line =
      text
      |> String.split("\n")
      |> Enum.find_index(&(unmarked(&1) =~ ~s("id": "wait")))
      |> Kernel.+(1)

    assert {:error, [%{message: message, line: ^line, target: {:node, "wait"}}]} =
             Code.from_code(text, document, %{})

    assert unmarked(message) =~ ~s(Step "Wait")
    assert unmarked(message) =~ "not installed"
  end

  test "settings the text changed build with the step type, unchanged ones are not checked again" do
    document = document(@draft)
    text = Code.code(document, %{})

    bad =
      edit(
        text,
        ~s("url": "https://example.com"),
        ~s("method": "FETCH", "url": "https://example.com")
      )

    assert {:error, [%{message: message, target: {:node, "fetch"}}]} =
             Code.from_code(bad, document, %{})

    assert unmarked(message) =~ ~s(Step "Fetch the page")
  end

  test "a wrong key of a step is named on its own line, a step's other mistakes on its id's" do
    document = document(@draft)
    text = Code.code(document, %{})

    bad =
      text
      |> Jason.decode!()
      |> update_in(["steps", Access.at(0)], fn step ->
        step |> Map.put("sandbox", %{"mode" => "nope"}) |> put_in(["settings", "sandbox"], "own")
      end)
      |> Jason.encode!(pretty: true)

    assert {:error, [%{line: line, target: {:node, "fetch"}}]} =
             Code.from_code(bad, document, %{})

    lines = String.split(bad, "\n")
    assert Enum.at(lines, line - 1) =~ ~s("sandbox": {)
  end

  test "a shape error names its part and its line" do
    document = document(@draft)
    text = document |> Code.code(%{}) |> edit(~s("key": "decide"), ~s("key": "Decide Now"))

    assert {:error, found} = Code.from_code(text, document, %{})

    assert Enum.any?(
             found,
             &match?(%{target: {:container, _}, line: line} when is_integer(line), &1)
           )
  end

  test "a pipe back to an earlier group without a cap is refused with the loop rule" do
    draft = %{
      @draft
      | "pipes" => [
          %{"from" => "collect", "to" => "decide"},
          %{"from" => "decide", "to" => "collect"}
        ],
        "metadata" => %{"placed" => true, "pipe_ids" => ["p1", "back"]}
    }

    document = document(Map.update!(draft, "pipes", fn [first | _] -> [first] end))
    text = Code.code(document(draft), %{})

    assert {:error, [%{message: message, target: {:edge, edge}}]} =
             Code.from_code(text, document, %{})

    assert edge in ["p1", "back"]
    assert message =~ "no cap"
  end

  test "the loop with no cap is named on the pipe the text added, not the ring's first" do
    draft = %{
      @draft
      | "groups" =>
          @draft["groups"] ++ [%{"key" => "last", "name" => "Last", "x" => 760, "y" => 40}],
        "steps" =>
          @draft["steps"] ++
            [%{"id" => "rest", "group" => "last", "type" => "delay", "name" => "Rest"}],
        "pipes" => [
          %{"from" => "collect", "to" => "decide"},
          %{"from" => "decide", "to" => "last"}
        ],
        "metadata" => %{"placed" => true, "pipe_ids" => ["p1", "p2"]}
    }

    document = document(draft)
    {:ok, data} = document |> Code.code(%{}) |> Jason.decode()
    data = Map.update!(data, "pipes", &(&1 ++ [%{"from" => "last", "to" => "collect"}]))
    text = Jason.encode!(data, pretty: true)

    assert {:error, [%{message: message, target: {:edge, "p3"}}]} =
             Code.from_code(text, document, %{})

    assert unmarked(message) =~ "Pipe 3"
    assert unmarked(message) =~ "from 2 to #{MishkaAutomation.Settings.Defaults.loop_ceiling()}"
  end

  test "a loop's cap outside its range says the range in a sentence" do
    document = document(@draft)
    text = Code.code(document, %{})

    for cap <- [0, 99_999] do
      assert {:error, [%{message: message, target: {:edge, _loop}}]} =
               Code.from_code(
                 edit(text, ~s("max_visits": 2), ~s("max_visits": #{cap})),
                 document,
                 %{}
               )

      assert unmarked(message) =~
               "Pipe 2: A loop runs its group from 2 to #{MishkaAutomation.Settings.Defaults.loop_ceiling()} times, the first run counted: 4 means 4 runs."

      refute unmarked(message) =~ "max_visits field"
    end
  end

  test "a step the text adds is one the person's library offers, as a paste would be" do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    ctx = %{actor: admin, site_id: site.id}
    document = document(@draft)
    {:ok, data} = document |> Code.code(%{}) |> Jason.decode()

    added =
      Map.update!(
        data,
        "steps",
        &(&1 ++ [%{"id" => "pause", "group" => "decide", "type" => "delay", "name" => "Pause"}])
      )

    text = Jason.encode!(added, pretty: true)

    assert {:ok, _document} = Code.from_code(text, document, ctx)

    MishkaAutomation.turn_step_type_off!("delay", "No waiting here",
      actor: admin,
      tenant: site.id
    )

    assert {:error, [%{message: message, target: {:node, "pause"}, line: line}]} =
             Code.from_code(text, document, ctx)

    assert message =~ "cannot be added here"
    assert is_integer(line)

    assert {:error, [%{target: {:node, "pause"}}]} = Code.from_code(text, document, %{})
    assert {:ok, _same} = Code.from_code(Code.code(document, %{}), document, ctx)
  end

  test "a group the text gives no place goes to the right of the others" do
    document = document(@draft)
    {:ok, data} = document |> Code.code(%{}) |> Jason.decode()

    data =
      Map.update!(data, "groups", &(&1 ++ [%{"key" => "after", "name" => "After"}]))

    assert {:ok, read} = Code.from_code(Jason.encode!(data), document, %{})
    assert %{x: x, y: 40} = Enum.find(read.containers, &(&1.id == "after"))
    assert x > 400
  end

  describe "what the code says and the canvas does not take over" do
    test "the workflow's level stays as it is, and the rest of the text is applied" do
      document = @draft |> Map.put("limits", %{"level" => 2}) |> document()

      text =
        document
        |> Code.code(%{})
        |> edit(~s("limits": {), ~s("limits": {"level": 3, ))
        |> edit(~s("Fetch the page"), ~s("Fetch it"))

      assert {:ok, read} = Code.from_code(text, document, %{})
      draft = Document.to_draft(read)
      refute Map.has_key?(draft["limits"], "level")
      assert "Fetch it" in Enum.map(draft["steps"], & &1["name"])

      assert_received {:kind_flash, :info, said}

      assert unmarked(said) ==
               ~s("limits.level" is not taken over: a level is raised and lowered on the workflow's Trust tab, never in the code.)
    end

    test "each key another place writes is said with its step or group and why" do
      document = document(@draft)

      draft =
        document
        |> Document.to_draft()
        |> update_in(["steps", Access.at(0)], fn step ->
          Map.merge(step, %{
            "level" => 1,
            "position" => %{"x" => 1, "y" => 2}
          })
        end)
        |> put_in(["groups", Access.at(0), "place"], 3)

      assert {:ok, read} = Code.from_code(Jason.encode!(draft), document, %{})
      assert Document.to_draft(read) == Document.to_draft(document)

      assert_received {:kind_flash, :info, said}
      said = unmarked(said)
      assert said =~ ~s("level" of "Fetch the page" is not taken over: a step has the level)
      assert said =~ ~s("position" of "Fetch the page")
    end

    test "what a step says of itself is taken over, and a text only ever makes it stricter" do
      own = %{"effect" => "outside", "publishes" => true, "risk_class" => "payments"}
      told = put_in(@draft, ["steps", Access.at(0)], Map.merge(hd(@draft["steps"]), own))
      id = hd(@draft["steps"])["id"]
      step = fn read -> read |> Document.to_draft() |> Map.fetch!("steps") |> hd() end

      # From its text alone, as in another workflow, and back over itself.
      for document <- [document(@draft), document(told)] do
        assert {:ok, read} = told |> document() |> Code.code(%{}) |> Code.from_code(document, %{})
        assert Map.take(step.(read), Map.keys(own)) == own
      end

      refute_received {:kind_flash, :info, _said}

      # Left out or less: the step keeps its own, and the page says so.
      less = Map.merge(own, %{"effect" => "undoable", "publishes" => nil, "risk_class" => nil})

      text =
        Jason.encode!(
          put_in(told, ["steps", Access.at(0)], Map.merge(step.(document(told)), less))
        )

      assert {:ok, read} = Code.from_code(text, document(told), %{})
      assert Map.take(step.(read), Map.keys(own)) == own
      assert_received {:kind_flash, :info, said}
      said = unmarked(said)

      assert said =~
               ~s("effect" of "#{step.(read)["name"]}" stays outside: the code only ever makes)

      assert said =~ ~s("risk_class" of)

      # One step's code: stricter is written, less is refused on its line.
      {:ok, text} = Code.part_code({:node, id}, document(told), %{})
      more = text |> Jason.decode!() |> Map.put("effect", "permanent") |> Jason.encode!()
      assert {:ok, [op]} = Code.from_part_code({:node, id}, more, document(told), %{})
      assert %{"path" => ["effect"], "value" => "permanent"} = op
      none = text |> Jason.decode!() |> Map.delete("effect") |> Jason.encode!()

      assert {:error, [%{message: message}]} =
               Code.from_part_code({:node, id}, none, document(told), %{})

      assert unmarked(message) =~ "stays outside"
    end

    test "every key of one part's code is written on the canvas or refused on its line" do
      document = document(@draft)
      [%{id: go_on} | _loop] = document.edges

      for {target, keys} <- [
            {{:node, "fetch"},
             %{
               "sandbox" => %{"mode" => "run"},
               "fallback" => "wait",
               "review" => "before",
               "retry" => %{"max_attempts" => 2},
               "note" => "Once"
             }},
            {{:container, "collect"}, %{"note" => "First", "x" => 60, "y" => 80}},
            {{:edge, go_on}, %{"label" => "Next"}}
          ] do
        {:ok, text} = Code.part_code(target, document, %{})
        changed = text |> Jason.decode!() |> Map.merge(keys)
        assert {:ok, ops} = Code.from_part_code(target, Jason.encode!(changed), document, %{})
        assert Map.take(made(document, ops, target), Map.keys(keys)) == keys
      end

      for {target, key, value, why} <- [
            {{:container, "collect"}, "level", 1, "set on its Group tab"},
            {{:container, "collect"}, "place", 2, "only a group inside another group"},
            {{:edge, go_on}, "kind", "error", "picked on its Pipe tab"}
          ] do
        {:ok, text} = Code.part_code(target, document, %{})
        changed = text |> Jason.decode!() |> Map.put(key, value) |> Jason.encode!(pretty: true)
        assert {:error, [found]} = Code.from_part_code(target, changed, document, %{})
        assert unmarked(found.message) =~ why
        assert changed |> String.split("\n") |> Enum.at(found.line - 1) =~ ~s("#{key}")
      end
    end

    defp made(document, ops, target) do
      {:ok, graph} = Graph.builder(document)

      graph =
        Enum.reduce(ops, graph, fn params, graph ->
          {:ok, op} = Graph.Op.build(params)
          {:ok, graph} = Graph.Op.apply_to(op, graph)
          graph
        end)

      {:ok, text} = Code.part_code(target, Graph.dump(graph), %{})
      Jason.decode!(text)
    end
  end

  describe "one part's code" do
    test "a step's code changes only that step, in the fewest ops" do
      document = document(@draft)
      assert {:ok, text} = Code.part_code({:node, "fetch"}, document, %{})
      refute text =~ ~s("group")

      changed =
        text
        |> edit(~s("Fetch the page"), ~s("Fetch it"))
        |> Jason.decode!()
        |> Map.put("timeout_seconds", 60)
        |> Jason.encode!()

      assert {:ok, ops} = Code.from_part_code({:node, "fetch"}, changed, document, %{})

      assert [
               %{"kind" => "rename", "id" => "fetch", "label" => "Fetch it"},
               %{"kind" => "set_data", "path" => ["timeout_seconds"], "value" => 60}
             ] = ops
    end

    test "a step keeps its id and its type" do
      document = document(@draft)
      {:ok, text} = Code.part_code({:node, "fetch"}, document, %{})

      assert {:error, [%{message: message}]} =
               Code.from_part_code(
                 {:node, "fetch"},
                 edit(text, ~s("fetch"), ~s("other")),
                 document,
                 %{}
               )

      assert message =~ "id"
    end

    test "a pipe's code sets the edge and its data" do
      document = document(@draft)
      [_first, %{id: loop}] = document.edges
      {:ok, text} = Code.part_code({:edge, loop}, document, %{})
      changed = edit(text, ~s("max_visits": 2), ~s("max_visits": 3))

      assert {:ok,
              [
                %{
                  "kind" => "set_edge",
                  "item" => %{"max_visits" => 3, "label" => "Redo, at most 3 runs"}
                }
              ]} =
               Code.from_part_code({:edge, loop}, changed, document, %{})
    end

    test "what a loop does at its cap, changed in its code, is in its words too" do
      document = document(@draft)
      [_first, %{id: loop}] = document.edges
      {:ok, text} = Code.part_code({:edge, loop}, document, %{})
      changed = edit(text, ~s("max_visits": 2), ~s("max_visits": 2, "at_cap": "fail"))

      assert {:ok, [%{"kind" => "set_edge", "item" => %{"label" => label}}, at_cap]} =
               Code.from_part_code({:edge, loop}, changed, document, %{})

      assert unmarked(label) == "Redo, at most 2 runs, then fails"
      assert %{"kind" => "set_data", "path" => ["at_cap"], "value" => "fail"} = at_cap
    end

    test "each trigger node's code is its own start in triggers, its key and group kept" do
      first = @draft["groups"] |> hd() |> Map.fetch!("key")

      draft =
        Map.put(@draft, "triggers", [
          %{"type" => "manual"},
          %{"type" => "manual", "key" => "trigger_2", "group" => first}
        ])

      document = document(draft)

      assert {:ok, main} = Code.part_code({:node, "trigger"}, document, %{})
      assert Jason.decode!(main) == %{"type" => "manual"}

      assert {:ok, text} = Code.part_code({:node, "trigger_2"}, document, %{})
      assert %{"key" => "trigger_2", "group" => ^first} = Jason.decode!(text)

      changed =
        text
        |> Jason.decode!()
        |> Map.merge(%{"type" => "signal", "settings" => %{"name" => "refund"}})
        |> Jason.encode!()

      assert {:ok, [%{"kind" => "set_data", "id" => "trigger_2", "path" => ["trigger"]}]} =
               Code.from_part_code({:node, "trigger_2"}, changed, document, %{})

      moved = text |> Jason.decode!() |> Map.put("group", "elsewhere") |> Jason.encode!()

      assert {:error, [%{message: message}]} =
               Code.from_part_code({:node, "trigger_2"}, moved, document, %{})

      assert message =~ "group"
    end

    test "a part that is not there has no code" do
      assert :none = Code.part_code({:node, "gone"}, document(@draft), %{})
    end
  end
end
