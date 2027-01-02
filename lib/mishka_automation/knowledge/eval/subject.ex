# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Eval.Subject do
  @moduledoc """
  What Knowledge's suite tests (`knowledge.search`, a `MishkaAutomation.Evals.Subject`): a question
  in, the first ten hits out, through the same door every search takes
  (`MishkaAutomation.Knowledge.Search.outcome/3`, `log: false`, so no search is counted as a
  person's).

  It reads as the suite's reader, a person (`MishkaAutomation.Knowledge.Reader`, `caller: :eval`,
  `personal: false`), so a note is found only where that person may find it, and never in a
  personal note: everyone who reads the suite reads its results (ADR 0037).

  An example's input is its `"question"` and where it is asked: `"memory_id"`, the memories of a
  linked `"source"`, or every memory the reader reads. A memory the reader may not read finds
  nothing; one that is not here any more is no result, for it says nothing of search.

  The outcome's `hits` are the hits of the site's own search (words and meaning when it has a space,
  and its reranker), each with the ids, the title and the address an expected one is matched by and
  never the text of a note. Beside them, `words` holds the hits of words alone in a run with a
  space, and `unranked` the same search without the reranker on a site that picked one (#243).

  A run asked with `%{"space_id" => id}` reads that space, before it goes live; any other the live
  one. A search that could not use the model it is judged by ends the run with its sentence, rather
  than give a space the marks of its words.

  One search an example (two with a space, one more with a reranker), and four reads to prepare: the
  reader, their memories, the site's memories and its space.
  """

  use MishkaAutomation.Evals.Subject,
    key: "knowledge.search",
    label: "Knowledge search",
    summary: "Asks a question as a person and reads the first ten hits.",
    part: :knowledge,
    work: "questions",
    readers: [
      "admin:dashboard:automation:knowledge",
      "admin:api:automation:knowledge",
      "admin:dashboard:automation:knowledge:write",
      "admin:api:automation:knowledge:write",
      "admin:dashboard:automation:knowledge:memory",
      "admin:api:automation:knowledge:memory",
      "admin:dashboard:automation:knowledge:share",
      "admin:api:automation:knowledge:share"
    ],
    managers: [
      "admin:dashboard:automation:knowledge:memory",
      "admin:api:automation:knowledge:memory"
    ],
    stops: [:space],
    changes: "new notes",
    case_form: MishkaAutomation.Knowledge.Eval.CaseForm,
    span: [:mishka_cms, :automation_knowledge, :eval]

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.Knowledge.{Embedding, Eval, Reader, Reranker, Search, Spaces}
  alias MishkaAutomation.{KnowledgeMemory, KnowledgeSpace}
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @limit 10

  @impl true
  def suite,
    do: %{
      name: gettext("Knowledge search"),
      proves: gettext("Search finds the right note for a question, within the first three hits."),
      stops: :space
    }

  @impl true
  def prepare(suite, asked) do
    space = space(suite.site_id, asked["space_id"])

    with {:ok, reader} <- reader(suite),
         :ok <- answers(space) do
      reranker = reranker(suite.site_id)

      {:ok,
       %{
         state: %{
           reader: reader,
           space: space,
           reranked?: reranker != nil,
           memories: memories(suite.site_id)
         },
         version: [Eval.settings_key(), space && space.id, reranker],
         reader_id: reader.actor.id,
         model: space && space.model,
         about: %{
           mode: if(space, do: :hybrid, else: :words),
           space_id: space && space.id,
           reranker: reranker
         }
       }}
    end
  end

  defp reader(%{reader_id: nil}),
    do:
      {:error, said(gettext_noop("It reads as nobody yet. Run it once by hand to read as you."))}

  defp reader(suite) do
    with {:ok, user} <- Ash.get(MishkaCmsCore.Accounts.User, suite.reader_id, authorize?: false),
         user = AccessPermissions.with_permissions(user),
         true <- reads?(user),
         {:ok, reader} <- Reader.new(user, site_id: suite.site_id, caller: :eval, personal: false) do
      {:ok, reader}
    else
      false ->
        {:error, said(gettext_noop("The person it reads as may not read Knowledge any more."))}

      {:error, sentence} when is_binary(sentence) ->
        {:error, sentence}

      _missing ->
        {:error, said(gettext_noop("The person it reads as is not here any more."))}
    end
  end

  # A space whose model cannot be asked would give every question the hits of words alone.
  defp answers(nil), do: :ok

  defp answers(space) do
    case Embedding.usable(space) do
      {:ok, _embedder, _model} ->
        :ok

      {:unusable, why} ->
        {:error, said(gettext_noop("Search by meaning cannot ask its model. {$why}"), why: why)}
    end
  end

  @impl true
  def remedy(suite) do
    with %{} = space <- Spaces.live(suite.site_id),
         {:unusable, _why} <- Embedding.usable(space) do
      path = Routes.settings_path("knowledge", "settings-knowledge-embeddings")
      %{label: gettext("Open the model for embeddings"), path: path}
    else
      _answers -> nil
    end
  end

  defp reads?(user) do
    AdminSite.master?(user) or
      AccessPermissions.match?(user, %{}, permissions: __contract_values__().readers)
  end

  # The space it reads: the one it was asked to try, else the live one.
  defp space(site_id, id) when is_binary(id) do
    KnowledgeSpace
    |> Ash.Query.filter(id == ^id and state in [:building, :live] and not is_nil(dimensions))
    |> Ash.read_one!(tenant: site_id, authorize?: false)
    |> Kernel.||(space(site_id, nil))
  end

  defp space(site_id, _none) do
    case Spaces.live(site_id) do
      %{dimensions: size} = space when is_integer(size) -> space
      _none -> nil
    end
  end

  defp reranker(site_id) do
    case Reranker.site(site_id) do
      %{key: key, model: model} -> String.slice("#{key} #{model}", 0, 200)
      nil -> nil
    end
  end

  # Every memory of the site with the linked source it belongs to: what tells a memory that is
  # gone from one the reader may not read.
  defp memories(site_id) do
    KnowledgeMemory
    |> Ash.Query.select([:id, :system])
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Map.new(&{&1.id, &1.system})
  end

  @impl true
  def outcome(example, state) do
    question = example.input["question"] || ""

    with {:ok, memories} <- asked_in(example.input, state),
         {:ok, hits} <- searched(question, memories, state, space(state)) do
      {:ok,
       %{
         data: %{
           hits: hits,
           words: state.space && arm(question, memories, state, arms: ["words"], rerank: false),
           unranked:
             if(state.reranked?,
               do: arm(question, memories, state, [rerank: false] ++ space(state))
             )
         }
       }}
    end
  end

  defp space(%{space: nil}), do: []
  defp space(%{space: space}), do: [space: space]

  defp asked_in(%{"memory_id" => id}, state) when is_binary(id) do
    cond do
      id in state.reader.memory_ids -> {:ok, [id]}
      is_map_key(state.memories, id) -> {:ok, []}
      true -> {:no_result, said(gettext_noop("The memory it asks is not here any more."))}
    end
  end

  defp asked_in(%{"source" => key}, state) when is_binary(key) do
    case for {id, ^key} <- state.memories, do: id do
      [] ->
        {:no_result,
         said(gettext_noop("The linked source it asks, {$source}, is not here."), source: key)}

      ids ->
        {:ok, Enum.filter(ids, &(&1 in state.reader.memory_ids))}
    end
  end

  defp asked_in(_input, state), do: {:ok, state.reader.memory_ids}

  # A search refused because its plugins failed, or one with less than it has to give, ends the run;
  # one a plugin refuses finds nothing.
  defp searched(_question, [], _state, _opts), do: {:ok, []}

  defp searched(question, memories, state, opts) do
    case found(question, memories, state, opts) do
      {:ok, %{said: nil, hits: hits}} -> {:ok, Enum.map(hits, &hit/1)}
      {:ok, %{said: why}} -> {:stop, less(why)}
      {:refused, :plugin, _sentence} -> {:ok, []}
      {:refused, _failed, sentence} -> {:stop, sentence}
    end
  end

  defp less(why),
    do: said(gettext_noop("A search gave less than it has to give. {$why}"), why: why)

  defp arm(_question, [], _state, _opts), do: []

  defp arm(question, memories, state, opts) do
    case found(question, memories, state, opts) do
      {:ok, %{hits: hits}} -> Enum.map(hits, &hit/1)
      _refused -> []
    end
  end

  defp found(question, memories, state, opts),
    do:
      Search.outcome(
        question,
        state.reader,
        [limit: @limit, memories: memories, log: false] ++ opts
      )

  defp hit(hit),
    do: %{
      note_id: hit.note_id,
      record_id: hit.record_id,
      item_id: hit.item_id,
      title: hit.title || "",
      address: hit.cite[:address],
      also: Map.get(hit, :also, [])
    }

  @impl true
  def input(input, %{site_id: site_id}) do
    input = Map.new(input, fn {name, value} -> {to_string(name), value} end)
    question = String.trim(to_string(input["question"]))

    cond do
      question == "" or String.length(question) > 1000 ->
        {:error, gettext("Write a question of at most 1,000 letters.")}

      not here?(input["memory_id"], site_id) ->
        {:error, gettext("That memory is not here.")}

      true ->
        {:ok,
         input
         |> Map.take(~w(memory_id source))
         |> Map.reject(fn {_name, value} -> value in [nil, ""] end)
         |> Map.put("question", question)}
    end
  end

  defp here?(none, _site_id) when none in [nil, ""], do: true

  defp here?(id, site_id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} ->
        KnowledgeMemory
        |> Ash.Query.filter(id == ^id)
        |> Ash.exists?(tenant: site_id, authorize?: false)

      :error ->
        false
    end
  end

  @impl true
  def asks(input), do: to_string(input["question"])

  @impl true
  def place(%{"memory_id" => id}, %{actor: actor, site_id: site_id}) when is_binary(id) do
    KnowledgeMemory
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.select([:id, :name])
    |> Ash.read_one(actor: actor, tenant: site_id)
    |> case do
      {:ok, %{name: name}} -> name
      _hidden -> gettext("a memory you can't read")
    end
  end

  def place(%{"source" => source}, _context) when is_binary(source), do: source
  def place(_input, _context), do: gettext("every memory it reads")

  @impl true
  def reason("changes"), do: gettext("Notes were added")
  def reason("space"), do: gettext("Before a new model goes live")
  def reason("model"), do: gettext("A new model went live")
  def reason("settings"), do: gettext("The search settings changed")
  def reason(_why), do: nil

  @impl true
  def settings_key, do: Eval.settings_key()

  @impl true
  def measured(run) do
    kept = run.report["knowledge.ranks"] || %{}

    {%{recall: kept["recall_3"] || 0.0, mrr: kept["mrr"] || 0.0},
     %{mode: if(run.about["mode"] == "hybrid", do: :hybrid, else: :words)}}
  end

  # Kept as data, so formatted with no bidi marks (`MishkaCmsCore.Localized.plain/3`).
  defp said(sentence, bindings \\ []), do: plain("default", sentence, bindings)
end
