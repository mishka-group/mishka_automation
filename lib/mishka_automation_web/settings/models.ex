# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Settings.Models do
  @moduledoc """
  The Models and providers part of the Settings page (#31): the model providers of the site, each
  a card that opens its page (`MishkaAutomationWeb.Live.Admin.Dashboard.Settings.Provider`), the
  line about coding agents, the table "Which model does which job" and the notes under it.

  Automation has no AI plugin yet, so the providers, their models and the notes are
  `MishkaAutomation.Settings.Sample`'s. The jobs are a gervaz form
  (`MishkaAutomation.Settings.JobsForm`) whose choices are kept for the site
  (`MishkaAutomation.Settings.StandIns.jobs/1`): while it holds changes the head says "Changes not
  saved" with Discard and Save the jobs; a job that falls back to its own model is refused with
  one sentence. "Add a provider" opens a drawer of the providers not connected yet; a note opens
  a drawer that says what it means.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Settings.{JobsForm, Sample, StandIns}
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Settings.Frame
  alias MishkaCmsCoreWeb.Live.Admin.Windows
  alias MishkaGervaz.Toast

  @add "settings-provider-drawer"
  @fact "settings-model-fact-drawer"

  @impl true
  def mount(socket), do: {:ok, assign(socket, round: 0, dirty?: false, jobs: nil, fact: nil)}

  @impl true
  def update(%{heard: message}, socket), do: {:ok, heard(socket, message)}

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(Map.take(assigns, [:id, :part, :record, :context]))
      |> read()

    {:ok, new_socket}
  end

  defp read(%{assigns: %{jobs: nil}} = socket), do: fresh(socket)
  defp read(socket), do: socket

  defp fresh(socket) do
    site_id = socket.assigns.context[:site_id]
    off = StandIns.providers_off(site_id)

    providers =
      for provider <- Sample.providers() do
        %{provider | on?: provider.on? and provider.id not in off}
      end

    assign(socket, providers: providers, jobs: StandIns.jobs(site_id))
  end

  defp again(socket) do
    socket
    |> fresh()
    |> assign(round: socket.assigns.round + 1, dirty?: false)
  end

  defp heard(socket, {:form_dirty, "site-jobs-" <> _round, dirty?}),
    do: assign(socket, :dirty?, dirty?)

  defp heard(socket, {:form_saved, _mode, %JobsForm{}}) do
    Toast.send_toast(:ok, gettext("The jobs are saved. Steps follow from their next run."))
    again(socket)
  end

  defp heard(socket, {:settings_changed, "automation.models." <> _key}) do
    case socket.assigns.dirty? do
      true -> socket
      false -> again(socket)
    end
  end

  defp heard(socket, _message), do: socket

  @impl true
  def handle_event("discard", _params, %{assigns: %{dirty?: true}} = socket) do
    Toast.send_toast(:info, gettext("Your changes were discarded."))
    {:noreply, again(socket)}
  end

  def handle_event("discard", _params, socket), do: {:noreply, socket}

  def handle_event("add", _params, socket) do
    send(self(), {:settings_window, :open, @add, :drawer})
    {:noreply, socket}
  end

  def handle_event("fact", %{"index" => index}, socket) do
    case Integer.parse(index) do
      {number, ""} ->
        send(self(), {:settings_window, :open, @fact, :drawer})
        {:noreply, assign(socket, :fact, Enum.at(Sample.model_facts(), number))}

      _bad ->
        {:noreply, socket}
    end
  end

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        form_id: "site-jobs-#{assigns.round}",
        facts: Enum.with_index(Sample.model_facts()),
        machines: Sample.machines(),
        missing: Enum.reject(assigns.providers, & &1.on?),
        add: @add,
        fact_id: @fact
      )

    ~H"""
    <div id={@id}>
      <Frame.part
        title={gettext("Models and providers")}
        sub={
          gettext(
            "A key is a connection. Runs that start by themselves use API keys only. Press a provider to open it."
          )
        }
        testid="settings-models"
      >
        <:tools>
          <Components.action_button
            icon="plus"
            phx-click="add"
            phx-target={@myself}
            data-testid="settings-models-add"
          >
            {gettext("Add a provider")}
          </Components.action_button>
        </:tools>

        <div class="mt-3.5 grid grid-cols-2 gap-2.5 lg:grid-cols-4">
          <.link
            :for={provider <- @providers}
            navigate={Routes.provider_path(provider.id)}
            class={[
              "mk-card block rounded-[13px] border p-3 text-inherit no-underline",
              (provider.on? && "border-solid border-[#ecebe6] bg-white") ||
                "border-dashed border-[#c3c1f0] bg-[#faf9ff]"
            ]}
            data-testid={"settings-provider-" <> provider.id}
          >
            <span class="flex items-center gap-[9px]">
              <Frame.tile tone={provider.tone} letter={provider.letter} size={32} />
              <span class="min-w-0">
                <span class="block text-[13px] font-bold text-[#17161a]">{provider.name}</span>
                <span class="block text-[11px] font-medium text-[#6f6d68]">
                  {Sample.provider_sub(provider)}
                </span>
              </span>
            </span>
            <span class="mt-2.5 block">
              <span class={[
                "inline-flex items-center gap-1.5 whitespace-nowrap rounded-[20px] px-[9px] py-[3px] text-[10.5px] font-bold",
                (provider.on? && "bg-[#edf7f1] text-[#177a53]") || "bg-[#f2f1fc] text-[#4f4bcc]"
              ]}>
                {state_word(provider)}
              </span>
            </span>
          </.link>
        </div>

        <.link
          navigate={Routes.plugin_path("mishka_automation_coding")}
          class="mk-card mt-2.5 flex items-center gap-2.5 rounded-xl border border-[#dcdbf5] bg-[#faf9ff] px-[13px] py-2.5 text-[12.5px] font-semibold text-[#3a382f] no-underline"
          data-testid="settings-models-agents"
        >
          <span class="inline-flex text-[#4f4bcc]"><Components.glyph name="laptop" size={15} /></span>
          <span class="flex-auto">
            {gettext("A step can also run on your own agent instead of a model key.")}
            {machines_text(@machines)}
          </span>
          <span class="font-extrabold text-[#4f4bcc]">{gettext("Coding agents")}</span>
        </.link>

        <div class="mt-[18px] flex flex-wrap items-center justify-between gap-2.5">
          <div>
            <div class={["text-sm font-semibold text-[#17161a]", Components.space_font()]}>
              {gettext("Which model does which job")}
            </div>
            <div class="mt-0.5 text-xs font-medium text-[#6f6d68]">
              {gettext(
                "A step names a job, not a model. Change the model here and every step with that job follows."
              )}
            </div>
          </div>
          <div :if={@dirty?} class="mk-in flex items-center gap-2" data-testid="settings-jobs-dirty">
            <span class="inline-flex items-center whitespace-nowrap rounded-[20px] bg-[#fdf3dc] px-[11px] py-1 text-[10.5px] font-bold text-[#8a5a00]">
              {gettext("Changes not saved")}
            </span>
            <Components.action_button
              phx-click="discard"
              phx-target={@myself}
              class="h-8!"
              data-testid="settings-jobs-discard"
            >
              {gettext("Discard")}
            </Components.action_button>
            <Components.action_button
              variant={:primary}
              type="submit"
              form={@form_id <> "-form"}
              class="h-8! text-[12.5px]!"
              data-testid="settings-jobs-save"
            >
              {gettext("Save the jobs")}
            </Components.action_button>
          </div>
        </div>

        <div class="mt-3 overflow-x-auto">
          <div class="min-w-[640px]">
            <.live_component
              module={MishkaGervaz.Form.Web.Live}
              id={@form_id}
              resource={JobsForm}
              current_user={@context.actor}
              submit={:external}
              notify_dirty
              defaults={%{rows: @jobs, jobs: stored(@jobs)}}
            />
          </div>
        </div>

        <div class="mt-[13px] flex flex-wrap gap-1.5">
          <button
            :for={{fact, index} <- @facts}
            type="button"
            phx-click="fact"
            phx-value-index={index}
            phx-target={@myself}
            class={[
              "mk-b2 inline-flex cursor-pointer items-center gap-1.5 whitespace-nowrap rounded-[7px] border px-2 py-[3px] text-[11px] font-semibold",
              (fact.ok? && "border-[#cfe9dc] bg-[#edf7f1] text-[#177a53]") ||
                "border-[#ecebe6] bg-[#faf9f6] text-[#3a382f]"
            ]}
            data-testid="settings-model-fact"
          >
            {fact.title}
          </button>
        </div>
      </Frame.part>

      <Windows.drawer
        id={@add}
        title={gettext("Add a provider")}
        sub={
          gettext("Its key becomes a connection of this site. Models show up after the first check.")
        }
        icon="hero-sparkles"
      >
        <div class="flex flex-col gap-2" data-testid="settings-provider-drawer">
          <.link
            :for={provider <- @missing}
            navigate={Routes.provider_path(provider.id)}
            class="mk-card flex items-center gap-[11px] rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3 py-2.5 text-inherit no-underline"
          >
            <Frame.tile tone={provider.tone} letter={provider.letter} size={34} />
            <span class="min-w-0 flex-auto">
              <span class="block text-[13px] font-bold text-[#17161a]">{provider.name}</span>
              <span class="block text-[11.5px] font-medium text-[#6f6d68]">
                {(provider.needs == :address &&
                    gettext("A model you host. It needs an address this site can reach.")) ||
                  gettext("A hosted provider. It needs an API key.")}
              </span>
            </span>
            <Components.glyph name="chevr" size={14} class="text-[#a8a5a0]" />
          </.link>
          <p :if={@missing == []} class="m-0 text-[12.5px] font-medium text-[#6f6d68]">
            {gettext("Every provider Automation knows is connected.")}
          </p>
          <p class="m-0 mt-1 rounded-xl bg-[#f2f1ec] px-3 py-2.5 text-xs font-medium text-[#5c5a54]">
            {gettext("The key is sealed when it is saved. A step gets it only while it runs.")}
          </p>
        </div>
        <:actions>
          <Components.action_button phx-click={Windows.ask_close(@add)}>
            {gettext("Close")}
          </Components.action_button>
        </:actions>
      </Windows.drawer>

      <Windows.drawer
        id={@fact_id}
        title={(@fact && @fact.title) || gettext("Models and providers")}
        sub={gettext("Models and providers")}
        icon="hero-sparkles"
      >
        <div :if={@fact} class="flex flex-col gap-4" data-testid="settings-model-fact-drawer">
          <section>
            <h3 class="m-0 text-[12px] font-bold text-[#6f6d68]">{gettext("What it means")}</h3>
            <p class="mt-1 mb-0 text-[13px] font-medium text-[#3a382f]">{@fact.text}</p>
          </section>
          <section>
            <h3 class="m-0 text-[12px] font-bold text-[#6f6d68]">{gettext("Now")}</h3>
            <Frame.facts rows={@fact.rows} />
          </section>
        </div>
        <:actions>
          <Components.action_button phx-click={Windows.ask_close(@fact_id)}>
            {gettext("Close")}
          </Components.action_button>
        </:actions>
      </Windows.drawer>
    </div>
    """
  end

  defp state_word(%{on?: true}), do: gettext("Connected")
  defp state_word(%{needs: :address}), do: gettext("Add an address")
  defp state_word(_provider), do: gettext("Add a key")

  defp machines_text(%{connected: connected, idle: idle}) do
    count = ngettext("1 machine is connected", "%{count} machines are connected", connected)

    case idle do
      0 -> count <> "."
      idle -> gettext("%{connected}, %{idle} is idle.", connected: count, idle: idle)
    end
  end

  defp stored(jobs),
    do:
      Map.new(jobs, fn job ->
        {job.id,
         %{
           "model" => job.model,
           "effort" => to_string(job.effort),
           "fallback" => job.fallback
         }}
      end)
end
