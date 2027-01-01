# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.ProvidersTest do
  @moduledoc """
  What the Models and providers part and the Provider page read and write
  (`MishkaAutomation.Settings.Providers`): a site's providers as rows with their keys and models,
  the kinds it can still add, its jobs with what it set, and the writes through the rows' own
  actions, for one site only; a refused write keeps nothing and says why.
  """
  use MishkaAutomation.Test.Case, async: true

  alias MishkaAutomation.Settings.{ProviderKeys, Providers}

  setup do
    site = create_site!()
    other = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    opts = [actor: admin, tenant: site.id]

    %{models: models} =
      model_provider!("anthropic", ~w(claude-opus-5-5 claude-sonnet-5-5), opts)

    %{site: site, other: other, admin: admin, models: models}
  end

  test "the site's providers are read in a few queries, with what each still offers", ctx do
    {providers, tables} = queries(fn -> Providers.list(ctx.site.id) end)

    assert [%{id: "anthropic", on?: true, off?: false, connection: "Anthropic key"} = anthropic] =
             providers

    assert Enum.count_until(tables, 5) <= 4, inspect(tables)
    assert Enum.map(anthropic.models, & &1.id) == ~w(claude-opus-5-5 claude-sonnet-5-5)
    assert Enum.all?(anthropic.models, &(&1.conformed? and is_map(&1.abilities)))
    assert Providers.list(ctx.other.id) == []
    assert Providers.list(nil) == []

    addable = Providers.addable(providers) |> Enum.map(& &1.id)
    assert "openai" in addable and "local" in addable
    refute "anthropic" in addable
  end

  describe "the note on the conformance test" do
    setup ctx do
      opts = [actor: ctx.admin, tenant: ctx.site.id]
      [%{row: anthropic}] = Providers.list(ctx.site.id)
      %{provider: openai} = model_provider!("openai", [], opts)
      %{provider: google} = model_provider!("google", [], opts)
      %{anthropic: anthropic, openai: openai, google: google}
    end

    defp ended!(ctx, provider, outcome, day, more \\ %{}) do
      last = %{"outcome" => outcome, "tested" => 2, "passed" => 2, "ended_at" => day}
      Ash.Seed.update!(provider, %{last_test: Map.merge(last, more)}, tenant: ctx.site.id)
    end

    defp note(ctx), do: ctx.site.id |> Providers.list() |> Providers.facts(nil, []) |> hd()

    defp said(%{rows: rows}), do: Map.new(rows, &{elem(&1, 0), unmarked(elem(&1, 1))})

    test "it names every provider that is on and did not pass, however new the others' are",
         ctx do
      ended!(ctx, ctx.anthropic, "passed", "2026-12-22T09:00:00.000000Z")

      ended!(ctx, ctx.google, "stopped", "2026-12-20T09:00:00.000000Z", %{
        "tested" => 0,
        "passed" => 0,
        "sentence" => "The provider refused the key."
      })

      ended!(ctx, ctx.openai, "failed", "2026-12-21T09:00:00.000000Z", %{"passed" => 1})

      note = note(ctx)
      refute note.ok?
      assert unmarked(note.title) =~ "OpenAI and Google did not pass"

      said = said(note)
      assert said[ctx.anthropic.name] =~ "Dec 22, 2 of 2 models passed"
      assert said[ctx.openai.name] =~ "Dec 21, 1 of 2 models passed"
      assert said[ctx.google.name] =~ "Dec 20: The provider refused the key."
    end

    test "it is green once each one that is on passed; one turned off is not asked", ctx do
      ended!(ctx, ctx.anthropic, "passed", "2026-12-22T09:00:00.000000Z")
      ended!(ctx, ctx.google, "failed", "2026-12-23T09:00:00.000000Z")

      Ash.Seed.update!(ctx.google, %{turned_off_at: DateTime.utc_now()}, tenant: ctx.site.id)

      waits = note(ctx)
      refute waits.ok?
      assert unmarked(waits.title) =~ "OpenAI is not tested yet"
      assert said(waits)[ctx.openai.name] =~ "Not tested yet"

      ended!(ctx, ctx.openai, "passed", "2026-12-21T09:00:00.000000Z")
      passed = note(ctx)
      assert passed.ok?
      assert unmarked(passed.title) =~ "The provider test passed Dec 22"
      refute Map.has_key?(said(passed), ctx.google.name)
    end
  end

  test "a job's model, effort and fallback are saved for the site, and a refused save keeps nothing",
       ctx do
    opus = ctx.models["claude-opus-5-5"]
    sonnet = ctx.models["claude-sonnet-5-5"]

    typed = %{"default" => %{"model" => opus.id, "effort" => "3", "fallback" => sonnet.id}}
    assert {:ok, 1} = Providers.save_jobs(ctx.admin, ctx.site.id, typed)

    providers = Providers.list(ctx.site.id)
    saved = ctx.site.id |> Providers.jobs(providers) |> Enum.find(&(&1.id == "default"))

    assert {saved.model, saved.model_name, saved.effort, saved.fallback} ==
             {opus.id, "claude-opus-5-5", 3, sonnet.id}

    assert {:error, %{job: "default", sentence: sentence}} =
             Providers.save_jobs(ctx.admin, ctx.site.id, %{
               "default" => %{"model" => sonnet.id, "fallback" => sonnet.id},
               "writing" => %{"model" => sonnet.id}
             })

    assert unmarked(sentence) =~ "never falls back to the model it uses"

    writing = Enum.find(Providers.jobs(ctx.site.id, providers), &(&1.id == "writing"))
    assert writing.model == nil

    assert {:error, _sentence} = Providers.save_jobs(ctx.admin, nil, typed)
  end

  test "a save writes only the jobs typed differently, so a fallback turned off since refuses only its own job",
       ctx do
    opus = ctx.models["claude-opus-5-5"]
    sonnet = ctx.models["claude-sonnet-5-5"]
    default = %{"model" => sonnet.id, "effort" => "2", "fallback" => opus.id}

    assert {:ok, 1} = Providers.save_jobs(ctx.admin, ctx.site.id, %{"default" => default})

    provider = Providers.find(ctx.site.id, "anthropic")
    {:ok, _off} = Providers.switch_model(ctx.admin, provider, "claude-opus-5-5", false)

    providers = Providers.list(ctx.site.id)
    saved = ctx.site.id |> Providers.jobs(providers) |> Enum.find(&(&1.id == "default"))

    assert Map.new(saved.labels, fn {id, label} -> {id, unmarked(label)} end) ==
             %{sonnet.id => "claude-sonnet-5-5", opus.id => "claude-opus-5-5 (off)"}

    typed = %{
      "default" => default,
      "writing" => %{"model" => sonnet.id, "effort" => "2", "fallback" => "stop"}
    }

    assert {:ok, 1} = Providers.save_jobs(ctx.admin, ctx.site.id, typed)
    assert {:ok, 0} = Providers.save_jobs(ctx.admin, ctx.site.id, typed)

    touched = put_in(typed, ["default", "effort"], "3")
    opus_id = ctx.models["claude-opus-5-5"].id

    assert {:error, %{job: "default", model_id: ^opus_id, sentence: sentence}} =
             Providers.save_jobs(ctx.admin, ctx.site.id, touched)

    assert unmarked(sentence) =~ "is turned off, so it cannot take a job"

    jobs = ctx.site.id |> Providers.jobs(Providers.list(ctx.site.id)) |> Map.new(&{&1.id, &1})
    assert {jobs["default"].effort, jobs["default"].fallback} == {2, opus.id}
    assert jobs["writing"].model == sonnet.id
  end

  test "a job saved with no model has none; a site admin and a master clear it, others may not",
       ctx do
    opus = ctx.models["claude-opus-5-5"]
    sonnet = ctx.models["claude-sonnet-5-5"]
    master = create_user_with_permissions!(["admin:dashboard:*"])

    reader =
      create_user_with_permissions!(["admin:dashboard:automation:workflow"], site_id: ctx.site.id)

    jobs = fn ->
      ctx.site.id |> Providers.jobs(Providers.list(ctx.site.id)) |> Map.new(&{&1.id, &1.model})
    end

    for person <- [ctx.admin, master] do
      assert {:ok, 2} =
               Providers.save_jobs(person, ctx.site.id, %{
                 "writing" => %{"model" => opus.id, "effort" => "2"},
                 "default" => %{"model" => sonnet.id, "effort" => "2"}
               })

      assert {:error, _refused} =
               Providers.save_jobs(reader, ctx.site.id, %{"writing" => %{"model" => ""}})

      # The judge may take the model the writer leaves in the same save.
      assert {:ok, 2} =
               Providers.save_jobs(person, ctx.site.id, %{
                 "writing" => %{"model" => ""},
                 "judge" => %{"model" => opus.id, "effort" => "2"}
               })

      assert %{"writing" => nil, "judge" => model, "default" => kept} = jobs.()
      assert {model, kept} == {opus.id, sonnet.id}
      assert {:ok, 0} = Providers.save_jobs(person, ctx.site.id, %{"writing" => %{"model" => ""}})

      assert {:ok, 2} =
               Providers.save_jobs(person, ctx.site.id, %{
                 "judge" => %{"model" => ""},
                 "default" => %{"model" => ""}
               })
    end
  end

  test "a provider is turned off and on again for one site", ctx do
    provider = Providers.find(ctx.site.id, "anthropic")
    assert {:ok, _off} = Providers.switch(ctx.admin, provider, false, "budget")

    assert %{off?: true, row: %{turned_off_reason: "budget"}} =
             Providers.find(ctx.site.id, "anthropic")

    assert {:ok, _on} =
             Providers.switch(ctx.admin, Providers.find(ctx.site.id, "anthropic"), true)

    assert %{off?: false} = Providers.find(ctx.site.id, "anthropic")
  end

  test "a provider's limits are saved as whole numbers in range, else refused with nothing kept",
       ctx do
    values = %{
      "rpm" => "300",
      "tpm" => "200000",
      "cap" => "100",
      "at_cap" => "stop",
      "timeout" => "60",
      "tries" => "1"
    }

    assert {:ok, _kept} = Providers.save_limits(ctx.admin, ctx.site.id, "anthropic", values)
    assert Providers.limits(Providers.find(ctx.site.id, "anthropic"))["rpm"] == 300

    assert {:error, refusals} =
             Providers.save_limits(ctx.admin, ctx.site.id, "anthropic", %{values | "rpm" => "-5"})

    assert [{:rpm, sentence}] = refusals
    assert unmarked(sentence) =~ "Between 1 and 100,000 requests."

    assert {:error, [{:tries, "A whole number is needed."}]} =
             Providers.save_limits(ctx.admin, ctx.site.id, "anthropic", %{
               values
               | "tries" => "1.5"
             })

    assert Providers.limits(Providers.find(ctx.site.id, "anthropic"))["rpm"] == 300
    assert {:error, :refused} = Providers.save_limits(ctx.admin, ctx.site.id, "nope", %{})
    assert {:error, _sentence} = Providers.save_limits(ctx.admin, ctx.site.id, "openai", values)
  end

  test "a kind with no row is made by its first address, with its wire and its model", ctx do
    MishkaAutomation.Test.AI.key_check()
    assert %{row: nil, needs: :both} = Providers.find(ctx.site.id, "openai_compatible")

    assert {:ok, saved} =
             ProviderKeys.save(ctx.admin, ctx.site.id, %{
               provider: "openai_compatible",
               face: "address",
               name: "Our gateway",
               address: "https://localhost:4999",
               model: "our-model-1",
               key: "gw-test-not-a-real-key-01",
               wire: "anthropic",
               unattended: true
             })

    assert saved.slug == "our-gateway"
    row = Providers.find(ctx.site.id, "our-gateway")
    assert {row.row.wire, row.row.base_url} == {:anthropic, "https://localhost:4999"}
    assert_received {:key_checked, "/v1/models", %{"x-api-key" => "gw-test-not-a-real-key-01"}}
    assert %{on?: true, needs: :both} = row
    assert "our-model-1" in Enum.map(row.models, & &1.id)
  end

  test "an address for search by meaning is kept, and named when it is on another host", ctx do
    MishkaAutomation.Test.AI.key_check()

    typed = %{
      provider: "openai_compatible",
      face: "address",
      name: "Our gateway",
      address: "https://localhost:4999",
      model: "our-model-1",
      key: "gw-test-not-a-real-key-01",
      wire: "anthropic",
      unattended: true
    }

    save = &ProviderKeys.save(ctx.admin, ctx.site.id, Map.put(typed, :embeds_url, &1))

    assert {:error, [{:embeds_url, sentence}]} = save.("https://elsewhere.example/v1")
    assert unmarked(sentence) =~ "another host than the provider's address"
    assert %{row: nil} = Providers.find(ctx.site.id, "openai_compatible")

    assert {:ok, %{slug: slug}} = save.("https://localhost:4999/openai/v1")

    assert %{row: %{embeds_url: "https://localhost:4999/openai/v1"}} =
             Providers.find(ctx.site.id, slug)
  end

  # A master who saves for a site they name runs the master actions, with no tenant, on records
  # read under that site's: a write tested as a site admin alone never meets that.
  for person <- [:site_admin, :master] do
    test "as a #{person}: a first key, one in its place, a second one and an address are saved",
         ctx do
      MishkaAutomation.Test.AI.key_check()
      actor = person(unquote(person), ctx)
      [first, replaced, second] = for n <- 1..3, do: "gk-test-not-a-real-key-028#{n}"
      typed = %{provider: "google", unattended: true}
      save = &ProviderKeys.save(actor, ctx.site.id, Map.merge(typed, &1))

      assert {:ok, %{slug: "google"}} = save.(%{face: "key", key: first})
      assert [%{connection: connection}] = Providers.find(ctx.site.id, "google").keys
      assert sealed(ctx.site, connection) == first

      assert {:ok, _saved} = save.(%{face: "replace", key: replaced, why: "Rotated"})
      assert [%{connection: %{id: same}}] = Providers.find(ctx.site.id, "google").keys
      assert same == connection.id
      assert sealed(ctx.site, connection) == replaced

      assert {:ok, %{connection_name: "Spare key"}} =
               save.(%{face: "second", key: second, name: "Spare key", use: "spare"})

      assert [%{connection: %{id: ^same}}, %{connection: spare}] =
               Providers.find(ctx.site.id, "google").keys

      assert {sealed(ctx.site, connection), sealed(ctx.site, spare)} == {replaced, second}

      assert {:ok, %{slug: slug}} =
               save.(%{
                 provider: "local",
                 face: "address",
                 address: "http://localhost:4998/v1",
                 model: "our-model-1"
               })

      assert [%{row: %{name: "our-model-1", added_by_hand?: true}}] =
               Providers.find(ctx.site.id, slug).models
    end
  end

  # `config/test.exs` names localhost in `private_hosts`, as a host names its own model server;
  # 127.0.0.1 it does not.
  for person <- [:site_admin, :master] do
    test "as a #{person}: a model on a server the host does not allow is not saved", ctx do
      MishkaAutomation.Test.AI.key_check()
      actor = person(unquote(person), ctx)
      typed = %{provider: "local", face: "address", model: "our-model-1", unattended: true}
      save = &ProviderKeys.save(actor, ctx.site.id, Map.put(typed, :address, &1))
      before = ctx.site.id |> Providers.list() |> Enum.map(& &1.id)

      assert {:error, {:key_refused, sentence}} = save.("http://127.0.0.1:9999/v1")
      assert unmarked(sentence) =~ ~s(adding "127.0.0.1" to private_hosts)
      refute_received {:key_checked, _path, _headers}
      assert ctx.site.id |> Providers.list() |> Enum.map(& &1.id) == before

      # Nothing answers there: nothing is saved either.
      MishkaAutomation.Test.AI.key_check(500)
      assert {:error, {:key_refused, _sentence}} = save.("http://localhost:9999/v1")
      assert ctx.site.id |> Providers.list() |> Enum.map(& &1.id) == before

      MishkaAutomation.Test.AI.key_check()
      assert {:ok, %{slug: slug, tested: true}} = save.("http://localhost:9999/v1")
      assert_received {:key_checked, "/v1/models", headers}
      refute is_map_key(headers, "authorization")
      assert %{on?: true, failed?: false} = Providers.find(ctx.site.id, slug)
    end
  end

  test "a provider's address on another host asks for its key again, which moves with it", ctx do
    MishkaAutomation.Test.AI.key_check()
    save = &ProviderKeys.save(ctx.admin, ctx.site.id, &1)
    [first, second] = for n <- 1..2, do: "lk-test-not-a-real-key-0#{n}"
    typed = %{provider: "local", face: "address", model: "our-model-1", unattended: true}

    assert {:ok, %{slug: slug}} =
             save.(Map.merge(typed, %{address: "http://localhost:4998/v1", address_key: first}))

    replace = %{provider: slug, face: "replace", why: "Moved", unattended: true}
    moved = Map.put(replace, :address, "http://localhost:4997/v1")

    assert {:error, [address_key: sentence]} = save.(moved)
    assert unmarked(sentence) == "The address is another one now. Paste its key again."
    assert %{row: %{base_url: "http://localhost:4998/v1"}} = Providers.find(ctx.site.id, slug)

    # The same host at another path keeps its key.
    assert {:ok, _saved} = save.(Map.put(replace, :address, "http://localhost:4998/v2"))
    kept = "Bearer " <> first
    assert_received {:key_checked, "/v2/models", %{"authorization" => ^kept}}

    assert {:ok, _saved} = save.(Map.put(moved, :address_key, second))
    assert %{row: row, keys: [%{connection: connection}]} = Providers.find(ctx.site.id, slug)
    assert {row.base_url, connection.base_url} == {moved.address, moved.address}
    assert sealed(ctx.site, connection) == second
  end

  for person <- [:site_admin, :master] do
    test "as a #{person}: a key the site holds for the same host serves a second provider there",
         ctx do
      MishkaAutomation.Test.AI.key_check()
      actor = person(unquote(person), ctx)
      save = &ProviderKeys.save(actor, ctx.site.id, &1)
      key = "lk-test-not-a-real-key-07"
      typed = %{provider: "local", face: "address", model: "our-model-1", unattended: true}
      address = "http://localhost:4998/v1"

      assert {:ok, %{slug: first}} =
               save.(Map.merge(typed, %{address: address, address_key: key}))

      assert [%{connection: connection}] = Providers.find(ctx.site.id, first).keys

      # Offered for its own host alone.
      held = ProviderKeys.held(actor, ctx.site.id)
      ids = &(held |> ProviderKeys.held_for(&1) |> Enum.map(fn one -> one.id end))
      assert ids.("http://localhost:4998/other") == [connection.id]
      assert {ids.("http://localhost:4997/v1"), ids.(""), ids.(nil)} == {[], [], []}

      second = %{
        provider: "openai_compatible",
        face: "address",
        name: "Our gateway",
        model: "our-model-2",
        unattended: true,
        held_key: connection.id
      }

      assert {:error, [{:held_key, sentence}]} =
               save.(Map.put(second, :address, "http://localhost:4997/v1"))

      assert unmarked(sentence) =~ "can't be used for this address"
      sent = "Bearer " <> key
      assert_received {:key_checked, "/v1/models", %{"authorization" => ^sent}}

      assert {:ok, %{slug: slug, connection_name: name}} =
               save.(Map.put(second, :address, "http://localhost:4998/gateway"))

      assert_received {:key_checked, "/gateway/models", %{"authorization" => ^sent}}
      assert name == to_string(connection.name)
      assert [%{connection: %{id: same}}] = Providers.find(ctx.site.id, slug).keys
      assert same == connection.id

      # The second one moves to another host: the first keeps its address and its key.
      moved = %{
        provider: slug,
        face: "replace",
        why: "Moved",
        unattended: true,
        address: "http://localhost:4997/v1",
        key: "gw-test-not-a-real-key-08"
      }

      assert {:ok, _saved} = save.(moved)
      assert [%{connection: own}] = Providers.find(ctx.site.id, slug).keys
      assert {own.id == connection.id, own.base_url} == {false, moved.address}
      assert sealed(ctx.site, own) == moved.key

      assert [%{connection: %{base_url: ^address} = kept}] =
               Providers.find(ctx.site.id, first).keys

      assert sealed(ctx.site, kept) == key
    end
  end

  defp person(:site_admin, ctx), do: ctx.admin
  defp person(:master, _ctx), do: MishkaCmsCore.Test.Admin.create_admin("master281@example.com")

  defp sealed(site, connection) do
    {:ok, secret, _connection} =
      MishkaAutomation.AI.Auth.key(site.id, to_string(connection.name))

    secret
  end

  test "a model id takes letters, digits, dots, dashes, slashes and colons, 3 to 80 of them",
       ctx do
    for id <- ["gemini fake model", "ab", String.duplicate("a", 81), "-leading-dash", "a$b"] do
      assert {:error, sentence} =
               Providers.add_model(ctx.admin, ctx.site.id, "anthropic", %{"model_id" => id})

      assert unmarked(sentence) =~
               "A model id has letters, digits, dots, dashes, slashes or colons, 3 to 80 characters."
    end

    [first | others] = taken = ~w(anthropic/claude-opus-5-5 gpt-oss:20b qwen2.5_coder-32b)

    assert {:ok, %{model_id: ^first}} =
             Providers.add_model(ctx.admin, ctx.site.id, "anthropic", %{"model_id" => first})

    # The first one's test is running still: the others are added and wait for theirs.
    for id <- others do
      assert {:error, sentence} =
               Providers.add_model(ctx.admin, ctx.site.id, "anthropic", %{"model_id" => id})

      assert unmarked(sentence) =~ "The test is still running."
    end

    ids = ctx.site.id |> Providers.find("anthropic") |> Map.fetch!(:models) |> Enum.map(& &1.id)
    assert taken -- ids == []
    refute "gemini fake model" in ids
  end

  test "a refused model is said in a whole sentence, its numbers filled in", ctx do
    values = %{"model_id" => "claude-new-5-5", "good_at" => String.duplicate("a", 121)}

    assert {:error, sentence} =
             Providers.add_model(ctx.admin, ctx.site.id, "anthropic", values)

    assert unmarked(sentence) == "Good at: at most 120 characters."

    assert {:error, sentence} =
             Providers.add_model(ctx.admin, ctx.site.id, "anthropic", %{
               "model_id" => String.duplicate("a", 201)
             })

    assert unmarked(sentence) == "The model id length must be less than or equal to 200."
  end

  test "a key over 4096 characters is refused and nothing is saved", ctx do
    long = String.duplicate("k", 4097)

    assert {:error, error} =
             MishkaAutomation.create_connection(
               %{
                 name: "Long key",
                 kind: "api_key",
                 base_url: "https://api.example",
                 secret: long
               },
               actor: ctx.admin,
               tenant: ctx.site.id
             )

    assert Exception.message(error) =~ "This is too long for a secret."

    assert {:ok, _kept} =
             MishkaAutomation.create_connection(
               %{
                 name: "Long enough key",
                 kind: "api_key",
                 base_url: "https://api.example",
                 secret: String.duplicate("k", 4096)
               },
               actor: ctx.admin,
               tenant: ctx.site.id
             )
  end
end
