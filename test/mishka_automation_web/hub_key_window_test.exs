# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubKeyWindowTest do
  @moduledoc """
  The New access key window on an MCP the site made: opened from the MCP's page it is for that MCP
  alone, and a refused save never moves the key to another; "It acts as" offers only the people
  who may use the MCP, by its access; a person who may not reads why and the way out as soon as
  they are picked; the MCP's People tab lists a master's key beside the site's, as its badge
  counts them; and the key form and "Change its access" choose how the key's tools are sent.
  """
  use MishkaAutomation.Test.HubPageCase

  import MishkaAutomation.ConnCase, only: [settled: 1]

  require Ash.Query

  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomation.Hub.{Auth, Caller, Catalog, Numbers}
  alias MishkaAutomation.Hub.Page.McpPage
  alias MishkaAutomation.HubClient
  alias MishkaAutomation.Resources.Validations.HubGroup
  alias MishkaAutomation.Test.Hub
  alias MishkaAutomationWeb.Pickers
  alias MishkaCmsCore.Accounts.User

  @staff "admin:dashboard:automation:project"
  @group_box "[id^=search-select-hub-key-form][id$=-group]"
  @person_box "[id^=search-select-hub-key-form][id$=-user_id]"

  defp mcp!(ctx, access),
    do:
      Hub.hub_mcp!(
        key: "popon",
        name: "Popon",
        tools: ["workflows.read"],
        access: access,
        actor: ctx.site_admin,
        tenant: ctx.site.id
      )

  defp access!(ctx, mcp, access) do
    mcp
    |> Ash.Changeset.for_update(:edit, %{access: access},
      actor: ctx.site_admin,
      tenant: ctx.site.id
    )
    |> Ash.update!()
  end

  defp staff!(ctx), do: create_user_with_permissions!([@staff], site_id: ctx.site.id)
  defp buyer!(ctx), do: create_user_with_permissions!([], site_id: ctx.site.id)

  defp new_key(conn, page, subject) do
    {:ok, view, _html} = open_hub(conn, page, subject, (page == :mcp && [tab: "keys"]) || [])

    press =
      (page == :mcp && "[data-testid=hub-mcp-new-key]") ||
        "[data-testid=hub-head-automation\\.hub\\.new_key]"

    view |> element(press) |> render_click()
    render_async(view)
    view
  end

  defp pick(view, person) do
    view
    |> element(@person_box)
    |> render_hook("relation_select", %{
      "filter" => "user_id",
      "id" => person.id,
      "label" => to_string(person.email)
    })
  end

  defp save(view, name, input) do
    view
    |> form("[id^=hub-key-form] form")
    |> render_submit(%{"form" => Map.merge(%{"name" => name, "calls_a_minute" => "60"}, input)})
  end

  defp text(view, selector) do
    view
    |> element(selector)
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
    |> unmarked()
  end

  defp key_named(ctx, name) do
    HubClient
    |> Ash.Query.filter(name == ^name)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
  end

  defp offered(ctx, viewer, key) do
    User
    |> Ash.Query.new()
    |> Pickers.key_people(%{
      current_user: viewer,
      defaults: %{site_id: ctx.site.id},
      field_values: %{group: key}
    })
    |> Ash.read!(tenant: nil, authorize?: false)
    |> MapSet.new(& &1.id)
  end

  defp may_use(ctx, people, key) do
    group = Catalog.group(ctx.site.id, key)

    for person <- people,
        {:ok, caller} = Caller.builder(%{user: loaded(person), site_id: ctx.site.id, group: key}),
        Auth.may_use?(caller, group),
        into: MapSet.new(),
        do: person.id
  end

  defp loaded(person),
    do: Ash.load!(person, [permissions: [:name]], tenant: nil, authorize?: false)

  describe "opened from an MCP's page" do
    test "the MCP is that one, a badge instead of a select, and a refused save keeps it", ctx do
      mcp!(ctx, :staff)
      buyer = buyer!(ctx)
      staff = staff!(ctx)
      view = new_key(ctx.site_admin_conn, :mcp, "popon")

      refute has_element?(view, @group_box)
      assert has_element?(view, "[data-testid=hub-key-fixed-mcp][data-mcp=Popon]", "1 tool")

      assert text(view, "[data-testid=hub-key-fixed-mcp]") =~
               "This key is for Popon only. Start from the hub to make a key for another MCP."

      pick(view, buyer)
      save(view, "ooii", %{"group" => "all"})

      refute key_named(ctx, "ooii")
      refute has_element?(view, @group_box)
      assert has_element?(view, "[data-testid=hub-key-fixed-mcp][data-mcp=Popon]")

      pick(view, staff)
      save(view, "ooii", %{"group" => "all"})

      assert %HubClient{group: "popon", user_id: user_id} = key_named(ctx, "ooii")
      assert user_id == staff.id
    end

    test "a master on All sites finds the Site the MCP's own, and a save keeps it", ctx do
      mcp!(ctx, :staff)
      other = create_site!()
      master = MishkaCmsCore.Test.Admin.create_admin(unique_email("all-sites"))

      conn =
        MishkaCmsCore.Test.Admin.log_in(MishkaCmsCore.Test.Admin.build_conn_for_host(), master)

      {:ok, view, _html} = open_hub(conn, :mcp, "popon", site: ctx.site.id, tab: "keys")
      view |> element("[data-testid=hub-mcp-new-key]") |> render_click()
      render_async(view)

      assert has_element?(
               view,
               "[id^=search-select-hub-key-form][id$=-site_id] input[role=combobox][disabled]"
             )

      save(view, "master-popon", %{"site_id" => other.id, "group" => "all"})

      assert %HubClient{group: "popon", site_id: site_id} = key_named(ctx, "master-popon")
      assert site_id == ctx.site.id
    end

    test "on the hub the MCP stays a choice", ctx do
      mcp!(ctx, :staff)
      view = new_key(ctx.site_admin_conn, :hub, nil)

      assert has_element?(view, @group_box <> " input[role=combobox]")
      refute has_element?(view, @group_box <> " input[role=combobox][disabled]")
    end
  end

  describe "a person who may not use the MCP" do
    test "reads why and the way out as soon as they are picked, under It acts as", ctx do
      mcp!(ctx, :staff)
      buyer = buyer!(ctx)
      view = new_key(ctx.site_admin_conn, :mcp, "popon")

      pick(view, buyer)

      words = text(view, "[id^=hub-key-form][id$=-field-user_id]")
      assert words =~ "Popon is for staff;"
      assert words =~ "Pick a person who is, or change Popon's access."

      pick(view, staff!(ctx))
      refute text(view, "[id^=hub-key-form][id$=-field-user_id]") =~ "Popon is for staff;"
    end

    test "reads it for a built-in MCP too, whose way out is another MCP, and no key is made",
         ctx do
      buyer = buyer!(ctx)
      view = new_key(ctx.site_admin_conn, :hub, nil)
      pick(view, buyer)

      words = text(view, "[id^=hub-key-form][id$=-field-user_id]")
      assert words =~ "Read only is for staff;"
      assert words =~ "Pick a person who is, or an MCP that lets"

      save(view, "buyer-key", %{"group" => "read"})
      refute key_named(ctx, "buyer-key")
      assert text(view, "[id^=hub-key-form][id$=-field-user_id]") =~ "Read only is for staff;"
    end

    test "gets no key on a built-in MCP for staff, from a master or an admin, and one on My account once the site lets its users in",
         ctx do
      buyer = buyer!(ctx)
      :ok = Hub.close_to_site_users!(ctx.site.id)

      make = fn action, actor, group ->
        HubClient
        |> Ash.Changeset.for_create(
          action,
          %{name: "k#{System.unique_integer([:positive])}", group: group, user_id: buyer.id}
          |> Map.merge((action == :master_issue && %{site_id: ctx.site.id}) || %{}),
          actor: actor,
          tenant: (action == :issue && ctx.site.id) || nil
        )
        |> Ash.create()
      end

      for {action, actor} <- [issue: ctx.site_admin, master_issue: ctx.master] do
        for %{key: key, open_to: open_to} <- Catalog.groups(), open_to != :site_user do
          assert {:error, %Ash.Error.Invalid{errors: errors}} = make.(action, actor, key)
          assert Enum.any?(errors, &(&1.field == :user_id))
        end

        assert {:error, %Ash.Error.Invalid{}} = make.(action, actor, "account")
      end

      :ok = Hub.open_to_site_users!(ctx.site.id)

      for {action, actor} <- [issue: ctx.site_admin, master_issue: ctx.master] do
        assert {:ok, %HubClient{group: "account", read_only: true}} =
                 make.(action, actor, "account")
      end
    end

    test "a save names the cause by the MCP's access", ctx do
      buyer = buyer!(ctx)
      staff = staff!(ctx)

      refused = fn person ->
        {:error, %Ash.Error.Invalid{errors: errors}} =
          HubClient
          |> Ash.Changeset.for_create(
            :issue,
            %{name: "k#{System.unique_integer([:positive])}", group: "popon", user_id: person.id},
            actor: ctx.site_admin,
            tenant: ctx.site.id
          )
          |> Ash.create()

        assert [%{field: :user_id, message: message}] = errors
        unmarked(message)
      end

      mcp = mcp!(ctx, :staff)
      assert refused.(buyer) =~ "Popon is for staff;"

      mcp = access!(ctx, mcp, :people)
      assert refused.(staff) =~ "is not on Popon's People list. Add them on its People tab."

      access!(ctx, mcp, :everyone)
      Hub.close_to_site_users!(ctx.site.id)
      assert refused.(buyer) =~ "this site does not let its users into Popon."

      for reason <- [:not_staff, :not_listed, :site_users_off] do
        refute HubGroup.refused(reason, "Ann", "Popon") == HubGroup.refused(:gone, "Ann", "Popon")
      end
    end
  end

  describe "It acts as" do
    test "offers, for each access, exactly those who may use the MCP", ctx do
      buyer = buyer!(ctx)
      staff = staff!(ctx)
      listed_buyer = buyer!(ctx)
      wildcard = create_user_with_permissions!(["admin:*"], site_id: ctx.site.id)
      people = [buyer, staff, listed_buyer, wildcard, ctx.site_admin]
      ids = MapSet.new(people, & &1.id)

      mcp = mcp!(ctx, :staff)

      check = fn ->
        assert MapSet.intersection(offered(ctx, ctx.site_admin, "popon"), ids) ==
                 may_use(ctx, people, "popon")
      end

      check.()
      refute MapSet.member?(offered(ctx, ctx.site_admin, "popon"), buyer.id)
      assert MapSet.member?(offered(ctx, ctx.site_admin, "popon"), wildcard.id)

      mcp = access!(ctx, mcp, :people)
      Hub.hub_mcp_person!(mcp, listed_buyer, actor: ctx.site_admin)
      Hub.hub_mcp_person!(mcp, staff, actor: ctx.site_admin)

      for switch <- [&Hub.close_to_site_users!/1, &Hub.open_to_site_users!/1] do
        :ok = switch.(ctx.site.id)
        check.()
      end

      assert MapSet.member?(offered(ctx, ctx.site_admin, "popon"), listed_buyer.id)
      refute MapSet.member?(offered(ctx, ctx.site_admin, "popon"), buyer.id)

      access!(ctx, mcp, :everyone)

      for switch <- [&Hub.close_to_site_users!/1, &Hub.open_to_site_users!/1] do
        :ok = switch.(ctx.site.id)
        check.()
      end

      assert MapSet.member?(offered(ctx, ctx.site_admin, "popon"), buyer.id)
    end

    test "a master sees the masters, a site admin never; another site's people never", ctx do
      mcp!(ctx, :staff)
      other = create_site!()
      elsewhere = create_user_with_permissions!([@staff], site_id: other.id)

      refute MapSet.member?(offered(ctx, ctx.site_admin, "popon"), ctx.master.id)
      assert MapSet.member?(offered(ctx, ctx.master, "popon"), ctx.master.id)
      refute MapSet.member?(offered(ctx, ctx.master, "popon"), elsewhere.id)
    end

    test "a built-in MCP offers the site's people as before", ctx do
      buyer = buyer!(ctx)
      assert MapSet.member?(offered(ctx, ctx.site_admin, "read"), buyer.id)
    end
  end

  describe "the People tab" do
    test "lists a master's key beside the site's, as the badge counts them", ctx do
      mcp!(ctx, :staff)
      hub_key!(ctx, name: "admin-popon", group: "popon")

      hub_key!(ctx,
        actor: ctx.master,
        name: "master-popon",
        group: "popon",
        site_id: ctx.site.id
      )

      {:ok, view} = McpPage.read(ctx.site_admin, "popon")
      users = McpPage.users(view)

      assert users |> Enum.map(& &1.user.id) |> Enum.sort() ==
               Enum.sort([ctx.site_admin.id, ctx.master.id])

      assert {:ok, %{"popon" => %{people: 2}}} = Numbers.by_group(ctx.site.id, ["popon"])

      {:ok, page, _html} = open_hub(ctx.site_admin_conn, :mcp, "popon", tab: "people")

      rows =
        page
        |> settled()
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-testid=hub-mcp-user]")

      assert Enum.count(rows) == 2
      assert LazyHTML.text(rows) =~ "A master"
      assert LazyHTML.text(rows) =~ to_string(ctx.site_admin.email)
      refute LazyHTML.text(rows) =~ to_string(ctx.master.email)
    end
  end

  describe "how its tools are sent" do
    @cards ~s(input[type=radio][name="form[list_mode]"])

    test "the key form starts as its MCP says, and a pick is kept", ctx do
      view = new_key(ctx.site_admin_conn, :hub, nil)

      assert has_element?(view, @cards <> ~s([value=""][checked]))
      assert has_element?(view, @cards <> ~s([value="search"]))
      assert has_element?(view, @cards <> ~s([value="full"]))

      save(view, "as-its-mcp", %{"group" => "read"})
      assert %HubClient{list_mode: nil} = key_named(ctx, "as-its-mcp")

      view = new_key(ctx.site_admin_conn, :hub, nil)
      save(view, "always-full", %{"group" => "read", "list_mode" => "full"})
      assert %HubClient{list_mode: :full} = key_named(ctx, "always-full")
    end

    test "Change its access opens with the key's choice and saves a new one", ctx do
      key =
        Hub.hub_key!(
          name: "chosen",
          group: "read",
          list_mode: :full,
          actor: ctx.site_admin,
          tenant: ctx.site.id
        )

      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, key)
      view |> element("[data-testid=hub-client-head-change_scope]") |> render_click()
      render_async(view)

      assert has_element?(view, "[id^=hub-scope-form] " <> @cards <> ~s([value="full"][checked]))

      view
      |> form("[id^=hub-scope-form] form")
      |> render_submit(%{"form" => %{"list_mode" => "search", "why" => "The list is too long"}})

      assert %HubClient{list_mode: :search} = key_named(ctx, "chosen")

      assert {:ok, %{tool_group: %{mode: :search}}} =
               ctx |> key_named("chosen") |> Auth.caller_of()
    end

    test "the key of someone who holds more keeps its group, whatever a form sends", ctx do
      wider = create_user_with_permissions!(["*"], site_id: ctx.site.id)
      key = Hub.hub_key!(name: "wider", group: "read", actor: wider, tenant: ctx.site.id)

      {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, key)
      view |> element("[data-testid=hub-client-head-change_scope]") |> render_click()
      render_async(view)

      assert has_element?(view, "#hub-scope-window", words("you can only make it do less"))

      view
      |> form("[id^=hub-scope-form] form")
      |> render_submit(%{"form" => %{"group" => "content", "why" => "Posts too"}})

      assert %HubClient{group: "read"} = kept = key_named(ctx, "wider")

      assert {:error, refused} =
               kept
               |> Ash.Changeset.for_update(:change_scope, %{group: "content", why: "Posts too"},
                 actor: ctx.site_admin,
                 tenant: ctx.site.id
               )
               |> Ash.update()

      assert Exception.message(refused) =~ "A key may act only as you"
    end
  end
end
