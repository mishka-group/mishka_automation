# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Workflow.Tabs.Settings do
  @moduledoc """
  The Settings tab of One workflow (#56): its settings saved in place, all together
  (`MishkaAutomation.Workflow.Page.SettingsForm`, a gervaz form), with "Changes not saved" while the
  form holds changes and Discard; "How it runs" for a memory workflow
  (`MishkaAutomationWeb.Workflow.MemoryPanel`); and the Danger zone, Archive and Delete, which the
  page asks about first. A person who may not change it reads the same values without the form's buttons.

  The page tells it when the form holds changes (`send_update/2` with `dirty:`), and hands it what
  it hears (`heard:`): "How it runs" takes its workflow's numbers each second (`{:memory_numbers,
  row}`, from `MishkaAutomationWeb.Control.Memory`) and is drawn again when its site's memory runs
  are turned on or off or its site's memory state changes (`{:automation_settings, site, key}`);
  its "Last failures" reads this node's ring again when a failure was kept since it was drawn
  (`MishkaAutomation.Memory.Stats.failure_count/1`, read with each second's numbers). The site's
  limits and card times it names (`choices`) are read again when one of them is saved for the site
  or for every site (the core's `setting:updated` and `setting:destroyed`, which the page follows).
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Meanwhile
  alias MishkaAutomation.Memory.Stats
  alias MishkaAutomation.Resources.Validations.MayDelete
  alias MishkaAutomation.Settings.Defaults
  alias MishkaAutomation.Triggers
  alias MishkaAutomation.Workflow.Page.SettingsForm
  alias MishkaAutomation.Workflow.Readable
  alias MishkaAutomationWeb.{Components, Leave}
  alias MishkaAutomationWeb.People.Page, as: People
  alias MishkaAutomationWeb.Workflow.MemoryPanel
  alias MishkaCmsCoreWeb.Live.Admin.Panel
  alias MishkaGervaz.Toast
  alias MishkaGervaz.UIAdapters.Tailwind

  @choice_keys Enum.map(
                 [:max_seconds, :count_waiting, :refused_before_skip],
                 &Map.fetch!(Defaults.setting_keys(), &1)
               ) ++
                 Enum.map(
                   [:ends_after, :remind_after],
                   &Map.fetch!(MishkaAutomation.Decisions.Settings.keys(), &1)
                 )

  @impl true
  def update(%{heard: {:memory_numbers, row}}, socket) do
    case row[:workflow_id] == socket.assigns.workflow.id do
      true ->
        new_socket =
          socket
          |> assign(:memory_numbers, Map.new(Keyword.take(row, [:in_flight, :counts])))
          |> failures_seen()

        {:ok, new_socket}

      false ->
        {:ok, socket}
    end
  end

  def update(
        %{
          heard: %Phoenix.Socket.Broadcast{
            topic: "setting:" <> _event,
            payload: %{data: %{key: key, site_id: site_id}}
          }
        },
        socket
      ) do
    case key in @choice_keys and site_id in [nil, socket.assigns.workflow.site_id] do
      true -> {:ok, read(socket)}
      false -> {:ok, socket}
    end
  end

  def update(%{heard: {:automation_settings, _site_id, key}}, socket) do
    case key in [MishkaAutomation.Memory.sites_key(), MishkaAutomation.Memory.Control.state_key()] do
      true -> {:ok, update(socket, :memory_seen, &(&1 + 1))}
      false -> {:ok, socket}
    end
  end

  def update(%{heard: _message}, socket), do: {:ok, socket}
  def update(%{changed: true}, socket), do: {:ok, socket}
  def update(%{dirty: true}, socket), do: {:ok, assign(socket, :dirty, true)}
  def update(%{dirty: false}, socket), do: {:ok, assign(socket, dirty: false, saved_by: nil)}

  def update(%{saved_by: person}, %{assigns: %{dirty: true}} = socket),
    do: {:ok, assign(socket, :saved_by, saved_by(person, socket.assigns.context.actor))}

  def update(%{saved_by: _person}, socket), do: {:ok, socket}
  def update(%{retry: "choices"}, socket), do: {:ok, read(socket)}

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(workflow: assigns.record, context: assigns.context)
      |> assign_new(:dirty, fn -> false end)
      |> assign_new(:saved_by, fn -> nil end)
      |> assign_new(:round, fn -> 0 end)
      |> assign_new(:memory_seen, fn -> 0 end)
      |> assign_new(:memory_numbers, fn -> nil end)
      |> assign_new(:failures, fn -> Stats.failure_count(assigns.record.id) end)
      |> read_once()

    {:ok, new_socket}
  end

  # "Last failures" reads this node's ring again when a failure was kept since it was drawn: the
  # ring's counter is read with each second's numbers, so a failure costs no broadcast.
  defp failures_seen(%{assigns: %{workflow: workflow, failures: seen}} = socket) do
    case Stats.failure_count(workflow.id) do
      ^seen ->
        socket

      count ->
        send_update(MishkaGervaz.Table.Web.Live,
          id: MemoryPanel.failures_id(workflow),
          gervaz_refresh: true
        )

        assign(socket, :failures, count)
    end
  end

  defp read_once(%{assigns: %{choices: _read}} = socket), do: socket
  defp read_once(socket), do: read(socket)

  defp read(socket) do
    site_id = socket.assigns.workflow.site_id

    MishkaGervaz.Messages.assign_async(socket, :choices, fn ->
      {:ok, %{choices: choices(site_id)}}
    end)
  end

  defp choices(site_id) do
    runs = Defaults.get(site_id).runs
    cards = MishkaAutomation.Decisions.Settings.get(site_id)

    %{
      site_limit: runs.max_seconds,
      count_waiting: runs.count_waiting,
      card_hours: cards.ends_after,
      remind_minutes: cards.remind_after,
      refused_before_skip: runs.refused_before_skip,
      starts_wait_most: Triggers.Defaults.get("starts_wait_most", site_id),
      starts_wait_hours: Triggers.Defaults.get("starts_wait_hours", site_id)
    }
  end

  # What the form says while it holds unsaved words and the settings were saved elsewhere.
  defp saved_by(%{id: id}, %{id: id}),
    do:
      gettext(
        "You saved these settings in another tab while this one was open. What you typed here is kept. If you changed the same thing in both, saving asks before it writes over it."
      )

  defp saved_by(person, reader) do
    gettext(
      "{$name} saved these settings while you had them open. What you typed is kept. If you both changed the same thing, saving asks before it writes over theirs.",
      name: name(person, reader)
    )
  end

  defp name(%{email: _email} = person, reader), do: People.name(person, reader)
  defp name(_nobody, _reader), do: gettext("Somebody")

  defp form_id(%{round: round}), do: "workflow-settings-#{round}"

  @impl true
  def handle_event("discard", _params, %{assigns: %{dirty: true}} = socket) do
    Leave.forget(form_id(socket.assigns))
    Toast.send_toast(:info, gettext("Your changes were discarded."))
    {:noreply, socket |> update(:round, &(&1 + 1)) |> assign(dirty: false, saved_by: nil)}
  end

  def handle_event("discard", _params, socket) do
    Toast.send_toast(:info, gettext("There is nothing to discard."))
    {:noreply, socket}
  end

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        may?: MishkaAutomation.Hooks.WorkflowPage.publisher?(assigns.context),
        deletable?: MayDelete.check(assigns.workflow, assigns.context.actor) == :ok,
        form_id: form_id(assigns)
      )

    ~H"""
    <div
      class="grid grid-cols-1 items-start gap-4 lg:grid-cols-[minmax(0,1.5fr)_minmax(0,1fr)]"
      data-testid="workflow-settings"
    >
      <section class="rounded-2xl border border-[#ecebe6] bg-white p-5 shadow-[0_1px_2px_rgba(30,28,24,0.04)]">
        <div class="flex flex-wrap items-center justify-between gap-2.5">
          <div>
            <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
              {gettext("Settings")}
            </h2>
            <div class="mt-[3px] text-xs font-medium text-[#6f6d68]">
              {gettext("These do not change its steps. The steps are edited in the builder.")}
            </div>
          </div>
          <span
            :if={@dirty}
            class="inline-flex items-center rounded-[20px] bg-[#fdf3dc] px-[11px] py-1 text-[10.5px] font-bold text-[#8a5a00]"
            data-testid="settings-dirty"
          >
            {gettext("Changes not saved")}
          </span>
        </div>
        <p
          :if={@saved_by}
          role="status"
          class="m-0 mt-3 rounded-[11px] bg-[#fdf3dc] px-3.5 py-2.5 text-[12.5px] font-medium text-[#8a5a00]"
          data-testid="settings-saved-by"
        >
          {@saved_by}
        </p>
        <Panel.panel :let={choices} async={@choices} key={:choices} rows={6} class="mt-4">
          <fieldset disabled={!@may?} class="m-0 border-0 p-0">
            <.live_component
              module={MishkaGervaz.Form.Web.Live}
              id={@form_id}
              resource={MishkaAutomation.Workflow.Page.SettingsForm}
              current_user={@context.actor}
              submit={:external}
              notify_dirty
              defaults={defaults(@workflow, choices)}
            />
          </fieldset>
          <div :if={@may?} class="mt-[18px] flex justify-end gap-2">
            <Components.action_button
              phx-click="discard"
              phx-target={@myself}
              data-testid="settings-discard"
            >
              {gettext("Discard")}
            </Components.action_button>
            <button
              type="submit"
              form={@form_id <> "-form"}
              data-testid="settings-save"
              class={[
                "inline-flex h-10 items-center gap-2 rounded-[11px] bg-[linear-gradient(140deg,#625ee0,#4f4bcc)] px-[18px] text-[13px] font-bold text-white shadow-[0_5px_14px_rgba(79,75,204,0.28)] hover:opacity-95",
                Tailwind.working_class()
              ]}
            >
              <Tailwind.working label={gettext("Saving…")}>
                {gettext("Save changes")}
              </Tailwind.working>
            </button>
          </div>
        </Panel.panel>
      </section>

      <div class="flex min-w-0 flex-col gap-4">
        <MemoryPanel.panel
          :if={MemoryPanel.shown?(@workflow)}
          workflow={@workflow}
          actor={@context.actor}
          may?={@may?}
          round={@round}
          seen={@memory_seen}
          numbers={@memory_numbers}
        />
        <section
          :if={@may?}
          class="rounded-2xl border border-[#ecebe6] bg-white p-5 shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
          data-testid="danger-zone"
        >
          <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
            {gettext("Danger zone")}
          </h2>
          <div class="mt-3 flex flex-col gap-2.5">
            <div
              :if={@workflow.state != :archived}
              class="flex items-center gap-3 rounded-xl border border-[#ecebe6] px-3.5 py-3"
            >
              <span class="flex-auto">
                <span class="block text-[12.5px] font-bold text-[#17161a]">
                  {gettext("Archive this workflow")}
                </span>
                <span class="block text-[11.5px] font-medium text-[#6f6d68]">
                  {gettext(
                    "It starts nothing. Runs that have not ended are stopped, the others are kept. You can restore it."
                  )}
                </span>
              </span>
              <Components.action_button phx-click="archive" data-testid="danger-archive">
                {gettext("Archive")}
              </Components.action_button>
            </div>
            <div class="flex items-center gap-3 rounded-xl border border-[#f0dcd8] px-3.5 py-3">
              <span class="flex-auto">
                <span class="block text-[12.5px] font-bold text-[#17161a]">
                  {gettext("Delete it for good")}
                </span>
                <span
                  id="danger-delete-text"
                  class="block text-[11.5px] font-medium text-[#6f6d68]"
                  data-testid="danger-delete-text"
                >
                  {delete_text(@workflow, @context.actor)}
                </span>
              </span>
              <Components.action_button
                phx-click="delete"
                class={!@deletable? && "cursor-not-allowed opacity-50"}
                disabled={!@deletable?}
                aria-disabled={!@deletable? && "true"}
                title={!@deletable? && delete_text(@workflow, @context.actor)}
                aria-describedby="danger-delete-text"
                data-testid="danger-delete"
              >
                {gettext("Delete")}
              </Components.action_button>
            </div>
          </div>
        </section>
      </div>
    </div>
    """
  end

  # What Delete does for `actor` now, from the loaded run count and the site's wait (an ETS read).
  defp delete_text(%{run_count: count} = workflow, actor) when is_integer(count) and count > 0 do
    case {workflow.state, MayDelete.check(workflow, actor), MayDelete.skips_wait?(actor)} do
      {:archived, :ok, true} ->
        gettext(
          ".input {$count :number}\n.match $count\none {{It has 1 run. You can delete it now, with its run.}}\n* {{It has {$count} runs. You can delete it now, with its runs.}}",
          count: count
        )

      {:archived, :ok, false} ->
        gettext(
          ".input {$count :number}\n.match $count\none {{It has 1 run. It can be deleted now, with its run.}}\n* {{It has {$count} runs. It can be deleted now, with its runs.}}",
          count: count
        )

      {:archived, {:error, error}, _master?} ->
        error[:message]

      {_state, _may?, true} ->
        gettext(
          ".input {$count :number}\n.match $count\none {{It has 1 run. Archive it first; then you can delete it at once, with its run.}}\n* {{It has {$count} runs. Archive it first; then you can delete it at once, with its runs.}}",
          count: count
        )

      {_state, _may?, false} ->
        gettext("It has {$n} runs. Archive it first; it can be deleted {$days} days later.",
          n: count,
          days: MayDelete.days(workflow.site_id)
        )
    end
  end

  defp delete_text(_workflow, _actor), do: gettext("It has no runs, so it can be deleted now.")

  @doc """
  What the settings form opens with for `workflow`, with the choices read for it: the site's run
  limit (`site_limit`), whether it counts time waiting for a person (`count_waiting`), and its
  cards' wait and reminder (`card_hours`, `remind_minutes`) and its refused calls before runs are
  skipped (`refused_before_skip`) and its two limits of the starts that wait under `site`, so the form names the
  site's defaults and says when the site's limit ends a run or a card first; and whether a master
  turned memory runs on for the site (`memory_on`), which "How it runs" offers only then.
  """
  @spec defaults(map(), map()) :: map()
  def defaults(workflow, choices) do
    %{
      workflow_id: workflow.id,
      opened: workflow |> SettingsForm.kept() |> Meanwhile.opened(),
      site_id: workflow.site_id,
      name: workflow.name,
      description: get_in(Readable.of(workflow), ["meta", "description"]),
      project_id: workflow.project_id,
      owner_id: workflow.owner_id,
      remind_after_minutes: value(workflow.remind_after_minutes),
      card_wait_hours: value(workflow.card_wait_hours),
      cards_in_chat: workflow.cards_in_chat,
      tell_owner: value(workflow.tell_owner),
      max_parallel_runs: value(workflow.max_parallel_runs),
      step_retries: value(workflow.step_retries),
      max_run_seconds: value(workflow.max_run_seconds),
      keep_days: value(workflow.keep_days),
      refused_before_skip: value(workflow.refused_before_skip),
      while_refused: value(workflow.while_refused),
      starts_wait_most: value(workflow.starts_wait_most),
      starts_wait_hours: value(workflow.starts_wait_hours),
      starter_permission: value(workflow.starter_permission),
      run_mode: value(workflow.run_mode),
      memory_on: MishkaAutomation.Memory.on?(workflow.site_id),
      run_limits: run_limits(workflow.max_run_seconds, choices.site_limit),
      site: choices
    }
  end

  defp value(nil), do: ""
  defp value(value), do: to_string(value)

  @doc """
  The run limit's choices (#56, the owner's Question 6): the site's default with its time, 2
  minutes, 10 minutes, 1 hour, 1 day and no limit, and the workflow's own when the builder set
  another.
  """
  @spec run_limits(non_neg_integer() | nil, non_neg_integer() | nil) :: [{String.t(), String.t()}]
  def run_limits(own, site) do
    choices = [
      {gettext("The site default ({$time})", time: duration(site)), ""},
      {gettext("2 minutes"), "120"},
      {gettext("10 minutes"), "600"},
      {gettext("1 hour"), "3600"},
      {gettext("1 day"), "86400"},
      {gettext("No limit"), "0"}
    ]

    case own in [nil, 0, 120, 600, 3600, 86_400] do
      true -> choices
      false -> choices ++ [{duration(own), to_string(own)}]
    end
  end

  @doc ~s(A time in seconds in words: "no limit" for none or `0`, "1 day", "2 hours", "10 minutes".)
  @spec duration(non_neg_integer() | nil) :: String.t()
  def duration(nil), do: gettext("no limit")
  def duration(0), do: gettext("no limit")

  def duration(s) when rem(s, 86_400) == 0,
    do:
      gettext(".input {$count :number}\n.match $count\none {{1 day}}\n* {{{$count} days}}",
        count: div(s, 86_400)
      )

  def duration(s) when rem(s, 3600) == 0,
    do:
      gettext(".input {$count :number}\n.match $count\none {{1 hour}}\n* {{{$count} hours}}",
        count: div(s, 3600)
      )

  def duration(s) when rem(s, 60) == 0,
    do:
      gettext(".input {$count :number}\n.match $count\none {{1 minute}}\n* {{{$count} minutes}}",
        count: div(s, 60)
      )

  def duration(s),
    do:
      gettext(".input {$count :number}\n.match $count\none {{1 second}}\n* {{{$count} seconds}}",
        count: s
      )
end
