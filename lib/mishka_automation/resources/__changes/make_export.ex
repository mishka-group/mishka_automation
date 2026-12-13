# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.MakeExport do
  @moduledoc """
  Makes the file of a `MishkaAutomation.RunExport` (`MishkaAutomation.Run.Export.make/2`).

  In `:make` a site user may ask only in their own site. Today is made there and then, as the
  person who asks, and refused with "There is nothing to export." when no run matches, so no file
  is kept; once it is written the bell says "Your export is ready" too, as the ledger's and the
  log's exports do. The last 7 and 30 days are left `making`, and once the request is written its
  `:build` job is queued (`AshOban.run_trigger/3`), so a long file is never made inside the page.

  In `:build` the job makes the file as the person who asked (read again with their permissions,
  `MishkaAutomation.Engine.Actor`) and tells them in the bell, "Your export is ready", with its
  link marked a download (`MishkaCmsCore.Notify.download?/1`), so the bell saves the file and the
  page that was open keeps its live socket. When no run matches it keeps no file: the request ends
  `failed` with a count of 0, and the bell says "There were no runs in those 30 days, so there is
  no file." (or 7) with no link.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Resources.Changes.Helpers
  alias MishkaAutomation.Run.Export

  @made [:mishka_cms, :automation_export, :made]
  @later [:week, :month]

  @doc "The telemetry event of a file made, see `MishkaAutomation.RunExport`."
  @spec made_event() :: [atom()]
  def made_event, do: @made

  @impl true
  def change(%{action: %{name: :make}} = changeset, _opts, context) do
    actor = context.actor

    cond do
      not Helpers.own_site?(actor, changeset.tenant) ->
        Ash.Changeset.add_error(changeset,
          field: :range,
          message: gettext("You can export only the runs of your own site.")
        )

      Ash.Changeset.get_attribute(changeset, :range) in @later ->
        Ash.Changeset.after_action(changeset, fn _changeset, export ->
          AshOban.run_trigger(export, :build, tenant: export.site_id)
          {:ok, export}
        end)

      true ->
        changeset
        |> Ash.Changeset.before_action(&made(&1, actor))
        |> Ash.Changeset.after_action(fn _changeset, export ->
          tell(export)
          {:ok, export}
        end)
    end
  end

  def change(changeset, _opts, _context) do
    changeset
    |> Ash.Changeset.before_action(fn changeset ->
      case MishkaAutomation.Engine.Actor.lookup(%{"id" => changeset.data.user_id}) do
        {:ok, maker} when not is_nil(maker) -> made(changeset, maker)
        _gone -> Ash.Changeset.change_attribute(changeset, :state, :failed)
      end
    end)
    |> Ash.Changeset.after_action(fn _changeset, export ->
      tell(export)
      {:ok, export}
    end)
  end

  defp made(changeset, maker) do
    {:ok, export} = Ash.Changeset.apply_attributes(changeset)
    {body, count} = Export.make(export, maker)
    kept(changeset, export, body, count)
  end

  defp kept(%{action: %{name: :make}} = changeset, _export, _body, 0) do
    Ash.Changeset.add_error(changeset,
      field: :range,
      message: gettext("There is nothing to export.")
    )
  end

  defp kept(changeset, _export, _body, 0),
    do: Ash.Changeset.force_change_attributes(changeset, body: nil, count: 0, state: :failed)

  defp kept(changeset, export, body, count) do
    :telemetry.execute(@made, %{runs: count, bytes: byte_size(body)}, %{
      range: export.range,
      format: export.format,
      site_id: export.site_id
    })

    Ash.Changeset.force_change_attributes(changeset, body: body, count: count, state: :ready)
  end

  defp tell(%{state: :ready} = export) do
    MishkaCmsCore.Notify.deliver(
      %{
        type: "automation:runs:export_ready",
        title: gettext("Your export is ready"),
        body:
          plain(
            "default",
            gettext_noop(
              ".input {$count :number}\n.match $count\none {{A file with {$count} run. The link works for 7 days.}}\n* {{A file with {$count} runs. The link works for 7 days.}}"
            ),
            count: export.count
          ),
        icon: "hero-arrow-down-tray",
        link: MishkaAutomationWeb.Routes.export_path(export.id),
        metadata: %{"download" => true},
        source: "mishka_automation"
      },
      user: export.user_id,
      site_id: export.site_id
    )
  end

  defp tell(%{state: :failed, count: 0} = export) do
    MishkaCmsCore.Notify.deliver(
      %{
        type: "automation:runs:export_empty",
        title: gettext("Your export has no runs"),
        body: empty_text(export.range),
        icon: "hero-information-circle",
        source: "mishka_automation"
      },
      user: export.user_id,
      site_id: export.site_id
    )
  end

  defp tell(_export), do: :ok

  defp empty_text(:week), do: gettext("There were no runs in those 7 days, so there is no file.")

  defp empty_text(_month),
    do: gettext("There were no runs in those 30 days, so there is no file.")
end
