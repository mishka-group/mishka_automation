# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.DerivedToolsTest do
  @moduledoc """
  The catalogue reads the derived actions of `"agent:actions"` (#200, ADR 0026), and a master acts
  through the master twin and names a site with `site` (ADR 0027): who may use each, on which
  site, what a site user may never send, and that a large catalogue costs no query.
  """
  # The test's tools are plugins on global events, and the built catalogue is the node's.
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubToolCase

  import ExUnit.CaptureLog

  alias MishkaAutomation.Hub.{Auth, Call, Catalog, Error, Rules, Tool}
  alias MishkaAutomation.Hub.Strict.Refused
  alias MishkaAutomation.{HubCall, HubDoor}
  alias MishkaAutomation.Settings.StandIns

  alias MishkaAutomation.Test.Hooks.{
    HubLedgerActions,
    HubLedgerOperations,
    HubLedgerTools,
    HubManyTools
  }

  alias MishkaAutomation.Test.HubLedger.Entry
  alias MishkaAutomation.Tools
  alias MishkaCmsCore.Agent.{Actions, Operation}

  require Ash.Query

  @moduletag :capture_log
  @area "admin:dashboard:automation:project"
  @create "hub_ledger:entry:create"
  @read "hub_ledger:entry:read"
  @update "hub_ledger:entry:update"
  @archive "hub_ledger:entry:archive"
  @destroy "hub_ledger:entry:destroy"
  @book "hub_ledger:book:read"
  @touch "hub_ledger:entry:touch"

  setup do
    :ok = plug_in(Actions.event(), HubLedgerActions)
    people = people!(["admin:dashboard:automation:*"])

    for {owner, site} <- [{people.admin, people.site}, {people.stranger, people.other}],
        name <- [@create, @update, @archive, @touch],
        do: {:ok, _} = StandIns.set_tool_policy(owner, site.id, Tools.of(name), :alone)

    Map.merge(people, %{
      mine: entry!(people.site.id, "Mine"),
      theirs: entry!(people.other.id, "Theirs")
    })
  end

  defp entry!(site_id, title),
    do:
      Entry
      |> Ash.Changeset.for_create(:create, %{title: title}, tenant: site_id, authorize?: false)
      |> Ash.create!()

  defp hub(user, site, opts \\ []),
    do: caller(user, site.id, Keyword.merge([group: "dev", read_only: false], opts))

  defp stored(id), do: Ash.get!(Entry, id, action: :master_read, authorize?: false)
  defp ledger(tools), do: for(%{name: "hub_ledger:" <> _ = name} <- tools, do: name)
  defp named(name), do: Enum.find(Catalog.tools(), &(&1.name == name))

  describe "the catalogue" do
    test "offers each derived action once with its facts, skips what the plugin skips, and loses them when the plugin stops" do
      assert ledger(Catalog.tools()) |> Enum.sort() ==
               ~w(hub_ledger:book:read hub_ledger:entry:archive hub_ledger:entry:create
                  hub_ledger:entry:destroy hub_ledger:entry:read hub_ledger:entry:touch
                  hub_ledger:entry:update)

      assert %Tool{
               action: :update,
               master_action: :master_update,
               derived: true,
               group: "dev",
               open_to: :staff,
               rule: :ask,
               rule_when: %{status: ["final"]}
             } = named(@update)

      assert %Tool{action: nil, master_action: :master_archive, open_to: :master} =
               archive = named(@archive)

      # Read before any caller, as the hub page on All sites reads it: as a master runs it.
      assert %{"properties" => %{"site" => _site}} = Tool.schema(archive)

      assert %Tool{action: :read, master_action: nil, open_to: :master} = named(@book)

      :ok = MishkaInstaller.subscribe("event")
      {:ok, _stopped} = MishkaInstaller.Event.Event.stop(:name, HubLedgerActions, false)
      on_exit(fn -> MishkaInstaller.Event.Event.enable(HubLedgerActions, false) end)
      assert_receive %{channel: "event", status: :purge_create, data: "agent:actions"}

      assert ledger(Catalog.tools()) == []
    end

    test "a hand-written entry of the same name wins and keeps its own facts" do
      :ok = plug_in("hub:tools", HubLedgerTools)

      assert %Tool{
               summary: "The entries, as written by hand",
               derived: false,
               needs: [@area],
               master_action: :master_read
             } = named(@read)

      assert Enum.count(Catalog.tools(), &(&1.name == @read)) == 1
    end

    test "a hand-written operation of the same name keeps the derived rules: one about its input asks only when it matches, a person's stays a person's, the master twin's too",
         ctx do
      :ok = plug_in(Operation.event(), HubLedgerOperations)
      # An operation names no group: the group of every tool holds it.
      hub = hub(ctx.admin, ctx.site, group: "all")

      assert %Tool{derived: false, needs: [@area], rule: :ask, rule_when: %{status: ["final"]}} =
               named(@update)

      assert %Tool{derived: false, needs: [@area], rule: :person} = named(@destroy)

      hub
      |> call_tool(@update, %{"id" => ctx.mine.id, "input" => %{"title" => "Alone"}})
      |> assert_allowed()

      assert {:asked, %{status: "waiting"}} =
               call_tool(hub, @update, %{"id" => ctx.mine.id, "input" => %{"status" => "final"}})

      assert {:asked, %{status: "waiting"}} =
               ctx.master
               |> hub(ctx.site, group: "all")
               |> call_tool(@update, %{
                 "id" => ctx.mine.id,
                 "site" => ctx.site.id,
                 "input" => %{"status" => "final"}
               })

      assert {:refused, {:person, _line}} = call_tool(hub, @destroy, %{"id" => ctx.mine.id})
      assert %{title: "Alone", status: "draft"} = stored(ctx.mine.id)
    end

    test "a site user never finds a master's tool, and calling it finds nothing", ctx do
      admin = ledger(Catalog.for(hub(ctx.admin, ctx.site), "dev"))
      master = ledger(Catalog.for(hub(ctx.master, ctx.site), "dev"))

      assert @create in admin and @read in admin
      refute @book in admin or @archive in admin
      assert @book in master and @archive in master

      for name <- [@book, @archive],
          do:
            assert(
              {:refused, :not_found} =
                ctx.admin |> hub(ctx.site) |> call_tool(name, %{"id" => ctx.mine.id})
            )

      assert stored(ctx.mine.id).status == "draft"
    end

    test "describe_tool shows a master the site option and not the site field the door fills",
         ctx do
      {:ok, mine} = Catalog.describe(hub(ctx.master, ctx.site), "dev", @create)
      {:ok, theirs} = Catalog.describe(hub(ctx.admin, ctx.site), "dev", @create)

      assert {mine.action, theirs.action} == {:master_create, :create}
      assert %{"site" => _site} = Tool.schema(mine)["properties"]
      refute Map.has_key?(Tool.schema(mine)["properties"]["input"]["properties"], "site_id")
      refute Map.has_key?(Tool.schema(theirs)["properties"], "site")
    end
  end

  describe "who runs what, on which site" do
    test "a site admin runs the site action on its own site only", ctx do
      hub = hub(ctx.admin, ctx.site)

      %{"id" => id} =
        hub |> call_tool(@create, %{"input" => %{"title" => "New"}}) |> assert_allowed()

      assert %{site_id: site_id, made_by: "site"} = stored(id)
      assert site_id == ctx.site.id

      read = hub |> call_tool(@read) |> assert_allowed() |> record_ids()
      assert ctx.mine.id in read and id in read
      refute ctx.theirs.id in read

      hub
      |> Call.run(@update, %{"id" => ctx.theirs.id, "input" => %{"title" => "Taken"}},
        asked: true
      )
      |> assert_denied()

      assert stored(ctx.theirs.id).title == "Theirs"
    end

    test "a master runs the master twin on the address's site", ctx do
      hub = hub(ctx.master, ctx.site)

      %{"id" => id} =
        hub |> call_tool(@create, %{"input" => %{"title" => "By a master"}}) |> assert_allowed()

      assert %{made_by: "master", site_id: site_id} = stored(id)
      assert site_id == ctx.site.id

      read = hub |> call_tool(@read) |> assert_allowed() |> record_ids()
      assert ctx.mine.id in read
      refute ctx.theirs.id in read

      assert {:ok, _changed} =
               Call.run(hub, @update, %{"id" => ctx.mine.id, "input" => %{"title" => "Kept"}},
                 asked: true
               )

      assert %{made_by: "master", title: "Kept"} = stored(ctx.mine.id)

      hub |> call_tool(@archive, %{"id" => ctx.mine.id}) |> assert_allowed()
      assert stored(ctx.mine.id).status == "archived"
    end

    test "a master names another site by its id or its host, and the call is logged there", ctx do
      hub = hub(ctx.master, ctx.site)

      %{"id" => id} =
        hub
        |> call_tool(@create, on_site(%{"input" => %{"title" => "Over there"}}, ctx.other))
        |> assert_allowed()

      assert stored(id).site_id == ctx.other.id

      logged = fn site ->
        HubCall
        |> Ash.Query.filter(tool == ^@create)
        |> Ash.read!(tenant: site.id, authorize?: false)
        |> length()
      end

      assert {logged.(ctx.other), logged.(ctx.site)} == {1, 0}

      for site <- [ctx.other.id, ctx.other.host] do
        read = hub |> call_tool(@read, on_site(%{}, site)) |> assert_allowed() |> record_ids()
        assert ctx.theirs.id in read and id in read
        refute ctx.mine.id in read
      end
    end

    test "a master's twin update by id that names a site changes only a record of that site",
         ctx do
      hub = hub(ctx.master, ctx.site)

      assert {:refused, {:invalid, sentence, _table}} =
               moved =
               call_tool(
                 hub,
                 @update,
                 on_site(%{"id" => ctx.theirs.id, "input" => %{"title" => "Moved"}}, ctx.site)
               )

      assert sentence =~ ~s(No record with this "id" is on the site that "site" names.)

      assert %{"class" => "invalid", "errors" => [%{"code" => "not_found", "fields" => ["id"]}]} =
               Error.of(moved)

      assert stored(ctx.theirs.id).title == "Theirs"

      hub
      |> call_tool(
        @update,
        on_site(%{"id" => ctx.theirs.id, "input" => %{"title" => "There"}}, ctx.other.host)
      )
      |> assert_allowed()

      assert stored(ctx.theirs.id).title == "There"

      hub
      |> call_tool(@update, %{"id" => ctx.theirs.id, "input" => %{"title" => "By id"}})
      |> assert_allowed()

      assert stored(ctx.theirs.id).title == "By id"
    end

    test "a run acting for a master changes only its own site's records", ctx do
      hub = hub(ctx.master, ctx.site, origin: %{run_id: Ecto.UUID.generate()})
      change = &%{"id" => &1.id, "input" => %{"title" => "By the run"}}

      assert %{"class" => "invalid", "errors" => [%{"code" => "not_found", "fields" => ["id"]}]} =
               hub |> call_tool(@update, change.(ctx.theirs)) |> Error.of()

      assert %{"errors" => [%{"code" => "site"}]} =
               hub
               |> call_tool(@update, on_site(change.(ctx.theirs), ctx.other))
               |> Error.of()

      assert stored(ctx.theirs.id).title == "Theirs"

      hub |> call_tool(@update, change.(ctx.mine)) |> assert_allowed()
      assert stored(ctx.mine.id).title == "By the run"
    end

    test "an id that is no id answers a master who names a site as it answers a site admin",
         ctx do
      args = %{"id" => "not-a-uuid", "input" => %{"title" => "Nowhere"}}
      admin = ctx.admin |> hub(ctx.site) |> call_tool(@update, args)
      master = ctx.master |> hub(ctx.site) |> call_tool(@update, on_site(args, ctx.site))

      assert %{
               "class" => "invalid",
               "errors" => [%{"code" => "invalid_input", "fields" => ["id"], "message" => said}]
             } = Error.of(master)

      assert said =~ "is not an id of this tool's records"
      assert Error.of(master) == Error.of(admin)
    end

    test "a site admin's change by id that would ask first is refused at once when the record is not on its site, and asks when it is",
         ctx do
      hub = hub(ctx.admin, ctx.site)
      final = %{"input" => %{"status" => "final"}}

      for id <- [ctx.theirs.id, Ecto.UUID.generate(), "not-a-uuid"] do
        assert {:refused, {:check, sentence}} = call_tool(hub, @update, Map.put(final, "id", id))
        assert sentence =~ "id", id
      end

      assert Ash.read!(MishkaAutomation.Wait, authorize?: false, tenant: ctx.site.id) == []
      assert stored(ctx.theirs.id).status == "draft"

      assert {:asked, %{status: "waiting"}} =
               call_tool(hub, @update, Map.put(final, "id", ctx.mine.id))

      assert {:ok, _preview} = Call.dry_run(hub, @update, Map.put(final, "id", ctx.mine.id))
    end

    test "a master's tenant action acts in the call's site; a twin and a site user's actor stay as they are",
         ctx do
      master = hub(ctx.master, ctx.site)

      master |> call_tool(@touch, %{"id" => ctx.mine.id}) |> assert_allowed()
      assert stored(ctx.mine.id).acted_in == ctx.site.id

      master
      |> call_tool(@touch, on_site(%{"id" => ctx.theirs.id}, ctx.other))
      |> assert_allowed()

      assert stored(ctx.theirs.id).acted_in == ctx.other.id

      assert {:ok, %{"would" => "update"}} =
               Call.dry_run(master, @touch, on_site(%{"id" => ctx.theirs.id}, ctx.other))

      %{"id" => id} =
        master |> call_tool(@create, %{"input" => %{"title" => "Twin"}}) |> assert_allowed()

      assert %{made_by: "master", acted_in: nil} = stored(id)
      assert ctx.master.site_id == nil

      admin = hub(ctx.admin, ctx.site)
      fresh = entry!(ctx.site.id, "Fresh")
      admin |> call_tool(@touch, %{"id" => fresh.id}) |> assert_allowed()
      assert stored(fresh.id).acted_in == ctx.site.id

      admin |> call_tool(@touch, %{"id" => ctx.theirs.id}) |> assert_denied()
      assert stored(ctx.theirs.id).acted_in == ctx.other.id
    end

    test "a site that is not a site's id or host, or names no site, is refused", ctx do
      hub = hub(ctx.master, ctx.site)

      for site <- [
            "not a host!",
            Ecto.UUID.generate(),
            "nowhere.example.com",
            String.upcase(ctx.other.id)
          ] do
        assert {:refused, {:invalid, sentence, _table}} =
                 call_tool(hub, @read, on_site(%{}, site))

        assert sentence =~ "site"
      end
    end

    test "a site user who sends site is refused by name, with one warning and one row", ctx do
      hub = hub(ctx.admin, ctx.site)

      log =
        capture_log(fn ->
          hub
          |> call_tool(@create, on_site(%{"input" => %{"title" => "Sneaked"}}, ctx.other))
          |> assert_site_refused()
        end)

      assert length(String.split(log, "sent site to")) == 2

      ctx.stranger
      |> hub(ctx.other)
      |> call_tool(@read, on_site(%{}, ctx.other))
      |> assert_site_refused()

      assert [%HubCall{outcome: :refused, reason: "site"}] =
               HubCall
               |> Ash.read!(tenant: ctx.site.id, authorize?: false)
               |> Enum.filter(&(&1.tool == @create))

      refute Enum.any?(
               Ash.read!(Entry, action: :master_read, authorize?: false),
               &(&1.title == "Sneaked")
             )
    end
  end

  describe "the walls" do
    test "a user of another site finds nothing here and changes nothing here from its own", ctx do
      for name <- [@read, @create, @update],
          do: assert({:refused, :not_found} = ctx.stranger |> hub(ctx.site) |> call_tool(name))

      own = ctx.stranger |> hub(ctx.other)
      refute ctx.mine.id in (own |> call_tool(@read) |> assert_allowed() |> record_ids())

      own
      |> Call.run(@update, %{"id" => ctx.mine.id, "input" => %{"title" => "Taken"}}, asked: true)
      |> assert_denied()

      assert stored(ctx.mine.id).title == "Mine"
    end

    test "staff whose permissions the action's policies certainly refuse do not find its tools, and a call by name is not found; a site user who is not staff finds none",
         ctx do
      staff =
        create_user_with_permissions!(["admin:dashboard:runtime:page"], site_id: ctx.site.id)

      hub = hub(staff, ctx.site)

      refute @create in ledger(Catalog.for(hub, "dev"))
      assert @create in ledger(Catalog.for(hub(ctx.admin, ctx.site), "dev"))

      assert {:refused, :not_found} =
               call_tool(hub, @create, %{"input" => %{"title" => "Not mine to write"}})

      refute Enum.any?(
               Ash.read!(Entry, action: :master_read, authorize?: false),
               &(&1.title == "Not mine to write")
             )

      reader = create_user_with_permissions!([], site_id: ctx.site.id)
      assert ledger(Catalog.for(hub(reader, ctx.site), "dev")) == []
    end

    test "leaving out what the policies refuse reads nothing more", ctx do
      staff =
        create_user_with_permissions!(["admin:dashboard:runtime:page"], site_id: ctx.site.id)

      {_found, refused} = queries(fn -> Catalog.for(hub(staff, ctx.site), "dev") end)
      {_found, allowed} = queries(fn -> Catalog.for(hub(ctx.admin, ctx.site), "dev") end)

      assert length(refused) == length(allowed)
    end

    test "a revoked key reaches no derived tool", ctx do
      key =
        MishkaAutomation.HubClient
        |> Ash.Changeset.for_create(
          :issue,
          %{name: "ledger-agent", group: "dev", read_only: false},
          actor: ctx.admin,
          tenant: ctx.site.id
        )
        |> Ash.create!()

      signed = fn ->
        Plug.Test.conn(:post, "/mcp/dev")
        |> Plug.Conn.assign(:current_site, ctx.site)
        |> Plug.Conn.put_req_header("authorization", "Bearer " <> key.__metadata__.token)
        |> Auth.caller("dev")
      end

      assert {:ok, caller} = signed.()
      caller |> call_tool(@read) |> assert_allowed()

      key
      |> Ash.Changeset.for_update(:revoke, %{why: "lost"}, actor: ctx.admin, tenant: ctx.site.id)
      |> Ash.update!()

      assert {:error, :unauthorized} = signed.()
    end

    test "the action's rule about its input asks only when the input matches, whatever type the value has",
         ctx do
      hub = hub(ctx.admin, ctx.site)

      hub
      |> call_tool(@update, %{"id" => ctx.mine.id, "input" => %{"title" => "Alone"}})
      |> assert_allowed()

      assert stored(ctx.mine.id).title == "Alone"

      for status <- ["final", :final] do
        assert {:asked, %{status: "waiting"}} =
                 call_tool(hub, @update, %{
                   "id" => ctx.mine.id,
                   "input" => %{"title" => "Asked", "status" => status}
                 })
      end

      assert stored(ctx.mine.id).title == "Alone"
    end

    test "a dry run says which rule matched the input", ctx do
      hub = hub(ctx.admin, ctx.site)

      assert {:ok, %{"rule" => %{"cap" => "ask", "source" => "plugin", "when" => when_}}} =
               Call.dry_run(hub, @update, %{
                 "id" => ctx.mine.id,
                 "input" => %{"status" => "final"}
               })

      assert when_ == %{"status" => ["final"]}

      assert {:ok, %{"rule" => %{"cap" => "alone", "when" => nil}}} =
               Call.dry_run(hub, @update, %{"id" => ctx.mine.id, "input" => %{"title" => "T"}})
    end

    test "the site's own rule makes a rule about input stricter for every call, never looser",
         ctx do
      {:ok, _rule} =
        Rules.add(ctx.master, ctx.site.id, %{tool: @update, cap: :ask})

      assert {:asked, %{status: "waiting"}} =
               ctx.admin
               |> hub(ctx.site)
               |> call_tool(@update, %{"id" => ctx.mine.id, "input" => %{"title" => "Asked"}})

      assert stored(ctx.mine.id).title == "Mine"
    end
  end

  describe "one error shape" do
    test "an input the action refuses answers a tool error with the Ash error's code and field",
         ctx do
      assert {:error, %{errors: [%Refused{} = refused]}} =
               HubDoor
               |> Ash.ActionInput.for_action(
                 :call_tool,
                 %{name: @create, arguments: %{"input" => %{"status" => "draft"}}},
                 context: %{hub_caller: hub(ctx.admin, ctx.site)}
               )
               |> Ash.run_action()

      assert %{
               "class" => "invalid",
               "errors" => [
                 %{"code" => "required", "fields" => ["title"], "message" => "Title is required."}
               ]
             } = table = Refused.table_of(refused)

      assert refused |> AshAi.ToToolError.to_tool_error() |> JSON.decode!() == table
    end

    test "a tool not open here answers not_found with where its tools are", ctx do
      staff =
        create_user_with_permissions!(["admin:dashboard:runtime:page"], site_id: ctx.site.id)

      assert {:error, %{errors: [%Refused{} = refused]}} =
               HubDoor
               |> Ash.ActionInput.for_action(:call_tool, %{name: @create, arguments: %{}},
                 context: %{hub_caller: hub(staff, ctx.site)}
               )
               |> Ash.run_action()

      assert %{"class" => "not_found", "errors" => [%{"code" => "not_found", "message" => hint}]} =
               Refused.table_of(refused)

      assert hint =~ "find_tools"
    end
  end

  describe "what describe_tool says and a call answers" do
    test "an input's limits come from Ash and guarded_struct" do
      redirect = Enum.find(Catalog.tools(), &(&1.name == "runtime:redirect:create"))
      inputs = Tool.schema(redirect)["properties"]["input"]["properties"]

      assert %{"enum" => [301, 302, 307, 308], "type" => "integer"} = inputs["status"]
      assert %{"enum" => ["redirect", "rewrite", "gone", "not_found"]} = inputs["kind"]
      assert %{"maxLength" => 2000, "minLength" => 1} = inputs["from_path"]
      assert "from_path" in Tool.schema(redirect)["properties"]["input"]["required"]
    end

    test "a read's limit says the bounds one call takes, answers that many and more, and a limit out of them is refused by them",
         ctx do
      for name <- [@read, "accounts:user:read", "runtime:redirect:read"] do
        tool = named(name)
        most = Tool.page_size(tool)
        limit = tool |> Tool.schema() |> get_in(["properties", "limit"])

        assert %{"minimum" => 1, "maximum" => ^most, "default" => default, "description" => said} =
                 limit

        assert default <= most and said =~ "#{most}"
      end

      most = Call.limit()
      assert Tool.page_size(named(@read)) == most

      for n <- 1..(most + 1), do: entry!(ctx.site.id, "Entry #{n}")
      hub = hub(ctx.admin, ctx.site)

      assert %{"records" => records, "more" => true} =
               hub |> call_tool(@read, %{"limit" => most}) |> assert_allowed()

      assert length(records) == most

      for limit <- [0, most + 1, most * 5] do
        assert {:refused, {:invalid, sentence, _table}} =
                 call_tool(hub, @read, %{"limit" => limit})

        assert sentence == "limit must be a whole number from 1 to #{most}."
      end
    end

    test "a site's caller is never told a tool by its master twin's words, as describe_tool says",
         ctx do
      admin = hub(ctx.admin, ctx.site)
      twins = admin |> Catalog.for("all") |> Enum.filter(&(&1.derived and &1.master_action))

      assert twins != []

      for %{resource: resource, master_action: master} = tool <- twins,
          do:
            refute(
              tool.summary == Ash.Resource.Info.action(resource, master).description,
              tool.name
            )

      said = Enum.find(twins, &(&1.name == "automation:workflow:list")).summary
      assert said =~ "site's people"

      {:ok, %{"summary" => described}} =
        HubDoor
        |> Ash.ActionInput.for_action(:describe_tool, %{name: "automation:workflow:list"},
          context: %{hub_caller: admin}
        )
        |> Ash.run_action()

      assert described == said
    end

    test "a sensitive field is never in a description, an answer or the call log", ctx do
      create = named(@create)
      refute Map.has_key?(Tool.schema(create)["properties"]["input"]["properties"], "secret")
      refute "secret" in Tool.schema(named(@read))["properties"]["fields"]["items"]["enum"]

      hub = hub(ctx.admin, ctx.site)

      %{"id" => id} =
        answer =
        hub
        |> call_tool(@create, %{"input" => %{"title" => "Keeps", "secret" => "s3cr3t-value"}})
        |> assert_allowed()

      refute Map.has_key?(answer, "secret")
      assert stored(id).secret == "s3cr3t-value"

      read = hub |> call_tool(@read, %{}) |> assert_allowed()
      refute inspect(read) =~ "s3cr3t-value"
      refute inspect(Ash.read!(HubCall, authorize?: false, tenant: ctx.site.id)) =~ "s3cr3t-value"
    end
  end

  describe "a dry run" do
    test "picks the action the call would run, on the site it would run on", ctx do
      master = hub(ctx.master, ctx.site)

      assert {:ok, %{"would" => "create", "changes" => %{"title" => "Tried"} = changes}} =
               Call.dry_run(
                 master,
                 @create,
                 on_site(%{"input" => %{"title" => "Tried"}}, ctx.other)
               )

      refute Map.has_key?(changes, "site_id")

      assert {:ok, %{"would" => "update", "record" => id}} =
               Call.dry_run(master, @update, %{
                 "id" => ctx.theirs.id,
                 "input" => %{"title" => "T"}
               })

      assert id == ctx.theirs.id

      admin = hub(ctx.admin, ctx.site)

      assert {:invalid, _sentence} =
               Call.dry_run(admin, @update, %{"id" => ctx.theirs.id, "input" => %{"title" => "T"}})

      assert {:refused, :site} = Call.dry_run(admin, @read, on_site(%{}, ctx.other))
    end
  end

  test "two thousand tools are built once, their words split once, and found without a query",
       ctx do
    hub = hub(ctx.master, ctx.site, group: "all")

    # The node reads the rules people keep into its memory once, on the first call that asks: here,
    # so neither search measured below is that first one.
    Rules.Kept.of(ctx.site.id)
    {_found, before} = queries(fn -> Catalog.find(hub, "all", "copy 1999") end)

    ref = watch_telemetry([Catalog.built_event()])
    :ok = plug_in("hub:tools", HubManyTools)

    {tools, built} = queries(fn -> Catalog.tools() end)
    assert Enum.count(tools, &String.starts_with?(&1.name, "hub_many:")) == 2_000
    assert built == []

    assert_received {[:mishka_cms, :automation_hub, :catalog, :built], ^ref, %{count: count},
                     _meta}

    assert count > 2_000

    many = Enum.find(tools, &(&1.name == "hub_many:entry:read_1999"))
    assert "1999" in many.words.named

    {found, reads} = queries(fn -> Catalog.find(hub, "all", "copy 1999") end)
    assert "hub_many:entry:read_1999" in Enum.map(found, & &1.name)
    assert reads == before

    Catalog.tools()
    refute_received {[:mishka_cms, :automation_hub, :catalog, :built], ^ref, _measures, _meta}
  end
end
