# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Trust.SiteRule do
  @moduledoc """
  The site's rule to go up and to drop, changed on Autonomy levels itself ("Change the rule"): a drawer
  (`trust-rule-settings`) with the form of the plugin page's Settings tab
  (`MishkaAutomation.Settings.StandInForm`, the fields of `MishkaAutomation.Workflow.Trust.settings/0`), saved
  under the same key with the same right, and under it the workflows that have their own rule, which a change
  here does not move (`own/1`).

  A master on All sites changes the default of every site. Only a person with Automation's settings area has
  the button (`may?/1`); the save asks the same right again.

  ## Queries

  One read as the drawer opens: the first 20 workflows with their own rule and how many there are.

  ## Test ids

  `trust-rule-settings-save`, `trust-rule-own-list`, `trust-rule-own-count`, `trust-rule-own-workflow` (each, a link
  to its Trust tab), `trust-rule-own-none`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Helpers.Reads
  alias MishkaAutomation.Run.List, as: RunList
  alias MishkaAutomation.Settings.{StandInForm, StandIns}
  alias MishkaAutomation.Workflow
  alias MishkaAutomation.Workflow.Trust
  alias MishkaAutomationWeb.{Components, Helpers, Routes, SidebarMenu, UIAdapter}
  alias MishkaAutomationWeb.FieldTypes.SettingFields
  alias MishkaAutomationWeb.Trust.Cells
  alias MishkaCmsCoreWeb.Live.Admin.{Panel, Windows}
  alias Phoenix.LiveView.AsyncResult

  @id "trust-rule-settings"
  @shown 20

  @doc "The id of the drawer."
  @spec id() :: String.t()
  def id, do: @id

  @doc "Whether `user` may change the site's rule: they hold Automation's settings area."
  @spec may?(map() | nil) :: boolean()
  def may?(user), do: SidebarMenu.opens?(user, "automation.settings")

  @doc "What the drawer's form begins with: the values of `user`'s site, or of All sites."
  @spec values(map()) :: map()
  def values(user),
    do: StandIns.plugin_settings(%{id: Trust.plugin(), settings: Trust.settings()}, user.site_id)

  @doc """
  The workflows `user` reads that have their own rule, by name: `%{count:, shown:}` with the first #{@shown}.
  One read; archived ones are left out.
  """
  @spec own(map()) :: {:ok, %{count: non_neg_integer(), shown: [Workflow.t()]}} | {:error, term()}
  def own(user) do
    opts = Reads.reader(user)

    Workflow
    |> Ash.Query.for_read(RunList.read(user, :lanes), %{}, opts)
    |> Ash.Query.unset([:load])
    |> Ash.Query.filter(not is_nil(trust_rule) and state != :archived)
    |> Ash.Query.select([:id, :name, :level, :site_id])
    |> Ash.Query.sort(name: :asc, id: :asc)
    |> Ash.Query.load(if user.site_id, do: [], else: [site: [:name]])
    |> Ash.read([page: [limit: @shown, count: true]] ++ opts)
    |> case do
      {:ok, page} -> {:ok, %{count: page.count, shown: page.results}}
      {:error, error} -> {:error, error}
    end
  end

  attr(:values, :map, required: true, doc: "What `values/1` read as the drawer opened.")
  attr(:own, AsyncResult, required: true, doc: "What `own/1` answers.")
  attr(:form_id, :string, required: true)

  attr(:refused, :integer,
    required: true,
    doc: "How often a save was refused, to move the focus."
  )

  attr(:user, :map, required: true)

  @doc "The drawer. Its form keeps it open until Cancel, its X or Escape, which ask first when it is typed in."
  def drawer(assigns) do
    assigns =
      assign(assigns,
        id: @id,
        defaults: %{
          setting: "plugin:" <> Trust.plugin(),
          keys: Trust.settings(),
          values: assigns.values
        }
      )

    ~H"""
    <Windows.drawer
      id={@id}
      title={gettext("The rule to go up and to drop")}
      sub={
        if @user.site_id,
          do: gettext("For this site only. Other sites keep their own."),
          else: gettext("The default of every site. A site that saved its own rule keeps it.")
      }
      icon="sliders"
      ui={UIAdapter}
    >
      <div class="flex flex-col gap-[18px]">
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={@form_id}
          resource={StandInForm}
          current_user={@user}
          submit={:external}
          notify_dirty
          notify_failed
          defaults={@defaults}
        />
        <span
          :if={@refused > 0}
          id={"trust-rule-refused-#{@refused}"}
          hidden
          phx-mounted={SettingFields.focus_refused("#" <> @form_id <> "-form")}
        />
        <Components.drawer_section title={gettext("Workflows with their own rule")}>
          <Panel.panel
            :let={own}
            async={@own}
            key={:rule_own}
            error={gettext("They could not be read.")}
          >
            <p
              :if={own.count == 0}
              class="m-0 text-[12.5px] font-medium leading-[1.55] text-[#5c5a54]"
              data-testid="trust-rule-own-none"
            >
              {gettext("None. Every workflow goes by this rule.")}
            </p>
            <div :if={own.count > 0} data-testid="trust-rule-own-list">
              <p
                class="m-0 mb-2 text-[12.5px] font-medium leading-[1.55] text-[#5c5a54]"
                data-testid="trust-rule-own-count"
                data-count={own.count}
              >
                {count_text(own.count)}
              </p>
              <ul class="m-0 flex list-none flex-col gap-1.5 p-0">
                <li :for={workflow <- own.shown}>
                  <.link
                    navigate={Routes.workflow_path(workflow.id, "trust")}
                    class="flex items-center gap-2 rounded-[10px] border border-[#ecebe6] bg-white px-3 py-2 text-[12.5px] font-semibold text-[#3a382f] no-underline hover:bg-[#faf9f6]"
                    data-testid="trust-rule-own-workflow"
                  >
                    <span class="min-w-0 flex-auto truncate">{workflow.name}</span>
                    <span :if={!@user.site_id} class="truncate text-[11.5px] text-[#6f6d68]">
                      {Helpers.site_name(workflow)}
                    </span>
                    <Cells.level_chip level={workflow.level} />
                  </.link>
                </li>
              </ul>
              <p
                :if={own.count > length(own.shown)}
                class="m-0 mt-2 text-[11.5px] font-medium text-[#6f6d68]"
              >
                {gettext("The first {$shown} by name.", shown: length(own.shown))}
              </p>
            </div>
          </Panel.panel>
        </Components.drawer_section>
      </div>
      <:actions>
        <Components.action_button phx-click={Windows.ask_close(@id)}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          data-testid="trust-rule-settings-save"
        >
          {gettext("Save the rule")}
        </Components.action_button>
      </:actions>
    </Windows.drawer>
    """
  end

  defp count_text(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 workflow has its own rule. What you save here does not change it.}}\n* {{{$count} workflows have their own rule. What you save here does not change them.}}",
        count: count
      )
end
