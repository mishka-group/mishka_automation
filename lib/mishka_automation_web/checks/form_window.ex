# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Checks.FormWindow do
  @moduledoc """
  A window of Checks and learning (#337) that holds one gervaz form: its fields, what to know before
  sending it, Cancel and its own button. The form's id names one opening of it, so it opens empty.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.{Components, UIAdapter}
  alias MishkaCmsCoreWeb.Live.Admin.Windows

  attr(:id, :string, required: true)
  attr(:form, :string, required: true, doc: "the form's id, a new one for each opening")
  attr(:resource, :atom, required: true)
  attr(:user, :map, required: true)
  attr(:defaults, :map, default: %{})
  attr(:icon, :string, required: true)
  attr(:title, :string, required: true)
  attr(:sub, :string, required: true)
  attr(:width, :string, required: true)
  attr(:note, :string, required: true)
  attr(:submit, :string, required: true)
  attr(:save, :string, required: true, doc: "the button's test id")

  slot(:inner_block, doc: "what stands above the form")

  @doc "The window, see the moduledoc."
  def window(assigns) do
    ~H"""
    <UIAdapter.window
      id={@id}
      icon={@icon}
      title={@title}
      sub={@sub}
      request_close={Windows.ask_close(@id)}
      class={@width}
    >
      {render_slot(@inner_block)}
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form}
        resource={@resource}
        current_user={@user}
        submit={:external}
        notify_dirty
        defaults={@defaults}
      />
      <:footer>
        <span class="flex-auto text-[11.5px] font-medium text-[#6f6d68]">{@note}</span>
        <Components.action_button phx-click={Windows.ask_close(@id)}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form <> "-form"}
          phx-disable-with={gettext("Saving…")}
          data-testid={@save}
        >
          {@submit}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  @doc "The first sentence of a refused write, as a person reads it."
  @spec sentence(term()) :: String.t()
  def sentence(error) do
    case error |> Ash.Error.to_error_class() |> Map.get(:errors, []) do
      [%{field: _field, message: message} | _more] when is_binary(message) -> message
      _other -> gettext("Nothing was changed. You may not do this, or it is gone.")
    end
  end
end
