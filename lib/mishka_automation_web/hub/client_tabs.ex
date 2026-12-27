# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.ClientTabs do
  @moduledoc """
  One client of the MCP hub's own tabs (#67, design board Client), each a `:tab` part of
  `automation.hub.client` (`MishkaAutomation.Hooks.HubPage`) drawn with the client as `record` and
  `%{actor:, site_id:, record:, numbers:, origin:, heads:}` as its context (`numbers`, an
  `Phoenix.LiveView.AsyncResult` of `MishkaAutomation.Hub.Numbers.of/2` for the client):

    * `banner/1`, over the numbers of one that is revoked or has ended, with when and why;
    * `tiles/1`, over the tabs: three numbers of the day (calls, asked a person, refused) and the
      tools it sees now (`MishkaAutomation.Hub.Page.Facts.tools_seen/1`, as its next call would be
      handed them; "none" when it cannot connect) of those on the hub;
    * `overview/1`: who it is (whom it acts as, a link to their People page for a reader who may
      open it, kind, its address, group, who made it, when, calls a minute), the calls of each
      hour with the first hour and "now" under them, its ten newest calls (`recent` in the
      context, an `Phoenix.LiveView.AsyncResult` of
      `MishkaAutomation.Hub.Page.Facts.recent_calls/3`, each opening its drawer), and what the hub
      does for every client;
    * `person/1`: whom it acts as, a link to their People page when the reader may open it;
    * `calls/1`: its calls, the hub's call log kept to it, live, with All, Answered, Asked a person
      and Refused or failed (`MishkaAutomationWeb.Hub.CallsBlock`);
    * `key/1`, an access key's: what is known of it (the key itself is never shown again), Rotate
      and Revoke, the rules every key has, and what it may do with why that last changed;
    * `sign_in/1`, a client's with no key (an agent, or the agents of a machine): whom it is
      signed in as, until when, End the sign-in, what a sign-in means, and what it may do.

  ## Test ids

  `hub-client-overview`, `hub-client-numbers`,
  `hub-client-number-<calls|asked|refused|sees>`,
  `hub-client-facts`, `hub-client-acts-as`, `hub-client-bars`, `hub-client-recent`,
  `hub-client-recent-call` (with `data-outcome`), `hub-client-recent-all`,
  `hub-client-calls`, `hub-client-key`, `hub-client-key-rotate`, `hub-client-key-revoke`,
  `hub-client-key-rules`, `hub-client-made-by`, `hub-client-sign-in`, `hub-client-sign-in-end`,
  `hub-client-sign-in-means`, `hub-client-may`, `hub-client-scope-why`, `hub-client-revoked`,
  `hub-client-ended`, `hub-client-maker-lost`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Catalog
  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaAutomation.Hub.SignIns
  alias MishkaAutomation.{HubCall, People}
  alias MishkaAutomation.SiteClock
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Decisions.Parts
  alias MishkaAutomationWeb.Hub.{CallsBlock, Cells, ServerTabs}
  alias Phoenix.LiveView.JS

  @doc """
  The band over the tabs of a client that is revoked, has ended, or whose maker may no longer make a
  key for its person (`numbers`, the page's, say so): every call of it is refused.
  """
  attr(:client, :map, required: true)
  attr(:numbers, :any, default: nil)

  def banner(%{client: %{revoked_at: %DateTime{}}} = assigns) do
    ~H"""
    <ServerTabs.band
      tone={:revoked}
      title={Cells.state_text(:revoked, @client)}
      text={cut_off_text(@client)}
      why={revoked_text(@client, SignIns.by_agent?(@client))}
      testid="hub-client-revoked"
    />
    """
  end

  def banner(%{numbers: %{ok?: true, result: %{maker_lost?: true}}} = assigns) do
    ~H"""
    <ServerTabs.band
      tone={:unreachable}
      title={gettext("Stopped")}
      text={cut_off_text(@client)}
      why={
        gettext(
          "Its key was given out by {$maker}, who may no longer make one for {$person}. Somebody who may can rotate it, or {$person} makes a new key.",
          maker: maker(@client),
          person: Cells.who(@client)
        )
      }
      testid="hub-client-maker-lost"
    />
    """
  end

  def banner(%{client: client} = assigns) do
    assigns = assign(assigns, :ended?, DateTime.before?(client.ends_at, DateTime.utc_now()))

    ~H"""
    <ServerTabs.band
      :if={@ended?}
      tone={:ended}
      title={gettext("Ended")}
      text={cut_off_text(@client)}
      why={gettext("It ended on {$when}.", when: day(@client.ends_at))}
      testid="hub-client-ended"
    />
    """
  end

  defp revoked_text(client, true),
    do: gettext("It ended its own sign-in on {$when}.", when: day(client.revoked_at))

  defp revoked_text(%{revoked_why: why} = client, false) when is_binary(why),
    do: gettext("Revoked {$when}: {$why}", when: day(client.revoked_at), why: why)

  defp revoked_text(client, false),
    do: gettext("Revoked {$when}", when: day(client.revoked_at))

  defp maker(client) do
    case made_by(client) do
      "—" -> gettext("somebody who is gone")
      name -> name
    end
  end

  defp cut_off_text(%{kind: :key}),
    do:
      gettext(
        "Its key no longer works. A call with it is refused before it reaches a tool. Its calls stay in the log."
      )

  defp cut_off_text(_agent),
    do:
      gettext(
        "It is cut off from the hub. Every call from it is refused. Its calls stay in the log. To connect it again, sign in again from the agent."
      )

  @doc """
  The four numbers over the tabs, as the design puts them, the last one the tools it sees:
  `numbers` is the `Phoenix.LiveView.AsyncResult` of `MishkaAutomation.Hub.Numbers.of/3` for the
  client, with `sees` (`MishkaAutomation.Hub.Page.Facts.tools_seen/1`).
  """
  attr(:record, :map, required: true)
  attr(:numbers, :any, default: nil)

  def tiles(assigns) do
    numbers = assigns.numbers

    assigns = assign(assigns, :numbers, (numbers && numbers.ok? && numbers.result) || nil)

    ~H"""
    <div class="grid grid-cols-4 gap-3.5 max-[980px]:grid-cols-2" data-testid="hub-client-numbers">
      <Components.stat_tile
        label={gettext("Calls today")}
        value={(@numbers && @numbers.calls) || "—"}
        note={Cells.used_text(@record)}
        testid="hub-client-number-calls"
      />
      <Components.stat_tile
        label={gettext("Asked a person")}
        value={(@numbers && @numbers.asked) || "—"}
        note={gettext("today, before an outside action")}
        testid="hub-client-number-asked"
      />
      <Components.stat_tile
        label={gettext("Refused")}
        value={(@numbers && @numbers.refused) || "—"}
        note={refused_note(@numbers)}
        testid="hub-client-number-refused"
      />
      <Components.stat_tile
        label={gettext("Tools it sees")}
        value={sees(@numbers)}
        note={sees_note(@numbers)}
        testid="hub-client-number-sees"
      />
    </div>
    """
  end

  defp refused_note(%{refused: refused}) when refused > 0,
    do: gettext("turned away by the hub today")

  defp refused_note(_numbers), do: gettext("nothing today")

  defp sees(%{sees: sees}) when is_integer(sees), do: sees
  defp sees(%{sees: nil}), do: gettext("none")
  defp sees(_unread), do: "—"

  defp sees_note(%{sees: nil}), do: gettext("it cannot connect now")

  defp sees_note(%{unlisted: unlisted}) when unlisted > 0,
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{on its next call; 1 of them is not in its list, its name is too long: find_tools finds it}}\n* {{on its next call; {$count} of them are not in its list, their names are too long: find_tools finds them}}",
        count: unlisted
      )

  defp sees_note(%{hub_tools: all, listed: listed, own: own}) when is_integer(listed),
    do:
      gettext("of {$count} on the hub. Its list has {$listed}, with the hub's own {$own}",
        count: all,
        listed: listed,
        own: own
      )

  defp sees_note(%{hub_tools: all}), do: gettext("of {$count} on the hub", count: all)
  defp sees_note(_unread), do: gettext("on its next call, for its person")

  @doc "The Overview tab."
  def overview(assigns) do
    client = assigns.record
    numbers = assigns.context[:numbers]

    recent = assigns.context[:recent]
    person = person(%{__changed__: nil, client: client, viewer: assigns.context[:actor]})

    assigns =
      assigns
      |> assign(:numbers, (numbers && numbers.ok? && numbers.result) || nil)
      |> assign(:recent, (recent && recent.ok? && recent.result) || nil)
      |> assign(:facts, facts(client, assigns.context[:origin] || "", person))

    does = does(client, Catalog.site_rules(client.site_id, client.group), assigns.numbers)
    assigns = assign(assigns, :does, does)

    ~H"""
    <div class="grid grid-cols-12 items-start gap-4" data-testid="hub-client-overview">
      <Components.block
        title={gettext("Who it is")}
        sub={gettext("A client never has rights of its own. It acts as a person, with that account.")}
        span={7}
        testid="hub-client-facts"
      >
        <Components.facts rows={@facts} mono={[gettext("Connects to"), gettext("Key starts")]} />
      </Components.block>
      <div class="col-span-5 flex min-w-0 flex-col gap-4 max-[980px]:col-span-12">
        <Components.block
          :if={@numbers}
          title={gettext("Calls, last 24 hours")}
          sub={gettext("Each bar is one hour.")}
          testid="hub-client-bars"
        >
          <Components.spark
            bars={@numbers.bars}
            from={SiteClock.text(@numbers.first_hour, "%H:00")}
            to={gettext("now")}
          />
        </Components.block>
        <Components.block
          :if={@recent}
          title={gettext("Recent calls")}
          sub={gettext("Its newest calls, as they happen. Press one to see it.")}
          testid="hub-client-recent"
        >
          <:actions>
            <.link
              patch={Routes.hub_client_path(@record.id, "calls")}
              class="text-xs font-bold text-[#4f4bcc] no-underline"
              data-testid="hub-client-recent-all"
            >
              {gettext("Every call")}
            </.link>
          </:actions>
          <.recent calls={@recent} />
        </Components.block>
      </div>
      <Components.block
        title={gettext("What the hub does for it")}
        sub={gettext("What it gets itself, and what this site keeps from every client of its group.")}
        testid="hub-client-does"
      >
        <Components.drawer_list items={@does} roomy />
      </Components.block>
    </div>
    """
  end

  # What it sees and what asks first are counted for this very client; what the group keeps from
  # every agent is the group's.
  defp does(client, rules, numbers) do
    [
      %{
        title: gettext("It sees only its group, filtered by its account"),
        note: seen_text(numbers, Facts.group_label(client.group)),
        tone: :ok
      },
      %{
        title: gettext("Every call is logged with its name"),
        note:
          gettext(
            "Kept {$days} days, with short identifiers of what it asked and got, never a body or a secret",
            days: HubCall.keep_days()
          ),
        tone: :ok
      },
      %{
        title: asks_text(numbers),
        note:
          gettext(
            "The site's rule for each tool decides, not the client: Library, a tool, What it may do"
          ),
        tone: :warn
      },
      %{
        title:
          gettext(
            ".input {$count :number}\n.match $count\none {{1 tool of its group is set to Never here}}\n* {{{$count} tools of its group are set to Never here}}",
            count: rules.never
          ),
        note: gettext("It never sees them, whatever its person may do"),
        tone: :danger
      },
      %{
        title:
          gettext(
            ".input {$count :number}\n.match $count\none {{1 tool of its group is a person's here}}\n* {{{$count} tools of its group are a person's here}}",
            count: rules.person
          ),
        note: gettext("Only a person runs them, in the admin"),
        tone: :danger
      },
      %{
        title: gettext("Only a person can publish, answer a card or raise a level"),
        note: gettext("A client can prepare these and ask"),
        tone: :danger
      }
    ]
  end

  defp seen_text(%{sees: sees}, group) when is_integer(sees),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 tool of the {$group} group, with this account's permissions}}\n* {{{$count} tools of the {$group} group, with this account's permissions}}",
        count: sees,
        group: group
      )

  defp seen_text(%{sees: nil}, _group), do: gettext("It cannot connect now, so it sees none")
  defp seen_text(_unread, group), do: gettext("The tools of the {$group} group", group: group)

  defp asks_text(%{asks: asks}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 of its tools asks a person first}}\n* {{{$count} of its tools ask a person first}}",
        count: asks
      )

  defp asks_text(_unread), do: gettext("Some of its tools may ask a person first")

  attr(:calls, :list, required: true)

  defp recent(%{calls: []} = assigns) do
    ~H"""
    <p class="m-0 px-5 pb-4 text-xs font-medium text-[#6f6d68]">{gettext("No call yet")}</p>
    """
  end

  defp recent(assigns) do
    ~H"""
    <div class="flex flex-col px-3 pb-3">
      <button
        :for={call <- @calls}
        type="button"
        phx-click="hub_call_open"
        phx-value-id={call.id}
        data-testid="hub-client-recent-call"
        data-outcome={call.outcome}
        class="flex w-full cursor-pointer items-baseline gap-2.5 rounded-lg border-0 border-t border-[#f0efea] bg-transparent px-2 py-2 text-left font-[inherit] first:border-t-0 hover:bg-[#faf9f6]"
      >
        <span class="min-w-0 flex-auto"><Cells.tool_name name={call.tool} /></span>
        <span class={["flex-none text-[11.5px] font-semibold", tone(call.outcome)]}>
          {Cells.outcome_text(call)}
        </span>
        <span class="w-[74px] flex-none text-right text-[11px] font-medium text-[#8a877f]">
          {Parts.ago(call.inserted_at)}
        </span>
      </button>
    </div>
    """
  end

  defp tone(:ok), do: "text-[#177a53]"
  defp tone(:asked), do: "text-[#9a6a12]"
  defp tone(_refused_or_failed), do: "text-[#a23a52]"

  @doc """
  Whom `client` acts as: a link to their People page when `viewer` may open it
  (`automation.people.person`), otherwise their name alone.
  """
  attr(:client, :map, required: true)
  attr(:viewer, :map, default: nil)
  attr(:testid, :string, default: "hub-client-acts-as")

  def person(assigns) do
    ~H"""
    <Cells.person_link
      id={@client.user_id}
      name={Cells.who(@client)}
      viewer={@viewer}
      testid={@testid}
    />
    """
  end

  defp facts(client, origin, person) do
    [
      {gettext("Acts as"), person},
      {gettext("Kind"), Cells.kind_text(client)},
      {gettext("Connects to"), Facts.address(origin, client.group)},
      {gettext("Tool group"), Facts.group_label(client.group)},
      {gettext("Made by"), made_by(client)},
      {gettext("Made"), day(client.inserted_at)},
      {gettext("Ends"), day(client.ends_at)},
      {gettext("Last seen"), Cells.used_text(client)},
      {gettext("Calls a minute, at most"), to_string(client.calls_a_minute)},
      {gettext("Key starts"), (client.prefix && client.prefix <> "…") || "—"}
    ]
  end

  defp made_by(%{made_by_text: text}) when is_binary(text) and text != "", do: text

  defp made_by(%{made_by: %{email: email} = person}) when not is_nil(email),
    do: People.display(person)

  defp made_by(_client), do: "—"

  defp day(%DateTime{} = at), do: SiteClock.text(at, "%-d %b %Y")
  defp day(_none), do: "—"

  @doc "The Calls tab: the call log kept to this client, with its filter."
  def calls(assigns) do
    ~H"""
    <.live_component
      module={CallsBlock}
      id="hub-client-calls"
      actor={@context.actor}
      keep={%{client: @record.id}}
    />
    """
  end

  @doc """
  The Key tab of an access key: what is known of it (never the key), Rotate the key and Revoke for
  who may, the rules every key has, and what it may do.
  """
  def key(assigns) do
    assigns =
      assign(assigns, heads: assigns.context[:heads] || [], rows: key_rows(assigns))

    ~H"""
    <div class="grid grid-cols-12 items-start gap-4" data-testid="hub-client-key">
      <Components.block
        title={gettext("Its access key")}
        sub={
          gettext(
            "A key is for scripts and CI. It acts as its person, with at most that person's permissions."
          )
        }
        span={7}
      >
        <:actions>
          <Components.action_button
            :if={"rotate" in @heads}
            icon="refresh"
            phx-click={JS.push("head_rotate")}
            data-testid="hub-client-key-rotate"
          >
            {gettext("Rotate the key")}
          </Components.action_button>
          <Components.action_button
            :if={"revoke" in @heads}
            variant={:danger_outline}
            phx-click={JS.push("head_revoke")}
            data-testid="hub-client-key-revoke"
          >
            {gettext("Revoke")}
          </Components.action_button>
        </:actions>
        <Components.facts rows={@rows} mono={[gettext("Starts with")]} />
        <p
          :if={@context[:gives?] == false and "revoke" in @heads}
          class="m-0 px-5 pb-4 text-[11.5px] font-medium text-[#6f6d68]"
          data-testid="hub-client-key-not-yours"
        >
          {gettext(
            "It acts as someone who may do more than you, so only they or a master may rotate it. You can revoke it."
          )}
        </p>
      </Components.block>
      <Components.block
        title={gettext("Rules for keys")}
        sub={gettext("A key cannot do more than its person.")}
        span={5}
        testid="hub-client-key-rules"
      >
        <Components.drawer_list items={key_rules()} roomy />
      </Components.block>
      <.may client={@record} numbers={@context[:numbers]} />
    </div>
    """
  end

  defp key_rows(%{record: client, context: context}) do
    [
      {gettext("Name"), client.name},
      {gettext("Starts with"), (client.prefix && client.prefix <> "…") || "—"},
      {gettext("Made by"),
       Cells.person_link(%{
         __changed__: nil,
         id: client.made_by_id,
         name: made_by(client),
         viewer: context[:actor],
         testid: "hub-client-made-by"
       })},
      {gettext("Made on"), day(client.inserted_at)},
      {gettext("Last used"), Cells.used_text(client)},
      {ends_label(client), day(client.revoked_at || client.ends_at)},
      {gettext("Stored"), gettext("sealed, shown once when it is made")}
    ]
  end

  defp ends_label(%{revoked_at: %DateTime{}} = client) do
    case SignIns.by_agent?(client) do
      true -> gettext("Signed out on")
      false -> gettext("Revoked on")
    end
  end

  defp ends_label(_client), do: gettext("Ends on")

  defp key_rules,
    do: [
      %{
        title: gettext("A key ends by itself"),
        note: gettext("After 180 days at the latest. Its maker is told 14 days before."),
        tone: :warn
      },
      %{
        title: gettext("Read only by default"),
        note:
          gettext(
            "A key that may change something is a choice, and each change still asks the site's rules."
          ),
        tone: :ok
      },
      %{
        title: gettext("A key cannot answer a card or publish"),
        note: gettext("Those need a person, at every level."),
        tone: :danger
      }
    ]

  @doc """
  The Sign-in tab of a client with no key: an agent that signed in as a person in a browser, or the
  agents of a paired machine, each with a token for its one task (ADR 0077); with End the sign-in for
  who may, what a sign-in means, and what it may do.
  """
  def sign_in(assigns) do
    assigns =
      assigns
      |> assign(:heads, assigns.context[:heads] || [])
      |> assign(:rows, sign_in_rows(assigns))
      |> assign(:means, means(assigns.record))

    ~H"""
    <div class="grid grid-cols-12 items-start gap-4" data-testid="hub-client-sign-in">
      <Components.block title={gettext("Its sign-in")} sub={sign_in_text(@record)} span={7}>
        <:actions>
          <Components.action_button
            :if={"end_sign_in" in @heads}
            variant={:danger_outline}
            phx-click={JS.push("head_end_sign_in")}
            data-testid="hub-client-sign-in-end"
          >
            {gettext("End the sign-in")}
          </Components.action_button>
        </:actions>
        <Components.facts rows={@rows} mono={[]} />
      </Components.block>
      <Components.block
        title={gettext("What that means")}
        sub={gettext("The agent is {$who} on the hub.", who: Cells.who(@record))}
        span={5}
        testid="hub-client-sign-in-means"
      >
        <Components.drawer_list items={@means} roomy />
      </Components.block>
      <.may client={@record} numbers={@context[:numbers]} />
    </div>
    """
  end

  defp sign_in_text(%{kind: :runner}),
    do:
      gettext(
        "The runner of a paired machine starts these agents. No key is stored: each one has a token for its one task."
      )

  defp sign_in_text(_agent),
    do:
      gettext(
        "The agent signed in as a person, in a browser on that person's machine. No key is stored on this site."
      )

  defp sign_in_rows(%{record: client, context: context}) do
    who = Cells.who(client)

    [
      {gettext("Signed in as"),
       person(%{__changed__: nil, client: client, viewer: context[:actor]})},
      {gettext("On"), day(client.inserted_at)},
      client.app && {gettext("App"), client.app},
      {gettext("Kept fresh"), fresh_text(client)},
      {ends_label(client), sign_in_ends(client)},
      {gettext("May do"),
       gettext("what {$who} may do, inside \"{$group}\"",
         who: who,
         group: Facts.group_label(client.group)
       )}
    ]
    |> Enum.filter(& &1)
  end

  defp fresh_text(%{kind: :runner}), do: gettext("a new token for every task")
  defp fresh_text(_agent), do: gettext("a new token every hour, by itself")

  defp sign_in_ends(%{revoked_at: %DateTime{} = at}), do: day(at)
  defp sign_in_ends(%{kind: :runner} = client), do: day(client.ends_at)

  defp sign_in_ends(client),
    do: gettext("{$when}, or after 30 days without a call", when: day(client.ends_at))

  defp means(client),
    do: [
      %{
        title: gettext("A call shows in the log under both names"),
        note: gettext("\"{$name}\", as {$who}", name: client.name, who: Cells.who(client)),
        tone: :ok
      },
      %{
        title: gettext("It cannot see what {$who} cannot see", who: Cells.who(client)),
        note: gettext("Permissions are checked on every call, not once."),
        tone: :ok
      },
      %{
        title: gettext("An outside action still asks"),
        note: gettext("The card goes to the people who may answer for that tool."),
        tone: :warn
      }
    ]

  attr(:client, :map, required: true)
  attr(:numbers, :any, default: nil)

  defp may(assigns) do
    numbers = assigns.numbers

    assigns =
      assign(assigns, :numbers, (numbers && numbers.ok? && numbers.result) || nil)

    ~H"""
    <Components.block title={gettext("What it may do")} testid="hub-client-may">
      <Components.drawer_list items={access(@client, @numbers)} roomy />
      <p
        :if={@client.scope_why}
        class="m-0 px-5 pb-4 text-[12.5px] font-medium text-[#6f6d68]"
        data-testid="hub-client-scope-why"
      >
        {gettext("Last changed because: {$why}", why: @client.scope_why)}
      </p>
    </Components.block>
    """
  end

  defp access(client, numbers) do
    [
      %{
        title: gettext("Acts as {$who}", who: Cells.who(client)),
        note: gettext("It can never do more than this person may."),
        tone: :info
      },
      changes(client, Cells.only_reads?(client) or reads?(numbers)),
      %{
        title: gettext("Only the tool group {$group}", group: Facts.group_label(client.group)),
        note: gettext("At most {$count} calls a minute.", count: client.calls_a_minute),
        tone: :mute
      }
    ]
  end

  # None of the tools it sees changes anything, as counted for this very client.
  defp reads?(%{reads?: reads?, sees: sees}) when is_integer(sees), do: reads?
  defp reads?(_unread), do: false

  defp changes(%{read_only: true}, _reads?),
    do: %{
      title: gettext("Read only"),
      note: gettext("Tools that change something are not in its list."),
      tone: :ok
    }

  defp changes(_client, true),
    do: %{
      title: gettext("Only reads"),
      note:
        gettext(
          "Its own Read only is off, but no tool it may use changes anything. Another MCP may hold some."
        ),
      tone: :ok
    }

  defp changes(%{live_alone: true}, false),
    do: %{
      title: gettext("May change what is live without asking"),
      note:
        gettext(
          "A change that makes something live, and every other ask of this site, still waits for a person."
        ),
      tone: :warn
    }

  defp changes(_client, false),
    do: %{
      title: gettext("May change things"),
      note: gettext("Each change still passes this site's choices: some ask a person first."),
      tone: :warn
    }
end
