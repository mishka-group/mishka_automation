# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.PictureRecordedTest do
  @moduledoc """
  "Describe new images" on a real model's answer (Claude Haiku 5.5 on Anthropic's API), shown a
  drawing of a blue mug on a table whose name says nothing of it. The answer is recorded;
  `mix mishka_automation.ai.record` asks for it again, one call.
  """
  # A recording run shares one budget of real calls.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.{Pictures, Ready}
  import MishkaAutomation.Test.UrlToDraft, only: [card!: 2]

  alias MishkaAutomation.Test.{AI, AIStandIn}
  alias MishkaAutomation.Triggers.Events

  @fixture "test/fixtures/ai/anthropic/describe_image.json"

  test "the alt text says what the picture shows, in a plain sentence or two" do
    if AI.recording?(), do: AIStandIn.real_budget(0.05)
    site = create_site!()
    may = ["admin:dashboard:automation:*", "admin:dashboard:runtime:media"]
    admin = create_user_with_permissions!(may, site_id: site.id)
    turn = AI.recorded("https://api.anthropic.com", "ANTHROPIC_API_KEY", @fixture)
    key = (AI.recording?() && AI.real_env()["ANTHROPIC_API_KEY"]) || "sk-test-recorded"

    ctx =
      Map.merge(
        %{site: site, admin: admin, project: create_project!(actor: admin, tenant: site.id)},
        seeing!(site, admin, turns: [turn], keys: [key], effort: :low)
      )

    image = %{picture_file!(site) | name: "IMG_2041.png"}
    run = run!(ctx, made!(ctx, "describe_images", %{}, 4), Events.fields(image))

    assert %{"text" => text} = output(run, "describe")
    assert text =~ ~r/blue/i
    assert text =~ ~r/mug|cup/i
    assert text =~ ~r/^\p{Lu}[^<>*\n]+[.!]$/u
    refute text =~ ~r/^(image|picture) of/i
    assert String.length(text) <= 300
    assert card!(ctx, run).decision["body"] == text
  end
end
