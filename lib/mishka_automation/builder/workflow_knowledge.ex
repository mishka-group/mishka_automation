# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.WorkflowKnowledge do
  @moduledoc """
  "Knowledge" in the builder's Workflow tab (#241): the memories the workflow's Knowledge steps
  read and the one they keep notes in (`MishkaAutomation.Workflow.Definition.Knowledge`), two
  gervaz search comboboxes of the memories the person may read (read once when the tab opens,
  `memories` in the defaults), saved as you type (`MishkaAutomation.Builder.Typed`), one undo step
  each.

  The choice rides in the builder graph's `meta` under `"draft"`, as the inputs do
  (`MishkaAutomation.Builder.WorkflowInputs`), so a version keeps what its runs read. None picked
  reads every memory the run's person may read and keeps notes in the project's memory; a step
  may narrow both (`MishkaAutomation.Knowledge.StepMemories`).
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.{KnowledgeSetup, Typed, WorkflowInputs}

  mishka_gervaz do
    form do
      identity do
        name :workflow_knowledge
      end

      source do
        actions do
          create :keep
          read :read
        end

        access :update, false
      end

      fields do
        field :reads, :relation do
          readonly &WorkflowInputs.looking?/1
          mode :search_multi
          options &KnowledgeSetup.memories/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Knowledge it reads") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the memories by name") end
            empty_text fn -> dgettext("mishka_gervaz", "No memory you may read matches") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Its searches look only here. None picked reads every memory the run's person may read."
              )
            end
          end
        end

        field :writes, :relation do
          readonly &WorkflowInputs.looking?/1
          mode :search
          options &KnowledgeSetup.writable/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Knowledge it writes") end
            placeholder fn -> dgettext("mishka_gervaz", "The project's memory") end

            empty_text fn ->
              dgettext("mishka_gervaz", "No memory you may keep notes in matches")
            end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Where its Keep a note steps keep notes, unless a step names another. Only a memory you may keep notes in is offered."
              )
            end
          end
        end
      end

      hooks do
        on_validate &Typed.changed/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  @doc ~S'The Knowledge choice a builder graph holds, `%{"reads" => ids, "writes" => id}`.'
  @spec of(map()) :: map()
  def of(document) do
    case get_in(document.meta || %{}, ["draft", "knowledge"]) do
      %{} = knowledge ->
        %{"reads" => List.wrap(knowledge["reads"]), "writes" => knowledge["writes"]}

      _none ->
        %{"reads" => [], "writes" => nil}
    end
  end

  @doc "The choice the form's picks make: blanks dropped, no memory twice."
  @spec from_values(map(), map()) :: map()
  def from_values(values, was) do
    reads =
      case values do
        %{"reads" => ids} -> ids |> List.wrap() |> Enum.reject(&(&1 in [nil, ""])) |> Enum.uniq()
        _unsent -> was["reads"]
      end

    writes =
      case values do
        %{"writes" => id} when id in [nil, ""] -> nil
        %{"writes" => id} when is_binary(id) -> id
        %{"writes" => [id | _rest]} when is_binary(id) and id != "" -> id
        %{"writes" => _cleared} -> nil
        _unsent -> was["writes"]
      end

    %{"reads" => reads, "writes" => writes}
  end

  @doc "The graph op that keeps `knowledge` in `document`'s draft, or none when it is unchanged."
  @spec op(map(), map()) :: [map()]
  def op(document, knowledge) do
    case of(document) == knowledge do
      true ->
        []

      false ->
        graph = MishkaCmsBuilder.Graph.dump(document)
        meta = graph.meta || %{}
        draft = Map.put(meta["draft"] || %{}, "knowledge", knowledge)
        [%{"kind" => "replace", "graph" => %{graph | meta: Map.put(meta, "draft", draft)}}]
    end
  end

  actions do
    defaults [:read]

    create :keep do
      accept [:reads, :writes]
      manual Typed.Kept
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :reads, {:array, :string}, public?: true, default: []
    attribute :writes, :string, public?: true
  end
end
