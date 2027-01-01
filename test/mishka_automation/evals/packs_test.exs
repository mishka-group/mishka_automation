# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.PacksTest do
  @moduledoc """
  Packs of checks (#337): what a plugin brings and what a site adds or switches off, read together,
  and a step's line opened when it runs. Nothing a person types is run.
  """
  use MishkaAutomation.Test.Case, async: true

  doctest MishkaAutomation.Evals.Packs

  alias MishkaAutomation.{CheckPack, Scope}
  alias MishkaAutomation.Evals.Packs
  alias MishkaAutomation.Workflow.Definition

  setup :automation_site

  defp act(ctx, record, action, params),
    do: Scope.update(record, action, params, ctx.admin)

  defp act!(ctx, record, action, params \\ %{}) do
    {:ok, done} = act(ctx, record, action, params)
    done
  end

  defp make!(ctx, action, params) do
    {:ok, pack} = Scope.create(CheckPack, action, params, ctx.admin, ctx.site.id)
    pack
  end

  defp keys({checks, _off}), do: Enum.map(checks, & &1["check"])

  test "the core's packs are on by their profile, with no row", ctx do
    assert ["content", "cms", "elixir", "js"] = ctx.site.id |> Packs.all() |> Enum.map(& &1.key)

    light = keys(Packs.expand([Packs.ref("content", "light")], ctx.site.id))
    assert "text.links" in light and "text.alt_text" in light and "text.secrets" in light
    refute "text.spelling" in light

    assert "text.spelling" in keys(Packs.expand([Packs.ref("content", "standard")], ctx.site.id))
  end

  test "a pack of code opens to nothing here: its checks are asked for where the code is", ctx do
    refs = &[Packs.ref("elixir", &1), Packs.ref("content", "light")]
    assert "format" not in keys(Packs.expand(refs.("strict"), ctx.site.id))

    assert Packs.placed(refs.("light"), ctx.site.id) == ["format", "compile", "test"]
    assert ["credo", "sobelow"] -- Packs.placed(refs.("standard"), ctx.site.id) == []
    refute "dialyzer" in Packs.placed(refs.("standard"), ctx.site.id)
    assert "dialyzer" in Packs.placed(refs.("strict"), ctx.site.id)

    [%{checks: [check | _more]} = elixir] =
      for %{key: "elixir"} = pack <- Packs.all(ctx.site.id), do: pack

    assert Packs.of_code?(elixir)
    assert %{runs: :place, kind: _kind, timeout_seconds: _its_cost} = check
  end

  test "only a step with a place for code may name a pack of code" do
    given = &%{id: "ask", checks: [Packs.ref("elixir", "light")], type: &1, settings: &2}
    repository = %{"repository" => "octo-org/site"}

    assert {:ok, [_pack]} = Definition.checks(given.("agent.session", repository))

    for {type, settings} <- [{"agent.session", %{}}, {"ai.generate", repository}] do
      assert {:error, [%{message: message}]} = Definition.checks(given.(type, settings))
      assert unmarked(message) =~ "The pack Elixir checks code"
    end
  end

  test "a step with no pack costs no query, one with packs costs one", ctx do
    own = [%{"check" => "text.links"}]
    assert {{^own, []}, []} = queries(fn -> Packs.expand(own, ctx.site.id) end)

    refs = [Packs.ref("content", "light"), Packs.ref("cms", "strict") | own]
    {opened, tables} = queries(fn -> Packs.expand(refs, ctx.site.id) end)
    assert tables == ["mishka_automation_check_packs"]
    assert ["text.links", "cms.receipt" | _content] = opened |> keys() |> Enum.reverse()
  end

  test "a site adds a check to a plugin's pack, and takes it out again", ctx do
    pack = make!(ctx, :own, %{key: "content"})
    check = %{check: "rule.length", name: "Title length", options: %{path: "output", most: 60}}
    %{checks: [%{"id" => id}]} = act!(ctx, pack, :add_check, %{check: check})

    {opened, []} = Packs.expand([Packs.ref("content", "standard")], ctx.site.id)

    assert %{"name" => "Title length", "pack" => "content", "since" => "2" <> _at} =
             List.last(opened)

    assert %{checks: []} = act!(ctx, pack, :remove_check, %{check_id: id})
    assert {:error, _gone} = act(ctx, pack, :remove_check, %{check_id: id})
  end

  test "two people who add at the same time both keep theirs", ctx do
    pack = make!(ctx, :make, %{name: "House rules"})

    for most <- [10, 20] do
      check = %{check: "rule.length", options: %{path: "output", most: most}}
      act!(ctx, pack, :add_check, %{check: check})
    end

    assert %{checks: [_one, _two]} = hd(Ash.read!(CheckPack, opts(ctx)))
  end

  test "a check says which installed one it is; no command, and no judge that holds, is taken",
       ctx do
    pack = make!(ctx, :make, %{name: "House rules"})

    for {check, sentence} <- [
          {%{check: "mix test"}, "is not installed now"},
          {%{check: "text.links", cmd: "rm -r"}, "A check has no cmd."},
          {%{check: "knowledge.found_within"}, "reads an example, not a step"},
          {%{check: "rule.length", options: %{path: "output"}}, "does not say enough yet"},
          {%{check: "rule.length", options: %{path: "output", unit: "letters", most: "sixty"}},
           "\"Has at most this many letters\" does not say enough yet. It needs a number, such as 60."},
          {%{check: "pack:content"}, "A pack holds checks, not packs."},
          {%{check: "text.links", from: "never"}, "Pick from which profile"}
        ] do
      assert {:error, error} = act(ctx, pack, :add_check, %{check: check})
      assert unmarked(Exception.message(error)) =~ sentence
    end
  end

  test "the same check of two packs is asked once, counts for both and does the strictest of the two",
       ctx do
    refs =
      for {name, when_fails, most} <- [{"House rules", "note", 60}, {"Titles", "hold", 60}] do
        pack = make!(ctx, :make, %{name: name})
        rule = %{"path" => "output.title", "unit" => "letters", "most" => most}
        links = %{check: "text.links", from: "light", when_fails: when_fails}
        length = %{check: "rule.length", name: "Title", from: "light", options: rule}
        act!(ctx, pack, :add_check, %{check: links})
        act!(ctx, pack, :add_check, %{check: length})
        Packs.ref(pack.key, "light")
      end

    own = %{"check" => "text.links"}
    assert {[links, title, ^own], []} = Packs.expand(refs ++ [own], ctx.site.id)
    assert %{"check" => "text.links", "when_fails" => "hold"} = links
    assert title["name"] == "Title"
    assert [_pack, one, _other, two] = links["asked_in"]
    assert [{first, _id}, {second, _other_id}] = Enum.map([one, two], &Packs.of_entry/1)
    assert [first, second] == for(%{"check" => "pack:" <> key} <- refs, do: key)

    # With another option it is another check.
    third = make!(ctx, :make, %{name: "Short"})
    rule = %{"path" => "output.title", "unit" => "letters", "most" => 20}
    short = %{check: "rule.length", name: "Short title", from: "light", options: rule}
    act!(ctx, third, :add_check, %{check: short})
    refs = refs ++ [Packs.ref(third.key, "light")]
    assert {[_links, _title, %{"name" => "Short title"}], []} = Packs.expand(refs, ctx.site.id)
  end

  test "how many checks of a pack run says its profile, and none of a pack that is off", ctx do
    pack = make!(ctx, :make, %{name: "House rules"})
    act!(ctx, pack, :add_check, %{check: %{check: "text.links", from: "standard"}})
    act!(ctx, pack, :add_check, %{check: %{check: "text.alt_text", from: "strict"}})
    running = &Packs.running([Packs.ref(pack.key, &1)], Packs.all(ctx.site.id))

    assert [%{name: "House rules", on: 0, all: 2, profile: :light}] = running.("light")
    assert [%{on: 1, all: 2}] = running.("standard")
    assert [%{on: 2, all: 2}] = running.("strict")
    act!(ctx, pack, :switch_off, %{reason: "It moves."})
    assert [%{on: 0, all: 2}] = running.("strict")
  end

  test "a pack that is off opens to nothing and says its name", ctx do
    pack = make!(ctx, :own, %{key: "content"})
    assert %{off_reason: "It moves."} = act!(ctx, pack, :switch_off, %{reason: "It moves."})

    assert {[], [name]} = Packs.expand([Packs.ref("content", "light")], ctx.site.id)
    assert unmarked(name) == "Content"
    act!(ctx, pack, :switch_on)
    assert {[_one | _more], []} = Packs.expand([Packs.ref("content", "light")], ctx.site.id)
  end

  test "a pack that is gone leaves its line, so the step waits", ctx do
    gone = Packs.ref("made." <> Ash.UUID.generate(), "light")
    assert {[^gone], []} = Packs.expand([gone], ctx.site.id)
  end

  test "a step takes the packs that are installed, and no other", ctx do
    step = &%{id: "write", checks: [&1]}

    assert {:ok, [%{check: "pack:content"}]} =
             Definition.checks(step.(Packs.ref("content", "light")))

    assert {:error, [%{message: message}]} =
             Definition.checks(step.(Packs.ref("nobody.has", "light")))

    assert unmarked(message) =~ "is not installed now"
    assert ctx.site.id
  end

  test "a pack a workflow uses is not removed, and is once it is off its steps", ctx do
    pack = make!(ctx, :make, %{name: "House rules"})
    workflow = create_workflow!(%{project_id: ctx.project.id, draft: draft(pack.key)}, opts(ctx))

    assert Packs.used([pack.key, "content"], ctx.site.id) == %{pack.key => 1, "content" => 0}
    assert {:error, error} = Scope.destroy(pack, :destroy, ctx.admin)
    assert unmarked(Exception.message(error)) =~ "1 workflow uses this pack."

    MishkaAutomation.save_draft!(workflow, draft("content"), opts(ctx))
    assert :ok = Scope.destroy(pack, :destroy, ctx.admin)
  end

  test "a plugin's pack is neither renamed nor removed, and only a brought one is taken over",
       ctx do
    pack = make!(ctx, :own, %{key: "content"})
    assert {:error, _brought} = act(ctx, pack, :change, %{name: "Mine"})
    assert {:error, _brought} = Scope.destroy(pack, :destroy, ctx.admin)

    assert {:error, _unknown} =
             Scope.create(CheckPack, :own, %{key: "nobody.has"}, ctx.admin, ctx.site.id)
  end

  defp draft(key),
    do: %{
      "meta" => %{"name" => "Log"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [
        %{
          "id" => "log",
          "group" => "g",
          "type" => "flow.log",
          "name" => "Log",
          "settings" => %{"message" => "Done."},
          "checks" => [Packs.ref(key, "standard")]
        }
      ]
    }
end
