# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Settings.OpenMcps do
  @moduledoc """
  The MCPs without sign-in part of the Settings page (#188 stage 7, ADR 0024): whether the site in
  view may have MCPs anyone can call with no key, and their limits a minute.

  A master picks the sites by name (`MishkaAutomation.Settings.SitesForm`, list `"hub_open"`,
  with a why, needed when a site is added) and keeps the ceilings
  (`MishkaAutomation.Settings.OpenLimitsForm`), each Save one line of the activity log. A site
  admin reads whether the site may, and the ceilings, and that a master chooses. A change made in
  another tab shows here at once (`{:settings_changed, key}`), unless this one is being edited.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.{Open, OpenLimits}
  alias MishkaAutomation.Settings.{OpenLimitsForm, SitesForm}
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Settings.Frame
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
    Toast.send_toast(
      :ok,
      gettext(
        ".input {$count :number}\n.match $count\none {{One site may have MCPs without sign-in now.}}\n* {{{$count} sites may have MCPs without sign-in now.}}",
        count: length(ids)
      )
    )

    assign(socket, round: socket.assigns.round + 1, dirty?: false)
  end

  defp heard(socket, {:form_saved, _mode, %OpenLimitsForm{}}) do
    Toast.send_toast(:ok, gettext("The limits of MCPs without sign-in are saved."))
    assign(socket, :limits_round, socket.assigns.limits_round + 1)
  end

  defp heard(socket, {:automation_settings, _site_id, "automation.hub.open" <> _rest = key}),
    do: heard(socket, {:settings_changed, key})

  defp heard(socket, {:settings_changed, "automation.hub.open" <> _rest}) do
    case socket.assigns.dirty? do
      false ->
        assign(socket,
          round: socket.assigns.round + 1,
          limits_round: socket.assigns.limits_round + 1
        )

      true ->
        socket
    end
  end

  defp heard(socket, _message), do: socket

  @doc "Whether the site in `record` may have MCPs without sign-in (1 or 0); on All sites, how many sites may."
  @spec count(map()) :: non_neg_integer()
  def count(%{site_id: site_id}) when is_binary(site_id),
    do: if(Open.site?(site_id), do: 1, else: 0)

  def count(_record), do: length(Open.sites())

  @impl true
  def render(assigns) do
    site_id = assigns.context[:site_id]
    ceilings = OpenLimits.ceilings(site_id)

    assigns =
      assign(assigns,
        master: SitesForm.master(assigns.context[:actor]),
        site_id: site_id,
        on?: Open.site?(site_id),
        ids: Open.sites(),
        ceilings: ceilings,
        rows: [
          {gettext("One address on a server"), ceilings.node_address},
          {gettext("Every address on a server"), ceilings.node},
          {gettext("Every open MCP of one site"), ceilings.site},
          {gettext("The most one address may have on one MCP"), ceilings.each_most},
          {gettext("The most one MCP may take"), ceilings.mcp_most}
        ],
        form_id: "#{@form}-#{assigns.round}",
        limits_id: "#{@limits_form}-#{assigns.limits_round}"
      )

    ~H"""
    <div id={@id}>
      <Frame.part
        title={gettext("MCPs without sign-in")}
        sub={
          gettext(
            "An MCP anyone may call with no key reads only what the site's public pages show. A master chooses the sites that may have one, and the calls a minute they take."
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
                {gettext("Sites that may have them")}
              </span>
              <Frame.pill
                :if={@site_id != nil}
                tone={(@on? && :ok) || :mute}
                label={(@on? && gettext("This site may")) || gettext("Off for this site")}
              />
              <Frame.pill
                :if={@site_id == nil}
                tone={(@ids != [] && :ok) || :mute}
                label={
                  gettext(
                    ".input {$count :number}\n.match $count\none {{One site may}}\n* {{{$count} sites may}}",
                    count: length(@ids)
                  )
                }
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
                {gettext("Save the sites")}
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
                  "One list for every site. Adding a site needs a why, kept on the activity log. Taking a site off closes its open MCPs on the next call; empty: no site."
                )}
              </p>
            </div>

            <p
              :if={is_nil(@master)}
              class="m-0 mt-2 text-[11.5px] font-medium text-[#6f6d68]"
              data-testid="settings-hub-open-master-only"
            >
              {gettext("A master chooses the sites that may have MCPs without sign-in.")}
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
                defaults={@ceilings}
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
