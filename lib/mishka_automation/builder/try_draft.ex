# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.TryDraft do
  @moduledoc """
  What the workflow builder's Preview asks before it tries the draft (#33, "Try it in the
  sandbox"): the start it begins at when the draft has more than one (`start_key`, the main one
  first), the sample input, one row per name of the trigger's input shape (the draft's `inputs`,
  or `input` when it has none; a draft made from a template opens with the template's own sample),
  and why. The run is always in the sandbox: every outside
  action is only written down.

  When the draft has a step that asks a person (`defaults`, `asks_people?`), it also asks how
  those steps are answered (`people`): `:first`, by the sandbox with each step's first outcome
  (the default), or `:ask`, by a card only the person who starts the try sees and answers, which
  the try waits for as a real run does. A step's own "Answer with my outcome" wins over either
  (`MishkaAutomation.Resources.Changes.StartRun`).

  Saving it starts nothing. Its manual create reads the workflow as the actor and checks the input
  against the draft's input shape (`MishkaAutomation.Schema.cast/2`), each refused name an error
  under its row, as the "Run now" form shows them; its `after_save` hands the input and the reason
  to the window that asked (`MishkaAutomationWeb.Builder.Preview.Window`), which hands them to the
  builder, which runs `builder:preview:document` and then
  `MishkaAutomationWeb.Builder.Preview.preview/4`.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Edits
  alias MishkaAutomation.Helpers.RunStart
  alias MishkaAutomationWeb.FieldTypes.RunInput

  mishka_gervaz do
    form do
      identity do
        name :try_draft
      end

      source do
        actions do
          create :ask
          read :read
        end

        access :update, false
      end

      fields do
        field :workflow_id, :hidden

        field :start_key, :select do
          options &Edits.choices(&1, :starts)
          visible fn state -> match?([_, _ | _], state.defaults[:starts]) end

          ui do
            label fn -> dgettext("mishka_gervaz", "Start") end

            description fn ->
              dgettext("mishka_gervaz", "The run begins at this start and walks its line.")
            end
          end
        end

        field :input, RunInput do
          options &RunInput.rows/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Sample input") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The names come from the trigger. A missing value stops the run at its first step."
              )
            end
          end
        end

        field :file_id, :relation do
          resource MishkaCmsCore.Runtime.Media
          display_field :name
          search_field :name
          mode :search
          load &RunInput.files/2
          visible &RunInput.file?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Or a file") end

            placeholder fn ->
              dgettext(
                "mishka_gervaz",
                "Choose a file from the media library (PDF, text, Markdown, CSV, a recording)"
              )
            end
          end
        end

        field :people, :select do
          default "first"
          options fn _state -> MishkaAutomation.Builder.TryDraft.people_options() end
          visible fn state -> state.defaults[:asks_people?] == true end

          ui do
            label fn -> dgettext("mishka_gervaz", "Answer people's steps") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "A step set to Answer with my outcome keeps its own answer either way."
              )
            end
          end
        end

        field :reason, :text do
          max_length 120

          ui do
            label fn -> dgettext("mishka_gervaz", "Why (shown on the run)") end
            placeholder fn -> dgettext("mishka_gervaz", "Checking the new loop") end
          end
        end
      end

      hooks do
        before_save fn %{"form" => values} = params, state ->
          Map.put(params, "form", RunStart.unchanged(values, state.defaults))
        end

        after_save &Edits.saved/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  @doc "How the people's steps of a try are answered: by their first outcome, or by asking me."
  @spec people_options() :: [{String.t(), String.t()}]
  def people_options do
    [
      {dgettext("mishka_gervaz", "By the first outcome"), "first"},
      {dgettext("mishka_gervaz", "Ask me: a card only I see"), "ask"}
    ]
  end

  actions do
    defaults [:read]

    create :ask do
      accept [:workflow_id, :start_key, :input, :file_id, :reason, :people]
      manual MishkaAutomation.Builder.TryDraft.Check

      validate string_length(:reason, max: 120),
        message: dgettext_noop("mishka_gervaz", "At most 120 characters.")
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :workflow_id, :uuid, public?: true
    attribute :start_key, :string, public?: true, constraints: [max_length: 40]
    attribute :input, :map, public?: true, default: %{}
    attribute :file_id, :uuid, public?: true
    attribute :reason, :string, public?: true

    attribute :people, :atom do
      public? true
      default :first
      constraints one_of: [:first, :ask]
    end
  end
end

defmodule MishkaAutomation.Builder.TryDraft.Check do
  @moduledoc """
  The manual create of `MishkaAutomation.Builder.TryDraft`: the workflow read as the actor, the
  input checked by its draft's input shape. A draft with no shape takes its input as given, a value
  its steps read into as JSON (`MishkaAutomation.Schema.read_groups/2`). Nothing is written.
  """
  use Ash.Resource.ManualCreate
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.{Schema, Workflow}
  alias MishkaAutomation.Workflow.{Definition, Draft}

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    id = Changeset.get_attribute(changeset, :workflow_id)
    given = drop_blank(Changeset.get_attribute(changeset, :input) || %{})

    with {:ok, workflow} <- workflow(id, actor),
         {:ok, input} <- checked(workflow, given, Changeset.get_attribute(changeset, :file_id)) do
      {:ok,
       struct(changeset.resource,
         id: Ash.UUID.generate(),
         workflow_id: id,
         start_key: Changeset.get_attribute(changeset, :start_key),
         input: input,
         reason: Changeset.get_attribute(changeset, :reason),
         people: Changeset.get_attribute(changeset, :people) || :first
       )}
    end
  end

  defp workflow(id, actor) do
    case Ash.get(Workflow, id, action: :read_any, actor: actor) do
      {:ok, workflow} ->
        {:ok, workflow}

      {:error, _refused} ->
        {:error,
         InvalidAttribute.exception(
           field: :workflow_id,
           message: gettext("This workflow is not one you may try.")
         )}
    end
  end

  defp checked(workflow, given, file_id) do
    case Draft.definition(workflow.draft, workflow.site_id) do
      {:ok, %{inputs: %{} = shape}} ->
        shape |> Schema.cast(Schema.with_file(shape, given, file_id)) |> read()

      _no_shape ->
        given |> Schema.read_groups(Definition.input_groups(workflow.draft["steps"])) |> read()
    end
  end

  defp read({:ok, input}), do: {:ok, input}
  defp read({:error, errors}), do: {:error, Enum.map(errors, &refused/1)}

  defp refused(%{field: "", message: message}),
    do: InvalidAttribute.exception(field: :input, message: message)

  defp refused(%{field: path, message: message}) do
    [name | _inner] = String.split(path, ".")

    InvalidAttribute.exception(
      field: name,
      path: [:input],
      message: message
    )
  end

  defp drop_blank(input), do: Map.reject(input, fn {_name, value} -> value in [nil, ""] end)
end
