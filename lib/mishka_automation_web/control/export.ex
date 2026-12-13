# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Control.Export do
  @moduledoc """
  The Control room's "Export the log" (`MishkaAutomation.LogExport`), with no query of its own:

    * `defaults/3`: what the form starts with, from the log as the person reads it now: its
      filters (`since`, `source`, `q`, `by`, one site, the box or the run), the levels its level
      control keeps, `shown`, how many lines of runs the filters show (the first card's count,
      the lines the file holds), and `receipts`, how many receipts they show beside them, which
      the file does not hold (the first card says so).
    * `window/1`: the export's gervaz form (`:export_log`) in a window, and while its file is
      written, how far its job got in the window's foot, with "Writing the file…" on its button.
    * `ready_text/1` and `failed_text/1`: what the page says once the job ends.

  The job's progress and end come on `MishkaAutomation.Topics.log_export/1`, which the page
  follows once the request is saved.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Run.Log
  alias MishkaAutomationWeb.{Components, UIAdapter}
  alias MishkaAutomationWeb.Overview.Parts, as: OverviewParts
  alias MishkaCmsCoreWeb.Live.Admin.Windows

  @window "control-export-window"
  @kept [:since, :source, :q, :by, :run_id, :workflow_id, :project_id, :started_by]
  @extensions %{csv: "csv", jsonl: "jsonl", otel: "json"}

  @doc "The id of the Export the log window."
  @spec window_id() :: String.t()
  def window_id, do: @window

  @doc """
  The form's defaults for the log read with `read` (the page's read arguments, its window's start
  `since` among them), its lowest `level` and what its filters keep now: `runs`, the lines of
  runs (the file's), and `receipts`, the receipts beside them (never in the file).
  """
  @spec defaults(map(), String.t(), %{runs: non_neg_integer(), receipts: non_neg_integer()}) ::
          map()
  def defaults(read, level, %{runs: shown, receipts: receipts}) do
    read
    |> Map.take(@kept)
    |> Map.put(:event_site_id, read[:site_id])
    |> Map.update(:started_by, nil, &(&1 && to_string(&1)))
    |> Map.merge(%{
      range: "filters",
      format: "jsonl",
      levels: level |> Log.from_level() |> Enum.map(&to_string/1),
      leave_out_text: true,
      shown: shown,
      receipts: receipts
    })
  end

  @doc "The file's name for `format`: `automation-events.csv`, `.jsonl`, or `.json` for OpenTelemetry."
  @spec file_name(atom()) :: String.t()
  def file_name(format), do: "automation-events." <> Map.fetch!(@extensions, format)

  @doc ~S(The toast once the file is written: "The file is ready: automation-events.csv with 12 events.")
  @spec ready_text(map()) :: String.t()
  def ready_text(%{format: format, count: count}) do
    gettext(
      ".input {$count :number}\n.match $count\none {{The file is ready: {$name} with 1 event.}}\n* {{The file is ready: {$name} with {$count} events.}}",
      name: file_name(format),
      count: count
    )
  end

  @doc "The toast once the job ended with no file."
  @spec failed_text(map()) :: String.t()
  def failed_text(%{state: :failed, count: 0}),
    do: gettext("No event was left to write, so there is no file.")

  def failed_text(_ended), do: gettext("The file could not be written. Try again in a moment.")

  @doc """
  "Export the log": the export's gervaz form in a window, started over each time it opens
  (`round`), with `defaults` (`defaults/3`). While `writing` (`%{written:, count:}`) its foot
  says how far the file is and its button reads "Writing the file…". `where` names the site the
  file is of, or says every site.
  """
  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)
  attr(:defaults, :map, required: true)
  attr(:writing, :map, default: nil)
  attr(:where, :string, required: true)

  def window(assigns) do
    assigns = assign(assigns, form_id: "control-export-form-#{assigns.round}", id: @window)

    ~H"""
    <UIAdapter.window
      id={@id}
      icon="download"
      title={gettext("Export the log")}
      sub={gettext("A file with the events, for your own log tools. Secrets are never in it.")}
      request_close={Windows.ask_close(@id)}
      class="sm:w-[min(640px,calc(100vw-48px))]"
    >
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={MishkaAutomation.LogExport}
        current_user={@user}
        defaults={@defaults}
        submit={:external}
        notify_dirty
      />
      <:footer>
        <span
          class="flex-auto text-[11.5px] font-medium text-[#6f6d68]"
          data-testid="control-export-note"
        >
          {if @writing,
            do:
              gettext("Writing the file: {$written} of {$count} events.",
                written: OverviewParts.number(@writing.written),
                count: OverviewParts.number(@writing.count)
              ),
            else: @where}
        </span>
        <Components.action_button phx-click={Windows.ask_close(@id)}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          disabled={not is_nil(@writing)}
          data-testid="control-export-make"
        >
          {if @writing, do: gettext("Writing the file…"), else: gettext("Make the file")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end
end
