# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Control.LineFacts do
  @moduledoc """
  What a line of the Control room's log names beside its run (`MishkaAutomation.RunEvent`'s `meta`): the
  model it asked with its tokens and cost, the tool and its server, what the judges said, the card and its
  person, the connection, the coding agent, its machine and what it told of its turns and cost. `fields/1` are the fields an open line shows,
  `links/1` the page of each thing.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Run.{Log, SiteLines}
  alias MishkaAutomationWeb.Control.Trace
  alias MishkaAutomationWeb.Overview.Parts, as: OverviewParts
  alias MishkaAutomationWeb.{PersonLink, Routes}

  @typedoc "A link of a line: its words, its address and its icon."
  @type link :: {String.t(), String.t(), String.t()}

  @doc "The fields of `line`, `{name, value}`, in the order an open line shows them."
  @spec fields(map()) :: [{String.t(), String.t()}]
  def fields(%{meta: meta}) when map_size(meta) > 0,
    do: model(meta) ++ tool(meta) ++ judges(meta) ++ card(meta) ++ connection(meta) ++ agent(meta)

  def fields(_line), do: []

  defp model(%{"model" => model} = meta) do
    [
      {gettext("Model"), model},
      {gettext("Tokens in"), OverviewParts.number(Trace.tokens_in(meta))},
      {gettext("Tokens out"), OverviewParts.number(meta["tokens_out"] || 0)},
      {gettext("Cost"), Trace.line_cost(meta["cost"])}
    ]
  end

  defp model(_meta), do: []

  defp tool(%{"tool" => tool} = meta),
    do: [{gettext("Tool"), tool}, {gettext("Server"), meta["server"]}]

  defp tool(_meta), do: []

  # A judge says yes or no, never a score (ADR 0078).
  defp judges(%{"judges" => asked, "judges_passed" => passed}),
    do: [
      {gettext("Judge"), gettext("{$passed} of {$asked} said yes", passed: passed, asked: asked)}
    ]

  defp judges(_meta), do: []

  defp card(%{"wait_id" => "" <> id} = meta),
    do: [{gettext("Card"), String.slice(id, -8, 8)}, {gettext("Person"), meta["person"]}]

  defp card(_meta), do: []

  defp connection(%{"connection" => name} = meta),
    do: [
      {gettext("Connection"), name},
      {gettext("Answered with"), meta["status"] && to_string(meta["status"])}
    ]

  defp connection(_meta), do: []

  defp agent(%{"agent" => agent, "machine" => machine} = meta),
    do: [
      {gettext("Coding agent"), agent},
      {gettext("Machine"), machine},
      {gettext("It told"), SiteLines.told(meta["turns"], meta["cost"], 4)}
    ]

  defp agent(_meta), do: []

  @doc "The page of each thing `line` names, as its row shows them after its run's and its workflow's, for `viewer`: a person only by who may open them."
  @spec links(map(), map() | nil) :: [link()]
  def links(%{meta: meta} = line, viewer) do
    Enum.flat_map(meta || %{}, &named(&1, line, viewer)) ++
      of_kind(Log.source_of(line.kind), line)
  end

  defp named({"provider", "" <> slug}, %{meta: meta}, _viewer),
    do: [{meta["model"], Routes.provider_path(slug), "spark"}]

  defp named({"tool", "" <> tool}, line, _viewer),
    do: [{tool, Routes.tool_path(tool, nil, line.site_id), "plug"}]

  defp named({"server_id", "" <> id}, %{meta: meta}, _viewer),
    do: [{meta["server"], Routes.hub_server_path(id), "server"}]

  defp named({"wait_id", "" <> id}, _line, _viewer),
    do: [{gettext("The card"), Routes.decisions_path(id), "checkc"}]

  defp named({"connection_id", "" <> id}, %{meta: meta, site_id: site_id}, _viewer),
    do: [
      {meta["connection"], Routes.connection_path(%{slug: id, site_id: site_id}, site: true),
       "plug"}
    ]

  defp named({"channel", "" <> platform}, _line, _viewer),
    do: [{gettext("The page of the chat"), Routes.channel_path(platform), "chat"}]

  defp named({"task_id", "" <> id}, _line, _viewer),
    do: [{gettext("Its task"), Routes.coding_job_path(id), "code"}]

  defp named({"machine_id", "" <> id}, %{meta: meta}, _viewer),
    do: [{meta["machine"], Routes.machine_path(id), "server"}]

  defp named({"budget_id", "" <> id}, _line, _viewer),
    do: [{gettext("Trust and budgets"), Routes.trust_path(budget: id), "shield"}]

  # A person the reader may not open, and a master the line leaves unnamed, is no link.
  defp named({who, "" <> id}, %{meta: %{"person" => "" <> person} = meta}, viewer)
       when who in ["answered_by", "to_id"] and not is_map_key(meta, "unnamed") do
    case PersonLink.path(id, person, viewer) do
      nil -> []
      path -> [{person, path, "user"}]
    end
  end

  defp named(_other, _line, _viewer), do: []

  defp of_kind(:check, %{workflow_id: "" <> id}),
    do: [{gettext("Checks and learning"), Routes.findings_path(id), "shield"}]

  defp of_kind(:system, %{kind: "level_dropped"}),
    do: [{gettext("Trust and budgets"), Routes.trust_path(), "shield"}]

  defp of_kind(_source, _line), do: []
end
