# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.RunExportController do
  @moduledoc """
  Answers `/admin/dashboard/automation/runs/exports/:id` with the file of a runs export
  (`MishkaAutomation.RunExport`) as a download: the Runs page's hidden frame asks for it once the
  file is made, and the bell's "Your export is ready" links to it.

  Only the person who asked reads it (the resource's read policy, as the signed-in user). An export
  that is not theirs, not made yet, failed or swept after 7 days is the 404 every missing page is.
  """

  use Phoenix.Controller, formats: [:html]

  alias MishkaAutomation.RunExport
  alias MishkaCmsCore.ErrorsExceptions.NotFoundError

  @types %{csv: "text/csv", jsonl: "application/jsonl"}
  @extensions %{csv: "csv", jsonl: "jsonl"}

  def show(conn, %{"id" => id}) do
    with %{id: _user_id} = user <- conn.assigns[:current_user],
         {:ok, id} <- Ecto.UUID.cast(id),
         {:ok, %RunExport{state: :ready} = export} <-
           Ash.get(RunExport, id, actor: user) do
      send_download(conn, {:binary, export.body},
        filename:
          "runs-#{export.range}-#{Date.to_iso8601(DateTime.to_date(export.inserted_at))}.#{@extensions[export.format]}",
        content_type: @types[export.format]
      )
    else
      _not_here -> raise NotFoundError, message: "Export not found"
    end
  end
end
