# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.Page.KeptTest do
  @moduledoc """
  What a person typed in a template's questions (#34) is kept for them and that template alone,
  one change over another, until it is dropped; a text too large to hold is not kept.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Template.Page.Kept

  setup do
    %{person: Ash.UUID.generate(), other: Ash.UUID.generate()}
  end

  test "each change goes over what was kept, for one person and one template", ctx do
    Kept.put(ctx.person, "watch_site", %{answers: %{"address" => "https://a"}, meta: %{}})

    Kept.put(ctx.person, "watch_site", %{
      answers: %{"approver" => "role:editor"},
      meta: %{"name" => "Mine"}
    })

    assert Kept.get(ctx.person, "watch_site") == %{
             answers: %{"address" => "https://a", "approver" => "role:editor"},
             meta: %{"name" => "Mine"}
           }

    assert Kept.get(ctx.person, "daily_digest") == Kept.nothing()
    assert Kept.get(ctx.other, "watch_site") == Kept.nothing()

    Kept.drop(ctx.person, "watch_site")
    assert Kept.get(ctx.person, "watch_site") == Kept.nothing()
  end

  test "a text too large to hold leaves what was kept", ctx do
    Kept.put(ctx.person, "watch_site", %{answers: %{"address" => "https://a"}, meta: %{}})
    large = String.duplicate("a", 200_000)
    Kept.put(ctx.person, "watch_site", %{answers: %{"address" => large}, meta: %{}})

    assert Kept.get(ctx.person, "watch_site").answers == %{"address" => "https://a"}
  end
end
