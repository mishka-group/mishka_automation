# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AI.Inspector.ReachField do
  @moduledoc """
  "How the step reaches your agent" of an AI step a person's own agent does
  (`MishkaAutomation.AI.Builder.PromptSetup`), a mishka_gervaz field type: the board Editor's two ways.
  "Send it to my machine" is for a site with a machine whose runner starts agents; what it lacks is said in one
  sentence (`MishkaAutomation.Coding.Dispatch.Ready.kinds/1`).
  """
  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaAutomationWeb.AI.Inspector.WaysField, only: [lacks: 2, ways: 1]

  @behaviour MishkaGervaz.Form.Behaviours.FieldType

  alias MishkaAutomationWeb.{FormState, Routes}

  @impl true
  def render(%{state: state} = assigns, _config) do
    picked = FormState.value(state, :reach, "pull")
    lacks = lacks(state, :runner)

    assigns =
      assign(assigns,
        picked: picked,
        lacks: lacks,
        open: if(lacks, do: Enum.uniq(["pull", picked]), else: ["pull", "push"]),
        ways: [
          {"pull", gettext("My agent pulls it")},
          {"push", gettext("Send it to my machine")}
        ]
      )

    ~H"""
    <div class="flex flex-col gap-2">
      <div>
        <.ways
          name={@name}
          label_id={assigns[:label_id]}
          ways={@ways}
          open={@open}
          picked={@picked}
          disabled={@disabled}
          testid="ai-reach"
        />
        <p
          class="m-0 mt-1.5 text-[11.5px] font-medium text-(--pb-text-hint)"
          data-testid="ai-reach-hint"
        >
          {hint(@picked)}
        </p>
        <p
          :if={@lacks}
          class="m-0 mt-1 text-[11.5px] font-medium text-(--pb-text-hint)"
          data-testid="ai-reach-later"
        >
          {gettext("Send it to my machine: {$why}", why: @lacks)}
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

  defp hint("push"),
    do:
      gettext(
        "A small runner on your machine receives the step and starts the agent, with nobody there. It signs in with a key kept on that machine, and that key pays. Your subscription login stays off here until the vendor allows it."
      )

  defp hint(_pull),
    do:
      gettext(
        "The run parks here and the step shows up in your agent as a task. You start the agent; it claims the task, works and submits. It runs under your own login, because you are the one running it."
      )

  @impl true
  def parse_params("push", _config), do: "push"
  def parse_params(_value, _config), do: "pull"

  @impl true
  def default_ui, do: %{type: :segmented}
end
