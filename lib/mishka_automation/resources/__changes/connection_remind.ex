# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.ConnectionRemind do
  @moduledoc """
  "Remind me" on a connection whose secret ends soon (#72), in two steps:

    * `:remind_me` (`:master_remind_me`) keeps the reminder for the person who asks
      (`remind_to`) at `remind_at/2`: in 3 days, or the day before the secret ends when that comes
      first. A connection with no end date, or one that ended, has nothing to remind of.
    * `:remind`, run by the `:remind` trigger once `remind_at` has come, tells that person in the
      bell (`MishkaCmsCore.Notify`), with a link to the connection's page, and clears the
      reminder. A secret replaced meanwhile with one that ends more than 7 days ahead, or none,
      needs no note: the reminder is cleared without one. The time is the changeset's
      `context.now`, else now.

  "Warn me N days before it ends" (the connection's `warn_days`) keeps the same reminder by itself
  (`MishkaAutomation.Resources.Changes.ConnectionWarn`), so it comes that many days ahead and is
  sent even when that is more than the 7 days above.

  ## Telemetry

    * `[:mishka_cms, :automation_connection, :reminded]` when the note is sent, with the metadata
      `:site_id`, `:connection_id` and `:user_id`; measurement `:count` (`1`).
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Changeset
  alias MishkaAutomation.SiteClock
  alias MishkaCmsCore.Localized

  @reminded [:mishka_cms, :automation_connection, :reminded]
  @soon_days 7

  @doc "The telemetry event of a reminder sent."
  @spec reminded_event() :: [atom()]
  def reminded_event, do: @reminded

  @doc """
  When a reminder asked for at `now` comes for a secret that ends at `ends_at`: in 3 days, or the
  day before it ends when that comes first; halfway to the end when even that day has passed.
  """
  @spec remind_at(DateTime.t(), DateTime.t()) :: DateTime.t()
  def remind_at(now, ends_at) do
    at = Enum.min([DateTime.add(now, 3, :day), DateTime.add(ends_at, -1, :day)], DateTime)

    case DateTime.after?(at, now) do
      true -> at
      false -> DateTime.add(now, div(DateTime.diff(ends_at, now), 2), :second)
    end
  end

  @doc """
  Whether a reminder at `at` (`remind_at/2`) for a secret that ends at `ends_at` comes in the plain
  3 days, not moved earlier for the end.
  """
  @spec in_three_days?(DateTime.t(), DateTime.t()) :: boolean()
  def in_three_days?(at, ends_at), do: DateTime.before?(at, DateTime.add(ends_at, -1, :day))

  @impl true
  def change(%{action: %{name: name}} = changeset, _opts, context)
      when name in [:remind_me, :master_remind_me] do
    now = changeset.context[:now] || DateTime.utc_now()

    case changeset.data.ends_at do
      nil ->
        Changeset.add_error(changeset,
          field: :remind_at,
          message: gettext("Its secret has no end date, so there is nothing to remind you of.")
        )

      ends_at ->
        case DateTime.after?(ends_at, now) do
          true ->
            Changeset.force_change_attributes(changeset,
              remind_at: remind_at(now, ends_at),
              remind_to_id: context.actor && context.actor.id
            )

          false ->
            Changeset.add_error(changeset,
              field: :remind_at,
              message: gettext("Its secret ended already. Replace it instead.")
            )
        end
    end
  end

  def change(changeset, _opts, _context) do
    now = changeset.context[:now] || DateTime.utc_now()
    connection = changeset.data

    changeset
    |> Changeset.force_change_attributes(remind_at: nil, remind_to_id: nil)
    |> Changeset.after_action(fn _changeset, cleared ->
      tell(connection, now)
      {:ok, cleared}
    end)
  end

  defp tell(%{remind_to_id: nil}, _now), do: :ok
  defp tell(%{ends_at: nil}, _now), do: :ok

  defp tell(connection, now) do
    case DateTime.diff(connection.ends_at, now, :day) <
           max(@soon_days, (connection.warn_days || 0) + 1) do
      true -> deliver(connection, now)
      false -> :ok
    end
  end

  defp deliver(connection, now) do
    name = to_string(connection.name)
    day = Localized.date(connection.ends_at, :yMMMd, time_zone: SiteClock.zone(connection))

    body =
      case DateTime.after?(connection.ends_at, now) do
        true ->
          plain(
            "default",
            gettext_noop("\"{$name}\" ends on {$day}. Replace its secret before then."),
            name: name,
            day: day
          )

        false ->
          plain(
            "default",
            gettext_noop(
              "\"{$name}\" ended on {$day}. Every call is refused until its secret is replaced."
            ),
            name: name,
            day: day
          )
      end

    MishkaCmsCore.Notify.deliver(
      %{
        type: "automation:connection:ends_soon",
        title: gettext("A connection ends soon"),
        body: body,
        icon: "hero-key",
        link: MishkaAutomationWeb.Routes.connection_path(connection, site: true),
        source: "mishka_automation",
        metadata: %{"connection_id" => connection.id}
      },
      user: connection.remind_to_id,
      site_id: connection.site_id
    )

    :telemetry.execute(@reminded, %{count: 1}, %{
      site_id: connection.site_id,
      connection_id: connection.id,
      user_id: connection.remind_to_id
    })
  end
end
