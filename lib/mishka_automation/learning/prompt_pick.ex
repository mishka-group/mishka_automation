# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Learning.PromptPick do
  @moduledoc """
  The select of Prompt versions on Checks and learning (#41, #339), as mishka_gervaz declares it: the
  prompts of the site the person may read (`MishkaAutomation.Learning.Prompts.prompts/1`), searchable and a
  page at a time. The section hands its choices in `defaults` (`prompts`, `{words, id}` pairs).

  It is never saved. The prompt picked goes into the page's address (`picked/2`, the form's
  `on_validate` hook, `{:checks_go, changes}` of `MishkaAutomationWeb.Checks.Section`).
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :checks_prompt_pick
      end

      source do
        actions do
          create :pick
          read :read
        end

        access :update, false
      end

      fields do
        field :prompt, :select do
          required true
          mode :search
          page_size 15
          options &MishkaAutomation.Learning.PromptPick.options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Prompt") end
            placeholder fn -> dgettext("mishka_gervaz", "Which prompt") end
            empty_text fn -> dgettext("mishka_gervaz", "No prompt matches") end
          end
        end
      end

      hooks do
        on_validate &MishkaAutomation.Learning.PromptPick.picked/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :pick do
      description "The prompt picked; nothing is saved."
      accept [:prompt]
      manual MishkaAutomation.Resources.Actions.Answer
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :prompt, :string, public?: true, constraints: [max_length: 200]
  end

  @doc "The choices the page handed in `defaults` (`prompts`)."
  @spec options(map()) :: [{String.t(), String.t()}]
  def options(state), do: (Map.get(state, :defaults) || %{}) |> Map.get(:prompts, [])

  @doc "The form's `on_validate` hook: the page goes to the prompt picked, its newest versions."
  @spec picked(map(), map()) :: map()
  def picked(%{"form" => %{"prompt" => prompt}} = params, _state) when is_binary(prompt) do
    send(self(), {:checks_go, %{"prompt" => prompt, "versions" => nil, "version" => nil}})
    params
  end

  def picked(params, _state), do: params
end
