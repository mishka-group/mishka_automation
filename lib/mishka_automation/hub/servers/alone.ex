# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Servers.Alone do
  @moduledoc """
  The tools of an outside server a site let run alone, when its server changes them (ADR 0046). The
  choice stands on a mark of the tool as the person saw it
  (`MishkaAutomation.Settings.StandIns.tools_alone/1`); once the server's tool is another, it asks
  first until a person chooses again (`MishkaAutomation.Settings.StandIns.policy_of/2`).

    * `mark/1` gives a tool that runs alone with no mark the one of the tool as the row lists it. It
      reads the settings' memory and writes only when one has none.
    * `tell/2` tells whoever may change what a tool does, in their bell, that tools a live workflow
      uses ask first again: one notice for one change of the server, and none for a tool that asked
      first already. The person who let one run alone is told as well, a master too, while they may still
      manage the hub. It reads nothing when the server's address and tools are the same, one query
      when a choice no longer holds, and two more for who made it. A switch on the CMS's Settings page turns it off
      (`MishkaAutomation.Hooks.NoticeSettings`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.Hub.Servers
  alias MishkaAutomation.Hub.Servers.ReadClaim
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.{ToolChange, Workflow}
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Accounts.User
  alias MishkaCmsCore.Notify

  @type_name "automation:tool:changed"
  @named 3

  @doc "The notice's type, as the notice settings list it."
  @spec type() :: String.t()
  def type, do: @type_name

  @doc "Keeps the mark of each tool of `server` that runs alone and has none."
  @spec mark(struct()) :: :ok
  def mark(%{site_id: site_id, prefix: prefix, tools: tools} = server) do
    marked = StandIns.tools_alone(site_id)

    case for {name, :alone} <- StandIns.tool_policies(site_id),
             String.starts_with?(name, Servers.tools_start(prefix)),
             not is_map_key(marked, name),
             do: name do
      [] ->
        :ok

      unmarked ->
        marks =
          for %{"name" => remote} = definition <- tools || [],
              name = Servers.tool_name(prefix, remote),
              name in unmarked,
              do: {name, ReadClaim.mark(server, definition)}

        # Two tools of one name: the first is the one the hub offers.
        StandIns.mark_alone(site_id, marks |> Enum.reverse() |> Map.new())
    end
  end

  @doc "Tells of the tools that ran alone as `before` listed them and ask first as `server` does."
  @spec tell(struct(), struct()) :: :ok
  def tell(before, server) do
    with true <- other?(before, server),
         [_one | _more] = names <- changed(before, server),
         [_live | _others] = workflows <- live(names, server.site_id) do
      deliver(server, Enum.filter(names, &used?(&1, workflows)), length(workflows))
    end

    :ok
  end

  defp other?(before, server),
    do:
      is_nil(server.removed_at) and
        (before.tools != server.tools or before.url != server.url or before.kind != server.kind)

  defp changed(before, server) do
    policies = StandIns.tool_policies(server.site_id)
    ran = for tool <- Servers.hub_tools(before), alone?(tool, policies), do: tool.name

    for tool <- Servers.hub_tools(server),
        tool.name in ran and not alone?(tool, policies),
        do: tool.name
  end

  defp alone?(tool, policies), do: policies[tool.name] == :alone and same?(tool.claim)

  defp same?(%ReadClaim{alone_changed: changed}), do: changed == []

  defp live(names, site_id) do
    Workflow
    |> Ash.Query.filter(state == :active and fragment("? && ?", live_tools, ^names))
    |> Ash.Query.select([:id, :live_tools])
    |> Ash.read!(tenant: site_id, authorize?: false, page: false)
  end

  defp used?(name, workflows), do: Enum.any?(workflows, &(name in &1.live_tools))

  defp deliver(server, [first | _more] = names, workflows) do
    Notify.deliver(
      %{
        type: @type_name,
        title: gettext_noop("A tool changed and asks first again"),
        body: body(server, names, workflows),
        icon: "hero-wrench-screwdriver",
        severity: :warn,
        link: Routes.tool_path(first, "policy", server.site_id),
        source: "mishka_automation",
        metadata: %{"server_id" => server.id, "tools" => names}
      },
      tenant_permissions: ToolChange.writers(),
      users: choosers(names, server.site_id),
      site_id: server.site_id
    )
  end

  # Who let one of the tools run alone, but for those told by their right: a notice to two audiences
  # would reach one person twice.
  defp choosers(names, site_id) do
    ids =
      ToolChange
      |> Ash.Query.filter(tool in ^names and kind == :policy)
      |> Ash.Query.distinct([:tool])
      |> Ash.Query.distinct_sort(at: :desc)
      |> Ash.Query.select([:by_id, :to])
      |> Ash.read!(tenant: site_id, authorize?: false)
      |> Enum.flat_map(&if(&1.to == "alone" and &1.by_id, do: [&1.by_id], else: []))

    for user <- people(ids), told_as_chooser?(user, site_id), do: user.id
  end

  defp people([]), do: []

  defp people(ids) do
    User
    |> Ash.Query.filter(id in ^ids)
    |> Ash.Query.load(permissions: [:name])
    |> Ash.read!(authorize?: false)
  end

  defp told_as_chooser?(%{site_id: nil}, _site_id), do: true

  defp told_as_chooser?(user, site_id),
    do:
      user.site_id == site_id and holds?(user, ToolChange.managers()) and
        not holds?(user, ToolChange.writers())

  defp holds?(user, names), do: AccessPermissions.match?(user, %{}, permissions: names)

  defp body(server, names, workflows),
    do:
      plain(
        "default",
        gettext_noop(
          "The outside server {$server} changed tools this site let run alone: {$tools}. Each asks a person before a call until somebody chooses again. Live workflows that use them: {$workflows}."
        ),
        server: server.name,
        tools: named(names),
        workflows: workflows
      )

  defp named(names) do
    shown = names |> Enum.take(@named) |> Enum.join(", ")
    if length(names) > @named, do: shown <> ", …", else: shown
  end
end
