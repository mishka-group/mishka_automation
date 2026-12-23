# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.ClientTabs do
  @moduledoc """
  One client of the MCP hub's own tabs (#67, design board Client), each a `:tab` part of
  `automation.hub.client` (`MishkaAutomation.Hooks.HubPage`) drawn with the client as `record` and
  `%{actor:, site_id:, record:, numbers:, origin:}` as its context (`numbers`, an
  `Phoenix.LiveView.AsyncResult` of `MishkaAutomation.Hub.Numbers.of/2` for the client):

    * `tiles/1`, over the tabs: four numbers of the day (calls, answered, asked a person,
      refused) and the tools it sees now (`MishkaAutomation.Hub.Page.Facts.tools_seen/1`, as its
      next call would be handed them; "none" when it cannot connect);
    * `overview/1`: who it is (whom it acts as, a link to their People page for a reader who may
      open it, kind, its address, group, who made it, when, calls a minute), the calls of each
      hour with the first hour and "now" under them, its ten newest calls (`recent` in the
      context, an `Phoenix.LiveView.AsyncResult` of
      `MishkaAutomation.Hub.Page.Facts.recent_calls/3`, each opening its drawer), and what the hub
      does for every client;
    * `person/1`: whom it acts as, a link to their People page when the reader may open it;
    * `calls/1`: its calls, the hub's call log kept to it (`fixed_filters`), live, 20 a page;
    * `key/1`: its key's first letters (the key itself is never shown again), what rotating and
      revoking do, and why it was last changed or revoked.

  ## Test ids

  `hub-client-overview`, `hub-client-numbers`,
  `hub-client-number-<calls|answered|asked|refused|sees>`,
  `hub-client-facts`, `hub-client-acts-as`, `hub-client-bars`, `hub-client-recent`,
  `hub-client-recent-call` (with `data-outcome`), `hub-client-recent-all`,
  `hub-client-calls`, `hub-client-key`, `hub-client-prefix`, `hub-client-revoked`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Catalog
  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaAutomation.{HubCall, People}
  alias MishkaAutomationWeb.{Components, Routes, SidebarMenu}
  alias MishkaAutomationWeb.Decisions.Parts
  alias MishkaAutomationWeb.Hub.Cells
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @card "rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]"

  @doc """
  The four numbers of the day over the tabs, as the design puts them, then the tools it sees:
  `numbers` is the `Phoenix.LiveView.AsyncResult` of `MishkaAutomation.Hub.Numbers.of/3` for the
  client, with `sees` (`MishkaAutomation.Hub.Page.Facts.tools_seen/1`).
  """
  attr(:record, :map, required: true)
  attr(:numbers, :any, default: nil)

  def tiles(assigns) do
    numbers = assigns.numbers

    assigns = assign(assigns, :numbers, (numbers && numbers.ok? && numbers.result) || nil)

    ~H"""
    <div class="grid grid-cols-5 gap-3.5 max-[980px]:grid-cols-2" data-testid="hub-client-numbers">
      <Components.stat_tile
        label={gettext("Calls today (UTC)")}
        value={(@numbers && @numbers.calls) || "—"}
        note={Cells.used_text(@record)}
        testid="hub-client-number-calls"
      />
      <Components.stat_tile
        label={gettext("Answered")}
        value={(@numbers && @numbers.answered) || "—"}
        note={gettext("today (UTC), the tool ran and said so")}
        testid="hub-client-number-answered"
      />
      <Components.stat_tile
        label={gettext("Asked a person")}
        value={(@numbers && @numbers.asked) || "—"}
        note={gettext("today (UTC), before an outside action")}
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
    do: gettext("turned away by the hub today (UTC)")

  defp refused_note(_numbers), do: gettext("nothing today (UTC)")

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

  defp sees_note(_numbers), do: gettext("on its next call, for its person")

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
            from={Calendar.strftime(@numbers.first_hour, "%H:00")}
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
        <span class={[
          "min-w-0 flex-auto truncate text-[12.5px] font-bold text-[#17161a]",
          Components.mono_font()
        ]}>
          {call.tool}
        </span>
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
    assigns = assign(assigns, :to, person_path(assigns.client, assigns.viewer))

    ~H"""
    <.link
      :if={@to}
      navigate={@to}
      class="text-[#4f4bcc] no-underline hover:underline"
      data-testid={@testid}
    >
      {Cells.who(@client)}
    </.link>
    <span :if={!@to} data-testid={@testid}>{Cells.who(@client)}</span>
    """
  end

  defp person_path(%{user_id: id}, viewer) when is_binary(id) do
    case AccessPermissions.match?(viewer, %{},
           permissions: SidebarMenu.permissions("automation.people.person")
         ) do
      true -> Routes.person_path(id)
      false -> nil
    end
  end

  defp person_path(_client, _viewer), do: nil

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

  defp day(%DateTime{} = at), do: Calendar.strftime(at, "%-d %b %Y")
  defp day(_none), do: "—"

  @doc "The Calls tab: the call log kept to this client."
  def calls(assigns) do
    assigns = assign(assigns, :resource, HubCall)

    ~H"""
    <Components.dark_block
      tag="section"
      class="rounded-2xl px-5 py-[18px] text-white"
      data-testid="hub-client-calls"
    >
      <h2 class="m-0 text-[13px] font-bold text-white">{gettext("Its calls, as they happen")}</h2>
      <p class="m-0 mt-1 text-[11.5px] font-medium text-[#b3b0a8]">
        {gettext("Kept {$days} days. Press a line to see what it asked and how it ended.",
          days: HubCall.keep_days()
        )}
      </p>
      <div class="mt-3">
        <.live_component
          module={MishkaGervaz.Table.Web.Live}
          id="hub-client-calls-table"
          resource={@resource}
          current_user={@context.actor}
          fixed_filters={%{client: @record.id}}
        />
      </div>
    </Components.dark_block>
    """
  end

  @doc "The Key and access tab."
  def key(assigns) do
    ~H"""
    <section class={[card(), "flex flex-col gap-4 p-5"]} data-testid="hub-client-key">
      <Components.drawer_section title={gettext("Its key")}>
        <Components.dark_block class="rounded-xl px-[13px] py-[11px]">
          <span
            class={[Components.mono_font(), "text-[13px] text-[#e8e6f0]"]}
            data-testid="hub-client-prefix"
          >
            {(@record.prefix && @record.prefix <> "…") || "—"}
          </span>
        </Components.dark_block>
        <p class="m-0 mt-2 text-xs font-medium text-[#6f6d68]">
          {gettext(
            "The key was shown once, when it was made. Only its first letters can be seen now. Lost it? Rotate the key: it gets a new one and the old one stops at once."
          )}
        </p>
      </Components.drawer_section>
      <Components.drawer_note :if={@record.revoked_at} tone={:danger} testid="hub-client-revoked">
        {gettext("Revoked {$when}: {$why}",
          when: day(@record.revoked_at),
          why: @record.revoked_why || "—"
        )}
      </Components.drawer_note>
      <Components.drawer_section :if={@record.scope_why} title={gettext("Its access last changed")}>
        <p class="m-0 text-[12.5px] font-semibold text-[#3a382f]">{@record.scope_why}</p>
      </Components.drawer_section>
      <Components.drawer_section title={gettext("What it may do")}>
        <Components.drawer_list items={access(@record)} />
      </Components.drawer_section>
    </section>
    """
  end

  defp access(client) do
    [
      %{
        title: gettext("Acts as {$who}", who: Cells.who(client)),
        note: gettext("It can never do more than this person may."),
        tone: :info
      },
      %{
        title: (client.read_only && gettext("Read only")) || gettext("May change things"),
        note:
          (client.read_only &&
             gettext("Tools that change something are not in its list.")) ||
            gettext("Each change still passes this site's choices: some ask a person first."),
        tone: (client.read_only && :ok) || :warn
      },
      %{
        title: gettext("Only the tool group {$group}", group: Facts.group_label(client.group)),
        note: gettext("At most {$count} calls a minute.", count: client.calls_a_minute),
        tone: :mute
      }
    ]
  end

  defp card, do: @card
end
