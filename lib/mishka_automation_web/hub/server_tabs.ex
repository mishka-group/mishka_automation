# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.ServerTabs do
  @moduledoc """
  One outside server of the MCP hub's own tabs (#66, #183, design board Server), each a `:tab`
  part of `automation.hub.server` (`MishkaAutomation.Hooks.HubPage`) drawn with the server as
  `record` and `%{actor:, site_id:, record:, sign_ins:}` as its context (`sign_ins`, how many
  people signed in there, for a server where each person signs in):

    * `overview/1`: its health, its last answer or error, and what it is (kind, address, sign-in,
      tool names, group, protocol, who added it);
    * `tools/1`: each tool it listed, by its name on the hub, whether it only reads and what it
      may do on this site (alone, ask first, never), each linked to its page in the Library, where
      the site changes it;
    * `sign_ins/1`: for a server where each person signs in, whether the reader is signed in and
      how many people are;
    * `calls/1`: its calls, the hub's call log kept to its tools, live;
    * `safety/1`: its limits and its circuit breaker, in words.

  ## Test ids

  `hub-server-overview`, `hub-server-facts`, `hub-server-error`, `hub-server-tools`,
  `hub-server-tool` (with `data-policy`), `hub-server-sign-ins`, `hub-server-calls`,
  `hub-server-safety`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Servers
  alias MishkaAutomation.HubCall
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Hub.ServerCells

  @card "rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]"

  @doc "The Overview tab."
  def overview(assigns) do
    server = assigns.record
    assigns = assign(assigns, :facts, facts(server))

    ~H"""
    <div class="flex flex-col gap-4" data-testid="hub-server-overview">
      <div class="grid grid-cols-4 gap-3 max-[980px]:grid-cols-2">
        <Components.stat_tile
          label={gettext("Health")}
          value={ServerCells.health_text(@record.health)}
          tone={tone(@record.health)}
        />
        <Components.stat_tile label={gettext("Tools")} value={length(@record.tools || [])} />
        <Components.stat_tile
          label={gettext("Last answer")}
          value={(@record.last_ms && gettext("{$ms} ms", ms: @record.last_ms)) || "—"}
        />
        <Components.stat_tile
          label={gettext("Failures in a row")}
          value={@record.failures}
          tone={(@record.failures > 0 && :bad) || nil}
        />
      </div>
      <Components.drawer_note :if={@record.last_error} tone={:danger} testid="hub-server-error">
        {@record.last_error}
      </Components.drawer_note>
      <Components.drawer_note :if={@record.removed_at} tone={:danger}>
        {gettext("Removed {$when}: {$why}", when: day(@record.removed_at), why: @record.removed_why)}
      </Components.drawer_note>
      <Components.drawer_note :if={@record.health == :paused} tone={:warn}>
        {gettext("Paused: {$why}", why: @record.paused_why || "—")}
      </Components.drawer_note>
      <section class={[card(), "p-5"]} data-testid="hub-server-facts">
        <Components.drawer_section title={gettext("What it is")}>
          <Components.drawer_rows rows={@facts} mono={[gettext("Address"), gettext("Tool names")]} />
        </Components.drawer_section>
      </section>
    </div>
    """
  end

  defp facts(server) do
    [
      {gettext("Kind"), kind(server.kind)},
      {gettext("Address"), server.url},
      {gettext("How callers sign in"), ServerCells.auth_text(server.auth)},
      {gettext("Key starts"), (server.key_hint && server.key_hint <> "…") || "—"},
      {gettext("Tool names"), "outside:" <> server.prefix <> ":…"},
      {gettext("Tool group"), server.group},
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
      <.link
        :for={row <- @rows}
        navigate={Routes.tool_path(row.tool.name)}
        class="mk-row grid grid-cols-[minmax(0,1.6fr)_minmax(0,2fr)_110px_110px] items-center gap-3 border-t border-[#f0efea] px-5 py-3 text-inherit no-underline max-[980px]:grid-cols-2"
        data-testid="hub-server-tool"
        data-policy={row.policy}
      >
        <span class={[Components.mono_font(), "min-w-0 truncate text-[12px] font-bold text-[#17161a]"]}>
          {row.tool.name}
        </span>
        <span class="min-w-0 truncate text-xs font-medium text-[#6f6d68]">
          {row.tool.summary || "—"}
        </span>
        <span class="text-[11.5px] font-semibold text-[#5c5a54]">
          {(row.tool.risk == :read && gettext("Only reads")) || gettext("May change things")}
        </span>
        <span class={[
          "rounded-[7px] px-2 py-0.5 text-center text-[11px] font-bold",
          policy_class(row.policy)
        ]}>
          {ServerCells.policy_text(row.policy)}
        </span>
      </.link>
    </section>
    """
  end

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
    </section>
    """
  end

  @doc "The Calls tab: the call log kept to this server's tools."
  def calls(assigns) do
    assigns = assign(assigns, :resource, HubCall)

    ~H"""
    <section class="rounded-2xl bg-[#17161a] px-5 py-[18px] text-white" data-testid="hub-server-calls">
      <h2 class="m-0 text-[13px] font-bold text-white">{gettext("Its calls, as they happen")}</h2>
      <p class="m-0 mt-1 text-[11.5px] font-medium text-[#b3b0a8]">
        {gettext("Every call to one of its tools, by an agent or a workflow. Kept 30 days.")}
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
    </section>
    """
  end

  @doc "The Limits and safety tab."
  def safety(assigns) do
    ~H"""
    <section class={[card(), "flex flex-col gap-4 p-5"]} data-testid="hub-server-safety">
      <Components.drawer_section title={gettext("Limits")}>
        <Components.drawer_rows rows={[
          {gettext("Calls a minute, for one caller"), to_string(@record.calls_a_minute)},
          {gettext("Give up after"), gettext("{$count} seconds", count: @record.give_up_after)},
          {gettext("Shorten an answer longer than"),
           gettext("{$count} tokens", count: @record.shorten_after)},
          {gettext("Largest answer"), gettext("4 MiB")}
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

  defp tone(:healthy), do: :ok
  defp tone(:unreachable), do: :bad
  defp tone(:paused), do: :mute
  defp tone(_other), do: :warn

  defp day(%DateTime{} = at), do: Calendar.strftime(at, "%-d %b %Y, %H:%M UTC")
  defp day(_none), do: "—"

  defp card, do: @card
end
