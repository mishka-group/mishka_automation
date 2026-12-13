# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.ClientTabs do
  @moduledoc """
  One client of the MCP hub's own tabs (#67, design board Client), each a `:tab` part of
  `automation.hub.client` (`MishkaAutomation.Hooks.HubPage`) drawn with the client as `record` and
  `%{actor:, site_id:, record:, numbers:, origin:}` as its context (`numbers`, an
  `Phoenix.LiveView.AsyncResult` of `MishkaAutomation.Hub.Numbers.of/2` for the client):

    * `overview/1`: four numbers of the day (calls, answered, asked a person, refused) with the
      calls of each hour, and what it is (kind, group and its address, whom it acts as, who made
      it, read only, calls a minute, made, ends, last used);
    * `calls/1`: its calls, the hub's call log kept to it (`fixed_filters`), live;
    * `key/1`: its key's first letters (the key itself is never shown again), what rotating and
      revoking do, and why it was last changed or revoked.

  ## Test ids

  `hub-client-overview`, `hub-client-number-<calls|answered|asked|refused>`, `hub-client-facts`,
  `hub-client-calls`, `hub-client-key`, `hub-client-prefix`, `hub-client-revoked`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaAutomation.{HubCall, People}
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Hub.Cells

  @card "rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]"

  @doc "The Overview tab."
  def overview(assigns) do
    client = assigns.record
    numbers = assigns.context[:numbers]

    assigns =
      assigns
      |> assign(:numbers, (numbers && numbers.ok? && numbers.result) || nil)
      |> assign(:facts, facts(client, assigns.context[:origin] || ""))

    ~H"""
    <div class="flex flex-col gap-4" data-testid="hub-client-overview">
      <div class="grid grid-cols-4 gap-3 max-[980px]:grid-cols-2">
        <Components.stat_tile
          label={gettext("Calls today")}
          value={(@numbers && @numbers.calls) || "—"}
          testid="hub-client-number-calls"
        />
        <Components.stat_tile
          label={gettext("Answered")}
          value={(@numbers && @numbers.answered) || "—"}
          tone={:ok}
          testid="hub-client-number-answered"
        />
        <Components.stat_tile
          label={gettext("Asked a person")}
          value={(@numbers && @numbers.asked) || "—"}
          tone={:warn}
          testid="hub-client-number-asked"
        />
        <Components.stat_tile
          label={gettext("Refused")}
          value={(@numbers && @numbers.refused) || "—"}
          tone={:bad}
          testid="hub-client-number-refused"
        />
      </div>
      <section :if={@numbers} class={[card(), "px-5 py-4"]}>
        <div class="text-[10.5px] font-bold uppercase tracking-[0.1em] text-[#5c5a54]">
          {gettext("Calls of each hour, the last 24 hours")}
        </div>
        <div class="mt-2 flex h-10 items-end gap-0.5" aria-hidden="true">
          <span
            :for={bar <- @numbers.bars}
            class="flex-1 rounded-[2px] bg-[#b9b6f2]"
            style={"height: #{height(bar, @numbers.bars)}px"}
          ></span>
        </div>
      </section>
      <section class={[card(), "p-5"]} data-testid="hub-client-facts">
        <Components.drawer_section title={gettext("What it is")}>
          <Components.drawer_rows rows={@facts} mono={[gettext("Address"), gettext("Key starts")]} />
        </Components.drawer_section>
      </section>
    </div>
    """
  end

  defp height(0, _bars), do: 2

  defp height(bar, bars) do
    top = Enum.max(bars)
    max(2, div(bar * 40, max(top, 1)))
  end

  defp facts(client, origin) do
    [
      {gettext("Kind"), Cells.kind_text(client)},
      {gettext("State"), client |> Cells.state() |> Cells.state_text()},
      {gettext("Tool group"), client.group},
      {gettext("Address"), Facts.address(origin, client.group)},
      {gettext("It acts as"), Cells.who(client)},
      {gettext("Made by"), made_by(client)},
      {gettext("Calls a minute, at most"), to_string(client.calls_a_minute)},
      {gettext("Made"), day(client.inserted_at)},
      {gettext("Ends"), day(client.ends_at)},
      {gettext("Last used"), Cells.used_text(client)},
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
    <section class="rounded-2xl bg-[#17161a] px-5 py-[18px] text-white" data-testid="hub-client-calls">
      <h2 class="m-0 text-[13px] font-bold text-white">{gettext("Its calls, as they happen")}</h2>
      <p class="m-0 mt-1 text-[11.5px] font-medium text-[#b3b0a8]">
        {gettext("Kept 30 days. Press a line to see what it asked and how it ended.")}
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
    </section>
    """
  end

  @doc "The Key and access tab."
  def key(assigns) do
    ~H"""
    <section class={[card(), "flex flex-col gap-4 p-5"]} data-testid="hub-client-key">
      <Components.drawer_section title={gettext("Its key")}>
        <div class="rounded-xl bg-[#17161a] px-[13px] py-[11px]">
          <span
            class={[Components.mono_font(), "text-[13px] text-[#e8e6f0]"]}
            data-testid="hub-client-prefix"
          >
            {(@record.prefix && @record.prefix <> "…") || "—"}
          </span>
        </div>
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
        title: gettext("Only the tool group {$group}", group: client.group),
        note: gettext("At most {$count} calls a minute.", count: client.calls_a_minute),
        tone: :mute
      }
    ]
  end

  defp card, do: @card
end
