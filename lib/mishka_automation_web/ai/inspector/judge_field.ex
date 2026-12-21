# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AI.Inspector.JudgeField do
  @moduledoc """
  The judge of a Compare models step (`MishkaAutomation.AI.Builder.PromptSetup`), a mishka_gervaz
  field type that shows and holds nothing: which model judges, and, as soon as a candidate is
  picked, that the judge may not grade it (`MishkaAutomation.AI.Judge.apart/2`). The check reads the
  site when the candidates change, and not again while something else is typed.
  """
  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  @behaviour MishkaGervaz.Form.Behaviours.FieldType

  alias MishkaAutomation.AI.Builder.Offers
  alias MishkaAutomation.AI.Judge
  alias MishkaAutomationWeb.Routes

  @impl MishkaGervaz.Form.Behaviours.FieldType
  def render(%{state: state} = assigns, _config) do
    assigns =
      assign(assigns,
        picked: picked(state),
        site_id: state.defaults[:site_id],
        judge: Offers.job(state.defaults[:offers], Judge.job()),
        field_id: assigns.id
      )

    ~H"""
    <div data-role="automation-own-label">
      <.live_component
        module={__MODULE__}
        id={@field_id <> "-judge"}
        picked={@picked}
        site_id={@site_id}
        judge={@judge}
      />
    </div>
    """
  end

  defp picked(%{form: %Phoenix.HTML.Form{} = form}),
    do: form |> Phoenix.HTML.Form.input_value(:candidates) |> List.wrap()

  defp picked(%{defaults: defaults}), do: List.wrap(defaults[:candidates])

  @impl MishkaGervaz.Form.Behaviours.FieldType
  def parse_params(_value, _config), do: nil

  @impl MishkaGervaz.Form.Behaviours.FieldType
  def default_ui, do: %{type: :text}

  @impl Phoenix.LiveComponent
  def update(%{picked: picked} = assigns, socket) do
    checked? = socket.assigns[:picked] == picked
    new_socket = assign(socket, assigns)

    {:ok, if(checked?, do: new_socket, else: checked(new_socket))}
  end

  defp checked(%{assigns: %{picked: picked, site_id: site_id}} = socket)
       when is_binary(site_id) and picked != [] do
    candidates =
      for %{} = named <- Enum.map(picked, &Offers.of/1),
          do: %{job: named["job"], model_id: named["model_id"]}

    case Judge.apart(site_id, candidates) do
      {:ok, _names} -> assign(socket, :said, nil)
      {why, sentence} -> assign(socket, :said, {why, sentence})
    end
  end

  defp checked(socket), do: assign(socket, :said, nil)

  @impl Phoenix.LiveComponent
  def render(assigns) do
    ~H"""
    <div id={@id} data-testid="ai-judge">
      <div class="flex justify-between gap-2 rounded-[12px] border border-(--pb-border) bg-(--pb-float) px-3 py-2.5 text-[12px] font-medium">
        <span class="shrink-0 text-(--pb-text-hint)">{gettext("The judge")}</span>
        <span
          class="min-w-0 break-words text-right font-bold text-(--pb-text-2)"
          data-testid="ai-judge-model"
        >
          {(@judge && @judge.model_name) || gettext("no model yet")}
        </span>
      </div>
      <p
        :if={@said}
        role="alert"
        data-testid="ai-judge-clash"
        data-why={elem(@said, 0)}
        class="m-0 mt-1.5 rounded-[11px] border border-(--pb-warning-line) bg-(--pb-warning-soft-5) px-3 py-2.5 text-[12px] font-semibold text-(--pb-warning-6)"
      >
        {elem(@said, 1)}
        <.link
          navigate={Routes.settings_path("models")}
          class="font-extrabold text-(--pb-focus) no-underline"
        >
          {gettext("Which model does which job")}
        </.link>
      </p>
    </div>
    """
  end
end
