# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.MakeLogExport do
  @moduledoc """
  Makes the file of a `MishkaAutomation.LogExport` there and then, as the person who asks
  (`MishkaAutomation.Run.LogFile.make/2`), and once it is written tells them in the bell, "The log
  is exported", with its link marked a download (`MishkaCmsCore.Notify.download?/1`). A site user
  asks only in their own site. When no line matches, it is refused with "There is nothing to
  export.", so no file is kept and the bell says nothing.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Run.LogFile

  @made [:mishka_cms, :automation_log_export, :made]

  @doc "The telemetry event of a file made, see `MishkaAutomation.LogExport`."
  @spec made_event() :: [atom()]
  def made_event, do: @made

  @impl true
  def change(changeset, _opts, context) do
    actor = context.actor

    case own_site?(actor, changeset.tenant) do
      false ->
        Ash.Changeset.add_error(changeset,
          field: :level,
          message: gettext("You can export only the log of your own site.")
        )

      true ->
        changeset
        |> Ash.Changeset.before_action(&made(&1, actor))
        |> Ash.Changeset.after_action(fn _changeset, export ->
          tell(export)
          {:ok, export}
        end)
    end
  end

  defp own_site?(nil, _tenant), do: false
  defp own_site?(%{site_id: nil}, _tenant), do: true
  defp own_site?(%{site_id: site_id}, tenant), do: site_id == tenant

  defp made(changeset, actor) do
    {:ok, export} = Ash.Changeset.apply_attributes(changeset)
    {body, count} = LogFile.make(export, actor)

    kept(changeset, export, body, count)
  end

  defp kept(changeset, _export, _body, 0) do
    Ash.Changeset.add_error(changeset,
      field: :level,
      message: gettext("There is nothing to export.")
    )
  end

  defp kept(changeset, export, body, count) do
    :telemetry.execute(@made, %{lines: count, bytes: byte_size(body)}, %{
      site_id: export.site_id
    })

    Ash.Changeset.force_change_attributes(changeset, body: body, count: count)
  end

  defp tell(export) do
    MishkaCmsCore.Notify.deliver(
      %{
        type: "automation:control:log_export_ready",
        title: gettext("The log is exported"),
        body:
          ngettext(
            "A file with %{count} event. The link works for 7 days.",
            "A file with %{count} events. The link works for 7 days.",
            export.count
          ),
        icon: "download",
        link: MishkaAutomationWeb.Routes.log_export_path(export.id),
        metadata: %{"download" => true},
        source: "mishka_automation"
      },
      user: export.user_id,
      site_id: export.site_id
    )
  end
end
