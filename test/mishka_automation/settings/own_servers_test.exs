# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.OwnServersTest do
  @moduledoc """
  A site with more than one server of its own (`MishkaAutomation.Settings.ProviderKeys`,
  `MishkaAutomation.Settings.Providers.remove/2`): each has a name and an address of its page of its
  own, Knowledge and a job mean the one that was picked although both serve a model of one id, and one
  that nothing uses is removed again with its usage kept. As a site admin and as a master, on one site only.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Spend, only: [usage!: 2]
  import MishkaAutomation.Test.Knowledge, only: [voice_model!: 3]

  alias MishkaAutomation.AI.{Models, OnProvider}
  alias MishkaAutomation.{Connection, Model, Usage}
  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Settings.{ProviderKeys, Providers}
  alias MishkaAutomation.Spend.Page, as: SpendPage

  @chat "http://localhost:4998/v1"
  @speech "http://localhost:4997/v1"

  setup :automation_site

  setup ctx do
    MishkaAutomation.Test.AI.key_check()
    other = create_site!()
    stranger = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

    # The other site has a server of the same name and model, which nothing here may touch.
    %{provider: theirs} = server!("Speech", @speech, actor: stranger, tenant: other.id)

    actor =
      case ctx[:person] do
        :master -> MishkaCmsCore.Test.Admin.create_admin("master-own-servers@example.com")
        _admin -> ctx.admin
      end

    %{actor: actor, other: other, theirs: theirs}
  end

  # A server and its one model, which a person added by its id: no list names it.
  defp server!(name, address, opts) do
    %{provider: provider} = model_provider!("local", [], [name: name, base_url: address] ++ opts)
    model = [provider_id: provider.id, model_id: "shared-model", added_by_hand?: true]

    made =
      model
      |> Kernel.++(opts)
      |> Generator.model()
      |> Generator.generate()
      |> Generator.conformed()
      |> Generator.safe()

    %{provider: provider, model: made}
  end

  defp save(ctx, typed) do
    typed = Map.merge(%{provider: "local", face: "address", model: "shared-model"}, typed)
    ProviderKeys.save(ctx.actor, ctx.site.id, typed)
  end

  defp slugs(site), do: site.id |> Providers.list() |> Enum.map(& &1.id)

  defp found(ctx, provider), do: Providers.find(ctx.site.id, provider.slug)

  defp workflow!(ctx, name, settings) do
    MishkaAutomation.create_workflow!(
      %{
        name: name,
        project_id: ctx.project.id,
        draft: %{
          "meta" => %{"name" => name},
          "triggers" => [%{"type" => "manual"}],
          "groups" => [%{"key" => "write", "name" => "Write"}],
          "steps" => [
            %{
              "id" => "write",
              "type" => "ai.generate",
              "name" => "Write",
              "group" => "write",
              "settings" => Map.put(settings, "prompt", "Write.")
            }
          ],
          "pipes" => []
        }
      },
      opts(ctx)
    )
  end

  for person <- [:site_admin, :master] do
    describe "as a #{person}" do
      @describetag person: person

      test "a second server is offered and saved under a name of its own", ctx do
        assert {:ok, %{slug: first}} = save(ctx, %{address: @chat})
        assert "local" in Enum.map(Providers.addable(Providers.list(ctx.site.id)), & &1.id)

        assert {:error, [name: sentence]} = save(ctx, %{address: @speech})
        assert unmarked(sentence) == "Give this provider a name."

        assert {:error, [name: sentence]} =
                 save(ctx, %{address: @speech, name: "a model on YOUR server"})

        assert unmarked(sentence) == "A provider or a key of this site has this name."

        assert {:ok, %{slug: second}} =
                 save(ctx, %{address: @speech, name: "localhost:4997", address_key: key()})

        assert slugs(ctx.site) == [first, second]
        assert %{base_url: @chat, keys: []} = Providers.find(ctx.site.id, first)

        assert %{base_url: @speech, connection: "localhost:4997 key"} =
                 Providers.find(ctx.site.id, second)

        assert slugs(ctx.other) == [ctx.theirs.slug]
      end

      test "a server nothing uses is removed; its usage and its key stay", ctx do
        assert {:ok, %{slug: slug, connection_name: name}} =
                 save(ctx, %{address: @chat, address_key: key()})

        %{row: row} = provider = Providers.find(ctx.site.id, slug)

        usage!(ctx.site,
          provider: "local",
          provider_id: row.id,
          model: "shared-model",
          cost: "1.50"
        )

        assert :ok = Providers.remove(ctx.actor, provider)
        assert slugs(ctx.site) == []
        assert Ash.read!(Model, authorize?: false, tenant: ctx.site.id) == []
        assert slugs(ctx.other) == [ctx.theirs.slug]

        assert [%{provider: "local", model: "shared-model", provider_id: kept}] =
                 Ash.read!(Usage, authorize?: false, tenant: ctx.site.id)

        assert kept == row.id

        assert [part] =
                 for(
                   %{kind: :model} = part <-
                     MishkaAutomation.Spend.Budgets.models(ctx.site.id, ctx.admin).parts,
                   do: part
                 )

        assert {part.model, Decimal.to_string(part.cost)} == {"shared-model", "1.50"}

        assert [%{name: connection}] =
                 Ash.read!(Connection, authorize?: false, tenant: ctx.site.id, page: false)

        assert to_string(connection) == name
      end

      test "a server that is used is kept, and the refusal names everything that uses it", ctx do
        %{provider: chat, model: model} = server!("Chat", @chat, opts(ctx))
        %{provider: speech} = server!("Speech", @speech, opts(ctx))

        assert {:ok, 1} =
                 Providers.use_for_job(ctx.actor, ctx.site.id, "default", model.id, nil)

        workflow!(ctx, "Welcome mail", %{"model_id" => model.id})
        workflow!(ctx, "Which is best", %{"candidates" => [%{"model_id" => model.id}]})
        old = workflow!(ctx, "Archived", %{"model_id" => model.id})
        MishkaAutomation.archive_workflow!(old, opts(ctx))

        assert {:error, sentence} = Providers.remove(ctx.actor, found(ctx, chat))
        said = unmarked(sentence)
        assert said =~ ~s(The job "Default" uses a model of this provider.)
        assert said =~ "Steps of 2 workflows name a model of this provider"
        assert said =~ ~s("Welcome mail") and said =~ ~s("Which is best")
        refute said =~ "Archived"

        assert {:error, sentence} =
                 Providers.remove_model(ctx.actor, found(ctx, chat), "shared-model")

        assert unmarked(sentence) =~ "Steps of 2 workflows name this model"

        # The other server serves a model of the same id, and nothing uses it.
        voice_model!(ctx.site, speech, model: "shared-model")
        assert {:error, sentence} = Providers.remove(ctx.actor, found(ctx, speech))
        assert unmarked(sentence) =~ "Knowledge writes voice notes out with \"shared-model\""

        voice_model!(ctx.site, nil, [])
        assert :ok = Providers.remove(ctx.actor, found(ctx, speech))
        assert slugs(ctx.site) == [chat.slug]
        assert slugs(ctx.other) == [ctx.theirs.slug]
      end
    end
  end

  test "Knowledge and a step call the server that was picked", ctx do
    %{model: chat} = server!("Chat", @chat, opts(ctx))
    %{provider: speech} = server!("Speech", @speech, opts(ctx))

    assert {:ok, %{provider: %{base_url: @speech}}} =
             OnProvider.find(ctx.site.id, speech.slug, "shared-model", :transcribes)

    assert {:ok, %{provider: %{base_url: @chat}}} = Models.for_model(ctx.site.id, chat.id)

    labels = ctx.site.id |> Providers.list() |> Providers.job_models() |> Enum.map(&elem(&1, 0))
    assert labels == ["shared-model · Chat", "shared-model · Speech"]
  end

  test "each server counts its own calls, and one that is gone gives its calls to no other",
       ctx do
    %{provider: chat} = server!("Chat", @chat, opts(ctx))
    %{provider: speech} = server!("Speech", @speech, opts(ctx))

    for {provider, cost} <- [{chat, "1.00"}, {chat, "2.00"}, {speech, "5.00"}],
        do:
          usage!(ctx.site,
            provider: "local",
            provider_id: provider.id,
            model: "shared-model",
            cost: cost
          )

    assert numbers(ctx, chat) == {"3.00", 2, %{"shared-model" => 2}}
    assert numbers(ctx, speech) == {"5.00", 1, %{"shared-model" => 1}}

    assert :ok = Providers.remove(ctx.admin, found(ctx, speech))
    assert numbers(ctx, chat) == {"3.00", 2, %{"shared-model" => 2}}
  end

  defp numbers(ctx, provider) do
    own = SpendPage.own(ctx.site.id, provider, ["shared-model"])
    %{spent: spent, calls: calls} = SpendPage.provider(ctx.site.id, own, ctx.admin)

    {Decimal.to_string(spent), calls,
     SpendPage.model_calls(ctx.site.id, own, ["shared-model"], ctx.admin)}
  end

  test "a server named as a kind of provider leaves the page of that kind free", ctx do
    slugs =
      for name <- ["Local", "OpenAI 2", "OpenAI"] do
        [kind: "local", name: name, base_url: @chat]
        |> Kernel.++(opts(ctx))
        |> Generator.model_provider()
        |> Generator.generate()
        |> Map.fetch!(:slug)
      end

    assert slugs == ["local-2", "openai-2", "openai-3"]

    for kind <- ["local", "openai"],
        do: assert(%{row: nil, kind: ^kind} = Providers.find(ctx.site.id, kind))

    # The first row of a hosted kind keeps the address of its kind.
    assert %{provider: %{slug: "openai"}} = model_provider!("openai", [], opts(ctx))
  end

  test "a hosted provider is turned off, not removed", ctx do
    %{provider: hosted} = model_provider!("anthropic", [], opts(ctx))
    assert {:error, :refused} = Providers.remove(ctx.admin, found(ctx, hosted))
    assert {:error, :refused} = Providers.remove(ctx.admin, Providers.find(ctx.site.id, "local"))
    assert slugs(ctx.site) == ["anthropic"]
  end

  test "a person of another site removes none of this one", ctx do
    stranger =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.other.id)

    %{provider: chat} = server!("Chat", @chat, opts(ctx))
    assert {:error, _refused} = Providers.remove(stranger, found(ctx, chat))
    assert slugs(ctx.site) == [chat.slug]
  end

  defp key, do: "lk-test-not-a-real-key-31"
end
