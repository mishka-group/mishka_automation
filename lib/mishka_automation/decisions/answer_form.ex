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
  again when the run wakes, as it does for an answer sent by the API. A date more than a year past
  (`long_past/2`) is asked about first, as the year may be a slip.

  A field's type picks its control: `string` a text box, `text` a text area, `select` a select,
  `integer` and `float` a number, `boolean` a switch, `date` and `datetime` a text box that takes
  ISO text, and `multi_select`, `list` and `group` a JSON box.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Helpers.AsIs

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
        label: AsIs.message(field["label"] || name),
        placeholder: AsIs.message(field["help"]),
        required: field["required"] == true
      ] ++ choices(field)
    end
  end

  @doc """
  The dates of `answer` (the checked answer to the question `card`) that are more than a year past, each
  with its field's label: the page asks whether they are meant before it sends them.
  """
  @spec long_past(map(), map()) :: [{String.t(), String.t()}]
  def long_past(%{decision: decision}, answer) do
    a_year_ago = Date.add(Date.utc_today(), -365)

    for %{"name" => name, "type" => type} = field <- get_in(decision, ["form", "fields"]) || [],
        type in ["date", "datetime"],
        <<day::binary-size(10), _time::binary>> <- [answer[name]],
        {:ok, date} <- [Date.from_iso8601(day)],
        Date.before?(date, a_year_ago),
        do: {field["label"] || name, day}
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

  alias MishkaAutomation.Decisions.CardForm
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
    case CardForm.card(card_id, actor) do
      {:ok, %{decision: %{"form" => %{} = form}}} -> Schema.builder(form)
      {:ok, _no_form} -> {:error, CardForm.gone()}
      {:error, error} -> {:error, error}
    end
  end

  defp refused(errors) do
    message = errors |> Enum.map_join(" ", & &1.message) |> String.trim()
    Ash.Error.Changes.InvalidAttribute.exception(field: :answer, message: message)
  end
end
