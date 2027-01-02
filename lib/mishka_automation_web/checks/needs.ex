# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Checks.Needs do
  @moduledoc """
  "Needs you now" on Checks and learning (#420): one tile for each thing that waits for the person who
  looks, with how much of it and a link to where they settle it: new findings, lessons that wait for a
  yes, prompts that came through shadow, and checks that need a look. What has nothing waiting, or is not
  theirs to settle, has no tile; with none at all a line says so.

  A section of `MishkaAutomationWeb.Checks.Section`, above the tabs. It reads nothing: its numbers are the
  page's (`context.numbers`, `MishkaAutomationWeb.Checks.Numbers`).

  ## Test ids

  `checks-needs`, each `checks-need-<findings|lessons|prompts|checks>`, `checks-needs-none`,
  `checks-needs-loading`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Learning.Lessons
  alias MishkaAutomationWeb.Checks.{Packs, Section}
  alias MishkaAutomationWeb.Components

  @impl true
  def update(%{heard: _message}, socket), do: {:ok, socket}

  def update(%{context: context} = assigns, socket),
    do: {:ok, assign(socket, id: assigns.id, context: context, numbers: context.numbers)}

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :needs, needs(assigns.numbers, assigns.context))

    ~H"""
    <div>
      <section aria-labelledby="checks-needs-title" data-testid="checks-needs">
        <h2 id="checks-needs-title" class="m-0 mb-2 text-[13px] font-bold text-[#17161a]">
          {gettext("Needs you now")}
        </h2>
        <div
          :if={is_nil(@numbers)}
          class="mk-late grid grid-cols-4 gap-2.5 max-[900px]:grid-cols-2 max-[420px]:grid-cols-1"
          data-testid="checks-needs-loading"
        >
          <span :for={_ <- 1..2} class="mk-skel h-[62px] rounded-xl"></span>
        </div>
        <p
          :if={@needs == []}
          class="m-0 rounded-xl border border-[#cfe9dc] bg-[#f3f8f4] px-3.5 py-2.5 text-[12.5px] font-semibold text-[#177a53]"
          data-testid="checks-needs-none"
        >
          {gettext("Nothing waits for you. The checks and lessons below are up to date.")}
        </p>
        <div
          :if={is_list(@needs) and @needs != []}
          class="grid grid-cols-4 gap-2.5 max-[900px]:grid-cols-2 max-[420px]:grid-cols-1"
        >
          <.link
            :for={need <- @needs}
            patch={need.to}
            class={[
              "mk-card flex min-w-0 items-center gap-3 rounded-xl border px-3.5 py-3 text-[#1b1a18] no-underline",
              tone(need.tone)
            ]}
            data-testid={"checks-need-" <> need.key}
          >
            <span class={[
              "flex-none text-[22px] font-semibold leading-none",
              number(need.tone),
              Components.space_font()
            ]}>
              {need.count}
            </span>
            <span class="min-w-0">
              <span class="block text-[12.5px] font-bold leading-[1.35]">{need.title}</span>
              <span class="block text-[11.5px] font-medium leading-[1.4] text-[#5c5a54]">
                {need.text}
              </span>
            </span>
          </.link>
        </div>
      </section>
    </div>
    """
  end

  defp tone(:hot), do: "border-[#f0d5dc] bg-[#fbeef1]"
  defp tone(:amber), do: "border-[#f1e0b8] bg-[#fdf8ec]"
  defp tone(:plain), do: "border-[#ecebe6] bg-white"

  defp number(:hot), do: "text-[#a23a52]"
  defp number(:amber), do: "text-[#8a5a00]"
  defp number(:plain), do: "text-[#17161a]"

  defp needs(nil, _context), do: nil

  defp needs(numbers, context) do
    [
      findings(numbers.findings, context),
      Lessons.may_decide?(context.actor) && lessons(numbers.lessons, context),
      prompts(numbers.ready, context),
      Packs.may_make?(context) && checks(numbers.care, context)
    ]
    |> Enum.filter(& &1)
  end

  defp findings(%{keep: keep, runs: runs, new: new}, context) when new > 0,
    do: %{
      key: "findings",
      count: new,
      tone: if(keep > 0, do: :hot, else: :amber),
      title: findings_title(new, runs),
      text: gettext("Fix the work, or mark it as known"),
      to: to(context, "findings", %{"findings" => "new"})
    }

  defp findings(_none, _context), do: nil

  # What it counts is of every site the page shows, so the tab is not kept to one of them.
  defp to(context, tab, kept \\ %{}),
    do: Section.tab_path(context, tab, Map.put(kept, "site", nil))

  defp findings_title(new, 0),
    do:
      gettext(".input {$count :number}\n.match $count\none {{new finding}}\n* {{new findings}}",
        count: new
      )

  defp findings_title(new, runs),
    do:
      gettext(
        ".input {$new :number}\n.input {$runs :number}\n.match $new $runs\none one {{new finding, 1 run waits}}\none * {{new finding, {$runs} runs wait}}\n* one {{new findings, 1 run waits}}\n* * {{new findings, {$runs} runs wait}}",
        new: new,
        runs: runs
      )

  defp lessons(%{proposed: count}, context) when count > 0,
    do: %{
      key: "lessons",
      count: count,
      tone: :amber,
      title:
        gettext(
          ".input {$count :number}\n.match $count\none {{lesson waits for your yes}}\n* {{lessons wait for your yes}}",
          count: count
        ),
      text: gettext("The next run reads what you approve"),
      to: to(context, "lessons", %{"lessons" => "proposed"})
    }

  defp lessons(_none, _context), do: nil

  defp prompts([%{workflow_id: id, step_id: step} | _more] = ready, context) do
    count = length(ready)

    %{
      key: "prompts",
      count: count,
      tone: :amber,
      title:
        gettext(
          ".input {$count :number}\n.match $count\none {{prompt is ready to publish}}\n* {{prompts are ready to publish}}",
          count: count
        ),
      text: gettext("In shadow it did no worse than the live one"),
      to: to(context, "prompts", %{"prompt" => id <> ":" <> step})
    }
  end

  defp prompts(_none, _context), do: nil

  defp checks([_one | _more] = care, context) do
    count = length(care)

    %{
      key: "checks",
      count: count,
      tone: :plain,
      title:
        gettext(
          ".input {$count :number}\n.match $count\none {{check needs a look}}\n* {{checks need a look}}",
          count: count
        ),
      text: gettext("Overruled often, slow, or it never fails"),
      to: to(context, "checks")
    }
  end

  defp checks(_none, _context), do: nil
end
