# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Page.CheckForm do
  @moduledoc """
  A check for one kind of problem a person named while reading runs (#331): one gervaz form over a
  resource with no table. It offers the rules the runs themselves show
  (`MishkaAutomation.Evals.Proposals`), a rule in the person's own words, which a judge reads, and no
  check. Saving goes through `MishkaAutomation.EvalSuite :take_check` (`:master_take_check` for a master),
  which adds it to the examples made of the suite's runs.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals
  alias MishkaAutomation.Evals.Judged
  alias MishkaAutomation.Evals.Page.CheckForm
  alias MishkaAutomationWeb.FormState

  @words "words"
  @none "none"

  mishka_gervaz do
    form do
      identity do
        name :eval_check
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      fields do
        field :pick, :choice_cards do
          options &CheckForm.picks/1

          ui do
            label fn -> dgettext("mishka_gervaz", "What catches it") end
          end
        end

        field :words, :textarea do
          max_length 300
          visible &CheckForm.words?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "The rule, as a good answer keeps it") end
            rows 2

            placeholder fn ->
              dgettext("mishka_gervaz", "It says nothing the page does not say")
            end

            description &CheckForm.words_text/1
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
      accept [:suite_id, :site_id, :problem, :pick, :words]
      manual CheckForm.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :suite_id, :uuid, allow_nil?: false, public?: true
    attribute :site_id, :uuid, public?: true
    attribute :problem, :string, allow_nil?: false, public?: true
    attribute :pick, :string, public?: true
    attribute :words, :string, public?: true, constraints: [max_length: 300]
  end

  @doc "What the form starts with for the kind of problem `proposal` of `suite`."
  @spec defaults(map(), struct()) :: map()
  def defaults(proposal, suite) do
    %{
      suite_id: suite.id,
      site_id: suite.site_id,
      problem: proposal.problem,
      offered: proposal.checks,
      names: Map.get(proposal, :names, %{}),
      pick: if(proposal.checks == [], do: @words, else: "0")
    }
  end

  @doc "What the person called wrong, beside the box for its opposite: no rule is guessed from it."
  @spec words_text(map()) :: String.t()
  def words_text(state),
    do:
      dgettext(
        "mishka_gervaz",
        "You called this wrong: \"{$problem}\". Write what a good answer does instead.",
        problem: state.defaults[:problem] || ""
      )

  @doc "The rules the runs show, a rule in one's own words, and none."
  @spec picks(map()) :: [keyword()]
  def picks(state) do
    offered = state.defaults[:offered] || []

    rules =
      for {said, index} <- offered |> Evals.checks() |> Enum.with_index(),
          do: [
            value: to_string(index),
            label: said.expects,
            description: shown(Enum.at(offered, index), state.defaults[:names] || %{})
          ]

    rules ++ words() ++ [[value: @none, label: dgettext("mishka_gervaz", "No check for it")]]
  end

  # The step it reads, since two steps may have a field of one name.
  defp shown(%{"options" => %{"path" => "steps." <> path}}, names) do
    [id | _field] = String.split(path, ".")

    dgettext(
      "mishka_gervaz",
      "In {$step}. Every good run you read keeps it, and none with this problem does.",
      step: names[id] || id
    )
  end

  defp shown(_check, _names), do: nil

  defp words do
    case Judged.installed?() do
      true ->
        [
          [
            value: @words,
            label: dgettext("mishka_gervaz", "A rule in my own words"),
            description:
              dgettext(
                "mishka_gervaz",
                "A judge reads it, another model than the writer. It only warns until it agreed with enough of your marked answers."
              )
          ]
        ]

      false ->
        []
    end
  end

  @doc "Whether the rule is written in words."
  @spec words?(map()) :: boolean()
  def words?(state),
    do: to_string(FormState.value(state, :pick, state.defaults[:pick] || @words)) == @words
end

defmodule MishkaAutomation.Evals.Page.CheckForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Evals.Page.CheckForm` through `MishkaAutomation.EvalSuite :take_check`, as the
  person on the page. The offered rules are worked out again from the runs, so the browser names one and
  never writes one.
  """

  use Ash.Resource.ManualCreate
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.Evals.{Judged, Proposals}
  alias MishkaAutomation.EvalSuite

  @fields ~w(suite_id site_id problem pick words)a

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    values = Map.new(@fields, &{&1, Changeset.get_attribute(changeset, &1)})
    opts = [actor: actor, tenant: actor.site_id || values.site_id]

    with {:ok, suite} <- Ash.get(EvalSuite, values.suite_id, opts),
         {:ok, check} <- check(values, suite),
         {:ok, _suite} <- take(suite, values.problem, check, actor) do
      {:ok, struct(changeset.resource, Map.put(values, :id, Ash.UUID.generate()))}
    end
  end

  defp check(%{pick: "none"}, _suite), do: {:ok, nil}

  defp check(%{pick: "words", words: words, problem: problem}, _suite) do
    rule = String.trim(words || "")

    cond do
      rule == "" ->
        {:error, at_words(dgettext("errors", "Write the rule."))}

      Judged.same?(rule, problem) ->
        {:error,
         at_words(dgettext("errors", "This says what was wrong. Write what a good answer does."))}

      true ->
        {:ok, Judged.rule(rule, problem)}
    end
  end

  defp check(%{pick: pick, problem: problem}, suite) do
    with {index, ""} <- Integer.parse(pick || ""),
         %{checks: checks} <- Enum.find(Proposals.of(suite), &(&1.problem == problem)),
         %{} = check <- Enum.at(checks, index) do
      {:ok, check}
    else
      _gone ->
        {:error,
         InvalidAttribute.exception(
           field: :pick,
           message: dgettext("errors", "The runs changed since. Open it again.")
         )}
    end
  end

  defp at_words(sentence), do: InvalidAttribute.exception(field: :words, message: sentence)

  defp take(suite, problem, check, actor) do
    {action, tenant} =
      if(actor.site_id, do: {:take_check, actor.site_id}, else: {:master_take_check, nil})

    suite
    |> Ash.Resource.put_metadata(:tenant, tenant)
    |> Changeset.for_update(action, %{problem: problem, check: check},
      actor: actor,
      tenant: tenant
    )
    |> Ash.update()
  end
end
