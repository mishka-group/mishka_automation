# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.Parts do
  @moduledoc """
  What the three pages of the coding agents share (#40, #70, #71): `off/1`, all a site sees while
  the plugin is off, and `agents/1`, the coding agents this installation has.

  ## Test ids

  `agents-off`, `agents-off-open`, `coding-unconnected`, `coding-unconnected-open`, `coding-agents`,
  `coding-agent` (with `data-agent`), `coding-agent-push` on the line that says a runner cannot start one.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Coding, Plugins}
  alias MishkaAutomationWeb.Coding.TaskChoices
  alias MishkaAutomationWeb.{Components, Routes}

  @look_again to_timeout(minute: 1)

  @doc """
  Sends the page `:coding_look_again` a minute from now, and only once however often it is called: a
  machine that stops calling is idle five minutes later, which nothing announces.
  """
  @spec look_again(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def look_again(socket) do
    if timer = socket.assigns[:look_again], do: Process.cancel_timer(timer)
    assign(socket, :look_again, Process.send_after(self(), :coding_look_again, @look_again))
  end

  @doc "The notice of a form that asks for a repository no connection can read, with the way to Settings, Connections."
  @spec unconnected(map(), map()) :: Phoenix.LiveView.Rendered.t()
  def unconnected(assigns, state) do
    assigns = assign(assigns, :text, TaskChoices.unconnected_text(state))

    ~H"""
    <Components.banner tone={:warn} icon="git" testid="coding-unconnected">
      {@text}
      <:actions>
        <Components.action_button
          navigate={Routes.settings_path("connections")}
          data-testid="coding-unconnected-open"
        >
          {gettext("Open Connections")}
        </Components.action_button>
      </:actions>
    </Components.banner>
    """
  end

  @doc "The plugin Coding agents is off for this site, with the way to its page."
  def off(assigns) do
    ~H"""
    <Components.banner tone={:mute} icon="pause" testid="agents-off">
      {gettext("Coding agents are off for this site. No machine is paired and no agent takes a task.")}
      <:actions>
        <Components.action_button
          variant={:secondary}
          navigate={Routes.plugin_path(Coding.plugin())}
          data-testid="agents-off-open"
        >
          {gettext("Open the plugin")}
        </Components.action_button>
      </:actions>
    </Components.banner>
    """
  end

  attr(:testid, :string, required: true)

  @doc "The way back to the page Coding agents on a phone, where the trail above the title is easy to miss."
  def back(assigns) do
    ~H"""
    <Components.action_button
      icon="back"
      class="min-[641px]:hidden!"
      navigate={Routes.agents_path()}
      data-testid={@testid}
    >
      {gettext("Back to Coding agents")}
    </Components.action_button>
    """
  end

  @doc "Every coding agent of this installation, with what it is good at and whether a runner starts it."
  def agents(assigns) do
    assigns = assign(assigns, :agents, Enum.map(Plugins.all(:coding_agents), & &1.info()))

    ~H"""
    <Components.card
      icon="spark"
      title={gettext("The agents")}
      sub={gettext("What can take a task.")}
      testid="coding-agents"
    >
      <div class="grid grid-cols-3 gap-3 max-[980px]:grid-cols-1">
        <div
          :for={agent <- @agents}
          class="rounded-[14px] border border-[#ecebe6] bg-[#faf9f6] p-3.5"
          data-testid="coding-agent"
          data-agent={agent.key}
        >
          <div class="flex items-center gap-2.5">
            <Components.glyph name={agent.icon} size={16} class="text-[#4f4bcc]" />
            <h3 class="m-0 text-[13px] font-bold text-[#17161a]">{agent.label}</h3>
          </div>
          <p class="mt-1.5 mb-0 text-[12px] font-medium leading-[1.5] text-[#6f6d68]">
            {agent.summary}
          </p>
          <p
            :if={:push not in agent.ways}
            class="mt-1.5 mb-0 text-[11.5px] font-bold text-[#6f6d68]"
            data-testid="coding-agent-push"
          >
            {gettext("You start it yourself: a runner cannot.")}
          </p>
        </div>
      </div>
    </Components.card>
    """
  end

  attr(:task, :map, required: true)
  attr(:id, :string, required: true, doc: "of its values")

  @doc "What is asked of a task, in its own words, and the values it works with."
  def written(assigns) do
    ~H"""
    <p
      class="m-0 max-h-[420px] overflow-y-auto whitespace-pre-wrap text-[13px] font-medium leading-[1.6] text-[#3a382f] [overflow-wrap:anywhere]"
      phx-no-format
    >{@task.body || gettext("Its agent reads the work where it is written.")}</p>
    <div :if={@task.input != %{}} class="mt-3" data-testid="job-input">
      <Components.drawer_code
        id={@id}
        title={gettext("Values it works with")}
        code={json(@task.input)}
      />
    </div>
    """
  end

  @doc "The values of a task as they are handed over, in JSON, an empty one as `null`."
  @spec json(map()) :: String.t()
  def json(values), do: Jason.encode!(values, pretty: true)

  @doc "What a tab of a task says when the task has no repository, so nothing of it is there."
  def no_repository(assigns) do
    ~H"""
    <Components.block title={gettext("This task has no repository.")} testid="job-no-repository">
      <p class="m-0 px-5 pb-5 text-xs font-medium leading-[1.5] text-[#6f6d68]">
        {gettext("It ends with the answer of its agent and its files. There is no code to check.")}
      </p>
    </Components.block>
    """
  end
end
