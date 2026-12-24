# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.StaleVersion do
  @moduledoc """
  A live version that no longer builds, as one published before its definition's shape dropped a
  key: its stored `limits` keeps `card_hours`, which `MishkaAutomation.Workflow.Definition` no
  longer reads, so a run of it is refused before it starts.
  """

  @doc "Writes the dropped key into the live version of `workflow`, past its actions."
  @spec make!(map()) :: :ok
  def make!(%{live_version_id: id}) when is_binary(id) do
    MishkaAutomation.Repo.query!(
      "UPDATE mishka_automation_versions SET definition = " <>
        "jsonb_set(definition, '{limits,card_hours}', 'null') WHERE id = $1",
      [Ecto.UUID.dump!(id)]
    )

    :ok
  end

  @doc "What the Run now window says for such a version: the problem, in the Audit's words."
  @spec refusal() :: String.t()
  def refusal,
    do: "is not part of a workflow. Remove it from the draft. Correct it in the builder"
end
