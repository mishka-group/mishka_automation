# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AI.Inspector.WorkField do
  @moduledoc """
  "Who does the work" of an AI step (`MishkaAutomation.AI.Builder.PromptSetup`), a mishka_gervaz
  field type: the board Editor's three choices. "My own agent" is for the steps whose settings hold
  `work` (`MishkaAutomation.AI.StepType.OwnAgentFields`); "Server agent" is drawn and cannot be
  picked, with why.
  """
  # TODO: let a person pick Server agent once a runner starts agents by itself (#24)
  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  @behaviour MishkaGervaz.Form.Behaviours.FieldType

  alias MishkaAutomation.AI.Builder.PromptSetup

  @impl true
  def render(assigns, _config) do
    own? = PromptSetup.holds?(assigns.state, :work)

    assigns =
      assign(assigns,
        open: if(own?, do: ["api", "mine"], else: ["api"]),
        picked: if(PromptSetup.mine?(assigns.state), do: "mine", else: "api"),
        own?: own?,
        ways: [
          {"api", gettext("An API model")},
          {"mine", gettext("My own agent")},
          {"server", gettext("Server agent")}
        ]
      )

    ~H"""
    <div>
      <div
        role="radiogroup"
        aria-labelledby={assigns[:label_id]}
        class="flex gap-[3px] rounded-[10px] border border-(--pb-border) bg-(--pb-subtle) p-[3px]"
        data-testid="ai-work"
      >
        <label
          :for={{key, label} <- @ways}
          class={[
            "relative flex h-7 min-w-0 flex-1 items-center justify-center rounded-[7px] px-1 text-center text-[11px] font-bold",
            key == @picked && "bg-(--pb-float) text-(--pb-ink) shadow-sm",
            (key in @open && "cursor-pointer") || "cursor-not-allowed text-(--pb-text-muted)"
          ]}
          data-testid={"ai-work-" <> key}
        >
          <input
            type="radio"
            name={@name}
            value={key}
            checked={key == @picked}
            disabled={key not in @open or @disabled}
            class="absolute inset-0 m-0 size-full cursor-[inherit] appearance-none rounded-[7px] opacity-0"
          />
          {label}
        </label>
      </div>
      <p
        class="m-0 mt-1.5 text-[11.5px] font-medium text-(--pb-text-hint)"
        data-testid="ai-work-hint"
      >
        {hint(@picked)}
      </p>
      <p
        class="m-0 mt-1 text-[11.5px] font-medium text-(--pb-text-hint)"
        data-testid="ai-work-later"
      >
        {later(@own?)}
      </p>
    </div>
    """
  end

  defp hint("mine"),
    do: gettext("Your own agent on your own machine does this step. The site key is not used.")

  defp hint(_api),
    do:
      gettext(
        "A model called with the key of this site. It runs unattended and its cost counts against the budget."
      )

  defp later(true),
    do: gettext("Server agent cannot be picked yet: a runner starts no agent by itself.")

  defp later(false),
    do:
      gettext(
        "This step asks a model of the site. To give work to your own agent, add the step Coding agent."
      )

  @impl true
  def parse_params("mine", _config), do: "mine"
  def parse_params(_value, _config), do: "api"

  @impl true
  def default_ui, do: %{type: :segmented}
end
