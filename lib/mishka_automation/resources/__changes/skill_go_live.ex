# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.SkillGoLive do
  @moduledoc """
  Makes the version `number` of a `MishkaAutomation.Skill` live (#262), for its `:go_live` and
  `:master_go_live`: the live one before it becomes replaced and this one live, through the
  skill's `:versions` in one transaction (the replaced one first, so the one-live identity
  holds), and the skill keeps the number as `live_version` and the version's description as its
  summary. A version is live once: a replaced one comes back as a copy
  (`MishkaAutomation.Resources.Changes.SkillGoBack`).

  What the examples of the workflows that use it say of the version decides whether it may
  (`MishkaAutomation.Evals.OnSkill`, #334): none uses it, or they say yes, and it goes live;
  `unchecked` true makes live what they did not check, and `anyway`, a reason of the site's owner or a
  master, what they stop. The version keeps what they said, and a run that tried it becomes the last
  result of its suite.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Evals.OnSkill

  @impl true
  def change(%{data: skill} = changeset, _opts, %{actor: actor}) do
    number = Changeset.get_argument(changeset, :number)

    versions =
      skill
      |> Ash.load!(:versions, authorize?: false)
      |> Map.get(:versions)

    case Enum.find(versions, &(&1.number == number)) do
      nil ->
        Changeset.add_error(changeset,
          field: :number,
          message: gettext("This skill has no version {$number}.", number: number)
        )

      %{state: :live} ->
        changeset

      %{state: :replaced} ->
        Changeset.add_error(changeset,
          field: :number,
          message:
            gettext("Version {$number} was replaced. Go back to it to make a copy of it live.",
              number: number
            )
        )

      target ->
        checked(changeset, target, versions, actor)
    end
  end

  # A changeset that is refused already asks nothing.
  defp checked(%{valid?: false} = changeset, _target, _versions, _actor), do: changeset

  defp checked(%{data: skill} = changeset, target, versions, actor) do
    given = %{
      unchecked: Changeset.get_argument(changeset, :unchecked),
      anyway: Changeset.get_argument(changeset, :anyway),
      by_id: actor && actor.id
    }

    look = OnSkill.look(skill, target.number)

    case OnSkill.refusal(look, given, actor) do
      nil ->
        changeset |> live(target, versions, OnSkill.kept(look, given)) |> own_results(look)

      sentence ->
        Changeset.add_error(changeset, field: :examples, message: sentence)
    end
  end

  defp live(changeset, target, versions, evals) do
    replaced =
      for %{state: :live, id: id} <- versions, do: %{id: id, state: :replaced}

    changeset
    |> Changeset.force_change_attributes(%{
      live_version: target.number,
      summary: target.description
    })
    |> Changeset.manage_relationship(
      :versions,
      replaced ++ [%{id: target.id, state: :live, evals: evals}],
      on_lookup: :ignore,
      on_no_match: :error,
      on_match: {:update, :set_state},
      on_missing: :ignore
    )
  end

  # The runs that tried the version are what their suites say of what is live now.
  defp own_results(changeset, look),
    do:
      Changeset.after_action(changeset, fn _changeset, skill ->
        look |> OnSkill.runs() |> own({:ok, skill})
      end)

  defp own([], live), do: live

  defp own([run | runs], live) do
    run
    |> Changeset.for_update(:published, %{}, tenant: run.site_id, authorize?: false)
    |> Ash.update()
    |> case do
      {:ok, _run} -> own(runs, live)
      error -> error
    end
  end
end
