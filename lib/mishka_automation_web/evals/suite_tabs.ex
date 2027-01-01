# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Evals.SuiteTabs do
  @moduledoc """
  The tabs of an eval suite's page (#69, #242, design board Suite), each a `:tab` part of
  `automation.eval_suite` (`MishkaAutomation.Hooks.EvalSuitePage.tabs/0`), given the suite as
  `record` and the page's `context`:

    * `cases/1`: All, Do not pass, Pass and Held back, a search of the names and questions, and
      the cases' table (`MishkaAutomation.EvalCase`'s `:eval_cases`), driven by the page's
      address (`show`, `q`);
      A workflow's suite has "Wait for you" beside them for who may change it (#331): the runs a
      person has not read yet (`MishkaAutomation.EvalCandidate`'s `:eval_candidates`), with Read your
      runs;
    * `runs/1`: the runs' table (`MishkaAutomation.EvalRun`'s `:eval_runs`);
    * `settings/1`: the suite's settings form (`MishkaAutomation.Evals.Page.SettingsForm`),
      its cases as a file (`MishkaAutomation.Evals.CasesFile`) and Delete, for a person who may
      change the suite; others read the settings.

  ## Test ids

  `eval-cases-show-<key>`, `eval-cases-search`, `eval-cases-read`, `eval-settings`, `eval-settings-save`,
  `eval-settings-read`, `eval-settings-file`, `eval-cases-export`, `eval-cases-import`,
  `eval-settings-delete`, `eval-settings-dirty`, `eval-settings-discard`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals
  alias MishkaAutomation.Evals.Page.SettingsForm
  alias MishkaAutomation.Evals.Sealed
  alias MishkaAutomation.Meanwhile
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Settings.SiteLimits
  alias MishkaAutomationWeb.{Components, Design, Routes}
  alias MishkaAutomationWeb.Evals.Words

  @shows [
    {"all", gettext_noop("All")},
    {"failing", gettext_noop("Do not pass")},
    {"passing", gettext_noop("Pass")},
    {"held", gettext_noop("Held back")},
    {"wrong", gettext_noop("Marked as wrong")}
  ]

  @doc "The Cases tab."
  @spec cases(map()) :: Phoenix.LiveView.Rendered.t()
  def cases(assigns) do
    filters = assigns.context.filters
    reads? = assigns.record.kind == :workflow and assigns.context.may_manage?

    shown =
      if(filters["show"] == "wait" and not reads?, do: "all", else: filters["show"] || "all")

    assigns =
      assigns
      |> assign(:shown, shown)
      |> assign(:tried, assigns.context[:tried])
      |> assign(:q, filters["q"] || "")
      |> assign(
        :shows,
        for(
          {key, label} <- @shows,
          do: {key, Gettext.dgettext(MishkaCmsCore.Gettext, "default", label)}
        ) ++
          if(reads?,
            do: [{"wait", gettext("Wait for you {$n}", n: assigns.context.waiting)}],
            else: []
          )
      )

    ~H"""
    <section class="rounded-2xl border border-[#ecebe6] bg-white p-4">
      <div class="mb-3 flex flex-wrap items-center gap-2">
        <div
          class="inline-flex rounded-[10px] border border-[#ecebe6] bg-[#faf9f6] p-0.5"
          role="tablist"
        >
          <.link
            :for={{key, label} <- @shows}
            patch={path(@context.at, Map.put(@context.filters, "show", key))}
            role="tab"
            aria-selected={to_string(@shown == key)}
            class={[
              "rounded-lg px-3 py-1.5 text-[12px] font-bold no-underline",
              (@shown == key && "bg-white text-[#17161a] shadow-[0_1px_2px_rgba(30,28,24,0.08)]") ||
                "text-[#6f6d68]"
            ]}
            data-testid={"eval-cases-show-" <> key}
          >
            {label}
          </.link>
        </div>
        <Components.action_button
          :if={@shown == "wait"}
          class="ms-auto"
          icon="eye"
          phx-click="eval_read_runs"
          phx-disable-with={gettext("Looking…")}
          data-testid="eval-cases-read"
        >
          {gettext("Read your runs")}
        </Components.action_button>
        <form
          :if={@shown != "wait"}
          id="eval-cases-search-form"
          phx-submit="eval_cases_search"
          phx-change="eval_cases_search"
          class="ms-auto min-w-[200px] flex-[0_1_280px]"
        >
          <input
            type="search"
            name="q"
            value={@q}
            phx-debounce="300"
            maxlength="120"
            placeholder={gettext("Search the cases")}
            aria-label={gettext("Search the cases")}
            class="h-9 w-full rounded-[10px] border border-[#ecebe6] bg-white px-3 text-[12.5px] font-medium text-[#17161a]"
            data-testid="eval-cases-search"
          />
        </form>
      </div>
      <Components.drawer_note
        :if={worn = Sealed.worn(@record.worn_count)}
        tone={:warn}
        class="mb-3"
        testid="eval-cases-worn"
      >
        {worn}
      </Components.drawer_note>
      <Components.drawer_note
        :if={@shown != "wait" and @tried}
        class="mb-3"
        testid="eval-cases-tried"
      >
        {gettext(
          "\"Not run yet\" here means that the suite did not run by itself. What each case answered when {$model} was tried is in that run.",
          model: @tried.model
        )}
        <button
          type="button"
          phx-click="eval_run"
          phx-value-id={@tried.id}
          class="cursor-pointer border-0 bg-transparent p-0 font-[inherit] font-extrabold text-[#4f4bcc]"
          data-testid="eval-cases-tried-open"
        >
          {gettext("Open that run")}
        </button>
      </Components.drawer_note>
      <.live_component
        :if={@shown == "wait"}
        module={MishkaGervaz.Table.Web.Live}
        id="eval-candidates"
        resource={MishkaAutomation.EvalCandidate}
        current_user={@context.actor}
        fixed_filters={%{suite: @record.id}}
      />
      <.live_component
        :if={@shown != "wait"}
        module={MishkaGervaz.Table.Web.Live}
        id={cases_table()}
        resource={MishkaAutomation.EvalCase}
        current_user={@context.actor}
        fixed_filters={%{suite: @record.id}}
        url_state={@context.cases_state}
      />
    </section>
    """
  end

  @doc "The id of the table of the Cases tab, which the page reads again after a run."
  @spec cases_table() :: String.t()
  def cases_table, do: "eval-cases"

  @doc "The Runs tab."
  @spec runs(map()) :: Phoenix.LiveView.Rendered.t()
  def runs(assigns) do
    ~H"""
    <section class="rounded-2xl border border-[#ecebe6] bg-white p-4">
      <.live_component
        module={MishkaGervaz.Table.Web.Live}
        id="eval-runs"
        resource={MishkaAutomation.EvalRun}
        current_user={@context.actor}
        fixed_filters={%{suite: @record.id}}
      />
      <p
        class="m-0 px-1 pt-3 text-[11.5px] font-medium text-[#6f6d68]"
        data-testid="eval-runs-kept"
      >
        {gettext("A run stays with its counts. What each case answered is kept for {$days} days.",
          days: SiteLimits.eval_days(@record.site_id)
        )}
      </p>
    </section>
    """
  end

  @doc "What the settings form (`MishkaAutomation.Evals.Page.SettingsForm`) opens with for `suite`."
  @spec settings_defaults(struct()) :: map()
  def settings_defaults(suite) do
    kept = SettingsForm.Save.kept(suite)

    %{
      suite_id: suite.id,
      opened: Meanwhile.opened(kept),
      site_id: suite.site_id,
      subject: suite.subject,
      kind: suite.kind,
      name: suite.name,
      proves: suite.proves,
      bar: to_string(suite.bar),
      stops: to_string(suite.stops),
      runs_on: to_string(suite.runs_on),
      after_changes: suite.after_changes,
      tries: to_string(kept.tries),
      cap:
        if(suite.cap,
          do: suite.cap |> Decimal.normalize() |> Decimal.to_string(:normal),
          else: ""
        ),
      read_as_me: false
    }
  end

  @doc "The Settings tab."
  @spec settings(map()) :: Phoenix.LiveView.Rendered.t()
  def settings(%{context: %{may_manage?: true}} = assigns) do
    suite = assigns.record

    assigns =
      assign(assigns,
        form_id: "eval-settings-form-#{assigns.context.form_round}",
        defaults: settings_defaults(suite)
      )

    ~H"""
    <section class="rounded-2xl border border-[#ecebe6] bg-white p-4" data-testid="eval-settings">
      <header class="mb-3 flex flex-wrap items-center justify-between gap-2.5">
        <div>
          <h2 class="m-0 text-[13px] font-bold text-[#17161a]">{gettext("Settings")}</h2>
          <p class="m-0 mt-1 text-[12px] font-medium text-[#6f6d68]">
            {gettext("What it proves, when it runs and what a failure stops.")}
          </p>
        </div>
        <Components.pill
          :if={@context.settings_dirty?}
          entry={Map.put(Design.tone(:warn), :label, gettext("Changes not saved"))}
          testid="eval-settings-dirty"
        />
      </header>
      <p class="m-0 mb-3 text-[12.5px] font-medium text-[#6f6d68]">
        {reads_as(@record)}
      </p>
      <p
        :if={Evals.every_case?(@record.subject)}
        class="m-0 mb-3 text-[12.5px] font-semibold text-[#17161a]"
        data-testid="eval-settings-every-case"
      >
        {gettext("It passes when every case passes. That cannot be changed.")}
      </p>
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={SettingsForm}
        current_user={@context.actor}
        submit={:external}
        defaults={@defaults}
        notify_dirty
      />
      <div class="mt-3 flex justify-end gap-2">
        <Components.action_button
          phx-click="eval_settings_discard"
          data-testid="eval-settings-discard"
        >
          {gettext("Discard")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          phx-disable-with={gettext("Saving…")}
          data-testid="eval-settings-save"
        >
          {gettext("Save changes")}
        </Components.action_button>
      </div>
    </section>
    <section
      class="mt-3 flex flex-wrap items-center justify-between gap-3 rounded-2xl border border-[#ecebe6] bg-white p-4"
      data-testid="eval-settings-file"
    >
      <div class="min-w-0 flex-[1_1_320px]">
        <h2 class="m-0 text-[13px] font-bold text-[#17161a]">{gettext("Its cases as a file")}</h2>
        <p class="m-0 mt-1 text-[12px] font-medium text-[#6f6d68]">
          {gettext("Cases are data. A plugin ships them the same way.")}
          {gettext("Private details are written over in the file.")}
        </p>
      </div>
      <div class="flex flex-wrap gap-2">
        <Components.action_button
          :if={@record.cases_count > 0}
          icon="download"
          href={Routes.eval_cases_path(@record.id)}
          download
          phx-click="eval_cases_exported"
          data-testid="eval-cases-export"
        >
          {gettext("Export the cases")}
        </Components.action_button>
        <Components.action_button
          icon="upload"
          phx-click="eval_import"
          data-testid="eval-cases-import"
        >
          {gettext("Import cases")}
        </Components.action_button>
      </div>
    </section>
    <section
      class="mt-3 flex flex-wrap items-center justify-between gap-3 rounded-2xl border border-[#ecebe6] bg-white p-4"
      data-testid="eval-settings-delete"
    >
      <div class="min-w-0 flex-[1_1_320px]">
        <h2 class="m-0 text-[13px] font-bold text-[#17161a]">{gettext("Delete this suite")}</h2>
        <p class="m-0 mt-1 text-[12px] font-medium text-[#6f6d68]">{delete_text(@record.kind)}</p>
      </div>
      <Components.action_button
        :if={@record.kind == :made}
        variant={:danger_outline}
        icon="trash"
        phx-click="eval_delete"
        data-testid="eval-suite-delete"
      >
        {gettext("Delete it")}
      </Components.action_button>
    </section>
    """
  end

  def settings(assigns) do
    assigns = assign(assigns, :changes, changes(assigns.record.subject))

    ~H"""
    <section class="rounded-2xl border border-[#ecebe6] bg-white p-4" data-testid="eval-settings-read">
      <dl class="m-0 grid grid-cols-[180px_1fr] gap-x-4 gap-y-2 text-[12.5px] max-[640px]:grid-cols-1">
        <dt class="font-medium text-[#6f6d68]">{gettext("It passes when")}</dt>
        <dd class="m-0 font-semibold">{passes_when(@record)}</dd>
        <dt class="font-medium text-[#6f6d68]">{gettext("A failure stops")}</dt>
        <dd class="m-0 font-semibold">{Words.stops(@record.stops)}</dd>
        <dt class="font-medium text-[#6f6d68]">{gettext("It runs")}</dt>
        <dd class="m-0 font-semibold">{Words.runs_on(@record.runs_on)}</dd>
        <dt :if={@changes} class="font-medium text-[#6f6d68]">{gettext("Run again after")}</dt>
        <dd :if={@changes} class="m-0 font-semibold">
          {gettext("{$n} {$changes}", n: @record.after_changes, changes: @changes)}
        </dd>
      </dl>
      <p class="m-0 mt-3 text-[12px] font-medium text-[#6f6d68]">
        {reads_as(@record)}
      </p>
    </section>
    """
  end

  # What the suite's subject counts, "new notes", nil for one that counts nothing.
  defp changes(subject) do
    case Plugins.fetch(:eval_subjects, subject) do
      {:ok, module} -> Map.get(module.info(), :changes)
      :error -> nil
    end
  end

  defp delete_text(:made),
    do:
      gettext("Its cases, its settings and every result are removed. This cannot be taken back.")

  defp delete_text(:workflow),
    do: gettext("It belongs to its workflow, and goes when the workflow is deleted.")

  defp delete_text(_part),
    do: gettext("A suite of a part cannot be deleted. Change what it stops instead.")

  # The person it reads as, as the one who looks may read them: a master is "a master's account" to a
  # site's people (`MishkaAutomation.People`).
  defp reads_as(%{reader_text: name}) when is_binary(name) do
    case name == MishkaAutomation.People.a_master() do
      true ->
        gettext("It reads as a master's account: it finds only what they may find.")

      false ->
        gettext("It reads as {$person}: it finds only what they may find.", person: name)
    end
  end

  defp reads_as(_suite),
    do: gettext("It reads as nobody yet. Run it now to read as you.")

  defp path(at, filters) do
    query =
      filters
      |> Map.put("tab", "cases")
      |> Map.reject(fn {key, value} ->
        value in [nil, ""] or (key == "show" and value == "all")
      end)

    Routes.eval_suite_path(at) <> "?" <> URI.encode_query(Enum.sort(query))
  end

  defp passes_when(suite) do
    case Evals.bar(suite) do
      100 -> gettext("Every case passes")
      bar -> gettext("{$bar}% of its cases pass", bar: bar)
    end
  end
end
