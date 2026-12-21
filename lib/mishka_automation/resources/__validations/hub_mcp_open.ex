# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.HubMcpOpen do
  @moduledoc """
  What an MCP open to anyone (`MishkaAutomation.HubMcp`, `access: :open`, #188 stage 7, ADR 0024)
  must be, each refusal one plain sentence:

    * its tools are picked by name: no whole extension, tool group, outside server or master's
      tools (`apps`, `tool_groups`, `servers`, `master_tools`, ADR 0035);
    * its site is not on the master's list of sites closed to MCPs without sign-in
      (`MishkaAutomation.Hub.Open.closed?/1`): a site admin of the site, or a master, makes one
      on any other site (ADR 0032);
    * every picked tool is one the site offers to anyone (`MishkaAutomation.Hub.Open.offer/1`,
      the same list the New MCP picker draws): its extension opened it (`open_to: :anyone`), it
      is on there, and the hub's rules leave it alone for nobody (Ask first, a person's or Never
      hold it); a refusal names up to three of the tools it holds, and how many;
    * it reads only (`reads_only` on), holds #{50} tools at most, and has no people on its list
      (one read on an edit);
    * its two limits are within the master's ceilings (`MishkaAutomation.Hub.OpenLimits.ceilings/1`);
    * opening it needs a why (`why`, a loosening, kept on the activity log);
    * no plugin on `"hub:open_gate"` (`MishkaAutomation.Events.hub_open_gate/0`) refuses it: each
      gets `%{site_id:, actor:, key:, tools:, allowed: true, reason: nil}` and may answer
      `allowed: false` with a `reason`, the sentence the admin reads. It is asked last, only of an
      MCP every check above passed, whenever the MCP is checked (the form's checks and the save);
      the door never asks it, so a call stays free of plugins and queries. A plugin that
      raises, or plugins that cannot run, refuse it too, with a sentence that names the plugin
      (`MishkaAutomation.Helpers.Chain.run/2`).

  An MCP that is not open passes untouched.

  ## Telemetry

    * `[:mishka_cms, :automation_hub, :open, :gate_refused]` (`gate_refused_event/0`) when a plugin
      refused one, failed or could not run, with the metadata `:site_id` and `:key`.

  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.Events
  alias MishkaAutomation.Helpers.Chain
  alias MishkaAutomation.Hub.{Group, Open, OpenLimits}

  @gate_refused [:mishka_cms, :automation_hub, :open, :gate_refused]

  @doc "The telemetry event of an open MCP a plugin on `\"hub:open_gate\"` refused."
  @spec gate_refused_event() :: [atom()]
  def gate_refused_event, do: @gate_refused
  alias MishkaAutomation.{HubMcp, HubMcpPerson}

  @impl true
  def validate(changeset, _opts, context) do
    case Changeset.get_attribute(changeset, :access) do
      :open -> open(changeset, site_id(changeset), context.actor)
      _other -> :ok
    end
  end

  defp site_id(changeset),
    do:
      Changeset.get_attribute(changeset, :site_id) || changeset.tenant ||
        (changeset.data && changeset.data.site_id)

  defp open(changeset, site_id, actor) do
    tools = changeset |> Changeset.get_attribute(:tools) |> List.wrap() |> Enum.uniq()

    with :ok <- by_name(changeset),
         :ok <- not_closed(site_id),
         :ok <- why(changeset),
         :ok <- reads_only(changeset),
         :ok <- counted(tools),
         :ok <- no_people(changeset, site_id),
         :ok <- limits(changeset, site_id),
         :ok <- anyone(tools, site_id) do
      gate(changeset, tools, site_id, actor)
    end
  end

  defp gate(changeset, tools, site_id, actor) do
    key = Changeset.get_attribute(changeset, :key)
    data = %{site_id: site_id, actor: actor, key: key, tools: tools, allowed: true, reason: nil}

    case Chain.run(Events.hub_open_gate(), data) do
      %{allowed: false} = answer -> gate_refused(site_id, key, refusal(answer[:reason]))
      {:raised, plugin} -> gate_refused(site_id, key, refusal({:raised, plugin}))
      :cannot_run -> gate_refused(site_id, key, refusal(:cannot_run))
      _allowed -> :ok
    end
  end

  defp gate_refused(site_id, key, sentence) do
    :telemetry.execute(@gate_refused, %{count: 1}, %{site_id: site_id, key: key})
    {:error, field: :access, message: sentence}
  end

  defp refusal(reason) when is_binary(reason) and reason != "", do: reason

  defp refusal({:raised, plugin}),
    do: gettext("Refused: a plugin failed: {$plugin}.", plugin: inspect(plugin))

  defp refusal(:cannot_run),
    do: gettext("Refused: the checks of MCPs open to anyone cannot run now.")

  defp refusal(_none), do: gettext("This site may not have an MCP without sign-in.")

  # An open MCP's tools are each checked against what the site offers to anyone, so it is picked
  # by name only: no whole extension, group, server or master's tools (ADR 0035).
  defp by_name(changeset) do
    case MishkaAutomation.HubMcp.sections?(%{
           apps: Changeset.get_attribute(changeset, :apps),
           tool_groups: Changeset.get_attribute(changeset, :tool_groups),
           servers: Changeset.get_attribute(changeset, :servers)
         }) or Changeset.get_attribute(changeset, :master_tools) == true do
      true ->
        {:error,
         field: :apps,
         message:
           gettext(
             "An MCP open to anyone holds tools picked by name, not whole extensions, groups or servers."
           )}

      false ->
        :ok
    end
  end

  defp not_closed(site_id) do
    case Open.allowed?(site_id) do
      true ->
        :ok

      false ->
        {:error,
         field: :access, message: gettext("A master closed this site to MCPs without sign-in.")}
    end
  end

  defp why(changeset) do
    opening? = changeset.action_type == :create or changeset.data.access != :open
    why = Changeset.get_argument(changeset, :why)

    case opening? and not (is_binary(why) and String.trim(why) != "") do
      true ->
        {:error, field: :why, message: gettext("Say why this MCP may be called with no sign-in.")}

      false ->
        :ok
    end
  end

  defp reads_only(changeset) do
    case Changeset.get_attribute(changeset, :reads_only) do
      true ->
        :ok

      _off ->
        {:error,
         field: :reads_only, message: gettext("An MCP open to anyone only reads, always.")}
    end
  end

  defp counted(tools) do
    most = HubMcp.listed_at_once()

    case length(tools) <= most do
      true ->
        :ok

      false ->
        {:error,
         field: :tools,
         message: gettext("An MCP open to anyone holds {$most} tools at most.", most: most)}
    end
  end

  defp no_people(changeset, site_id) do
    given = changeset |> Changeset.get_argument(:people) |> List.wrap()

    listed? =
      changeset.action_type == :update and
        HubMcpPerson
        |> Ash.Query.filter(mcp_id == ^changeset.data.id)
        |> Ash.exists?(authorize?: false, tenant: site_id)

    case given == [] and not listed? do
      true ->
        :ok

      false ->
        {:error, field: :access, message: gettext("An MCP open to anyone has no list of people.")}
    end
  end

  defp limits(changeset, site_id) do
    ceilings = OpenLimits.ceilings(site_id)

    group = %Group{
      key: "open",
      label: "open",
      calls_a_minute: Changeset.get_attribute(changeset, :calls_a_minute),
      calls_a_minute_each: Changeset.get_attribute(changeset, :calls_a_minute_each)
    }

    cond do
      (group.calls_a_minute_each || 0) > ceilings.each_most ->
        {:error,
         field: :calls_a_minute_each,
         message:
           gettext("One address may call at most {$most} times a minute here.",
             most: ceilings.each_most
           )}

      (group.calls_a_minute || 0) > ceilings.mcp_most ->
        {:error,
         field: :calls_a_minute,
         message:
           gettext("An open MCP takes at most {$most} calls a minute here.",
             most: ceilings.mcp_most
           )}

      true ->
        :ok
    end
  end

  defp anyone(tools, site_id) do
    {offered, _held} = Open.offer(site_id)
    names = MapSet.new(offered, & &1.name)

    case Enum.reject(tools, &MapSet.member?(names, &1)) do
      [] ->
        :ok

      refused ->
        {:error,
         field: :tools,
         message:
           gettext(
             ".input {$count :number}\n.match $count\none {{{$tools} is not open to anyone here: its extension did not open it, it is off, or a rule asks a person for it.}}\n* {{{$count} tools are not open to anyone here, {$tools} among them: their extension did not open them, they are off, or a rule asks a person for them.}}",
             count: length(refused),
             tools: refused |> Enum.take(3) |> Enum.join(", ")
           )}
    end
  end
end
