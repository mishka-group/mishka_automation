# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.HubMcpOpen do
  @moduledoc """
  What an MCP open to anyone (`MishkaAutomation.HubMcp`, `access: :open`, #188 stage 7, ADR 0024)
  must be, each refusal one plain sentence:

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
    * opening it needs a why (`why`, a loosening, kept on the activity log).

  An MCP that is not open passes untouched.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.Hub.{Group, Open, OpenLimits}
  alias MishkaAutomation.{HubMcp, HubMcpPerson}

  @impl true
  def validate(changeset, _opts, _context) do
    case Changeset.get_attribute(changeset, :access) do
      :open -> open(changeset, site_id(changeset))
      _other -> :ok
    end
  end

  defp site_id(changeset),
    do:
      Changeset.get_attribute(changeset, :site_id) || changeset.tenant ||
        (changeset.data && changeset.data.site_id)

  defp open(changeset, site_id) do
    tools = changeset |> Changeset.get_attribute(:tools) |> List.wrap() |> Enum.uniq()

    with :ok <- not_closed(site_id),
         :ok <- why(changeset),
         :ok <- reads_only(changeset),
         :ok <- counted(tools),
         :ok <- no_people(changeset, site_id),
         :ok <- limits(changeset, site_id) do
      anyone(changeset, tools, site_id)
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

  defp anyone(_changeset, tools, site_id) do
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
