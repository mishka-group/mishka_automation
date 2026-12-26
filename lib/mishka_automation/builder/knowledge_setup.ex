# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.KnowledgeSetup do
  @moduledoc """
  The Setup of a Search Knowledge step (`MishkaAutomation.StepType.KnowledgeSearch`, #241):
  "Memories it reads", a gervaz search combobox of the memories the person may read, each with the
  database that keeps its notes (read once when the step is chosen, `memories` in the defaults,
  searched and paged in memory), then its
  question, how wide it reads and how many hits, as `MishkaAutomation.Builder.StepSetup` draws
  them, saved as you type (`MishkaAutomation.Builder.Typed`).

  None picked reads every memory the workflow reads. While the builder looks at a snapshot the
  form shows its values and offers no change.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  require Ash.Expr
  require Ash.Query

  alias MishkaAutomation.Builder.{AskSetup, KnowledgeSetup, Typed}
  alias MishkaAutomation.Knowledge.Systems
  alias MishkaAutomation.Resources.Checks.KnowledgeReach
  alias MishkaAutomationWeb.Pickers

  mishka_gervaz do
    form do
      identity do
        name :knowledge_setup
      end

      source do
        actions do
          create :keep
          read :read
        end

        access :update, false
      end

      fields do
        field :memory_ids, :relation do
          readonly &AskSetup.looking?/1
          mode :search_multi
          options &KnowledgeSetup.memories/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Memories it reads") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the memories by name") end
            empty_text fn -> dgettext("mishka_gervaz", "No memory you may read matches") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "None picked reads every memory the workflow reads. A run still reads only what its person may."
              )
            end
          end
        end

        field :settings, :key_map do
          live_errors true
          readonly &AskSetup.looking?/1
          options fn state -> Typed.people_keys(state.defaults, :memory_ids) end

          ui do
            label fn -> dgettext("mishka_gervaz", "What it searches") end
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

  @doc """
  The memories the form offers, `{label, id}`: the ones its defaults hold (read once when the
  step was chosen), else `choices/1` of its defaults.
  """
  @spec memories(map()) :: [{String.t(), String.t()}]
  def memories(%{defaults: %{memories: memories}}) when is_list(memories), do: memories
  def memories(%{defaults: defaults}), do: choices(defaults)
  def memories(_state), do: []

  @doc """
  The memories of `context` (`:site_id`, `:actor`) the person may read, as `{label, id}`, for a
  memory picker of a workflow or a step: `labelled/1` of `readable/1`, one query.
  """
  @spec choices(map()) :: [{String.t(), String.t()}]
  def choices(context), do: context |> readable() |> labelled()

  @doc """
  The memories of `context` (`:site_id`, `:actor`) the person may read, `%{id, name, system}`,
  by name; one query. A notebook is not offered: a run never reads a personal memory
  (`MishkaAutomation.Knowledge.RunReaders`). A master with no site, or a site they may not read,
  has none.
  """
  @spec readable(map()) :: [%{id: String.t(), name: String.t(), system: String.t()}]
  def readable(%{site_id: site_id, actor: actor}) when is_binary(site_id) and is_map(actor) do
    MishkaAutomation.KnowledgeMemory
    |> Ash.Query.filter(kind != :personal)
    |> read_named(site_id, actor)
  end

  def readable(_context), do: []

  @doc """
  Memories as a picker offers them, `{label, id}`: the name and the system that keeps the notes
  (`MishkaAutomation.Knowledge.Systems.named/2`), "Support docs · Built in (Postgres with
  pgvector)", so a person sees which database each one reads.
  """
  @spec labelled([map()]) :: [{String.t(), String.t()}]
  def labelled(memories), do: Enum.map(memories, &{Systems.named(&1.name, &1.system), &1.id})

  defp read_named(query, site_id, actor) do
    query
    |> Ash.Query.select([:id, :name, :system])
    |> Ash.Query.calculate(:slug, :string, Ash.Expr.expr(project.slug))
    |> Ash.Query.sort(name: :asc, id: :asc)
    |> Ash.read(tenant: site_id, actor: actor, page: false)
    |> case do
      {:ok, memories} ->
        Enum.map(memories, fn memory ->
          named = %{name: to_string(memory.name), project: memory.calculations}
          %{id: memory.id, name: Pickers.memory_name(named), system: memory.system}
        end)

      {:error, _not_allowed} ->
        []
    end
  end

  @doc """
  The memories a Keep a note step may name, `{label, id}`: the ones its defaults hold (read once
  when the step was chosen), else `writable_choices/1` of its defaults.
  """
  @spec writable(map()) :: [{String.t(), String.t()}]
  def writable(%{defaults: %{writable: writable}}) when is_list(writable), do: writable
  def writable(%{defaults: defaults}), do: writable_choices(defaults)
  def writable(_state), do: []

  @doc """
  The memories of `context` (`:site_id`, `:actor`) the person may keep notes in, as `{label, id}`
  (`labelled/1`), for "Keep it in" and "Knowledge it writes": the rule a note's add asks of its
  memory (`MishkaAutomation.Resources.Checks.KnowledgeReach.writable/1`), no memory of a linked
  system (it keeps no notes) and no notebook, since a run never writes a personal memory. One
  query.
  """
  @spec writable_choices(map()) :: [{String.t(), String.t()}]
  def writable_choices(%{site_id: site_id, actor: actor})
      when is_binary(site_id) and is_map(actor) do
    linked = Enum.map(MishkaAutomation.Knowledge.Source.linked(), & &1.source.key)

    MishkaAutomation.KnowledgeMemory
    |> Ash.Query.filter(^KnowledgeReach.writable(actor))
    |> Ash.Query.filter(kind != :personal and system not in ^linked)
    |> read_named(site_id, actor)
    |> labelled()
  end

  def writable_choices(_context), do: []

  actions do
    defaults [:read]

    create :keep do
      accept [:memory_ids, :settings]
      manual Typed.Kept
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :memory_ids, {:array, :string}, public?: true
    attribute :settings, :map, public?: true
  end
end
