# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Tasks.JobForm do
  @moduledoc """
  What a person tells the agent of a task on its page (#70). One form in four places, by the `part`
  the page puts in its defaults, each saved as them:

    * `"give"` ("Give it to an agent"): `MishkaAutomation.CodingTask`'s `:give`;
    * `"hint"` ("Run it again with a hint", after it failed): its `:again`, with a hint;
    * `"again"` ("Run it again", after a stop): the same, and the hint may be left out;
    * `"say"` ("Tell the agent something"): `MishkaAutomation.CodingMessage`'s `:say`.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Coding.Tasks.JobForm.Save
  alias MishkaAutomationWeb.Coding.TaskChoices, as: Choices

  mishka_gervaz do
    form do
      identity do
        name :coding_job
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :job do
          fields [:task_id, :site_id, :part, :agent, :machine_id, :hint, :next, :say]
        end
      end

      fields do
        field :task_id, :hidden
        field :site_id, :hidden
        field :part, :hidden

        field :agent, :choice_cards do
          options &Choices.named_agents/0
          visible &Choices.giving?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Which agent") end
          end
        end

        field :machine_id, :relation do
          resource MishkaAutomation.CodingMachine
          display_field :name
          search_field :name
          mode :search
          load_action :pick
          load &Choices.machines/2
          depends_on :agent
          visible &Choices.giving?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Where it runs") end
            placeholder fn -> dgettext("mishka_gervaz", "Any machine with this agent") end
            empty_text fn -> dgettext("mishka_gervaz", "No machine with this agent is paired") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "A machine of a person works only while their agent is open."
              )
            end
          end
        end

        field :hint, :textarea do
          max_length 2000
          visible &Choices.hinting?/1

          ui do
            rows 3
            label fn -> dgettext("mishka_gervaz", "What should it know this time?") end

            placeholder fn ->
              dgettext(
                "mishka_gervaz",
                "The index is wrong only for lists inside lists. Look at derive/validation.ex, line 212."
              )
            end
          end
        end

        field :next, :select do
          options &Choices.next_agents/0
          visible &Choices.hinting?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Use") end
          end
        end

        field :say, :textarea do
          max_length 2000
          visible &Choices.saying?/1

          ui do
            rows 2
            label fn -> dgettext("mishka_gervaz", "Tell the agent something") end

            placeholder fn ->
              dgettext("mishka_gervaz", "Also check the Atom feed, it uses the same query.")
            end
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
      accept [:task_id, :site_id, :part, :agent, :machine_id, :hint, :next, :say]

      validate present(:agent), where: [attribute_equals(:part, :give)]

      validate present(:hint),
        where: [attribute_equals(:part, :hint)],
        message: gettext_noop("Say what it should know this time.")

      validate present(:say),
        where: [attribute_equals(:part, :say)],
        message: gettext_noop("Write something first.")

      manual Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :task_id, :uuid, allow_nil?: false, public?: true
    attribute :site_id, :uuid, public?: true

    attribute :part, :atom,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: [:give, :hint, :again, :say]]

    attribute :agent, :string, public?: true
    attribute :machine_id, :uuid, public?: true
    attribute :hint, :string, public?: true, constraints: [max_length: 2000]
    attribute :next, :string, default: "same", public?: true
    attribute :say, :string, public?: true, constraints: [max_length: 2000]
    attribute :task, :struct, constraints: [instance_of: MishkaAutomation.CodingTask]
  end
end

defmodule MishkaAutomation.Coding.Tasks.JobForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Coding.Tasks.JobForm`: reads the task as the person on the page, and does
  what the form's part says. A task that moved meanwhile is told at the part's own field.
  """

  use Ash.Resource.ManualCreate
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Error.Changes.{InvalidAttribute, StaleRecord}
  alias MishkaAutomation.{CodingMessage, CodingTask}
  alias MishkaAutomationWeb.Coding.TaskChoices

  @fields %{give: :agent, hint: :hint, again: :hint, say: :say}

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    {:ok, form} = Ash.Changeset.apply_attributes(changeset)

    with {:ok, task} <- CodingTask.of(form.task_id, actor),
         {:ok, task} <- save(form, task, actor) do
      {:ok, %{form | task: task}}
    else
      {:error, error} -> {:error, told(error, @fields[form.part])}
    end
  end

  defp save(%{part: :give} = form, task, actor),
    do: CodingTask.change(task, :give, Map.take(form, [:agent, :machine_id]), actor)

  defp save(%{part: part, hint: hint, next: next}, task, actor) when part in [:hint, :again] do
    params = Map.merge(%{hint: hint}, TaskChoices.next(next))
    CodingTask.change(task, :again, params, actor)
  end

  defp save(%{part: :say, say: text}, task, actor) do
    with {:ok, _message} <- CodingMessage.say(task, text, actor), do: {:ok, task}
  end

  defp told(%{errors: errors} = error, field) do
    Enum.find_value(errors, error, fn
      %StaleRecord{} ->
        InvalidAttribute.exception(
          field: field,
          message: gettext("The task changed meanwhile. Close this and look again.")
        )

      # A message's own field is `text`; the form calls it `say`.
      %{field: :text, message: message} ->
        InvalidAttribute.exception(field: field, message: message)

      _another ->
        nil
    end)
  end

  defp told(error, _field), do: error
end
