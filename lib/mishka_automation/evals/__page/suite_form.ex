# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Page.SuiteForm do
  @moduledoc """
  "New suite" on the Evals page (#329, design board Evals) as mishka_gervaz declares it: what it
  proves, where its first examples come from, and when it runs. Saved through
  `MishkaAutomation.EvalSuite :make` (`:master_make` for a master on All sites, who picks the site
  here).

  What it may test are the installed subjects a person writes examples for
  (`MishkaAutomation.Evals.Subject`, `case_form`) and may change, one card each, so an extension's
  subject is offered with no line here. One whose suites are of one thing asks which
  (`c:MishkaAutomation.Evals.Subject.things/2`): a tool or a skill, a prompt. What the page cannot do yet is
  shown and cannot be picked, each with what it waits for: a suite of a bot, and who is told. A workflow has
  its own.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  import MishkaAutomationWeb.NextGervaz, only: [only_opens: 0]

  require Ash.Query

  alias MishkaAutomation.Evals.Page.{SettingsForm, SuiteForm}
  alias MishkaAutomation.Helpers.SiteField
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Resources.Checks.EvalReach
  alias MishkaAutomationWeb.{FormState, Pickers}

  mishka_gervaz do
    form do
      identity do
        name :eval_new_suite
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      layout do
        mode :tabs
        navigation :free

        step :proves do
          groups [:proves]

          ui do
            label fn -> dgettext("mishka_gervaz", "What it proves") end
          end
        end

        step :cases do
          groups [:cases]

          ui do
            label fn -> dgettext("mishka_gervaz", "Cases") end
          end
        end

        step :when do
          groups [:when]

          ui do
            label fn -> dgettext("mishka_gervaz", "When and how") end
          end
        end
      end

      groups do
        group :proves do
          fields [:site_id, :name, :proves, :subject, :tests]
        end

        group :cases do
          fields [:from, :copy_of, :private]
        end

        group :when do
          fields [:bar, :stops, :runs_on, :tell, :cap]

          ui do
            columns 2
          end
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

        field :name, :text do
          required true
          max_length 50

          ui do
            label fn -> dgettext("mishka_gervaz", "Name") end
            placeholder fn -> dgettext("mishka_gervaz", "Refund answers") end
          end
        end

        field :proves, :textarea do
          required true
          max_length 160

          ui do
            label fn -> dgettext("mishka_gervaz", "What it proves, in one sentence") end
            rows 2

            placeholder fn ->
              dgettext(
                "mishka_gervaz",
                "An answer about money back links the policy and promises nothing."
              )
            end
          end
        end

        field :subject, :choice_cards do
          required true
          options &SuiteForm.subject_options/1
          only_opens()

          ui do
            label fn -> dgettext("mishka_gervaz", "Which part does it test?") end
          end
        end

        field :tests, :select do
          required true
          mode :search
          page_size 15
          options &SuiteForm.thing_options/1
          visible &SuiteForm.things?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Which one?") end
            placeholder fn -> dgettext("mishka_gervaz", "Search by name") end

            empty_text fn ->
              dgettext(
                "mishka_gervaz",
                "This site has nothing of this kind yet that a suite could test."
              )
            end

            no_match_text fn ->
              dgettext("mishka_gervaz", "Nothing on this site has this name.")
            end
          end
        end

        field :from, :choice_cards do
          default "empty"
          options &SuiteForm.from_options/0
          only_opens()

          ui do
            label fn -> dgettext("mishka_gervaz", "Where do the first cases come from?") end

            description &SuiteForm.from_text/1
          end
        end

        field :copy_of, :relation do
          required true
          resource MishkaAutomation.EvalSuite
          display_field &SuiteForm.copied_label/1
          search_field :name
          mode :search
          load_action :everywhere
          depends_on :site_id
          load &SuiteForm.copied/2
          visible &SuiteForm.copies?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Suite to copy") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the suites by name") end

            empty_text fn ->
              dgettext("mishka_gervaz", "No suite of this part has a case to copy.")
            end
          end
        end

        field :private, :toggle do
          readonly true

          ui do
            label fn ->
              dgettext("mishka_gervaz", "Take private details out of the cases")
            end

            note fn ->
              dgettext(
                "mishka_gervaz",
                "A case made from a run always has them taken out. A case you write holds what you write."
              )
            end
          end
        end

        field :bar, :select do
          default "95"
          options &SuiteForm.bar_options/0

          ui do
            label fn -> dgettext("mishka_gervaz", "It passes when") end
          end
        end

        field :stops, :select do
          default "nothing"
          readonly true
          options &SuiteForm.stops_options/0

          ui do
            label fn -> dgettext("mishka_gervaz", "A failure stops") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "A new suite warns only. The suite of the part itself is what can stop something."
              )
            end
          end
        end

        field :runs_on, :select do
          default "always"
          options &SettingsForm.runs_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "It runs") end
          end
        end

        field :tell, :text do
          readonly true

          ui do
            label fn -> dgettext("mishka_gervaz", "Tell about a failure") end
            placeholder fn -> dgettext("mishka_gervaz", "Nobody yet") end

            description fn ->
              dgettext("mishka_gervaz", "Comes with the messages of a run that got worse.")
            end
          end
        end

        field :cap, :select do
          default "0.5"
          options &SettingsForm.cap_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "One run may cost at most") end
            description &SettingsForm.cap_text/0
          end
        end
      end

      submit do
        create do
          label fn -> dgettext("mishka_gervaz", "Create the suite") end
          loading_label fn -> dgettext("mishka_gervaz", "Creating…") end
        end
      end

      presentation do
        debounce 300
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :save do
      description "Makes the suite the form says through `EvalSuite :make`, as the person."
      accept [:site_id, :name, :proves, :subject, :tests, :from, :copy_of, :bar, :runs_on, :cap]
      manual __MODULE__.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :site_id, :uuid, public?: true

    attribute :name, :string,
      public?: true,
      allow_nil?: false,
      constraints: [max_length: 50]

    attribute :proves, :string,
      public?: true,
      allow_nil?: false,
      constraints: [max_length: 160]

    attribute :subject, :string, public?: true, allow_nil?: false
    attribute :tests, :string, public?: true, constraints: [max_length: 400]
    attribute :from, :atom, public?: true, default: :empty, constraints: [one_of: [:empty, :copy]]
    attribute :copy_of, :uuid, public?: true
    attribute :private, :boolean, public?: true, default: false
    attribute :bar, :integer, public?: true, default: 95, constraints: [min: 1, max: 100]
    attribute :stops, :atom, public?: true, default: :nothing

    attribute :runs_on, :atom,
      public?: true,
      default: :always,
      constraints: [one_of: [:always, :change, :hand]]

    attribute :tell, :string, public?: true
    attribute :cap, :decimal, public?: true, default: Decimal.new("0.5"), constraints: [min: 0]
    attribute :kept, :term, public?: true
  end

  @doc """
  The subjects `actor` may make a suite of: the installed ones with a form for an example, that
  they may change. A subject of single workflows is none: each workflow has its own suite.
  """
  @spec subjects(map() | nil) :: [module()]
  def subjects(actor) do
    may = EvalReach.subjects(actor, true)

    for module <- Plugins.all(:eval_subjects),
        values = Plugins.values(module),
        values.case_form != nil and values.key in may,
        not function_exported?(module, :step_types, 0),
        do: module
  end

  @doc "One card for each of them, then the ones that wait for a later step of Evals."
  @spec subject_options(map()) :: [keyword()]
  def subject_options(state) do
    offered =
      for module <- subjects(Map.get(state, :current_user)) do
        info = module.info()
        [value: Plugins.key(module), label: info.label, description: info.summary]
      end

    offered ++
      [
        [
          value: "workflow",
          label: dgettext("mishka_gervaz", "A workflow"),
          description:
            dgettext("mishka_gervaz", "Not needed: each one with an AI step has its own."),
          disabled: true
        ],
        [
          value: "bot",
          label: dgettext("mishka_gervaz", "A bot"),
          description: dgettext("mishka_gervaz", "Comes with the bots."),
          disabled: true
        ]
      ]
  end

  @doc "Whether a suite of the picked subject is of one of its things."
  @spec things?(map()) :: boolean()
  def things?(state), do: with_things(FormState.value(state, :subject, nil)) != nil

  defp with_things(key) do
    with true <- is_binary(key),
         {:ok, module} <- Plugins.fetch(:eval_subjects, key),
         true <- function_exported?(module, :things, 2),
         do: module,
         else: (_none -> nil)
  end

  @doc "The things of the picked subject on the form's site, those the page read as it opened the form first."
  @spec thing_options(map()) :: [{String.t(), String.t()}]
  def thing_options(state) do
    subject = FormState.value(state, :subject, nil)

    case (Map.get(state, :defaults) || %{})[:things] do
      %{^subject => things} ->
        things

      _another_site ->
        read_things(with_things(subject), Pickers.site_id(state), state.current_user)
    end
  end

  @doc "The things of every subject `actor` may make a suite of on their own site, for the form's `defaults`."
  @spec things(map()) :: %{optional(String.t()) => [{String.t(), String.t()}]}
  def things(%{site_id: nil}), do: %{}

  def things(%{site_id: site_id} = actor) do
    for module <- subjects(actor),
        function_exported?(module, :things, 2),
        into: %{},
        do: {Plugins.key(module), read_things(module, site_id, actor)}
  end

  defp read_things(module, site_id, actor) when module != nil and is_binary(site_id),
    do: for(thing <- module.things(site_id, actor), do: {thing.label, thing.value})

  defp read_things(_module, _no_site, _actor), do: []

  @doc "Where the first examples come from."
  @spec from_options() :: [keyword()]
  def from_options do
    [
      [
        value: "empty",
        label: dgettext("mishka_gervaz", "Start empty"),
        description: dgettext("mishka_gervaz", "You add cases by hand on its page.")
      ],
      [
        value: "copy",
        label: dgettext("mishka_gervaz", "Copy another suite"),
        description: dgettext("mishka_gervaz", "Its cases come along and you change them.")
      ]
    ]
  end

  @doc "What an empty suite means, while it starts empty."
  @spec from_text(map()) :: String.t() | nil
  def from_text(state) do
    case copies?(state) do
      true ->
        nil

      false ->
        dgettext(
          "mishka_gervaz",
          "An empty suite passes nothing and stops nothing. Add at least 10 cases before you trust what it says."
        )
    end
  end

  @doc "Whether it takes the examples of another suite."
  @spec copies?(map()) :: boolean()
  def copies?(state), do: to_string(FormState.value(state, :from, "empty")) == "copy"

  @doc "The suites with an example of the picked subject on the form's site, that the person may read."
  @spec copied(Ash.Query.t(), map()) :: Ash.Query.t()
  def copied(query, state) do
    subject = FormState.value(state, :subject, nil)
    may = EvalReach.subjects(Map.get(state, :current_user))

    query
    |> Ash.Query.filter(
      site_id == ^Pickers.site_id(state) and kind != :workflow and subject == ^subject and
        subject in ^may and exists(cases, true)
    )
    |> Ash.Query.load(:cases_count)
    |> Ash.Query.sort(name: :asc)
  end

  @doc "A suite as the picker names it, with how many examples come along."
  @spec copied_label(map()) :: String.t()
  def copied_label(%{cases_count: count} = suite) when is_integer(count),
    do:
      dgettext(
        "mishka_gervaz",
        ".input {$count :number}\n.match $count\none {{{$name} · 1 case}}\n* {{{$name} · {$count} cases}}",
        name: suite.name,
        count: count
      )

  def copied_label(suite), do: suite.name

  @doc "The share of its examples that must pass, as the design offers it."
  @spec bar_options() :: [{String.t(), String.t()}]
  def bar_options,
    do: [
      {dgettext("mishka_gervaz", "90% of the cases pass"), "90"},
      {dgettext("mishka_gervaz", "95% of the cases pass"), "95"},
      {dgettext("mishka_gervaz", "Every case passes"), "100"}
    ]

  @doc "What its failure stops: nothing."
  @spec stops_options() :: [{String.t(), String.t()}]
  def stops_options, do: [{MishkaAutomationWeb.Evals.Words.stops(:nothing), "nothing"}]
end

defmodule MishkaAutomation.Evals.Page.SuiteForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Evals.Page.SuiteForm` through `MishkaAutomation.EvalSuite :make`
  (`:master_make` for a master on All sites), as the person on the page.
  """

  use Ash.Resource.ManualCreate

  alias Ash.Changeset
  alias MishkaAutomation.{EvalSuite, Scope}

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    site_id = Changeset.get_attribute(changeset, :site_id) || actor.site_id

    input =
      Map.new(
        ~w(name proves subject tests bar runs_on)a,
        &{&1, Changeset.get_attribute(changeset, &1)}
      )

    copy_of = if(Changeset.get_attribute(changeset, :from) == :copy, do: copied(changeset))

    with {:ok, suite} <-
           Scope.create(EvalSuite, :make, Map.put(input, :copy_of, copy_of), actor, site_id) do
      {:ok, struct(changeset.resource, %{id: suite.id, site_id: suite.site_id, kept: suite})}
    end
  end

  defp copied(changeset), do: Changeset.get_attribute(changeset, :copy_of)
end
