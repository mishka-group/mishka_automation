# Extending the MCP hub

The MCP hub lets an agent (Claude Code, Cursor, a site user's own assistant) find and call a
site's tools at `https://<site host>/mcp/<group>`, as one person on one site, through one door
(`MishkaAutomation.Hub.Call`). Every part of it is a Mishka Installer event, and Automation's own
parts sit on the same events as an extension's. This page shows each event with a short hook and
the test kit that proves it. The hub's own test hooks are in `test/support/hooks/`; the rules are
in ADR 0021.

| Event | What a plugin adds | Contract |
|---|---|---|
| `"hub:tools"` | tools that are not a Library tool, or facts about one | `MishkaAutomation.Hub.Tool` |
| `"hub:groups"` | a tool group with its own address | `MishkaAutomation.Hub.Group` |
| `"hub:rules"` | what an agent may do with a tool: ask first, read only, only a person, never | `MishkaAutomation.Hub.Rule` |
| `"hub:checks"` | a rule that may refuse a call before it runs, or send it to a card | `MishkaAutomation.Hub.Call` |
| `"hub:card"` | what the decision card of an Ask first call says it does (#215) | `MishkaAutomation.Hub.Call` |
| `"hub:call_sinks"` | somewhere else each written call goes | `MishkaAutomation.Hub.Call` |
| `"hub:sign_ins"` | another way an agent signs in | `MishkaAutomation.Hub.Auth` |
| `"hub:server_kinds"` | a kind of outside server, or a way to sign in there | `MishkaAutomation.Hub.ServerKind`, `MishkaAutomation.Hub.ServerAuth` |
| `"dashboard:page_parts"`, `"hub:sections"` | a section, tab or button on the hub's pages; which are drawn | `MishkaAutomation.Hooks.HubPage` |
| `"hub:connect"` | another agent in the Connect picker, with its setup for an address | `MishkaAutomation.Hub.Connect` |
| `"hub:open_gate"` | a refusal of an MCP open to anyone before it is saved (a plan without them, a master-only rule) | `MishkaAutomation.Resources.Validations.HubMcpOpen` |
| `"hub:person_actions"` | a button on a person's "MCPs they may use", or one hidden (ADR 0033) | `MishkaAutomationWeb.Hub.PersonAccess.actions/2` |

What a hook adds never widens what a caller may do: every call still runs the Ash action as the
caller's person on the caller's site, a read-only key gets only reads, and the site's Never
policy hides a tool whatever its plugin says. A rule only takes away and the strictest one holds
(ADR 0023).

## A tool

A tool is a plain map, so a package that must not depend on Automation can still declare one. A
map that names an existing Library tool adds facts to it, an `example` of its input among them (the
builder's `builder:document:apply` gets one edit of each kind this way); any other map is a new tool
and names its Ash `resource` and `action`.

```elixir
defmodule MyShop.Hub.Tools do
  use MishkaInstaller.Event.Hook, event: "hub:tools", initial: %{priority: 50}

  @impl true
  def call(%{tools: tools} = data) do
    mine = [
      %{name: "shop.my_orders", resource: MyShop.Order, action: :mine,
        group: "account", open_to: :site_user, summary: "The orders you bought"},
      %{name: "shop.order", resource: MyShop.Order, action: :read, get_by: [:id],
        group: "shop", needs: ["admin:dashboard:shop:order"]}
    ]

    {:reply, %{data | tools: tools ++ mine}}
  end
end
```

A tool that asks first by its own default may leave some of its calls alone: name a module of
`MishkaAutomation.Hub.AloneWhen` in its `alone_when`. It answers whether a call runs alone
(`alone?/3`) and says it in one sentence (`said/0`), which the Library and the hub's pages show
beside "Asks first". Every choice, rule and check of the site still wins.

Prove the contract and who may call it with `MishkaAutomation.Test.HubToolCase`: one `use` line
checks the maps, and `people!/2`, `caller/3`, `call_tool/3`, `assert_allowed/1` and
`assert_denied/1` call it through the real door as a site admin, a master and another site's user.

```elixir
defmodule MyShop.HubToolsTest do
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubToolCase, module: MyShop.Hub.Tools

  setup do
    :ok = plug_in("hub:tools", MyShop.Hub.Tools)
    people!(["admin:dashboard:shop:order"], apps: [:my_shop])
  end

  test "another site's user never reads an order", %{site: site} = people do
    people.stranger |> caller(site.id) |> call_tool("shop.order", %{"id" => Ecto.UUID.generate()})
    |> assert_denied()
  end
end
```

### A tool anyone may call

A tool may be offered in an MCP that needs no sign-in (an open MCP, #188 stage 7, ADR 0024) when
it says `open_to: :anyone` and reads only what the site's public pages show. It names the fields a
stranger may read and the action's arguments they may send (a list that has an optional
`language` argument names it, as the blog's and the documentation's lists do); nothing else is
answered or taken.

```elixir
%{name: "blog:blog_post:public_list", resource: MishkaBlog.BlogPost, action: :public_list,
  group: "content", open_to: :anyone, default: :alone,
  open_fields: [:title, :slug, :excerpt, :published_at, :language], open_args: [:language]},
%{name: "blog:blog_post:public_get", resource: MishkaBlog.BlogPost, action: :public_get,
  group: "content", open_to: :anyone, default: :alone, get_by: [:slug],
  open_fields: [:title, :slug, :content]}
```

- **The catalogue drops one that is not such a read**, with one warning and the telemetry
  `[:mishka_cms, :automation_hub, :tool, :dropped]` (`%{tool:, reason:}`): a change, a tool that
  `needs` a permission, an outside server's, a generic action, a `multitenancy :bypass` read, a
  filter that names `^actor`, no `open_fields`, a field or argument the resource does not make
  public, a resource with no `Ash.Policy.Authorizer` (`:no_policies`), or a read whose policies
  certainly refuse a caller with no user (`:refuses_nobody`) (`MishkaAutomation.Hub.Tool.open_problem/1`).
- **It runs with `actor: nil`**, the site as tenant, `authorize?: true` and
  `context.shared.hub.open == true`: the action's own policy and preparations decide what a visitor
  reads. A stranger's `filter` and `sort` are dropped, `limit` is at most 20 and `offset` 500.
- **It opens nothing by itself.** A site admin or a master makes an MCP with "Anyone, with no
  sign-in" and picks the tool from what `MishkaAutomation.Hub.Open.offer/1` offers: its verdict on
  the site must be Runs alone. Every site may, unless a master closed it (Settings, MCPs without
  sign-in, ADR 0032), and a plugin on `"hub:open_gate"` may still refuse the save:

  ```elixir
  defmodule MyHosting.NoOpenMcps do
    use MishkaInstaller.Event.Hook, event: "hub:open_gate", initial: %{priority: 50}

    @impl true
    def call(%{site_id: site_id} = data) do
      case MyHosting.plan(site_id) do
        :free -> {:reply, %{data | allowed: false, reason: "Your plan has no MCPs without sign-in."}}
        _paid -> {:reply, data}
      end
    end
  end
  ```
- **The resource may name its open actions** in its rules for agents, so a read it does not name
  is refused to nobody even if a plugin marks it `:anyone`:

  ```elixir
  agent_rules do
    open [:public_list, :public_get]
  end
  ```

Prove it with `MishkaAutomation.Test.HubOpenCase`: `use ..., module: MyBlog.Hub.Tools` checks every
entry with no query, and `open_site!/2`, `close_site!/2`, `forge_open!/2`, `refute_exposed/2`, `anyone/2`, `assert_open/2`, `refute_open/2`,
`assert_open_answers/3` and `assert_only_fields/3` call it through the real door as nobody. A
package that must not depend on Automation runs the same read by hand (no actor, its site, the
hub's context, the open fields), as the blog's and the documentation's `HubToolsTest` do.

## A tool group

A group is a set of tools with its own address, so a key is given only what its work needs. A
group open to site users (`open_to: :site_user`) is offered only when the site opens it in
Settings; `reads_only: true` keeps every tool in it a read.

```elixir
defmodule MyShop.Hub.Groups do
  use MishkaInstaller.Event.Hook, event: "hub:groups", initial: %{priority: 50}

  @impl true
  def call(%{groups: groups} = data),
    do: {:reply, %{data | groups: groups ++ [%{key: "shop", label: "The shop", apps: [:my_shop]}]}}
end
```

`HubToolCase` checks that every `group` a tool names is a group of the hub.

A group in code is never deleted, but a site (or a master, for All sites) may turn it off: its
address then answers 404 and its card stays, marked Off (`automation.hub.group_off.<key>`,
`MishkaAutomation.Hub.Settings.group_off?/2`, ADR 0028). Code that lists the groups a site
serves reads `Catalog.groups(site_id)`, which leaves an off group out; `Catalog.groups()` with
no site lists them all.

The event is asked with the site and the one word looked for: `%{groups: [], site_id: site_id,
only: key_or_nil}` (`site_id` is `nil` for the groups every site has). A plugin may answer per
site, the way `MishkaAutomation.Hooks.HubMadeGroups` adds the MCPs a site made (#188, ADR 0022);
when `only` is already answered by an earlier plugin, read nothing. A group in code with the same
key wins.

An admin's own MCP in a test, and a person on its list:

```elixir
mcp = hub_mcp!(key: "shop", tools: ["shop.my_orders"], access: :people, actor: admin, tenant: site.id)
hub_mcp_person!(mcp, buyer, actor: admin)
key = hub_key!(group: "shop", user_id: buyer.id, actor: admin, tenant: site.id)
```

An admin's MCP may hold your whole extension instead of its tools by name (`apps: [:my_shop]`,
ADR 0035): every tool of it, a tool you add in a later release too, less what the MCP leaves out
(`excludes`). Your tools reach it by their `app`, and by their `group` tag for an MCP of a whole
group (`tool_groups`). A tool only a master may call (`open_to: :master`) joins only when a master
ticked "Include master-only tools". Prove your extension is in one MCP and not another with
`sections_mcp!/2` of `HubToolCase` (or `MishkaAutomation.Test.HubLua.mcp!/2`):

```elixir
{_mcp, caller} = sections_mcp!(admin, site_id: site.id, apps: [:my_shop], reads_only: false)
assert_allowed(call_tool(caller, "shop.my_orders"))
```

An MCP a site makes says how it sends its tools: the full list or the search kit (`list_mode`: Auto,
Always search, Always the full list). A built-in one has no such choice: its group's `mode` says it, and
a `:full` one goes over to search when its list no longer fits the budget. Auto sends the full list when the tools fit the site's tool list
budget, which a site admin sets on Settings, Limits, else the host's `:hub_full_budget`. A key
may choose for itself (`list_mode: :search` or `:full` on `hub_key!/1`); with none it follows its
MCP. An MCP may also hold a whole outside server of its site (`servers`, by id): every tool the
server lists, now and later.

## A check

A check is handed `%{caller:, tool:, args:, refused: nil, rule:, ask:}` before Ask first and
before the action: `rule` is the hub's verdict so far (`MishkaAutomation.Hub.Rule`) and `ask`
whether the call already waits for a person. It refuses a call by setting `refused` to one
sentence the agent reads, or sends it to a decision card with `ask: true`. It cannot clear
either: the door keeps what an earlier check or rule already made stricter. It runs again when an
asked call is approved, so a rule that changed in between still holds.

`args` is always the shape `describe_tool` shows: the tool's own arguments under `"input"`, beside
its options (`"id"`, a read's `"filter"`, `"limit"`…). A client may send them flat, at the top
level; the door moves them under `"input"` before any check sees them
(`MishkaAutomation.Hub.Tool.arranged/2`), so a check matching `%{"input" => …}` also holds for a
flat call.

```elixir
defmodule MyShop.Hub.NoBigRefunds do
  use MishkaInstaller.Event.Hook, event: "hub:checks", initial: %{priority: 50}

  @impl true
  def call(%{tool: %{name: "shop.refund"}, args: %{"input" => %{"amount" => amount}}} = data)
      when amount > 500,
      do: {:reply, %{data | refused: "A refund over 500 is made by a person, not an agent."}}

  def call(data), do: {:reply, data}
end
```

Test it with `MishkaAutomation.Test.HubLua.caller/3` and `call_tool/3` of `HubToolCase`: the
answer is `{:refused, {:check, sentence}}`.

## Rules for agents

What an agent may do with a tool is the strictest of every rule that covers it: the Library's
choice for the site (runs alone, asks first, never), then any rule of an extension, of All sites
(a master's, which no site can take away), of the site, of the MCP the agent uses, of its key, and
of the tool's own Ash action. A rule has no value that allows, so no source can loosen another's
(ADR 0023). One reader answers the hub's list, its door, its card, the Library, a tool's page,
an MCP's and a key's page and the consent page: `MishkaAutomation.Hub.Rules.verdict/4`.

A rule is a map, as `MishkaAutomation.Hub.Rule` builds it:

- `tool`: a tool's name (`"shop:order:refund"`), a prefix ending in `*` (`"shop:*"`) or `"*"`;
- `risks`: only tools of these risks (`[]`, the default, is every risk);
- `cap`: `:ask` (a person answers a card first), `:read_only` (only the tools that read stay),
  `:person` (taken from agents; `line` says what a person does) or `:never` (gone);
- `line`: the sentence a person reads on the hub card and the agent is told for `:person`;
- `scope`: where it holds: `site_id`, `group` (an MCP's key), `client_id` (one key), `who`
  (`:any`, `:staff`, `:site_user`) and `via` (`:any`, `:outside` for an agent, `:workflow` for a
  workflow's tool step); no scope is everywhere.

An agent that calls a tool kept for a person gets its line ("Only a person may do this: Refund an
order. Prepare it and ask them."), so it can prepare the work and ask; a tool it may never use,
or one beyond its person's permissions, is `not_found`.

### A plugin's rules

A plugin of `"hub:rules"` is handed `%{rules: [...], site_id: site_id}` on every catalogue read
and adds plain maps, so a package that does not depend on Automation writes it the same way:

```elixir
defmodule MyShop.Hub.Rules do
  @moduledoc "What an agent may do with the shop's tools."
  use MishkaInstaller.Event.Hook, event: "hub:rules", initial: %{priority: 50}

  @rules [
    %{tool: "shop:order:refund", cap: :person, line: "Refund an order"},
    %{tool: "shop:*", risks: [:permanent], cap: :ask},
    %{tool: "shop:*", cap: :read_only, scope: %{who: :site_user}},
    %{tool: "shop:price:update", cap: :never, scope: %{via: :outside}}
  ]

  @impl true
  def call(%{rules: rules} = data), do: {:reply, %{data | rules: rules ++ @rules}}
end
```

Hand back every rule you were handed: the settings' and the actions' rules never pass through
the event, so the only rules a plugin can drop are other plugins', and the contract refuses one
that does. A map that does not build is dropped with one warning and the
`[:mishka_cms, :automation_hub, :rule, :dropped]` event. Make no query: the plugin runs on every
call. A plugin started or stopped reaches every open hub page, Library and tool page at once.

### A refusal by its arguments

A rule cannot read a call's arguments; a check of `"hub:checks"` can:

```elixir
defmodule MyShop.Hub.BigRefunds do
  use MishkaInstaller.Event.Hook, event: "hub:checks", initial: %{priority: 50}

  @impl true
  def call(%{tool: %{name: "shop:order:credit"}, args: %{"input" => %{"amount" => amount}}} = data)
      when amount > 500,
      do: {:reply, %{data | ask: true}}

  def call(%{tool: %{name: "shop:coupon:create"}, caller: %{read_only: false}} = data),
    do: {:reply, %{data | refused: "Coupons are made on the shop's own page."}}

  def call(data), do: {:reply, data}
end
```

### An Ash action's rule

An extension that depends on Automation declares the rule on the action itself, so it holds
wherever the action runs for an agent, a nested action inside another tool included:

```elixir
defmodule MyShop.Order do
  use Ash.Resource,
    domain: MyShop,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [MishkaAutomation.Hub.AgentRules]

  agent_rules do
    rule :refund, :person, line: "Refund an order"
    rule [:cancel, :ship], :ask
    rule :permanent_destroy, :never
  end

  policies do
    policy action_type(:update) do
      authorize_if {MishkaCmsCore.Accounts.Checks.AccessPermissions,
                    permissions: ["admin:dashboard:shop:order"]}
    end
  end
end
```

The extension adds, before every other policy, one that forbids the action for a call through
the hub (`MishkaAutomation.Hub.Checks.Agent`): `:person` and `:never` always, `:ask` until a
person approved the card. A person on a page is never stopped by it. Every action it names must
also be covered by one of the resource's own policies (the verifier says so at compile time),
because the added policy ends in `authorize_if always()`. Without the DSL, write the same policy
by hand:

```elixir
policy action(:refund) do
  forbid_if {MishkaAutomation.Hub.Checks.Agent, cap: :person}
  authorize_if always()
end
```

The DSL's reference is `documentation/dsls/DSL-MishkaAutomation.Hub.AgentRules.md`; after a
change run `mix spark.formatter` and `mix spark.cheat_sheets`.

### An admin's rules

A master on All sites keeps rules for every site, a site's admin for their site, each on the hub
card's "What an agent may do" (Add a rule, Take away with why), an MCP's and a key's on their
page's Rules tab. In code:

```elixir
Hub.Rules.add(admin, site.id, %{tool: "runs.start", cap: :never, reason: "Runs are started by people here"})
#=> {:ok, %Hub.Rule{source: :site}}     one line of the activity log, one message on the topic

Hub.Rules.remove(admin, site.id, rule.id, "Agents may start runs again")
#=> :ok                                taking a rule away needs why

Hub.Rules.Row.add(admin, {:key, key.id}, [%{"tool" => "*", "cap" => "read_only"}])
#=> {:ok, [%Hub.Rule{source: :key}]}   the key now finds and calls only tools that read

Hub.Rules.Row.remove(admin, {:mcp, mcp.id}, rule.id, "Drafts are fine here")
#=> :ok                                archived: Restore on the MCP's Rules tab brings it back
```

### Test it

`MishkaAutomation.Test.HubRuleCase` runs the plugin's contract with one `use` line (every map
builds, every named tool is a tool of the hub, it hands back what it was handed, no query, an
answer within 20 ms), and imports `assert_capped/3`, `assert_listed/2` and `refute_listed/2`:

```elixir
defmodule MyShop.HubRulesTest do
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubRuleCase, module: MyShop.Hub.Rules

  setup do
    :ok = plug_in("hub:tools", MyShop.Hub.Tools)
  end

  test "an agent asks before a permanent change and never sets a price" do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:shop:order"], site_id: site.id)
    caller = caller(admin, site.id, read_only: false)

    assert_capped(caller, "shop:order:refund", :person)
    refute_listed(caller, "shop:price:update")
  end
end
```

## What a card says

The card of an Ask first call shows the call's own arguments. When they say too little for a person
to decide by, such as one id, a plugin of `"hub:card"` writes the body. It is handed
`%{tool: name, args: args, site_id: id, user: person, body: nil}` and answers it with `body` set to
plain text, in the site's default language. Leave a `body` another plugin set alone.

```elixir
defmodule MyShop.Hub.RefundCard do
  use MishkaInstaller.Event.Hook, event: "hub:card", initial: %{priority: 50}

  @impl true
  def call(%{tool: "shop.refund", args: %{"input" => %{"order_id" => id}}, body: nil} = data),
    do: {:reply, %{data | body: MyShop.Orders.told(id, data.user)}}

  def call(data), do: {:reply, data}
end
```

Read as `user`, so a card never shows what the person the agent acts for may not read. A plugin that
raises refuses the call: nobody approves what they were not told. `MishkaAutomation.Hooks.ThemeCards`
is the one that ships.

## A call sink

A sink is handed `%{call: %MishkaAutomation.HubCall{}}` after the call's row is written, to send
it to a log service or a bill; what it answers is not read. The row's arguments are already
redacted: no password, token or key is in it.

```elixir
defmodule MyShop.Hub.Audit do
  use MishkaInstaller.Event.Hook, event: "hub:call_sinks", initial: %{priority: 50}

  @impl true
  def call(%{call: call} = data) do
    MyShop.Audit.record(call.site_id, call.tool, call.status)
    {:reply, data}
  end
end
```

## A way to sign in

A sign-in is handed `%{token:, site_id:, group:, client: nil}`. The first that knows the token's
shape sets `client` to its `MishkaAutomation.HubClient` (loaded with
`MishkaAutomation.Hub.Auth.loads/0`) or leaves it nil to refuse it, and halts; a token of another
shape is left to the next. The hub then checks the client is live, of this site and group, and
acting as a person who may still use it, whatever the plugin found, and gives every refusal the
same `401`. Automation's own are `MishkaAutomation.Hooks.HubKeySignIn` (priority 10) and
`MishkaAutomation.Hooks.HubOAuthSignIn` (priority 20).

```elixir
defmodule MyIdp.Hub.SignIn do
  use MishkaInstaller.Event.Hook, event: "hub:sign_ins", initial: %{priority: 30}

  @impl true
  def call(%{token: "myidp_" <> _rest = token, client: nil} = data),
    do: {:reply, :halt, %{data | client: MyIdp.client_for(token, data.site_id)}}

  def call(data), do: {:reply, data}
end
```

Sign in as an agent does with `MishkaAutomation.Test.Hub`: `hub_key!/1`, `oauth_sign_in!/4` and
`call_hub/4` send a real request to `/mcp/<group>`.

## An outside server kind or sign-in

A kind says how the hub reads an outside server's tools, calls one and checks it; Automation's
own are `mcp`, `openapi` and `bridge`. A way to sign in there says what the client sends; the hub's own key and a
caller's token never reach an outside server.

```elixir
defmodule MyExtension.Hub.Kinds do
  use MishkaInstaller.Event.Hook, event: "hub:server_kinds", initial: %{priority: 50}

  @impl true
  def call(%{kinds: kinds, auths: auths} = data),
    do:
      {:reply,
       %{data
         | kinds: kinds ++ [%{key: "graphql", label: "A GraphQL API", module: MyExtension.GraphqlKind}],
           auths: auths ++ [%{key: "signed", label: "Signed requests", module: MyExtension.SignedRequests}]}}
end
```

An outside server's address is checked when it is saved and again when it is called: no address
inside the network unless the developer option allows the host. Test a kind against a real server
with `MishkaAutomation.Test.OutsideServer` (see "An outside server" in the testing guide).
`MishkaAutomation.Hub.Servers.OpenApi` is a whole kind to read before you write one: it sends each
request through `MishkaAutomation.StepType.Net`, which checks the address and limits the answer.

A call your kind does not send, such as one with a wrong argument, answers `{:error, {:not_sent,
sentence}}`: the caller reads the sentence, and it does not count as a failure of the server.

A kind hands on what the server says of its tools. A tool with `"readOnlyHint" => true` is a change
until a person of the site confirms that it only reads, and one with `"destructiveHint" => true` is
a permanent change.

## A part of the hub's pages

The hub (`automation.hub`), one client (`automation.hub.client`), one outside server
(`automation.hub.server`), one inside server (`automation.hub.site_server`), one MCP (`automation.hub.mcp`, given the MCP as `record`) and one tool
(`automation.tool`) are pages of parts on
`"dashboard:page_parts"`: a `:panel` section, a `:tab` or a `:header_action`. A client's own tabs are
`overview`, `tools`, `calls` and one of `key` (an access key) or `sign_in` (an agent, or a machine's
agents). A plugin on
`"hub:sections"` hides or moves the hub's own sections.

```elixir
defmodule MyShop.HubSection do
  use Phoenix.Component

  def call(%{page: "automation.hub", kind: :panel, parts: parts} = data) do
    part = %{key: "shop.orders", label: "Orders", order: 15, render: {__MODULE__, :section}}
    {:reply, %{data | parts: parts ++ [part]}}
  end

  def call(data), do: {:reply, data}

  def section(assigns) do
    ~H"""
    <section>Orders the agents placed on {@context.site_id || "every site"}</section>
    """
  end
end
```

A section reads as the person on the page, never with `authorize?: false`, and a master on All
sites gets `site_id: nil`. Draw it for a master and a site admin with
`MishkaAutomation.Test.HubPageCase` (see "A section of the MCP hub's pages" in the testing guide).

### A button on a person's Agent access

"MCPs they may use", the first section of a person's Agent access tab, draws its buttons from
`"hub:person_actions"` (`MishkaAutomationWeb.Hub.PersonAccess.actions/2`, ADR 0033). A plugin gets
`%{actions:, person:, site_id:, actor:}`, the buttons the reader may press (`new_key`, `new_mcp`,
`add_to_mcp`), and answers the list to draw: drop one to hide it, add a map of `key`, `label`,
`icon` and either `navigate` (an address) or `run: {module, function}`. A `run` button is asked
for again when it is pressed, so it runs only for a reader it was shown to, as
`module.function(socket, person)` on the person page, answering the socket.

```elixir
defmodule MyCompany.KeysByTicket do
  use MishkaInstaller.Event.Hook, event: "hub:person_actions", initial: %{priority: 50}

  @impl true
  def call(%{actions: actions, person: person} = data) do
    ask = %{key: "ticket", label: "Ask IT for a key", icon: "key", navigate: "/it/keys?for=#{person.id}"}
    {:reply, %{data | actions: Enum.reject(actions, &(&1.key == "new_key")) ++ [ask]}}
  end
end
```

The stand-in `MishkaAutomation.Test.Hooks.HubPersonActions` (in the test support) hides one, adds
a link and a button, and tells the test when its button runs.

## An agent in the Connect picker

The hub page, an MCP's Connect tab and the shown-once key drawer draw one tab list of agents
(`MishkaAutomationWeb.Hub.Connect`; a pick only changes the instructions shown, it never limits who may connect). A hook on `"hub:connect"` adds one: a key, a label, an order
and a function of the setup (`address`, `name`, `way` `:browser` or `:key`,
`registration?`) that answers its lines, each `%{title:, text:}` or a `%{note:, text:}`.

```elixir
defmodule MyEditor.HubConnect do
  use MishkaInstaller.Event.Hook, event: "hub:connect", initial: %{priority: 60}

  @impl true
  def call(%{agents: agents} = data) do
    agent = %{key: "my_editor", label: "My editor", order: 60, lines: &lines/1}
    {:reply, %{data | agents: agents ++ [agent]}}
  end

  defp lines(%{address: address, name: name}),
    do: [%{title: "Add it", text: "my-editor mcp add #{name} #{address}"}]
end
```

A key's lines name the variable `MISHKA_MCP_KEY` (`Connect.key_variable/0`), and the block that sets it
(`Connect.key_line/0`, which the shell's history does not keep the key of) stands before them by itself: no
line ever gets the key. An agent with a bad key is dropped with one warning; lines that are not a list show none.

## A script

A site with Lua on gives agents `lua_eval`: one script whose only way to a tool is `hub.call`,
which passes the same door. `MishkaAutomation.Test.HubLua` runs a script as a caller against your
tools and asserts each inner call with `assert_ran/2` and `assert_refused/3`. A script's `cms.*`
tree holds exactly the tools of the caller's MCP: an MCP that holds your extension has
`cms.<your prefix>`, one that does not has none, and a tool you plug in shows at once.

## What every plugin keeps

- No secret in a tool's answer, a check's sentence or a section: the call log and the cards keep
  only redacted arguments, and an asked call's clear arguments wait sealed.
- What an outside server says reaches a model as that server's data, never as the hub's words.
- A plugin is read on every call; nothing it answers is cached, so a change is seen at once.
