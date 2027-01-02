# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.ScriptWriter do
  @moduledoc """
  Writing code into a workflow needs its script language's permission, on top of editing the
  workflow (#94, #127): Lua's is `admin:dashboard:automation:script` (or
  `admin:api:automation:script` over the API), another language's the names its `permission`
  makes (`MishkaAutomation.ScriptLanguages.permissions/1`). A draft that adds a piece of code, or
  changes one, is refused for a person without it: a Run a Lua script step's code
  (`MishkaAutomation.StepType.Script`), a group's script join rule expression
  (`MishkaAutomation.JoinRule.Script`), that of the ways a run leaves it by, a loop's expression (a pipe's `script`,
  `MishkaAutomation.PipeKind.ScriptLoop`) and a Choose a path step's expression in place of its
  rules (`MishkaAutomation.StepType.Condition`), each in the language kept next to it. Removing
  one, moving it or changing anything else of the workflow needs nothing more, so a person
  without the permission still edits a workflow that holds a script.

  A language other than Lua is refused too on a site a master has not turned it on for
  (`MishkaAutomation.ScriptLanguages.on?/2`), and one no plugin offers is refused everywhere.

  It reads the draft the action is handed (`draft`) against the one the workflow holds, with no
  query. A master is held to it too: the permission is the master's like any other.
  """

  use Ash.Resource.Validation

  @typedoc "One piece of code: Lua's text, or `{language_key, text}` in another language."
  @type code :: String.t() | {String.t(), String.t()}
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.{Plugins, ScriptLanguages}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @permissions ["admin:dashboard:automation:script", "admin:api:automation:script"]
  @keys Map.new(
          ~w(steps groups pipes id key type settings code script language rules ways join join_options expression from to)a,
          &{Atom.to_string(&1), &1}
        )

  @doc "The permission names that let a person write Lua, one per surface."
  @spec permissions() :: [String.t()]
  def permissions, do: @permissions

  @impl true
  def validate(changeset, _opts, context) do
    after_save = scripts(Ash.Changeset.get_argument(changeset, :draft))
    before = scripts(changeset.data.draft)
    site_id = changeset.tenant || Map.get(changeset.data, :site_id)

    case refused(after_save, before, context.actor, changeset.context, site_id) do
      nil -> :ok
      sentence -> {:error, field: :draft, message: sentence}
    end
  end

  @doc """
  Why `actor` may not save the code `after_save` holds against `before` (`scripts/1`) on
  `site_id`, or nil when they may: for each language a piece of new or changed code is in, the
  language must be installed, on for the site and written with its permission. Lua's refusal is
  `refusal/0`.
  """
  @spec refused(map(), map(), map() | nil, map(), String.t() | nil) :: String.t() | nil
  def refused(after_save, before, actor, context \\ %{}, site_id \\ nil) do
    after_save
    |> written(before)
    |> Enum.find_value(&language_refusal(&1, actor, context, site_id))
  end

  defp language_refusal(key, actor, context, site_id) do
    case ScriptLanguages.fetch(key) do
      :error ->
        plain("default", gettext_noop("No script language {$language} is installed."),
          language: key
        )

      {:ok, language} ->
        cond do
          not ScriptLanguages.on?(language, site_id) ->
            plain(
              "default",
              gettext_noop("{$language} is not on for this site: a master turns it on."),
              language: language.info().label
            )

          not writer?(actor, context, language) ->
            refusal(language)

          true ->
            nil
        end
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

  @doc "Whether `actor` may write `language` (a `MishkaAutomation.ScriptLanguage` module)."
  @spec writer?(map() | nil, map(), module()) :: boolean()
  def writer?(nil, _context, _language), do: false

  def writer?(actor, context, language),
    do:
      AccessPermissions.match?(actor, %{context: context},
        permissions: ScriptLanguages.permissions(language)
      )

  @doc """
  Whether the Lua `after_save` holds (`scripts/1`) adds a script or changes one `before` holds.
  A script taken away is not a write. Pipes with the same ends are counted one by one, so one
  more pipe, or one whose expression changed, is a write even when another pipe between the same
  groups holds the expression `before` had.
  """
  @spec written?(map(), map()) :: boolean()
  def written?(after_save, before), do: written(after_save, before) != []

  @doc """
  The keys of the languages `after_save` adds or changes code in against `before` (`written?/2`),
  each once.
  """
  @spec written(map(), map()) :: [String.t()]
  def written(after_save, before) do
    after_save
    |> Enum.flat_map(fn {place, code} -> new(code, Map.get(before, place)) end)
    |> Enum.map(&language_of/1)
    |> Enum.uniq()
  end

  defp new(codes, held) when is_list(codes), do: codes -- List.wrap(held)
  defp new(code, code), do: []
  defp new(code, _held), do: [code]

  defp language_of({key, _code}), do: key
  defp language_of(_lua), do: ScriptLanguages.default()

  @doc "The sentence a person without `language`'s permission is refused with; Lua's is `refusal/0`."
  @spec refusal(module()) :: String.t()
  def refusal(language) do
    case Plugins.key(language) == ScriptLanguages.default() do
      true ->
        refusal()

      false ->
        plain(
          "default",
          gettext_noop(
            "Writing or changing {$language} code needs the permission {$permission}."
          ),
          language: language.info().label,
          permission: hd(ScriptLanguages.permissions(language))
        )
    end
  end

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
  The code a draft holds, by its place: `{:step, id}` for a script step's code or a Choose a path
  step's expression, `{:group, key}` for a group whose join rule is `script`,
  `{:ways, key}` for one whose ways (`rules.ways`) join by it, and `{:pipe, "from>to"}` for the expressions of the pipes between two groups, a list in the pipes'
  order (a draft's pipe has no id of its own, and two pipes may join the same groups). Lua code is
  the text alone; code in another language is `{language_key, text}`, so changing only its
  language is a write too. A draft with none, or no draft, holds `%{}`.
  """
  @spec scripts(map() | nil) :: %{
          {:step | :group | :ways, String.t()} => code(),
          {:pipe, String.t()} => [code()]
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
        {{:pipe, "#{value(pipe, "from")}>#{value(pipe, "to")}"},
         tagged(value(pipe, "language"), script)}
      end
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    groups =
      for group <- List.wrap(value(draft, "groups")),
          is_map(group),
          own = value(group, "rules"),
          {place, rules} <- [group: own, ways: value(own, "ways")],
          value(rules, "join") == Plugins.key(MishkaAutomation.JoinRule.Script),
          options = value(rules, "join_options") || %{},
          into: %{},
          do:
            {{place, to_string(value(group, "key"))},
             tagged(value(options, "language"), to_string(value(options, "expression")))}

    steps |> Map.merge(groups) |> Map.merge(pipes)
  end

  def scripts(_draft), do: %{}

  defp step_lua(type, settings) do
    script = Plugins.key(MishkaAutomation.StepType.Script)
    condition = Plugins.key(MishkaAutomation.StepType.Condition)

    case {type, value(settings, "code"), value(settings, "script")} do
      {^script, code, _none} ->
        to_string(code)

      {^condition, _none, expression} when is_binary(expression) ->
        tagged(value(settings, "language"), expression)

      _other ->
        nil
    end
  end

  defp tagged(language, code) do
    case ScriptLanguages.key(language) == ScriptLanguages.default() do
      true -> code
      false -> {ScriptLanguages.key(language), code}
    end
  end

  defp value(%_{} = struct, key), do: struct |> Map.from_struct() |> value(key)

  defp value(%{} = map, key), do: Map.get(map, key) || Map.get(map, Map.fetch!(@keys, key))

  defp value(_other, _key), do: nil
end
