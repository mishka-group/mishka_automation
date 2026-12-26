# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AI.Inspector.WorkField do
  @moduledoc """
  "Who does the work" of an AI step (`MishkaAutomation.AI.Builder.PromptSetup`), a mishka_gervaz
  field type: the board Editor's three choices. An agent is for the steps whose settings hold `work`
  (`MishkaAutomation.AI.StepType.OwnAgentFields`), and "Server agent" for a site whose server runner starts
  agents; what it lacks is said in one sentence (`MishkaAutomation.Coding.Dispatch.Ready.kinds/1`).
  """
  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaAutomationWeb.AI.Inspector.WaysField, only: [lacks: 2, ways: 1]

  @behaviour MishkaGervaz.Form.Behaviours.FieldType

  alias MishkaAutomation.AI.Builder.PromptSetup

  @impl true
  def render(%{state: state} = assigns, _config) do
    group = if PromptSetup.holds?(state, :work), do: PromptSetup.of_group(state)
    picked = if PromptSetup.holds?(state, :work), do: PromptSetup.said(state), else: "api"

    lacks = lacks(state, :server)

    open =
      cond do
        not PromptSetup.holds?(state, :work) -> ["api"]
        lacks -> Enum.uniq(["group", "api", "mine", picked])
        true -> ["group", "api", "mine", "server"]
      end

    assigns =
      assign(assigns,
        open: open,
        picked: picked,
        later: later(open, lacks),
        hint: hint(picked, group),
        ways:
          if(group, do: [{"group", gettext("As its group")}], else: []) ++
            [
              {"api", gettext("An API model")},
              {"mine", gettext("My own agent")},
              {"server", gettext("Server agent")}
            ]
      )

    ~H"""
    <div>
      <.ways
        name={@name}
        label_id={assigns[:label_id]}
        ways={@ways}
        open={@open}
        picked={@picked}
        disabled={@disabled}
        testid="ai-work"
      />
      <p
        class="m-0 mt-1.5 text-[11.5px] font-medium text-(--pb-text-hint)"
        data-testid="ai-work-hint"
      >
        {@hint}
      </p>
      <p
        :if={@later}
        class="m-0 mt-1 text-[11.5px] font-medium text-(--pb-text-hint)"
        data-testid="ai-work-later"
      >
        {@later}
      </p>
    </div>
    """
  end

  defp hint("group", {"server", group}),
    do:
      gettext(
        "The server agent does this step, as its group \"{$group}\" says under Runs on. Another choice here is this step's own.",
        group: group
      )

  defp hint("group", {"api", group}),
    do:
      gettext(
        "A model of the site does this step, as its group \"{$group}\" says under Runs on. Another choice here is this step's own.",
        group: group
      )

  defp hint("group", {_machine, group}),
    do:
      gettext(
        "One machine does this step, as its group \"{$group}\" says under Runs on. Another choice here is this step's own.",
        group: group
      )

  defp hint(picked, _group), do: hint(picked)

  defp hint("mine"),
    do: gettext("Your own agent on your own machine does this step. The site key is not used.")

  defp hint("server"),
    do:
      gettext(
        "A coding agent started by the runner on the server, in a sandbox, with an API key. The key on that machine pays, up to the limit of the task and at most one question more."
      )

  defp hint(_api),
    do:
      gettext(
        "A model called with the key of this site. It runs unattended and its cost counts against the budget."
      )

  defp later(["api"], _lacks),
    do:
      gettext(
        "This step asks a model of the site. To give work to your own agent, add the step Coding agent."
      )

  defp later(_open, nil), do: nil
  defp later(_open, lacks), do: gettext("Server agent: {$why}", why: lacks)

  @impl true
  def parse_params(work, _config) when work in ["group", "mine", "server"], do: work
  def parse_params(_value, _config), do: "api"

  @impl true
  def default_ui, do: %{type: :segmented}
end
