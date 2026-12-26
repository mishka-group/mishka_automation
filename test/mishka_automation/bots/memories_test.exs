# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.MemoriesTest do
  @moduledoc """
  The memories a bot is kept to (#59): its searches look in those alone, whatever the model names, and only a memory
  shared with its own site can be one.
  """

  # The job queue and the stand-in provider are the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.BotDesk
  import MishkaAutomation.Test.Knowledge, only: [memory!: 2, note!: 2, index!: 1]

  alias MishkaAutomation.Scope
  alias MishkaAutomation.Test.AI
  alias MishkaAutomationWeb.Routes

  setup [:site, :desk]

  setup ctx do
    memory = memory!(ctx.site, name: "Shop", kind: :shared, actor: ctx.admin)

    note =
      note!(memory,
        title: "Shop refunds",
        text: "A refund of the shop is a voucher.",
        actor: ctx.admin
      )

    index!(ctx.site)
    %{memory: memory, shop: Routes.knowledge_note_path(note.id)}
  end

  # What the model was told its search found.
  defp found(ctx, input) do
    AI.expect_call(ctx.stand_in, {:tool_call, "knowledge-search", %{"input" => input}})
    answers(ctx, "Here.")
    drain()
    assert_received {:ai_stand_in, _port, %{body: _asked}}
    assert_received {:ai_stand_in, _port, %{body: body}}
    inspect(body, limit: :infinity, printable_limit: :infinity)
  end

  test "are all that is shared with the site until one is picked, then only that", ctx do
    bot = bot!(ctx)
    say!(bot, ctx.admin)
    both = found(ctx, %{"query" => "refund"})
    assert both =~ ctx.address
    assert both =~ ctx.shop

    MishkaAutomation.edit_bot!(bot, %{memories: [ctx.memory.id]}, opts(ctx))
    say!(bot, ctx.admin)
    one = found(ctx, %{"query" => "refund"})
    assert one =~ ctx.shop
    refute one =~ ctx.address
  end

  test "hold when the model names another", ctx do
    bot = bot!(ctx, %{memories: [ctx.memory.id]})
    {:ok, site_memory} = MishkaAutomation.Knowledge.site_memory(ctx.site.id)
    say!(bot, ctx.admin)
    told = found(ctx, %{"query" => "refund", "memory_ids" => [site_memory.id]})
    refute told =~ ctx.address
    refute told =~ ctx.shop
  end

  test "are never a project's, a person's or another site's", ctx do
    project = create_project!(opts(ctx) ++ [name: "Shop"])

    of_project =
      memory!(ctx.site, name: "Team", kind: :project, project_id: project.id, actor: ctx.admin)

    other = site(%{})
    elsewhere = memory!(other.site, name: "Far", kind: :shared, actor: other.admin)
    bot = bot!(ctx)

    for memory <- [of_project, elsewhere] do
      assert {:error, %{errors: [%{field: :memories, message: message}]}} =
               Scope.update(bot, :edit, %{memories: [memory.id]}, ctx.admin)

      assert message =~ "shared with the whole site"
    end
  end
end
