# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Settings.Memory do
  @moduledoc """
  The Memory runs part of the Settings page (#142): the sites that may switch a workflow to run in
  memory (ADR 0017), a list only a master keeps (`MishkaAutomation.Memory.sites_key/0`), which the
  CMS's own settings page does not draw.

  A master picks the sites by name in a search over the active sites, one page at a time
  (`MishkaAutomation.Settings.SitesForm`, list `"memory"`, ADR 0019), and saves the list for every
  site with Save the sites, on the title line so the open list never covers it, beside "Changes
  not saved" while the picks differ from what is kept. A master with one site picked in the top
  bar sees whether memory runs are on for it and the same list. A site admin reads whether memory
  runs are on for their site, and that a master chooses.

  A master also keeps each server's cap here (`MishkaAutomation.Settings.NodeCapForm`, for every
  server, `MishkaAutomation.Memory.NodeCap`): Save the cap, with Undo; a site admin never sees it.
  Each save of the list or the cap, and an Undo, is a line of the activity log under "Automation
  memory runs" (`MishkaAutomation.MemoryAction`).
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Memory
  alias MishkaAutomation.Memory.NodeCap
  alias MishkaAutomation.Settings.{NodeCapForm, SitesForm}
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Settings.Frame
  alias MishkaCmsCore.Settings
  alias MishkaCmsCoreWeb.Live.Admin.Leave
  alias MishkaGervaz.Toast

  @form "memory-sites"

  @impl true
  def mount(socket), do: {:ok, assign(socket, round: 0, cap_round: 0, dirty?: false)}

  @impl true
  def update(%{heard: message}, socket), do: {:ok, heard(socket, message)}

  def update(assigns, socket), do: {:ok, Frame.given(socket, assigns)}

  defp heard(socket, {:form_dirty, @form <> _round, dirty?}), do: assign(socket, :dirty?, dirty?)

  defp heard(socket, {:form_saved, _mode, %SitesForm{list: "memory", site_ids: ids}}) do
    Toast.send_toast(
      :ok,
      gettext(
        ".input {$count :number}\n.match $count\none {{One site may run workflows in memory now.}}\n* {{{$count} sites may run workflows in memory now.}}",
        count: length(ids)
      )
    )

    assign(socket, round: socket.assigns.round + 1, dirty?: false)
  end

  defp heard(socket, {:form_saved, _mode, %NodeCapForm{} = saved}) do
    Toast.send_toast(:ok, cap_done(saved.node_at_once), undo: {:memory_node_cap, saved.before})
    new_cap(socket)
  end

  defp heard(socket, {:toast_undo, {:memory_node_cap, before}}) do
    master = SitesForm.master(socket.assigns.context[:actor])

    case master && MishkaAutomation.control_node_cap(before, actor: master) do
      {:ok, _back} -> Toast.send_toast(:info, cap_done(before))
      _refused -> Toast.send_toast(:error, gettext("The cap could not be put back."))
    end

    new_cap(socket)
  end

  defp heard(socket, {:settings_changed, "automation.memory.node_at_once"}),
    do: new_cap(socket)

  defp heard(socket, {:settings_changed, "automation.memory.sites"}) do
    case socket.assigns.dirty? do
      false -> assign(socket, :round, socket.assigns.round + 1)
      true -> socket
    end
  end

  defp heard(socket, _message), do: socket

  defp new_cap(socket) do
    Leave.forget(cap_form(socket.assigns))
    update(socket, :cap_round, &(&1 + 1))
  end

  defp cap_form(assigns), do: "memory-node-cap-#{assigns.cap_round}"

  @doc "Whether memory runs are on for the site in `record` (1 or 0); on All sites, how many sites may."
  @spec count(map()) :: non_neg_integer()
  def count(%{site_id: site_id}) when is_binary(site_id),
    do: (Memory.on?(site_id) && 1) || 0

  def count(_record), do: length(sites())

  defp sites, do: List.wrap(Settings.get(Memory.sites_key(), []))

  defp cap_done(nil),
    do:
      gettext("Each server holds at most {$count} memory runs at once, the app's ceiling.",
        count: NodeCap.ceiling()
      )

  defp cap_done(cap),
    do: gettext("Each server holds at most {$count} memory runs at once.", count: cap)

  @impl true
  def render(assigns) do
    site_id = assigns.context[:site_id]
    ids = sites()

    assigns =
      assign(assigns,
        ids: ids,
        on?: Memory.on?(site_id),
        site_id: site_id,
        master: SitesForm.master(assigns.context[:actor]),
        form_id: "#{@form}-#{assigns.round}",
        cap_form: cap_form(assigns),
        node_cap: Settings.get(NodeCap.key(), nil)
      )

    ~H"""
    <div id={@id}>
      <Frame.part
        title={gettext("Memory runs")}
        sub={
          gettext(
            "A workflow that runs in memory answers in milliseconds and keeps no journal: a run in flight is lost if the server stops. A master chooses the sites that may switch a workflow to it."
          )
        }
        testid="settings-memory"
      >
        <section
          class="mt-3 rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-4 py-3"
          data-testid="settings-memory-sites"
        >
          <div class="flex flex-wrap items-center gap-2.5">
            <Frame.tile tone={(@on? && :g) || :n} icon="bolt" size={30} />
            <span class="min-w-0 flex-auto text-[13px] font-bold text-[#17161a]">
              {gettext("Sites that may run workflows in memory")}
            </span>
            <Frame.pill
              :if={@site_id != nil}
              tone={(@on? && :ok) || :mute}
              label={(@on? && gettext("On for this site")) || gettext("Off for this site")}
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
              data-testid="settings-memory-dirty"
            >
              {gettext("Changes not saved")}
            </span>
            <Components.action_button
              :if={@master != nil}
              variant={:primary}
              type="submit"
              form={@form_id <> "-form"}
              class="h-8! text-[12.5px]!"
              data-testid="settings-memory-save"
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
              defaults={%{list: "memory", site_ids: @ids}}
            />
            <p class="m-0 mt-2 text-[11.5px] font-medium text-[#6f6d68]">
              {gettext(
                "One list for every site. A site taken off it runs its memory workflows durable from their next start, and the runs in flight finish; empty: no site."
              )}
            </p>
          </div>

          <p
            :if={is_nil(@master)}
            class="m-0 mt-2 text-[11.5px] font-medium text-[#6f6d68]"
            data-testid="settings-memory-master-only"
          >
            {gettext("A master chooses the sites that may run workflows in memory.")}
          </p>
        </section>

        <section
          :if={@master != nil}
          class="mt-3 rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-4 py-3"
          data-testid="settings-memory-node-cap"
        >
          <div class="flex flex-wrap items-center gap-2.5">
            <Frame.tile tone={:n} icon="server" size={30} />
            <span class="min-w-0 flex-auto text-[13px] font-bold text-[#17161a]">
              {gettext("Each server's cap")}
            </span>
            <Components.action_button
              variant={:primary}
              type="submit"
              form={@cap_form <> "-form"}
              class="h-8! text-[12.5px]!"
              data-testid="settings-memory-node-cap-save"
            >
              {gettext("Save the cap")}
            </Components.action_button>
          </div>
          <div class="mt-3">
            <.live_component
              module={MishkaGervaz.Form.Web.Live}
              id={@cap_form}
              resource={NodeCapForm}
              current_user={@master}
              submit={:external}
              notify_dirty
              defaults={%{node_at_once: @node_cap}}
            />
            <p class="m-0 mt-2 text-[11.5px] font-medium text-[#6f6d68]">
              {gettext(
                "The app's ceiling is {$count}. A lower cap holds from the next start; the runs in flight finish.",
                count: NodeCap.ceiling()
              )}
            </p>
          </div>
        </section>
      </Frame.part>
    </div>
    """
  end
end
