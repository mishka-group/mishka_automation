# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Checks.Loop do
  @moduledoc """
  "The learning loop, this week" (#41, #339, design board Checks): what the runs did, what people
  refused, the lessons that came of it, the ones a person approved, the prompts written since, what
  their examples said and the ones a person published, in a row that closes on itself, each with its
  number of the last seven days (`MishkaAutomation.Learning.Week`) and a press that opens where it is
  seen. A step a person takes is amber, one that happens by itself is grey, and the one where a prompt answers
  beside the live version is filled. A place the person may not open is drawn with no link. Under each
  stands the number of the week before.

  Under the loop stands whether the work got better: how many checked steps passed at the first try, this week
  and the one before, and what else came of it, each a press from its tab.

  It is a section of Checks and learning (`MishkaAutomationWeb.Checks.Section`), above its tabs, and
  reads nothing of the address; its links into this page open the tab Lessons, on `lessons`, or Prompts.

  ## Test ids

  `checks-loop`, each `checks-loop-<steps|rejected|proposed|approved|versions|evals|shadow|promoted>`
  (`data-role="value"`, `"note"` and `"before"`, `data-kind`),
  `checks-loop-loading`, `checks-loop-error`, `checks-loop-since` with `checks-loop-better`,
  `checks-loop-still`, `checks-loop-also` and each `checks-loop-also-<repaired|proposed|read|retired>` (`data-role="before"`, the week before).
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Learning.Week
  alias MishkaAutomation.Topics
  alias MishkaAutomationWeb.Checks.{Findings, Section, Versions}
  alias MishkaAutomationWeb.{Components, Routes, SidebarMenu}
  alias MishkaAutomationWeb.Live.Refresh
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Localized

  @kinds %{
    auto: "border-[#dcdbf5] bg-white text-[#5c5a54]",
    human: "border-[#e0a23a] bg-[#fdf3dc] text-[#8a5a00]",
    live: "border-[#5b57d6] bg-[#5b57d6] text-white",
    now: "mk-pulse-i border-[#5b57d6] bg-[#5b57d6] text-white"
  }

  @none Map.from_keys(
          ~w(steps checked rejected proposed waiting approved versions tried stopped shadows shadowing shares sharing promoted)a,
          0
        )
        |> Map.put(:before, nil)

  # What each step of the loop counts, in its order.
  @counted [
    [:steps],
    [:rejected],
    [:proposed],
    [:approved],
    [:versions],
    [:tried],
    [:shadows, :shares],
    [:promoted]
  ]

  @impl true
  def mount(socket), do: {:ok, assign(socket, numbers: nil, failed?: false, refresh_due: nil)}

  @impl true
  def update(%{heard: message}, socket), do: {:ok, heard(socket, message)}

  def update(%{context: context} = assigns, socket) do
    new_socket =
      socket
      |> assign(id: assigns.id, context: context, may: may(context.actor))
      |> assign(:finds?, Findings.reads?(context.actor))
      |> first()

    {:ok, new_socket}
  end

  defp may(actor),
    do:
      Map.new(~w(automation.runs automation.decisions), fn page ->
        {page, AccessPermissions.match?(actor, %{}, permissions: SidebarMenu.permissions(page))}
      end)

  defp first(socket), do: Section.first(socket, &read/1)

  defp read(%{assigns: %{context: %{actor: actor}}}), do: fn -> Week.numbers(actor) end

  defp topics(site_id), do: Topics.checks(site_id) ++ Versions.topics(site_id)

  # A person let the held page go and looks now.
  defp heard(socket, {:moved, :all}), do: Refresh.refresh(socket, &read/1, now: true)

  # What moved is one of the page's own topics or another section's; only the page's own and those of
  # the prompts move these numbers. On All sites every site's do.
  defp heard(socket, {:moved, topics}) do
    case socket.assigns.context.site_id do
      nil ->
        Refresh.refresh(socket, &read/1)

      site_id ->
        if(Section.moved?(topics, topics(site_id)), do: refresh(socket), else: socket)
    end
  end

  defp heard(%{assigns: %{refresh_due: due}} = socket, :refresh_due) when is_reference(due),
    do: Refresh.due(socket, &read/1)

  defp heard(socket, _message), do: socket

  defp refresh(socket), do: Refresh.refresh(socket, &read/1)

  @impl true
  def handle_async(:refresh, {:ok, numbers}, socket) do
    new_socket =
      socket
      |> assign(numbers: numbers, failed?: false)
      |> Refresh.refreshed(&read/1)

    {:noreply, new_socket}
  end

  def handle_async(:refresh, {:exit, _reason}, socket) do
    new_socket =
      socket
      |> assign(failed?: is_nil(socket.assigns.numbers))
      |> Refresh.refreshed(&read/1)

    {:noreply, new_socket}
  end

  @impl true
  def handle_event("retry", _params, socket) do
    new_socket =
      socket
      |> assign(failed?: false)
      |> Refresh.refresh(&read/1, now: true)

    {:noreply, new_socket}
  end

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :steps, steps(assigns.numbers, assigns.may))

    ~H"""
    <div>
      <Section.card class="pb-8" data-testid="checks-loop">
        <Section.head title={gettext("The learning loop, this week")}>
          <:sub>
            {gettext(
              "What people reject becomes a lesson, and a lesson that holds a new prompt. A person stands at two places in the loop, and nothing passes them by itself."
            )}
          </:sub>
          <div class="flex flex-wrap gap-2">
            <span class="inline-flex items-center gap-1.5 rounded-full bg-[#fdf3dc] px-2.5 py-1 text-[11px] font-bold text-[#8a5a00]">
              <Components.glyph name="user" size={11} stroke="2" />{gettext("a person decides here")}
            </span>
            <span class="inline-flex items-center rounded-full bg-[#f2f1ec] px-2.5 py-1 text-[11px] font-bold text-[#5c5a54]">
              {gettext("runs by itself")}
            </span>
          </div>
        </Section.head>

        <Section.failed
          :if={@failed?}
          title={gettext("The numbers of the loop could not be read")}
          target={@myself}
          testid="checks-loop-error"
        />
        <div
          :if={!@failed?}
          class="mt-5 flex items-start max-[900px]:grid max-[900px]:grid-cols-4 max-[900px]:gap-y-4 max-[640px]:grid-cols-2"
          aria-busy={is_nil(@numbers) && "true"}
        >
          <.step :for={step <- @steps} step={step} read?={not is_nil(@numbers)} />
        </div>
        <div
          :if={!@failed?}
          class="relative mx-[6%] mt-3 h-[22px] rounded-b-[18px] border-2 border-t-0 border-dashed border-[#c3c1f0] max-[640px]:mx-2"
        >
          <span class="absolute -bottom-3 left-1/2 inline-flex -translate-x-1/2 items-center gap-1.5 whitespace-nowrap rounded-full border border-[#c3c1f0] bg-[#f2f1fc] px-2.5 py-1 text-[11px] font-bold text-[#4f4bcc] max-[640px]:text-[10px]">
            <Components.glyph name="loop" size={11} stroke="2" />
            {gettext("the next run reads the approved lesson")}
          </span>
        </div>
        <.since :if={@numbers} numbers={@numbers} context={@context} finds?={@finds?} />
      </Section.card>
    </div>
    """
  end

  attr(:numbers, :map, required: true)
  attr(:context, :map, required: true)
  attr(:finds?, :boolean, required: true)

  # Whether the work got better: what the numbers of two weeks say, and where to look next.
  defp since(assigns) do
    assigns = assign(assigns, :also, also(assigns.numbers, assigns.finds?))

    ~H"""
    <div
      :if={@numbers.first.of > 0 or @also != []}
      class="mt-7 grid grid-cols-[minmax(0,1.5fr)_minmax(0,1fr)] gap-x-6 gap-y-4 border-t border-[#f0efea] pt-4 max-[760px]:grid-cols-1"
      data-testid="checks-loop-since"
    >
      <div :if={@numbers.first.of > 0} data-testid="checks-loop-better">
        <h3 class="m-0 text-[11.5px] font-bold text-[#6f6d68]">{gettext("Did it get better?")}</h3>
        <p class="m-0 mt-1 text-[13.5px] font-bold leading-[1.5] text-[#17161a]">
          {first_tries(@numbers)}
        </p>
        <p class="m-0 mt-0.5 text-[12px] font-medium leading-[1.5] text-[#6f6d68]">
          {gettext("Other things changed too: this is a count, not a proof.")}
          <.link
            :if={@finds?}
            patch={Section.tab_path("findings", %{"findings" => "new"})}
            class="font-bold text-[#4f4bcc] no-underline hover:underline"
            data-testid="checks-loop-still"
          >
            {gettext("See what still fails")}
          </.link>
        </p>
      </div>
      <div :if={@also != []} data-testid="checks-loop-also">
        <h3 class="m-0 text-[11.5px] font-bold text-[#6f6d68]">{gettext("Also this week")}</h3>
        <div class="mt-1.5 flex flex-wrap gap-2">
          <.link
            :for={{key, words, before, tone, to} <- @also}
            patch={to}
            class={[
              "inline-flex items-center rounded-full px-2.5 py-1 text-[11.5px] font-bold no-underline hover:underline max-[640px]:min-h-11",
              tone
            ]}
            data-testid={"checks-loop-also-" <> key}
          >
            {words}
            <span
              :if={before > 0}
              class="ms-1.5 font-semibold opacity-80"
              data-role="before"
            >
              {gettext("last week {$n}", n: Localized.number(before))}
            </span>
          </.link>
        </div>
      </div>
    </div>
    """
  end

  defp first_tries(%{first: %{of: of, passed: passed}, before: %{first: %{of: 0}}}),
    do:
      gettext("{$passed} of {$of} checked steps passed at the first try.",
        passed: Localized.number(passed),
        of: Localized.number(of)
      )

  defp first_tries(%{first: %{of: of, passed: passed}, before: %{first: before}}),
    do:
      gettext(
        "{$passed} of {$of} checked steps passed at the first try. Last week {$before} of {$of_before}.",
        passed: Localized.number(passed),
        of: Localized.number(of),
        before: Localized.number(before.passed),
        of_before: Localized.number(before.of)
      )

  # What came of it beside the eight numbers, each a press from where it stands.
  defp also(numbers, finds?) do
    Enum.filter(
      [
        finds? && numbers.repaired > 0 &&
          {"repaired", repaired(numbers.repaired), numbers.before.repaired,
           "bg-[#edf7f1] text-[#177a53]", Section.tab_path("findings", %{"findings" => "fixed"})},
        numbers.from_repairs > 0 &&
          {"proposed", from_repairs(numbers.from_repairs), numbers.before.from_repairs,
           "bg-[#fdf3dc] text-[#8a5a00]", Section.tab_path("lessons", %{"lessons" => "proposed"})},
        numbers.readers > 0 &&
          {"read", readers(numbers.readers), numbers.before.readers,
           "bg-[#f2f1fc] text-[#4f4bcc]", Section.tab_path("lessons", %{"lessons" => "active"})},
        numbers.retired > 0 &&
          {"retired", retired(numbers.retired), numbers.before.retired,
           "bg-[#f2f1ec] text-[#5c5a54]", Section.tab_path("lessons", %{"lessons" => "retired"})}
      ],
      & &1
    )
  end

  defp repaired(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 step repaired its work in its run}}\n* {{{$count} steps repaired their work in their run}}",
        count: count
      )

  defp from_repairs(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 lesson proposed from a repair}}\n* {{{$count} lessons proposed from repairs}}",
        count: count
      )

  defp readers(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 run read a lesson}}\n* {{{$count} runs read a lesson}}",
        count: count
      )

  defp retired(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 lesson retired}}\n* {{{$count} lessons retired}}",
        count: count
      )

  attr(:step, :map, required: true)
  attr(:read?, :boolean, required: true)

  defp step(assigns) do
    ~H"""
    <.dynamic_tag
      tag_name={if @step.to, do: "a", else: "div"}
      {link_attributes(@step)}
      class={[
        "flex min-w-0 flex-1 flex-col items-center gap-1.5 rounded-xl pb-1 text-[#1b1a18] no-underline",
        @step.to && "mk-card"
      ]}
      data-testid={"checks-loop-" <> @step.key}
      data-kind={@step.kind}
    >
      <span class="flex w-full items-center">
        <span class={["h-0.5 flex-1", (@step.first? && "bg-transparent") || "bg-[#dcdbf5]"]}></span>
        <span class={[
          "flex h-[42px] w-[42px] flex-none items-center justify-center rounded-full border-2",
          kind(@step.kind)
        ]}>
          <Components.glyph name={@step.icon} size={18} />
        </span>
        <span class={["h-0.5 flex-1", (@step.last? && "bg-transparent") || "bg-[#dcdbf5]"]}></span>
      </span>
      <span
        :if={@read?}
        class={[
          "text-[19px] font-semibold tracking-[-0.02em]",
          "text-[#17161a]",
          Components.space_font()
        ]}
        data-role="value"
      >
        {@step.value}
      </span>
      <span :if={!@read?} class="mk-skel my-1 h-5 w-10 rounded" data-testid="checks-loop-loading"></span>
      <span class="px-1 text-center text-[11.5px] font-bold text-[#17161a]">
        {@step.name}
      </span>
      <span class="px-1 text-center text-[10.5px] font-medium text-[#6f6d68]" data-role="note">
        {@step.sub}
      </span>
      <span
        :if={@step.before}
        class={["px-1 text-center text-[10.5px] font-semibold", before(@step)]}
        data-role="before"
      >
        {gettext("last week {$count}", count: Localized.number(@step.before))}
      </span>
    </.dynamic_tag>
    """
  end

  # Only fewer refusals are good by themselves; more of the others is more, not better.
  defp before(%{key: "rejected", before: before, count: count}) when count < before,
    do: "text-[#177a53]"

  defp before(_step), do: "text-[#8a877f]"

  defp kind(kind), do: Map.fetch!(@kinds, kind)

  defp link_attributes(%{to: nil}), do: []

  defp link_attributes(%{to: {kind, to}}),
    do: [href: to, "data-phx-link": kind, "data-phx-link-state": "push"]

  defp steps(numbers, may) do
    numbers = numbers || @none
    decisions = "#{Routes.decisions_path()}?tab=answered"
    versions = {"patch", Section.tab_path("prompts")}

    [
      %{
        key: "steps",
        name: gettext("Step runs"),
        sub: recorded(numbers),
        icon: "pulse",
        kind: :auto,
        to: may["automation.runs"] && {"redirect", Routes.runs_path()}
      },
      %{
        key: "rejected",
        name: gettext("Rejected"),
        sub: gettext("refused or sent back"),
        icon: "x",
        kind: :auto,
        to: may["automation.decisions"] && {"redirect", decisions}
      },
      %{
        key: "proposed",
        name: gettext("Lessons proposed"),
        sub: waiting(numbers.waiting),
        icon: "spark",
        kind: :auto,
        to: {"patch", Section.tab_path("lessons", %{"lessons" => "proposed"})}
      },
      %{
        key: "approved",
        name: gettext("Approved"),
        sub: gettext("a person picks how far it reaches"),
        icon: "user",
        kind: :human,
        to: {"patch", Section.tab_path("lessons", %{"lessons" => "active"})}
      },
      %{
        key: "versions",
        name: gettext("New prompt version"),
        sub: gettext("a step asks its model something else"),
        icon: "doc",
        kind: :auto,
        to: versions
      },
      %{
        key: "evals",
        name: gettext("Eval set"),
        sub: stopped(numbers),
        icon: "beaker",
        kind: :auto,
        to: versions
      },
      %{
        key: "shadow",
        name: gettext("Shadow, then 5%"),
        sub: shadowing(numbers),
        icon: "eye",
        kind: if(numbers.shadowing + numbers.sharing > 0, do: :now, else: :live),
        to: versions
      },
      %{
        key: "promoted",
        name: gettext("Promoted"),
        sub: gettext("a person says yes"),
        icon: "checkc",
        kind: :human,
        to: versions
      }
    ]
    |> Enum.zip_with(@counted, fn step, of ->
      count = Enum.sum_by(of, &numbers[&1])
      before = numbers.before && Enum.sum_by(of, &numbers.before[&1])

      Map.merge(step, %{
        value: Localized.number(count),
        count: count,
        before: before,
        first?: false,
        last?: false,
        to: step.to || nil
      })
    end)
    |> List.update_at(0, &%{&1 | first?: true})
    |> List.update_at(-1, &%{&1 | last?: true})
  end

  defp recorded(%{checked: 0}), do: gettext("each one is recorded")

  defp recorded(%{checked: checked}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 was checked}}\n* {{{$count} were checked}}",
        count: checked
      )

  defp stopped(%{tried: 0}), do: gettext("no draft was asked")
  defp stopped(%{stopped: 0}), do: gettext("none was stopped")

  defp stopped(%{stopped: count}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 did worse, stopped}}\n* {{{$count} did worse, stopped}}",
        count: count
      )

  defp shadowing(%{shadowing: 0, sharing: 0}), do: gettext("beside the live version")

  defp shadowing(%{shadowing: shadows, sharing: 0}),
    do: gettext("{$count} in shadow now", count: shadows)

  defp shadowing(%{shadowing: 0, sharing: shares}),
    do: gettext("{$count} on a share of the runs now", count: shares)

  defp shadowing(%{shadowing: shadows, sharing: shares}),
    do:
      gettext("{$shadows} in shadow, {$shares} on a share of the runs now",
        shadows: shadows,
        shares: shares
      )

  defp waiting(0), do: gettext("none waits for you")

  defp waiting(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 waits for a person}}\n* {{{$count} wait for a person}}",
        count: count
      )
end
