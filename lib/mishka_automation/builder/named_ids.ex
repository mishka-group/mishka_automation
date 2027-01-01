# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.NamedIds do
  @moduledoc """
  The names of what a workflow's definition points at by id, for a page that shows its fields: the
  people who answer its cards or are told, its memories, models, machines, the workflow a step
  starts and the packs of checks it uses. `kind/1` says what a field of that name points at, `read/2` reads the names with one query
  a kind, as the person who looks, and `said/3` says one id: its name, or in words that it is gone.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{CheckPack, CodingMachine, KnowledgeMemory, Model, Workflow}
  alias MishkaAutomation.Decisions
  alias MishkaAutomation.Evals.Packs
  alias MishkaAutomation.People
  alias MishkaAutomation.Plugins

  @type kind :: :person | :memory | :model | :machine | :workflow | :check

  @typedoc "Who looks: `actor` on `site_id`."
  @type reader :: %{actor: map() | nil, site_id: String.t() | nil}

  @typedoc "The names by kind and id."
  @type names :: %{{kind(), String.t()} => String.t()}

  @kinds %{
    "answered_by" => :person,
    "to" => :person,
    "owner_id" => :person,
    "reads" => :memory,
    "writes" => :memory,
    "memory_id" => :memory,
    "memory_ids" => :memory,
    "model_id" => :model,
    "machine_id" => :machine,
    "machine" => :machine,
    "runs_on" => :machine,
    "workflow_id" => :workflow,
    "check" => :check
  }

  @resources %{
    memory: KnowledgeMemory,
    model: Model,
    machine: CodingMachine,
    workflow: Workflow
  }

  @doc "What a field `name` points at, nil when it points at nothing by id."
  @spec kind(term()) :: kind() | nil
  def kind(name), do: @kinds[name]

  @doc "The id `value` names (`user:<id>` and the pack a site made, `pack:made.<id>`, too), nil when it names none."
  @spec id(term()) :: String.t() | nil
  def id("user:" <> id), do: id(id)
  def id("pack:made." <> id), do: id(id)

  def id(value) when is_binary(value) and byte_size(value) == 36 do
    case Ecto.UUID.cast(value) do
      {:ok, id} -> id
      :error -> nil
    end
  end

  def id(_value), do: nil

  @doc "The names of `asked`, `{kind, value}` each: one query a kind that is asked for an id, none else."
  @spec read([{kind(), term()}], reader()) :: names()
  def read(asked, reader) do
    asked
    |> Enum.group_by(&elem(&1, 0), &id(elem(&1, 1)))
    |> Enum.flat_map(fn {kind, ids} ->
      ids = ids |> Enum.reject(&is_nil/1) |> Enum.uniq()
      for {id, name} <- of(kind, ids, reader), do: {{kind, id}, to_string(name)}
    end)
    |> Map.new()
  end

  defp of(_kind, [], _reader), do: []

  defp of(:person, ids, %{actor: actor}),
    do: for({id, %{name: name}} <- People.by_id(ids, actor), do: {id, name})

  defp of(:check, ids, %{actor: actor, site_id: site_id}) do
    CheckPack
    |> Ash.Query.filter(key in ^Enum.map(ids, &("made." <> &1)))
    |> Ash.Query.select([:id, :key, :name])
    |> Ash.read(actor: actor, tenant: site_id)
    |> case do
      {:ok, found} -> for %{key: "made." <> id, name: name} <- found, do: {id, pack(name)}
      {:error, _refused} -> []
    end
  end

  defp of(kind, ids, %{actor: actor, site_id: site_id}) do
    @resources
    |> Map.fetch!(kind)
    |> Ash.Query.filter(id in ^ids)
    |> Ash.Query.select([:id, :name])
    |> Ash.read(actor: actor, tenant: site_id)
    |> case do
      {:ok, found} -> Enum.map(found, &{&1.id, &1.name})
      {:error, _refused} -> []
    end
  end

  @doc """
  `value`, which a field of `kind` holds, as a person reads it: the name `names` has for its id, or
  that it is gone; a role or a permission of a card, a check and a pack a plugin brings in their own words; nil for
  any other text.
  """
  @spec said(kind(), String.t(), names()) :: String.t() | nil
  def said(kind, value, names) do
    case id(value) do
      nil -> in_words(kind, value)
      id -> names[{kind, id}] || gone(kind)
    end
  end

  defp in_words(:person, value), do: filled(Decisions.People.who([value], %{}))

  defp in_words(:check, value) do
    case Packs.named(%{"check" => value}) do
      {key, _profile} ->
        for({_key, %{name: name}} <- Packs.brought([key]), do: pack(name)) |> List.first()

      nil ->
        label(Plugins.fetch(:checks, value))
    end
  end

  defp in_words(_kind, _value), do: nil

  defp label({:ok, grader}), do: grader.info().label
  defp label(:error), do: nil

  defp pack(name), do: gettext("the pack \"{$pack}\"", pack: name)

  defp filled(""), do: nil
  defp filled(words), do: words

  @doc "What is said for an id no name was found for."
  @spec gone(kind() | nil) :: String.t()
  def gone(:person), do: gettext("a person who is gone")
  def gone(:memory), do: gettext("a memory that is gone or not open to you")
  def gone(:model), do: gettext("a model that is gone")
  def gone(:machine), do: gettext("a machine that is gone")
  def gone(:workflow), do: gettext("a workflow that is gone or not open to you")
  def gone(:check), do: gettext("a pack of checks that is gone")
  def gone(nil), do: gettext("something that is gone")
end
