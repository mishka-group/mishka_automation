# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template do
  @moduledoc """
  A ready workflow a person starts from on the Templates page (#34): its name, the group and
  source its card shows, the questions it asks, what it needs, and the draft it makes from the
  answers. The core's are in `MishkaAutomation.Template.Core`; an extension adds its own on
  `"automation:templates"` (`MishkaAutomation.Plugins`, kind `:templates`), the way it adds a
  step type:

      defmodule MyExtension.Template.SharePost do
        use MishkaAutomation.Template,
          key: "my_extension.share_post",
          label: "Share a published post",
          summary: "When a post goes live, sends it to your channels after one approval.",
          settings: MyExtension.Template.SharePost.Questions,
          group: "Content",
          source: "My extension",
          icon: "send",
          tint: :lavender,
          usual_cost: "About $0.03 a post",
          needs: [
            %{
              kind: :connection,
              name: "Telegram",
              help: "To post in your channel",
              connection_kind: "bearer"
            }
          ]

        @impl true
        def sample_input, do: %{"post" => gettext("A sample post")}

        @impl true
        def draft(answers), do: %{"meta" => ..., "triggers" => [...], "groups" => ..., "steps" => ...}
      end

  The values are checked when the template compiles, and its text (label, summary, group, source,
  `usual_cost` and the help of a need) is translated by `info/0` (`GuardedStruct.Contract`).
  `usual_cost` is optional: a short sentence a developer writes about what a run usually costs;
  a template that leaves it out shows no cost, and a template a person saved has none.

  `settings` is the guarded_struct of its questions, or nil for a template that asks none. Every
  field has a default, so a card's steps are drawn from `draft/1` of the defaults. Its fields are
  drawn as one gervaz form (`MishkaAutomation.Template.Page.AnswersForm`) the way a step's settings
  are: an optional `setup_keys/1`, given `%{site_id:, actor:}`, names the keys itself, so a
  question offers the site's people or connections (`MishkaAutomation.Template.Questions`).

  `draft/1` is given the built answers and returns the Builder's draft
  (`MishkaAutomation.Workflow.Draft`) with the answers put where they belong: who answers its
  cards, the address it calls. It never holds a secret: a step that signs in names a connection
  by its name, and `needs` lists that name, so the page asks the person to connect it.

  A need is `%{kind: :connection, name:, help:, connection_kind:}` (connected when the site has a
  `MishkaAutomation.Connection` of that name), `%{kind: :extension, app:, name:, help:}`
  (connected when that OTP application is loaded) or `%{kind: :setup, check:, name:, help:}`, a
  thing set up on one of Automation's pages (connected when the module `check` says so,
  `MishkaAutomation.Template.Need`; with `in_sentence:`, its name inside a sentence, "a model key" for
  "A model key"). A model key, a mail provider and a channel are set ups that nobody
  lists: the step types that need them say so (`c:MishkaAutomation.StepType.need/0`). A template that
  needs an extension the CMS does not have is shown with that sentence and cannot be used
  (`MishkaAutomation.Template.Page.Entry` `refused`): its steps could never run. A connection can be made later, and so can a set up, so they only warn.

  The sandbox tries the workflow with `sample_input/0`. A template whose steps look at the call and at
  an answer together, such as whose repository it is about, says `sample_input/1` instead, which gets
  the built answers, so the try is of what the person typed. The workflow keeps the sample it was made
  with in its draft's `metadata` (`sample`), for a later try (`sample_of/1`).

  An optional `budgets/1` gives the workflow made from it its own caps, a month's and a day's
  (`MishkaAutomation.Budget`), from the answers.

  The rest of this module is the gallery the Templates page reads: every template in the one shape
  `MishkaAutomation.Template.Page.Entry` says, whatever it came from. Every template but a step
  type's comes through `"automation:templates"`, whose state is
  `%{modules:, entries:, context: %{site_id:, actor:}}` (`context` also holds `key` when
  `fetch/2` looks for one template):

    * a template module in `modules`: the core's (`MishkaAutomation.Template.Core`) and every
      extension's (`MishkaAutomation.Plugins`, kind `:templates`), found without a query;
    * a data template in `entries`, an `Entry` a plugin adds for the site and the person in
      `context` (an import, a marketplace). Automation's own plugin
      `MishkaAutomation.Hooks.SavedTemplates` adds the templates people saved from a workflow
      (`MishkaAutomation.SavedTemplate`), of the site (every site's for a master on All sites),
      read in one query, keyed
      `saved.<id>`, in the group "Saved here"; stopping it in the installer hides them;
    * one step type (`step.<key>`), never in the gallery: One step type's "Use it in a new
      workflow" opens it, so the new draft holds one step of that type.

  A template featured on the site (`MishkaAutomation.TemplateFeature`) carries when it was
  featured in its entry's `featured_at`: `list/1` reads the site's featured ones in one query
  (`featured/2`); on All sites nothing is featured.

  The page lists with `list/1`, filters with `filter/3`, counts its group chips with `groups/1`,
  and builds a template's answers (`answers/2`) and draft (`draft/2`). Nothing is cached: an
  extension turned off takes its templates away at once.

  ## Telemetry

    * `[:mishka_cms, :automation_templates, :listed]` each time the templates are listed, with the
      measurements `:total` and `:saved`, and the metadata `:site_id`.
    * `[:mishka_cms, :automation_templates, :saved]`, `:updated` (renamed, or copied again from its
      workflow) and `:removed` when a person saves, changes or removes a saved template, with the
      measurement `:count` and the metadata `:id`, `:site_id` and `:action`
      (`MishkaAutomation.Resources.Changes.TemplateEvent`).
    * `[:mishka_cms, :automation_templates, :featured]` when a template is featured on a site or
      no longer (`MishkaAutomation.TemplateFeature`), with the same measurement and metadata.
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]
  use Gettext, backend: MishkaCmsCore.Gettext

  @typedoc "The colour of a card's tile."
  @type tint :: :blue | :green | :lavender | :peach

  guardedstruct do
    field :group, String.t(),
      enforce: true,
      translate: true,
      doc: "The group its card sits in, a chip of the gallery."

    field :source, String.t(),
      enforce: true,
      translate: true,
      doc: "Who adds it: the extension or area, the chip on its card."

    field :icon, String.t(),
      enforce: true,
      derives: "validate(string, not_empty)",
      doc: "A design icon (`MishkaAutomationWeb.Design.Icons`)."

    field :tint, atom(),
      enforce: true,
      derives: "validate(enum=Atom[blue::green::lavender::peach])",
      doc: "The tint of its tile."

    field :usual_cost, String.t(),
      translate: true,
      derives: "validate(string, not_empty, max_len=120)",
      doc:
        ~s[What a run usually costs, a short text its developer writes ("About $0.02 a run"). The Pick step and the Use window show it as "Usual cost: ..." when it is given, and nothing when it is not.]

    conditional_field :needs, any(),
      structs: true,
      default: [],
      doc: "What it needs: connections of the site and installed extensions." do
      sub_field :needs, struct(),
        validator: {__MODULE__, :connection_need},
        doc: "A connection of the site, found by its name." do
        field :kind, atom(), enforce: true
        field :name, String.t(), enforce: true, derives: "validate(string, not_empty)"
        field :help, String.t(), enforce: true, translate: true

        field :connection_kind, String.t(),
          enforce: true,
          doc: "The kind it signs in with (`MishkaAutomation.ConnectionKind`)."
      end

      sub_field :needs, struct(),
        validator: {__MODULE__, :extension_need},
        doc: "An extension installed on the site." do
        field :kind, atom(), enforce: true
        field :name, String.t(), enforce: true, derives: "validate(string, not_empty)"
        field :help, String.t(), enforce: true, translate: true
        field :app, atom(), enforce: true, doc: "Its OTP application."
      end

      sub_field :needs, struct(),
        validator: {__MODULE__, :setup_need},
        doc: "A thing set up on one of Automation's pages, such as a model key." do
        field :kind, atom(), enforce: true
        field :name, String.t(), enforce: true, derives: "validate(string, not_empty)"
        field :help, String.t(), enforce: true, translate: true

        field :check, atom(),
          enforce: true,
          doc: "The module that says whether a site has it (`MishkaAutomation.Template.Need`)."
      end
    end

    callback :draft, [answers :: struct() | nil], map(),
      doc: "The draft it makes, given the built answers (nil when it asks none)."

    callback :sample_input, [], map(),
      doc:
        "The input of its one sandbox try, its words in the caller's locale; `%{}` when left out.",
      optional: true

    callback :sample_input, [answers :: struct() | nil], map(),
      doc:
        "`sample_input/0` made from the built answers, for a template whose try depends on them.",
      optional: true

    callback :setup_keys, [context :: map()], [keyword()],
      doc:
        "The keys of its questions form, given `%{site_id:, actor:}`; a key with `more: true` sits under \"More options\".",
      optional: true

    callback :first_answers, [context :: map()], map(),
      doc:
        "Answers its questions start with on the site, by their names as text, given `%{site_id:, actor:}`: what only the site knows, such as a workflow it has. The defaults of the questions stay for the others.",
      optional: true

    callback :budgets, [answers :: struct() | nil], [map()],
      doc:
        "The budgets of the workflow made from it: `%{period: :month | :day, cap: dollars}` each; none when left out.",
      optional: true

    callback :examples, [], [map()],
      doc:
        "Examples for the eval suite of a workflow made from it (`MishkaAutomation.Evals.Example`), so it is checked before its first run (#331); none when left out.",
      optional: true

    callback :describe, [answers :: struct()], String.t(),
      doc:
        "What it does with these answers, in one sentence (\"Every hour it checks ...\"); its `summary` when left out.",
      optional: true
  end

  @doc false
  def connection_need(name, %{kind: :connection} = need), do: {:ok, name, need}
  def connection_need(name, need), do: {:error, name, need}

  @doc false
  def extension_need(name, %{kind: :extension} = need), do: {:ok, name, need}
  def extension_need(name, need), do: {:error, name, need}

  @doc false
  def setup_need(name, %{kind: :setup} = need), do: {:ok, name, need}
  def setup_need(name, need), do: {:error, name, need}

  require Ash.Query
  require Logger

  alias MishkaAutomation.Coding.Repositories
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.{Plugins, SavedTemplate}
  alias MishkaAutomation.Template.Page.Entry
  alias MishkaAutomation.Template.{Questions, StartLevel}
  alias MishkaAutomation.Tools.Rights
  alias MishkaCmsCoreWeb.Forms.GuardedKeys

  @listed [:mishka_cms, :automation_templates, :listed]
  @events %{
    saved: [:mishka_cms, :automation_templates, :saved],
    updated: [:mishka_cms, :automation_templates, :updated],
    removed: [:mishka_cms, :automation_templates, :removed],
    featured: [:mishka_cms, :automation_templates, :featured]
  }
  @step_prefix "step."
  @all "all"

  @doc "The telemetry event of a listing, see the moduledoc."
  @spec listed_event() :: [atom()]
  def listed_event, do: @listed

  @doc "The telemetry event of what happened to a saved template, see the moduledoc."
  @spec event(:saved | :updated | :removed) :: [atom()]
  def event(name) when is_map_key(@events, name), do: Map.fetch!(@events, name)

  @doc "The value of the group chip that keeps every template."
  @spec all_group() :: String.t()
  def all_group, do: @all

  @doc """
  The group `group` of a saved template as its card shows it: the stored group (as a template
  module wrote it) in the reader's language, so it joins the module's chip whatever the language of
  the person who saved it; "Saved here" when none was chosen.
  """
  @spec group_label(String.t() | nil) :: String.t()
  def group_label(group) when group in [nil, ""], do: saved_group()
  def group_label(group), do: Gettext.dgettext(MishkaCmsCore.Gettext, "default", group)

  @doc "The group of the templates people saved."
  @spec saved_group() :: String.t()
  def saved_group, do: gettext("Saved here")

  @doc """
  Every template of the gallery for `context` (`%{actor:, site_id:}`): the ones people saved first,
  newest first (`MishkaAutomation.Hooks.SavedTemplates`), so a person sees theirs among the first
  cards, then the modules in their order, then the other entries the plugins added. A master on All sites (`site_id` nil) sees the saved
  templates of every site, each of its own site. When a module and an entry have one
  key, the module wins.
  """
  @spec list(map()) :: [Entry.t()]
  def list(context) do
    {modules, added} = gallery(context)
    featured = featured(context[:site_id], context[:actor])

    entries =
      (Enum.map(modules, &Entry.of_module/1) ++ added)
      |> Enum.uniq_by(& &1.key)
      |> Enum.map(&%{&1 | featured_at: Map.get(featured, &1.key)})
      |> Enum.sort_by(&(not &1.saved?))

    :telemetry.execute(
      @listed,
      %{total: length(entries), saved: Enum.count(entries, & &1.saved?)},
      %{site_id: context[:site_id]}
    )

    entries
  end

  @doc """
  The template of `key` for `context`: a module's, an entry a plugin added (a saved one,
  `saved.<id>`, only when the person may use it), or one step type's (`step.<key>`).
  """
  @spec fetch(String.t() | nil, map()) :: {:ok, Entry.t()} | :error
  def fetch(@step_prefix <> key, _context) do
    case Plugins.fetch(:step_types, key) do
      {:ok, module} -> {:ok, Entry.of_step_type(module)}
      :error -> :error
    end
  end

  def fetch(key, context) when is_binary(key) do
    {modules, added} = context |> Map.put(:key, key) |> gallery()

    case Enum.find(modules, &(Plugins.key(&1) == key)) do
      nil -> added |> Enum.find(&(&1.key == key)) |> found()
      module -> {:ok, Entry.of_module(module)}
    end
  end

  def fetch(_key, _context), do: :error

  defp found(nil), do: :error
  defp found(entry), do: {:ok, entry}

  # The event's state: the core's modules, no entry yet, and who asks on which site (`key` when
  # one template is looked for).
  defp gallery(context) do
    state = %{
      entries: [],
      context: Map.merge(%{site_id: nil, actor: nil}, Map.take(context, [:site_id, :actor, :key]))
    }

    {modules, reply} = Plugins.answer(:templates, state)
    {modules, added(reply)}
  end

  defp added(%{entries: entries}) when is_list(entries),
    do: Enum.filter(entries, &is_struct(&1, Entry))

  defp added(_reply), do: []

  @doc """
  The templates featured on the site `site_id`, as `%{key => featured_at}`, read for `actor` in
  one query (`MishkaAutomation.TemplateFeature`); `%{}` with no site. A read that fails is logged
  and features nothing, so the gallery still shows every template.
  """
  @spec featured(String.t() | nil, map() | nil) :: %{String.t() => DateTime.t()}
  def featured(site_id, actor) when is_binary(site_id) do
    case MishkaAutomation.featured_templates(actor: actor, tenant: site_id) do
      {:ok, rows} ->
        Map.new(rows, &{&1.key, &1.featured_at})

      {:error, error} ->
        Logger.warning("automation featured templates were not read: #{Raised.kinds(error)}")
        %{}
    end
  end

  def featured(_site_id, _actor), do: %{}

  @doc "The key of the template that makes a draft with one step of the step type `key`."
  @spec step_key(String.t()) :: String.t()
  def step_key(key), do: @step_prefix <> key

  @doc """
  The templates of group `group` (`"all"` keeps every one) whose name, description or source holds
  every word of `query`, whatever its case.
  """
  @spec filter([Entry.t()], String.t() | nil, String.t() | nil) :: [Entry.t()]
  def filter(entries, group, query) do
    words = words(query)

    Enum.filter(entries, fn entry ->
      in_group?(entry, group) and Enum.all?(words, &String.contains?(haystack(entry), &1))
    end)
  end

  defp in_group?(_entry, group) when group in [nil, "", @all], do: true
  defp in_group?(entry, group), do: entry.group == group

  defp haystack(entry),
    do: String.downcase(Enum.join([entry.name, entry.description, entry.source], " "))

  defp words(nil), do: []
  defp words(query), do: query |> String.downcase() |> String.split(~r/\s+/, trim: true)

  @groups [
    "Content",
    "Second brain",
    "Engineering",
    "Support",
    "Commerce",
    "Marketing",
    "Operations"
  ]

  @doc """
  The group chips of `entries`: "All" first with every template, then each group that has one, the
  design's own groups in its order and any other after them in the order it first appears, and
  "Saved here" last when a template was saved. Each is
  `%{value:, label:, count:}`.
  """
  @spec groups([Entry.t()]) :: [%{value: String.t(), label: String.t(), count: pos_integer()}]
  def groups(entries) do
    saved_group = saved_group()
    {saved, others} = Enum.split_with(entries, &(&1.group == saved_group))

    counted =
      others
      |> Enum.map(& &1.group)
      |> Enum.reject(&is_nil/1)
      |> Enum.frequencies()

    named = others |> Enum.map(& &1.group) |> Enum.reject(&is_nil/1) |> Enum.uniq()
    order = Enum.filter(@groups, &(&1 in named)) ++ (named -- @groups)

    [%{value: @all, label: gettext("All"), count: length(entries)}] ++
      Enum.map(order, &%{value: &1, label: &1, count: counted[&1]}) ++
      saved_chip(saved, saved_group)
  end

  defp saved_chip([], _group), do: []
  defp saved_chip(saved, group), do: [%{value: group, label: group, count: length(saved)}]

  @doc """
  The answers to `entry`'s questions from what a form posted (`params`, text keys or atoms), built
  with its questions' guarded_struct. A refused answer is `{:error, [%{field:, message:}]}` with
  the sentence the page shows under it ("This is needed.").
  """
  @spec answers(Entry.t(), map()) :: {:ok, struct() | nil} | {:error, [map()]}
  def answers(%Entry{questions: nil}, _params), do: {:ok, nil}

  def answers(%Entry{questions: module}, params) do
    case module.builder(GuardedKeys.cast(params || %{}, module)) do
      {:ok, built} -> {:ok, built}
      {:error, errors} -> {:error, Questions.refused(module, errors)}
    end
  end

  @doc """
  `entry`'s answers as its questions start: each field's default, but one that calls itself an
  example: `https://example.com/blog`, `editors@example.com`, `example/repository`,
  `example-channel`. A template gives such a default to a question only the person can answer. It is
  no answer: the form opens with an empty box and its placeholder, and refuses it left empty.
  """
  @spec default_answers(Entry.t()) :: map()
  def default_answers(%Entry{questions: nil}), do: %{}

  def default_answers(%Entry{questions: module}) do
    case module.builder(%{}) do
      {:ok, built} ->
        for {k, v} <- Map.from_struct(built), not example?(v), into: %{}, do: {to_string(k), v}

      {:error, _errors} ->
        %{}
    end
  end

  @doc """
  `default_answers/1` on the site and for the person of `context`: a template that works with a code
  host starts with the site's own connection to it, whatever its name (`Questions.first_connection/2`).
  One query for such a template. A template's own `c:first_answers/1` comes last.
  """
  @spec default_answers(Entry.t(), map()) :: map()
  def default_answers(entry, context) do
    entry
    |> default_answers()
    |> with_connection(entry, context)
    |> Map.merge(first_answers(entry, context))
  end

  defp first_answers(%Entry{origin: {:module, module}}, context) do
    if Code.ensure_loaded?(module) and function_exported?(module, :first_answers, 1),
      do: module.first_answers(context),
      else: %{}
  end

  defp first_answers(_saved, _context), do: %{}

  defp with_connection(answers, entry, context) do
    with %{"connection" => default} <- answers,
         %{connection_kind: kind} <- Enum.find(entry.needs, &to_host?/1) do
      names = for {name, _value} <- Repositories.connections(context, [kind]), do: name
      %{answers | "connection" => Questions.first_connection(default, names)}
    else
      _no_host -> answers
    end
  end

  defp to_host?(%{kind: :connection, connection_kind: kind}), do: Repositories.host_kind?(kind)
  defp to_host?(_need), do: false

  defp example?(value),
    do: is_binary(value) and value =~ ~r/[@\/]example\.com(\/|$)|^example[\/-]/

  @doc """
  What `entry` does with the answers so far (`params`, as a form posts them), in one sentence:
  its module's `describe/1` of the built answers, else its description. Answers that do not build
  yet keep the description.
  """
  @spec describe(Entry.t(), map()) :: String.t()
  def describe(%Entry{origin: {:module, module}} = entry, params) do
    with true <- function_exported?(module, :describe, 1),
         {:ok, %{} = built} <- answers(entry, params) do
      module.describe(built)
    else
      _no -> entry.description
    end
  end

  def describe(entry, _params), do: entry.description

  @doc "The draft `entry` makes with the built `answers`."
  @spec draft(Entry.t(), struct() | nil) :: map()
  def draft(%Entry{origin: {:module, module}}, answers), do: module.draft(answers)

  def draft(%Entry{origin: {:saved, row}, asks: asks}, answers),
    do: Questions.saved_draft(row.draft, asks, answers)

  def draft(%Entry{origin: {:step_type, module}}, _answers), do: Entry.one_step(module)

  @doc """
  The input of `entry`'s sandbox try with the built `answers`: its module's `sample_input/1`, else the
  one sample it has.
  """
  @spec sample_input(Entry.t(), struct() | nil) :: map()
  def sample_input(%Entry{origin: {:module, module}} = entry, answers) do
    if function_exported?(module, :sample_input, 1),
      do: module.sample_input(answers),
      else: entry.sample_input
  end

  def sample_input(entry, _answers), do: entry.sample_input

  @doc "`draft`, made by `entry` from the built `answers`, with the sample input of its tries (`sample_of/1`)."
  @spec put_sample(map(), Entry.t(), struct() | nil) :: map()
  def put_sample(draft, entry, answers) do
    case sample_input(entry, answers) do
      sample when sample == %{} ->
        draft

      sample ->
        Map.put(draft, "metadata", Map.put(draft["metadata"] || %{}, "sample", sample))
    end
  end

  @doc """
  The sample input of a workflow's stored `draft`: the one it was made with (`put_sample/3`), else its
  template's own; `%{}` for a draft of no template.
  """
  @spec sample_of(map()) :: map()
  def sample_of(%{"metadata" => %{"sample" => %{} = sample}}), do: sample

  def sample_of(draft) do
    case fetch(get_in(draft, ["metadata", "template"]), %{}) do
      {:ok, entry} -> entry.sample_input
      :error -> %{}
    end
  end

  @doc """
  The level a workflow made from `entry` starts at on `site_id`, from the `draft` it makes
  (`MishkaAutomation.Template.StartLevel`). Only a template an extension ships may start above level
  1, where every step asks; one a person saved, and a try of one step, start there.
  """
  @spec level(Entry.t(), map(), String.t() | nil) :: 1 | 2
  def level(%Entry{origin: {:module, _module}}, draft, site_id), do: StartLevel.of(draft, site_id)
  def level(_entry, _draft, _site_id), do: 1

  @doc """
  `level/3` for the answers so far (`params`, as a form posts them); of the questions' own defaults
  while the answers do not build yet.
  """
  @spec start_level(Entry.t(), map(), String.t() | nil) :: 1 | 2
  def start_level(entry, params, site_id), do: elem(start(entry, params, site_id), 0)

  @doc """
  `start_level/3` with why it is 1: `:saved` for a template no extension ships, else as
  `MishkaAutomation.Template.StartLevel.why/2` says; nil at level 2 and while no answers build.
  """
  @spec start(Entry.t(), map(), String.t() | nil) ::
          {1 | 2, StartLevel.why() | :saved | nil}
  def start(%Entry{origin: {:module, _module}} = entry, params, site_id) do
    with {:error, _refused} <- answers(entry, params), {:error, _none} <- answers(entry, %{}) do
      {1, nil}
    else
      {:ok, built} ->
        case StartLevel.why(draft(entry, built), site_id) do
          nil -> {2, nil}
          why -> {1, why}
        end
    end
  end

  def start(_entry, _params, _site_id), do: {1, :saved}

  @doc """
  `draft`, one `entry` made, with what a person `picked` in the set-up in place of what the site
  lacks (`MishkaAutomation.Template.Need.keys/1`): each need puts its own in the steps.
  """
  @spec instead(map(), Entry.t(), map() | nil) :: map()
  def instead(draft, _entry, picked) when picked in [nil, %{}], do: draft

  def instead(draft, %Entry{needs: needs}, picked) do
    checks =
      for %{check: check} <- needs, function_exported?(check, :instead, 2), uniq: true, do: check

    steps =
      for step <- draft["steps"] || [],
          do: Enum.reduce(checks, step, & &1.instead(&2, picked))

    Map.put(draft, "steps", steps)
  end

  @doc """
  The budgets `entry` gives the workflow made from it with the built `answers`, as a draft's
  metadata keeps them: `[%{"period" => "month", "cap" => 20}]`; none for a template without
  `budgets/1`.
  """
  @spec budgets(Entry.t(), struct() | nil) :: [map()]
  def budgets(%Entry{origin: {:module, module}}, answers) do
    case function_exported?(module, :budgets, 1) do
      true ->
        for %{period: period, cap: cap} <- module.budgets(answers),
            do: %{"period" => to_string(period), "cap" => cap}

      false ->
        []
    end
  end

  def budgets(_entry, _answers), do: []

  @doc """
  What `entry` needs, each with `connected?` for the site `site_id`: a connection of that name of
  the site (one query for them all), an extension that is loaded, or a set up its module finds, for
  what the steps that need it are set to (`c:MishkaAutomation.Template.Need.missing/2`, whose `why`
  and `instead` the need then holds). A master on All sites has no site, so no connection is connected.

  `answers` are the answers to its questions so far (text or atom keys, or nil). A saved template
  that asks which connection its steps use needs the one answered instead of the one named in its
  saved draft (`wanted/2`); an empty answer keeps the saved one. A template that works with a code host and has
  the person pick one of several connections to it is connected.
  """
  @spec needs(Entry.t(), String.t() | nil, map() | nil, map() | nil) :: [map()]
  def needs(entry, site_id, actor, answers \\ nil) do
    entry |> wanted(answers) |> connected(site_id, actor)
  end

  @doc """
  What `actor` may not do on `site_id` that a step of `entry` does, a sentence for each tool
  (`MishkaAutomation.Tools.Rights`): the workflow they make from it runs as them, so that step
  could not work. None on All sites, where no site's tools are known. One read of the person's permissions,
  none when they are loaded.
  """
  @spec lacking(Entry.t(), String.t() | nil, map() | nil) :: [String.t()]
  def lacking(_entry, nil, _actor), do: []

  def lacking(%Entry{steps: steps}, site_id, actor) do
    names = for %{tool: name} when is_binary(name) <- steps, uniq: true, do: name
    lacking = Rights.lacking(names, actor, site_id)
    for name <- names, sentence = lacking[name], do: sentence
  end

  @doc """
  What `entry` needs, with no database read: its `needs`, or for a saved template that asks which
  connection to use and has an answer for it, the connection named by that answer on every step
  that signs in (`MishkaAutomation.Template.Questions.put_connection/2`) beside its other needs. A template module whose
  questions name a `connection` needs the connection answered in place of the one it names.
  """
  @spec wanted(Entry.t(), map() | nil) :: [map()]
  def wanted(%Entry{origin: {:saved, row}, asks: asks, needs: needs}, %{} = answers)
      when is_list(asks) do
    case :connection in asks and answered(answers, :connection) do
      name when is_binary(name) and name != "" ->
        row.draft
        |> Questions.put_connection(name)
        |> Questions.connections()
        |> Kernel.++(Enum.reject(needs, &(&1.kind == :connection)))

      _unanswered ->
        needs
    end
  end

  def wanted(%Entry{origin: {:module, _module}, needs: needs}, %{} = answers) do
    case answered(answers, :connection) do
      name when is_binary(name) and name != "" ->
        Enum.map(needs, fn
          %{kind: :connection} = need -> %{need | name: name}
          need -> need
        end)

      "" ->
        Enum.map(needs, &if(to_host?(&1), do: Map.put(&1, :any_of_kind?, true), else: &1))

      _unanswered ->
        needs
    end
  end

  def wanted(%Entry{needs: needs}, _answers), do: needs

  defp answered(answers, key), do: Map.get(answers, key) || Map.get(answers, to_string(key))

  defp connected([], _site_id, _actor), do: []

  defp connected(needs, site_id, actor) do
    found = connections_found(needs, site_id, actor)
    Enum.map(needs, &looked(&1, found, site_id))
  end

  # What the site has of them, by name and, for a need any of its kind answers, by kind.
  defp connections_found(needs, site_id, actor) when is_binary(site_id) do
    wanted = for %{kind: :connection, name: name} <- needs, do: String.downcase(name)
    kinds = for %{any_of_kind?: true, connection_kind: kind} <- needs, do: kind

    case wanted do
      [] -> []
      names -> site_connections(site_id, actor, names, kinds)
    end
  end

  defp connections_found(_needs, _site_id, _actor), do: []

  defp site_connections(site_id, actor, names, kinds) do
    MishkaAutomation.Connection
    |> Ash.Query.filter(fragment("lower(?::text)", name) in ^names or kind in ^kinds)
    |> Ash.Query.select([:name, :kind])
    |> Ash.read(tenant: site_id, actor: actor)
    |> case do
      {:ok, rows} -> Enum.map(rows, &{String.downcase(to_string(&1.name)), &1.kind})
      {:error, _error} -> []
    end
  end

  defp looked(%{kind: :setup, check: check, steps: [_one | _more] = steps} = need, found, site_id)
       when is_binary(site_id) do
    case function_exported?(check, :missing, 2) do
      true -> missing(need, check.missing(site_id, steps))
      false -> Map.put(need, :connected?, connected?(need, found, site_id))
    end
  end

  defp looked(need, found, site_id),
    do: Map.put(need, :connected?, connected?(need, found, site_id))

  defp missing(need, nil), do: Map.put(need, :connected?, true)
  defp missing(need, missing), do: need |> Map.merge(missing) |> Map.put(:connected?, false)

  defp connected?(%{any_of_kind?: true, connection_kind: kind}, found, _site_id),
    do: List.keymember?(found, kind, 1)

  defp connected?(%{kind: :connection, name: name}, found, _site_id),
    do: List.keymember?(found, String.downcase(name), 0)

  defp connected?(%{kind: :extension, app: app}, _found, _site_id), do: installed?(app)

  defp connected?(%{kind: :setup, check: check}, _found, site_id) when is_binary(site_id),
    do: check.connected?(site_id)

  defp connected?(_need, _found, _site_id), do: false

  @doc "Whether the extension whose OTP application is `app` is installed."
  @spec installed?(atom()) :: boolean()
  def installed?(app), do: Application.spec(app, :vsn) != nil

  @doc "The saved template row of `entry`, or nil for one that was not saved."
  @spec saved_row(Entry.t()) :: SavedTemplate.t() | nil
  def saved_row(%Entry{origin: {:saved, row}}), do: row
  def saved_row(_entry), do: nil
end
