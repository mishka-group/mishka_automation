# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.KnowledgeSave do
  @moduledoc """
  Keep a note (`knowledge.save`, #241): keeps a note in Knowledge as the run's person, then goes
  on as `saved`, so a later run (or a later step of this one) finds it.

  The note goes to the step's memory, else the one the workflow writes
  (`MishkaAutomation.Workflow.Definition.Knowledge`), else its project's memory
  (`MishkaAutomation.Knowledge.StepMemories`), with the scope the step sets (`workflow` unless
  set: `site`, `project`, `workflow`, `run` or `step`), the run's ids filling what the scope
  names. A note a run keeps is an agent's (the run's origin, `MishkaAutomation.Engine.Origin`): it
  waits for a person while the memory says so (`bot_notes_wait`), and it never starts its own
  workflow again through a CMS event. A note of the `run` or `step` scope is read by that run
  alone. Its `title` and `text` may hold `{{path}}` placeholders, filled from the run; a `link`
  is kept as its source, and a link with no text is kept as a web page whose text is the link.

  The step keeps nothing itself (`repeat: :ours`): it answers one effect
  (`MishkaAutomation.Effect`), which the engine writes once by the step's key (the run, the step
  and its visit) with the step's settle and delivers once (`deliver/2`), so a step tried again
  inside one run keeps one note, and each run keeps its own. Before that the memory is checked:
  one the run reads, its person may keep notes in, and not a linked system's, else the step
  fails with the reason, so a run never says Done for a note that cannot be kept. It
  changes the site (`effect: :undoable`: the note can be archived), so a sandbox run writes down
  what it would keep, and it does not run in a memory run, which has no outbox.

  ## Telemetry

  `[:mishka_cms, :automation_knowledge, :step, :saved]` (`saved_event/0`), `%{count: 1}` with
  `:site_id`, `:run_id`, `:step_id`, `:memory_id`, `:scope` and `:state` (the note's: `fresh`,
  or `needs_approval` when it waits), once its effect is delivered.
  """

  use MishkaAutomation.StepType,
    key: "knowledge.save",
    label: "Keep a note",
    summary: "Keeps one note a run in Knowledge as the run's person, for later runs to find.",
    kind: :tool,
    effect: :undoable,
    repeat: :ours,
    family: "knowledge",
    outcomes: ["saved"],
    settings: MishkaAutomation.StepType.KnowledgeSave.Settings

  require Ash.Query

  alias MishkaAutomation.Engine.Origin
  alias MishkaAutomation.Knowledge.{RunReaders, StepMemories, Systems}
  alias MishkaAutomation.{KnowledgeMemory, KnowledgeNote}
  alias MishkaAutomation.Resources.Checks.KnowledgeReach
  alias MishkaAutomation.StepType.Helpers
  alias MishkaCmsCore.Accounts.AdminSite

  @saved [:mishka_cms, :automation_knowledge, :step, :saved]

  defmodule Settings do
    @moduledoc """
    The note a Keep a note step keeps: its `title`, its `text` or a `link` (one of them), its
    `tags`, its `scope` (`workflow` unless set) and the memory it goes to (none: the workflow's,
    else its project's). `{{path}}` in the title and text takes a value of the run.
    """
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :title, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=200)"

      field :text, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=200000])"

      field :link, String.t(),
        derives: "sanitize(trim) validate(optional=[string, url, max_len=300])"

      field :tags, list(String.t()),
        default: [],
        derives:
          "sanitize(each=[trim, downcase], reject_empty, uniq) validate(list, max_len=20, each=[string, max_len=40])"

      field :scope, String.t(),
        default: "workflow",
        derives:
          "sanitize(trim, downcase) validate(enum=String[site::project::workflow::run::step])"

      field :memory_id, String.t(), derives: "validate(optional=[uuid])"
    end
  end

  defmodule Output do
    @moduledoc "What a Keep a note step hands on: the note it keeps and where."
    use GuardedStruct

    guardedstruct do
      field :title, String.t(), derives: "validate(string)", doc: "The note's title, filled."

      field :scope, String.t(),
        derives: "validate(enum=String[site::project::workflow::run::step])",
        doc: "Who it is for inside its memory."

      field :memory_id, String.t(), derives: "validate(string)", doc: "The memory it goes to."
      field :tags, list(String.t()), derives: "validate(list)", doc: "Its tags."
    end
  end

  @doc "The telemetry event of a note a step kept, see the moduledoc."
  @spec saved_event() :: [atom()]
  def saved_event, do: @saved

  @impl MishkaAutomation.StepType
  @doc "The note it keeps and where."
  def output, do: Output

  @impl MishkaAutomation.StepType
  @doc "A note has a text or a link."
  def check_settings(%{text: text, link: link}) when text in [nil, ""] and link in [nil, ""],
    do: {:error, gettext("Give the note a text or a link.")}

  def check_settings(_settings), do: :ok

  @impl MishkaAutomation.StepType
  @doc """
  Its Setup's keys: the memory picked among the ones the person may keep notes in (`:writable`
  of `context`, read once as the step is chosen), then the note.
  """
  def setup_keys(context) do
    memory = [
      name: :memory_id,
      type: :select,
      mode: :search,
      span: 2,
      options: [
        {gettext("The one the workflow writes"), ""}
        | MishkaAutomation.Builder.KnowledgeSetup.writable(%{defaults: context})
      ],
      label: gettext("Keep it in")
    ]

    rest =
      Settings
      |> MishkaCmsCoreWeb.Forms.GuardedKeys.keys()
      |> Enum.reject(&(&1[:name] == :memory_id))
      |> Enum.map(&worded/1)

    [memory | rest]
  end

  defp worded(key) do
    case key[:name] do
      :scope ->
        Keyword.put(key, :options, [
          {gettext("This workflow"), "workflow"},
          {gettext("Its project"), "project"},
          {gettext("The whole site"), "site"},
          {gettext("This run"), "run"},
          {gettext("This step of this run"), "step"}
        ])

      _other ->
        key
    end
  end

  @impl MishkaAutomation.StepType
  @doc "The words of its Setup's fields."
  def labels,
    do: %{
      title: gettext("Title"),
      text: gettext("Text"),
      link: gettext("Link"),
      tags: gettext("Tags"),
      scope: gettext("Who it is for"),
      memory_id: gettext("Keep it in")
    }

  @impl MishkaAutomation.StepType
  @doc "A new step keeps notes for its own workflow."
  def seed, do: %{"scope" => "workflow"}

  @impl MishkaAutomation.StepType
  @doc "What a sandbox run writes down: the note it would keep, its text filled."
  @spec preview(struct(), map()) :: map()
  def preview(settings, context),
    do: settings |> filled(context[:data] || %{}) |> Map.take(~w(title text source tags scope))

  @impl MishkaAutomation.StepType
  @doc "An output like a real one, so the steps after it read its fields in the sandbox."
  @spec sample(struct(), map()) :: map()
  def sample(settings, context) do
    note = filled(settings, context[:data] || %{})

    %{
      "title" => note["title"],
      "scope" => note["scope"],
      "memory_id" => settings.memory_id || "",
      "tags" => note["tags"]
    }
  end

  @impl Jido.Action
  def run(%{settings: settings, input: data}, %{site_id: site_id, run_id: run_id} = context)
      when is_binary(site_id) and is_binary(run_id) do
    with {:ok, made} <- RunReaders.for_step(context),
         {:ok, note, effect} <-
           settings |> filled(data) |> asked(settings.memory_id, made, context) do
      {:ok,
       %{
         outcome: "saved",
         output: Map.take(note, ~w(title scope memory_id tags)),
         effects: [effect]
       }}
    else
      {:error, sentence} -> {:error, %{message: sentence, retryable: false}}
    end
  end

  def run(_params, _context),
    do: {:error, %{message: gettext("A note is kept only from a run."), retryable: false}}

  @doc """
  The effect that keeps `note` (its `title`, `text`, `kind`, `scope`, `tags` and `source`) for the step of
  `context`, as the run `made` says (`MishkaAutomation.Knowledge.RunReaders.for_step/2`): the note
  with its memory (`memory_id`, else the workflow's, else its project's) and the run's ids, and the
  effect `deliver/2` keeps it from. A sentence when it cannot be kept there. The one way a run keeps
  a note: this step's, and the answer a step keeps by itself (`MishkaAutomation.Knowledge.StepNotes`).
  """
  @spec asked(map(), String.t() | nil, RunReaders.made(), map()) ::
          {:ok, map(), map()} | {:error, String.t()}
  def asked(note, memory_id, made, context) do
    with {:ok, memory_id} <- memory(memory_id, made) do
      note =
        Map.merge(note, %{
          "memory_id" => memory_id,
          "project_id" => made.reader.project_id,
          "workflow_id" => made.reader.workflow_id,
          "run_id" => made.reader.run_id,
          "step_id" => context[:step_id]
        })

      payload = %{"note" => note, "origin" => made.origin, "step_id" => context[:step_id]}
      {:ok, note, %{payload: payload}}
    end
  end

  defp filled(settings, data) do
    text = Helpers.written(settings.text, data)
    link = settings.link

    %{
      "title" => Helpers.written(settings.title, data),
      "text" => if(text == "", do: link, else: text),
      "source" => link,
      "kind" => if(text == "" and is_binary(link), do: "web_page", else: "article"),
      "tags" => settings.tags,
      "scope" => settings.scope
    }
  end

  # The memory it keeps in (the step's, the workflow's, or the project's own) must be one the run
  # reads and its person may keep notes in, and not a linked system's, which keeps no notes: the
  # step fails here with the reason, before an effect that could only fail after the run is done.
  # One read.
  defp memory(memory_id, %{reader: reader, knowledge: knowledge}) do
    case StepMemories.writes(memory_id, knowledge.writes) || project_memory(reader) do
      id when is_binary(id) ->
        case id in reader.memory_ids do
          true -> writable(id, reader)
          false -> {:error, gettext("The run's person may not keep notes in that memory.")}
        end

      nil ->
        {:error, gettext("Name the memory to keep the note in.")}
    end
  end

  defp writable(id, %{actor: actor, site_id: site_id}) do
    KnowledgeMemory
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.select([:id, :name, :system])
    |> Ash.Query.calculate(:writable, :boolean, KnowledgeReach.writable(actor))
    |> Ash.read_one(tenant: site_id, authorize?: false)
    |> case do
      {:ok, %{system: system, name: name, calculations: %{writable: writable}}} ->
        cond do
          Systems.linked?(system) ->
            {:error,
             gettext("{$memory} reads its pages where they are, so it keeps no notes.",
               memory: name
             )}

          writable ->
            {:ok, id}

          true ->
            {:error, gettext("The run's person may not keep notes in {$memory}.", memory: name)}
        end

      _gone ->
        {:error, gettext("Name the memory to keep the note in.")}
    end
  end

  defp project_memory(%{project_id: project_id, site_id: site_id}) when is_binary(project_id) do
    KnowledgeMemory
    |> Ash.Query.filter(origin == :project and project_id == ^project_id)
    |> Ash.Query.select([:id])
    |> Ash.read_one(tenant: site_id, authorize?: false)
    |> case do
      {:ok, %{id: id}} -> id
      _none -> nil
    end
  end

  defp project_memory(_reader), do: nil

  @impl MishkaAutomation.StepType
  @doc """
  Keeps the note a step answered (`MishkaAutomation.Effect`), as the run's person
  (`MishkaAutomation.KnowledgeNote :add`, a master's `:master_add`), with the run's origin, so it
  is an agent's note. Its errors are said in a sentence, and the job tries again.
  """
  @spec deliver(map(), map()) :: :ok | {:error, term()}
  def deliver(%{"note" => note} = payload, %{site_id: site_id, run_id: run_id, actor: actor})
      when is_map(actor) do
    opts = Origin.opts(%{origin: payload["origin"]}, actor: actor)

    note
    |> changeset(site_id, AdminSite.master?(actor), opts)
    |> Ash.create()
    |> kept(%{site_id: site_id, run_id: run_id, step_id: payload["step_id"]})
  end

  def deliver(_payload, _given), do: {:error, gettext("The run has no person to act as.")}

  defp changeset(note, site_id, true, opts),
    do:
      Ash.Changeset.for_create(
        KnowledgeNote,
        :master_add,
        Map.put(note, "site_id", site_id),
        opts
      )

  defp changeset(note, site_id, false, opts),
    do: Ash.Changeset.for_create(KnowledgeNote, :add, note, [tenant: site_id] ++ opts)

  defp kept({:ok, note}, where),
    do:
      :telemetry.execute(
        @saved,
        %{count: 1},
        Map.merge(where, %{memory_id: note.memory_id, scope: note.scope, state: note.state})
      )

  defp kept({:error, error}, _where),
    do: {:error, MishkaGervaz.Errors.format_flash_message(error, KnowledgeNote)}
end
