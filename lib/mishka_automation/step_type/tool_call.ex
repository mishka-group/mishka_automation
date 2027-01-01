# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.ToolCall do
  @moduledoc """
  Calls one tool of the Library (#156, `MishkaAutomation.Tools`): an operation an installed
  extension declares on `agent:operations`, the Ash action of one of its resources, such as
  `blog:blog_post:publish`. Its `args` may hold `{{path}}` placeholders, filled from the run as a
  signal's data is (`%{"id" => "{{input.post.id}}"}`); an update or a removal names its record
  by `id`.

  It obeys the site's choices in the Library (`MishkaAutomation.Settings.StandIns`) and the hub's
  rules for a workflow's step (`MishkaAutomation.Hub.Rules.verdict/4` with `{:workflow, actor}`,
  #193) with the values it hands the tool (`MishkaAutomation.Hub.Rules.called/6`, the question the
  hub's door asks: the blog's `create` asks when it publishes), read again each time it runs, on
  the run's site and on one its values name (`site_id`):

    * a tool turned off ("Turn it off"), set to "Never" here, kept for a person or gone with its
      server is one the step waits for (#348, `MishkaAutomation.Engine.Needs`): the engine holds
      the start of a run that surely reaches the step, or the run at the step, and says why. In a
      sandbox run, which waits for nothing, the step fails;
    * what a rule refuses to this one person, to these values, or never allows a run already under
      way fails the step with the rule's line, never tried again;
    * "Ask first" opens a card for the people `answered_by` names, else those of the workflow
      (`MishkaAutomation.Workflow.Answerers`), else the person the run acts as, and calls the tool only once it is approved; refused, the step ends `rejected`, also
      when the tool was set to run without asking while the card waited;
    * "Without asking" calls it at once.

  Its card says what a yes lets through (#308): the tool's readable name, the values the step will
  hand it in words, and the whole behind the button "What it hands the tool"
  (`MishkaAutomation.Tools.Handed`), a secret hidden in both while the tool gets the real one. A
  change says its values as a hub call's card does (`MishkaAutomation.Hub.DryRun.writes/4`): the
  name of the record, each value as the tool will save it (the slug `my-post`, not "My post") and,
  beside it, the one the record has now. Values the tool certainly refuses, by its action or by the
  schema of its outside server, open no card: the step fails with why. The
  card also keeps a mark of what the step hands on. After the yes the step fills the values again, and
  when they are no longer the ones the card showed (a plugin before the step set it otherwise, say) it
  runs nothing: it opens a new card that says so, with the values as they are now.

  The workflow's level holds the step by what its tool does (`effect_of/2`,
  `MishkaAutomation.Trust.Gate.of/2`), as it holds an AI step's call of the same tool: "Without
  asking" is the site's choice, and a level still asks before an outside or a permanent tool. When
  the level or the step's Guard asks, that card is this one (`card/2`, #310): one yes is for both,
  and "Ask first" opens no second card. A tool that no yes could let run (off, "Never", kept for a
  person, or gone), or that refuses its values, opens no card at all: the step waits for it, or fails with why (`cannot/2`).

  A yes to a change or a removal belongs to the record as the card showed it, as a yes to the card
  of a hub call does (`MishkaAutomation.Hub.Seen`): the record is read again once the answer
  comes, and when it changed since, nothing is written and the step asks again with the values of
  now. The write itself takes only the record that was compared.

  A tool of an outside server (`outside:<prefix>:<tool>`, #183), or one only the MCP hub's plugins
  declare (`"hub:tools"`, such as `knowledge.save`), runs through the hub's door
  instead (`MishkaAutomation.Hub.Call.run/4` with `asked: true`, since this step already asked
  when its policy says so), as the person the run acts as: an outside server's behind its breaker
  and limits, the hub's own with what its declaration fixes, such as the sandbox of
  `workflows.dry_run`. The door logs it like a hub call, and the answer is the step's `result`;
  `since` and `limit` are not for it. So every tool the Library offers is one a step may call.

  Any other call runs through `MishkaAutomation.Tools.Run` (the MCP hub runs the same action), as the
  run's person on the run's site (`actor`, `tenant`), so the CMS's policies
  hold for it as for them, and carries the run's origin (`MishkaAutomation.Engine.Origin.opts/2`),
  so the CMS event it fires does not start its own workflow again. It says it may change the
  tool's resource (`writes_for/1`), which the Audit's `trigger_loop` reads. Its output is the
  record the action answered as plain fields (`MishkaAutomation.Triggers.Events.fields/1`), a
  read's records under `records`, and a `made` line.

  `about` is what its card says first, one line filled from the run: a tool that is handed only an
  id says nothing a person can judge, so the step says what it is about (the comment it approves).
  It is for the person alone, the tool never gets it.

  A read is bounded: it hands on at most `limit` records (50 unless set, at most 500), with how
  many there are in all under `count` and how many it left out under `more` (one count, only when
  there are more than `limit`). With `since` (a time, or `{{path}}` to one, such as a schedule's
  `{{input.since}}`) it reads only the records made since then (`inserted_at`); a tool whose
  records keep no such time fails the step with a sentence. An empty `since` reads them all.
  `since_done` names a later step: it reads on from when this step last read in a run in which that
  step did its work, and `since` counts only until then (`MishkaAutomation.StepType.Since`).
  `leave_refused` names a later step that asks: a record a person turned down there is left out until
  somebody changes it (`MishkaAutomation.StepType.TurnedDown`).
  `by` names another time of its records to go by, such as `published_at`; `older_than_days`
  reads only the ones older than that; `order` hands on the newest or the oldest first.

  Where the CMS keeps receipts, a change of a tool an extension declares as an operation leaves one
  (#341, `MishkaAutomation.Receipts.ToolReceipt`), and the step run keeps its id: the step ends as
  the action answered, and its receipt says what the CMS itself found. A sandbox run calls no tool,
  so it leaves none.

  A repeat may call the tool twice (`repeat: :unsafe`): an Ash action has no key it honours, so a
  step of it is tried once.
  """

  use MishkaAutomation.StepType,
    key: "cms.tool_call",
    label: "Use a CMS tool",
    summary: "Calls a tool of the Library, as its policy on the site allows.",
    kind: :tool,
    effect: :undoable,
    repeat: :unsafe,
    waits: true,
    outcomes: ["ok", "rejected"],
    failures: ["rejected"],
    settings: MishkaAutomation.StepType.ToolCall.Settings

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Engine.{Lines, Needs, Origin}
  alias MishkaAutomation.Guard.Words

  alias MishkaAutomation.Hub.{
    Asked,
    Call,
    Caller,
    Catalog,
    DryRun,
    Error,
    Rule,
    Rules,
    Seen,
    Servers
  }

  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.Hub.Servers
  alias MishkaAutomation.Hub.Servers.Arguments
  alias MishkaAutomation.Hub.Tool, as: HubTool
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Shapes
  alias MishkaAutomation.StepType.{DryCheck, Helpers, Human, Made, Since, TurnedDown}
  alias MishkaAutomation.Tools
  alias MishkaAutomation.Tools.{Handed, Run}
  alias MishkaAutomation.Triggers.Events
  alias MishkaCmsCore.Agent.{Actions, Operation}
  alias MishkaCmsCore.Runtime.States.SiteState

  @impl MishkaAutomation.StepType
  @doc "Other names people know it by."
  def asked_by, do: "action, create, update, delete, record, MCP, API"

  defmodule Settings do
    @moduledoc "The tool it calls, by name, what it hands it, and who answers when it asks first."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :tool, String.t(),
        enforce: true,
        derives:
          "sanitize(trim, downcase) validate(string, max_len=160, regex=^[a-z0-9_]+([:.][a-z0-9_]+)+$)"

      dynamic_field :args,
        doc: "Names and values the tool is handed; {{path}} takes a value of the run."

      field :answered_by, list(String.t()),
        derives: "validate(optional=[list])",
        doc:
          "Who answers its card when the tool asks first, and sees what this step hands the tool; empty: the people the workflow names, else the person the run acts as."

      field :about, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=2000])",
        doc:
          "What its card says first, for the person who answers; {{path}} takes a value of the run."

      field :since, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=200])",
        doc: "A read: only records made since this time; {{path}} takes it from the run."

      field :since_done, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=80])",
        doc:
          "A read: the id of a later step, such as the one that sends; only records made since that step last did its work."

      field :leave_refused, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=80])",
        doc:
          "A read: the id of a later step that asks a person; a record turned down there is left out until somebody changes it."

      field :by, String.t(),
        derives:
          "sanitize(trim) validate(optional=[string, max_len=80, regex=^[a-z][a-z0-9_]*$])",
        doc:
          "A read: the time of a record it goes by, such as published_at; empty: when it was made."

      field :older_than_days, integer(),
        derives:
          "sanitize(string_integer) validate(optional=[integer, min_len=1, max_len=36500])",
        doc: "A read: only records older than this many days."

      field :order, String.t(),
        derives: "sanitize(trim, downcase) validate(optional=[enum=String[newest::oldest]])",
        doc: "A read: the newest or the oldest first; empty: as the tool hands them."

      field :limit, integer(),
        default: 50,
        derives: "sanitize(string_integer) validate(optional=[integer, min_len=1, max_len=500])",
        doc: "A read: at most this many records are handed on; the rest are counted."
    end
  end

  @impl MishkaAutomation.StepType
  @doc "The words of its Setup's fields."
  def labels,
    do: %{
      tool: gettext("Tool"),
      args: gettext("What it hands the tool"),
      answered_by: gettext("Who answers when it asks first"),
      about: gettext("What its card says first"),
      since: gettext("Only records made since (a read)"),
      since_done: gettext("Only records since this step last did its work (a read)"),
      leave_refused: gettext("Leave out records this step was refused (a read)"),
      by: gettext("The time it goes by (a read)"),
      older_than_days: gettext("Only records older than days (a read)"),
      order: gettext("Newest or oldest first (a read)"),
      limit: gettext("At most this many records (a read)")
    }

  @impl MishkaAutomation.StepType
  @doc """
  The Setup's keys in the builder: the tool, a search picker of the tools the Library lists for the site
  by name or key, then the settings' own.
  """
  @spec setup_keys(map()) :: [keyword()]
  def setup_keys(context) do
    for key <- MishkaCmsCoreWeb.Forms.GuardedKeys.keys(Settings) do
      case key[:name] do
        :tool ->
          Keyword.merge(key,
            type: :select,
            mode: :search,
            page_size: 20,
            options: offered(context[:site_id]),
            placeholder: gettext("Search the tools by name or key"),
            span: 2
          )

        _own ->
          key
      end
    end
  end

  defp offered(site_id) do
    for %{name: name, resource: resource} <- Catalog.library(site_id),
        do: {"#{Tools.readable(name, resource)} · #{name}", name}
  end

  @impl MishkaAutomation.StepType
  @doc "What its Setup says under its fields: who sees what the step hands the tool."
  def setup_note,
    do: gettext("Who answers when it asks first: they see what this step hands the tool.")

  @impl MishkaAutomation.StepType
  @doc """
  The tool's resource, as `<app>:<resource>`, unless the tool only reads; with what it does to it
  when that is a change or a removal (`<app>:<resource>:update`).
  """
  def writes_for(%{tool: name}) when is_binary(name) do
    case {Tools.of(name), String.split(name, ":")} do
      {%{risk: :read}, _parts} -> []
      {tool, [app, resource | _action]} -> [app <> ":" <> resource <> only(tool)]
      _other -> []
    end
  end

  def writes_for(_settings), do: []

  defp only(%{resource: resource, action: name}) when is_atom(resource) and resource != nil do
    case Ash.Resource.Info.action(resource, name) do
      %{type: type} when type in [:update, :destroy] -> ":#{type}"
      _makes_or_unknown -> ""
    end
  end

  defp only(_no_action), do: ""

  @impl MishkaAutomation.StepType
  @doc "What its tool does (`MishkaAutomation.Tools.effect/1`), or nil when no extension or server has it."
  def effect_of(%{tool: name}, site_id) when is_binary(name) do
    case name |> String.trim() |> String.downcase() |> Tools.of(site_id) do
      %{missing?: true} -> nil
      tool -> Tools.effect(tool)
    end
  end

  def effect_of(%{"tool" => name}, site_id), do: effect_of(%{tool: name}, site_id)
  def effect_of(_settings, _site_id), do: nil

  @impl MishkaAutomation.StepType
  @doc "A tool of an outside server that only reads is handed its values there; one of the CMS reads here."
  def reaches(%{"tool" => name, "args" => args}) when is_binary(name) do
    case name |> String.trim() |> String.downcase() |> Servers.prefix() do
      nil -> :anyone
      _server -> {:sends, Helpers.paths(args)}
    end
  end

  def reaches(_settings), do: :anyone

  @impl MishkaAutomation.StepType
  @doc "What a sandbox run writes down: the tool and what it would be handed."
  def preview(settings, context),
    do: %{"tool" => settings.tool, "args" => Helpers.filled(settings.args, context[:data] || %{})}

  @impl MishkaAutomation.StepType
  @doc """
  The step's own card, when the workflow's level or the step's Guard asks before it (#310): what it
  would ask when its tool asks first, for the people `answered_by` names. nil for a tool no
  installed extension has.
  """
  def card(settings, context) do
    case Tools.of(settings.tool, context[:site_id]) do
      %{missing?: true} ->
        nil

      tool ->
        data = context[:data] || %{}
        change = change(tool, settings, data, context)

        tool
        |> said(settings, data, context, change)
        |> Map.put(:answered_by, settings.answered_by)
    end
  end

  @impl MishkaAutomation.StepType
  @doc """
  The change it would make, as the card of an approval before it lists it: the words and the mark of its
  own card, and who answers that one. nil for a read, for a tool no step may use now, and for a change
  nobody can tell: the tool refuses the values, or only its own server knows what it does and has not
  said it.
  """
  def covered(settings, context) do
    tool = Tools.of(settings.tool, context[:site_id])
    data = context[:data] || %{}

    with false <- tool.risk == :read,
         {:ok, _verdict} <- usable(tool, Helpers.filled(settings.args, data), context),
         change = change(tool, settings, data, context),
         true <- change != nil or taken_outside?(tool, settings, data, context) do
      said = said(tool, settings, data, context, change)

      %{
        tool: tool.name,
        name: said.prompt,
        lines: said.body,
        look: Map.take(said.look, ["label", "rows"]),
        handed: said.handed,
        record: changes(change),
        answered_by: answerers(settings.answered_by, context[:actor])
      }
    else
      _nothing_to_cover -> nil
    end
  end

  defp taken_outside?(tool, settings, data, context),
    do: outside(tool) != nil and is_nil(unfit(tool, settings, data, context))

  @impl MishkaAutomation.StepType
  @doc """
  An output like a real one, for the steps after it in a sandbox run: no records for a read
  (the sandbox writes every call down, a read too, since a tool's risk is not its effect).
  """
  def sample(%{tool: name}, _context) do
    case {by_door?(name), Tools.of(name)} do
      {true, _tool} -> %{"result" => %{}}
      {false, %{risk: :read}} -> %{"records" => [], "count" => 0, "more" => 0}
      {false, _change} -> %{}
    end
  end

  @impl MishkaAutomation.StepType
  @doc "The records of a read, with the fields of the tool's resource (`MishkaAutomation.Triggers.Events.names/1`)."
  def lists(%{tool: name}) do
    with false <- by_door?(name),
         [_one | _more] = fields <- name |> Tools.of() |> Tools.records_hold() do
      %{"records" => fields}
    else
      _no_records -> %{}
    end
  end

  @impl MishkaAutomation.StepType
  @doc """
  The records its tool read, each as old as its last change, or the one it wrote, which is as new as
  the run. A tool of an outside server names none: what it answers is that server's word.
  """
  def records_of(%{"tool" => name}, output) do
    case {by_door?(name), output} do
      {true, _output} ->
        []

      {false, %{"records" => records}} when is_list(records) ->
        Enum.flat_map(records, &read_one/1)

      {false, %{"id" => id}} when is_binary(id) ->
        [%{id: id, label: titled(output), made_at: nil}]

      _no_record ->
        []
    end
  end

  def records_of(_settings, _output), do: []

  defp read_one(%{"id" => id} = record) when is_binary(id),
    do: [%{id: id, label: titled(record), made_at: last_changed(record)}]

  defp read_one(_no_record), do: []

  defp titled(record) do
    ["title", "name", "slug"]
    |> Enum.find_value(&(is_binary(record[&1]) and record[&1] != "" and record[&1]))
    |> then(&if(&1, do: String.slice(&1, 0, 200)))
  end

  # Its last change when the record shows it; many resources do not, and the id says when it was made.
  defp last_changed(%{"id" => id} = record) do
    with at when is_binary(at) <- record["updated_at"] || record["inserted_at"],
         {:ok, at, _offset} <- DateTime.from_iso8601(at) do
      at
    else
      _not_shown -> made_at(Ecto.UUID.dump(id))
    end
  end

  defp made_at({:ok, <<ms::48, 7::4, _rest::76>>}) do
    case DateTime.from_unix(ms, :millisecond) do
      {:ok, at} -> at
      {:error, _no_date} -> nil
    end
  end

  defp made_at(_no_time), do: nil

  @impl MishkaAutomation.StepType
  @doc """
  Whether its tool's own action would take what the step hands it, as the person the run acts for
  (`MishkaAutomation.Tools.DryCheck`). A tool that is off or no workflow may use refuses with that
  sentence; one of an outside server only it knows.
  """
  def dry_check(settings, context) do
    tool = Tools.of(settings.tool, context[:site_id])
    args = Helpers.filled(settings.args, context[:data] || %{})
    opts = Origin.opts(context, tenant: context[:site_id], actor: context[:actor])

    case {usable(tool, args, context), by_door?(tool.name)} do
      {{:error, %{message: why}}, _door} -> {:refuses, why}
      {{:ok, _rule}, true} -> {:unknown, DryCheck.untried()}
      {{:ok, _rule}, false} -> Tools.DryCheck.check(tool, args, opts)
    end
  end

  @impl MishkaAutomation.StepType
  @doc """
  Why no yes lets it run now: its tool is gone, off, never allowed here or a person's only, or refuses
  the values it would be handed.
  """
  def cannot(settings, context) do
    data = context[:data] || %{}
    tool = Tools.of(settings.tool, context[:site_id])

    case usable(tool, Helpers.filled(settings.args, data), context) do
      {:error, %{message: why}} -> why
      {:ok, _verdict} -> unfit(tool, settings, data, context)
    end
  end

  @impl MishkaAutomation.StepType
  @doc "Nothing beside the `{{path}}` texts of its settings."
  def reads(_settings), do: []

  @impl MishkaAutomation.StepType
  @doc "A tool of a server outside the site answers in that server's words, and Knowledge's may find a note that holds such words."
  def words_of(settings, answer) do
    case Servers.only_prefix([settings["tool"] || ""]) != nil or Words.from_outside?(answer) do
      true -> :outside
      false -> :passes
    end
  end

  @impl Jido.Action
  def run(%{settings: %{tool: tool}}, %{resume: %{"gone" => server}}),
    do:
      refused(
        plain(
          "default",
          gettext_noop("The server \"{$server}\" was removed, so its tool {$tool} can't run."),
          server: server,
          tool: tool
        )
      )

  def run(%{settings: settings, input: data}, context) do
    tool = Tools.of(settings.tool, context[:site_id])
    args = Helpers.filled(settings.args, data)

    case {usable(tool, args, context), context[:resume]} do
      {{:ok, %{cap: cap}}, nil} when cap == :alone or is_map_key(context, :let) ->
        call(tool, settings, data, context)

      {{:ok, _asks}, nil} when is_map_key(context, :trial) ->
        refused(
          gettext(
            "This tool asks a person first, so a trial does not call it. Give the example its answer."
          )
        )

      {{:ok, _asks}, nil} when is_map_key(context, :yes) and is_binary(context.yes) ->
        answer = %{"answer" => "approved", "handed" => context.yes}
        tool |> asked(settings, data, context, answer) |> covered_said()

      {{:ok, _asks_or_answered}, resume} ->
        asked(tool, settings, data, context, resume)

      {refused, _resume} ->
        waits(refused, tool, context)
    end
  end

  # The step's log says why nobody was asked about a tool that asks first.
  defp covered_said({:ok, %{wait: _own_card}} = asks_again), do: asks_again

  defp covered_said({:ok, done}) do
    line = %{
      level: "info",
      message:
        plain(
          "default",
          gettext_noop("The approval before it showed this change, so its yes let it run."),
          []
        )
    }

    {:ok, Map.update(done, :log, [line], &[line | &1])}
  end

  defp covered_said(failed), do: failed

  # The engine asked whether the tool runs a moment before (`MishkaAutomation.Engine.Needs`), and it was
  # turned off since: the step did nothing, and its run waits for it. What a rule of the site never
  # allows, or refuses to this one person, fails the step.
  defp waits(refused, _tool, %{sandbox: true}), do: refused

  defp waits(refused, tool, context) do
    need = "tool:" <> tool.name

    case Needs.missing([need], context[:site_id]) do
      %{^need => %{source: :blocked}} -> refused
      %{^need => _missing} -> {:ok, %{wait: %{needs: [need]}}}
      _runs_for_others -> refused
    end
  end

  @doc """
  How `tool` (a `MishkaAutomation.Tools` entry) stands for a workflow's step on `site_id` whose run
  acts as `actor`: `:missing` (nothing installed has it), `:off` (its switch in the Library), or the
  rule that holds, whose `cap` `:never` or `:person` no step passes. With the `args` the step hands
  it, the rules about its input too (`MishkaAutomation.Hub.Rules.called/6`); without them (nil) the
  tool as it stands whatever it is handed. The step asks it each time it runs, and the editor's Audit
  before that.
  """
  @spec stands(map(), String.t() | nil, map() | nil, map() | nil) ::
          :missing | :off | Rule.t()
  def stands(tool, site_id, actor, args \\ nil)
  def stands(%{missing?: true}, _site_id, _actor, _args), do: :missing

  def stands(tool, site_id, actor, args) do
    [site_id | elsewhere(args)]
    |> Enum.uniq()
    |> Enum.map(&stands_on(tool, &1, actor))
    |> Enum.reduce(&stricter/2)
    |> with_args(tool, site_id, actor, args)
  end

  defp stands_on(tool, site_id, actor) do
    case MapSet.member?(StandIns.tools_off(site_id), tool.name) do
      true -> :off
      false -> site_id |> Rules.of({:workflow, actor}) |> Rules.verdict(tool, {:workflow, actor})
    end
  end

  defp stricter(there, here) when :off in [there, here], do: :off
  defp stricter(there, here), do: if(Rules.looser?(here.cap, there), do: there, else: here)

  defp with_args(standing, _tool, _site_id, _actor, args) when standing == :off or is_nil(args),
    do: standing

  defp with_args(verdict, tool, site_id, actor, args) do
    input = args |> arranged(tool) |> Map.delete("id")
    record = {args["id"], actor: actor, tenant: site_id}
    Rules.called(verdict, tool, input, {:workflow, actor}, [site_id | elsewhere(args)], record)
  end

  @doc """
  What a rule about the input of `tool` says of the values a step is set to, before any run, for the
  editor's Audit: `{:now, rule}` when a value written in the step falls under it,
  `{:may, rule, names}` when the input it is about (`names`) takes its value from the run,
  `{:record, rule}` when it holds for the record the step changes, which only its run knows, or nil when
  the tool stands as it does whatever it is handed.
  """
  @spec by_input(map(), String.t() | nil, map() | nil, map() | nil) ::
          {:now, Rule.t()} | {:may, Rule.t(), [String.t()]} | {:record, Rule.t()} | nil
  def by_input(tool, site_id, actor, args) do
    case stands(tool, site_id, actor) do
      %Rule{} = verdict -> by_input(verdict, tool, site_id, actor, args || %{})
      _missing_or_off -> nil
    end
  end

  defp by_input(verdict, tool, site_id, actor, args) do
    input = arranged(args, tool)
    later = for {name, value} <- input, Helpers.from_run?(value), do: name
    known = Map.merge(input, Map.new(later, &{&1, nil}))
    asker = {:workflow, actor}

    case Rules.called(verdict, tool, Map.delete(known, "id"), asker, [site_id]) do
      ^verdict ->
        verdict
        |> Rules.could_be(tool, later, asker, site_id)
        |> may(verdict, later)
        |> or_record(verdict, tool)

      rule ->
        {:now, rule}
    end
  end

  defp or_record(nil, verdict, tool) do
    if rule = Rules.on_record(verdict, tool), do: {:record, rule}
  end

  defp or_record(may, _verdict, _tool), do: may

  defp may(verdict, verdict, _later), do: nil

  defp may(rule, _verdict, later),
    do: {:may, rule, Enum.filter(later, &is_map_key(rule.when, &1))}

  # Another site the values name: its rules hold too. A site of no such id has no rules to ask.
  defp elsewhere(%{"site_id" => site_id}) when is_binary(site_id),
    do: if(SiteState.exists?(site_id), do: [site_id], else: [])

  defp elsewhere(_own_site), do: []

  # The values the tool's own inputs get: a tool the door runs may take them under "input".
  defp arranged(args, %{name: name}) do
    with true <- by_door?(name),
         %{} = tool <- hub_tool(name),
         {:ok, %{"input" => %{} = input}} <- HubTool.arranged(tool, args) do
      input
    else
      _flat_or_refused_by_the_door -> args
    end
  end

  defp hub_tool(name), do: Enum.find(Catalog.tools(), &(&1.name == name))

  # What the site and the hub's rules say of the tool and its values now, or why no step may use it.
  defp usable(tool, args, context) do
    case stands(tool, context[:site_id], context[:actor], args) do
      :missing ->
        refused(
          plain("default", gettext_noop("No installed extension has the tool {$name}."),
            name: tool.name
          )
        )

      :off ->
        refused(gettext("This tool is off."))

      %{cap: :never, source: :blocked} = rule ->
        refused(Call.blocked_text(tool, rule))

      %{cap: :never} ->
        refused(gettext("This tool never runs from a workflow on this site."))

      %{cap: :person, line: line} ->
        refused(
          plain("default", gettext_noop("Only a person may do this: {$what}."),
            what: line || tool.name
          )
        )

      verdict ->
        {:ok, verdict}
    end
  end

  # Nobody is asked about values the tool refuses. What shows no change is asked first.
  defp asked(tool, settings, data, context, nil) do
    change = change(tool, settings, data, context)

    case is_nil(change) && unfit(tool, settings, data, context) do
      why when is_binary(why) ->
        refused(why)

      _taken ->
        {:ok, %{wait: %{decision: decision(tool, settings, data, context, change)}}}
    end
  end

  defp asked(tool, settings, data, context, %{"answer" => "approved"} = answer) do
    change = change(tool, settings, data, context)
    before = Map.get(answer, "handed", :unsealed)

    with true <- before in [:unsealed, seal(tool, settings, data, context, change)],
         context = Map.put(context, :seen, seen(change)),
         :changed <- call(tool, settings, data, context) do
      asks_again(before, tool, settings, data, context)
    else
      false -> asks_again(before, tool, settings, data, context)
      done -> done
    end
  end

  defp asked(_tool, _settings, _data, _context, resume),
    do: {:ok, %{outcome: "rejected", output: Map.take(resume, ["note", "by"])}}

  # What the tool itself says is wrong with the values of the step: its action, or the schema of an
  # outside server's; nil when nothing certainly is. Of a read of the CMS it asks nothing.
  defp unfit(%{server_id: id, name: name}, settings, data, context) when is_binary(id) do
    with %HubTool{} = tool <-
           context[:site_id] |> Servers.site_tools() |> Enum.find(&(&1.name == name)),
         {:invalid, _kind, table} <-
           Arguments.refusal(tool, Helpers.filled(settings.args, data), loose: true) do
      Error.sentence_of(table)
    else
      _taken_or_gone -> nil
    end
  end

  defp unfit(tool, settings, data, context) do
    case dry(tool, Helpers.filled(settings.args, data), context) do
      {:invalid, why} -> why
      _taken_or_not_known -> nil
    end
  end

  defp asks_again(before, tool, settings, data, context) do
    change = change(tool, settings, data, context)
    decision = decision(tool, settings, data, context, change)
    changed = Handed.changed(before, decision)

    case is_nil(change) && unfit(tool, settings, data, context) do
      why when is_binary(why) ->
        refused(why)

      _taken ->
        {:ok,
         %{
           wait: %{decision: Map.update!(decision, :body, &(changed <> "\n\n" <> &1))},
           log: [%{level: "warn", message: changed}]
         }}
    end
  end

  defp decision(tool, settings, data, context, change) do
    Human.decision(
      "approval",
      %{
        prompt: "",
        answered_by: answerers(settings.answered_by, context[:actor]),
        form: nil,
        timeout_hours: nil
      },
      data,
      context
    )
    |> Map.merge(said(tool, settings, data, context, change))
  end

  # What its card says of the step, whoever asks: the step itself, or the level gate before it.
  defp said(tool, settings, data, context, change) do
    name = tool.name |> Tools.readable(tool.resource) |> Handed.clean() |> String.slice(0, 80)
    writes = writes(change, settings, data, context)
    about = about(settings.about, data)

    %{
      title: plain("default", gettext_noop("Let this workflow use \"{$tool}\"?"), tool: name),
      prompt: name,
      body:
        about
        |> Enum.map(fn {name, value} -> Handed.line(name, value, place(), 1_000) end)
        |> then(&(outside_words(tool) ++ &1))
        |> Kernel.++(writes |> DryRun.on_card() |> Handed.lines(place()))
        |> Kernel.++(bounds_said(tool, settings, data, context))
        |> Enum.join("\n"),
      look: Handed.listed(about ++ writes.values, place()),
      handed: seal(tool, settings, data, context, change),
      outside: Servers.only_prefix([tool.name]),
      calls: [called(tool, change)]
    }
  end

  # What a yes looks at once more: the words of an outside server's tool, or the record a tool of the
  # CMS changes, as the card shows them.
  defp called(tool, change) do
    %{
      name: tool.name,
      does: tool |> outside_words() |> List.first(),
      record: record_id(change),
      seen: seen(change)
    }
  end

  # The record a change is of, nil when it is of none; one with no id of its own is nobody's to open.
  defp changes(%{built: {_action, _subject, %{} = _record}} = change), do: record_id(change) || ""
  defp changes(_new_or_outside), do: nil

  defp record_id(%{built: {_action, _subject, %{id: id}}}) when is_binary(id), do: id
  defp record_id(_changes_no_record), do: nil

  # Nobody here wrote what an outside server's tool does, so its card says it in the server's words.
  defp outside_words(%{server_id: id} = tool) when is_binary(id), do: [Asked.does(tool)]
  defp outside_words(_own), do: []

  defp about(text, _data) when text in [nil, ""], do: []

  defp about(text, data),
    do: [{gettext("About"), Helpers.written(text, Lines.received(data))}]

  defp writes(nil, settings, data, _context),
    do: %{values: settings |> known(data) |> Handed.ordered(), record: nil}

  defp writes(%{tool: tool, args: args, built: built}, _settings, _data, context),
    do: DryRun.writes(tool, args, built, actor: context[:actor], tenant: context[:site_id])

  # Filled from data whose secrets are hidden, so one stays hidden under any name it is handed by.
  defp known(settings, data),
    do: settings.args |> Helpers.filled(Lines.received(data)) |> Shapes.to_data()

  # The change the tool's own action would make, with the record it changes read once, so its card
  # says every value it writes as the card of a hub call does. nil for a read, a tool of an outside
  # server, and values the action would refuse.
  defp change(tool, settings, data, context) do
    case dry(tool, known(settings, data), context) do
      {:ok, change} -> change
      _refused_or_not_known -> nil
    end
  end

  # What the tool's action makes of `args`, with nothing saved (`DryRun.check/3`), or why it refuses.
  defp dry(%{name: name, risk: risk}, args, %{site_id: site_id} = context) when risk != :read do
    with %HubTool{server_id: nil} = tool <- hub_tool(name),
         {:ok, args} <- HubTool.arranged(tool, args),
         {tenant, sent} = on_site(tool, site_id, args),
         {:ok, built} <- DryRun.check(tool, sent, actor: context[:actor], tenant: tenant),
         do: {:ok, %{tool: tool, args: args, built: built}}
  end

  defp dry(_a_read, _args, _context), do: nil

  # The marks of the record as the card showed it, nil for what changes none: the rule of a hub
  # card (`MishkaAutomation.Hub.Seen`).
  defp seen(%{args: args, built: {_action, _subject, record}}),
    do: Seen.of(record, args |> Map.get("input", args) |> Map.keys())

  defp seen(nil), do: nil

  # The tenant and arguments the tool runs with: the door's own, or the step's site.
  defp on_site(tool, site_id, args),
    do: if(by_door?(tool.name), do: HubTool.on_site(tool, site_id, args), else: {site_id, args})

  defp bounds_said(%{risk: :read, name: name}, settings, data, context) do
    case by_door?(name) do
      true ->
        []

      false ->
        bounds = bounds(settings, Lines.received(data), context)

        for {label, value} <- [
              {gettext("Only records made since"), bounds.since},
              {gettext("By their time"), bounds.by},
              {gettext("Only records older than days"), bounds.older_than_days},
              {gettext("First"), bounds.order},
              {gettext("At most this many records"), bounds.limit}
            ],
            value not in ["", nil],
            do: Handed.line(label, value, place())
    end
  end

  defp bounds_said(_change, _settings, _data, _context), do: []

  defp place, do: gettext("What it hands the tool")

  defp seal(tool, settings, data, context, change),
    do:
      Handed.seal(
        [tool.name, Helpers.filled(settings.args, data), bounds(settings, data, context)],
        outside(tool) || seen(change)
      )

  # A yes to an outside server's tool holds for that server, its words for the tool and what it takes.
  # A card drawn again keeps the rest (`MishkaAutomation.Hub.AskedCard.tools_changed/1`).
  defp outside(%{claim: %{place: _place}} = tool), do: Asked.marks(tool)
  defp outside(_own), do: nil

  defp answerers([_one | _more] = names, _actor), do: names
  defp answerers(_none, %{id: id}), do: ["user:" <> id]
  defp answerers(_none, _nobody), do: []

  defp call(tool, settings, data, context) do
    started = System.monotonic_time(:millisecond)

    answer =
      case by_door?(tool.name) do
        true -> door(tool, settings, data, context)
        false -> action(tool, settings, data, context)
      end

    logged(answer, tool, context, System.monotonic_time(:millisecond) - started)
    answer
  end

  # The call's line in the step's log. One that would now do something else has done nothing.
  defp logged(:changed, _tool, _context, _ms), do: :ok

  defp logged(answer, tool, context, ms) do
    call = %{key: "#{context[:piece_id]}", ms: ms}
    Lines.tool_called(context, tool, Map.merge(call, ended(answer)))
  end

  defp ended({:ok, _done}), do: %{outcome: :ok}
  defp ended({:error, %{message: why}}), do: %{outcome: :failed, why: why}

  @doc """
  Whether the hub's door runs the tool `name` for a step: a tool of an outside server, or one only the
  hub's plugins declare. No action of the CMS alone says what it does (`fixed`, `get_by`), the door does.
  """
  @spec by_door?(String.t()) :: boolean()
  def by_door?("outside:" <> _rest), do: true

  def by_door?(name),
    do: is_nil(Actions.lookup(name)) and not Enum.any?(Operation.all(), &(&1.name == name))

  defp door(tool, settings, data, context) do
    args = Helpers.filled(settings.args, data)

    case Caller.builder(%{
           user: context[:actor],
           site_id: context[:site_id],
           group: "all",
           read_only: false,
           origin: context[:origin]
         }) do
      {:ok, caller} ->
        caller
        |> Call.run(tool.name, args, asked: true, tool_step: true)
        |> told(tool)

      {:error, _errors} ->
        refused(gettext("This tool runs only as a person of this site."))
    end
  end

  defp action(tool, settings, data, context) do
    args = Helpers.filled(settings.args, data)
    opts = Origin.opts(context, tenant: context[:site_id], actor: context[:actor])

    case Run.kept(tool, args, opts, bounds(settings, data, context), context[:seen]) do
      {{:error, :changed}, _receipt} -> :changed
      {answer, receipt} -> answer |> answered(tool) |> with_receipt(receipt)
    end
  end

  # The receipt the CMS kept of the call, handed to the engine beside the answer or the error: the
  # step run keeps its id.
  defp with_receipt(answered, nil), do: answered
  defp with_receipt({how, answer}, receipt), do: {how, Map.put(answer, :receipt_id, receipt)}

  defp bounds(settings, data, context) do
    settings
    |> Map.take([:by, :older_than_days, :order])
    |> Map.merge(%{
      since: since(settings, data, context),
      without: refused_before(settings, context),
      limit: settings.limit || 50
    })
  end

  defp refused_before(%{leave_refused: asks}, %{run_id: run_id, site_id: site_id} = context)
       when is_binary(asks) and asks != "" and is_binary(run_id),
       do: TurnedDown.of(run_id, context[:step_id], asks, site_id)

  defp refused_before(_settings, _context), do: []

  defp since(%{since_done: done} = settings, data, %{run_id: run_id, site_id: site_id} = context)
       when is_binary(done) and done != "" and is_binary(run_id) do
    case Since.last(run_id, context[:step_id], done, site_id) do
      {:done, at} -> DateTime.to_iso8601(at)
      {:first, first} -> Helpers.written(settings.since, first)
      nil -> Helpers.written(settings.since, data)
    end
  end

  defp since(settings, data, _context), do: Helpers.written(settings.since, data)

  defp answered({:ok, {:read, records, count}}, tool),
    do:
      ok(
        %{
          "records" => Enum.map(records, &Events.fields/1),
          "count" => count,
          "more" => count - length(records)
        },
        tool,
        nil
      )

  defp answered({:ok, records}, tool) when is_list(records),
    do: ok(%{"records" => Enum.map(records, &Events.fields/1)}, tool, nil)

  defp answered({:ok, %{id: id} = record}, tool), do: ok(Events.fields(record), tool, id)
  defp answered({:ok, value}, tool), do: ok(%{"result" => plain(value)}, tool, nil)
  defp answered(:ok, tool), do: ok(%{}, tool, nil)
  defp answered({:error, error}, tool), do: refused(sentence(error, tool))

  defp told({:ok, answer}, tool), do: ok(%{"result" => answer}, tool, nil)

  defp told({:failed, _why} = failed, _tool),
    do: failed |> Error.of() |> Error.sentence_of() |> refused()

  defp told({:refused, {:slow_down, ms}}, _tool),
    do: refused(Servers.sentence({:slow_down, ms}))

  defp told({:refused, {:check, sentence}}, _tool), do: refused(sentence)
  defp told({:refused, {:never, sentence}}, _tool), do: refused(sentence)
  defp told({:refused, {:blocked, sentence}}, _tool), do: refused(sentence)
  defp told({:refused, {:invalid, sentence, _table}}, _tool), do: refused(sentence)

  defp told(_refused, _tool),
    do: refused(gettext("This tool is not offered to the person this run acts as."))

  defp ok(output, tool, id) do
    made =
      Made.line(
        plain("default", gettext_noop("The tool {$name} ran"), name: tool.name),
        id && plain("default", gettext_noop("record {$id}"), id: id)
      )

    {:ok, %{outcome: "ok", output: Map.put(output, "made", [made])}}
  end

  defp plain(value) when is_map(value), do: Events.fields(value)
  defp plain(value), do: value

  defp sentence(message, _tool) when is_binary(message), do: message
  defp sentence(error, tool) when is_exception(error), do: Raised.sentence(error, tool.name)
  defp sentence(_error, _tool), do: gettext("The tool could not run.")

  defp refused(message), do: {:error, %{message: message, retryable: false}}
end
