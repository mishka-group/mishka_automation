# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.ScriptApi do
  @moduledoc """
  Knowledge inside a workflow's Lua script step (#240), added on `"automation:script_api"` by
  `MishkaAutomation.Hooks.KnowledgeScriptApi`, as any extension's functions are:

    * `knowledge.search(question, options)`: the notes the run may read, best first, through the
      one door of search (`MishkaAutomation.Knowledge.search/3`) as the run's actor, the run's
      step as the reader (`MishkaAutomation.Knowledge.Reader.for_run/4`, `caller: :lua`), so the
      step's own notes come first and the search widens only to `widest` (`"site"` unless named;
      `"project"`, `"workflow"`, `"run"` or `"step"`). `options` also takes `limit` (8 unless
      named, at most 50) and `memory_ids`. Answers `{ mode, hits = { { title, passage, score,
      scope, cite } } }`, or `nil` and a sentence.
    * `knowledge.save(note)`: keeps a note as the run's actor (`MishkaAutomation.KnowledgeNote
      :add`, a master's `:master_add`): `title`, `text`, and `scope` (`"run"` unless named), with
      `tags`, `summary`, `source`, `kind`, and `memory_id` (the run's project memory unless
      named). The run's ids fill what the scope names. A note a run keeps is an agent's: it waits
      for a person while the memory says so (`bot_notes_wait`). Answers `{ id, state }` (`state`
      is `"needs_approval"` when it waits), or `nil` and a sentence.

          local found = assert(knowledge.search("refund policy", { limit = 3, widest = "project" }))
          if #found.hits == 0 then
            return assert(knowledge.save({ title = "No refund policy yet", text = "Asked on " .. input().input.date }))
          end
          return found.hits[1].passage

  Outside a run (a Test run in the Builder) the actor reads on the site with no run's scopes, and a
  save needs its `memory_id`; a Test run's save is rolled back with the rest of what it wrote.
  Every policy holds: a script never reads or writes more than its run's actor.
  """

  use Lua.API, scope: "knowledge"
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Engine.Origin
  alias MishkaAutomation.Knowledge
  alias MishkaAutomation.Knowledge.Reader
  alias MishkaAutomation.{KnowledgeMemory, KnowledgeNote, Run, Script}
  alias MishkaCmsCore.Accounts.AdminSite

  @widest %{
    "site" => :site,
    "project" => :project,
    "workflow" => :workflow,
    "run" => :run,
    "step" => :step
  }
  @note ~w(memory_id title text kind scope tags summary source language project_id workflow_id run_id step_id)

  @doc """
  What each function does, for the Builder's help (`MishkaAutomation.Script.Help`): the function's
  name, to how it is called and what it does, in the person's language.
  """
  @spec help() :: %{String.t() => {String.t(), String.t()}}
  def help,
    do: %{
      "search" =>
        {"knowledge.search(question, { limit = 8, widest = \"site\" })",
         gettext(
           "Searches the notes the run may read, its step's own first: answers mode and hits, each with its title, passage, score and citation, or nil and why."
         )},
      "save" =>
        {"knowledge.save({ title = …, text = …, scope = \"run\", tags = {} })",
         gettext(
           "Keeps a note as the run's person, in the project's memory unless memory_id names another; it waits for a person while the memory says so. Answers its id and state, or nil and why."
         )}
    }

  deflua search(question), lua do
    question |> searched(%{}, lua) |> answered(lua)
  end

  deflua search(question, options), lua do
    question |> searched(decoded(options, lua), lua) |> answered(lua)
  end

  deflua save(note), lua do
    note |> decoded(lua) |> saved(lua) |> answered(lua)
  end

  defp searched(question, options, lua) when is_binary(question) do
    with {:ok, reader, _run} <- reader(Script.given(lua)) do
      question
      |> Knowledge.search(reader,
        limit: options["limit"],
        widest: Map.get(@widest, options["widest"], :site),
        memories: options["memory_ids"]
      )
      |> hits()
    end
  end

  defp searched(_question, _options, _lua),
    do: {:error, gettext("knowledge.search needs a question.")}

  defp hits({:ok, found}),
    do:
      {:ok,
       %{
         mode: found.mode,
         hits:
           Enum.map(found.hits, fn hit ->
             %{
               title: hit.title,
               passage: hit.cite.passage,
               score: hit.score,
               scope: hit.scope,
               cite: Map.delete(hit.cite, :piece_id)
             }
           end)
       }}

  defp hits(refused), do: refused

  defp saved(note, _lua) when map_size(note) == 0,
    do: {:error, gettext("knowledge.save takes the note as a table.")}

  defp saved(note, lua) do
    given = Script.given(lua)

    with {:ok, reader, run} <- reader(given),
         input = note |> Map.take(@note) |> filled(reader),
         {:ok, input} <- memory(input, reader) do
      input |> kept(reader, run) |> stated()
    end
  end

  defp reader(%{actor: nil}), do: {:error, gettext("The run has no person to act as.")}

  defp reader(%{actor: actor, site_id: site_id, run_id: run_id, step_id: step_id})
       when is_binary(run_id) do
    with {:ok, run} <- Ash.get(Run, run_id, tenant: site_id, authorize?: false),
         {:ok, reader} <- Reader.for_run(run, step_id, actor, :lua),
         do: {:ok, reader, run}
  end

  defp reader(%{actor: actor, site_id: site_id}) when is_binary(site_id) do
    with {:ok, reader} <- Reader.new(actor, site_id: site_id, caller: :lua),
         do: {:ok, reader, nil}
  end

  defp reader(_given), do: {:error, gettext("Knowledge is read only inside a run.")}

  defp filled(input, reader) do
    input
    |> Map.put_new("scope", (reader.run_id && "run") || "site")
    |> Map.put_new("project_id", reader.project_id)
    |> Map.put_new("workflow_id", reader.workflow_id)
    |> Map.put_new("run_id", reader.run_id)
    |> Map.put_new("step_id", reader.step_id)
  end

  defp memory(%{"memory_id" => id} = input, _reader) when is_binary(id), do: {:ok, input}
  defp memory(%{"scope" => "personal"} = input, _reader), do: {:ok, input}

  defp memory(input, %{project_id: project_id, site_id: site_id}) when is_binary(project_id) do
    KnowledgeMemory
    |> Ash.Query.filter(origin == :project and project_id == ^project_id)
    |> Ash.Query.select([:id])
    |> Ash.read_one(tenant: site_id, authorize?: false)
    |> case do
      {:ok, %{id: id}} -> {:ok, Map.put(input, "memory_id", id)}
      _none -> {:error, gettext("Name the memory_id to keep the note in.")}
    end
  end

  defp memory(_input, _reader), do: {:error, gettext("Name the memory_id to keep the note in.")}

  defp kept(input, reader, run) do
    context = %{shared: (run && %{automation_origin: Origin.of_run(run)}) || %{}}

    input
    |> changeset(reader, AdminSite.master?(reader.actor), context)
    |> Ash.create()
  end

  defp changeset(input, reader, true, context),
    do:
      Ash.Changeset.for_create(
        KnowledgeNote,
        :master_add,
        Map.put(input, "site_id", reader.site_id),
        actor: reader.actor,
        context: context
      )

  defp changeset(input, reader, false, context),
    do:
      Ash.Changeset.for_create(KnowledgeNote, :add, input,
        actor: reader.actor,
        tenant: reader.site_id,
        context: context
      )

  defp stated({:ok, note}), do: {:ok, %{id: note.id, state: note.state}}

  defp stated({:error, error}),
    do: {:error, MishkaGervaz.Errors.format_flash_message(error, KnowledgeNote)}

  defp decoded(nil, _lua), do: %{}

  defp decoded(table, lua) when is_table(table) do
    case lua |> Lua.decode!(table) |> AshLua.Encoder.decode_input() do
      %{} = map -> map
      _list -> %{}
    end
  end

  defp decoded(_value, _lua), do: %{}

  defp answered({:ok, value}, lua),
    do: Enum.map_reduce([AshLua.Encoder.encode_result(value)], lua, &Lua.encode!(&2, &1))

  defp answered({:error, sentence}, lua) when is_binary(sentence),
    do: Enum.map_reduce([nil, sentence], lua, &Lua.encode!(&2, &1))

  defp answered({:error, _error}, lua),
    do: Enum.map_reduce([nil, gettext("Knowledge could not answer.")], lua, &Lua.encode!(&2, &1))
end
