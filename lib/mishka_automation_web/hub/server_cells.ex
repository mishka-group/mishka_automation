# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.ServerCells do
  @moduledoc """
  The words and colours of a server on the hub pages: its health, how callers sign in, and the
  policy of each of its tools, and the row of the Servers table (design board Hub) that inside and
  outside servers share: name and address, kind, sign-in, tools, the calls of each of the last 24
  hours as 24 small bars, the usual wait and the health, with Try again for a server that does not
  answer.

  ## Test ids

  In each row `hub-server-name`, `hub-server-url`, `hub-server-see-tools` (an inside server),
  `hub-server-kind`, `hub-server-auth`,
  `hub-server-tools`, `hub-server-held-back` (the count of the tools it holds back, which opens
  `hub-server-off-tools`: a `hub-server-off-tool` per tool, with `data-name` and why, the first
  eight, then `hub-server-off-more` to the Library), `hub-server-elsewhere` (each MCP other than its own holding some of its
  tools, with `data-mcp`), `hub-server-bars` (with `data-calls`, the calls of the 24 hours, and its 24
  `hub-server-bar`s, each with its `data-calls`), `hub-server-wait`, `hub-server-health` and
  `hub-server-retry`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Servers
  alias MishkaAutomationWeb.Components
  alias MishkaCmsCore.Localized

  @grid "grid-cols-[minmax(0,1.8fr)_110px_130px_96px_minmax(0,1.2fr)_90px_170px]"
  @pills %{
    healthy: "bg-[#edf7f1] text-[#177a53]",
    slow: "bg-[#fdf3dc] text-[#8a5a00]",
    unreachable: "bg-[#fbeef1] text-[#a23a52]",
    paused: "bg-[#f2f1ec] text-[#5c5a54]",
    reading: "bg-[#f2f1fc] text-[#4f4bcc]",
    off: "bg-[#f2f1ec] text-[#5c5a54]",
    failing: "bg-[#fdf3dc] text-[#8a5a00]",
    some_off: "bg-[#edf7f1] text-[#177a53]"
  }

  @dots %{
    healthy: "bg-[#2fa36b]",
    slow: "bg-[#d99a2b]",
    reading: "bg-[#d99a2b] mk-pulse-a",
    unreachable: "bg-[#c4566f]",
    paused: "bg-[#cfcdc6]",
    off: "bg-[#cfcdc6]",
    failing: "bg-[#d99a2b]",
    some_off: "bg-[#2fa36b]"
  }

  @off_shown 8

  @doc "The columns of the Servers table's head and rows."
  @spec grid() :: String.t()
  def grid, do: @grid

  @doc "The class of a health's pill."
  @spec pill(atom()) :: String.t()
  def pill(health), do: Map.get(@pills, health, "bg-[#f2f1ec] text-[#5c5a54]")

  @doc "The class of a health's dot."
  @spec dot(atom()) :: String.t()
  def dot(health), do: Map.get(@dots, health, "bg-[#cfcdc6]")

  @doc """
  An outside server's health as its badges show it: `:failing` while its last answers failed but
  the hub still calls it, as the band on its page says, else its own `health`.
  """
  @spec shown_health(map()) :: atom()
  def shown_health(%{health: health, failures: failures})
      when health in [:healthy, :slow] and is_integer(failures) and failures > 0,
      do: :failing

  def shown_health(%{health: health}), do: health

  @doc "`shown_health/1` in words: how many answers failed in a row, or its health."
  @spec shown_health_text(map()) :: String.t()
  def shown_health_text(server) do
    case shown_health(server) do
      :failing -> failures_text(server.failures)
      health -> health_text(health)
    end
  end

  @doc ~s(How many times in a row a server failed: "2 failures in a row".)
  @spec failures_text(integer()) :: String.t()
  def failures_text(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 failure}}\n* {{{$count} failures in a row}}",
        count: count
      )

  @doc "A health in words."
  @spec health_text(atom()) :: String.t()
  def health_text(:healthy), do: gettext("Healthy")
  def health_text(:slow), do: gettext("Slow")
  def health_text(:reading), do: gettext("Reading its tools")
  def health_text(:unreachable), do: gettext("Unreachable")
  def health_text(:paused), do: gettext("Paused")
  def health_text(:off), do: gettext("Off on this site")
  def health_text(_health), do: gettext("Unknown")

  @doc """
  How an inside server stands on the site, in a badge's few words
  (`MishkaAutomation.Hub.Page.Facts.servers/2`): off there, how many of its calls failed in the
  last 24 hours ("56 failed · 24 h", the sentence in `inside_health_title/1`), how many of its
  tools the site turned off or set to Never, or healthy.
  """
  @spec inside_health_text(map()) :: String.t()
  def inside_health_text(%{health: :failing, numbers: %{failed: failed}}),
    do: gettext("{$count :number} failed · 24 h", count: failed)

  def inside_health_text(%{health: :some_off, off: off}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 tool off here}}\n* {{{$count} tools off here}}",
        count: off
      )

  def inside_health_text(%{health: health}), do: health_text(health)

  @doc "An inside server's health badge as a whole sentence, for its tooltip and screen readers."
  @spec inside_health_title(map()) :: String.t()
  def inside_health_title(%{health: :failing, numbers: %{failed: failed}}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 call failed in the last 24 hours}}\n* {{{$count} calls failed in the last 24 hours}}",
        count: failed
      )

  def inside_health_title(%{health: :some_off, off: off, off_tools: [_ | _] = tools}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 tool off here: {$names}}}\n* {{{$count} tools off here: {$names}}}",
        count: off,
        names: off_names(tools)
      )

  def inside_health_title(server), do: inside_health_text(server)

  @off_named 5

  # The first few tools a row holds back, each with why, for a title: "a (Never on this site), …".
  defp off_names(tools) do
    named =
      tools
      |> Enum.take(@off_named)
      |> Enum.map_join(", ", &"#{&1.name} (#{off_why_text(&1.why)})")

    (length(tools) > @off_named && named <> ", …") || named
  end

  @doc """
  Why a server row holds a tool back (`MishkaAutomation.Hub.Page.Facts.servers/2`'s `off_tools`):
  turned off for the site, Never there, or, on All sites, offered by no site.
  """
  @spec off_why_text(:off | :never | :nowhere) :: String.t()
  def off_why_text(:off), do: gettext("Turned off on this site")
  def off_why_text(:never), do: gettext("Never on this site")
  def off_why_text(:nowhere), do: gettext("No site offers it")

  @doc "Why a server row counts fewer tools than the server has: the site turned some off or set them to Never."
  @spec held_back_text(pos_integer()) :: String.t()
  def held_back_text(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 turned off}}\n* {{{$count} turned off}}",
        count: count
      )

  @doc "How many of a server's declared tools the hub left out, as its row says."
  @spec dropped_text(pos_integer()) :: String.t()
  def dropped_text(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 left out}}\n* {{{$count} left out}}",
        count: count
      )

  @doc """
  How many of an inside server's tools a built-in MCP other than its own holds, in that MCP's
  name ("6 in My account"), so a row and the MCP's card never read as two counts of one thing.
  """
  @spec elsewhere_text(%{label: String.t(), tools: pos_integer()}) :: String.t()
  def elsewhere_text(%{label: label, tools: count}),
    do: gettext("{$count :number} in {$mcp}", count: count, mcp: label)

  @doc "A server row's count of tools as a sentence, with the MCPs other than its own: \"95 tools · 6 in My account\"."
  @spec tools_title(non_neg_integer(), [map()]) :: String.t()
  def tools_title(count, elsewhere) do
    tools =
      gettext(
        ".input {$count :number}\n.match $count\none {{1 tool}}\n* {{{$count} tools}}",
        count: count
      )

    Enum.join([tools | Enum.map(elsewhere, &elsewhere_text/1)], " · ")
  end

  @doc "How many of a server's tools a rule keeps for a person to run in the admin."
  @spec persons_text(pos_integer()) :: String.t()
  def persons_text(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 a person's}}\n* {{{$count} a person's}}",
        count: count
      )

  @doc "The kind of an outside server in words."
  @spec kind_text(String.t() | nil) :: String.t()
  def kind_text(key) do
    case Servers.kind(key) do
      %{label: label} -> Gettext.dgettext(MishkaCmsCore.Gettext, "default", label)
      nil -> key || ""
    end
  end

  @doc "How callers sign in at a server, in words."
  @spec auth_text(String.t() | nil) :: String.t()
  def auth_text(key) do
    case Servers.auth(key) do
      %{label: label} -> Gettext.dgettext(MishkaCmsCore.Gettext, "default", label)
      nil -> key || ""
    end
  end

  @doc "A tool's policy in words."
  @spec policy_text(atom()) :: String.t()
  def policy_text(:alone), do: gettext("Alone")
  def policy_text(:ask), do: gettext("Ask first")
  def policy_text(:never), do: gettext("Never")
  def policy_text(_policy), do: gettext("Ask first")

  @doc "What an agent may do with a tool on the site, in words (`MishkaAutomation.Hub.Page.Facts.tool_standing/3`)."
  @spec standing_text(atom()) :: String.t()
  def standing_text(:off), do: gettext("Off")
  def standing_text(:person), do: gettext("Only a person")
  def standing_text(policy), do: policy_text(policy)

  @doc "The class of that pill."
  @spec standing_class(atom()) :: String.t()
  def standing_class(:alone), do: "bg-[#edf7f1] text-[#177a53]"
  def standing_class(:ask), do: "bg-[#fdf3dc] text-[#8a5a00]"
  def standing_class(:off), do: "bg-[#f2f1ec] text-[#5c5a54]"
  def standing_class(_never), do: "bg-[#fbeef1] text-[#a23a52]"

  @doc "The head of the Servers table."
  def head(assigns) do
    ~H"""
    <div class={[
      "grid gap-3 border-y border-[#f0efea] bg-[#faf9f6] px-5 py-2 text-[10.5px] font-bold uppercase tracking-[0.08em] text-[#8a877f] max-[1180px]:hidden",
      grid()
    ]}>
      <span>{gettext("Server")}</span>
      <span>{gettext("Kind")}</span>
      <span>{gettext("Sign-in")}</span>
      <span class="text-right">{gettext("Tools")}</span>
      <span>{gettext("Calls, last 24 h")}</span>
      <span class="text-right">{gettext("Usual wait")}</span>
      <span>{gettext("Health")}</span>
    </div>
    """
  end

  attr(:id, :string, default: nil)
  attr(:testid, :string, default: "hub-server-row")
  attr(:server, :string, default: nil, doc: "what the row's `data-server` names")
  attr(:navigate, :string, required: true)

  attr(:see_tools, :string,
    default: nil,
    doc: "where the Library lists its tools, drawn as a \"See its tools\" link"
  )

  attr(:name, :string, required: true)
  attr(:address, :string, required: true)
  attr(:kind, :string, required: true)
  attr(:auth, :string, required: true)
  attr(:tools, :integer, required: true)

  attr(:held_back, :integer,
    default: 0,
    doc: "how many of its tools the site turned off or set to Never"
  )

  attr(:off_tools, :list,
    default: [],
    doc: "the tools it holds back, each `%{name, why}` (`off_why_text/1`), listed under its count"
  )

  attr(:persons, :integer,
    default: 0,
    doc: "how many of its tools a rule keeps for a person to run in the admin"
  )

  attr(:dropped, :integer,
    default: 0,
    doc:
      "how many of its declared tools the hub left out (`MishkaAutomation.Hub.Catalog.dropped/0`)"
  )

  attr(:elsewhere, :list,
    default: [],
    doc: "the built-in MCPs other than its own that hold some of its tools, `%{label, tools}`"
  )

  attr(:numbers, :map, default: nil, doc: "`MishkaAutomation.Hub.Numbers.server_numbers/0`")
  attr(:health, :atom, default: :healthy)
  attr(:health_text, :string, required: true)

  attr(:health_title, :string,
    default: nil,
    doc: "the badge as a sentence, when its words are short"
  )

  attr(:site, :string, default: nil)
  attr(:retry, :string, default: nil, doc: "the id of the server a press on Try again checks")
  attr(:new?, :boolean, default: false)

  @doc """
  One row of the Servers table, an inside server's or an outside one's. Its name opens its page; an
  inside server's row links to the Library on its tools too (`see_tools`).
  """
  def row(assigns) do
    assigns =
      assigns
      |> assign(:off?, assigns.health in [:unreachable, :paused, :reading, :off])
      |> assign(:off_shown, @off_shown)

    ~H"""
    <div
      id={@id}
      role="row"
      class={[
        "mk-row grid items-center gap-3 border-b border-[#f0efea] px-5 py-3 max-[1180px]:grid-cols-4 max-[980px]:grid-cols-2",
        grid(),
        @new? && "mk-new"
      ]}
      data-testid={@testid}
      data-server={@server}
      data-health={@health}
    >
      <span class="min-w-0">
        <.link
          navigate={@navigate}
          class="block truncate text-[13px] font-bold text-[#17161a] no-underline"
          data-testid="hub-server-name"
        >
          {@name}
        </.link>
        <span
          class={[Components.mono_font(), "block truncate text-[11.5px] text-[#6f6d68]"]}
          data-testid="hub-server-url"
        >
          {@address}
        </span>
        <.link
          :if={@see_tools}
          navigate={@see_tools}
          class="text-[11.5px] font-bold whitespace-nowrap text-[#4b47c9] hover:underline"
          data-testid="hub-server-see-tools"
        >
          {gettext("See its tools")}
        </.link>
        <Components.site_label :if={@site} name={@site} testid="hub-server-site" />
      </span>
      <span>
        <span
          class="rounded-[7px] bg-[#f2f1ec] px-2 py-0.5 text-[11px] font-bold whitespace-nowrap text-[#5c5a54]"
          data-testid="hub-server-kind"
        >
          {@kind}
        </span>
      </span>
      <span class="text-xs font-semibold text-[#5c5a54]" data-testid="hub-server-auth">
        {@auth}
      </span>
      <span class="text-right" title={tools_title(@tools, @elsewhere)}>
        <span
          class={["block text-[13.5px] font-semibold", Components.space_font()]}
          data-testid="hub-server-tools"
        >
          {Localized.number(@tools)}
        </span>
        <span
          :for={group <- @elsewhere}
          class="block text-[10.5px] font-semibold whitespace-nowrap text-[#6f6d68]"
          data-testid="hub-server-elsewhere"
          data-mcp={group.key}
        >
          {elsewhere_text(group)}
        </span>
        <span
          :if={@held_back > 0 and @off_tools == []}
          class="block text-[10.5px] font-semibold whitespace-nowrap text-[#8a5a00]"
          data-testid="hub-server-held-back"
        >
          {held_back_text(@held_back)}
        </span>
        <details
          :if={@held_back > 0 and @off_tools != []}
          class="relative"
          phx-mounted={Phoenix.LiveView.JS.ignore_attributes(["open"])}
        >
          <summary
            class="block cursor-pointer list-none text-[10.5px] font-semibold whitespace-nowrap text-[#8a5a00] underline decoration-dotted [&::-webkit-details-marker]:hidden"
            data-testid="hub-server-held-back"
          >
            {held_back_text(@held_back)}
          </summary>
          <ul
            class="absolute right-0 z-20 m-0 mt-1 flex w-[300px] list-none flex-col gap-1.5 rounded-[10px] border border-[#ecebe6] bg-white p-2.5 text-left shadow-[0_10px_30px_rgba(20,18,26,0.12)] max-[640px]:w-[240px]"
            data-testid="hub-server-off-tools"
          >
            <li
              :for={tool <- Enum.take(@off_tools, @off_shown)}
              class="flex min-w-0 flex-col"
              data-testid="hub-server-off-tool"
              data-name={tool.name}
            >
              <span class={[Components.mono_font(), "truncate text-[11px] text-[#17161a]"]}>
                {tool.name}
              </span>
              <span class="text-[10.5px] font-medium text-[#6f6d68]">{off_why_text(tool.why)}</span>
            </li>
            <li :if={length(@off_tools) > @off_shown}>
              <.link
                navigate={@navigate}
                class="text-[11px] font-bold text-[#4b47c9] hover:underline"
                data-testid="hub-server-off-more"
              >
                {gettext(
                  ".input {$count :number}\n.match $count\none {{1 more in the Library}}\n* {{{$count} more in the Library}}",
                  count: length(@off_tools) - @off_shown
                )}
              </.link>
            </li>
          </ul>
        </details>
        <span
          :if={@persons > 0}
          class="block text-[10.5px] font-semibold whitespace-nowrap text-[#a23a52]"
          data-testid="hub-server-persons"
        >
          {persons_text(@persons)}
        </span>
        <span
          :if={@dropped > 0}
          class="mt-0.5 inline-flex rounded-full bg-[#fbeef1] px-2 py-0.5 text-[10.5px] font-bold whitespace-nowrap text-[#a23a52]"
          title={
            gettext(
              "Declared, but the hub could not describe them to an agent. The Library names them."
            )
          }
          data-testid="hub-server-dropped"
        >
          {dropped_text(@dropped)}
        </span>
      </span>
      <.bars numbers={@numbers} off?={@off?} />
      <span
        class={[Components.mono_font(), "text-right text-xs text-[#6f6d68]"]}
        data-testid="hub-server-wait"
      >
        {wait_text(@numbers, @health)}
      </span>
      <span class="flex min-w-0 items-center gap-1.5">
        <span
          class={[
            "inline-flex items-center gap-1.5 rounded-full px-[9px] py-[3px] text-[11px] font-bold whitespace-nowrap",
            pill(@health)
          ]}
          title={@health_title}
          aria-label={@health_title}
          data-testid="hub-server-health"
        >
          <span class={["h-1.5 w-1.5 rounded-full", dot(@health)]}></span>
          {@health_text}
        </span>
        <button
          :if={@retry}
          type="button"
          phx-click="hub_server_retry"
          phx-value-id={@retry}
          phx-disable-with="…"
          aria-label={gettext("Try this server again")}
          title={gettext("Try again")}
          class="mk-b2 inline-flex h-[26px] w-[26px] flex-none cursor-pointer items-center justify-center rounded-lg border border-[#ecebe6] bg-white text-[#3a382f]"
          data-testid="hub-server-retry"
        >
          <Components.glyph name="refresh" size={13} />
        </button>
      </span>
    </div>
    """
  end

  attr(:numbers, :map, default: nil)
  attr(:off?, :boolean, default: false)

  # 24 bars, one an hour, the tallest the busiest hour; an hour with no call keeps a thin bar.
  defp bars(assigns) do
    bars = (assigns.numbers && assigns.numbers.bars) || List.duplicate(0, 24)
    assigns = assign(assigns, bars: bars, top: Enum.max(bars), total: Enum.sum(bars))

    ~H"""
    <span
      class="flex h-5 items-end gap-0.5"
      role="img"
      aria-label={
        gettext(
          ".input {$count :number}\n.match $count\none {{1 call in the last 24 hours}}\n* {{{$count} calls in the last 24 hours}}",
          count: @total
        )
      }
      data-testid="hub-server-bars"
      data-calls={@total}
    >
      <span
        :for={calls <- @bars}
        class={["flex-1 rounded-sm", (@off? && "bg-[#dcdad3]") || "bg-[#b9b6f2]"]}
        style={"height: #{height(calls, @top)}px"}
        data-testid="hub-server-bar"
        data-calls={calls}
      ></span>
    </span>
    """
  end

  defp height(0, _top), do: 2
  defp height(calls, top), do: max(3, round(calls / top * 20))

  defp wait_text(_numbers, :unreachable), do: gettext("no answer")
  defp wait_text(%{usual_ms: ms}, _health) when is_integer(ms), do: gettext("{$ms} ms", ms: ms)
  defp wait_text(_numbers, _health), do: "—"
end
