# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Tools do
  @moduledoc """
  The tools of the Library (#35, #64): what an AI step or a bot may call. They are not a list kept
  here: each is an operation an installed extension declares on the core's `agent:operations`
  event (`MishkaCmsCore.Agent.Operation.all/0`), an Ash action of one of its resources with the
  permissions that read its receipts, so installing or stopping an extension adds or takes away
  its tools at once. Nothing is cached.

  What a tool is follows from its operation and its action, never from a typed list:

    * `name`, the operation's name (`"blog:blog_post:publish"`), and `source`, the OTP
      application of its resource, as its title ("Mishka Blog"), and `server_id`, the outside
      server a tool of one comes from (`MishkaAutomation.Hub.Servers.library/1`), nil otherwise,
      with its `claim`, what the server says about it and whether a person confirmed that it only
      reads (`MishkaAutomation.Hub.Servers.ReadClaim`), and, for one tool read by its name
      (`of/2`), the `mark` a confirmation is kept with and, while its server does not answer,
      `down` (`%{server:, since:}`);
    * `risk`, its class (#201): `:read` for a read action (or a generic action named `read_…`
      or `list_…`); for a removal, `:change` when its resource archives (`AshArchival`) and has
      an `unarchive` action, which is its `undo`, `:person` ("Always a person") for
      `permanent_destroy`, and `:permanent` for any other; `:outside` for one that makes
      something public (its name says publish or schedule); else `:change` when an operation
      takes it back (`undo`) and `:permanent` when none does, so the risk class never says
      "Change it can undo" beside "Can be undone: No"; a `:person` tool is `locked?`: it stays
      with a person at every level;
    * `risk_class`: the key of its `MishkaAutomation.RiskClass`, or nil: the class that claims it
      (a tool that deletes is `delete`), then what the plugins of `"automation:tool_risks"`
      answer, handed `%{risks: %{tool_name => key | nil}}` with every tool in it. A plugin names
      the class of its own tools there; a key no risk class has is dropped:

          defmodule MyExtension.Automation.ToolRisks do
            use MishkaInstaller.Event.Hook, event: "automation:tool_risks", initial: %{priority: 50}

            @impl true
            def call(%{risks: risks} = data),
              do: {:reply, %{data | risks: Map.put(risks, "shop:order:refund", "payments")}}
          end
    * `default`, what it may do alone unless a site says otherwise: `:alone` for a read or a
      change, `:ask` for an outside action or a permanent change, `:never` for a locked one;
    * `takes`, the inputs of its action (what it accepts and its public arguments), and
      `gives`, what comes back;
    * `undo`, the operation of the same resource that takes it back, when there is one: its
      opposite action (`unpublish` for `publish`...), else the `undo` operation of the same stem
      (`builder:document:undo` takes back `builder:document:apply`);
    * `needs`, the permissions it needs, and `checks`, the stages that must pass for its receipt
      to say it worked;
    * `rule` and `rule_when`, the rule its extension declared for a derived tool (`:ask`,
      `:person`, `:never`, or nil; ADR 0026) and the input it is about (nil for every call),
      copied from the hub's tool so the Library counts what a site offers as the hub does
      (`MishkaAutomation.Hub.Rules`).

  A name no extension declares is still a tool (`of/1`), `missing?: true`, so a link to it never
  breaks.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Resource.Info
  alias MishkaAutomation.{Events, RiskClass, Triggers}
  alias MishkaAutomation.Hub.{Catalog, Servers}
  alias MishkaAutomation.Hub.Page.ToolInputs
  alias MishkaAutomation.Hub.Tool, as: HubTool
  alias MishkaCmsCore.Agent.Operation

  @enforce_keys [:name]
  defstruct [
    :name,
    :resource,
    :action,
    :summary,
    :source,
    :app,
    :risk,
    :default,
    :gives,
    :undo,
    :risk_class,
    :server_id,
    :claim,
    :mark,
    :down,
    :rule,
    :rule_when,
    missing?: false,
    locked?: false,
    takes: [],
    needs: [],
    checks: []
  ]

  @typedoc "One tool."
  @type t :: %__MODULE__{}

  @opposites %{
    publish: [:unpublish],
    unpublish: [:publish],
    schedule: [:unpublish],
    create: [:destroy],
    destroy: [:unarchive],
    unarchive: [:destroy],
    update: [:restore_version]
  }

  @doc """
  Every tool the installed extensions declare, by source then name, those whose resource or action
  is missing among them. The Library lists only those that can be called
  (`MishkaAutomation.Hub.Catalog.library/1`).
  """
  @spec all() :: [t()]
  def all, do: Operation.all() |> from() |> Enum.sort_by(&{&1.source, &1.name})

  @doc """
  The tools of `operations`, in their order: what each is follows from its operation and its
  action as for `all/0`, and an undo is looked for among `operations`. The MCP hub builds the
  tools a `"hub:tools"` plugin declares this way (`MishkaAutomation.Hub.Catalog`).
  """
  @spec from([Operation.t()]) :: [t()]
  def from(operations) do
    names = MapSet.new(operations, & &1.name)

    operations
    |> Enum.map(&tool(&1, names))
    |> classed()
  end

  @doc """
  Every tool of `site_id`: `all/0` and the tools of the site's outside servers
  (`MishkaAutomation.Hub.Servers.library/1`, one query), each server its own source. For All
  sites (nil) it is `all/0`.
  """
  @spec all(String.t() | nil) :: [t()]
  def all(nil), do: all()

  def all(site_id),
    do:
      (all() ++ Servers.library(site_id))
      |> Enum.sort_by(&{&1.source, &1.name})

  @doc """
  The tool named `name` on `site_id`: a tool of an outside server (`outside:<prefix>:<tool>`) is
  read from the site's servers (one query), any other is `of/1`; a name no server or extension
  has is a missing one.
  """
  @spec of(String.t(), String.t() | nil) :: t()
  def of("outside:" <> _rest = name, site_id) do
    case Servers.library_tool(site_id, name) do
      %__MODULE__{} = tool -> tool
      nil -> %__MODULE__{name: name, missing?: true, summary: missing_summary()}
    end
  end

  def of(name, _site_id), do: of(name)

  @doc "What a step reads of each record a tool that reads hands on; none for any other tool."
  @spec records_hold(t()) :: [String.t()]
  def records_hold(%{risk: :read, resource: resource})
      when is_atom(resource) and resource != nil,
      do: if(Info.resource?(resource), do: Triggers.Events.names(resource), else: [])

  def records_hold(_changes_or_outside), do: []

  @doc """
  The inputs the tool named `name` refuses a call without, as `describe_tool` lists them
  (`MishkaAutomation.Hub.Tool.needed/1`): the record's `id` first, then its own. None for a tool
  nobody has. A tool of an outside server reads `site_id`'s servers (one query), any other none.
  """
  @spec needed(String.t(), String.t() | nil) :: [String.t()]
  def needed(name, site_id) do
    case name |> hub_tools(site_id) |> Enum.find(&(&1.name == name)) do
      nil -> []
      tool -> HubTool.needed(tool)
    end
  end

  @doc """
  What a call of `tool` takes, as its Try it asks for it (`MishkaAutomation.Hub.Page.ToolInputs.of/1`): the
  record's `id` with the rest, the needed ones first. A tool the hub does not offer says what its action
  declares (`takes`). A tool of an outside server has read it already.
  """
  @spec inputs(t()) :: [%{name: String.t(), needed?: boolean()}]
  def inputs(%__MODULE__{name: "outside:" <> _rest, takes: takes}), do: takes

  def inputs(%__MODULE__{name: name, takes: takes}) do
    case Enum.find(Catalog.tools(), &(&1.name == name)) do
      nil -> takes
      tool -> for input <- ToolInputs.of(tool), do: Map.take(input, [:name, :needed?])
    end
  end

  defp hub_tools("outside:" <> _rest, site_id),
    do: Servers.site_tools(site_id)

  defp hub_tools(_name, _site_id), do: Catalog.tools()

  @doc """
  The tool named `name` as the Library lists it (`MishkaAutomation.Hub.Catalog.listed/1`), with the
  rule its extension declared for the action, a tool only the MCP hub's plugins declare among them;
  an operation nobody can call, as it is declared; or a missing one built from the name.
  """
  @spec of(String.t()) :: t()
  def of(name) when is_binary(name) do
    Catalog.listed(name) || uncallable(name) ||
      %__MODULE__{name: name, missing?: true, summary: missing_summary()}
  end

  defp uncallable(name) do
    operations = Operation.all()

    case Enum.find(operations, &(&1.name == name)) do
      nil ->
        nil

      operation ->
        operation |> tool(MapSet.new(operations, & &1.name)) |> List.wrap() |> classed() |> hd()
    end
  end

  @doc "The sources of `tools`, each with how many tools it brings, in order: `[{source, count}]`."
  @spec sources([t()]) :: [{String.t(), pos_integer()}]
  def sources(tools) do
    tools
    |> Enum.frequencies_by(& &1.source)
    |> Enum.sort()
  end

  defp tool(%Operation{} = operation, names) do
    action = action(operation.resource, operation.action)
    undo = undo(operation, names, archives?(operation.resource))
    risk = action |> risk(operation.action, operation.resource) |> undoable(undo)
    app = app(operation.resource)

    %__MODULE__{
      name: operation.name,
      resource: operation.resource,
      action: operation.action,
      summary: operation.description || sentence(operation),
      app: app,
      source: source(app),
      risk: risk,
      locked?: risk == :person,
      default: default(risk),
      takes: takes(operation.resource, action),
      gives: gives(operation.resource, action),
      undo: undo,
      needs: operation.visibility,
      checks: Enum.map(operation.required, &to_string/1)
    }
  end

  # Each tool's risk class: the class that claims it, then what the plugins answer, in one call.
  defp classed(tools) do
    classes = RiskClass.ordered()
    defaults = Map.new(tools, &{&1.name, RiskClass.classify(%{tool: &1}, classes)})
    known = MapSet.new(classes, &MishkaAutomation.Plugins.key/1)

    risks =
      case MishkaInstaller.Event.Hook.call(Events.tool_risks(), %{risks: defaults}) do
        %{risks: %{} = risks} -> risks
        _other -> defaults
      end

    Enum.map(tools, fn tool ->
      class = Map.get(risks, tool.name)
      %{tool | risk_class: (MapSet.member?(known, class) && class) || defaults[tool.name]}
    end)
  end

  defp action(nil, _name), do: nil
  defp action(_resource, nil), do: nil
  defp action(resource, name), do: Info.action(resource, name)

  defp risk(%{type: :read}, _name, _resource), do: :read
  defp risk(%{type: :destroy}, :permanent_destroy, _resource), do: :person

  defp risk(%{type: :destroy}, _name, resource),
    do: if(archives?(resource), do: :change, else: :permanent)

  defp risk(%{type: :action}, name, resource) when is_atom(name) and not is_nil(name) do
    case Atom.to_string(name) do
      "read_" <> _rest -> :read
      "list_" <> _rest -> :read
      _other -> risk(nil, name, resource)
    end
  end

  defp risk(_action, name, _resource) when is_atom(name) and not is_nil(name) do
    text = Atom.to_string(name)

    cond do
      String.contains?(text, "permanent_destroy") ->
        :person

      String.contains?(text, ["destroy", "delete"]) ->
        :permanent

      String.contains?(text, ["publish", "schedule"]) and not String.starts_with?(text, "un") ->
        :outside

      true ->
        :change
    end
  end

  defp risk(_action, _name, _resource), do: :change

  # A resource whose removal is an archive a person can take back: AshArchival, and an
  # `unarchive` action.
  defp archives?(resource) when is_atom(resource) and not is_nil(resource),
    do:
      Info.resource?(resource) and
        AshArchival.Resource in Spark.extensions(resource) and
        not is_nil(Info.action(resource, :unarchive))

  defp archives?(_resource), do: false

  defp undoable(:change, nil), do: :permanent
  defp undoable(risk, _undo), do: risk

  defp default(:read), do: :alone
  defp default(:change), do: :alone
  defp default(:outside), do: :ask
  defp default(:permanent), do: :ask
  defp default(:person), do: :never

  defp app(nil), do: nil

  defp app(resource),
    do:
      Spark.Dsl.Extension.get_persisted(resource, :otp_app) ||
        Application.get_application(resource)

  defp source(nil), do: gettext("Mishka CMS")
  defp source(:mishka_cms_core), do: gettext("Mishka CMS")

  defp source(app),
    do: app |> Atom.to_string() |> String.split("_") |> Enum.map_join(" ", &title/1)

  defp title("cms"), do: "CMS"
  defp title(word), do: String.capitalize(word)

  defp sentence(%Operation{resource: nil, name: name}), do: name

  defp sentence(%Operation{resource: resource, action: action}) do
    thing = thing(resource)

    case action && Atom.to_string(action) do
      nil -> thing
      text -> String.capitalize(String.replace(text, "_", " ")) <> " " <> article(thing)
    end
  end

  # The action names that read as a verb before their thing ("publish a blog post"). An action may as
  # well be named after what it lists or answers (`published`, `stats`), so any other name is quoted.
  @verbs ~w(
    activate add apply approve archive assign build cancel change check clone compile copy count
    create deactivate decide delete deliver destroy detach disable disconnect discard duplicate edit
    enable erase expand export find flag fork get import install invite list move open pause pick pin
    preview publish purge put read refund register remove rename repair reply reset restart restore
    resume revoke run save schedule search send set settle start stop sync tidy unarchive undo
    uninstall unpin unpublish unregister update upgrade upload
  )

  @doc """
  The name a person reads for the tool `name`, on a card: what its action does to its `resource`
  for a tool of an Ash action, else its own words. Never the id.

      iex> MishkaAutomation.Tools.readable("blog:blog_post:publish", nil)
      "Publish a blog post"

      iex> MishkaAutomation.Tools.readable("automation:usage:read_mine", nil)
      "Read mine: usage"

      iex> MishkaAutomation.Tools.readable("knowledge.save", nil)
      "Knowledge: save"

      iex> MishkaAutomation.Tools.readable("outside:shop:createorder", MishkaAutomation.HubServer)
      "Createorder: shop"
  """
  @spec readable(String.t(), module() | nil) :: String.t()
  def readable("outside:" <> _tool = name, resource) when not is_nil(resource),
    do: readable(name, nil)

  def readable(name, resource) do
    case String.split(name, ":") do
      [_app, thing, action] ->
        of_action(
          spaced(action),
          (resource && thing(resource)) || spaced(thing),
          action in @verbs
        )

      _own ->
        name |> String.split([":", "."]) |> Enum.map(&spaced/1) |> own_words()
    end
  end

  @doc """
  The one name every page, message and bell says for the tool `name` (`readable/2`, with the tool's own
  resource); a name nothing installed has stays as it is. No query. The id stands beside it only on the
  tool's own page and in the Library's list.
  """
  @spec name_of(String.t()) :: String.t()
  def name_of("outside:" <> _rest = name), do: readable(name, nil)

  def name_of(name) when is_binary(name) do
    case of(name) do
      %{missing?: true} -> name
      %{resource: resource} -> readable(name, resource)
    end
  end

  def name_of(_none), do: ""

  @doc """
  What the tool `name` does to its `resource`, inside a sentence: `{:does, "create a blog post"}` for
  an action whose name is one verb, else `{:named, readable}`, its readable name (`readable/2`): one of
  more words, or one named after what it lists or answers ("Published: blog post").

      iex> MishkaAutomation.Tools.act("blog:blog_post:publish", nil)
      {:does, "publish a blog post"}

      iex> MishkaAutomation.Tools.act("blog:blog_post:published", nil)
      {:named, "Published: blog post"}

      iex> MishkaAutomation.Tools.act("knowledge.save", nil)
      {:named, "Knowledge: save"}
  """
  @spec act(String.t(), module() | nil) :: {:does | :named, String.t()}
  def act(name, resource) do
    readable = readable(name, resource)

    with [_app, _thing, action] <- String.split(name, ":"),
         verb = spaced(action),
         true <- action in @verbs do
      {:does, String.replace_prefix(readable, String.capitalize(verb), verb)}
    else
      _more_than_a_verb -> {:named, readable}
    end
  end

  defp of_action(verb, thing, true), do: String.capitalize(verb) <> " " <> article(thing)
  defp of_action(words, thing, false), do: String.capitalize(words) <> ": " <> thing

  defp own_words([one]), do: String.capitalize(one)

  defp own_words(words) do
    {group, [last]} = Enum.split(words, -1)
    String.capitalize(Enum.join(group, " ")) <> ": " <> last
  end

  defp spaced(word), do: word |> String.replace(["_", "-"], " ") |> String.trim()

  defp thing(resource) do
    resource
    |> Module.split()
    |> List.last()
    |> Macro.underscore()
    |> String.replace("_", " ")
  end

  defp article(<<first::binary-size(1), _rest::binary>> = thing) when first in ~w(a e i o),
    do: plain("default", gettext_noop("an {$thing}"), thing: thing)

  defp article(thing), do: plain("default", gettext_noop("a {$thing}"), thing: thing)

  defp takes(_resource, nil), do: []

  defp takes(resource, action) do
    accepted =
      for name <- Map.get(action, :accept, []) || [],
          attribute = Info.attribute(resource, name),
          attribute && attribute.public?,
          do: %{
            name: to_string(name),
            needed?: !attribute.allow_nil? and is_nil(attribute.default)
          }

    arguments =
      for argument <- Map.get(action, :arguments, []) || [],
          argument.public?,
          do: %{name: to_string(argument.name), needed?: !argument.allow_nil?}

    accepted ++ arguments
  end

  defp gives(_resource, nil), do: nil

  defp gives(resource, %{type: :read}),
    do: plain("default", gettext_noop("the {$thing} rows it may read"), thing: thing(resource))

  defp gives(resource, %{type: :destroy}),
    do: plain("default", gettext_noop("the {$thing} as it was"), thing: thing(resource))

  defp gives(resource, _action),
    do: plain("default", gettext_noop("the {$thing} as it is now"), thing: thing(resource))

  defp undo(%Operation{name: name, action: action} = operation, names, archives?)
       when is_atom(action) do
    stem = name |> String.split(":") |> Enum.drop(-1) |> Enum.join(":")

    opposite =
      @opposites
      |> Map.get(action, [])
      |> Enum.map(&"#{stem}:#{&1}")
      |> Enum.find(&MapSet.member?(names, &1))

    opposite || archived(operation, stem, archives?) || own_undo(name, "#{stem}:undo", names)
  end

  defp undo(_operation, _names, _archives?), do: nil

  # A removal of a resource that archives is taken back by its `unarchive`, a tool or not.
  defp archived(%Operation{resource: resource, action: action}, stem, true) do
    case Info.action(resource, action) do
      %{type: :destroy, name: name} when name != :permanent_destroy -> "#{stem}:unarchive"
      _other -> nil
    end
  end

  defp archived(_operation, _stem, false), do: nil

  defp own_undo(name, name, _names), do: nil
  defp own_undo(_name, undo, names), do: if(MapSet.member?(names, undo), do: undo)

  defp missing_summary,
    do:
      gettext("No installed extension brings this tool. It is not in the list of this site yet.")

  @effects %{read: :none, change: :undoable, outside: :outside, permanent: :permanent}

  @doc """
  What `tool` does, as a step type's `:effect` says it: `:none` for one that only reads, and
  `:permanent` for one always kept for a person.
  """
  @spec effect(t() | HubTool.t()) :: :none | :undoable | :outside | :permanent
  def effect(%{risk: risk}), do: Map.get(@effects, risk, :permanent)

  @doc "The risk class of a tool in words, as the Library's pill says it."
  @spec risk_label(atom() | nil) :: String.t()
  def risk_label(:read), do: gettext("Read")
  def risk_label(:change), do: gettext("Change")
  def risk_label(:outside), do: gettext("Outside")
  def risk_label(:permanent), do: gettext("Permanent")
  def risk_label(:person), do: gettext("Always a person")
  def risk_label(_risk), do: gettext("Unknown")

  @doc "The risk class of a tool by its full name, as a tool's own page says it."
  @spec risk_name(atom()) :: String.t()
  def risk_name(:change), do: gettext("Change it can undo")
  def risk_name(:outside), do: gettext("Outside action")
  def risk_name(:permanent), do: gettext("Permanent change")
  def risk_name(risk), do: risk_label(risk)

  @doc """
  The permissions a tool asks for (`needs`, any one of them is enough) in words, for a person: each
  area once, the dashboard's and the API's being one. An area of Automation has its own words,
  another extension's is read from the permission's name.

      iex> hub = "automation:hub:keys"
      iex> MishkaAutomation.Tools.needs_words(["admin:dashboard:" <> hub, "admin:api:" <> hub])
      "MCP access keys"
      iex> MishkaAutomation.Tools.needs_words(["admin:dashboard:blog:blog_post"])
      "blog, blog post"
  """
  @spec needs_words([String.t()]) :: String.t()
  def needs_words(needs), do: needs |> needs_named() |> Enum.map_join(" / ", &elem(&1, 0))

  @doc """
  The permissions a tool asks for as `needs_words/1` names them, each area with its own permissions
  (the dashboard's and the API's), in their order.

      iex> hub = "automation:hub:keys"
      iex> MishkaAutomation.Tools.needs_named(["admin:dashboard:" <> hub, "admin:api:" <> hub])
      [{"MCP access keys", ["admin:dashboard:automation:hub:keys", "admin:api:automation:hub:keys"]}]
  """
  @spec needs_named([String.t()]) :: [{String.t(), [String.t()]}]
  def needs_named(needs) do
    by = Enum.group_by(needs, &area_words/1)
    needs |> Enum.map(&area_words/1) |> Enum.uniq() |> Enum.map(&{&1, by[&1]})
  end

  @doc """
  The name of an input as a person reads it; its own name is what a call sends.

      iex> MishkaAutomation.Tools.input_words("blog_post_id")
      "Blog post ID"
  """
  @spec input_words(String.t()) :: String.t()
  def input_words(name) do
    name
    |> spaced()
    |> String.replace(~r/\bids?\b/, &if(&1 == "id", do: "ID", else: "IDs"))
    |> String.replace(~r/^\p{Ll}/u, &String.upcase/1)
  end

  defp area_words(name) do
    case String.split(name, ":", trim: true) do
      ["admin", surface | [_ | _] = area] when surface in ["dashboard", "api"] -> area_name(area)
      _another -> name
    end
  end

  defp area_name(["automation"]), do: gettext("Open Automation")
  defp area_name(["automation", "*"]), do: gettext("All of Automation")
  defp area_name(["automation", "workflow"]), do: gettext("Workflows")
  defp area_name(["automation", "run"]), do: gettext("Runs")
  defp area_name(["automation", "decision"]), do: gettext("Decisions")
  defp area_name(["automation", "template"]), do: gettext("Templates")
  defp area_name(["automation", "library"]), do: gettext("Library")
  defp area_name(["automation", "project"]), do: gettext("Projects")
  defp area_name(["automation", "settings"]), do: gettext("Automation settings")
  defp area_name(["automation", "hub"]), do: gettext("MCP hub")
  defp area_name(["automation", "hub", "keys"]), do: gettext("MCP access keys")
  defp area_name(["automation", "hub", "manage"]), do: gettext("Manage the MCP hub")
  defp area_name(["automation", "knowledge"]), do: gettext("Knowledge")
  defp area_name(["automation", "knowledge", "write"]), do: gettext("Write notes in Knowledge")
  defp area_name(["automation", "knowledge", "memory"]), do: gettext("Manage memories")
  defp area_name(["automation", "knowledge", "share"]), do: gettext("Approve and share notes")
  defp area_name(["automation", "script"]), do: gettext("Write scripts")
  defp area_name(["automation", "evals"]), do: gettext("Evals")
  defp area_name(["automation", "evals", "write"]), do: gettext("Change and run evals")
  defp area_name(["automation", "checks"]), do: gettext("Checks and learning")
  defp area_name(["automation", "bots"]), do: gettext("Bots")
  defp area_name(["automation", "bots", "write"]), do: gettext("Manage bots")
  defp area_name(["automation", "channels"]), do: gettext("Channels")
  defp area_name(["automation", "channels", "write"]), do: gettext("Manage channels")
  defp area_name(["automation", "agents"]), do: gettext("Coding agents")
  defp area_name(["automation", "agents", "write"]), do: gettext("Manage coding agents")

  defp area_name(area) do
    area
    |> Enum.reject(&(&1 == "*"))
    |> Enum.map_join(", ", &String.replace(&1, "_", " "))
  end

  @doc "What a tool may do by default, in words."
  @spec default_label(atom()) :: String.t()
  def default_label(:alone), do: gettext("Runs alone")
  def default_label(:ask), do: gettext("Asks first")
  def default_label(:never), do: gettext("Never")
end
