# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Page.SettingsForm do
  @moduledoc """
  The Settings tab of an eval suite's page (#242, #329, design board Suite): its name, what it
  proves, its bar (the share of cases that must pass), what a failure stops, when it runs by
  itself, after how many changes of what it tests, how often each case is tried, what one run may cost,
  and whether it reads as the person saving. What a
  failure can stop and what its changes are called come from its subject
  (`MishkaAutomation.Evals.Subject`, `stops` and `changes`): a subject that counts no change has no
  field for it, and a suite a person made only warns. A workflow's suite has its workflow's name,
  so it asks for none. Saved through
  `MishkaAutomation.EvalSuite :configure` (`:master_configure` for a master), as the person on the
  page.

  The page opens it with the suite's `suite_id`, `site_id`, `subject`, `kind` and settings in its `defaults`; the
  answer is the suite, its `kept`.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource, AshLua.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.Page.SettingsForm
  alias MishkaAutomation.Plugins
  alias MishkaAutomationWeb.Evals.Words

  mishka_gervaz do
    form do
      identity do
        name :eval_settings
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :settings do
          fields [
            :opened,
            :name,
            :proves,
            :bar,
            :stops,
            :runs_on,
            :after_changes,
            :tries,
            :cap,
            :read_as_me
          ]

          ui do
            columns 2
          end
        end
      end

      fields do
        field :opened, :hidden

        field :name, :text do
          required true
          max_length 80
          visible &SettingsForm.names?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Name") end
          end
        end

        field :proves, :text do
          max_length 200

          ui do
            label fn -> dgettext("mishka_gervaz", "What it proves") end
          end
        end

        field :bar, :select do
          options &SettingsForm.bar_options/0
          visible &SettingsForm.bar?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "It passes when") end
          end
        end

        field :stops, :select do
          options &SettingsForm.stops_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "A failure stops") end
          end
        end

        field :runs_on, :select do
          options &SettingsForm.runs_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "It runs") end
          end
        end

        field :after_changes, :number do
          visible &SettingsForm.counts?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Run again after this many changes") end
            description &SettingsForm.changes_text/1
          end
        end

        field :tries, :select do
          options &SettingsForm.tries_options/0

          ui do
            label fn -> dgettext("mishka_gervaz", "Each case is tried") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "A model does not answer the same twice. More tries tell luck from work, and cost more."
              )
            end
          end
        end

        field :cap, :select do
          default ""
          options &SettingsForm.cap_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "One run may cost at most") end
            description &SettingsForm.cap_text/0
          end
        end

        field :read_as_me, :toggle do
          default false

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Read as me") end

            note fn ->
              dgettext(
                "mishka_gervaz",
                "Its runs find only what this person may find. Turn it on to read as you from now on."
              )
            end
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

  lua do
    name "eval_settings_form"
  end

  actions do
    defaults [:read]

    create :save do
      accept [
        :opened,
        :suite_id,
        :site_id,
        :name,
        :proves,
        :bar,
        :stops,
        :runs_on,
        :after_changes,
        :tries,
        :cap,
        :read_as_me
      ]

      manual SettingsForm.Save
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :opened, :string do
      public? true
      constraints trim?: false, max_length: 5_000
      description "What the record was when the form opened (`MishkaAutomation.Meanwhile`)."
    end

    attribute :suite_id, :uuid, allow_nil?: false, public?: true
    attribute :site_id, :uuid, public?: true

    attribute :name, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 1, max_length: 80]

    attribute :proves, :string, public?: true, constraints: [max_length: 200]
    attribute :bar, :integer, public?: true, default: 90, constraints: [min: 1, max: 100]

    attribute :stops, :atom,
      public?: true,
      default: :nothing,
      constraints: [one_of: [:nothing, :space, :publish, :level, :prompt, :everything]]

    attribute :runs_on, :atom,
      public?: true,
      default: :always,
      constraints: [one_of: [:always, :change, :hand]]

    attribute :after_changes, :integer,
      public?: true,
      default: 10,
      constraints: [min: 1, max: 10_000]

    attribute :tries, :integer, public?: true, constraints: [min: 1, max: 5]
    attribute :cap, :decimal, public?: true, constraints: [min: 0]
    attribute :read_as_me, :boolean, public?: true, default: false

    attribute :kept, :struct,
      public?: true,
      constraints: [instance_of: MishkaAutomation.EvalSuite]
  end

  @doc "The bars a suite may set: 90, 95 or 100 percent of its cases."
  @spec bar_options() :: [{String.t(), String.t()}]
  def bar_options,
    do:
      for(
        bar <- [90, 95, 100],
        do: {dgettext("mishka_gervaz", "{$bar}% of its cases pass", bar: bar), to_string(bar)}
      )

  @doc "Whether the suite has a bar to set: one whose every case must pass has none."
  @spec bar?(map()) :: boolean()
  def bar?(state), do: values(state, :stops, []) != [:everything]

  @doc "What a failure of the suite may stop: what its subject says, and nothing."
  @spec stops_options(map()) :: [{String.t(), String.t()}]
  def stops_options(state) do
    stops = if(given(state, :kind) == :made, do: [], else: values(state, :stops, []))

    for stop <- if(stops == [:everything], do: stops, else: stops ++ [:nothing]),
        do: {Words.stops(stop), to_string(stop)}
  end

  @doc "Whether the suite has a name of its own to change: a workflow's has its workflow's."
  @spec names?(map()) :: boolean()
  def names?(state), do: given(state, :kind) != :workflow

  @doc "Whether the suite's subject counts changes, so it can run again after some."
  @spec counts?(map()) :: boolean()
  def counts?(state), do: is_binary(values(state, :changes, nil))

  @doc "What counts as a change, in the subject's words."
  @spec changes_text(map()) :: String.t() | nil
  def changes_text(state) do
    case info(state) do
      %{changes: changes} when is_binary(changes) ->
        dgettext("mishka_gervaz", "It counts {$changes}.", changes: changes)

      _none ->
        nil
    end
  end

  defp given(state, key), do: Map.get(state.defaults || %{}, key)

  defp values(state, key, none) do
    case Plugins.fetch(:eval_subjects, given(state, :subject) || "") do
      {:ok, module} -> Map.get(Plugins.values(module), key)
      :error -> none
    end
  end

  defp info(state) do
    case Plugins.fetch(:eval_subjects, given(state, :subject) || "") do
      {:ok, module} -> module.info()
      :error -> %{}
    end
  end

  @doc "How often each example is tried in a run."
  @spec tries_options() :: [{String.t(), String.t()}]
  def tries_options,
    do: [
      {dgettext("mishka_gervaz", "Once"), "1"}
      | for(
          tries <- 2..5,
          do: {dgettext("mishka_gervaz", "{$n} times", n: tries), to_string(tries)}
        )
    ]

  @doc "What one run may cost: the design's sums, the one kept now when it is another, or no cap."
  @spec cap_options(map()) :: [{String.t(), String.t()}]
  def cap_options(state) do
    kept = List.wrap(given(state, :cap))

    (kept ++ ["0.5", "1", "5"])
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
    |> Enum.sort_by(&Decimal.new/1, Decimal)
    |> Enum.map(&{Words.cost(Decimal.new(&1)), &1})
    |> Kernel.++([{dgettext("mishka_gervaz", "No limit of its own"), ""}])
  end

  @doc "What happens at the cap."
  @spec cap_text() :: String.t()
  def cap_text,
    do:
      dgettext(
        "mishka_gervaz",
        "It stops when it would cost more, and says how many cases did not run."
      )

  @doc "When a suite runs by itself."
  @spec runs_options(map()) :: [{String.t(), String.t()}]
  def runs_options(state) do
    case values(state, :by_hand, false) do
      true ->
        [{dgettext("mishka_gervaz", "Only when you press it, or try a model with it"), "hand"}]

      false ->
        [
          {dgettext("mishka_gervaz", "On every change and each night"), "always"},
          {dgettext("mishka_gervaz", "On every change"), "change"},
          {dgettext("mishka_gervaz", "Only by hand, and when a change waits for it"), "hand"}
        ]
    end
  end
end

defmodule MishkaAutomation.Evals.Page.SettingsForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Evals.Page.SettingsForm` through
  `MishkaAutomation.EvalSuite :configure` (`:master_configure` for a master), as the person on
  the page.
  """

  use Ash.Resource.ManualCreate

  alias Ash.Changeset
  alias MishkaAutomation.{EvalSuite, Meanwhile, Plugins}

  @fields ~w(name proves bar stops runs_on after_changes tries cap)a

  @doc """
  What `suite` has for each field the form saves, but whom it reads as, which is only ever turned
  on. A suite that says no tries has its subject's.
  """
  @spec kept(EvalSuite.t()) :: map()
  def kept(suite) do
    suite
    |> Map.take(@fields)
    |> Map.update!(:tries, &(&1 || tries(suite.subject)))
  end

  defp tries(subject) do
    case Plugins.fetch(:eval_subjects, subject) do
      {:ok, module} -> Plugins.values(module).tries
      :error -> 1
    end
  end

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    master? = is_nil(actor.site_id)
    site_id = Changeset.get_attribute(changeset, :site_id) || actor.site_id
    typed = Map.new(@fields, &{&1, Changeset.get_attribute(changeset, &1)})
    opened = Changeset.get_attribute(changeset, :opened)
    read_as_me = Changeset.get_attribute(changeset, :read_as_me)
    tenant = if(master?, do: nil, else: site_id)

    with {:ok, suite} <-
           Ash.get(EvalSuite, Changeset.get_attribute(changeset, :suite_id),
             actor: actor,
             tenant: site_id
           ),
         {:ok, mine} <- Meanwhile.mine(opened, typed, kept(suite)),
         input = Map.put(mine, :read_as_me, read_as_me),
         {:ok, kept} <-
           suite
           |> Ash.Resource.put_metadata(:tenant, tenant)
           |> Changeset.for_update((master? && :master_configure) || :configure, input,
             actor: actor,
             tenant: tenant
           )
           |> Ash.update() do
      {:ok,
       struct(changeset.resource, %{
         id: Ash.UUID.generate(),
         suite_id: suite.id,
         site_id: site_id,
         kept: kept
       })}
    end
  end
end
