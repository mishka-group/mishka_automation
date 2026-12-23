# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.ItemFields do
  @moduledoc """
  What one item of a list, or a group, holds (#346): the rows a field of type "A list" or "A group of
  fields" opens under itself, in the form of the workflow's inputs
  (`MishkaAutomation.Builder.WorkflowInputs`) and in a question's form
  (`MishkaAutomation.Builder.AskSetup`). Each has a name, a label, a type and whether it is required,
  one level deep; a field deeper than that is set in the Code view and kept here as it is.

  The two forms draw it as a gervaz key list inside the field's own row, with `keys/0`, shown while
  `holds?/1`. It is also the forms' events module: gervaz tells its `on_validate` hook of a row added
  to or removed from the outer list, and not of one removed here, so `handle/3` keeps that removal
  in the draft as `MishkaAutomation.Builder.Typed` keeps what is typed.
  """

  use MishkaGervaz.Form.Web.Events
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Typed

  @doc "The columns of one field of an item, as a gervaz key list takes them."
  @spec keys() :: [keyword()]
  def keys do
    [
      [name: :name, label: dgettext_noop("mishka_gervaz", "Name"), placeholder: "address"],
      [name: :label, label: dgettext_noop("mishka_gervaz", "Label")],
      [
        name: :type,
        type: :select,
        label: dgettext_noop("mishka_gervaz", "Type"),
        options: [
          {dgettext_noop("mishka_gervaz", "Short text"), "string"},
          {dgettext_noop("mishka_gervaz", "Long text"), "text"},
          {dgettext_noop("mishka_gervaz", "Whole number"), "integer"},
          {dgettext_noop("mishka_gervaz", "Number"), "float"},
          {dgettext_noop("mishka_gervaz", "Yes or no"), "boolean"},
          {dgettext_noop("mishka_gervaz", "Date"), "date"},
          {dgettext_noop("mishka_gervaz", "Date and time"), "datetime"}
        ]
      ],
      [name: :required, type: :checkbox, label: dgettext_noop("mishka_gervaz", "Required")]
    ]
  end

  @doc "Whether the field a row makes holds fields of its own."
  @spec holds?(map()) :: boolean()
  def holds?(%{"type" => type}), do: type in ~w(list group)
  def holds?(_row), do: false

  @doc "Whether the field a row makes is answered by a choice."
  @spec chooses?(map()) :: boolean()
  def chooses?(%{"type" => type}), do: type in ~w(select multi_select)
  def chooses?(_row), do: false

  @impl MishkaGervaz.Form.Web.Events
  def handle("remove_key_row" = event, %{"field" => field} = params, socket) do
    {:noreply, new_socket} = super(event, params, socket)
    state = new_socket.assigns.form_state

    Typed.changed(
      %{"_target" => ["form", field], "form" => AshPhoenix.Form.params(state.form.source)},
      state
    )

    {:noreply, new_socket}
  end

  def handle(event, params, socket), do: super(event, params, socket)
end
