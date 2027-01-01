# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.People do
  @moduledoc """
  The name a page shows for a person a record points at (a workflow's owner, who started a run, a
  member of a project), including a master's.

  A relationship from a site's record does not find every person: a master's account has no site, and
  the core's `MishkaCmsCore.Accounts.User` is read in the site's tenant; and a reader without the core's
  user area reads no account but their own, if that. The page drew "someone". `names/3` reads the accounts
  the relationship did not find, every one of them in one query with no tenant, and names each for the
  reader (`shown/2`):

    * the reader's own account: its name;
    * a person of the reader's site: their name, whatever the reader may read of accounts, so a site's
      admin knows who did what on the site; a person of another site is "someone" to them;
    * for a master holding the user area (`admin:dashboard:user` or `admin:api:user`), whether on
      All sites or looking at one site (`MishkaCmsCore.Accounts.AdminSite.master?/1`): the
      master's name;
    * a master, for anybody else, a site's admin included: "A master", so a site never reads a
      master's address but still knows the person was not one of its own.

  A person is shown by name (`display/1`, `display/2`): the name the account carries (the core's
  `MishkaCmsCore.Accounts.User` `name`) when it has one, else the name read from the part of the
  address before the `@`, `lena.fischer@site.test` is "Lena Fischer". A read that shows people
  loads or selects `email` and `name` together, so naming a person adds no query. The address a bot's
  account is made with (`MishkaAutomation.Bots.Account.address/1`) is no address anybody writes to, so
  no page shows it: such an account goes by its name, else by "A bot", and `address/1` has nothing for it.

  The core's field policy asks `site_id == nil` of the reader, which a master looking at one site
  (`AdminSite.acting/2`) no longer is; that is why this module asks `AdminSite.master?/1` itself
  instead of reading through the policy. `# core:` a relationship read of an account that finds a
  master in a site's tenant would let this module go.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Expr
  require Ash.Query

  alias MishkaAutomation.Bots.Account
  alias MishkaAutomation.Run.Log
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Accounts.User

  @user_area ["admin:dashboard:user", "admin:api:user"]
  @answers Log.answer_kinds()

  @doc """
  The name of the person each of `records` points at through `relationship` (loaded with its
  `email` and `name`, its id in `<relationship>_id`), for `actor`, in the order of `records`: their name,
  "A master" (see the moduledoc) or "someone" when nobody can be named; nil for a record that points
  at nobody. At most one query, only when a record points at an account the load did not find.
  """
  @spec names([map()], atom(), map() | nil) :: [String.t() | nil]
  def names(records, relationship, actor) do
    key = String.to_existing_atom("#{relationship}_id")
    missing = for record <- records, id = missing(record, relationship, key), uniq: true, do: id
    accounts = accounts(missing)

    Enum.map(records, fn record ->
      name(Map.get(record, relationship), Map.get(record, key), actor, accounts)
    end)
  end

  @doc """
  The name of the person `id` for `actor`, given the account the relationship loaded (`person`,
  nil when it found none) and the accounts `accounts/1` read.
  """
  @spec name(map() | nil, String.t() | nil, map() | nil, %{String.t() => map()}) ::
          String.t() | nil
  def name(_person, nil, _actor, _accounts), do: nil

  def name(%{email: email} = person, _id, _actor, _accounts) when is_binary(email),
    do: display(person)

  def name(%{email: %Ash.CiString{}} = person, _id, _actor, _accounts), do: display(person)

  def name(_person, id, %{id: id, email: email} = actor, _accounts) when not is_nil(email),
    do: display(actor)

  def name(_person, id, actor, accounts) do
    case Map.fetch(accounts, id) do
      {:ok, account} -> shown(account, actor)
      :error -> gettext("someone")
    end
  end

  @doc """
  A person's name, as every page shows a person. Given an account (any map with `email`, and
  `name` when it was read), the name the account carries when it has one, else the name of its
  address. Given an address alone, the name of the address: each word of the part before the `@`
  (split at `.`, `_`, `-` and `+`) with a capital, `lena.fischer@site.test` is "Lena Fischer",
  `jonas@site.test` "Jonas"; the address a bot is made with is "A bot". Anything that is not an address is given back as it is.
  """
  @spec display(String.t() | Ash.CiString.t() | map()) :: String.t()
  def display(%Ash.CiString{} = email), do: email |> to_string() |> display()

  def display(%{email: email} = person), do: display(email, Map.get(person, :name))

  def display(email) when is_binary(email) do
    case String.split(email, "@", parts: 2) do
      [local, _host] when local != "" ->
        if Account.made_up?(email), do: gettext("A bot"), else: words(local)

      _not_an_address ->
        email
    end
  end

  defp words(local) do
    local
    |> String.split([".", "_", "-", "+"], trim: true)
    |> Enum.map_join(" ", &String.capitalize/1)
  end

  @doc """
  The address a page may write beside a person's name (`display/1`): the account's own, nil for the
  one a bot is made with.
  """
  @spec address(%{:email => String.t() | Ash.CiString.t(), optional(atom()) => term()}) ::
          String.t() | nil
  def address(%{email: email}) do
    address = to_string(email)
    if Account.made_up?(address), do: nil, else: address
  end

  @doc """
  The name of the account with `email` and `name` (nil, empty or not read: none): `name` when it
  is set, else the name of the address (`display/1`).
  """
  @spec display(String.t() | Ash.CiString.t(), String.t() | nil | term()) :: String.t()
  def display(_email, name) when is_binary(name) and name != "", do: name
  def display(email, _no_name), do: display(email)

  @doc """
  Whether an account is one `text` finds, as an expression on `MishkaCmsCore.Accounts.User`: its name
  or its address holds each word of it, in any order and whatever the case. So "qa site" and "admin qa"
  find `qa-site-admin@…`, whom a page names "Qa Site Admin" from the address (`display/1`). Blank text
  finds everyone.
  """
  @spec found_by(String.t()) :: Ash.Expr.t()
  def found_by(text) when is_binary(text) do
    text
    |> String.split(~r/\s+/u, trim: true)
    |> Enum.map(&Ash.CiString.new/1)
    |> Enum.reduce(true, fn word, found ->
      Ash.Expr.expr(^found and (contains(email, ^word) or contains(name, ^word)))
    end)
  end

  @doc ~s(The initials of a name for an avatar: "LF" for "Lena Fischer", "J" for "Jonas".)
  @spec initials(String.t()) :: String.t()
  def initials(name) when is_binary(name) do
    case String.split(name, ~r/\s+/u, trim: true) do
      [] -> "?"
      [one] -> one |> String.first() |> String.upcase()
      [first | rest] -> String.upcase(String.first(first) <> String.first(List.last(rest)))
    end
  end

  @doc """
  The people `ids` name (nils and repeats left out), by id, each as `%{id:, name:}`: one query
  with no tenant and no actor, for a page whose reader may not read the accounts themselves (a
  card's answerer). Each is named as `names/3` names them for `actor` (`shown/2`); an account that is
  gone is not among them.
  """
  @spec by_id([String.t() | nil], map() | nil) :: %{
          String.t() => %{id: String.t(), name: String.t()}
        }
  def by_id(ids, actor) do
    ids
    |> accounts()
    |> Map.new(fn {id, account} -> {id, %{id: id, name: shown(account, actor)}} end)
  end

  @doc """
  The name `person` (an account read before, with its `site_id`) goes by for `actor`: a person of a site by
  name, "someone" to a reader of another site; a master by name for the reader themselves or a master
  holding the user area, else "A master".
  """
  @spec shown(map(), map() | nil) :: String.t()
  def shown(person, actor) do
    case seen_as(person, actor) do
      :named -> display(person)
      :a_master -> a_master()
      :someone -> gettext("someone")
    end
  end

  @doc """
  The address a page may write beside `shown/2` for `actor`: the account's own (`address/1`) when it is
  shown by name, else nil.
  """
  @spec shown_address(map(), map() | nil) :: String.t() | nil
  def shown_address(person, actor),
    do: if(seen_as(person, actor) == :named, do: address(person))

  defp seen_as(%{id: id}, %{id: id}), do: :named

  defp seen_as(%{site_id: nil}, actor),
    do: if(may_read_masters?(actor), do: :named, else: :a_master)

  defp seen_as(%{site_id: theirs}, %{site_id: own} = actor)
       when is_binary(theirs) and is_binary(own) and theirs != own,
       do: if(AdminSite.master?(actor), do: :named, else: :someone)

  defp seen_as(_person, _actor), do: :named

  @doc """
  The name a record keeps of `person` as text, beside their id: what every reader of the site may
  read, so a master, one looking at a site included, is kept as "A master". A page shows them by the
  id (`by_id/2`), nil for nobody.
  """
  @spec kept(map() | nil) :: String.t() | nil
  def kept(nil), do: nil

  def kept(person) do
    case AdminSite.master?(person) do
      true -> a_master()
      false -> display(person)
    end
  end

  @doc """
  `lines` of a run (`MishkaAutomation.RunEvent`) as `actor` reads them. The lines of the run's
  start, of an answered card and of a card that went to another person keep "A master" for a master, as any reader of the run may read it: here it names them for the
  reader themselves and for a master holding the user area, as `by_id/2` does. One read of the
  masters at most, only when such a line is there and the reader may read who it was.
  """
  @spec named_lines([map()], map() | nil) :: [map()]
  def named_lines(lines, actor) do
    case for %{} = line <- lines, id = master_of(line, actor), uniq: true, do: id do
      [] ->
        lines

      ids ->
        names = names_of(ids, actor)

        Enum.map(lines, fn line ->
          name = names[master_of(line, actor)]
          line |> named(name) |> person_named(name)
        end)
    end
  end

  # The master a line leaves unnamed and `actor` may read: nil for any other line.
  defp master_of(%{kind: kind, meta: %{"answered_by" => "" <> id}} = line, actor)
       when kind in @answers,
       do: may_name(line, id, actor)

  defp master_of(%{kind: "run_started", meta: %{"started_by" => "" <> id}} = line, actor),
    do: may_name(line, id, actor)

  defp master_of(%{kind: "card_passed", meta: %{"to_id" => "" <> id}} = line, actor),
    do: may_name(line, id, actor)

  defp master_of(_line, _actor), do: nil

  defp may_name(line, id, actor) do
    {before, words, then} = unnamed(line)
    unnamed? = String.contains?(line.message, before <> words <> then)
    if unnamed? and (own?(actor, id) or may_read_masters?(actor)), do: id
  end

  # The words that stand for the master, in the language the engine wrote them in
  # (`MishkaAutomation.Engine.Lines`; a line kept before that says the plain words), with what stands
  # around them: an answered card's come after its step's name, which a person wrote.
  defp unnamed(%{kind: kind, meta: meta}) when kind in @answers,
    do: {": ", meta["unnamed"] || a_master(), " "}

  defp unnamed(%{meta: meta}), do: {"", meta["unnamed"] || a_master(), ""}

  defp own?(%{id: id, email: email}, id) when not is_nil(email), do: true
  defp own?(_actor, _id), do: false

  defp names_of([id], %{id: id} = actor), do: %{id => display(actor)}

  defp names_of(ids, _actor),
    do: ids |> accounts() |> Map.new(fn {id, master} -> {id, display(master)} end)

  # The person a card's line keeps beside its sentence (`"person"`) goes by the same name.
  defp person_named(%{meta: %{"person" => _kept} = meta} = line, name) when is_binary(name),
    do: %{line | meta: %{meta | "person" => name}}

  defp person_named(line, _name), do: line

  defp named(line, nil), do: line

  # Who a card went to stands after the card's title, which may say the same words.
  defp named(%{kind: "card_passed", message: message} = line, name) do
    {_before, words, _then} = unnamed(line)
    {at, size} = message |> :binary.matches(words) |> List.last()
    rest = at + size

    %{
      line
      | message:
          binary_part(message, 0, at) <>
            name <> binary_part(message, rest, byte_size(message) - rest)
    }
  end

  defp named(line, name) do
    {before, words, then} = unnamed(line)
    masked = before <> words <> then
    %{line | message: String.replace(line.message, masked, before <> name <> then, global: false)}
  end

  @doc """
  The accounts `ids` name (nils and repeats left out), by id, each with its `id`, `email`, `name` and
  `site_id`, masters and people of any site: one query with no tenant and no actor, none for no ids. What
  is shown of one goes through `shown/2` and `shown_address/2`.
  """
  @spec accounts([String.t() | nil]) :: %{String.t() => map()}
  def accounts(ids) do
    case ids |> Enum.reject(&is_nil/1) |> Enum.uniq() do
      [] ->
        %{}

      ids ->
        User
        |> Ash.Query.filter(id in ^ids)
        |> Ash.Query.select([:id, :email, :name, :site_id])
        |> Ash.read!(authorize?: false, tenant: nil)
        |> Map.new(&{&1.id, &1})
    end
  end

  @doc "What a master is called to a reader who may not read who it is."
  @spec a_master() :: String.t()
  def a_master, do: gettext("A master")

  @doc """
  Whether `name`, as `shown/2` or `names/3` gave it, tells the reader who it is: false for "A master",
  "someone" and nobody.
  """
  @spec named?(String.t() | nil) :: boolean()
  def named?(name), do: name not in [nil, "", a_master(), gettext("someone")]

  @doc "Whether `actor` may read a master's address: a master holding the user area."
  @spec may_read_masters?(map() | nil) :: boolean()
  def may_read_masters?(actor),
    do: AdminSite.master?(actor) and AccessPermissions.match?(actor, %{}, permissions: @user_area)

  defp missing(record, relationship, key) do
    case {Map.get(record, relationship), Map.get(record, key)} do
      {_person, nil} -> nil
      {%{email: email}, _id} when is_binary(email) -> nil
      {%{email: %Ash.CiString{}}, _id} -> nil
      {_none, id} -> id
    end
  end
end
