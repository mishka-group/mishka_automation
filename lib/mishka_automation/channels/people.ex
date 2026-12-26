# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.People do
  @moduledoc """
  Who somebody in a chat is for the site (#48, "Linking a person"). A person of the site gets a code
  (`make_code/4`), sends it to the account in a private chat, and from then on what they write there
  is theirs (`MishkaAutomation.ChannelIdentity`). Everybody else is a guest.

  A linked person is worth what their account of the site is worth now: their permissions are read
  for each thing they ask (`person/2`), so a right that was taken away is gone in the chat too.

  ## The code

  It is long, for one person and one use, and ends after a while; only its hash is kept
  (`MishkaAutomation.ChannelLinkCode`). One that is typed where others read it is burned, and in a room
  others do read it unless the platform shows it to nobody (`alone?` of `MishkaAutomation.Channels.Heard`). Five tries an
  hour are counted for one chat account, right or wrong, and a wrong code, a used one and one that
  ended are answered alike.

  A code lets whoever holds it act as its person, so it is made for oneself, or by somebody who
  holds every permission of that person (`may_link?/2`). The person is told once it was used
  (`"automation:channel:linked"`).

  ## A code for whoever has it

  It is made for a group somebody invites by hand, and links nobody: sent to the bot, it is answered with the
  address of the site's page (`MishkaAutomationWeb.Channels.LinkController`). Whoever signs in there gets a code of
  their own for it (`claim/3`), of 15 minutes, and sends that to the bot. So a person is tied to the chat account
  that sends *their* code, and an address that is sent around ties nobody to its sender. Each person is one of its
  uses. Wrong codes on that page are counted like those in the chat, five an hour for one person.

  ## Telemetry

    * `[:mishka_cms, :automation_channel, :code]` for each code sent to an account, with `:count`, and
      `:site_id`, `:account_id` and `:outcome`: `:linked`, `:wrong`, `:burned`, `:too_many`, `:shared` (one for whoever has it, sent to the bot)
      or `:claimed` (a person got their own on the page; there a wrong code has no `:account_id`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{ChannelAccount, ChannelIdentity, ChannelLinkCode, Plugins}
  alias MishkaAutomation.Channels.Accounts
  alias MishkaAutomation.Decisions.Settings
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Accounts.User
  alias MishkaCmsCore.Notify
  alias MishkaCmsCore.Runtime.States.RateLimitState

  @code [:mishka_cms, :automation_channel, :code]
  @engine %{private: %{ash_oban?: true}}
  @bytes 24
  @tries 5
  @an_hour 3_600_000
  @own_minutes 15

  @doc "The telemetry event of a code that was sent, see the moduledoc."
  @spec code_event() :: [atom()]
  def code_event, do: @code

  @doc "Whether `text` looks like a code."
  @spec code?(String.t()) :: boolean()
  def code?(text), do: text =~ ~r/\A[A-Za-z0-9_-]{32}\z/

  @doc """
  The code that `heard` holds among other words, when it is one that works: somebody forgot the
  command. One query for each of its first three words like a code, else none.
  """
  @spec code_in(MishkaAutomation.Channels.Heard.t()) :: String.t() | nil
  def code_in(%{text: text} = heard) do
    text
    |> String.split()
    |> Enum.filter(&code?/1)
    |> Enum.take(3)
    |> Enum.find(&(&1 |> live(heard) |> Ash.exists?()))
  end

  @doc "A new code and its hash, the only part that is kept."
  @spec new_code() :: {String.t(), String.t()}
  def new_code do
    code = @bytes |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)
    {code, hash(code)}
  end

  @doc "The hash a code is found by."
  @spec hash(String.t()) :: String.t()
  def hash(code), do: :sha256 |> :crypto.hash(code) |> Base.encode16(case: :lower)

  @doc """
  The id of the site's person behind the chat's person `external_id` who was heard in `room`, or nil for a guest.
  One query, and a write the first time they are heard in a private chat, where their decision cards arrive
  from then on (`MishkaAutomation.Channels.Cards`).
  """
  @spec user_id(String.t(), String.t(), String.t() | nil, map()) :: String.t() | nil
  def user_id(_site_id, _account_id, nil, _room), do: nil

  def user_id(site_id, account_id, external_id, room) do
    ChannelIdentity
    |> Ash.Query.for_read(:engine_read, %{}, call(site_id))
    |> Ash.Query.filter(account_id == ^account_id and external_id == ^external_id)
    |> Ash.Query.filter(is_nil(user.site_id) or user.site_id == ^site_id)
    |> Ash.Query.select([:user_id, :direct_room_id, :site_id])
    |> Ash.read_one!()
    |> writes_in(room)
    |> then(&(&1 && &1.user_id))
  end

  defp writes_in(%{direct_room_id: had} = identity, %{kind: :direct, id: id}) when had != id,
    do:
      identity
      |> Ash.Changeset.for_update(:writes_in, %{direct_room_id: id}, call(identity.site_id))
      |> Ash.update!()

  defp writes_in(identity, _room), do: identity

  @doc "The site's person `user_id` as an actor, with the permissions they hold now, or nil."
  @spec person(String.t() | nil, String.t()) :: User.t() | nil
  def person(nil, _site_id), do: nil

  def person(user_id, site_id) do
    User
    |> Ash.Query.filter(id == ^user_id and (is_nil(site_id) or site_id == ^site_id))
    |> Ash.read_one!(authorize?: false, tenant: nil)
    |> AccessPermissions.with_permissions()
  end

  @doc """
  Whether `actor` may make a code for `person`: for themselves, or for somebody of the site none of
  whose permissions they lack. A master may for everybody but another master.
  """
  @spec may_link?(map(), map()) :: boolean()
  def may_link?(%{id: id}, %{id: id}), do: true
  def may_link?(_actor, %{site_id: nil}), do: false

  def may_link?(actor, person) do
    held = AccessPermissions.with_permissions(person)
    names = Enum.map(held.permissions, &to_string(&1.name))
    AccessPermissions.beyond(AccessPermissions.with_permissions(actor), names) == []
  end

  ## A code for whoever has it

  @doc """
  A code of their own for `user`, who is signed in on the site and has the `code` that was made for whoever has it:
  its row, with the code in the metadata, and the chat account it is for. Asked again, the same person takes no
  second use, and the code they got before does not work any more.
  """
  @spec claim(String.t(), String.t(), User.t()) ::
          {:ok, ChannelLinkCode.t(), ChannelAccount.t()} | {:error, :wrong | :too_many}
  def claim(site_id, code, user) do
    key = Enum.join(["channel_code_page", site_id, user.id], ":")

    result =
      case RateLimitState.get(key, @an_hour) >= @tries do
        true ->
          {:error, :too_many}

        false ->
          code
          |> open(site_id)
          |> Ash.Query.load(:account)
          |> Ash.read_one!(authorize?: false)
          |> own(user)
      end

    if result == {:error, :wrong}, do: RateLimitState.hit(key, @an_hour, @tries)
    claimed(result, site_id)
    result
  end

  defp own(nil, _user), do: {:error, :wrong}

  defp own(%{site_id: site_id} = shared, user) do
    soon = DateTime.add(DateTime.utc_now(), @own_minutes, :minute)

    params = %{
      account_id: shared.account_id,
      user_id: user.id,
      through_id: shared.id,
      until: Enum.min([soon, shared.until], DateTime)
    }

    with true <- a_place?(shared, user),
         {:ok, row} <-
           ChannelLinkCode
           |> Ash.Changeset.for_create(:through, params, [actor: user] ++ call(site_id))
           |> Ash.create() do
      :ok = only(row)
      {:ok, row, shared.account}
    else
      _none_left_or_not_connected -> {:error, :wrong}
    end
  end

  # Of the codes one person got with another, the newest alone works.
  defp only(%{id: id, through_id: through_id, user_id: user_id, site_id: site_id}) do
    %{status: :success} =
      ChannelLinkCode
      |> Ash.Query.filter(through_id == ^through_id and user_id == ^user_id)
      |> Ash.Query.filter(id != ^id and is_nil(used_at))
      |> Ash.bulk_destroy(
        :trimmed,
        %{},
        call(site_id) ++ [strategy: [:atomic, :stream], authorize?: false, return_errors?: true]
      )

    :ok
  end

  defp a_place?(%{id: id, site_id: site_id}, %{id: user_id}) do
    codes = Ash.Query.for_read(ChannelLinkCode, :engine_read, %{}, call(site_id))

    codes |> Ash.Query.filter(through_id == ^id and user_id == ^user_id) |> Ash.exists?() or
      codes |> Ash.Query.filter(id == ^id) |> spent(:took, site_id) != []
  end

  defp claimed(result, site_id) do
    {outcome, account_id} =
      case result do
        {:ok, _row, account} -> {:claimed, account.id}
        {:error, why} -> {why, nil}
      end

    told = %{site_id: site_id, account_id: account_id, outcome: outcome}
    :telemetry.execute(@code, %{count: 1}, told)
  end

  ## A code that was sent

  @doc """
  Uses the `code` that `heard` brought, and answers the sentence the chat is told. A code that others
  read in a room is burned, and links nobody.
  """
  @spec use_code(MishkaAutomation.Channels.Heard.t(), String.t()) :: {atom(), String.t()}
  def use_code(heard, code) do
    key = Enum.join(["channel_code", heard.account_id, heard.from.external_id], ":")

    {outcome, sentence} =
      case RateLimitState.hit(key, @an_hour, @tries) do
        # What others read is burned however often its writer tried.
        {:deny, _wait} when heard.room.kind == :direct or heard.alone? ->
          {:too_many, gettext("Too many codes. Try again in an hour.")}

        _tries ->
          taken_or_shared(code, heard)
      end

    told = %{site_id: heard.site_id, account_id: heard.account_id, outcome: outcome}
    :telemetry.execute(@code, %{count: 1}, told)
    {outcome, sentence}
  end

  defp taken_or_shared(code, heard) do
    case taken(code, heard) do
      [] -> if code |> shared(heard) |> Ash.exists?(), do: to_the_page(heard), else: wrong()
      codes -> used(codes, heard)
    end
  end

  # Without the code in it, since what is sent to a chat is kept.
  defp to_the_page(%{site_id: site_id}) do
    address = MishkaCmsCore.Helpers.site_url(Accounts.host(site_id), Routes.link_path(nil))

    {:shared,
     gettext(
       "This code is for everybody who has it. Open {$address}, sign in and enter it there. Then send me the code you get, in a private chat.",
       address: address
     )}
  end

  # The code is spent in one statement, so of two people who send it one is linked.
  defp taken(code, %{site_id: site_id} = heard) do
    code
    |> live(heard)
    |> Ash.Query.filter(not is_nil(user_id))
    |> spent(:use, site_id)
  end

  defp spent(codes, action, site_id) do
    codes
    |> Ash.bulk_update!(
      action,
      %{},
      Keyword.merge(call(site_id),
        strategy: :atomic,
        return_records?: true,
        return_errors?: true,
        notify?: true
      )
    )
    |> Map.fetch!(:records)
  end

  defp shared(code, %{account_id: account_id} = heard),
    do:
      code
      |> open(heard.site_id)
      |> Ash.Query.filter(account_id == ^account_id and used < uses)

  # A code for whoever has it that did not end, on any account of the site.
  defp open(code, site_id) do
    now = DateTime.utc_now()
    hash = hash(code)

    ChannelLinkCode
    |> Ash.Query.for_read(:engine_read, %{}, call(site_id))
    |> Ash.Query.filter(code_hash == ^hash and is_nil(user_id) and until > ^now)
  end

  defp live(code, %{account_id: account_id, site_id: site_id}) do
    now = DateTime.utc_now()
    hash = hash(code)

    ChannelLinkCode
    |> Ash.Query.for_read(:engine_read, %{}, call(site_id))
    |> Ash.Query.filter(
      account_id == ^account_id and code_hash == ^hash and is_nil(used_at) and until > ^now
    )
  end

  defp wrong, do: {:wrong, gettext("This code does not work.")}

  defp used([_code], %{room: %{kind: kind}, alone?: false}) when kind != :direct,
    do:
      {:burned,
       gettext(
         "This code was read by everybody here, so it does not work any more. Ask for a new one, and send it to me in a private chat."
       )}

  defp used([code], heard) do
    ChannelIdentity
    |> Ash.Changeset.for_create(
      :link,
      %{
        account_id: heard.account_id,
        external_id: heard.from.external_id,
        name: heard.from.name,
        user_id: code.user_id
      },
      call(heard.site_id)
    )
    |> Ash.create!()
    |> writes_in(heard.room)

    tell(code, heard)

    linked =
      gettext("Your account is linked. What you ask here is asked as you, with your own rights.")

    {:linked, Enum.join([linked | cards(heard)], " ")}
  end

  # A card then leaves the site for somebody else's service, so its person hears of it here.
  defp cards(%{site_id: site_id, room: %{kind: :direct}, platform: platform}) do
    case "chat" in Settings.get(site_id).channels do
      true ->
        [
          gettext(
            "Cards for you also arrive in this chat. Write {$command}, or turn it off in your settings of the site, and they do not.",
            command: command(platform, "cards off")
          )
        ]

      false ->
        []
    end
  end

  defp cards(_others_read_it), do: []

  @doc """
  How a person writes the command `words` on `platform`: with its "/", or without it where the platform keeps such a
  text for itself (`slash?` of `MishkaAutomation.Channels.Platform`).
  """
  @spec command(String.t(), String.t()) :: String.t()
  def command(platform, words) do
    case Plugins.fetch(:platforms, platform) do
      {:ok, module} -> if module.info().slash?, do: "/" <> words, else: words
      _gone -> "/" <> words
    end
  end

  # Whoever is linked hears of it: a code that somebody else used is seen at once.
  defp tell(code, heard) do
    name = heard.from.name || gettext("Somebody")

    Notify.deliver(
      %{
        type: "automation:channel:linked",
        title: gettext_noop("A chat account was linked to yours"),
        body:
          MishkaCmsCore.Localized.unmark(
            gettext("{$name} on {$platform}. Was it not you? Ask an admin to unlink it.",
              name: name,
              platform: label(heard.platform)
            )
          ),
        icon: "hero-link",
        severity: :info,
        link: Routes.channel_path(heard.platform),
        source: "mishka_automation"
      },
      user: code.user_id,
      site_id: heard.site_id
    )
  end

  defp label(platform) do
    case Plugins.fetch(:platforms, platform) do
      {:ok, module} -> module.info().label
      :error -> platform
    end
  end

  defp call(site_id), do: [tenant: site_id, context: @engine]
end
