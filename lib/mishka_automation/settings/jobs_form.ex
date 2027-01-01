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
  (`MishkaAutomation.Settings.SecondModel`), saved with them, and whether the job "What changed" keeps to its model
  (`MishkaAutomation.Settings.NoteModel`); the form's `defaults` give what is kept as `second` and `always`.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Meanwhile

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

      groups do
        group :jobs do
          fields [:opened, :jobs, :second, :always]
        end
      end

      fields do
        field :opened, :hidden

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

        field :always, :toggle do
          ui do
            label fn -> dgettext("mishka_gervaz", "Always this model for \"What changed\"") end

            note fn ->
              dgettext("mishka_gervaz", "People cannot pick another one when they publish.")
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
      description "Saves which model does each job of the site, with its effort and what it falls back to; a job that falls back to its own model saves nothing. `second` says what a publish does when a job's second model did not pass Safety: `leave_out` or `stop`. `always` says whether the job `what_changed` keeps to its model, so nobody picks another one when they publish."
      accept [:opened, :jobs, :second, :always]
      manual MishkaAutomation.Settings.JobsForm.Save
    end
  end

  multitenancy do
    strategy :context
    global? true
  end

  attributes do
    uuid_primary_key :id

    attribute :opened, :string do
      public? true
      constraints trim?: false, max_length: 20_000
      description "What was kept when the form opened (`MishkaAutomation.Meanwhile`)."
    end

    attribute :jobs, :map, public?: true

    attribute :second, :string do
      public? true
      constraints match: ~r/^(leave_out|stop)$/
    end

    attribute :always, :boolean, public?: true
  end

  @doc "The `jobs` of a site (`MishkaAutomation.Settings.Providers.jobs/2`) as the form holds each."
  @spec kept([map()]) :: %{String.t() => %{String.t() => String.t()}}
  def kept(jobs) do
    Map.new(jobs, fn job ->
      {job.id,
       %{
         "model" => job.model || "",
         "effort" => to_string(job.effort),
         "fallback" => job.fallback
       }}
    end)
  end

  @doc "What the form keeps in `opened`: each of `jobs`, `second` and `always`."
  @spec opened([map()], String.t(), boolean()) :: String.t()
  def opened(jobs, second, always) do
    :jobs
    |> Meanwhile.rows(kept(jobs))
    |> Map.merge(%{second: second, always: always})
    |> Meanwhile.opened()
  end
end

defmodule MishkaAutomation.Settings.JobsForm.Save do
  @moduledoc "Saves `MishkaAutomation.Settings.JobsForm` for its site (`MishkaAutomation.Helpers.FormSite`)."
  use Ash.Resource.ManualCreate

  alias MishkaAutomation.Helpers.FormSite
  alias MishkaAutomation.Meanwhile
  alias MishkaAutomation.Settings.{JobsForm, NoteModel, Providers, SecondModel}

  @impl true
  def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
    typed = Ash.Changeset.get_attribute(changeset, :jobs) || %{}
    opened = Ash.Changeset.get_attribute(changeset, :opened)

    asked = %{
      second: Ash.Changeset.get_attribute(changeset, :second),
      always: Ash.Changeset.get_attribute(changeset, :always)
    }

    with {:ok, site_id} <- FormSite.of(changeset.tenant, actor),
         {:ok, mine} <- mine(opened, typed, asked, site_id),
         jobs = mine |> Meanwhile.of_rows(:jobs) |> Map.take(Map.keys(typed)),
         {:ok, _count} <- Providers.save_jobs(actor, site_id, jobs),
         {:ok, _kept} <- SecondModel.put(actor, site_id, mine[:second]),
         {:ok, _kept} <- NoteModel.put(actor, site_id, mine[:always]) do
      {:ok,
       struct(changeset.resource, %{
         id: Ash.UUID.generate(),
         jobs: jobs,
         second: mine[:second],
         always: mine[:always]
       })}
    else
      {:error, [_crossed | _more] = errors} ->
        {:error, errors}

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

  # A job the form does not post, and what is not said of one it does, stays as it is.
  defp mine(opened, typed, asked, site_id) do
    jobs = site_id |> Providers.jobs([]) |> JobsForm.kept()

    given =
      Map.new(typed, fn {job, values} ->
        {job, Map.merge(jobs[job] || %{}, Map.reject(values, &is_nil(elem(&1, 1))))}
      end)

    kept = %{second: SecondModel.of(site_id), always: NoteModel.always?(site_id)}
    asked = Map.reject(asked, &is_nil(elem(&1, 1)))

    Meanwhile.mine(
      opened,
      :jobs |> Meanwhile.rows(Map.merge(jobs, given)) |> Map.merge(kept) |> Map.merge(asked),
      :jobs |> Meanwhile.rows(Map.merge(given, jobs)) |> Map.merge(kept)
    )
  end
end
