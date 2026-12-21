# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AI.Inspector.WorkField do
  @moduledoc """
  "Who does the work" of an AI step (`MishkaAutomation.AI.Builder.PromptSetup`), a mishka_gervaz
  field type: the board Editor's three choices. "An API model" is the one that runs; "My own agent"
  and "Server agent" are drawn and cannot be picked, with why.
  """
  # TODO: let a person pick My own agent and Server agent once coding agents exist
  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  @behaviour MishkaGervaz.Form.Behaviours.FieldType

  @impl true
  def render(assigns, _config) do
    assigns =
      assign(assigns,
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
            (key == "api" && "cursor-pointer bg-(--pb-float) text-(--pb-ink) shadow-sm") ||
              "cursor-not-allowed text-(--pb-text-muted)"
          ]}
          data-testid={"ai-work-" <> key}
        >
          <input
            type="radio"
            name={@name}
            value={key}
            checked={key == "api"}
            disabled={key != "api" or @disabled}
            class="absolute inset-0 m-0 size-full cursor-[inherit] appearance-none rounded-[7px] opacity-0"
          />
          {label}
        </label>
      </div>
      <p class="m-0 mt-1.5 text-[11.5px] font-medium text-(--pb-text-hint)">
        {gettext(
          "A model called with the key of this site. It runs unattended and its cost counts against the budget."
        )}
      </p>
      <p
        class="m-0 mt-1 text-[11.5px] font-medium text-(--pb-text-hint)"
        data-testid="ai-work-later"
      >
        {gettext("My own agent and Server agent cannot be picked yet: they come with coding agents.")}
      </p>
    </div>
    """
  end

  @impl true
  def parse_params(_value, _config), do: "api"

  @impl true
  def default_ui, do: %{type: :segmented}
end
