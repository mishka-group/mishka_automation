# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.KnowledgeSave do
  @moduledoc """
  Keep a note (`knowledge.save`, #241): keeps a note in Knowledge as the run's person, then goes
  on as `saved`, so a later run (or a later step of this one) finds it.

  The note goes to the step's memory, else the one the workflow writes
  (`MishkaAutomation.Workflow.Definition.Knowledge`), else its project's memory, or the site's for
  a note of the whole site (`MishkaAutomation.Knowledge.StepMemories`), with the scope the step sets (`workflow` unless
  set: `site`, `project`, `workflow`, `run` or `step`), the run's ids filling what the scope
  names. A note a run keeps is an agent's (the run's origin, `MishkaAutomation.Engine.Origin`): it
  waits for a person while the memory says so (`bot_notes_wait`), and it never starts its own
  workflow again through a CMS event. The step hands on that it does (`waits`, and `said` in words)
  and the note's id (`note_id`), which its run's page reads the note's state by
  (`MishkaAutomationWeb.Run.KeptNote`); a plugin that holds the note as it is kept is seen there
  alone. A note of the `run` or `step` scope is read by that run
  alone. Its `title`, `text`, `summary` and `link` may hold `{{path}}` placeholders, filled from the
  run; so may a tag, and a tag that is one placeholder of a list gives each of its texts, so an AI
  step before it writes the summary and the tags. The `link` is kept as its source, a web address
  or, from the run, any line that says where it came from; a link with no text is kept as a web
  page whose text is the link.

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
  alias MishkaAutomation.Guard.Floor

  alias MishkaAutomation.Knowledge.{
    BeforeSave,
    NoteScope,
    RunReaders,
    Share,
    StepMemories,
    Systems
  }

  alias MishkaAutomation.{KnowledgeMemory, KnowledgeNote}
  alias MishkaAutomation.Resources.Checks.KnowledgeReach
  alias MishkaAutomation.StepType
  alias MishkaAutomation.StepType.Helpers
  alias MishkaAutomation.Tools.Handed
  alias MishkaCmsCore.Accounts.AdminSite

  @impl MishkaAutomation.StepType
  @doc "Other names people know it by."
  def asked_by, do: "remember, memory, store, write down"

  @saved [:mishka_cms, :automation_knowledge, :step, :saved]
  @most_tags 20
  @most_letters 40

  defmodule Settings do
    @moduledoc """
    The note a Keep a note step keeps: its `title`, its `text` or a `link` (one of them), its
    `summary` (none: the first lines of its text), its `tags`, its `scope` (`workflow` unless set)
    and the memory it goes to (none: the workflow's, else its project's or, for the whole site,
    the site's). `{{path}}` in all but the last two takes a value of the run.
    """
    use GuardedStruct
    use Gettext, backend: MishkaCmsCore.Gettext

    alias MishkaAutomation.StepType.Helpers

    @most_letters 40

    guardedstruct authorized_fields: true do
      field :title, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=200)"

      field :text, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=200000])"

      field :link, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=300])",
        validator: {__MODULE__, :link}

      field :summary, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=1000])"

      field :tags, list(String.t()),
        default: [],
        derives:
          "sanitize(each=[trim], reject_empty, uniq) validate(list, max_len=20, each=[string, max_len=200])",
        validator: {__MODULE__, :tags}

      field :scope, String.t(),
        default: "workflow",
        derives:
          "sanitize(trim, downcase) validate(enum=String[site::project::workflow::run::step])"

      field :memory_id, String.t(), derives: "validate(optional=[uuid])"
    end

    @doc false
    def link(name, value) when value in [nil, ""], do: {:ok, name, value}

    def link(name, value) do
      case Helpers.placeholders(value) != [] or web?(URI.new(value)) do
        true -> {:ok, name, value}
        false -> {:error, name, gettext("Enter a web address, or a value of the run.")}
      end
    end

    defp web?({:ok, %URI{scheme: scheme, host: host}}) when scheme in ["http", "https"],
      do: host not in [nil, ""]

    defp web?(_none), do: false

    # A tag typed by hand is one word or two, in small letters; the path of a value of the run may
    # be longer and is kept as it is.
    @doc false
    def tags(name, tags) when is_list(tags) do
      case Enum.all?(tags, &tag?/1) do
        true ->
          {:ok, name, tags |> Enum.map(&small/1) |> Enum.uniq()}

        false ->
          {:error, name, gettext("A tag has at most {$n} letters.", n: @most_letters)}
      end
    end

    def tags(name, tags), do: {:ok, name, tags}

    defp tag?(tag) when is_binary(tag),
      do: String.length(tag) <= @most_letters or Helpers.placeholders(tag) != []

    defp tag?(_tag), do: true

    defp small(tag) when is_binary(tag),
      do: if(Helpers.placeholders(tag) == [], do: String.downcase(tag), else: tag)

    defp small(tag), do: tag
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
      field :note_id, String.t(), derives: "validate(string)", doc: "The note it keeps."

      field :waits, boolean(),
        derives: "validate(boolean)",
        doc:
          "Whether its memory makes it wait for a person: until somebody shares it, search does not find it."

      field :said, String.t(), derives: "validate(string)", doc: "The same in words."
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
      summary: gettext("Summary"),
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
    do:
      settings
      |> filled(context[:data] || %{})
      |> Map.take(~w(title text summary source tags scope))

  @impl MishkaAutomation.StepType
  @doc "An output like a real one, so the steps after it read its fields in the sandbox."
  @spec sample(struct(), map()) :: map()
  def sample(settings, context) do
    note = filled(settings, context[:data] || %{})

    %{
      "title" => note["title"],
      "scope" => note["scope"],
      "memory_id" => settings.memory_id || "",
      "tags" => note["tags"],
      "note_id" => "",
      "waits" => true,
      "said" => BeforeSave.said(true)
    }
  end

  @impl MishkaAutomation.StepType
  @doc """
  The note it would keep, on the card a person lets it run by: its title, its text, the memory and
  who will find it, a secret hidden (`MishkaAutomation.Tools.Handed`). A memory it may not keep in
  is left out: the step says why once it runs.
  """
  @spec card(struct(), map()) :: map()
  def card(settings, context) do
    note = filled(settings, context[:data] || %{})

    look =
      [
        {gettext("Title"), note["title"]},
        {gettext("Text"), note["text"]},
        {gettext("Memory"), memory_name(settings.memory_id, note["scope"], context)},
        {gettext("Who will find it"), Share.shared_with(reach(note["scope"]))},
        {gettext("Summary"), note["summary"]},
        {gettext("Link"), note["source"]},
        {gettext("Tags"), Enum.join(note["tags"], ", ")}
      ]
      |> StepType.filled()
      |> Handed.listed(gettext("Show all"))

    %{look: Map.merge(look, %{"title" => gettext("The note it keeps"), "on_card" => true})}
  end

  defp reach(scope), do: Enum.find(NoteScope.scopes(), &(Atom.to_string(&1) == scope))

  defp memory_name(memory_id, scope, context) do
    with {:ok, made} <- RunReaders.for_step(context),
         {:ok, %{name: name}} <- memory(memory_id, scope, made) do
      name
    else
      _the_step_says_why -> nil
    end
  end

  @impl MishkaAutomation.StepType
  @doc "Nothing beside the `{{path}}` texts of its settings."
  def reads(_settings), do: []

  @impl Jido.Action
  def run(%{settings: settings, input: data}, %{site_id: site_id, run_id: run_id} = context)
      when is_binary(site_id) and is_binary(run_id) do
    with {:ok, made} <- RunReaders.for_step(context),
         {:ok, note} <- settings |> filled(data) |> written(),
         {:ok, note, effect} <- asked(note, settings.memory_id, made, context) do
      {:ok,
       %{
         outcome: "saved",
         output: Map.take(note, ~w(title scope memory_id tags note_id waits said)),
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
  with its memory (`memory_id`, else the workflow's, else its project's), the run's ids, the id it
  is kept under (`note_id`) and whether it `waits` for a person by its memory's setting, with that
  in words (`said`), and the effect `deliver/2` keeps it from. A sentence when it cannot be kept there. The one way a run keeps
  a note: this step's, and the answer a step keeps by itself (`MishkaAutomation.Knowledge.StepNotes`).
  """
  @spec asked(map(), String.t() | nil, RunReaders.made(), map()) ::
          {:ok, map(), map()} | {:error, String.t()}
  def asked(note, memory_id, made, context) do
    with {:ok, %{id: memory_id, bot_notes_wait: waits}} <-
           memory(memory_id, note["scope"], made) do
      note =
        Map.merge(note, %{
          "memory_id" => memory_id,
          "project_id" => made.reader.project_id,
          "workflow_id" => made.reader.workflow_id,
          "run_id" => made.reader.run_id,
          "step_id" => context[:step_id]
        })

      note_id = Ash.UUIDv7.generate()

      payload = %{
        "note" => note,
        "note_id" => note_id,
        "origin" => made.origin,
        "from_outside" => Floor.strangers(context[:origin]) != [],
        "step_id" => context[:step_id]
      }

      kept =
        Map.merge(note, %{
          "note_id" => note_id,
          "waits" => waits,
          "said" => BeforeSave.said(waits)
        })

      {:ok, kept, %{payload: payload}}
    end
  end

  defp filled(settings, data) do
    text = Helpers.written(settings.text, data)
    link = line(settings.link, data, 300)

    %{
      "title" => line(settings.title, data, 200) || "",
      "text" => if(text == "", do: link, else: text),
      "source" => link,
      "summary" => line(settings.summary, data, 1000),
      "kind" => if(text == "" and is_binary(link), do: "web_page", else: "article"),
      "tags" => tags(settings.tags, data),
      "scope" => settings.scope
    }
  end

  # What the run filled in may be empty: such a note could not be kept once the run is done.
  defp written(%{"title" => ""}),
    do: {:error, gettext("The note has no title: the value of the run it takes is empty.")}

  defp written(%{"text" => nil}),
    do: {:error, gettext("The note has no text: the value of the run it takes is empty.")}

  defp written(note), do: {:ok, note}

  # A value of the run may be longer than the note takes.
  defp line(setting, data, most) do
    case setting |> Helpers.written(data) |> String.slice(0, most) |> String.trim() do
      "" -> nil
      text -> text
    end
  end

  # A tag that is one placeholder takes its value as it is, so a list of the run gives each of its
  # texts; what is no text, or too long for a tag, is left out.
  defp tags(tags, data) do
    %{"tags" => tags}
    |> Helpers.filled(data)
    |> Map.fetch!("tags")
    |> List.flatten()
    |> Enum.filter(&is_binary/1)
    |> Enum.map(&(&1 |> String.trim() |> String.downcase()))
    |> Enum.reject(&(&1 == "" or String.length(&1) > @most_letters))
    |> Enum.uniq()
    |> Enum.take(@most_tags)
  end

  # The memory it keeps in (the step's, the workflow's, or the project's or the site's own) must be one the run
  # reads and its person may keep notes in, and not a linked system's, which keeps no notes: the
  # step fails here with the reason, before an effect that could only fail after the run is done.
  # One read.
  defp memory(memory_id, scope, %{reader: reader, knowledge: knowledge}) do
    case StepMemories.writes(memory_id, knowledge.writes) || own_memory(scope, reader) do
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
    |> Ash.Query.select([:id, :name, :system, :bot_notes_wait])
    |> Ash.Query.calculate(:writable, :boolean, KnowledgeReach.writable(actor))
    |> Ash.read_one(tenant: site_id, authorize?: false)
    |> case do
      {:ok, %{system: system, name: name, calculations: %{writable: writable}} = memory} ->
        cond do
          Systems.linked?(system) ->
            {:error,
             gettext("{$memory} reads its pages where they are, so it keeps no notes.",
               memory: name
             )}

          writable ->
            {:ok, memory}

          true ->
            {:error, gettext("The run's person may not keep notes in {$memory}.", memory: name)}
        end

      _gone ->
        {:error, gettext("Name the memory to keep the note in.")}
    end
  end

  # With no memory named, a note of the whole site goes to the Site memory, which everyone of the
  # site reads, and any other one to its project's.
  defp own_memory("site", %{site_id: site_id}),
    do: KnowledgeMemory |> Ash.Query.filter(origin == :site) |> memory_of(site_id)

  defp own_memory(_scope, %{project_id: project_id, site_id: site_id})
       when is_binary(project_id) do
    KnowledgeMemory
    |> Ash.Query.filter(origin == :project and project_id == ^project_id)
    |> memory_of(site_id)
  end

  defp own_memory(_scope, _reader), do: nil

  defp memory_of(query, site_id) do
    query
    |> Ash.Query.select([:id])
    |> Ash.read_one(tenant: site_id, authorize?: false)
    |> case do
      {:ok, %{id: id}} -> id
      _none -> nil
    end
  end

  @impl MishkaAutomation.StepType
  @doc """
  Keeps the note a step answered (`MishkaAutomation.Effect`), as the run's person
  (`MishkaAutomation.KnowledgeNote :add`, a master's `:master_add`), with the run's origin, so it
  is an agent's note. Its errors are said in a sentence, and the job tries again.
  """
  @spec deliver(map(), map()) :: :ok | {:error, term()}
  def deliver(%{"note" => note} = payload, %{site_id: site_id, run_id: run_id, actor: actor})
      when is_map(actor) do
    opts =
      %{origin: payload["origin"]}
      |> Origin.opts(actor: actor)
      |> Keyword.update(:context, outside(payload), &Map.merge(&1, outside(payload)))

    note
    |> changeset(site_id, AdminSite.master?(actor), opts)
    |> under(payload["note_id"])
    |> Ash.create()
    |> kept(%{site_id: site_id, run_id: run_id, step_id: payload["step_id"]})
  end

  def deliver(_payload, _given), do: {:error, gettext("The run has no person to act as.")}

  defp outside(payload), do: %{from_outside: payload["from_outside"] == true}

  # The id the step handed on, so its run finds the note; an effect written before it had one.
  defp under(changeset, nil), do: changeset
  defp under(changeset, id), do: Ash.Changeset.force_change_attribute(changeset, :id, id)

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
