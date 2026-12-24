# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AI.Inspector.ReachField do
  @moduledoc """
  "How the step reaches your agent" of an AI step a person's own agent does
  (`MishkaAutomation.AI.Builder.PromptSetup`), a mishka_gervaz field type that shows and holds
  nothing: the board Editor's two ways. The agent pulls the step; "Send it to my machine" is drawn
  and cannot be picked, with why.
  """
  # TODO: let a person pick Send it to my machine once a runner starts agents by itself (#24)
  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  @behaviour MishkaGervaz.Form.Behaviours.FieldType

  alias MishkaAutomationWeb.Routes

  @impl true
  def render(assigns, _config) do
    ~H"""
    <div class="flex flex-col gap-2" data-testid="ai-reach">
      <div>
        <div class="flex gap-[3px] rounded-[10px] border border-(--pb-border) bg-(--pb-subtle) p-[3px]">
          <span
            class="flex h-7 min-w-0 flex-1 items-center justify-center rounded-[7px] bg-(--pb-float) px-1 text-center text-[11px] font-bold text-(--pb-ink) shadow-sm"
            data-testid="ai-reach-pull"
          >
            {gettext("My agent pulls it")}
          </span>
          <span
            class="flex h-7 min-w-0 flex-1 cursor-not-allowed items-center justify-center rounded-[7px] px-1 text-center text-[11px] font-bold text-(--pb-text-muted)"
            aria-disabled="true"
            title={gettext("Not built yet: a runner starts no agent by itself.")}
            data-testid="ai-reach-push"
          >
            {gettext("Send it to my machine")}
          </span>
        </div>
        <p class="m-0 mt-1.5 text-[11.5px] font-medium text-(--pb-text-hint)">
          {gettext(
            "The run parks here and the step shows up in your agent as a task. You start the agent; it claims the task, works and submits. It runs under your own login, because you are the one running it."
          )}
        </p>
      </div>
      <p class="m-0 text-[11.5px] font-medium text-(--pb-text-hint)">
        {gettext(
          "The site pays nothing for this step. Its tool calls still go through the hub, so the tool policy, the log and the checks stay the same as with an API model."
        )}
      </p>
      <.link
        navigate={Routes.agents_path()}
        class="text-[11.5px] font-bold text-(--pb-accent)"
        data-testid="ai-reach-machines"
      >
        {gettext("Machines and agents")}
      </.link>
    </div>
    """
  end

  @impl true
  def parse_params(_value, _config), do: nil

  @impl true
  def default_ui, do: %{type: :text}
end
