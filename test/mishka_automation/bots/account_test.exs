# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.AccountTest do
  @moduledoc """
  The account of a bot (`MishkaAutomation.Bots.Account`): nobody gets in as it, whatever an admin
  writes on it in Users, no email leaves for it, it never becomes a master's, and what acts as it ends
  with it. Each way in is first shown to work for a person's account made the same way.
  """
  use MishkaAutomation.Test.Case, async: false

  import ExUnit.CaptureLog

  require Ash.Query

  alias Ash.Changeset
  alias AshAuthentication.{Info, Jwt, Strategy}
  alias AshAuthentication.Strategy.{MagicLink, Password}
  alias MishkaAutomation.Bot
  alias MishkaAutomation.Bots.Account
  alias MishkaAutomation.{HubClient, Provision}
  alias MishkaCmsCore.Accounts.AuthGate
  alias MishkaCmsCore.Accounts.{SecondFactor, User}
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Settings
  alias MishkaCmsCore.Test.EventCannotRun
  alias MishkaInstaller.Event.EventHandler

  @password "a-long-Password-1"

  defmodule Caught do
    @moduledoc "Hands the test each email before anything stops it."
    use MishkaInstaller.Event.Hook, event: "mail:deliver:before"

    @impl true
    def call(data) do
      send(__MODULE__, {:mail, data.purpose, data.email})
      {:reply, data}
    end
  end

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(["*"], site_id: site.id)
    master = create_user_with_permissions!(["*"], site_id: nil)
    Provision.install(site.id, admin)
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")

    :ok = Swoosh.TestAssertions.set_swoosh_global()
    flushed()
    %{site: site, admin: admin, master: master}
  end

  # The confirmation emails of the people above.
  defp flushed do
    receive do
      {:email, _email} -> flushed()
    after
      0 -> :ok
    end
  end

  defp bot!(ctx, params \\ %{}) do
    %{name: "Site helper", job: "Answers from the notes.", tools: ["knowledge.search"]}
    |> Map.merge(params)
    |> MishkaAutomation.make_bot!(actor: ctx.admin, tenant: ctx.site.id, load: [:account])
  end

  defp account(bot), do: Ash.get!(User, bot.account_id, authorize?: false, tenant: bot.site_id)

  defp kept(user), do: Ash.get!(User, user.id, authorize?: false, tenant: user.site_id)

  # An admin of the site writes a real address and a password on an account in Users.
  defp opened_in_users(user, admin, address) do
    user
    |> Changeset.for_update(
      :tenant_update,
      %{email: address, password: @password, password_confirmation: @password},
      actor: admin,
      tenant: user.site_id
    )
    |> Ash.update!()
  end

  # The same on a bot's account, written past the core's actions, so it is there when a way in is
  # tried: `MishkaAutomation.Hooks.BotPassword` takes one an admin writes.
  defp dressed!(ctx, params, address) do
    ctx
    |> bot!(params)
    |> account()
    |> Ash.Seed.update!(%{email: address, hashed_password: Bcrypt.hash_pwd_salt(@password)})
  end

  # Made the way the account of a bot is.
  defp made!(ctx, address) do
    User
    |> Changeset.for_create(:create, %{email: address}, tenant: ctx.site.id, authorize?: false)
    |> Ash.create!()
  end

  defp person!(ctx, address), do: ctx |> made!(address) |> opened_in_users(ctx.admin, address)

  defp strategy(name), do: Info.strategy!(User, name)

  defp by_password(user) do
    User
    |> Ash.Query.for_read(
      :sign_in_with_password,
      %{email: to_string(user.email), password: @password},
      tenant: user.site_id
    )
    |> Ash.read_one()
  end

  defp by_link(user) do
    {:ok, token} =
      :magic_link |> strategy() |> MagicLink.request_token_for(user, tenant: user.site_id)

    User
    |> Ash.Query.for_read(:sign_in_with_magic_link, %{token: token}, tenant: user.site_id)
    |> Ash.read_one()
  end

  defp by_sign_in_token(user) do
    {:ok, token, _claims} =
      Jwt.token_for_user(user, %{}, purpose: :sign_in, tenant: user.site_id)

    :password
    |> strategy()
    |> Strategy.action(:sign_in_with_token, %{"token" => token}, tenant: user.site_id)
  end

  defp by_provider(user) do
    :provider
    |> strategy()
    |> Map.put(:__connection_id__, "github")
    |> Strategy.action(
      :register,
      %{
        user_info: %{
          "sub" => "#{user.id}",
          "email" => to_string(user.email),
          "email_verified" => true
        },
        oauth_tokens: %{"access_token" => "token"}
      },
      tenant: user.site_id
    )
  end

  # The code step of a provider's sign-in, for an account that has an authenticator.
  defp by_second_factor(user) do
    secret = NimbleTOTP.secret()

    user =
      user
      |> Changeset.for_update(:update, %{}, tenant: user.site_id, authorize?: false)
      |> Changeset.force_change_attribute(:totp_secret, secret)
      |> Ash.update!()

    {:ok, token} = SecondFactor.Pending.token(user)

    User
    |> Ash.Query.for_read(
      :sign_in_with_second_factor,
      %{token: token, totp_code: NimbleTOTP.verification_code(secret)},
      tenant: user.site_id
    )
    |> Ash.read_one()
  end

  defp by_reset(user) do
    {:ok, token} = :password |> strategy() |> Password.reset_token_for(user)

    :password
    |> strategy()
    |> Strategy.action(
      :reset,
      %{
        "reset_token" => token,
        "password" => @password <> "2",
        "password_confirmation" => @password <> "2"
      },
      tenant: user.site_id
    )
  end

  defp by_api_reset(user) do
    {:ok, token} = :password |> strategy() |> Password.reset_token_for(user)

    User
    |> Ash.ActionInput.for_action(
      :reset_password_api,
      %{
        reset_token: token,
        password: @password <> "3",
        password_confirmation: @password <> "3"
      },
      tenant: user.site_id
    )
    |> Ash.run_action()
  end

  @ways [:password, :link, :sign_in_token, :provider, :reset, :api_reset, :second_factor]

  defp try_way(:password, user), do: by_password(user)
  defp try_way(:link, user), do: by_link(user)
  defp try_way(:sign_in_token, user), do: by_sign_in_token(user)
  defp try_way(:provider, user), do: by_provider(user)
  defp try_way(:reset, user), do: by_reset(user)
  defp try_way(:api_reset, user), do: by_api_reset(user)
  defp try_way(:second_factor, user), do: by_second_factor(user)

  defp in?(result), do: match?({:ok, %User{}}, result)

  test "every way in opens for a person and stays shut for a bot with an address and a password",
       ctx do
    {:ok, _} = Settings.put("auth.social.register", true, site_id: ctx.site.id)

    for way <- @ways do
      person = person!(ctx, "person-#{way}@example.com")
      dressed = dressed!(ctx, %{name: "Helper #{way}"}, "helper-#{way}@example.com")

      assert in?(try_way(way, person)), "#{way} does not open for a person, so it proves nothing"
      refute in?(try_way(way, dressed)), "#{way} let somebody in as a bot"
    end
  end

  test "a site that always allows an address or a permission opens nothing for a bot", ctx do
    dressed = dressed!(ctx, %{}, "helper@example.com")

    {:ok, _} = Settings.put("auth.allowed_emails", ["helper@example.com"], site_id: ctx.site.id)
    {:ok, _} = Settings.put("auth.allowed_permissions", ["*"], site_id: ctx.site.id)

    refute in?(by_password(dressed))

    for action <- AuthGate.actions(), who <- [%{user: dressed}, %{email: "helper@example.com"}] do
      refute AuthGate.allowed?(action, ctx.site.id, who)
    end
  end

  test "a password an admin or a master writes on it in Users is gone once saved", ctx do
    account = ctx |> bot!() |> account()
    opened_in_users(account, ctx.admin, "helper@example.com")

    assert %{hashed_password: nil, email: email} = kept(account)
    assert to_string(email) == "helper@example.com"

    account
    |> Ash.Resource.put_metadata(:tenant, nil)
    |> Changeset.for_update(
      :master_form_update,
      %{password: @password, password_confirmation: @password},
      actor: ctx.master
    )
    |> Ash.update!()

    assert %{hashed_password: nil} = kept(account)
    assert %{hashed_password: "$2" <> _hash} = kept(person!(ctx, "person@example.com"))
  end

  test "while the plugins of the gate cannot run, every way in is shut", ctx do
    dressed = dressed!(ctx, %{}, "helper@example.com")
    :ok = EventCannotRun.stub!("auth:gate:check")

    for way <- @ways, do: refute(in?(try_way(way, dressed)), "#{way}")
  end

  # The core signs in whoever follows a confirmation link and asks no gate then, so a bot never has
  # one: the only one ever made is revoked as its account is made.
  test "the confirmation link its account was made with opens nothing, not even for who holds it",
       ctx do
    Process.register(self(), Caught)
    plug_in("mail:deliver:before", Caught, %{priority: 1})

    confirmed = fn email ->
      [_all, token] = Regex.run(~r{confirm-new-user/([^/?]+)/}, email.text_body)

      :confirm_new_user
      |> strategy()
      |> Strategy.action(:confirm, %{"confirm" => token}, tenant: ctx.site.id)
    end

    made!(ctx, "person@example.com")
    assert_received {:mail, "confirmation", email}
    assert {:ok, %User{__metadata__: %{token: _signs_in}}} = confirmed.(email)

    bot!(ctx)
    assert_received {:mail, "confirmation", email}
    assert {:error, _refused} = confirmed.(email)
  end

  test "it is made with no password, no mailbox and no token that works", ctx do
    bot = bot!(ctx)
    account = account(bot)

    assert account.site_id == ctx.site.id
    assert account.hashed_password == nil
    assert to_string(account.email) == Account.address(bot.id)
    assert account.name == "Site helper"

    subject = "user?id=#{account.id}"

    refute MishkaCmsCore.Accounts.Token
           |> Ash.Query.filter(subject == ^subject and purpose != "revocation")
           |> Ash.exists?(authorize?: false)
  end

  test "no email leaves for it, by either of its addresses, and a person beside it gets theirs",
       ctx do
    bot = bot!(ctx)
    refute_receive {:email, _any}, 0

    mail = fn to ->
      ctx.site.id
      |> MishkaCmsCore.Mail.email(to: to, subject: "Hello", html: "<p>Hi</p>", text: "Hi")
      |> MishkaCmsCore.Mail.deliver(site_id: ctx.site.id, purpose: "test")
    end

    assert mail.(Account.address(bot.id)) == {:ok, :suppressed}
    bot |> account() |> opened_in_users(ctx.admin, "helper@example.com")
    assert mail.("helper@example.com") == {:ok, :suppressed}
    assert mail.("Helper@Example.com") == {:ok, :suppressed}
    refute mail.("person@example.com") == {:ok, :suppressed}
  end

  test "a master cannot take it off its site, so it never becomes a master", ctx do
    account = ctx |> bot!() |> account()
    other = create_site!()

    for site_id <- [nil, other.id] do
      assert {:error, _refused} =
               account
               |> Ash.Resource.put_metadata(:tenant, nil)
               |> Changeset.for_update(:master_form_update, %{site_id: site_id},
                 actor: ctx.master
               )
               |> Ash.update()
    end

    assert account(%{account_id: account.id, site_id: ctx.site.id}).site_id == ctx.site.id
  end

  describe "archiving" do
    defp key!(ctx, account) do
      HubClient
      |> Changeset.for_create(:issue, %{name: "acts-as-bot", group: "all", user_id: account.id},
        actor: ctx.admin,
        tenant: ctx.site.id
      )
      |> Ash.create!()
    end

    test "ends the keys that act as it, its permissions and its tokens at once", ctx do
      bot = bot!(ctx)
      account = account(bot)
      key = key!(ctx, account)
      {:ok, token, _claims} = Jwt.token_for_user(account, %{}, tenant: ctx.site.id)

      assert {:ok, _claims, _resource} = Jwt.verify(token, User, tenant: ctx.site.id)

      MishkaAutomation.archive_bot!(bot, %{archive_note: "Not needed"},
        actor: ctx.admin,
        tenant: ctx.site.id
      )

      assert %{revoked_at: %DateTime{}, revoked_why: "Its bot was archived."} =
               Ash.reload!(key, authorize?: false, tenant: ctx.site.id)

      assert Ash.load!(account, :permission_values, authorize?: false).permission_values == []
      refute match?({:ok, _claims, _resource}, Jwt.verify(token, User, tenant: ctx.site.id))
    end

    test "is all or nothing: a key that cannot end keeps the bot", ctx do
      bot = bot!(ctx)
      key = ctx |> key!(account(bot))

      capture_log(fn ->
        assert {:error, :late} =
                 Ash.DataLayer.transaction(Bot, fn ->
                   MishkaAutomation.archive_bot!(bot, %{archive_note: "Not needed"},
                     actor: ctx.admin,
                     tenant: ctx.site.id
                   )

                   Ash.DataLayer.rollback(Bot, :late)
                 end)
      end)

      assert Ash.reload!(key, authorize?: false, tenant: ctx.site.id).revoked_at == nil
      assert Ash.reload!(bot, authorize?: false, tenant: ctx.site.id).archived_at == nil
    end
  end

  test "the hook is what shuts the door: without it a dressed account opens", ctx do
    dressed = dressed!(ctx, %{}, "helper@example.com")
    MishkaInstaller.Event.ModuleStateCompiler.purge("auth:gate:check")
    on_exit(fn -> EventHandler.do_compile("auth:gate:check", :start, false) end)

    assert in?(by_password(dressed))
  end
end
