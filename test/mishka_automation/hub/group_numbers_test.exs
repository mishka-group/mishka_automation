# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.GroupNumbersTest do
  @moduledoc """
  What each MCP card and row of the hub page draws (#188, `MishkaAutomation.Hub.Numbers.by_group/3`):
  the live keys and sign-ins of each tool group, the people they act as and its calls today. A
  revoked or ended key, another day's call and another site's rows never count, every key asked
  is answered, and it is two queries for any number of groups.
  """
  use MishkaAutomation.Test.Case, async: true

  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Hub.Numbers
  alias MishkaAutomation.HubCall
  alias MishkaCmsCore.Test.Factory

  @now ~U[2026-12-13 10:30:00Z]

  setup do
    site = create_site!()
    other = create_site!()
    :ok = MishkaCmsCore.Install.Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")

    admin =
      Factory.create_user_with_permissions!(
        ["admin:dashboard:automation:hub:manage", "admin:dashboard:automation:hub:keys"],
        site_id: site.id
      )

    %{site: site, other: other, admin: admin}
  end

  defp key!(ctx, group, attrs \\ []) do
    Generator.generate(
      Generator.hub_key([group: group, actor: ctx.admin, tenant: ctx.site.id] ++ attrs)
    )
  end

  defp call!(site, group, at) do
    Ash.Seed.seed!(HubCall, %{
      site_id: site.id,
      group: group,
      tool: "x:y:z",
      outcome: :ok,
      inserted_at: at
    })
  end

  test "each group counts its live keys, the people on them and its calls today", ctx do
    person =
      Factory.create_user_with_permissions!(["admin:dashboard:automation:hub:keys"],
        site_id: ctx.site.id
      )

    key!(ctx, "read")
    key!(ctx, "read", user_id: person.id)
    key!(ctx, "read")
    key!(ctx, "dev")

    for _n <- 1..3, do: call!(ctx.site, "read", ~U[2026-12-13 08:00:00Z])
    call!(ctx.site, "dev", ~U[2026-12-13 09:00:00Z])

    assert {:ok, numbers} = Numbers.by_group(ctx.site.id, ["read", "dev", "content"], @now)
    assert numbers["read"] == %{keys: 3, people: 2, calls: 3}
    assert numbers["dev"] == %{keys: 1, people: 1, calls: 1}
    assert numbers["content"] == %{keys: 0, people: 0, calls: 0}
  end

  test "a revoked key, another day's call and another site's rows never count", ctx do
    revoked = key!(ctx, "read")
    Ash.Seed.update!(revoked, %{revoked_at: ~U[2026-12-12 10:00:00Z]})
    call!(ctx.site, "read", ~U[2026-12-12 23:59:00Z])
    call!(ctx.other, "read", ~U[2026-12-13 08:00:00Z])

    assert {:ok, %{"read" => %{keys: 0, people: 0, calls: 0}}} =
             Numbers.by_group(ctx.site.id, ["read"], @now)
  end

  test "it is two queries for one group or many; none, and no invented zeros, on All sites or with no group",
       ctx do
    {{:ok, _one}, one} = queries(fn -> Numbers.by_group(ctx.site.id, ["read"], @now) end)

    {{:ok, _many}, many} =
      queries(fn -> Numbers.by_group(ctx.site.id, ~w(read dev content all account), @now) end)

    assert length(one) == 2 and length(many) == 2

    assert {{:ok, nothing}, []} = queries(fn -> Numbers.by_group(nil, ["read"], @now) end)
    assert nothing == %{}

    assert {{:ok, %{}}, []} = queries(fn -> Numbers.by_group(ctx.site.id, [], @now) end)
  end
end
