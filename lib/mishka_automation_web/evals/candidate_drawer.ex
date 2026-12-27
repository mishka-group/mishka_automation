# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Evals.CandidateDrawer do
  @moduledoc """
  The body of the drawer in which a person reads one run and says what it is ("Read your runs", #331),
  in the shape of a case's drawer (`MishkaAutomationWeb.Evals.CaseDrawer`, design board Suite): what it
  was started with, what its model steps answered, what a person said on its card, and four presses:

    * **Good** keeps it at once. One that came from the random pick opens the form first, since an
      approval came with no reason;
    * **Not good** opens the form for what was wrong (`MishkaAutomation.Evals.Page.MarkForm`), filled in
      when the card said it already;
    * **Cannot tell** and **Skip** leave it out.

  "Change it first" opens the same form for a good one. Everything shown went through the cleaners
  (`MishkaAutomation.Evals.Clean`); a cleaner that cannot run is named, and nothing of the run is shown.

  ## Test ids

  `eval-read-body`, `eval-read-start`, `eval-read-step`, `eval-read-said`, `eval-read-picked`,
  `eval-read-uncleaned`, `eval-read-good`, `eval-read-not-good`, `eval-read-cannot-tell`,
  `eval-read-skip`, `eval-read-change`, `eval-read-form`, `eval-read-save`, `eval-read-back`,
  `eval-read-done`, `eval-read-over`, `eval-read-template`, `eval-read-sandbox`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.Check.Read
  alias MishkaAutomation.Evals.OfRun
  alias MishkaAutomation.Evals.Page.MarkForm
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Run.Words
  alias MishkaAutomationWeb.Templates.WorkflowParts

  @typedoc "What the page holds of the reading: the run, how many were read, and the form when it is open."
  @type reading :: %{
          read: {:ok, OfRun.t()} | {:error, String.t(), struct()} | nil,
          done: non_neg_integer(),
          form: map() | nil,
          shipped: non_neg_integer(),
          named?: boolean(),
          round: non_neg_integer()
        }

  @doc "The id of the form a run is marked with."
  @spec form_id(reading()) :: String.t()
  def form_id(%{round: round}), do: "eval-mark-form-#{round}"

  attr(:reading, :map, required: true)
  attr(:suite, :map, required: true)
  attr(:user, :map, required: true)

  @doc "The body of the drawer."
  @spec body(map()) :: Phoenix.LiveView.Rendered.t()
  def body(%{reading: %{read: nil}} = assigns) do
    ~H"""
    <div class="flex flex-col gap-3 text-[12.5px]" data-testid="eval-read-over">
      <Components.drawer_note tone={:info}>
        {(@reading.done == 0 && gettext("No run waits. One shows here once the workflow ran.")) ||
          gettext("Every run that waited is read.")}
      </Components.drawer_note>
      <Components.drawer_note :if={@reading.done == 0 and @reading.named?} tone={:info}>
        {gettext("What you called wrong has no check yet.")}
      </Components.drawer_note>
      <div :if={@reading.done == 0} class="flex flex-wrap gap-2">
        <Components.action_button
          :if={@reading.named?}
          variant={:primary}
          icon="check"
          phx-click="eval_read_done"
          data-testid="eval-read-check"
        >
          {gettext("Make a check for it")}
        </Components.action_button>
        <Components.action_button
          :if={@reading.shipped > 0}
          variant={:primary}
          icon="plus"
          phx-click="eval_read_template"
          phx-disable-with={gettext("Saving…")}
          data-testid="eval-read-template"
        >
          {gettext("Take the {$n} examples of its template", n: @reading.shipped)}
        </Components.action_button>
        <Components.action_button
          navigate={Routes.workflow_path(@suite.workflow_id)}
          icon="play"
          data-testid="eval-read-sandbox"
        >
          {gettext("Try it in the sandbox")}
        </Components.action_button>
      </div>
      <.done :if={@reading.done > 0} />
    </div>
    """
  end

  def body(%{reading: %{read: {:error, cleaner, _candidate}}} = assigns) do
    assigns = assign(assigns, :cleaner, cleaner)

    ~H"""
    <div class="flex flex-col gap-3 text-[12.5px]" data-testid="eval-read-uncleaned">
      <Components.drawer_note tone={:danger}>
        {gettext(
          "\"{$cleaner}\" could not take the private details out of this run, so it is not shown and cannot be kept.",
          cleaner: @cleaner
        )}
      </Components.drawer_note>
      <div class="flex flex-wrap gap-2"><.aside_button why="skipped" label={gettext("Skip")} /></div>
    </div>
    """
  end

  def body(%{reading: %{read: {:ok, read}}} = assigns) do
    assigns =
      assigns
      |> assign(:candidate, read.candidate)
      |> assign(:run, read.candidate.run)
      |> assign(:start, read.input["start"])
      |> assign(:steps, OfRun.answered(read.data, read.definition))
      |> assign(:failed, read.data["failed"])
      |> assign(:said, read.said)
      |> assign(:answer, read.answer)

    ~H"""
    <div class="flex flex-col gap-4 text-[12.5px]" data-testid="eval-read-body">
      <Components.drawer_section title={gettext("What it was started with")} testid="eval-read-start">
        <Components.drawer_code
          id={"eval-read-start-" <> @candidate.id}
          code={pretty(@start)}
        />
        <p class="m-0 mt-1.5 text-[#6f6d68]">
          <.link
            navigate={Routes.run_path(@run.id)}
            class="font-bold text-[#4f4bcc] no-underline"
          >
            {gettext("Run {$number}", number: Words.number(@run))}
          </.link>
          · {WorkflowParts.ago(@run.inserted_at)}
        </p>
      </Components.drawer_section>

      <Components.drawer_section title={gettext("What came out")}>
        <article
          :for={{id, step} <- @steps}
          class="mt-1 rounded-xl border border-[#ecebe6] bg-white px-3 py-2.5"
          data-testid="eval-read-step"
          data-step={id}
        >
          <h4 class="m-0 text-[12px] font-bold text-[#17161a]">{step["name"]}</h4>
          <div :for={{field, value} <- Enum.sort(OfRun.wrote(step))} class="mt-1.5">
            <span class="block text-[11px] font-bold text-[#6f6d68]">{field}</span>
            <span class="block max-h-48 overflow-y-auto whitespace-pre-wrap text-[#17161a] [overflow-wrap:anywhere]">{shown(
              value
            )}</span>
          </div>
        </article>
        <Components.drawer_note :if={@failed} tone={:warn}>
          {Read.stopped(@failed)}
        </Components.drawer_note>
      </Components.drawer_section>

      <Components.drawer_section
        :if={@answer}
        title={answered(@answer)}
        testid="eval-read-said"
      >
        <p class="m-0 font-semibold text-[#17161a] [overflow-wrap:anywhere]">
          {@said || gettext("Nothing was written with it.")}
        </p>
      </Components.drawer_section>

      <Components.drawer_note :if={@candidate.why == :picked} tone={:info} testid="eval-read-picked">
        {gettext("Picked at random from the approved ones. Say what makes it good, if it is.")}
      </Components.drawer_note>

      <p class="m-0 text-[11.5px] text-[#6f6d68]">
        {gettext(
          "Addresses, numbers, keys and the names of the run's people were taken out by rules. Read the rest before you keep it."
        )}
      </p>

      <.mark_form :if={@reading.form} reading={@reading} user={@user} />

      <div :if={is_nil(@reading.form)} class="flex flex-wrap items-center gap-2">
        <Components.action_button
          variant={:primary}
          icon="check"
          phx-click="eval_read_good"
          phx-disable-with={gettext("Saving…")}
          data-testid="eval-read-good"
        >
          {gettext("Good")}
        </Components.action_button>
        <Components.action_button
          variant={:danger_outline}
          icon="x"
          phx-click="eval_read_form"
          phx-value-mark="not_good"
          data-testid="eval-read-not-good"
        >
          {gettext("Not good")}
        </Components.action_button>
        <.aside_button why="cannot_tell" label={gettext("Cannot tell")} />
        <.aside_button why="skipped" label={gettext("Skip")} />
        <button
          type="button"
          phx-click="eval_read_form"
          phx-value-mark="good"
          class="ms-auto cursor-pointer border-0 bg-transparent p-0 text-[12px] font-bold text-[#4f4bcc]"
          data-testid="eval-read-change"
        >
          {gettext("Change it first")}
        </button>
      </div>
      <.done :if={@reading.done > 0 and is_nil(@reading.form)} />
    </div>
    """
  end

  attr(:why, :string, required: true)
  attr(:label, :string, required: true)

  defp aside_button(assigns) do
    ~H"""
    <Components.action_button
      phx-click="eval_read_aside"
      phx-value-why={@why}
      data-testid={(@why == "skipped" && "eval-read-skip") || "eval-read-cannot-tell"}
    >
      {@label}
    </Components.action_button>
    """
  end

  defp done(assigns) do
    ~H"""
    <div class="flex justify-end border-t border-[#f2f1ec] pt-3">
      <Components.action_button phx-click="eval_read_done" data-testid="eval-read-done">
        {gettext("Done for now")}
      </Components.action_button>
    </div>
    """
  end

  attr(:reading, :map, required: true)
  attr(:user, :map, required: true)

  defp mark_form(assigns) do
    assigns = assign(assigns, :form_id, form_id(assigns.reading))

    ~H"""
    <section class="rounded-xl border border-[#ecebe6] bg-[#faf9f6] p-3" data-testid="eval-read-form">
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={MarkForm}
        current_user={@user}
        submit={:external}
        notify_dirty
        defaults={@reading.form}
      />
      <div class="mt-3 flex gap-2">
        <Components.action_button phx-click="eval_read_back" data-testid="eval-read-back">
          {gettext("Back")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          phx-disable-with={gettext("Saving…")}
          data-testid="eval-read-save"
        >
          {gettext("Keep it and read on")}
        </Components.action_button>
      </div>
    </section>
    """
  end

  defp answered(%{"answer" => "rejected"}), do: gettext("A person refused it")
  defp answered(%{"answer" => "changes"}), do: gettext("A person sent it back for changes")
  defp answered(_approved), do: gettext("A person approved it")

  # Drawn for a person, so it may take the pretty form `JSON` has not.
  defp pretty(value), do: Jason.encode!(value, pretty: true)

  defp shown(value) when is_binary(value), do: value

  defp shown(value) when is_list(value),
    do: Enum.map_join(value, "\n", &("• " <> Read.shown(&1)))

  defp shown(value), do: Read.shown(value)
end
