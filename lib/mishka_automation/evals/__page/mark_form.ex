# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Page.MarkForm do
  @moduledoc """
  What a person says of a run they read ("Read your runs", #331): one gervaz form over a resource with no
  table. It is good or not good; what it starts with, already without private details, to change before
  it is kept; for a not good one what was wrong, one of the kinds named before or a new one; for a good
  one what makes it good, and the checks of the suite it passes, to tick. No kind is picked before the person
  does, so a quick press never files a problem under another one's name.

  The page opens it with `defaults/2`. Saving goes through `MishkaAutomation.EvalCandidate :keep`
  (`:master_keep` for a master) as the person, and the saved record carries the read run in `kept`.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals
  alias MishkaAutomation.Evals.{Candidates, OfRun, Proposals}
  alias MishkaAutomation.Evals.Check.Read
  alias MishkaAutomation.Evals.Page.MarkForm
  alias MishkaAutomation.Helpers.RunStart
  alias MishkaAutomationWeb.FieldTypes.RunInput
  alias MishkaAutomationWeb.FormState

  @new "__new"

  mishka_gervaz do
    form do
      identity do
        name :eval_mark
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :mark do
          fields [:mark, :kind, :problem, :reason, :checks, :input]
        end
      end

      fields do
        field :mark, :segmented do
          options &MarkForm.marks/0

          ui do
            label fn -> dgettext("mishka_gervaz", "This run is") end
          end
        end

        field :kind, :choice_cards do
          options &MarkForm.kinds/1
          visible &MarkForm.kinds?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "What was wrong") end
          end
        end

        field :problem, :text do
          max_length 120
          visible &MarkForm.new?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "What was wrong, in a few words") end
            placeholder fn -> dgettext("mishka_gervaz", "The title is too long") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Use the same words for the same problem: each kind can become a check."
              )
            end
          end
        end

        field :reason, :text do
          max_length 2000
          visible &MarkForm.good?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "What makes this a good answer?") end
            placeholder fn -> dgettext("mishka_gervaz", "It says only what the page says") end
          end
        end

        field :checks, :multi_select do
          options &MarkForm.checks/1
          visible &MarkForm.checks?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Checks it passes") end

            description fn ->
              dgettext("mishka_gervaz", "Tick what a good answer here must always have.")
            end
          end
        end

        field :input, RunInput do
          options &RunInput.rows/1

          ui do
            label fn -> dgettext("mishka_gervaz", "What it starts with") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Private details were written over by rules. Take out what they missed."
              )
            end
          end
        end
      end

      hooks do
        before_save fn %{"form" => values} = params, state ->
          Map.put(params, "form", RunStart.unchanged(values, state.defaults))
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
      accept [:candidate_id, :site_id, :mark, :kind, :problem, :reason, :checks, :input]
      manual MarkForm.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :candidate_id, :uuid, allow_nil?: false, public?: true
    attribute :site_id, :uuid, public?: true

    attribute :mark, :atom,
      public?: true,
      default: :good,
      constraints: [one_of: [:good, :not_good]]

    attribute :kind, :string, public?: true, constraints: [max_length: 120]
    attribute :problem, :string, public?: true, constraints: [max_length: 120]
    attribute :reason, :string, public?: true, constraints: [max_length: 2000]
    attribute :checks, {:array, :string}, public?: true, default: []
    attribute :input, :map, public?: true, default: %{}

    attribute :kept, :struct,
      public?: true,
      constraints: [instance_of: MishkaAutomation.EvalCandidate]
  end

  @doc """
  What the form starts with for the run `read` (`MishkaAutomation.Evals.OfRun.read/1`) of `suite`, as
  `mark`: the words of its card are filled in, never asked again. Two reads: the kinds named so far
  and the checks of the suite.
  """
  @spec defaults(OfRun.t(), struct(), atom()) :: map()
  def defaults(read, suite, mark) do
    start = read.input["start"]
    kinds = Candidates.kinds(suite)

    %{
      candidate_id: read.candidate.id,
      site_id: suite.site_id,
      mark: to_string(mark),
      kinds: kinds,
      kind: if(kinds == [] or read.said, do: @new),
      problem: read.said && Read.short(read.said),
      reason: if(mark == :good, do: read.said),
      offered: Proposals.passed(suite, read.data),
      checks: [],
      input_given: start,
      input_rows:
        for(
          {name, value} <- Enum.sort(start),
          do: %{name: name, kind: lines(value), placeholder: ""}
        ),
      input: Map.new(start, fn {name, value} -> {name, RunStart.boxed(value)} end)
    }
  end

  defp lines(value) when is_binary(value),
    do: if(String.length(value) > 120 or String.contains?(value, "\n"), do: :lines)

  defp lines(_short), do: nil

  @doc "Good or not good."
  @spec marks() :: [{String.t(), String.t()}]
  def marks,
    do: [
      {dgettext("mishka_gervaz", "Good"), "good"},
      {dgettext("mishka_gervaz", "Not good"), "not_good"}
    ]

  @doc "Whether the run is said to be good."
  @spec good?(map()) :: boolean()
  def good?(state),
    do: to_string(FormState.value(state, :mark, state.defaults[:mark] || "good")) == "good"

  @doc "The kinds of problem named so far, and a new one."
  @spec kinds(map()) :: [keyword()]
  def kinds(state) do
    for(kind <- state.defaults[:kinds] || [], do: [value: kind, label: kind]) ++
      [[value: @new, label: dgettext("mishka_gervaz", "Something else")]]
  end

  @doc "Whether a kind is picked from those named before."
  @spec kinds?(map()) :: boolean()
  def kinds?(state), do: not good?(state) and (state.defaults[:kinds] || []) != []

  @doc "Whether a new kind of problem is typed."
  @spec new?(map()) :: boolean()
  def new?(state),
    do:
      not good?(state) and
        to_string(FormState.value(state, :kind, state.defaults[:kind])) == @new

  @doc "The checks a good run may bring, each with the sentence of what it asks."
  @spec checks(map()) :: [keyword()]
  def checks(state) do
    offered = state.defaults[:offered] || []

    for {said, index} <- offered |> Evals.checks() |> Enum.with_index(),
        do: [value: to_string(index), label: said.expects]
  end

  @doc "Whether there is a check to tick."
  @spec checks?(map()) :: boolean()
  def checks?(state), do: good?(state) and (state.defaults[:offered] || []) != []

  @doc "The word of the choice \"Something else\"."
  @spec new() :: String.t()
  def new, do: @new
end

defmodule MishkaAutomation.Evals.Page.MarkForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Evals.Page.MarkForm` through `MishkaAutomation.EvalCandidate :keep`
  (`:master_keep` for a master), as the person on the page. The ticked checks are read again from the
  run, so a tick can only take one that was offered.
  """

  use Ash.Resource.ManualCreate
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.{EvalCandidate, EvalSuite}
  alias MishkaAutomation.Evals.{Candidates, OfRun, Proposals}
  alias MishkaAutomation.Evals.Page.MarkForm

  @fields ~w(candidate_id site_id mark kind problem reason checks input)a

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    values = Map.new(@fields, &{&1, Changeset.get_attribute(changeset, &1)})
    opts = [actor: actor, tenant: actor.site_id || values.site_id]

    with {:ok, candidate} <- Ash.get(EvalCandidate, values.candidate_id, opts),
         {:ok, suite} <- Ash.get(EvalSuite, candidate.suite_id, opts),
         :ok <- named(values, suite),
         {:ok, checks} <- ticked(values, suite, candidate),
         {:ok, kept} <- keep(candidate, values, checks, actor) do
      {:ok, struct(changeset.resource, Map.merge(values, %{id: Ash.UUID.generate(), kept: kept}))}
    end
  end

  # With kinds to pick from and none picked, the refusal stands under them.
  defp named(%{mark: :not_good, kind: kind}, suite) when kind in [nil, ""] do
    case Candidates.kinds(suite) do
      [] ->
        :ok

      _kinds ->
        {:error,
         Ash.Error.Changes.InvalidAttribute.exception(
           field: :kind,
           message: gettext("Pick what was wrong, or \"Something else\" to name it.")
         )}
    end
  end

  defp named(_values, _suite), do: :ok

  defp ticked(%{mark: :good, checks: [_first | _rest] = ticked}, suite, candidate) do
    with {:ok, read} <- OfRun.read(candidate) do
      offered = Proposals.passed(suite, read.data)
      {:ok, for(index <- ticked, {at, ""} <- [Integer.parse(index)], do: Enum.at(offered, at))}
    end
  end

  defp ticked(_values, _suite, _candidate), do: {:ok, []}

  defp keep(candidate, values, checks, actor) do
    {action, tenant} = if(actor.site_id, do: {:keep, actor.site_id}, else: {:master_keep, nil})

    candidate
    |> Ash.Resource.put_metadata(:tenant, tenant)
    |> Changeset.for_update(
      action,
      %{
        mark: values.mark,
        problem: problem(values),
        reason: if(values.mark == :good, do: values.reason),
        checks: Enum.reject(checks, &is_nil/1),
        input: values.input || %{}
      },
      actor: actor,
      tenant: tenant
    )
    |> Ash.update()
  end

  defp problem(%{mark: :good}), do: nil

  defp problem(%{kind: kind, problem: problem}),
    do: if(kind in [nil, "", MarkForm.new()], do: problem, else: kind)
end
