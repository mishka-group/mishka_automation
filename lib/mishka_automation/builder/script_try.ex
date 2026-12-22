# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.ScriptTry do
  @moduledoc """
  The Test run of a Run a Lua script step in the Builder (#94): the sample input a person writes,
  and the button that runs the step's code as it is now, typed and not saved, on that input
  (`MishkaAutomation.Script.test_run/2`): as the person, on the workflow's site, with the step's
  time and memory limits under the site's, and dry, so nothing the script writes is kept.

  The form's `defaults` name the step (`workflow_id`, `step_id`), its `code`, `time_limit_ms` and
  `memory_mb` as the rail reads them from the open draft, and `script_writer?`; the button is
  disabled for a person who may not write Lua, and its save refuses them all the same. Saving it
  writes nothing: its manual create reads the workflow as the actor (so a site's person reaches
  only their own site's workflows), runs the script and answers what it did, `outcome` (`"ok"` or
  `"failed"`), `result`, `log` and `message`, which its `after_save` hands to the window that asked
  (`MishkaAutomationWeb.Builder.ScriptTryPart`), which shows it under the button.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Edits

  mishka_gervaz do
    form do
      identity do
        name :script_try
      end

      source do
        actions do
          create :try
          read :read
        end

        access :update, false
      end

      fields do
        field :input, :json do
          ui do
            label fn -> dgettext("mishka_gervaz", "Sample input") end
            rows 4

            placeholder ~S(\{"input": \{"name": "Ada"\}, "steps": \{\}, "trigger": \{\}, "run": \{"number": 1\}\})

            description fn ->
              dgettext(
                "mishka_gervaz",
                "What input() hands the script on a Test run: steps, input, trigger and run, as a run gives them."
              )
            end
          end
        end
      end

      submit do
        create do
          label fn -> dgettext("mishka_gervaz", "Test run") end
          loading_label fn -> dgettext("mishka_gervaz", "Running…") end
          disabled fn state -> state.defaults[:script_writer?] != true end
        end
      end

      hooks do
        after_save &Edits.saved/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :try do
      accept [:input]

      argument :workflow_id, :uuid, allow_nil?: false
      argument :step_id, :string
      argument :code, :string, constraints: [trim?: false, allow_empty?: true, max_length: 20_000]
      argument :time_limit_ms, :integer
      argument :memory_mb, :integer

      manual MishkaAutomation.Builder.ScriptTry.Run
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :input, :map, public?: true, default: %{}
    attribute :outcome, :string, public?: true
    attribute :result, :term, public?: true
    attribute :log, {:array, :string}, public?: true, default: []
    attribute :message, :string, public?: true
  end
end

defmodule MishkaAutomation.Builder.ScriptTry.Run do
  @moduledoc """
  The manual create of `MishkaAutomation.Builder.ScriptTry`: the workflow read as the actor, then
  the script's Test run on its site (`MishkaAutomation.Script.test_run/2`). A person who may not
  write Lua, or who does not reach the workflow, is refused under the sample input and nothing
  runs. A script that failed is not a refused save: the record says how it failed.
  """
  use Ash.Resource.ManualCreate
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.{Script, Workflow}

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    with {:ok, workflow} <- read(Changeset.get_argument(changeset, :workflow_id), actor) do
      input = Changeset.get_attribute(changeset, :input) || %{}

      changeset
      |> Changeset.get_argument(:code)
      |> to_string()
      |> Script.test_run(
        site_id: workflow.site_id,
        actor: actor,
        input: input,
        settings: %{
          "time_limit_ms" => Changeset.get_argument(changeset, :time_limit_ms),
          "memory_mb" => Changeset.get_argument(changeset, :memory_mb)
        },
        time_ms: Changeset.get_argument(changeset, :time_limit_ms),
        memory_mb: Changeset.get_argument(changeset, :memory_mb),
        workflow_id: workflow.id,
        step_id: Changeset.get_argument(changeset, :step_id)
      )
      |> answered(changeset.resource, input)
    end
  end

  defp read(id, actor) do
    case Ash.get(Workflow, id, action: :read_any, actor: actor) do
      {:ok, workflow} ->
        {:ok, workflow}

      {:error, _refused} ->
        {:error,
         InvalidAttribute.exception(
           field: :input,
           message: gettext("This workflow is not one you may try.")
         )}
    end
  end

  defp answered({:error, %{reason: :refused, message: message}}, _resource, _input),
    do: {:error, InvalidAttribute.exception(field: :input, message: message)}

  defp answered({:ok, done}, resource, input),
    do:
      {:ok,
       struct(resource,
         id: Ash.UUID.generate(),
         input: input,
         outcome: "ok",
         result: done.result,
         log: done.log
       )}

  defp answered({:error, failure}, resource, input),
    do:
      {:ok,
       struct(resource,
         id: Ash.UUID.generate(),
         input: input,
         outcome: "failed",
         message: failure.message
       )}
end
