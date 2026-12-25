# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Script.Help do
  @moduledoc """
  The Builder's help for Lua (#94): what a script may call, one entry each, searched and paged by
  `MishkaAutomationWeb.Builder.ScriptHelp`, and the page of one entry.

  For a script step (`entries(:script, site_id)`), from the same surface `MishkaAutomation.Script`
  runs with:

    * `:function`: Automation's own `input()`, `settings()` and `log(text)`
      (`MishkaAutomation.Script.Api`) and the functions every module added on
      `"automation:script_api"` brings for the site (`MishkaAutomation.Script.api_modules/1`), each
      described by its module's `help/0` (`%{"name" => {"scope.name(args)", sentence}}`, in the
      person's language, as `MishkaAutomation.Script.Api.help/0`); one with no `help/0` is listed
      by its name alone;
    * `:action`: the Automation actions labelled for scripts (`MishkaAutomation.Script.manifest/0`,
      `AshLua.Docs.list_callables/1`), whose page is `AshLua.Docs.callable_doc/2`;
    * `:record`: the record types those actions answer, whose page (its fields, what a script may
      filter and sort by) is `AshLua.Docs.type_doc/2`.

  For a group's Done when expression (`entries(:expression, site_id)`) it is the six counts the
  expression reads (`MishkaAutomation.JoinRule.Script`), and for a Lua loop's expression
  (`entries(:loop, site_id)`) its `round` and the run's `input`, `steps`, `trigger` and `run`
  (`MishkaAutomation.PipeKind.ScriptLoop`): neither calls anything.

  An entry is this struct: its `id` (unique in the list), `kind`, the `name` a script writes, a
  one-line `summary`, and `ref`, what its page is read from.
  """

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Script
  alias MishkaCmsCore.Localized

  @per_page 8

  guardedstruct authorized_fields: true do
    field :id, String.t(), enforce: true

    field :kind, atom(),
      enforce: true,
      derives: "validate(enum=Atom[function::action::record::value::data])"

    field :name, String.t(), enforce: true
    field :summary, String.t()
    field :ref, term()
  end

  @doc "How many entries one page of the help shows."
  @spec per_page() :: pos_integer()
  def per_page, do: @per_page

  @doc """
  What a `place` may call on `site_id`: `:script` for a script step, `:expression` for a group's
  Done when expression, `:loop` for a Lua loop's expression. Functions first, then actions, then
  record types, each by name.
  """
  @spec entries(:script | :expression | :loop, String.t() | nil) :: [t()]
  def entries(:script, site_id) do
    manifest = Script.manifest()

    never = Script.never(site_id)

    functions(site_id) ++
      Enum.reject(actions(manifest), &is_map_key(never, &1.ref)) ++ records(manifest)
  end

  def entries(:expression, _site_id) do
    for {name, summary} <- counts(),
        do: entry!(%{id: "value:" <> name, kind: :value, name: name, summary: summary})
  end

  def entries(:loop, _site_id) do
    for {name, kind, summary} <- loop_values(),
        do: entry!(%{id: "value:" <> name, kind: kind, name: name, summary: summary})
  end

  @doc """
  The dotted names a `place` may call on `site_id`, as a script writes them: the functions and
  the actions of `entries/2` (`"log"`, `"automation.runs.list"`); none for an expression.
  """
  @spec callable(:script | :expression | :loop, String.t() | nil) :: [String.t()]
  def callable(place, site_id) do
    for %{kind: kind, id: id} <- entries(place, site_id),
        kind in [:function, :action],
        [_kind, name] = String.split(id, ":", parts: 2),
        do: name
  end

  defp functions(site_id) do
    for module <- Script.api_modules(site_id),
        {name, _state?, _variadic?} <- module.__lua_functions__() do
      name = to_string(name)
      path = Enum.join(module.scope() ++ [name], ".")
      {call, summary} = described(module, name, path)

      entry!(%{
        id: "function:" <> path,
        kind: :function,
        name: call,
        summary: summary,
        ref: {module, name}
      })
    end
  end

  defp described(module, name, path) do
    help = if function_exported?(module, :help, 0), do: module.help(), else: %{}

    case Map.get(help, name) do
      {call, text} when is_binary(call) and is_binary(text) -> {call, text}
      _none -> {path, nil}
    end
  end

  defp actions(manifest) do
    for entrypoint <- manifest.entrypoints do
      path = AshLua.Surface.path_string(entrypoint)

      entry!(%{
        id: "action:" <> path,
        kind: :action,
        name: path,
        summary: entrypoint.action.description || action_words(entrypoint),
        ref: path
      })
    end
    |> Enum.sort_by(& &1.name)
  end

  defp action_words(%{action: %{type: :read}, resource: resource}),
    do: gettext("Lists the site's {$record} records.", record: record_words(resource))

  defp action_words(%{action: %{type: :action}, resource: resource}),
    do: gettext("Runs an action on {$record} records.", record: record_words(resource))

  defp action_words(%{resource: resource}),
    do: gettext("Writes {$record} records.", record: record_words(resource))

  defp records(manifest) do
    manifest.entrypoints
    |> Enum.map(& &1.resource)
    |> Enum.uniq()
    |> Enum.map(fn resource ->
      path = record_path(resource)

      entry!(%{
        id: "record:" <> path,
        kind: :record,
        name: path,
        summary: gettext("What a record holds: the fields a script reads, filters and sorts by."),
        ref: resource
      })
    end)
    |> Enum.sort_by(& &1.name)
  end

  # The record type's name in words, as a person reads it: `step_run` is "step run".
  defp record_words(resource),
    do: resource |> AshLua.Resource.Info.name() |> String.replace("_", " ")

  # The record type's Lua path, as `AshLua.Docs` names it.
  defp record_path(resource) do
    AshLua.Domain.Info.name(Ash.Resource.Info.domain(resource)) <>
      "." <> AshLua.Resource.Info.name(resource)
  end

  defp counts do
    [
      {"total", gettext("How many branches the group has.")},
      {"needed", gettext("How many must succeed: the group's count, or every branch.")},
      {"ok",
       gettext(
         "How many branches finished well, the ones a person refused among them; ok - refused is the ones that succeeded."
       )},
      {"refused", gettext("How many branches ended because a person said no.")},
      {"failed", gettext("How many branches failed.")},
      {"open", gettext("How many branches are still running.")}
    ]
  end

  defp loop_values do
    [
      {"round", :value,
       gettext(
         "How many times the run already went round this loop: 0 the first time its group ends."
       )},
      {"input", :data, gettext("The run's input, as a table.")},
      {"steps", :data,
       gettext(
         "What each step handed on, by its id, as a table: steps.check.output.score reads the output of the step check."
       )},
      {"trigger", :data, gettext("What the trigger brought: its start and its type.")},
      {"run", :data,
       gettext("The run itself, as a table: run.number is its number in this site.")}
    ]
  end

  defp entry!(attrs) do
    {:ok, entry} = builder(attrs)
    entry
  end

  @doc """
  What a `place` may call on `site_id` as the code editor's completions: one
  `%{label:, type:, detail:, info:}` for each function, action and value of `entries/2`, `label`
  the dotted name a script writes (`"log"`, `"automation.runs.list"`), `detail` how a function is
  called when that says more (`"log(text)"`) and `info` its summary; a key with nothing to say is
  left out. Record types are left out: a script never writes one. A code field asks for them
  with `extra %{code: editor, completions: place}` (`MishkaAutomationWeb.UIAdapter.textarea/1`);
  the names are the same in every language, so a box that follows "Written in" keeps them.
  """
  @spec completions(:script | :expression | :loop, String.t() | nil) :: [map()]
  def completions(place, site_id) do
    for %{kind: kind, id: id, name: name, summary: summary} <- entries(place, site_id),
        kind != :record,
        [_kind, label] = String.split(id, ":", parts: 2) do
      %{label: label, type: completion_type(kind), detail: name != label && name, info: summary}
      |> Map.reject(fn {_key, value} -> value in [nil, false] end)
    end
  end

  defp completion_type(kind) when kind in [:function, :action], do: "function"
  defp completion_type(_value_or_data), do: "variable"

  @doc """
  The entries whose name or summary holds `query` as a person sees them: in any case and without the
  bidi marks a message puts round its values. Every entry for a blank query.
  """
  @spec search([t()], String.t() | nil) :: [t()]
  def search(entries, query) do
    case query |> Localized.unmark() |> String.trim() |> String.downcase() do
      "" ->
        entries

      needle ->
        Enum.filter(entries, &(needle_in?(&1.name, needle) or needle_in?(&1.summary, needle)))
    end
  end

  defp needle_in?(nil, _needle), do: false

  defp needle_in?(text, needle),
    do: text |> Localized.unmark() |> String.downcase() |> String.contains?(needle)

  @doc """
  Page `page` of `entries`, `per_page/0` a page: `%{entries:, page:, pages:}`, the page kept within
  the pages there are (at least one).
  """
  @spec page([t()], integer()) :: %{entries: [t()], page: pos_integer(), pages: pos_integer()}
  def page(entries, page) do
    pages = max(1, div(length(entries) + @per_page - 1, @per_page))
    page = page |> max(1) |> min(pages)

    %{entries: Enum.slice(entries, (page - 1) * @per_page, @per_page), page: page, pages: pages}
  end

  @doc """
  The page of one entry, as text: an action's or a record type's page from `AshLua.Docs` (its
  input, what it returns, its fields), a function's sentence and how a script calls it, a count's
  sentence.
  """
  @spec doc(t()) :: String.t()
  def doc(%__MODULE__{kind: :action, ref: path} = entry) do
    case AshLua.Docs.callable_doc(Script.manifest(), path) do
      {:ok, text} -> text
      {:error, :not_found} -> entry.summary
    end
  end

  def doc(%__MODULE__{kind: :record, ref: resource} = entry) do
    case AshLua.Docs.type_doc(Script.manifest(), resource) do
      {:ok, text} -> text
      {:error, :not_found} -> entry.summary
    end
  end

  def doc(%__MODULE__{kind: :function, ref: {module, _name}} = entry) do
    from = gettext("From {$module}.", module: inspect(module))

    case entry.summary do
      nil -> gettext("{$name}: no description.", name: entry.name) <> "\n\n" <> from
      summary -> entry.name <> "\n\n" <> summary <> "\n\n" <> from
    end
  end

  def doc(%__MODULE__{kind: kind} = entry) when kind in [:value, :data],
    do: entry.name <> "\n\n" <> entry.summary
end
