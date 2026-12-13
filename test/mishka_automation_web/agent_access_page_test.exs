# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AgentAccessPageTest do
  @moduledoc """
  The "Agent access" block of a person's account (#176), drawn as the CMS draws it: a visitor is
  asked to sign in, a closed site says so, and a signed-in person makes, rotates and revokes their
  own keys, answers their own agents' cards and sees the page follow their own changes only.
  """
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.Hub
  import Phoenix.LiveViewTest

  alias MishkaAutomation.{HubClient, Wait}
  alias MishkaAutomation.Test.AgentAccessPage
  alias MishkaCmsCore.Install.Extensions

  setup do
    site = create_site!()
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    member = create_user_with_permissions!([], site_id: site.id)
    %{site: site, member: member}
  end

  test "the installed page lets a plain signed-in member in and keeps a visitor out", ctx do
    assert :ok = AgentAccessPage.admit(ctx.member, ctx.site)
    assert {:refused, :signed_in_only} = AgentAccessPage.admit(nil, ctx.site)
  end

  test "a visitor is asked to sign in, and a closed site says so", ctx do
    {:ok, view, _html} = AgentAccessPage.open(nil, ctx.site)
    assert has_element?(view, "[data-agent-access=signed-out]")

    {:ok, view, _html} = AgentAccessPage.open(ctx.member, ctx.site)
    render_async(view)
    assert has_element?(view, "[data-agent-access=closed]")
    refute has_element?(view, "[data-agent-access=new]")
  end

  test "a person makes a key, sees it once, rotates and revokes it", ctx do
    :ok = open_to_site_users!(ctx.site.id)
    {:ok, view, _html} = AgentAccessPage.open(ctx.member, ctx.site)
    render_async(view)

    view
    |> form("[data-agent-access=new] form", key: %{name: "laptop", days: "30"})
    |> render_submit()

    render_async(view)
    assert view |> element("[data-agent-access=token-value]") |> render() =~ "mhub_"
    assert [key] = Ash.read!(HubClient, actor: ctx.member, tenant: ctx.site.id)
    assert has_element?(view, "[data-key='#{key.id}'][data-state=live]")

    view |> element("[data-key='#{key.id}'] button", "Rotate") |> render_click()
    render_async(view)
    assert has_element?(view, "[data-agent-access=token-value]")

    view |> element("[data-agent-access=token] button") |> render_click()
    refute has_element?(view, "[data-agent-access=token-value]")

    view |> element("[data-key='#{key.id}'] button", "Revoke") |> render_click()
    render_async(view)
    assert has_element?(view, "[data-key='#{key.id}'][data-state=revoked]")
  end

  test "a key's row names its tool group, never the group's key", ctx do
    :ok = open_to_site_users!(ctx.site.id)

    manager =
      create_user_with_permissions!(["admin:dashboard:automation:hub:manage"],
        site_id: ctx.site.id
      )

    key =
      hub_key!(
        name: "builder",
        group: "dev",
        user_id: ctx.member.id,
        actor: manager,
        tenant: ctx.site.id
      )

    {:ok, view, _html} = AgentAccessPage.open(ctx.member, ctx.site)
    render_async(view)

    row = view |> element("[data-key='#{key.id}']") |> render() |> LazyHTML.from_fragment()
    text = row |> LazyHTML.text() |> unmarked()

    assert text =~ "Automation"
    refute text =~ ~r/·\s*dev\s*·/
  end

  test "a refusal shows its sentence and writes nothing", ctx do
    :ok = open_to_site_users!(ctx.site.id)
    {:ok, view, _html} = AgentAccessPage.open(ctx.member, ctx.site)
    render_async(view)

    view
    |> form("[data-agent-access=new] form", key: %{name: "long", days: "999"})
    |> render_submit()

    assert has_element?(view, "[data-agent-access=field-error][data-field=days]")
    assert has_element?(view, "input[name='key[days]'][aria-invalid=true]")
    refute has_element?(view, "[data-agent-access=errors]")
    assert Ash.read!(HubClient, actor: ctx.member, tenant: ctx.site.id) == []
  end

  test "the New key line names the keys in use, the site's most and its longest life", ctx do
    :ok = open_to_site_users!(ctx.site.id)
    own_hub_key!(actor: ctx.member, tenant: ctx.site.id)
    {:ok, view, _html} = AgentAccessPage.open(ctx.member, ctx.site)
    render_async(view)

    assert has_element?(
             view,
             "[data-agent-access=new] p",
             words("1 of 3 keys in use. A key reads only, as you, and lasts at most 90 days.")
           )
  end

  test "the New key form leaves its checks to the app, its limits kept as hints", ctx do
    :ok = open_to_site_users!(ctx.site.id)
    {:ok, view, _html} = AgentAccessPage.open(ctx.member, ctx.site)
    render_async(view)

    assert has_element?(view, "form#automation-agent-access-new[novalidate]")
    assert has_element?(view, "input[name='key[name]'][maxlength='80']")
    assert has_element?(view, "input[name='key[days]'][min='1'][max='90']")
  end

  test "a form sent past the browser's checks shows one sentence a field and makes no key", ctx do
    :ok = open_to_site_users!(ctx.site.id)
    {:ok, view, _html} = AgentAccessPage.open(ctx.member, ctx.site)
    render_async(view)

    for {key, field, sentence} <- [
          {%{name: "laptop", days: "999"}, "days", "A key here lasts from 1 to 90 days."},
          {%{name: "laptop", days: "0"}, "days", "A key here lasts from 1 to 90 days."},
          {%{name: "laptop", days: "-1"}, "days", "A key here lasts from 1 to 90 days."},
          {%{name: "", days: "30"}, "name", "Give the key a name of at most 80 characters."}
        ] do
      view |> form("[data-agent-access=new] form", key: key) |> render_submit()

      assert shown_errors(view) == [{field, sentence}], "#{inspect(key)}"
      assert has_element?(view, "input[name='key[#{field}]'][aria-invalid=true]")
      refute has_element?(view, "[data-agent-access=errors]")
    end

    assert Ash.read!(HubClient, actor: ctx.member, tenant: ctx.site.id) == []

    view
    |> form("[data-agent-access=new] form", key: %{name: "laptop", days: "30"})
    |> render_submit()

    assert shown_errors(view) == []
    refute has_element?(view, "[aria-invalid=true]")
  end

  test "the person answers their own agent's card, and the page follows only their changes",
       ctx do
    other = create_user_with_permissions!([], site_id: ctx.site.id)
    {:ok, view, _html} = AgentAccessPage.open(ctx.member, ctx.site)
    render_async(view)
    refute has_element?(view, "[data-agent-access=ask]")

    theirs = card!(ctx, other)
    mine = card!(ctx, ctx.member)
    render_async(view)

    assert has_element?(view, "#agent-access [data-card='#{mine.id}']"),
           "the block redrawn by the live change keeps the id the page gave it"

    refute has_element?(view, "[data-card='#{theirs.id}']")

    view |> element("[data-card='#{mine.id}'] button", "Allow once") |> render_click()
    render_async(view)

    refute has_element?(view, "[data-agent-access=ask]")

    assert %Wait{state: :answered} =
             Ash.get!(Wait, mine.id, authorize?: false, tenant: ctx.site.id)
  end

  defp card!(ctx, person) do
    people = ["user:" <> person.id]
    until = DateTime.add(DateTime.utc_now(), 1, :hour)

    Wait
    |> Ash.Changeset.for_create(
      :open_hub,
      %{
        decision: %{"title" => "Agent asks", "tool" => "account:read", "answered_by" => people},
        title: "Agent asks",
        asked: people,
        until: until,
        remind_at: until
      },
      tenant: ctx.site.id,
      authorize?: false
    )
    |> Ash.create!()
  end

  defp shown_errors(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-agent-access=field-error]")
    |> Enum.map(fn error ->
      {error |> LazyHTML.attribute("data-field") |> hd(),
       error |> LazyHTML.text() |> unmarked() |> String.trim()}
    end)
  end
end
