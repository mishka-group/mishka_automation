# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.StepType.Agent.Tools do
  @moduledoc """
  The tools an agent step offers its model, and the fence around each call (#260).

  ## What it offers

  The MCP hub's tools the step names (`tools`) that the run's person finds on the run's site
  (`MishkaAutomation.Hub.Catalog.for/2` with a `MishkaAutomation.Hub.Caller` of that person, the
  run's origin with it): a tool a rule hides, one of another site, one beyond the person's
  permissions or one turned off is never offered, so the model never sees it. A project adds a
  tool for agents the way it adds one to the hub (`"hub:tools"`). Each is offered by a name a
  provider takes (`blog-blog_post-read` for `blog:blog_post:read`) with its hub schema
  (`MishkaAutomation.Hub.Tool.schema/1`). With `fields` set, one more tool, `give_answer`,
  takes the step's answer in that shape. With `skills` whose `SKILL.md` names another file, one
  more, `read_skill_file` (`MishkaAutomation.AI.Skills.tools/1`).

  In a run that a chat message started, that person is whoever wrote it, and a guest, or anybody in a room
  others read, is offered what a signed-out visitor may read (`MishkaAutomation.Channels.Asker`).

  A tool of the step that is not offered now keeps its name (`missing`): a call of it (the model
  guesses it, or a turn before a card knew it) goes to the hub's door too, which refuses it and
  says why. The step's log says each one left out with its reason, once a step run (`left_out`,
  `MishkaAutomation.AI.StepType.Agent.LeftOut`), and a step with none left ends `no_tools` before
  its model is asked. The names a step's tools go by are of the step alone, so none changes hands when
  another tool leaves.

  ## Never allowed

  What the site never allows at any level (`MishkaAutomation.BlockRule`) is the door's to refuse,
  for every call of a run (`MishkaAutomation.Hub.Rules`), so it is asked at the moment of each
  call: before a card, so none is made, and again after one was approved. The model is told which
  rule in plain words, the call's state is `blocked`, and the step's log says it.

  ## The fence, call by call

  Before each call runs (`decide/2`, `AshAi.ToolLoop`'s `approve_tool_call`):

    1. the step's cap on tool calls: past it the call is refused and the step ends `capped`;
    2. the hub's own door (`MishkaAutomation.Hub.Call.verdict/3`): its rules, the Library's
       choice, the input rules and the checks, as for an agent through the hub; a refusal is told
       to the model;
    3. the run's level (`MishkaAutomation.Trust.Gate.of_tool/1`, the reading a "Use a CMS tool"
       step has of the same tool): a read or an undoable change waits at level 1, a call that
       reaches outside or cannot be taken back waits at levels 1 and 2 and when unsure at 3, and
       in a run a chat message started every call but a read waits;
    4. the step's own `ask_before`;
    5. the plugins of `"automation:ai:tool:before_call"` (`MishkaAutomation.Events.ai_tool_before_call/0`),
       in the site's pipeline (`MishkaAutomation.Engine.Hooks.call/3`: a package the site
       switched off is skipped), which refuse a call or have a person asked, never loosen one. A
       `{:refuse, reason}` refuses whatever `reason` is; a plugin that raises, or plugins that
       cannot run, refuse the call too, with a sentence that names the plugin, even for a call
       that would have asked: the call never goes through on a plugin's failure.

  ## Words from outside

  Once the step read words from outside (`MishkaAutomation.Guard.Words`), or a tool of an outside server answered it,
  each call that changes something or reaches outside the site asks a person, at every level and under a rule that
  lets the tool run alone; one that is Never stays so (`MishkaAutomation.Guard.Floor`). When such words started the run,
  it reads for whoever wrote them: what a signed-out visitor may (`MishkaAutomation.Guard.Visitor`).

  A call that would ask is first put to its action (`MishkaAutomation.Hub.Call.askable/3`, or the
  hub's door when the hub asks): one that certainly cannot work, such as a name over the longest the
  action takes, is refused with the action's sentence, told to the model, and nobody is asked.

  A call that asks waits for a person on the step's card (`MishkaAutomation.AI.StepType.Agent.Review`);
  approved, it runs through the hub's door with `asked: true`, as the person who started the
  run, on the run's site. In a sandbox try only reads run, and nobody is asked, but by the assistant of
  the page editor (`MishkaAutomation.AI.Assistant.Card`). A call whose result a turn kept is
  never run again: the loop reads it from the turn's messages.

  ## Each call runs once

  Every call of a hub tool goes to the door under the key `run:step:visit:turn:call`
  (`MishkaAutomation.AgentTurn.key/4` and the call's id), so a call run again after the node
  stopped answers what it answered the first time (`MishkaAutomation.Hub.Call`, "A key"). One that
  was started and never ended is not run again: the model is told so, and the call's state is
  `uncertain`. When the model then asks for the same thing, that is a new call, which passes the
  whole fence again.

  A skill's file is no hub tool: `read_skill_file` counts under the step's cap on tool calls
  (1), then reads with the rules of every AI step (`MishkaAutomation.AI.Skills.read/5`): only a
  file its `SKILL.md` names, each once, at most three in the whole step, whatever the turn. It
  asks nobody and passes no plugin, as the `SKILL.md` that names it did not.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.AI.Assistant.Card
  alias MishkaAutomation.AI.Skills
  alias MishkaAutomation.AI.StepType.Extract
  alias MishkaAutomation.AssistantMessage
  alias MishkaAutomation.Bots.Guests
  alias MishkaAutomation.Bots.Tools, as: BotTools
  alias MishkaAutomation.Channels.Asker
  alias MishkaAutomation.Engine.{Hooks, Lines, Origin}
  alias MishkaAutomation.Evals.Trial
  alias MishkaAutomation.Events
  alias MishkaAutomation.Guard.{Clean, Floor, Visitor, Words}
  alias MishkaAutomation.Hub.{Asked, Call, Caller, Catalog, Error, Open, Tool}
  alias MishkaAutomation.Knowledge.{RunReaders, StepNotes}
  alias MishkaAutomation.Receipts.ToolReceipt
  alias MishkaAutomation.Trust.Gate
  alias MishkaAutomationWeb.Builder.WorkflowKind
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Accounts.User

  @call {__MODULE__, :call}
  @states {__MODULE__, :states}
  @made {__MODULE__, :made}
  @capped {__MODULE__, :capped}
  @given {__MODULE__, :given}
  @reads {__MODULE__, :reads}
  @heard {__MODULE__, :heard_outside}
  @answer "give_answer"
  @result_most 20_000
  # The tools that look in Knowledge, by themselves or from a script.
  @looks ["knowledge.search", "knowledge.ask", "lua_eval"]

  @typedoc "What one piece of an agent step knows of its tools."
  @type plan :: %{
          caller: Caller.t(),
          tools: %{String.t() => map()},
          missing: %{String.t() => String.t()},
          left_out: [{String.t(), Catalog.kept_from()}],
          called: [String.t()],
          level: 1..4 | nil,
          started_by: atom() | nil,
          visitor: boolean(),
          unread: [Words.mark()],
          outside: Words.mark(),
          heard: boolean(),
          vouched: [Words.mark()],
          sandbox: boolean(),
          told: %{optional(String.t()) => String.t()},
          ask_before: [String.t()],
          approvals: %{String.t() => :approve | {:deny, String.t()}},
          denied: String.t(),
          counted: MapSet.t(String.t()),
          most: pos_integer(),
          fields: term() | nil,
          skills: [MishkaAutomation.Skills.live()],
          reads: [Skills.sent()],
          key: String.t() | nil,
          about: map()
        }

  @doc "The name of the tool a step with `fields` ends with."
  @spec answer_tool() :: String.t()
  def answer_tool, do: @answer

  @doc """
  The plan of one piece of a step with `settings`, for the engine's `context`, after the turns
  kept so far (`calls` of each, their ids counted against the cap, the skill files they read
  against the skills' limit), and the shape of its answer (`fields`, nil for none). A call that
  was started and has no result yet is not counted: it is decided again. Its `skills` and the
  turn it runs (`of_turn/3`) are put in once the piece has them. `{:error, sentence}` when the
  run has no person to act as.
  """
  @spec plan(struct(), map(), [map()], term() | nil) :: {:ok, plan()} | {:error, String.t()}
  def plan(settings, context, turns, fields) do
    case caller(context) do
      {:ok, caller} ->
        calls = Enum.flat_map(turns, & &1.calls)
        visitor? = context[:visitor] == true

        {tools, missing, left_out} =
          caller |> offered(context.actor, settings.tools) |> for_visitor(visitor?)

        caller =
          kept_to_memories(%{caller | visitor: caller.visitor or visitor?}, tools, context)

        {:ok,
         %{
           caller: caller,
           tools: tools,
           missing: missing,
           left_out: left_out,
           called: calls |> Enum.map(& &1["wire"]) |> Enum.uniq(),
           level: context[:level],
           started_by: Floor.started_by(context[:started_by_kind], vouched(context[:origin])),
           visitor: visitor?,
           unread: Floor.of_origin(context[:origin]),
           outside: Words.mark("ai.agent", nil, context[:step_id]),
           heard: Enum.any?(calls, &heard?/1) or StepNotes.from_outside?(settings),
           vouched: vouched(context[:origin]),
           sandbox: context[:sandbox] == true,
           told: told(context),
           ask_before: settings.ask_before,
           approvals: %{},
           denied: "rejected",
           counted:
             for(call <- calls, call["state"] != "started", into: MapSet.new(), do: call["id"]),
           most: settings.max_tool_calls,
           fields: fields,
           skills: [],
           reads: for(%{"state" => "ran"} = call <- calls, read = read_of(call), do: read),
           key: nil,
           about: %{
             site_id: context[:site_id],
             run_id: context[:run_id],
             step_id: context[:step_id],
             step_run_id: context[:step_run_id],
             trial: context[:trial],
             actor: context[:actor],
             turn: length(turns) + 1
           }
         }}

      :error ->
        {:error, gettext("An agent step runs only as a person of this site.")}
    end
  end

  defp vouched(%{vouched: marks}), do: marks
  defp vouched(_none), do: []

  # What a try of an eval case before this one read (`MishkaAutomation.Evals.Trial`).
  defp told(%{sandbox: true, trial: id, stand_in: %{"reads" => %{} = reads}}) when is_binary(id),
    do: reads

  defp told(_context), do: %{}

  @doc """
  What a card says of each tool of `plan`, by its id: its readable `:name`, its `:effect` and, of an
  outside server's tool, what it `:does` in the server's words and the `:mark` a yes holds to.
  """
  @spec facts(plan()) :: %{
          String.t() => %{
            required(:name) => String.t(),
            required(:effect) => atom(),
            optional(:does) => String.t(),
            optional(:mark) => String.t()
          }
        }
  def facts(%{tools: tools}),
    do:
      Map.new(tools, fn {_wire, %{tool: tool, name: name, effect: effect}} ->
        {name, Map.merge(%{name: readable(tool), effect: effect}, outside(tool))}
      end)

  defp outside(%{server_id: id} = tool) when is_binary(id),
    do: %{does: Asked.does(tool), mark: Asked.mark(tool)}

  defp outside(_own), do: %{}

  # An outside server's tool goes by its own name there.
  defp readable(%{remote: remote}) when is_binary(remote) and remote != "",
    do: MishkaAutomation.Tools.readable(remote, nil)

  defp readable(tool), do: MishkaAutomation.Tools.readable(tool.name, tool.resource)

  @doc "`plan` for the turn `number` of the step, whose calls go to the door under its `key`."
  @spec of_turn(plan(), pos_integer(), String.t()) :: plan()
  def of_turn(plan, number, key), do: %{plan | key: key, about: %{plan.about | turn: number}}

  defp read_of(%{"tool" => name, "arguments" => %{"skill" => skill, "path" => path}}) do
    if name == Skills.tool_name(), do: %{skill: skill, path: path}
  end

  defp read_of(_call), do: nil

  # Always a call of a run: a run without its origin has no caller, so none goes to the door as an
  # agent from outside would.
  defp caller(%{actor: %{id: _id} = user, site_id: site_id, origin: %{} = origin} = context) do
    asker = asker(context[:started_by_kind], origin[:run_id], site_id)

    case Caller.builder(%{
           user: if(is_struct(asker, User), do: asker, else: user),
           site_id: site_id,
           group: "all",
           read_only: false,
           visitor: asker == :guest,
           origin: in_page_editor(origin, context)
         }) do
      {:ok, caller} -> {:ok, caller}
      {:error, _errors} -> :error
    end
  end

  defp caller(_context), do: :error

  # An agent looks where its workflow's searches look, whatever memories a call of its own names.
  defp kept_to_memories(caller, tools, context) do
    case Enum.any?(tools, fn {_wire, %{name: name}} -> name in @looks end) do
      true -> %{caller | memories: RunReaders.named_reads(context)}
      false -> caller
    end
  end

  # A run that a chat message started reads for whoever wrote it, a bot's wake for a guest for a visitor.
  defp asker(:chat, run_id, site_id) when is_binary(run_id), do: Asker.of_run(run_id, site_id)
  defp asker(:chat, _no_run, _site_id), do: :guest
  defp asker(_kind, run_id, site_id), do: if(Guests.run?(run_id, site_id), do: :guest)

  # Asked once for the step, and only of a sandbox run, which an answer's is.
  defp in_page_editor(origin, %{sandbox: true, run_id: run_id, site_id: site_id}),
    do: Map.put(origin, :page_editor, Card.asks?(run_id, site_id))

  defp in_page_editor(origin, _context), do: origin

  # The step's tools the person may use now, and the names of the ones they may not, each by the
  # name a provider takes, given in the step's own order, and why each of those is left out.
  defp offered(_caller, _owner, []), do: {%{}, %{}, []}

  defp offered(caller, owner, names) do
    names = Enum.uniq(names)
    answers = Catalog.verdicts(caller, "all", names)

    found =
      for {name, {:ok, tool, _verdict}} <- answers,
          may?(caller, owner, tool),
          into: %{},
          do: {name, tool}

    wires =
      names
      |> Enum.reduce(%{}, &Map.put(&2, wire_name(&1, &2), &1))

    {tools, missing} = Map.split_with(wires, fn {_wire, name} -> is_map_key(found, name) end)

    {Map.new(tools, fn {wire, name} ->
       tool = found[name]
       {wire, %{tool: tool, name: name, effect: MishkaAutomation.Tools.effect(tool)}}
     end), missing, Catalog.kept_from(answers, names, caller.site_id)}
  end

  # A guest is offered only what a visitor of the site may read, and a linked person who asked for the run
  # only what its owner may use too.
  defp may?(%{visitor: true}, _owner, tool), do: Guests.may?(tool)
  defp may?(%{user: %{id: id}}, %{id: id}, _tool), do: true

  defp may?(_asked_for_them, owner, tool),
    do: BotTools.may_use?(tool, AccessPermissions.with_permissions(owner))

  # Somebody outside asked for the run, so what it reads is what a visitor may read.
  defp for_visitor(offered, false), do: offered

  defp for_visitor({tools, missing, left_out}, true) do
    {kept, beyond} = Map.split_with(tools, fn {_wire, entry} -> Visitor.may?(entry.tool) end)
    names = Map.new(beyond, fn {wire, entry} -> {wire, entry.name} end)

    {kept, Map.merge(missing, names),
     left_out ++ for({_wire, name} <- names, do: {name, :visitor})}
  end

  # A tool that answered in words from outside: one of an outside server, or Knowledge with a note that holds them.
  defp heard?(%{"heard" => true}), do: true

  defp heard?(%{"tool" => "outside:" <> _tool, "state" => state}),
    do: state not in ["asked", "denied", "refused", "blocked", "capped"]

  defp heard?(_call), do: false

  @doc """
  The marks nobody vouched for that the calls of `plan` go by now (see "Words from outside"): what the step read, and
  the step's own once a tool of an outside server answered it.
  """
  @spec unread(plan()) :: [Words.mark()]
  def unread(%{unread: unread, outside: own} = plan) do
    case plan.heard or Process.get(@heard, false) do
      true -> Words.union(unread, [own] -- plan.vouched)
      false -> unread
    end
  end

  @doc """
  The name a provider takes for the hub tool `name`: letters, digits, `_` and `-` only, at most 64
  letters, unique among `taken`.

      iex> MishkaAutomation.AI.StepType.Agent.Tools.wire_name("blog:blog_post:read", %{})
      "blog-blog_post-read"
  """
  @spec wire_name(String.t(), map()) :: String.t()
  def wire_name(name, taken) do
    base =
      name
      |> String.replace(~r/[^A-Za-z0-9_]+/, "-")
      |> String.trim("-")
      |> String.slice(0, 60)

    Enum.find(
      [base | Enum.map(2..9, &"#{base}-#{&1}")],
      &(not Map.has_key?(taken, &1))
    )
  end

  @doc """
  The `{%ReqLLM.Tool{}, callback}` pairs of `plan` (`AshAi.ToolLoop`'s `extra_tools`), each
  callback running its call as `run/3` says.
  """
  @spec loop_tools(plan()) :: [{ReqLLM.Tool.t(), function()}]
  def loop_tools(plan) do
    offered =
      plan.tools
      |> Enum.sort_by(&elem(&1, 0))
      |> Enum.map(fn {wire, entry} ->
        {ReqLLM.Tool.new!(
           name: wire,
           description: described(entry.tool),
           parameter_schema: schema(plan, entry.tool),
           callback: &unused/1
         ), fn args, _ctx -> run(plan, entry, args) end}
      end)

    offered ++ Enum.map(plan.missing, &missing_tool/1) ++ skill_tool(plan) ++ answer_tool(plan)
  end

  defp schema(plan, tool) do
    case plan.caller.visitor and Visitor.open?(tool) do
      true -> Open.schema(tool)
      false -> Tool.schema(tool)
    end
  end

  # Known to the loop so its call is answered with why, never sent to the model (`hidden/1`).
  defp missing_tool({wire, name}) do
    {ReqLLM.Tool.new!(
       name: wire,
       description: name,
       parameter_schema: %{"type" => "object"},
       callback: &unused/1
     ), fn _args, _ctx -> not_run() end}
  end

  defp not_run do
    case Process.delete(@call) do
      %{refused: sentence} -> {:error, error(sentence)}
      _undecided -> {:error, error(gettext("This tool call was not decided."))}
    end
  end

  @doc """
  The names of the loop's tools the model is not told of: the step's tools not offered now, but for
  one an earlier turn called, since a provider refuses a conversation whose tools it is not told
  of. Its next call is refused all the same.
  """
  @spec hidden(plan()) :: [String.t()]
  def hidden(%{missing: missing, called: called}), do: Map.keys(missing) -- called

  defp skill_tool(%{skills: skills}),
    do: for(tool <- Skills.tools(skills), do: {tool, fn _args, _ctx -> skill_file() end})

  defp answer_tool(%{fields: nil}), do: []

  defp answer_tool(%{fields: {_kind, _shape, json} = fields}) do
    [
      {ReqLLM.Tool.new!(
         name: @answer,
         description: "Give the step's answer, in this shape, once the work is done.",
         parameter_schema: json,
         callback: &unused/1
       ), fn args, _ctx -> given(fields, args) end}
    ]
  end

  defp described(%{summary: summary}) when is_binary(summary) and summary != "", do: summary
  defp described(%{name: name}), do: name

  defp unused(_args), do: {:error, "unused"}

  ## Before each call

  @doc """
  Whether the call `call` (`%{id:, name:, arguments:}`, `name` the wire name) of `plan` may run:
  `:approve`, `{:deny, sentence}` or `:ask` (see the moduledoc). What it decided is kept for the
  call's callback, which runs right after it, in the same process.
  """
  @spec decide(map(), plan()) :: :approve | :ask | {:deny, String.t()}
  def decide(%{id: id} = call, plan) do
    counted = count(id, plan)

    case {plan.approvals[id], asked_for(call.name, plan)} do
      {:approve, {:missing, name}} -> missing(call, plan, name, asked_first: true)
      {:approve, _tool} -> approved(call)
      {{:deny, said}, tool} -> denied(call, plan, tool, said)
      {nil, tool} when tool in [:answer, :unknown] -> keep(%{})
      {nil, _tool} when counted > plan.most -> capped(id)
      {nil, :skill_file} -> read(call, plan)
      {nil, {:missing, name}} -> missing(call, plan, name, [])
      {nil, {:offered, entry}} -> door(call, plan, entry)
    end
  end

  # Which of the loop's tools a call names. An unknown one is told so by the loop.
  defp asked_for(@answer, _plan), do: :answer

  defp asked_for(wire, plan) do
    skill_file? = plan.skills != [] and wire == Skills.tool_name()

    case {skill_file?, plan.tools, plan.missing} do
      {true, _tools, _missing} -> :skill_file
      {false, %{^wire => entry}, _missing} -> {:offered, entry}
      {false, _tools, %{^wire => name}} -> {:missing, name}
      _no_tool -> :unknown
    end
  end

  # A tool of the step its person may not use now: the door says why. One it lets through again
  # since the turn began was not offered in it, so its call does not run.
  defp missing(call, plan, name, opts) do
    case Call.verdict(plan.caller, name, arguments(call.arguments), opts) do
      {:refused, reason} ->
        state(call.id, refused_state(reason))
        keep(%{id: call.id, refused: refusal(reason)})

      _open_again ->
        state(call.id, "refused")

        keep(%{
          id: call.id,
          refused: gettext("This tool was not offered in this turn. Ask for it again.")
        })
    end
  end

  defp refused_state({:blocked, _sentence}), do: "blocked"
  defp refused_state(_reason), do: "refused"

  # A call counts once against the cap, the first time it is decided.
  defp count(id, %{counted: counted}) do
    made = Process.get(@made, MapSet.size(counted))

    case MapSet.member?(counted, id) or MapSet.member?(Process.get(@given, MapSet.new()), id) do
      true ->
        made

      false ->
        Process.put(@given, MapSet.put(Process.get(@given, MapSet.new()), id))
        Process.put(@made, made + 1)
        made + 1
    end
  end

  defp capped(id) do
    Process.put(@capped, :tool_calls)
    state(id, "capped")
    {:deny, gettext("The step's cap on tool calls is reached.")}
  end

  # A read is decided and made here, where the call's id is known: a file not sent is `refused`.
  defp read(call, plan) do
    args = arguments(call.arguments)
    sent = plan.reads ++ Process.get(@reads, [])

    read = Skills.read(plan.skills, text(args["skill"]), text(args["path"]), sent, plan.about)

    case read.state do
      :sent -> Process.put(@reads, Process.get(@reads, []) ++ [Map.take(read, [:skill, :path])])
      _not_sent -> state(call.id, "refused")
    end

    keep(%{read: read})
  end

  defp text(value) when is_binary(value), do: value
  defp text(_other), do: ""

  defp skill_file do
    case Process.delete(@call) do
      %{read: %{state: :sent} = read} -> {:ok, Skills.told(read)}
      %{read: read} -> {:error, error(Skills.told(read))}
      _undecided -> {:error, error(gettext("This tool call was not decided."))}
    end
  end

  @doc "The skill files this piece read, once (`MishkaAutomation.Skills.Uses.record/3`)."
  @spec reads() :: [Skills.sent()]
  def reads, do: Process.delete(@reads) || []

  defp approved(call) do
    state(call.id, "approved")
    keep(%{id: call.id, asked: true})
  end

  # Nothing of it reaches the door, so its row in the hub's log is written here.
  defp denied(call, plan, tool, said) do
    state(call.id, if(plan.denied == "server_removed", do: "refused", else: "denied"))

    with name when is_binary(name) <- named(tool),
         do: Call.not_let(plan.caller, name, arguments(call.arguments), plan.denied)

    {:deny, said}
  end

  defp named({:offered, %{name: name}}), do: name
  defp named({:missing, name}), do: name
  defp named(_no_hub_tool), do: nil

  defp door(call, plan, entry) do
    args = arguments(call.arguments)

    case Call.verdict(plan.caller, entry.name, args) do
      {:refused, reason} ->
        state(call.id, refused_state(reason))
        keep(%{id: call.id, refused: refusal(reason)})

      {:alone, tool} ->
        call
        |> gated(plan, entry)
        |> asked(call, plan, entry, args)
        |> askable(call, plan, tool, args)

      {:ask, _tool} ->
        asked(:ask, call, plan, entry, args)
    end
  end

  # The hub checked a call it asks about; one the level, the step's list or a plugin asks about is
  # checked here, so nobody is asked about a call its action certainly refuses.
  defp askable(:ask, call, plan, tool, args) do
    case Call.askable(plan.caller, tool, args) do
      :ok ->
        :ask

      {:refused, reason} ->
        state(call.id, "refused")
        keep(%{id: call.id, refused: refusal(reason)})
    end
  end

  defp askable(decision, _call, _plan, _tool, _args), do: decision

  # The level the run runs at, then the step's own list, say whether a person approves first.
  defp gated(_call, %{sandbox: true}, _entry), do: :go

  defp gated(_call, plan, entry) do
    cond do
      entry.name in plan.ask_before -> :ask
      held?(plan, entry) -> :ask
      is_nil(plan.level) -> :go
      waits?(plan, Gate.of_tool(entry.tool)) -> :ask
      true -> :go
    end
  end

  defp waits?(plan, facts),
    do: Gate.cell(Gate.at(plan.level, plan.started_by, facts), facts) in [:wait, :unsure]

  # A read of an outside server hands it what the model wrote, so it reaches outside too.
  defp held?(plan, %{tool: tool, effect: effect}) do
    outside? = is_binary(Map.get(tool, :server_id))
    marks = unread(plan)
    strangers? = Words.strangers(marks) != [] or (plan.visitor and outside?)
    (effect == :permanent and marks != []) or ((effect != :none or outside?) and strangers?)
  end

  defp asked(decision, call, plan, entry, args) do
    data = %{
      tool: entry.name,
      arguments: args,
      site_id: plan.about.site_id,
      run_id: plan.about.run_id,
      step_id: plan.about.step_id,
      turn: plan.about.turn,
      actor: plan.about.actor,
      decision: decision
    }

    reply = Hooks.call(Events.ai_tool_before_call(), data, plan.about.site_id)

    case plugged(reply, decision) do
      {:refuse, sentence} ->
        state(call.id, "refused")
        Call.not_let(plan.caller, entry.name, args, "check")
        keep(%{id: call.id, refused: sentence})

      :ask ->
        put_to_person(call, plan)

      :go ->
        keep(%{id: call.id, asked: false})
    end
  end

  # A sandbox try asks nobody, but for the assistant of the page editor: its person is there.
  defp put_to_person(call, %{sandbox: true, about: %{run_id: run_id, site_id: site_id}} = plan) do
    case Card.asks?(run_id, site_id) do
      true ->
        put_to_person(call, %{plan | sandbox: false})

      false ->
        state(call.id, "refused")

        keep(%{
          id: call.id,
          refused: gettext("In a sandbox try nobody is asked, so this tool does not run.")
        })
    end
  end

  defp put_to_person(call, _plan) do
    state(call.id, "asked")
    :ask
  end

  # A plugin may make a call stricter, never looser, and one that fails refuses it.
  defp plugged({:raised, plugin}, _decision),
    do:
      {:refuse,
       plain("default", gettext_noop("Refused: a plugin failed: {$plugin}."),
         plugin: inspect(plugin)
       )}

  defp plugged(:cannot_run, _decision),
    do: {:refuse, gettext("Refused: the plugins that check tool calls cannot run now.")}

  defp plugged(%{decision: {:refuse, sentence}}, _decision)
       when is_binary(sentence) and sentence != "",
       do: {:refuse, sentence}

  defp plugged(%{decision: {:refuse, _reason}}, _decision),
    do: {:refuse, gettext("A plugin refused this tool call.")}

  defp plugged(%{decision: :ask}, _decision), do: :ask
  defp plugged(_data, decision), do: decision

  defp keep(kept) do
    Process.put(@call, kept)
    :approve
  end

  defp state(id, state), do: Process.put(@states, Map.put(Process.get(@states, %{}), id, state))

  # The receipt the CMS kept of the call (#341), kept with the turn's call beside its state.
  defp receipt(id, answer) do
    case ToolReceipt.told(answer) do
      nil -> :ok
      receipt -> state({:receipt, id}, receipt)
    end
  end

  @doc """
  What the fence decided of each call of this piece so far, by id (`approved`, `denied`,
  `refused`, `blocked`, `asked`, `capped`, `uncertain`), and whether the cap on tool calls was reached; both forgotten.
  """
  @spec taken() :: {%{String.t() => String.t()}, :tool_calls | nil}
  def taken, do: {Process.delete(@states) || %{}, Process.delete(@capped)}

  @doc "Forgets what the fence counted in this process, before a piece starts."
  @spec forget() :: :ok
  def forget do
    Enum.each([@call, @states, @made, @capped, @given, @reads, @heard], &Process.delete/1)
    :ok
  end

  ## Each call

  @doc """
  Runs the call of `entry` with `args` as `plan` decided it (`decide/2`): the refusal told to the
  model, or the hub's door as the run's person on the run's site (`asked:`
  when a person approved it). A read that a try of the same eval case made before is answered as it was then. A write in a sandbox try is not run, but for the calls the
  site's assistant is there for (`MishkaAutomation.AI.Assistant`), in the run of an answer that is still
  working, which the builder holds to what it was asked about: on a workflow `workflows.apply` and
  `workflows.try`, itself a sandbox run, and in the page editor `builder:document:apply` and what a person
  said yes to (`MishkaAutomation.AI.Assistant.Card`).
  """
  @spec run(plan(), map(), map()) :: {:ok, String.t()} | {:error, String.t()}
  def run(plan, entry, args) do
    case Process.delete(@call) do
      %{refused: sentence, id: id} -> not_let(plan, entry, id, sentence)
      %{asked: _asked?} = call -> ran(plan, entry, args, call)
      _undecided -> {:error, error(gettext("This tool call was not decided."))}
    end
  end

  # In a sandbox only the page editor's assistant asks, so a yes is a person's to one of its calls.
  defp ran(%{sandbox: true} = plan, %{effect: effect} = entry, args, %{asked: false} = call)
       when effect != :none do
    case answers?(plan, entry) do
      true ->
        through(plan, entry, args, call)

      false ->
        not_let(
          plan,
          entry,
          call.id,
          gettext("In a sandbox try only reads run; this tool changes something.")
        )
    end
  end

  defp ran(%{told: told} = plan, entry, args, call) when told != %{} do
    case told[Trial.read_key(entry.name, arguments(args))] do
      nil -> through(plan, entry, args, call)
      text -> {:ok, text}
    end
  end

  defp ran(plan, entry, args, call), do: through(plan, entry, args, call)

  # It never reached the door, so its line in the step's log is written here.
  defp not_let(plan, entry, id, sentence) do
    call = %{key: "#{plan.key}:#{id}", ms: 0, outcome: :refused, why: sentence}
    Lines.tool_called(plan.about, entry.tool, call)
    {:error, error(sentence)}
  end

  @on_a_workflow ["workflows.apply", "workflows.try"]
  @on_a_document ["builder:document:apply"]

  defp answers?(%{about: %{run_id: run_id, site_id: site_id}}, %{name: name})
       when name in @on_a_workflow or name in @on_a_document do
    with true <- is_binary(run_id) and is_binary(site_id),
         %{state: :working, document_kind: kind} <- AssistantMessage.of_run(run_id, site_id) do
      name in if(kind == WorkflowKind.key(), do: @on_a_workflow, else: @on_a_document)
    else
      _no_answer_works -> false
    end
  end

  defp answers?(_plan, _entry), do: false

  defp through(plan, entry, args, %{id: id, asked: asked?}) do
    key = "#{plan.key}:#{id}"
    started = System.monotonic_time()

    args = arguments(args)
    own = having_read(plan.caller, unread(plan))
    caller = if own.visitor, do: Visitor.caller(own, entry.tool), else: own

    answer =
      Call.run(caller, entry.name, args,
        asked: asked?,
        asked_first: asked?,
        key: key,
        most: @result_most - 1_000
      )

    # A read made as nobody is still a call of the run's own person in the hub's log.
    if caller.open,
      do: Call.log(plan.caller, entry.name, elem(answer, 0), %{args: args, started: started})

    if is_binary(Map.get(entry.tool, :server_id)) or Words.from_outside?(elem(answer, 1)),
      do: heard(id)

    ms = System.convert_time_unit(System.monotonic_time() - started, :native, :millisecond)
    logged(answer, plan, entry, %{key: key, ms: ms})
    answer |> as_read(entry.tool) |> handed(id)
  end

  # What the call writes says whose words it may hold, an answer of an earlier tool included.
  defp having_read(%Caller{origin: %{} = origin} = caller, [_one | _more] = marks),
    do: %{caller | origin: Origin.marked(origin, marks)}

  defp having_read(caller, _none), do: caller

  # Kept with the turn's call beside its state, so the calls of a later piece go by it too.
  defp heard(id) do
    Process.put(@heard, true)
    state({:heard, id}, true)
  end

  # What an outside server answers reaches the model as a reader of it sees it.
  defp as_read({:ok, answer}, %{server_id: id}) when is_binary(id), do: {:ok, Clean.value(answer)}
  defp as_read(answer, _tool), do: answer

  # The call's line in the step's log. One that waits for a person has a card, and its line later.
  defp logged({:asked, _card}, _plan, _entry, _call), do: :ok

  defp logged(answer, plan, entry, call),
    do: Lines.tool_called(plan.about, entry.tool, Map.merge(call, ended(answer)))

  defp ended({:ok, _answer}), do: %{outcome: :ok}

  defp ended({:failed, _text} = failed),
    do: %{outcome: :failed, why: failed |> Error.of() |> Error.sentence_of()}

  defp ended({:refused, {:uncertain, sentence}}), do: %{outcome: :failed, why: sentence}
  defp ended({:refused, reason}), do: %{outcome: :refused, why: refusal(reason)}

  defp handed(result, id) do
    case result do
      {:ok, answer} ->
        receipt(id, answer)
        {:ok, answer |> JSON.encode!() |> String.slice(0, @result_most)}

      {:refused, {:uncertain, sentence}} ->
        state(id, "uncertain")
        {:error, error(sentence)}

      {:asked, _card} ->
        {:error, error(gettext("This tool asks a person first."))}

      {:refused, {:blocked, sentence}} ->
        state(id, "blocked")
        {:error, error(sentence)}

      {:refused, reason} ->
        {:error, error(refusal(reason))}

      {:failed, _text} = failed ->
        {:error, error(failed |> Error.of() |> Error.sentence_of())}
    end
  end

  defp given({_kind, _shape, _json} = fields, args) do
    case Extract.checked(arguments(args), fields) do
      {:ok, answer} ->
        Process.put({__MODULE__, :answer}, answer)
        {:ok, "Kept."}

      {:error, sentences} ->
        {:error, error(Enum.join(sentences, " "))}
    end
  end

  @doc "The answer `give_answer` kept in this piece, once, or nil."
  @spec answer() :: map() | nil
  def answer, do: Process.delete({__MODULE__, :answer})

  defp arguments(args) when is_map(args),
    do: Map.new(args, fn {key, value} -> {to_string(key), value} end)

  defp arguments(args) when is_binary(args) do
    case JSON.decode(args) do
      {:ok, %{} = decoded} -> decoded
      _not_an_object -> %{}
    end
  end

  defp arguments(_args), do: %{}

  defp error(sentence), do: JSON.encode!(%{"error" => sentence})

  @doc "The sentence the model is told for a refusal of the hub's door."
  @spec refusal(term()) :: String.t()
  def refusal(:not_found), do: gettext("This tool is not offered to the person this run acts as.")
  def refusal({:person, line}) when is_binary(line), do: line
  def refusal({:never, sentence}) when is_binary(sentence), do: sentence
  def refusal({:blocked, sentence}) when is_binary(sentence), do: sentence
  def refusal({:check, sentence}) when is_binary(sentence), do: sentence
  def refusal({:invalid, sentence, _table}) when is_binary(sentence), do: sentence

  def refusal({:slow_down, _ms}), do: gettext("Too many calls at once: try again in a minute.")

  def refusal(_reason), do: gettext("This tool is not offered to the person this run acts as.")
end
