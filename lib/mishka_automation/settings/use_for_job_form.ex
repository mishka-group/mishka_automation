# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.UseForJobForm do
  @moduledoc """
  "Use "<model>" for a job" on one model provider's page (#73, #265): one gervaz form over a
  resource with no table. The job is a card each (Default, Fast and cheap, Writing, Hardest work,
  Judge: the jobs installed, `MishkaAutomation.Settings.Providers.jobs/2`, handed in
  `defaults.jobs`), and the effort a switch of four (low, medium, high, max). With Judge picked, a
  note says the judge must use another model than the job Writing.

  "Use it" sets the job's row through `MishkaAutomation.Settings.Providers.use_for_job/5` as the
  person: its fallback stays as it is, and every step with that job follows from its next run.
  Judge on the writer's model (or Writing on the judge's) is refused under the job with the
  reason, and nothing is saved; so is a model that is off or has not passed its conformance test.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.FormState

  mishka_gervaz do
    form do
      identity do
        name :use_for_job
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      fields do
        field_order [:model, :job, :effort]

        field :model, :hidden

        field :job, :choice_cards do
          required true
          default "default"
          options fn state -> state.defaults[:jobs] || [] end

          ui do
            label fn -> dgettext("mishka_gervaz", "Job") end
          end
        end

        field :effort, :segmented do
          default "2"

          options &MishkaAutomation.Settings.UseForJobForm.efforts/0

          ui do
            label fn -> dgettext("mishka_gervaz", "Effort") end

            description fn ->
              dgettext("mishka_gervaz", "How long it may think. Low is fast and cheap.")
            end

            extra %{look: :pills}
          end
        end
      end

      layout do
        notice :judge do
          position :before_submit
          type :warning

          content fn ->
            dgettext(
              "mishka_gervaz",
              "The judge must use another model than the job Writing. A model that grades its own work passes too much."
            )
          end

          show_when &MishkaAutomation.Settings.UseForJobForm.judge?/1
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
      description "Has one job of the site use a model, with its effort; the judge and the writer never share a model."
      accept [:model, :job, :effort]
      manual MishkaAutomation.Settings.UseForJobForm.Save
    end
  end

  multitenancy do
    strategy :context
    global? true
  end

  attributes do
    uuid_primary_key :id
    attribute :model, :string, public?: true, allow_nil?: false
    attribute :job, :string, public?: true, allow_nil?: false, default: "default"
    attribute :effort, :string, public?: true, default: "2"
  end

  @doc "The four efforts, low to max, as `{label, level}` for the switch."
  @spec efforts() :: [{String.t(), String.t()}]
  def efforts,
    do:
      for(
        level <- 1..4,
        do: {MishkaAutomation.Settings.Providers.effort(level), to_string(level)}
      )

  @doc "Whether the form's job is the judge, for its note."
  @spec judge?(map()) :: boolean()
  def judge?(state), do: FormState.value(state, :job, "default") == "judge"
end

defmodule MishkaAutomation.Settings.UseForJobForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Settings.UseForJobForm` for its site
  (`MishkaAutomation.Helpers.FormSite`) through `MishkaAutomation.Settings.Providers.use_for_job/5`.
  """
  use Ash.Resource.ManualCreate

  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.Helpers.FormSite
  alias MishkaAutomation.Settings.Providers

  @impl true
  def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
    [model, job, effort] =
      Enum.map([:model, :job, :effort], &Ash.Changeset.get_attribute(changeset, &1))

    with {:ok, site_id} <- FormSite.of(changeset.tenant, actor),
         {:ok, _count} <- Providers.use_for_job(actor, site_id, job, model, effort) do
      {:ok,
       struct(changeset.resource, %{
         id: Ash.UUID.generate(),
         model: model,
         job: job,
         effort: effort
       })}
    else
      {:error, sentence} when is_binary(sentence) ->
        {:error, InvalidAttribute.exception(field: :job, message: sentence)}

      _refused ->
        {:error, Ash.Error.Forbidden.exception([])}
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}
end
