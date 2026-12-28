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
  beside the live version is filled. A place the person may not open is drawn with no link.

  It is a section of Checks and learning (`MishkaAutomationWeb.Checks.Section`) and reads the
  address's nothing; its links to the lessons set `lessons`, those of a prompt open Prompt versions.

  ## Test ids

  `checks-loop`, each `checks-loop-<steps|rejected|proposed|approved|versions|evals|shadow|promoted>`
  (`data-role="value"` and `"note"`, `data-kind`),
  `checks-loop-loading`, `checks-loop-error`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Learning.Week
  alias MishkaAutomation.Topics
  alias MishkaAutomationWeb.Checks.{Section, Versions}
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

  @impl true
  def mount(socket), do: {:ok, assign(socket, numbers: nil, failed?: false, refresh_due: nil)}

  @impl true
  def update(%{heard: message}, socket), do: {:ok, heard(socket, message)}

  def update(%{context: context} = assigns, socket) do
    new_socket =
      socket
      |> assign(id: assigns.id, context: context, may: may(context.actor))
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
    assigns = assign(assigns, :steps, steps(assigns.numbers, assigns.may, assigns.context))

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
      </Section.card>
    </div>
    """
  end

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
    </.dynamic_tag>
    """
  end

  defp kind(kind), do: Map.fetch!(@kinds, kind)

  defp link_attributes(%{to: nil}), do: []

  defp link_attributes(%{to: {kind, to}}),
    do: [href: to, "data-phx-link": kind, "data-phx-link-state": "push"]

  defp steps(numbers, may, context) do
    numbers = numbers || @none
    decisions = "#{Routes.decisions_path()}?tab=answered"
    versions = {"patch", Section.path(context, %{}) <> "#prompt-versions"}

    [
      %{
        key: "steps",
        value: Localized.number(numbers.steps),
        name: gettext("Step runs"),
        sub: recorded(numbers),
        icon: "pulse",
        kind: :auto,
        to: may["automation.runs"] && {"redirect", Routes.runs_path()}
      },
      %{
        key: "rejected",
        value: Localized.number(numbers.rejected),
        name: gettext("Rejected"),
        sub: gettext("refused or sent back"),
        icon: "x",
        kind: :auto,
        to: may["automation.decisions"] && {"redirect", decisions}
      },
      %{
        key: "proposed",
        value: Localized.number(numbers.proposed),
        name: gettext("Lessons proposed"),
        sub: waiting(numbers.waiting),
        icon: "spark",
        kind: :auto,
        to: {"patch", Section.path(context, %{"lessons" => "proposed"}) <> "#lessons"}
      },
      %{
        key: "approved",
        value: Localized.number(numbers.approved),
        name: gettext("Approved"),
        sub: gettext("a person picks how far it reaches"),
        icon: "user",
        kind: :human,
        to: {"patch", Section.path(context, %{"lessons" => "active"}) <> "#lessons"}
      },
      %{
        key: "versions",
        value: Localized.number(numbers.versions),
        name: gettext("New prompt version"),
        sub: gettext("a step asks its model something else"),
        icon: "doc",
        kind: :auto,
        to: versions
      },
      %{
        key: "evals",
        value: Localized.number(numbers.tried),
        name: gettext("Eval set"),
        sub: stopped(numbers),
        icon: "beaker",
        kind: :auto,
        to: versions
      },
      %{
        key: "shadow",
        value: Localized.number(numbers.shadows + numbers.shares),
        name: gettext("Shadow, then 5%"),
        sub: shadowing(numbers),
        icon: "eye",
        kind: if(numbers.shadowing + numbers.sharing > 0, do: :now, else: :live),
        to: versions
      },
      %{
        key: "promoted",
        value: Localized.number(numbers.promoted),
        name: gettext("Promoted"),
        sub: gettext("a person says yes"),
        icon: "checkc",
        kind: :human,
        to: versions
      }
    ]
    |> Enum.map(&Map.merge(&1, %{first?: false, last?: false, to: &1.to || nil}))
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
