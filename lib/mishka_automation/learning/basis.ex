# SPDX-FileCopyrightText: 2027 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Learning.Basis do
  @moduledoc """
  What lessons rest on, as a page reads it (#423), both ways:

    * `of_findings/2`: the lesson each of some findings led to, and `findings/3` the findings of one lesson;
    * `proposed/2`: who wrote one lesson, and why;
    * `evidence/3`: what one lesson rests on, with the run, the task and the check of each;
    * `reviews/3`: each time the lesson writer was asked or would have been, and what came of it.

  Everything is read as the person: the lesson of a finding they may not read is not there, and a row names a run
  by its id and its number, whose words the run's own page tells to who may open it. A master on All sites reads
  those of every site, each with its `site_id`, in as many queries as on one site.
  """

  import Ash.Expr, only: [expr: 1]

  require Ash.Query

  alias MishkaAutomation.{Finding, KnowledgeNote, LessonEvidence, LessonReview, People, Scope}
  alias MishkaAutomation.Learning.Lessons

  @typedoc "The lesson a finding led to. `tab` is where the Lessons tab has it, nil for a dismissed one."
  @type lesson :: %{
          id: String.t(),
          site_id: String.t(),
          title: String.t(),
          tab: Lessons.tab() | nil
        }

  @typedoc "What the reviews are kept to; nil or not there keeps them to nothing."
  @type kept :: %{
          optional(:run_id) => String.t() | nil,
          optional(:step_id) => String.t() | nil,
          optional(:task_id) => String.t() | nil,
          optional(:note_id) => String.t() | nil,
          optional(:workflow_id) => String.t() | nil,
          optional(:state) => atom() | nil,
          optional(:q) => String.t() | nil
        }

  @typedoc "Who wrote a lesson: the lesson writer's model, a person, an agent of a person, a run, or nobody: the words of a check or a refusal."
  @type writer ::
          {:model, String.t()} | {:person, String.t()} | {:agent, String.t()} | :run | :site

  @doc "The lessons `findings`, read with `lesson_id`, led to, by the finding's id. One read, none when none led to one."
  @spec of_findings([map()], map() | nil) :: %{String.t() => lesson()}
  def of_findings(findings, actor) do
    lessons =
      findings
      |> Enum.map(& &1.lesson_id)
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()
      |> lessons(actor)

    for %{id: id, lesson_id: lesson_id} <- findings,
        is_map_key(lessons, lesson_id),
        into: %{},
        do: {id, lessons[lesson_id]}
  end

  @doc "The lessons `ids`, by id, of those `actor` may read. One read, none for no id."
  @spec lessons([String.t()], map() | nil) :: %{String.t() => lesson()}
  def lessons([], _actor), do: %{}
  def lessons(ids, actor), do: if(Lessons.may_read?(actor), do: of_ids(ids, actor), else: %{})

  defp of_ids(ids, actor) do
    KnowledgeNote
    |> read(actor)
    |> Ash.Query.filter(id in ^ids and kind == :lesson)
    |> Ash.Query.select([:id, :site_id, :title, :state])
    |> Ash.Query.calculate(:waits, :boolean, expr(exists(share_requests, state == :open)))
    |> Ash.read!()
    |> Map.new(&{&1.id, &1 |> Map.take([:id, :site_id, :title]) |> Map.put(:tab, tab(&1))})
  end

  # A master reads every site's, as the policies let them; no other person reads without their site.
  defp read(of, %{site_id: nil} = master) do
    true = Scope.master?(master)
    Ash.Query.for_read(of, :engine_read, %{}, authorize?: false)
  end

  defp read(of, %{site_id: site_id} = actor),
    do: Ash.Query.for_read(of, :read, %{}, actor: actor, tenant: site_id)

  defp tab(%{state: :fresh}), do: :active
  defp tab(%{state: :old}), do: :retired

  defp tab(%{calculations: %{waits: true}}), do: :proposed
  defp tab(_dismissed), do: nil

  @doc "The findings the lesson `id` of `site_id` rests on, the newest first, a page of them (`limit`, `offset`)."
  @spec findings(%{id: String.t(), site_id: String.t()}, map(), keyword()) :: Ash.Page.Offset.t()
  def findings(%{id: id, site_id: site_id}, actor, page) do
    Finding
    |> Ash.Query.for_read(Scope.action(actor, :rows), %{seen: :any}, Scope.opts(actor, site_id))
    |> Ash.Query.filter(site_id == ^site_id and evidence.note_id == ^id)
    |> Ash.read!(page: page)
  end

  @doc "Who wrote the lesson `id` of `site_id`, and why the lesson writer thought it worth one. Two reads."
  @spec proposed(%{id: String.t(), site_id: String.t()}, map()) :: %{
          writer: writer(),
          why: String.t() | nil
        }
  def proposed(%{id: id, site_id: site_id}, actor) do
    note =
      KnowledgeNote
      |> Ash.Query.for_read(:read, %{}, actor: actor, tenant: site_id)
      |> Ash.Query.filter(id == ^id)
      |> Ash.Query.select([
        :id,
        :site_id,
        :writer_model,
        :added_by_id,
        :added_by_agent,
        :added_in_run_id
      ])
      |> Ash.Query.load(added_by: [:name, :email])
      |> Ash.read_one!()

    review =
      LessonReview
      |> Ash.Query.for_read(:read, %{}, actor: actor, tenant: site_id)
      |> Ash.Query.filter(note_id == ^id and came in [:new, :replaces])
      |> Ash.Query.sort(inserted_at: :desc)
      |> Ash.Query.limit(1)
      |> Ash.read_one!()

    %{writer: writer(note, review, actor), why: review && review.why}
  end

  defp writer(%{writer_model: "" <> model}, _review, _actor), do: {:model, model}
  # The lesson writer was due and no model answered.
  defp writer(_note, %LessonReview{}, _actor), do: :site

  defp writer(%{added_by_id: "" <> _id} = note, nil, actor) do
    [name] = People.names([note], :added_by, actor)
    {if(note.added_by_agent, do: :agent, else: :person), name}
  end

  defp writer(%{added_in_run_id: "" <> _id}, nil, _actor), do: :run
  defp writer(_site, nil, _actor), do: :site

  @doc "What the lesson `id` of `site_id` rests on, the newest first, a page of it (`limit`, `offset`, `count`)."
  @spec evidence(%{id: String.t(), site_id: String.t()}, map(), keyword()) :: Ash.Page.Offset.t()
  def evidence(%{id: id, site_id: site_id}, actor, page) do
    LessonEvidence
    |> Ash.Query.for_read(:read, %{}, actor: actor, tenant: site_id)
    |> Ash.Query.filter(note_id == ^id)
    |> Ash.Query.sort(inserted_at: :desc, id: :desc)
    |> Ash.Query.load(run: [:number], task: [:title, :number])
    |> Ash.read!(page: Keyword.put_new(page, :offset, 0))
  end

  @doc "Each time the lesson writer was asked or would have been, the newest first, kept to `kept`, a page of them."
  @spec reviews(kept(), map(), keyword()) :: Ash.Page.Offset.t()
  def reviews(kept, actor, page) do
    LessonReview
    |> Ash.Query.for_read(
      Scope.action(actor, :rows),
      Map.reject(kept, fn {_name, value} -> is_nil(value) end),
      Scope.opts(actor, actor.site_id)
    )
    |> Ash.read!(page: page)
  end
end
