# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.PullCard do
  @moduledoc """
  "MCP mode, your own agent pulls the work" (#40): the one command that connects an agent to the
  site, the six tools it takes a task with, and what is ready to be taken now.

  A tool opens a drawer that says what it takes and gives (`drawer/1`, from the page's `verb`). On
  All sites there is no command, since an address is one site's.

  ## Test ids

  `coding-pull`, `coding-pull-connected`, `coding-pull-command`, `coding-pull-copy`,
  `coding-pull-site`, `coding-verb` (with `data-tool`), `coding-ready` (with `data-task`),
  `coding-ready-none`, `coding-pull-hub`; the drawer is `#coding-verb-drawer`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Coding.{Pairing, TaskWords}
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaCmsCoreWeb.Live.Admin.{LivePage, Windows}

  @drawer "coding-verb-drawer"
  @ready 3

  @doc "What a page starts with."
  @spec attach(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def attach(%{assigns: %{current_user: %{site_id: site_id}}} = socket),
    do: assign(socket, verb: nil, command: Pairing.connect(site_id))

  attr(:floor, :map, required: true, doc: "nil while it is read")
  attr(:command, :map, required: true, doc: "`Pairing.connect/1`'s, nil on All sites")

  @doc "The card."
  def card(assigns) do
    ready =
      assigns.floor &&
        assigns.floor.tasks
        |> Enum.filter(&(&1.state == :ready))
        |> Enum.take(-@ready)
        |> Enum.reverse()

    assigns =
      assign(assigns, verbs: Enum.with_index(verbs()), last: length(verbs()) - 1, ready: ready)

    ~H"""
    <Components.dark_block
      tag="section"
      class="flex min-w-0 flex-col rounded-2xl p-[22px] text-white max-[640px]:p-4"
      data-testid="coding-pull"
    >
      <div class="flex flex-wrap items-center justify-between gap-2.5">
        <h2 class="m-0 text-[10px] font-bold uppercase tracking-[0.12em] text-[#a8a5a0]">
          {gettext("MCP mode · your own agent pulls the work")}
        </h2>
        <span
          :if={@floor}
          class="inline-flex items-center gap-1.5 rounded-[20px] bg-[#a5a1ff]/15 px-[11px] py-1 text-[10.5px] font-bold text-[#a5a1ff]"
          data-testid="coding-pull-connected"
        >
          <span class="h-1.5 w-1.5 flex-none rounded-full bg-[#a5a1ff]"></span>
          {connected(@floor.connected)}
        </span>
      </div>

      <div
        :if={@command}
        class="mt-3 flex items-center gap-2.5 rounded-xl border border-[#2c2a31] bg-[#1f1e24] py-2.5 pe-3 ps-3.5"
      >
        <span
          class={[
            "min-w-0 flex-1 text-[12px] leading-[1.6] text-[#c9c7d1] [overflow-wrap:anywhere]",
            Components.mono_font()
          ]}
          data-testid="coding-pull-command"
        >
          {@command.command}
        </span>
        <button
          type="button"
          phx-click={LivePage.copy(@command.command)}
          class="mk-btn inline-flex flex-none cursor-pointer items-center gap-1.5 rounded-lg border border-white/20 bg-transparent px-2.5 py-1 text-[11px] font-bold text-white max-[640px]:min-h-11"
          data-testid="coding-pull-copy"
        >
          <Components.glyph name="copy" size={11} />{gettext("Copy")}
        </button>
      </div>
      <Pairing.key_note :if={@command && @command.key?} class="mt-2 text-[#b3b0a8]" />
      <p
        :if={is_nil(@command)}
        class="mt-3 mb-0 rounded-xl border border-dashed border-[#3a3842] px-3.5 py-2.5 text-[12px] font-medium text-[#c9c7d1]"
        data-testid="coding-pull-site"
      >
        {gettext(
          "Each site has its own address. Pick one site to see the command that connects an agent to it."
        )}
      </p>

      <div class="mt-4 flex items-start overflow-x-auto">
        <button
          :for={{verb, index} <- @verbs}
          type="button"
          phx-click="verb_open"
          phx-value-tool={verb.tool}
          title={gettext("What this tool does")}
          class="mk-btn flex min-w-[84px] flex-1 cursor-pointer flex-col items-center gap-[7px] border-0 bg-transparent p-0"
          data-testid="coding-verb"
          data-tool={verb.tool}
        >
          <span class="flex w-full items-center" aria-hidden="true">
            <span class={["h-0.5 flex-1", index > 0 && "bg-[#3a3842]"]}></span>
            <span class="flex h-[34px] w-[34px] flex-none items-center justify-center rounded-full border border-[#3a3842] bg-[#26252c] text-[#a5a1ff]">
              <Components.glyph name={verb.icon} size={15} />
            </span>
            <span class={["h-0.5 flex-1", index < @last && "bg-[#3a3842]"]}></span>
          </span>
          <span class="flex min-h-7 items-center px-[5px] text-center text-[11px] font-bold leading-[1.25] text-white">
            {verb.name}
          </span>
          <span class={["text-center text-[9.5px] text-[#a8a5a0]", Components.mono_font()]}>
            {verb.tool}
          </span>
        </button>
      </div>

      <div class="mt-4 grid grid-cols-3 gap-2.5 max-[640px]:grid-cols-1">
        <div
          :for={fact <- facts()}
          class="rounded-xl border border-[#2c2a31] bg-[#1f1e24] px-3 py-[11px]"
        >
          <div class="flex items-center gap-[7px] text-[12px] font-bold text-white">
            <Components.glyph name={fact.icon} size={14} class={fact.class} />{fact.title}
          </div>
          <div class="mt-1 text-[11.5px] font-medium leading-[1.5] text-[#b3b0a8]">{fact.text}</div>
        </div>
      </div>

      <div class="mt-auto pt-[18px]">
        <div class="flex items-center justify-between gap-2.5">
          <h3 class="m-0 text-[10px] font-bold uppercase tracking-[0.12em] text-[#a8a5a0]">
            {gettext("Ready to pull now")}
          </h3>
          <.link
            navigate={Routes.hub_path()}
            class="text-[11.5px] font-bold text-[#a5a1ff] no-underline"
            data-testid="coding-pull-hub"
          >
            {gettext("Open the hub")}
          </.link>
        </div>
        <div class={[
          "mt-2 flex flex-col gap-[5px] text-[11px] text-[#c9c7d1]",
          Components.mono_font()
        ]}>
          <.link
            :for={task <- @ready || []}
            navigate={Routes.coding_job_path(task.id)}
            class="mk-btn flex gap-2.5 rounded-[9px] border border-[#2c2a31] bg-[#1f1e24] px-2.5 py-[7px] text-[#c9c7d1] no-underline"
            data-testid="coding-ready"
            data-task={task.id}
          >
            <span :if={task.number} class="flex-none text-[#a5a1ff]">{task.number}</span>
            <span class="min-w-0 flex-1 truncate">{task.title}</span>
            <span class="flex-none text-[#a8a5a0]">{TaskWords.short(task.repository)}</span>
          </.link>
          <div
            :if={@ready == []}
            class="rounded-[9px] border border-dashed border-[#3a3842] px-2.5 py-[9px] text-[#a8a5a0]"
            data-testid="coding-ready-none"
          >
            {gettext("Nothing waits to be pulled. A new task shows here at once.")}
          </div>
        </div>
      </div>
    </Components.dark_block>
    """
  end

  defp connected(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\n0 {{No developer connected}}\none {{1 developer connected}}\n* {{{$count} developers connected}}",
        count: count
      )

  defp facts,
    do: [
      %{
        icon: "laptop",
        class: "text-[#a5a1ff]",
        title: gettext("Stays on their machine"),
        text: gettext("The code, the keys and the agent itself.")
      },
      %{
        icon: "shield",
        class: "text-[#4fd39f]",
        title: gettext("The server decides"),
        text: gettext("Only checks run on the server can pass a task.")
      },
      %{
        icon: "key",
        class: "text-[#f0b453]",
        title: gettext("Their own login"),
        text: gettext("A subscription login is used only here, by a person.")
      }
    ]

  attr(:verb, :map, default: nil)

  @doc "The drawer of one tool: what it does, what it takes and what it gives."
  def drawer(assigns) do
    ~H"""
    <UIAdapter.drawer
      id="coding-verb-drawer"
      title={(@verb && @verb.tool) || ""}
      sub={
        (@verb && gettext("{$name} · a tool of the hub for coding agents", name: @verb.name)) || ""
      }
      icon={(@verb && @verb.icon) || "list"}
    >
      <div :if={@verb} class="flex flex-col gap-4">
        <Components.drawer_section title={gettext("What it does")}>
          <p class="m-0 text-[12.5px] font-medium leading-[1.6] text-[#3a382f]">{@verb.does}</p>
        </Components.drawer_section>
        <Components.drawer_section title={gettext("In and out")}>
          <Components.drawer_rows rows={[
            {gettext("Takes"), @verb.takes},
            {gettext("Gives"), @verb.gives}
          ]} />
        </Components.drawer_section>
        <Components.drawer_note :if={@verb[:later]} tone={:warn} testid="coding-verb-later">
          {@verb.later}
        </Components.drawer_note>
        <Components.drawer_note>
          {gettext(
            "Every call goes through the hub: the tool policy, the rate limit and the log are the same as for any other caller."
          )}
        </Components.drawer_note>
      </div>
      <:actions>
        <Components.action_button variant={:primary} navigate={Routes.hub_path()}>
          {gettext("Open the hub")}
        </Components.action_button>
      </:actions>
    </UIAdapter.drawer>
    """
  end

  @doc "The press of a tool; any other answers nil."
  @spec press(String.t(), map(), Phoenix.LiveView.Socket.t()) ::
          Phoenix.LiveView.Socket.t() | nil
  def press("verb_open", %{"tool" => tool}, socket) do
    case Enum.find(verbs(), &(&1.tool == tool)) do
      nil -> socket
      verb -> socket |> assign(:verb, verb) |> Windows.open(@drawer, :drawer)
    end
  end

  def press(_event, _params, _socket), do: nil

  # In the order an agent calls them.
  defp verbs,
    do: [
      %{
        tool: "tasks.list",
        icon: "list",
        name: gettext("List my tasks"),
        does:
          gettext(
            "Lists the tasks this agent may take now, and the ones it has: of its projects, for it or for any agent."
          ),
        takes: gettext("nothing, or a repository"),
        gives: gettext("id, title, repository, branch")
      },
      %{
        tool: "tasks.claim",
        icon: "check",
        name: gettext("Claim one"),
        does:
          gettext("Takes one task. Only one agent can hold a task: a second claim is refused."),
        takes: gettext("the task id"),
        gives: gettext("a claim that ends when the agent goes quiet for 30 min")
      },
      %{
        tool: "tasks.context",
        icon: "book",
        name: gettext("Get its context"),
        does:
          gettext(
            "Gives what the agent needs: what is wrong, the repository, its branch, how to work, and what people wrote to it."
          ),
        takes: gettext("the task id"),
        gives: gettext("the work, the branch, the rules")
      },
      %{
        tool: "tasks.progress",
        icon: "pulse",
        name: gettext("Report progress"),
        does:
          gettext("Writes one line to the log of the task, so people can follow it on this page."),
        takes: gettext("the task id and a short text"),
        gives: gettext("what people wrote since")
      },
      %{
        tool: "tasks.ask",
        icon: "user",
        name: gettext("Ask for approval"),
        does:
          gettext(
            "Turns a permission request into a decision card. The agent waits until a person answers."
          ),
        takes: gettext("what it wants to do, and why"),
        gives: gettext("approved once, or refused with the reason")
      },
      %{
        tool: "tasks.submit",
        icon: "send",
        name: gettext("Submit"),
        does:
          gettext(
            "Hands the work in. The server runs its checks. The agent cannot pass its own work."
          ),
        takes: gettext("the task id and a summary"),
        gives: gettext("the result of the server checks"),
        later:
          gettext("This site has no place to run the checks yet, so no work can pass for now.")
      }
    ]
end
