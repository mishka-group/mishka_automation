# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.MakeLedgerExport do
  @moduledoc """
  Asks for and writes the file of a `MishkaAutomation.LedgerExport`, as
  `MishkaAutomation.Resources.Changes.MakeLogExport` does a log's.

  In `:make` a site user asks only in their own site ("You can export only the history of your
  own site."). Then the entries it will hold are counted as the person reads them
  (`MishkaAutomation.Trust.LedgerFile.count/2`, one query): with none it is refused with "There
  is nothing to export.", so no row is kept; otherwise the count is kept and, once the request is
  written, its `:build` job is queued (`AshOban.run_trigger/3`).

  In `:build` the job writes the file as its maker (read again with their permissions,
  `MishkaAutomation.Engine.Actor`; a master as the admin of the export's site when it has one,
  `MishkaAutomation.Run.LogFile.reader/2`), says how far it got on
  `MishkaAutomation.Topics.ledger_export/1` after each 500 entries, and tells its maker in the
  bell, "The level history is exported", with its link marked a download
  (`MishkaCmsCore.Notify.download?/1`). When no entry is left (or the maker is gone) it keeps no
  file: the request ends `failed` with a count of 0, and the bell says nothing.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  require Logger

  alias MishkaAutomation.Resources.Changes.Helpers
  alias MishkaAutomation.Run.LogFile
  alias MishkaAutomation.Trust.LedgerFile

  @made [:mishka_cms, :automation_ledger_export, :made]

  @doc "The telemetry event of a file made, see `MishkaAutomation.LedgerExport`."
  @spec made_event() :: [atom()]
  def made_event, do: @made

  @impl true
  def change(%{action: %{name: :make}} = changeset, _opts, context) do
    actor = context.actor

    case Helpers.own_site?(actor, changeset.tenant) do
      false ->
        Ash.Changeset.add_error(changeset,
          field: :kind,
          message: gettext("You can export only the history of your own site.")
        )

      true ->
        changeset
        |> Ash.Changeset.before_action(&counted(&1, actor))
        |> Ash.Changeset.after_action(fn _changeset, export ->
          AshOban.run_trigger(export, :build, tenant: export.site_id)
          {:ok, export}
        end)
    end
  end

  def change(changeset, _opts, _context) do
    changeset
    |> Ash.Changeset.before_action(fn changeset ->
      case MishkaAutomation.Engine.Actor.lookup(%{"id" => changeset.data.user_id}) do
        {:ok, maker} when not is_nil(maker) -> written(changeset, maker)
        _gone -> Ash.Changeset.force_change_attributes(changeset, state: :failed, count: 0)
      end
    end)
    |> Ash.Changeset.after_action(fn _changeset, export ->
      tell(export)
      {:ok, export}
    end)
  end

  defp counted(%{valid?: false} = changeset, _actor), do: changeset

  defp counted(changeset, actor) do
    {:ok, export} = Ash.Changeset.apply_attributes(changeset)
    reader = LogFile.reader(actor, changeset.tenant)

    case LedgerFile.count(reader, LedgerFile.args(export)) do
      {:ok, 0} ->
        Ash.Changeset.add_error(changeset,
          field: :kind,
          message: gettext("There is nothing to export.")
        )

      {:ok, count} ->
        Ash.Changeset.force_change_attribute(changeset, :count, count)

      {:error, error} ->
        Logger.warning("The level history could not be counted for an export: #{inspect(error)}")

        Ash.Changeset.add_error(changeset,
          field: :kind,
          message: gettext("The history could not be read, so nothing was exported. Try again.")
        )
    end
  end

  defp written(changeset, maker) do
    export = changeset.data
    reader = LogFile.reader(maker, export.site_id)
    {body, count} = LedgerFile.make(export, reader, &progress(export, &1))
    kept(changeset, export, body, count)
  end

  defp progress(export, written) do
    endpoint = Application.fetch_env!(:mishka_cms_core, :endpoint)

    for topic <- MishkaAutomation.Topics.ledger_export(export.id) do
      endpoint.broadcast(topic, "progress", %{
        id: export.id,
        written: written,
        count: export.count
      })
    end

    :ok
  end

  defp kept(changeset, _export, _body, 0),
    do: Ash.Changeset.force_change_attributes(changeset, body: nil, count: 0, state: :failed)

  defp kept(changeset, export, body, count) do
    :telemetry.execute(@made, %{entries: count, bytes: byte_size(body)}, %{
      site_id: export.site_id
    })

    Ash.Changeset.force_change_attributes(changeset, body: body, count: count, state: :ready)
  end

  defp tell(%{state: :ready} = export) do
    MishkaCmsCore.Notify.deliver(
      %{
        type: "automation:trust:ledger_export_ready",
        title: gettext("The level history is exported"),
        body:
          plain(
            "default",
            gettext_noop(
              ".input {$count :number}\n.match $count\none {{A file with {$count} entry. The link works for 7 days.}}\n* {{A file with {$count} entries. The link works for 7 days.}}"
            ),
            count: export.count
          ),
        icon: "hero-arrow-down-tray",
        link: MishkaAutomationWeb.Routes.ledger_export_path(export.id),
        metadata: %{"download" => true},
        source: "mishka_automation"
      },
      user: export.user_id,
      site_id: export.site_id
    )
  end

  defp tell(_export), do: :ok
end
