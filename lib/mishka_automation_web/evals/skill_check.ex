# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Evals.SkillCheck do
  @moduledoc """
  What the examples of the workflows that use a skill say of its draft, in the drawer that makes the draft
  live (#334): one box a workflow with its counts, before and now, and the examples that got worse, each
  with both answers (`MishkaAutomation.Evals.OnSkill`). "Try the examples" asks every workflow that has no
  answer yet, and says first what that may cost.

  What a person decides goes to the page as `on_choice` does in `MishkaAutomationWeb.Evals.PublishCheck`.
  It is read once the drawer shows, apart from the page's process, and again when the page, which follows
  the runs, sends it `changed: true`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaAutomationWeb.Evals.CheckParts

  alias MishkaAutomation.Evals
  alias MishkaAutomation.Evals.{OnSkill, Publish}
  alias MishkaAutomation.Evals.Page.AnywayForm
  alias MishkaAutomationWeb.Evals.Words

  @impl true
  def update(%{saved: %AnywayForm{reason: reason}}, socket),
    do: {:ok, socket |> assign(:why?, false) |> chosen(%{anyway: reason})}

  def update(%{changed: true}, socket), do: {:ok, start(socket)}

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(assigns)
      |> assign_new(:choice, fn -> %{} end)
      |> assign_new(:why?, fn -> false end)
      |> assign_new(:refused, fn -> nil end)
      |> assign_new(:look, fn -> nil end)
      |> assign_new(:failed?, fn -> false end)

    {:ok, if(new_socket.assigns.look, do: new_socket, else: start(new_socket))}
  end

  defp start(%{assigns: %{skill: skill, number: number}} = socket) do
    MishkaGervaz.Messages.start_async(socket, :look, fn ->
      look = OnSkill.look(skill, number)

      %{
        look: look,
        at_most: at_most(look),
        worse: Map.new(look.parts, &{&1.workflow.id, worse(&1.look)})
      }
    end)
  end

  defp at_most(%{state: :to_try, parts: parts}) do
    parts
    |> Enum.filter(&(&1.look.state == :to_try))
    |> Enum.map(&Evals.at_most(&1.look.suite))
    |> Enum.reduce(Decimal.new(0), fn
      %Decimal{} = cost, %Decimal{} = sum -> Decimal.add(sum, cost)
      _cost, _sum -> :unpriced
    end)
  end

  defp at_most(_look), do: nil

  defp chosen(socket, choice), do: socket |> assign(:choice, choice) |> told()

  defp told(
         %{assigns: %{on_choice: tell, choice: choice, look: look, current_user: user}} = socket
       ) do
    tell.(Map.put(choice, :ready?, OnSkill.refusal(look, choice, user) == nil))
    socket
  end

  @impl true
  def handle_async(:look, {:ok, read}, socket) do
    new_socket =
      socket
      |> assign(read)
      |> assign(:failed?, false)
      |> assign(:may_anyway?, Publish.may_anyway?(socket.assigns.current_user))
      |> told()

    {:noreply, new_socket}
  end

  def handle_async(:look, {:exit, _why}, socket), do: {:noreply, assign(socket, :failed?, true)}

  @impl true
  def handle_event("try", _params, socket) do
    %{look: look, skill: skill, number: number, current_user: user} = socket.assigns

    new_socket =
      case OnSkill.ask(look, skill, number, user) do
        :ok ->
          assign(socket, refused: nil, choice: %{})

        {:error, error} ->
          assign(socket, :refused, MishkaAutomation.Workflow.States.message(error))
      end

    {:noreply, start(new_socket)}
  end

  def handle_event("again", _params, socket),
    do: {:noreply, socket |> assign(:failed?, false) |> start()}

  def handle_event("unchecked", _params, socket),
    do: {:noreply, chosen(socket, %{unchecked: true})}

  def handle_event("why", _params, socket), do: {:noreply, assign(socket, :why?, true)}
  def handle_event("undo", _params, socket), do: {:noreply, chosen(socket, %{})}

  ## The page

  @impl true
  def render(%{look: nil} = assigns) do
    ~H"""
    <section
      id={@id}
      class={[box(), box_class(nil)]}
      aria-live="polite"
      data-testid="skill-examples"
      data-state="reading"
    >
      <p class="m-0">
        {if @failed?,
          do: gettext("What the examples say could not be read."),
          else: gettext("Reading what the examples say…")}
      </p>
      <div :if={@failed?}>
        <.press phx-click="again" phx-target={@myself} data-testid="skill-examples-again">
          {gettext("Try again")}
        </.press>
      </div>
    </section>
    """
  end

  def render(assigns) do
    ~H"""
    <section
      id={@id}
      class={[box(), box_class(@look)]}
      aria-live="polite"
      data-testid="skill-examples"
      data-state={@look.state}
      data-said={@look.said}
    >
      <h3 class="m-0 text-[13px] font-bold text-[var(--pb-ink,#17161a)]">{title(@look)}</h3>
      <p class="m-0 text-[var(--pb-text-2,#3a382f)]" data-testid="skill-examples-line">
        {line(@look, @at_most)}
      </p>

      <ul :if={@look.parts != []} class="m-0 flex list-none flex-col gap-2 p-0">
        <li
          :for={part <- @look.parts}
          class="rounded-[10px] border border-[var(--pb-border,#ecebe6)] bg-[var(--pb-float,#ffffff)] px-3 py-2"
          data-testid="skill-examples-part"
          data-state={part.look.state}
          data-said={part.look.said}
        >
          <p class="m-0 flex flex-wrap items-baseline justify-between gap-2">
            <.link
              navigate={suite_path(part.look)}
              class="font-bold text-[var(--pb-ink,#17161a)] [overflow-wrap:anywhere]"
            >
              {part.workflow.name}
            </.link>
            <span class="text-[11.5px] font-semibold text-[var(--pb-text-3,#6f6d68)]">
              {part_state(part.look)}
            </span>
          </p>
          <p :if={part_line(part.look)} class="m-0 mt-0.5">{part_line(part.look)}</p>
          <p
            :for={why <- part.look.why}
            class="m-0 mt-0.5 font-semibold text-[var(--pb-ink,#17161a)] [overflow-wrap:anywhere]"
            data-testid="skill-examples-why"
          >
            {why}
          </p>
          <.worse_ones worse={@worse[part.workflow.id]} class="mt-2" />
        </li>
      </ul>

      <p
        :if={@refused}
        role="alert"
        class="m-0 font-semibold text-[var(--pb-danger,#a5294a)]"
        data-testid="skill-examples-refused"
      >
        {@refused}
      </p>

      <.choice choice={@choice} testid="skill-examples-choice" />

      <div :if={@why?} data-testid="skill-examples-reason">
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={"#{@id}-reason"}
          resource={AnywayForm}
          current_user={@current_user}
          submit={:external}
          defaults={%{notify: {__MODULE__, @id}}}
          notify_dirty
        />
        <.press type="submit" form={"#{@id}-reason-form"} data-testid="skill-examples-reason-give">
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
          data-testid="skill-examples-try"
        >
          {(@look.state == :to_try && gettext("Try the examples")) || gettext("Try them again")}
        </.press>
        <.press
          :if={@choice != %{}}
          phx-click="undo"
          phx-target={@myself}
          data-testid="skill-examples-undo"
        >
          {gettext("Don't")}
        </.press>
        <.press
          :if={@choice == %{} and OnSkill.holds?(@look)}
          phx-click="unchecked"
          phx-target={@myself}
          data-testid="skill-examples-unchecked"
        >
          {gettext("Make it live without the check")}
        </.press>
        <.press
          :if={@choice == %{} and @look.said == :stop and @may_anyway? and not @why?}
          phx-click="why"
          phx-target={@myself}
          data-testid="skill-examples-anyway"
        >
          {gettext("Make it live anyway")}
        </.press>
      </div>
    </section>
    """
  end

  defp again?(%{state: :tried, parts: parts}), do: Enum.any?(parts, &Publish.again?(&1.look))
  defp again?(_look), do: false

  defp title(%{state: :none}), do: gettext("No example uses this skill yet")
  defp title(%{state: :off}), do: gettext("The skill is off")
  defp title(%{state: :to_try}), do: gettext("The examples did not try this version yet")

  defp title(%{state: state}) when state in [:waits, :running],
    do: gettext("The examples try this version now")

  defp title(%{said: :open}), do: gettext("The examples say yes")
  defp title(%{said: :warn}), do: gettext("Look before you make it live")
  defp title(%{said: :stop}), do: gettext("The examples stop this version")
  defp title(_not_checked), do: gettext("Not checked")

  defp line(%{state: :none}, _cost),
    do:
      gettext(
        "Nothing checks it but your reading. Give a workflow that uses it a few examples, and the next version is tried on them first."
      )

  defp line(%{state: :off}, _cost),
    do: gettext("A step sends no rules of a skill that is off, so no example can try them.")

  defp line(%{state: :to_try} = look, cost),
    do: [asks(look), costs(cost), others(look)] |> Enum.reject(&(&1 == "")) |> Enum.join(" ")

  defp line(%{state: state}, _cost) when state in [:waits, :running],
    do: gettext("You may close this. It goes on, and the result waits here.")

  defp line(look, _cost),
    do:
      [
        gettext(
          ".input {$count :number}\n.match $count\none {{Tried in the 1 workflow that uses it and has examples.}}\n* {{Tried in the {$count} workflows that use it and have examples.}}",
          count: length(look.parts)
        ),
        others(look)
      ]
      |> Enum.reject(&(&1 == ""))
      |> Enum.join(" ")

  defp asks(look) do
    waiting = for %{look: %{state: :to_try, suite: suite}} <- look.parts, do: suite.cases_count

    gettext(
      ".input {$count :number}\n.match $count\none {{1 example is asked with this version and put beside its answer with the live one.}}\n* {{{$count} examples are asked with this version, each put beside its answer with the live one.}}",
      count: Enum.sum(waiting)
    )
  end

  defp costs(%Decimal{} = cost),
    do: gettext("It costs {$cost} at most.", cost: Words.cost(cost))

  defp costs(:unpriced), do: Words.unpriced()
  defp costs(_unknown), do: ""

  defp others(%{more: 0}), do: ""

  defp others(%{more: more}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 more workflow with examples uses it and is not asked.}}\n* {{{$count} more workflows with examples use it and are not asked.}}",
        count: more
      )

  defp part_state(%{state: :to_try}), do: gettext("not tried yet")
  defp part_state(%{state: :waits}), do: gettext("about to start")

  defp part_state(%{state: :running, run: run}),
    do: gettext("{$done} of {$cases} done", done: run.done, cases: run.cases)

  defp part_state(%{said: :not_checked}), do: gettext("not checked")

  defp part_state(%{run: run}),
    do:
      Words.passed(%{
        "passing" => run.passing,
        "cases" => run.cases,
        "no_result" => run.no_result || 0
      })

  defp part_line(%{state: :tried, run: %{state: :apart} = run}), do: counts(run)
  defp part_line(_not_tried), do: nil
end
