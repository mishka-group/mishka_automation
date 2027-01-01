# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.AgentActionsContractTest do
  @moduledoc """
  The contract of `MishkaAutomation.Hooks.AgentActions` (#203): every action of
  `MishkaAutomation` is declared or skipped with a reason, each declared one with a description of
  its own; what widens the hub, people, trust, a secret, a loosened limit or a delete for good waits
  for a person; and nothing of the engine or of a sign-in reaches an agent.
  """
  use MishkaCmsCore.Test.AgentActionsCase,
    plugin: MishkaAutomation.Hooks.AgentActions,
    summaries: :required

  alias MishkaAutomation.Hooks.AgentActions
  alias MishkaCmsCore.Agent.Actions

  defp served, do: Map.new(Actions.actions(AgentActions), &{&1.name, &1})
  defp rule(name), do: Map.fetch!(served(), name).rule

  test "Automation supervises its plugin, every map named automation: in the dev group" do
    assert AgentActions in MishkaAutomation.Application.plugins()

    for {name, map} <- served() do
      assert "automation:" <> _rest = name
      assert map.group == "dev"
    end
  end

  test "the hub's own security waits for a person: keys, MCPs, their people, servers and rules" do
    for name <-
          ~w(hub_client:issue hub_client:rotate hub_client:revoke hub_client:change_scope hub_client:trust_live
                   hub_mcp:add hub_mcp:edit hub_mcp:resume hub_mcp:remove
                   hub_mcp_person:add hub_mcp_person:remove
                   hub_server:add hub_server:edit hub_server:limits hub_server:rotate_key
                   hub_server:resume hub_server:remove hub_sign_in:end_sign_in
                   tool_change:record tool_change:rule tool_change:hub_open tool_change:closed_sites
                   tool_change:hub_group tool_change:open_limits),
        do: assert(rule("automation:" <> name) == :person, name)

    assert rule("automation:hub_mcp:pause") == :ask
    assert rule("automation:hub_mcp:hub_list") == nil
  end

  test "people, cards, trust, publishing, secrets, loosened limits and deletes for good wait for a person" do
    for name <- ~w(project_member:add project_member:change_role project_member:remove
                   removal:remove removal:give_back
                   coding_task:add coding_task:give coding_task:free coding_task:again
                   coding_task:check_again coding_task:push_again coding_machine:restart
                   wait:answer wait:give wait:take_back wait:put_evidence wait:undo_level_answer
                   workflow:publish workflow:restore workflow:go_live workflow:raise_level
                   workflow:undo_raise workflow:set_trust_rule workflow:destroy budget:set budget:change budget:remove
                   settings_limits_form:save settings_stand_in_form:save triggers_defaults_form:save
                   script_sites_change:record memory_action:control_sites
                   check_pack:switch_off check_pack:remove_check
                   check_pack:ask_switch_off check_pack:ask_remove_check
                   check_pack:set_check check_pack:ask_check
                   memory_action:control_node_cap step_type_switch:turn_on block_rule:destroy
                   connection:create connection:update connection:destroy trigger:new_secret
                   model_provider:create model_provider:update
                   model_provider_key:add model_provider_key:update
                   project:destroy workflow_draft:destroy alert:destroy saved_template:destroy),
        do: assert(rule("automation:" <> name) == :person, name)
  end

  test "a real start asks first; a read and a lower level are the site's to set" do
    for name <- ~w(run:start_from run:cancel workflow:pause workflow:resume
                   trigger:add trigger:switch settings_jobs_form:save decisions_rules_form:save
                   settings_switches:automation settings_switches:plugin
                   settings_switches:provider settings_switches:model settings_switches:pipeline
                   model_job:set model_job:clear model:add model:update),
        do: assert(rule("automation:" <> name) == :ask, name)

    assert %{type: :read, rule: nil} = served()["automation:settings_switches:state"]

    for name <-
          ~w(workflow:lower_level workflow:list run:list wait:deck_waiting
                   trigger:send_test block_rule:create),
        do: assert(rule("automation:" <> name) == nil, name)

    assert %{action: :start, master_action: :master_start, open_to: :staff, rule_when: wanted} =
             served()["automation:run:start"]

    assert wanted == %{sandbox: [false]}
    assert rule("automation:run:start") == :ask
  end

  test "nothing of the engine, a sign-in record, a download, a builder window or a draft written around the builder is served" do
    names = Map.keys(served())

    for prefix <- ~w(effect: branch: step_run:record durable_record: memory_stat: refused_streak:
                     hub_o_auth hub_door: run_export: ledger_export: log_export: builder_
                     trigger_change:),
        do: refute(Enum.any?(names, &String.starts_with?(&1, "automation:" <> prefix)), prefix)

    for name <- ~w(run:advance run:keep_memory trigger:fire trigger:signal trigger:hear
                   hub_client:sign_in hub_client:sign_in_with_api_key hub_client:get_by_subject
                   hub_client:note_prefix hub_key:issue hub_key:read hub_server:call_tool
                   workflow:holding_model workflow:holding_channel workflow:holding_step_type
                   workflow:holding_plugin workflow:holding_machine workflow:read_any run:read_any wait:open workflow:save_draft
                   workflow:master_save_draft agent:draft agent:apply),
        do: refute(Map.has_key?(served(), "automation:" <> name), name)
  end

  test "an agent asks which workflows use a connection, a tool, a skill or a step type" do
    for name <- ~w(workflow:holding_connection workflow:holding_tool workflow:holding_skill
                   step_type_workflow:read),
        do: assert(Map.has_key?(served(), "automation:" <> name), name)
  end
end
