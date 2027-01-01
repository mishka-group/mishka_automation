# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.ServerTabs do
  @moduledoc """
  One outside server of the MCP hub's own tabs (#66, #183, design board Server), each a `:tab`
  part of `automation.hub.server` (`MishkaAutomation.Hooks.HubPage`) drawn with the server as
  `record` and `%{actor:, site_id:, record:, sign_ins:, signed_in?:, heads:, tools:}` as its context
  (`sign_ins`, how many people signed in there, for a server where each person signs in; `heads`,
  the keys of the head's buttons the reader has, so a tab draws a button only for who may press it;
  `tools`, its hub tools, `MishkaAutomation.Hub.Servers.hub_tools/1`):

    * `banner/1` and `tiles/1`, over the tabs: what stands in its way now (grey when it is paused,
      with why and Turn it on, or removed, with why; amber while it answers slowly or its last
      checks failed, rose while it does not answer, each with Try again now, the head's Check now);
      its tools by what an agent may do with them, and three numbers of the day (Calls today, Usual
      wait, Asked a person, `MishkaAutomation.Hub.Numbers.of/3` with `server:`, one aggregate read,
      handed in the context's `numbers`);
    * `overview/1`: its last error; what it is (address, kind, sign-in, who is signed in, tool
      names, group, protocol, who added it, a link to them for a reader who may open it); its calls
      of each hour; and its last health checks (when, answered, slow or missed, how long, the
      failure's sentence; the server's own `checks`, so no read of their own) with Check now;
    * `tools/1`: its tools (`MishkaAutomationWeb.Hub.ServerTools`), with Refresh its tools;
    * `sign_ins/1`: for a server where each person signs in, whether the reader is signed in, how
      many people are, and each person's sign-in (`MishkaAutomation.HubSignIn`'s gervaz table, live)
      with End the sign-in, which asks first;
    * `key/1`: for a server with one shared key, where the key starts, the header it goes in and
      who changed it last, with Rotate the key; and what a shared key means;
    * `calls/1`: its calls, the hub's call log kept to its tools, live, with All, Answered, Asked a
      person and Refused or failed (`MishkaAutomationWeb.Hub.CallsBlock`);
    * `safety/1`: how the hub keeps it safe, and its limits with Change the limits.

  `kept_safe/1` is drawn on an inside server's page too.

  ## Test ids

  `hub-server-overview`, `hub-server-numbers`, `hub-server-bars`, `hub-server-banner` (with
  `data-tone`), `hub-server-try-again`, `hub-server-turn-on`,
  `hub-server-number-<tools|calls|wait|asked>`, `hub-server-facts`, `hub-server-added-by`,
  `hub-server-error`, `hub-server-checks`, `hub-server-check` (with `data-outcome`),
  `hub-server-checks-empty`, `hub-server-check-now`, `hub-server-refresh-now`, `hub-server-key`,
  `hub-server-key-rotate`, `hub-server-sign-ins`, `hub-server-calls`, `hub-server-safety`,
  `hub-server-description` (an API's file, with `hub-server-description-elsewhere` and
  `hub-server-description-asks`), `hub-server-kept-safe`, `hub-server-limits`, `hub-server-limits-change`; the tools' own in
  `MishkaAutomationWeb.Hub.ServerTools`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaAutomation.Hub.Servers
  alias MishkaAutomation.Hub.Servers.OpenApi
  alias MishkaAutomation.Hub.Servers.OpenApi.Description
  alias MishkaAutomation.{HubServer, HubSignIn, People}
  alias MishkaAutomation.SiteClock
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Hub.{CallsBlock, Cells, Sections, ServerCells, ServerTools}
  alias MishkaAutomationWeb.Settings.Frame
  alias MishkaCmsCore.Localized
  alias MishkaCmsCore.Runtime.Idna
  alias Phoenix.LiveView.JS

  @card "rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]"

  @doc """
  The four numbers of the day over the tabs, as the design puts them: its `tools` with a `note`
  (`tools_note/2`), and `numbers`, the `Phoenix.LiveView.AsyncResult` of
  `MishkaAutomation.Hub.Numbers.of/3` for the server, an outside or an inside one.
  """
  attr(:tools, :integer, required: true)
  attr(:note, :string, required: true)
  attr(:numbers, :any, default: nil)

  def tiles(assigns) do
    numbers = assigns.numbers
    assigns = assign(assigns, :numbers, (numbers && numbers.ok? && numbers.result) || nil)

    ~H"""
    <div class="grid grid-cols-4 gap-3.5 max-[980px]:grid-cols-2" data-testid="hub-server-numbers">
      <Components.stat_tile
        label={gettext("Tools")}
        value={@tools}
        note={@note}
        testid="hub-server-number-tools"
      />
      <Components.stat_tile
        label={gettext("Calls today")}
        value={(@numbers && @numbers.calls) || "—"}
        note={answered_note(@numbers)}
        testid="hub-server-number-calls"
      />
      <Components.stat_tile
        label={gettext("Usual wait")}
        value={wait_text(@numbers)}
        note={gettext("the middle of its latest calls")}
        testid="hub-server-number-wait"
      />
      <Components.stat_tile
        label={gettext("Asked a person")}
        value={(@numbers && @numbers.asked) || "—"}
        note={gettext("today, before an outside action")}
        testid="hub-server-number-asked"
      />
    </div>
    """
  end

  @doc """
  The note of an outside server's tools, `tools` its hub tools: "28 read, 11 act, 1 never", or
  that it is paused or removed.
  """
  @spec tools_note(map(), [map()]) :: String.t()
  def tools_note(%{removed_at: %DateTime{}}, _tools), do: gettext("none on the hub any more")
  def tools_note(%{health: :paused}, _tools), do: gettext("off the hub while it is paused")
  def tools_note(server, tools), do: standing_note(tools, server.site_id)

  @doc """
  `tools` by what an agent may do with them on `site_id`: "28 read, 11 act, 1 never", from the
  settings in memory.
  """
  @spec standing_note([map()], String.t() | nil) :: String.t()
  def standing_note(tools, site_id) do
    choices = Facts.tool_choices(site_id)

    {offered, never} =
      Enum.split_with(tools, &(Facts.tool_standing(&1, choices) in [:alone, :ask]))

    {reads, acts} = Enum.split_with(offered, &(&1.risk == :read))

    gettext("{$reads} read, {$acts} act, {$never} never",
      reads: length(reads),
      acts: length(acts),
      never: length(never)
    )
  end

  defp answered_note(%{calls: calls, answered: answered}) when calls > 0,
    do: gettext("{$percent}% answered", percent: div(answered * 100, calls))

  defp answered_note(_numbers), do: gettext("nothing yet today")

  @doc "The Overview tab."
  def overview(assigns) do
    server = assigns.record

    assigns =
      assigns
      |> assign(:facts, facts(server, assigns.context))
      |> assign(:heads, assigns.context[:heads] || [])

    ~H"""
    <div class="flex flex-col gap-4" data-testid="hub-server-overview">
      <Components.drawer_note
        :if={@record.last_error && is_nil(@record.removed_at)}
        tone={:danger}
        testid="hub-server-error"
      >
        {@record.last_error}
      </Components.drawer_note>
      <div class="grid grid-cols-12 items-start gap-4">
        <Components.block
          title={gettext("What it is")}
          sub={
            gettext(
              "The hub talks to it for every caller. A caller never gets its address or its key."
            )
          }
          span={7}
          testid="hub-server-facts"
        >
          <Components.facts rows={@facts} mono={[gettext("Address"), gettext("Tool names")]} />
        </Components.block>
        <.hours numbers={@context[:numbers]} sub={bars_text(@record)} />
        <.description :if={@record.spec} server={@record} facts={@record.spec_facts} />
        <.checks server={@record} check?={"check" in @heads} />
      </div>
    </div>
    """
  end

  attr(:server, :map, required: true)
  attr(:facts, :map, required: true, doc: "the server's `spec_facts`, nil until it was read")

  # What the last read found in an API's description, in the service's own words.
  defp description(assigns) do
    assigns = assign(assigns, :rows, description_rows(assigns.server, assigns.facts || %{}))

    ~H"""
    <Components.block
      title={gettext("Its OpenAPI file")}
      sub={gettext("The hub reads the tools from it. The words are the service's own.")}
      span={7}
      testid="hub-server-description"
    >
      <Components.facts rows={@rows} mono={[gettext("File")]} />
      <div :if={@facts} class="flex flex-col gap-2.5 px-5 pb-4 pt-1">
        <Components.drawer_note
          :if={@facts["names"] not in [nil, []]}
          tone={:info}
          testid="hub-server-description-elsewhere"
        >
          {gettext("The file names another address: {$names}. Calls go only to {$address}.",
            names: Enum.join(@facts["names"], ", "),
            address: Idna.display(@server.url)
          )}
        </Components.drawer_note>
        <Components.drawer_note
          :if={asks_other_key?(@server, @facts["asks"])}
          tone={:warn}
          testid="hub-server-description-asks"
        >
          {gettext(
            "The file asks for a key in the header {$header}, and calls do not send one there.",
            header: @facts["asks"]
          )}
        </Components.drawer_note>
        <Components.drawer_note
          :if={@facts["typed"] not in [nil, []]}
          tone={:info}
          testid="hub-server-description-typed"
        >
          {gettext("Its address already says {$names}, so no tool takes that as an input.",
            names: Enum.join(@facts["typed"], ", ")
          )}
        </Components.drawer_note>
        <Components.drawer_list
          :if={@facts["reasons"] not in [nil, []]}
          items={
            for %{"name" => name, "why" => why} <- @facts["reasons"],
                do: %{title: name, note: Description.reason(why), tone: :warn}
          }
        />
      </div>
    </Components.block>
    """
  end

  defp description_rows(server, facts) do
    [
      {gettext("File"), Idna.display(server.spec)},
      {gettext("Describes"), described(facts)},
      {gettext("Operations"), operations_text(facts)}
    ]
  end

  defp described(facts) do
    case Enum.reject([facts["title"], facts["version"]], &is_nil/1) do
      [] -> "—"
      words -> Enum.join(words, " ")
    end
  end

  defp operations_text(%{"listed" => listed, "left" => 0}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 operation}}\n* {{{$count} operations}}",
        count: listed
      )

  defp operations_text(%{"listed" => listed, "left" => left}),
    do:
      gettext("{$count :number} operations, {$left :number} of them cannot be a tool",
        count: listed,
        left: left
      )

  defp operations_text(_unread), do: "—"

  defp asks_other_key?(_server, nil), do: false
  defp asks_other_key?(%{auth: "none"}, _header), do: true

  defp asks_other_key?(%{key_header: own}, header),
    do: String.downcase(own || "authorization") != String.downcase(header)

  attr(:numbers, :any, required: true, doc: "the `AsyncResult` of `Numbers.of/3`, or nil")
  attr(:sub, :string, required: true)

  @doc "A server's calls of each of the last 24 hours, once they are read."
  def hours(assigns) do
    numbers = assigns.numbers
    assigns = assign(assigns, :read, (numbers && numbers.ok? && numbers.result) || nil)

    ~H"""
    <Components.block
      :if={@read}
      title={gettext("Calls, last 24 hours")}
      sub={@sub}
      span={5}
      testid="hub-server-bars"
    >
      <Components.spark
        bars={@read.bars}
        from={SiteClock.text(@read.first_hour, "%H:00")}
        to={gettext("now")}
      />
    </Components.block>
    """
  end

  defp bars_text(%{removed_at: %DateTime{}}), do: gettext("Removed: nothing is sent.")
  defp bars_text(%{health: :paused}), do: gettext("Paused: nothing is sent.")

  defp bars_text(%{health: :unreachable}),
    do: gettext("It does not answer, so nothing is sent until it does.")

  defp bars_text(_server), do: gettext("Each bar is one hour.")

  attr(:server, :map, required: true)
  attr(:numbers, :any, default: nil)
  attr(:heads, :list, default: [], doc: "the keys of the head's buttons the reader has")

  @doc """
  Grey while the server is paused, with why and Turn it on, or removed, with why. Amber while the
  server answers slowly or its last checks or calls failed (how many, and at which one the hub
  stops calling it), rose while it does not answer, with when the hub asks it next; each with Try again now, the head's Check now. Over the numbers, on every tab. Not answering, it also says how many
  steps of the site's workflows call its tools (`numbers`' `waiting`,
  `MishkaAutomation.Hub.Numbers.server_steps/2`), once read.
  """
  def banner(%{server: %{removed_at: %DateTime{}}} = assigns) do
    ~H"""
    <.band
      tone={:removed}
      title={gettext("Removed from the hub")}
      text={
        gettext(
          "Its tools are gone for every caller, and its key and sign-ins are deleted. Its calls stay in the log. To use it again, add the server on the hub."
        )
      }
      why={
        gettext("Removed {$when}: {$why}", when: day(@server.removed_at), why: @server.removed_why)
      }
    />
    """
  end

  def banner(%{server: %{health: :paused}} = assigns) do
    ~H"""
    <.band
      tone={:paused}
      title={gettext("Paused")}
      text={
        gettext(
          ".input {$count :number}\n.match $count\none {{Its 1 tool is off the hub. A call to it is refused at once.}}\n* {{Its {$count} tools are off the hub. A call to one of them is refused at once.}}",
          count: length(@server.tools || [])
        )
      }
      why={@server.paused_why && gettext("Paused: {$why}", why: @server.paused_why)}
    >
      <Components.action_button
        :if={"resume" in @heads}
        phx-click={JS.push("head_resume")}
        class="h-10!"
        data-testid="hub-server-turn-on"
      >
        {gettext("Turn it on")}
      </Components.action_button>
    </.band>
    """
  end

  def banner(%{server: %{health: health, failures: failures, removed_at: nil} = server} = assigns)
      when health in [:slow, :unreachable] or
             (health == :healthy and is_integer(failures) and failures > 0) do
    assigns =
      assign(assigns,
        tone: tone(server),
        waiting: waiting(assigns[:numbers]),
        next: next_check(server)
      )

    ~H"""
    <.band tone={@tone} title={banner_title(@tone)} text={banner_text(@tone, @server)}>
      <:more>
        <span :if={@waiting} data-testid="hub-server-waiting" data-steps={@waiting.steps}>
          {Sections.waiting_text(@waiting)}
        </span>
        <span :if={@next} data-testid="hub-server-next-check">{@next}</span>
      </:more>
      <Components.action_button
        :if={"check" in @heads}
        phx-click={JS.push("head_check")}
        phx-disable-with={gettext("Checking…")}
        class="h-10!"
        data-testid="hub-server-try-again"
      >
        {gettext("Try again now")}
      </Components.action_button>
    </.band>
    """
  end

  def banner(%{server: %{auth: "key", refused_at: %DateTime{}, removed_at: nil}} = assigns) do
    ~H"""
    <.band
      tone={:refused}
      title={gettext("It refused the hub's key")}
      text={
        gettext(
          "The server refused the key at {$when}. It answers, so its tools stay. This line goes after the next call that works, or with a new key on its Key tab.",
          when: day(@server.refused_at)
        )
      }
    />
    """
  end

  def banner(assigns), do: ~H""

  @doc """
  The band over a record's tabs that says how it stands: `:paused`, `:removed` and
  `:ended` in grey, `:failing` and `:slow` in amber, anything else in rose, with `why` under its text and its way out inside. One
  client's page draws it too (`MishkaAutomationWeb.Hub.ClientTabs.banner/1`).
  """
  attr(:tone, :atom, required: true)
  attr(:title, :string, required: true)
  attr(:text, :string, required: true)
  attr(:why, :string, default: nil)
  attr(:testid, :string, default: "hub-server-banner")
  slot(:more)
  slot(:inner_block)

  def band(assigns) do
    ~H"""
    <section
      class={[
        "mk-in flex flex-wrap items-center gap-3 rounded-2xl border px-[18px] py-3.5",
        banner_class(@tone)
      ]}
      role="status"
      data-testid={@testid}
      data-tone={@tone}
    >
      <span class={[
        "flex h-9 w-9 flex-none items-center justify-center rounded-[11px]",
        banner_tile(@tone)
      ]}>
        <Components.glyph name={banner_icon(@tone)} size={18} />
      </span>
      <div class="min-w-0 flex-[1_1_380px]">
        <div class={["text-[15px] font-semibold text-[#17161a]", Components.space_font()]}>
          {@title}
        </div>
        <div class="mt-[3px] text-[12.5px] font-medium leading-[1.55] text-[#5c5a54]">
          {@text} {render_slot(@more)}
        </div>
        <div
          :if={@why}
          class="mt-[3px] text-[12.5px] font-bold leading-[1.55] text-[#3a382f] [overflow-wrap:anywhere]"
          data-testid={@testid <> "-why"}
        >
          {@why}
        </div>
      </div>
      {render_slot(@inner_block)}
    </section>
    """
  end

  # Failures that have not opened the breaker yet stand before a slow answer, which is older.
  defp tone(%{health: :unreachable}), do: :unreachable
  defp tone(%{failures: failures}) when is_integer(failures) and failures > 0, do: :failing
  defp tone(_answers), do: :slow

  defp waiting(%Phoenix.LiveView.AsyncResult{ok?: true, result: %{waiting: %{} = waiting}}),
    do: waiting

  defp waiting(_unread), do: nil

  defp banner_class(tone) when tone in [:slow, :failing], do: "border-[#f0e1b8] bg-[#fffdf6]"

  defp banner_class(tone) when tone in [:paused, :removed, :ended],
    do: "border-[#e4e2dc] bg-[#f6f5f2]"

  defp banner_class(_unreachable), do: "border-[#f0d5dc] bg-[#fdf4f6]"

  defp banner_tile(tone) when tone in [:slow, :failing], do: "bg-[#fbf0e3] text-[#8a5a00]"

  defp banner_tile(tone) when tone in [:paused, :removed, :ended],
    do: "bg-[#eceae4] text-[#5c5a54]"

  defp banner_tile(_unreachable), do: "bg-[#fbe3e8] text-[#a23a52]"

  defp banner_icon(tone) when tone in [:slow, :ended], do: "clock"
  defp banner_icon(:paused), do: "pause"
  defp banner_icon(:removed), do: "trash"
  defp banner_icon(_unreachable), do: "warn"

  defp banner_title(:slow), do: gettext("It answers slowly")
  defp banner_title(:failing), do: gettext("Its last answers failed")
  defp banner_title(_unreachable), do: gettext("It does not answer")

  defp banner_text(:failing, %{failures: failures, stop_after: most}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{It failed once. Calls still go through; after {$most} failures in a row the hub stops calling it, and its tools wait until it answers again.}}\n* {{It failed {$count} times in a row. Calls still go through; after {$most} the hub stops calling it, and its tools wait until it answers again.}}",
        count: failures,
        most: most
      )

  defp banner_text(:slow, %{last_ms: ms}) when is_integer(ms),
    do: gettext("Its last answer took {$ms} ms. Calls still go through.", ms: ms)

  defp banner_text(:slow, _server),
    do: gettext("Calls still go through.")

  defp banner_text(:unreachable, %{failures: failures}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{It did not answer, so the hub does not call it. Its tools wait until it answers again.}}\n* {{It failed {$count} times in a row, so the hub stopped calling it. Its tools wait until it answers again.}}",
        count: failures
      )

  # When the hub asks a server that is down again, by itself.
  defp next_check(%{health: :unreachable, retry_at: %DateTime{} = at} = server),
    do:
      gettext(
        "The hub asks it again at {$time}, less often the longer it is down. A call of its tools asks it sooner, once every {$seconds} seconds at most.",
        time: SiteClock.text(at, "%H:%M"),
        seconds: server.try_again_after
      )

  defp next_check(_server), do: nil

  attr(:server, :map, required: true)
  attr(:check?, :boolean, required: true)

  # The last health checks, newest first, from the server's own `checks`.
  defp checks(assigns) do
    ~H"""
    <Components.block
      title={gettext("Health checks")}
      sub={
        gettext(
          ".input {$minutes :number}\n.match $minutes\none {{The hub asks it every minute. {$count} misses in a row open the circuit breaker.}}\n* {{The hub asks it every {$minutes} minutes. {$count} misses in a row open the circuit breaker.}}",
          minutes: HubServer.check_minutes(),
          count: @server.stop_after
        )
      }
      testid="hub-server-checks"
    >
      <:actions>
        <Components.action_button
          :if={@check?}
          phx-click={JS.push("head_check")}
          phx-disable-with={gettext("Checking…")}
          data-testid="hub-server-check-now"
        >
          {gettext("Check now")}
        </Components.action_button>
      </:actions>
      <div
        :if={@server.checks == []}
        class="mx-5 mb-4 rounded-xl border border-dashed border-[#e1dfd8] px-4 py-5 text-center text-xs font-medium text-[#6f6d68]"
        data-testid="hub-server-checks-empty"
      >
        {gettext("No check yet. The first one runs within a minute.")}
      </div>
      <div :if={@server.checks != []} class="flex flex-col gap-2 px-5 pb-4">
        <div
          :for={check <- @server.checks}
          class="flex flex-wrap items-start gap-2.5 rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3 py-2.5"
          data-testid="hub-server-check"
          data-outcome={check["outcome"]}
        >
          <span class={["mt-[5px] size-2 flex-none rounded-full", check_dot(check["outcome"])]}></span>
          <span class={[
            "min-w-0 flex-[1_1_200px] text-[12.5px] font-bold leading-[1.45]",
            check_tone(check["outcome"])
          ]}>
            {check_text(check)}
          </span>
          <span class={[
            Components.mono_font(),
            "mt-0.5 whitespace-nowrap text-[10.5px] font-semibold text-[#6f6d68]"
          ]}>
            {check_time(check["at"])}
          </span>
        </div>
      </div>
    </Components.block>
    """
  end

  defp check_dot("answered"), do: "bg-[#1f9d6b]"
  defp check_dot("slow"), do: "bg-[#e0a23a]"
  defp check_dot(_missed), do: "bg-[#c8546d]"

  defp check_tone("answered"), do: "text-[#17161a]"
  defp check_tone("slow"), do: "text-[#8a5a00]"
  defp check_tone(_missed), do: "text-[#a23a52]"

  defp check_text(%{"outcome" => "missed", "error" => error}) when is_binary(error), do: error
  defp check_text(%{"outcome" => "missed"}), do: gettext("No answer.")
  defp check_text(%{"ms" => ms}), do: gettext("Answered in {$ms} ms", ms: ms)

  defp check_time(at) when is_binary(at) do
    case DateTime.from_iso8601(at) do
      {:ok, at, _offset} -> SiteClock.text(at, "%H:%M")
      {:error, _reason} -> "—"
    end
  end

  defp check_time(_at), do: "—"

  defp wait_text(%{usual_ms: ms}) when is_integer(ms), do: gettext("{$ms} ms", ms: ms)
  defp wait_text(_numbers), do: "—"

  defp facts(server, context) do
    [
      {gettext("Address"), Idna.display(server.url)},
      {gettext("Kind"), ServerCells.kind_text(server.kind)},
      {gettext("How callers sign in"), ServerCells.auth_text(server.auth)},
      {gettext("Signed in"), signed_in(server, context[:sign_ins] || 0)},
      {gettext("Tool names"), "outside:" <> server.prefix <> ":…"},
      {gettext("Tool group"), Facts.group_label(server.group)},
      {gettext("Protocol"), protocol(server)},
      {gettext("Tools read"), day(server.tools_read_at)},
      {gettext("Last checked"), day(server.checked_at)},
      {gettext("Added by"), added_by(server, context[:actor])},
      {gettext("Added"), day(server.inserted_at)}
    ]
  end

  defp protocol(%{spec_facts: %{"openapi" => version}}),
    do: gettext("OpenAPI {$version} over HTTPS", version: version)

  defp protocol(server), do: server.protocol_version || "—"

  defp signed_in(%{auth: "key"}, _count), do: gettext("every caller, with one shared key")

  defp signed_in(%{auth: auth}, count) do
    case Servers.per_person?(auth) do
      true ->
        gettext(".input {$count :number}\n.match $count\none {{1 person}}\n* {{{$count} people}}",
          count: count
        )

      false ->
        gettext("nobody has to")
    end
  end

  defp added_by(server, viewer) do
    Cells.person_link(%{
      __changed__: nil,
      id: server.added_by_id,
      name: added_name(server) || "—",
      viewer: viewer,
      testid: "hub-server-added-by"
    })
  end

  @doc "Who added the server, as its reader may see them, or nil when the account is gone."
  @spec added_name(map()) :: String.t() | nil
  def added_name(%{added_by_id: nil}), do: nil
  def added_name(server), do: name_of(server, :added_by, :added_by_text)

  # A site reads the name as its reader may see it (`PersonText`), All sites the account itself.
  defp name_of(server, person, text) do
    case {Map.get(server, text), Map.get(server, person)} do
      {name, _account} when is_binary(name) and name != "" -> name
      {_none, %{email: email} = account} when not is_nil(email) -> People.display(account)
      _unread -> nil
    end
  end

  @doc "The Tools tab: `MishkaAutomationWeb.Hub.ServerTools` on what the server listed."
  def tools(assigns) do
    server = assigns.record

    assigns =
      assigns
      |> assign(:heads, assigns.context[:heads] || [])
      |> assign(:gone?, match?(%DateTime{}, server.removed_at))

    ~H"""
    <.live_component
      module={ServerTools}
      id="hub-server-tools"
      actor={@context.actor}
      site_id={@record.site_id}
      tools={@context.tools}
      confirm?={!@gone?}
      off?={@record.health == :paused}
      empty={
        (@gone? && gettext("The server was removed, so the hub lists none of its tools.")) ||
          no_tool(@record)
      }
    >
      <:actions>
        <Components.action_button
          :if={"refresh" in @heads}
          icon="refresh"
          phx-click={JS.push("head_refresh")}
          phx-disable-with={gettext("Reading its tools…")}
          data-testid="hub-server-refresh-now"
        >
          {gettext("Refresh its tools")}
        </Components.action_button>
        <Components.action_button
          :if={"pick" in @heads}
          icon="sliders"
          phx-click={JS.push("head_pick")}
          data-testid="hub-server-pick-tools"
        >
          {gettext("Pick its tools")}
        </Components.action_button>
      </:actions>
    </.live_component>
    """
  end

  defp no_tool(%{health: :reading, picked: [_one | _more]}),
    do: gettext("The hub reads its tools now.")

  defp no_tool(%{picked: [_one | _more]}),
    do: gettext("None of the operations picked can be a tool now. Pick others.")

  defp no_tool(%{spec_facts: %{"listed" => listed, "left" => left}, picked: picked}) do
    case is_list(picked) or listed - left > OpenApi.without_picking() do
      true ->
        gettext(
          ".input {$count :number}\n.match $count\none {{Its file lists 1 operation. Pick it to make it a tool.}}\n* {{Its file lists {$count} operations. Pick the ones that become tools.}}",
          count: listed
        )

      false ->
        gettext("No operation of its file can be a tool. Overview says why.")
    end
  end

  defp no_tool(_server), do: gettext("No tool read yet. Refresh its tools to read them now.")

  @doc "The Sign-ins tab."
  def sign_ins(assigns) do
    assigns =
      assigns
      |> assign(:mine?, assigns.context[:signed_in?] == true)
      |> assign(:count, assigns.context[:sign_ins] || 0)

    ~H"""
    <section class={[card(), "flex flex-col gap-4 p-5"]} data-testid="hub-server-sign-ins">
      <Components.drawer_section title={gettext("Each person signs in")}>
        <p class="m-0 text-[12.5px] font-medium leading-[1.55] text-[#3a382f]">
          {gettext(
            "A call to this server runs as the person who makes it, with their own account there. Until a person signs in, they do not see its tools."
          )}
        </p>
      </Components.drawer_section>
      <Components.drawer_note tone={(@mine? && :ok) || :info}>
        {(@mine? && gettext("You are signed in here.")) ||
          gettext("You are not signed in here. Press Sign in at the top.")}
      </Components.drawer_note>
      <Components.drawer_rows rows={[{gettext("People signed in"), Localized.number(@count)}]} />
      <.live_component
        module={MishkaGervaz.Table.Web.Live}
        id="hub-server-sign-ins-table"
        resource={HubSignIn}
        current_user={@context.actor}
        fixed_filters={%{server: @record.id}}
      />
    </section>
    """
  end

  @doc "The Key tab of a server that signs every call in with one shared key."
  def key(assigns) do
    assigns =
      assigns
      |> assign(:rotate?, "rotate_key" in (assigns.context[:heads] || []))
      |> assign(:rows, key_rows(assigns.record))

    ~H"""
    <div class="grid grid-cols-12 items-start gap-4" data-testid="hub-server-key">
      <Components.block
        title={gettext("The key")}
        sub={gettext("One key for every call. It is sealed on this site.")}
        span={7}
      >
        <:actions>
          <Components.action_button
            :if={@rotate?}
            icon="refresh"
            phx-click={JS.push("head_rotate_key")}
            data-testid="hub-server-key-rotate"
          >
            {gettext("Rotate the key")}
          </Components.action_button>
        </:actions>
        <Components.facts rows={@rows} mono={[gettext("Key starts"), gettext("Sent in")]} />
      </Components.block>
      <Components.block
        title={gettext("What a shared key means")}
        sub={gettext("Know this before you give its tools to an agent.")}
        span={5}
      >
        <Components.drawer_list
          items={[
            %{
              title: gettext("The service cannot tell callers apart"),
              note: gettext("The hub can: every call is logged with its caller"),
              tone: :warn
            },
            %{
              title: gettext("The key never reaches a model or an agent"),
              note: gettext("The hub adds it to the call after the checks"),
              tone: :ok
            },
            %{
              title: gettext("Rotating it takes one save"),
              note: gettext("No workflow and no key of the hub has to change"),
              tone: :ok
            }
          ]}
          roomy
        />
      </Components.block>
    </div>
    """
  end

  defp key_rows(server) do
    [
      {gettext("Kind"), ServerCells.auth_text(server.auth)},
      {gettext("Stored"), gettext("sealed, nobody can read it again")},
      {gettext("Key starts"), (server.key_hint && server.key_hint <> "…") || "—"},
      {gettext("Sent in"), server.key_header || "Authorization"},
      {gettext("Last changed"), key_changed(server)},
      {gettext("Used by"), gettext("every caller that may use a tool of this server")}
    ]
  end

  defp key_changed(%{key_changed_at: %DateTime{} = at} = server) do
    case name_of(server, :key_changed_by, :key_changed_by_text) do
      nil -> day(at)
      who -> gettext("{$when} by {$who}", when: day(at), who: who)
    end
  end

  defp key_changed(_server), do: gettext("not since the server was added")

  @doc """
  Asks the open `tab` of a server's page for its own reads again, on the page's process: the counts
  over its calls, or its tools' calls of the day. Nothing for any other tab.
  """
  @spec reread(map() | nil) :: :ok
  def reread(%{key: "calls"}),
    do: Phoenix.LiveView.send_update(CallsBlock, id: "hub-server-calls", reread: true)

  def reread(%{key: "tools"}),
    do: Phoenix.LiveView.send_update(ServerTools, id: "hub-server-tools", reread: true)

  def reread(_other), do: :ok

  @doc "The Calls tab: the call log kept to this server's tools, with its filter."
  def calls(assigns) do
    assigns =
      assigns
      |> assign(:keep, kept_calls(assigns.record, assigns.context.actor))
      |> assign(:sub, calls_text(assigns.record))

    ~H"""
    <.live_component
      module={CallsBlock}
      id="hub-server-calls"
      actor={@context.actor}
      keep={@keep}
      sub={@sub}
    />
    """
  end

  # Another site's server may have the same prefix, so a master on All sites is held to this one's.
  defp kept_calls(server, %{site_id: nil}),
    do: %{tool: "outside:" <> server.prefix <> ":", of_site: server.site_id}

  defp kept_calls(server, _site), do: %{tool: "outside:" <> server.prefix <> ":"}

  defp calls_text(%{removed_at: %DateTime{}}),
    do: gettext("It is removed, so nothing new comes in.")

  defp calls_text(%{health: :paused}), do: gettext("It is paused, so nothing is sent to it.")

  defp calls_text(%{health: :unreachable}),
    do: gettext("It does not answer, so nothing is sent to it.")

  defp calls_text(_server), do: nil

  # What the server's kind never takes past, as rows; a limit its kind does not set is left out.
  defp limit_rows(limits) do
    [
      limits.max_bytes &&
        {gettext("Largest answer"),
         gettext("{$count} MiB", count: div(limits.max_bytes, 1_048_576))},
      limits.max_tools &&
        {gettext("Most tools it reads"),
         gettext(".input {$count :number}\n.match $count\none {{1 tool}}\n* {{{$count} tools}}",
           count: limits.max_tools
         )}
    ]
    |> Enum.reject(&is_nil/1)
  end

  @doc "The Safety tab."
  def safety(assigns) do
    server = assigns.record

    assigns =
      assigns
      |> assign(:edit?, "edit" in (assigns.context[:heads] || []))
      |> assign(:rows, [
        {gettext("Calls a minute, for one caller"), Localized.number(server.calls_a_minute)},
        {gettext("Give up after"), seconds(server.give_up_after)},
        {gettext("Stop calling it after"), ServerCells.failures_text(server.stop_after)},
        {gettext("Then try again after"), seconds(server.try_again_after)},
        {gettext("Shorten an answer longer than"),
         gettext("{$count :number} tokens", count: server.shorten_after)}
        | limit_rows(Servers.limits(server))
      ])

    ~H"""
    <div class="grid grid-cols-12 items-start gap-4" data-testid="hub-server-safety">
      <.kept_safe signs_in={Servers.per_person?(@record.auth)} api={@record.spec != nil} />
      <Components.block
        title={gettext("Its limits")}
        sub={gettext("The same for every caller.")}
        span={5}
        testid="hub-server-limits"
      >
        <:actions>
          <Components.action_button
            :if={@edit?}
            icon="sliders"
            phx-click="hub_limits"
            data-testid="hub-server-limits-change"
          >
            {gettext("Change the limits")}
          </Components.action_button>
        </:actions>
        <Components.facts rows={@rows} />
      </Components.block>
    </div>
    """
  end

  defp seconds(count),
    do:
      gettext(".input {$count :number}\n.match $count\none {{1 second}}\n* {{{$count} seconds}}",
        count: count
      )

  @doc """
  "How it is kept safe": what the hub does in each case, for an outside server (`signs_in` says
  each person signs in there, `api` that it is one with an OpenAPI file) or, with `inside`, for a
  part of the site.
  """
  attr(:signs_in, :boolean, default: false)
  attr(:api, :boolean, default: false)
  attr(:inside, :boolean, default: false)
  attr(:span, :integer, default: 7)

  def kept_safe(assigns) do
    assigns = assign(assigns, :rows, safe_rows(assigns))

    ~H"""
    <Components.block
      title={gettext("How it is kept safe")}
      sub={gettext("The hub decides, the server only answers.")}
      span={@span}
      testid="hub-server-kept-safe"
    >
      <div class="flex flex-col pb-2">
        <div
          :for={{what, does, tone} <- @rows}
          class="flex flex-wrap items-center justify-between gap-x-3 gap-y-1.5 border-t border-[#f0efea] px-5 py-2.5"
        >
          <span class="min-w-0 flex-[1_1_220px] text-[12.5px] font-bold text-[#17161a]">{what}</span>
          <Frame.pill tone={tone} label={does} />
        </div>
      </div>
    </Components.block>
    """
  end

  defp safe_rows(%{inside: true}),
    do: [
      {gettext("A tool that is not on the list"), gettext("Cannot be called"), :bad},
      {gettext("A person without its permission"), gettext("Does not see the tool"), :bad},
      {gettext("A caller over its calls a minute"), gettext("Refused, told when to retry"),
       :warn},
      {gettext("An answer that is too long"), gettext("Is cut, and says so"), :mute},
      {gettext("A tool the site turned off"), gettext("Leaves the hub at once"), :warn}
    ]

  defp safe_rows(%{signs_in: signs_in, api: api}) do
    [
      {gettext("A tool that is not on the list"), gettext("Cannot be called"), :bad},
      signs_in &&
        {gettext("A person without a sign-in"), gettext("Sees none of its tools"), :bad},
      {gettext("An address inside your network"), gettext("Is never called"), :bad},
      api && {gettext("Another address its file names"), gettext("Is never called"), :bad},
      api &&
        {gettext("A call sent on to another address"), gettext("Is not followed"), :bad},
      {gettext("A caller over its rate limit"), gettext("Refused, told when to retry"), :warn},
      {gettext("A long answer"), gettext("Is shortened for the model"), :mute},
      {gettext("It stops answering"), gettext("Marked slow, then off by itself"), :warn},
      {gettext("Its key and a person's sign-in"), gettext("Sealed, never in a log"), :ok},
      {gettext("An answer that tries to give orders"),
       gettext("Passed as data, never as instructions"), :ok}
    ]
    |> Enum.filter(& &1)
  end

  defp day(%DateTime{} = at), do: SiteClock.full(at)
  defp day(_none), do: "—"

  defp card, do: @card
end
