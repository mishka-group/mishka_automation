# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.ScriptTryPart do
  @moduledoc """
  The Test run under a Run a Lua script step's Setup in the Builder (#94): the sample input and
  the Test run button (`MishkaAutomation.Builder.ScriptTry`), and, under them, what the last run
  answered: its result and the lines it logged, or the sentence it failed with, in the rail, not in
  a toast. The script is the step's code as the draft holds it now, typed and not saved.

  For a person who may not write Lua the button is disabled and the reason is said under it.
  After a run the form opens again on the sample input it ran with, and the answer takes the focus,
  so the rail scrolls it into view and a screen reader reads it.

  Attributes: `id`, `step` (the chosen node), `session`, `current_user`.
  """
  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.Resources.Validations.ScriptWriter
  alias MishkaAutomationWeb.Builder.Parts
  alias Phoenix.LiveView.JS

  @sample %{"input" => %{}, "steps" => %{}, "trigger" => %{}, "run" => %{"number" => 1}}

  @impl true
  def mount(socket), do: {:ok, assign(socket, tried: nil, sample: @sample, round: 0)}

  @impl true
  def update(%{saved: record}, socket) do
    new_socket =
      assign(socket,
        tried: record,
        sample: record.input || @sample,
        round: socket.assigns.round + 1
      )

    {:ok, new_socket}
  end

  def update(assigns, socket), do: {:ok, assign(socket, assigns)}

  @impl true
  def render(assigns) do
    settings = MishkaAutomation.Shapes.to_data((assigns.step.data || %{})["settings"] || %{})
    writer? = ScriptWriter.writer?(assigns.current_user)

    assigns =
      assign(assigns,
        writer?: writer?,
        defaults: %{
          workflow_id: assigns.session.resource_id,
          step_id: assigns.step.id,
          code: settings["code"] || "",
          time_limit_ms: settings["time_limit_ms"],
          memory_mb: settings["memory_mb"],
          script_writer?: writer?,
          input: assigns.sample,
          notify: {__MODULE__, assigns.id}
        }
      )

    ~H"""
    <div id={@id} data-testid="script-try" class="mt-4 border-t border-(--pb-divider) pt-3">
      <h4 class="m-0 text-[12px] font-bold text-(--pb-ink)">{gettext("Test run")}</h4>
      <p class="mt-1 mb-2 text-[11.5px] font-medium text-(--pb-text-hint)">
        {gettext(
          "Runs the code as it is now on the sample input, as you, on this site, within the step's limits. Nothing it writes is kept."
        )}
        <span data-testid="script-try-empty-table">
          {gettext(
            "Lua cannot tell an empty list from an empty map, so an empty table comes back as []."
          )}
        </span>
      </p>
      <Parts.form_ground>
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={"#{@id}-form-#{@round}"}
          resource={MishkaAutomation.Builder.ScriptTry}
          current_user={@current_user}
          defaults={@defaults}
        />
      </Parts.form_ground>
      <p
        :if={not @writer?}
        id={"#{@id}-refused"}
        data-testid="script-try-refused"
        class="mt-1.5 mb-0 text-[11px] font-semibold text-(--pb-warning-6)"
      >
        {ScriptWriter.try_refusal()}
      </p>

      <div
        :if={@tried}
        id={"#{@id}-result-#{@round}"}
        data-testid="script-try-result"
        data-outcome={@tried.outcome}
        role="status"
        tabindex="-1"
        phx-mounted={JS.focus()}
        class={[
          "mt-3 rounded-[10px] border p-2.5",
          (@tried.outcome == "ok" && "border-(--pb-border) bg-(--pb-float)") ||
            "border-(--pb-danger-line) bg-(--pb-danger-soft-6)"
        ]}
      >
        <p
          :if={@tried.outcome != "ok"}
          data-testid="script-try-error"
          class="m-0 text-[12px] font-bold text-(--pb-danger)"
        >
          {@tried.message}
        </p>
        <div :if={@tried.outcome == "ok"}>
          <p class="m-0 text-[11.5px] font-bold text-(--pb-ink)">{gettext("Result")}</p>
          <pre
            data-testid="script-try-value"
            class="mt-1 mb-0 max-h-60 overflow-auto whitespace-pre-wrap rounded-[8px] bg-(--pb-subtle) p-2 font-mono text-[11px] text-(--pb-text-2)"
          >{shown(@tried.result)}</pre>
          <p :if={@tried.log != []} class="mt-2 mb-0 text-[11.5px] font-bold text-(--pb-ink)">
            {gettext("Log")}
          </p>
          <pre
            :if={@tried.log != []}
            data-testid="script-try-log"
            class="mt-1 mb-0 max-h-40 overflow-auto whitespace-pre-wrap rounded-[8px] bg-(--pb-subtle) p-2 font-mono text-[11px] text-(--pb-text-2)"
          >{Enum.map_join(@tried.log, "\n", &Lines.received_text/1)}</pre>
        </div>
        <p class="mt-2 mb-0 text-[11px] font-medium text-(--pb-text-hint)">
          {gettext("Nothing the script wrote was kept.")}
        </p>
      </div>
    </div>
    """
  end

  defp shown(nil), do: "nil"

  defp shown(result) do
    result = Lines.received(result)

    case Jason.encode(result, pretty: true) do
      {:ok, text} -> text
      {:error, _not_json} -> inspect(result)
    end
  end
end
