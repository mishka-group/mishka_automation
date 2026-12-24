# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Learning.Effect do
  @moduledoc """
  What an active lesson changed (#338), as counts and never as a proof: of the answers people gave
  on the step it came from, how many were approved the first time, in the 30 days before it was
  active and since.

  An answer counts once a run, the first a person gave on that step's card (`visit` 1); a sandbox
  try's, an eval's and one that ended with nobody's answer count for nothing. A lesson that reaches
  further than its step is still measured there, where it was needed.

  `verdict/1` says what the counts allow:

    * `:early`: under ten answers on either side, too few to say anything;
    * `:less`: a smaller part was approved since, so a person is asked whether to retire it;
    * `:told`: the two counts stand beside each other, whatever else changed too.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Wait

  @enough 10
  @before 30

  @typedoc "The answers on a lesson's step before and since it was active: approved the first time, of all."
  @type t :: %{
          before: {non_neg_integer(), non_neg_integer()},
          since: {non_neg_integer(), non_neg_integer()}
        }

  @doc "How many answers each side needs before anything is said."
  @spec enough() :: pos_integer()
  def enough, do: @enough

  @doc """
  The counts of each of `lessons` (of one site, active, with what they are about), by its id. One read
  for them all; a lesson of a step nobody answers a card of is not there.
  """
  @spec of([map()], String.t()) :: %{optional(String.t()) => t()}
  def of(lessons, site_id) do
    lessons
    |> Enum.filter(&(&1.about_ask_id && &1.about_workflow_id && &1.active_since))
    |> Enum.with_index()
    |> counted(site_id)
  end

  defp counted([], _site_id), do: %{}

  defp counted(lessons, site_id) do
    counts =
      Ash.aggregate!(Wait, Enum.flat_map(lessons, &counts/1), tenant: site_id, authorize?: false)

    Map.new(lessons, fn {lesson, n} ->
      count = &Map.fetch!(counts, name(&1, n))

      {lesson.id,
       %{
         before: {count.(:good_before), count.(:before)},
         since: {count.(:good_since), count.(:since)}
       }}
    end)
  end

  defp counts({lesson, n}) do
    before = DateTime.add(lesson.active_since, -@before, :day)

    answers =
      Ash.Query.filter(
        Wait,
        step_id == ^lesson.about_ask_id and visit == 1 and state == :answered and
          not is_nil(answered_by_id) and answer_kind in [:approved, :rejected, :changes] and
          run.workflow_id == ^lesson.about_workflow_id and not run.sandbox
      )

    before =
      Ash.Query.filter(answers, answered_at > ^before and answered_at <= ^lesson.active_since)

    since = Ash.Query.filter(answers, answered_at > ^lesson.active_since)

    [
      {name(:before, n), :count, query: before},
      {name(:good_before, n), :count, query: Ash.Query.filter(before, answer_kind == :approved)},
      {name(:since, n), :count, query: since},
      {name(:good_since, n), :count, query: Ash.Query.filter(since, answer_kind == :approved)}
    ]
  end

  # A page of lessons is short, so these are few atoms, the same ones on every page.
  defp name(side, n) when n < 100, do: :"#{side}_#{n}"

  @doc """
  What `effect` allows to be said, see the moduledoc.

      iex> MishkaAutomation.Learning.Effect.verdict(%{before: {7, 10}, since: {9, 10}})
      :told
      iex> MishkaAutomation.Learning.Effect.verdict(%{before: {7, 10}, since: {6, 10}})
      :less
      iex> MishkaAutomation.Learning.Effect.verdict(%{before: {7, 10}, since: {9, 9}})
      :early
      iex> MishkaAutomation.Learning.Effect.verdict(nil)
      :early
  """
  @spec verdict(t() | nil) :: :early | :less | :told
  def verdict(%{before: {good_before, before}, since: {good_since, since}})
      when before >= @enough and since >= @enough,
      do: if(good_since * before < good_before * since, do: :less, else: :told)

  def verdict(_few), do: :early

  @doc "The effect in one sentence, with no percent and no claim."
  @spec sentence(t() | nil) :: String.t()
  def sentence(effect) do
    case verdict(effect) do
      :early ->
        gettext("Too early to say.")

      _counted ->
        %{before: {good_before, before}, since: {good_since, since}} = effect

        gettext(
          "{$good_since} of {$since} approved the first time since, {$good_before} of {$before} before. Other things changed too.",
          good_since: good_since,
          since: since,
          good_before: good_before,
          before: before
        )
    end
  end

  @doc "The effect in a few words, for a row."
  @spec short(t() | nil) :: String.t()
  def short(effect) do
    case verdict(effect) do
      :early -> gettext("Too early to say")
      :less -> gettext("Retire it?")
      :told -> first_time(effect.since)
    end
  end

  defp first_time({good, all}),
    do: gettext("{$good} of {$all} the first time", good: good, all: all)
end
