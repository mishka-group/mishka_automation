# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.SecondBrain do
  @moduledoc """
  What the tests of the three "Second brain" templates (#317) share: a template made from the
  gallery and published, a run of it, the note it kept and the line its run ended on. `ctx` holds
  `:site`, `:admin` and `:stand_in`; the models and the pages are
  `MishkaAutomation.Test.UrlToDraft`'s.
  """

  import ExUnit.Assertions, only: [assert: 1]
  import MishkaAutomation.Test.{Case, Engine, Factory}

  require Ash.Query

  alias MishkaAutomation.{KnowledgeNote, KnowledgeNoteVersion, Run}
  alias MishkaAutomation.Test.AI

  @doc "The workflow made from the template `key` with `answers`, published, at level 3."
  @spec made!(map(), String.t(), map()) :: struct()
  def made!(ctx, key, answers \\ %{}) do
    workflow = MishkaAutomation.create_from_template!(key, %{answers: answers}, opts(ctx))
    assert workflow.draft_problems == []
    workflow |> MishkaAutomation.publish_workflow!(%{}, opts(ctx)) |> at_level!(3)
  end

  @doc "A run of `workflow` with `input`, once the engine did what it can; `attrs` are the run's own."
  @spec run!(map(), struct(), map(), map()) :: struct()
  def run!(ctx, workflow, input, attrs \\ %{}) do
    run =
      %{workflow_id: workflow.id, input: input}
      |> Map.merge(attrs)
      |> start_run!(opts(ctx))

    drain()
    Ash.get!(Run, run.id, tenant: ctx.site.id, authorize?: false)
  end

  @doc "The model's next answer: `object`, as its step asked for it."
  @spec answers!(map(), map()) :: :ok
  def answers!(ctx, object), do: AI.expect_call(ctx.stand_in, {:object, object})

  @doc "The notes `run` kept, each with its `:text`."
  @spec kept(struct()) :: [{struct(), String.t()}]
  def kept(run) do
    KnowledgeNote
    |> Ash.Query.filter(added_in_run_id == ^run.id)
    |> Ash.read!(tenant: run.site_id, authorize?: false)
    |> Enum.map(&{&1, text(&1)})
  end

  defp text(note) do
    KnowledgeNoteVersion
    |> Ash.Query.filter(note_id == ^note.id)
    |> Ash.read_one!(tenant: note.site_id, authorize?: false)
    |> Map.fetch!(:text)
  end

  @doc "The outcome of the step `id` of `run`, nil when the run did not reach it."
  @spec outcome(struct(), String.t()) :: String.t() | nil
  def outcome(run, id), do: get_in(run.data, ["steps", id, "outcome"])

  @doc "The values the step `id` of `run` handed on."
  @spec output(struct(), String.t()) :: map() | nil
  def output(run, id), do: get_in(run.data, ["steps", id, "output"])
end
