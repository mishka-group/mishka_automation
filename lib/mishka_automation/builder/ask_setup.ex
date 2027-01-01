# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.AskSetup do
  @moduledoc """
  The Setup of a step that asks a person (`MishkaAutomation.StepType.Approval`,
  `MishkaAutomation.StepType.Question`): "Who answers its cards", a gervaz search combobox of
  people, then the rest of its settings as `MishkaAutomation.Builder.StepSetup` draws them, the
  evidence its card shows (a name and a value each, row by row), and for a question the form a person
  fills in, built field by field (a name, a label, a type and whether it is required, and for a list or
  a group what one item holds; added and removed row by row, as a Choose a path step's rules are),
  saved as you type (`MishkaAutomation.Builder.Typed`).

  The picker searches a page of people at a time by email: the people of the workflow's site
  (`defaults`, `site_id`) who can open Decisions, and, for a master, such masters
  (`MishkaAutomationWeb.Pickers.card_people/2`).
  Each one picked is written as `user:<id>` in the step's `answered_by`; a `role:` or
  `permission:` the draft names (a template's or one written in code) is kept beside them. While
  the builder looks at a snapshot (`looking?/1`) the form shows its values and offers no change.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Builder.{AskSetup, ItemFields, Typed}
  alias MishkaAutomationWeb.Pickers

  mishka_gervaz do
    form do
      identity do
        name :ask_setup
      end

      source do
        actions do
          create :keep
          read :read
        end

        access :update, false
      end

      fields do
        field :answered_by, :relation do
          resource MishkaCmsCore.Accounts.User
          readonly &AskSetup.looking?/1
          display_field &Pickers.answerer_label/2
          search_field :email
          mode :search_multi
          load_action :picker_read
          load &Pickers.card_people/2

          ui do
            label fn -> dgettext("mishka_gervaz", "Who answers its cards") end
            placeholder fn -> dgettext("mishka_gervaz", "Search people by name or address") end

            empty_text fn ->
              dgettext(
                "mishka_gervaz",
                "Nobody who can open Decisions matches. Give a person access on People first."
              )
            end

            description &AskSetup.answer_words/1
          end
        end

        field :settings, :key_map do
          live_errors true
          readonly &AskSetup.looking?/1
          options fn state -> Typed.ask_keys(state.defaults) end

          ui do
            label fn -> dgettext("mishka_gervaz", "What it does") end
          end
        end

        field :evidence, :nested do
          readonly &AskSetup.looking?/1

          row_label fn _field, index ->
            dgettext("mishka_gervaz", "Evidence {$n}", n: index + 1)
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Evidence on the card") end
            add_label fn -> dgettext("mishka_gervaz", "+ Add evidence") end
            remove_label fn -> dgettext("mishka_gervaz", "Remove") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Facts that back the request, shown beside it. A value may read the run, such as steps.review.output.who in double braces."
              )
            end
          end

          nested_field :label, :text do
            ui do
              label fn -> dgettext("mishka_gervaz", "What it is") end
              placeholder fn -> dgettext("mishka_gervaz", "Checked by") end
            end
          end

          nested_field :value, :text do
            ui do
              label fn -> dgettext("mishka_gervaz", "Value") end
              placeholder fn -> "{{steps.review.output.who}}" end
            end
          end
        end

        field :form_fields, :nested do
          visible &AskSetup.question?/1
          readonly &AskSetup.looking?/1

          row_label fn _field, index ->
            dgettext("mishka_gervaz", "Field {$n}", n: index + 1)
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "The form a person fills in") end
            add_label fn -> dgettext("mishka_gervaz", "+ Add a field") end
            remove_label fn -> dgettext("mishka_gervaz", "Remove") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The answer is the run's output under each field's name: small letters, digits and _. A list or a group opens the fields of its item. A choice is read in small letters, with _ for a space."
              )
            end
          end

          nested_field :name, :text do
            ui do
              label fn -> dgettext("mishka_gervaz", "Name") end
              placeholder "answer"
            end
          end

          nested_field :label, :text do
            ui do
              label fn -> dgettext("mishka_gervaz", "Label") end
            end
          end

          nested_field :type, :select do
            options [
              {dgettext_noop("mishka_gervaz", "Short text"), "string"},
              {dgettext_noop("mishka_gervaz", "Long text"), "text"},
              {dgettext_noop("mishka_gervaz", "Whole number"), "integer"},
              {dgettext_noop("mishka_gervaz", "Number"), "float"},
              {dgettext_noop("mishka_gervaz", "Yes or no"), "boolean"},
              {dgettext_noop("mishka_gervaz", "Date"), "date"},
              {dgettext_noop("mishka_gervaz", "Date and time"), "datetime"},
              {dgettext_noop("mishka_gervaz", "One of some choices"), "select"},
              {dgettext_noop("mishka_gervaz", "Some of some choices"), "multi_select"},
              {dgettext_noop("mishka_gervaz", "A group of fields"), "group"},
              {dgettext_noop("mishka_gervaz", "A list"), "list"}
            ]

            ui do
              label fn -> dgettext("mishka_gervaz", "Type") end
            end
          end

          nested_field :required, :checkbox do
            ui do
              label fn -> dgettext("mishka_gervaz", "Required") end
            end
          end

          nested_field :choices, :textarea do
            visible &ItemFields.chooses?/1

            ui do
              label fn -> dgettext("mishka_gervaz", "Choices, one on each line") end
            end
          end

          nested_field :fields, :key_list do
            visible &ItemFields.holds?/1
            options ItemFields.keys()

            ui do
              label fn -> dgettext("mishka_gervaz", "What one item holds") end
              add_label fn -> dgettext("mishka_gervaz", "+ Add a field of the item") end
              remove_label fn -> dgettext("mishka_gervaz", "Remove") end
            end
          end
        end
      end

      events ItemFields

      hooks do
        on_validate &Typed.changed/2
      end

      data_loader do
        relation MishkaAutomationWeb.PersonSearch
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  @doc """
  The people a picker of whom a step tells offers, by email: those of the workflow's site (`defaults`,
  `site_id`) and the person on the page; a master also sees the masters. No site offers no one.
  """
  @spec people(Ash.Query.t(), map()) :: Ash.Query.t()
  def people(query, %{defaults: %{site_id: site_id}, current_user: %{id: me} = user})
      when is_binary(site_id) do
    master? = is_nil(Map.get(user, :site_id))

    query
    |> Ash.Query.filter(site_id == ^site_id or id == ^me or (^master? and is_nil(site_id)))
    |> Ash.Query.sort(email: :asc, id: :asc)
  end

  def people(query, _state), do: Ash.Query.filter(query, false)

  @doc """
  What stands under Who answers: any of them may, how many cannot now, and whom the step asks while it is
  empty.
  """
  @spec answer_words(map()) :: String.t()
  def answer_words(state) do
    any = dgettext("mishka_gervaz", "Any one of them can answer. The first answer counts.")

    [any, Pickers.shut_out(state, :answered_by), left_empty(state)]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" ")
  end

  @doc """
  That a step whose people picker is left empty asks the people of its workflow, by name (the defaults'
  `workflow_people`, `MishkaAutomation.Workflow.Answerers`); nil when the workflow names nobody.
  """
  @spec left_empty(map()) :: String.t() | nil
  def left_empty(%{defaults: %{workflow_people: "" <> who}}) when who != "",
    do:
      dgettext("mishka_gervaz", "Left empty, the people of the workflow answer: {$who}.",
        who: who
      )

  def left_empty(_state), do: nil

  @doc "Whether the form is a question's, which builds its form field by field."
  @spec question?(map()) :: boolean()
  def question?(%{defaults: %{step_type: MishkaAutomation.StepType.Question}}), do: true
  def question?(_state), do: false

  @doc "Whether the form shows a snapshot the builder only looks at: then nothing in it changes."
  @spec looking?(map()) :: boolean()
  def looking?(%{defaults: %{looked: looked}}) when is_binary(looked), do: true
  def looking?(_state), do: false

  actions do
    defaults [:read]

    create :keep do
      accept [:answered_by, :settings, :evidence, :form_fields]
      manual Typed.Kept
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :answered_by, {:array, :string}, public?: true
    attribute :settings, :map, public?: true
    attribute :evidence, {:array, :map}, public?: true, default: []
    attribute :form_fields, {:array, :map}, public?: true, default: []
  end
end
