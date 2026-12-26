# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Bots.Uses do
  @moduledoc """
  The tab "What it may use" of a bot's page (#59, design board Bot) and what its buttons do: a tool's policy, saved as it
  is pressed; "Give it a tool"; a tool taken away, with Undo; the bot's skills and the memories it is kept to. The
  signals that wake it stand on the Overview (`MishkaAutomationWeb.Bots.Tabs`), whose buttons are answered here too.

  The page calls `attach/2` in `mount/3` with its `reload`, draws `window/1` and
  `MishkaCmsCoreWeb.Live.Admin.Ask.window/1`, and hands the question's answer on (`take/3`, `drop/3`): it reaches the
  page's own `handle_event/3`, never a hook.

  ## Test ids

  `bot-uses`, `bot-give-tool`, `bot-give-skill`, `bot-skill` (with `data-skill`), `bot-skill-drop`,
  `bot-give-memory`, `bot-memory` (with `data-memory`), `bot-memory-drop`, `bot-give-signal`, `bot-signal-drop`,
  `bot-uses-window-save`; the rows' own in `MishkaAutomationWeb.Templates.BotToolRows`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  import Phoenix.LiveView, only: [attach_hook: 4]

  alias MishkaAutomation.Bots.{Page, Signals, Tools}
  alias MishkaAutomation.Bots.Page.{MemoryGiveForm, SignalGiveForm, SkillGiveForm, ToolGiveForm}
  alias MishkaAutomation.{BotTool, Scope}
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomationWeb.Bots.{Parts, Rules}
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Windows}
  alias MishkaGervaz.Table.Web.Live, as: Table
  alias MishkaGervaz.Toast
  alias Phoenix.LiveView.Socket

  @window "bot-uses-window"
  @policies ~w(alone ask never)
  @label "text-[10.5px] font-bold uppercase tracking-[0.05em] text-[#6f6d68]"

  @doc "Answers the tab's buttons on the page; `reload` reads the page's facts again after a change."
  @spec attach(Socket.t(), (Socket.t() -> Socket.t())) :: Socket.t()
  def attach(socket, reload) do
    socket
    |> assign(:gives, nil)
    |> attach_hook(:bot_uses, :handle_event, &pressed(&1, &2, &3, reload))
    |> attach_hook(:bot_uses_saved, :handle_info, &saved(&1, &2, reload))
  end

  ## What its buttons do

  defp pressed("give_" <> what, _params, %{assigns: %{may_write?: true}} = socket, _reload)
       when what in ["tool", "skill", "memory", "signal"] do
    known = if what == "signal", do: Signals.known(socket.assigns.bot.site_id), else: []

    new_socket =
      socket
      |> assign(:gives, %{what: what, round: System.unique_integer([:positive]), known: known})
      |> Windows.open(@window)

    {:halt, new_socket}
  end

  defp pressed(
         "tool_policy:" <> id,
         %{"policy" => policy},
         %{assigns: %{may_write?: true}} = socket,
         reload
       )
       when policy in @policies do
    act(socket, id, reload, fn tool, person ->
      with {:ok, saved} <- Scope.update(tool, :allow, %{policy: policy}, person),
           do: {:ok, allowed(saved, socket.assigns.bot), []}
    end)
  end

  defp pressed("ask_take_tool", %{"id" => id}, %{assigns: %{may_write?: true}} = socket, reload) do
    case Page.tool(socket.assigns.reader, id) do
      nil ->
        {:halt, reload.(socket)}

      tool ->
        confirm = [
          title:
            gettext("Take {$tool} away from {$bot}?",
              tool: tool.name,
              bot: socket.assigns.bot.name
            ),
          body: gettext("It can no longer call this tool. A run that needs it is refused it."),
          tone: :danger,
          confirm_label: gettext("Take it away")
        ]

        {:halt, Ask.ask(socket, confirm, tool, "do_take_tool", %{"id" => id})}
    end
  end

  defp pressed("ask_drop_skill", %{"skill" => name}, socket, _reload) do
    confirm = [
      title:
        gettext("Take the skill {$skill} away from {$bot}?",
          skill: name,
          bot: socket.assigns.bot.name
        ),
      body: gettext("It no longer loads it. You can give it again."),
      tone: :warn,
      confirm_label: gettext("Take it away")
    ]

    {:halt, Ask.ask(socket, confirm, name, "do_drop_skill", %{"skill" => name})}
  end

  defp pressed("ask_drop_memory", %{"memory" => id}, %{assigns: %{bot: bot}} = socket, _reload) do
    name = memory_name(bot, id, socket.assigns.reader)

    confirm = [
      title: gettext("Take the memory {$memory} away from {$bot}?", memory: name, bot: bot.name),
      body:
        if(bot.memories == [id],
          do:
            gettext(
              "It is the last one it is kept to. After it the bot searches every memory shared with the site."
            ),
          else: gettext("It no longer searches it. You can give it again.")
        ),
      tone: :warn,
      confirm_label: gettext("Take it away")
    ]

    {:halt, Ask.ask(socket, confirm, name, "do_drop_memory", %{"memory" => id})}
  end

  defp pressed("ask_drop_signal", %{"signal" => name}, socket, _reload) do
    confirm = [
      title:
        gettext("Stop waking {$bot} on {$signal}?", signal: name, bot: socket.assigns.bot.name),
      body: gettext("What came already stays in its mailbox. You can add the signal again."),
      tone: :warn,
      confirm_label: gettext("Stop it")
    ]

    {:halt, Ask.ask(socket, confirm, name, "do_drop_signal", %{"signal" => name})}
  end

  defp pressed(_event, _params, socket, _reload), do: {:cont, socket}

  defp act(socket, id, reload, fun) do
    with %BotTool{} = tool <- Page.tool(socket.assigns.reader, id),
         {:ok, text, opts} <- fun.(tool, socket.assigns.reader) do
      {:halt, socket |> reload.() |> Toast.push(:ok, text, opts)}
    else
      nil ->
        {:halt,
         socket |> reload.() |> Toast.push(:error, gettext("The bot has this tool no more."))}

      {:error, error} ->
        {:halt,
         socket
         |> reload.()
         |> Toast.push(:error, Raised.refusal(error, "a change of a bot's tool"))}
    end
  end

  defp allowed(%{name: name, policy: :alone}, bot),
    do: gettext("{$bot} may call {$tool} alone now.", bot: bot.name, tool: name)

  defp allowed(%{name: name, policy: :ask}, bot),
    do: gettext("{$bot} asks first before {$tool} now.", bot: bot.name, tool: name)

  defp allowed(%{name: name}, bot),
    do: gettext("{$bot} never calls {$tool} now.", bot: bot.name, tool: name)

  @doc "Takes the tool `params` name away, once the person confirmed it: the page's `\"do_take_tool\"`."
  @spec take(Socket.t(), map(), (Socket.t() -> Socket.t())) :: Socket.t()
  def take(%{assigns: %{may_write?: true, bot: bot}} = socket, %{"id" => id}, reload) do
    {:halt, new_socket} =
      act(socket, id, reload, fn tool, person ->
        with :ok <- Scope.destroy(tool, :take, person) do
          text = gettext("{$bot} can no longer use {$tool}.", bot: bot.name, tool: tool.name)
          {:ok, text, [undo: {:bot_tool, Map.take(tool, [:bot_id, :name, :policy, :why])}]}
        end
      end)

    new_socket
  end

  def take(socket, _params, _reload), do: socket

  defp memory_name(bot, id, person) do
    bot
    |> Page.bot_memories(person)
    |> Enum.find_value(&(&1.id == id && &1.name)) || gettext("you cannot see")
  end

  @doc """
  Takes what `params` name away from the bot, once confirmed: a skill, a memory or a signal, the page's
  `"do_drop_skill"`, `"do_drop_memory"` and `"do_drop_signal"`.
  """
  @spec drop(Socket.t(), map(), (Socket.t() -> Socket.t())) :: Socket.t()
  def drop(%{assigns: %{may_write?: true, bot: bot, reader: person}} = socket, params, reload) do
    {change, said} = without(bot, params)

    case Scope.update(bot, :edit, change, person) do
      {:ok, _bot} ->
        socket |> reload.() |> Toast.push(:ok, said)

      {:error, error} ->
        socket |> reload.() |> Toast.push(:error, Raised.refusal(error, "a change of a bot"))
    end
  end

  def drop(socket, _params, _reload), do: socket

  defp without(bot, %{"skill" => name}),
    do:
      {%{skills: List.delete(bot.skills, name)},
       gettext("{$bot} no longer loads {$skill}.", bot: bot.name, skill: name)}

  defp without(bot, %{"memory" => id}) do
    left = List.delete(bot.memories, id)
    {%{memories: left}, kept_to(bot, length(left))}
  end

  defp without(bot, %{"signal" => name}),
    do:
      {%{signals: List.delete(bot.signals, name)},
       gettext("{$signal} no longer wakes {$bot}.", bot: bot.name, signal: name)}

  defp kept_to(bot, 0),
    do: gettext("{$bot} searches every memory shared with the site.", bot: bot.name)

  defp kept_to(bot, count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{{$bot} searches 1 memory only.}}\n* {{{$bot} searches {$count} memories only.}}",
        bot: bot.name,
        count: count
      )

  ## What was saved, and Undo

  defp saved({:form_saved, :create, %ToolGiveForm{tools: names}}, socket, reload) do
    text =
      gettext(
        ".input {$count :number}\n.match $count\none {{{$bot} may use {$tool} now.}}\n* {{{$bot} may use {$count} more tools now.}}",
        count: length(names),
        bot: socket.assigns.bot.name,
        tool: hd(names)
      )

    {:halt, socket |> closed() |> reload.() |> Toast.push(:ok, text)}
  end

  defp saved({:form_saved, :create, %SkillGiveForm{}}, socket, reload),
    do:
      {:halt,
       socket |> closed() |> reload.() |> Toast.push(:ok, gettext("It loads this skill now."))}

  defp saved({:form_saved, :create, %MemoryGiveForm{}}, socket, reload) do
    new_socket = socket |> closed() |> reload.()
    bot = new_socket.assigns.bot
    {:halt, Toast.push(new_socket, :ok, kept_to(bot, length(bot.memories)))}
  end

  defp saved({:form_saved, :create, %SignalGiveForm{}}, socket, reload),
    do:
      {:halt,
       socket |> closed() |> reload.() |> Toast.push(:ok, gettext("This signal wakes it now."))}

  defp saved({:form_cancelled, resource}, socket, _reload)
       when resource in [ToolGiveForm, SkillGiveForm, MemoryGiveForm, SignalGiveForm],
       do: {:halt, closed(socket)}

  defp saved(
         {:toast_undo, {:bot_tool, params}},
         %{assigns: %{may_write?: true, bot: bot, reader: person}} = socket,
         reload
       ) do
    case Scope.create(BotTool, :give, params, person, bot.site_id) do
      {:ok, tool} ->
        text = gettext("{$bot} may use {$tool} again.", bot: bot.name, tool: tool.name)
        {:halt, socket |> reload.() |> Toast.push(:ok, text)}

      {:error, error} ->
        {:halt, Toast.push(socket, :error, Raised.refusal(error, "a tool of a bot"))}
    end
  end

  defp saved(_message, socket, _reload), do: {:cont, socket}

  defp closed(socket), do: socket |> Windows.close(@window) |> assign(:gives, nil)

  ## Drawing

  attr(:id, :string, required: true)
  attr(:record, :map, required: true)
  attr(:context, :map, required: true)

  @doc "The tab."
  def tab(assigns) do
    %{record: bot, context: %{actor: user}} = assigns

    assigns =
      assign(assigns,
        may_write?: Page.may_write?(user) and is_nil(bot.archived_at),
        skills: Page.bot_skills(bot),
        memories: Page.bot_memories(bot, user),
        resource: BotTool,
        label: @label
      )

    ~H"""
    <div
      class="grid grid-cols-[minmax(0,1.5fr)_minmax(0,1fr)] items-start gap-4 max-[1180px]:grid-cols-1"
      data-testid="bot-uses"
    >
      <Components.card class="overflow-hidden" body_class="p-0">
        <div class="flex flex-wrap items-center justify-between gap-2.5 px-5 pt-4 pb-3">
          <div>
            <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
              {gettext("Tools it may call")}
            </h2>
            <p class="mt-[3px] mb-0 text-xs font-medium text-[#6f6d68]">
              {gettext("Each tool has a policy for this bot. A change is saved at once.")}
            </p>
          </div>
          <Components.action_button
            :if={@may_write?}
            icon="plus"
            phx-click="give_tool"
            data-testid="bot-give-tool"
          >
            {gettext("Give it a tool")}
          </Components.action_button>
        </div>
        <.live_component
          module={Table}
          id="bot-tools-table"
          resource={@resource}
          current_user={@context.actor}
          url_state={%{filters: %{bot: @record.id}}}
        />
        <p class="m-0 border-t border-[#f0efea] px-5 py-[11px] text-[11.5px] font-medium text-[#6f6d68]">
          {gettext(
            "The strictest answer wins: the policy of the tool in the library, the level of the team, then this."
          )}
        </p>
      </Components.card>
      <div class="flex min-w-0 flex-col gap-4">
        <Components.card>
          <div class="flex items-center justify-between gap-2">
            <h2 class={["m-0", @label]}>{gettext("Skills")}</h2>
            <Components.action_button
              :if={@may_write? and length(@record.skills) < 10}
              phx-click="give_skill"
              data-testid="bot-give-skill"
            >
              {gettext("Add a skill")}
            </Components.action_button>
          </div>
          <div class="mt-2 flex flex-wrap gap-1.5">
            <span
              :for={skill <- @skills}
              class="inline-flex items-center gap-1 rounded-[8px] bg-[#f2f1ec] px-2 py-1 text-[11.5px] font-semibold text-[#3a382f]"
              data-testid="bot-skill"
              data-skill={skill.name}
            >
              <.link navigate={Routes.skill_path(skill.name)} class="text-inherit no-underline">
                {skill.title}
              </.link>
              <span :if={!skill.live?} class="text-[#a23a52]">{gettext("not live")}</span>
              <button
                :if={@may_write?}
                type="button"
                phx-click="ask_drop_skill"
                phx-value-skill={skill.name}
                aria-label={gettext("Take the skill {$skill} away", skill: skill.title)}
                class="inline-flex h-5 w-5 cursor-pointer items-center justify-center rounded border-0 bg-transparent p-0 text-[#6f6d68]"
                data-testid="bot-skill-drop"
              >
                <Components.glyph name="x" size={11} />
              </button>
            </span>
            <span :if={@skills == []} class="text-xs font-medium text-[#6f6d68]">
              {gettext("No skill yet.")}
            </span>
          </div>
          <div class="mt-4 flex items-center justify-between gap-2">
            <h2 class={["m-0", @label]}>{gettext("Memories it may read")}</h2>
            <Components.action_button
              :if={@may_write? and length(@record.memories) < 10}
              phx-click="give_memory"
              data-testid="bot-give-memory"
            >
              {gettext("Add a memory")}
            </Components.action_button>
          </div>
          <div class="mt-2 flex flex-wrap gap-1.5">
            <span
              :for={memory <- @memories}
              class="inline-flex items-center gap-1 rounded-[8px] bg-[#f2f1ec] px-2 py-1 text-[11.5px] font-semibold text-[#3a382f]"
              data-testid="bot-memory"
              data-memory={memory.id}
            >
              <.link
                :if={memory.name}
                navigate={Routes.knowledge_path(mem: memory.id)}
                class="text-inherit no-underline"
              >
                {memory.name}
              </.link>
              <span :if={!memory.name} class="text-[#a23a52]">
                {gettext("A memory that is gone or not yours to see")}
              </span>
              <button
                :if={@may_write?}
                type="button"
                phx-click="ask_drop_memory"
                phx-value-memory={memory.id}
                aria-label={gettext("Take the memory {$memory} away", memory: memory.name || "")}
                class="inline-flex h-5 w-5 cursor-pointer items-center justify-center rounded border-0 bg-transparent p-0 text-[#6f6d68]"
                data-testid="bot-memory-drop"
              >
                <Components.glyph name="x" size={11} />
              </button>
            </span>
            <Components.chip :if={@memories == []} testid="bot-memories-all">
              {gettext("Every memory shared with the site")}
            </Components.chip>
          </div>
          <p class="mt-1.5 mb-0 text-xs font-medium text-[#6f6d68]">
            {(@memories == [] &&
                gettext(
                  "This is what knowledge.search finds for it. Add a memory to keep it to that one. For a guest of a chat it reads only what a visitor of the site may read."
                )) ||
              gettext(
                "Its searches look in these alone. For a guest of a chat it reads only what a visitor of the site may read."
              )}
            <.link navigate={Routes.knowledge_path()} class="font-bold text-[#4f4bcc] no-underline">
              {gettext("Knowledge")}
            </.link>
          </p>
          <h2 class={["mt-4 mb-0", @label]}>{gettext("Where it may talk")}</h2>
          <Parts.reached rooms={@context.rooms} />
          <p class="mt-1.5 mb-0 text-xs font-medium text-[#6f6d68]" data-testid="bot-talks">
            {talks(@record, @context.rooms)}
          </p>
        </Components.card>
        <Rules.card record={@record} user={@context.actor} />
      </div>
    </div>
    """
  end

  defp talks(_bot, []),
    do: gettext("In no chat. It gets work from the admin, a schedule or a signal.")

  defp talks(%{team_id: nil}, _rooms),
    do:
      gettext(
        "It speaks only in its rooms. What people there may ask is set on the page of the channel."
      )

  defp talks(_member, _rooms),
    do:
      gettext(
        "Only in the rooms of its team, where the lead answers. What people there may ask is set on the page of the team."
      )

  attr(:gives, :any, required: true)
  attr(:bot, :map, required: true)
  attr(:user, :map, required: true)

  @doc "The window of the form that is open, if one is."
  def window(%{gives: nil} = assigns), do: ~H""

  def window(%{gives: %{what: "tool"}} = assigns) do
    assigns =
      assign(assigns,
        resource: ToolGiveForm,
        defaults: %{
          bot_id: assigns.bot.id,
          site_id: assigns.bot.site_id,
          offer: {Tools, :pickable, [Page.tool_names(assigns.bot)]}
        }
      )

    ~H"""
    <Parts.form_window
      id="bot-uses-window"
      icon="plug"
      title={gettext("Give {$name} a tool", name: @bot.name)}
      sub={gettext("Only tools you may use yourself. A tool it never needs should stay away.")}
      resource={@resource}
      round={@gives.round}
      user={@user}
      defaults={@defaults}
      save={gettext("Give the tool")}
      testid="bot-uses-window-save"
    />
    """
  end

  def window(%{gives: %{what: "memory"}} = assigns) do
    assigns =
      assign(assigns,
        resource: MemoryGiveForm,
        defaults: %{
          record_id: assigns.bot.id,
          site_id: assigns.bot.site_id,
          has: assigns.bot.memories
        }
      )

    ~H"""
    <Parts.form_window
      id="bot-uses-window"
      icon="book"
      title={gettext("Keep {$name} to a memory", name: @bot.name)}
      sub={gettext("It then searches the memories you pick here and no other.")}
      resource={@resource}
      round={@gives.round}
      user={@user}
      defaults={@defaults}
      save={gettext("Add the memory")}
      testid="bot-uses-window-save"
    />
    """
  end

  def window(%{gives: %{what: "signal"}} = assigns) do
    assigns =
      assign(assigns,
        resource: SignalGiveForm,
        defaults: %{
          record_id: assigns.bot.id,
          known: assigns.gives.known -- assigns.bot.signals
        }
      )

    ~H"""
    <Parts.form_window
      id="bot-uses-window"
      icon="pulse"
      title={gettext("Wake {$name} on a signal", name: @bot.name)}
      sub={
        gettext(
          "A workflow sends a signal with the step \"Send a signal\", and so can a connected service. Its wakes a day and its budget hold."
        )
      }
      resource={@resource}
      round={@gives.round}
      user={@user}
      defaults={@defaults}
      save={gettext("Wake it on this")}
      testid="bot-uses-window-save"
    />
    """
  end

  def window(assigns) do
    assigns =
      assign(assigns,
        resource: SkillGiveForm,
        defaults: %{
          record_id: assigns.bot.id,
          site_id: assigns.bot.site_id,
          has: assigns.bot.skills
        }
      )

    ~H"""
    <Parts.form_window
      id="bot-uses-window"
      icon="wand"
      title={gettext("Give {$name} a skill", name: @bot.name)}
      sub={gettext("A skill is a set of written instructions it loads when the work calls for it.")}
      resource={@resource}
      round={@gives.round}
      user={@user}
      defaults={@defaults}
      save={gettext("Add the skill")}
      testid="bot-uses-window-save"
    />
    """
  end
end
