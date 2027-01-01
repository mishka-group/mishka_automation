# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.StepType.Actions do
  @moduledoc """
  What the buttons of the One step type page (#63) do, each the `handle` of its
  `:header_action` part (`MishkaAutomation.Hooks.StepTypePage`), called with the page's socket:

    * `open_try/2` opens "Try its form" (`MishkaAutomation.StepType.Page.TryForm`);
    * `ask_off/2` asks why first, and the page's `"do_turn_off"` turns it off with Undo;
    * `turn_on/2` turns it on at once (also the banner's "Turn it on" and the Undo);
    * `new_workflow/2` sets up a new workflow that holds one step of the type, on the Templates
      page (`MishkaAutomation.Template.step_key/1`): its draft is made with that step.

  The page assigns `record` (the `MishkaAutomation.StepType.Page.Record`) and `current_user`; a write
  is the person's, on the record's site.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import Phoenix.Component, only: [assign: 2, update: 3]

  alias MishkaAutomationWeb.Undo
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Windows}
  alias MishkaGervaz.Toast

  @try_window "step-type-try-window"

  @doc "The id of the \"Try its form\" window."
  @spec try_window_id() :: String.t()
  def try_window_id, do: @try_window

  @doc """
  Opens "Try its form", a new form each time, with no result of a try before it (the try made
  before is dropped when the window runs the next one).
  """
  @spec open_try(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def open_try(socket, _params) do
    socket
    |> update(:form_round, &(&1 + 1))
    |> assign(try_site: nil, try_values: %{}, try_result: nil, try_error: nil)
    |> Windows.open(@try_window)
  end

  @doc "Asks to turn the step type off on the site, with why."
  @spec ask_off(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def ask_off(%{assigns: %{record: record}} = socket, _params) do
    used = record.used_by || 0

    confirm = [
      title: gettext("Turn off \"{$title}\" on this site?", title: record.label),
      body:
        gettext(
          ".input {$count :number}\n.match $count\none {{It leaves the library of the builder. 1 workflow uses it: it keeps running on its live version, and a new version with this step cannot be published until it is on again.}}\n* {{It leaves the library of the builder. {$count} workflows use it: they keep running on their live version, and a new version with this step cannot be published until it is on again.}}",
          count: used
        ),
      tone: :danger,
      confirm_label: gettext("Turn it off"),
      reason: [
        label: gettext("Why"),
        placeholder: gettext("We do not want outside calls from workflows"),
        required: true
      ]
    ]

    Ask.ask(socket, confirm, record, "do_turn_off")
  end

  @doc "Turns the step type off with `reason`, and offers Undo."
  @spec turn_off(Phoenix.LiveView.Socket.t(), String.t()) ::
          {:ok, Phoenix.LiveView.Socket.t()} | {:error, Phoenix.LiveView.Socket.t()}
  def turn_off(%{assigns: %{record: record}} = socket, reason) do
    case MishkaAutomation.turn_step_type_off(record.key, reason, opts(socket)) do
      {:ok, _switch} ->
        toasted =
          Toast.push(
            socket,
            :warn,
            gettext("\"{$title}\" is off on this site.", title: record.label),
            undo: {:turn_on, [record.key]}
          )

        {:ok, toasted}

      {:error, error} ->
        {:error, refused(socket, error)}
    end
  end

  @doc "Turns the step type on again, with no question."
  @spec turn_on(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def turn_on(%{assigns: %{record: record}} = socket, _params) do
    case MishkaAutomation.turn_step_type_on(record.key, opts(socket)) do
      {:ok, _switch} ->
        socket
        |> Undo.forget(&match?({:turn_on, _keys}, &1))
        |> Toast.push(:ok, gettext("\"{$title}\" can be used again.", title: record.label))

      {:error, error} ->
        refused(socket, error)
    end
  end

  @doc """
  Opens the Templates page's setup of a workflow that holds one step of the type, so "Create the
  workflow" makes the draft with that step.
  """
  @spec new_workflow(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def new_workflow(%{assigns: %{record: record}} = socket, _params) do
    query = URI.encode_query(%{"template" => MishkaAutomation.Template.step_key(record.key)})
    Phoenix.LiveView.push_navigate(socket, to: "/admin/dashboard/automation/templates?" <> query)
  end

  @doc """
  The actor and tenant of a write on the record's site: the site the person works in, their own
  or the one a master picked in the top bar (on All sites the page offers no switch).
  """
  @spec opts(Phoenix.LiveView.Socket.t()) :: keyword()
  def opts(%{assigns: %{record: record, current_user: user}}),
    do: [actor: user, tenant: record.site_id]

  defp refused(socket, error),
    do:
      Toast.push(
        socket,
        :error,
        MishkaGervaz.Errors.extract_error_message(error, MishkaAutomation.StepTypeSwitch)
      )
end
