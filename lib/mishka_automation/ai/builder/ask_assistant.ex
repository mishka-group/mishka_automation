# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Builder.AskAssistant do
  @moduledoc """
  The box a person asks the assistant in, on the Assistant tab of the workflow builder (#324,
  `MishkaAutomationWeb.AI.AssistantTab`).

  Saving it sends the message (`MishkaAutomation.AI.Assistant.ask/4`) from the page's own process,
  which is what opens the page's permission for the run. A refusal is said under the box and what was
  typed stays; once the message is kept, `after_save` tells the tab, which opens the box again, empty.

  The form's `defaults`: the `document` (its kind, id, site and the session's token), `about`, the step
  the message is about, `answers?`, whether it answers a question of the assistant, `tab`, the id of the
  tab's component, and `notify`.
  """
  use Ash.Resource, domain: MishkaAutomation.AI.Builder, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Edits
  alias MishkaAutomationWeb.AI.Assistant.AskField

  mishka_gervaz do
    form do
      identity do
        name :ask_assistant
      end

      source do
        actions do
          create :ask
          read :read
        end

        access :update, false
      end

      fields do
        field :text, AskField do
          ui do
            label fn -> dgettext("mishka_gervaz", "Ask for a change") end
          end
        end
      end

      hooks do
        on_validate &AskField.started_with/2
        after_save &Edits.saved/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :ask do
      accept [:text]
      argument :document, :map, allow_nil?: false
      argument :about, :map
      manual MishkaAutomation.AI.Builder.AskAssistant.Send
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :text, :string, public?: true
  end
end

defmodule MishkaAutomation.AI.Builder.AskAssistant.Send do
  @moduledoc "The manual create of `MishkaAutomation.AI.Builder.AskAssistant`: the message sent, or why not under the box."
  use Ash.Resource.ManualCreate
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.AI.Assistant

  @impl true
  def create(changeset, _opts, %{actor: person}) do
    document = Changeset.get_argument(changeset, :document)
    text = Changeset.get_attribute(changeset, :text)

    case Assistant.ask(document, text, person, about: Changeset.get_argument(changeset, :about)) do
      {:ok, answer} -> {:ok, struct(changeset.resource, id: answer.id, text: text)}
      {:error, :not_available} -> refused(Assistant.missing(document.site_id) || again())
      {:error, sentence} -> refused(sentence)
    end
  end

  # It can answer again since it refused.
  defp again, do: gettext("The assistant was not ready. Send it again.")

  defp refused(sentence),
    do: {:error, InvalidAttribute.exception(field: :text, message: sentence)}
end
