# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.HubDefaultRules do
  @moduledoc """
  What an agent is kept from whatever a tool's class says (#201, ADR 0030): the hub's own
  `"hub:rules"` plugin, so a fresh site that set no rule is safe. With every Ash action a tool
  (ADR 0026), the classes decide what an agent does alone (`MishkaAutomation.Tools`: a read and
  an undoable change run alone, a permanent change and an outside action ask first, a person's
  action never runs); these rules name what is prevented on top, by the tool's name, so an
  extension installed later is covered by the same words (`MishkaAutomation.Hub.Rule`'s `*`
  covers one word of a name):

    * **Never**: passwords, sign-in tokens, recovery codes and second factors, API keys and the
      secrets of a provider. The hub's own keys, sign-ins and connections are Automation's own
      tools (`MishkaAutomation.Hooks.AgentActions`): an agent may list them, their secrets are
      sensitive fields no answer holds (`MishkaAutomation.Hub.Limits`), and making, changing or
      removing one is a person's by Automation's own rules;
    * **A person's**: payments, refunds and payouts, publishing a workflow, answering a decision
      card, removing a site, removing a user;
    * **Ask first**: changing what a person may do (permissions), turning an extension on or off,
      changing a tool's policy, publishing or undoing an imported theme.

  They are plain maps as any plugin's (source `:plugin`, "An extension" on the card), so the
  strictest still wins (ADR 0023): a site may add a stricter rule over them, and none is taken away
  but by stopping this plugin. A rule that names no tool installed now covers nothing until one
  is. Each `line` is a `gettext_noop/1` msgid, translated where it is drawn.
  """

  use MishkaInstaller.Event.Hook, event: "hub:rules", initial: %{priority: 5}
  use Gettext, backend: MishkaCmsCore.Gettext

  @changes [:change, :outside, :permanent, :person]

  @never [
    {"accounts:token:*", gettext_noop("Sign-in tokens are never an agent's")},
    {"accounts:recovery_code:*", gettext_noop("Recovery codes are never an agent's")},
    {"accounts:user_identity:*",
     gettext_noop("A person's sign-ins elsewhere are never an agent's")},
    {"accounts:api_key:*", gettext_noop("API keys are never an agent's")},
    {"*:*:change_password", gettext_noop("Passwords are never an agent's")},
    {"*:*:set_password", gettext_noop("Passwords are never an agent's")},
    {"*:*:reset_password", gettext_noop("Passwords are never an agent's")},
    {"*:*:reset_password_api", gettext_noop("Passwords are never an agent's")},
    {"*:*:reset_password_with_token", gettext_noop("Passwords are never an agent's")},
    {"*:*:request_password_reset_token", gettext_noop("Passwords are never an agent's")},
    {"*:*:sign_in_with_password", gettext_noop("Passwords are never an agent's")},
    {"*:*:register_with_password", gettext_noop("Passwords are never an agent's")},
    {"*:*:setup_with_totp", gettext_noop("Second factors are never an agent's")},
    {"*:*:confirm_setup_with_totp", gettext_noop("Second factors are never an agent's")},
    {"*:*:disable_totp", gettext_noop("Second factors are never an agent's")},
    {"*:*:turn_off_totp", gettext_noop("Second factors are never an agent's")},
    {"*:*:generate_recovery_codes", gettext_noop("Recovery codes are never an agent's")},
    {"*:*:clear_secret", gettext_noop("A provider's secrets are never an agent's")}
  ]

  @person [
    {"*:payment:*", gettext_noop("Payments")},
    {"*:refund:*", gettext_noop("Refunds")},
    {"*:payout:*", gettext_noop("Payouts")},
    {"*:*:refund", gettext_noop("Refunds")},
    {"*:*:payout", gettext_noop("Payouts")},
    {"*:*:pay", gettext_noop("Payments")},
    {"automation:workflow:publish", gettext_noop("Publishing a workflow")},
    {"automation:wait:answer", gettext_noop("Answering a decision card")},
    {"runtime:site:destroy", gettext_noop("Removing a site")},
    {"runtime:site:permanent_destroy", gettext_noop("Removing a site")},
    {"accounts:user:destroy", gettext_noop("Removing a user")},
    {"accounts:user:tenant_destroy", gettext_noop("Removing a user")},
    {"accounts:user:table_destroy", gettext_noop("Removing a user")},
    {"accounts:user:master_destroy", gettext_noop("Removing a user")}
  ]

  @ask [
    {"accounts:user_permission:*", gettext_noop("Changing what a person may do")},
    {"accounts:permission:*", gettext_noop("Changing what a person may do")},
    {"accounts:user:assign_permissions", gettext_noop("Changing what a person may do")},
    {"accounts:user:add_permission", gettext_noop("Changing what a person may do")},
    {"accounts:user:remove_permission", gettext_noop("Changing what a person may do")},
    {"*:extension:*", gettext_noop("Turning an extension on or off")},
    {"*:*:set_tool_policy", gettext_noop("Changing a tool's policy")},
    {"automation:tool_change:*", gettext_noop("Changing a tool's policy")},
    {"themes.publish", gettext_noop("Changing the site's theme")},
    {"themes.undo", gettext_noop("Changing the site's theme")}
  ]

  @rules Enum.map(@never, fn {tool, line} -> %{tool: tool, cap: :never, line: line} end) ++
           Enum.map(@person, fn {tool, line} -> %{tool: tool, cap: :person, line: line} end) ++
           Enum.map(@ask, fn {tool, line} ->
             %{tool: tool, cap: :ask, risks: @changes, line: line}
           end)

  @doc "The rules this plugin adds, as plain maps."
  @spec rules() :: [map()]
  def rules, do: @rules

  @impl true
  def call(%{rules: rules} = data) when is_list(rules),
    do: {:reply, %{data | rules: rules ++ @rules}}

  def call(data), do: {:reply, data}
end
