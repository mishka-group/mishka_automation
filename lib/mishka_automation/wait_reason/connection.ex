# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.WaitReason.Connection do
  @moduledoc """
  The core's wait reason `connection` (#357, ADR 0063): the other side refuses a connection, and the
  workflow keeps its starts waiting instead of skipping them (`while_refused`,
  `MishkaAutomation.Resources.Fragments.WorkflowSkips`).

  No step declares it: whether a refused connection holds a start is the workflow's own choice, and
  begins at its own number of refusals, so `MishkaAutomation.Connection.Skips.needs/1` names it from the
  workflow's row, and a run under way meets the refusal at its step as before. Its name is the
  connection's id. It is missing while the connection skips or holds starts (its `skipping_since`), and
  back when `MishkaAutomation.Connection.Skips.cleared/1` clears that. One query, asked only for a
  workflow that waits.
  """

  use MishkaAutomation.WaitReason,
    key: "connection",
    label: "A connection is refused",
    summary: "A start waits until the other side takes the connection's secret again."

  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.Connection
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @settings ["admin:dashboard:automation:settings", "admin:api:automation:settings"]

  @impl MishkaAutomation.WaitReason
  def needs(_step), do: []

  @impl MishkaAutomation.WaitReason
  def missing(names, site_id) do
    ids = Enum.filter(names, &match?({:ok, _id}, Ecto.UUID.cast(&1)))

    Connection
    |> Ash.Query.filter(id in ^ids and not is_nil(skipping_since))
    |> Ash.Query.select([:id, :site_id, :name, :slug, :skipping_since])
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Map.new(&{&1.id, &1})
  end

  @impl MishkaAutomation.WaitReason
  def short(_id, %{name: name}),
    do:
      plain("default", gettext_noop(~s(the connection "{$name}" is refused)),
        name: to_string(name)
      )

  @impl MishkaAutomation.WaitReason
  def said(held, %{viewer: viewer}) do
    may? = not is_nil(viewer) and AccessPermissions.beyond(viewer, @settings) != @settings

    for {id, connection} <- held do
      %{
        what: short(id, connection),
        since: connection.skipping_since,
        next:
          gettext(
            "What waits goes on when a test of the connection passes or it gets a new secret. It is also tried every {$count} minutes.",
            count: Connection.Skips.try_every_minutes()
          ),
        may: may?,
        who:
          if(not may?,
            do: gettext("Someone with the Settings of Automation can give it a new secret.")
          ),
        link: Routes.connection_path(connection, site: true),
        open: gettext("Open the connection")
      }
    end
  end
end
