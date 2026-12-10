# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.ScriptWriter do
  @moduledoc """
  Writing Lua into a workflow needs `admin:dashboard:automation:script` (or
  `admin:api:automation:script` over the API), on top of editing the workflow (#94). A draft that
  adds a Lua script, or changes one, is refused for a person without it: a Run a Lua script
  step's code (`MishkaAutomation.StepType.Script`), a group's script join rule expression
  (`MishkaAutomation.JoinRule.Script`), a Lua loop's expression (a pipe's `script`,
  `MishkaAutomation.PipeKind.ScriptLoop`) and a Choose a path step's Lua expression in place of
  its rules (`MishkaAutomation.StepType.Condition`). Removing one, moving it or changing anything else of the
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
  @keys Map.new(
          ~w(steps groups pipes id key type settings code script rules join join_options expression from to)a,
          &{Atom.to_string(&1), &1}
        )

  @doc "The permission names that let a person write Lua, one per surface."
  @spec permissions() :: [String.t()]
  def permissions, do: @permissions

  @impl true
  def validate(changeset, _opts, context) do
    after_save = scripts(Ash.Changeset.get_argument(changeset, :draft))
    before = scripts(changeset.data.draft)

    case written?(after_save, before) and not writer?(context.actor, changeset.context) do
      false -> :ok
      true -> {:error, field: :draft, message: refusal()}
    end
  end

  @doc """
  Whether `actor` may write Lua: it holds the script permission of the surface `context` (an
  action's context) says the request came from, the dashboard's when it says none. The workflow
  builder asks it with the editor's actor to refuse a change before it lands, and the Library and
  the forms of a step or a group to show a script read-only. No query when the actor's
  permissions are loaded, as an admin page's `current_user`'s are.
  """
  @spec writer?(map() | nil, map()) :: boolean()
  def writer?(actor, context \\ %{})
  def writer?(nil, _context), do: false

  def writer?(actor, context),
    do: AccessPermissions.match?(actor, %{context: context}, permissions: @permissions)

  @doc """
  Whether the Lua `after_save` holds (`scripts/1`) adds a script or changes one `before` holds.
  A script taken away is not a write. Pipes with the same ends are counted one by one, so one
  more pipe, or one whose expression changed, is a write even when another pipe between the same
  groups holds the expression `before` had.
  """
  @spec written?(map(), map()) :: boolean()
  def written?(after_save, before),
    do: Enum.any?(after_save, fn {place, code} -> new?(code, Map.get(before, place)) end)

  defp new?(codes, held) when is_list(codes), do: codes -- List.wrap(held) != []
  defp new?(code, held), do: code != held

  @doc "The sentence a person without the script permission is refused with."
  @spec refusal() :: String.t()
  def refusal,
    do:
      gettext(
        "Writing or changing a Lua script needs the script permission (admin:dashboard:automation:script)."
      )

  @doc "The sentence a person without the script permission is refused a Test run with."
  @spec try_refusal() :: String.t()
  def try_refusal,
    do:
      gettext(
        "A Test run needs the script permission (admin:dashboard:automation:script): it runs the script as you."
      )

  @doc """
  The Lua a draft holds, by its place: `{:step, id}` for a script step's code or a Choose a path
  step's expression, `{:group, key}` for a group whose join rule is `script`, and
  `{:pipe, "from>to"}` for the expressions of the pipes between two groups, a list in the pipes'
  order (a draft's pipe has no id of its own, and two pipes may join the same groups). A draft
  with none, or no draft, holds `%{}`.
  """
  @spec scripts(map() | nil) :: %{
          {:step | :group, String.t()} => String.t(),
          {:pipe, String.t()} => [String.t()]
        }
  def scripts(%{} = draft) do
    steps =
      for step <- List.wrap(value(draft, "steps")),
          is_map(step),
          code = step_lua(value(step, "type"), value(step, "settings")),
          into: %{},
          do: {{:step, to_string(value(step, "id"))}, code}

    pipes =
      for pipe <- List.wrap(value(draft, "pipes")),
          is_map(pipe),
          script = value(pipe, "script"),
          is_binary(script) do
        {{:pipe, "#{value(pipe, "from")}>#{value(pipe, "to")}"}, script}
      end
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    groups =
      for group <- List.wrap(value(draft, "groups")),
          is_map(group),
          rules = value(group, "rules"),
          value(rules, "join") == Plugins.key(MishkaAutomation.JoinRule.Script),
          into: %{},
          do:
            {{:group, to_string(value(group, "key"))},
             to_string(value(value(rules, "join_options"), "expression"))}

    steps |> Map.merge(groups) |> Map.merge(pipes)
  end

  def scripts(_draft), do: %{}

  defp step_lua(type, settings) do
    script = Plugins.key(MishkaAutomation.StepType.Script)
    condition = Plugins.key(MishkaAutomation.StepType.Condition)

    case {type, value(settings, "code"), value(settings, "script")} do
      {^script, code, _none} -> to_string(code)
      {^condition, _none, expression} when is_binary(expression) -> expression
      _other -> nil
    end
  end

  defp value(%_{} = struct, key), do: struct |> Map.from_struct() |> value(key)

  defp value(%{} = map, key), do: Map.get(map, key) || Map.get(map, Map.fetch!(@keys, key))

  defp value(_other, _key), do: nil
end
