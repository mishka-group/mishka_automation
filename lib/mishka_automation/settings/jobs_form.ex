# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.JobsForm do
  @moduledoc """
  "Which model does which job" on the Models and providers part of the Settings page (#31): one
  gervaz form over a resource with no table, its one field drawing a row per job
  (`MishkaAutomationWeb.FieldTypes.JobRows`) with its model, its effort and what it falls back to.

  The form is opened with `rows` (the site's jobs, `MishkaAutomation.Settings.Providers.jobs/2`)
  and `models` (the models a job may take) in its `defaults`. Saving it sets each job's row
  (`MishkaAutomation.ModelJob`) for the actor's site in one transaction
  (`MishkaAutomation.Settings.Providers.save_jobs/3`); a job that falls back to its own model, a
  judge on the writer's model, or a model that is off or untested refuses the save with one
  sentence on that job's key, and nothing is saved: a toast names the job and the model
  (`MishkaAutomationWeb.Settings.Models.refused/2`). A job left as it is saved is never checked, so
  one whose model was turned off since does not stop another from being saved.

  Under the jobs it asks what a publish does when a job's second model did not pass Safety
  (`MishkaAutomation.Settings.SecondModel`), saved with them; the form's `defaults` give what is kept as `second`.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :site_jobs
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      fields do
        field :jobs, MishkaAutomationWeb.FieldTypes.JobRows do
          live_errors true

          ui do
            label fn -> dgettext("mishka_gervaz", "Which model does which job") end
          end
        end

        field :second, :select do
          options fn -> MishkaAutomation.Settings.SecondModel.choices() end

          ui do
            label fn ->
              dgettext("mishka_gervaz", "When a job's second model did not pass Safety")
            end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "It never answers, in what is live too. This only says whether a workflow on that job is still published."
              )
            end
          end
        end
      end

      hooks do
        on_error &MishkaAutomationWeb.Settings.Models.refused/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :save do
      description "Saves which model does each job of the site, with its effort and what it falls back to; a job that falls back to its own model saves nothing. `second` says what a publish does when a job's second model did not pass Safety: `leave_out` or `stop`."
      accept [:jobs, :second]
      manual MishkaAutomation.Settings.JobsForm.Save
    end
  end

  multitenancy do
    strategy :context
    global? true
  end

  attributes do
    uuid_primary_key :id
    attribute :jobs, :map, public?: true

    attribute :second, :string do
      public? true
      constraints match: ~r/^(leave_out|stop)$/
    end
  end
end

defmodule MishkaAutomation.Settings.JobsForm.Save do
  @moduledoc "Saves `MishkaAutomation.Settings.JobsForm` for its site (`MishkaAutomation.Helpers.FormSite`)."
  use Ash.Resource.ManualCreate

  alias MishkaAutomation.Helpers.FormSite
  alias MishkaAutomation.Settings.{Providers, SecondModel}

  @impl true
  def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
    typed = Ash.Changeset.get_attribute(changeset, :jobs) || %{}
    second = Ash.Changeset.get_attribute(changeset, :second)

    with {:ok, site_id} <- FormSite.of(changeset.tenant, actor),
         {:ok, _count} <- Providers.save_jobs(actor, site_id, typed),
         {:ok, _kept} <- SecondModel.put(actor, site_id, second) do
      {:ok, struct(changeset.resource, %{id: Ash.UUID.generate(), jobs: typed, second: second})}
    else
      {:error, %{job: job, model_id: model_id, sentence: sentence}} ->
        {:error,
         Ash.Error.Changes.InvalidAttribute.exception(
           field: job,
           path: [:jobs],
           message: sentence,
           vars: [model_id: model_id]
         )}

      {:error, sentence} when is_binary(sentence) ->
        {:error, Ash.Error.Changes.InvalidAttribute.exception(field: :jobs, message: sentence)}

      _refused ->
        {:error, Ash.Error.Forbidden.exception([])}
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}
end
