# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Reader do
  @moduledoc """
  Who a search reads as (`MishkaAutomation.Knowledge.search/3`): the person (`actor`), the site,
  and what a run adds (its project, workflow, run and step), with the memories the person may
  read, read once when the reader is made (`new/2`) and kept in it with the system each one is kept in,
  so a run that searches many times reads them once.

  A search never ranks across sites: a site person reads their own site, and a master names one
  (`site_id:`); a master with no site is refused. A reader of a run reads the run's scopes out to
  the widest one the search allows (`MishkaAutomation.Knowledge.search/3`, `:widest`); a reader
  with no run (a page, an agent over the hub) reads every scope its memories and the notes' own
  rules let it.

  A personal note is found only by its owner's own searches: the page, their own agent key over
  the hub, their own Lua outside a run. A run is shared work (its project's people read what it
  found) and an eval suite's results are read by everyone who reads the suite, so their readers
  are made with `personal: false` (`MishkaAutomation.Knowledge.RunReaders`, `for_run/4`,
  `MishkaAutomation.Knowledge.Eval`) and read no personal note, not even their own person's.

  `tags` are the reach tags the reader holds (`public`, `user:<id>`, `permission:<name>` for each
  permission held, read once when the actor came without them), matched against a linked record's tags (#239); a note has none, its own rule
  is its policy.
  """

  use GuardedStruct

  alias MishkaAutomation.KnowledgeMemory
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  guardedstruct do
    field :actor, struct(), enforce: true, doc: "The person, with their permissions."
    field :site_id, String.t(), enforce: true, derives: "validate(uuid)"
    field :project_id, String.t(), derives: "validate(optional=[uuid])"
    field :workflow_id, String.t(), derives: "validate(optional=[uuid])"
    field :run_id, String.t(), derives: "validate(optional=[uuid])"
    field :step_id, String.t(), derives: "validate(optional=[string, max_len=120])"

    field :caller, atom(),
      default: :page,
      derives: "validate(enum=Atom[page::step::hub::lua::eval])"

    field :memory_ids, list(String.t()), default: [], doc: "The memories the actor may read."

    field :systems, map(),
      default: %{},
      doc:
        "The system of each of those memories that is not the built-in one, by memory id (`MishkaAutomation.Knowledge.System`)."

    field :tags, list(String.t()), default: [], doc: "The reach tags the actor holds."

    field :personal, boolean(),
      default: true,
      derives: "validate(boolean)",
      doc:
        "Whether it reads its person's own personal notes: never for a workflow run or an eval suite, whose answers other people read (ADR 0037)."

    field :visitor, boolean(),
      default: false,
      derives: "validate(boolean)",
      doc:
        "Whether it reads for a signed-out visitor of the site: only published records, each read as nobody (`MishkaAutomation.Bots.Guests`)."

    field :call, map(),
      default: %{},
      doc:
        "What else names the call a search pays for (`who/1`): the step's try of a run, or the run an agent's own call came from."
  end

  @doc """
  The reader `actor` searches as: on their own site, or on the one a master names
  (`site_id:`), with what a run adds (`project_id:`, `workflow_id:`, `run_id:`, `step_id:`) and
  who asks (`caller:`, `:page` unless named, `:eval` for an eval suite's run), `personal:
  false` for a reader whose answers others read, and `call:` (`who/1`). Reads the memories `actor` may read, once.
  """
  @spec new(map(), keyword()) :: {:ok, t()} | {:error, String.t()}
  def new(actor, opts \\ []) do
    actor = AccessPermissions.with_permissions(actor)

    with {:ok, site_id} <- site(actor, opts[:site_id]),
         {:ok, reader} <-
           opts
           |> Map.new()
           |> Map.merge(%{actor: actor, site_id: site_id, tags: tags(actor, opts[:visitor])})
           |> builder() do
      memories = memories(actor, site_id)

      {:ok,
       %{
         reader
         | memory_ids: Enum.map(memories, & &1.id),
           systems:
             Map.new(
               for(
                 %{system: key} = memory <- memories,
                 key != "built_in" and not reader.visitor,
                 do: {memory.id, key}
               )
             )
       }}
    else
      {:error, sentence} when is_binary(sentence) -> {:error, sentence}
      {:error, _errors} -> {:error, "The reader is not valid."}
    end
  end

  @doc """
  The reader of one step of `run` (its workflow loaded, or read here), as `actor`: the run's
  project, workflow, run and the step's id, `caller: :step` unless another is named (`:lua`
  for a script step's own call, `MishkaAutomation.Knowledge.ScriptApi`). A run reads no
  personal note (`personal: false`).
  """
  @spec for_run(map(), String.t() | nil, map(), atom()) :: {:ok, t()} | {:error, String.t()}
  def for_run(run, step_id, actor, caller \\ :step) do
    run = Ash.load!(run, [workflow: [:project_id]], authorize?: false, tenant: run.site_id)

    new(actor,
      site_id: run.site_id,
      project_id: run.workflow.project_id,
      workflow_id: run.workflow_id,
      run_id: run.id,
      step_id: step_id,
      caller: caller,
      personal: false
    )
  end

  @doc """
  Who and what a search's embed or rerank is for, as its usage row and the budgets it counts
  against name it: the person, the run with its step, workflow and project, and what `call`
  adds. An eval suite's run counts against no person.
  """
  @spec who(t()) :: map()
  def who(%__MODULE__{actor: actor} = reader) do
    reader
    |> Map.take([:project_id, :workflow_id, :run_id, :step_id])
    |> Map.merge(%{
      actor_id: actor.id,
      started_by_kind: if(reader.caller == :eval, do: :event, else: :person)
    })
    |> Map.merge(reader.call)
    |> Map.reject(fn {_key, value} -> is_nil(value) end)
  end

  @doc "Whether the reader searches for a run, and so reads only its scopes out to the widest."
  @spec in_run?(t()) :: boolean()
  def in_run?(%__MODULE__{project_id: project_id}), do: is_binary(project_id)

  @doc "Whom a found record is read as: the person, or nobody for a visitor."
  @spec reads_as(t()) :: map() | nil
  def reads_as(%__MODULE__{visitor: true}), do: nil
  def reads_as(%__MODULE__{actor: actor}), do: actor

  defp site(%{site_id: own} = actor, wanted) do
    case {AdminSite.master?(actor), wanted, own} do
      {true, site_id, _own} when is_binary(site_id) -> {:ok, site_id}
      {true, _none, _own} -> {:error, "Name the site to search."}
      {false, nil, own} when is_binary(own) -> {:ok, own}
      {false, own, own} when is_binary(own) -> {:ok, own}
      {false, _other, _own} -> {:error, "You can search only your own site."}
    end
  end

  defp site(_actor, _wanted), do: {:error, "Sign in to search."}

  defp memories(actor, site_id) do
    KnowledgeMemory
    |> Ash.Query.select([:id, :system])
    |> Ash.read!(actor: actor, tenant: site_id)
  end

  defp tags(_actor, true), do: ["public"]

  defp tags(actor, _own) do
    held =
      for %{name: name} <-
            actor |> AccessPermissions.with_permissions() |> Map.get(:permissions) |> List.wrap(),
          is_binary(name),
          do: "permission:" <> name

    ["public", "user:#{actor.id}" | held]
  end
end
