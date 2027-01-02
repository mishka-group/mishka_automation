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
    * `resource` and `action`: the Ash action a site user runs, always with the caller as the
      actor and the caller's site as the tenant; nil when only a master's twin exists;
    * `master_action`: the twin a master runs instead (ADR 0027), with no tenant: a read that
      skips the tenant is filtered to the call's site, and a create gets the site in its site
      field, which `describe_tool` leaves out; nil runs `action` for a master too, as the master
      acting in the call's site (`MishkaCmsCore.Accounts.AdminSite.acting/2`). `for_caller/2`
      sets `action` to the one the caller runs;
    * `group`: the key of the `MishkaAutomation.Hub.Group` it belongs to, besides the groups
      that hold every tool or every read;
    * `risk`: `:read`, `:change`, `:outside`, `:permanent` or `:person`, as the Library says
      (`MishkaAutomation.Tools`); a read-only caller gets only `:read` tools;
    * `default`: what it may do alone when the site has not chosen (`:alone`, `:ask`, `:never`);
    * `open_to`: `:master` (masters only: a derived tool of a resource with no tenant, or with
      only a master's twin), `:staff` (people who hold anything under `admin:dashboard`, and
      masters),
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
    * `loads`: the public calculations and aggregates its answer loads beside the record when the
      call names no `fields` (`[:memory_name, :said]`: the memory `knowledge.save` kept a note in and
      whether search finds it yet);
    * `example`: the call `describe_tool` and `lua_docs` show instead of the one built from the
      schema (`MishkaAutomation.Hub.Hints`), for a tool whose action needs a field its schema
      cannot mark required: a note needs its text or a link, so `knowledge.save` shows a title and
      a text;
    * `rule`, `rule_when` and `rule_on`: a derived tool's own rule (`:ask`, `:person` or `:never`),
      a default the site's rules may make stricter, never looser (`MishkaAutomation.Hub.Rules`),
      the input values it is about and the values of the record it changes (both nil for every
      call): the door makes a call stricter by it only when the call's input or its record matches
      (`MishkaAutomation.Hub.Rules.called/6`);
    * `alone_when`: the module that says which calls of a tool that asks first by its own default run
      alone (`MishkaAutomation.Hub.AloneWhen`): a note in the person's own notebook, for
      `knowledge.save`;
    * `only_in`: `:page_editor` for a tool the assistant of the page editor alone is offered: it works on
      the page its person has open, which no other caller has;
    * `derived`: built from `"agent:actions"` (ADR 0026): it needs no permission of its own, and
      its action's policies decide each call;
    * `reach`: for a derived tool, its action's and its twin's policies as
      `MishkaAutomation.Hub.Reach.plan/2` keeps them, by the action's name, so the catalogue
      leaves it out for a caller its policies certainly refuse, with no query (ADR 0030);
    * `words`: the words of its name and summary a search scores it by, split once when the
      catalogue builds it (`MishkaAutomation.Hub.Catalog.find/4`); empty for an outside
      server's tool, whose words are split when it is searched;
    * `claim`: what an outside server says of its tool and whether a person confirmed it
      (`MishkaAutomation.Hub.Servers.ReadClaim`), nil for the CMS's own;
    * `server_id`, `remote`, `input_schema` and `said_by`: a tool of an outside server
      (`MishkaAutomation.Hub.Servers`), its row, its own name there, the input schema it
      listed, as it came, and what stands before and after a text of that server's; its action is
      `MishkaAutomation.HubServer`'s `:call_tool`. The schema is shown by `schema/1` alone, which
      says whose words its texts are.

  `get_by`, `fixed`, `loads`, `alone_when` and `default` are a new tool's own; a map that names an operation adds only
  `group`, `open_to`, `summary`, `needs`, `open_fields`, `open_args` and `example`, and keeps the
  Library's `default`.

  ## The site option

  A master may add `site` beside `limit` and `offset` (`Options`): a site's id (its lower-case
  UUID) or its host (`shop.example.com`), to act on that site instead of the address's
  (ADR 0027). `schema/1` shows it to a master only; the door refuses it from anyone else
  (`MishkaAutomation.Hub.Call`).

  ## A tool anyone may call

  A tool that says `open_to: :anyone` builds only when `open_problem/1` finds nothing: it reads
  (`risk: :read`), needs no permission, is no outside server's, runs a real Ash `read` action of a
  resource with policies (`Ash.Policy.Authorizer`, so `actor: nil` is judged at all) that is not
  `multitenancy :bypass` or `:bypass_all`, whose filter does not name the actor and whose policies do not certainly
  refuse nobody (`MishkaAutomation.Hub.Reach.refused?/2` with no user), and names its
  `open_fields` (each a public field) and only the action's own arguments in `open_args`. Otherwise the catalogue drops it with one warning and the
  `[:mishka_cms, :automation_hub, :tool, :dropped]` event, and never offers it as something less
  (`MishkaAutomation.Hub.Catalog`). A new tool is not
  in the Library, so its `default` is what a site gets until it sets the tool's policy
  (`MishkaAutomation.Settings.StandIns.set_tool_policy/4`); Never still hides it.
  """

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Hub.{Caller, Error, Limits, QueryFields, Reach, Servers, Strict}

  @tasks MishkaAutomation.Hub.Tool.Schemas
  @fields_said 30
  @skips [:bypass, :bypass_all]

  defmodule Options do
    @moduledoc """
    The options a call of a hub tool sends beside its own arguments, checked by
    `MishkaAutomation.Hub.Tool.arranged/2` before anything runs: `limit` a whole number from 1 to
    #{10_000}, and no more than the read's own page size (`MishkaAutomation.Hub.Tool.page_size/1`,
    checked by `arranged/2`; the answer says whether there are more), `offset` one from 0 to #{10_000}, `filter` an object or a list at most #{1024} KiB
    and #{32} levels deep, `sort` a list of at most #{20}, `after` and `before` texts up to #{2048} letters,
    `result_type` a text up to #{64} letters or a small object, `fields` a list of names or an
    object of such lists by type (a tool's own check is `MishkaAutomation.Hub.Tool.arranged/2`:
    each a public field of the resource or of an included one), `field_inputs` an object of the
    arguments of the calculations `fields` names, by type then calculation (checked by
    `MishkaAutomation.Hub.Tool.arranged/2` too), `include` a list of at most #{100} relationship paths (a read's own
    check is `MishkaAutomation.Hub.Tool.arranged/2`: each a path `include_names/1` lists, at
    most `include_limits/0`'s `paths`), `text_from` a whole number, where a read goes on in the long
    texts it cut (`MishkaAutomation.Hub.AnswerSize`), and `site` the site a master acts
    on (ADR 0027): a site's id (a UUID) or its host, nothing else (a host written in Unicode is
    read in its ACE form, `MishkaCmsCore.Runtime.Idna.host/1`); the door refuses it for anyone
    who is not a master (`MishkaAutomation.Hub.Call`). A record's `id` and a tool's `get_by` fields
    are the action's own, which Ash checks.
    """
    use GuardedStruct, derive_extensions: [MishkaAutomation.Hub.Strict]
    use Gettext, backend: MishkaCmsCore.Gettext
    import MishkaCmsCore.Localized, only: [plain: 3]

    alias MishkaAutomation.Hub.{Error, Strict}
    alias MishkaCmsCore.Runtime.Idna

    guardedstruct do
      field :limit, integer(), derives: "validate(optional=[integer, min_len=1, max_len=10000])"
      field :offset, integer(), derives: "validate(optional=[integer, min_len=0, max_len=10000])"
      field :filter, term(), derives: "validate(optional=[either=[map, list], tool_input])"
      field :sort, list(), derives: "validate(optional=[list, max_len=20, tool_input])"
      field :after, String.t(), derives: "validate(optional=[string, max_len=2048])"
      field :before, String.t(), derives: "validate(optional=[string, max_len=2048])"
      field :result_type, term(), validator: {__MODULE__, :result_type}
      field :fields, term(), derives: "validate(optional=[either=[list, map], tool_input])"
      field :include, list(), derives: "validate(optional=[list, max_len=100])"
      field :field_inputs, map(), derives: "validate(optional=[map, tool_input])"
      field :site, String.t(), validator: {__MODULE__, :site}

      field :text_from, integer(),
        derives: "validate(optional=[integer, min_len=0, max_len=10000000])"
    end

    @doc """
    `arranged`, a call's arguments in the tool's shape, when its options are taken, else
    `{:invalid, kind, table}` (`MishkaAutomation.Hub.Error.refusal/2`).
    """
    @spec check(map()) :: {:ok, map()} | {:invalid, Strict.kind(), Error.t()}
    def check(arranged) do
      case arranged |> Map.drop(["input", "_meta"]) |> builder() do
        {:ok, _options} -> {:ok, arranged}
        {:error, errors} -> Error.refusal(__MODULE__, errors)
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

    @doc false
    def site(:site, value) when is_binary(value) and byte_size(value) <= 253 do
      case Ecto.UUID.cast(value) == {:ok, value} or match?({:ok, _ace}, Idna.host(value)) do
        true -> {:ok, :site, value}
        false -> {:error, :site, site_sentence()}
      end
    end

    def site(:site, nil), do: {:ok, :site, nil}
    def site(:site, _value), do: {:error, :site, site_sentence()}

    defp site_sentence,
      do:
        plain(
          "default",
          gettext_noop("{$key} is a site's id or its host, such as shop.example.com."),
          key: "site"
        )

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
    field :action, atom(), derives: "validate(optional=[atom])"
    field :master_action, atom(), derives: "validate(optional=[atom])"
    field :summary, String.t(), derives: "sanitize(trim) validate(optional=[string, max_len=500])"

    field :group, String.t(),
      derives: "sanitize(trim, downcase) validate(optional=[string, max_len=60])"

    field :risk, atom(),
      default: :change,
      derives: "validate(enum=Atom[read::change::outside::permanent::person])"

    field :default, atom(), default: :ask, derives: "validate(enum=Atom[alone::ask::never])"

    field :open_to, atom(),
      default: :staff,
      derives: "validate(enum=Atom[master::staff::site_user::anyone])"

    field :rule, atom(), derives: "validate(optional=[enum=Atom[ask::person::never]])"
    field :rule_when, map(), derives: "validate(optional=[map])"
    field :rule_on, map(), derives: "validate(optional=[map])"
    field :alone_when, atom(), derives: "validate(optional=[atom])"
    field :only_in, atom(), derives: "validate(optional=[enum=Atom[page_editor]])"
    field :derived, boolean(), default: false, derives: "validate(boolean)"
    field :reach, map(), default: %{}, derives: "validate(map)"
    field :words, map(), default: %{}, derives: "validate(map)"
    field :as_master, boolean(), default: false, derives: "validate(boolean)"

    field :open_fields, list(atom()), default: [], derives: "validate(list)"
    field :open_args, list(atom()), default: [], derives: "validate(list)"
    field :needs, list(String.t()), default: [], derives: "validate(list)"
    field :source, String.t(), derives: "validate(optional=[string, max_len=120])"
    field :app, atom(), derives: "validate(optional=[atom])"
    field :get_by, list(atom()), default: [], derives: "validate(list)"
    field :fixed, map(), default: %{}, derives: "validate(map)"
    field :loads, list(atom()), default: [], derives: "validate(list)"
    field :example, map(), derives: "validate(optional=[map])"
    field :server_id, String.t(), derives: "validate(optional=[string, uuid])"
    field :remote, String.t(), derives: "validate(optional=[string, max_len=200])"
    field :claim, map(), derives: "validate(optional=[map])"
    field :input_schema, map(), derives: "validate(optional=[map])"
    field :said_by, list(String.t()), default: [], derives: "validate(list)"
  end

  @doc "The facts only a tool open to anyone names: `open_fields` and `open_args`."
  @spec open_facts() :: [atom()]
  def open_facts, do: [:open_fields, :open_args]

  @doc """
  Why `tool` may not be open to anyone, or `:ok` (see "A tool anyone may call"). A tool that is
  not `:anyone` is `:ok`. No query: the compiled resource. `:not_open_here` is a read the
  resource did not name in its `open [...]` (`MishkaAutomation.Hub.AgentRules`); `:no_policies` a
  resource without `Ash.Policy.Authorizer`, where an unauthorised read would show every row of the
  site; `:refuses_nobody` a read whose policies certainly forbid a caller with no user, so it could
  never answer anything.

      Tool.open_problem(%Tool{open_to: :anyone, risk: :change})  #=> {:error, :not_a_read}
  """
  @spec open_problem(t()) ::
          :ok
          | {:error,
             :not_a_read
             | :needs
             | :outside
             | :not_an_ash_read
             | :no_policies
             | :bypass
             | :needs_actor
             | :not_open_here
             | :refuses_nobody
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

  # What keeps a real Ash read from being open: no policy judges it, it skips the tenant, it needs
  # an actor, the resource did not name it, its policies refuse nobody, or it names no field or a
  # field or argument that is not public.
  defp read_problem(tool, action) do
    cond do
      Ash.Policy.Authorizer not in Ash.Resource.Info.authorizers(tool.resource) ->
        {:error, :no_policies}

      Map.get(action, :multitenancy) in @skips ->
        {:error, :bypass}

      Ash.Expr.template_references_actor?(action.filter) ->
        {:error, :needs_actor}

      walled?(tool) ->
        {:error, :not_open_here}

      tool.resource |> Reach.plan(tool.action) |> Reach.refused?(nil) ->
        {:error, :refuses_nobody}

      tool.open_fields == [] ->
        {:error, :no_fields}

      true ->
        named(tool, action)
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

  `fields`, the names a read's call sent (`arranged/2` checked them), make the query select only
  the attributes among them and the primary key, and load the calculations and aggregates among
  them, and the answer hold only them (`AshAi.Tools.execute/4`'s `select` and `load`); a field the
  action's field policies forbid is left out of the answer, as Ash AI leaves out every
  `%Ash.ForbiddenField{}`. Nil answers every public attribute and loads only the tool's `loads`.
  """
  @spec ash_tool(t(), [String.t()] | nil) :: struct()
  def ash_tool(%__MODULE__{} = tool, fields \\ nil, inputs \\ nil),
    do: %AshAi.Tool{
      name: :hub_tool,
      resource: tool.resource,
      action: Ash.Resource.Info.action(tool.resource, tool.action),
      domain: Ash.Resource.Info.domain(tool.resource),
      description: tool.summary || tool.name,
      load: loaded(tool, fields, inputs),
      arguments: [],
      identity: nil,
      get_by: if(tool.get_by == [], do: nil, else: tool.get_by),
      read_action: read_action(tool),
      select: selected(tool, fields)
    }

  # With no `fields`, every field a read may answer: a sensitive one never. A change selects
  # nothing, so it answers its whole record, and the door leaves the sensitive fields out of that
  # answer; selecting for it would leave only the primary key.
  defp selected(%__MODULE__{} = tool, nil) do
    case {Limits.secret_fields(tool.resource), field_names(tool)} do
      {[], _names} ->
        nil

      {_secret, []} ->
        nil

      {_secret, _names} ->
        Ash.Resource.Info.primary_key(tool.resource) ++ attributes(tool.resource)
    end
  end

  defp selected(tool, fields),
    do: Ash.Resource.Info.primary_key(tool.resource) ++ picked(tool, fields, &attributes/1)

  defp loaded(tool, nil, _inputs), do: tool.loads

  defp loaded(tool, fields, inputs),
    do:
      tool
      |> picked(fields, &loadable/1)
      |> Enum.reject(&afterwards?(tool, &1))
      |> with_arguments(tool.resource, inputs)

  @doc """
  The calculations and aggregates among `fields`, the names a call sent of `tool`'s own, that the
  read itself cannot answer, so `MishkaAutomation.Hub.Include.into/4` loads them on its records
  as it does related ones:

    * one worked out by a module whose value Ash AI cannot write as JSON, a plain map or a struct
      that is no resource (a workflow's `to_do`);
    * every one of a master's twin that reads a resource kept to one site: its read runs with no
      tenant, which a count of the site's related records refuses. They are loaded on the call's
      site.

  No query.
  """
  @spec afterwards(t(), [String.t()] | nil, map() | nil) :: [atom() | {atom(), map()}]
  def afterwards(_tool, nil, _inputs), do: []

  def afterwards(tool, fields, inputs),
    do:
      tool
      |> picked(fields, &loadable/1)
      |> Enum.filter(&afterwards?(tool, &1))
      |> with_arguments(tool.resource, inputs)

  defp afterwards?(tool, name), do: site_twin?(tool) or untyped?(tool.resource, name)

  @doc """
  Whether `tool` is a master's twin that reads, with no tenant, a resource kept to one site
  (`global? false`). No query.
  """
  @spec site_twin?(t()) :: boolean()
  def site_twin?(%__MODULE__{resource: resource} = tool),
    do:
      twin?(tool) and match?(%{type: :read}, Ash.Resource.Info.action(resource, tool.action)) and
        not is_nil(Ash.Resource.Info.multitenancy_strategy(resource)) and
        not Ash.Resource.Info.multitenancy_global?(resource)

  defp untyped?(resource, name) do
    case Ash.Resource.Info.calculation(resource, name) do
      %{calculation: {Ash.Resource.Calculation.Expression, _opts}} ->
        false

      %{type: {:array, type}, constraints: constraints} ->
        untyped_value?(type, constraints[:items] || [])

      %{type: type, constraints: constraints} ->
        untyped_value?(type, constraints)

      nil ->
        false
    end
  end

  defp untyped_value?(Ash.Type.Map, constraints), do: constraints[:fields] in [nil, []]
  defp untyped_value?(Ash.Type.Term, _constraints), do: true

  defp untyped_value?(Ash.Type.Struct, constraints),
    do:
      constraints[:fields] in [nil, []] and
        not Ash.Resource.Info.resource?(constraints[:instance_of])

  defp untyped_value?(_type, _constraints), do: false

  @doc """
  `names`, calculations and aggregates of `resource` to load, each calculation that `inputs`
  (one type's `field_inputs`: `%{"version_preview" => %{"version" => 3}}`) gives arguments to as
  `{name, %{argument => value}}`, as `Ash.Query.load/2` takes it. An argument it does not have is
  left out; `arranged/2` already refused one. No query.
  """
  @spec with_arguments([atom()], module(), map() | nil) :: [atom() | {atom(), map()}]
  def with_arguments(names, _resource, nil), do: names

  def with_arguments(names, resource, %{} = inputs) do
    Enum.map(names, fn name ->
      case {inputs[Atom.to_string(name)], Ash.Resource.Info.calculation(resource, name)} do
        {%{} = given, %{arguments: [_ | _] = arguments}} ->
          {name,
           for(
             %{name: argument} <- arguments,
             {:ok, value} <- [Map.fetch(given, Atom.to_string(argument))],
             into: %{},
             do: {argument, value}
           )}

        _plain ->
          name
      end
    end)
  end

  defp picked(tool, fields, kind) do
    allowed = tool.resource |> kind.() |> Map.new(&{Atom.to_string(&1), &1})
    for field <- fields, {:ok, name} <- [Map.fetch(allowed, field)], do: name
  end

  @doc """
  The names a read, a create or an update of `tool` answers and takes in `fields`: the public
  attributes of its resource that are not sensitive, in their order, then its public calculations
  and aggregates, none sensitive. A calculation or an aggregate is answered only when `fields`
  names it, and its field policies still decide who reads it; a calculation's arguments come in
  `field_inputs`, as JSON:API's `field_inputs[type][calculation][argument]`, and one it needs
  must be there (`arranged/2`). A
  create or an update answers its record with only these once the action ran. Empty for a
  removal, a generic action, or a tool of an outside server. No query.

  `fields` may also be a map by type (`type_of/1`), as JSON:API's `fields[type]`: the tool's own
  type names its records' fields, and the type of a relationship `include` loads names the
  fields of those related records (`field_types/1`, `related_fields/2`).
  """
  @spec field_names(t()) :: [atom()]
  def field_names(%__MODULE__{server_id: server_id}) when is_binary(server_id), do: []

  def field_names(%__MODULE__{} = tool) do
    case answers_record?(tool) do
      true -> resource_fields(tool.resource, mode(tool))
      false -> []
    end
  end

  @doc """
  The names a call may name in `fields` for a record of `resource`, a related one included:
  its public attributes that are not sensitive, then its public calculations and aggregates,
  none sensitive (see `field_names/1`). `mode` is who asks, as in `include_paths/2`: a `master_`
  calculation or aggregate reads through a master's relationship, which refuses a site, so only a
  `:twin` is offered it. No query.
  """
  @spec resource_fields(module(), :twin | :tenant) :: [atom()]
  def resource_fields(resource, mode),
    do: attributes(resource) ++ Enum.reject(loadable(resource), &masters?(&1, mode))

  defp masters?(_name, :twin), do: false
  defp masters?(name, :tenant), do: name |> Atom.to_string() |> String.starts_with?("master_")

  # A read, a create or an update answers records, so it takes `fields` and `include`; a removal
  # and a generic action do not.
  defp answers_record?(%__MODULE__{server_id: server_id}) when is_binary(server_id), do: false

  defp answers_record?(%__MODULE__{resource: resource, action: action}),
    do:
      match?(
        %{type: type} when type in [:read, :create, :update],
        Ash.Resource.Info.action(resource, action)
      )

  defp attributes(resource),
    do:
      for(
        %{sensitive?: false, name: name} <- Ash.Resource.Info.public_attributes(resource),
        do: name
      )

  defp loadable(resource) do
    calculations =
      for %{sensitive?: false, name: name} <- Ash.Resource.Info.public_calculations(resource),
          do: name

    aggregates =
      for %{sensitive?: false, name: name} <- Ash.Resource.Info.public_aggregates(resource),
          do: name

    calculations ++ aggregates
  end

  @doc """
  The relationship paths a read of `tool` may load with `include`, as lists of relationship
  names (`[[:tags], [:comments, :author]]`), for the caller it was set for (`for_caller/2`): a
  master's twin (`twin?/1`) `:twin`, anyone else `:tenant`. See `include_paths/2`. No query.
  """
  @spec include_paths(t()) :: [[atom()]]
  def include_paths(%__MODULE__{} = tool),
    do: include_paths(tool, mode(tool))

  @doc """
  The relationship paths `tool`'s resource offers to `include`, read as `mode` reads them:

    * the paths of the resource's JSON:API `includes` (`AshJsonApi.Resource.Info.includes/1`),
      each prefix its own path; a resource without a `json_api` block offers its public
      relationships whose destination has policies (`Ash.Policy.Authorizer`), one level deep,
      and a call may go on from each by the same rule (`"runs.workflow"`), up to `depth`: listing
      those too would make every such tool's schema pages long;
    * each name along a path is a public relationship;
    * `:twin`, a master's call with no tenant, takes the `master_` relationship of a name that
      has one and never a `tenant_` one; `:tenant`, a call on a site, never takes a `master_`
      one, which only a master reads;
    * at most `include_limits/0`'s `depth` names long.

  No query.
  """
  @spec include_paths(t(), :twin | :tenant) :: [[atom()]]
  def include_paths(%__MODULE__{server_id: server_id}, _mode) when is_binary(server_id), do: []

  def include_paths(%__MODULE__{resource: resource}, mode) do
    depth = include_limits()[:depth]

    resource
    |> listed_paths()
    |> Enum.filter(&(length(&1) <= depth and taken_path?(resource, &1, mode)))
  end

  defp listed_paths(resource) do
    case AshJsonApi.Resource in Spark.extensions(resource) do
      true ->
        resource |> AshJsonApi.Resource.Info.includes() |> MishkaAutomation.Hub.Parity.paths()

      false ->
        for %{name: name, destination: destination} <-
              Ash.Resource.Info.public_relationships(resource),
            Ash.Policy.Authorizer in Ash.Resource.Info.authorizers(destination),
            do: [name]
    end
  end

  defp taken_path?(_resource, [], _mode), do: true

  defp taken_path?(resource, [name | rest], mode) do
    case Ash.Resource.Info.public_relationship(resource, name) do
      nil ->
        false

      relationship ->
        variant?(resource, name, mode) and taken_path?(relationship.destination, rest, mode)
    end
  end

  defp variant?(resource, name, :twin) do
    case Atom.to_string(name) do
      "master_" <> _rest ->
        true

      "tenant_" <> _rest ->
        false

      plain ->
        not Enum.any?(
          Ash.Resource.Info.relationships(resource),
          &(Atom.to_string(&1.name) == "master_" <> plain)
        )
    end
  end

  defp variant?(_resource, name, :tenant),
    do: not String.starts_with?(Atom.to_string(name), "master_")

  @doc """
  How far `include` reaches, each a developer option under `config :mishka_automation,
  :hub_include`: `paths`, the most paths one call names (10); `depth`, the most relationships
  one path walks (2); `related`, the most related records loaded for each record on each path
  (20).

      config :mishka_automation, :hub_include, paths: 5, related: 50
  """
  @spec include_limits() :: [paths: pos_integer(), depth: pos_integer(), related: pos_integer()]
  def include_limits do
    given = Application.get_env(:mishka_automation, :hub_include, [])

    [
      paths: Keyword.get(given, :paths, 10),
      depth: Keyword.get(given, :depth, 2),
      related: Keyword.get(given, :related, 20)
    ]
  end

  @doc """
  The paths `tool` takes in `include`, as a call names them (`"tags"`, `"comments.author"`): its
  `include_paths/1` when it reads, none otherwise. No query.
  """
  @spec include_names(t()) :: [String.t()]
  def include_names(%__MODULE__{} = tool) do
    case includable?(tool) do
      true -> tool |> include_paths() |> Enum.map(&Enum.join(&1, "."))
      false -> []
    end
  end

  defp includable?(tool), do: answers_record?(tool)

  # The path a call names in `include`: one `include_names/1` lists, or, for a resource with no
  # JSON:API `includes` to follow, one that goes on from there by the same rule at every step (a
  # public relationship to a resource with policies), at most `depth` long. Nil for any other.
  defp path_of(tool, name) when is_binary(name) do
    parts = String.split(name, ".")

    case name in include_names(tool) do
      true ->
        Enum.map(parts, &String.to_existing_atom/1)

      false ->
        if goes_on?(tool) and length(parts) <= include_limits()[:depth], do: walked(tool, parts)
    end
  end

  defp path_of(_tool, _not_a_name), do: nil

  # Whether a path of `tool` may go on past the listed ones: its resource names none itself.
  defp goes_on?(%{resource: resource} = tool),
    do:
      include_limits()[:depth] > 1 and includable?(tool) and
        AshJsonApi.Resource not in Spark.extensions(resource)

  defp walked(tool, parts) do
    parts
    |> Enum.reduce_while({[], tool.resource}, fn part, {path, resource} ->
      case Enum.find(steps(resource, mode(tool)), &(Atom.to_string(&1.name) == part)) do
        nil -> {:halt, nil}
        step -> {:cont, {[step.name | path], step.destination}}
      end
    end)
    |> case do
      nil -> nil
      {path, _resource} -> Enum.reverse(path)
    end
  end

  # The relationships of `resource` a path may take as `mode` reads them, by the fallback rule.
  defp steps(resource, mode),
    do:
      for(
        %{name: name, destination: destination} = relationship <-
          Ash.Resource.Info.public_relationships(resource),
        Ash.Policy.Authorizer in Ash.Resource.Info.authorizers(destination),
        variant?(resource, name, mode),
        do: relationship
      )

  defp mode(tool), do: if(twin?(tool), do: :twin, else: :tenant)

  @doc """
  The JSON:API type of `resource`, the key a call's `fields` names its records by: its
  `json_api` type (`"blog_post"`), else its short name (`"entry"`). No query.
  """
  @spec type_of(module()) :: String.t()
  def type_of(resource) do
    with true <- AshJsonApi.Resource in Spark.extensions(resource),
         type when is_binary(type) <- AshJsonApi.Resource.Info.type(resource) do
      type
    else
      _no_type -> resource |> Ash.Resource.Info.short_name() |> Atom.to_string()
    end
  end

  @doc """
  The types `tool`'s `fields` may name, by type (`type_of/1`): its own resource's, then the
  destination of each relationship `include_names/1` offers, and of each path of `include`, what
  a call names, that goes on from there. No query.
  """
  @spec field_types(t(), [String.t()] | nil) :: %{String.t() => module()}
  def field_types(%__MODULE__{} = tool, include \\ nil) do
    listed = if includable?(tool), do: include_paths(tool), else: []

    related =
      for path <- Enum.uniq(listed ++ included(tool, include)),
          resource = destination(tool.resource, path),
          do: {type_of(resource), resource}

    Map.new([{type_of(tool.resource), tool.resource} | related])
  end

  defp destination(resource, path),
    do: Enum.reduce(path, resource, &Ash.Resource.Info.relationship(&2, &1).destination)

  @doc """
  The fields of `tool`'s own records among `fields`, a call's checked `fields`: the list itself,
  or the names its map gives the tool's own type; nil when it names none. No query.
  """
  @spec own_fields(t(), [String.t()] | map() | nil) :: [String.t()] | nil
  def own_fields(_tool, fields) when is_list(fields) or is_nil(fields), do: fields
  def own_fields(tool, %{} = fields), do: Map.get(fields, type_of(tool.resource))

  @doc """
  The fields of the related records among the `fields` of `args`, a call's checked arguments, by
  resource, as atoms (`%{Tag => [:name]}`), a related record of the tool's own type among them;
  empty when `fields` is a list, which names only the tool's own. No query.
  """
  @spec related_fields(t(), map()) :: %{module() => [atom() | {atom(), map()}]}
  def related_fields(%__MODULE__{} = tool, %{"fields" => %{} = fields} = args) do
    for {type, resource} <- field_types(tool, args["include"]),
        names = fields[type],
        is_list(names),
        into: %{} do
      allowed = Map.new(resource_fields(resource, mode(tool)), &{Atom.to_string(&1), &1})

      {resource,
       names
       |> Enum.flat_map(&List.wrap(allowed[&1]))
       |> with_arguments(resource, (args["field_inputs"] || %{})[type])}
    end
  end

  def related_fields(_tool, _args), do: %{}

  @doc "The `field_inputs` of `tool`'s own type among a call's checked `inputs`, or nil."
  @spec own_inputs(t(), map() | nil) :: map() | nil
  def own_inputs(%__MODULE__{} = tool, %{} = inputs), do: inputs[type_of(tool.resource)]
  def own_inputs(_tool, _inputs), do: nil

  @doc """
  The relationship paths of `names`, the `include` a call sent and `arranged/2` checked, as
  `MishkaAutomation.Hub.Include.into/4` loads them; a name `tool` does not take is left out. No
  query.
  """
  @spec included(t(), [String.t()] | nil) :: [[atom()]]
  def included(_tool, nil), do: []
  def included(_tool, []), do: []

  def included(%__MODULE__{} = tool, names),
    do: for(name <- names, path = path_of(tool, name), do: path)

  @doc """
  The action `caller` runs for `tool` (ADR 0027): a master its master twin when it has one, else
  its action; anyone else its action, which is nil for a tool only a master has, and the door
  refuses that call.

  A twin that changes or removes a record by its id needs a read that finds the record with no
  tenant (`read_action/1`). A resource without one keeps its records to one site, so a master runs
  its site action there instead, on the call's site and as the master acting in it (ADR 0027
  point 4), as for a tool with no twin.

  So does a tool that is a generic action: its twin takes the site as one more argument, writes
  every site's when the call leaves it out, and finds a record its arguments name on any site
  (`master_duplicate`, `master_restore_version`), and the door cannot hold it to one.

      Tool.action_for(%Tool{action: :update, master_action: :master_update}, master)  #=> :master_update
      Tool.action_for(%Tool{action: nil, master_action: :master_create}, site_admin)   #=> nil
  """
  @spec action_for(t(), Caller.t()) :: atom() | nil
  def action_for(%__MODULE__{} = tool, %Caller{} = caller) do
    case Caller.master?(caller) do
      true -> master_action(tool)
      false -> tool.action
    end
  end

  defp master_action(%{action: action, master_action: twin} = tool)
       when is_nil(action) or is_nil(twin) or action == twin,
       do: tool.master_action || tool.action

  defp master_action(%{resource: resource, action: action, master_action: twin}) do
    case Ash.Resource.Info.action(resource, twin) do
      %{type: type} when type in [:update, :destroy] ->
        if one_site?(resource), do: action, else: twin

      %{type: :action} ->
        action

      _read_or_create ->
        twin
    end
  end

  # Whether nothing reads `resource` with no tenant: neither its primary read nor a master twin
  # of it.
  defp one_site?(resource) do
    read = Ash.Resource.Info.primary_action(resource, :read)

    not is_nil(Ash.Resource.Info.multitenancy_strategy(resource)) and
      not Ash.Resource.Info.multitenancy_global?(resource) and
      match?(%{multitenancy: :enforce}, read) and is_nil(master_read(resource))
  end

  @doc """
  `tool` as `caller` sees and runs it: its `action` the one `action_for/2` picks, and `as_master`
  set for a master, so its schema, its arguments, its dry run and its call all follow that action.
  No query.
  """
  @spec for_caller(t(), Caller.t()) :: t()
  def for_caller(%__MODULE__{server_id: server_id} = tool, _caller) when is_binary(server_id),
    do: tool

  def for_caller(%__MODULE__{} = tool, %Caller{} = caller),
    do: %{tool | action: action_for(tool, caller), as_master: Caller.master?(caller)}

  @doc """
  Whether `tool`, as a master sees it (`for_caller/2`), runs its master twin: the action runs with
  no tenant, and the door names the site (`on_site/3`).
  """
  @spec twin?(t()) :: boolean()
  def twin?(%__MODULE__{as_master: true, action: action, master_action: action})
      when not is_nil(action),
      do: true

  def twin?(%__MODULE__{}), do: false

  @doc """
  The tenant and the arguments a call of `tool` runs with on `site_id`, the caller's site or the
  one a master named with `site`: the site as the tenant, as for every tool; a master twin
  (`twin?/1`) no tenant, as its `TenantContext` asks, the site put in the resource's site field
  when the action takes it, and a read that skips the tenant filtered to the site, so a master's
  twin acts on the site the call names and no other. A change of one record by its `id` finds
  the record on any site, as the admin's master form does. No query.
  """
  @spec on_site(t(), String.t(), map()) :: {String.t() | nil, map()}
  def on_site(%__MODULE__{} = tool, site_id, args) do
    case twin?(tool) do
      true -> {nil, sited(tool, site_id, args)}
      false -> {site_id, args}
    end
  end

  defp sited(tool, site_id, args) do
    attribute = Ash.Resource.Info.multitenancy_attribute(tool.resource)
    action = Ash.Resource.Info.action(tool.resource, tool.action)

    cond do
      is_nil(attribute) ->
        args

      attribute in Ash.Resource.Info.action_inputs(tool.resource, tool.action) ->
        Map.update(args, "input", %{to_string(attribute) => site_id}, fn
          %{} = input -> Map.put(input, to_string(attribute), site_id)
          other -> other
        end)

      # Read with no tenant, both find every site's rows.
      match?(%{type: :read, multitenancy: how} when how in [:allow_global | @skips], action) ->
        own = site_filter(tool.resource, attribute, %{"eq" => site_id})
        Map.put(args, "filter", filtered(args["filter"], own))

      true ->
        args
    end
  end

  # A filter names public fields only, so a site field that is not one is named through the public
  # relationship it joins (`site`).
  defp site_filter(resource, attribute, is) do
    with %{public?: false} <- Ash.Resource.Info.attribute(resource, attribute),
         %{name: name} <-
           Enum.find(
             Ash.Resource.Info.public_relationships(resource),
             &(&1.source_attribute == attribute and &1.type == :belongs_to)
           ) do
      %{to_string(name) => %{"id" => is}}
    else
      _public -> %{to_string(attribute) => is}
    end
  end

  defp filtered(given, own) do
    case given do
      nil -> own
      empty when empty == %{} or empty == [] -> own
      list when is_list(list) -> [own | list]
      other -> [own, other]
    end
  end

  @doc """
  The read a master twin of an update or a removal finds its record with: the master twin of the
  resource's primary read (`master_read` for `read`), which skips the tenant as the twin does, or
  that primary read itself when it has no twin: it may run with no tenant and then finds every
  site's records (a skill's). Nil for any other tool, whose record is read by the resource's
  primary read on the tenant.
  """
  @spec read_action(t()) :: atom() | nil
  def read_action(%__MODULE__{} = tool) do
    with true <- twin?(tool),
         %{type: type} when type in [:update, :destroy] <-
           Ash.Resource.Info.action(tool.resource, tool.action),
         %{name: read} <- Ash.Resource.Info.primary_action(tool.resource, :read) do
      master_read(tool.resource) || read
    else
      _none -> nil
    end
  end

  # sobelow_skip ["DOS.BinToAtom"]
  defp master_read(resource) do
    with %{name: read} <- Ash.Resource.Info.primary_action(resource, :read),
         twin = :"master_#{read}",
         %{type: :read} <- Ash.Resource.Info.action(resource, twin) do
      twin
    else
      _none -> nil
    end
  end

  @doc """
  The input schema `describe_tool` answers for `tool`: the Ash AI tool's
  (`AshAi.Tools.parameter_schema/2`) without the inputs the tool fixes, nor, for a master twin,
  the site field the door fills; for a read the `fields` option with the names it takes
  (`field_names/1`, #196); and for a master the `site` option (ADR 0027). `input` is required
  only when one of its own arguments is, and left out when the tool fixes or hides every one: Ash
  AI names it required whenever the action takes any argument, and an agent told to send it puts
  a read's `limit` inside.

  The Ash AI part of a catalogue tool is the one the catalogue built with it
  (`MishkaAutomation.Hub.Catalog.ash_schema/1`, see `ash_schemas/1`), so asking costs no build;
  a tool the catalogue does not hold has it built now.
  """
  @spec schema(t()) :: map()
  def schema(%__MODULE__{input_schema: %{}} = tool), do: Servers.shown_schema(tool)

  # A master's twin alone, read before any caller (the hub page on All sites): as a master runs it.
  def schema(%__MODULE__{action: nil, master_action: master} = tool) when not is_nil(master),
    do: schema(%{tool | action: master, as_master: true})

  def schema(%__MODULE__{} = tool) do
    tool
    |> ash_schema()
    |> without(hidden(tool))
    |> Map.update("properties", %{}, &Map.drop(&1, unanswered(tool)))
    |> Limits.put(tool.resource, tool.action)
    |> with_page(tool)
    |> with_text_from(tool)
    |> with_fields(tool)
    |> with_include(tool)
    |> with_inputs_schema(tool)
    |> with_site(tool)
    |> optional_input()
  end

  @doc """
  The names of the inputs `tool` refuses a call without (`schema/1`): what its call needs beside
  its arguments, such as a record's `id`, then its own needed arguments. The schema also marks
  what the action fills itself, and that is left out: an argument with a default, and the
  attributes a change or a removal takes from its record. No query.
  """
  @spec needed(t()) :: [String.t()]
  def needed(%__MODULE__{input_schema: %{} = schema}) do
    required = MishkaAutomation.Shapes.to_data(schema)["required"]
    for name <- List.wrap(required), is_binary(name), do: name
  end

  def needed(%__MODULE__{} = tool) do
    schema = schema(tool)
    own = get_in(schema, ["properties", "input", "required"]) || []
    action = Ash.Resource.Info.action(tool.resource, tool.action)
    List.delete(schema["required"] || [], "input") ++ Enum.reject(own, &filled?(action, &1))
  end

  defp filled?(%{type: type} = action, name) do
    case Enum.find(action.arguments, &(to_string(&1.name) == name)) do
      %{default: default} ->
        default != nil

      nil ->
        type in [:update, :destroy] and
          name not in Enum.map(action.require_attributes, &to_string/1)
    end
  end

  defp filled?(_no_action, _name), do: false

  defp optional_input(%{"properties" => %{"input" => %{"properties" => none}}} = schema)
       when map_size(none) == 0,
       do:
         schema
         |> Map.update!("properties", &Map.delete(&1, "input"))
         |> Map.update("required", [], &List.delete(&1, "input"))

  defp optional_input(%{"properties" => %{"input" => %{"required" => [_ | _]}}} = schema),
    do: schema

  defp optional_input(%{"properties" => %{"input" => %{}}} = schema),
    do: Map.update(schema, "required", [], &List.delete(&1, "input"))

  defp optional_input(schema), do: schema

  # The bounds of a read's limit (`MishkaAutomation.Hub.Call.limit/0` the most), said where an agent
  # reads them, as `Options` checks them: `more` says whether there are others, read with `offset`.
  defp with_page(%{"properties" => %{"limit" => %{} = limit}} = schema, tool) do
    most = page_size(tool)

    put_in(
      schema,
      ["properties", "limit"],
      %{
        limit
        | "description" =>
            "The most records to answer, from 1 to #{most}; more says whether there are others (read them with offset)."
      }
      |> Map.merge(%{
        "minimum" => 1,
        "maximum" => most,
        "default" => page_default(tool)
      })
    )
  end

  defp with_page(schema, _tool), do: schema

  # Where a read goes on in a text its answer cut (`MishkaAutomation.Hub.AnswerSize`).
  defp with_text_from(schema, tool) do
    case text_option(tool) do
      [] ->
        schema

      [name] ->
        put_in(schema, ["properties", name], %{
          "type" => "integer",
          "minimum" => 0,
          "description" =>
            "Read on in a long text: answers each text longer than this from that letter on. An answer that cut a text says the number."
        })
    end
  end

  defp text_option(%__MODULE__{resource: resource, action: action}) do
    case Ash.Resource.Info.action(resource, action) do
      %{type: :read} -> ["text_from"]
      _changes -> []
    end
  end

  @doc """
  The most records one read of `tool` answers, the bound of its `limit`: the read's own
  `max_page_size`, or `MishkaAutomation.Hub.Call.limit/0` for a read that names none; a developer
  makes it smaller with `config :mishka_automation, :hub_page_size`, never bigger than the
  read's own. No query.

      config :mishka_automation, :hub_page_size, 50
  """
  @spec page_size(t()) :: pos_integer()
  def page_size(%__MODULE__{} = tool) do
    case {pagination(tool), Application.get_env(:mishka_automation, :hub_page_size)} do
      {%{max_page_size: most}, nil} when is_integer(most) -> most
      {%{max_page_size: most}, set} when is_integer(most) -> min(most, set)
      _none -> MishkaAutomation.Hub.Call.limit()
    end
  end

  @doc """
  How many records a read of `tool` answers when the call names no `limit`: the read's own
  `default_limit`, else 20, never more than `page_size/1`. No query.
  """
  @spec page_default(t()) :: pos_integer()
  def page_default(%__MODULE__{} = tool) do
    case pagination(tool) do
      %{default_limit: given} when is_integer(given) -> min(given, page_size(tool))
      _none -> min(20, page_size(tool))
    end
  end

  defp pagination(%__MODULE__{resource: resource, action: action}) do
    case Ash.Resource.Info.action(resource, action) do
      %{type: :read, pagination: %{} = pagination} -> pagination
      _none -> nil
    end
  end

  defp with_fields(schema, tool) do
    case field_names(tool) do
      [] ->
        schema

      names ->
        put_in(schema, ["properties", "fields"], fields_property(tool, names))
    end
  end

  @fields_said_text "The fields to answer, beside the id. Without it, every attribute; a calculation or a count is answered only when named here. A field you may not read is left out."

  @fields_listed_text "The fields to answer, beside the id: a list of this tool's own, or an object of lists by type for the related records of include too (describe_tool lists each type's). Without it, every attribute; a calculation or a count only when named."

  defp fields_property(tool, names) do
    listed = %{"type" => "string", "enum" => Enum.map(names, &Atom.to_string/1)}

    case Map.delete(field_types(tool), type_of(tool.resource)) do
      none when map_size(none) == 0 ->
        %{"type" => "array", "items" => listed, "description" => @fields_said_text}

      related ->
        %{
          "type" => ["array", "object"],
          "items" => listed,
          "properties" =>
            Map.new(
              [{type_of(tool.resource), names} | resource_names(related, mode(tool))],
              fn {type, names} ->
                {type,
                 %{
                   "type" => "array",
                   "items" => %{"type" => "string", "enum" => Enum.map(names, &Atom.to_string/1)}
                 }}
              end
            ),
          "additionalProperties" => false,
          "description" =>
            @fields_said_text <>
              " A list names this tool's own fields; an object names them by type, as JSON:API's fields[type], the related records' type of include too."
        }
    end
  end

  defp resource_names(types, mode),
    do: for({type, resource} <- types, do: {type, resource_fields(resource, mode)})

  defp with_include(schema, tool) do
    case include_names(tool) do
      [] ->
        schema

      names ->
        put_in(schema, ["properties", "include"], %{
          "type" => "array",
          "maxItems" => include_limits()[:paths],
          "items" => include_items(tool, names),
          "description" =>
            "Related records to answer with each record, as JSON:API's include: a relationship, or a path of them joined by a dot. At most #{include_limits()[:related]} related records each; a related record or field you may not read is left out."
        })
    end
  end

  # The paths listed, and for a resource that names none itself the shape of one that goes on.
  defp include_items(tool, names) do
    listed = %{"type" => "string", "enum" => names}

    case goes_on?(tool) do
      true -> %{"anyOf" => [listed, %{"type" => "string", "pattern" => "^[a-z_]+\\.[a-z_]+$"}]}
      false -> listed
    end
  end

  @doc """
  `schema/1` as a list of many tools carries it (`MishkaAutomation.Hub.Protocol.Full`): the types
  `fields` takes are named with no list of their fields, which `describe_tool` answers for the one
  tool an agent calls, so `include` never makes a list pages longer. No query.
  """
  @spec listed_schema(t()) :: map()
  def listed_schema(%__MODULE__{} = tool) do
    case schema(tool) do
      %{"properties" => %{"fields" => %{"properties" => %{} = types} = fields}} = schema ->
        short = %{
          fields
          | "properties" => Map.new(types, fn {type, _names} -> {type, %{"type" => "array"}} end),
            "description" => @fields_listed_text
        }

        put_in(schema, ["properties", "fields"], short)

      schema ->
        schema
    end
  end

  defp with_inputs_schema(schema, tool) do
    case {fields_option(tool), argued(tool)} do
      {[], _argued} ->
        schema

      {_fields, none} when map_size(none) == 0 ->
        schema

      {_fields, argued} ->
        put_in(schema, ["properties", "field_inputs"], %{
          "type" => "object",
          "additionalProperties" => false,
          "properties" =>
            Map.new(argued, fn {type, calculations} ->
              {type, calculations_schema(calculations)}
            end),
          "description" =>
            "The arguments of the calculations named in fields, by type then calculation, as JSON:API's field_inputs."
        })
    end
  end

  defp calculations_schema(calculations),
    do: %{
      "type" => "object",
      "additionalProperties" => false,
      "properties" =>
        Map.new(calculations, fn {name, arguments} ->
          {name,
           %{
             "type" => "object",
             "additionalProperties" => false,
             "properties" =>
               Map.new(arguments, fn argument ->
                 {Atom.to_string(argument.name), %{"description" => argument_type(argument.type)}}
               end),
             "required" =>
               for(
                 %{name: argument, allow_nil?: false, default: nil} <- arguments,
                 do: Atom.to_string(argument)
               )
           }}
        end)
    }

  defp argument_type({:array, type}), do: "a list of " <> argument_type(type)

  defp argument_type(type) when is_atom(type),
    do: type |> Module.split() |> List.last() |> Macro.underscore() |> String.replace("_", " ")

  defp argument_type(_type), do: "a value"

  defp without(schema, []), do: schema

  defp without(%{"properties" => %{"input" => %{} = input}} = schema, keys),
    do:
      put_in(
        schema,
        ["properties", "input"],
        input
        |> Map.update("properties", %{}, &Map.drop(&1, keys))
        |> Map.update("required", [], &(&1 -- keys))
      )

  defp without(schema, _keys), do: schema

  # What the action behind a read cannot answer is not offered. A read with a module of its own
  # (`manual`) passes a filter over in silence and is narrowed by its own inputs; rows that no
  # database holds are filtered and sorted in memory, but never counted.
  defp unanswered(%__MODULE__{resource: resource, action: name}) do
    case Ash.Resource.Info.action(resource, name) do
      %{type: :read, manual: {_module, _opts}} -> ~w(filter sort result_type)
      %{type: :read} -> if counted?(resource), do: [], else: ["result_type"]
      _no_read -> []
    end
  end

  defp counted?(resource),
    do: Ash.DataLayer.data_layer_can?(resource, {:query_aggregate, :count})

  defp with_site(schema, %__MODULE__{as_master: true}),
    do:
      put_in(schema, ["properties", "site"], %{
        "type" => "string",
        "description" =>
          "The site to act on, by its id or its host (masters only). Without it, the site of this address."
      })

  defp with_site(schema, _tool), do: schema

  defp ash_schema(tool) do
    case MishkaAutomation.Hub.Catalog.ash_schema(schema_key(tool)) do
      {:ok, schema} -> schema
      :error -> built(tool)
    end
  end

  defp built(tool) do
    tool
    |> ash_tool()
    |> QueryFields.offered()
    |> AshAi.Tools.parameter_schema(strict: false)
    |> with_operators(tool.resource)
  end

  # Ash AI names every operator any field takes, in one list, so an agent asked for `contains` on a
  # list of names and was refused. The list says the operators most fields take, then each other
  # group of fields with its own.
  defp with_operators(
         %{"properties" => %{"filter" => %{"description" => text}}} = schema,
         resource
       )
       when is_binary(text) do
    case schema |> query_fields("filter") |> operator_groups(resource) do
      [] ->
        schema

      [{most, _names} | others] ->
        said =
          Enum.map_join(
            [Enum.join(most, ", ") <> "." | Enum.map(others, &group_line(&1, most))],
            " ",
            & &1
          )

        put_in(
          schema,
          ["properties", "filter", "description"],
          String.replace(text, ~r/Operators: [^.]*\./, fn _list -> "Operators: " <> said end)
        )
    end
  end

  defp with_operators(schema, _resource), do: schema

  # `[{operators, fields}]`, the operators the most fields take first.
  defp operator_groups(names, resource) do
    names
    |> Enum.group_by(&operators(resource, &1))
    |> Map.delete([])
    |> Enum.sort_by(fn {_operators, names} -> -length(names) end)
  end

  defp group_line({operators, names}, most) do
    names = Enum.join(names, ", ")

    case most -- operators do
      [] -> "#{names} also take #{Enum.join(operators -- most, ", ")}."
      _fewer -> "#{names} take only #{Enum.join(operators, ", ")}."
    end
  end

  @doc """
  The operators a read's filter takes on the public field `name` of `resource`, in the order of the
  alphabet: a comparison for a number or a time, `contains` and the like for a text, and `has` (one
  value of it) for a list. `[]` for a field it does not have. No query.

      Tool.operators(MishkaAutomation.Workflow, "connections")
      #=> ["has", "is_nil"]
  """
  @spec operators(module(), String.t()) :: [String.t()]
  def operators(resource, name) do
    with %{} = field <-
           resource
           |> Ash.Resource.Info.public_fields()
           |> Enum.find(&(to_string(&1.name) == name)),
         %{properties: taken} <- AshAi.OpenApi.raw_filter_type(field, resource) do
      taken
      |> Map.keys()
      |> Enum.map(&to_string/1)
      |> List.delete("input")
      |> Kernel.++(list_operators(field))
      |> Enum.uniq()
      |> Enum.sort()
    else
      _none -> []
    end
  end

  # Ash AI leaves `has` out of what a list takes, and the filter takes it.
  defp list_operators(%{type: {:array, _type}}), do: ["has"]
  defp list_operators(_field), do: []

  @typedoc "What the Ash AI part of a tool's input schema is built from: its resource, action and `get_by`."
  @type schema_key() :: {module(), atom(), [atom()]}

  @doc "What the Ash AI part of `tool`'s input schema is built from (see `ash_schemas/1`). No query."
  @spec schema_key(t()) :: schema_key()
  def schema_key(%__MODULE__{resource: resource, action: action, get_by: get_by}),
    do: {resource, action, get_by}

  @doc """
  The Ash AI part of the input schema of each of `tools` (`AshAi.Tools.parameter_schema/2`), by
  `schema_key/1`: `{:ok, schema}`, or `{:error, reason}` when it did not build. Each is built in
  its own task under `tasks/0`, as many at once as the node has schedulers, and one that takes
  longer than `config :mishka_automation, :hub_schema_timeout` (2000 ms by default; a schema
  builds in about a millisecond) is killed (`{:error, :timeout}`), so one schema Ash AI cannot
  build, such as a read whose resource has a public `first` aggregate of another aggregate,
  never holds up the others. The catalogue builds them once with its tools
  (`MishkaAutomation.Hub.Catalog`). No query.
  """
  @spec ash_schemas([t()]) :: %{schema_key() => {:ok, map()} | {:error, term()}}
  def ash_schemas(tools) when is_list(tools) do
    unique = Enum.uniq_by(tools, &schema_key/1)

    @tasks
    |> Task.Supervisor.async_stream_nolink(
      unique,
      &built/1,
      timeout: Application.get_env(:mishka_automation, :hub_schema_timeout, 2_000),
      on_timeout: :kill_task,
      max_concurrency: System.schedulers_online()
    )
    |> Enum.zip_with(unique, fn
      {:ok, schema}, tool -> {schema_key(tool), {:ok, schema}}
      {:exit, reason}, tool -> {schema_key(tool), {:error, reason}}
    end)
    |> Map.new()
  end

  @doc """
  What to say beside the refusal of a `filter`: the operators each field it names with one it does
  not take does, or nil when every operator is taken. No query.

      Tool.takes_operators(tool, %{"field" => "connections", "operator" => "contains", "value" => "shop"})
      #=> "connections takes has, is_nil."
  """
  @spec takes_operators(t(), term()) :: String.t() | nil
  def takes_operators(%__MODULE__{resource: resource}, filter) when not is_nil(resource) do
    lines =
      for {name, operator} <- filter |> conditions() |> Enum.uniq(),
          [_one | _more] = taken <- [operators(resource, name)],
          operator not in taken,
          uniq: true,
          do:
            plain("default", gettext_noop("{$field} takes {$operators}."),
              field: name,
              operators: Enum.join(taken, ", ")
            )

    if lines != [], do: Enum.join(lines, " ")
  end

  def takes_operators(_tool, _filter), do: nil

  # The `{field, operator}` pairs of a filter: one condition, a group of them, or a list.
  defp conditions(%{"field" => name, "operator" => operator})
       when is_binary(name) and is_binary(operator),
       do: [{name, operator}]

  defp conditions(%{} = group),
    do: group |> Map.take(["and", "or"]) |> Map.values() |> Enum.flat_map(&conditions/1)

  defp conditions(list) when is_list(list), do: Enum.flat_map(list, &conditions/1)
  defp conditions(_other), do: []

  @doc "The task supervisor the input schemas of `ash_schemas/1` are built under."
  @spec tasks() :: module()
  def tasks, do: @tasks

  # The inputs `describe_tool` leaves out: what the tool fixes, and a master twin's site field.
  defp hidden(tool), do: Map.keys(fixed(tool)) ++ site_field(tool)

  defp site_field(tool) do
    with true <- twin?(tool),
         attribute when not is_nil(attribute) <-
           Ash.Resource.Info.multitenancy_attribute(tool.resource),
         true <- attribute in Ash.Resource.Info.action_inputs(tool.resource, tool.action) do
      [to_string(attribute)]
    else
      _not_filled -> []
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
      `limit` that is not a whole number from 1 to the read's `page_size/1`, an `offset` not one from 0 to
      #{10_000}, a `filter` that is not
      an object or a list, or is too big or deep) answers `{:invalid, kind, table}`
      (`MishkaAutomation.Hub.Error.refusal/2`), each error naming its option;
    * a `fields` that names anything but the tool's public fields (`field_names/1`), or, as an
      object by type, a type it does not answer (`field_types/1`) or a field that type does not
      have, answers `{:invalid, :value, table}`, code `unknown_field` on `fields`, the sentence
      naming what it does not take and the first #{@fields_said} names it does, so the agent
      fixes the call with no other `describe_tool`; a removal or a generic action takes no
      `fields`;
    * a `field_inputs` that names a type, a calculation or an argument the tool does not take
      answers code `unknown_field`, and a calculation `fields` names without an argument it
      needs answers `required`, naming `field_inputs.<type>.<calculation>.<argument>`;
    * an `include` that names a path `include_names/1` does not list answers code
      `unknown_include` with the paths it takes, and more paths than `include_limits/0`'s
      `paths` answers `too_long`.

  A tool of an outside server takes `args` as they came. No query.
  """
  @spec arranged(t(), map()) ::
          {:ok, map()}
          | {:unknown, [String.t()], [String.t()]}
          | {:beside, [String.t()]}
          | {:invalid, Strict.kind(), Error.t()}
  def arranged(%__MODULE__{server_id: server_id}, args) when is_binary(server_id),
    do: {:ok, args}

  def arranged(%__MODULE__{} = tool, args) do
    properties = tool |> ash_tool() |> AshAi.Tools.parameter_schema(strict: false)

    own =
      properties
      |> get_in(["properties", "input", "properties"])
      |> names()
      |> MapSet.difference(MapSet.new(site_field(tool)))

    options =
      properties["properties"]
      |> Map.drop(["input" | unanswered(tool)])
      |> names()
      |> MapSet.union(
        MapSet.new([
          "_meta",
          "site" | text_option(tool) ++ fields_option(tool) ++ include_option(tool)
        ])
      )

    arranged =
      case {args["input"], MapSet.member?(own, "input")} do
        {%{} = given, false} -> beside(given, Map.delete(args, "input"), own, options)
        {%{} = given, true} -> wrapped_or_flat(given, args, own, options)
        {_none, false} -> flattened(args, own, MapSet.put(options, "input"))
        {_none, true} -> flattened(args, own, options)
      end

    with {:ok, arranged} <- arranged,
         {:ok, arranged} <- paged(tool, arranged),
         {:ok, arranged} <- sorted(tool, arranged),
         {:ok, arranged} <- Options.check(arranged),
         {:ok, arranged} <- conditioned(tool, arranged),
         {:ok, arranged} <- queried(tool, arranged),
         {:ok, arranged} <- with_included(tool, arranged),
         {:ok, arranged} <- fielded(tool, arranged),
         do: with_inputs(tool, arranged)
  end

  defp sorted(tool, %{"sort" => sort} = arranged) when not is_nil(sort) do
    case QueryFields.sorted(sort) do
      {:ok, sorts} ->
        {:ok, Map.put(arranged, "sort", sorts)}

      :error ->
        field = first_field(tool, "sort")

        misshapen(
          "sort",
          gettext_noop("sort takes a list of fields, such as {$one} or {$short}."),
          one: JSON.encode!([%{field: field, direction: "desc"}]),
          short: JSON.encode!(["-" <> field])
        )
    end
  end

  defp sorted(_tool, arranged), do: {:ok, arranged}

  defp conditioned(tool, %{"filter" => filter} = arranged) when not is_nil(filter) do
    case QueryFields.conditions?(filter) do
      true ->
        {:ok, arranged}

      false ->
        misshapen(
          "filter",
          gettext_noop(
            "filter takes a list of conditions, each with a field, an operator and a value, such as {$one}."
          ),
          one: JSON.encode!([%{field: first_field(tool, "filter"), operator: "eq", value: "..."}])
        )
    end
  end

  defp conditioned(_tool, arranged), do: {:ok, arranged}

  defp misshapen(option, message, bindings),
    do:
      {:invalid, :value,
       Error.invalid("invalid_value", plain("default", message, bindings), [option])}

  defp first_field(tool, option),
    do: tool |> schema() |> query_fields(option) |> List.first("id")

  # A read's `filter`, `sort` and aggregate name only what its answer may hold
  # (`MishkaAutomation.Hub.QueryFields`).
  defp queried(%{get_by: []} = tool, arranged) do
    case QueryFields.hidden(tool.resource, arranged, mode(tool)) do
      nil ->
        {:ok, arranged}

      {option, name} ->
        said =
          plain(
            "default",
            gettext_noop("{$option} names {$unknown}, which this tool does not take."),
            option: option,
            unknown: Strict.name(name)
          )

        sentence = [said | List.wrap(takes(tool, option))] |> Enum.join(" ")
        {:invalid, :value, Error.invalid("unknown_field", sentence, [option])}
    end
  end

  defp queried(_tool, arranged), do: {:ok, arranged}

  # `field_inputs` names only calculations with arguments of the types the tool answers, and
  # only their arguments; each calculation `fields` names gets every argument it needs.
  defp with_inputs(tool, arranged) do
    case fields_option(tool) do
      [] ->
        {:ok, arranged}

      _fields ->
        argued = argued(tool, arranged["include"])
        inputs = arranged["field_inputs"] || %{}

        with :ok <- inputs_known(argued, inputs),
             :ok <- inputs_given(argued, named_by_type(tool, arranged["fields"]), inputs),
             do: {:ok, arranged}
    end
  end

  defp named_by_type(tool, fields) when is_list(fields), do: %{type_of(tool.resource) => fields}
  defp named_by_type(_tool, %{} = fields), do: fields
  defp named_by_type(_tool, _none), do: %{}

  defp inputs_known(argued, inputs), do: Enum.find_value(inputs, :ok, &type_known(argued, &1))

  defp type_known(argued, {type, %{} = given}) when is_map_key(argued, type),
    do: Enum.find_value(given, &input_known(type, argued[type], &1))

  defp type_known(argued, {type, _given}),
    do: inputs_refused("unknown_field", ["field_inputs", Strict.name(type)], argued)

  defp input_known(type, known, {name, given}) do
    case {known[name], given} do
      {nil, _given} ->
        inputs_refused("unknown_field", ["field_inputs", type, Strict.name(name)], nil)

      {arguments, %{} = given} ->
        argument_known(type, name, Enum.map(arguments, &Atom.to_string(&1.name)), given)

      {_arguments, _not_an_object} ->
        inputs_refused("invalid_value", ["field_inputs", type, name], nil)
    end
  end

  defp argument_known(type, name, taken, given) do
    case Enum.reject(Map.keys(given), &(&1 in taken)) do
      [] ->
        nil

      [unknown | _rest] ->
        inputs_refused("unknown_field", ["field_inputs", type, name, Strict.name(unknown)], nil)
    end
  end

  defp inputs_given(argued, named, inputs),
    do:
      Enum.find_value(argued, :ok, fn {type, calculations} ->
        Enum.find_value(calculations, &missing(type, &1, List.wrap(named[type]), inputs))
      end)

  defp missing(type, {name, arguments}, asked, inputs) do
    given = get_in(inputs, [type, name]) || %{}

    case needed(arguments, name in asked, given) do
      [] ->
        nil

      [argument | _rest] ->
        inputs_refused("required", ["field_inputs", type, name, argument], nil)
    end
  end

  defp needed(_arguments, false, _given), do: []

  defp needed(arguments, true, given),
    do:
      for(
        %{name: argument, allow_nil?: false, default: nil} <- arguments,
        not Map.has_key?(given, Atom.to_string(argument)),
        do: Atom.to_string(argument)
      )

  defp inputs_refused(code, [_field_inputs | path] = fields, argued),
    do: {:invalid, :value, Error.invalid(code, inputs_sentence(code, path, argued), fields)}

  defp inputs_sentence("required", [type, name, argument], _argued),
    do:
      plain(
        "default",
        gettext_noop("{$name} needs {$argument}: send it in field_inputs, as {$example}."),
        name: name,
        argument: argument,
        example: ~s({"#{type}": {"#{name}": {"#{argument}": …}}})
      )

  defp inputs_sentence(_code, path, argued),
    do:
      plain(
        "default",
        gettext_noop(
          "field_inputs names {$path}, which this tool does not take. It takes the arguments of {$calculations}."
        ),
        path: Enum.join(path, "."),
        calculations: argued_said(argued)
      )

  defp argued_said(nil), do: "the calculations describe_tool lists"

  defp argued_said(argued),
    do:
      Enum.map_join(argued, ", ", fn {type, calculations} ->
        Enum.map_join(Map.keys(calculations), ", ", &"#{type}.#{&1}")
      end)

  # A read's whole-number limit is from 1 to its page size, said with that range.
  defp paged(tool, %{"limit" => limit} = arranged) when is_integer(limit) do
    most = page_size(tool)

    case limit in 1..most//1 or not reads?(tool) do
      true ->
        {:ok, arranged}

      false ->
        {:invalid, :value,
         Error.invalid(
           "out_of_range",
           plain(
             "default",
             gettext_noop("{$key} must be a whole number from {$least} to {$most}."),
             key: "limit",
             least: "1",
             most: Integer.to_string(most)
           ),
           ["limit"]
         )}
    end
  end

  defp paged(_tool, arranged), do: {:ok, arranged}

  defp reads?(%__MODULE__{resource: resource, action: action}),
    do: match?(%{type: :read}, Ash.Resource.Info.action(resource, action))

  defp include_option(tool) do
    case include_names(tool) do
      [] -> []
      _names -> ["include"]
    end
  end

  defp with_included(_tool, %{"include" => nil} = arranged),
    do: {:ok, Map.delete(arranged, "include")}

  defp with_included(tool, %{"include" => include} = arranged) do
    most = include_limits()[:paths]
    asked = Enum.uniq(include)

    case {Enum.reject(asked, &path_of(tool, &1)), length(asked)} do
      {[], count} when count <= most ->
        {:ok, Map.put(arranged, "include", asked)}

      {[], _count} ->
        {:invalid, :long,
         Error.invalid(
           "too_long",
           plain(
             "default",
             gettext_noop("{$key} names at most {$most} paths in one call."),
             key: "include",
             most: Integer.to_string(most)
           ),
           ["include"]
         )}

      {unknown, _count} ->
        {:invalid, :value,
         Error.invalid("unknown_include", unknown_includes(tool, unknown), ["include"])}
    end
  end

  defp with_included(_tool, arranged), do: {:ok, arranged}

  defp unknown_includes(tool, [first | _rest] = unknown) do
    {rest, bindings} = tool |> includes_near(first) |> cut()

    plain(
      "default",
      unknown_includes_line(rest),
      [{:unknown, unknown |> Enum.map(&field_word/1) |> Strict.names()} | bindings]
    )
  end

  # What to name beside an unknown path: where its first step can go on when it takes one, else
  # the tool's own list.
  defp includes_near(tool, unknown) do
    with true <- is_binary(unknown) and goes_on?(tool),
         [step, _wrong] <- String.split(unknown, ".", parts: 2),
         [name] <- path_of(tool, step),
         [_one | _more] = next <- tool.resource |> destination([name]) |> steps(mode(tool)) do
      Enum.map(next, &"#{step}.#{&1.name}")
    else
      _own -> include_names(tool)
    end
  end

  defp unknown_includes_line([]),
    do:
      gettext_noop(
        "include names {$unknown}, which this tool does not include. It includes {$fields}."
      )

  defp unknown_includes_line(_rest),
    do:
      gettext_noop(
        "include names {$unknown}, which this tool does not include. It includes {$fields} and {$more} more, which describe_tool lists."
      )

  defp fields_option(tool) do
    case field_names(tool) do
      [] -> []
      _names -> ["fields" | inputs_option(tool)]
    end
  end

  defp inputs_option(tool) do
    case argued(tool) do
      none when map_size(none) == 0 -> []
      _calculations -> ["field_inputs"]
    end
  end

  # The calculations with arguments of each type `tool` answers, by type then name.
  defp argued(tool, include \\ nil) do
    for {type, resource} <- field_types(tool, include),
        calculations = argued_calculations(resource),
        calculations != %{},
        into: %{},
        do: {type, calculations}
  end

  defp argued_calculations(resource),
    do:
      for(
        %{sensitive?: false, name: name, arguments: [_ | _] = arguments} <-
          Ash.Resource.Info.public_calculations(resource),
        into: %{},
        do: {Atom.to_string(name), arguments}
      )

  defp fielded(_tool, %{"fields" => nil} = arranged), do: {:ok, Map.delete(arranged, "fields")}

  defp fielded(tool, %{"fields" => fields} = arranged) when is_list(fields) do
    allowed = tool |> field_names() |> Enum.map(&Atom.to_string/1)

    case Enum.reject(fields, &(is_binary(&1) and &1 in allowed)) do
      [] ->
        {:ok, Map.put(arranged, "fields", Enum.uniq(fields))}

      unknown ->
        {:invalid, :value,
         Error.invalid("unknown_field", unknown_fields(unknown, allowed), ["fields"])}
    end
  end

  defp fielded(tool, %{"fields" => %{} = fields} = arranged) do
    types = field_types(tool, arranged["include"])

    fields
    |> Enum.reduce_while({:ok, %{}}, fn {type, names}, {:ok, taken} ->
      case typed({types, mode(tool)}, type, names) do
        {:ok, names} -> {:cont, {:ok, Map.put(taken, type, names)}}
        refused -> {:halt, refused}
      end
    end)
    |> case do
      {:ok, taken} -> {:ok, Map.put(arranged, "fields", taken)}
      refused -> refused
    end
  end

  defp fielded(_tool, arranged), do: {:ok, arranged}

  # One type of a `fields` map: a type the tool answers, with a list of its fields.
  defp typed({types, mode}, type, names) when is_list(names) do
    case Map.fetch(types, type) do
      {:ok, resource} ->
        allowed = resource |> resource_fields(mode) |> Enum.map(&Atom.to_string/1)

        case Enum.reject(names, &(is_binary(&1) and &1 in allowed)) do
          [] ->
            {:ok, Enum.uniq(names)}

          unknown ->
            {:invalid, :value,
             Error.invalid("unknown_field", unknown_fields(unknown, allowed), ["fields", type])}
        end

      :error ->
        unknown_type(types, type)
    end
  end

  defp typed({types, _mode}, type, _names) when is_map_key(types, type),
    do:
      {:invalid, :value,
       Error.invalid(
         "invalid_value",
         plain(
           "default",
           gettext_noop("fields names the fields of {$type} as a list of names."),
           type: Strict.name(type)
         ),
         ["fields", type]
       )}

  defp typed({types, _mode}, type, _names), do: unknown_type(types, type)

  defp unknown_type(types, type),
    do:
      {:invalid, :value,
       Error.invalid(
         "unknown_field",
         plain(
           "default",
           gettext_noop(
             "fields names the type {$type}, which this tool does not answer. It answers {$types}."
           ),
           type: field_word(type),
           types: types |> Map.keys() |> Enum.sort() |> Enum.join(", ")
         ),
         ["fields"]
       )}

  defp unknown_fields(unknown, allowed) do
    {rest, bindings} = cut(allowed)

    plain(
      "default",
      unknown_fields_line(rest),
      [{:unknown, unknown |> Enum.map(&field_word/1) |> Strict.names()} | bindings]
    )
  end

  defp unknown_fields_line([]),
    do:
      gettext_noop(
        "fields names {$unknown}, which this tool does not answer. It answers {$fields}."
      )

  defp unknown_fields_line(_rest),
    do:
      gettext_noop(
        "fields names {$unknown}, which this tool does not answer. It answers {$fields} and {$more} more, which describe_tool lists."
      )

  @doc """
  The sentence that names the fields a read takes in `option` (`"filter"` or `"sort"`), the first
  #{@fields_said} of them as `describe_tool` lists them, said beside Ash's own when a call named
  one it does not take; nil when the tool lists none. No query.

      Tool.takes(tool, "sort")
      #=> "sort takes id, title, inserted_at."
  """
  @spec takes(t(), String.t()) :: String.t() | nil
  def takes(%__MODULE__{} = tool, option) do
    case tool |> schema() |> query_fields(option) do
      [] ->
        nil

      names ->
        {rest, bindings} = cut(names)
        plain("default", takes_line(rest), [{:option, option} | bindings])
    end
  end

  defp query_fields(schema, "sort"),
    do: List.wrap(get_in(schema, ["properties", "sort", "items", "properties", "field", "enum"]))

  defp query_fields(%{"properties" => %{"filter" => %{"description" => text}}}, "filter") do
    case Regex.run(~r/Fields: ([^.]+)\./, text) do
      [_all, names] -> String.split(names, ", ")
      nil -> []
    end
  end

  defp query_fields(_schema, _option), do: []

  defp takes_line([]), do: gettext_noop("{$option} takes {$fields}.")

  defp takes_line(_rest),
    do: gettext_noop("{$option} takes {$fields} and {$more} more, which describe_tool lists.")

  defp cut(names) do
    {shown, rest} = Enum.split(names, @fields_said)
    {rest, fields: Enum.join(shown, ", "), more: Integer.to_string(length(rest))}
  end

  defp field_word(name) when is_binary(name), do: name
  defp field_word(_not_a_name), do: "a value that is not a name"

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

  @doc """
  The arranged `args` with an empty object an input of `tool` takes a list for as an empty list: a
  Lua script writes `{}` for both.
  """
  @spec listed(t(), map()) :: map()
  def listed(%__MODULE__{resource: resource} = tool, %{"input" => input} = args)
      when not is_nil(resource) and is_map(input) do
    case for {name, value} when value == %{} <- input, do: name do
      [] ->
        args

      empty ->
        action = Ash.Resource.Info.action(resource, tool.action)

        lists =
          for %{name: name, type: {:array, _type}} <-
                action.arguments ++ Ash.Resource.Info.attributes(resource),
              do: to_string(name)

        emptied = Map.new(Enum.filter(empty, &(&1 in lists)), &{&1, []})
        %{args | "input" => Map.merge(input, emptied)}
    end
  end

  def listed(_tool, args), do: args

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
