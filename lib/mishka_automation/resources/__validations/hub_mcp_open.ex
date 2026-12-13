# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.HubMcpOpen do
  @moduledoc """
  What an MCP open to anyone (`MishkaAutomation.HubMcp`, `access: :open`, #188 stage 7, ADR 0024)
  must be, each refusal one plain sentence:

    * its site is on the master's list of sites opened to MCPs without sign-in
      (`MishkaAutomation.Hub.Open.site?/1`);
    * every picked tool is a tool of the hub open to anyone (`MishkaAutomation.Hub.Tool`'s
      `open_to: :anyone`), and the hub's rules leave it alone for nobody on that site
      (`MishkaAutomation.Hub.Rules.verdict/4`: Ask first, a person's or Never refuse it);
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
  alias MishkaAutomation.Hub.{Catalog, Group, Open, OpenLimits, Rules}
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

    with :ok <- site_opened(site_id),
         :ok <- why(changeset),
         :ok <- reads_only(changeset),
         :ok <- counted(tools),
         :ok <- no_people(changeset, site_id),
         :ok <- limits(changeset, site_id) do
      anyone(changeset, tools, site_id)
    end
  end

  defp site_opened(site_id) do
    case Open.site?(site_id) do
      true ->
        :ok

      false ->
        {:error,
         field: :access,
         message: gettext("A master has not opened this site to MCPs without sign-in.")}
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

  defp anyone(changeset, tools, site_id) do
    group = %Group{
      key: Changeset.get_attribute(changeset, :key) || "open",
      label: "open",
      access: :open,
      open_to: :anyone,
      holds: :picked,
      tools: tools,
      reads_only: true,
      mcp_id: Ash.UUID.generate()
    }

    nobody = Open.caller(site_id, group)
    set = Rules.of(site_id)
    known = Map.new(Catalog.tools(), &{&1.name, &1})

    case Enum.reject(tools, &alone?(Map.get(known, &1), set, nobody, group)) do
      [] ->
        :ok

      [first | _rest] ->
        {:error,
         field: :tools,
         message:
           gettext(
             "{$tool} is not open to anyone here: its extension did not open it, or a rule asks a person for it.",
             tool: first
           )}
    end
  end

  defp alone?(%{open_to: :anyone} = tool, set, nobody, group),
    do: Rules.verdict(set, tool, nobody, group).cap == :alone

  defp alone?(_tool, _set, _nobody, _group), do: false
end
