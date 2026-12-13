# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.TriggerTest do
  @moduledoc """
  A workflow's triggers are live rows (#15, #56): the builder's card becomes the first row as the
  workflow goes live, more are added, edited, switched and removed with Undo by a publisher, a
  webhook's secret is made sealed and handed back once, and the site's defaults hold.
  """

  # The settings cache is every test's.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.Trigger
  alias MishkaAutomation.Triggers.{Defaults, Secret}
  alias MishkaAutomationWeb.Triggers.SettingsPart
  alias MishkaCmsCore.Settings

  setup do
    live_workflow(%{"type" => "schedule", "settings" => %{"cron" => "0 2 * * *"}})
  end

  defp add(ctx, attrs),
    do: MishkaAutomation.add_trigger(Map.put(attrs, :workflow_id, ctx.workflow.id), opts(ctx))

  defp messages({:error, %Ash.Error.Invalid{errors: errors}}),
    do: Enum.map(errors, &{&1.field, Exception.message(&1)})

  test "the builder's card is the first row once the workflow is live, and follows it", ctx do
    assert [row] = MishkaAutomation.list_triggers!(ctx.workflow.id, opts(ctx))
    assert row.from_draft and row.on
    assert unmarked(row.title) == "Every night at 02:00"
    assert DateTime.compare(row.next_at, DateTime.utc_now()) == :gt

    {:ok, _off} = MishkaAutomation.switch_trigger(row, false, opts(ctx))

    draft = trigger_draft(%{"type" => "schedule", "settings" => %{"cron" => "30 7 * * 1"}})

    ctx.workflow
    |> MishkaAutomation.save_draft!(draft, opts(ctx))
    |> MishkaAutomation.publish_workflow!(opts(ctx))

    assert [followed] = MishkaAutomation.list_triggers!(ctx.workflow.id, opts(ctx))
    assert followed.id == row.id
    assert unmarked(followed.title) == "Every Monday at 07:30"
    refute followed.on, "its switch stays as a person left it"

    assert {:error, _} = MishkaAutomation.remove_trigger(followed, opts(ctx))

    assert {:error, _} =
             MishkaAutomation.edit_trigger(
               followed,
               %{settings: %{"cron" => "* * * * *"}},
               opts(ctx)
             )
  end

  defp wait(id, group),
    do: %{
      "id" => id,
      "group" => group,
      "type" => "delay",
      "name" => id,
      "settings" => %{"seconds" => 60}
    }

  # One start runs both groups; with a second start, each group is one start's line.
  defp starts_draft(triggers, first \\ "g", second \\ "later") do
    pipes = if match?([_], triggers), do: [%{"from" => first, "to" => second}], else: []

    %{
      "meta" => %{"name" => "Nightly check"},
      "triggers" => triggers,
      "groups" => [%{"key" => first, "name" => first}, %{"key" => second, "name" => second}],
      "steps" => [wait("wait", first), wait("then", second)],
      "pipes" => pipes
    }
  end

  defp publish(ctx, draft) do
    ctx.workflow
    |> MishkaAutomation.save_draft!(draft, opts(ctx))
    |> MishkaAutomation.publish_workflow!(opts(ctx))
  end

  defp builder_rows(ctx) do
    Trigger
    |> Ash.Query.filter(workflow_id == ^ctx.workflow.id and from_draft == true)
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  test "each of the draft's triggers keeps its own row, known by its key", ctx do
    [main] = builder_rows(ctx)
    assert main.start_key == "trigger"

    publish(
      ctx,
      starts_draft([
        %{"type" => "schedule", "settings" => %{"cron" => "0 2 * * *"}},
        %{
          "type" => "signal",
          "key" => "paid",
          "group" => "later",
          "settings" => %{"name" => "billing.paid"}
        }
      ])
    )

    assert [first, later] = MishkaAutomation.list_triggers!(ctx.workflow.id, opts(ctx))
    assert first.id == main.id
    assert later.from_draft and later.start_key == "paid" and later.type == "signal"
  end

  test "a start follows its trigger, and one that left the draft is removed", ctx do
    publish(
      ctx,
      starts_draft([
        %{"type" => "schedule", "settings" => %{"cron" => "0 2 * * *"}},
        %{
          "type" => "signal",
          "key" => "paid",
          "group" => "later",
          "settings" => %{"name" => "billing.paid"}
        }
      ])
    )

    [main, later] = builder_rows(ctx)

    publish(
      ctx,
      starts_draft([
        %{"type" => "schedule", "settings" => %{"cron" => "30 7 * * 1"}},
        %{"type" => "webhook", "key" => "paid", "group" => "later"}
      ])
    )

    assert [followed_main, followed_later] = builder_rows(ctx)

    assert followed_main.id == main.id and
             unmarked(followed_main.title) == "Every Monday at 07:30"

    assert followed_later.id == later.id and followed_later.type == "webhook"

    publish(ctx, starts_draft([%{"type" => "schedule", "settings" => %{"cron" => "0 2 * * *"}}]))

    assert [%{id: id, removed_at: nil}, %{id: gone_id, removed_at: %DateTime{}}] =
             builder_rows(ctx)

    assert id == main.id and gone_id == later.id
    assert [%{id: ^id}] = MishkaAutomation.list_triggers!(ctx.workflow.id, opts(ctx))

    publish(
      ctx,
      starts_draft([
        %{"type" => "schedule", "settings" => %{"cron" => "0 2 * * *"}},
        %{"type" => "webhook", "key" => "paid", "group" => "later"}
      ])
    )

    assert [%{removed_at: nil}, %{id: ^gone_id, removed_at: nil}] = builder_rows(ctx)
  end

  test "renaming or moving a start's group keeps its row and its webhook secret", ctx do
    hook = %{"type" => "webhook", "key" => "paid", "group" => "later"}
    publish(ctx, starts_draft([%{"type" => "webhook"}, hook]))
    [main, later] = builder_rows(ctx)
    assert is_binary(main.secret) and is_binary(later.secret)

    moved =
      starts_draft([%{"type" => "webhook"}, %{hook | "group" => "after"}], "renamed", "after")

    publish(ctx, moved)

    assert [%{id: main_id, secret: main_secret}, %{id: later_id, secret: later_secret}] =
             builder_rows(ctx)

    assert {main_id, main_secret} == {main.id, main.secret}
    assert {later_id, later_secret} == {later.id, later.secret}
  end

  test "a trigger is added, edited, switched, removed and brought back", ctx do
    {:ok, trigger} =
      add(ctx, %{type: "event", settings: %{"event" => "cms_core:media:after_create"}})

    assert unmarked(trigger.title) == "Media: after create (one action)"
    assert is_nil(trigger.next_at)

    {:ok, edited} =
      MishkaAutomation.edit_trigger(
        trigger,
        %{
          settings: %{"event" => "blog:comment:after_create", "only_when" => ~s(language is "en")}
        },
        opts(ctx)
      )

    assert unmarked(edited.settings["only_when"]) == ~s(language is "en")

    {:ok, removed} = MishkaAutomation.remove_trigger(edited, opts(ctx))
    assert [_builder] = MishkaAutomation.list_triggers!(ctx.workflow.id, opts(ctx))

    {:ok, _back} = MishkaAutomation.bring_back_trigger(removed, opts(ctx))
    assert length(MishkaAutomation.list_triggers!(ctx.workflow.id, opts(ctx))) == 2

    assert [{:only_when, _}] =
             messages(
               MishkaAutomation.edit_trigger(
                 edited,
                 %{settings: %{"event" => "a:b", "only_when" => "language = en"}},
                 opts(ctx)
               )
             )
  end

  test "a cron line with four fields is refused with the issue's sentence", ctx do
    assert [{:cron, message}] =
             messages(add(ctx, %{type: "schedule", settings: %{"cron" => "0 2 * *"}}))

    assert message =~ "A cron line has five fields."
  end

  test "a type that is not installed is refused", ctx do
    assert [{:type, message}] = messages(add(ctx, %{type: "chat", settings: %{"channel" => "x"}}))
    assert message =~ "not installed"
  end

  test "a webhook gets a sealed secret, handed back once and never read back whole", ctx do
    {:ok, trigger} = add(ctx, %{type: "webhook", settings: %{"verify" => "hmac_sha256"}})

    secret = trigger.__metadata__.secret
    assert byte_size(secret) > 30
    assert trigger.secret_hint == Secret.hint(secret)
    assert Secret.open(trigger.secret) == secret
    refute trigger.secret == secret

    reread = Ash.get!(Trigger, trigger.id, opts(ctx))
    refute Map.has_key?(reread.__metadata__, :secret)
    refute inspect(reread) =~ secret
  end

  test "while the site says webhooks are signed, a person cannot pick Nothing", ctx do
    assert [{:verify, _}] =
             messages(add(ctx, %{type: "webhook", settings: %{"verify" => "none"}}))

    Settings.put(Defaults.key("signed"), false, site_id: ctx.site.id)
    assert {:ok, _trigger} = add(ctx, %{type: "webhook", settings: %{"verify" => "none"}})
  end

  test "the builder's webhook Verify reads in the Triggers page's words, Nothing only when allowed",
       ctx do
    verify = fn settings ->
      %{settings_module: MishkaAutomation.Workflow.Trigger.Webhook, site_id: ctx.site.id}
      |> Map.put(:settings, settings)
      |> MishkaAutomation.Builder.Typed.setup_keys()
      |> Enum.find(&(&1[:name] == :verify))
    end

    signed = verify.(%{"verify" => "hmac_sha256"})
    assert signed[:type] == :select
    assert Enum.map(signed[:options], &elem(&1, 1)) == ["hmac_sha256", "address"]
    assert {"A signature in a header (recommended)", "hmac_sha256"} in signed[:options]

    kept = verify.(%{"verify" => "none"})
    assert List.keyfind(kept[:options], "none", 1), "a stored Nothing is not dropped unseen"

    Settings.put(Defaults.key("signed"), false, site_id: ctx.site.id)

    assert Enum.map(verify.(%{}) |> Keyword.fetch!(:options), &elem(&1, 1)) ==
             ["hmac_sha256", "address", "none"]

    assert verify.(%{})[:options] ==
             MishkaAutomation.Triggers.TriggerForm.verify_options(%{defaults: %{signed: false}})
  end

  test "a schedule says its time in words: the small hours are the night" do
    title = &MishkaAutomation.TriggerType.Schedule.title(%{"cron" => &1})

    assert unmarked(title.("0 2 * * *")) == "Every night at 02:00"
    assert unmarked(title.("0 6 * * *")) == "Every day at 06:00"
    assert unmarked(title.("*/5 * * * *")) == "Every 5 minutes"
  end

  test "a new schedule takes the site's missed-time rule", ctx do
    Settings.put(Defaults.key("missed"), "skip", site_id: ctx.site.id)
    {:ok, trigger} = add(ctx, %{type: "schedule", settings: %{"cron" => "*/15 * * * *"}})
    assert unmarked(trigger.settings["missed"]) == "skip"
    assert unmarked(trigger.title) == "Every 15 minutes"
  end

  test "a viewer of the project reads the triggers but may not add one", ctx do
    viewer =
      create_user_with_permissions!(["admin:dashboard:automation:workflow"], site_id: ctx.site.id)

    MishkaAutomation.add_member!(%{project_id: ctx.project.id, user_id: viewer.id, role: :viewer},
      actor: ctx.admin,
      tenant: ctx.site.id
    )

    assert [_row] =
             MishkaAutomation.list_triggers!(ctx.workflow.id, actor: viewer, tenant: ctx.site.id)

    assert {:error, %Ash.Error.Forbidden{}} =
             MishkaAutomation.add_trigger(
               %{workflow_id: ctx.workflow.id, type: "signal", settings: %{"name" => "x"}},
               actor: viewer,
               tenant: ctx.site.id
             )
  end

  test "another site's admin sees none of them", ctx do
    other = create_site!()
    stranger = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

    assert {:ok, []} =
             MishkaAutomation.list_triggers(ctx.workflow.id, actor: stranger, tenant: other.id)
  end

  test "the workflows by their main trigger are counted per kind in one read", ctx do
    live_workflow(%{"type" => "schedule", "settings" => %{"cron" => "0 3 * * *"}},
      site: ctx.site,
      admin: ctx.admin
    )

    live_workflow(%{"type" => "manual"}, site: ctx.site, admin: ctx.admin)
    {:ok, _added} = add(ctx, %{type: "webhook", settings: %{}})

    publish(
      ctx,
      starts_draft([
        %{"type" => "schedule", "settings" => %{"cron" => "0 2 * * *"}},
        %{"type" => "webhook", "key" => "paid", "group" => "later"}
      ])
    )

    {counts, queries} =
      queries(fn -> SettingsPart.kind_counts(ctx.site.id, ~w(manual schedule webhook event)) end)

    assert counts == %{"manual" => 1, "schedule" => 2, "webhook" => 0, "event" => 0}
    assert queries == ["mishka_automation_triggers"]

    other = create_site!()
    live_workflow(%{"type" => "manual"}, site: other)

    assert SettingsPart.kind_counts(nil, ~w(manual schedule)) == %{"manual" => 2, "schedule" => 2}
  end
end
