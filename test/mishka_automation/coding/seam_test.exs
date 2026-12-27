# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

for {name, kind, module} <- [
      {ScriptAgent, :coding_agents, MishkaAutomation.CodingSeamTest.Agent},
      {JailBox, :coding_boxes, MishkaAutomation.CodingSeamTest.Box},
      {CodeShelf, :coding_hosts, MishkaAutomation.CodingSeamTest.Host},
      {LintCheck, :coding_checks, MishkaAutomation.CodingSeamTest.Check}
    ] do
  defmodule Module.concat(MishkaAutomation.Test.Hooks, name) do
    @moduledoc "Adds one plugin of the coding agents, as an extension's hook would."
    use MishkaInstaller.Event.Hook,
      event: MishkaAutomation.Plugins.event(kind),
      initial: %{}

    @added module

    @impl true
    def call(%{modules: modules} = data), do: {:reply, %{data | modules: modules ++ [@added]}}
  end
end

defmodule MishkaAutomation.CodingSeamTest do
  @moduledoc """
  What every part of the coding agents stands on (ADR 0059): the four kinds of plugin, the plugin a
  site switches with its three settings, and the two shapes that pass between a site and a machine.
  """

  # `plug_in/2` rebuilds a node-wide event, and the switch is a setting of the node.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.{Coding, Plugins}
  alias MishkaAutomation.Coding.Checks.{Told, Work}
  alias MishkaAutomation.Coding.{Dispatch, Envelope, Order, Push, Report}
  alias MishkaAutomation.Coding.Machines.Hello
  alias MishkaAutomation.Settings.Installed
  alias MishkaAutomation.Test.Hooks.{CodeShelf, JailBox, LintCheck, ScriptAgent}

  defmodule Agent do
    use MishkaAutomation.Coding.Agent,
      key: "probe.agent",
      label: "Probe",
      summary: "Good at short scripts.",
      icon: "code",
      ways: [:pull]

    @impl true
    def connect(%{address: address}), do: [%{title: "In a terminal", text: "probe " <> address}]
  end

  defmodule Box do
    use MishkaAutomation.Coding.Box,
      key: "probe.jail",
      label: "Jail",
      summary: "A jail of its own for each run.",
      strict?: true

    @impl true
    def needs, do: "This needs a runner that has jails."
  end

  defmodule Check do
    use MishkaAutomation.Coding.Check,
      key: "probe.assets",
      label: "Assets build",
      summary: "The front end still builds.",
      run: "mix assets.build"
  end

  defmodule Host do
    use MishkaAutomation.Coding.Host,
      key: "probe.shelf",
      label: "Shelf",
      summary: "Repositories on a shelf.",
      connection_kind: "bearer"

    @impl true
    def repositories(_connection, _search, _page), do: {:ok, %{repositories: [], more?: false}}
    @impl true
    def address(_connection, repository), do: {:ok, "https://shelf.test/" <> repository}
    @impl true
    def work(_connection, _repository, _reference), do: {:error, "The shelf has no such issue."}
    @impl true
    def commit(_connection, _repository, _ref), do: {:error, "The shelf has no such branch."}
    @impl true
    def propose(_connection, _repository, _proposal), do: {:error, "The shelf takes no change."}
    @impl true
    def statuses(_connection, _repository, _sha), do: {:ok, []}
  end

  defp keys(kind), do: Enum.map(Plugins.infos(kind), & &1.key)

  defp fixture(name), do: "test/fixtures/coding/#{name}.json" |> File.read!() |> JSON.decode!()

  defp fields({:error, errors}), do: errors |> List.wrap() |> Enum.map(& &1.field)

  describe "plugins" do
    test "an extension adds an agent, a box, a check and a code host beside the core's" do
      :ok = plug_in(:coding_agents, ScriptAgent)
      :ok = plug_in(:coding_boxes, JailBox)
      :ok = plug_in(:coding_checks, LintCheck)
      :ok = plug_in(:coding_hosts, CodeShelf)

      assert keys(:coding_agents) == ~w(claude_code codex opencode probe.agent)
      assert keys(:coding_boxes) == ~w(container gvisor microvm probe.jail)

      assert keys(:coding_checks) ==
               ~w(format compile test credo sobelow dialyzer js.format js.types js.test js.lint js.bundle probe.assets)

      assert keys(:coding_hosts) == ~w(github probe.shelf)
      assert {:ok, Host} = Plugins.fetch(:coding_hosts, "probe.shelf")
    end

    test "only the strict sandboxes may hold work nobody vouches for" do
      assert for(box <- Plugins.all(:coding_boxes), box.info().strict?, do: box.info().key) ==
               ~w(gvisor microvm)
    end
  end

  describe "the plugin of a site" do
    setup :automation_site

    test "is on until the site switches it off, for that site alone", %{admin: admin, site: site} do
      %{site: other} = automation_site(%{})
      assert Coding.on?(site.id)

      {:ok, _off} = Installed.set(admin, site.id, Coding.plugin(), false)
      refute Coding.on?(site.id)
      assert Coding.on?(other.id)

      {:ok, _on} = Installed.set(admin, site.id, Coding.plugin(), true)
      assert Coding.on?(site.id)
    end

    test "has four settings, with the design's defaults, and an extension's box to choose",
         %{site: site} do
      assert Coding.settings(site.id) == %{box: "container", rounds: 2, wait: 2, dollars: 5}

      :ok = plug_in(:coding_boxes, JailBox)
      assert %{core?: false, settings: [box | _rest]} = Installed.fetch(Coding.plugin(), site.id)
      assert {"Jail", "probe.jail"} in box[:options]
    end
  end

  test "a runner is paired only with an agent it can start" do
    %{admin: admin, site: site} = automation_site(%{})
    :ok = plug_in(:coding_agents, ScriptAgent)
    params = %{name: "One", kind: :runner, agent: "probe.agent", project_ids: []}

    assert {:error, refused} =
             MishkaAutomation.CodingMachine
             |> Ash.Changeset.for_create(:pair, params, actor: admin, tenant: site.id)
             |> Ash.create()

    assert Exception.message(refused) =~ "does not start this agent"
  end

  describe "the envelope" do
    test "of the fixture carries the signature of exactly its bytes, and is one the site makes" do
      %{"public_key" => key, "body" => body, "signature" => signature} = fixture("envelope")

      assert signed?(body, signature, key)
      refute signed?(body <> " ", signature, key)
      assert {:ok, %Envelope{kind: "start"}} = body |> JSON.decode!() |> Envelope.builder()
    end

    test "is sealed whole: what is read back builds the same one" do
      {public, private} = :crypto.generate_key(:eddsa, :ed25519)
      {:ok, envelope} = Envelope.builder(work())

      sealed = Envelope.seal(envelope, private)

      assert signed?(sealed.body, sealed.signature, Base.encode64(public))
      assert {:ok, ^envelope} = sealed.body |> JSON.decode!() |> Envelope.builder()
    end

    test "names no other address, branch, commit or host than a safe one" do
      for {field, bad} <- [
            repository: "http://code.test/shop/catalog",
            repository: "https://me:secret@code.test/shop/catalog",
            branch: "--upload-pack=x",
            branch: "agent/../main",
            base: "main",
            hosts: ["https://hex.pm/packages"],
            number: "7",
            minutes: 0,
            session: "",
            model: "--model x",
            models: ["a b"]
          ] do
        assert [field] ==
                 work()
                 |> Map.delete("dollars")
                 |> Map.put(to_string(field), bad)
                 |> Envelope.builder()
                 |> fields()
      end

      assert {:error, _unknown} = work() |> Map.put("token", "x") |> Envelope.builder()
    end

    test "of a task that changes no code names no repository, and never half of one" do
      none = Map.drop(work(), ~w(repository base branch))
      assert {:ok, %Envelope{repository: nil, branch: nil}} = Envelope.builder(none)

      for field <- ~w(repository base branch) do
        assert [:repository] == work() |> Map.delete(field) |> Envelope.builder() |> fields()
      end
    end

    test "with a limit in dollars has a price for every model it lets the agent ask" do
      [price, _other] = work()["prices"]

      assert [:prices] == work() |> Map.put("prices", [price]) |> Envelope.builder() |> fields()
      free = Map.merge(work(), %{"prices" => [], "dollars" => nil})
      assert {:ok, %Envelope{prices: []}} = Envelope.builder(free)

      assert {:error, _below} =
               work() |> put_in(["prices", Access.at(0), "in"], -1) |> Envelope.builder()
    end

    defp work, do: "envelope" |> fixture() |> Map.fetch!("body") |> JSON.decode!()

    defp signed?(body, signature, key) do
      :crypto.verify(:eddsa, :none, body, Base.decode64!(signature), [
        Base.decode64!(key),
        :ed25519
      ])
    end
  end

  describe "the push" do
    test "of the fixture is signed, and is one the site makes" do
      %{"public_key" => key, "body" => body, "signature" => signature} = fixture("push")

      assert signed?(body, signature, key)
      assert {:ok, %Push{kind: "push"}} = body |> JSON.decode!() |> Push.builder()
    end

    test "names only a branch of the site, a safe address and full hashes" do
      given = "push" |> fixture() |> Map.fetch!("body") |> JSON.decode!()

      for {field, bad} <- [
            branch: "main",
            branch: "auto/../main",
            branch: "auto/-f",
            branch: "auto/x:main",
            repository: "https://me:secret@github.com/acme/shop",
            repository: "git@github.com:acme/shop",
            base: "main",
            tree: "4b825dc"
          ] do
        assert [field] == given |> Map.put(to_string(field), bad) |> Push.builder() |> fields()
      end

      assert {:error, _unknown} = given |> Map.put("force", true) |> Push.builder()
    end
  end

  test "the commits of a runner's agent go to the door of its box, where the runner has it" do
    assert %{"submits" => address} = fixture("door")
    assert Dispatch.submits() == address
  end

  describe "the hello" do
    test "of the fixture says which model and way out a machine has, and what it carried out" do
      assert {:ok, hello} = "hello" |> fixture() |> Hello.builder()

      assert [%{agent: "claude_code", key: true}, %{agent: "opencode", key: false}] =
               hello.programs

      assert [%{box: "container", to: "listed"}] = hello.reach
      assert hello.done == ["order-0001"]
      assert hello.pushes == ["https://github.com/acme/shop"]
    end

    test "of a runner older than these fields is heard as before" do
      old = %{"version" => "0.0.1-dev", "agents" => ["codex"], "boxes" => ["container"]}

      assert {:ok, %Hello{agents: ["codex"], programs: [], reach: [], done: [], pushes: []}} =
               Hello.builder(old)
    end

    test "never holds a key" do
      said = fixture("hello")

      assert {:error, _text} =
               said |> put_in(["programs", Access.at(0), "key"], "k") |> Hello.builder()

      assert {:error, _way} =
               said |> put_in(["reach", Access.at(0), "to"], "all") |> Hello.builder()

      assert {:error, _unknown} = said |> Map.put("secret", "x") |> Hello.builder()
    end
  end

  describe "the orders" do
    test "of the fixture are ones the site makes, sent without what they do not name" do
      for given <- fixture("orders") do
        assert {:ok, order} = Order.builder(given)
        assert Order.sent(order) == given
      end
    end

    test "name what they are for, and a push is signed work" do
      [stop, _round, restart, push] = fixture("orders")

      assert [:task] == stop |> Map.delete("attempt") |> Order.builder() |> fields()
      assert {:ok, %Order{task: nil}} = Order.builder(restart)
      assert [:work] == push |> Map.delete("work") |> Order.builder() |> fields()
      assert {:error, _unsigned} = push |> put_in(["work"], %{"body" => "x"}) |> Order.builder()
      assert [:order] == stop |> Map.put("order", "delete") |> Order.builder() |> fields()
      assert {:error, _none} = stop |> Map.delete("id") |> Order.builder()
    end
  end

  describe "a round of checks" do
    test "of the fixture is one the site makes, with no other command, host or size" do
      work = fixture("check")
      assert {:ok, %Work{first: "test", checks: [_test, _format, _credo]}} = Work.builder(work)

      assert {:error, _unknown} = work |> Map.put("token", "x") |> Work.builder()
      assert {:error, _host} = work |> Map.put("hosts", ["https://hex.pm/x"]) |> Work.builder()
      assert {:error, _base} = work |> Map.put("base", "main") |> Work.builder()
      assert {:error, _patch} = work |> Map.put("patch", "x") |> Work.builder()
    end

    test "of the fixture is read as its runner tells it, and nothing it may not say" do
      told = fixture("checked")

      assert {:ok, %Told{ended: nil, commits: 2, fits: true, checks: checks}} = Told.builder(told)
      assert Enum.map(checks, & &1.state) == ~w(failed passed no_result)

      assert {:error, _unknown} = told |> Map.put("passed", true) |> Told.builder()
      assert {:error, _ended} = told |> Map.put("ended", "won") |> Told.builder()
      assert {:error, _tree} = told |> Map.put("tree", "main") |> Told.builder()
    end
  end

  describe "the report" do
    test "of the fixture is read with its numbered lines" do
      assert {:ok, %Report{ended: nil, lines: [%{number: 1, tag: "turn"} | _] = lines}} =
               "report" |> fixture() |> Report.builder()

      assert Enum.map(lines, & &1.number) == [1, 2, 3]
    end

    test "holds the tokens of each model, what they cost and what was refused" do
      assert {:ok, %Report{spent: 0.0422, tokens: [tokens], refused: [refused]}} =
               "report" |> fixture() |> Report.builder()

      assert %{model: "claude-haiku-5-5", calls: 4, in: 2100, cache_read: 81_000} = tokens
      assert %{what: "host", name: "paste.test", times: 2} = refused
      older = Map.drop(fixture("report"), ~w(tokens spent refused))
      assert {:ok, %Report{tokens: [], spent: nil, refused: []}} = Report.builder(older)
    end

    test "refuses what a machine may not say" do
      said = fixture("report")
      long = List.duplicate(%{"number" => 1, "text" => "x"}, 201)

      assert {:error, _unknown} = said |> Map.put("machine", "x") |> Report.builder()
      assert {:error, _too_many} = said |> Map.put("lines", long) |> Report.builder()
      assert [:cost] == said |> Map.put("cost", -1) |> Report.builder() |> fields()
      assert [:spent] == said |> Map.put("spent", -1) |> Report.builder() |> fields()

      assert {:error, _below} =
               said |> put_in(["tokens", Access.at(0), "out"], -1) |> Report.builder()

      assert {:error, _what} =
               said |> put_in(["refused", Access.at(0), "what"], "page") |> Report.builder()

      assert [:ended] == said |> Map.put("ended", "won") |> Report.builder() |> fields()

      assert {:error, _tag} =
               said
               |> Map.put("lines", [%{"number" => 1, "text" => "x", "tag" => "proof"}])
               |> Report.builder()
    end
  end
end
