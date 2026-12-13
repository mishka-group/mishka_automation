# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Account do
  @moduledoc """
  A signed-in person's own agents on their site (#176): what the "Agent access" page of their
  account shows and does (`automation-agent-access`, a component of Automation's kit on the page
  `/account/agent-access`, `MishkaAutomation.Provision`). Every function acts as the person, with
  the policies on, so it reads and changes only their own rows whoever calls it:

    * `page/1`: their keys and agents' sign-ins, their recent hub calls, their agents' cards that
      wait for them, and what the site lets them do (`MishkaAutomation.Hub.Settings`), in three
      reads;
    * `make/2`, `rotate/2`, `revoke/2`: their own keys (`MishkaAutomation.HubClient :issue_own`,
      `:rotate`, `:revoke`); a new or rotated key comes back once in `token`;
    * `answer/3`: yes or no on one of their own agents' cards
      (`MishkaAutomation.Resources.Checks.OwnHubCard`).

  A refusal is `{:error, sentences}`, the short sentences a person reads; `make/2`'s is
  `{:error, %{field => sentences}}`, so the page draws each under its input (`name`, `group`,
  `days`) and the rest (`form`) above the form. The Ash error goes to the log only.

  The person is the signed-in user with `site_id` set to the page's site: a master, who belongs to
  no site, acts on the site of the page they opened (`in_site/2`).

  ## Realtime

  The page follows `topics/1`: the site's keys (`automation:hub_clients:<site>`), hub calls
  (`automation:<site>:hub`) and cards (`automation:wait:<site>:changed`), and reads again only on a
  change of the person's own rows (`mine?/2`), through `MishkaAutomation.Hooks.AgentAccessLive`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query
  require Logger

  alias MishkaAutomation.Hub.Settings
  alias MishkaAutomation.{HubCall, HubClient, Wait}

  @calls 20

  @typedoc "What the page shows, see `page/1`."
  @type page :: %{
          keys: [HubClient.t()],
          calls: [HubCall.t()],
          cards: [Wait.t()],
          open: boolean(),
          groups: [MishkaAutomation.Hub.Group.t()],
          most_keys: pos_integer(),
          most_days: pos_integer()
        }

  @doc "`user` as the person of `site_id`: a master gets the page's site, a site's user keeps theirs."
  @spec in_site(map() | nil, String.t()) :: map() | nil
  def in_site(%{site_id: nil} = master, site_id), do: %{master | site_id: site_id}
  def in_site(user, _site_id), do: user

  @doc "Everything the page shows for `person`, see the moduledoc."
  @spec page(map()) :: page()
  def page(%{site_id: site_id} = person) do
    %{
      keys: keys(person),
      calls: calls(person),
      cards: cards(person),
      open: Settings.site_users?(site_id) or staff?(person),
      groups: groups(person),
      most_keys: Settings.site_user_keys(site_id),
      most_days: Settings.site_user_days(site_id)
    }
  end

  @doc """
  Makes a key for `person` from the page's form: `name`, `group` and `days`. Empty or missing
  `days` is the site's longest life (`MishkaAutomation.Hub.Settings.site_user_days/1`); anything
  else goes to the action as sent, so a form sent past the browser's checks is refused, never
  changed. A refused field gets one sentence: the action's own, or the form's sentence for it,
  under the input it belongs to (`:name`, `:group`, `:days`); any other refusal is under `:form`.
  """
  @spec make(map(), map()) ::
          {:ok, HubClient.t()} | {:error, %{optional(atom()) => [String.t()]}}
  def make(%{site_id: site_id} = person, params) when is_map(params) do
    most_days = Settings.site_user_days(site_id)

    input = %{
      name: text(params["name"]),
      group: text(params["group"]),
      ends_in_days: days(params["days"], most_days)
    }

    HubClient
    |> Ash.Changeset.for_create(:issue_own, input, actor: person, tenant: site_id)
    |> Ash.create()
    |> answered(form_words(most_days))
    |> by_input()
  end

  @inputs %{name: :name, group: :group, ends_in_days: :days}

  defp by_input({:error, sentences}) do
    {:error, Enum.group_by(sentences, &Map.get(@inputs, elem(&1, 0), :form), &elem(&1, 1))}
  end

  defp by_input({:ok, _key} = made), do: made

  @doc "Gives `person`'s own key `id` a new key; the old one stops at once."
  @spec rotate(map(), String.t()) :: {:ok, HubClient.t()} | {:error, [String.t()]}
  def rotate(person, id), do: change(person, id, :rotate, %{})

  @doc "Ends `person`'s own key or agent's sign-in `id` for good."
  @spec revoke(map(), String.t()) :: {:ok, HubClient.t()} | {:error, [String.t()]}
  def revoke(person, id),
    do: change(person, id, :revoke, %{why: gettext("Revoked by its owner on their account page")})

  @doc "Answers `person`'s own agent's card `id`: `true` lets the call run once, `false` refuses it."
  @spec answer(map(), String.t(), boolean()) :: {:ok, Wait.t()} | {:error, [String.t()]}
  def answer(%{site_id: site_id} = person, id, yes?) when is_binary(id) and is_boolean(yes?) do
    answer = %{"answer" => if(yes?, do: "approved", else: "rejected")}

    with {:ok, card} <- own(Wait, :own_hub_cards, person, id) do
      card
      |> Ash.Changeset.for_update(:answer, %{answer: answer}, actor: person, tenant: site_id)
      |> Ash.update()
      |> answered()
    end
    |> plain()
  end

  @doc "The topics the page of `person` follows, see the moduledoc."
  @spec topics(map()) :: [String.t()]
  def topics(%{site_id: site_id}) when is_binary(site_id),
    do: [
      "automation:hub_clients:" <> site_id,
      "automation:" <> site_id <> ":hub",
      "automation:wait:" <> site_id <> ":changed"
    ]

  @doc """
  Whether a broadcast on one of `topics/1` is about `person`'s own rows: their key or sign-in,
  their call, or a card that asks them.
  """
  @spec mine?(term(), map()) :: boolean()
  def mine?(%Phoenix.Socket.Broadcast{payload: %{data: data}}, person), do: mine?(data, person)
  def mine?(%HubClient{user_id: id}, %{id: id}), do: true
  def mine?(%HubCall{user_id: id}, %{id: id}), do: true

  def mine?(%Wait{purpose: :hub, asked: asked}, %{id: id}) when is_list(asked),
    do: ("user:" <> id) in asked

  def mine?(_other, _person), do: false

  defp keys(%{site_id: site_id} = person) do
    HubClient
    |> Ash.Query.filter(user_id == ^person.id)
    |> Ash.Query.sort(revoked_at: :desc_nils_first, inserted_at: :desc)
    |> Ash.Query.limit(50)
    |> Ash.read!(actor: person, tenant: site_id)
  end

  defp calls(%{site_id: site_id} = person) do
    HubCall
    |> Ash.Query.filter(user_id == ^person.id)
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(@calls)
    |> Ash.read!(actor: person, tenant: site_id)
  end

  defp cards(%{site_id: site_id} = person) do
    Wait
    |> Ash.Query.for_read(:own_hub_cards, %{}, actor: person, tenant: site_id)
    |> Ash.read!()
  end

  defp groups(%{site_id: site_id} = person) do
    case staff?(person) do
      true ->
        for %{open_to: :site_user} = group <- MishkaAutomation.Hub.Catalog.groups(), do: group

      false ->
        Settings.site_user_group_list(site_id)
    end
  end

  defp staff?(%{site_id: site_id} = person),
    do:
      MishkaAutomation.Hub.Caller.staff?(%MishkaAutomation.Hub.Caller{
        user: person,
        site_id: site_id,
        group: "account"
      })

  defp change(%{site_id: site_id} = person, id, action, args) when is_binary(id) do
    with {:ok, key} <- own(HubClient, :read, person, id) do
      key
      |> Ash.Changeset.for_update(action, args, actor: person, tenant: site_id)
      |> Ash.update()
      |> answered()
    end
    |> plain()
  end

  defp own(resource, read, %{site_id: site_id} = person, id) do
    with {:ok, _uuid} <- Ecto.UUID.cast(id),
         [record] <-
           resource
           |> Ash.Query.for_read(read, %{}, actor: person, tenant: site_id)
           |> Ash.Query.filter(id == ^id)
           |> Ash.read!() do
      {:ok, record}
    else
      _none -> {:error, [{nil, gettext("This is not yours, or it is gone.")}]}
    end
  end

  defp answered(result, words \\ %{})
  defp answered({:ok, record}, _words), do: {:ok, record}

  defp answered({:error, error}, words) do
    case sentences(Ash.Error.to_error_class(error).errors, words) do
      [] ->
        Logger.warning("an agent access change was refused: #{inspect(error)}")
        {:error, [{nil, gettext("That could not be done.")}]}

      sentences ->
        {:error, sentences}
    end
  end

  defp plain({:error, sentences}), do: {:error, Enum.map(sentences, &elem(&1, 1))}
  defp plain(done), do: done

  defp sentences(errors, words) do
    read = Enum.map(errors, &{field(&1), said(&1)})
    said_fields = MapSet.new(for {field, text} when is_binary(text) <- read, do: field)

    for {field, _text} = one <- read,
        sentence <- [sentence(one, said_fields, words)],
        is_binary(sentence),
        uniq: true,
        do: {field, sentence}
  end

  defp sentence({_field, text}, _said_fields, _words) when is_binary(text), do: text

  defp sentence({field, nil}, said_fields, words) do
    case MapSet.member?(said_fields, field) do
      true -> nil
      false -> Map.get(words, field)
    end
  end

  defp said(%{message: message} = error) when is_binary(message) do
    text = MishkaGervaz.Errors.translate_error(message, Map.get(error, :vars))

    case MishkaGervaz.Errors.sentence?(text) do
      true -> text
      false -> nil
    end
  end

  defp said(_error), do: nil

  defp field(error), do: Map.get(error, :field)

  defp form_words(most_days) do
    name_length =
      Keyword.fetch!(Ash.Resource.Info.attribute(HubClient, :name).constraints, :max_length)

    %{
      name: gettext("Give the key a name of at most {$most} characters.", most: name_length),
      group: gettext("This site does not open this group to its users."),
      ends_in_days: gettext("A key here lasts from 1 to {$days} days.", days: most_days)
    }
  end

  defp text(value) when is_binary(value), do: String.trim(value)
  defp text(nil), do: ""
  defp text(value), do: value

  defp days(value, most_days) do
    case text(value) do
      "" -> most_days
      sent -> sent
    end
  end
end
