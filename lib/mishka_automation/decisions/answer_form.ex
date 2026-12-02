# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.AnswerForm do
  @moduledoc """
  The form a person fills in to answer a question card (#30) whose form is not one choice field:
  one gervaz form over a resource with no table, its one `:key_map` field drawing a control per
  field of the card's form (`MishkaAutomation.Schema`), as `MishkaAutomation.Settings.LimitsForm`
  draws a site's limits.

  The page opens it with `card_id` and `fields` (the card's form fields) in its `defaults`.
  Saving reads the card again as the person (only a card they may answer is found) and checks
  what was typed with the card's own form (`MishkaAutomation.Schema.cast/2`): a refused field is
  one sentence under the field and nothing is answered; else the saved record carries the card's
  id and the checked answer, and the page answers the card with it. The step checks the answer
  again when the run wakes, as it does for an answer sent by the API.

  A field's type picks its control: `string` a text box, `text` a text area, `select` a select,
  `integer` and `float` a number, `boolean` a switch, `date` and `datetime` a text box that takes
  ISO text, and `multi_select`, `list` and `group` a JSON box.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :question_answer
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      fields do
        field :answer, :key_map do
          live_errors true

          options fn state ->
            MishkaAutomation.Decisions.AnswerForm.keys(state.defaults[:fields])
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Your answer") end
          end
        end
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :save do
      accept [:answer]
      argument :card_id, :string, allow_nil?: false
      manual MishkaAutomation.Decisions.AnswerForm.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :card_id, :string, public?: true
    attribute :answer, :map, public?: true
  end

  @doc "The `:key_map` keys of a question card's form fields: one control per field."
  @spec keys([map()] | nil) :: [keyword()]
  def keys(fields) do
    for %{"name" => name} = field <- fields || [] do
      [
        name: name,
        type: control(field["type"]),
        label: field["label"] || name,
        placeholder: field["help"],
        required: field["required"] == true
      ] ++ choices(field)
    end
  end

  defp control("text"), do: :textarea
  defp control("select"), do: :select
  defp control(type) when type in ["integer", "float"], do: :number
  defp control("boolean"), do: :toggle
  defp control(type) when type in ["multi_select", "list", "group"], do: :json
  defp control(_string_or_date), do: :text

  defp choices(%{"type" => "select", "options" => options}) when is_list(options),
    do: [options: Enum.map(options, &choice/1)]

  defp choices(_field), do: []

  defp choice(%{"value" => value} = option),
    do: {to_string(option["label"] || value), to_string(value)}

  defp choice(value), do: {to_string(value), to_string(value)}
end

defmodule MishkaAutomation.Decisions.AnswerForm.Save do
  @moduledoc """
  Checks a question card's answer (`MishkaAutomation.Decisions.AnswerForm`) with the card's own
  form, read again as the person, and hands it back checked; it answers nothing itself.
  """
  use Ash.Resource.ManualCreate
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Schema

  @impl true
  def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
    card_id = Ash.Changeset.get_argument(changeset, :card_id)
    typed = Ash.Changeset.get_attribute(changeset, :answer) || %{}

    with {:ok, form} <- form(card_id, actor),
         {:ok, answer} <- Schema.cast(form, typed) do
      {:ok,
       struct(changeset.resource, %{id: Ash.UUID.generate(), card_id: card_id, answer: answer})}
    else
      {:error, [%{} | _] = errors} -> {:error, refused(errors)}
      {:error, error} -> {:error, error}
    end
  end

  def create(_changeset, _opts, _context),
    do: {:error, Ash.Error.Forbidden.exception([])}

  defp form(card_id, actor) do
    opts = [actor: actor, tenant: actor.site_id]

    MishkaAutomation.Wait
    |> Ash.Query.for_read(:deck_waiting, %{}, opts)
    |> Ash.Query.filter(id == ^card_id)
    |> Ash.read(opts ++ [page: false])
    |> case do
      {:ok, [%{decision: %{"form" => %{} = form}} | _]} ->
        Schema.builder(form)

      _none ->
        {:error,
         Ash.Error.Changes.InvalidArgument.exception(
           field: :card_id,
           message: gettext("This card is not here any more.")
         )}
    end
  end

  defp refused(errors) do
    message = errors |> Enum.map_join(" ", & &1.message) |> String.trim()
    Ash.Error.Changes.InvalidAttribute.exception(field: :answer, message: message)
  end
end
