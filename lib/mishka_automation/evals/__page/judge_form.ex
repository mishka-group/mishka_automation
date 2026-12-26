# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Page.JudgeForm do
  @moduledoc """
  "Rules for a judge" (#333, design board Checks): one gervaz form over a resource with no table, opened
  with the site's `models` (`MishkaAutomation.Settings.Providers.job_models/1`), the job `judge` as it is
  and the site's rules (`MishkaAutomation.Evals.JudgeRules`) in its `defaults`.

  Saving sets the job through `MishkaAutomation.Settings.Providers.save_jobs/3`, whose rules refuse a judge
  on the writer's model, and then the pass mark and how sure the judge must be before its word counts. A
  new judge has no record, so it only warns until it read the answers people marked.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.JudgeRules
  alias MishkaAutomation.Evals.Page.JudgeForm

  mishka_gervaz do
    form do
      identity do
        name :eval_judge
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :judge do
          fields [:opened, :judge, :fallback, :mark, :stops_from]
        end
      end

      fields do
        field :opened, :hidden

        field :judge, :select do
          required true
          options &JudgeForm.models/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Judge") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "It grades what the writer wrote, so it must be another model. A new judge only warns until it read your marked answers."
              )
            end
          end
        end

        field :fallback, :select do
          options &JudgeForm.fallbacks/1
          default "stop"

          ui do
            label fn -> dgettext("mishka_gervaz", "When the writer is the judge's model") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "This model judges instead, also when the judge's model is off or has no key."
              )
            end
          end
        end

        field :mark, :number do
          min 50
          max 100

          ui do
            label fn -> dgettext("mishka_gervaz", "Pass mark") end
            suffix "%"

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The share of its judged rules an answer must meet. One that must pass fails it alone."
              )
            end
          end
        end

        field :stops_from, :number do
          min 80
          max 95

          ui do
            label fn -> dgettext("mishka_gervaz", "Its word counts from") end
            suffix "%"

            description fn ->
              dgettext(
                "mishka_gervaz",
                "How sure its record must be that it agrees with your people, on the good answers and on the bad ones. Under it, the judge only warns."
              )
            end
          end
        end
      end

      layout do
        notice :never do
          position :before_submit
          type :info

          content fn ->
            dgettext(
              "mishka_gervaz",
              "The judge never sees the prompt or the writer's name. What it could not judge is \"no result\", never a pass."
            )
          end
        end
      end

      hooks do
        on_error &MishkaAutomationWeb.Meanwhile.on_error/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :save do
      description "Sets the site's judge, its fallback, its pass mark and how sure its record must be before it counts, as the person."
      accept [:opened, :judge, :fallback, :mark, :stops_from]
      manual JudgeForm.Save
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
      constraints trim?: false, max_length: 5_000
      description "What was kept when the form opened (`MishkaAutomation.Meanwhile`)."
    end

    attribute :judge, :string, public?: true, allow_nil?: false
    attribute :fallback, :string, public?: true, default: "stop"

    attribute :mark, :integer,
      public?: true,
      allow_nil?: false,
      default: 80,
      constraints: [min: 50, max: 100]

    attribute :stops_from, :integer,
      public?: true,
      allow_nil?: false,
      default: 80,
      constraints: [min: 80, max: 95]
  end

  @doc "What the judge's `job` and `rules` hold for each field of the form."
  @spec kept(String.t() | nil, String.t() | nil, JudgeRules.t()) :: map()
  def kept(judge, fallback, rules) do
    %{
      judge: judge,
      fallback: fallback || "stop",
      mark: round(rules.mark * 100),
      stops_from: rules.stops_from
    }
  end

  @doc "The models a judge may be."
  @spec models(map()) :: [{String.t(), String.t()}]
  def models(state), do: state.defaults[:models] || []

  @doc "The models that may stand in for it, and none."
  @spec fallbacks(map()) :: [{String.t(), String.t()}]
  def fallbacks(state),
    do: [{dgettext("mishka_gervaz", "None: it is not judged"), "stop"} | models(state)]
end

defmodule MishkaAutomation.Evals.Page.JudgeForm.Save do
  @moduledoc "Saves `MishkaAutomation.Evals.Page.JudgeForm` for its site (`MishkaAutomation.Helpers.FormSite`)."

  use Ash.Resource.ManualCreate

  alias Ash.Changeset
  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.Evals.{Judged, JudgeRules}
  alias MishkaAutomation.Evals.Page.JudgeForm
  alias MishkaAutomation.Helpers.FormSite
  alias MishkaAutomation.Meanwhile
  alias MishkaAutomation.Settings.Providers

  @fields ~w(judge fallback mark stops_from)a

  @impl true
  def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
    typed = Map.new(@fields, &{&1, Changeset.get_attribute(changeset, &1)})
    opened = Changeset.get_attribute(changeset, :opened)

    with {:ok, site_id} <- FormSite.of(changeset.tenant, actor),
         held = held(site_id),
         {:ok, values} <- Meanwhile.mine(opened, typed, now(held, site_id)),
         rules = %{mark: values.mark / 100, stops_from: values.stops_from},
         {:ok, _count} <- Providers.save_jobs(actor, site_id, job(values, held)),
         {:ok, _kept} <- JudgeRules.put(actor, site_id, rules) do
      {:ok, struct(changeset.resource, Map.put(values, :id, Ash.UUID.generate()))}
    else
      {:error, [_crossed | _more] = errors} ->
        {:error, errors}

      {:error, %{model_id: model_id, sentence: sentence}} ->
        field = if model_id == typed.judge, do: :judge, else: :fallback
        {:error, InvalidAttribute.exception(field: field, message: sentence)}

      {:error, sentence} when is_binary(sentence) ->
        {:error, InvalidAttribute.exception(field: :judge, message: sentence)}

      _refused ->
        {:error, Ash.Error.Forbidden.exception([])}
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}

  defp held(site_id), do: site_id |> Providers.jobs([]) |> Enum.find(&(&1.id == Judged.job()))

  defp now(held, site_id),
    do: JudgeForm.kept(held && held.model, held && held.fallback, JudgeRules.of(site_id))

  # How hard it thinks is set with the other jobs, on the settings page, and stays.
  defp job(values, held) do
    %{
      Judged.job() => %{
        "model" => values.judge,
        "effort" => (held && held.effort) || 2,
        "fallback" => values.fallback
      }
    }
  end
end
