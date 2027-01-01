# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Evals.CaseDrawer do
  @moduledoc """
  The body of a case's drawer on an eval suite's page (#330, design board Suite): what it is handed,
  what a good answer has, what it gave last time, its history, and what a person may do with it.

  The suite of a workflow shows the whole input as data; another subject says it in its own words
  (`MishkaAutomation.Evals.asks/2`), with all of it folded under them. Each try (`t:try/0`) is shown apart:
  how it went, how long it took, what it cost, the sentence of each check, and what was answered, the data
  of it folded. A search has one answer and a place in it, so it says the one sentence that decided and what
  came before.

  Under them stands what it gave on other models, the newest try of each, whether the whole suite was tried on
  that model or this case alone (`eval_case_model`). None of it counts in the suite's own result.

  `kase` is a `MishkaAutomation.EvalCase` with its `last_result`, and in its metadata `:names`,
  `:history` and `:tried` (`read/3`).

  ## Test ids

  `eval-case-drawer-body`, `eval-case-input`, `eval-case-input-whole`, `eval-case-check`,
  `eval-case-names`, `eval-case-try`, `eval-case-said`, `eval-case-answered`, `eval-case-got`,
  `eval-case-got-whole`, `eval-case-got-link`, `eval-case-expected`, `eval-case-above`, `eval-case-history`,
  `eval-case-kept`, `eval-case-run`, `eval-case-edit`, `eval-case-fetch`, `eval-case-hold`,
  `eval-case-remove`, `eval-case-wrong`, `eval-case-wrong-said`, `eval-case-right`, `eval-case-model`,
  `eval-case-models`, `eval-case-tried`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{EvalCase, EvalResult, Evals, Plugins}
  alias MishkaAutomation.Evals.Check.Read
  alias MishkaAutomation.Evals.{OfRun, OnModel, Runner, Verdict, Why}
  alias MishkaAutomation.Learning.LessonPick
  alias MishkaAutomationWeb.Checks.Section
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Evals.Words
  alias MishkaAutomationWeb.Templates.WorkflowParts

  @past 10

  @typedoc "One try of a result: how it went, its checks, and what the workflow answered."
  @type try :: %{
          n: pos_integer(),
          status: String.t() | nil,
          ms: integer() | nil,
          cost: Decimal.t() | nil,
          verdicts: [Verdict.t()],
          answered: answered() | nil
        }

  @typedoc """
  What was answered: the fields of each step as a person reads them, all of it as data, and the page where the
  work itself is, when its subject names one (`c:MishkaAutomation.Evals.Subject.shown/1`).
  """
  @type answered :: %{
          parts: [%{name: String.t() | nil, fields: [{String.t() | nil, String.t()}]}],
          whole: String.t(),
          link: %{label: String.t(), path: String.t()} | nil
        }

  @doc "The case `id` of `suite` as `actor` may read it, with all the drawer shows; nil for none."
  @spec read(struct(), String.t(), map()) :: EvalCase.t() | nil
  def read(suite, id, actor) do
    opts = [actor: actor, tenant: suite.site_id]

    with {:ok, _uuid} <- Ecto.UUID.cast(id),
         {:ok, %EvalCase{} = kase} <-
           EvalCase
           |> Ash.Query.filter(id == ^id and suite_id == ^suite.id)
           |> Ash.Query.load([:last_result])
           |> Ash.read_one(opts) do
      place = Evals.place(suite.subject, kase.input, %{actor: actor, site_id: suite.site_id})
      names = Evals.named([kase], actor)

      kase
      |> Ash.Resource.put_metadata(:place, place)
      |> Ash.Resource.put_metadata(:names, names[kase.id] || [])
      |> Ash.Resource.put_metadata(:history, history(kase, opts))
      |> Ash.Resource.put_metadata(:tried, tried(suite, kase, opts))
    else
      _none -> nil
    end
  end

  defp history(kase, opts) do
    EvalResult
    |> Ash.Query.filter(
      case_id == ^kase.id and (run.why not in ^Why.aside() or run.state == :done)
    )
    |> Ash.Query.select([:id, :state])
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(@past)
    |> Ash.read!(opts)
    |> Enum.frequencies_by(& &1.state)
  end

  # The newest result on each model it was tried on, beside what runs now.
  defp tried(suite, kase, opts) do
    if OnModel.tries?(suite) do
      EvalResult
      |> Ash.Query.filter(case_id == ^kase.id and run.why == "model")
      |> Ash.Query.select([:id, :state, :change, :verdicts, :cost, :inserted_at])
      |> Ash.Query.load(run: [:model])
      |> Ash.Query.sort(inserted_at: :desc)
      |> Ash.Query.limit(@past)
      |> Ash.read!(opts)
      |> Enum.uniq_by(& &1.run.model)
    else
      []
    end
  end

  @doc "The body of the drawer."
  attr(:suite, :map, required: true)
  attr(:kase, :map, required: true)
  attr(:may?, :boolean, required: true)
  attr(:edits?, :boolean, required: true)

  attr(:user, :map,
    default: nil,
    doc: "who reads it: what could fix a failed one is theirs to open"
  )

  @spec case_drawer(map()) :: Phoenix.LiveView.Rendered.t()
  def case_drawer(assigns) do
    kase = assigns.kase
    result = loaded(kase.last_result)
    verdict = Words.verdict(result)
    tries = tries(result, kase, assigns.suite.subject)

    assigns =
      assigns
      |> assign(:result, result)
      |> assign(:verdict, verdict)
      |> assign(:tries, if(searched?(verdict, tries), do: [], else: tries))
      |> assign(:checks, checks(assigns.suite, kase))
      |> assign(:place, kase.__metadata__[:place])
      |> assign(:names, kase.__metadata__[:names] || [])
      |> assign(:history, kase.__metadata__[:history] || %{})
      |> assign(:kept, kept(kase))
      |> assign(:tried, kase.__metadata__[:tried] || [])
      |> assign(:fixes, fixes(assigns.suite, kase, result, assigns[:user]))
      |> assign(:tries_case?, OnModel.tries_case?(assigns.suite))
      |> assign(:whole?, Evals.every_case?(assigns.suite.subject))

    ~H"""
    <div class="flex flex-col gap-4 text-[12.5px]" data-testid="eval-case-drawer-body">
      <Components.drawer_section title={gettext("Input")} testid="eval-case-input">
        <Components.drawer_code
          :if={@suite.kind == :workflow}
          id="eval-case-input-copy"
          title={gettext("What it is started with")}
          code={pretty(shown(@kase.input))}
        />
        <p :if={@suite.kind != :workflow} class="m-0 font-semibold text-[#17161a]">
          {Evals.asks(@suite.subject, @kase.input)}
        </p>
        <details
          :if={@suite.kind != :workflow and map_size(@kase.input) > 0}
          class="mt-2"
          data-testid="eval-case-input-whole"
        >
          <summary class="cursor-pointer text-[11.5px] font-bold text-[#4f4bcc]">
            {gettext("All it is handed")}
          </summary>
          <div class="mt-1.5"><Components.drawer_code code={pretty(shown(@kase.input))} /></div>
        </details>
        <p :if={@place} class="m-0 mt-1 text-[#6f6d68]">
          {gettext("Asked in {$place}", place: @place)}
        </p>
      </Components.drawer_section>

      <Components.drawer_section title={gettext("What a good answer has")}>
        <p
          :for={check <- @checks}
          class="m-0 mt-1 font-semibold text-[#17161a] [overflow-wrap:anywhere]"
          data-testid="eval-case-check"
        >
          {check.expects}
        </p>
        <ul
          :if={@names != []}
          class="m-0 mt-1 flex list-none flex-col gap-1 p-0"
          data-testid="eval-case-names"
        >
          <li :for={name <- @names} class="flex items-center gap-1.5 text-[#17161a]">
            <Components.glyph name="book" size={12} />
            <span class="min-w-0 [overflow-wrap:anywhere]">{name}</span>
          </li>
        </ul>
      </Components.drawer_section>

      <Components.drawer_section title={gettext("What it gave last time")}>
        <p class="m-0 font-bold text-[#17161a]">{Words.case_result(@result)}</p>
        <p
          :if={@verdict && @tries == []}
          class="m-0 mt-1 text-[#3a382f]"
          data-testid="eval-case-expected"
        >
          {@verdict.reason}
        </p>
        <div :if={@tries != []} class="mt-2 flex flex-col gap-2">
          <.one_try :for={try <- @tries} try={try} alone?={match?([_only], @tries)} />
        </div>
        <section :if={above(@verdict) != []} data-testid="eval-case-above">
          <h4 class="m-0 mt-2 text-[11px] font-bold text-[#6f6d68]">
            {(@verdict.measure && gettext("Above it")) || gettext("What came instead")}
          </h4>
          <ol class="m-0 mt-1 ps-5 text-[#3a382f]">
            <li :for={title <- above(@verdict)}>{title}</li>
          </ol>
        </section>
      </Components.drawer_section>

      <Components.drawer_section
        :if={@fixes != []}
        title={gettext("What could fix it")}
        testid="eval-case-fixes"
      >
        <div class="flex flex-wrap gap-2">
          <Components.action_button
            :for={{key, words, path} <- @fixes}
            navigate={path}
            data-testid={"eval-case-fix-" <> key}
          >
            {words}
          </Components.action_button>
        </div>
      </Components.drawer_section>

      <Components.drawer_section
        :if={@tried != []}
        title={gettext("On other models")}
        testid="eval-case-models"
      >
        <ul class="m-0 flex list-none flex-col gap-1.5 p-0">
          <li
            :for={result <- @tried}
            class="flex items-center gap-2 text-[#3a382f]"
            data-testid="eval-case-tried"
            data-status={result.state}
          >
            <.mark status={to_string(result.state)} />
            <span class="min-w-0 flex-auto [overflow-wrap:anywhere]">
              <span class="font-bold text-[#17161a]">{result.run.model}</span>
              · {Words.case_result(result)}
            </span>
            <span class={["flex-none text-[11px] text-[#6f6d68]", Components.mono_font()]}>
              {WorkflowParts.ago(result.inserted_at)}{result.cost &&
                " · " <> Words.cost(result.cost)}
            </span>
          </li>
        </ul>
        <p class="m-0 mt-1.5 text-[11.5px] text-[#6f6d68]">
          {gettext("Tried to compare. It does not count in the result of the suite.")}
        </p>
      </Components.drawer_section>

      <Components.drawer_section title={gettext("Its history")} testid="eval-case-history">
        <Components.drawer_rows rows={[
          {gettext("Last {$n} runs", n: past()), Words.history(@history)},
          {gettext("Decided by"), Words.grader(@kase)},
          {gettext("Set"), (@kase.held && gettext("Held back")) || gettext("For learning")},
          {gettext("Added from"), Words.origin(@kase)},
          {gettext("Added"), WorkflowParts.ago(@kase.inserted_at)}
        ]} />
      </Components.drawer_section>

      <Components.drawer_note :if={@result && @result.change == :broke} tone={:warn}>
        {gettext("It passed before and does not pass now. That counts as \"got worse\".")}
      </Components.drawer_note>
      <Components.drawer_note :if={@kept} tone={:info} testid="eval-case-kept">
        {gettext(
          "It keeps what was read outside {$when}, so every try reads the same and nothing is asked twice.",
          when: WorkflowParts.ago(@kept)
        )}
      </Components.drawer_note>
      <Components.drawer_note :if={@kase.wrong_at} tone={:warn} testid="eval-case-wrong-said">
        {gettext("Marked as wrong {$when}: \"{$why}\" It does not run and does not count.",
          when: WorkflowParts.ago(@kase.wrong_at),
          why: @kase.wrong_why
        )}
        <span :if={@kase.origin == :plugin and @kase.source}>
          {gettext("{$plugin} ships it: tell its author. When they change it, it counts again.",
            plugin: Words.source(@kase.source)
          )}
        </span>
      </Components.drawer_note>
      <Components.drawer_note :if={@kase.origin == :plugin and is_nil(@kase.wrong_at)} tone={:info}>
        {gettext(
          "It comes from \"{$source}\". It can be held back, never changed or removed here.",
          source: Words.origin(@kase)
        )}
      </Components.drawer_note>

      <div :if={@may?} class="flex flex-wrap gap-2">
        <Components.action_button
          :if={@kase.wrong_at}
          variant={:primary}
          phx-click="eval_case_right"
          data-testid="eval-case-right"
        >
          {gettext("It is right")}
        </Components.action_button>
        <Components.action_button
          :if={is_nil(@kase.wrong_at)}
          variant={:primary}
          icon="play"
          phx-click="eval_case_run"
          phx-disable-with={gettext("Starting…")}
          data-testid="eval-case-run"
        >
          {(@result && gettext("Run it again")) || gettext("Run this case")}
        </Components.action_button>
        <Components.action_button
          :if={is_nil(@kase.wrong_at) and @tries_case?}
          icon="beaker"
          phx-click="eval_case_model"
          data-testid="eval-case-model"
        >
          {gettext("Run it on another model")}
        </Components.action_button>
        <Components.action_button
          :if={@kase.origin in [:hand, :run] and @edits?}
          icon="edit"
          phx-click="eval_case_edit"
          data-testid="eval-case-edit"
        >
          {gettext("Edit")}
        </Components.action_button>
        <Components.action_button
          :if={@kept}
          icon="loop"
          phx-click="eval_case_fetch"
          data-testid="eval-case-fetch"
        >
          {gettext("Fetch it again")}
        </Components.action_button>
        <Components.action_button phx-click="eval_case_hold" data-testid="eval-case-hold">
          {(@kase.held && gettext("Use it for training again")) || gettext("Hold it back")}
        </Components.action_button>
        <Components.action_button
          :if={is_nil(@kase.wrong_at) and not @whole?}
          phx-click="eval_case_wrong"
          data-testid="eval-case-wrong"
        >
          {gettext("This example is wrong")}
        </Components.action_button>
        <Components.action_button
          :if={@kase.origin in [:hand, :run]}
          variant={:danger_outline}
          icon="trash"
          phx-click="eval_case_remove"
          data-testid="eval-case-remove"
        >
          {gettext("Remove")}
        </Components.action_button>
      </div>
    </div>
    """
  end

  attr(:try, :map, required: true)
  attr(:alone?, :boolean, required: true)

  defp one_try(assigns) do
    assigns = assign(assigns, :counting, Verdict.counting(assigns.try.verdicts))

    ~H"""
    <article
      class="rounded-xl border border-[#ecebe6] bg-white px-3 py-2.5"
      data-testid="eval-case-try"
      data-status={@try.status}
    >
      <header class="flex items-center gap-2">
        <.mark status={@try.status} />
        <span class="font-bold text-[#17161a]">
          {(@alone? && Words.try_result(@try.status)) ||
            gettext("Try {$n}: {$result}", n: @try.n, result: Words.try_result(@try.status))}
        </span>
        <span class={["ms-auto text-[11px] text-[#6f6d68]", Components.mono_font()]}>
          {Words.time(@try.ms)}{@try.cost && " · " <> Words.cost(@try.cost)}
        </span>
      </header>
      <ul class="m-0 mt-1.5 flex list-none flex-col gap-1 p-0">
        <li
          :for={verdict <- @try.verdicts}
          class="flex items-start gap-2 text-[#3a382f]"
          data-testid="eval-case-said"
          data-status={verdict.status}
        >
          <.mark status={(verdict in @counting && to_string(verdict.status)) || told(verdict.status)} />
          <span class="min-w-0 [overflow-wrap:anywhere]">
            {verdict.reason}
            <q
              :if={words = verdict.evidence["words"]}
              class="mt-0.5 block text-[#6f6d68]"
              data-testid="eval-case-words"
            >{words}</q>
            <span
              :if={!verdict.counts}
              class="mt-0.5 block text-[#8a5a00]"
              data-testid="eval-case-untested"
            >
              {gettext(
                "The judge said this. It does not count yet: it has not agreed with enough answers your people marked."
              )}
            </span>
            <span
              :if={aside = aside(verdict, @try, @counting)}
              class="text-[#6f6d68]"
            >
              {aside}
            </span>
          </span>
        </li>
      </ul>
      <section :if={@try.answered} class="mt-2" data-testid="eval-case-answered">
        <h4 class="m-0 text-[11px] font-bold text-[#6f6d68]">{gettext("Got")}</h4>
        <div
          :for={part <- @try.answered.parts}
          class="mt-1 max-h-72 overflow-y-auto"
          data-testid="eval-case-got"
        >
          <p :if={part.name} class="m-0 font-bold text-[#17161a]">{part.name}</p>
          <p
            :for={{field, text} <- part.fields}
            class="m-0 mt-0.5 whitespace-pre-line text-[#3a382f] [overflow-wrap:anywhere]"
            phx-no-format
          ><span :if={field} class="font-semibold text-[#6f6d68]">{field}: </span>{text}</p>
        </div>
        <.link
          :if={@try.answered.link}
          navigate={@try.answered.link.path}
          class="mt-1.5 inline-block text-[11.5px] font-bold text-[#4f4bcc]"
          data-testid="eval-case-got-link"
        >
          {@try.answered.link.label}
        </.link>
        <details class="mt-1.5" data-testid="eval-case-got-whole">
          <summary class="cursor-pointer text-[11.5px] font-bold text-[#4f4bcc]">
            {gettext("All of it, as data")}
          </summary>
          <div class="mt-1.5"><Components.drawer_code code={@try.answered.whole} /></div>
        </details>
      </section>
    </article>
    """
  end

  @doc "The board's round mark of a case or a check: a tick, a cross, or empty for what gave no result."
  attr(:status, :string, default: nil)

  @spec mark(map()) :: Phoenix.LiveView.Rendered.t()
  def mark(assigns) do
    ~H"""
    <span
      class={[
        "mt-px flex size-[15px] flex-none items-center justify-center rounded-full text-[9px] leading-none font-bold text-white",
        colour(@status)
      ]}
      aria-hidden="true"
    >
      {sign(@status)}
    </span>
    """
  end

  defp colour("pass"), do: "bg-[#1f9d6b]"
  defp colour("fail"), do: "bg-[#c8546d]"
  defp colour("unsteady"), do: "bg-[#e0a23a]"
  defp colour("running"), do: "bg-[#6d69e6] [animation:mk-pulse_1s_infinite]"
  defp colour(_none), do: "bg-[#d6d3cb]"

  # What is said beside a rule that did not hold, when it did not decide the case.
  defp aside(verdict, try, counting) do
    cond do
      verdict.status != :fail or not verdict.counts ->
        nil

      verdict not in counting ->
        optional(try)

      try.status == "pass" ->
        gettext("Enough of the judge's rules hold, so the case still passes.")

      true ->
        nil
    end
  end

  # A run kept from before says how it was judged then.
  defp optional(%{status: "fail", verdicts: verdicts}) do
    if Runner.status(verdicts) == :pass,
      do: gettext("This rule is optional now. When this ran, it still counted."),
      else: gettext("This rule is optional, so it does not count.")
  end

  defp optional(_try), do: gettext("This rule is optional, so it does not count.")

  # A rule that does not count is never the red of one that does.
  defp told(:fail), do: "unsteady"
  defp told(status), do: to_string(status)

  defp sign("pass"), do: "✓"
  defp sign("fail"), do: "×"
  defp sign("unsteady"), do: "!"
  defp sign("running"), do: "…"
  defp sign(_none), do: ""

  @doc "The tries of a `result` of `kase`, each with its checks; none for a result that keeps none."
  @spec tries(struct() | nil, struct(), String.t() | nil) :: [try()]
  def tries(result, kase, subject \\ nil)

  def tries(%{tries: [_first | _rest] = tries, verdicts: verdicts}, kase, subject) do
    said = verdicts |> Enum.map(&Verdict.load/1) |> Enum.group_by(& &1.try)

    for %{"try" => n} = try <- tries do
      %{
        n: n,
        status: try["status"],
        ms: try["ms"],
        cost: cost(try["cost"]),
        verdicts: said[n] || [],
        answered: shown_by(subject, try["outcome"]) || answered(try["outcome"], kase)
      }
    end
  end

  def tries(_none, _kase, _subject), do: []

  # A subject that says itself what a person reads of its outcome.
  defp shown_by(subject, %{} = data) when is_binary(subject) do
    with {:ok, module} <- Plugins.fetch(:eval_subjects, subject),
         true <- function_exported?(module, :shown, 1) do
      shown = module.shown(data)
      %{got([%{name: nil, fields: shown.fields}], data) | link: shown[:link]}
    else
      _by_its_data -> nil
    end
  end

  defp shown_by(_no_subject, _nothing), do: nil

  defp cost(nil), do: nil
  defp cost(cost), do: Decimal.new(cost)

  # Whether one try found a place among other things, or nothing, so its one sentence says it all.
  defp searched?(%{evidence: %{"rank" => _place}}, [_only]), do: true
  defp searched?(_verdict, [%{answered: nil, verdicts: [_one]}]), do: true
  defp searched?(verdict, [_only]), do: above(verdict) != []
  defp searched?(_verdict, _tries), do: false

  # What its steps answered, or would have used, without the ones the example hands in itself.
  defp answered(%{"steps" => %{} = steps}, kase) do
    handed = Map.merge(kase.kept || %{}, kase.input["given"] || %{})

    for {id, %{} = step} <- Enum.sort(steps),
        not is_map_key(handed, id),
        value = step["would"] || step["output"],
        value not in [nil, %{}] do
      {step["name"] || id, value, step}
    end
    |> case do
      [] ->
        nil

      [{name, value, step}] ->
        got([%{name: nil, fields: fields(value, step)}], %{name => value})

      several ->
        several
        |> Enum.map(fn {name, value, step} -> %{name: name, fields: fields(value, step)} end)
        |> got(Map.new(several, fn {name, value, _step} -> {name, value} end))
    end
  end

  defp answered(%{} = given, _kase) when given != %{},
    do: got([%{name: nil, fields: fields(given, %{})}], given)

  defp answered(_nothing, _kase), do: nil

  defp got(parts, whole),
    do: %{parts: parts, whole: pretty(whole), link: nil}

  # One field needs no name, and an empty one is only in the data.
  defp fields(%{} = value, step) do
    case step |> Map.put("output", value) |> OfRun.wrote() |> Enum.sort() do
      [] -> [{nil, gettext("Nothing to read.")}]
      [{_field, only}] -> [{nil, Read.shown(only)}]
      fields -> Enum.map(fields, fn {field, value} -> {field, Read.shown(value)} end)
    end
  end

  defp fields(value, _step), do: [{nil, Read.shown(value)}]

  # A given answer is shown only when there is one: most examples have a start and nothing else.
  defp shown(%{"start" => start} = input) when is_map(start) do
    if input["given"] in [nil, %{}], do: start, else: input
  end

  defp shown(input), do: input

  defp pretty(value), do: Jason.encode!(value, pretty: true)

  # Where a case of a workflow that does not pass may be put right, on Checks and learning: of the step it
  # asks, or of the whole workflow when it asks several.
  defp fixes(%{kind: :workflow, workflow_id: id}, kase, %{state: state} = result, user)
       when state in [:fail, :unsteady] do
    case Section.opens?(user) do
      true -> [lessons(id, asked(result, kase)) | prompts(id, asked(result, kase))] ++ found(id)
      false -> []
    end
  end

  defp fixes(_suite, _kase, _passes, _user), do: []

  defp lessons(id, [step]),
    do:
      {"lessons", gettext("Lessons of this step"),
       Routes.checks_path(tab: "lessons", lessons: "active", step: LessonPick.step(id, step))}

  defp lessons(id, _several),
    do:
      {"lessons", gettext("Lessons of this workflow"),
       Routes.checks_path(tab: "lessons", lessons: "active", workflow: id)}

  defp prompts(id, [step]),
    do: [{"prompts", gettext("Its prompt versions"), Routes.prompt_versions_path(id, step)}]

  defp prompts(_id, _several), do: []

  defp found(id),
    do: [{"findings", gettext("What its checks found"), Routes.findings_path(id)}]

  # The steps the case ran, without those it was handed the answer of.
  defp asked(%{tries: tries}, kase) do
    handed = Map.merge(kase.kept || %{}, kase.input["given"] || %{})

    for %{"outcome" => %{"steps" => %{} = steps}} <- tries || [],
        id <- Map.keys(steps),
        not is_map_key(handed, id),
        uniq: true,
        do: id
  end

  defp checks(suite, kase) do
    always =
      with {:ok, subject} <- Plugins.fetch(:eval_subjects, suite.subject),
           true <- function_exported?(subject, :checks, 0) do
        Enum.map(subject.checks(), &%{"check" => &1.check, "options" => &1.options})
      else
        _none -> []
      end

    Evals.checks(kase.expect ++ always)
  end

  # When the oldest of its kept answers was read; nil when it keeps none.
  defp kept(%{kept: %{} = kept}) when kept != %{} do
    kept
    |> Enum.flat_map(fn {_id, answer} ->
      case DateTime.from_iso8601(answer["at"] || "") do
        {:ok, at, _offset} -> [at]
        _none -> []
      end
    end)
    |> Enum.min(DateTime, fn -> nil end)
  end

  defp kept(_none), do: nil

  # What a check says came before the expected one, or in its place.
  defp above(%{evidence: %{"above" => [_first | _more] = titles}}), do: titles
  defp above(_none), do: []

  defp past, do: @past

  defp loaded(%Ash.NotLoaded{}), do: nil
  defp loaded(value), do: value
end
