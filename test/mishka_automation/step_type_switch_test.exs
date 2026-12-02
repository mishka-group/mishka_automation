# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypeSwitchTest do
  @moduledoc """
  A site turns a step type off with a reason (#63): its builder library no longer offers it, a new
  version that holds it is refused, its live versions keep running, and the other sites are not
  touched. Turning it on again lets it be published, and keeps who turned it off and why.
  """
  use MishkaAutomation.DataCase, async: true

  alias MishkaAutomation.Resources.Changes.StepTypeSwitched
  alias MishkaAutomation.{StepTypes, StepTypeSwitch}
  alias MishkaAutomationWeb.Builder.Library

  setup do
    site = create_site!()
    other = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Ops"}, actor: admin, tenant: site.id)
    %{site: site, other: other, admin: admin, project: project}
  end

  defp opts(ctx), do: [actor: ctx.admin, tenant: ctx.site.id]

  defp draft(name) do
    %{
      "meta" => %{"name" => name},
      "trigger" => %{"type" => "manual"},
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "wait",
          "group" => "main",
          "type" => "delay",
          "name" => "Wait a bit",
          "settings" => %{"seconds" => 1}
        }
      ]
    }
  end

  defp workflow!(ctx, name \\ "Ops"),
    do:
      MishkaAutomation.create_workflow!(
        %{project_id: ctx.project.id, draft: draft(name)},
        opts(ctx)
      )

  test "off on one site: hidden from its library, a new version refused, a live one kept", ctx do
    live = ctx |> workflow!("Live one") |> MishkaAutomation.publish_workflow!(opts(ctx))
    fresh = workflow!(ctx, "Fresh one")
    ref = :telemetry_test.attach_event_handlers(self(), [StepTypeSwitched.event()])

    switch = MishkaAutomation.turn_step_type_off!("delay", "No waiting here", opts(ctx))

    assert %StepTypeSwitch{off: true, reason: "No waiting here"} = switch
    assert switch.off_by_id == ctx.admin.id
    assert_receive {_event, ^ref, _measurements, %{key: "delay", off: true}}

    assert MapSet.equal?(StepTypes.off_keys(ctx.site.id), MapSet.new(["delay"]))
    assert MapSet.size(StepTypes.off_keys(ctx.other.id)) == 0
    refute "delay" in keys(StepTypes.usable(ctx.site.id))
    assert "delay" in keys(StepTypes.usable(ctx.other.id))
    assert "delay" in keys(StepTypes.all())

    refute "delay" in library(%{site_id: ctx.site.id})
    refute "delay" in library(%{site_id: nil, id: fresh.id})
    assert "delay" in library(%{site_id: ctx.other.id})

    assert {:error, error} = MishkaAutomation.publish_workflow(fresh, opts(ctx))
    assert Exception.message(error) =~ ~s(Step Wait a bit: "delay" is turned off on this site.)

    assert MishkaAutomation.get_workflow!(fresh.id, opts(ctx)).live_version_id == nil
    assert MishkaAutomation.get_workflow!(live.id, opts(ctx)).live_version_id

    assert {:ok, _run} = MishkaAutomation.start_run(%{workflow_id: live.id}, opts(ctx))
  end

  test "on again: published, and who turned it off and why are kept", ctx do
    fresh = workflow!(ctx)
    MishkaAutomation.turn_step_type_off!("delay", "For a while", opts(ctx))

    on = MishkaAutomation.turn_step_type_on!("delay", opts(ctx))

    assert %StepTypeSwitch{off: false, reason: "For a while"} = on
    assert on.off_by_id == ctx.admin.id
    assert MapSet.size(StepTypes.off_keys(ctx.site.id)) == 0
    assert {:ok, published} = MishkaAutomation.publish_workflow(fresh, opts(ctx))
    assert published.live_version_id
  end

  test "a reason is needed, and a site user turns off only on their own site", ctx do
    assert {:error, error} = MishkaAutomation.turn_step_type_off("delay", " ", opts(ctx))
    assert Exception.message(error) =~ "reason"

    assert {:error, %Ash.Error.Forbidden{}} =
             MishkaAutomation.turn_step_type_off("delay", "Not yours",
               actor: ctx.admin,
               tenant: ctx.other.id
             )

    viewer =
      create_user_with_permissions!(["admin:dashboard:automation:workflow"],
        site_id: ctx.site.id
      )

    assert {:error, %Ash.Error.Forbidden{}} =
             MishkaAutomation.turn_step_type_off("delay", "No area",
               actor: viewer,
               tenant: ctx.site.id
             )

    assert MapSet.size(StepTypes.off_keys(ctx.other.id)) == 0
    assert MapSet.size(StepTypes.off_keys(ctx.site.id)) == 0
  end

  defp keys(modules), do: Enum.map(modules, & &1.__step_type__().key)
  defp library(ctx), do: ctx |> Library.steps() |> Enum.map(& &1[:type])
end
