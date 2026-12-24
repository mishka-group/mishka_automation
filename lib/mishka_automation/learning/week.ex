# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Learning.Week do
  @moduledoc """
  The numbers of "The learning loop, this week" on Checks and learning (#41, #338), counted over the
  last seven days on the page's site, or on every site for a master on All sites:

    * `steps`: the step runs of real runs, those of a sandbox try or an eval aside, and `checked`,
      those of them a check looked at (`MishkaAutomation.StepCheck`, #337);
    * `rejected`: the cards of real runs a person refused or sent back;
    * `proposed`: the lessons that came, and `waiting`, those that still wait for a person, whatever
      their age;
    * `approved`: the lessons a person let runs read.

  They are plain counts, as the Control room's are: whoever may open the page reads them, and a
  lesson's words are read apart, as the person (`MishkaAutomation.Resources.Checks.KnowledgeReach`).
  Three aggregate reads, whatever the site holds.
  """

  require Ash.Query

  alias MishkaAutomation.{KnowledgeNote, KnowledgeShareRequest, StepCheck, StepRun, Wait}

  @typedoc "What `numbers/1` answers."
  @type t :: %{
          steps: non_neg_integer(),
          checked: non_neg_integer(),
          rejected: non_neg_integer(),
          proposed: non_neg_integer(),
          waiting: non_neg_integer(),
          approved: non_neg_integer()
        }

  @doc "The numbers for the page of `user`: their site's, or every site's for a master on All sites."
  @spec numbers(map()) :: t()
  def numbers(%{site_id: site_id} = user) do
    opts = [actor: user, tenant: site_id, authorize?: false]

    lessons =
      KnowledgeNote
      |> Ash.Query.for_read(:engine_read, %{}, opts)
      |> Ash.Query.filter(kind == :lesson)
      |> Ash.aggregate!(
        [
          {:proposed, :count, query: Ash.Query.filter(KnowledgeNote, inserted_at > ago(7, :day))},
          {:waiting, :count, query: Ash.Query.filter(KnowledgeNote, state == :needs_approval)}
        ],
        opts
      )

    lessons
    |> Map.merge(steps(site_id, opts))
    |> Map.merge(%{rejected: rejected(opts), approved: approved(opts)})
  end

  defp steps(site_id, opts) do
    StepRun
    |> Ash.Query.for_read(if(site_id, do: :read, else: :every_site), %{}, opts)
    |> Ash.Query.filter(inserted_at > ago(7, :day) and not run.sandbox)
    |> Ash.aggregate!(
      [
        {:steps, :count},
        {:checked, :count,
         query: Ash.Query.filter(StepRun, exists(StepCheck, step_run_id == parent(id)))}
      ],
      opts
    )
  end

  defp rejected(opts) do
    Wait
    |> Ash.Query.for_read(:cards, %{}, opts)
    |> Ash.Query.filter(
      answered_at > ago(7, :day) and answer_kind in [:rejected, :changes] and not run.sandbox
    )
    |> Ash.count!(opts)
  end

  defp approved(opts) do
    KnowledgeShareRequest
    |> Ash.Query.for_read(:engine_read, %{}, opts)
    |> Ash.Query.filter(origin == :lesson and state == :approved and decided_at > ago(7, :day))
    |> Ash.count!(opts)
  end
end
