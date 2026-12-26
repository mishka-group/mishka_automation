# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Account do
  @moduledoc """
  The account a bot acts under (#38, #59): a real account of the bot's site, so everything the bot
  does stands under its own name, and one nobody can sign in to.

  ## What keeps it closed

    * **It has no password, no token and no mailbox.** The confirmation token the core makes with
      every account is revoked at once. Its address is `<bot id>@bots.invalid`, a name that
      never resolves (RFC 2606), and `MishkaAutomation.Hooks.BotMail` stops every email to it before
      a provider is asked.
    * **Every way in is refused.** The core asks `"auth:gate:check"` before each one (a password, a
      sign-in link, a provider, a second factor, a sign-in token, a reset), and
      `MishkaAutomation.Hooks.BotSignIn` answers no for the account of a bot, whatever the site's
      settings or an "always allowed" list say. A password or an authenticator an admin gives the
      account in Users is gone as soon as it is saved (`MishkaAutomation.Hooks.BotPassword`), and an
      address opens nothing.
    * **It is never a master's.** It is made with its site, and the core does not move an account
      to no site while the site's bot names it (`MishkaCmsCore.Runtime.Resources.Validations.SameSiteReference`).
    * **It holds only what its tools need** (`MishkaAutomation.Bots.Tools.permissions/1`), and nothing
      while the bot is archived.

  ## Ending it

  `close/3` runs in the transaction that archives the bot: its permissions go, every agent key and
  agent sign-in of the MCP hub that acts as it is revoked (`MishkaAutomation.HubClient :revoke`), and
  a password and every token it may hold are gone. `open/3` gives the permissions back when the bot is restored; a
  revoked key stays revoked.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import Ash.Expr, only: [expr: 1]
  require Ash.Query

  alias Ash.Changeset
  alias AshAuthentication.{Info, Strategy}
  alias MishkaAutomation.{Bot, HubClient}
  alias MishkaAutomation.Resources.Changes.HubLeaveEditors
  alias MishkaCmsCore.Accounts.{Permission, User}

  @domain "bots.invalid"

  @doc "The address of the account of the bot `bot_id`."
  @spec address(String.t()) :: String.t()
  def address(bot_id), do: "#{bot_id}@#{@domain}"

  @doc "Whether `user_id` is the account of a bot, archived ones too. One query."
  @spec bot?(String.t() | nil) :: boolean()
  def bot?(nil), do: false

  def bot?(user_id),
    do:
      Bot
      |> Ash.Query.for_read(:by_account)
      |> Ash.Query.filter(account_id == ^user_id)
      |> Ash.exists?(authorize?: false)

  @doc """
  Whether `address` is the address of a bot's account, whatever an admin wrote there. One query,
  none for the address a bot is made with.
  """
  @spec bot_address?(String.t() | Ash.CiString.t() | nil) :: boolean()
  def bot_address?(nil), do: false

  def bot_address?(address) do
    address = to_string(address)

    made_up?(address) or
      Bot
      |> Ash.Query.for_read(:by_account)
      |> Ash.Query.filter(account.email == ^address)
      |> Ash.exists?(authorize?: false)
  end

  @doc """
  Whether `address` is one a bot is made with (`address/1`): it reaches nobody, so no page shows it. No
  query.
  """
  @spec made_up?(String.t()) :: boolean()
  def made_up?(address), do: address |> String.downcase() |> String.ends_with?("@" <> @domain)

  @doc "Makes the account of the bot `bot_id` on `site_id`, named `name`, holding `permissions` by name."
  @spec make(String.t(), String.t(), String.t(), [String.t()]) ::
          {:ok, User.t()} | {:error, term()}
  def make(bot_id, name, site_id, permissions) do
    with {:ok, ids} <- ids(permissions),
         {:ok, account} <- made(bot_id, name, site_id),
         :ok <- tokens_ended(account) do
      hold(account, ids)
    end
  end

  defp made(bot_id, name, site_id) do
    User
    |> Changeset.for_create(:create, %{email: address(bot_id)},
      tenant: site_id,
      authorize?: false
    )
    |> Changeset.force_change_attribute(:name, name)
    |> Ash.create()
  end

  @doc """
  A filter of the accounts: it is a person's, not a bot's. For every list of people a person picks from
  or manages, because nobody gives a bot a role, a card or a key of their own by hand.
  """
  @spec person_expr() :: Ash.Expr.t()
  def person_expr, do: expr(not exists(Bot, account_id == parent(id)))

  @doc "Gives the account `account_id` its bot's new `name`."
  @spec rename(String.t(), String.t(), String.t()) :: :ok | {:error, term()}
  def rename(account_id, name, site_id) do
    with {:ok, account} <- read(account_id, site_id),
         {:ok, _account} <-
           account
           |> Changeset.for_update(:update, %{name: name}, tenant: site_id, authorize?: false)
           |> Changeset.set_context(%{warn_on_transaction_hooks?: false})
           |> Ash.update() do
      :ok
    end
  end

  @doc "Lets the account `account_id` hold `permissions`, and nothing else."
  @spec open(String.t(), String.t(), [String.t()]) :: :ok | {:error, term()}
  def open(account_id, site_id, permissions) do
    with {:ok, ids} <- ids(permissions),
         {:ok, account} <- read(account_id, site_id),
         {:ok, _account} <- hold(account, ids) do
      :ok
    end
  end

  @doc """
  Takes everything from the account `account_id`: its permissions, the hub's keys and sign-ins that
  act as it, each revoked with `why`, and its tokens. Runs in the caller's transaction, and answers
  the ids of the clients it revoked, whose agents leave the editors once that is kept
  (`MishkaAutomation.Resources.Changes.HubLeaveEditors.after_commit/1`).
  """
  @spec close(String.t(), String.t(), String.t()) :: {:ok, [String.t()]} | {:error, term()}
  def close(account_id, site_id, why) do
    # It ends in one transaction with its bot.
    with {:ok, account} <- read(account_id, site_id),
         {:ok, account} <- hold(account, []),
         {:ok, _account} <- emptied(account) do
      keys_ended(account_id, site_id, why)
    end
  end

  @doc "Takes the password, the authenticator and every token from `account`, whatever it holds."
  @spec emptied(User.t()) :: {:ok, User.t()} | {:error, term()}
  def emptied(account) do
    with {:ok, account} <-
           account
           |> Changeset.for_update(:update, %{}, tenant: account.site_id, authorize?: false)
           |> Changeset.set_context(%{warn_on_transaction_hooks?: false})
           |> Changeset.force_change_attributes(%{hashed_password: nil, totp_secret: nil})
           |> Ash.update(),
         :ok <- tokens_ended(account) do
      {:ok, account}
    end
  end

  defp tokens_ended(account) do
    User
    |> Info.strategy!(:log_out_everywhere)
    |> Strategy.action(:log_out_everywhere, %{user: account}, [])
  end

  defp keys_ended(account_id, site_id, why) do
    HubClient
    |> Ash.Query.filter(user_id == ^account_id and is_nil(revoked_at))
    |> Ash.bulk_update(:revoke, %{why: why},
      tenant: site_id,
      authorize?: false,
      context: HubLeaveEditors.by_caller(),
      strategy: [:stream],
      return_records?: true,
      return_errors?: true
    )
    |> case do
      %Ash.BulkResult{status: :success, records: clients} -> {:ok, Enum.map(clients, & &1.id)}
      %Ash.BulkResult{errors: errors} -> {:error, errors}
    end
  end

  defp read(account_id, site_id),
    do: Ash.get(User, account_id, tenant: site_id, authorize?: false)

  defp hold(account, ids) do
    account
    |> Changeset.for_update(:assign_permissions, %{permission_ids: ids},
      tenant: account.site_id,
      authorize?: false
    )
    |> Ash.update()
  end

  # A name the site does not hold yet: Automation's install writes them.
  defp ids(names) do
    held =
      Permission
      |> Ash.Query.filter(name in ^names)
      |> Ash.Query.select([:id, :name])
      |> Ash.read!(authorize?: false)

    case length(held) == length(Enum.uniq(names)) do
      true ->
        {:ok, Enum.map(held, & &1.id)}

      false ->
        {:error,
         gettext("A permission a tool of this bot needs is missing. Install Automation again.")}
    end
  end
end
