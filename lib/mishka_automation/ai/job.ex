# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Job do
  @moduledoc """
  A kind of job an AI step names instead of a model (`docs/ai.md`): "Fast and cheap", "Writing",
  "Judge". A site says which of its models does each job, with what effort and what it falls back
  to, in a `MishkaAutomation.ModelJob` row; a step names only the job, so a change of model is one
  change for every step. The core's are `default`, `fast_cheap`, `writing`, `hardest`, `judge`,
  `assistant`, `what_changed` and `lesson_writer`.
  An extension adds its own on `"automation:model_jobs"` (`MishkaAutomation.Plugins`, kind
  `:model_jobs`):

      defmodule MyExtension.AI.Translate do
        use MishkaAutomation.AI.Job,
          key: "my_extension.translate",
          label: "Translating",
          summary: "turns a post into another language",
          effort: :low,
          icon: "globe",
          tone: :b
      end

  `effort` is the effort a new row starts with; `cheaper_at_warning` (off unless set) lets the
  budget gate move a step of the job to its fallback at a budget's warning line
  (`MishkaAutomation.AI.Hooks.BudgetGate`): on for `default` and `fast_cheap`, off for the
  writer, the hardest work and the judge, whose model is chosen for its quality; `differs_from`
  names another job whose model this one may never use (the judge differs from the writer: a model that grades its own work passes
  too much), held by `MishkaAutomation.ModelJob`'s validation both ways. `stands_in` names the job whose model answers when the site set this one no model, before `default`
  does (`MishkaAutomation.ModelJob.chain/1`). `icon` and `tone` are
  how the Settings page draws it (one of the design's glyphs, and `:l`, `:g`, `:b`, `:a`, `:r` or
  `:n`).

  Its one callback, `picks/1`, names the model a site's job starts with when the site has none
  set yet, from the site's models that may take a job (each `%{model_id:, price_in:, price_out:}`,
  prices in dollars for a million tokens, nil when unknown): the cheapest for "Fast and cheap",
  the dearest for "Hardest work", the second for the judge (the writer starts with the first).
  `pick/2` asks it.
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  guardedstruct do
    field :effort, atom(),
      default: :medium,
      derives: "validate(enum=Atom[low::medium::high::max])",
      doc: "The effort a new row of the job starts with."

    field :differs_from, String.t(),
      derives: "validate(optional=[string, not_empty, max_len=80])",
      doc: "The key of a job whose model this one may never use, or nil."

    field :stands_in, String.t(),
      derives: "validate(optional=[string, not_empty, max_len=80])",
      doc: "The key of the job whose model answers while this one has none, or nil for `default`."

    field :cheaper_at_warning, boolean(),
      default: false,
      derives: "validate(boolean)",
      doc: "Whether a step of the job moves to its fallback at a budget's warning line (#258)."

    field :icon, String.t(),
      default: "spark",
      derives: "validate(string, not_empty, max_len=40)",
      doc: "The design glyph the Settings page draws it with."

    field :tone, atom(),
      default: :n,
      derives: "validate(enum=Atom[l::g::b::a::r::n])",
      doc: "The design tone of its tile."

    callback :picks, [models :: [map()]], String.t() | nil,
      doc: "The `model_id` of the model it starts with, of `models`; nil for none."
  end

  @doc "The model the job kind `module` starts with, of `models` (`picks/1`)."
  @spec pick(module(), [map()]) :: String.t() | nil
  def pick(_module, []), do: nil
  def pick(module, models), do: module.picks(models)

  @doc "The first of `models`: a job that does not care."
  @spec first([map()]) :: String.t() | nil
  def first([%{model_id: id} | _rest]), do: id
  def first(_models), do: nil

  @doc "The model of `models` whose price out is the lowest (`:low`) or the highest (`:high`)."
  @spec by_price([map()], :low | :high) :: String.t() | nil
  def by_price([], _end), do: nil

  def by_price(models, end_of) do
    priced = Enum.filter(models, &match?(%Decimal{}, price(&1)))

    case {priced, end_of} do
      {[], _end} -> first(models)
      {priced, :low} -> priced |> Enum.min_by(&price/1, Decimal) |> Map.fetch!(:model_id)
      {priced, :high} -> priced |> Enum.max_by(&price/1, Decimal) |> Map.fetch!(:model_id)
    end
  end

  defp price(%{price_out: %Decimal{} = price}), do: price
  defp price(%{price_out: price}) when is_number(price), do: Decimal.from_float(price / 1)
  defp price(_model), do: nil

  @doc "The job kind of `key`, when it is installed."
  @spec fetch(String.t() | nil) :: {:ok, module()} | :error
  def fetch(key), do: MishkaAutomation.Plugins.fetch(:model_jobs, key)
end

defmodule MishkaAutomation.AI.Job.Default do
  @moduledoc "The core job `default`: any AI step that names no job."
  use MishkaAutomation.AI.Job,
    key: "default",
    label: "Default",
    summary: "any AI step that does not choose",
    cheaper_at_warning: true,
    effort: :medium,
    icon: "spark",
    tone: :l

  import MishkaAutomation.AI.Job, only: [first: 1]

  @impl true
  def picks(models), do: first(models)
end

defmodule MishkaAutomation.AI.Job.FastCheap do
  @moduledoc "The core job `fast_cheap`: classify, extract and route, quickly and cheaply."
  use MishkaAutomation.AI.Job,
    key: "fast_cheap",
    label: "Fast and cheap",
    summary: "classify, extract, route",
    cheaper_at_warning: true,
    effort: :low,
    icon: "bolt",
    tone: :g

  import MishkaAutomation.AI.Job, only: [by_price: 2]

  @impl true
  def picks(models), do: by_price(models, :low)
end

defmodule MishkaAutomation.AI.Job.Writing do
  @moduledoc "The core job `writing`: drafts and replies."
  use MishkaAutomation.AI.Job,
    key: "writing",
    label: "Writing",
    summary: "drafts and replies",
    effort: :medium,
    icon: "edit",
    tone: :a

  import MishkaAutomation.AI.Job, only: [first: 1]

  @impl true
  def picks(models), do: first(models)
end

defmodule MishkaAutomation.AI.Job.Hardest do
  @moduledoc "The core job `hardest`: planning and long agent steps."
  use MishkaAutomation.AI.Job,
    key: "hardest",
    label: "Hardest work",
    summary: "planning and long agent steps",
    effort: :high,
    icon: "trend",
    tone: :b

  import MishkaAutomation.AI.Job, only: [by_price: 2]

  @impl true
  def picks(models), do: by_price(models, :high)
end

defmodule MishkaAutomation.AI.Job.Judge do
  @moduledoc "The core job `judge`: grades another step's work, never with the writer's model."
  use MishkaAutomation.AI.Job,
    key: "judge",
    label: "Judge",
    summary: "must differ from the writer",
    effort: :medium,
    differs_from: "writing",
    icon: "beaker",
    tone: :r

  import MishkaAutomation.AI.Job, only: [first: 1]

  @impl true
  def picks([_writer, _ | _rest] = models), do: models |> Enum.drop(1) |> first()
  def picks(models), do: first(models)
end

defmodule MishkaAutomation.AI.Job.Assistant do
  @moduledoc """
  The core job `assistant`: the assistant of the workflow builder (`MishkaAutomation.AI.Assistant`,
  #323). A site that set no model for it is answered by its `default`.
  """
  use MishkaAutomation.AI.Job,
    key: "assistant",
    label: "Assistant",
    summary: "changes a workflow's draft as you ask it to",
    effort: :medium,
    icon: "chat",
    tone: :b

  import MishkaAutomation.AI.Job, only: [first: 1]

  @impl true
  def picks(models), do: first(models)
end

defmodule MishkaAutomation.AI.Job.WhatChanged do
  @moduledoc """
  The core job `what_changed`: the note of a new version, written from what differs
  (`MishkaAutomation.ChangeNote`). A site that set no model for it is answered by its `default`.
  """
  use MishkaAutomation.AI.Job,
    key: "what_changed",
    label: "What changed",
    summary: "writes the note of a new version",
    effort: :low,
    icon: "history",
    tone: :g

  import MishkaAutomation.AI.Job, only: [by_price: 2]

  @impl true
  def picks(models), do: by_price(models, :low)
end

defmodule MishkaAutomation.AI.Job.LessonWriter do
  @moduledoc """
  The core job `lesson_writer`: one short lesson from what people refused and from what was repaired
  (`MishkaAutomation.Learning.Writer`). A site that set no model for it is answered by its `fast_cheap`, then its
  `default`.
  """
  use MishkaAutomation.AI.Job,
    key: "lesson_writer",
    label: "Lesson writer",
    summary: "reads what was repaired and writes one short lesson",
    stands_in: "fast_cheap",
    effort: :low,
    icon: "book",
    tone: :a

  import MishkaAutomation.AI.Job, only: [by_price: 2]

  @impl true
  def picks(models), do: by_price(models, :low)
end
