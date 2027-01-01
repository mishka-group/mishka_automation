# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Page.CaptureSubmit do
  @moduledoc """
  The save of Capture's form (`MishkaAutomation.Knowledge.Page.CaptureForm`): gervaz's own, and a file it
  refused is taken off the form. The reason stays under the field, and nothing is left on the form that
  leaving the page would ask about.

  A file still on its way, or one the browser's check refused, stays: that save did not look at it yet.
  """

  alias AshPhoenix.Form
  alias MishkaGervaz.Form.Web.Events.{SubmitHandler, UploadHandler}
  alias MishkaGervaz.Form.Web.{State, UploadHelpers}

  @doc "gervaz's own save, then a refused file is let go."
  @spec submit(State.t(), map(), Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def submit(state, params, socket),
    do: state |> SubmitHandler.Default.submit(params, socket) |> let_go()

  defp let_go(%{assigns: %{form_state: %{errors: %{upload: [_reason | _more]}} = state}} = socket) do
    name = UploadHelpers.namespaced_upload_name(:upload, state.static.id)
    entries = socket.assigns.uploads[name].entries

    case Enum.all?(entries, & &1.done?) do
      true -> entries |> Enum.reduce(socket, &taken_off/2) |> settled()
      false -> socket
    end
  end

  defp let_go(socket), do: socket

  defp taken_off(%{ref: ref}, %{assigns: %{form_state: state}} = socket),
    do: UploadHandler.Default.cancel_upload(state, :upload, ref, socket)

  # The refused save left the file in the form's values, and LiveView lets the entry itself go only once
  # its upload has ended, so what the form still holds is said here.
  defp settled(%{assigns: %{form_state: state}} = socket) do
    form = Form.update_params(state.form, &Map.delete(&1, "upload"))
    held = State.Helpers.held_values(%{state | form: form})

    new_state =
      State.update(state, form: form, dirty?: held != (state.start_values || held))

    Phoenix.Component.assign(socket, :form_state, new_state)
  end
end
