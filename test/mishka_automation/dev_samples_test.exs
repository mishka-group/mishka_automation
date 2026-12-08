# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Dev.SamplesTest do
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.Dev.{Samples, SampleWorkflows}
  alias MishkaAutomation.{Project, Run, Version, Wait, Workflow}

  @small [many: 2, history: 3]

  setup do
    site = create_site!()
    master = create_user_with_permissions!(["admin:dashboard:*"])
    %{site: site, master: master, made: Samples.seed(site.id, master, @small)}
  end

  defp workflows(ctx) do
    Workflow
    |> Ash.Query.load([:shown_state, :run_count])
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    |> Map.new(&{&1.name, &1})
  end

  defp runs(ctx, name) do
    workflow = workflows(ctx)[name]

    Run
    |> Ash.Query.filter(workflow_id == ^workflow.id)
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.Query.load([:shown_state])
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  defp steps(ctx, run), do: step_runs(run, tenant: ctx.site.id, authorize?: false)

  @tag :capture_log
  test "every state the pages draw has a workflow, and a second seed adds nothing", ctx do
    assert Enum.take(ctx.made.workflows, 15) == SampleWorkflows.names()
    assert length(ctx.made.workflows) == 31

    states = Map.new(workflows(ctx), fn {name, workflow} -> {name, workflow.shown_state} end)

    assert Map.take(states, SampleWorkflows.names()) == %{
             "Fix an issue" => :failing,
             "Publish a post from a URL" => :waiting,
             "Refund helper" => :waiting,
             "Nightly CVE check" => :running,
             "Share a published post" => :healthy,
             "Moderate new comments" => :healthy,
             "Stock sync" => :running,
             "Changelog writer" => :failing,
             "Weekly site audit" => :paused,
             "Translate new docs pages" => :draft,
             "Welcome email" => :healthy,
             "Old newsletter signup" => :archived,
             "Open an issue from a ticket" => :healthy,
             "Tell the team on Telegram" => :healthy,
             "Read the billing totals" => :draft
           }

    counts = Map.new(workflows(ctx), fn {name, workflow} -> {name, workflow.run_count} end)
    healths = connections(ctx)
    signals = Ash.count!(MishkaAutomation.Signal, tenant: ctx.site.id, authorize?: false)
    calls = Ash.count!(MishkaAutomation.ConnectionCall, tenant: ctx.site.id, authorize?: false)

    projects = Ash.read!(Project, tenant: ctx.site.id, authorize?: false)
    assert Samples.seed(ctx.site.id, ctx.master, @small) == %{workflows: []}
    assert length(Ash.read!(Project, tenant: ctx.site.id, authorize?: false)) == length(projects)
    assert Map.new(workflows(ctx), fn {name, w} -> {name, w.run_count} end) == counts
    assert connections(ctx) == healths
    assert Ash.count!(MishkaAutomation.Signal, tenant: ctx.site.id, authorize?: false) == signals

    assert Ash.count!(MishkaAutomation.ConnectionCall, tenant: ctx.site.id, authorize?: false) ==
             calls

    assert_people_states(ctx)
  end

  # People: a role whose cards are not sent, and a person removed with their role kept, once.
  defp assert_people_states(ctx) do
    members =
      MishkaAutomation.ProjectMember
      |> Ash.Query.load(project: [:name])
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    assert [%{project: %{name: "Support"}, role: :runner}] =
             Enum.reject(members, & &1.may_answer)

    assert [removal] = Ash.read!(MishkaAutomation.Removal, tenant: ctx.site.id, authorize?: false)
    assert [%{"role" => "editor"}] = removal.roles
    refute Enum.any?(members, &(&1.user_id == removal.user_id))
  end

  @tag :capture_log
  test "the levels of Trust and budgets: raised, refused, dropped by itself, lowered and asked",
       ctx do
    levels = Map.new(workflows(ctx), fn {name, workflow} -> {name, workflow.level} end)

    assert Map.take(levels, [
             "Translate search terms",
             "Index failed payments",
             "Summarize newsletter signups",
             "Draft new products",
             "Refund small orders",
             "Tag new comments"
           ]) == %{
             "Translate search terms" => 3,
             "Index failed payments" => 4,
             "Summarize newsletter signups" => 2,
             "Draft new products" => 1,
             "Refund small orders" => 2,
             "Tag new comments" => 1
           }

    kinds =
      MishkaAutomation.LevelChange
      |> Ash.Query.load(:workflow)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)
      |> Enum.reject(&(&1.kind == :created))
      |> Enum.map(&{&1.workflow.name, &1.kind, &1.by_id == nil})

    assert {"Summarize newsletter signups", :dropped, true} in kinds
    assert {"Refund small orders", :refused, false} in kinds
    assert {"Draft new products", :dropped, false} in kinds
    assert Enum.count(kinds, &match?({"Index failed payments", :raised, false}, &1)) == 2

    asking =
      MishkaAutomation.Wait
      |> Ash.Query.filter(purpose == :level and state == :open)
      |> Ash.Query.load(:workflow)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)
      |> Enum.map(& &1.workflow.name)
      |> Enum.sort()

    assert asking == ["Publish product pages", "Tag new comments", "Weekly link check"]
  end

  @tag :capture_log
  test "the connections cover every health the Settings page draws, refused at its last use",
       ctx do
    healths = connections(ctx)

    assert map_size(healths) == length(SampleWorkflows.connections())
    assert healths["Warehouse API"] == :refused
    assert healths["Internal billing API"] == :paused
    assert healths["Slack workspace"] == :ends_soon
    assert healths["Anthropic key"] == :ok

    [refused] =
      MishkaAutomation.Connection
      |> Ash.Query.filter(name == "Warehouse API")
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    assert refused.last_used_at == refused.refused_at
  end

  @tag :capture_log
  test "the connections a workflow names are used by it, with their calls over the last day",
       ctx do
    used =
      MishkaAutomation.Connection
      |> Ash.Query.load(:used_by)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)
      |> Map.new(&{to_string(&1.name), &1})

    assert used["GitHub · mishka-group"].used_by == 1
    assert used["Telegram bot"].used_by == 1
    assert used["Internal billing API"].used_by == 1
    assert used["Warehouse API"].used_by == 0

    github = MishkaAutomation.Connection.Calls.page(used["GitHub · mishka-group"], "all")
    assert length(github.calls) == 20
    assert github.more?

    assert MishkaAutomation.ConnectionCall
           |> Ash.Query.filter(source == :test)
           |> Ash.count!(tenant: ctx.site.id, authorize?: false) == 1

    numbers = MishkaAutomation.Connection.Calls.numbers(used["GitHub · mishka-group"])
    assert numbers.bars |> Enum.map(&(elem(&1, 0) + elem(&1, 1))) |> Enum.sum() == 29

    assert %{calls: [_ | _]} =
             MishkaAutomation.Connection.Calls.page(used["GitHub · mishka-group"], "bad")
  end

  defp connections(ctx) do
    MishkaAutomation.Connection
    |> Ash.Query.load(:health)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    |> Map.new(&{to_string(&1.name), &1.health})
  end

  @tag :capture_log
  test "clear removes only the samples, and a seed after it makes each once again", ctx do
    opts = [actor: ctx.master, tenant: ctx.site.id]
    project = create_project!(Keyword.put(opts, :name, "Elsewhere"))
    other = create_workflow!(%{project_id: project.id, name: "Not a sample"}, opts)
    cards = fn -> Ash.count!(MishkaAutomation.Wait, tenant: ctx.site.id, authorize?: false) end
    before = %{workflows: map_size(workflows(ctx)), cards: cards.()}

    assert Samples.clear(ctx.site.id, @small) == 31
    assert Map.keys(workflows(ctx)) == ["Not a sample"]
    assert cards.() == 0

    assert length(Samples.seed(ctx.site.id, ctx.master, @small).workflows) == 31
    assert map_size(workflows(ctx)) == before.workflows
    assert cards.() == before.cards
    assert workflows(ctx)["Not a sample"].id == other.id
  end

  @tag :capture_log
  test "the runs carry loops, retries, a for-each, a start again, a stop, a sandbox and dates",
       ctx do
    assert workflows(ctx)["Fix an issue"].level == 1

    sent_back = ctx |> runs("Publish a post from a URL") |> List.last()
    assert Enum.any?(steps(ctx, sent_back), &(&1.step_id == "ai_write" and &1.visit == 2))

    assert Enum.map(runs(ctx, "Refund helper"), & &1.shown_state) ==
             [:ok, :asked, :ok, :asked, :wait, :wait]

    looped = ctx |> runs("Share a published post") |> List.last()
    assert Enum.count(steps(ctx, looped), &(&1.step_id == "ai_write")) == 3

    each = ctx |> runs("Moderate new comments") |> List.last()

    assert Enum.any?(
             steps(ctx, each),
             &(&1.branches_total == 3 and &1.branches_ok == 3)
           )

    retried = ctx |> runs("Stock sync") |> List.last()
    assert retried.shown_state == :timer
    assert retried.data["attempts"]["fetch"] == 2

    [_, _, _, failed, again] = runs(ctx, "Changelog writer")
    assert again.restarted_from_id == failed.id
    assert again.from_step_id == "ai_entry"
    assert Enum.count(steps(ctx, again), &(&1.state == :kept)) == 2

    assert :sandbox in Enum.map(runs(ctx, "Welcome email"), & &1.shown_state)

    workflow = workflows(ctx)["Fix an issue"]
    [oldest | _] = all = runs(ctx, "Fix an issue")
    newest = List.last(all)
    now = DateTime.utc_now()

    assert DateTime.diff(now, oldest.inserted_at, :day) in 4..14
    assert DateTime.diff(now, newest.inserted_at, :minute) < 10

    versions =
      Version
      |> Ash.Query.filter(workflow_id == ^workflow.id)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    assert length(versions) == 5
    live = Enum.max_by(versions, & &1.number)
    refute live.definition["meta"]["description"] =~ "(v"
    assert length(live.definition["steps"]) == 8
    assert Enum.all?(versions, &(&1.published_by_id == workflow.owner_id))

    owner = Ash.get!(MishkaCmsCore.Accounts.User, workflow.owner_id, authorize?: false)
    assert MishkaAutomation.People.display(owner.email) == "Owen Ward"
    assert Enum.all?(versions, &(DateTime.compare(&1.published_at, oldest.inserted_at) == :lt))
  end

  test "every open card moved back has its one expire job at its new end", ctx do
    worker = inspect(MishkaAutomation.Engine.Workers.Expire)

    cards =
      Wait
      |> Ash.Query.filter(state == :open and kind == :decision and not is_nil(until))
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    assert Enum.any?(cards, &(DateTime.diff(DateTime.utc_now(), &1.inserted_at, :minute) > 10))

    for card <- cards do
      jobs =
        MishkaAutomation.Repo.query!(
          "SELECT scheduled_at FROM oban_jobs WHERE worker = $1 AND state = 'scheduled' AND args->'primary_key'->>'id' = $2",
          [worker, card.id]
        )

      assert [[at]] = jobs.rows
      assert DateTime.compare(DateTime.from_naive!(at, "Etc/UTC"), card.until) == :eq
    end
  end
end
