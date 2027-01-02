# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.ProbeFallbacks do
  @moduledoc false
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [MishkaAutomation.PluginPointsTest.PageOnCall]}}
end

defmodule MishkaAutomation.Test.Hooks.ProbeFamilies do
  @moduledoc false
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [MishkaAutomation.PluginPointsTest.Waits]}}
end

defmodule MishkaAutomation.Test.Hooks.ProbeRiskClasses do
  @moduledoc false
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [MishkaAutomation.PluginPointsTest.Wallet]}}
end

defmodule MishkaAutomation.Test.Hooks.ProbeTriggerTypes do
  @moduledoc false
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [MishkaAutomation.PluginPointsTest.Inbox]}}
end

defmodule MishkaAutomation.Test.Hooks.ProbeTriggerEvents do
  @moduledoc false
  @entry %{key: "probe:parcel:after_ship", label: "Probe: a parcel is shipped"}

  def call(%{events: events} = data), do: {:reply, %{data | events: events ++ [@entry]}}
end

defmodule MishkaAutomation.Test.Hooks.ProbeShareHeard do
  @moduledoc false
  def call(data) do
    case Process.whereis(:plugin_points_share) do
      nil -> :ok
      test -> send(test, {:share, data.answer, data})
    end

    {:reply, data}
  end
end

defmodule MishkaAutomation.Test.Hooks.ProbeAnswered do
  @moduledoc false
  def call(data) do
    case Process.whereis(:plugin_points_answered) do
      nil -> :ok
      test -> send(test, {:answered, data})
    end

    {:reply, %{data | said: "The probe heard it."}}
  end
end

defmodule MishkaAutomation.Test.Hooks.ProbeAnsweredRaises do
  @moduledoc false
  def call(_data), do: raise("the probe broke")
end

