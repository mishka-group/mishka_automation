# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.StepSearchTest do
  @moduledoc """
  What an agent may build from (`MishkaAutomation.Builder.StepSearch`, the hub's
  `workflows.step_types`): found by words, ten a page, with the fields the canvas draws and what a
  later step may read, only what the site and the person may use, and small enough to be read.
  """
  use MishkaAutomation.Test.Case, async: true

  alias MishkaAutomation.Builder.StepSearch
  alias MishkaAutomation.StepType
  alias MishkaAutomation.Workflow

  setup :automation_site

  defp search(ctx, words, page \\ 1),
    do: StepSearch.search(words, page, %{site_id: ctx.site.id, actor: ctx.admin})

  defp type(found, key), do: Enum.find(found.step_types, &(&1.type == key))
  defp field(%{settings: settings}, name), do: Enum.find(settings, &(&1.name == name))

  test "a step type says its fields, what it gives and the outcomes a pipe may follow", ctx do
    found = search(ctx, "ask a person to approve")
    assert %{waits: true, outcomes: outcomes, gives: [_ | _]} = approval = type(found, "approval")
    assert "approved" in outcomes
    assert %{help: help} = field(approval, "answered_by")
    assert help =~ "user:"

    http = ctx |> search("web address") |> type("http")
    assert %{needed: true, label: label} = field(http, "url")
    assert label != ""
    assert %{choices: methods} = field(http, "method")
    assert "POST" in methods
  end

  test "the words find the step made for the work, whatever their number", ctx do
    for {words, wanted} <- [
          {"write a summary", "ai.generate"},
          {"approve", "approval"},
          {"loop until condition checks", "condition"}
        ] do
      found = search(ctx, words)
      assert type(found, wanted), "#{words}: #{inspect(Enum.map(found.step_types, & &1.type))}"
    end
  end

  test "the words people ask by find a step whose own words are others", ctx do
    for words <- [
          "every Wednesday go through the comments, send me the list in one message",
          "check a web address each morning and let me know"
        ] do
      %{step_types: found} = search(ctx, words)
      assert "cms.notify" in Enum.map(found, & &1.type), words
    end
  end

  test "an outcome that means the step did not go well is told as one a failure pipe follows",
       ctx do
    assert %{outcomes: outcomes, failures: ["unhealthy"]} =
             ctx |> search("check a web address") |> type("health_check")

    assert "unhealthy" in outcomes and "healthy" in outcomes
    refute Map.has_key?(ctx |> search("write a log") |> type("flow.log"), :failures)
  end

  test "a type named by its key comes first, with the settings few set", ctx do
    assert %{also: also} = ctx |> search("write a summary") |> type("ai.generate")
    assert "effort" in also

    assert %{step_types: [first, second | _]} = search(ctx, "ai.generate cms.notify")
    assert Enum.sort([first.type, second.type]) == ["ai.generate", "cms.notify"]
    assert field(Enum.find([first, second], &(&1.type == "ai.generate")), "effort")
  end

  test "ten a page, every key named on each, the starts on the first", ctx do
    first = search(ctx, nil)
    last = search(ctx, nil, first.pages)

    assert first.total == length(first.every)
    assert length(first.step_types ++ first.left_out) == 10
    assert first.pages == ceil(first.total / 10)
    assert last.step_types != [] and last.starts == []
    assert MapSet.disjoint?(MapSet.new(first.step_types), MapSet.new(last.step_types))

    assert %{settings: [_ | _] = settings} = Enum.find(first.starts, &(&1.type == "schedule"))
    assert Enum.any?(settings, &(&1.name == "cron"))
    assert %{total: 0, step_types: []} = search(ctx, "zzzqqq")
  end

  test "a CMS tool is one of the few the words fit, with what it takes", ctx do
    call = ctx |> search("upload a picture to the media library") |> type("cms.tool_call")
    assert %{choices: [first | _others] = tools} = field(call, "tool")
    assert length(tools) in 1..6
    assert %{value: "runtime:media:" <> _action, changes: _effect, takes: _more} = first
  end

  test "a CMS tool that reads says what each record of it holds, one that changes does not",
       ctx do
    tools =
      for words <- ["list the media library", "upload a picture to the media library"],
          %{choices: found} <- [ctx |> search(words) |> type("cms.tool_call") |> field("tool")],
          tool <- found,
          do: tool

    assert [%{records_hold: [_one | _more] = fields} | _] =
             Enum.filter(tools, &(&1.changes == :none))

    assert "id" in fields
    refute Enum.any?(tools, &(&1.changes != :none and is_map_key(&1, :records_hold)))
  end

  test "a form of a page is an event to start on, whatever word it is asked by, with what it hands",
       ctx do
    for words <- ["contact form message received", "form submission", "when a form is sent"] do
      start = Enum.find(search(ctx, words).starts, &(&1.type == "event"))
      assert %{choices: events, choices_in_all: all} = field(start, "event")
      assert %{value: "page:form:submitted", hands: ["values", "form", "page"]} = hd(events)
      assert length(events) <= 20 and all > 100
    end
  end

  test "a start says how its condition is written and what a person started by hand gives", ctx do
    %{starts: starts} = search(ctx, "ask a person for an address")
    start = &Enum.find(starts, fn start -> start.type == &1 end)

    assert %{help: help} = field(start.("event"), "only_when")
    assert help =~ ~s(is "en")
    assert %{gives: [%{name: "<field>", doc: doc}]} = start.("manual")
    assert doc =~ "set_inputs"

    assert %{gives: gives} = ctx |> search("question") |> type("question")
    assert "<field>" in Enum.map(gives, & &1.name)
  end

  test "of a record's events the ones for any way it is made come first", ctx do
    start =
      ctx
      |> search("a file is added to the media library")
      |> Map.get(:starts)
      |> Enum.find(&(&1.type == "event"))

    assert %{choices: events} = field(start, "event")
    first = events |> Enum.take(4) |> Enum.map(& &1.value)
    assert "cms_core:media:any_create" in first
    refute "cms_core:media:after_create" in first

    media = for %{value: "cms_core:media:" <> _action} = event <- events, do: event

    assert [%{"type" => "images, videos, audio, documents", "format" => format}] =
             for(%{fields_hold: words} <- media, do: words)

    assert format =~ "pdf"
  end

  test "an answer is small enough to be read", ctx do
    long =
      "when file added media library wait hour tell name notify web page write blog post publish"

    for words <- [nil, "every monday collect the new posts summary send email approve", long] do
      found = search(ctx, words)
      assert found |> JSON.encode!() |> byte_size() < 20_000
      assert length(found.step_types ++ found.left_out) == min(10, found.total)
      assert found.step_types != []
    end
  end

  test "the hub's action answers a person of the site, and nobody of another", ctx do
    ask = fn actor, tenant ->
      Workflow
      |> Ash.ActionInput.for_action(:read_step_types, %{words: "approve"},
        actor: actor,
        tenant: tenant
      )
      |> Ash.run_action()
    end

    assert {:ok, %{step_types: [_ | _]}} = ask.(ctx.admin, ctx.site.id)

    %{site: other} = automation_site(%{})
    assert {:error, %Ash.Error.Forbidden{}} = ask.(ctx.admin, other.id)
  end

  test "a script is not offered to a person who may not write one", ctx do
    reader = %{site_id: ctx.site.id, actor: nil}
    refute StepType.Script.info().key in StepSearch.search(nil, 1, reader).every
  end
end
