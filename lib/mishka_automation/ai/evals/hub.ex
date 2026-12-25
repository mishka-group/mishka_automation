# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Evals.Hub do
  @moduledoc """
  The suite "MCP hub" of a site (`automation.hub`, #335): who finds which tool, and what the door says of one.
  Each example is a rule over the hub's own answer, so no model is asked and a run costs nothing. It asks the
  catalogue and the door every agent passes (`MishkaAutomation.Hub.Catalog`, `MishkaAutomation.Hub.Call`) with
  the site's own rules, and runs no tool.

  An example's `input` is

      %{"as" => "staff", "group" => "all", "read_only" => false, "words" => "start a workflow", "tool" => "runs.start"}

  `"as"` is who the client acts as: `"staff"`, somebody of the site who holds every permission of it,
  `"customer"`, one who holds none, or `"other_site"`, staff of another site. They are nobody's account: made
  for the example and kept nowhere. `"words"` is a search of the tools, `"tool"` one the door is asked about,
  and with `"arguments"` it is tried as a dry run.

  Its outcome's `data`:

    * `offered`, how many tools the client is offered, and `changing`, how many of them change something;
    * `found`, the first three tools its `words` find;
    * `door`, what the hub says of `tool`: `open`, `asks a person`, `a person only`, `hidden` or `not found`,
      and of a dry run `would run` or `refused`.

  A tool an example looks for that the site turned off gives no result: that is the site's choice.
  Its examples are shipped (`MishkaAutomation.AI.Evals.Shipped.Hub`), and an extension ships those of its own
  tools.
  """

  use MishkaAutomation.Evals.Subject,
    key: "automation.hub",
    label: "MCP hub",
    summary: "Asks the hub what a client is offered, and what the door says of a tool.",
    part: :hub,
    work: "questions",
    repeatable: true

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.AI.Evals.Small
  alias MishkaAutomation.Evals.{Baseline, Shipped}
  alias MishkaAutomation.Hub.{Call, Caller, Catalog, Rules}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaCmsCore.Accounts.{Permission, User}

  @as ~w(staff customer other_site)
  @first 3

  @impl true
  def suite,
    do: %{
      name: gettext("MCP hub"),
      proves: gettext("An agent finds the right tool, and only the tools it may use.")
    }

  @impl true
  def tools(_suite), do: :all

  @impl true
  def prepare(suite, _asked) do
    with nil <- suite |> Small.shipped() |> Baseline.broken(%{site_id: suite.site_id}),
         :ok <- Shipped.in_step(suite) do
      offered = suite.site_id |> Catalog.site_tools() |> MapSet.new(& &1.name)

      {:ok,
       %{
         state: %{site_id: suite.site_id, offered: offered},
         version: {Catalog.version(), Rules.of(suite.site_id), StandIns.tools_off(suite.site_id)}
       }}
    else
      broken when is_binary(broken) -> {:error, broken}
    end
  end

  @impl true
  def outcome(%{input: %{"words" => _words, "tool" => tool} = input}, state) do
    case MapSet.member?(state.offered, tool) do
      true -> {:ok, %{data: asked(input, state.site_id)}}
      false -> {:no_result, said(gettext_noop("{$tool} is off on this site."), tool: tool)}
    end
  end

  def outcome(%{input: input}, state), do: {:ok, %{data: asked(input, state.site_id)}}

  defp asked(input, site_id) do
    caller = caller(input, site_id)
    tools = Catalog.for(caller, caller.group)

    %{"offered" => length(tools), "changing" => Enum.count(tools, &(&1.risk != :read))}
    |> found(input["words"], caller, tools)
    |> door(input, caller)
  end

  defp found(data, nil, _caller, _tools), do: data

  defp found(data, words, caller, tools) do
    first = caller |> Catalog.find(caller.group, words, tools) |> Enum.take(@first)
    Map.put(data, "found", Enum.map(first, & &1.name))
  end

  defp door(data, %{"tool" => tool, "arguments" => arguments}, caller) when is_map(arguments),
    do: Map.put(data, "door", caller |> Call.dry_run(tool, arguments) |> tried())

  defp door(data, %{"tool" => tool}, caller),
    do: Map.put(data, "door", caller |> Catalog.verdict_of(caller.group, tool) |> stands())

  defp door(data, _no_tool, _caller), do: data

  defp tried({:ok, _would}), do: "would run"
  defp tried(_refused_or_invalid), do: "refused"

  defp stands({:ok, _tool, %{cap: :ask}}), do: "asks a person"
  defp stands({:ok, _tool, _alone}), do: "open"
  defp stands({:person, _tool, _rule}), do: "a person only"
  defp stands({:hidden, _tool, _rule}), do: "hidden"
  defp stands({:error, :not_found}), do: "not found"

  defp caller(input, site_id) do
    {:ok, caller} =
      Caller.builder(%{
        user: person(input["as"], site_id),
        site_id: site_id,
        group: input["group"],
        read_only: input["read_only"]
      })

    caller
  end

  defp person("customer", site_id), do: user(site_id, [])
  defp person("other_site", _site_id), do: user(Ecto.UUID.generate(), ["*"])
  defp person("staff", site_id), do: user(site_id, ["*"])

  defp user(site_id, names),
    do: %User{
      id: Ecto.UUID.generate(),
      site_id: site_id,
      permissions: Enum.map(names, &%Permission{name: &1})
    }

  @impl true
  def input(input, _context) do
    input =
      Map.merge(
        %{"as" => "staff", "group" => "all", "read_only" => false},
        Map.take(input, ~w(as group read_only words tool arguments))
      )

    case input do
      %{"as" => as} when as not in @as ->
        {:error, gettext("Say who asks: {$names}.", names: Enum.join(@as, ", "))}

      %{"group" => group, "read_only" => only} when is_binary(group) and is_boolean(only) ->
        {:ok, input}

      _other ->
        {:error, gettext("Name the group of tools, and whether the client only reads.")}
    end
  end

  @impl true
  def asks(%{"words" => words}), do: words
  def asks(%{"tool" => tool}), do: tool
  def asks(_offered), do: gettext("What it is offered")

  # Kept as data, so formatted with no bidi marks (`MishkaCmsCore.Localized.plain/3`).
  defp said(sentence, bindings), do: plain("default", sentence, bindings)
end
