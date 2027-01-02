# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Page.TrialForm do
  @moduledoc """
  "Try a model" on the Evals page (#334, design board Evals) as mishka_gervaz declares it: the model, how
  many of the cases, the suites, and what it may cost. Saved through `MishkaAutomation.EvalFullRun
  :try_model`, which changes nothing: a switch is a step of its own.

  The page hands it `suites` (`{name, id}` of those that can be tried,
  `MishkaAutomation.Evals.OnModel.matrix/2`), and `job` when a job of the settings asks to be tried first:
  then only the steps of that job answer on the model. A master on All sites picks the site first
  (`site_id`), and the models and the suites are that site's from then on.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.OnModel
  alias MishkaAutomation.Evals.Page.TrialForm
  alias MishkaAutomation.Helpers.SiteField
  alias MishkaAutomation.{Plugins, Scope}
  alias MishkaAutomation.Spend.Words
  alias MishkaAutomationWeb.Pickers

  # What a trial may cost.
  @least_usd Decimal.new("0.1")
  @most_usd 50

  mishka_gervaz do
    form do
      identity do
        name :eval_trial
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :trial do
          fields [:site_id, :model, :share, :suites, :cap, :job]
        end
      end

      fields do
        field :site_id, :relation do
          resource MishkaCmsCore.Runtime.Site
          restricted true
          show_on :create
          readonly &SiteField.handed?/1
          display_field :name
          search_field :name
          mode :search

          ui do
            label &SiteField.label/0
          end
        end

        field :model, :combobox do
          required true
          depends_on :site_id
          options &TrialForm.models/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Model") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the models by name") end
            description &TrialForm.model_text/1
          end
        end

        field :share, :select do
          default "all"
          options &TrialForm.shares/0

          ui do
            label fn -> dgettext("mishka_gervaz", "How much") end
          end
        end

        field :suites, :multi_select do
          required true
          page_size 20
          depends_on :site_id
          options &TrialForm.suites/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Suites") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Safety runs first on a model it did not pass on yet. The others run only when it passes."
              )
            end
          end
        end

        field :cap, :number do
          required true

          ui do
            label fn -> dgettext("mishka_gervaz", "It may cost at most") end
            suffix "USD"

            description &TrialForm.cap_text/0
          end
        end

        field :job, :hidden
      end

      submit do
        create do
          label fn -> dgettext("mishka_gervaz", "Start the trial") end
          loading_label fn -> dgettext("mishka_gervaz", "Starting…") end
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
      description "Starts the trial the form says through `EvalFullRun :try_model`, as the person."
      accept [:site_id, :model, :share, :suites, :cap, :job]
      manual __MODULE__.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :site_id, :uuid, public?: true
    attribute :model, :string, public?: true, allow_nil?: false, constraints: [max_length: 200]
    attribute :share, :atom, public?: true, default: :all, constraints: [one_of: [:all, :fifth]]

    attribute :suites, {:array, :uuid},
      public?: true,
      allow_nil?: false,
      constraints: [min_length: 1]

    attribute :cap, :decimal,
      public?: true,
      allow_nil?: false,
      default: Decimal.new(2),
      constraints: [min: @least_usd, max: @most_usd]

    attribute :job, :string, public?: true, constraints: [max_length: 80]
    attribute :kept, :term, public?: true
  end

  @doc "The models an AI job of the form's site may take, by name; none before a master picked a site."
  @spec models(map()) :: [{String.t(), String.t()}]
  def models(state) do
    for {name, _id} <- handed(state, :models, fn site_id, _user -> OnModel.models(site_id) end),
        do: {name, name}
  end

  @doc "The suites that can be tried on the form's site: those the page handed over, or of the site picked in the form."
  @spec suites(map()) :: [{String.t(), String.t()}]
  def suites(state), do: handed(state, :offered, fn _site_id, user -> offered(user) end)

  @doc "The suites of `user`'s site that can be tried, as the form offers them."
  @spec offered(map()) :: [{String.t(), String.t()}]
  def offered(user), do: for(suite <- OnModel.suites(user), do: {suite.shown_name, suite.id})

  # What the page read as it opened the form, or what `read` finds on the site picked in it.
  defp handed(%{defaults: %{site_id: site_id} = defaults}, key, _read) when is_binary(site_id),
    do: defaults[key] || []

  defp handed(%{current_user: %{} = user} = state, _key, read) do
    case Pickers.site_id(state) do
      nil -> []
      site_id -> read.(site_id, Scope.on_site(user, site_id))
    end
  end

  defp handed(_state, _key, _read), do: []

  @doc "Every case, or one in five."
  @spec shares() :: [{String.t(), String.t()}]
  def shares,
    do: [
      {dgettext("mishka_gervaz", "Every case"), "all"},
      {dgettext("mishka_gervaz", "One case in five, for a first look"), "fifth"}
    ]

  @doc "What it takes, as the save checks it, and what it does."
  @spec cap_text() :: String.t()
  def cap_text do
    stops =
      dgettext(
        "mishka_gervaz",
        "It stops when it would cost more, and says which cases did not run."
      )

    Words.range(@least_usd, @most_usd) <> " " <> stops
  end

  @doc "Which steps answer on it."
  @spec model_text(map()) :: String.t()
  def model_text(%{defaults: %{job: job}}) when is_binary(job),
    do:
      dgettext("mishka_gervaz", "Only the steps of the job \"{$job}\" answer on it.",
        job: job_name(job)
      )

  def model_text(_state),
    do:
      dgettext(
        "mishka_gervaz",
        "Every AI step answers on it. The provider is set up in Settings."
      )

  defp job_name(job) do
    case Plugins.fetch(:model_jobs, job) do
      {:ok, module} -> module.info().label
      :error -> job
    end
  end

  @doc "The id of the model of `site_id` named `name`, nil for none."
  @spec model_id(String.t() | nil, String.t()) :: String.t() | nil
  def model_id(site_id, name) do
    Enum.find_value(OnModel.models(site_id), fn {label, id} -> label == name && id end)
  end
end

defmodule MishkaAutomation.Evals.Page.TrialForm.Save do
  @moduledoc """
  Starts what `MishkaAutomation.Evals.Page.TrialForm` says (`MishkaAutomation.EvalFullRun :try_model`), as
  the person on the page, for their site or the one a master picked, in the head or in the form.
  """

  use Ash.Resource.ManualCreate
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.{EvalFullRun, Scope}
  alias MishkaAutomation.Evals.Page.TrialForm
  alias MishkaAutomation.Helpers.FormSite

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    case changeset |> Changeset.get_attribute(:site_id) |> FormSite.of(actor) do
      {:ok, site_id} when is_binary(site_id) -> started(changeset, Scope.on_site(actor, site_id))
      _none -> refused(:site_id, gettext("Pick the site whose suites are tried."))
    end
  end

  defp refused(field, sentence),
    do: {:error, Ash.Error.Changes.InvalidAttribute.exception(field: field, message: sentence)}

  defp started(changeset, actor) do
    given = &Changeset.get_attribute(changeset, &1)

    case TrialForm.model_id(actor.site_id, given.(:model)) do
      nil ->
        refused(:model, gettext("No model with this name is ready. Pick one from the list."))

      id ->
        %{model: id, job: given.(:job), share: given.(:share), cap: given.(:cap)}
        |> Map.put(:suite_ids, given.(:suites))
        |> then(&Scope.create(EvalFullRun, :try_model, &1, actor, actor.site_id))
        |> kept(changeset, given.(:model))
    end
  end

  defp kept({:ok, full}, changeset, model),
    do: {:ok, struct(changeset.resource, id: Ash.UUID.generate(), model: model, kept: full)}

  defp kept({:error, error}, _changeset, _model), do: {:error, error}
end
