# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.ServerTabs do
  @moduledoc """
  One outside server of the MCP hub's own tabs (#66, #183, design board Server), each a `:tab`
  part of `automation.hub.server` (`MishkaAutomation.Hooks.HubPage`) drawn with the server as
  `record` and `%{actor:, site_id:, record:, sign_ins:}` as its context (`sign_ins`, how many
  people signed in there, for a server where each person signs in):

    * `banner/1` and `tiles/1`, over the tabs: an amber banner while it answers slowly or its
      last checks failed, a rose one while it does not answer, each with Try again now (the head's Check now); its four numbers of
      the day (Tools, Calls today, Usual wait, Asked a person, `MishkaAutomation.Hub.Numbers.of/3`
      with `server:`, one aggregate read, handed in the context's `numbers`);
    * `overview/1`: its last error; what it is (kind, address, sign-in, tool names, group,
      protocol, who added it); its calls of each hour; and its last health checks (when, answered,
      slow or missed, how long, the failure's sentence; the server's own `checks`, so no read of
      their own) with Check now;
    * `tools/1`: each tool it listed, by its name on the hub, whether it only reads, with Confirm
      for one the server says so of and nobody confirmed yet (ADR 0046), and what it may do on this
      site (alone, ask first, never), each linked to its page in the Library, where the site
      changes it;
    * `sign_ins/1`: for a server where each person signs in, whether the reader is signed in, how
      many people are, and each person's sign-in (`MishkaAutomation.HubSignIn`'s gervaz table, live)
      with End the sign-in, which asks first;
    * `key/1`: for a server with one shared key, where the key starts and the header it goes in;
      Rotate the key at the top gives it a new one;
    * `calls/1`: its calls, the hub's call log kept to its tools, live;
    * `safety/1`: its limits and its circuit breaker, in words.

  ## Test ids

  `hub-server-overview`, `hub-server-numbers`, `hub-server-bars`, `hub-server-banner` (with `data-tone`), `hub-server-try-again`,
  `hub-server-number-<tools|calls|wait|asked>`, `hub-server-facts`, `hub-server-error`,
  `hub-server-checks`, `hub-server-check` (with `data-outcome`), `hub-server-checks-empty`,
  `hub-server-check-now`,
  `hub-server-key`, `hub-server-tools`,
  `hub-server-tool` (with `data-policy`), `hub-server-tool-confirm`, `hub-server-sign-ins`, `hub-server-calls`,
  `hub-server-safety`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaAutomation.Hub.Servers
  alias MishkaAutomation.{HubCall, HubServer, HubSignIn}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Hub.{Sections, ServerCells}
  alias MishkaCmsCore.Runtime.Idna
  alias Phoenix.LiveView.JS

  @card "rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]"

  @doc """
  The four numbers of the day over the tabs, as the design puts them: `numbers` is the
  `Phoenix.LiveView.AsyncResult` of `MishkaAutomation.Hub.Numbers.of/3` for the server.
  """
  attr(:record, :map, required: true)
  attr(:numbers, :any, default: nil)

  def tiles(assigns) do
    numbers = assigns.numbers

    assigns = assign(assigns, :numbers, (numbers && numbers.ok? && numbers.result) || nil)

    ~H"""
    <div class="grid grid-cols-4 gap-3.5 max-[980px]:grid-cols-2" data-testid="hub-server-numbers">
      <Components.stat_tile
        label={gettext("Tools")}
        value={length(@record.tools || [])}
        note={gettext("what it offers the hub")}
        testid="hub-server-number-tools"
      />
      <Components.stat_tile
        label={gettext("Calls today (UTC)")}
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
        note={gettext("today (UTC), before an outside action")}
        testid="hub-server-number-asked"
      />
    </div>
    """
  end

  defp answered_note(%{calls: calls, answered: answered}) when calls > 0,
    do: gettext("{$percent}% answered", percent: div(answered * 100, calls))

  defp answered_note(_numbers), do: gettext("nothing yet today (UTC)")

  @doc "The Overview tab."
  def overview(assigns) do
    server = assigns.record
    numbers = assigns.context[:numbers]

    assigns =
      assigns
      |> assign(:facts, facts(server))
      |> assign(:numbers, (numbers && numbers.ok? && numbers.result) || nil)

    ~H"""
    <div class="flex flex-col gap-4" data-testid="hub-server-overview">
      <Components.drawer_note
        :if={@record.last_error && is_nil(@record.removed_at)}
        tone={:danger}
        testid="hub-server-error"
      >
        {@record.last_error}
      </Components.drawer_note>
      <Components.drawer_note :if={@record.removed_at} tone={:danger}>
        {gettext("Removed {$when}: {$why}", when: day(@record.removed_at), why: @record.removed_why)}
      </Components.drawer_note>
      <Components.drawer_note :if={@record.health == :paused} testid="server-paused-note">
        {gettext("Paused: {$why}", why: @record.paused_why || "—")}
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
        <Components.block
          :if={@numbers}
          title={gettext("Calls, last 24 hours")}
          sub={gettext("Each bar is one hour.")}
          span={5}
          testid="hub-server-bars"
        >
          <Components.spark
            bars={@numbers.bars}
            from={Calendar.strftime(@numbers.first_hour, "%H:00")}
            to={gettext("now")}
          />
        </Components.block>
        <.checks server={@record} />
      </div>
    </div>
    """
  end

  attr(:server, :map, required: true)
  attr(:numbers, :any, default: nil)

  @doc """
  Amber while the server answers slowly or its last checks or calls failed (how many, and at which
  one the hub stops calling it), rose while it does not answer; each with Try again now,
  the head's Check now. Over the numbers, on every tab. Not answering, it also says how many
  steps of the site's workflows call its tools (`numbers`' `waiting`,
  `MishkaAutomation.Hub.Numbers.server_steps/2`), once read.
  """
  def banner(%{server: %{health: health, failures: failures, removed_at: nil} = server} = assigns)
      when health in [:slow, :unreachable] or
             (health == :healthy and is_integer(failures) and failures > 0) do
    assigns = assign(assigns, tone: tone(server), waiting: waiting(assigns[:numbers]))

    ~H"""
    <section
      class={[
        "mk-in flex flex-wrap items-center gap-3 rounded-2xl border px-[18px] py-3.5",
        banner_class(@tone)
      ]}
      role="status"
      data-testid="hub-server-banner"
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
          {banner_title(@tone)}
        </div>
        <div class="mt-[3px] text-[12.5px] font-medium leading-[1.55] text-[#5c5a54]">
          {banner_text(@tone, @server)}
          <span :if={@waiting} data-testid="hub-server-waiting" data-steps={@waiting.steps}>
            {Sections.waiting_text(@waiting)}
          </span>
        </div>
      </div>
      <Components.action_button
        phx-click={JS.push("head_check")}
        phx-disable-with={gettext("Checking…")}
        class="h-10!"
        data-testid="hub-server-try-again"
      >
        {gettext("Try again now")}
      </Components.action_button>
    </section>
    """
  end

  def banner(assigns), do: ~H""

  # Failures that have not opened the breaker yet stand before a slow answer, which is older.
  defp tone(%{health: :unreachable}), do: :unreachable
  defp tone(%{failures: failures}) when is_integer(failures) and failures > 0, do: :failing
  defp tone(_answers), do: :slow

  defp waiting(%Phoenix.LiveView.AsyncResult{ok?: true, result: %{waiting: %{} = waiting}}),
    do: waiting

  defp waiting(_unread), do: nil

  defp banner_class(tone) when tone in [:slow, :failing], do: "border-[#f0e1b8] bg-[#fffdf6]"
  defp banner_class(_unreachable), do: "border-[#f0d5dc] bg-[#fdf4f6]"

  defp banner_tile(tone) when tone in [:slow, :failing], do: "bg-[#fbf0e3] text-[#8a5a00]"
  defp banner_tile(_unreachable), do: "bg-[#fbe3e8] text-[#a23a52]"

  defp banner_icon(:slow), do: "clock"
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

  attr(:server, :map, required: true)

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
          :if={is_nil(@server.removed_at) and @server.health != :paused}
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
      {:ok, at, _offset} -> Calendar.strftime(at, "%H:%M")
      {:error, _reason} -> "—"
    end
  end

  defp check_time(_at), do: "—"

  defp wait_text(%{usual_ms: ms}) when is_integer(ms), do: gettext("{$ms} ms", ms: ms)
  defp wait_text(_numbers), do: "—"

  defp facts(server) do
    [
      {gettext("Kind"), kind(server.kind)},
      {gettext("Address"), Idna.display(server.url)},
      {gettext("How callers sign in"), ServerCells.auth_text(server.auth)},
      {gettext("Key starts"), (server.key_hint && server.key_hint <> "…") || "—"},
      {gettext("Tool names"), "outside:" <> server.prefix <> ":…"},
      {gettext("Tool group"), Facts.group_label(server.group)},
      {gettext("Protocol"), server.protocol_version || "—"},
      {gettext("Tools read"), day(server.tools_read_at)},
      {gettext("Last checked"), day(server.checked_at)},
      {gettext("Added"), day(server.inserted_at)}
    ]
  end

  defp kind(key) do
    case Servers.kind(key) do
      %{label: label} -> Gettext.dgettext(MishkaCmsCore.Gettext, "default", label)
      nil -> key
    end
  end

  @doc "The Tools tab."
  def tools(assigns) do
    server = assigns.record
    policies = StandIns.tool_policies(server.site_id)
    off = StandIns.tools_off(server.site_id)

    rows =
      for tool <- Servers.hub_tools(server) do
        policy =
          case MapSet.member?(off, tool.name) do
            true -> :never
            false -> Map.get(policies, tool.name, tool.default)
          end

        %{tool: tool, policy: policy}
      end

    assigns = assign(assigns, :rows, rows)

    ~H"""
    <section class={[card(), "overflow-hidden"]} data-testid="hub-server-tools">
      <div class="px-5 pt-[18px] pb-3">
        <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
          {gettext("Its tools")}
        </h2>
        <p class="m-0 text-xs font-medium text-[#6f6d68]">
          {gettext(
            "What each may do on this site. Press one to change it in the Library: Alone runs it, Ask first waits for a person, Never hides it."
          )}
        </p>
      </div>
      <div
        :if={@rows == []}
        class="mx-5 mb-4 rounded-xl border border-dashed border-[#e1dfd8] px-4 py-6 text-center text-xs font-medium text-[#6f6d68]"
      >
        {gettext("No tool read yet. Refresh its tools to read them now.")}
      </div>
      <div
        :for={row <- @rows}
        class="mk-row relative grid grid-cols-[minmax(0,1.6fr)_minmax(0,2fr)_170px_110px] items-center gap-3 border-t border-[#f0efea] px-5 py-3 text-inherit no-underline max-[980px]:grid-cols-2"
        data-testid="hub-server-tool"
        data-policy={row.policy}
      >
        <.link
          navigate={Routes.tool_path(row.tool.name, "policy", @record.site_id)}
          class={[
            Components.mono_font(),
            "min-w-0 truncate text-[12px] font-bold text-[#17161a] no-underline after:absolute after:inset-0"
          ]}
        >
          {row.tool.name}
        </.link>
        <span class="min-w-0 truncate text-xs font-medium text-[#6f6d68]">
          {row.tool.summary || "—"}
        </span>
        <span class="text-[11.5px] font-semibold text-[#5c5a54]">
          {reads_text(row.tool)}
          <button
            :if={row.tool.claim.says == :reads and !row.tool.claim.confirmed?}
            type="button"
            phx-click="confirm_reads"
            phx-value-tool={row.tool.name}
            aria-label={gettext("Confirm that {$name} only reads", name: row.tool.name)}
            class="relative z-[1] ml-1 cursor-pointer border-0 bg-transparent p-0 text-[11.5px] font-bold text-[#4f4bcc] max-[980px]:py-3"
            data-testid="hub-server-tool-confirm"
          >
            {gettext("Confirm")}
          </button>
        </span>
        <span class={[
          "rounded-[7px] px-2 py-0.5 text-center text-[11px] font-bold",
          policy_class(row.policy)
        ]}>
          {ServerCells.policy_text(row.policy)}
        </span>
      </div>
    </section>
    """
  end

  defp reads_text(%{risk: :read}), do: gettext("Only reads")
  defp reads_text(%{claim: %{says: :reads}}), do: gettext("Says it only reads")
  defp reads_text(_tool), do: gettext("May change things")

  defp policy_class(:alone), do: "bg-[#edf7f1] text-[#177a53]"
  defp policy_class(:never), do: "bg-[#fbeef1] text-[#a23a52]"
  defp policy_class(_ask), do: "bg-[#fdf5e6] text-[#9a6412]"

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
      <Components.drawer_rows rows={[{gettext("People signed in"), to_string(@count)}]} />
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
    ~H"""
    <section class={[card(), "flex flex-col gap-4 p-5"]} data-testid="hub-server-key">
      <Components.drawer_section title={gettext("One key for every call")}>
        <p class="m-0 text-[12.5px] font-medium leading-[1.55] text-[#3a382f]">
          {gettext(
            "Every call to this server signs in with the same key, sealed on the hub. Rotate the key at the top gives it a new one; the old key stops when it is saved."
          )}
        </p>
      </Components.drawer_section>
      <Components.drawer_rows rows={[
        {gettext("Key starts"), (@record.key_hint && @record.key_hint <> "…") || "—"},
        {gettext("Sent in"), @record.key_header || "Authorization"}
      ]} />
    </section>
    """
  end

  @doc "The Calls tab: the call log kept to this server's tools."
  def calls(assigns) do
    assigns = assign(assigns, :resource, HubCall)

    ~H"""
    <Components.dark_block
      tag="section"
      class="rounded-2xl px-5 py-[18px] text-white"
      data-testid="hub-server-calls"
    >
      <h2 class="m-0 text-[13px] font-bold text-white">{gettext("Its calls, as they happen")}</h2>
      <p class="m-0 mt-1 text-[11.5px] font-medium text-[#b3b0a8]">
        {gettext(
          "Every call to one of its tools, by an agent or a workflow. Kept {$days} days.",
          days: HubCall.keep_days()
        )}
      </p>
      <div class="mt-3">
        <.live_component
          module={MishkaGervaz.Table.Web.Live}
          id="hub-server-calls-table"
          resource={@resource}
          current_user={@context.actor}
          fixed_filters={%{tool: "outside:" <> @record.prefix <> ":"}}
        />
      </div>
    </Components.dark_block>
    """
  end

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

  @doc "The Limits and safety tab."
  def safety(assigns) do
    assigns = assign(assigns, :kind_limits, limit_rows(Servers.limits(assigns.record)))

    ~H"""
    <section class={[card(), "flex flex-col gap-4 p-5"]} data-testid="hub-server-safety">
      <Components.drawer_section title={gettext("Limits")}>
        <Components.drawer_rows rows={[
          {gettext("Calls a minute, for one caller"), to_string(@record.calls_a_minute)},
          {gettext("Give up after"), gettext("{$count} seconds", count: @record.give_up_after)},
          {gettext("Shorten an answer longer than"),
           gettext("{$count} tokens", count: @record.shorten_after)}
          | @kind_limits
        ]} />
      </Components.drawer_section>
      <Components.drawer_section title={gettext("The circuit breaker")}>
        <p class="m-0 text-[12.5px] font-medium leading-[1.55] text-[#3a382f]">
          {gettext(
            "After {$stop} failures in a row the hub stops calling it and says it is unreachable. It tries again after {$wait} seconds; the first answer turns it back on.",
            stop: @record.stop_after,
            wait: @record.try_again_after
          )}
        </p>
      </Components.drawer_section>
      <Components.drawer_section title={gettext("What the hub never does")}>
        <Components.drawer_list items={[
          %{
            title: gettext("Never calls inside your network"),
            note: gettext("Every address the name points to is checked as each call connects."),
            tone: :ok
          },
          %{
            title: gettext("Never shows its key or a person's sign-in"),
            note: gettext("Both are sealed on this site; no log, page or call row holds them."),
            tone: :ok
          },
          %{
            title: gettext("Never takes its answers as orders"),
            note:
              gettext(
                "An agent gets what the server said as data from outside, never as the hub's own words."
              ),
            tone: :ok
          }
        ]} />
      </Components.drawer_section>
    </section>
    """
  end

  defp day(%DateTime{} = at), do: Calendar.strftime(at, "%-d %b %Y, %H:%M UTC")
  defp day(_none), do: "—"

  defp card, do: @card
end
