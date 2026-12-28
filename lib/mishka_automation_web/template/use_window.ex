# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Template.UseWindow do
  @moduledoc """
  "Use" on a card of the Templates page (#34, #108): a short window with the gervaz form of
  `MishkaAutomation.Template.Page.UseForm` (the name, the template's name filled in, and its
  questions, and for a master the Site last), the template's usual cost when it declares one
  (`Parts.begins/1`, #115), one line for each connection the site has not made (it warns,
  never blocks; an AI step whose job has no model there says so, and the form lets another job do
  its work), the project the draft is made in, "Create and open in the builder" and "Set up step
  by step".

  A master picks the site in the form's Site field, filled with the site the page works in (the
  top bar's pick, or the one picked before); the page hears the pick, reads what the template
  needs on that site again and gives the window the new `context`. A site admin has no Site
  field: the workflow is made on their own site.

  Its head says "Built in" for a template of code, which nobody edits, and "Featured" when the
  site features it. A saved template the person may change has Edit beside the close button,
  which pushes `"template_rename"` (the card menu's "Rename and describe"). Whoever may feature
  templates on the site (`MishkaAutomation.TemplateFeature`) gets the Featured toggle, which
  pushes `"template_feature"` with `featured` to the page.

  The page draws it, opens it while the address holds `use=1` and closes it when that goes. Its
  close button, backdrop and Escape push `"use_close"` to the page, and "Set up step by step"
  pushes `"step_by_step"`: both change the address, so a reload or Back opens what it shows. The
  form answers the page with `{:form_saved, :create, %UseForm{workflow_id: id}}`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Template.Need
  alias MishkaAutomation.Template.Page.UseForm
  alias MishkaAutomationWeb.{Components, UIAdapter}
  alias MishkaAutomationWeb.Template.Parts
  alias Phoenix.LiveView.JS

  @window "template-use-window"

  @doc "The id of the window."
  @spec window() :: String.t()
  def window, do: @window

  @doc "The id of the window's form for the template `entry`, started over with each `round`."
  @spec form_id(map(), integer()) :: String.t()
  def form_id(entry, round), do: "template-use-#{:erlang.phash2(entry.key)}-#{round}"

  @doc "The window for the template `entry`; `needs` are `MishkaAutomation.Template.needs/3`'s."
  attr(:entry, :map, required: true)
  attr(:needs, :list, required: true)

  attr(:instead, :map,
    default: %{},
    doc: "what is picked so far in place of what the site lacks, by the name of its key"
  )

  attr(:usual, :any, default: nil, doc: "the page's read of its last runs' cost")
  attr(:level, :integer, default: 1, doc: "`MishkaAutomation.Template.start_level/3`")
  attr(:lacking, :list, default: [], doc: "`MishkaAutomation.Template.lacking/3`'s sentences")
  attr(:context, :map, required: true)
  attr(:project, :string, default: nil, doc: "the name of the project the draft is made in")

  attr(:typed, :map,
    required: true,
    doc: "what was typed before a reload (`MishkaAutomation.Template.Page.Kept`)"
  )

  attr(:answers, :map, required: true, doc: "the answers its form opens with")
  attr(:round, :integer, required: true, doc: "starts the form over when it changes")
  attr(:featured, :boolean, default: false, doc: "whether the site features it")
  attr(:may_feature, :boolean, default: false, doc: "whether the person may change that")

  def window(assigns) do
    assigns =
      assign(assigns,
        id: @window,
        form_id: form_id(assigns.entry, assigns.round),
        missing: missing(assigns.needs, assigns.instead, assigns.context[:site_id]),
        chips: chips(assigns.entry, assigns.featured)
      )

    ~H"""
    <div data-testid="template-use-window">
      <UIAdapter.window
        id={@id}
        icon="spark"
        title={gettext("Use \"{$name}\"", name: @entry.name)}
        sub={made_at(@level)}
        request_close={JS.push("use_close")}
        chips={@chips}
        actions_at={:head}
      >
        <:actions :if={@entry.manage?}>
          <Components.action_button
            icon="edit"
            phx-click="template_rename"
            phx-value-template={@entry.key}
            data-testid="template-use-edit"
          >
            {gettext("Edit")}
          </Components.action_button>
        </:actions>
        <form
          :if={@may_feature}
          id="template-feature-form"
          phx-change="template_feature"
          class="mb-3"
          data-testid="template-feature"
        >
          <UIAdapter.toggle_input
            id="template-feature-toggle"
            name="featured"
            label={gettext("Featured")}
            note={gettext("Everyone on this site sees it featured, first in New workflow.")}
            checked={@featured}
          />
        </form>
        <Parts.begins level={@level} cost={Parts.cost_of(@entry, @usual)} class="mb-3" />
        <Parts.lacking sentences={@lacking} class="mb-3" />
        <div :if={@missing != []} class="mb-3 flex flex-col gap-1.5">
          <p
            :for={need <- @missing}
            class="m-0 rounded-[10px] border border-[#f3e3b8] bg-[#fdf8ea] px-[11px] py-2 text-[11.5px] font-semibold leading-normal text-[#6b4a00]"
            data-testid="template-use-need"
          >
            {need_line(need)}
            <.link
              :if={need.kind == :setup}
              navigate={need.check.path()}
              data-testid="template-use-need-setup"
              class="font-bold text-[#4f4bcc]"
            >
              {(need[:why] && gettext("Which model does which job")) || gettext("Set it up")}
            </.link>
          </p>
        </div>
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={@form_id}
          resource={UseForm}
          current_user={@context.actor}
          submit={:external}
          notify_failed
          defaults={
            %{
              template: @entry.key,
              site_id: @context[:site_id],
              actor: @context.actor,
              name: @typed.meta["name"] || @entry.name,
              asks?: not is_nil(@entry.questions),
              instead: @instead,
              instead_keys: Need.keys(@needs),
              answers: @answers
            }
          }
          notify_dirty
        />
        <p
          :if={@project}
          class="mt-3 mb-0 text-[11.5px] font-medium leading-normal text-[#6f6d68]"
          data-testid="template-use-project"
        >
          {gettext("The draft is made in the project {$project}.", project: @project)}
        </p>
        <:footer>
          <Components.action_button phx-click="step_by_step" data-testid="template-use-step-by-step">
            {gettext("Set up step by step")}
          </Components.action_button>
          <span class="flex-auto"></span>
          <Components.action_button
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

  defp made_at(1),
    do:
      gettext(
        "It is made as a draft at level 1: every step asks you. The builder opens with its steps."
      )

  defp made_at(_level),
    do:
      gettext(
        "It is made as a draft at level 2: its own approval step asks you before anything is saved or sent. The builder opens with its steps."
      )

  defp chips(entry, featured) do
    built_in = if entry.saved?, do: [], else: [{:mute, gettext("Built in")}]
    featured = if featured, do: [{:warn, gettext("Featured")}], else: []
    built_in ++ featured
  end

  # What is missing is known only on a site: before a master picks one, nothing is said.
  defp missing(needs, picked, site_id) when is_binary(site_id), do: Need.open(needs, picked)
  defp missing(_needs, _picked, _site_id), do: []

  defp need_line(%{why: why} = need), do: Parts.why(why, need.instead)

  defp need_line(%{kind: :setup, name: name, help: help}),
    do: gettext("{$name} is not set up on this site yet. {$help}", name: name, help: help)

  defp need_line(%{name: name}),
    do:
      gettext(
        "{$name} is not connected yet. The workflow is made anyway and asks for it before its first run.",
        name: name
      )
end
