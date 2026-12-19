# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Open do
  @moduledoc """
  An open MCP (#188 stage 7, ADR 0024): an MCP a site made with `access: :open`, which anyone may
  call with no key and no sign-in. Its caller is nobody (`MishkaAutomation.Hub.Caller`, `open:
  true`, no user), and a call runs only when four locks all say yes; none of them can loosen
  another:

    1. **The tool's owner declared it**: `open_to: :anyone` on its `"hub:tools"` declaration, with
       the fields a stranger may read (`MishkaAutomation.Hub.Tool.open_problem/1`).
    2. **A master did not close the site**: every site may have open MCPs unless it is on
       `closed_key/0`, a list only a master keeps (Settings, MCPs without sign-in), for one press
       that shuts a site's open MCPs at once (ADR 0032).
    3. **An admin of that site picked the tool** into an MCP whose access is open, and the hub's
       rules still say `:alone` for nobody (`MishkaAutomation.Hub.Rules`: any other cap hides it).
    4. **The Ash action's own policy lets nobody in**: `run/3` runs the read with authorization
       on, `actor: nil`, the site of the request's host as the tenant, and
       `context.shared.hub.open` set, so a check can tell it apart
       (`MishkaAutomation.Hub.Checks.Anyone`). This is the wall; the three above are only what is
       offered.

  ## What a stranger sends and gets

  A stranger is shown only what it may send (`schema/1`: the tool's `open_args` under `"input"`,
  its `get_by` fields, and for a read of many `"limit"` and `"offset"`), and a call that sends
  anything else, a `filter`, a `sort`, a `load` or a `result_type` among them, is refused with
  the names it does not take (`arranged/2`), before anything runs. `arguments/2` then cuts what
  is left to the tool's `open_args` under `"input"`, `"limit"` (at most #{20}) and `"offset"` (at
  most #{500}), and its `get_by` fields for a read of one record, so nothing else can reach the
  action even past the door. `run/3` reads with a time
  limit of #{5} seconds and cuts each record to its id and the tool's `open_fields`, after Ash's
  own field policies; an answer over #{64} KB is cut to fewer records, with `"more": true`.
  Ash AI hands no time limit on to a read (ADR 0024), so an open read runs as an Ash read of its
  own here, never through `AshAi.Tools.execute/4`.

  ## Telemetry

  The door's span (`MishkaAutomation.Hub.Call.event/0`) carries `open: true`, with no client and
  no person; the counters and the minute rows are `MishkaAutomation.Hub.OpenLimits` and
  `MishkaAutomation.Hub.OpenLog`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Resource.Info
  alias MishkaAutomation.Hub.{Caller, Catalog, Error, Group, Rules, Strict, Tool}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaCmsCore.Settings

  defmodule Paging do
    @moduledoc """
    A stranger's `limit` (1 to #{20}) and `offset` (0 to #{500}), as
    `MishkaAutomation.Hub.Open.schema/1` shows them.
    """
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :limit, integer(), derives: "validate(optional=[integer, min_len=1, max_len=20])"
      field :offset, integer(), derives: "validate(optional=[integer, min_len=0, max_len=500])"
    end
  end

  @closed "automation.hub.closed_sites"
  @timeout 5_000
  @limit 20
  @deepest 500
  @biggest 65_536

  @doc "The settings key of the sites a master closed to MCPs without sign-in: a list of site ids."
  @spec closed_key() :: String.t()
  def closed_key, do: @closed

  @doc "The sites a master closed to MCPs without sign-in, by id. No query: the settings memory."
  @spec closed_sites() :: [String.t()]
  def closed_sites, do: @closed |> Settings.get([]) |> List.wrap() |> Enum.filter(&is_binary/1)

  @doc "Whether a master closed `site_id` to MCPs without sign-in. No query."
  @spec closed?(String.t() | nil) :: boolean()
  def closed?(site_id) when is_binary(site_id), do: site_id in closed_sites()
  def closed?(_site_id), do: false

  @doc """
  Whether `site_id` may have MCPs without sign-in: every site may, unless a master closed it
  (`closed?/1`). No query.
  """
  @spec allowed?(String.t() | nil) :: boolean()
  def allowed?(site_id) when is_binary(site_id), do: not closed?(site_id)
  def allowed?(_site_id), do: false

  @typedoc "Why a tool open to anyone is held on a site: off there, or a rule's cap for nobody."
  @type held :: :off | :ask | :person | :never | :read_only

  @doc """
  The tools `site_id` offers to an MCP open to anyone, and apart from them those it holds, each
  with why: every tool whose extension declared it `open_to: :anyone` (and the catalogue kept,
  `MishkaAutomation.Hub.Tool.open_problem/1`), whose application is on there and that the site
  did not turn off (`:off`), and that the hub's rules leave alone for nobody; a tool a rule caps
  for nobody is held with that cap (Ask first, a person's or Never all keep it from a stranger).

  The New MCP picker lists the offered ones and says why of the held ones, and the save
  (`MishkaAutomation.Resources.Validations.HubMcpOpen`) takes only the offered ones, so the two
  never disagree. No query: the catalogue, the rules and the settings in memory.

      {offered, held} = Open.offer(site_id)
      Enum.map(offered, & &1.name)  #=> ["blog.posts", "blog.post"]
      held                          #=> [{%Tool{name: "blog.tags"}, :ask}]
  """
  @spec offer(String.t() | nil) :: {[Tool.t()], [{Tool.t(), held()}]}
  def offer(site_id) when is_binary(site_id) do
    anyone = for %Tool{open_to: :anyone} = tool <- Catalog.tools(), do: tool
    off = StandIns.tools_off(site_id)
    set = Rules.of(site_id)

    group = %Group{
      key: "open",
      label: "open",
      access: :open,
      open_to: :anyone,
      holds: :picked,
      tools: Enum.map(anyone, & &1.name),
      reads_only: true,
      mcp_id: Ash.UUID.generate()
    }

    nobody = caller(site_id, group)

    anyone
    |> Enum.map(&{&1, held(&1, site_id, off, set, nobody, group)})
    |> Enum.split_with(&(elem(&1, 1) == nil))
    |> then(fn {offered, held} -> {Enum.map(offered, &elem(&1, 0)), held} end)
  end

  def offer(_site_id), do: {[], []}

  # Nobody's verdict turns Ask first and a person's into Never (`Rules`), so the why is the
  # site's own cap; a rule for anyone alone leaves that one Never.
  defp held(tool, site_id, off, set, nobody, group) do
    with true <-
           (Catalog.app_on?(tool.app, site_id) and not MapSet.member?(off, tool.name)) || :off,
         %{cap: cap} when cap != :alone <- Rules.verdict(set, tool, nobody, group) do
      case Rules.verdict(set, tool, nil, group).cap do
        :alone -> :never
        cap -> cap
      end
    else
      :off -> :off
      %{cap: :alone} -> nil
    end
  end

  @doc "The most records an open read hands back in one call."
  @spec limit() :: pos_integer()
  def limit, do: @limit

  @doc "The furthest an open read may page (`offset`)."
  @spec deepest() :: pos_integer()
  def deepest, do: @deepest

  @doc "The longest an open read may take, in milliseconds."
  @spec timeout() :: pos_integer()
  def timeout, do: @timeout

  @doc "The biggest answer an open read hands back, in bytes."
  @spec biggest() :: pos_integer()
  def biggest, do: @biggest

  @doc """
  Nobody, the caller of an open MCP `group` on `site_id`: no user, no client, read only, never
  staff (`MishkaAutomation.Hub.Caller`).
  """
  @spec caller(String.t(), Group.t()) :: Caller.t()
  def caller(site_id, %Group{} = group) do
    {:ok, caller} =
      Caller.builder(%{
        user: nil,
        open: true,
        site_id: site_id,
        group: group.key,
        tool_group: group,
        read_only: true
      })

    caller
  end

  @doc """
  The arguments of a stranger's call of `tool`, cut to what it may send (see the moduledoc):
  `"input"` holds only the tool's `open_args`, `"limit"` and `"offset"` are kept within their
  bounds, and the tool's `get_by` fields stay beside `"input"`. Everything else is dropped. The
  tool's fixed inputs (`fixed`) are put over what was sent, as for any caller.

      Open.arguments(tool, %{"input" => %{"language" => "en", "status" => "draft"},
                             "filter" => %{"status" => "draft"}, "limit" => 500})
      #=> %{"input" => %{"language" => "en"}, "limit" => 20, "offset" => 0}
  """
  @spec arguments(Tool.t(), map()) :: map()
  def arguments(%Tool{} = tool, args) when is_map(args) do
    allowed = Enum.map(tool.open_args, &Atom.to_string/1)

    input =
      case args["input"] do
        %{} = input -> Map.take(input, allowed)
        _none -> %{}
      end

    found = Map.take(args, Enum.map(tool.get_by, &Atom.to_string/1))

    cut =
      Map.merge(found, %{
        "input" => input,
        "limit" => bounded(args["limit"], @limit, @limit),
        "offset" => bounded(args["offset"], 0, @deepest)
      })

    Tool.args(tool, cut)
  end

  @doc """
  The input schema a stranger is shown for `tool` (`tools/list`, `describe_tool`): only what
  `arranged/2` takes. `"input"` with the tool's `open_args` (left out when it opens none), its
  `get_by` fields beside it, and for a read of many `"limit"` (at most #{20}) and `"offset"` (at
  most #{500}); no `filter`, `sort`, `load` or `result_type`, and no other field's name.
  """
  @spec schema(Tool.t()) :: map()
  def schema(%Tool{} = tool) do
    full = Tool.schema(tool)
    allowed = Enum.map(tool.open_args, &Atom.to_string/1)
    input = full |> get_in(["properties", "input"]) |> opened_input(allowed)
    get_by = Map.new(tool.get_by, &{Atom.to_string(&1), get_by_schema(full, &1)})

    properties =
      get_by
      |> Map.merge(if(input, do: %{"input" => input}, else: %{}))
      |> Map.merge(if(many?(tool), do: paging(), else: %{}))

    required =
      Map.keys(get_by) ++ if input && input["required"] != [], do: ["input"], else: []

    %{
      "type" => "object",
      "properties" => properties,
      "required" => Enum.sort(required),
      "additionalProperties" => false
    }
  end

  defp opened_input(_input, []), do: nil

  defp opened_input(%{} = input, allowed) do
    properties = input |> Map.get("properties", %{}) |> Map.take(allowed)

    %{
      "type" => "object",
      "properties" => properties,
      "required" => input |> Map.get("required", []) |> Enum.filter(&(&1 in allowed)),
      "additionalProperties" => false
    }
  end

  defp opened_input(_none, _allowed), do: nil

  defp get_by_schema(full, field),
    do: get_in(full, ["properties", Atom.to_string(field)]) || %{"type" => "string"}

  defp paging,
    do: %{
      "limit" => %{
        "type" => "integer",
        "minimum" => 1,
        "maximum" => @limit,
        "default" => @limit,
        "description" => "The most records to return, from 1 to #{@limit}"
      },
      "offset" => %{
        "type" => "integer",
        "minimum" => 0,
        "maximum" => @deepest,
        "default" => 0,
        "description" => "The records to skip, at most #{@deepest}"
      }
    }

  # A read of many records, which pages: not a get action, and no `get_by` fields.
  defp many?(%Tool{get_by: [_ | _]}), do: false

  defp many?(%Tool{} = tool) do
    case Info.action(tool.resource, tool.action) do
      %{get?: true} -> false
      _many -> true
    end
  end

  @doc """
  `args` of a stranger's call of `tool` in the shape `schema/1` names, or the names it does not
  take: `MishkaAutomation.Hub.Tool.arranged/2` first (the tool's own arguments under `"input"` or
  flat), then every key beside `"input"` must be one of `schema/1`'s and every key inside it one
  of the tool's `open_args`. A `filter`, a `sort`, a `load` or a `result_type` is named, never
  dropped in silence, so the stranger knows the answer is not filtered; a `limit` over #{20} or an
  `offset` over #{500}, or either not a whole number, answers `{:invalid, kind, table}` (`MishkaAutomation.Hub.Error.refusal/2`).
  """
  @spec arranged(Tool.t(), map()) ::
          {:ok, map()}
          | {:unknown, [String.t()], [String.t()]}
          | {:beside, [String.t()]}
          | {:invalid, Strict.kind(), Error.t()}
  def arranged(%Tool{} = tool, args) do
    with {:ok, arranged} <- tool |> Tool.arranged(args) |> stranger(args) do
      properties = schema(tool)["properties"]
      allowed = Enum.map(tool.open_args, &Atom.to_string/1)
      input = if is_map(arranged["input"]), do: Map.keys(arranged["input"]), else: []

      unknown =
        Enum.reject(Map.keys(arranged), &(&1 == "input" or Map.has_key?(properties, &1))) ++
          Enum.reject(input, &(&1 in allowed))

      case unknown do
        [] -> paged(arranged)
        unknown -> {:unknown, Enum.sort(unknown), Map.keys(args)}
      end
    end
  end

  # A key beside `"input"` is one a stranger's schema does not show either: said as such.
  defp stranger({:beside, keys}, args), do: {:unknown, keys, Map.keys(args)}
  defp stranger(arranged, _args), do: arranged

  # A stranger's `limit` and `offset` are within what `schema/1` shows, else named.
  defp paged(arranged) do
    case arranged |> Map.take(["limit", "offset"]) |> Paging.builder() do
      {:ok, _paging} -> {:ok, arranged}
      {:error, errors} -> Error.refusal(Paging, errors)
    end
  end

  defp bounded(value, _default, most) when is_integer(value) and value >= 0, do: min(value, most)
  defp bounded(_value, default, _most), do: default

  @doc """
  Runs the open `tool` for the nobody `caller` with `args` (already cut by `arguments/2`), see the
  moduledoc: `{outcome, answer, kept}` as the door logs it, the answer `{:ok, map}` or
  `{:failed, sentence}`.
  """
  @spec run(Caller.t(), Tool.t(), map()) ::
          {:ok, {:ok, map()}, map()} | {:failed, {:failed, String.t()}, map()}
  def run(%Caller{open: true} = caller, %Tool{open_to: :anyone} = tool, args) do
    {selected, loaded} = fields(tool)

    query =
      tool.resource
      |> Ash.Query.new()
      |> Ash.Query.select(selected)
      |> Ash.Query.load(loaded)
      |> Ash.Query.for_read(tool.action, args["input"] || %{},
        actor: nil,
        tenant: caller.site_id,
        authorize?: true,
        context: %{shared: %{hub: shared(caller)}}
      )

    read(query, tool, args)
  end

  def run(_caller, _tool, _args), do: {:failed, {:failed, could_not()}, %{}}

  @doc "What `context.shared.hub` holds for nobody: `open: true`, no client, read only."
  @spec shared(Caller.t()) :: map()
  def shared(%Caller{} = caller),
    do: %{
      open: true,
      client_id: nil,
      client_name: nil,
      group: caller.group,
      read_only: true,
      approved: false
    }

  defp fields(tool) do
    {attributes, others} =
      Enum.split_with(tool.open_fields, &Info.attribute(tool.resource, &1))

    keys = Info.primary_key(tool.resource)
    {Enum.uniq(keys ++ attributes), others}
  end

  defp read(query, %Tool{get_by: []} = tool, args) do
    case Info.action(tool.resource, tool.action) do
      %{get?: true} -> one(query, [], tool)
      action -> many(query, action, tool, args)
    end
  end

  defp read(query, %Tool{get_by: get_by} = tool, args) do
    named = Enum.map(get_by, &{&1, args[Atom.to_string(&1)]})

    case Enum.all?(named, fn {_field, value} -> is_binary(value) or is_integer(value) end) do
      true -> one(query, named, tool)
      false -> {:failed, {:failed, not_found()}, %{}}
    end
  end

  defp many(query, action, tool, args) do
    limit = args["limit"]
    offset = args["offset"]

    result =
      case action.pagination do
        %{offset?: true} ->
          Ash.read(query, page: [limit: limit, offset: offset], timeout: @timeout)

        _none ->
          query
          |> Ash.Query.limit(limit + 1)
          |> Ash.Query.offset(offset)
          |> Ash.read(timeout: @timeout)
      end

    case result do
      {:ok, %{results: records, more?: more?}} ->
        listed(records, more?, tool)

      {:ok, records} when is_list(records) ->
        listed(records, length(records) > limit, tool, limit)

      {:error, _error} ->
        {:failed, {:failed, could_not()}, %{}}
    end
  end

  defp one(query, named, tool) do
    query
    |> filtered(named)
    |> Ash.read_one(timeout: @timeout)
    |> case do
      {:ok, nil} -> {:failed, {:failed, not_found()}, %{}}
      {:ok, record} -> {:ok, {:ok, %{"record" => cut(record, tool)}}, %{count: 1}}
      {:error, _error} -> {:failed, {:failed, not_found()}, %{}}
    end
  end

  defp filtered(query, []), do: query
  defp filtered(query, named), do: Ash.Query.do_filter(query, named)

  defp listed(records, more?, tool, limit \\ nil) do
    shown = if limit, do: Enum.take(records, limit), else: records
    rows = Enum.map(shown, &cut(&1, tool))
    {rows, more?} = fitted(rows, more?)
    {:ok, {:ok, %{"records" => rows, "more" => more?}}, %{count: length(rows), more: more?}}
  end

  # An answer over the biggest is cut to fewer records, from the end, and says there are more.
  defp fitted(rows, more?) do
    case rows != [] and byte_size(JSON.encode!(rows)) > @biggest do
      true -> rows |> Enum.drop(-1) |> fitted(true)
      false -> {rows, more?}
    end
  end

  defp cut(record, tool) do
    keys = Info.primary_key(tool.resource)

    Map.new(Enum.uniq(keys ++ tool.open_fields), fn name ->
      {Atom.to_string(name), plain(tool.resource, name, Map.get(record, name))}
    end)
  end

  defp plain(_resource, _name, %Ash.NotLoaded{}), do: nil
  defp plain(_resource, _name, %Ash.ForbiddenField{}), do: nil
  defp plain(_resource, _name, nil), do: nil

  defp plain(resource, name, value) do
    %{type: type, constraints: constraints} = Info.field(resource, name)

    case Ash.Type.dump_to_embedded(type, value, constraints) do
      {:ok, dumped} -> dumped
      _cannot -> nil
    end
  end

  defp not_found, do: gettext("Nothing public was found by these words.")
  defp could_not, do: gettext("The tool could not run.")
end
