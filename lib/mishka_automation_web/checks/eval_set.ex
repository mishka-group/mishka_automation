# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Checks.EvalSet do
  @moduledoc """
  "Run the eval set" in the head of Checks and learning (#337, design board Checks): asks first, then
  starts a run of every suite of the site (`MishkaAutomation.EvalFullRun :start`), as "Run every suite"
  on Evals does. While one goes on it says how far it is and leads to Evals.

  For a master who shows every site the press opens a window that asks for the site
  (`MishkaAutomation.Evals.Page.FullRunForm`).

  It is pale with its reason on a site with no example to run, and not drawn for a
  person who may not start a run or while Evals is switched off (`MishkaAutomation.Settings.Features`).
  Two reads off the paint, again when a full run changes. It speaks with the page as a section does
  (`MishkaAutomationWeb.Checks.Section`).

  Its test ids are `checks-eval-set` and, in the window, `checks-eval-set-save`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{EvalFullRun, Scope}
  alias MishkaAutomation.Evals.{FullRuns, Overview}
  alias MishkaAutomation.Evals.Page.FullRunForm
  alias MishkaAutomation.Settings.Features
  alias MishkaAutomationWeb.Checks.{FormWindow, Section}
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Evals.{Parts, Words}
  alias MishkaAutomationWeb.Knowledge.Words, as: Knowledge
  alias MishkaAutomationWeb.Live.Refresh
  alias MishkaGervaz.Toast

  @window "checks-eval-set-window"

  @doc "What it hears beside the page's own topics: a run of every suite that changed."
  @spec topics(String.t()) :: [String.t()]
  def topics(site_id), do: ["automation:eval_full_run:#{site_id}:changed"]

  @impl true
  def mount(socket),
    do: {:ok, assign(socket, full: nil, count: nil, refresh_due: nil, window: nil)}

  @impl true
  def update(%{heard: message}, socket), do: {:ok, heard(socket, message)}

  def update(%{id: id, context: context}, socket) do
    new_socket =
      socket
      |> assign(id: id, context: context, may?: Features.on?(:evals) and may?(context))
      |> first()

    {:ok, new_socket}
  end

  defp may?(%{actor: actor, site_id: site_id}),
    do: Scope.may?(EvalFullRun, :start, actor, site_id)

  defp first(%{assigns: %{may?: false}} = socket), do: socket
  defp first(%{assigns: %{context: %{site_id: nil}}} = socket), do: socket

  defp first(socket), do: Section.first(socket, &read/1)

  defp refresh(socket), do: Refresh.refresh(socket, &read/1, now: true)

  defp read(%{assigns: %{context: %{actor: actor, site_id: site_id}}}),
    do: fn -> %{full: Overview.full(actor), count: FullRuns.count(actor, site_id)} end

  ## What it hears

  defp heard(%{assigns: %{started?: true}} = socket, {:moved, topics}) do
    case Section.moved?(topics, &topics/1, socket.assigns.context.site_id) do
      true -> refresh(socket)
      false -> socket
    end
  end

  defp heard(%{assigns: %{refresh_due: due}} = socket, :refresh_due) when is_reference(due),
    do: Refresh.due(socket, &read/1)

  defp heard(%{assigns: %{context: context}} = socket, {:answer, "eval_set", _params}) do
    case Scope.create(EvalFullRun, :start, %{}, context.actor, context.site_id) do
      {:ok, _full} ->
        runs(gettext("The eval set runs now."))

      {:error, _error} ->
        Toast.send_toast(:warn, gettext("It could not start. Try again."))
    end

    refresh(socket)
  end

  defp heard(socket, {:form_saved, :create, %FullRunForm{site_id: site_id}}) do
    Section.window(:close, @window)
    runs(gettext("The eval set of {$site} runs now.", site: Knowledge.site_name(site_id)))
    assign(socket, :window, nil)
  end

  defp heard(socket, _message), do: socket

  defp runs(text),
    do:
      Toast.send_toast(:ok, text,
        navigate: Routes.evals_path(),
        link_label: gettext("Follow it")
      )

  @impl true
  def handle_event("run", _params, %{assigns: %{full: %{state: :running}}} = socket) do
    Toast.send_toast(:info, gettext("The eval set is running. Follow it on Evals."),
      navigate: Routes.evals_path(),
      link_label: gettext("Follow it")
    )

    {:noreply, socket}
  end

  def handle_event("run", _params, %{assigns: %{may?: true, context: %{site_id: nil}}} = socket) do
    Section.window(:open, @window)
    {:noreply, assign(socket, :window, System.unique_integer([:positive]))}
  end

  def handle_event("run", _params, %{assigns: %{may?: true, count: %{cases: cases}}} = socket)
      when cases > 0 do
    confirm = [
      title: gettext("Run every suite now?"),
      body: body(socket.assigns.count),
      tone: :info,
      confirm_label: gettext("Run them")
    ]

    {:noreply, Section.ask(socket, confirm, "eval_set")}
  end

  def handle_event("run", _params, socket), do: {:noreply, socket}

  defp body(%{suites: suites, cases: cases}) do
    Enum.join(
      [
        gettext("{$cases} cases of {$suites} suites run on the models in use.",
          cases: cases,
          suites: suites
        ),
        Words.by_hand(),
        gettext("Nothing is published or changed by it.")
      ],
      " "
    )
  end

  @impl true
  def handle_async(:refresh, {:ok, read}, socket),
    do: {:noreply, socket |> assign(read) |> Refresh.refreshed(&read/1)}

  def handle_async(:refresh, {:exit, _reason}, socket),
    do: {:noreply, Refresh.refreshed(socket, &read/1)}

  @impl true
  def render(assigns) do
    every? = is_nil(assigns.context.site_id)
    assigns = assign(assigns, cannot: cannot(assigns), every?: every?, id_of_window: @window)

    ~H"""
    <span id={@id} class="contents">
      <span :if={@may?} title={@cannot}>
        <Components.action_button
          variant={:secondary}
          icon={(running?(@full) && "loop") || "play"}
          icon_size={13}
          phx-click="run"
          phx-target={@myself}
          disabled={!@every? and !running?(@full) and (is_nil(@count) or is_binary(@cannot))}
          class="h-10! max-[640px]:h-11!"
          data-testid="checks-eval-set"
        >
          {text(@full)}
        </Components.action_button>
      </span>
      <FormWindow.window
        :if={@window}
        id={@id_of_window}
        form={"checks-eval-set-form-#{@window}"}
        user={@context.actor}
        resource={FullRunForm}
        icon="play"
        title={gettext("Run the eval set")}
        sub={gettext("Every suite of one site, one after the other.")}
        width="sm:w-[min(520px,calc(100vw-48px))]"
        note={gettext("It costs what the models cost. Follow it on Evals.")}
        submit={gettext("Run them")}
        save="checks-eval-set-save"
      />
    </span>
    """
  end

  defp running?(%{state: :running}), do: true
  defp running?(_over), do: false

  defp cannot(%{count: %{cases: 0}}), do: gettext("No suite has a case to run")
  defp cannot(_ready), do: nil

  defp text(%{state: :running, suite_ids: suites} = full),
    do: gettext("Running {$at} of {$of}", at: Parts.turn(full), of: length(suites))

  defp text(_over), do: gettext("Run the eval set")
end
