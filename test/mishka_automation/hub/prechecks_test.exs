# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.PrechecksTest do
  @moduledoc """
  A call the action certainly refuses is refused before anybody is asked (`"agent:prechecks"`,
  `MishkaCmsCore.Agent.Prechecks`): an Ask first tool's call opens no decision card when the
  action's own precheck says no, and its sentence is the answer. A call the precheck lets through
  still asks first.
  """
  # The rules and prechecks are plugins on global events, and the built catalogue is the node's.
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubToolCase

  alias MishkaAutomation.{HubCall, Wait}
  alias MishkaCmsCore.Runtime.States.SettingsState
  alias MishkaCmsCore.Settings

  @moduletag :capture_log
  @secret_key "mailer.resend.api_key"

  setup do
    snapshot = SettingsState.snapshot()
    on_exit(fn -> SettingsState.restore(snapshot) end)
    Settings.load_definitions()

    people = people!(["admin:dashboard:*"])

    Map.merge(people, %{
      admin_hub: caller(people.admin, people.site.id, group: "all", read_only: false),
      master_hub: caller(people.master, people.site.id, group: "all", read_only: false)
    })
  end

  defp cards(ctx), do: Wait |> Ash.read!(authorize?: false, tenant: ctx.site.id) |> length()

  defp refused_by_check(answer) do
    assert {:refused, {:check, sentence}} = answer
    sentence
  end

  test "a settings save that sets a secret is refused by its key, and nobody is asked", ctx do
    for hub <- [ctx.admin_hub, ctx.master_hub] do
      sentence =
        hub
        |> call_tool("runtime:site_setting:put", %{
          "input" => %{"values" => %{@secret_key => "re_never", "site.title" => "Ours"}}
        })
        |> refused_by_check()

      assert sentence =~ @secret_key and sentence =~ "a person"
    end

    assert cards(ctx) == 0

    assert [%{outcome: :refused, reason: "check"} | _rest] =
             Ash.read!(HubCall, authorize?: false, tenant: ctx.site.id)
  end

  test "a settings save of no secret still asks first", ctx do
    assert {:asked, %{status: "waiting"}} =
             call_tool(ctx.admin_hub, "runtime:site_setting:put", %{
               "input" => %{"values" => %{"site.title" => "Ours"}}
             })

    assert cards(ctx) == 1
  end

  test "a download from a private address is refused with the download's own sentence, a public one still asks",
       ctx do
    for url <- ["https://127.0.0.1/logo.png", "https://10.1.2.3/logo.png"] do
      ctx.admin_hub
      |> call_tool("runtime:media:upload_from_url", %{"input" => %{"url" => url}})
      |> refused_by_check()
    end

    assert cards(ctx) == 0

    assert {:asked, _waiting} =
             call_tool(ctx.admin_hub, "runtime:media:upload_from_url", %{
               "input" => %{"url" => "https://93.184.215.14/logo.png"}
             })

    assert cards(ctx) == 1
  end
end
