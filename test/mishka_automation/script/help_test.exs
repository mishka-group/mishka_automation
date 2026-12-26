# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Script.HelpTest.Weather do
  @moduledoc false
  use Lua.API, scope: "weather"

  def help, do: %{"temperature" => {"weather.temperature(city)", "Says how warm it is."}}

  deflua(temperature(city), do: "20 in " <> city)
  deflua(wind(city), do: "calm in " <> city)
end

defmodule MishkaAutomation.Script.HelpTest.AddsApi do
  @moduledoc false
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [MishkaAutomation.Script.HelpTest.Weather]}}
end

defmodule MishkaAutomation.Script.HelpTest do
  @moduledoc """
  The Builder's Lua help (#94): it lists the actions a script may call and Automation's own
  functions, the record types those actions answer, a plugin's functions while its package is on
  for the site, the six counts of a Done when expression; a search narrows it, it pages, and each
  entry has its page.
  """
  # A plugin on automation:script_api is seen by every test.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Script.Help
  alias MishkaAutomation.Settings.Installed

  setup :automation_site

  defp names(entries), do: Enum.map(entries, & &1.name)

  test "a script step's help lists the exposed actions, their records and Automation's functions",
       ctx do
    entries = Help.entries(:script, ctx.site.id)

    assert "automation.runs.list" in names(entries)
    assert "automation.workflows.list" in names(entries)
    assert "mishka_automation.run" in names(entries)
    assert ["input()", "settings()", "log(text)"] -- names(entries) == []

    log = Enum.find(entries, &(&1.name == "log(text)"))
    assert log.kind == :function
    assert log.summary =~ "log"

    action = Enum.find(entries, &(&1.name == "automation.runs.list"))
    assert action.kind == :action
    refute action.summary =~ "mishka_automation."
    assert Help.doc(action) =~ "automation.runs.list"
    assert Help.doc(action) =~ "filter"

    record = Enum.find(entries, &(&1.name == "mishka_automation.run"))
    assert Help.doc(record) =~ "mishka_automation.run"
  end

  test "a search narrows the list by name or summary, in any case", ctx do
    entries = Help.entries(:script, ctx.site.id)

    assert names(Help.search(entries, "WORKFLOWS")) == ["automation.workflows.list"]
    assert "log(text)" in names(Help.search(entries, "line"))
    assert Help.search(entries, "nothing like this") == []
    assert Help.search(entries, "  ") == entries
  end

  # The words say "Lists the site's \u2068post\u2069 records.": the marks round a value are not seen.
  test "a search finds an entry by the words it shows, typed or pasted" do
    entries = [
      %{name: "blog.posts.list", summary: "Lists the site's \u2068post\u2069 records."},
      %{name: "blog.tags.list", summary: "يعرض سجلات \u2068وسم\u2069 للموقع."}
    ]

    assert names(Help.search(entries, "site's POST records")) == ["blog.posts.list"]
    assert names(Help.search(entries, "\u2068post\u2069 records")) == ["blog.posts.list"]
    assert names(Help.search(entries, "سجلات وسم للموقع")) == ["blog.tags.list"]
  end

  test "the list pages, and a page past the end shows the last one", ctx do
    entries = Help.entries(:script, ctx.site.id) ++ Help.entries(:expression, nil)
    per = Help.per_page()

    first = Help.page(entries, 1)
    assert length(first.entries) == min(per, length(entries))
    assert first.pages == div(length(entries) + per - 1, per)

    last = Help.page(entries, 99)
    assert last.page == last.pages
    assert Help.page([], 3) == %{entries: [], page: 1, pages: 1}
  end

  test "a plugin's functions show while its package is on for the site", ctx do
    plug_in(MishkaAutomation.Events.script_api(), MishkaAutomation.Script.HelpTest.AddsApi)

    entries = Help.entries(:script, ctx.site.id)
    weather = Enum.find(entries, &(&1.name == "weather.temperature(city)"))

    assert weather.kind == :function
    assert weather.summary == "Says how warm it is."
    assert Help.doc(weather) =~ "MishkaAutomation.Script.HelpTest.Weather"

    wind = Enum.find(entries, &(&1.name == "weather.wind"))
    assert wind.summary == nil
    assert Help.doc(wind) =~ "no description"

    package = to_string(Application.get_application(MishkaAutomation.Script.HelpTest.Weather))
    MishkaCmsCore.Settings.put(Installed.off_key(), %{package => true}, site_id: ctx.site.id)

    refute "weather.temperature(city)" in names(Help.entries(:script, ctx.site.id))
  end

  test "what a script may call, by the dotted names it writes, and nothing for an expression",
       ctx do
    plug_in(MishkaAutomation.Events.script_api(), MishkaAutomation.Script.HelpTest.AddsApi)
    callable = Help.callable(:script, ctx.site.id)

    assert "log" in callable
    assert "automation.runs.list" in callable
    assert "weather.temperature" in callable
    refute Enum.any?(callable, &String.contains?(&1, "("))
    assert Help.callable(:expression, nil) == []
  end

  test "the code editor's completions are what a script writes, a plugin's functions with them",
       ctx do
    plug_in(MishkaAutomation.Events.script_api(), MishkaAutomation.Script.HelpTest.AddsApi)
    completions = Map.new(Help.completions(:script, ctx.site.id), &{&1.label, &1})

    assert %{type: "function", detail: "log(text)", info: info} = completions["log"]
    assert info =~ "step's log"
    assert completions["automation.runs.list"].type == "function"
    assert completions["weather.temperature"].info == "Says how warm it is."
    refute Map.has_key?(completions["weather.wind"], :info)
    refute Enum.any?(Map.keys(completions), &String.contains?(&1, "("))

    refute Enum.any?(
             Help.entries(:script, ctx.site.id),
             &(&1.kind == :record and completions[&1.name])
           )

    assert Enum.map(Help.completions(:loop, nil), & &1.label) == ~w(round input steps trigger run)
    assert Enum.all?(Help.completions(:expression, nil), &(&1.type == "variable"))
  end

  test "a Done when expression's help is the six counts it reads" do
    entries = Help.entries(:expression, nil)

    assert names(entries) == ~w(total needed ok refused failed open)
    assert Enum.all?(entries, &(&1.kind == :value and is_binary(&1.summary)))
    assert Help.doc(hd(entries)) =~ "total"
  end
end
