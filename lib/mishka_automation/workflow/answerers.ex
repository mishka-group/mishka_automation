# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.Answerers do
  @moduledoc """
  Who answers the cards of a workflow's steps (#405). A step names them in its `answered_by`; one that names
  nobody asks the people of its workflow, those picked under "Who answers its cards" as the workflow was made
  or in its settings (`metadata.cards.answered_by` of the draft: ids of people, or names as a step has them).

  It counts for every step whose settings have `answered_by`: one that asks a person (an approval, a
  question), and one that asks only sometimes (a tool that asks first, an agent's tools), whose own default,
  the person the run acts as, stands where the workflow names nobody either.

  As with a group's "Runs on" (`MishkaAutomation.Workflow.RunsOn`), the names are written into the settings of
  those steps as the definition is built (`put/1`), so everything that reads a definition finds them in the
  step, a version keeps the people it was published with, and a card asks them as it asks those a step names
  itself, by the one rule of who may answer (`MishkaAutomation.Decisions.Audience`). Where a definition gives
  its draft back they are taken out again (`out/2`): the draft's step stays empty and follows the workflow.
  """

  alias MishkaAutomation.{Plugins, Shapes}
  alias MishkaAutomation.Resources.Changes.Draft

  @filled "answered_by_from_workflow"

  # As a step's own names are checked (`MishkaAutomation.StepType.Human`).
  @named ~r/\A(user|role|permission):[A-Za-z0-9_:*.-]{1,120}\z/

  @doc "The name in a definition's `metadata` of the ids of the steps `put/1` filled."
  @spec mark() :: String.t()
  def mark, do: @filled

  @doc """
  The people `draft` (or a definition, as stored) names for the whole workflow, as a step names them. What
  names nobody is left out.

      iex> MishkaAutomation.Workflow.Answerers.of(%{
      ...>   "metadata" => %{"cards" => %{"answered_by" => ["role:editor", "Ann"]}}
      ...> })
      ["role:editor"]

      iex> MishkaAutomation.Workflow.Answerers.of(%{"steps" => []})
      []
  """
  @spec of(map()) :: [String.t()]
  def of(draft) do
    draft
    |> Draft.get(["metadata", "cards", "answered_by"])
    |> List.wrap()
    |> Enum.flat_map(&name/1)
    |> Enum.uniq()
  end

  # The window keeps the ids it picked; an import may hold a name as a step does.
  defp name(value) when is_binary(value) do
    case {Ecto.UUID.cast(value), value =~ @named} do
      {{:ok, id}, _name?} -> ["user:" <> id]
      {:error, true} -> [value]
      {:error, false} -> []
    end
  end

  defp name(_value), do: []

  @doc """
  The ids of the people `draft` names one by one for the whole workflow, in an order of their own, so two
  lists of the same people are equal.

      iex> MishkaAutomation.Workflow.Answerers.people(%{
      ...>   "metadata" => %{"cards" => %{"answered_by" => ["role:editor", "Ann"]}}
      ...> })
      []
  """
  @spec people(map()) :: [String.t()]
  def people(draft), do: draft |> parted() |> elem(0)

  @doc "What `draft` names for the whole workflow beside its people: roles and permissions, as a step has them."
  @spec groups(map()) :: [String.t()]
  def groups(draft), do: draft |> parted() |> elem(1)

  defp parted(draft) do
    {people, groups} = draft |> of() |> Enum.split_with(&match?("user:" <> _id, &1))
    {people |> Enum.map(&String.replace_prefix(&1, "user:", "")) |> Enum.sort(), groups}
  end

  @doc """
  `draft` asking the people `ids` for the whole workflow, and the roles and permissions it names already.

      iex> draft = %{"metadata" => %{"cards" => %{"answered_by" => ["role:editor"]}, "placed" => true}}
      iex> MishkaAutomation.Workflow.Answerers.put_people(draft, [])
      draft

      iex> MishkaAutomation.Workflow.Answerers.put_people(%{"metadata" => "text"}, ["1"])
      %{"metadata" => "text"}
  """
  @spec put_people(map(), [String.t()]) :: map()
  def put_people(draft, ids) do
    metadata = Draft.get(draft, ["metadata"]) || %{}
    others = metadata |> Draft.get(["cards"]) |> then(&if(is_map(&1), do: &1, else: %{}))

    case {ids ++ groups(draft), Map.delete(others, "answered_by")} do
      {[], none} when none == %{} ->
        put_in_metadata(draft, metadata, &Map.delete(&1, "cards"))

      {[], others} ->
        put_in_metadata(draft, metadata, &Map.put(&1, "cards", others))

      {names, others} ->
        put_in_metadata(
          draft,
          metadata,
          &Map.put(&1, "cards", Map.put(others, "answered_by", names))
        )
    end
  end

  # Metadata of the wrong kind stays as it was stored: the check says it until someone mends it.
  defp put_in_metadata(draft, %{} = metadata, put), do: Map.put(draft, "metadata", put.(metadata))
  defp put_in_metadata(draft, _wrong_kind, _put), do: draft

  @doc """
  Everyone a definition or a draft names to answer a card, the workflow's people first, each once.

      iex> MishkaAutomation.Workflow.Answerers.all(%{
      ...>   "metadata" => %{"cards" => %{"answered_by" => ["role:editor"]}},
      ...>   "steps" => [%{"settings" => %{"answered_by" => ["user:1", "role:editor"]}}, %{}]
      ...> })
      ["role:editor", "user:1"]
  """
  @spec all(map()) :: [String.t()]
  def all(draft) do
    steps = for step <- draft |> Draft.get(["steps"]) |> List.wrap(), name <- own(step), do: name
    Enum.uniq(of(draft) ++ steps)
  end

  defp own(step),
    do: step |> Draft.get(["settings", "answered_by"]) |> List.wrap() |> Enum.filter(&is_binary/1)

  @doc "Whether `step`, as a draft holds it, names nobody itself."
  @spec unnamed?(map()) :: boolean()
  def unnamed?(step), do: Draft.get(step, ["settings", "answered_by"]) in [nil, []]

  @doc "`step`, as a draft holds it, asking `people` where its type asks and it names nobody."
  @spec fill(map(), [String.t()]) :: map()
  def fill(step, []), do: step

  def fill(%{"type" => type} = step, people) do
    settings = step["settings"] || %{}

    case is_map(settings) and unnamed?(step) and asks?(type) do
      true -> Map.put(step, "settings", Map.put(settings, "answered_by", people))
      false -> step
    end
  end

  def fill(step, _people), do: step

  @doc "Whether a step of `type` says who answers a card of its: its settings have `answered_by`."
  @spec asks?(term()) :: boolean()
  def asks?(type) do
    with {:ok, module} <- Plugins.fetch(:step_types, type),
         settings when is_atom(settings) and not is_nil(settings) <-
           Plugins.values(module).settings do
      settings |> struct() |> Map.has_key?(:answered_by)
    else
      _no_such_step -> false
    end
  end

  @doc "`draft` with each step that asks and names nobody set to the workflow's people; unchanged when there are none."
  @spec put(map()) :: map()
  def put(%{} = draft) when not is_struct(draft) do
    case of(draft) do
      [] -> draft
      people -> draft |> Shapes.to_data() |> filled(people)
    end
  end

  def put(draft), do: draft

  # A draft whose steps are of the wrong kind is built as it is, for its own error says which.
  defp filled(%{"steps" => steps} = data, people) when is_list(steps) do
    now = Enum.map(steps, &fill(&1, people))

    case for {%{"id" => id} = step, was} <- Enum.zip(now, steps), step != was, do: id do
      [] -> data
      ids -> data |> Map.put("steps", now) |> put_in(["metadata", @filled], ids)
    end
  end

  defp filled(data, _people), do: data

  @doc "The step a definition holds as its draft had it, `filled` the ids `put/1` filled."
  @spec out(map(), [String.t()]) :: map()
  def out(%{"id" => id, "settings" => %{} = settings} = step, filled) do
    case id in filled do
      true -> %{step | "settings" => Map.delete(settings, "answered_by")}
      false -> step
    end
  end

  def out(step, _filled), do: step
end
