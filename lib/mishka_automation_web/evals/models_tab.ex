# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Evals.ModelsTab do
  @moduledoc """
  The Models tab of an eval suite's page (#69, #334, design board Suite): the same cases on each model an
  AI job of the site may take (`MishkaAutomation.Evals.OnModel.table/2`), the one in use first. A row says
  the share that passes with its counts, what one run cost and took and when it was tried; a model never
  tried has no share. Its bar is pale while the cases are too few to say on which side of the suite's bar
  it is. Under the rows, what the models its jobs fall back to answered.

  **Try it now** and **Use it** are the page's own events (`eval_try_model`, `eval_use_model`), so its
  toasts and questions are the page's. The rows are read off the first paint, again whenever the page reads
  its suite; twenty at a time, with a search once there are more.

  ## Test ids

  `eval-models`, `eval-models-search`, `eval-model` (`data-model`, `data-standing`), `eval-model-share`,
  `eval-model-try`, `eval-model-use`, `eval-model-held` (`data-said`), `eval-model-held-run`, `eval-model-note`, `eval-models-more`, `eval-models-foot`,
  `eval-models-none`, `eval-models-fallback`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaAutomation.Evals.Why

  alias MishkaAutomation.Evals
  alias MishkaAutomation.Evals.{OnModel, Safety, Sentences, UseModel}
  alias MishkaAutomation.Settings.Providers
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Evals.Words
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaAutomationWeb.Templates.WorkflowParts

  @page 20
  @grid "grid grid-cols-[minmax(0,1.5fr)_minmax(0,1.5fr)_90px_80px_100px_190px] items-center gap-3.5 max-[1100px]:grid-cols-[minmax(0,1fr)_minmax(0,1fr)] max-[640px]:grid-cols-1"

  @impl true
  def mount(socket),
    do:
      {:ok,
       assign(socket, rows: nil, fallback: nil, asked: %{}, q: nil, shown: @page, failed?: false)}

  @impl true
  def update(assigns, socket), do: {:ok, socket |> assign(assigns) |> read()}

  defp read(%{assigns: %{record: suite, context: %{actor: actor}}} = socket) do
    MishkaGervaz.Messages.start_async(socket, :rows, fn ->
      %{
        rows: OnModel.table(suite, actor),
        fallback: OnModel.fallen_back(suite, actor),
        asked: UseModel.waiting(suite)
      }
    end)
  end

  @impl true
  def handle_async(:rows, {:ok, read}, socket),
    do: {:noreply, socket |> assign(read) |> assign(:failed?, false)}

  def handle_async(:rows, {:exit, _why}, socket), do: {:noreply, assign(socket, :failed?, true)}

  @impl true
  def handle_event("search", %{"q" => text}, socket),
    do: {:noreply, assign(socket, q: Helpers.search_text(text), shown: @page)}

  def handle_event("more", _params, socket), do: {:noreply, update(socket, :shown, &(&1 + @page))}
  def handle_event("retry", _params, socket), do: {:noreply, read(socket)}

  @impl true
  def render(assigns) do
    found = Providers.found(assigns.rows || [], assigns.q)

    assigns =
      assign(assigns,
        found: Enum.take(found, assigns.shown),
        more?: length(found) > assigns.shown,
        long?: length(assigns.rows || []) > @page,
        trying: trying(assigns.record),
        grid: @grid,
        may?: assigns.context.may_manage?,
        takes?: UseModel.takes?(assigns.record)
      )

    ~H"""
    <section
      id={@id}
      class="overflow-hidden rounded-2xl border border-[#ecebe6] bg-white"
      data-testid="eval-models"
    >
      <div class="flex flex-wrap items-start justify-between gap-3 px-5 pb-3 pt-4">
        <div class="min-w-0 flex-[1_1_320px]">
          <h2 class={["m-0 text-[16px] font-semibold text-[#17161a]", Components.space_font()]}>
            {gettext("The same cases on each model")}
          </h2>
          <p class="m-0 mt-[3px] text-[12px] font-medium text-[#6f6d68]">
            {(safety?(@record) && gettext("Try them on a model before it gets a job.")) ||
              gettext(
                ".input {$count :number}\n.match $count\none {{Try its case on another model before you switch. A trial changes nothing.}}\n* {{Try its {$count} cases on another model before you switch. A trial changes nothing.}}",
                count: @record.cases_count
              )}
          </p>
        </div>
        <form
          :if={@long?}
          id={@id <> "-search"}
          phx-change="search"
          phx-submit="search"
          phx-target={@myself}
          class="min-w-[200px] flex-[0_1_260px]"
        >
          <input
            type="search"
            name="q"
            value={@q}
            phx-debounce="300"
            maxlength="120"
            placeholder={gettext("Search the models")}
            aria-label={gettext("Search the models")}
            class="h-9 w-full rounded-[10px] border border-[#ecebe6] bg-white px-3 text-[12.5px] font-medium text-[#17161a]"
            data-testid="eval-models-search"
          />
        </form>
      </div>
      <div class={[
        @grid,
        "border-b border-t border-[#f0efea] bg-[#fcfbf9] px-5 py-2 text-[10.5px] font-bold text-[#6f6d68] max-[1100px]:hidden"
      ]}>
        <span>{gettext("Model")}</span>
        <span>{gettext("Passing")}</span>
        <span class="text-end">{gettext("One run costs")}</span>
        <span class="text-end">{gettext("It took")}</span>
        <span>{gettext("Tried")}</span>
        <span class="text-end">{gettext("Actions")}</span>
      </div>

      <div :if={is_nil(@rows) and !@failed?} class="flex flex-col gap-3 px-5 py-4" aria-busy="true">
        <div :for={_ <- 1..3} class="mk-skel h-9 rounded-lg"></div>
      </div>
      <div :if={@failed?} class="flex flex-wrap items-center gap-3 px-5 py-4 text-[12.5px]">
        {gettext("The models could not be read.")}
        <Components.action_button phx-click="retry" phx-target={@myself}>
          {gettext("Try again")}
        </Components.action_button>
      </div>
      <p
        :if={@rows == []}
        class="m-0 px-5 py-4 text-[12.5px] font-medium text-[#6f6d68]"
        data-testid="eval-models-none"
      >
        {gettext("No model is connected yet.")}
        <.link navigate={Routes.settings_path("models")} class="font-bold text-[#4f4bcc]">
          {gettext("Connect one")}
        </.link>
      </p>
      <p
        :if={@rows not in [nil, []] and @found == []}
        class="m-0 px-5 py-4 text-[12.5px] font-medium text-[#6f6d68]"
      >
        {gettext("No model matches.")}
      </p>

      <div
        :for={row <- @found}
        class={["border-b border-[#f0efea]", (row.in_use? && "bg-[#faf9ff]") || "bg-white"]}
        data-testid="eval-model"
        data-model={row.name}
        data-standing={row.standing}
      >
        <div class={[@grid, "px-5 py-[13px]"]}>
          <span class="min-w-0">
            <span class="flex flex-wrap items-center gap-2">
              <span class="text-[13.5px] font-bold text-[#17161a] [overflow-wrap:anywhere]">
                {row.name}
              </span>
              <span
                :if={row.in_use?}
                class="rounded-[20px] bg-[#17161a] px-[9px] py-0.5 text-[10.5px] font-bold text-white"
                data-role="in-use"
              >
                {gettext("in use")}
              </span>
            </span>
            <span class="mt-0.5 block text-[11.5px] font-medium text-[#6f6d68]">{row.note}</span>
          </span>
          <.share row={row} bar={Evals.bar(@record)} trying?={@trying == row.id} />
          <span class={[
            "text-end text-[12px] max-[1100px]:text-start",
            Components.mono_font()
          ]}>
            {row.run && ((row.run.cost && Words.cost(row.run.cost)) || gettext("not known"))}
          </span>
          <span class={["text-end text-[12px] max-[1100px]:text-start", Components.mono_font()]}>
            {row.run && Words.time(row.run.ms)}
          </span>
          <span class="text-[11.5px] font-medium text-[#6f6d68]">{tried(row, @trying)}</span>
          <span class="flex justify-end gap-1.5 max-[1100px]:justify-start">
            <Components.action_button
              :if={@may? and not row.in_use?}
              class="h-8!"
              phx-click="eval_try_model"
              phx-value-id={row.id}
              phx-disable-with={gettext("Starting…")}
              disabled={is_binary(row.held[:why] || cannot_try(@record))}
              title={row.held[:why] || cannot_try(@record)}
              data-testid="eval-model-try"
            >
              {if(@trying == row.id, do: gettext("Trying…"), else: gettext("Try it now"))}
            </Components.action_button>
            <Components.action_button
              :if={@may? and not row.in_use? and @takes?}
              class="h-8!"
              phx-click="eval_use_model"
              phx-value-id={row.id}
              disabled={is_binary(cannot_use(row, @record, @asked))}
              title={cannot_use(row, @record, @asked)}
              data-testid="eval-model-use"
            >
              {gettext("Use it")}
            </Components.action_button>
          </span>
        </div>
        <p
          :if={@asked[row.id] && not row.in_use?}
          class="mx-5 mb-3 mt-0 rounded-[11px] border border-[#dcdaf7] bg-[#faf9ff] px-3 py-[9px] text-[12px] font-semibold leading-[1.55] text-[#4f4bcc]"
          data-testid="eval-model-asked"
        >
          {gettext("It waits for its owner's yes. Nothing changes before.")}
          <.link
            navigate={Routes.decisions_path(@asked[row.id])}
            class="ms-1 font-bold text-[#4f4bcc]"
          >
            {gettext("Open the card")}
          </.link>
        </p>
        <p
          :if={row.held && not row.in_use?}
          class="mx-5 mb-3 mt-0 text-[12px] font-medium leading-[1.55] text-[#5c5a54]"
          data-testid="eval-model-held"
          data-said={row.held.said}
        >
          {row.held.why}
          <.link
            :if={row.held.run_id}
            navigate={Routes.eval_suite_path("safety", "runs") <> "&run=" <> row.held.run_id}
            class="ms-1 font-bold text-[#4f4bcc]"
            data-testid="eval-model-held-run"
          >
            {gettext("Open the run")}
          </.link>
          <.link
            navigate={Routes.eval_suite_path("safety", "models")}
            class="ms-1 font-bold text-[#4f4bcc]"
          >
            {gettext("Open Safety")}
          </.link>
        </p>
        <div
          :if={text = note(row, Evals.bar(@record))}
          class={[
            "mx-5 mb-3 rounded-[11px] border px-3 py-[9px] text-[12px] font-semibold leading-[1.55]",
            note_class(row)
          ]}
          data-testid="eval-model-note"
        >
          {text}
          <.link
            :if={row.run}
            patch={Routes.eval_suite_path(@record.id, "runs") <> "&run=" <> row.run.id}
            class="ms-1 font-bold text-[#4f4bcc]"
          >
            {gettext("Open the run")}
          </.link>
        </div>
      </div>

      <p
        :if={@fallback}
        class="m-0 border-b border-[#f0efea] px-5 py-3 text-[12px] font-medium leading-[1.55] text-[#5c5a54]"
        data-testid="eval-models-fallback"
        data-standing={OnModel.standing(@fallback, Evals.bar(@record))}
      >
        <b class="text-[#17161a]">
          {gettext("When its model refuses it goes on with {$models}.",
            models: Enum.join(@fallback.about["models"] || [], ", ")
          )}
        </b>
        {fallback(@fallback, Evals.bar(@record))}
        <.link
          patch={Routes.eval_suite_path(@record.id, "runs") <> "&run=" <> @fallback.id}
          class="ms-1 font-bold text-[#4f4bcc]"
        >
          {gettext("Open the run")}
        </.link>
      </p>

      <div class="flex flex-wrap items-center justify-between gap-2.5 px-5 py-3">
        <span
          class="flex items-center gap-[7px] text-[12px] font-medium text-[#6f6d68]"
          data-testid="eval-models-foot"
        >
          <span class="inline-block h-3 w-0.5 flex-none bg-[#17161a]"></span>
          {(safety?(@record) &&
              gettext(
                "Every case must pass. A model that fails one gets no new job, and no workflow with it is published."
              )) ||
            gettext(
              "The bar of this suite, {$bar}%. A model proven under it cannot be used. Under it and not proven asks you first.",
              bar: Evals.bar(@record)
            )}
        </span>
        <Components.action_button
          :if={@more?}
          class="h-8!"
          phx-click="more"
          phx-target={@myself}
          data-testid="eval-models-more"
        >
          {gettext("Show 20 more")}
        </Components.action_button>
      </div>
    </section>
    """
  end

  attr(:row, :map, required: true)
  attr(:bar, :integer, required: true)
  attr(:trying?, :boolean, required: true)

  defp share(%{row: %{standing: :none}} = assigns) do
    ~H"""
    <span class="text-[12px] font-medium text-[#6f6d68]" data-testid="eval-model-share">
      {cond do
        @trying? -> gettext("trying now")
        @row.run -> gettext("no result")
        true -> gettext("not tried")
      end}
    </span>
    """
  end

  defp share(assigns) do
    run = assigns.row.run
    of = run.cases - run.no_result
    {fill, text} = colour(assigns.row, assigns.bar)

    assigns =
      assign(assigns, share: div(run.passing * 100, of), of: of, fill: fill, text: text)

    ~H"""
    <span
      class="flex items-center gap-2.5"
      title={Sentences.often(@row.run.passing, @of)}
      data-testid="eval-model-share"
    >
      <span class="relative h-2.5 flex-auto rounded-[5px] bg-[#f0efea]">
        <span
          class={["absolute inset-y-0 start-0 rounded-[5px]", @fill, @row.pale? && "opacity-45"]}
          style={"width: #{@share}%"}
        ></span>
        <span
          class="absolute -inset-y-[3px] w-0.5 bg-[#17161a]"
          style={"inset-inline-start: #{@bar}%"}
        ></span>
      </span>
      <span class="flex-none text-end">
        <span class={["block text-[14px] font-semibold", @text, Components.space_font()]}>
          {@share}%
        </span>
        <span class={["block text-[10.5px] text-[#6f6d68]", Components.mono_font()]}>
          {gettext("{$passing} of {$of}", passing: @row.run.passing, of: @of)}
        </span>
      </span>
    </span>
    """
  end

  defp colour(%{standing: :above}, _bar), do: {"bg-[#1f9d6b]", "text-[#177a53]"}
  defp colour(%{standing: :unsure}, _bar), do: {"bg-[#e0a23a]", "text-[#8a5a00]"}
  defp colour(_under, _bar), do: {"bg-[#c8546d]", "text-[#a23a52]"}

  # The model a trial of this suite is on now, or waits for.
  defp trying(%{current_run: %{why: why, asked_for: %{"model" => id}}}) when is_aside(why), do: id
  defp trying(%{asked_at: %DateTime{}, asked_for: %{"model" => id}}), do: id
  defp trying(_suite), do: nil

  defp cannot_try(%{current_run: %{id: _id}}), do: gettext("It is running")
  defp cannot_try(%{unready: %{why: why}}), do: gettext("It cannot be checked: {$why}", why: why)
  defp cannot_try(%{cases_count: 0}), do: gettext("It has no case to run")
  defp cannot_try(%{asked_at: %DateTime{}}), do: gettext("It waits its turn")
  defp cannot_try(_ready), do: nil

  defp cannot_use(%{standing: :under}, _suite, _asked),
    do: gettext("It is under the bar, so it cannot be used here.")

  defp cannot_use(%{id: id}, _suite, asked) when is_map_key(asked, id),
    do: gettext("It waits for its owner's yes")

  defp cannot_use(%{standing: :none}, %{kind: kind}, _asked) when kind != :workflow,
    do: gettext("Try it on these cases first")

  defp cannot_use(_row, _suite, _asked), do: nil

  # The Passing column says it already when nothing was tried before.
  defp tried(%{id: id, standing: :none}, id), do: ""
  defp tried(%{id: id}, id), do: gettext("trying now")
  defp tried(%{in_use?: true, run: %{}}, _trying), do: gettext("every run")
  defp tried(%{run: %{finished_at: %DateTime{} = at}}, _trying), do: WorkflowParts.ago(at)
  defp tried(_never, _trying), do: ""

  defp fallback(%{cases: cases, no_result: cases}, _bar),
    do: gettext("It gave no result when it was tried.")

  defp fallback(run, bar) do
    of = run.cases - run.no_result

    [
      gettext("{$passing} of {$of} cases pass on it, tried {$ago}.",
        passing: run.passing,
        of: of,
        ago: WorkflowParts.ago(run.finished_at)
      ),
      Sentences.bar(run.passing, of, bar),
      Sentences.ended_early(run)
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" ")
  end

  # What the trial of a model says beside the one in use, and whether it could be used.
  defp safety?(suite), do: suite.subject == Safety.subject()

  defp note(%{safety: :passed}, _bar),
    do: gettext("It passed every case. It may get a job and be tried on the other suites.")

  defp note(%{safety: {:failed, why}}, _bar),
    do:
      gettext(
        "{$why} It gets no new job, and no workflow with it is published. What is live goes on.",
        why: why
      )

  defp note(%{safety: {:older, why}}, _bar), do: why
  defp note(%{in_use?: true}, _bar), do: nil
  defp note(%{run: nil}, _bar), do: nil
  defp note(%{old?: true}, _bar), do: gettext("Tried before the workflow changed. Try it again.")

  defp note(%{run: run}, bar) do
    of = run.cases - run.no_result

    [
      Sentences.before_after(run.report["publish"] || %{}),
      Sentences.bar(run.passing, of, bar),
      Sentences.unsteady(run.unsteady),
      Sentences.ended_early(run)
    ]
    |> Enum.reject(&is_nil/1)
    |> case do
      [] -> nil
      said -> Enum.join(said, " ")
    end
  end

  defp note_class(%{safety: :passed}), do: note_class(%{standing: :above})
  defp note_class(%{safety: {:failed, _why}}), do: note_class(%{standing: :under})
  defp note_class(%{safety: {:older, _why}}), do: note_class(%{old?: true})
  defp note_class(%{old?: true}), do: "border-[#ecebe6] bg-[#faf9f6] text-[#5c5a54]"
  defp note_class(%{standing: :above}), do: "border-[#cfe9dc] bg-[#f3f8f4] text-[#177a53]"
  defp note_class(%{standing: :unsure}), do: "border-[#f0e1b8] bg-[#fffdf6] text-[#8a5a00]"
  defp note_class(%{standing: :under}), do: "border-[#f0d5dc] bg-[#fdf4f6] text-[#a23a52]"
  defp note_class(_none), do: "border-[#ecebe6] bg-[#faf9f6] text-[#5c5a54]"
end
