# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Templates do
  @moduledoc """
  Every template a person may start from (#34), in the one shape the Templates page reads
  (`MishkaAutomation.Templates.Entry`), whatever it came from:

    * a template module (`MishkaAutomation.Template`): the core's
      (`MishkaAutomation.Templates.Core`) and every extension's on `"automation:templates"`
      (`MishkaAutomation.Plugins`, kind `:templates`), found without a query;
    * a template a person saved from a workflow (`MishkaAutomation.SavedTemplate`), of the site or
      of every site, read in one query, keyed `saved.<id>`, in the group "Saved here";
    * one step type (`step.<key>`), never in the gallery: One step type's "Use it in a new
      workflow" opens it, so the new draft holds one step of that type.

  The page lists with `list/1`, filters with `filter/3`, counts its group chips with `groups/1`,
  and builds a template's answers (`answers/2`) and draft (`draft/2`). Nothing is cached: an
  extension turned off takes its templates away at once.

  ## Telemetry

    * `[:mishka_cms, :automation_templates, :listed]` each time the templates are listed, with the
      measurements `:total` and `:saved`, and the metadata `:site_id`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query
  require Logger

  alias MishkaAutomation.{Plugins, SavedTemplate, StepTypes}
  alias MishkaAutomation.Templates.{Entry, Questions}
  alias MishkaCmsCoreWeb.Forms.GuardedKeys

  @listed [:mishka_cms, :automation_templates, :listed]
  @saved_prefix "saved."
  @step_prefix "step."
  @all "all"

  @doc "The telemetry event of a listing, see the moduledoc."
  @spec listed_event() :: [atom()]
  def listed_event, do: @listed

  @doc "The value of the group chip that keeps every template."
  @spec all_group() :: String.t()
  def all_group, do: @all

  @doc "The group of the templates people saved."
  @spec saved_group() :: String.t()
  def saved_group, do: gettext("Saved here")

  @doc """
  Every template of the gallery for `context` (`%{actor:, site_id:}`): the modules first, in their
  order, then the saved ones, newest first. A master on All sites (`site_id` nil) sees the saved
  templates of every site of this install, not one site's.
  """
  @spec list(map()) :: [Entry.t()]
  def list(context) do
    modules = Enum.map(Plugins.all(:templates), &Entry.of_module/1)
    saved = context |> saved() |> Enum.map(&Entry.of_saved(&1, context[:actor]))
    entries = modules ++ saved

    :telemetry.execute(@listed, %{total: length(entries), saved: length(saved)}, %{
      site_id: context[:site_id]
    })

    entries
  end

  defp saved(%{actor: actor} = context) when not is_nil(actor) do
    case MishkaAutomation.usable_templates(%{site_id: context[:site_id]}, actor: actor) do
      {:ok, rows} ->
        rows

      {:error, error} ->
        Logger.warning("automation saved templates were not read: #{inspect(error)}")
        []
    end
  end

  defp saved(_context), do: []

  @doc """
  The template of `key` for `context`: a module's, a saved one (`saved.<id>`) the person may use,
  or one step type's (`step.<key>`).
  """
  @spec fetch(String.t() | nil, map()) :: {:ok, Entry.t()} | :error
  def fetch(@saved_prefix <> id, %{actor: actor} = context) when not is_nil(actor) do
    with {:ok, _uuid} <- Ecto.UUID.cast(id),
         {:ok, [row]} <-
           MishkaAutomation.usable_templates(%{site_id: context[:site_id], id: id}, actor: actor) do
      {:ok, Entry.of_saved(row, actor)}
    else
      _missing -> :error
    end
  end

  def fetch(@step_prefix <> key, _context) do
    case StepTypes.fetch(key) do
      {:ok, module} -> {:ok, Entry.of_step_type(module)}
      :error -> :error
    end
  end

  def fetch(key, _context) when is_binary(key) do
    case Plugins.fetch(:templates, key) do
      {:ok, module} -> {:ok, Entry.of_module(module)}
      :error -> :error
    end
  end

  def fetch(_key, _context), do: :error

  @doc "The key of the template that makes a draft with one step of the step type `key`."
  @spec step_key(String.t()) :: String.t()
  def step_key(key), do: @step_prefix <> key

  @doc """
  The templates of group `group` (`"all"` keeps every one) whose name, description or source holds
  every word of `query`, whatever its case.
  """
  @spec filter([Entry.t()], String.t() | nil, String.t() | nil) :: [Entry.t()]
  def filter(entries, group, query) do
    words = words(query)

    Enum.filter(entries, fn entry ->
      in_group?(entry, group) and Enum.all?(words, &String.contains?(haystack(entry), &1))
    end)
  end

  defp in_group?(_entry, group) when group in [nil, "", @all], do: true
  defp in_group?(entry, group), do: entry.group == group

  defp haystack(entry),
    do: String.downcase(Enum.join([entry.name, entry.description, entry.source], " "))

  defp words(nil), do: []
  defp words(query), do: query |> String.downcase() |> String.split(~r/\s+/, trim: true)

  @doc """
  The group chips of `entries`: "All" first with every template, then each group that has one in
  the order it first appears, and "Saved here" last when a template was saved. Each is
  `%{value:, label:, count:}`.
  """
  @spec groups([Entry.t()]) :: [%{value: String.t(), label: String.t(), count: pos_integer()}]
  def groups(entries) do
    saved_group = saved_group()
    {saved, others} = Enum.split_with(entries, &(&1.group == saved_group))

    counted =
      others
      |> Enum.map(& &1.group)
      |> Enum.reject(&is_nil/1)
      |> Enum.frequencies()

    order = others |> Enum.map(& &1.group) |> Enum.reject(&is_nil/1) |> Enum.uniq()

    [%{value: @all, label: gettext("All"), count: length(entries)}] ++
      Enum.map(order, &%{value: &1, label: &1, count: counted[&1]}) ++
      saved_chip(saved, saved_group)
  end

  defp saved_chip([], _group), do: []
  defp saved_chip(saved, group), do: [%{value: group, label: group, count: length(saved)}]

  @doc """
  The answers to `entry`'s questions from what a form posted (`params`, text keys or atoms), built
  with its questions' guarded_struct. A refused answer is `{:error, [%{field:, message:}]}` with
  the sentence the page shows under it ("This is needed.").
  """
  @spec answers(Entry.t(), map()) :: {:ok, struct() | nil} | {:error, [map()]}
  def answers(%Entry{questions: nil}, _params), do: {:ok, nil}

  def answers(%Entry{questions: module}, params) do
    case module.builder(GuardedKeys.cast(params || %{}, module)) do
      {:ok, built} -> {:ok, built}
      {:error, errors} -> {:error, Enum.flat_map(List.wrap(errors), &Questions.error/1)}
    end
  end

  @doc "`entry`'s answers as its questions start: each field's default."
  @spec default_answers(Entry.t()) :: map()
  def default_answers(%Entry{questions: nil}), do: %{}

  def default_answers(%Entry{questions: module}) do
    case module.builder(%{}) do
      {:ok, built} -> built |> Map.from_struct() |> Map.new(fn {k, v} -> {to_string(k), v} end)
      {:error, _errors} -> %{}
    end
  end

  @doc "The draft `entry` makes with the built `answers`."
  @spec draft(Entry.t(), struct() | nil) :: map()
  def draft(%Entry{origin: {:module, module}}, answers), do: module.draft(answers)

  def draft(%Entry{origin: {:saved, row}}, answers),
    do: Questions.put_approver(row.draft, answers && answers.approver)

  def draft(%Entry{origin: {:step_type, module}}, _answers), do: Entry.one_step(module)

  @doc """
  What `entry` needs, each with `connected?` for the site `site_id`: a connection of that name of
  the site (one query for them all), or an extension that is loaded. A master on All sites has no
  site, so no connection is connected.
  """
  @spec needs(Entry.t(), String.t() | nil, map() | nil) :: [map()]
  def needs(%Entry{needs: []}, _site_id, _actor), do: []

  def needs(%Entry{needs: needs}, site_id, actor) do
    names = connection_names(needs, site_id, actor)
    Enum.map(needs, &Map.put(&1, :connected?, connected?(&1, names)))
  end

  defp connection_names(needs, site_id, actor) when is_binary(site_id) do
    wanted = for %{kind: :connection, name: name} <- needs, do: String.downcase(name)

    case wanted do
      [] -> MapSet.new()
      names -> site_connections(site_id, actor, names)
    end
  end

  defp connection_names(_needs, _site_id, _actor), do: MapSet.new()

  defp site_connections(site_id, actor, names) do
    MishkaAutomation.Connection
    |> Ash.Query.filter(fragment("lower(?::text)", name) in ^names)
    |> Ash.Query.select([:name])
    |> Ash.read(tenant: site_id, actor: actor)
    |> case do
      {:ok, rows} -> MapSet.new(rows, &String.downcase(to_string(&1.name)))
      {:error, _error} -> MapSet.new()
    end
  end

  defp connected?(%{kind: :connection, name: name}, names),
    do: MapSet.member?(names, String.downcase(name))

  defp connected?(%{kind: :extension, app: app}, _names),
    do: Application.spec(app, :vsn) != nil

  defp connected?(_need, _names), do: false

  @doc "The saved template row of `entry`, or nil for one that was not saved."
  @spec saved_row(Entry.t()) :: SavedTemplate.t() | nil
  def saved_row(%Entry{origin: {:saved, row}}), do: row
  def saved_row(_entry), do: nil
end
