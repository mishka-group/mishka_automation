# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.HubMcpTools do
  @moduledoc """
  Holds a `MishkaAutomation.HubMcp`'s `tools` to 1 to #{200} names, each in a tool's name shape
  (lower-case words joined by `:` or `.`, as `MishkaAutomation.Hub.Tool` takes them, 160 letters
  at most). Whether a name is a tool on the site now is not asked: a tool that is gone is simply
  not offered, so an MCP made before an extension is switched on keeps its picks.

  A site user may not pick a master's tool (`MishkaAutomation.Hub.Tool`'s `open_to: :master`,
  `MishkaAutomation.Hub.Catalog.master_only/0`, from memory): the picker never offers one to them
  (`MishkaAutomationWeb.Templates.ToolsPick`), and a save sent with one anyway is refused with its
  name, so a forged form saves nothing. A master may pick every tool.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Catalog
  alias MishkaCmsCore.Accounts.AdminSite

  @shape ~r/^[a-z0-9_]+([:.][a-z0-9_]+)+$/
  @longest 160

  @impl true
  def validate(changeset, _opts, context) do
    tools = changeset |> Ash.Changeset.get_attribute(:tools) |> List.wrap() |> Enum.uniq()
    most = MishkaAutomation.HubMcp.most_tools()

    cond do
      tools == [] ->
        {:error, field: :tools, message: gettext("Pick at least one tool.")}

      length(tools) > most ->
        {:error,
         field: :tools, message: gettext("An MCP holds {$most} tools at most.", most: most)}

      not Enum.all?(tools, &tool_name?/1) ->
        {:error, field: :tools, message: gettext("Each tool is named as the Library names it.")}

      true ->
        masters_only(tools, Map.get(context, :actor))
    end
  end

  defp masters_only(_tools, nil), do: :ok

  defp masters_only(tools, actor), do: actor |> AdminSite.master?() |> masters_only?(tools)

  defp masters_only?(true, _tools), do: :ok

  defp masters_only?(false, tools) do
    master = Catalog.master_only()

    case Enum.find(tools, &MapSet.member?(master, &1)) do
      nil ->
        :ok

      tool ->
        {:error, field: :tools, message: gettext("Only a master may pick {$tool}.", tool: tool)}
    end
  end

  defp tool_name?(name) when is_binary(name),
    do: byte_size(name) <= @longest and Regex.match?(@shape, name)

  defp tool_name?(_name), do: false
end
