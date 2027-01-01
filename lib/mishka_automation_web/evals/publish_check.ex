# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Evals.PublishCheck do
  @moduledoc """
  What the examples of a workflow say of its draft, in the publish drawer of its page and in the
  builder's publish window (#332): which steps changed, "Try its examples" and what that may cost, how
  far it is, and then the counts, the ones that got worse and those that gave no result, each with its
  answer before and now and why (`MishkaAutomation.Evals.Publish`).

  What a person decides goes to the window that shows it: `on_choice`, a function handed
  `%{unchecked: true}` ("Publish without the check"), `%{anyway: reason}` (a master or the site's owner)
  or `%{}`, and what a publish still waits for here (`missing`), nil when it may go on.

  A job of it whose second model did not pass Safety is said above that, in a box of its own that holds nothing
  (`MishkaAutomation.Evals.Safety.left_out/2`).

  It hears its own run: a process of its own waits for the next change of the site's runs and ends, so
  neither page has to pass one on. Reading it costs what `MishkaAutomation.Evals.Publish.look/1` says,
  two reads for the answers, one for the steps that ran in shadow (`MishkaAutomation.Learning.Shadow`), and two
  for a draft that answers a share of the runs (`MishkaAutomation.Learning.Share`).
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaAutomationWeb.Evals.CheckParts

  alias MishkaAutomation.{Evals, Scope, Workflow}
  alias MishkaAutomation.Evals.Page.AnywayForm
  alias MishkaAutomation.Evals.Publish
  alias MishkaAutomation.Learning.{Shadow, Share}
  alias MishkaAutomationWeb.Evals.Words
  alias MishkaAutomationWeb.Routes

  @impl true
  def update(%{saved: %AnywayForm{reason: reason}}, socket),
    do: {:ok, socket |> assign(:why?, false) |> chosen(%{anyway: reason})}

  def update(%{look: _look} = assigns, socket), do: {:ok, assign(socket, assigns)}

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(assigns)
      |> assign_new(:editor?, fn -> false end)
      |> assign_new(:choice, fn -> %{} end)
      |> assign_new(:why?, fn -> false end)
      |> assign_new(:refused, fn -> nil end)

    {:ok, if(new_socket.assigns[:look], do: new_socket, else: read(new_socket))}
  end

  # One read of where the draft stands, with the worse answers once it was tried.
  defp read(%{assigns: %{workflow_id: id, current_user: user}} = socket) do
    workflow =
      Ash.get!(Workflow, id,
        action: :read_any,
        actor: user,
        load: [:live_version, :candidate_version, :last_number]
      )

    look = Publish.look(workflow)

    socket
    |> assign(
      look: look,
      worse: worse(look),
      shadows: Shadow.of_draft(workflow, Enum.map(look.changed, & &1.id)),
      shared: Share.of_draft(workflow),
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
    tell.(Map.put(choice, :missing, Publish.missing(look, choice, user)))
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

  ## The page

  @impl true
  def render(%{look: %{state: :nothing}} = assigns) do
    ~H"""
    <section id={@id} data-testid="publish-examples" data-state="nothing">
      <.left_out jobs={@look.left_out} editor?={@editor?} />
    </section>
    """
  end

  def render(assigns) do
    ~H"""
    <div id={@id}>
      <.left_out jobs={@look.left_out} editor?={@editor?} />
      <section
        class={[box(), box_class(@look)]}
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

        <.worse_ones worse={@worse} />

        <p
          :for={shadow <- @shadows}
          class="m-0 text-[var(--pb-text-2,#3a382f)] [overflow-wrap:anywhere]"
          data-testid="publish-examples-shadow"
        >
          {gettext("In shadow, \"{$step}\": {$found}",
            step: shadow.step_name,
            found: Shadow.says(shadow)
          )}
        </p>

        <p
          :if={@shared}
          class="m-0 text-[var(--pb-text-2,#3a382f)] [overflow-wrap:anywhere]"
          data-testid="publish-examples-share"
        >
          {gettext("On {$share}% of the runs: {$found}",
            share: @shared.share.share,
            found: Share.says(@shared.counts)
          )}
        </p>

        <p
          :if={@refused}
          role="alert"
          class="m-0 font-semibold text-[var(--pb-danger,#a5294a)]"
          data-testid="publish-examples-refused"
        >
          {@refused}
        </p>

        <.choice choice={@choice} testid="publish-examples-choice" />

        <div :if={@why?} data-testid="publish-examples-reason">
          <.live_component
            module={MishkaGervaz.Form.Web.Live}
            id={"#{@id}-reason"}
            resource={AnywayForm}
            current_user={@current_user}
            submit={:external}
            defaults={%{notify: {__MODULE__, @id}}}
            notify_dirty
          />
          <.press type="submit" form={"#{@id}-reason-form"} data-testid="publish-examples-reason-give">
            {gettext("Use this reason")}
          </.press>
        </div>

        <div class="flex flex-wrap gap-2">
          <.press
            :if={@look.state == :to_try or Publish.again?(@look)}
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
            :if={@choice == %{} and @look.state != :no_example and Publish.holds?(@look)}
            phx-click="unchecked"
            phx-target={@myself}
            data-testid="publish-examples-unchecked"
          >
            {gettext("Publish without the check")}
          </.press>
          <.press
            :if={@may_anyway? and stopped?(@look, @choice) and not @why?}
            phx-click="why"
            phx-target={@myself}
            data-testid="publish-examples-anyway"
          >
            {gettext("Publish anyway")}
          </.press>
          <.way
            :if={@look.job}
            editor?={@editor?}
            to={Routes.settings_path("models")}
            testid="publish-examples-job"
          >
            {gettext("Open the jobs of the models")}
          </.way>
          <.way
            :if={@look.state == :unsafe}
            editor?={@editor?}
            to={Routes.eval_suite_path("safety", "models")}
            testid="publish-examples-safety"
          >
            {gettext("Open Safety")}
          </.way>
          <.way
            :if={@look.suite}
            editor?={@editor?}
            to={suite_path(@look)}
            testid="publish-examples-all"
          >
            {(@look.state == :tried && gettext("Show all")) || gettext("Open its examples")}
          </.way>
        </div>
      </section>
    </div>
    """
  end

  attr(:jobs, :list, required: true)
  attr(:editor?, :boolean, required: true)

  defp left_out(assigns) do
    ~H"""
    <section
      :for={out <- @jobs}
      class={[box(), box_class(%{state: :tried, said: :warn})]}
      data-testid="publish-left-out"
      data-job={out.job}
    >
      <h3 class="m-0 text-[13px] font-bold text-[var(--pb-ink,#17161a)]">{out.title}</h3>
      <p class="m-0 text-[var(--pb-text-2,#3a382f)] [overflow-wrap:anywhere]">{out.why}</p>
      <div class="flex flex-wrap gap-2">
        <.way editor?={@editor?} to={Routes.settings_path("models")} testid="publish-left-out-jobs">
          {gettext("Open the jobs of the models")}
        </.way>
        <.way
          editor?={@editor?}
          to={Routes.eval_suite_path("safety", "models")}
          testid="publish-left-out-safety"
        >
          {gettext("Open Safety")}
        </.way>
      </div>
    </section>
    """
  end

  attr(:to, :string, required: true)
  attr(:testid, :string, required: true)

  attr(:editor?, :boolean,
    required: true,
    doc: "in the builder, a `live_session` of its own that the link loads the page from"
  )

  slot(:inner_block, required: true)

  defp way(assigns) do
    ~H"""
    <.link
      {if @editor?, do: %{href: @to}, else: %{navigate: @to}}
      class="inline-flex h-9 items-center text-[12px] font-bold text-[var(--pb-focus,#4f4bcc)]"
      data-testid={@testid}
    >
      {render_slot(@inner_block)}
    </.link>
    """
  end

  # Stopped by its examples, which a reason may answer; a model that failed Safety stops it for everyone.
  defp stopped?(%{state: :unsafe}, _choice), do: false
  defp stopped?(%{said: said}, choice), do: said == :stop and choice == %{}

  @doc "The title of the box at `look`."
  @spec title(Publish.t()) :: String.t()
  def title(%{state: :unsafe}), do: gettext("A model of it did not pass Safety")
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
  def title(look), do: unsure(look)

  defp line(%{state: :unsafe}, _cost),
    do: gettext("Nobody publishes it like this. What is live goes on.")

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

  defp costs(:unpriced), do: Words.unpriced()
  defp costs(_unknown), do: ""

  # What the counts already say is not said again.
  defp whys(%{state: :tried, why: why}), do: why
  defp whys(%{state: state, why: why}) when state in [:to_try, :unsafe], do: why
  defp whys(_look), do: []
end
