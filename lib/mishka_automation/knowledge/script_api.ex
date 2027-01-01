# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.ScriptApi do
  @moduledoc """
  Knowledge inside a workflow's Lua script step (#240), added on `"automation:script_api"` by
  `MishkaAutomation.Hooks.KnowledgeScriptApi`, as any extension's functions are:

    * `knowledge.search(question, options)`: the notes the run may read, best first, through the
      one door of search (`MishkaAutomation.Knowledge.search/3`) as the run's actor, the run's
      step as the reader its job keeps (`MishkaAutomation.Knowledge.RunReaders`, `caller: :lua`), so the
      step's own notes come first and the search widens only to `widest` (`"site"` unless named;
      `"project"`, `"workflow"`, `"run"` or `"step"`). `options` also takes `limit` (8 unless
      named, at most 50) and `memory_ids`. Answers `{ mode, hits = { { title, passage, score,
      scope, from_outside, cite } }, said }` (`said` why it searched by words alone, or kept its first order,
      while a budget has no room or a provider is down), or `nil` and a sentence. The search's own work (the question's vector,
      the space's centre, the rows it ranks) counts against neither the script's memory nor its
      time (`MishkaAutomation.Script.uncounted/2`): a search on a 3,072-dimension space runs in a
      2 MB script (#251), and a cold question the provider takes over a second to embed does not
      stop a 1 s script (#252); the step's log says how long the search waited.
    * `knowledge.save(note)`: keeps a note as the run's actor (`MishkaAutomation.KnowledgeNote
      :add`, a master's `:master_add`): `title`, `text`, and `scope` (`"run"` unless named), with
      `tags`, `summary`, `source`, `kind`, and `memory_id` (the run's project memory unless
      named). The run's ids fill what the scope names. A note a run keeps is an agent's: it waits
      for a person while the memory says so (`bot_notes_wait`). Answers `{ id, state, said }`
      (`state` is `"needs_approval"` when it waits, `said` the same in words), or `nil` and a
      sentence. In a sandbox run it keeps
      nothing: it answers `{ state = "recorded", title, memory_id, scope }` with no id and logs a
      line, as Keep a note writes down what it would keep.

          local found = assert(knowledge.search("refund policy", { limit = 3, widest = "project" }))
          if #found.hits == 0 then
            return assert(knowledge.save({ title = "No refund policy yet", text = "Asked on " .. input().input.date }))
          end
          return found.hits[1].passage

  Outside a run (a Test run in the Builder) the actor reads on the site with no run's scopes, and a
  save needs its `memory_id`; a Test run's save is rolled back with the rest of what it wrote.
  Every policy holds: a script never reads or writes more than its run's actor. A rule of the
  site's "Never allowed, at any level" that names `knowledge.search` or `knowledge.save` holds for
  the script's function as for the step type and the tool of that name.
  """

  use Lua.API, scope: "knowledge"
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Hub.{Call, Rules}
  alias MishkaAutomation.Knowledge
  alias MishkaAutomation.Knowledge.{BeforeSave, RunReaders}
  alias MishkaAutomation.{KnowledgeMemory, KnowledgeNote, Script}
  alias MishkaAutomation.Script.Tables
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
           "Keeps a note as the run's person, in the project's memory unless memory_id names another; it waits for a person while the memory says so. Answers its id, its state and said (the state in words), or nil and why."
         )}
    }

  deflua search(question), lua do
    question |> searched(%{}, lua) |> answered(lua)
  end

  deflua search(question, options), lua do
    question |> searched(decoded(options, lua), lua) |> answered(lua)
  end

  deflua save(note), lua do
    case note |> decoded(lua) |> saved(lua) do
      {:recorded, value, logged} -> answered({:ok, value}, logged)
      answer -> answered(answer, lua)
    end
  end

  # The search's own work (the question's vector, the space's centre, the arms' rows) counts
  # against neither the script's memory nor its clock (`Script.uncounted/2`): only the hits it
  # answers do.
  defp searched(question, options, lua) when is_binary(question) do
    given = Script.given(lua)

    fn ->
      with {:ok, reader, _origin} <- reader(given),
           :ok <- allowed("knowledge.search", reader) do
        question
        |> Knowledge.search(reader,
          limit: options["limit"],
          widest: Map.get(@widest, options["widest"], :site),
          memories: options["memory_ids"]
        )
        |> hits()
      end
    end
    |> Script.uncounted("knowledge.search")
  end

  defp searched(_question, _options, _lua),
    do: {:error, gettext("knowledge.search needs a question.")}

  defp hits({:ok, found}) do
    if Enum.any?(found.hits, & &1.from_outside), do: Script.heard_outside()

    {:ok,
     %{
       mode: found.mode,
       said: found.said,
       hits:
         Enum.map(found.hits, fn hit ->
           %{
             title: hit.title,
             passage: hit.cite.passage,
             score: hit.score,
             scope: hit.scope,
             from_outside: hit.from_outside,
             cite: Map.delete(hit.cite, :piece_id)
           }
         end)
     }}
  end

  defp hits(refused), do: refused

  defp saved(note, _lua) when map_size(note) == 0,
    do: {:error, gettext("knowledge.save takes the note as a table.")}

  defp saved(note, lua) do
    given = Script.given(lua)

    with {:ok, reader, origin} <- reader(given, &RunReaders.to_keep/2),
         :ok <- allowed("knowledge.save", reader),
         input = note |> Map.take(@note) |> filled(reader),
         {:ok, input} <- memory(input, reader) do
      case given[:sandbox] do
        true -> recorded(input, lua)
        _real -> input |> kept(reader, origin) |> stated()
      end
    end
  end

  # A sandbox run writes down the note it would keep, as Keep a note does, and keeps nothing: the
  # script's log says so, and the answer has no id.
  defp recorded(input, lua) do
    line =
      gettext("knowledge.save in the sandbox: recorded, not kept: \"{$title}\"",
        title: input["title"] || ""
      )

    logged =
      case Lua.call_function(lua, [:print], [line]) do
        {:ok, _none, printed} -> printed
        {:error, _exception, _lua} -> lua
      end

    {:recorded,
     %{
       id: nil,
       state: "recorded",
       title: input["title"],
       memory_id: input["memory_id"],
       scope: input["scope"]
     }, logged}
  end

  # The run's step reads as the run, through the reader its job keeps
  # (`MishkaAutomation.Knowledge.RunReaders`).
  defp reader(given, reader \\ &RunReaders.for_step/2)

  defp reader(%{actor: nil}, _reader),
    do: {:error, gettext("The run has no person to act as.")}

  defp reader(given, reader) do
    with {:ok, made} <- reader.(given, :lua), do: {:ok, made.reader, made.origin}
  end

  # A script is no way around what the site never allows a workflow (`MishkaAutomation.BlockRule`):
  # each function goes by the name its step type and its tool have.
  defp allowed(name, %{site_id: site_id}) do
    called = %{name: name}

    case site_id |> Rules.of({:workflow, nil}) |> Rules.never_allowed(called) do
      nil -> :ok
      rule -> {:error, Call.blocked_text(called, rule)}
    end
  end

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

  defp kept(input, reader, origin) do
    context = %{
      shared: (origin && %{automation_origin: origin}) || %{},
      from_outside: Script.from_outside?()
    }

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

  defp stated({:ok, note}),
    do:
      {:ok,
       %{id: note.id, state: note.state, said: BeforeSave.said(note.state == :needs_approval)}}

  defp stated({:error, error}),
    do: {:error, MishkaGervaz.Errors.format_flash_message(error, KnowledgeNote)}

  defp decoded(nil, _lua), do: %{}

  defp decoded(table, lua) when is_table(table) do
    case Tables.decode(lua, table) do
      %{} = map -> map
      _list -> %{}
    end
  end

  defp decoded(_value, _lua), do: %{}

  defp answered({:ok, value}, lua),
    do: Enum.map_reduce([AshLua.Encoder.encode_result(value)], lua, &Tables.encode(&2, &1))

  defp answered({:error, sentence}, lua) when is_binary(sentence),
    do: Enum.map_reduce([nil, sentence], lua, &Lua.encode!(&2, &1))

  defp answered({:error, _error}, lua),
    do: Enum.map_reduce([nil, gettext("Knowledge could not answer.")], lua, &Lua.encode!(&2, &1))
end
