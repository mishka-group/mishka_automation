# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Page.CaseModelForm do
  @moduledoc """
  "Run it on another model" in a case's drawer (#69, design board Suite), as mishka_gervaz declares it: the
  model, of those that passed Safety. Saved through `MishkaAutomation.EvalSuite :ask` with that one case, a
  trial that changes no job and no workflow and counts in no result of the suite
  (`MishkaAutomation.Evals.OnModel.asking/3`).

  The page hands it `suite_id`, `site_id`, `case_id` and `models` (`{name, id}`,
  `MishkaAutomation.Evals.OnModel.other_models/1`).
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.Page.CaseModelForm

  mishka_gervaz do
    form do
      identity do
        name :eval_case_model
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      fields do
        field :model, :select do
          required true
          mode :search
          page_size 15
          options &CaseModelForm.models/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Model") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the models by name") end
            empty_text fn -> dgettext("mishka_gervaz", "No model matches") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Only other models that passed Safety are listed. The result is kept with the case as a trial. It does not count in the result of the suite."
              )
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
      description "Asks the one case on the picked model through `EvalSuite :ask`, as the person."
      accept [:suite_id, :site_id, :case_id, :model]
      manual __MODULE__.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :suite_id, :uuid, public?: true, allow_nil?: false
    attribute :site_id, :uuid, public?: true, allow_nil?: false
    attribute :case_id, :uuid, public?: true, allow_nil?: false
    attribute :model, :uuid, public?: true, allow_nil?: false
  end

  @doc "The models the page handed over."
  @spec models(map()) :: [{String.t(), String.t()}]
  def models(%{defaults: %{models: models}}), do: models
  def models(_state), do: []
end

defmodule MishkaAutomation.Evals.Page.CaseModelForm.Save do
  @moduledoc """
  Asks what `MishkaAutomation.Evals.Page.CaseModelForm` says (`MishkaAutomation.EvalSuite :ask`), as the person
  on the page. What the suite refuses is said under the model.
  """

  use Ash.Resource.ManualCreate

  alias Ash.Changeset
  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.EvalSuite
  alias MishkaAutomation.Workflow.States

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    given = &Changeset.get_attribute(changeset, &1)
    opts = [actor: actor, tenant: given.(:site_id)]

    with {:ok, suite} <- Ash.get(EvalSuite, given.(:suite_id), opts),
         {:ok, _asked} <-
           MishkaAutomation.ask_eval_run(
             suite,
             %{model: given.(:model), case_id: given.(:case_id)},
             opts
           ) do
      {:ok, struct(changeset.resource, id: Ash.UUID.generate(), model: given.(:model))}
    else
      {:error, error} ->
        {:error, InvalidAttribute.exception(field: :model, message: States.message(error))}
    end
  end
end
