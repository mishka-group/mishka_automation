# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Settings.Models do
  @moduledoc """
  The Models and providers part of the Settings page (#31): the model providers of the site, each
  a card that opens its page (`MishkaAutomationWeb.Live.Admin.Dashboard.Settings.Provider`), the
  line about coding agents (no page until their plugin exists), the table "Which model does which job" and the notes under it.

  The providers, their models and the jobs are the site's rows (`MishkaAutomation.Settings.Providers`,
  #255): a card for each of them, and one for each kind the site has no row of yet, not connected,
  with "Add a key" or "Add an address" (`MishkaAutomation.Settings.Providers.cards/1`). The jobs'
  calls today and the notes under them (the last conformance test, the cache hits and the
  refusals of the week with how many fell back) are read from the site's rows
  (`MishkaAutomation.Settings.Providers.facts/3` over `MishkaAutomation.Spend.Page.models/4`, one
  query); a person who may not read usage sees a dash. A new usage row (`automation:<site>:spend`,
  handed on by the page) reads them again, while the jobs hold no changes. With no model a job may
  take, a hint under the table says why and links to Test it. The jobs are a
  gervaz form (`MishkaAutomation.Settings.JobsForm`) that sets each job's row: while it holds
  changes the head says "Changes not saved" with Discard and Save the jobs; a job that falls back
  to its own model, or a judge on the writer's model, is refused with one sentence: a toast names
  the job and the model (`refused/2`), and the focus moves to the refused row. "Add a
  provider" opens a drawer of the providers not connected yet and the kinds the site has none of;
  a note opens a drawer that says what it means. A provider is one site's, so on All sites the part
  asks for a site. It reads its rows again when they change (`{:settings_moved, kinds}` with
  `:models`), unless the jobs hold changes.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Coding.Machines
  alias MishkaAutomation.CodingMachine
  alias MishkaAutomation.Settings.{JobsForm, NoteModel, Providers, SecondModel}
  alias MishkaAutomation.Spend.Page, as: SpendPage
  alias MishkaAutomationWeb.{Components, Helpers, Routes, UIAdapter}
  alias MishkaAutomationWeb.Meanwhile
  alias MishkaAutomationWeb.Settings.Frame
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCoreWeb.Live.Admin.{Leave, Windows}
  alias MishkaGervaz.Toast
  alias Phoenix.LiveView.JS

  @add "settings-provider-drawer"
  @fact "settings-model-fact-drawer"

  @impl true
  def mount(socket),
    do: {:ok, assign(socket, round: 0, dirty?: false, jobs: nil, fact: nil, numbers: nil)}

  @impl true
  def update(%{heard: message}, socket), do: {:ok, heard(socket, message)}

  def update(assigns, socket), do: {:ok, Frame.open(socket, assigns, :jobs, &fresh/1)}

  defp fresh(socket) do
    %{actor: actor} = context = socket.assigns.context
    site_id = context[:site_id]
    providers = Providers.list(site_id)
    jobs = Providers.jobs(site_id, providers)

    socket
    |> assign(
      site_id: site_id,
      providers: providers,
      cards: Providers.cards(providers),
      missing: Providers.addable(providers),
      jobs: jobs,
      second: SecondModel.of(site_id),
      always: NoteModel.always?(site_id),
      models: Providers.job_models(providers),
      machines: Machines.counts(site_id),
      agents?: AccessPermissions.match?(actor, %{}, permissions: CodingMachine.readers()),
      reads?: SpendPage.reads?(actor)
    )
    |> numbers(&read_numbers/1)
  end

  # The jobs' calls today, the cache hits and the refusals: one query, for a reader of usage on a
  # site; `start` reads now (`read_numbers/1`) or in the background (`MishkaGervaz.Messages.start_read/3`).
  defp numbers(%{assigns: %{site_id: site_id, reads?: true}} = socket, start)
       when is_binary(site_id),
       do: start.(socket)

  defp numbers(socket, _start), do: assign(socket, :numbers, nil)

  defp read_numbers(socket), do: assign(socket, :numbers, numbers_now(socket.assigns))

  defp numbers_now(%{site_id: site_id, jobs: jobs, context: %{actor: actor}}),
    do: SpendPage.models(site_id, Enum.map(jobs, & &1.id), actor)

  defp read_later(socket) do
    assigns = Map.take(socket.assigns, [:site_id, :jobs, :context])
    MishkaGervaz.Messages.start_read(socket, :numbers, fn -> numbers_now(assigns) end)
  end

  defp again(socket) do
    socket
    |> fresh()
    |> assign(round: socket.assigns.round + 1, dirty?: false)
  end

  defp form_id(%{round: round}), do: "site-jobs-#{round}"

  defp heard(socket, {:form_dirty, "site-jobs-" <> _round, dirty?}),
    do: assign(socket, :dirty?, dirty?)

  # Heard after the form's own move to its field, whose first row is not always the refused one.
  defp heard(socket, {:form_failed, "site-jobs-" <> _round = form_id, _failure}) do
    target = form_id <> "-form-wrapper"
    Helpers.after_submit(socket, target, JS.focus_first(to: "##{target} [data-refused]"))
  end

  defp heard(socket, {:form_saved, _mode, %JobsForm{}}) do
    Toast.send_toast(:ok, gettext("The jobs are saved. Steps follow from their next run."))
    again(socket)
  end

  defp heard(%{assigns: %{dirty?: false}} = socket, %Phoenix.Socket.Broadcast{topic: topic})
       when binary_part(topic, byte_size(topic) - 6, 6) == ":spend",
       do: numbers(socket, &read_later/1)

  defp heard(socket, {:settings_moved, kinds}) do
    case {MapSet.member?(kinds, :models), socket.assigns.dirty?} do
      {true, false} -> again(socket)
      _held -> socket
    end
  end

  defp heard(socket, _message), do: socket

  @doc """
  The jobs form's `on_error` hook: a toast that names the refused job and its model, or says why
  the save was refused when no job was. What somebody else saved meanwhile is said in the form
  (`MishkaAutomationWeb.Meanwhile`).
  """
  @spec refused(Phoenix.HTML.Form.t(), map()) :: map()
  def refused(form, state) do
    case Meanwhile.crossed?(form) do
      true -> Meanwhile.on_error(form, state)
      false -> refused_job(form, state)
    end
  end

  defp refused_job(form, state) do
    form.source
    |> AshPhoenix.Form.raw_errors()
    |> Enum.find(&match?(%{path: [:jobs], message: _message}, &1))
    |> why_refused(state)
    |> then(&Toast.send_toast(:error, &1))

    state
  end

  defp why_refused(%{field: job, message: sentence, vars: vars}, %{defaults: defaults}) do
    row = Enum.find(defaults[:rows], &(&1.id == job))

    gettext("The jobs were not saved. {$job} with {$model}: {$sentence}",
      job: row.name,
      model: model_label(vars[:model_id], row, defaults[:models]),
      sentence: sentence
    )
  end

  defp why_refused(nil, %{form_errors: [message | _rest]}), do: message
  defp why_refused(nil, %{errors: %{jobs: [message | _rest]}}), do: message
  defp why_refused(nil, _state), do: gettext("The jobs were not saved.")

  defp model_label(id, row, models),
    do: Enum.find_value(models, row.labels[id] || id, fn {label, key} -> key == id && label end)

  @impl true
  def handle_async(:numbers, result, socket) do
    case MishkaGervaz.Messages.read_answered(socket, :numbers) do
      {:stale, stale_socket} -> {:noreply, stale_socket}
      {:fresh, fresh_socket} -> {:noreply, answered(fresh_socket, result)}
    end
  end

  # New numbers redraw the notes, and the jobs' table while it holds no changes.
  defp answered(%{assigns: %{dirty?: false}} = socket, {:ok, numbers}),
    do: assign(socket, numbers: numbers, round: socket.assigns.round + 1)

  defp answered(socket, {:ok, numbers}), do: assign(socket, :numbers, numbers)
  defp answered(socket, {:exit, _reason}), do: socket

  @impl true
  def handle_event("discard", _params, %{assigns: %{dirty?: true}} = socket) do
    Leave.forget(form_id(socket.assigns))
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
        {:noreply, assign(socket, :fact, Enum.at(facts(socket.assigns), number))}

      _bad ->
        {:noreply, socket}
    end
  end

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        form_id: form_id(assigns),
        facts: Enum.with_index(facts(assigns)),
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
            :if={@site_id}
            icon="plus"
            phx-click="add"
            phx-target={@myself}
            data-testid="settings-models-add"
          >
            {gettext("Add a provider")}
          </Components.action_button>
        </:tools>

        <Frame.note :if={is_nil(@site_id)} testid="settings-models-pick-site">
          {gettext(
            "A provider, its keys and its jobs are one site's. Pick a site in the top bar to see them."
          )}
        </Frame.note>

        <div :if={@site_id && @cards == []} class="mt-3.5" data-testid="settings-models-none">
          <button
            type="button"
            phx-click="add"
            phx-target={@myself}
            class="mk-card flex w-full cursor-pointer items-center gap-[11px] rounded-[13px] border border-dashed border-[#c3c1f0] bg-[#faf9ff] p-3 text-left"
          >
            <Frame.tile tone={:l} icon="plus" size={32} />
            <span class="min-w-0">
              <span class="block text-[13px] font-bold text-[#17161a]">
                {gettext("No provider yet")}
              </span>
              <span class="block text-[11px] font-medium text-[#6f6d68]">
                {gettext("Add one and its key becomes a connection of this site.")}
              </span>
            </span>
          </button>
        </div>

        <div :if={@cards != []} class="mt-3.5 grid grid-cols-2 gap-2.5 xl:grid-cols-4">
          <.link
            :for={provider <- @cards}
            navigate={Routes.provider_path(provider.id)}
            class={[
              "mk-card block rounded-[13px] border p-3 text-inherit no-underline",
              (provider.on? && !provider.off? && "border-solid border-[#ecebe6] bg-white") ||
                "border-dashed border-[#c3c1f0] bg-[#faf9ff]"
            ]}
            data-testid={"settings-provider-" <> provider.id}
          >
            <span class="flex items-center gap-[9px]">
              <Frame.tile tone={provider.tone} letter={provider.letter} size={32} />
              <span class="min-w-0">
                <span class="block text-[13px] font-bold text-[#17161a]">{provider.name}</span>
                <span class="block text-[11px] font-medium text-[#6f6d68]">
                  {Providers.sub(provider)}
                </span>
              </span>
            </span>
            <span class="mt-2.5 block">
              <span class={[
                "inline-flex items-center gap-1.5 whitespace-nowrap rounded-[20px] px-[9px] py-[3px] text-[10.5px] font-bold",
                (provider.off? && "bg-[#f2f1ee] text-[#6f6d68]") ||
                  (provider.on? && provider.failed? && "bg-[#fdf3dc] text-[#8a5a00]") ||
                  (provider.on? && "bg-[#edf7f1] text-[#177a53]") || "bg-[#f2f1fc] text-[#4f4bcc]"
              ]}>
                {state_word(provider)}
              </span>
            </span>
          </.link>
        </div>

        <div
          class="mt-2.5 flex items-center gap-2.5 rounded-xl border border-[#dcdbf5] bg-[#faf9ff] px-[13px] py-2.5 text-[12.5px] font-semibold text-[#3a382f]"
          data-testid="settings-models-agents"
        >
          <span class="inline-flex text-[#4f4bcc]"><Components.glyph name="laptop" size={15} /></span>
          <span class="flex-auto">
            {gettext("A step can also run on your own agent instead of a model key.")}
            {machines_text(@machines)}
          </span>
          <.link
            :if={@agents?}
            navigate={Routes.agents_path()}
            class="font-extrabold text-[#4f4bcc] hover:underline"
            data-testid="settings-models-agents-open"
          >
            {gettext("Coding agents")}
          </.link>
        </div>

        <div class="mt-[18px]">
          <div class={["text-sm font-semibold text-[#17161a]", Components.space_font()]}>
            {gettext("Which model does which job")}
          </div>
          <div class="mt-0.5 text-xs font-medium text-[#6f6d68]">
            {gettext(
              "A step names a job, not a model. Change the model here and every step with that job follows."
            )}
          </div>
        </div>

        <div :if={@site_id} class="mt-3">
          <.live_component
            module={MishkaGervaz.Form.Web.Live}
            id={@form_id}
            resource={JobsForm}
            current_user={@context.actor}
            submit={:external}
            notify_dirty
            notify_failed
            defaults={
              %{
                rows: @jobs,
                models: @models,
                jobs: JobsForm.kept(@jobs),
                second: @second,
                always: @always,
                opened: JobsForm.opened(@jobs, @second, @always),
                calls: @numbers && @numbers.job_calls,
                test_it: test_it(@providers)
              }
            }
          />
        </div>

        <%!-- Under the rows and stuck to the foot of the screen, above the phone's bar, so it is
              in sight from every row that is changed. --%>
        <div
          :if={@dirty?}
          class="mk-in sticky bottom-3 z-10 mt-3 flex flex-wrap items-center justify-end gap-2 rounded-xl border border-[#f0e1b8] bg-white px-3 py-2 shadow-[0_6px_18px_rgba(30,28,24,0.12)] max-[640px]:bottom-[76px]"
          data-testid="settings-jobs-dirty"
        >
          <span class="me-auto inline-flex items-center whitespace-nowrap rounded-[20px] bg-[#fdf3dc] px-[11px] py-1 text-[10.5px] font-bold text-[#8a5a00]">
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
        icon="spark"
        ui={UIAdapter}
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
          <Components.drawer_note class="mt-1">
            {gettext("The key is sealed when it is saved. A step gets it only while it runs.")}
          </Components.drawer_note>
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
        icon="spark"
        ui={UIAdapter}
      >
        <div :if={@fact} class="flex flex-col gap-[18px]" data-testid="settings-model-fact-drawer">
          <Components.drawer_section title={gettext("What it means")}>
            <p class="m-0 text-[12.5px] leading-[1.6] font-medium text-[#3a382f]">{@fact.text}</p>
          </Components.drawer_section>
          <Components.drawer_section title={gettext("Now")}>
            <Components.drawer_rows rows={@fact.rows} />
          </Components.drawer_section>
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

  defp facts(%{providers: providers, numbers: numbers, jobs: jobs}),
    do: Providers.facts(providers, numbers, jobs)

  defp facts(_assigns), do: []

  # Where the hint of an empty model select sends a person: the first connected provider's page
  # (where Test it is), nil when none is connected.
  defp test_it(providers) do
    case Enum.find(providers, &(&1.on? and not &1.off?)) do
      nil -> nil
      provider -> Routes.provider_path(provider.id)
    end
  end

  defp state_word(%{off?: true}), do: gettext("Turned off")
  defp state_word(%{on?: true, failed?: true}), do: gettext("Did not pass its test")
  defp state_word(%{on?: true}), do: gettext("Connected")
  defp state_word(%{needs: :address}), do: gettext("Add an address")
  defp state_word(_provider), do: gettext("Add a key")

  defp machines_text(%{connected: connected, idle: idle}) do
    count =
      gettext(
        ".input {$count :number}\n.match $count\n0 {{No machine is connected}}\none {{1 machine is connected}}\n* {{{$count} machines are connected}}",
        count: connected
      )

    case idle do
      0 -> count <> "."
      idle -> gettext("{$connected}, {$idle} is idle.", connected: count, idle: idle)
    end
  end
end
