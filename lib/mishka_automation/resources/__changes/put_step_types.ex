# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.PutStepTypes do
  @moduledoc """
  Keeps which step types a `MishkaAutomation.Workflow` holds (#63, "Used by"), so one indexed read
  finds every workflow that holds a type:

    * `live_step_types`, the types of its live version, set when a version is made (any action
      that sets `live_version_id`: the draft is then the version's own);
    * `step_types`, those of its draft and of its live version together, set whenever the draft
      or the live version changes;
    * `connections`, the names of the connections the steps of its draft and of its live version
      name in their settings (`"connection"`, as `MishkaAutomation.StepType.Http` keeps it), in
      lower case as a connection's name is matched whatever its case, kept the same way, so a connection's page finds what uses it in one read (#72, "Used by").

  Its hook is added after the action's own (`:create`'s first draft, `:save_draft`, `:publish`),
  so it reads the draft the action put.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Resources.Changes.{Draft, StepTypesOn}

  @impl true
  def change(changeset, _opts, _context), do: Changeset.before_action(changeset, &put/1)

  defp put(changeset) do
    held = Changeset.get_attribute(changeset, :draft)
    draft = types(held)
    named = connections(held)

    cond do
      Changeset.changing_attribute?(changeset, :live_version_id) ->
        Changeset.force_change_attributes(changeset, %{
          live_step_types: draft,
          step_types: draft,
          live_connections: named,
          connections: named
        })

      Changeset.changing_attribute?(changeset, :draft) ->
        live = Changeset.get_attribute(changeset, :live_step_types) || []
        live_named = Changeset.get_attribute(changeset, :live_connections) || []

        Changeset.force_change_attributes(changeset, %{
          step_types: Enum.uniq(draft ++ live),
          connections: Enum.uniq(named ++ live_named)
        })

      true ->
        changeset
    end
  end

  @doc "The step type keys a draft holds, each once, in their order."
  @spec types(map() | nil) :: [String.t()]
  def types(draft), do: draft |> StepTypesOn.held() |> Enum.map(& &1.type) |> Enum.uniq()

  @doc "The connection names the steps of a draft name in their settings, in lower case, each once."
  @spec connections(map() | nil) :: [String.t()]
  def connections(draft) when is_map(draft) do
    for step <- List.wrap(Draft.get(draft, ["steps"])),
        is_map(step),
        name = Draft.get(step, ["settings", "connection"]),
        is_binary(name) and String.trim(name) != "",
        uniq: true,
        do: name |> String.trim() |> String.downcase()
  end

  def connections(_draft), do: []
end
