# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.RuleWindow do
  @moduledoc """
  The "Add a rule" window of the hub card (#193, stage 6): the gervaz form of
  `MishkaAutomation.Hub.RuleForm` in a window, sent from its footer, new for every round. A master
  on All sites adds a rule of every site (the master lock); anyone else a rule of the page's site.

  Given a `target` (`"mcp:<id>"` or `"key:<id>"`) it adds the rules to that MCP or key instead, on
  their pages' Rules tab (stage 8); `"rule:<id>"` changes a kept rule, of the site or, with
  `":mcp:<id>"` or `":key:<id>"` after it, of that row.

  The page hears `{:form_saved, :create, %MishkaAutomation.Hub.RuleForm{}}` and
  `{:form_cancelled, MishkaAutomation.Hub.RuleForm}`.

  ## Test ids

  `hub-rule-window`, `hub-rule-save`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.{Rule, RuleForm}
  alias MishkaAutomation.Hub.Rules.Names
  alias MishkaAutomationWeb.{Components, FormState, UIAdapter}
  alias MishkaAutomationWeb.Trust.Cells
  alias MishkaCmsCoreWeb.Live.Admin.Windows

  @id "hub-rule-window"

  @doc "The window's id, for `MishkaCmsCoreWeb.Live.Admin.Windows.open/2` and `close/2`."
  @spec id() :: String.t()
  def id, do: @id

  @doc "The four things a rule does, as the form's cards."
  @spec cap_options() :: [keyword()]
  def cap_options,
    do: [
      [
        label: gettext("Asks first"),
        value: "ask",
        description: gettext("A person answers a card before each call.")
      ],
      [
        label: gettext("Read only"),
        value: "read_only",
        description: gettext("Only the tools that read stay.")
      ],
      [
        label: gettext("Only a person"),
        value: "person",
        description: gettext("Taken from agents; the line says what a person does.")
      ],
      [
        label: gettext("Never"),
        value: "never",
        description: gettext("Gone for every agent.")
      ]
    ]

  @doc "Whether the form picks tools: it adds rules and \"Every tool\" is off."
  @spec picking?(map()) :: boolean()
  def picking?(state),
    do: adding?(state) and to_string(FormState.value(state, :every, false)) != "true"

  @doc """
  The line under the tools an "Add a rule" covers: how many it takes and, once a tool with another
  name of the same act is ticked, the names its rule holds for too
  (`MishkaAutomation.Hub.Rules.Names`).
  """
  @spec tools_text(map()) :: String.t()
  def tools_text(state) do
    how = dgettext("mishka_gervaz", "One rule for each tool you tick, up to 20 at a time.")
    picked = picked(state)

    case Names.beside(fn name -> Enum.any?(picked, &Rule.names?(&1, name)) end) do
      [] -> how
      names -> how <> " " <> Cells.beside_text(names)
    end
  end

  defp picked(%{form: %Phoenix.HTML.Form{} = form}),
    do: form |> Phoenix.HTML.Form.input_value(:tools) |> List.wrap() |> Enum.filter(&is_binary/1)

  defp picked(_state), do: []

  @doc "Whether the form changes one kept rule (`target` `\"rule:<id>\"`): its tool stays."
  @spec editing?(map()) :: boolean()
  def editing?(state), do: match?("rule:" <> _id, to_string(FormState.value(state, :target, "")))

  @doc "Whether the form adds rules."
  @spec adding?(map()) :: boolean()
  def adding?(state), do: not editing?(state)

  @doc "Whether the form asks why the rule is there: for every rule but Only a person's, whose line says what a person does."
  @spec why?(map()) :: boolean()
  def why?(state), do: not person?(state)

  @doc "Whether the rule keeps the tools for a person, so it asks what a person does."
  @spec person?(map()) :: boolean()
  def person?(state), do: to_string(FormState.value(state, :cap, "ask")) == "person"

  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)
  attr(:site_id, :string, default: nil)

  attr(:target, :string,
    default: nil,
    doc:
      ~s(a row's rules instead of the site's: "mcp:<id>" or "key:<id>"; or "rule:<id>", with ":mcp:<id>" or ":key:<id>" after it for a row, an Edit of that kept rule)
  )

  attr(:rule, :map, default: nil, doc: "the kept rule an Edit changes, for its cap and line")

  @doc "The window, its form new for every `round`."
  def window(assigns) do
    assigns =
      assigns
      |> assign(:form_id, "hub-rule-form-#{assigns.round}")
      |> assign(:resource, RuleForm)
      |> assign(:defaults, defaults(assigns.site_id, assigns.target, assigns.rule))
      |> assign(:editing?, match?("rule:" <> _id, assigns.target || ""))

    ~H"""
    <UIAdapter.window
      id={id()}
      icon="sliders"
      title={(@editing? && gettext("Change a rule")) || gettext("Add a rule")}
      sub={sub(@target, @site_id)}
      request_close={Windows.ask_close(id())}
      class="sm:w-[min(720px,calc(100vw-48px))]"
      data-testid="hub-rule-window"
    >
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={@resource}
        current_user={@user}
        submit={:external}
        defaults={@defaults}
        notify_dirty
      />
      <:footer>
        <span class="flex-auto text-[11.5px] font-medium text-[#6f6d68]">
          {gettext("A rule only takes away: none gives an agent more than its person may do.")}
        </span>
        <Components.action_button phx-click={Windows.ask_close(id())}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          data-testid="hub-rule-save"
        >
          {(@editing? && gettext("Save the change")) || gettext("Add the rule")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  defp defaults(site_id, "rule:" <> _id = target, %{} = rule),
    do: %{
      rules: true,
      site_id: site_id,
      all_sites: is_nil(site_id),
      target: target,
      cap: to_string(rule.cap),
      line: if(rule.cap == :person, do: rule.line),
      why: if(rule.cap != :person, do: rule.line)
    }

  defp defaults(nil, nil, _rule), do: %{rules: true, all_sites: true, cap: "ask"}
  defp defaults(site_id, nil, _rule), do: %{rules: true, site_id: site_id, cap: "ask"}

  defp defaults(site_id, target, _rule),
    do: %{rules: true, site_id: site_id, target: target, cap: "ask"}

  defp sub("rule:" <> _id, _site_id),
    do: gettext("Its tool stays. A change that gives agents more freedom says why.")

  defp sub("mcp:" <> _id, _site_id),
    do: gettext("For this MCP only, on top of the site's rules. The strictest rule wins.")

  defp sub("key:" <> _id, _site_id),
    do: gettext("For this key only, on top of the site's rules. The strictest rule wins.")

  defp sub(nil, nil), do: gettext("For every site. No site can take it away.")
  defp sub(nil, _site_id), do: gettext("For this site only. The strictest rule wins.")
end
