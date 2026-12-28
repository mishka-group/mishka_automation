# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Workflow.RaiseWindow do
  @moduledoc """
  "Raise anyway" on a workflow's Trust tab: who is offered it (`offer/2`), and the window it opens
  (`window/1`), with what a person must know before they raise a workflow whose evidence is not full:

    * from which level to which;
    * what is missing: the lines the tab shows (`MishkaAutomationWeb.Workflow.Page.evidence/1`) and the
      lines a person puts on record for the move (`MishkaAutomation.Trust.Checklist.required/2`);
    * how many steps of the live version run alone after it, and how many still ask or never run
      (`steps/2`, the engine's own gate);
    * that it dropped a level by itself in the last 24 hours, when it did;
    * that the level it is at is itself raised until a day, when it is.

  Its form is `MishkaAutomation.Workflow.Page.RaiseForm`. What the window says is read once, as it opens
  (`opened/2`): the site's rule and blocklist, both kept, and one read of the level history.

  ## Test ids

  `workflow-raise-window`, `raise-anyway-start` (where the focus starts), `raise-anyway-missing` (each line), `raise-anyway-steps` (each line, with
  `data-way` and `data-count`), `raise-anyway-no-steps`, `raise-anyway-dropped`, `raise-anyway-until`, `raise-anyway-cancel`, `raise-anyway-save`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{BlockRule, LevelChange}
  alias MishkaAutomation.Engine.Walk
  alias MishkaAutomation.Hub.Rules.Kept
  alias MishkaAutomation.Trust.{Checklist, Gate}
  alias MishkaAutomation.Workflow.Page.RaiseForm
  alias MishkaAutomation.Workflow.{RaiseBack, States, Trust}
  alias MishkaAutomationWeb.{Components, UIAdapter}
  alias MishkaAutomationWeb.Trust.When
  alias MishkaAutomationWeb.Workflow.Page
  alias MishkaCmsCoreWeb.Live.Admin.Windows
  alias MishkaGervaz.Toast
  alias MishkaGervaz.UIAdapters.Tailwind

  @id "workflow-raise-window"
  @ways [:alone, :covered, :ask, :blocked]

  @doc "The id of the window."
  @spec id() :: String.t()
  def id, do: @id

  @doc """
  What the Trust tab offers `actor` for `workflow` (as `Page.read/2` loads it): `:open`, `:failing` (the
  button rests), `:others` (only a master or the site's owner may), or nil when there is nothing to
  raise anyway: it is not live, stands at level 4, may ask with its evidence, or has a request open,
  whose own panel raises it then.
  """
  @spec offer(map(), map() | nil) :: :open | :failing | :others | nil
  def offer(%{state: :active, level: level, open_request_id: nil} = workflow, actor)
      when level < 4 do
    case {Trust.may_ask(workflow), Trust.raiser?(actor)} do
      {:ok, _raiser} -> nil
      {_not_ready, false} -> :others
      {{:error, :failing}, true} -> :failing
      {_not_ready, true} -> :open
    end
  end

  def offer(_workflow, _actor), do: nil

  @doc "What the window of `workflow` says and its form begins with, read as it opens."
  @spec opened(map(), map()) :: map()
  def opened(workflow, actor) do
    to = workflow.level + 1

    %{
      from: workflow.level,
      to: to,
      missing: missing(workflow, to),
      steps: steps(workflow, to),
      dropped: dropped(workflow, actor),
      until: workflow.level_until,
      defaults:
        workflow.site_id |> RaiseForm.days() |> Map.merge(%{workflow_id: workflow.id, to: to})
    }
  end

  defp missing(workflow, to) do
    measured = for %{met?: false, text: text} <- Page.evidence(workflow).checks, do: text
    lines = workflow.site_id |> Trust.rule() |> Checklist.required(to)
    measured ++ Enum.map(lines, &gettext("Not on record: {$line}", line: Checklist.name(&1)))
  end

  @doc """
  How many steps of `workflow`'s live version each way of the engine takes at `level`: `:alone`,
  `:covered` (they run after a person's yes on their way), `:ask` and `:blocked` (a rule of the site
  never lets them run). A step that only steers the run is in none, and a step whose own person asks is
  in `:ask`.
  """
  @spec steps(map(), 1..4) :: %{
          optional(:alone | :covered | :ask | :blocked) => non_neg_integer()
        }
  def steps(%{live_version: %{definition: %{} = live}, site_id: site_id}, level) do
    steps = Map.new(live["steps"] || [], &{&1["id"], &1})
    yes = Map.new(steps, fn {id, _step} -> {id, %{"outcome" => "approved"}} end)
    ways = Gate.ways(live)
    rules = blocks(site_id)

    steps
    |> Enum.map(fn {id, step} ->
      facts = Gate.of(step, site_id)

      cond do
        Enum.any?(rules, &BlockRule.blocks_step?(&1.pattern, step)) -> :blocked
        facts.kind == :human or Walk.review(step) == "before" -> :ask
        true -> decide(level, step, facts, Gate.covered?(id, steps, ways, yes))
      end
    end)
    |> Enum.reject(&is_nil/1)
    |> Enum.frequencies()
  end

  def steps(_never_published, _level), do: %{}

  defp decide(level, step, facts, covered?),
    do: level |> Gate.level_of(step) |> Gate.decide(facts, covered?)

  defp blocks(site_id) do
    case Kept.never(site_id) do
      {:ok, rules} -> rules
      {:error, _unread} -> []
    end
  end

  # The newest drop nobody made, of the last day.
  defp dropped(workflow, actor) do
    since = DateTime.add(DateTime.utc_now(), -24, :hour)

    newest =
      LevelChange
      |> Ash.Query.filter(kind == :dropped and is_nil(by_id) and inserted_at > ^since)
      |> Ash.Query.limit(1)

    case MishkaAutomation.level_history(workflow.id,
           actor: actor,
           tenant: workflow.site_id,
           query: newest
         ) do
      {:ok, [entry]} -> entry
      _none -> nil
    end
  end

  attr(:workflow, :map, required: true)
  attr(:raising, :map, required: true, doc: "What `opened/2` read.")
  attr(:form_id, :string, required: true)
  attr(:user, :map, required: true)

  @doc "The window. Its form keeps it open until Cancel, its X or Escape, which ask first when it is typed in."
  def window(assigns) do
    assigns = assign(assigns, id: @id, ways: @ways)

    ~H"""
    <UIAdapter.window
      id={@id}
      icon="warn"
      tone={:danger}
      title={gettext("Raise \"{$name}\" to level {$n} anyway", name: @workflow.name, n: @raising.to)}
      sub={
        gettext("From level {$from} to level {$to}, without its full evidence.",
          from: @raising.from,
          to: @raising.to
        )
      }
      request_close={Windows.ask_close(@id)}
      class="sm:w-[min(640px,calc(100vw-48px))]"
    >
      <%!-- The focus starts here, above the text, and not in the form's first field below it. --%>
      <div data-panel-focus data-testid="raise-anyway-start">
        <span tabindex="-1" class="block outline-none"></span>
      </div>
      <div class="flex flex-col gap-3 px-6 pt-[18px] text-[12.5px] font-medium leading-[1.55] text-[#3a382f]">
        <p
          :if={@raising.dropped}
          class="m-0 rounded-xl border border-[#f1dfb5] bg-[#fdf8ec] px-3 py-2.5 font-semibold text-[#8a5a00]"
          data-testid="raise-anyway-dropped"
        >
          {gettext("It dropped from level {$from} to level {$to} in the last 24 hours. {$why}",
            from: @raising.dropped.from,
            to: @raising.dropped.level,
            why: @raising.dropped.reason || ""
          )}
        </p>
        <p :if={@raising.until} class="m-0" data-testid="raise-anyway-until">
          {gettext(
            "Level {$n} is itself raised {$until}. When this raise ends, the workflow goes back to level {$n} until then, or lower if that day has passed.",
            n: @raising.from,
            until: When.until(@raising.until, @workflow.site_id)
          )}
        </p>
        <section class="rounded-xl border border-[#f0d5dc] bg-[#fdf4f6] px-3 py-2.5">
          <h3 class="m-0 text-[12.5px] font-bold text-[#a23a52]">{gettext("What is missing")}</h3>
          <ul class="m-0 mt-1.5 flex list-none flex-col gap-1.5 p-0">
            <li
              :for={line <- @raising.missing}
              class="flex items-start gap-2"
              data-testid="raise-anyway-missing"
            >
              <Components.glyph
                name="x"
                size={11}
                stroke="2.4"
                class="mt-[5px] flex-none text-[#a23a52]"
              />
              <span>{line}</span>
            </li>
          </ul>
        </section>
        <section class="rounded-xl border border-[#ecebe6] bg-[#f7f6f3] px-3 py-2.5">
          <h3 class="m-0 text-[12.5px] font-bold text-[#17161a]">
            {gettext("Its live version at level {$n}", n: @raising.to)}
          </h3>
          <p
            :if={@raising.steps == %{}}
            class="m-0 mt-1.5"
            data-testid="raise-anyway-no-steps"
          >
            {gettext("Its steps only steer the run, so no level asks a person about them.")}
          </p>
          <ul
            :if={@raising.steps != %{}}
            class="m-0 mt-1.5 flex list-none flex-col gap-1 p-0"
          >
            <li
              :for={way <- @ways}
              :if={count = @raising.steps[way] || (way in [:alone, :ask] && 0)}
              data-testid="raise-anyway-steps"
              data-way={way}
              data-count={count}
            >
              {way_text(way, count)}
            </li>
          </ul>
        </section>
      </div>
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={RaiseForm}
        current_user={@user}
        submit={:external}
        notify_dirty
        defaults={@raising.defaults}
      />
      <:footer>
        <span class="flex-auto"></span>
        <Components.action_button
          phx-click={Windows.ask_close(@id)}
          class="h-10"
          data-testid="raise-anyway-cancel"
        >
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:danger}
          type="submit"
          form={@form_id <> "-form"}
          class={Tailwind.working_class()}
          data-testid="raise-anyway-save"
        >
          <Tailwind.working label={gettext("Raising…")}>
            {gettext("Raise anyway")}
          </Tailwind.working>
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  defp way_text(:alone, count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\n0 {{No step runs alone.}}\none {{1 step runs alone.}}\n* {{{$count} steps run alone.}}",
        count: count
      )

  defp way_text(:covered, count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 step runs after a person said yes before it.}}\n* {{{$count} steps run after a person said yes before them.}}",
        count: count
      )

  defp way_text(:ask, count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\n0 {{No step asks a person any more.}}\none {{1 step still asks a person.}}\n* {{{$count} steps still ask a person.}}",
        count: count
      )

  defp way_text(:blocked, count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 step never runs: a rule of the site stops it.}}\n* {{{$count} steps never run: a rule of the site stops them.}}",
        count: count
      )

  @doc """
  Takes back the raise the reader made of the workflow `id` with no request
  (`MishkaAutomation.Workflow.RaiseBack.straight/3`) and says in a toast where it stands, or why not.
  """
  @spec take_back(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def take_back(socket, id) do
    case RaiseBack.straight(id, socket.assigns.current_user) do
      {:ok, workflow} ->
        Toast.push(
          socket,
          :ok,
          gettext("Taken back. \"{$name}\" is at level {$n} again.",
            name: workflow.name,
            n: workflow.level
          )
        )

      {:error, why} ->
        Toast.push(socket, :warn, refused(why))
    end
  end

  defp refused(why) when is_binary(why), do: why
  defp refused(error), do: States.message(error)
end
