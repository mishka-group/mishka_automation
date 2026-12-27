# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.DescribeImagesTest do
  @moduledoc """
  "Describe new images" (#34) as a site uses it: made from the gallery with its answers, published
  and run by the real engine. An image uploaded without a description starts it, a model that reads
  pictures is shown the site's file, a person sees the picture beside the alt text, and only their
  yes saves it with the image.
  """
  # The models are the node's.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  import MishkaAutomation.Test.{Pictures, Ready}
  import MishkaAutomation.Test.UrlToDraft, only: [answer!: 3, card!: 2]

  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.{Tools, Wait}
  alias MishkaAutomation.Triggers.{Events, OnlyWhen}
  alias MishkaAutomationWeb.Workflow.LevelNote
  alias MishkaCmsCore.Runtime.Media

  @approved %{"answer" => "approved"}

  setup do
    site = create_site!()

    admin =
      create_user_with_permissions!(
        ["admin:dashboard:automation:*", "admin:dashboard:runtime:media"],
        site_id: site.id
      )

    %{
      site: site,
      admin: admin,
      project: create_project!(actor: admin, tenant: site.id),
      image: picture_file!(site)
    }
    |> Map.merge(seeing!(site, admin))
  end

  defp decisions(ctx, run) do
    Wait
    |> Ash.Query.filter(run_id == ^run.id and kind == :decision)
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.read!(actor: ctx.admin, tenant: ctx.site.id)
  end

  defp kept(ctx), do: Ash.get!(Media, ctx.image.id, authorize?: false, tenant: ctx.site.id)

  test "the alt text is saved once its person said yes on a card that shows the picture", ctx do
    answers!(ctx, %{"text" => "A blue mug on a table."})
    run = run!(ctx, made!(ctx, "describe_images", %{}, 4), Events.fields(ctx.image))
    assert run.state == :waiting

    card = card!(ctx, run)
    assert card.title == ctx.image.name
    assert card.decision["body"] == "A blue mug on a table."
    assert card.decision["picture"] == ctx.image.relative_path
    assert kept(ctx).description in [nil, ""]

    assert {[_picture], text} = shown(ctx)
    assert text =~ ~r/<<<name-[0-9a-f]{24}\n#{ctx.image.name}\nname-/

    assert answer!(ctx, run, @approved).state == :succeeded
    assert kept(ctx).description == "A blue mug on a table."
  end

  test "as it is made, one picture asks once, though the tool that saves asks first", ctx do
    tool = Tools.of("runtime:media:update", ctx.site.id)
    {:ok, _policy} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, tool, :ask)
    workflow = made!(ctx, "describe_images", %{}, :as_made)
    assert {workflow.level, workflow.draft["limits"]["level"]} == {2, 2}

    answers!(ctx, %{"text" => "A blue mug on a table."})
    run = run!(ctx, workflow, Events.fields(ctx.image))
    assert answer!(ctx, run, @approved).state == :succeeded
    assert kept(ctx).description == "A blue mug on a table."
    assert [%{purpose: :step}] = decisions(ctx, run)
  end

  test "at level 1 as many steps ask as its page says, and nothing is saved on the way", ctx do
    answers!(ctx, %{"text" => "A blue mug on a table."})
    workflow = made!(ctx, "describe_images", %{}, 1)
    assert LevelNote.asking(workflow) == 2
    run = run!(ctx, workflow, Events.fields(ctx.image))
    run = answer!(ctx, run, @approved)
    assert run.state == :waiting
    assert [%{step_id: "describe"}, %{step_id: "approve"}] = decisions(ctx, run)
    assert kept(ctx).description in [nil, ""]

    assert answer!(ctx, run, @approved).state == :succeeded
    assert [_describe, _approve] = decisions(ctx, run)
    assert kept(ctx).description == "A blue mug on a table."
  end

  test "a change asked for is written again from the picture, and a no saves nothing", ctx do
    answers!(ctx, %{"text" => "A mug."})
    run = run!(ctx, made!(ctx, "describe_images", %{}, 4), Events.fields(ctx.image))
    shown(ctx)

    answers!(ctx, %{"text" => "A blue mug."})
    asked = %{"answer" => "changes", "back_to" => "describe", "note" => "Name its color."}
    run = answer!(ctx, run, asked)
    assert {[_picture], text} = shown(ctx)
    assert text =~ "Name its color."
    assert text =~ "text: A mug."
    assert card!(ctx, run).decision["body"] == "A blue mug."

    answer!(ctx, run, %{"answer" => "rejected", "note" => "I write it myself."})
    assert kept(ctx).description in [nil, ""]
  end

  test "a refusal is said on the run and asks nobody", ctx do
    refuses!(ctx)
    run = run!(ctx, made!(ctx, "describe_images"), Events.fields(ctx.image))
    assert run.state == :succeeded
    assert card!(ctx, run) == nil
    assert line(run, "say_nothing") =~ "The image was not described:"
  end

  test "only a new image nobody described starts it", ctx do
    workflow = made!(ctx, "describe_images")

    assert [%{"settings" => %{"event" => "cms_core:media:any_create", "only_when" => only_when}}] =
             workflow.draft["triggers"]

    image = Events.fields(ctx.image)
    assert OnlyWhen.holds?(only_when, image)
    refute OnlyWhen.holds?(only_when, %{image | "description" => "A blue mug."})
    refute OnlyWhen.holds?(only_when, %{image | "type" => "documents"})
  end
end
