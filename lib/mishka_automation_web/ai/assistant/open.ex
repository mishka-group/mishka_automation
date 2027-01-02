# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AI.Assistant.Open do
  @moduledoc """
  What the Assistant tab needs of the editor it is drawn in (`MishkaAutomationWeb.AI.AssistantTab`),
  the same for the workflow builder's session (`MishkaCmsBuilder.DocumentSession`) and the page
  editor's (`MishkaCmsBuilder.EditorSession`): what the talk is about, whether this page may change it,
  what the person has chosen, and how a part is shown and an answer taken back.
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.PageChanged
  alias MishkaAutomation.Topics
  alias MishkaCmsBuilder.{Assistant, DocumentSession, EditorSession, Graph}
  alias MishkaCmsBuilderWeb.Live.{KindHost, Panels}
  alias MishkaCmsCore.Runtime.Authoring.Tree

  @type session :: DocumentSession.t() | EditorSession.t()

  @doc "What the talk is about, as `MishkaAutomation.AI.Assistant` takes it."
  @spec document(session()) :: %{kind: String.t(), id: String.t(), token: String.t()}
  def document(session),
    do: %{kind: Assistant.editor(session), id: session.resource_id, token: session.token}

  @doc "Whether `session` is a document of the page editor, not a workflow."
  @spec page?(session()) :: boolean()
  def page?(session), do: is_struct(session, EditorSession)

  @doc "How the draft is saved: `:waits` for the next save, `:saved`, or `:none` while nothing was changed."
  @spec saved(session()) :: :waits | :saved | :none
  def saved(%{dirty?: true}), do: :waits
  def saved(%{saved_at: nil}), do: :none
  def saved(_session), do: :saved

  @doc """
  Why this page may not change what is open, or nil, from what the page hands its tab: the `session`,
  `editable?` and `locked`, the sentence that says why not. A page says to its session that it is locked
  only once it is drawn (`MishkaCmsBuilder.DocumentSession.lock/2`), so the session is not asked.
  """
  @spec locked(%{
          required(:session) => session(),
          required(:editable?) => boolean(),
          optional(atom()) => term()
        }) :: String.t() | nil
  def locked(%{session: %EditorSession{stage: :published}}),
    do: gettext("The editor stands on Published. Switch to Draft to ask.")

  def locked(%{session: %EditorSession{}}), do: nil
  def locked(%{editable?: true}), do: nil
  def locked(%{locked: "" <> sentence}), do: sentence

  def locked(_unsaid),
    do: gettext("Another page edits this draft now. Take it at the top to ask here.")

  @doc """
  The step or the element the person has chosen, `%{"step" => id, "name" => name}`, an element with its
  `"tag"` too, as the canvas names it (`<header>`), or nil when it is none, or the one they said is not
  meant (`whole`).
  """
  @spec about(session(), String.t() | nil) :: map() | nil
  def about(%DocumentSession{selection: {:node, id}} = session, whole) when id != whole,
    do: part(session, id)

  def about(%EditorSession{selection: "" <> id} = session, whole) when id != whole,
    do: part(session, id)

  def about(_session, _whole), do: nil

  @doc "The same words for the part `id`, chosen or not; nil for none, and for one the draft has no more."
  @spec part(session(), String.t() | nil) :: map() | nil
  def part(%DocumentSession{document: document}, "" <> id) do
    case Graph.get(document, id) do
      %Graph.Node{type: "trigger"} -> nil
      %Graph.Node{label: label} -> %{"step" => id, "name" => label || id}
      _gone -> nil
    end
  end

  def part(%EditorSession{tree: tree}, "" <> id) do
    case PageChanged.name(tree, id) do
      nil -> nil
      name -> %{"step" => id, "name" => name, "tag" => tag(tree, id)}
    end
  end

  def part(_session, _id), do: nil

  @doc """
  What a finding the editor hands on is about: its `rule`, and under `parts` every step, start, group and
  pipe it holds for, by id and name. The first one is also its own `name`, and a step's its `step`, as
  `part/2` says them. nil when the wish names no part of the draft and no rule.
  """
  @spec found(session(), map()) :: map() | nil
  def found(%DocumentSession{document: document} = session, %{targets: targets} = wish)
      when is_list(targets) do
    parts = Enum.flat_map(targets, &named(document, &1))
    step = Enum.find_value(parts, &(&1["step"] && part(session, &1["step"])))

    %{
      "rule" => wish[:rule],
      "parts" => parts,
      "name" => parts |> List.first(%{}) |> Map.get("name")
    }
    |> Map.merge(step || %{})
    |> Map.reject(fn {_key, value} -> value in [nil, []] end)
    |> then(&if(&1 != %{}, do: &1))
  end

  def found(session, wish), do: part(session, wish[:node_id])

  defp named(document, {type, id}) do
    case {type, Graph.get(document, id)} do
      {_type, nil} ->
        []

      {:node, %Graph.Node{type: "trigger"} = node} ->
        [%{"start" => id, "name" => node.label || id}]

      {:node, node} ->
        [%{"step" => id, "name" => node.label || id}]

      {:container, group} ->
        [%{"group" => id, "name" => group.label || id}]

      {:edge, pipe} ->
        [%{"pipe" => id, "name" => "#{pipe.from} → #{pipe.to}"}]
    end
  end

  # Words have no tag of their own: theirs is that of the element they stand in.
  defp tag(tree, id) do
    case Tree.get(tree, id) do
      %{kind: :text, parent_id: "" <> parent} -> tag(tree, parent)
      node -> Panels.selection_tag(node)
    end
  end

  @doc """
  Has the page hand the component `module` with the id `id` what is said in the talk. The workflow
  builder's page hears the topic already; the page editor's hears what its tabs subscribe to.
  """
  @spec listens(session(), module(), String.t()) :: :ok
  def listens(%DocumentSession{}, module, id) do
    send(self(), {:automation_listens, {module, id}})
    :ok
  end

  def listens(%EditorSession{resource_id: record_id}, module, id) do
    [topic] = Topics.assistant(record_id)
    Phoenix.PubSub.unsubscribe(MishkaCmsCore.PubSub, topic)
    :ok = Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, topic)
    Assistant.hear(module, id)
  end

  @doc "Chooses the part `id` in the editor and brings it into view; `:gone` when it is not there any more."
  @spec show(session(), String.t(), String.t()) :: :ok | :gone
  def show(%DocumentSession{document: document, token: token}, part, id) do
    type = %{"step" => :node, "group" => :container, "pipe" => :edge}[part]

    case type && Graph.get(document, id) do
      nil ->
        :gone

      _there ->
        {:ok, _session} = DocumentSession.select(token, {type, id}, :canvas)
        KindHost.reveal(id)
    end
  end

  def show(%EditorSession{tree: tree, token: token}, _element, id) do
    case is_map_key(tree.nodes, id) do
      false ->
        :gone

      true ->
        {:ok, _session} = EditorSession.select(token, id, :panel)
        :ok
    end
  end

  @doc "Takes back every step from the newest to `first`, the first one an answer made."
  @spec take_back(session(), String.t()) :: {:ok, session()} | {:error, term()} | :gone
  def take_back(%{past: past} = session, first) do
    case Enum.find_index(past, &(&1.id == first)) do
      nil -> :gone
      at -> undone(session, at + 1)
    end
  end

  defp undone(%DocumentSession{token: token, past: past}, steps),
    do: DocumentSession.go_to(token, length(past) - steps)

  # The page editor goes back a step at a time.
  defp undone(%EditorSession{token: token}, steps) do
    Enum.reduce_while(1..steps, :gone, fn _step, _before ->
      case EditorSession.undo(token) do
        {:ok, session} -> {:cont, {:ok, session}}
        refused -> {:halt, refused}
      end
    end)
  end
end
