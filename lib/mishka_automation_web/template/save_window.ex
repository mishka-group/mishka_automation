# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Template.SaveWindow do
  @moduledoc """
  "Save as a template" on One workflow (#56, #34): the window of the gervaz form of
  `MishkaAutomation.SavedTemplate` (name, what it is for, who may use it, what its setup asks,
  and the icon, tint and group of its card), drawn by One workflow as a `:banner` part and opened
  by the `:menu_item` part `save_template` (`MishkaAutomation.Hooks.SaveTemplate`). The builder's
  ••• menu opens the same form (`defaults/1`) in its own window
  (`MishkaAutomationWeb.Template.SaveWindow.Builder`).

  "Who may use it" offers the people of the workflow's project (the default) and everyone on its
  site (`who_choices/2`). The template is of the workflow's site: a master's form shows it in its
  Site field, as Blog's forms do, and saves through `:master_save_from_workflow`. Its setup asks
  for the connection, when a step signs in with one, and who answers its cards unless the person
  takes them off.

  The form's `after_save` hook (`saved/2`) says so in a toast that names the template's group
  (`said/1`), whose link opens the template on the Templates page, and closes the window through
  this component (`send_update/2`), so One workflow needs no code of its own for it. A form whose
  defaults name `notify: {module, id}` (the builder's) is handed the saved template instead. The
  same form renames a saved template on the Templates page
  (`MishkaAutomationWeb.Template.RenameWindow`), where the hook does nothing.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{SavedTemplate, Template}
  alias MishkaAutomation.Template.Questions
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaCmsCoreWeb.Live.Admin.Windows
  alias MishkaGervaz.Toast

  @window "workflow-save-template-window"
  @id "workflow-banner-save_template"

  @doc "The id of the window."
  @spec window() :: String.t()
  def window, do: @window

  @impl true
  def mount(socket), do: {:ok, assign(socket, round: 0)}

  @impl true
  def update(%{saved: true}, socket) do
    new_socket =
      socket
      |> Windows.close(@window)
      |> assign(:round, socket.assigns.round + 1)

    {:ok, new_socket}
  end

  def update(assigns, socket),
    do: {:ok, assign(socket, Map.take(assigns, [:id, :record, :context]))}

  @doc """
  The form's `after_save` hook: a toast with the way to "Saved here", and the window closed; the
  window named in the form's `notify` default is handed the saved template instead.
  """
  @spec saved(SavedTemplate.t(), map()) :: :ok
  def saved(_record, %{mode: :update}), do: :ok

  def saved(%SavedTemplate{} = record, %{defaults: %{notify: {module, id}}}) do
    send_update(module, id: id, saved: record)
    :ok
  end

  def saved(%SavedTemplate{id: id} = record, _state) do
    Toast.send_toast(:ok, said(record),
      navigate: Routes.templates_path("saved." <> id),
      link_label: gettext("See it")
    )

    send_update(__MODULE__, id: @id, saved: true)
    :ok
  end

  @doc "What saving `template` says: its name and the group it is in, in the reader's language."
  @spec said(SavedTemplate.t()) :: String.t()
  def said(%SavedTemplate{name: name, group: group}) do
    gettext(~s(The template "{$name}" is saved. It is in the group "{$group}".),
      name: name,
      group: Template.group_label(group)
    )
  end

  @doc """
  What the form starts with for `workflow`: its site, id, name and what it does, the
  project's people as who may use it (`who_choices/2`), both questions of its setup, and the
  card's first icon and tint.
  """
  @spec defaults(map()) :: map()
  def defaults(workflow) do
    signs_in? = Questions.signs_in?(workflow.draft)

    %{
      site_id: workflow.site_id,
      workflow_id: workflow.id,
      name: workflow.name,
      description: description(workflow),
      who: "project",
      who_choices: who_choices(workflow),
      asks: if(signs_in?, do: ["connection", "approver"], else: ["approver"]),
      signs_in?: signs_in?,
      icon: "grid",
      tint: "peach",
      group: ""
    }
  end

  @impl true
  def render(assigns) do
    assigns = assign(assigns, window: @window, form_id: "workflow-save-template-#{assigns.round}")

    ~H"""
    <div data-testid="workflow-save-template">
      <UIAdapter.window
        id={@window}
        icon="copy"
        title={gettext("Save \"{$name}\" as a template", name: @record.name)}
        sub={
          gettext(
            "Its steps and settings are kept, never a secret. A step that signs in asks for its connection when the template is used."
          )
        }
        request_close={Windows.ask_close(@window)}
      >
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={@form_id}
          resource={SavedTemplate}
          current_user={@context.actor}
          submit={:external}
          defaults={defaults(@record)}
          notify_dirty
        />
        <:footer>
          <span class="flex-auto"></span>
          <Components.action_button
            phx-click={Windows.ask_close(@window)}
            data-testid="save-template-cancel"
          >
            {gettext("Cancel")}
          </Components.action_button>
          <Components.action_button
            variant={:primary}
            type="submit"
            form={@form_id <> "-form"}
            data-testid="save-template-save"
          >
            {gettext("Save the template")}
          </Components.action_button>
        </:footer>
      </UIAdapter.window>
    </div>
    """
  end

  @doc """
  The answers of "Who may use it" for `workflow`, as `{label, value}`: its project's people (named
  when the project is loaded) and everyone on its site.
  """
  @spec who_choices(map()) :: [{String.t(), String.t()}]
  def who_choices(workflow) do
    [
      {project_people(workflow), "project"},
      {gettext("Everyone on this site"), "site"}
    ]
  end

  defp project_people(%{project: %{name: name}}) when is_binary(name),
    do: gettext("People of the {$project} project", project: name)

  defp project_people(_workflow), do: gettext("People of its project")

  defp description(%{draft: %{"meta" => %{"description" => text}}}) when is_binary(text), do: text
  defp description(_workflow), do: nil
end

defmodule MishkaAutomationWeb.Template.SaveWindow.Builder do
  @moduledoc """
  "Save as a template" in the workflow builder's ••• menu (#111): the top bar action
  `save_template` of `MishkaAutomationWeb.Builder.WorkflowKind` opens this window, which draws
  One workflow's form (`MishkaAutomationWeb.Template.SaveWindow.defaults/1`) in the builder's
  frame. The workflow is read once, when the window opens.

  The entry is shown to whoever may save one (`may_save_template?/1`, the same rule as One
  workflow's, `MishkaAutomation.Hooks.SaveTemplate.editor?/1`, answered by the builder's `load/1`
  in the session's `meta`); the builder refuses a press on it from anyone else, and the form's
  own action keeps the template's policy. Once it is saved, the window closes and a toast says
  which group the template is in, so the person stays in the builder.
  """
  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Publishing
  alias MishkaAutomationWeb.Builder.FormWindow.Frame
  alias MishkaAutomationWeb.Template.SaveWindow
  alias MishkaCmsBuilderWeb.Live.KindHost

  @doc """
  Whether the editor's person may save the workflow as a template (the action's `shown`): what
  the builder's `load/1` put in the session's `meta`, so drawing the bar reads nothing.
  """
  @spec may_save_template?(map()) :: boolean()
  def may_save_template?(%{session: %{meta: %{may_save_template?: true}}}), do: true
  def may_save_template?(_ctx), do: false

  @impl true
  def update(%{saved: template}, socket) do
    KindHost.flash(:info, SaveWindow.said(template))
    KindHost.close_window()
    {:ok, socket}
  end

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(assigns)
      |> assign_new(:workflow, fn ->
        workflow(assigns.session.resource_id, assigns.current_user)
      end)

    {:ok, new_socket}
  end

  defp workflow(id, actor) do
    case Publishing.workflow(id, actor, [:project]) do
      {:ok, workflow} -> workflow
      {:error, _gone} -> nil
    end
  end

  @impl true
  def render(%{workflow: nil} = assigns) do
    ~H"""
    <p data-testid="builder-save-template-gone" class="p-6 text-[13px] font-semibold text-[#6f6d68]">
      {gettext("This workflow could not be read.")}
    </p>
    """
  end

  def render(assigns) do
    assigns =
      assign(assigns,
        form_id: "#{assigns.id}-save-template",
        defaults:
          assigns.workflow
          |> SaveWindow.defaults()
          |> Map.merge(%{notify: {__MODULE__, assigns.id}, token: assigns.session.token})
      )

    ~H"""
    <div data-testid="builder-save-template">
      <Frame.frame
        id={"#{@id}-frame"}
        icon="copy"
        title={gettext("Save \"{$name}\" as a template", name: @workflow.name)}
        sub={
          gettext(
            "Its steps and settings are kept, never a secret. A step that signs in asks for its connection when the template is used."
          )
        }
        form_id={@form_id}
        button={gettext("Save the template")}
      >
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={@form_id}
          resource={MishkaAutomation.SavedTemplate}
          current_user={@current_user}
          submit={:external}
          notify_dirty
          defaults={@defaults}
        />
      </Frame.frame>
    </div>
    """
  end
end
