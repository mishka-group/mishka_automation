# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.ProviderInUseTest do
  @moduledoc """
  A model provider, or a model of one, that Knowledge embeds, reranks or writes voice notes out
  with is not removed (#271,
  `MishkaAutomation.Resources.Validations.KnowledgeUnused`): the refusal names the space or the
  reranker, for a site admin and a master, and goes once Knowledge has let it go.
  """

  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge,
    only: [
      on_provider!: 2,
      reranker!: 2,
      reranker!: 3,
      space!: 3,
      voice_model!: 2,
      voice_model!: 3
    ]

  import MishkaCmsCore.Test.Admin, only: [create_admin: 1]

  alias MishkaAutomation.{KnowledgeSpace, Model, ModelProvider}

  @small "text-embedding-3-small"
  @tail "Pick another in Settings, Knowledge, or turn it off there first."

  setup :automation_site

  setup %{site: site, admin: admin} do
    provider = on_provider!(site, actor: admin, kind: "openai", keys: ["sk-test-used"])

    [small, large] =
      for id <- [@small, "text-embedding-3-large"] do
        Model
        |> Ash.Changeset.for_create(
          :add,
          %{provider_id: provider.id, model_id: id, name: id, added_by_hand?: true},
          actor: admin,
          tenant: site.id
        )
        |> Ash.create!()
      end

    on_exit(fn -> reranker!(site, nil) end)

    %{
      provider: provider,
      small: small,
      large: large,
      master: create_admin("master271@example.com")
    }
  end

  defp remove(row, :site, action, ctx),
    do: Ash.destroy(row, action: action, actor: ctx.admin, tenant: ctx.site.id)

  defp remove(%resource{id: id}, :master, action, ctx),
    do:
      resource
      |> Ash.get!(id, action: :master_read, actor: ctx.master)
      |> Ash.destroy(action: action, actor: ctx.master)

  defp said({:error, %{errors: errors}}),
    do: errors |> Enum.map_join(" ", & &1.message) |> unmarked()

  test "one a space embeds with is refused by the space's name", ctx do
    space = space!(ctx.site, "req_llm", model: @small, settings: %{"provider" => "openai"})

    for {who, provider, model} <- [
          {:site, :destroy, :remove},
          {:master, :master_destroy, :master_remove}
        ] do
      assert ctx.provider |> remove(who, provider, ctx) |> said() ==
               ~s(The Knowledge space "#{@small}" embeds with this provider. #{@tail})

      assert ctx.small |> remove(who, model, ctx) |> said() ==
               ~s(The Knowledge space "#{@small}" embeds with this model. #{@tail})
    end

    assert :ok = remove(ctx.large, :site, :remove, ctx)

    space
    |> Ash.Changeset.for_update(:turn_off, %{}, actor: ctx.admin, tenant: ctx.site.id)
    |> Ash.update!()

    assert :ok = remove(ctx.small, :site, :remove, ctx)
    assert :ok = remove(ctx.provider, :site, :destroy, ctx)
    assert Ash.read!(ModelProvider, authorize?: false, tenant: ctx.site.id) == []
  end

  test "one the reranker uses is refused by the reranker's name", ctx do
    reranker!(ctx.site, "req_llm", model: @small, settings: %{"provider" => "openai"})

    assert ctx.provider |> remove(:site, :destroy, ctx) |> said() ==
             ~s(Knowledge's reranker "#{@small}" uses this provider. #{@tail})

    assert ctx.small |> remove(:master, :master_remove, ctx) |> said() ==
             "Knowledge's reranker is this model. #{@tail}"
  end

  test "one voice notes are written out with is refused, until it is turned off", ctx do
    voice_model!(ctx.site, ctx.provider, model: @small)

    assert ctx.provider |> remove(:site, :destroy, ctx) |> said() ==
             ~s(Knowledge writes voice notes out with "#{@small}" of this provider. #{@tail})

    assert ctx.small |> remove(:master, :master_remove, ctx) |> said() ==
             "Knowledge writes voice notes out with this model. #{@tail}"

    voice_model!(ctx.site, nil)
    assert :ok = remove(ctx.small, :site, :remove, ctx)
  end

  test "another site's space with the same provider name does not hold it", ctx do
    other = create_site!()
    stranger = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)
    on_provider!(other, actor: stranger, kind: "openai", keys: ["sk-test-other"])
    space!(other, "req_llm", model: @small, settings: %{"provider" => "openai"})

    assert Ash.count!(KnowledgeSpace, authorize?: false, tenant: other.id) == 1
    assert :ok = remove(ctx.small, :site, :remove, ctx)
  end
end
