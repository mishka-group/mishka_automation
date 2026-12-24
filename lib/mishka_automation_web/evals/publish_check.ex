# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Evals.PublishCheck do
  @moduledoc """
  What the examples of a workflow say of its draft, in the publish drawer of its page and in the
  builder's publish window (#332): which steps changed, "Try its examples" and what that may cost, how
  far it is, and then the counts, the ones that got worse first, each with its answer before and now and
  the check's sentence (`MishkaAutomation.Evals.Publish`).

  What a person decides goes to the window that shows it: `on_choice`, a function handed
  `%{unchecked: true}` ("Publish without the check"), `%{anyway: reason}` (a master or the site's owner)
  or `%{}`, and whether a publish may go on now (`ready?`).

  It hears its own run: a process of its own waits for the next change of the site's runs and ends, so
  neither page has to pass one on. Reading it costs what `MishkaAutomation.Evals.Publish.look/1` says,
  and two reads for the answers.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{EvalResult, Evals, Scope, Workflow}
  alias MishkaAutomation.Evals.{Beside, OfRun, Publish, Sentences}
  alias MishkaAutomation.Evals.Check.Read
  alias MishkaAutomation.Evals.Page.AnywayForm
  alias MishkaAutomationWeb.Evals.Words
  alias MishkaAutomationWeb.Routes

  @shown 5

  @impl true
  def update(%{saved: %AnywayForm{reason: reason}}, socket),
    do: {:ok, socket |> assign(:why?, false) |> chosen(%{anyway: reason})}

  def update(%{look: _look} = assigns, socket), do: {:ok, assign(socket, assigns)}

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(assigns)
      |> assign_new(:choice, fn -> %{} end)
      |> assign_new(:why?, fn -> false end)
      |> assign_new(:refused, fn -> nil end)

    {:ok, if(new_socket.assigns[:look], do: new_socket, else: read(new_socket))}
  end

  # One read of where the draft stands, with the worse answers once it was tried.
  defp read(%{assigns: %{workflow_id: id, current_user: user}} = socket) do
    workflow = Ash.get!(Workflow, id, action: :read_any, actor: user, load: [:live_version])
    look = Publish.look(workflow)

    socket
    |> assign(
      look: look,
      worse: worse(look),
      at_most: look.state == :to_try && Evals.at_most(look.suite),
      may_anyway?: Publish.may_anyway?(user)
    )
    |> told()
    |> heard(look)
  end

  defp chosen(socket, choice), do: socket |> assign(:choice, choice) |> told()

  defp told(
         %{assigns: %{on_choice: tell, choice: choice, look: look, current_user: user}} = socket
       ) do
    tell.(Map.put(choice, :ready?, Publish.refusal(look, choice, user) == nil))
    socket
  end

  # The runs of the site are followed by a process that ends with the next change of one.
  defp heard(socket, %{state: state, suite: suite}) when state in [:waits, :running, :to_try] do
    case connected?(socket) do
      true ->
        seen = suite |> Publish.newest() |> seen()
        MishkaGervaz.Messages.start_async(socket, :change, fn -> next_change(suite, seen) end)

      false ->
        socket
    end
  end

  defp heard(socket, _look), do: socket

  # A change between the read and the subscription is seen by reading once more.
  defp next_change(%{id: suite_id} = suite, seen) do
    endpoint = Application.fetch_env!(:mishka_cms_core, :endpoint)
    :ok = endpoint.subscribe("automation:eval_run:#{suite.site_id}:changed")

    if suite |> Publish.newest() |> seen() == seen do
      receive do
        %Phoenix.Socket.Broadcast{payload: %{data: %{suite_id: ^suite_id}}} -> :changed
      end
    else
      :changed
    end
  end

  defp seen(nil), do: nil
  defp seen(run), do: {run.id, run.state, run.done}

  @impl true
  def handle_async(:change, {:ok, :changed}, socket), do: {:noreply, read(socket)}
  def handle_async(:change, {:exit, _why}, socket), do: {:noreply, socket}

  @impl true
  def handle_event("try", _params, %{assigns: %{look: look, current_user: user}} = socket) do
    new_socket =
      case Scope.update(look.suite, :ask, %{draft: true}, user) do
        {:ok, _suite} ->
          socket |> assign(refused: nil, choice: %{}) |> read()

        {:error, error} ->
          assign(socket, :refused, MishkaAutomation.Workflow.States.message(error))
      end

    {:noreply, new_socket}
  end

  def handle_event("unchecked", _params, socket),
    do: {:noreply, chosen(socket, %{unchecked: true})}

  def handle_event("why", _params, socket), do: {:noreply, assign(socket, :why?, true)}
  def handle_event("undo", _params, socket), do: {:noreply, chosen(socket, %{})}

  ## The worse ones

  defp worse(%{state: :tried, run: %{state: :apart} = run, suite: suite, changed: changed}) do
    must = for %{"case_id" => id} <- get_in(run.report, ["publish", "must"]) || [], do: id

    results =
      EvalResult
      |> Ash.Query.filter(
        run_id == ^run.id and
          (change == :broke or case_id in ^must or (state == :unsteady and is_nil(reused_id)))
      )
      |> Ash.Query.sort(name: :asc)
      |> Ash.Query.limit(50)
      |> Ash.read!(tenant: run.site_id, authorize?: false)
      |> Enum.sort_by(&{&1.case_id not in must, &1.change != :broke, &1.name})
      |> Enum.take(@shown)

    {_run, before} =
      Beside.answers(suite, run.asked_for["live"],
        whole: true,
        only: Enum.map(results, & &1.case_id)
      )

    for result <- results do
      %{
        id: result.case_id,
        name: result.name,
        must?: result.case_id in must,
        state: result.state,
        broke?: result.change == :broke,
        said: said(result),
        now: answer(result, changed),
        before: answer(before[result.case_id], changed)
      }
    end
  end

  defp worse(_look), do: []

  defp said(result) do
    case Enum.find(result.verdicts, &(&1["status"] == "fail")) do
      nil -> nil
      verdict -> verdict["reason"]
    end
  end

  # What the changed steps answered in the try that shows the state: a failed one, else the first.
  defp answer(%{tries: [_first | _rest] = tries}, changed) do
    try = Enum.find(tries, hd(tries), &(&1["status"] == "fail"))
    steps = get_in(try, ["outcome", "steps"]) || %{}

    for(
      %{id: id} <- changed,
      %{"output" => %{}} = step <- [steps[id]],
      {_field, value} <- step |> OfRun.wrote() |> Enum.sort(),
      do: Read.said(value)
    )
    |> Enum.join(", ")
    |> Read.short()
    |> then(&if(&1 == "", do: nil, else: &1))
  end

  defp answer(_none, _changed), do: nil

  ## The page

  @impl true
  def render(%{look: %{state: :nothing}} = assigns) do
    ~H"""
    <section id={@id} data-testid="publish-examples" data-state="nothing"></section>
    """
  end

  def render(assigns) do
    ~H"""
    <section
      id={@id}
      class={[
        "mb-3 flex flex-col gap-2 rounded-[12px] border px-3.5 py-3 text-[12.5px]",
        look_class(@look)
      ]}
      aria-live="polite"
      data-testid="publish-examples"
      data-state={@look.state}
      data-said={@look.said}
    >
      <h3 class="m-0 text-[13px] font-bold text-[var(--pb-ink,#17161a)]">{title(@look)}</h3>
      <p class="m-0 text-[var(--pb-text-2,#3a382f)]" data-testid="publish-examples-line">
        {line(@look, @at_most)}
      </p>

      <p
        :for={why <- whys(@look)}
        class="m-0 font-semibold text-[var(--pb-ink,#17161a)] [overflow-wrap:anywhere]"
        data-testid="publish-examples-why"
      >
        {why}
      </p>

      <ul :if={@worse != []} class="m-0 flex list-none flex-col gap-2 p-0">
        <li
          :for={one <- @worse}
          class="rounded-[10px] border border-[var(--pb-border,#ecebe6)] bg-[var(--pb-float,#ffffff)] px-3 py-2"
          data-testid="publish-examples-worse"
        >
          <p class="m-0 font-bold text-[var(--pb-ink,#17161a)] [overflow-wrap:anywhere]">
            {one.name}
            <span class="ms-1 text-[11px] font-semibold text-[var(--pb-text-3,#6f6d68)]">
              {marks(one)}
            </span>
          </p>
          <p :if={one.said} class="m-0 mt-0.5 [overflow-wrap:anywhere]">{one.said}</p>
          <dl class="m-0 mt-1 grid grid-cols-[auto_1fr] gap-x-2 gap-y-0.5 text-[11.5px] text-[var(--pb-text-3,#6f6d68)]">
            <dt :if={one.before} class="font-bold">{gettext("Before")}</dt>
            <dd :if={one.before} class="m-0 min-w-0 [overflow-wrap:anywhere]">{one.before}</dd>
            <dt :if={one.now} class="font-bold">{gettext("Now")}</dt>
            <dd :if={one.now} class="m-0 min-w-0 [overflow-wrap:anywhere]">{one.now}</dd>
          </dl>
        </li>
      </ul>

      <p
        :if={@refused}
        role="alert"
        class="m-0 font-semibold text-[var(--pb-danger,#a5294a)]"
        data-testid="publish-examples-refused"
      >
        {@refused}
      </p>

      <p
        :if={@choice != %{}}
        class="m-0 rounded-[9px] bg-[var(--pb-warning-soft,#fdf3dc)] px-3 py-2 font-semibold text-[var(--pb-warning,#8a5a00)] [overflow-wrap:anywhere]"
        data-testid="publish-examples-choice"
      >
        {choice(@choice)}
      </p>

      <div :if={@why?} data-testid="publish-examples-reason">
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={"#{@id}-reason"}
          resource={AnywayForm}
          current_user={@current_user}
          submit={:external}
          defaults={%{notify: {__MODULE__, @id}}}
        />
        <.press type="submit" form={"#{@id}-reason-form"} data-testid="publish-examples-reason-give">
          {gettext("Use this reason")}
        </.press>
      </div>

      <div class="flex flex-wrap gap-2">
        <.press
          :if={@look.state == :to_try or again?(@look)}
          strong
          phx-click="try"
          phx-target={@myself}
          phx-disable-with={gettext("Starting…")}
          data-testid="publish-examples-try"
        >
          {(@look.state == :to_try && gettext("Try its examples")) || gettext("Try them again")}
        </.press>
        <.press
          :if={@choice != %{}}
          phx-click="undo"
          phx-target={@myself}
          data-testid="publish-examples-undo"
        >
          {gettext("Don't")}
        </.press>
        <.press
          :if={@choice == %{} and @look.said == :not_checked and @look.state != :no_example}
          phx-click="unchecked"
          phx-target={@myself}
          data-testid="publish-examples-unchecked"
        >
          {gettext("Publish without the check")}
        </.press>
        <.press
          :if={@choice == %{} and @look.said == :stop and @may_anyway? and not @why?}
          phx-click="why"
          phx-target={@myself}
          data-testid="publish-examples-anyway"
        >
          {gettext("Publish anyway")}
        </.press>
        <.link
          :if={@look.suite}
          navigate={suite_path(@look)}
          class="inline-flex h-9 items-center text-[12px] font-bold text-[var(--pb-focus,#4f4bcc)]"
          data-testid="publish-examples-all"
        >
          {(@look.state == :tried && gettext("Show all")) || gettext("Open its examples")}
        </.link>
      </div>
    </section>
    """
  end

  attr(:strong, :boolean, default: false)
  attr(:type, :string, default: "button")
  attr(:rest, :global, include: ~w(form))
  slot(:inner_block, required: true)

  defp press(assigns) do
    ~H"""
    <button
      type={@type}
      class={[
        "inline-flex h-9 items-center rounded-[10px] border px-3 text-[12px] font-bold",
        (@strong &&
           "border-transparent bg-[var(--pb-focus,#4f4bcc)] text-white hover:opacity-95") ||
          "border-[var(--pb-border,#e3e1da)] bg-[var(--pb-float,#ffffff)] text-[var(--pb-ink,#17161a)] hover:bg-[var(--pb-subtle,#faf9f6)]"
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
    </button>
    """
  end

  defp look_class(%{said: :stop}),
    do: "border-[var(--pb-danger-line,#f0c9d3)] bg-[var(--pb-danger-soft-6,#fdf1f4)]"

  defp look_class(%{state: :tried, said: :warn}),
    do: "border-[var(--pb-warning-line,#f2dfb3)] bg-[var(--pb-warning-soft,#fdf8ea)]"

  defp look_class(%{state: :tried, said: :open}),
    do: "border-[var(--pb-success-line,#cfe9dc)] bg-[var(--pb-success-soft,#f1faf5)]"

  # What was not checked is grey, never green.
  defp look_class(_grey),
    do: "border-[var(--pb-border,#ecebe6)] bg-[var(--pb-subtle,#faf9f6)]"

  @doc "The title of the box at `look`."
  @spec title(Publish.t()) :: String.t()
  def title(%{state: :no_example}), do: gettext("No example checks its AI steps")
  def title(%{state: :to_try}), do: gettext("Its examples did not try this draft yet")
  def title(%{state: :waits}), do: gettext("Its examples are about to start")

  def title(%{state: :running, run: %{why: "baseline"} = run}),
    do:
      gettext("Asking the live version first: {$done} of {$cases}",
        done: run.done,
        cases: run.cases
      )

  def title(%{state: :running, run: run}),
    do: gettext("Trying the draft: {$done} of {$cases}", done: run.done, cases: run.cases)

  def title(%{said: :open}), do: gettext("Its examples say yes")
  def title(%{said: :warn}), do: gettext("Look before you publish")
  def title(%{said: :stop}), do: gettext("Its examples stop this publish")
  def title(_not_checked), do: gettext("Not checked")

  defp line(%{state: :no_example}, _cost),
    do:
      gettext(
        "Give it a few: an input, and what a good answer has. The next change is tried on them before it goes live."
      )

  defp line(%{state: :to_try} = look, cost),
    do:
      Enum.join([changed(look.changed), asks(look.suite.cases_count), costs(cost)], " ")
      |> String.trim()

  defp line(%{state: state}, _cost) when state in [:waits, :running],
    do: gettext("You may close this. It goes on, and the result waits here.")

  defp line(%{run: %{state: :apart} = run}, _cost), do: counts(run)
  defp line(_ended_early, _cost), do: gettext("The run ended before it could say anything.")

  defp changed([%{name: name}]), do: gettext("The step \"{$name}\" changed.", name: name)

  defp changed(steps),
    do:
      gettext("These steps changed: {$names}.",
        names: Enum.map_join(steps, ", ", & &1.name)
      )

  defp asks(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{Its example is asked on the draft and put beside the live version's answer.}}\n* {{Its {$count} examples are asked on the draft, each put beside the live version's answer.}}",
        count: count
      )

  defp costs(%Decimal{} = cost),
    do: gettext("It costs {$cost} at most.", cost: Words.cost(cost))

  defp costs(_unknown), do: ""

  defp counts(run) do
    kept = run.report["publish"] || %{}

    [
      gettext(
        ".input {$count :number}\n.match $count\none {{We asked the new version 1 of your examples.}}\n* {{We asked the new version {$count} of your examples.}}",
        count: kept["asked"] || run.cases
      ),
      Sentences.before_after(kept)
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" ")
  end

  # What the counts already say is not said again.
  defp whys(%{state: :tried, why: why}), do: why
  defp whys(%{state: :to_try, why: why}), do: why
  defp whys(_look), do: []

  defp marks(%{must?: true}), do: gettext("must pass")
  defp marks(%{state: :unsteady}), do: gettext("unsteady")
  defp marks(_broke), do: gettext("got worse")

  defp choice(%{anyway: reason}), do: gettext("It goes live anyway: {$reason}", reason: reason)
  defp choice(_unchecked), do: gettext("It goes live without the check.")

  defp again?(%{state: :tried, said: said}), do: said in [:not_checked, :warn]
  defp again?(_look), do: false

  defp suite_path(%{state: :tried, run: %{id: id}, suite: suite}),
    do: Routes.eval_suite_path(suite.id, "runs") <> "&run=#{id}"

  defp suite_path(%{suite: suite}), do: Routes.eval_suite_path(suite.id)
end
