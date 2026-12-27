# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.Cells do
  @moduledoc """
  The words of the MCP hub pages' rows (#181, #67): a client's state and whom it acts as, a call's
  line and its outcome, as the Clients table, the call log and One client draw them.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.{OnlyReads, SignIns}
  alias MishkaAutomation.{HubCall, PlainWords}
  alias MishkaAutomation.People
  alias MishkaAutomation.Resources.Fragments.HubClientAdmin
  alias MishkaAutomation.Run.List, as: RunList
  alias MishkaAutomationWeb.{Components, Routes, SidebarMenu}
  alias MishkaAutomationWeb.Decisions.Parts
  alias MishkaAutomationWeb.Run.Words
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @doc """
  A client's state: `:revoked`, `:ended` (past `ends_at`), `:connected` (used in the last few
  minutes) or `:idle`.
  """
  @spec state(map(), DateTime.t()) :: :revoked | :ended | :connected | :idle
  def state(client, now \\ DateTime.utc_now())
  def state(%{revoked_at: %DateTime{}}, _now), do: :revoked

  def state(%{ends_at: %DateTime{} = ends_at} = client, now) do
    case DateTime.compare(ends_at, now) do
      :gt -> live_state(client, now)
      _ended -> :ended
    end
  end

  def state(client, now), do: live_state(client, now)

  defp live_state(%{off_list: true}, _now), do: :off_list

  defp live_state(%{last_used_at: %DateTime{} = at}, now) do
    case DateTime.diff(now, at) <= HubClientAdmin.connected_minutes() * 60 do
      true -> :connected
      false -> :idle
    end
  end

  defp live_state(_client, _now), do: :idle

  @doc "The words of a client's state."
  @spec state_text(atom()) :: String.t()
  def state_text(:revoked), do: gettext("Revoked")
  def state_text(:ended), do: gettext("Ended")
  def state_text(:off_list), do: gettext("Not on the list any more: it can't call this MCP")
  def state_text(:connected), do: gettext("Connected now")
  def state_text(:idle), do: gettext("Not connected")

  @doc """
  The words of `state` for `client`: `state_text/1`, and "Signed out by the agent" for a revoked
  one whose agent ended its own sign-in (`MishkaAutomation.Hub.SignIns.by_agent?/1`).
  """
  @spec state_text(atom(), map()) :: String.t()
  def state_text(:revoked, client) do
    case SignIns.by_agent?(client) do
      true -> gettext("Signed out by the agent")
      false -> state_text(:revoked)
    end
  end

  def state_text(state, _client), do: state_text(state)

  @doc """
  How many seconds after its last call a client reads "Active now" on its own page:
  `config :mishka_automation, :hub_active_seconds`, 120 by default. The hub keeps no open line,
  so a call is the only sign an agent is there.
  """
  @spec active_seconds() :: pos_integer()
  def active_seconds, do: Application.get_env(:mishka_automation, :hub_active_seconds, 120)

  @doc """
  A client's live status on its own page, from `last_call` (its newest call, or nil): `:revoked`,
  `:ended` and `:off_list` as `state/2` says, `:active` within `active_seconds/0` of the last call,
  `{:last, at}` after it, `:never` when it never called. The newer of `last_call` and its
  `last_used_at` counts, as the sign-in notes a use at most once a minute.
  """
  @spec status(map(), DateTime.t() | nil, DateTime.t()) ::
          :revoked | :ended | :off_list | :active | :never | {:last, DateTime.t()}
  def status(client, last_call, now \\ DateTime.utc_now()) do
    case {state(client, now), newest(client.last_used_at, last_call)} do
      {stopped, _at} when stopped in [:revoked, :ended, :off_list] -> stopped
      {_live, nil} -> :never
      {_live, at} -> if left_ms(at, now) > 0, do: :active, else: {:last, at}
    end
  end

  @doc "How many milliseconds `status/3` stays `:active`, or nil when it is not active."
  @spec active_left(map(), DateTime.t() | nil, DateTime.t()) :: pos_integer() | nil
  def active_left(client, last_call, now \\ DateTime.utc_now()) do
    case status(client, last_call, now) do
      :active -> client.last_used_at |> newest(last_call) |> left_ms(now)
      _not_active -> nil
    end
  end

  defp left_ms(at, now), do: active_seconds() * 1000 - DateTime.diff(now, at, :millisecond)

  defp newest(nil, at), do: at
  defp newest(at, nil), do: at
  defp newest(one, other), do: if(DateTime.after?(one, other), do: one, else: other)

  @doc """
  The words of `status/3` for `client`: "Active now", "Last call 12 min ago", "Never called", and
  why one that no longer works does not (`state_text/2`).
  """
  @spec status_text(atom() | {:last, DateTime.t()}, map()) :: String.t()
  def status_text(:active, _client), do: gettext("Active now")
  def status_text(:never, _client), do: gettext("Never called")
  def status_text({:last, at}, _client), do: gettext("Last call {$ago}", ago: Parts.ago(at))
  def status_text(stopped, client), do: state_text(stopped, client)

  @doc "The states the Clients list is kept to, each as `{label, value}`: the choices of its State filter."
  @spec state_options() :: [{String.t(), String.t()}]
  def state_options,
    do: [
      {gettext("Connected now"), "connected"},
      {gettext("Active"), "active"},
      {gettext("Revoked"), "revoked"}
    ]

  @doc "A client's kind and what it may do: \"access key · read only\"."
  @spec kind_text(map()) :: String.t()
  def kind_text(%{kind: :agent} = client),
    do: gettext("agent sign-in") <> " · " <> may_text(client)

  def kind_text(%{kind: :runner}), do: gettext("agents of a machine, each for its one task")
  def kind_text(client), do: gettext("access key") <> " · " <> may_text(client)

  defp may_text(client) do
    case {only_reads?(client), client} do
      {true, _client} -> gettext("read only")
      {false, %{live_alone: true}} -> gettext("may change what is live without asking")
      {false, _client} -> gettext("may change things")
    end
  end

  @doc """
  Whether `client` only reads: its own Read only, or its MCP's
  (`MishkaAutomation.Hub.OnlyReads`). No query for a row that loaded `only_reads`, as a list does.
  """
  @spec only_reads?(map()) :: boolean()
  def only_reads?(%{only_reads: only_reads?}) when is_boolean(only_reads?), do: only_reads?
  def only_reads?(client), do: OnlyReads.client?(client)

  @doc """
  Whom a row acts as: its `user_text` (a site's read), else the account it loaded (All sites)
  named as every page names a person (`MishkaAutomation.People.display/1`), else someone.
  """
  @spec who(map()) :: String.t()
  def who(%{user_text: text}) when is_binary(text) and text != "", do: text
  def who(%{user: %{email: email} = user}) when not is_nil(email), do: People.display(user)
  def who(_row), do: gettext("someone")

  @doc """
  The person `id` by `name`: a link to their People page when `viewer` may open it
  (`automation.people.person`), otherwise their name alone.
  """
  attr(:id, :string, default: nil)
  attr(:name, :string, required: true)
  attr(:viewer, :map, default: nil)
  attr(:testid, :string, required: true)

  def person_link(assigns) do
    assigns = assign(assigns, :to, person_path(assigns.id, assigns.viewer))

    ~H"""
    <.link
      :if={@to}
      navigate={@to}
      class="text-[#4f4bcc] no-underline hover:underline"
      data-testid={@testid}
    >
      {@name}
    </.link>
    <span :if={!@to} data-testid={@testid}>{@name}</span>
    """
  end

  defp person_path(id, viewer) when is_binary(id) do
    case AccessPermissions.match?(viewer, %{},
           permissions: SidebarMenu.permissions("automation.people.person")
         ) do
      true -> Routes.person_path(id)
      false -> nil
    end
  end

  defp person_path(_nobody, _viewer), do: nil

  @doc ~s(How many calls a client made today: "214 calls today".)
  @spec calls_today_text(map()) :: String.t()
  def calls_today_text(client) do
    gettext(
      ".input {$count :number}\n.match $count\none {{{$count} call today}}\n* {{{$count} calls today}}",
      count: client_calls(client)
    )
  end

  defp client_calls(%{calls_today: calls}) when is_integer(calls), do: calls
  defp client_calls(_client), do: 0

  @doc ~s(When a client was last used: "used 3 min ago", or "not used yet".)
  @spec used_text(map()) :: String.t()
  def used_text(%{last_used_at: %DateTime{} = at}), do: gettext("used {$ago}", ago: Parts.ago(at))
  def used_text(_client), do: gettext("not used yet")

  @doc ~s"""
  A call's outcome in words: "answered", "waits for a person", "refused: never". An open MCP's
  minute row (`MishkaAutomation.Hub.OpenLog`) says how its calls ended: "3 answered, 2 refused".
  """
  @spec outcome_text(map()) :: String.t()
  def outcome_text(%{reason: "minute", client_id: nil, args: %{} = counts}) do
    ok = count(counts, "ok")
    refused = count(counts, "refused")
    failed = count(counts, "failed")
    slowed = count(counts, "slowed")

    [
      gettext("{$count} answered", count: ok),
      refused > 0 && gettext("{$count} refused", count: refused),
      failed > 0 && gettext("{$count} failed", count: failed),
      slowed > 0 && gettext("{$count} slowed down", count: slowed)
    ]
    |> Enum.filter(&is_binary/1)
    |> Enum.join(", ")
  end

  def outcome_text(%{outcome: :ok, reason: "same_key"}),
    do: gettext("answered again, nothing ran twice")

  def outcome_text(%{outcome: :ok}), do: gettext("answered")
  def outcome_text(%{outcome: :asked}), do: gettext("waits for a person")
  def outcome_text(%{outcome: :failed}), do: gettext("failed")

  def outcome_text(%{outcome: :refused, reason: "invalid", answer: %{"kind" => kind}}),
    do: invalid_text(kind)

  def outcome_text(%{outcome: :refused, reason: reason}), do: refused_text(reason)

  @doc "How a call ended in a word or two, for the pill of its row."
  @spec result_text(atom()) :: String.t()
  def result_text(:ok), do: gettext("Answered")
  def result_text(:asked), do: gettext("Asked a person")
  def result_text(:failed), do: gettext("Failed")
  def result_text(_refused), do: gettext("Refused")

  @doc "The tone of a call's pill (`MishkaAutomationWeb.Design.tone/1`)."
  @spec result_tone(atom()) :: :ok | :warn | :bad
  def result_tone(:ok), do: :ok
  def result_tone(:asked), do: :warn
  def result_tone(_refused_or_failed), do: :bad

  @doc """
  What a call's row adds under its tool: why it was refused, what a failed one was answered, that a
  repeated call answered from the first, or an open MCP's minute in counts; nil for a call that
  answered or waits.
  """
  @spec why_text(map()) :: String.t() | nil
  def why_text(%{reason: "minute", client_id: nil} = call), do: outcome_text(call)
  def why_text(%{outcome: :ok, reason: "same_key"} = call), do: outcome_text(call)
  def why_text(%{outcome: :refused} = call), do: outcome_text(call)
  def why_text(%{outcome: :failed} = call), do: HubCall.refusal(call)
  def why_text(_call), do: nil

  @doc """
  What a call refused as `invalid` sent wrong, in words, by the kind its row keeps
  (`MishkaAutomation.HubCall.said/2`): an unknown key, a wrong value or one too long.
  """
  @spec invalid_text(String.t() | nil) :: String.t()
  def invalid_text("unknown"), do: gettext("refused: a key the tool does not take")
  def invalid_text("value"), do: gettext("refused: a value out of range or of the wrong type")
  def invalid_text("long"), do: gettext("refused: input too long")
  def invalid_text(_kind), do: refused_text("invalid")

  @doc "Why a call was refused, in words."
  @spec refused_text(String.t() | nil) :: String.t()
  def refused_text("not_found"), do: gettext("refused: not a tool it may use")
  def refused_text("never"), do: gettext("refused: Never on this site")
  def refused_text("rule:blocked"), do: gettext("refused: never allowed in a workflow")
  def refused_text("check"), do: gettext("refused by a check")
  def refused_text("slow_down"), do: gettext("refused: too many calls a minute")
  def refused_text("rejected"), do: gettext("refused: a person said no")
  def refused_text("expired"), do: gettext("refused: nobody answered in time")
  def refused_text("taken_back"), do: gettext("refused: the agent took it back")
  def refused_text("server_removed"), do: gettext("refused: its server was removed")
  def refused_text("person_gone"), do: gettext("refused: its person can use the hub no more")
  def refused_text("client_gone"), do: gettext("refused: its key or sign-in had ended")
  def refused_text("paused"), do: gettext("refused: its server is paused")
  def refused_text("window_closed"), do: gettext("refused: the window that asked was closed")
  def refused_text("lapsed"), do: gettext("refused: the yes was too old")
  def refused_text("changed"), do: gettext("refused: the record changed after the yes was asked")
  def refused_text("too_many_waiting"), do: gettext("refused: too many questions wait already")
  def refused_text("not_waiting"), do: gettext("refused: the question waits no more")
  def refused_text("revoked"), do: gettext("refused: key revoked")
  def refused_text("ended"), do: gettext("refused: key ended")

  def refused_text("not_allowed"),
    do: gettext("refused: its person or its maker may no longer use it")

  def refused_text("invalid"), do: gettext("refused: input the tool does not take")
  def refused_text("uncertain"), do: gettext("refused: it may have run before")
  def refused_text("key_reused"), do: gettext("refused: its key was another call's")
  def refused_text(_reason), do: gettext("refused")

  @doc """
  A call's time on its line, in `zone`: "14:05:09" today, "24 Dec 14:05" on an earlier day; an
  open MCP's minute row the minute it counts, which it is written after.
  """
  @spec time_text(map(), String.t()) :: String.t()
  def time_text(%{reason: "minute", client_id: nil, args: %{"minute" => minute}}, zone)
      when is_binary(minute) do
    case DateTime.from_iso8601(minute) do
      {:ok, at, _offset} -> line_time(at, zone)
      _bad -> ""
    end
  end

  def time_text(%{inserted_at: %DateTime{} = at}, zone), do: line_time(at, zone)
  def time_text(_call, _zone), do: ""

  defp line_time(at, zone) do
    at = Words.local(at, zone)
    today = DateTime.utc_now() |> Words.local(zone) |> DateTime.to_date()

    (DateTime.to_date(at) == today && Calendar.strftime(at, "%H:%M:%S")) ||
      Calendar.strftime(at, "%-d %b %H:%M")
  end

  @doc """
  The time zone a list of calls is said in for its reader: their site's, the one for all sites for
  a master on All sites (`MishkaAutomation.Run.List.zone/1`). No query.
  """
  @spec zone(map()) :: String.t()
  def zone(%{current_user: user}), do: RunList.zone(user && user.site_id)

  @doc "How long a call took, or that it waits."
  @spec ms_text(map()) :: String.t()
  def ms_text(%{outcome: :asked, ran_at: nil}), do: gettext("waiting")
  def ms_text(%{ms: ms}) when is_integer(ms), do: gettext("{$ms} ms", ms: ms)
  def ms_text(_call), do: ""

  @doc """
  The name of a call's client: "Anyone (no sign-in)" for a call of an MCP open to anyone (no
  client and no person), "Try it" for a call a person made on a hub page.
  """
  @spec client_name(map()) :: String.t()
  def client_name(%{client: %{name: name}}) when is_binary(name), do: name

  def client_name(%{client_id: nil, run_id: run, run_workflow_name: name})
      when is_binary(run) and is_binary(name),
      do: gettext("Workflow \"{$name}\"", name: name)

  def client_name(%{client_id: nil, run_id: run}) when is_binary(run), do: gettext("A workflow")
  def client_name(%{client_id: nil, user_id: nil}), do: gettext("Anyone (no sign-in)")
  def client_name(%{client_id: nil}), do: gettext("Try it")
  def client_name(_call), do: gettext("a client")

  @doc """
  A call's line: "ci-read · blog:blog_post:read · answered"; an open MCP's minute row
  "Anyone (no sign-in) · 5 calls: 3 answered, 2 refused".
  """
  @spec line_text(map()) :: String.t()
  def line_text(%{reason: "minute", client_id: nil, args: %{} = counts} = call) do
    calls = Enum.sum(for key <- ~w(ok refused failed slowed), do: count(counts, key))

    client_name(call) <>
      " · " <>
      gettext(
        ".input {$count :number}\n.match $count\none {{1 call}}\n* {{{$count} calls}}",
        count: calls
      ) <> ": " <> outcome_text(call)
  end

  def line_text(call), do: Enum.join([client_name(call), call.tool, outcome_text(call)], " · ")

  defp count(counts, key) do
    case Map.get(counts, key) do
      count when is_integer(count) and count >= 0 -> count
      _none -> 0
    end
  end

  @doc "The colour class of a call's line by its outcome."
  @spec line_tone(map()) :: String.t()
  def line_tone(%{outcome: :ok}), do: "text-[#e8e6f0]"
  def line_tone(%{outcome: :asked}), do: "text-[#f0b453]"
  def line_tone(_call), do: "text-[#f08aa0]"

  @doc """
  A tool in a list: its name in words (`MishkaAutomation.PlainWords.tool/1`) with the name an agent
  calls it by small under it. A name nothing was called by is a dash.
  """
  attr(:name, :any, required: true, doc: "the tool's name, nil for a call that named none")
  attr(:class, :any, default: "text-[#17161a]", doc: "the ink of the words")
  attr(:rest, :global)

  def tool_name(assigns) do
    ~H"""
    <span class="block min-w-0" title={@name} {@rest}>
      <span
        class={["block text-[12.5px] font-bold [overflow-wrap:anywhere]", @class]}
        data-role="words"
      >
        {(@name && PlainWords.tool(@name)) || "—"}
      </span>
      <span
        :if={@name}
        class={[
          "block text-[10.5px] font-medium text-[#8a877f] [overflow-wrap:anywhere]",
          Components.mono_font()
        ]}
        data-role="key"
      >
        {@name}
      </span>
    </span>
    """
  end

  @doc """
  The name an MCP client lists a tool by, under the tool's own name on a page, when the two differ
  and the group lists its tools in full (`MishkaAutomation.Hub.Protocol.Full.wire_name/1`):
  "in your client: workflows-read" under `workflows.read`. In a searched group an agent finds and
  calls a tool by its own name, so nothing is drawn; nor when the names are the same.
  """
  attr(:name, :string, required: true)

  attr(:full?, :boolean,
    default: true,
    doc: "whether the group lists every tool by its wire name"
  )

  def wire_name(assigns) do
    assigns = assign(assigns, :wire, wire(assigns.name, assigns.full?))

    ~H"""
    <span
      :if={@wire}
      class="block text-[11px] font-medium text-[#8a877f] [overflow-wrap:anywhere]"
      data-testid="hub-tool-wire"
      data-wire={@wire}
    >
      {gettext("in your client: {$name}", name: @wire)}
    </span>
    """
  end

  defp wire(name, true) do
    case MishkaAutomation.Hub.Protocol.Full.wire_name(name) do
      ^name -> nil
      wire -> wire
    end
  end

  defp wire(_name, _searched), do: nil

  @doc """
  The "Master site" badge beside a hub address on All sites, where the address shown is the
  master site's (`MishkaAutomation.Hub.Page.Facts.origin/1`): each site has its own. `dark` for
  the dark address card.
  """
  attr(:dark, :boolean, default: false)

  def master_site(assigns) do
    ~H"""
    <span
      class={[
        "inline-flex flex-none items-center gap-1 whitespace-nowrap rounded-full px-2.5 py-1 text-[11px] font-bold",
        (@dark && "bg-white/10 text-[#d8d6f5]") ||
          "border border-[#e3e1f8] bg-[#f4f3fd] text-[#4b47c9]"
      ]}
      title={gettext("On All sites the master site's address is shown. Each site has its own.")}
      data-testid="hub-master-site"
    >
      {gettext("Master site")}
    </span>
    """
  end

  @doc "The Clients column of a table with no template of its own: the client's name."
  @spec client_cell(map()) :: Phoenix.LiveView.Rendered.t()
  def client_cell(assigns) do
    ~H"""
    <span>{@record.name}</span>
    """
  end

  @doc "The Call column of a table with no template of its own: the call's line."
  @spec call_cell(map()) :: Phoenix.LiveView.Rendered.t()
  def call_cell(assigns) do
    assigns = assign(assigns, :line, line_text(assigns.record))

    ~H"""
    <span>{@line}</span>
    """
  end
end