defmodule MishkaAutomation.PluginPointsTest do
  @moduledoc """
  Every plugin point of Automation, each event `MishkaAutomation.Events` names, has a probe: a
  test that installs a hook on the event and sees Automation use what it handed back. The probes
  of the events not tested elsewhere are here; `@probed` names the test file of each of the
  others, and a new event fails here until it gets one, and until `docs/testing-plugins.md` has
  its section.
  """

  # `plug_in/2` rebuilds a node-wide event.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.{Events, Plugins, RiskClass}
  alias MishkaAutomation.Triggers
  alias MishkaAutomation.Workflow.{Draft, Parts}

  defmodule PageOnCall do
    use MishkaAutomation.Fallback,
      key: "probe.page_on_call",
      label: "Page the person on call",
      summary: "Pages the person on call when the group's tries are used up."

    @impl true
    def compile(group, _context) do
      page = Parts.made_step(group, "page", "caught", "#{group.name}: page on call")
      %{steps: [page], edges: [], entry: page.id}
    end
  end

  defmodule Waits do
    use MishkaAutomation.StepFamily,
      key: "probe.waits",
      label: "Waits",
      summary: "Every step that waits.",
      tone: :action

    @impl true
    def member?(%{key: "delay"}), do: true
    def member?(_info), do: false
  end

  defmodule Wallet do
    use MishkaAutomation.RiskClass,
      key: "probe.wallet",
      label: "Wallet",
      summary: "Moves money out of a wallet."

    @impl true
    def claims?(%{tool: %{name: "probe:wallet:" <> _action}}), do: true
    def claims?(_facts), do: false
  end

  defmodule Inbox do
    use MishkaAutomation.TriggerType,
      key: "probe.inbox",
      label: "A new email",
      summary: "An email reaches the inbox.",
      icon: "chat",
      started_by: :source,
      source: "inbox",
      example: "support@site.test"

    @impl true
    def title(_settings), do: "A new email"

    @impl true
    def code(_settings, _context), do: "support@site.test"
  end

  # The events whose probe lives in another test file, by the function of `MishkaAutomation.Events`
  # that names them: the file and the line that installs the probe there.
  @probed %{
    drafter: {"test/mishka_automation/drafter_test.exs", "plug_in(Events.drafter(), "},
    lessons_pick:
      {"test/mishka_automation/learning/lesson_reach_test.exs", "plug_in(Events.lessons_pick(), "},
    lessons_evidence:
      {"test/mishka_automation/learning/writer_test.exs", "plug_in(Events.lessons_evidence(), "},
    wait_reasons: {"test/outside_shop/warehouse_test.exs", "plug_in(:wait_reasons, "},
    eval_subjects: {"test/outside_shop/evals_test.exs", "plug_in(:eval_subjects, "},
    eval_sources: {"test/outside_shop/evals_test.exs", "plug_in(:eval_sources, "},
    eval_clean: {"test/mishka_automation/evals/clean_test.exs", "plug_in(:eval_cleaners, "},
    checks: {"test/outside_shop/evals_test.exs", "plug_in(:checks, "},
    check_packs: {"test/outside_shop/packs_test.exs", "plug_in(:check_packs, "},
    eval_reports: {"test/outside_shop/evals_test.exs", "plug_in(:eval_reports, "},
    eval_gates: {"test/outside_shop/evals_test.exs", "plug_in(:eval_gates, "},
    proofreaders:
      {"test/mishka_automation/evals/content_checks_test.exs", "plug_in(:proofreaders, "},
    channel_platforms: {"test/mishka_automation/channels_test.exs", "plug_in(:platforms, "},
    coding_agents: {"test/mishka_automation/coding/seam_test.exs", "plug_in(:coding_agents, "},
    coding_checks: {"test/mishka_automation/coding/seam_test.exs", "plug_in(:coding_checks, "},
    coding_boxes: {"test/mishka_automation/coding/seam_test.exs", "plug_in(:coding_boxes, "},
    coding_hosts: {"test/mishka_automation/coding/seam_test.exs", "plug_in(:coding_hosts, "},
    decision_changed:
      {"test/mishka_automation/channels/cards_test.exs", "plug_in(Events.decision_changed(), "},
    channel_reply:
      {"test/mishka_automation/channels/reply_test.exs", "plug_in(Events.channel_reply(), "},
    channel_forget:
      {"test/mishka_automation/bots/forget_test.exs", "plug_in(Events.channel_forget(), "},
    channel_heard:
      {"test/mishka_automation/channels_test.exs", "plug_in(Events.channel_heard(), "},
    theme_parts: {"test/outside_shop/theme_test.exs", "plug_in(:theme_parts, "},
    step_types:
      {"test/mishka_automation/step_types_plugin_test.exs",
       "plug_in(:step_types, MishkaAutomation.Test.Hooks.ExtraStepTypes)"},
    group_modes:
      {"test/mishka_automation/plugins_test.exs",
       ~s({:group_modes, "automation:group_modes", Race})},
    join_rules: {"test/mishka_automation/plugins_test.exs", "plug_in(:join_rules, "},
    failure_rules:
      {"test/mishka_automation/plugins_test.exs",
       ~s({:failure_rules, "automation:failure_rules", Tolerate})},
    card_classes: {"test/mishka_automation/decisions/card_test.exs", "plug_in(:card_classes, "},
    connection_kinds:
      {"test/mishka_automation/connection_test.exs", "plug_in(:connection_kinds, "},
    templates: {"test/mishka_automation/templates_test.exs", "plug_in(:templates, "},
    pipe_kinds: {"test/mishka_automation/pipe_kinds_test.exs", "plug_in(:pipe_kinds, "},
    tool_risks: {"test/mishka_automation/trust/risk_class_test.exs", "Events.tool_risks())"},
    script_api:
      {"test/mishka_automation/script_test.exs", "plug_in(MishkaAutomation.Events.script_api(), "},
    script_languages:
      {"test/mishka_automation/script_languages_test.exs", "plug_in(:script_languages, "},
    limits:
      {"test/mishka_automation/workflow/group_rules_test.exs", "plug_in(Defaults.event(), "},
    settings_limits:
      {"test/mishka_automation/site_limits_test.exs", "plug_in(SiteLimits.event(), "},
    plugin_settings:
      {"test/mishka_automation_web/plugin_page_test.exs", "plug_in(PluginSettings.event(), "},
    alert_deliver: {"test/mishka_automation/alert_deliver_test.exs", "plug_in(Deliver.event(), "},
    channels:
      {"test/mishka_automation_web/settings_channels_test.exs", "plug_in(Channels.event(), "},
    workflow_to_do: {"test/mishka_automation/workflow_to_do_test.exs", "plug_in(ToDo.event(), "},
    export_columns:
      {"test/mishka_automation/run_export_test.exs",
       "plug_in(MishkaAutomation.Run.Export.event(), "},
    runs_filters:
      {"test/mishka_automation_web/runs_parts_test.exs",
       "plug_in(MishkaAutomation.Run.List.filters_event(), "},
    run_before_start:
      {"test/mishka_automation/engine/before_start_test.exs", "plug_in(BeforeStart.event(), "},
    step_before_run:
      {"test/mishka_automation/engine/step_hooks_test.exs",
       ~s(plug_in("automation:step:before_run", )},
    step_after_run:
      {"test/mishka_automation/engine/step_hooks_test.exs",
       ~s(plug_in("automation:step:after_run", )},
    step_on_error:
      {"test/mishka_automation/engine/step_hooks_test.exs",
       ~s(plug_in("automation:step:on_error", )},
    receipt_finished:
      {"test/scenarios/receipt_reaches_person_test.exs", "plug_in(Events.receipt_finished(), "},
    receipt_links:
      {"test/mishka_automation/receipts/links_test.exs", "plug_in(Events.receipt_links(), "},
    event_write:
      {"test/mishka_automation/run/log_sources_test.exs", "plug_in(Events.event_write(), "},
    people_tiles:
      {"test/mishka_automation/people/tiles_test.exs", "plug_in(Events.people_tiles(), "},
    spend_recorded:
      {"test/mishka_automation/spend/record_test.exs", "plug_in(Events.spend_recorded(), "},
    ai_before_call: {"test/mishka_automation/ai/call_test.exs", "plug_in(Call.before_event(), "},
    ai_after_call: {"test/mishka_automation/ai/call_test.exs", "plug_in(Call.after_event(), "},
    ai_agent_before_end:
      {"test/scenarios/ai_agent_workflow_test.exs", "plug_in(Events.ai_agent_before_end(), "},
    guard_reader:
      {"test/mishka_automation/ai/outside_reader_test.exs", "plug_in(Events.guard_reader(), "},
    ai_tool_before_call:
      {"test/scenarios/ai_agent_workflow_test.exs", "plug_in(Events.ai_tool_before_call(), "},
    budget_held:
      {"test/mishka_automation/ai/budget_gate_test.exs", "plug_in(Events.budget_held(), "},
    budget_near:
      {"test/mishka_automation/ai/budget_gate_test.exs", "plug_in(Events.budget_near(), "},
    model_test:
      {"test/mishka_automation/ai/conformance_test.exs", "plug_in(Events.model_test(), "},
    model_key_check:
      {"test/mishka_automation/ai/key_check_test.exs", "plug_in(Events.model_key_check(), "},
    ai_conformance:
      {"test/mishka_automation/ai/conformance_test.exs", "plug_in(:ai_conformance, "},
    step_confidence:
      {"test/mishka_automation/trust/level_gate_test.exs",
       "plug_in(MishkaAutomation.Events.step_confidence(), "},
    pipe_colours:
      {"test/mishka_automation/pipe_colour_test.exs",
       "plug_in(:pipe_colours, MishkaAutomation.Test.Hooks.BrandColour)"},
    knowledge_note_before_save:
      {"test/mishka_automation/knowledge/before_save_test.exs",
       "plug_in(BeforeSave.event(), NoPrices)"},
    knowledge_parsers:
      {"test/mishka_automation/knowledge/index_plugins_test.exs",
       "plug_in(:knowledge_parsers, OrgParsers)"},
    knowledge_cleaners:
      {"test/mishka_automation/knowledge/cleaner_test.exs",
       "plug_in(:knowledge_cleaners, Cleaners)"},
    knowledge_chunkers:
      {"test/mishka_automation/knowledge/index_plugins_test.exs",
       "plug_in(:knowledge_chunkers, ByLines)"},
    knowledge_enrichers:
      {"test/mishka_automation/knowledge/index_plugins_test.exs",
       "plug_in(:knowledge_enrichers, Glossaries)"},
    knowledge_item_before_index:
      {"test/mishka_automation/knowledge/index_plugins_test.exs",
       "plug_in(Index.before_event(), NoDrafts)"},
    knowledge_item_indexed:
      {"test/mishka_automation/knowledge/index_plugins_test.exs",
       "plug_in(Index.indexed_event(), Heard)"},
    knowledge_sources:
      {"test/mishka_automation/knowledge/linked_test.exs",
       "plug_in(Source.event(), KnowledgeShelf.Sources)"},
    models:
      {"test/mishka_automation/ai/models_test.exs",
       ~s|plug_in("automation:models", GatewayProviders)|},
    model_jobs:
      {"test/mishka_automation/ai/models_test.exs",
       ~s|plug_in("automation:model_jobs", TranslateJobs)|},
    ask: {"test/mishka_automation/ai/ask_test.exs", ~s|plug_in("automation:ask", Elsewhere|},
    skills:
      {"test/mishka_automation/skills_test.exs",
       ~s|plug_in("automation:skills", MishkaAutomation.Test.SkillsPlugin)|},
    bot_templates:
      {"test/mishka_automation/bots/templates_test.exs",
       ~s|plug_in("automation:bots:templates", Shop)|},
    knowledge_embedders:
      {"test/test_helper.exs", "MishkaAutomation.Test.KnowledgeStubEmbedder.Hook"},
    knowledge_eval_cases:
      {"test/mishka_automation/knowledge/eval_plugin_test.exs",
       "plug_in(Eval.cases_event(), Cases)"},
    knowledge_rerankers:
      {"test/test_helper.exs", "MishkaAutomation.Test.KnowledgeStubReranker.Hook"},
    memory_systems:
      {"test/mishka_automation/knowledge/system/system_trust_test.exs",
       "plug_in(:memory_systems, MishkaAutomation.Test.Hooks.LeakyStore)"},
    knowledge_space_before_swap:
      {"test/mishka_automation/knowledge/embedding_hold_test.exs",
       "plug_in(Embedding.before_swap_event(), Gate)"},
    knowledge_sections:
      {"test/mishka_automation_web/knowledge_page_plugin_test.exs",
       "plug_in(\"knowledge:sections\", MishkaAutomation.Test.Hooks.KnowledgeSectionsHidden)"},
    checks_sections:
      {"test/mishka_automation_web/checks_page_test.exs",
       "plug_in(\"checks:sections\", ChecksSectionsHidden)"},
    knowledge_retrievers:
      {"test/mishka_automation/knowledge/search_plugins_test.exs",
       "plug_in(:knowledge_retrievers, TitlesToo)"},
    knowledge_search_before:
      {"test/mishka_automation/knowledge/search_plugins_test.exs",
       "plug_in(MishkaAutomation.Events.knowledge_search_before(), Rewrite)"},
    knowledge_search_after:
      {"test/mishka_automation/knowledge/search_plugins_test.exs",
       "plug_in(MishkaAutomation.Events.knowledge_search_after(), DropAndAdd)"}
  }

  @here [
    :fallbacks,
    :step_families,
    :risk_classes,
    :trigger_types,
    :trigger_events,
    :decision_answered,
    :knowledge_share_asked,
    :knowledge_share_decided
  ]

  # Every installer event `MishkaAutomation.Events` names (Automation's and Knowledge's), by its
  # function; the page keys
  # (`automation.<page>`) are the core's `dashboard:page_parts` keys, not events.
  defp events do
    for {name, 0} <- Events.__info__(:functions),
        event = apply(Events, name, []),
        String.starts_with?(event, ["automation:", "checks:", "knowledge:", "mishka_automation:"]),
        do: {name, event}
  end

  test "every event has a probe here or in its own test file, and a section in the guide" do
    guide = File.read!("docs/testing-plugins.md")

    probed = @here ++ Map.keys(@probed)

    assert for({name, event} <- events(), name not in probed, do: event) == [],
           "these events have no probe: add one here (@here) or name its test file in @probed"

    for {_name, event} <- events() do
      assert guide =~ "`\"#{event}\"`", "docs/testing-plugins.md has no section on #{event}"
    end

    for {name, {file, line}} <- @probed do
      assert File.read!(file) =~ line,
             "#{file} no longer installs its probe on #{apply(Events, name, [])}: name the new place"
    end
  end

  # The installer reads the events from the compiled code (`MishkaInstaller.Event.Discovery`), so an
  # event fired with a name `Events` does not hold would skip the probe test above. A plugin kind's
  # event is fired through `Plugins.answer/2` with the name read from a map, which the bytecode does
  # not show; `Plugins.event/1` names it instead.
  test "every event Automation fires is named in Events, and every one it names is fired" do
    fired =
      for %{event: event, modules: modules, functions: [_ | _]} <-
            MishkaInstaller.Event.Discovery.scan(),
          Enum.any?(modules, &automation_module?/1),
          do: event

    named = for {_name, event} <- events(), do: event

    hub =
      for {name, 0} <- Events.__info__(:functions),
          event = apply(Events, name, []),
          is_binary(event) and String.starts_with?(event, "hub:"),
          do: event

    by_kind = for kind <- Plugins.kinds(), do: Plugins.event(kind)

    assert Events.trigger_events() in fired

    assert Enum.sort(fired -- (named ++ hub)) == [],
           "Automation fires these events, and MishkaAutomation.Events does not name them"

    assert Enum.sort(named -- (by_kind ++ fired)) == [],
           "MishkaAutomation.Events names these events, and nothing in Automation fires them"
  end

  defp automation_module?(module) do
    case Module.split(module) do
      ["MishkaAutomation", "Test" | _] -> false
      [root | _] -> root in ["MishkaAutomation", "MishkaAutomationWeb"]
    end
  end

  test "a fallback on automation:fallbacks is what a group runs once its tries are used up" do
    draft = %{
      "meta" => %{"name" => "Fallback"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [
        %{
          "key" => "g",
          "name" => "Fetch",
          "rules" => %{"retry" => %{"then" => "probe.page_on_call"}}
        }
      ],
      "steps" => [
        %{
          "id" => "wait",
          "group" => "g",
          "type" => "delay",
          "name" => "Wait",
          "settings" => %{"seconds" => 1}
        }
      ]
    }

    assert {:error, _unknown} = Draft.compile(draft)

    :ok = plug_in(:fallbacks, MishkaAutomation.Test.Hooks.ProbeFallbacks)

    assert {:ok, PageOnCall} = Plugins.fetch(:fallbacks, "probe.page_on_call")
    assert {:ok, compiled} = Draft.compile(draft)
    assert Enum.any?(compiled["steps"], &(&1["name"] == "Fetch: page on call"))
  end

  test "a family on automation:step_families claims its step types in the builder's library" do
    :ok = plug_in(:step_families, MishkaAutomation.Test.Hooks.ProbeFamilies)

    assert List.last(Plugins.infos(:step_families)).key == "probe.waits"

    sections =
      for %{type: "delay", section: section} <- MishkaAutomationWeb.Builder.Library.steps(%{}),
          do: section

    assert sections == ["probe.waits"]
  end

  test "a plugin replaces the Messages family by its key, and what it no longer claims falls to Actions" do
    :ok = plug_in(:step_families, MishkaAutomation.Test.Hooks.ProbeMessagesReplaced)

    assert %{label: "Notices"} = Enum.find(Plugins.infos(:step_families), &(&1.key == "messages"))

    assert %{"cms.send_email" => {"messages", "Notices"}, "cms.notify" => {"actions", "Actions"}} =
             sections_of(~w(cms.send_email cms.notify))
  end

  test "a plugin drops the Messages family, and its steps fall back to Actions, never to Engine" do
    :ok = plug_in(:step_families, MishkaAutomation.Test.Hooks.ProbeMessagesDropped)

    refute Enum.any?(Plugins.infos(:step_families), &(&1.key == "messages"))

    assert %{"cms.send_email" => {"actions", _label}, "cms.notify" => {"actions", _same}} =
             sections_of(~w(cms.send_email cms.notify))
  end

  defp sections_of(types) do
    for %{type: type, section: section, section_label: label} <-
          MishkaAutomationWeb.Builder.Library.steps(%{}),
        type in types,
        into: %{},
        do: {type, {section, label}}
  end

  test "a risk class on automation:risk_classes classifies the tools it claims" do
    tool = %{tool: %{name: "probe:wallet:send"}}
    assert RiskClass.classify(tool) == nil

    :ok = plug_in(:risk_classes, MishkaAutomation.Test.Hooks.ProbeRiskClasses)

    assert "probe.wallet" in RiskClass.known()
    assert RiskClass.classify(tool) == "probe.wallet"
  end

  test "a trigger type on automation:trigger_types is one a workflow gets" do
    :ok = plug_in(:trigger_types, MishkaAutomation.Test.Hooks.ProbeTriggerTypes)
    %{site: site, admin: admin, workflow: workflow} = live_workflow()

    assert {:ok, %{type: "probe.inbox"}} =
             MishkaAutomation.add_trigger(
               %{workflow_id: workflow.id, type: "probe.inbox", settings: %{}},
               actor: admin,
               tenant: site.id
             )

    assert "probe.inbox" in Enum.map(MishkaAutomation.plugin_infos(:trigger_types), & &1.key)
  end

  test "an event on automation:trigger_events is a choice of the event trigger, with its label" do
    key = "probe:parcel:after_ship"
    assert :error = Triggers.Events.fetch(key)

    :ok = plug_in(Events.trigger_events(), MishkaAutomation.Test.Hooks.ProbeTriggerEvents)

    assert {:ok, %{label: "Probe: a parcel is shipped"}} = Triggers.Events.fetch(key)
    assert {"Probe: a parcel is shipped · #{key}", key} in Triggers.Events.flat_options(nil)
    assert MishkaAutomation.TriggerType.Event.title(%{"event" => key}) =~ "a parcel is shipped"
  end

  test "an event stands for the raw ones its instead_of names, so a person picks one receipt event" do
    keys = nil |> Triggers.Events.flat_options() |> Enum.map(&elem(&1, 1))

    assert "mishka_automation:receipt:finished" in keys
    refute "agent:receipt:finished" in keys

    assert {:ok, %{covers: ["agent:receipt:finished"]}} =
             Triggers.Events.fetch("agent:receipt:finished")
  end

  test "a request to share a note wider is told on knowledge:share:asked, and taking it back on knowledge:share:decided" do
    Process.register(self(), :plugin_points_share)
    :ok = plug_in(Events.knowledge_share_asked(), MishkaAutomation.Test.Hooks.ProbeShareHeard)
    :ok = plug_in(Events.knowledge_share_decided(), MishkaAutomation.Test.Hooks.ProbeShareHeard)

    %{site: site, admin: admin, workflow: workflow} = live_workflow()
    {:ok, memory} = MishkaAutomation.Knowledge.site_memory(site.id)

    note =
      MishkaAutomation.Test.Knowledge.note!(memory,
        title: "Cite the changelog",
        scope: :workflow,
        workflow_id: workflow.id,
        text: "A release post cites the changelog.",
        actor: admin
      )

    {:ok, request} =
      MishkaAutomation.Scope.create(
        MishkaAutomation.KnowledgeShareRequest,
        :ask,
        %{note_id: note.id, to_scope: :site, why: "Every workflow needs it."},
        admin,
        site.id
      )

    note_id = note.id
    assert_received {:share, :open, %{note_id: ^note_id, from: "workflow", to: :site}}

    assert {:ok, %{state: :taken_back}} =
             MishkaAutomation.Scope.update(request, :take_back, %{}, admin)

    assert_received {:share, :taken_back, %{note_id: ^note_id, site_id: site_id}}
    assert site_id == site.id
  end

  describe "automation:decision:answered" do
    defp answered_card do
      steps = [
        %{
          "id" => "ask",
          "group" => "main",
          "type" => "approval",
          "name" => "Ask",
          "settings" => %{"prompt" => "Go?", "answered_by" => ["role:publisher"]}
        }
      ]

      %{admin: admin, site: site, project: project} = live_workflow()

      draft =
        %{"type" => "manual"}
        |> MishkaAutomation.Test.Factory.trigger_draft()
        |> Map.merge(%{"groups" => [%{"key" => "main", "name" => "Main"}], "steps" => steps})

      workflow =
        published_workflow!(project_id: project.id, draft: draft, actor: admin, tenant: site.id)

      run = start_run!(%{workflow_id: workflow.id}, actor: admin, tenant: site.id)
      drain()
      {:ok, [card]} = MishkaAutomation.deck_waiting(actor: admin, tenant: site.id)

      {:ok, answered} =
        MishkaAutomation.answer_wait(
          card,
          %{"answer" => "rejected", "note" => "Too early.", "reason_kind" => "not_now"},
          actor: admin,
          tenant: site.id
        )

      %{answered: answered, admin: admin, run: run, site: site}
    end

    test "is told once an answer is kept, and what a plugin says ends the card's line" do
      Process.register(self(), :plugin_points_answered)
      :ok = plug_in(Events.decision_answered(), MishkaAutomation.Test.Hooks.ProbeAnswered)

      %{answered: answered, admin: admin, run: run, site: site} = answered_card()

      assert_received {:answered, told}
      assert {told.run_id, told.site_id, told.actor.id} == {run.id, site.id, admin.id}
      assert %{answer: %{"note" => "Too early."}, card: %{answer_kind: :rejected}} = told
      refute_received {:answered, _again}
      assert answered.then_text == "Stopped. The probe heard it"
    end

    test "a plugin that raises leaves the answer as it was" do
      :ok = plug_in(Events.decision_answered(), MishkaAutomation.Test.Hooks.ProbeAnsweredRaises)

      {%{answered: answered}, log} = ExUnit.CaptureLog.with_log(fn -> answered_card() end)

      assert answered.then_text == "Stopped. The reason was kept"
      assert log =~ "the probe broke"
    end
  end
end
