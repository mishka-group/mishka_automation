# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.MeanwhileTest do
  @moduledoc """
  Two people have one record open in a form and both save (`MishkaAutomation.Meanwhile`,
  `MishkaAutomation.Resources.Changes.StillAsOpened`): what only one changed is kept from both, what
  both changed is refused and written over by nobody.
  """

  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.Factory
  import MishkaCmsCore.Test.Admin
  import MishkaAutomation.Test.Hub, only: [hub_key!: 1, hub_mcp!: 1]

  alias MishkaAutomation.Coding.Machines.EditForm
  alias MishkaAutomation.Decisions.RulesForm
  alias MishkaAutomation.Decisions.Settings, as: CardSettings
  alias MishkaAutomation.Evals.JudgeRules
  alias MishkaAutomation.Evals.Page.{JudgeForm, SettingsForm, WorkflowCaseForm}
  alias MishkaAutomation.Hub.OpenLimits
  alias MishkaAutomation.Hub.Page.{LongResultsForm, ScopeForm, ServerLimitsForm}
  alias MishkaAutomation.{HubServer, Meanwhile, Trigger}
  alias MishkaAutomation.Knowledge.Eval.CaseForm
  alias MishkaAutomation.Settings.{JobsForm, OpenLimitsForm, ProviderLimitsForm, Providers}
  alias MishkaAutomation.Test.{AI, Evals, Knowledge, KnowledgeEval, Spend}
  alias MishkaAutomation.Test.StandInRunner
  alias MishkaAutomation.Triggers.{DayLimitsForm, DefaultsForm, TriggerForm}
  alias MishkaAutomation.Trust.BudgetForm
  alias MishkaAutomationWeb.Coding.MachineTabs
  alias MishkaAutomationWeb.Trust.Budgets
  alias MishkaCmsCore.Runtime.States.SettingsState
  alias MishkaCmsCore.Settings

  defmodule Page do
    @moduledoc "A page with one form on it, as the pages of Automation draw theirs."
    use Phoenix.LiveView

    @impl true
    def mount(_params, session, socket) do
      {:ok,
       assign(
         socket,
         Map.new(session, fn {key, value} -> {String.to_existing_atom(key), value} end)
       )}
    end

    @impl true
    def render(assigns) do
      ~H"""
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id="meanwhile-form"
        resource={@form}
        current_user={@actor}
        submit={:external}
        defaults={@defaults}
      />
      """
    end
  end

  setup :serve_localhost!

  setup %{site: site} do
    :ok = MishkaCmsCore.Install.Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    other = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = create_project!(%{name: "Content"}, actor: admin, tenant: site.id)

    %{admin: admin, other: other, project: project, opts: [actor: admin, tenant: site.id]}
  end

  describe "a form of its own" do
    test "keeps what each of two people changed, and refuses what both did", ctx do
      memory = Knowledge.memory!(ctx.site)
      note = Knowledge.note!(memory, title: "Refunds", text: "Fourteen days.")
      suite = KnowledgeEval.suite!(ctx.site, ctx.admin)
      kase = KnowledgeEval.case!(suite, "Refund", question: "How long?", expect: [note])
      client = hub_key!([group: "dev", read_only: true] ++ ctx.opts)
      budget = ctx.site |> Spend.budget!() |> Map.put(:spent, nil)

      forms = [
        {SettingsForm, suite_defaults(suite), %{proves: "Hers"}, %{after_changes: 20},
         %{proves: "His"}},
        {EditForm, MachineTabs.form_values(StandInRunner.ready_machine!(ctx), "all"),
         %{at_once: 3}, %{hours: :night}, %{at_once: 2}},
        {ServerLimitsForm, ServerLimitsForm.defaults(server!(ctx)), %{calls_a_minute: 30},
         %{stop_after: 9}, %{calls_a_minute: 40}},
        {ScopeForm, scope_defaults(client), %{calls_a_minute: 30, why: "Hers"},
         %{read_only: false, why: "His"}, %{calls_a_minute: 40, why: "His"}},
        {BudgetForm, budget_defaults(budget), %{amount: 50}, %{warn_at: 60}, %{amount: 70}},
        {CaseForm,
         Map.merge(CaseForm.defaults(kase, nil), %{suite_id: suite.id, site_id: ctx.site.id}),
         %{question: "Hers?"}, %{within: 5}, %{question: "His?"}}
      ]

      for forms <- forms, do: crossed!(forms, ctx.other, ctx.admin)
    end

    test "the settings of a site: only what a person changed is written", ctx do
      site_id = ctx.site.id

      %{models: models} =
        AI.provider!(AI.stand_in!(), ctx.opts ++ [models: ["writer", "careful", "spare"]])

      provider =
        MishkaAutomation.ModelProvider |> Ash.read!(tenant: site_id, authorize?: false) |> hd()

      judge =
        JudgeForm.kept(models["careful"].id, "stop", JudgeRules.of(site_id))

      {:ok, _judge} = save(JudgeForm, judge, %{}, ctx.admin)

      forms = [
        {RulesForm, RulesForm.defaults(CardSettings.get(site_id)), %{remind_after: 15},
         %{ends_after: 1}, %{remind_after: 120}},
        {DefaultsForm, DefaultsForm.defaults(site_id), %{per_minute: "30"}, %{signal_days: "9"},
         %{per_minute: "40"}},
        {LongResultsForm, LongResultsForm.defaults(site_id), %{max: 900}, %{how: :ends},
         %{max: 1200}},
        {ProviderLimitsForm, provider_limits(provider), %{rpm: "33"}, %{tries: "4"},
         %{rpm: "44"}},
        {JudgeForm, Map.put(judge, :opened, Meanwhile.opened(judge)), %{mark: 90},
         %{stops_from: 90}, %{mark: 70}}
      ]

      for forms <- forms, do: crossed!(forms, ctx.other, ctx.admin)

      # Nobody touched it, so it goes on following every site's.
      assert Settings.get(CardSettings.keys().on_end, nil, site_id) == nil
      assert Settings.get(CardSettings.keys().ends_after, nil, site_id) == 1

      # A master's save is every site's, which the node's cache would keep after the test.
      snapshot = SettingsState.snapshot()
      on_exit(fn -> SettingsState.restore(snapshot) end)
      master = create_user_with_permissions!(["*"], site_id: nil)
      ceilings = OpenLimits.ceilings(nil)

      crossed!(
        {OpenLimitsForm, Map.put(ceilings, :opened, Meanwhile.opened(ceilings)), %{each_most: 30},
         %{mcp_most: 900}, %{each_most: 40}},
        master,
        master
      )
    end

    test "a field of rows is asked row by row", ctx do
      %{models: models} =
        AI.provider!(AI.stand_in!(), ctx.opts ++ [models: ["writer", "careful"], job: "default"])

      [writer, careful] = Enum.map(["writer", "careful"], &models[&1].id)
      job = &%{"model" => &1, "effort" => &2, "fallback" => "stop"}
      jobs = Providers.jobs(ctx.site.id, [])

      defaults = %{
        jobs: JobsForm.kept(jobs),
        second: "leave_out",
        opened: JobsForm.opened(jobs, "leave_out", false)
      }

      put = fn rows -> %{jobs: Map.merge(defaults.jobs, rows)} end

      assert {:ok, _saved} =
               save(JobsForm, defaults, put.(%{"writing" => job.(writer, "3")}), ctx.other)

      assert {:ok, _saved} =
               save(JobsForm, defaults, put.(%{"hardest" => job.(careful, "2")}), ctx.admin)

      held = JobsForm.kept(Providers.jobs(ctx.site.id, []))
      assert %{"model" => ^writer, "effort" => "3"} = held["writing"]
      assert %{"model" => ^careful} = held["hardest"]

      mine = put.(%{"writing" => job.(careful, "4")})
      assert {:error, %{errors: [error]}} = save(JobsForm, defaults, mine, ctx.admin)
      assert {error.path, error.field} == {[:jobs], "writing"}

      assert {:ok, now} = Meanwhile.now(error)
      seen = %{defaults | opened: Meanwhile.opened(now)}
      assert {:ok, _saved} = save(JobsForm, seen, mine, ctx.admin)
    end

    test "a trigger and a workflow's example are one thing each: the second save is refused whole",
         ctx do
      workflow =
        create_workflow!(%{project_id: ctx.project.id, draft: draft()}, ctx.opts)

      trigger =
        Trigger
        |> Ash.Changeset.for_create(
          :add,
          %{workflow_id: workflow.id, type: "schedule", settings: %{"cron" => "0 2 * * *"}},
          ctx.opts
        )
        |> Ash.create!()

      suite = Evals.workflow_suite!(workflow, ctx.admin)

      kase =
        Evals.example!(suite, "Says it",
          input: %{"start" => %{}},
          expect: [{"rule.holds", %{path: "steps.say.output.text", texts: ["Said"]}}]
        )

      asked = %{suite: suite, actor: ctx.admin}

      webhook =
        MishkaAutomation.add_trigger!(
          %{workflow_id: workflow.id, type: "webhook", settings: %{"verify" => "address"}},
          ctx.opts
        )

      forms = [
        {DayLimitsForm, DayLimitsForm.defaults(webhook), %{door_day: "7"}, %{door_day: "9"}},
        {TriggerForm, TriggerForm.defaults(workflow.id, trigger, ctx.site.id),
         %{how_often: "cron", cron: "0 3 * * *"}, %{how_often: "cron", cron: "0 4 * * *"}},
        {WorkflowCaseForm,
         Map.merge(WorkflowCaseForm.defaults(kase, asked), %{
           suite_id: suite.id,
           site_id: ctx.site.id
         }), %{name: "Hers"}, %{name: "His"}}
      ]

      for {form, defaults, hers, his} <- forms do
        assert drawn?(form, defaults, ctx.admin), inspect(form)
        assert {:ok, _saved} = save(form, defaults, hers, ctx.other)
        assert {:error, %{errors: [error]}} = save(form, defaults, his, ctx.admin)
        assert {:ok, now} = Meanwhile.now(error)

        seen = %{defaults | opened: Meanwhile.opened(now)}
        assert {:ok, _saved} = save(form, seen, his, ctx.admin)
      end
    end
  end

  test "a form of the record writes only over what the person saw", ctx do
    memory = Knowledge.memory!(ctx.site)

    records = [
      {ctx.project, :update, %{name: "Hers"}, %{description: "His"}, %{name: "His"}},
      {MishkaAutomation.create_connection!(
         %{
           name: "Shop",
           kind: "bearer",
           secret: "a-secret-of-the-shop",
           base_url: "https://api.example.com"
         },
         ctx.opts
       ), :update, %{name: "Hers", who: :owner}, %{description: "His"}, %{name: "His"}},
      {hub_mcp!([key: "desk", tools: ["automation:settings_switches:state"]] ++ ctx.opts), :edit,
       %{summary: "Hers"}, %{name: "His"}, %{summary: "His"}},
      {server!(ctx), :edit, %{name: "Hers"}, %{calls_a_minute: 30}, %{name: "His"}},
      {Knowledge.source!(memory, ctx.admin), :edit, %{depth: :page}, %{hold_private: false},
       %{depth: :site}}
    ]

    for {record, action, hers, his, his_same} <- records do
      name = inspect(record.__struct__)
      assert {:ok, saved} = update(record, action, hers, ctx.other), name
      assert {:ok, _saved} = update(record, action, his, ctx.admin), name
      assert {:error, %{errors: [error]}} = update(record, action, his_same, ctx.admin), name
      assert {error.field, Meanwhile.now(error)} == {hd(Map.keys(his_same)), {:ok, :stale}}, name
      # Once it was read again, what is typed is saved.
      assert {:ok, _saved} = update(saved, action, his_same, ctx.admin), name
    end
  end

  defp update(%{site_id: site_id} = record, action, values, actor) do
    record
    |> Ash.Changeset.for_update(action, values, actor: actor, tenant: site_id)
    |> Ash.update()
  end

  # She saves, he saves another field, then he changes what she did.
  defp crossed!({form, defaults, hers, his, his_same}, her_name, his_name) do
    assert drawn?(form, defaults, his_name), inspect(form)
    assert {:ok, _saved} = save(form, defaults, hers, her_name)
    assert {:ok, _saved} = save(form, defaults, his, his_name)

    # His first save did not write over hers: her value is what the third save meets.
    [{field, her_value}] = hers |> Map.delete(:why) |> Map.to_list()
    assert {:error, %{errors: [error]}} = save(form, defaults, his_same, his_name)
    assert error.field == field
    assert {:ok, now} = Meanwhile.now(error)
    assert Meanwhile.text(now[field]) == Meanwhile.text(her_value), inspect(form)
    [{other_field, his_value}] = his |> Map.delete(:why) |> Map.to_list()
    assert Meanwhile.text(now[other_field]) == Meanwhile.text(his_value), inspect(form)

    seen = %{defaults | opened: Meanwhile.opened(now)}
    assert {:ok, _saved} = save(form, seen, Map.merge(his, his_same), his_name)
  end

  # As the page's form sends it: every field it opened with, and what was typed over them.
  defp save(form, defaults, typed, actor) do
    accepted = Ash.Resource.Info.action(form, :save).accept

    form
    |> Ash.Changeset.for_create(
      :save,
      defaults |> Map.merge(typed) |> Map.take(accepted),
      actor: actor,
      tenant: actor.site_id
    )
    |> Ash.create()
  end

  defp drawn?(form, %{opened: opened} = defaults, actor) do
    {:ok, view, _loading} =
      live_isolated(build_conn(), Page,
        session: %{"form" => form, "defaults" => defaults, "actor" => actor}
      )

    view
    |> render_async()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("input[type=hidden][name='form[opened]']")
    |> LazyHTML.attribute("value") == [opened]
  end

  defp provider_limits(provider) do
    limits = MishkaAutomation.ModelProvider.limits(provider)

    limits
    |> Map.new(fn {name, value} -> {String.to_existing_atom(name), to_string(value)} end)
    |> Map.merge(%{provider: provider.slug, opened: Meanwhile.opened(limits)})
  end

  defp suite_defaults(suite) do
    MishkaAutomationWeb.Evals.SuiteTabs.settings_defaults(suite)
  end

  defp scope_defaults(client) do
    kept = ScopeForm.Save.kept(client)
    Map.merge(kept, %{client_id: client.id, opened: Meanwhile.opened(kept)})
  end

  defp budget_defaults(budget), do: Budgets.Form.change_defaults(budget)

  defp server!(ctx) do
    HubServer
    |> Ash.Changeset.for_create(
      :add,
      %{
        name: "Docs",
        url: "https://docs.example.com/mcp",
        auth: "none",
        prefix: "docs#{System.unique_integer([:positive])}",
        group: "dev"
      },
      ctx.opts
    )
    |> Ash.create!()
  end

  defp draft do
    %{
      "meta" => %{"name" => "Says it"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main", "x" => 0, "y" => 0}],
      "steps" => [
        %{
          "id" => "say",
          "group" => "main",
          "type" => "ai.generate",
          "name" => "Say it",
          "settings" => %{"job" => "default", "prompt" => "Say it"}
        }
      ]
    }
  end
end
