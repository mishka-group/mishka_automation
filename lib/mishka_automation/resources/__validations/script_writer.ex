# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.ScriptWriter do
  @moduledoc """
  Writing Lua into a workflow needs `admin:dashboard:automation:script` (or
  `admin:api:automation:script` over the API), on top of editing the workflow (#94). A draft that
  adds a Lua script, or changes one, is refused for a person without it: a Run a Lua script
  step's code (`MishkaAutomation.StepType.Script`) and a group's script join rule expression
  (`MishkaAutomation.JoinRule.Script`). Removing one, moving it or changing anything else of the
  workflow needs nothing more, so a person without the permission still edits a workflow that
  holds a script.

  It reads the draft the action is handed (`draft`) against the one the workflow holds, with no
  query. A master is held to it too: the permission is the master's like any other.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Plugins
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @permissions ["admin:dashboard:automation:script", "admin:api:automation:script"]

  @doc "The permission names that let a person write Lua, one per surface."
  @spec permissions() :: [String.t()]
  def permissions, do: @permissions

  @impl true
  def validate(changeset, _opts, context) do
    after_save = scripts(Ash.Changeset.get_argument(changeset, :draft))
    before = scripts(changeset.data.draft)

    case written?(after_save, before) and not writer?(context.actor, changeset) do
      false ->
        :ok

      true ->
        {:error,
         field: :draft,
         message:
           gettext(
             "Writing or changing a Lua script needs the script permission (admin:dashboard:automation:script)."
           )}
    end
  end

  defp written?(after_save, before),
    do: Enum.any?(after_save, fn {place, code} -> Map.get(before, place) != code end)

  defp writer?(nil, _changeset), do: false

  defp writer?(actor, changeset),
    do: AccessPermissions.match?(actor, %{context: changeset.context}, permissions: @permissions)

  @doc """
  The Lua a draft holds, by its place: `{:step, id}` for a script step's code and `{:group, key}`
  for a group whose join rule is `script`. A draft with none, or no draft, holds `%{}`.
  """
  @spec scripts(map() | nil) :: %{{:step | :group, String.t()} => String.t()}
  def scripts(%{} = draft) do
    steps =
      for step <- List.wrap(value(draft, "steps")),
          is_map(step),
          value(step, "type") == Plugins.key(MishkaAutomation.StepType.Script),
          into: %{},
          do:
            {{:step, to_string(value(step, "id"))},
             to_string(value(value(step, "settings"), "code"))}

    groups =
      for group <- List.wrap(value(draft, "groups")),
          is_map(group),
          rules = value(group, "rules"),
          value(rules, "join") == Plugins.key(MishkaAutomation.JoinRule.Script),
          into: %{},
          do:
            {{:group, to_string(value(group, "key"))},
             to_string(value(value(rules, "join_options"), "expression"))}

    Map.merge(steps, groups)
  end

  def scripts(_draft), do: %{}

  defp value(%_{} = struct, key), do: struct |> Map.from_struct() |> value(key)

  defp value(%{} = map, key),
    do: Map.get(map, key) || Map.get(map, String.to_existing_atom(key))

  defp value(_other, _key), do: nil
end
