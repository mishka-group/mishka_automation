# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.WakeServerStopTest do
  @moduledoc """
  A server that is killed while a bot is awake (#58): the queues are real, and the engine's own rules
  (ADR 0084, 0085) are what decides. The item ends once, of one wake.
  """
  use MishkaAutomation.Test.RealQueues, async: false

  import MishkaAutomation.Test.BotDesk, only: [now: 1]
  import MishkaCmsCore.Test.Factory, only: [create_user_with_permissions!: 2]

  require Ash.Query

  alias MishkaAutomation.Bots.Body
  alias MishkaAutomation.{Provision, Repo, Run, Topics}
  alias MishkaAutomation.Test.AI
  alias MishkaCmsCore.Install.Extensions

  @moduletag :capture_log

  setup ctx do
    u = System.unique_integer([:positive])

    owner =
      create_user_with_permissions!(["*"],
        site_id: ctx.site.id,
        email: "desk#{System.os_time(:microsecond)}#{u}@example.com"
      )

    Provision.install(ctx.site.id, owner)
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
    stand_in = AI.stand_in!()
    AI.provider!(stand_in, actor: owner, tenant: ctx.site.id)

    # A bot keeps its account as long as it is there, and the case deletes the site's accounts.
    on_exit(fn ->
      Repo.query!("DELETE FROM mishka_automation_bots WHERE site_id = $1", [
        Ecto.UUID.dump!(ctx.site.id)
      ])
    end)

    %{owner: owner, stand_in: stand_in}
  end

  defp bot!(ctx, params \\ %{}),
    do:
      %{name: "Desk bot", job: "Answers how refunds work.", tools: []}
      |> Map.merge(params)
      |> MishkaAutomation.make_bot!(actor: ctx.owner, tenant: ctx.site.id)

  defp say!(ctx, bot),
    do:
      MishkaAutomation.say_to_bot!(
        %{bot_id: bot.id, text: "How long does a refund take?", kind: :question},
        actor: ctx.owner,
        tenant: ctx.site.id
      )

  defp answers(ctx),
    do:
      AI.expect_call(
        ctx.stand_in,
        {:tool_call, "give_answer", %{"reply" => "Fourteen days.", "notes" => []}}
      )

  defp runs(bot) do
    workflow = Body.of(bot)

    Run
    |> Ash.Query.for_read(:read_any)
    |> Ash.Query.filter(workflow_id == ^workflow.id)
    |> Ash.read!(authorize?: false)
  end

  test "a server killed while the bot is awake: the item ends once, of one wake", ctx do
    [topic] = Topics.bots(ctx.site.id)
    Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, topic)
    bot = bot!(ctx)

    for {moment, n} <- Enum.with_index([5, 25, 45, 65, 85, 105], 1) do
      # One answer for the wake, and one more should a killed call be asked again.
      answers(ctx)
      stand_after!(moment)
      %{id: id} = item = say!(ctx, bot)

      assert_hears(
        message
        when (is_tuple(message) and elem(message, 0) == :stands) or
               (message.event == "item" and message.payload.data.id == id and
                  message.payload.data.state in [:answered, :failed])
      )

      kill_server!()
      start_server!()

      if now(item).state in [:waiting, :taken] do
        assert_hears(
          %Phoenix.Socket.Broadcast{event: "item", payload: %{data: %{id: ^id, state: state}}}
          when state in [:answered, :failed]
        )
      end

      ended = now(item)
      assert ended.state == :answered, "killed at moment #{moment}: #{ended.note}"
      assert length(runs(bot)) == n, "killed at moment #{moment}: a second wake began"
    end
  end
end
