# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.ModelsTest do
  @moduledoc """
  A site's model providers, their keys, their models and its jobs (#255): a provider of an
  installed kind, its key a connection of the site, its models, and the model, effort and
  fallback of each job, read in one read by `MishkaAutomation.AI.Models.for_job/3`. The three
  rules of a job refuse with their sentences, a site's admin sees only their site, and a master
  every site. A plugin on `"automation:models"` adds a provider whose models show.
  """
  # Tests register plugins on global events.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Dev.Generator
  import MishkaAutomation.Test.HubLua, only: [caller: 3]

  alias MishkaAutomation.AI.{Models, Provider}
  alias MishkaAutomation.Hub.Call, as: HubDoor
  alias MishkaAutomation.Hub.{Catalog, Tool}
  alias MishkaAutomation.{ModelJob, ModelProvider, Plugins, Scope}
  alias MishkaCmsCore.Install.Extensions

  defmodule Gateway do
    @moduledoc false
    use MishkaAutomation.AI.Provider,
      key: "test_extension.gateway",
      label: "A test gateway",
      summary: "Answers for the tests.",
      wire: :openai_chat,
      needs: :address

    @impl true
    def models(_provider),
      do: [
        %{
          id: "gateway-small",
          name: "Gateway small",
          price_in: nil,
          price_out: nil,
          context: 8_000,
          abilities: Provider.abilities(%{tools: true})
        }
      ]

    @impl true
    def spec(_provider, id), do: Provider.chat_spec(id)

    @impl true
    def abilities(_id), do: %{tools: true}
  end

  defmodule GatewayProviders do
    @moduledoc false
    use MishkaInstaller.Event.Hook, event: "automation:models"

    @impl true
    def call(%{modules: modules} = data), do: {:reply, %{data | modules: modules ++ [Gateway]}}
  end

  defmodule Translate do
    @moduledoc false
    use MishkaAutomation.AI.Job,
      key: "test_extension.translate",
      label: "Translating",
      summary: "turns a post into another language",
      effort: :low,
      differs_from: "writing"

    @impl true
    def picks(models), do: MishkaAutomation.AI.Job.by_price(models, :low)
  end

  defmodule TranslateJobs do
    @moduledoc false
    use MishkaInstaller.Event.Hook, event: "automation:model_jobs"

    @impl true
    def call(%{modules: modules} = data), do: {:reply, %{data | modules: modules ++ [Translate]}}
  end

  setup do
    site = create_site!()

    admin =
      create_user_with_permissions!(["admin:dashboard:automation:settings"], site_id: site.id)

    %{site: site, admin: admin, opts: [actor: admin, tenant: site.id]}
  end

  defp message(%{errors: errors}, field),
    do: Enum.find_value(errors, &(Map.get(&1, :field) == field && unmarked(&1.message)))

  defp key!(ctx, provider, use \\ :everything) do
    connection =
      generate(
        connection(
          kind: "api_key",
          base_url: "https://api.anthropic.com",
          name: "Key #{System.unique_integer([:positive])}",
          actor: ctx.admin,
          tenant: ctx.site.id
        )
      )

    generate(
      model_provider_key(
        provider_id: provider.id,
        connection_id: connection.id,
        use: use,
        actor: ctx.admin,
        tenant: ctx.site.id
      )
    )

    connection
  end

  defp model!(ctx, provider, model_id, conformed? \\ true) do
    model =
      generate(
        model(provider_id: provider.id, model_id: model_id, actor: ctx.admin, tenant: ctx.site.id)
      )

    if conformed?, do: conformed(model), else: model
  end

  defp set(ctx, attrs) do
    ModelJob
    |> Ash.Changeset.for_create(:set, attrs, ctx.opts)
    |> Ash.create()
  end

  defp anthropic!(ctx, attrs \\ []) do
    generate(model_provider(Keyword.merge([actor: ctx.admin, tenant: ctx.site.id], attrs)))
  end

  describe "the plugin point" do
    test "the core's providers and jobs are on their events" do
      assert ~w(anthropic openai google local openai_compatible) --
               Enum.map(Plugins.all(:model_providers), &Plugins.key/1) == []

      assert Enum.map(Plugins.all(:model_jobs), &Plugins.key/1) ==
               ~w(default fast_cheap writing hardest judge assistant what_changed lesson_writer)
    end

    test "a plugin on automation:models adds a provider, and its models show" do
      :ok = plug_in("automation:models", GatewayProviders)

      assert Gateway in MishkaAutomation.plugins(:model_providers)
      assert {:ok, Gateway} = Provider.fetch("test_extension.gateway")

      assert [%{id: "gateway-small", abilities: %{tools: true, thinking: false}}] =
               Gateway.models(%{})
    end

    # The contract's own check runs as the module compiles, inside Code.compile_string/1.
    # credo:disable-for-next-line Jump.CredoChecks.VacuousTest
    test "a provider of a wire Automation does not speak does not compile" do
      assert_raise CompileError, ~r/does not fit MishkaAutomation.AI.Provider/, fn ->
        Code.compile_string("""
        defmodule MishkaAutomation.AI.ModelsTest.Broken do
          use MishkaAutomation.AI.Provider,
            key: "broken", label: "Broken", summary: "Smoke.", wire: :smoke, needs: :key
          def models(_provider), do: []
          def spec(_provider, id), do: id
          def abilities(_id), do: %{}
        end
        """)
      end
    end
  end

  describe "a provider" do
    test "takes its kind's name and wire, a slug, and the limits' defaults", ctx do
      provider = anthropic!(ctx)

      assert provider.name == "Anthropic"
      assert provider.slug == "anthropic"
      assert provider.wire == :anthropic

      assert ModelProvider.limits(provider) |> Map.take(["rpm", "at_cap", "tries"]) ==
               %{"rpm" => 600, "at_cap" => "fallback", "tries" => 2}

      assert anthropic!(ctx).slug == "anthropic-2"
    end

    test "refuses a kind that is not installed, a wire it does not speak and a secret header",
         ctx do
      create =
        &MishkaAutomation.create_model_provider(Map.merge(%{kind: "anthropic"}, &1), ctx.opts)

      assert {:error, error} = create.(%{kind: "nowhere"})
      assert message(error, :kind) == "Choose a kind of provider that is installed."

      assert {:error, error} = create.(%{wire: :openai_chat})
      assert message(error, :wire) == "This provider does not speak that wire."

      for name <- ~w(Authorization x-goog-api-key X-Auth-Token apikey cf-access-client-secret),
          field <- [:headers, :session_header] do
        value = if field == :headers, do: %{name => "x"}, else: name
        assert {:error, error} = create.(%{field => value})

        assert message(error, field) ==
                 "A key never goes in a header here: it is a connection of the site."
      end

      assert {:ok, gateway} =
               create.(%{
                 kind: "openai_compatible",
                 wire: :anthropic,
                 base_url: "https://gateway.example/v1/",
                 headers: %{"X-Region" => "eu", "X-Max-Tokens" => "9"}
               })

      assert gateway.base_url == "https://gateway.example/v1"
      assert gateway.headers == %{"x-region" => "eu", "x-max-tokens" => "9"}
    end

    test "keeps no mark of a default one: a create or an update that sends it is refused", ctx do
      provider =
        generate(model_provider(kind: "anthropic", actor: ctx.admin, tenant: ctx.site.id))

      master = create_user_with_permissions!(["admin:dashboard:*"])

      for actor <- [ctx.admin, master] do
        sent = %{"kind" => "openai", "default?" => true}

        assert {:error, %{errors: [%Ash.Error.Invalid.NoSuchInput{input: "default?"}]}} =
                 Scope.create(ModelProvider, :create, sent, actor, ctx.site.id)

        assert {:error, %{errors: [%Ash.Error.Invalid.NoSuchInput{input: "default?"}]}} =
                 Scope.update(provider, :update, %{"default?" => true}, actor)
      end
    end

    test "no tool of the hub names a default one, and a read that asks for it is refused", ctx do
      :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
      master = create_user_with_permissions!(["admin:dashboard:*"])

      tools =
        for %{name: "automation:model_provider:" <> _action} = tool <- Catalog.tools(),
            do: {tool.name, tool |> Tool.schema() |> JSON.encode!()}

      assert "automation:model_provider:update" in Enum.map(tools, &elem(&1, 0))
      for {name, schema} <- tools, do: refute(schema =~ "default?", name)

      for user <- [ctx.admin, master] do
        hub = caller(user, ctx.site.id, group: "dev", read_only: false)
        asked = %{"fields" => ["name", "default?"]}

        assert {:refused, {:invalid, _said, %{"errors" => [%{"code" => "unknown_field"}]}}} =
                 HubDoor.run(hub, "automation:model_provider:read", asked)
      end
    end

    test "is connected once it has what its kind needs, and off when turned off", ctx do
      provider = anthropic!(ctx)
      state = fn -> Ash.load!(provider, :state, ctx.opts).state end

      assert state.() == :not_connected
      key!(ctx, provider)
      assert state.() == :connected

      {:ok, _off} =
        MishkaAutomation.update_model_provider(
          provider,
          %{turned_off: true, reason: "budget"},
          ctx.opts
        )

      assert state.() == :turned_off
    end

    test "a key is a connection of its own site holding a key", ctx do
      provider = anthropic!(ctx)
      other = create_site!()

      other_admin =
        create_user_with_permissions!(["admin:dashboard:automation:settings"], site_id: other.id)

      foreign =
        generate(
          connection(
            kind: "api_key",
            base_url: "https://api.anthropic.com",
            actor: other_admin,
            tenant: other.id
          )
        )

      assert {:error, error} =
               MishkaAutomation.add_model_provider_key(
                 %{provider_id: provider.id, connection_id: foreign.id},
                 ctx.opts
               )

      assert message(error, :connection_id) ==
               "Pick a connection of this site that holds an API key or a token."

      webhook = generate(connection(actor: ctx.admin, tenant: ctx.site.id))

      assert {:error, _error} =
               MishkaAutomation.add_model_provider_key(
                 %{provider_id: provider.id, connection_id: webhook.id},
                 ctx.opts
               )
    end

    test "a key is a connection everyone on the site may use, or it is refused with the way out",
         ctx do
      provider = anthropic!(ctx)

      keeper =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      project = create_project!(actor: keeper, tenant: ctx.site.id)
      narrow = [%{who: :owner}, %{who: :projects, project_ids: [project.id]}]

      for who <- narrow do
        connection =
          [kind: "api_key", base_url: "https://api.anthropic.com"]
          |> Kernel.++(ctx.opts)
          |> connection()
          |> generate()
          |> MishkaAutomation.update_connection!(who, ctx.opts)

        link = %{provider_id: provider.id, connection_id: connection.id}
        assert {:error, error} = MishkaAutomation.add_model_provider_key(link, ctx.opts)
        assert message(error, :connection_id) =~ "Set Who may use it to Everyone on the site"

        assert {:error, error} =
                 MishkaAutomation.ModelProviderKey
                 |> Ash.Changeset.for_create(:master_add, Map.put(link, :site_id, ctx.site.id),
                   actor: create_user_with_permissions!(["admin:dashboard:*"])
                 )
                 |> Ash.create()

        assert message(error, :connection_id) =~ "is not for the whole site"

        MishkaAutomation.update_connection!(connection, %{who: :site}, ctx.opts)
        assert {:ok, _key} = MishkaAutomation.add_model_provider_key(link, ctx.opts)
      end
    end

    test "a model's prices for cached tokens are 0 to 1,000 dollars, for an admin and a master",
         ctx do
      provider =
        generate(model_provider(kind: "anthropic", actor: ctx.admin, tenant: ctx.site.id))

      model = model!(ctx, provider, "claude-opus-5-5")
      master = create_user_with_permissions!(["admin:dashboard:*"])
      assert {nil, nil} == {model.price_cache_read, model.price_cache_write}

      for actor <- [ctx.admin, master] do
        change = &Scope.update(model, :update, &1, actor)

        assert {:ok, saved} = change.(%{price_cache_read: 0, price_cache_write: 1000})
        assert Decimal.equal?(saved.price_cache_read, 0)
        assert Decimal.equal?(saved.price_cache_write, 1000)

        for {field, wrong} <- [price_cache_read: -1, price_cache_write: 1001] do
          assert {:error, error} = change.(%{field => wrong})
          assert message(error, field)
        end
      end
    end

    test "a model the provider does not list is added by hand", ctx do
      provider = anthropic!(ctx)

      assert {:error, error} =
               MishkaAutomation.add_model(
                 %{provider_id: provider.id, model_id: "made-up-1"},
                 ctx.opts
               )

      assert message(error, :model_id) ==
               "This provider does not list this model. Add it by hand with its id."

      assert {:ok, %{name: "made-up-1"}} =
               MishkaAutomation.add_model(
                 %{provider_id: provider.id, model_id: "made-up-1", added_by_hand?: true},
                 ctx.opts
               )

      assert {:ok, %{name: name}} =
               MishkaAutomation.add_model(
                 %{provider_id: provider.id, model_id: "claude-opus-5-5"},
                 ctx.opts
               )

      assert name =~ "Opus"
    end
  end

  describe "a job" do
    setup ctx do
      provider = anthropic!(ctx)
      key = key!(ctx, provider)

      %{
        provider: provider,
        key: key,
        opus: model!(ctx, provider, "claude-opus-5-5"),
        sonnet: model!(ctx, provider, "claude-sonnet-5-5"),
        haiku: model!(ctx, provider, "claude-haiku-5-5")
      }
    end

    test "the five jobs resolve to a model, effort and fallback in one read", ctx do
      for {job, model, fallback} <- [
            {"default", ctx.opus, ctx.sonnet},
            {"fast_cheap", ctx.haiku, nil},
            {"writing", ctx.sonnet, ctx.haiku},
            {"hardest", ctx.opus, ctx.sonnet},
            {"judge", ctx.opus, nil}
          ] do
        assert {:ok, _row} =
                 set(ctx, %{
                   job: job,
                   model_id: model.id,
                   effort: :high,
                   fallback_id: fallback && fallback.id
                 })
      end

      for {job, model_id} <- [
            {"default", "claude-opus-5-5"},
            {"fast_cheap", "claude-haiku-5-5"},
            {"writing", "claude-sonnet-5-5"},
            {"hardest", "claude-opus-5-5"},
            {"judge", "claude-opus-5-5"}
          ] do
        {answer, tables} = queries(fn -> Models.for_job(ctx.site.id, job) end)

        assert {:ok, %{model: %{model_id: ^model_id}, effort: :high, fell_back: nil} = found} =
                 answer

        assert found.provider.id == ctx.provider.id
        assert found.key == to_string(ctx.key.name)
        assert match?([_, _, _, _], tables), "#{job} read #{inspect(tables)}"
      end
    end

    test "a plugin on automation:model_jobs adds a job a site sets, under its rules", ctx do
      :ok = plug_in("automation:model_jobs", TranslateJobs)

      assert Translate in MishkaAutomation.plugins(:model_jobs)

      assert MishkaAutomation.AI.Job.pick(Translate, [
               %{model_id: "a", price_out: Decimal.new(15)},
               %{model_id: "b", price_out: Decimal.new(5)}
             ]) == "b"

      {:ok, _writer} = set(ctx, %{job: "writing", model_id: ctx.sonnet.id})

      assert {:error, error} =
               set(ctx, %{job: "test_extension.translate", model_id: ctx.sonnet.id})

      assert message(error, :model_id) =~ ~s(another model than "Writing")

      {:ok, row} = set(ctx, %{job: "test_extension.translate", model_id: ctx.haiku.id})
      assert row.effort == :medium

      assert {:ok, %{model: %{model_id: "claude-haiku-5-5"}}} =
               Models.for_job(ctx.site.id, "test_extension.translate")
    end

    test "swapping the writer's and the judge's models is one save", ctx do
      {:ok, _writer} = set(ctx, %{job: "writing", model_id: ctx.sonnet.id})
      {:ok, _judge} = set(ctx, %{job: "judge", model_id: ctx.opus.id})

      typed = %{
        "writing" => %{"model" => ctx.opus.id, "effort" => "3", "fallback" => "stop"},
        "judge" => %{"model" => ctx.sonnet.id, "effort" => "2", "fallback" => "stop"}
      }

      assert {:ok, 2} =
               MishkaAutomation.Settings.Providers.save_jobs(ctx.admin, ctx.site.id, typed)

      assert {:ok, %{model: %{model_id: "claude-opus-5-5"}, effort: :high}} =
               Models.for_job(ctx.site.id, "writing")

      same = %{"judge" => %{"model" => ctx.opus.id}, "writing" => %{"model" => ctx.opus.id}}

      # Writing is typed as it is saved, its effort kept, so the judge is the one that changed.
      assert {:error, %{job: "judge", sentence: sentence}} =
               MishkaAutomation.Settings.Providers.save_jobs(ctx.admin, ctx.site.id, same)

      assert unmarked(sentence) =~ "another model than"

      assert {:ok, %{model: %{model_id: "claude-sonnet-5-5"}}} =
               Models.for_job(ctx.site.id, "judge")
    end

    test "setting a job again keeps one row", ctx do
      {:ok, first} = set(ctx, %{job: "writing", model_id: ctx.sonnet.id})
      {:ok, again} = set(ctx, %{job: "writing", model_id: ctx.haiku.id, effort: :low})

      assert again.id == first.id
      assert [%{effort: :low}] = MishkaAutomation.list_model_jobs!(ctx.opts)
    end

    test "the judge never uses the writer's model, either way round", ctx do
      {:ok, _writer} = set(ctx, %{job: "writing", model_id: ctx.sonnet.id})

      assert {:error, error} = set(ctx, %{job: "judge", model_id: ctx.sonnet.id})

      assert message(error, :model_id) ==
               ~s(This job must use another model than "Writing". A model that grades its own work passes too much.)

      {:ok, _judge} = set(ctx, %{job: "judge", model_id: ctx.opus.id})
      assert {:error, error} = set(ctx, %{job: "writing", model_id: ctx.opus.id})
      assert message(error, :model_id) =~ ~s(another model than "Judge")
    end

    test "the judge's model is never the writer's fallback, nor the other way round", ctx do
      {:ok, _writer} =
        set(ctx, %{job: "writing", model_id: ctx.sonnet.id, fallback_id: ctx.opus.id})

      assert {:error, error} = set(ctx, %{job: "judge", model_id: ctx.opus.id})

      assert message(error, :model_id) ==
               ~s("Writing" falls back to this model, so this job must use another one. A model that grades its own work passes too much.)

      {:ok, _judge} = set(ctx, %{job: "judge", model_id: ctx.haiku.id})

      assert {:error, error} =
               set(ctx, %{job: "writing", model_id: ctx.sonnet.id, fallback_id: ctx.haiku.id})

      assert message(error, :fallback_id) ==
               ~s(This job must fall back to another model than the one "Judge" uses. A model that grades its own work passes too much.)
    end

    test "the judge never falls back to the writer's model", ctx do
      {:ok, _writer} = set(ctx, %{job: "writing", model_id: ctx.sonnet.id})

      assert {:error, error} =
               set(ctx, %{job: "judge", model_id: ctx.opus.id, fallback_id: ctx.sonnet.id})

      assert message(error, :fallback_id) ==
               ~s(This job must fall back to another model than the one "Writing" uses. A model that grades its own work passes too much.)
    end

    test "the judge and the writer never fall back to one model", ctx do
      {:ok, _writer} =
        set(ctx, %{job: "writing", model_id: ctx.sonnet.id, fallback_id: ctx.opus.id})

      assert {:error, error} =
               set(ctx, %{job: "judge", model_id: ctx.haiku.id, fallback_id: ctx.opus.id})

      assert message(error, :fallback_id) ==
               ~s("Writing" falls back to this model too, so this job must fall back to another one, or "stop". A model that grades its own work passes too much.)

      assert {:ok, %{fallback_id: nil}} = set(ctx, %{job: "judge", model_id: ctx.haiku.id})
    end

    test "jobs saved together are checked by their fallbacks too", ctx do
      typed = %{
        "writing" => %{"model" => ctx.sonnet.id, "effort" => "2", "fallback" => "stop"},
        "judge" => %{"model" => ctx.opus.id, "effort" => "2", "fallback" => ctx.sonnet.id}
      }

      assert {:error, %{job: "writing", sentence: sentence}} =
               MishkaAutomation.Settings.Providers.save_jobs(ctx.admin, ctx.site.id, typed)

      assert unmarked(sentence) =~ ~s("Judge" falls back to this model, so this job must)
      assert MishkaAutomation.list_model_jobs!(ctx.opts) == []

      typed = put_in(typed, ["judge", "fallback"], ctx.haiku.id)

      assert {:ok, 2} =
               MishkaAutomation.Settings.Providers.save_jobs(ctx.admin, ctx.site.id, typed)
    end

    test "a judge saved on the writer's model as its fallback stops instead", ctx do
      {:ok, _writer} = set(ctx, %{job: "writing", model_id: ctx.sonnet.id})

      Ash.Seed.seed!(
        ModelJob,
        %{job: "judge", model_id: ctx.opus.id, fallback_id: ctx.sonnet.id, effort: :medium},
        tenant: ctx.site.id
      )

      assert {:ok, %{model: %{model_id: "claude-opus-5-5"}, fallback: nil}} =
               Models.for_job(ctx.site.id, "judge")

      {:ok, _off} = MishkaAutomation.update_model(ctx.opus, %{off: true}, ctx.opts)
      ref = watch_telemetry([Models.fell_back_event()])

      assert {:error, :model_off} = Models.for_job(ctx.site.id, "judge")
      refute_received {[:mishka_cms, :automation_ai, :fell_back], ^ref, _measures, _meta}

      assert {:ok, %{model: %{model_id: "claude-sonnet-5-5"}}} =
               Models.for_job(ctx.site.id, "writing")
    end

    test "a job never falls back to its own model", ctx do
      assert {:error, error} =
               set(ctx, %{job: "default", model_id: ctx.opus.id, fallback_id: ctx.opus.id})

      assert message(error, :fallback_id) ==
               ~s(A job never falls back to the model it uses. Pick another model, or "stop".)
    end

    test "a model that is off or untested cannot take a job", ctx do
      untested = model!(ctx, ctx.provider, "claude-fable-5-2", false)
      {:ok, off} = MishkaAutomation.update_model(ctx.haiku, %{off: true}, ctx.opts)

      assert {:error, error} = set(ctx, %{job: "default", model_id: untested.id})

      assert message(error, :model_id) ==
               "#{untested.name} has not passed its conformance test, so it cannot take a job."

      assert {:error, error} =
               set(ctx, %{job: "default", model_id: ctx.opus.id, fallback_id: off.id})

      assert message(error, :fallback_id) == "#{off.name} is turned off, so it cannot take a job."

      assert {:error, error} = set(ctx, %{job: "nobody", model_id: ctx.opus.id})
      assert message(error, :job) == "Choose a job that is installed."
    end

    test "an off model or provider answers the fallback and says why", ctx do
      ref = watch_telemetry([Models.fell_back_event()])
      {:ok, _row} = set(ctx, %{job: "default", model_id: ctx.opus.id, fallback_id: ctx.sonnet.id})
      {:ok, off} = MishkaAutomation.update_model(ctx.opus, %{off: true}, ctx.opts)

      assert {:ok,
              %{model: %{model_id: "claude-sonnet-5-5"}, fallback: nil, fell_back: :model_off}} =
               Models.for_job(ctx.site.id, "default")

      assert_receive {[:mishka_cms, :automation_ai, :fell_back], ^ref, %{count: 1},
                      %{why: :model_off, job: "default"}}

      {:ok, _on} = MishkaAutomation.update_model(off, %{off: false}, ctx.opts)

      assert {:ok, %{model: %{model_id: "claude-opus-5-5"}}} =
               Models.for_job(ctx.site.id, "default")

      {:ok, _off} =
        MishkaAutomation.update_model_provider(ctx.provider, %{turned_off: true}, ctx.opts)

      assert {:error, :provider_off} = Models.for_job(ctx.site.id, "default")
      assert {:error, :no_job} = Models.for_job(ctx.site.id, "writing")
    end

    test "a run that starts by itself takes only a key for such runs", ctx do
      {:ok, _row} = set(ctx, %{job: "default", model_id: ctx.opus.id})
      [key] = Ash.load!(ctx.provider, :keys, ctx.opts).keys

      {:ok, _key} =
        key |> Ash.Changeset.for_update(:update, %{use: :attended}, ctx.opts) |> Ash.update()

      assert {:ok, %{key: name}} = Models.for_job(ctx.site.id, "default")
      assert name == to_string(ctx.key.name)
      assert {:error, :no_key} = Models.for_job(ctx.site.id, "default", started_by: :itself)

      unattended = key!(ctx, ctx.provider, :unattended)
      assert {:ok, %{key: name}} = Models.for_job(ctx.site.id, "default", started_by: :itself)
      assert name == to_string(unattended.name)
    end
  end

  describe "who sees them" do
    test "a site's admin sees only their site, a master every site", ctx do
      provider = anthropic!(ctx)
      other = create_site!()
      master = create_user_with_permissions!(["admin:dashboard:*"])
      _theirs = generate(model_provider(site_id: other.id, actor: master))

      assert [%{id: id}] = MishkaAutomation.list_model_providers!(ctx.opts)
      assert id == provider.id

      assert {:error, _not_found} =
               MishkaAutomation.get_model_provider_by_slug("anthropic",
                 actor: ctx.admin,
                 tenant: other.id
               )

      all = ModelProvider |> Ash.Query.for_read(:master_read, %{}, actor: master) |> Ash.read!()
      assert Enum.sort(Enum.map(all, & &1.site_id)) == Enum.sort([ctx.site.id, other.id])

      reader =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      assert [_one] = MishkaAutomation.list_model_providers!(actor: reader, tenant: ctx.site.id)

      assert {:error, %Ash.Error.Forbidden{}} =
               MishkaAutomation.create_model_provider(%{kind: "openai"},
                 actor: reader,
                 tenant: ctx.site.id
               )
    end
  end
end
