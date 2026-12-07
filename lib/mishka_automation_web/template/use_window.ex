# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Template.UseWindow do
  @moduledoc """
  "Use" on a card of the Templates page (#34, #108): a short window with the gervaz form of
  `MishkaAutomation.Template.Page.UseForm` (the name, the template's name filled in, and its
  questions), the template's usual cost when it declares one (`Parts.usual_cost/1`, #115), one line for each connection the site has not made (it warns, never blocks),
  "Create and open in the builder" and "Set up step by step".

  The page draws it, opens it while the address holds `use=1` and closes it when that goes. Its
  close button, backdrop and Escape push `"use_close"` to the page, and "Set up step by step"
  pushes `"step_by_step"`: both change the address, so a reload or Back opens what it shows. The
  form answers the page with `{:form_saved, :create, %UseForm{workflow_id: id}}`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Template
  alias MishkaAutomation.Template.Page.UseForm
  alias MishkaAutomationWeb.{Components, UIAdapter}
  alias MishkaAutomationWeb.Template.Parts
  alias Phoenix.LiveView.JS

  @window "template-use-window"

  @doc "The id of the window."
  @spec window() :: String.t()
  def window, do: @window

  @doc "The window for the template `entry`; `needs` are `MishkaAutomation.Template.needs/3`'s."
  attr(:entry, :map, required: true)
  attr(:needs, :list, required: true)
  attr(:context, :map, required: true)
  attr(:round, :integer, required: true, doc: "starts the form over when it changes")

  def window(assigns) do
    assigns =
      assign(assigns,
        id: @window,
        form_id: "template-use-#{:erlang.phash2(assigns.entry.key)}-#{assigns.round}",
        missing: Enum.reject(assigns.needs, & &1.connected?),
        no_site: is_nil(assigns.context[:site_id])
      )

    ~H"""
    <div data-testid="template-use-window">
      <UIAdapter.window
        id={@id}
        icon="spark"
        title={gettext(~s(Use "%{name}"), name: @entry.name)}
        sub={
          gettext(
            "It is made as a draft at level 1: every step asks you. The builder opens with its steps."
          )
        }
        request_close={JS.push("use_close")}
      >
        <div :if={@entry.usual_cost} class="mb-3">
          <Parts.usual_cost cost={@entry.usual_cost} />
        </div>
        <div :if={@missing != []} class="mb-3 flex flex-col gap-1.5">
          <p
            :for={need <- @missing}
            class="m-0 rounded-[10px] border border-[#f3e3b8] bg-[#fdf8ea] px-[11px] py-2 text-[11.5px] font-semibold leading-normal text-[#6b4a00]"
            data-testid="template-use-need"
          >
            {gettext(
              "%{name} is not connected yet. The workflow is made anyway and asks for it before its first run.",
              name: need.name
            )}
          </p>
        </div>
        <p
          :if={@no_site}
          class="m-0 text-xs font-semibold text-[#6f6d68]"
          data-testid="template-use-pick-site"
        >
          {gettext("Pick a site in the top bar to set this template up there.")}
        </p>
        <.live_component
          :if={not @no_site}
          module={MishkaGervaz.Form.Web.Live}
          id={@form_id}
          resource={UseForm}
          current_user={@context.actor}
          submit={:external}
          defaults={
            %{
              template: @entry.key,
              site_id: @context[:site_id],
              actor: @context.actor,
              name: @entry.name,
              asks?: not is_nil(@entry.questions),
              answers: Template.default_answers(@entry)
            }
          }
          notify_dirty
        />
        <:footer>
          <Components.action_button phx-click="step_by_step" data-testid="template-use-step-by-step">
            {gettext("Set up step by step")}
          </Components.action_button>
          <span class="flex-auto"></span>
          <Components.action_button
            :if={not @no_site}
            variant={:primary}
            type="submit"
            form={@form_id <> "-form"}
            data-testid="template-use-create"
          >
            {gettext("Create and open in the builder")}
          </Components.action_button>
        </:footer>
      </UIAdapter.window>
    </div>
    """
  end
end
