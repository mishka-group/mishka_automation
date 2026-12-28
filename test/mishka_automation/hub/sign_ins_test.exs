# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.SignInsTest do
  @moduledoc """
  A person's agent sign-ins end with their other sessions (`MishkaAutomation.Hub.SignIns`): when
  they change their password, set a first one, choose a new one from a reset link, an admin or a
  master sets one for them, or their site signs them out everywhere. Each says why. Their access keys, another person's sign-ins and a write
  that changes no password leave them as they are.
  """
  # The site's hub switches are the node's settings.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.Hub
  import MishkaCmsCore.Test.Admin

  alias AshAuthentication.Info
  alias AshAuthentication.Strategy.Password
  alias MishkaAutomation.HubClient
  alias MishkaCmsCore.Accounts.{AuthGate, User}
  alias MishkaCmsCore.Install.Extensions
  alias MishkaInstaller.Event.Hook

  setup :serve_localhost!

  setup %{site: site} do
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")

    held = ["admin:dashboard:automation:hub:keys", "admin:dashboard:automation:project"]
    %{person: create_user_with_permissions!(held, site_id: site.id), held: held}
  end

  # An agent of `user` that already called the hub once, so its row is there.
  defp agent!(user, site) do
    token = oauth_sign_in!(user, site.id, "all").access_token
    assert {200, _tools} = listed(token)
    token
  end

  defp listed(token),
    do: build_conn_for_host() |> call_hub(token, "all", "tools/list") |> hub_answer()

  defp agents(user, site) do
    HubClient
    |> Ash.read!(tenant: site.id, authorize?: false)
    |> Enum.filter(&(&1.user_id == user.id and &1.kind == :agent))
  end

  defp write!(user, action, params) do
    user
    |> Ash.Changeset.for_update(action, params, authorize?: false, tenant: user.site_id)
    |> Ash.update!()
  end

  # The person's password as they had it before the test, nil for none.
  defp had_password!(user, password) do
    user
    |> Ash.Changeset.for_update(:update, %{}, authorize?: false, tenant: user.site_id)
    |> Ash.Changeset.force_change_attribute(
      :hashed_password,
      password && Bcrypt.hash_pwd_salt(password)
    )
    |> Ash.update!()
  end

  @new %{password: "another-long-1", password_confirmation: "another-long-1"}

  test "a changed password ends them and says why; the person's keys stay", ctx do
    person =
      had_password!(ctx.person, "the-old-one-1")

    token = agent!(person, ctx.site)
    key = hub_key!(group: "all", actor: person, tenant: ctx.site.id)

    other = create_user_with_permissions!(ctx.held, site_id: ctx.site.id)
    theirs = agent!(other, ctx.site)

    write!(person, :change_password, Map.put(@new, :current_password, "the-old-one-1"))

    assert [%{revoked_at: %DateTime{}, revoked_why: why}] = agents(person, ctx.site)
    assert why =~ "Its person has a new password."
    assert {401, _refused} = listed(token)
    assert {200, _tools} = listed(key.__metadata__.token)
    assert {200, _tools} = listed(theirs)
  end

  test "a first password ends them, and a write that sets none does not", ctx do
    person = had_password!(ctx.person, nil)
    token = agent!(person, ctx.site)

    person = write!(person, :update, %{name: "Ada"})
    assert {200, _tools} = listed(token)

    write!(person, :set_password, @new)
    assert [%{revoked_why: "" <> _why}] = agents(person, ctx.site)
    assert {401, _refused} = listed(token)
  end

  test "a new password from a reset link ends them", ctx do
    person = had_password!(ctx.person, "the-old-one-1")
    token = agent!(person, ctx.site)

    {:ok, reset} =
      User |> Info.strategy!(:password) |> Password.reset_token_for(person)

    write!(person, :reset_password_with_token, Map.put(@new, :reset_token, reset))

    assert [%{revoked_why: why}] = agents(person, ctx.site)
    assert why =~ "Its person has a new password."
    assert {401, _refused} = listed(token)
  end

  test "a password somebody else sets ends them, an admin of the site or a master", ctx do
    admin = create_user_with_permissions!(["admin:dashboard:*"], site_id: ctx.site.id)
    master = create_user_with_permissions!(["*"])

    for {setter, action} <- [{admin, :tenant_update}, {master, :master_form_update}] do
      tenant = if action == :tenant_update, do: ctx.site.id
      person = create_user_with_permissions!(ctx.held, site_id: ctx.site.id)
      token = agent!(person, ctx.site)

      set! =
        &(person
          |> Ash.Resource.put_metadata(:tenant, tenant)
          |> Ash.Changeset.for_update(action, &1, actor: setter, tenant: tenant)
          |> Ash.update!())

      set!.(%{name: "Ada"})
      assert {200, _tools} = listed(token)

      set!.(@new)
      assert [%{revoked_why: why}] = agents(person, ctx.site)
      assert why =~ "Somebody else set a new password for its person."
      assert {401, _refused} = listed(token)
    end
  end

  test "signed out everywhere by the site ends them", ctx do
    token = agent!(ctx.person, ctx.site)
    :ok = AuthGate.sign_out(ctx.person, ctx.site.id)

    assert [%{revoked_why: why}] = agents(ctx.person, ctx.site)
    assert why =~ "Its person was signed out everywhere."
    assert {401, _refused} = listed(token)
  end

  test "an account that is removed opens nothing any more, though nobody is told", ctx do
    token = agent!(ctx.person, ctx.site)
    Ash.destroy!(ctx.person, action: :destroy, authorize?: false, tenant: ctx.site.id)
    assert {401, _refused} = listed(token)
  end

  # As the CMS tells it, by hand, for each reason it gives.
  defp told!(user, reason) do
    data = %{user_id: user.id, site_id: user.site_id, reason: reason}
    Hook.call("auth:account:signed_out", data, return: false)
  end

  test "an account the CMS says is signed out ends them with its reason, once; keys stay", ctx do
    token = agent!(ctx.person, ctx.site)
    key = hub_key!(group: "all", actor: ctx.person, tenant: ctx.site.id)
    told!(ctx.person, :set_by_admin)

    assert [%{revoked_at: at, revoked_why: why}] = agents(ctx.person, ctx.site)
    assert why =~ "Somebody else set a new password for its person."
    assert {401, _refused} = listed(token)
    assert {200, _tools} = listed(key.__metadata__.token)

    told!(ctx.person, :sign_in_closed)
    :ok = AuthGate.sign_out(ctx.person, ctx.site.id)
    assert [%{revoked_at: ^at, revoked_why: ^why}] = agents(ctx.person, ctx.site)
  end

  test "each reason the CMS gives is said", ctx do
    for {reason, words} <- [
          password_changed: "Its person has a new password.",
          first_password: "Its person has a new password.",
          password_reset: "Its person has a new password.",
          password_removed: "The password of its person was removed.",
          sign_in_closed: "Its person was signed out everywhere.",
          one_of_later: "Its person was signed out everywhere."
        ] do
      person = create_user_with_permissions!(ctx.held, site_id: ctx.site.id)
      agent!(person, ctx.site)
      told!(person, reason)
      assert [%{revoked_why: why}] = agents(person, ctx.site)
      assert why =~ words
    end
  end

  test "a master's end on every site they signed in to, with one read when there is none", ctx do
    master = create_user_with_permissions!(["admin:dashboard:*"])

    {_ended, tables} =
      queries(fn -> MishkaAutomation.Hub.SignIns.end_all(master.id, :password) end)

    assert tables == ["mishka_automation_hub_clients"]

    token = agent!(master, ctx.site)
    :ok = AuthGate.sign_out(master, nil)
    assert {401, _refused} = listed(token)
  end
end
