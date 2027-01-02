# SPDX-FileCopyrightText: 2027 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Checks.Spend do
  @moduledoc """
  "What the checks cost and caught" on Checks and learning (#420): how often the checks were asked in the last
  30 days, how often they failed first, what was repaired in the same run, what a person let through, and the
  money and the time of it (`MishkaAutomation.Evals.CheckSpend`).

  A section of the tab Checks (`MishkaAutomationWeb.Checks.Section`), for a master who shows every site of all of them. It reads nothing: its numbers
  are the page's (`context.numbers.spend`), and it is not drawn until a check was asked.

  ## Test ids

  `checks-spend`, each `checks-spend-<asked|failed|repaired|let|cost>`, and `checks-spend-of`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Spend.Words
  alias MishkaAutomationWeb.Checks.{Findings, Section, WriterLine}
  alias MishkaCmsCore.Localized

  @impl true
  def update(%{heard: _message}, socket), do: {:ok, socket}

  def update(%{context: %{numbers: numbers, actor: actor}} = assigns, socket) do
    {:ok,
     assign(socket,
       id: assigns.id,
       context: assigns.context,
       spend: numbers && numbers[:spend],
       finds?: Findings.reads?(actor)
     )}
  end

  @impl true
  def render(assigns) do
    shown? = match?(%{asked: asked} when asked > 0, assigns.spend)
    assigns = assign(assigns, :shown?, shown?)

    ~H"""
    <div data-none={!@shown?}>
      <Section.card :if={@shown?} data-testid="checks-spend">
        <Section.head title={gettext("What the checks cost and caught")}>
          <:sub>
            {gettext(
              "The last 30 days, counted from the runs. Money only where the model said its price."
            )}
          </:sub>
        </Section.head>
        <Section.facts facts={facts(@spend, @finds?, @context)} testid="checks-spend" />
        <p
          class="m-0 mt-2.5 text-[12px] font-medium leading-[1.55] text-[#6f6d68]"
          data-testid="checks-spend-of"
        >
          {beside(@spend)}
        </p>
        <.live_component
          :if={@finds?}
          module={WriterLine}
          id={Section.of(@context, "checks-spend-writer")}
          context={@context}
        />
      </Section.card>
    </div>
    """
  end

  defp facts(spend, finds?, context) do
    to = &Section.tab_path(context, "findings", %{"findings" => &1})
    fixed = finds? && spend.repaired > 0 && to.("fixed")
    known = finds? && spend.let_through > 0 && to.("known")

    [
      %{key: "asked", value: Localized.number(spend.asked), says: gettext("times asked")},
      %{
        key: "failed",
        value: Localized.number(spend.failed),
        says: gettext("times it failed first")
      },
      %{
        key: "repaired",
        value: Localized.number(spend.repaired),
        says: gettext("repaired in the same run"),
        to: fixed && [patch: fixed]
      },
      %{
        key: "let",
        value: Localized.number(spend.let_through),
        says: gettext("let through by a person"),
        to: known && [patch: known]
      },
      %{
        key: "cost",
        value: money(spend.cost) || gettext("no price"),
        says: gettext("and {$time} of waiting", time: seconds(spend.ms))
      }
    ]
  end

  defp beside(spend) do
    [
      judges(spend),
      trials(spend)
    ]
    |> Enum.join(" ")
  end

  defp judges(%{judged: 0}), do: gettext("No judge was asked.")

  defp judges(%{judged: count, judges_cost: cost}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{Of this, a judge: 1 call, {$cost}.}}\n* {{Of this, judges: {$count} calls, {$cost}.}}",
        count: count,
        cost: money(cost) || gettext("no price")
      )

  defp trials(%{trials: 0}), do: gettext("Nothing was tried on examples.")

  defp trials(%{trials: count, trials_cost: cost}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{Beside it, trials on examples: 1 run, {$cost}.}}\n* {{Beside it, trials on examples: {$count} runs, {$cost}.}}",
        count: count,
        cost: money(cost) || gettext("no price")
      )

  defp money(nil), do: nil
  defp money(cost), do: Words.cost(cost, 0)

  defp seconds(ms) when ms < 60_000,
    do: gettext("{$seconds} s", seconds: Localized.number(Float.round(ms / 1000, 1)))

  defp seconds(ms),
    do: gettext("{$minutes} min", minutes: Localized.number(round(ms / 60_000)))
end
