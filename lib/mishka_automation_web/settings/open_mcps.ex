# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Settings.OpenMcps do
  @moduledoc """
  The MCPs without sign-in part of the Settings page (#188 stage 7, ADR 0024, ADR 0032): whether
  the site in view may have MCPs anyone can call with no key, and their limits a minute. Every
  site may, unless a master closed it.

  A master picks the closed sites by name (`MishkaAutomation.Settings.SitesForm`, list
  `"hub_open"`, with a why, needed when a site is taken off the list) and keeps the ceilings
  (`MishkaAutomation.Settings.OpenLimitsForm`), each Save one line of the activity log. A site
  admin reads whether the site may, and the ceilings, and that a master closes a site. A change made in
  another tab shows here at once (`{:settings_changed, key}`), unless this one is being edited.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.{Open, OpenLimits}
  alias MishkaAutomation.Meanwhile
  alias MishkaAutomation.Settings.{OpenLimitsForm, SitesForm}
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Settings.Frame
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCoreWeb.Live.Admin.Leave
  alias MishkaGervaz.Toast

  @form "hub-open-sites"
  @limits_form "hub-open-limits"

  @impl true
  def mount(socket), do: {:ok, assign(socket, round: 0, limits_round: 0, dirty?: false)}

  @impl true
  def update(%{heard: message}, socket), do: {:ok, heard(socket, message)}

  def update(assigns, socket), do: {:ok, Frame.given(socket, assigns)}

  defp heard(socket, {:form_dirty, @form <> _round, dirty?}), do: assign(socket, :dirty?, dirty?)

  defp heard(socket, {:form_saved, _mode, %SitesForm{list: "hub_open", site_ids: ids}}) do
    Toast.send_toast(:ok, saved_text(length(ids)))

    assign(socket, round: socket.assigns.round + 1, dirty?: false)
  end

  defp heard(socket, {:form_saved, _mode, %OpenLimitsForm{}}) do
    Toast.send_toast(:ok, gettext("The limits of MCPs without sign-in are saved."))
    new_limits(socket)
  end

  defp heard(socket, {:automation_settings, _site_id, "automation.hub." <> _rest = key}),
    do: heard(socket, {:settings_changed, key})

  defp heard(socket, {:settings_changed, "automation.hub.closed_sites"}), do: refreshed(socket)
  defp heard(socket, {:settings_changed, "automation.hub.open" <> _rest}), do: refreshed(socket)
  defp heard(socket, _message), do: socket

  # A change saved elsewhere draws both forms again, unless this one is being edited.
  defp refreshed(%{assigns: %{dirty?: true}} = socket), do: socket

  defp refreshed(socket), do: socket |> update(:round, &(&1 + 1)) |> new_limits()

  defp new_limits(socket) do
    Leave.forget(limits_id(socket.assigns))
    update(socket, :limits_round, &(&1 + 1))
  end

  defp limits_id(assigns), do: "#{@limits_form}-#{assigns.limits_round}"

  defp saved_text(0), do: gettext("Every site may have MCPs without sign-in now.")

  defp saved_text(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{One site is closed to MCPs without sign-in now.}}\n* {{{$count} sites are closed to MCPs without sign-in now.}}",
        count: count
      )

  defp closed_text(0), do: gettext("Every site may")

  defp closed_text(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{Closed for one site}}\n* {{Closed for {$count} sites}}",
        count: count
      )

  @doc """
  Whether the site in `record` may have MCPs without sign-in (1 or 0); on All sites, how many of
  the node's sites may (`MishkaCmsCore.Runtime.States.SiteState`, memory).
  """
  @spec count(map()) :: non_neg_integer()
  def count(%{site_id: site_id}) when is_binary(site_id),
    do: if(Open.allowed?(site_id), do: 1, else: 0)

  def count(_record), do: Enum.count(SiteState.stream(), &Open.allowed?(&1.id))

  @impl true
  def render(assigns) do
    site_id = assigns.context[:site_id]
    ceilings = OpenLimits.ceilings(site_id)

    assigns =
      assign(assigns,
        master: SitesForm.master(assigns.context[:actor]),
        site_id: site_id,
        on?: Open.allowed?(site_id),
        ids: Open.closed_sites(),
        ceilings: ceilings,
        rows: [
          {gettext("One address on a server"), ceilings.node_address},
          {gettext("Every address on a server"), ceilings.node},
          {gettext("Every open MCP of one site"), ceilings.site},
          {gettext("The most one address may have on one MCP"), ceilings.each_most},
          {gettext("The most one MCP may take"), ceilings.mcp_most}
        ],
        form_id: "#{@form}-#{assigns.round}",
        limits_id: limits_id(assigns)
      )

    ~H"""
    <div id={@id}>
      <Frame.part
        title={gettext("MCPs without sign-in")}
        sub={
          gettext(
            "An MCP anyone may call with no key reads only what the site's public pages show. Every site may have one unless a master closes it; a master also sets the calls a minute they take."
          )
        }
        testid="settings-hub-open"
      >
        <div class="mt-3 flex flex-col gap-3">
          <section
            class="rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-4 py-3"
            data-testid="settings-hub-open-sites"
          >
            <div class="flex flex-wrap items-center gap-2.5">
              <Frame.tile tone={(@on? && :g) || :n} icon="globe" size={30} />
              <span class="min-w-0 flex-auto text-[13px] font-bold text-[#17161a]">
                {gettext("Sites closed to them")}
              </span>
              <Frame.pill
                :if={@site_id != nil}
                tone={(@on? && :ok) || :mute}
                label={(@on? && gettext("This site may")) || gettext("Closed for this site")}
              />
              <Frame.pill
                :if={@site_id == nil}
                tone={(@ids == [] && :ok) || :mute}
                label={closed_text(length(@ids))}
              />
              <span
                :if={@master != nil and @dirty?}
                class="mk-in inline-flex items-center whitespace-nowrap rounded-[20px] bg-[#fdf3dc] px-[11px] py-1 text-[10.5px] font-bold text-[#8a5a00]"
                data-testid="settings-hub-open-dirty"
              >
                {gettext("Changes not saved")}
              </span>
              <Components.action_button
                :if={@master != nil}
                variant={:primary}
                type="submit"
                form={@form_id <> "-form"}
                class="h-8! text-[12.5px]!"
                data-testid="settings-hub-open-save"
              >
                {gettext("Save the closed sites")}
              </Components.action_button>
            </div>

            <div :if={@master != nil} class="mt-3">
              <.live_component
                module={MishkaGervaz.Form.Web.Live}
                id={@form_id}
                resource={SitesForm}
                current_user={@master}
                submit={:external}
                notify_dirty
                defaults={%{list: "hub_open", site_ids: @ids}}
              />
              <p class="m-0 mt-2 text-[11.5px] font-medium text-[#6f6d68]">
                {gettext(
                  "One list for every site. A site put on it closes its open MCPs on the next call; taking one off needs a why, kept on the activity log. Empty: every site may have them."
                )}
              </p>
            </div>

            <p
              :if={is_nil(@master)}
              class="m-0 mt-2 text-[11.5px] font-medium text-[#6f6d68]"
              data-testid="settings-hub-open-master-only"
            >
              {gettext("Every site may have MCPs without sign-in unless a master closes it.")}
            </p>
          </section>

          <section
            class="rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-4 py-3"
            data-testid="settings-hub-open-limits"
          >
            <div class="flex flex-wrap items-center gap-2.5">
              <Frame.tile tone={:n} icon="shield" size={30} />
              <span class="min-w-0 flex-auto text-[13px] font-bold text-[#17161a]">
                {gettext("Calls a minute")}
              </span>
              <Components.action_button
                :if={@master != nil}
                variant={:primary}
                type="submit"
                form={@limits_id <> "-form"}
                class="h-8! text-[12.5px]!"
                data-testid="settings-hub-open-limits-save"
              >
                {gettext("Save the limits")}
              </Components.action_button>
            </div>

            <div :if={@master != nil} class="mt-3">
              <.live_component
                module={MishkaGervaz.Form.Web.Live}
                id={@limits_id}
                resource={OpenLimitsForm}
                current_user={@master}
                submit={:external}
                notify_dirty
                defaults={Map.put(@ceilings, :opened, Meanwhile.opened(@ceilings))}
              />
            </div>

            <dl :if={is_nil(@master)} class="m-0 mt-3 grid gap-1.5 text-[12px]">
              <div :for={{label, value} <- @rows} class="flex justify-between gap-3">
                <dt class="text-[#6f6d68]">{label}</dt>
                <dd class="m-0 font-bold text-[#17161a]">{value}</dd>
              </div>
            </dl>
          </section>
        </div>
      </Frame.part>
    </div>
    """
  end
end
