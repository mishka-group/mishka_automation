# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Settings.Scripts do
  @moduledoc """
  The Script languages part of the Settings page (#127): each script language, whether the site
  in view may write it, and for a language that is not on by default (Elixir) the sites that may.

  A master picks those sites by name in a search over the active sites, one page at a time
  (`MishkaAutomation.Settings.SitesForm`), and saves the list for every site with the
  language's Save, which sits on its title line so the open list never covers it, beside "Changes
  not saved" while the picks differ from what is kept; the list is
  the master-only setting `MishkaAutomation.ScriptLanguages.sites_key/1`, which the CMS's own
  settings page does not draw. Anyone else reads whether the site may write each language, and
  that a master chooses. Writing a language also takes its permission, which "Who may use it"
  gives.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Plugins, ScriptLanguages}
  alias MishkaAutomation.Settings.SitesForm
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Settings.Frame
  alias MishkaCmsCore.Settings
  alias MishkaGervaz.Toast

  @impl true
  def mount(socket), do: {:ok, assign(socket, round: 0, dirty: MapSet.new())}

  @impl true
  def update(%{heard: message}, socket), do: {:ok, heard(socket, message)}

  def update(assigns, socket), do: {:ok, Frame.given(socket, assigns)}

  defp heard(socket, {:form_dirty, "script-sites-" <> rest, dirty?}) do
    key = String.replace(rest, ~r/-\d+$/, "")

    dirty =
      case dirty? do
        true -> MapSet.put(socket.assigns.dirty, key)
        false -> MapSet.delete(socket.assigns.dirty, key)
      end

    assign(socket, :dirty, dirty)
  end

  defp heard(socket, {:form_saved, _mode, %SitesForm{list: "script:" <> key, site_ids: ids}}) do
    Toast.send_toast(
      :ok,
      gettext(
        ".input {$count :number}\n.match $count\none {{One site may write it now.}}\n* {{{$count} sites may write it now.}}",
        count: length(ids)
      )
    )

    assign(socket,
      round: socket.assigns.round + 1,
      dirty: MapSet.delete(socket.assigns.dirty, key)
    )
  end

  defp heard(socket, {:settings_changed, "automation.scripts." <> _rest}) do
    case MapSet.size(socket.assigns.dirty) do
      0 -> assign(socket, :round, socket.assigns.round + 1)
      _editing -> socket
    end
  end

  defp heard(socket, _message), do: socket

  @doc "How many script languages the site in `record` may write (on All sites, every language)."
  @spec count(map()) :: non_neg_integer()
  def count(%{site_id: site_id}) when is_binary(site_id),
    do: Enum.count(ScriptLanguages.all(), &ScriptLanguages.on?(&1, site_id))

  def count(_record), do: length(ScriptLanguages.all())

  @impl true
  def render(assigns) do
    actor = assigns.context[:actor]
    site_id = assigns.context[:site_id]

    languages =
      for language <- ScriptLanguages.all() do
        values = Plugins.values(language)
        key = Plugins.key(language)
        ids = List.wrap(Settings.get(ScriptLanguages.sites_key(language), []))

        %{
          key: key,
          label: language.info().label,
          default?: values.on_by_default,
          on?: ScriptLanguages.on?(language, site_id),
          ids: ids,
          form_id: "script-sites-#{key}-#{assigns.round}"
        }
      end

    assigns =
      assign(assigns,
        languages: languages,
        master: SitesForm.master(actor),
        site_id: site_id
      )

    ~H"""
    <div id={@id}>
      <Frame.part
        title={gettext("Script languages")}
        sub={
          gettext(
            "The languages workflow code is written in. Lua is on for every site; a master chooses the sites that may write any other."
          )
        }
        testid="settings-scripts"
      >
        <div class="mt-3 flex flex-col gap-3">
          <section
            :for={language <- @languages}
            class="rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-4 py-3"
            data-testid={"settings-script-#{language.key}"}
          >
            <div class="flex flex-wrap items-center gap-2.5">
              <Frame.tile tone={(language.on? && :g) || :n} icon="code" size={30} />
              <span class="min-w-0 flex-auto text-[13px] font-bold text-[#17161a]">
                {language.label}
              </span>
              <Frame.pill
                :if={language.default?}
                tone={:ok}
                label={gettext("On for every site")}
              />
              <Frame.pill
                :if={not language.default? and @site_id != nil}
                tone={(language.on? && :ok) || :mute}
                label={
                  (language.on? && gettext("This site may write it")) || gettext("Off for this site")
                }
              />
              <Frame.pill
                :if={not language.default? and @site_id == nil}
                tone={(language.ids != [] && :ok) || :mute}
                label={
                  gettext(
                    ".input {$count :number}\n.match $count\none {{One site may write it}}\n* {{{$count} sites may write it}}",
                    count: length(language.ids)
                  )
                }
              />
              <span
                :if={
                  not language.default? and @master != nil and MapSet.member?(@dirty, language.key)
                }
                class="mk-in inline-flex items-center whitespace-nowrap rounded-[20px] bg-[#fdf3dc] px-[11px] py-1 text-[10.5px] font-bold text-[#8a5a00]"
                data-testid={"settings-script-#{language.key}-dirty"}
              >
                {gettext("Changes not saved")}
              </span>
              <Components.action_button
                :if={not language.default? and @master != nil}
                variant={:primary}
                type="submit"
                form={language.form_id <> "-form"}
                class="h-8! text-[12.5px]!"
                data-testid={"settings-script-#{language.key}-save"}
              >
                {gettext("Save the sites")}
              </Components.action_button>
            </div>

            <div :if={not language.default? and @master != nil} class="mt-3">
              <.live_component
                module={MishkaGervaz.Form.Web.Live}
                id={language.form_id}
                resource={SitesForm}
                current_user={@master}
                submit={:external}
                notify_dirty
                defaults={%{list: "script:" <> language.key, site_ids: language.ids}}
              />
              <p class="m-0 mt-2 text-[11.5px] font-medium text-[#6f6d68]">
                {gettext(
                  "One list for every site. A person on a site named here also needs the permission to write it, which Who may use it gives; empty: no site writes it."
                )}
              </p>
            </div>

            <p
              :if={not language.default? and is_nil(@master)}
              class="m-0 mt-2 text-[11.5px] font-medium text-[#6f6d68]"
              data-testid={"settings-script-#{language.key}-master-only"}
            >
              {gettext("A master chooses the sites that may write it.")}
            </p>
          </section>
        </div>
      </Frame.part>
    </div>
    """
  end
end
