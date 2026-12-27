# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.NoticeSettingsTest do
  @moduledoc """
  Every notice Automation sends is a switch on the CMS's Settings page
  (`MishkaAutomation.Hooks.NoticeSettings`): on the Automation tab, under Notifications, with words,
  a site's admin may turn it off for the site, and each person who can get it may turn it off for
  themselves.
  A notice turned off for the site is not sent.
  """
  # The settings definitions and the engine's step types are every test's.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaCmsCore.Notify
  alias MishkaCmsCore.Notify.Notification
  alias MishkaCmsCore.Runtime.States.SettingsState
  alias MishkaCmsCore.Settings

  @types ~w(automation:run:failed automation:run:held automation:starts:turned_away
            automation:starts:too_old automation:starts:needs automation:version:live automation:evals:night
            automation:card:new
            automation:card:reminder automation:card:given automation:level:answered
            automation:budget:held automation:budget:near
            automation:provider:capped automation:model:unsafe
            automation:hub:key_ending automation:hub:open_made automation:tool:changed
            automation:knowledge:share_answered)

  setup :automation_site

  # Loading the definitions also puts every default in the node's cache as All sites' value.
  setup do
    snapshot = SettingsState.snapshot()
    on_exit(fn -> SettingsState.restore(snapshot) end)
    Settings.load_definitions()
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.WorkSteps)
    MishkaAutomation.Test.Work.reset()
  end

  defp told(ctx, type) do
    Notification
    |> Ash.Query.filter(user_id == ^ctx.admin.id and type == ^type)
    |> Ash.read!(authorize?: false, tenant: ctx.site.id)
  end

  defp workflow!(ctx, step) do
    draft = %{
      "meta" => %{"name" => "Switches"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [Map.put(step, "group", "main")]
    }

    published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
  end

  test "each notice is a switch with words on the Automation tab, for the site and for a person" do
    for type <- @types do
      assert %{
               type: :boolean,
               default: true,
               scope: :both,
               category: "automation",
               group: "Notifications",
               label: label,
               description: description
             } = Settings.definition(Notify.setting_key(type)),
             type

      assert is_binary(label) and label != "" and is_binary(description) and description != ""

      assert %{scope: :user, category: "preferences", label: own} =
               Settings.definition(Notify.user_setting_key(type)),
             type

      assert is_binary(own) and own != ""
    end
  end

  test "a site's admin sees the switches and may turn them off; a person without the area may not",
       ctx do
    admin =
      create_user_with_permissions!(["admin:dashboard:automation:settings"], site_id: ctx.site.id)

    stranger = create_user_with_permissions!(["admin:dashboard:blog"], site_id: ctx.site.id)

    for type <- @types do
      definition = Settings.definition(Notify.setting_key(type))
      assert Settings.writable?(definition, admin), type
      refute Settings.writable?(definition, stranger), type
    end
  end

  describe "a person's own switches" do
    # What a card may ask of anybody, what those it asked are told of its workflow, and a chat
    # account that was linked to anybody.
    @everybody ~w(automation:card:given automation:card:new automation:card:reminder
                  automation:channel:linked automation:version:live)

    # The notices whose own switch Preferences shows somebody of the site with `permissions`, by the
    # rule the page asks.
    defp own(ctx, permissions) do
      user = create_user_with_permissions!(permissions, site_id: ctx.site.id)

      for type <- types(),
          Settings.writable?(Settings.definition(Notify.user_setting_key(type)), user),
          do: type
    end

    defp types do
      for %{key: key, scope: :both} <- MishkaAutomation.Hooks.NoticeSettings.definitions(),
          do: key |> String.replace_prefix(Notify.setting_key(""), "") |> String.replace(".", ":")
    end

    test "are the ones anybody may get, for an admin of the Blog alone", ctx do
      assert Enum.sort(own(ctx, ["admin:dashboard:blog:post"])) == @everybody
    end

    test "are of workflows and none of another part, for somebody who works on workflows", ctx do
      seen = own(ctx, ["admin:dashboard:automation:workflow"])

      for type <- ~w(automation:run:failed automation:budget:near) ++ @everybody,
          do: assert(type in seen, type)

      for type <- ~w(automation:bot:capped automation:bot:answered automation:bot:person
                     automation:bot:slow automation:hub:key_ending
                     automation:hub:open_made automation:model:unsafe automation:tool:changed
                     automation:knowledge:share_answered automation:knowledge:kept),
          do: refute(type in seen, type)
    end

    test "are each part's own for those who hold it", ctx do
      for {permission, type} <- [
            {"admin:dashboard:automation:bots", "automation:bot:answered"},
            {"admin:dashboard:automation:bots:write", "automation:bot:capped"},
            {"admin:dashboard:automation:hub", "automation:hub:key_ending"},
            {"admin:dashboard:automation:hub:keys", "automation:hub:key_ending"},
            {"admin:dashboard:automation:knowledge", "automation:knowledge:share_answered"},
            {"admin:dashboard:automation:knowledge:write", "automation:knowledge:kept"},
            {"admin:dashboard:automation:hub:manage", "automation:tool:changed"},
            {"admin:dashboard:automation:settings", "automation:model:unsafe"},
            {"admin:dashboard:automation:knowledge:write", "automation:knowledge:share_answered"}
          ],
          do: assert(type in own(ctx, [permission]), type)
    end

    test "are every one for somebody who holds all of Automation", ctx do
      assert [_one | _more] = types()
      assert own(ctx, ["admin:dashboard:automation:*"]) == types()
    end
  end

  test "a failed run's notice turned off for the site tells the owner nothing", ctx do
    Settings.put(Notify.setting_key("automation:run:failed"), false, site_id: ctx.site.id)

    workflow =
      workflow!(ctx, %{
        "id" => "a",
        "type" => "test.work",
        "name" => "Work",
        "retry" => %{"max_attempts" => 1}
      })

    run = start_run!(%{workflow_id: workflow.id, input: %{"fail_steps" => ["a"]}}, opts(ctx))
    drain()

    assert MishkaAutomation.get_run!(run.id, opts(ctx)).state == :failed
    assert told(ctx, "automation:run:failed") == []
  end

  test "a new card's notice turned off for the site tells nobody, and on again it does", ctx do
    ask = %{
      "id" => "ask",
      "type" => "approval",
      "name" => "Ask",
      "settings" => %{"prompt" => "Go?", "answered_by" => ["user:" <> ctx.admin.id]}
    }

    workflow = workflow!(ctx, ask)
    Settings.put(Notify.setting_key("automation:card:new"), false, site_id: ctx.site.id)
    start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()

    assert told(ctx, "automation:card:new") == []

    Settings.put(Notify.setting_key("automation:card:new"), true, site_id: ctx.site.id)
    start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()

    assert [_one] = told(ctx, "automation:card:new")
  end
end
