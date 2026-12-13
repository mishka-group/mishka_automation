# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Tool do
  @moduledoc """
  One tool of the MCP hub (#171): an Ash action a caller may find and call through the hub. Every
  tool of the Library is one (`MishkaAutomation.Tools`, the core's `"agent:operations"`), and a
  plugin of `"hub:tools"` adds tools that are not an operation, or more facts about one that is,
  as plain maps, so a package that must not depend on Automation still declares its tools:

      defmodule MyShop.Hub.Tools do
        use MishkaInstaller.Event.Hook, event: "hub:tools", initial: %{priority: 50}

        @impl true
        def call(%{tools: tools} = data) do
          mine = [
            %{name: "shop.my_orders", resource: MyShop.Order, action: :mine,
              group: "account", open_to: :site_user, summary: "The orders you bought"}
          ]

          {:reply, %{data | tools: tools ++ mine}}
        end
      end

  A map that names an operation's tool (`%{name: "blog:blog_post:read", group: "content"}`) adds
  its facts to that tool; any other map is a new tool and needs its `resource` and `action`. Both
  come out in this one shape (`MishkaAutomation.Hub.Catalog`); a map that does not build is
  dropped with one warning.

    * `name`: lower-case words joined by `:` or `.`, as a caller names it in `call_tool`;
    * `resource` and `action`: the Ash action it runs, always with the caller as the actor and
      the caller's site as the tenant;
    * `group`: the key of the `MishkaAutomation.Hub.Group` it belongs to, besides the groups
      that hold every tool or every read;
    * `risk`: `:read`, `:change`, `:outside`, `:permanent` or `:person`, as the Library says
      (`MishkaAutomation.Tools`); a read-only caller gets only `:read` tools;
    * `default`: what it may do alone when the site has not chosen (`:alone`, `:ask`, `:never`);
    * `open_to`: `:staff` (people who hold anything under `admin:dashboard`, and masters),
      `:site_user` (every signed-in user of the site, such as "my own orders") or `:anyone`
      (nobody signed in, through an open MCP, #188 stage 7, ADR 0024): one ladder, each step
      open to fewer people than the one before it and every tool open to the steps above;
    * `open_fields`: for an `:anyone` tool, the fields a stranger may read, at least one, each a
      public attribute, calculation or aggregate of the resource: an open MCP's answer holds only
      these and the record's id (`MishkaAutomation.Hub.Open`), whatever else the action reads;
    * `open_args`: for an `:anyone` tool, the action's own arguments a stranger may send (none
      unless named), beside `limit` and `offset`;
    * `needs`: the permission names of which the caller must hold one; empty, a `:staff` tool
      needs the whole dashboard (`admin:dashboard:*`) and a `:site_user` tool nothing more than a
      signed-in user of the site;
    * `source` and `app`: the title and the OTP application of its resource; a tool of an
      application that is off on the site is not offered there;
    * `get_by`: for a read of one record, the fields a caller names it by (`[:id]`): the call
      takes them beside `input` and answers that one record, or not found;
    * `fixed`: inputs the tool always sends and a caller cannot change, left out of what
      `describe_tool` shows (`%{"sandbox" => true}` makes a start a try in the sandbox);
    * `server_id`, `remote` and `input_schema`: a tool of an outside server
      (`MishkaAutomation.Hub.Servers`), its row, its own name there and the input schema it
      listed; its action is `MishkaAutomation.HubServer`'s `:call_tool`, and `describe_tool`
      answers that schema as it is.

  `get_by`, `fixed` and `default` are a new tool's own; a map that names an operation adds only
  `group`, `open_to`, `summary`, `needs`, `open_fields` and `open_args`, and keeps the Library's
  `default`.

  ## A tool anyone may call

  A tool that says `open_to: :anyone` builds only when `open_problem/1` finds nothing: it reads
  (`risk: :read`), needs no permission, is no outside server's, runs a real Ash `read` action that
  is not `multitenancy :bypass` and whose filter does not name the actor, and names its `open_fields` (each a public field) and only the
  action's own arguments in `open_args`. Otherwise the catalogue drops it with one warning and the
  `[:mishka_cms, :automation_hub, :tool, :dropped]` event, and never offers it as something less
  (`MishkaAutomation.Hub.Catalog`). A new tool is not
  in the Library, so its `default` is what a site gets until it sets the tool's policy
  (`MishkaAutomation.Settings.StandIns.set_tool_policy/4`); Never still hides it.
  """

  use GuardedStruct

  defmodule Options do
    @moduledoc """
    The options a call of a hub tool sends beside its own arguments, checked by
    `MishkaAutomation.Hub.Tool.arranged/2` before anything runs: `limit` and `offset` are whole
    numbers from 0 to #{10_000} (a read still hands at most `MishkaAutomation.Hub.Call.limit/0`
    records and says how many were left out), `filter` an object or a list at most #{1024} KiB
    and #{32} levels deep, `sort` a list of at most #{20}, `after` and `before` texts up to #{2048} letters,
    `result_type` a text up to #{64} letters or a small object. A record's `id` and a tool's
    `get_by` fields are the action's own, which Ash checks.
    """
    use GuardedStruct, derive_extensions: [MishkaAutomation.Hub.Strict]
    use Gettext, backend: MishkaCmsCore.Gettext
    import MishkaCmsCore.Localized, only: [plain: 3]

    alias MishkaAutomation.Hub.Strict

    guardedstruct do
      field :limit, integer(), derives: "validate(optional=[integer, min_len=0, max_len=10000])"
      field :offset, integer(), derives: "validate(optional=[integer, min_len=0, max_len=10000])"
      field :filter, term(), derives: "validate(optional=[either=[map, list], tool_input])"
      field :sort, list(), derives: "validate(optional=[list, max_len=20, tool_input])"
      field :after, String.t(), derives: "validate(optional=[string, max_len=2048])"
      field :before, String.t(), derives: "validate(optional=[string, max_len=2048])"
      field :result_type, term(), validator: {__MODULE__, :result_type}
    end

    @doc """
    `arranged`, a call's arguments in the tool's shape, when its options are taken, else
    `{:invalid, kind, sentence}` (`MishkaAutomation.Hub.Strict.kind/2` and `sentence/3`).
    """
    @spec check(map()) :: {:ok, map()} | {:invalid, Strict.kind(), String.t()}
    def check(arranged) do
      case arranged |> Map.drop(["input", "_meta"]) |> builder() do
        {:ok, _options} -> {:ok, arranged}
        {:error, errors} -> Strict.invalid(__MODULE__, errors)
      end
    end

    @doc false
    def result_type(:result_type, value)
        when is_nil(value) or (is_binary(value) and byte_size(value) <= 64),
        do: {:ok, :result_type, value}

    def result_type(:result_type, %{} = value) do
      case Strict.within?(value, :open_object) do
        true -> {:ok, :result_type, value}
        false -> {:error, :result_type, result_type_sentence()}
      end
    end

    def result_type(:result_type, _value), do: {:error, :result_type, result_type_sentence()}

    defp result_type_sentence,
      do:
        plain(
          "default",
          gettext_noop("{$key} is text up to 64 letters or a small object."),
          key: "result_type"
        )
  end

  guardedstruct authorized_fields: true do
    field :name, String.t(),
      enforce: true,
      derives:
        "sanitize(trim, downcase) validate(string, max_len=160, regex=^[a-z0-9_]+([:.][a-z0-9_]+)+$)"

    field :resource, atom(), enforce: true, derives: "validate(atom)"
    field :action, atom(), enforce: true, derives: "validate(atom)"
    field :summary, String.t(), derives: "sanitize(trim) validate(optional=[string, max_len=500])"

    field :group, String.t(),
      derives: "sanitize(trim, downcase) validate(optional=[string, max_len=60])"

    field :risk, atom(),
      default: :change,
      derives: "validate(enum=Atom[read::change::outside::permanent::person])"

    field :default, atom(), default: :ask, derives: "validate(enum=Atom[alone::ask::never])"

    field :open_to, atom(),
      default: :staff,
      derives: "validate(enum=Atom[staff::site_user::anyone])"

    field :open_fields, list(atom()), default: [], derives: "validate(list)"
    field :open_args, list(atom()), default: [], derives: "validate(list)"
    field :needs, list(String.t()), default: [], derives: "validate(list)"
    field :source, String.t(), derives: "validate(optional=[string, max_len=120])"
    field :app, atom(), derives: "validate(optional=[atom])"
    field :get_by, list(atom()), default: [], derives: "validate(list)"
    field :fixed, map(), default: %{}, derives: "validate(map)"
    field :server_id, String.t(), derives: "validate(optional=[string, uuid])"
    field :remote, String.t(), derives: "validate(optional=[string, max_len=200])"
    field :input_schema, map(), derives: "validate(optional=[map])"
  end

  @doc "The facts only a tool open to anyone names: `open_fields` and `open_args`."
  @spec open_facts() :: [atom()]
  def open_facts, do: [:open_fields, :open_args]

  @doc """
  Why `tool` may not be open to anyone, or `:ok` (see "A tool anyone may call"). A tool that is
  not `:anyone` is `:ok`. No query: the compiled resource. `:not_open_here` is a read the
  resource did not name in its `open [...]` (`MishkaAutomation.Hub.AgentRules`).

      Tool.open_problem(%Tool{open_to: :anyone, risk: :change})  #=> {:error, :not_a_read}
  """
  @spec open_problem(t()) ::
          :ok
          | {:error,
             :not_a_read
             | :needs
             | :outside
             | :not_an_ash_read
             | :bypass
             | :needs_actor
             | :not_open_here
             | :no_fields
             | {:field, atom()}
             | {:arg, atom()}}
  def open_problem(%__MODULE__{open_to: :anyone} = tool) do
    action = Ash.Resource.Info.action(tool.resource, tool.action)

    cond do
      tool.risk != :read -> {:error, :not_a_read}
      tool.needs != [] -> {:error, :needs}
      is_binary(tool.server_id) -> {:error, :outside}
      not match?(%{type: :read}, action) -> {:error, :not_an_ash_read}
      true -> read_problem(tool, action)
    end
  end

  def open_problem(%__MODULE__{}), do: :ok

  # What keeps a real Ash read from being open: it skips the tenant, it needs an actor, the
  # resource did not name it, or it names no field or a field or argument that is not public.
  defp read_problem(tool, action) do
    cond do
      Map.get(action, :multitenancy) == :bypass -> {:error, :bypass}
      Ash.Expr.template_references_actor?(action.filter) -> {:error, :needs_actor}
      walled?(tool) -> {:error, :not_open_here}
      tool.open_fields == [] -> {:error, :no_fields}
      true -> named(tool, action)
    end
  end

  # The resource names its open actions (`open [...]` in its `agent_rules`), and not this one.
  defp walled?(tool) do
    case MishkaAutomation.Hub.AgentRules.Info.open(tool.resource) do
      nil -> false
      open -> tool.action not in open
    end
  end

  defp named(tool, action) do
    arguments = for %{public?: true, name: name} <- action.arguments, do: name

    case {Enum.find(tool.open_fields, &(not public?(tool.resource, &1))),
          Enum.find(tool.open_args, &(&1 not in arguments))} do
      {nil, nil} -> :ok
      {nil, arg} -> {:error, {:arg, arg}}
      {field, _arg} -> {:error, {:field, field}}
    end
  end

  defp public?(resource, name) when is_atom(name),
    do:
      not is_nil(
        Ash.Resource.Info.public_attribute(resource, name) ||
          Ash.Resource.Info.public_calculation(resource, name) ||
          Ash.Resource.Info.public_aggregate(resource, name)
      )

  defp public?(_resource, _name), do: false

  @doc """
  `tool` as an Ash AI tool (`AshAi.Tool`): `describe_tool` answers its input schema
  (`AshAi.Tools.parameter_schema/2`) and the door runs it (`AshAi.Tools.execute/4`), so what a
  client is told to send is exactly what a call takes: an action's inputs under `"input"`, a
  record to change by its `"id"`, and a read's `"filter"`, `"sort"`, `"limit"`, `"offset"` and
  `"result_type"`; a tool with `get_by` takes those fields beside `"input"` instead.
  """
  @spec ash_tool(t()) :: struct()
  def ash_tool(%__MODULE__{} = tool),
    do: %AshAi.Tool{
      name: :hub_tool,
      resource: tool.resource,
      action: Ash.Resource.Info.action(tool.resource, tool.action),
      domain: Ash.Resource.Info.domain(tool.resource),
      description: tool.summary || tool.name,
      load: [],
      arguments: [],
      identity: nil,
      get_by: if(tool.get_by == [], do: nil, else: tool.get_by),
      read_action: nil
    }

  @doc """
  The input schema `describe_tool` answers for `tool`: the Ash AI tool's
  (`AshAi.Tools.parameter_schema/2`) without the inputs the tool fixes.
  """
  @spec schema(t()) :: map()
  def schema(%__MODULE__{input_schema: %{} = schema}), do: schema

  def schema(%__MODULE__{} = tool) do
    schema = tool |> ash_tool() |> AshAi.Tools.parameter_schema(strict: false)

    case tool |> fixed() |> Map.keys() do
      [] ->
        schema

      keys ->
        update_in(schema, ["properties", "input"], fn input ->
          input
          |> Map.update("properties", %{}, &Map.drop(&1, keys))
          |> Map.update("required", [], &(&1 -- keys))
        end)
    end
  end

  @doc """
  `args` in the shape `schema/1` names, whichever of the two shapes an MCP client sent: the
  tool's own arguments under `"input"` beside its options (a record's `"id"`, a read's
  `"filter"`, `"limit"`…), or every one of them at the top level. `"input"` is the wrapper when
  the action has no argument of that name; when it has one, `"input"` is the wrapper only when
  every other key is an option and it holds at least one of the tool's own argument names (or
  nothing), so the tool's own `input` is never swallowed. MCP's own `"_meta"` passes beside
  either shape. Nothing the tool does not take is dropped in silence:

    * beside the wrapper, a key that is not one of the tool's options answers `{:beside, keys}`
      (`MishkaAutomation.Hub.DoorInput.beside/1` says it: "status was sent beside input. Put
      every argument inside input.");
    * a key inside the wrapper that is not the tool's, or a flat key that is neither the tool's
      nor an option, answers `{:unknown, unknown, sent}`, `sent` naming each key as the client
      sent it (`"input.<key>"` inside the wrapper);
    * an option of the wrong type or out of range (`MishkaAutomation.Hub.Tool.Options`: a
      `limit` or `offset` that is not a whole number from 0 to #{10_000}, a `filter` that is not
      an object or a list, or is too big or deep) answers `{:invalid, kind, sentence}`
      (`MishkaAutomation.Hub.Strict.kind/2`).

  A tool of an outside server takes `args` as they came. No query.
  """
  @spec arranged(t(), map()) ::
          {:ok, map()}
          | {:unknown, [String.t()], [String.t()]}
          | {:beside, [String.t()]}
          | {:invalid, MishkaAutomation.Hub.Strict.kind(), String.t()}
  def arranged(%__MODULE__{server_id: server_id}, args) when is_binary(server_id),
    do: {:ok, args}

  def arranged(%__MODULE__{} = tool, args) do
    properties = tool |> ash_tool() |> AshAi.Tools.parameter_schema(strict: false)
    own = properties |> get_in(["properties", "input", "properties"]) |> names()
    options = properties["properties"] |> Map.delete("input") |> names() |> MapSet.put("_meta")

    arranged =
      case {args["input"], MapSet.member?(own, "input")} do
        {%{} = given, false} -> beside(given, Map.delete(args, "input"), own, options)
        {%{} = given, true} -> wrapped_or_flat(given, args, own, options)
        {_none, false} -> flattened(args, own, MapSet.put(options, "input"))
        {_none, true} -> flattened(args, own, options)
      end

    with {:ok, arranged} <- arranged, do: Options.check(arranged)
  end

  defp names(%{} = properties), do: properties |> Map.keys() |> MapSet.new()
  defp names(_none), do: MapSet.new()

  defp wrapped_or_flat(given, args, own, options) do
    rest = Map.delete(args, "input")
    beside? = Enum.all?(Map.keys(rest), &MapSet.member?(options, &1))
    holds? = given == %{} or Enum.any?(Map.keys(given), &MapSet.member?(own, &1))

    case beside? and holds? do
      true -> unwrapped(given, rest, own)
      false -> flattened(args, own, options)
    end
  end

  defp beside(given, rest, own, options) do
    case Enum.reject(Map.keys(rest), &MapSet.member?(options, &1)) do
      [] -> unwrapped(given, rest, own)
      beside -> {:beside, Enum.sort(beside)}
    end
  end

  defp unwrapped(given, rest, own) do
    case Enum.reject(Map.keys(given), &MapSet.member?(own, &1)) do
      [] ->
        {:ok, Map.put(rest, "input", given)}

      unknown ->
        {:unknown, unknown, Map.keys(rest) ++ Enum.map(Map.keys(given), &("input." <> &1))}
    end
  end

  defp flattened(args, own, options) do
    {kept, input, unknown} =
      Enum.reduce(args, {%{}, %{}, []}, fn {key, value}, {kept, input, unknown} ->
        case {MapSet.member?(options, key), MapSet.member?(own, key)} do
          {true, _own?} -> {Map.put(kept, key, value), input, unknown}
          {false, true} -> {kept, Map.put(input, key, value), unknown}
          {false, false} -> {kept, input, [key | unknown]}
        end
      end)

    case {unknown, input} do
      {[], empty} when map_size(empty) == 0 -> {:ok, kept}
      {[], input} -> {:ok, Map.put(kept, "input", input)}
      {unknown, _input} -> {:unknown, Enum.reverse(unknown), Map.keys(args)}
    end
  end

  @doc "The arguments a call of `tool` runs with: the caller's `args`, the tool's fixed inputs over them."
  @spec args(t(), map()) :: map()
  def args(%__MODULE__{fixed: fixed}, args) when map_size(fixed) == 0, do: args

  def args(%__MODULE__{} = tool, args) do
    fixed = fixed(tool)

    input =
      case args["input"] do
        %{} = given -> Map.merge(given, fixed)
        _none -> fixed
      end

    Map.put(args, "input", input)
  end

  @doc "The inputs `tool` fixes, by their names as a call sends them."
  @spec fixed(t()) :: %{String.t() => term()}
  def fixed(%__MODULE__{fixed: fixed}),
    do: Map.new(fixed, fn {key, value} -> {to_string(key), value} end)

  @doc "The fields of a tool of the Library (`MishkaAutomation.Tools`), to build a hub tool from."
  @spec fields(MishkaAutomation.Tools.t()) :: map()
  def fields(%MishkaAutomation.Tools{} = tool),
    do: %{
      name: tool.name,
      resource: tool.resource,
      action: tool.action,
      summary: tool.summary,
      risk: tool.risk,
      default: tool.default,
      needs: tool.needs,
      source: tool.source,
      app: tool.app
    }
end
