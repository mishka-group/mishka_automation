# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Pickers do
  @moduledoc """
  What Automation's record pickers offer: the `load` of a mishka_gervaz `:relation` field in
  `:search` or `:search_multi` mode, a combobox that searches as it is typed and reads one page at
  a time, so a site with thousands of people or projects never reads them all.

      field :owner_id, :relation do
        resource MishkaCmsCore.Accounts.User
        display_field :email
        search_field :email
        mode :search
        load_action :picker_read
        load &MishkaAutomationWeb.Pickers.people/2
      end

  gervaz reads a picker's options without policies, so the scope here is the read's filter. A
  picker of people reads `MishkaCmsCore.Accounts.User`'s `:picker_read`, which no tenant narrows,
  so it can offer a master beside the site's people:

    * the site the form works in is `site_id/1`: the Site picked in a master's form (a `:relation`
      field `site_id`, restricted to masters), else the one the page put in `defaults`
      (`site_id`), else the person's own site. No site reads nothing;
    * `people/2`: the accounts of that site, the person on the page, and for a master the masters;
      `site_people/2` the accounts of that site alone (a budget's person);
      `key_people/2` those of them who may use the MCP a new hub key is for;
      `person_label/2` says each by their name, never their address, and `telling_apart/1` adds what
      tells two of one name apart; `search_people/2` finds them by name or address
      (`MishkaAutomationWeb.PersonSearch`);
    * `card_people/2`: those of `people/2` who can answer the cards of a workflow; `answerer_label/2` says
      of one a form holds already that they no longer can, and `shut_out/2` how many;
    * `projects/2`: that site's projects the person may make a workflow in: every one for a master
      or a holder of all of Automation, else those they are an editor or publisher of;
      `project_label/2` tells two of one name apart, and names the site for a master;
    * `members/2`: the people who hold a role in the form's project (`defaults`, `project_id`) and
      its owner now; `people/2` for a master;
    * `holders/2`: the site's people who may be given a CMS permission, or lose it ("Who has ..." of
      Settings);
    * `newcomers/2`: the site's people who hold no role in that project yet;
    * `held_permissions/2`: the CMS permissions the person holds, for what a workflow asks of whoever
      starts it;
    * `sites/2`: the active sites, for a master's Site field;
    * `workflows/2`: the workflows of the picked site (every site's for a master who picked none),
      for the Decisions page's workflow pick;
    * `templates/1`: the templates of the Templates page, for a `:select` field in `:search` mode
      (it has no resource, so it takes the options of the form's state, not a query).

  No picker of people offers the account of a bot (`MishkaAutomation.Bots.Account.person_expr/0`).

  A field that depends on the site names it with `depends_on :site_id`, so a new pick reads its
  options again.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import Ash.Expr, only: [expr: 1]

  require Ash.Query

  alias MishkaAutomation.Bots.Account
  alias MishkaAutomation.{CodingMachine, Decisions, People, ProjectMember}
  alias MishkaAutomation.Resources.Changes.KeepWish
  alias MishkaAutomation.Resources.Checks.ProjectRole
  alias MishkaAutomation.Workflow
  alias MishkaAutomationWeb.FormState
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Accounts.User
  alias MishkaCmsCore.Runtime.States.SiteState

  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]

  @doc "The site the form of `state` works in, or `nil` while a master has not picked one."
  @spec site_id(map()) :: String.t() | nil
  def site_id(state) do
    picked = state |> Map.get(:field_values, %{}) |> value(:site_id)
    given = state |> Map.get(:defaults, %{}) |> value(:site_id)
    own = state |> Map.get(:current_user) |> own_site()

    Enum.find([picked, given, own], &(is_binary(&1) and &1 != ""))
  end

  defp value(nil, _key), do: nil
  defp value(map, key), do: Map.get(map, key) || Map.get(map, to_string(key))

  defp own_site(%{site_id: site_id}), do: site_id
  defp own_site(_nobody), do: nil

  @doc """
  A picker of people: the accounts of the form's site and the person on the page, and for a master
  the masters too (they belong to no site), by email. Before a master picks a site it offers the
  person on the page and the masters, so the owner the form starts with reads as an email.
  """
  @spec people(Ash.Query.t(), map()) :: Ash.Query.t()
  def people(query, state) do
    me = user_id(state)
    masters? = master?(state)

    filtered =
      case site_id(state) do
        nil ->
          Ash.Query.filter(query, id == ^me or (^masters? and is_nil(site_id)))

        site_id ->
          Ash.Query.filter(
            query,
            (site_id == ^site_id and ^Account.person_expr()) or id == ^me or
              (^masters? and is_nil(site_id))
          )
      end

    Ash.Query.sort(filtered, email: :asc, id: :asc)
  end

  @doc """
  A picker of who a coding machine may belong to: of `people/2`, the masters and who may open the
  page Coding agents or use it through the hub, and the owner the machine has now (`defaults`,
  `owner_id`).
  """
  @spec coders(Ash.Query.t(), map()) :: Ash.Query.t()
  def coders(query, state) do
    owner = state |> Map.get(:defaults, %{}) |> value(:owner_id)

    allowed =
      CodingMachine.readers()
      |> Enum.map(&AccessPermissions.covers_expr(expr(name), &1))
      |> Enum.reduce(&expr(^&2 or ^&1))

    query
    |> people(state)
    |> Ash.Query.filter(
      is_nil(site_id) or id in ^List.wrap(owner) or exists(permissions, ^allowed)
    )
  end

  @doc """
  A picker of who answers the cards of a workflow: those of `people/2` who can open Decisions
  (`MishkaAutomation.Decisions.People.opens_decisions/0`), as nobody else may answer a card that names
  them. Each is marked as such, which `answerer_label/2` reads: a person the form holds already and this
  leaves out is read without it.
  """
  @spec card_people(Ash.Query.t(), map()) :: Ash.Query.t()
  def card_people(query, state) do
    query
    |> people(state)
    |> Ash.Query.filter(^Decisions.People.opens_decisions())
    |> Ash.Query.calculate(:opens_decisions, :boolean, expr(not is_nil(id)))
  end

  @doc """
  A picker of the people of the form's site alone, by email: the people a budget may be for (a
  master belongs to no site, so none is offered). No site reads nothing.
  """
  @spec site_people(Ash.Query.t(), map()) :: Ash.Query.t()
  def site_people(query, state) do
    case site_id(state) do
      nil ->
        Ash.Query.filter(query, false)

      site_id ->
        query
        |> Ash.Query.filter(site_id == ^site_id and ^Account.person_expr())
        |> Ash.Query.sort(email: :asc, id: :asc)
    end
  end

  @doc """
  A picker of who has a CMS permission (`MishkaAutomation.People.HoldersForm`): the people of the form's
  site but the ones who keep it (`defaults`, `locked`).
  """
  @spec holders(Ash.Query.t(), map()) :: Ash.Query.t()
  def holders(query, state) do
    locked = state |> Map.get(:defaults) |> Kernel.||(%{}) |> value(:locked) |> List.wrap()
    query |> site_people(state) |> Ash.Query.filter(id not in ^locked)
  end

  @doc """
  A picker of the person a new MCP hub key acts as: `people/2`, narrowed for an MCP the site made
  to those who may use the MCP the form holds now (`MishkaAutomation.Hub.Auth.who_may_use/4`):
  its staff for `staff`, the people on its list for `people`, the site's people for `everyone`
  while the site lets its users in (its staff while it does not). One read of the MCP and the
  people's one read, a page at a time; a built-in MCP keeps `people/2`. The picker reads it again
  each time it opens, so a new MCP pick is followed.
  """
  @spec key_people(Ash.Query.t(), map()) :: Ash.Query.t()
  def key_people(query, state) do
    site_id = site_id(state)
    key = MishkaAutomationWeb.FormState.value(state, :group, "")

    case is_binary(site_id) and MishkaAutomation.Hub.Catalog.group(site_id, key) do
      %MishkaAutomation.Hub.Group{mcp_id: mcp_id} = group when is_binary(mcp_id) ->
        query
        |> MishkaAutomation.Hub.Auth.who_may_use(group, site_id, master?(state))
        |> Ash.Query.filter(^Account.person_expr())
        |> Ash.Query.sort(email: :asc, id: :asc)

      _built_in_or_none ->
        people(query, state)
    end
  end

  @doc """
  The people of `query` that `text` finds, as a person searches a picker labelled with
  `person_label/2`: by the words of their name or address (`MishkaAutomation.People.found_by/1`), as
  the search of the People page does.
  """
  @spec search_people(Ash.Query.t(), String.t()) :: Ash.Query.t()
  def search_people(query, text) when is_binary(text),
    do: Ash.Query.filter(query, ^People.found_by(text))

  @doc """
  The people picker `field` (a form's field or a table's filter) with each person it reads told from
  another of their name, for `person_label/2`: its `load` scopes the read as before, then
  `tell_namesakes/2` counts for the page it read. Any field that is not of people stays as it is.
  """
  @spec telling_apart(map()) :: map()
  def telling_apart(%{resource: User} = field) do
    scope = Map.get(field, :load)

    Map.put(field, :load, fn query, state ->
      query
      |> scoped(scope, state)
      |> Ash.Query.after_action(fn _query, people ->
        {:ok, tell_namesakes(people, master?(state))}
      end)
    end)
  end

  def telling_apart(field), do: field

  @doc """
  The accounts `people` (each with its `name`, `email`, `site_id` and `confirmed_at`), each with how
  many accounts of its name come before it on its own site (`namesakes_before`, masters count among
  masters) and, for a master reader, whether the name is on another site or among the masters too
  (`namesake_elsewhere`), in `calculations`. One read for all of them, none for nobody; a site's
  reader reads only the sites of `people`. An account has no time it was made: the confirmed ones
  come in the order they were confirmed, the others after them, so a number already given does not
  move. The name is the one `MishkaAutomation.People.display/1,2` gives, letters big or small alike;
  a bot's account is no namesake.
  """
  @spec tell_namesakes([map()], boolean()) :: [map()]
  def tell_namesakes([], _master?), do: []

  def tell_namesakes(people, master?) do
    namesakes = people |> namesakes(master?) |> Enum.group_by(&name_key/1)

    Enum.map(people, fn person ->
      {here, elsewhere} =
        namesakes
        |> Map.get(name_key(person), [])
        |> Enum.split_with(&(&1.site_id == person.site_id))

      told = %{
        namesakes_before: before(here, person.id),
        namesake_elsewhere: elsewhere != []
      }

      Map.update(person, :calculations, told, &Map.merge(&1, told))
    end)
  end

  # How many of `here` come before the account `id`, which is among them unless it is a bot's.
  defp before(here, id) do
    case Enum.find(here, &(&1.id == id)) do
      nil -> 0
      own -> Enum.count(here, &(rank(&1) < rank(own)))
    end
  end

  defp namesakes(people, master?) do
    keys = people |> Enum.map(&name_key/1) |> Enum.uniq()

    User
    |> Ash.Query.for_read(:picker_read)
    |> Ash.Query.filter(^Account.person_expr())
    |> on_sites_of(people, master?)
    |> Ash.Query.filter(
      fragment(
        "lower(coalesce(nullif(?, ''), CASE WHEN strpos(translate(split_part(?::text, '@', 1), '._+-', '    '), '  ') > 0 THEN btrim(regexp_replace(translate(split_part(?::text, '@', 1), '._+-', '    '), ' +', ' ', 'g')) ELSE btrim(translate(split_part(?::text, '@', 1), '._+-', '    ')) END))",
        name,
        email,
        email,
        email
      ) in ^keys
    )
    |> Ash.Query.select([:id, :name, :email, :site_id, :confirmed_at])
    |> Ash.read!(authorize?: false)
  end

  defp on_sites_of(query, _people, true), do: query

  defp on_sites_of(query, people, false) do
    sites = people |> Enum.map(& &1.site_id) |> Enum.uniq()
    {masters, sites} = Enum.split_with(sites, &is_nil/1)

    case masters do
      [] -> Ash.Query.filter(query, site_id in ^sites)
      _some -> Ash.Query.filter(query, site_id in ^sites or is_nil(site_id))
    end
  end

  defp name_key(%{email: email, name: name}),
    do: email |> People.display(name) |> String.downcase()

  defp rank(%{confirmed_at: nil, id: id}), do: {1, 0, id}
  defp rank(%{confirmed_at: at, id: id}), do: {0, DateTime.to_unix(at, :microsecond), id}

  @doc """
  A page of a people picker whose search box holds `text`: the people `search_people/2` finds, each
  told apart as `telling_apart/1` reads them. `loader` is the gervaz relation loader of the form or
  of the table that asks, and answers as it does.
  """
  @spec search_told(module(), map(), map(), String.t(), keyword()) :: term()
  def search_told(loader, field, state, text, opts) do
    told = telling_apart(field)

    searched =
      Map.put(field, :load, fn query, state ->
        query |> search_people(text) |> told.load.(state)
      end)

    loader.load_paginated_options(
      searched,
      state,
      User,
      loader.resolve_display_field(field, User),
      Keyword.get(opts, :page, 1),
      nil
    )
  end

  defp scoped(query, scope, state) when is_function(scope, 2), do: scope.(query, state)
  defp scoped(query, _scope, _state), do: query

  @doc """
  What a person reads as in a picker: their name (`MishkaAutomation.People.display/1`), never their
  address. A second account of one name on a site is "Name (2)" (`telling_apart/1`); for a
  master, a name that is on another site too, or among the masters, also says where
  ("Name · site name", "Name · master"). Both are read from what `telling_apart/1` loaded, and the
  site's name from the sites the node keeps in memory (`MishkaCmsCore.Runtime.States.SiteState`),
  so a label reads nothing. A master a site's form already names is "A master" to the site's own
  people: a picker reads whom it holds whatever its options are.
  """
  @spec person_label(map(), map()) :: String.t()
  def person_label(%{email: _read} = person, state) do
    viewer = Map.get(state, :current_user)

    case named?(person, viewer) do
      true -> person |> People.display() |> numbered_person(person) |> placed(person, viewer)
      false -> People.a_master()
    end
  end

  defp numbered_person(name, %{calculations: %{namesakes_before: before}})
       when is_integer(before) and before > 0,
       do: "#{name} (#{before + 1})"

  defp numbered_person(name, _person), do: name

  defp placed(name, %{calculations: %{namesake_elsewhere: true}} = person, viewer) do
    case AdminSite.master?(viewer) do
      true -> "#{name} · #{where(person)}"
      false -> name
    end
  end

  defp placed(name, _person, _viewer), do: name

  defp named?(%{site_id: nil, id: id}, viewer),
    do: match?(%{id: ^id}, viewer) or AdminSite.master?(viewer)

  defp named?(_person, _viewer), do: true

  defp where(%{site_id: nil}), do: gettext("master")

  defp where(%{site_id: site_id}) do
    case SiteState.get(site_id) do
      {:ok, %{name: name}} when is_binary(name) -> name
      _gone -> gettext("another site")
    end
  end

  @doc """
  What a person who answers the cards of a workflow reads as (`person_label/2`), one who is of another
  site by now as such: they are asked no more, and only a master reads who they are. One who cannot open
  Decisions now (`card_people/2` left them out) reads as such too; a site's own people are not told so of a
  master.
  """
  @spec answerer_label(map(), map()) :: String.t()
  def answerer_label(%{site_id: theirs} = person, state) do
    own = site_id(state)

    cond do
      is_binary(theirs) and is_binary(own) and theirs != own ->
        gettext("{$name}, no longer of this site", name: read_name(person, state))

      opens_decisions?(person) or (is_nil(theirs) and not master?(state)) ->
        person_label(person, state)

      true ->
        shut_out_label(person_label(person, state))
    end
  end

  defp opens_decisions?(person),
    do: match?(%{opens_decisions: true}, Map.get(person, :calculations))

  defp shut_out_label(name), do: gettext("{$name}, cannot open Decisions now", name: name)

  @doc """
  That some of the people the field `name` of a form holds cannot open Decisions now, how many, and who
  answers in their place; nil for none. It counts the labels the field shows (`answerer_label/2`), so it
  reads nothing.
  """
  @spec shut_out(map(), atom()) :: String.t() | nil
  def shut_out(state, name) do
    [before, rest] = "\n" |> shut_out_label() |> String.split("\n")

    state
    |> Map.get(:relation_options, %{})
    |> get_in([name, :selected_options])
    |> List.wrap()
    |> Enum.count(fn {label, _id} ->
      String.starts_with?(label, before) and String.ends_with?(label, rest)
    end)
    |> case do
      0 ->
        nil

      count ->
        gettext(
          "{$count} of them cannot open Decisions now, so their cards wait for the others or a full admin.",
          count: count
        )
    end
  end

  @doc """
  The names of `people` (accounts with `id`, `email`, `name` and `site_id`) as `viewer` reads them,
  by id: who is named at all is `MishkaAutomation.People.shown/2`'s rule, and one named by name is
  told from another of the name as in the pickers. One read for all of them, none for nobody.
  """
  @spec names_for([map()], map() | nil) :: %{String.t() => String.t()}
  def names_for(people, viewer) do
    state = %{current_user: viewer}

    people
    |> tell_namesakes(AdminSite.master?(viewer))
    |> Map.new(&{&1.id, read_name(&1, state)})
  end

  defp read_name(person, state) do
    viewer = Map.get(state, :current_user)

    case People.shown_address(person, viewer) do
      nil -> People.shown(person, viewer)
      _read -> person_label(person, state)
    end
  end

  @doc """
  A picker of a workflow's owner: the people who hold a role in the form's project (`defaults`,
  `project_id`) and the owner it has now (`defaults`, `owner_id`); for a master, who may give it to
  anyone, `people/2`.
  """
  @spec members(Ash.Query.t(), map()) :: Ash.Query.t()
  def members(query, state) do
    owner = state |> Map.get(:defaults, %{}) |> value(:owner_id)

    case {master?(state), Enum.reject([owner | member_ids(state)], &is_nil/1)} do
      {true, _user_ids} ->
        people(query, state)

      {false, []} ->
        Ash.Query.filter(query, false)

      {false, user_ids} ->
        query
        |> Ash.Query.filter(id in ^user_ids)
        |> Ash.Query.sort(email: :asc, id: :asc)
    end
  end

  defp master?(%{master_user?: true}), do: true
  defp master?(%{current_user: user}), do: MishkaCmsCore.Accounts.AdminSite.master?(user)
  defp master?(_state), do: false

  @doc """
  A picker of the people a project may take: the accounts of the form's site that hold no role in
  its project yet (`defaults`, `project_id`), never the person on the page (nobody gives
  themselves a role), by email.
  """
  @spec newcomers(Ash.Query.t(), map()) :: Ash.Query.t()
  def newcomers(query, state) do
    taken = [user_id(state) | member_ids(state)] |> Enum.reject(&is_nil/1)

    case site_id(state) do
      nil ->
        Ash.Query.filter(query, false)

      site_id ->
        query
        |> Ash.Query.filter(site_id == ^site_id and id not in ^taken and ^Account.person_expr())
        |> Ash.Query.sort(email: :asc, id: :asc)
    end
  end

  @doc """
  A picker of the people who may be given access on People: the accounts of the form's site who
  hold no role in any of its projects and are not removed from Automation, never the person on
  the page, by email. Two reads of ids: the site's members and its open removals.
  """
  @spec outsiders(Ash.Query.t(), map()) :: Ash.Query.t()
  def outsiders(query, state) do
    case site_id(state) do
      nil ->
        Ash.Query.filter(query, false)

      site_id ->
        taken =
          [user_id(state) | inside_ids(site_id)]
          |> Enum.reject(&is_nil/1)
          |> Enum.uniq()

        query
        |> Ash.Query.filter(site_id == ^site_id and id not in ^taken and ^Account.person_expr())
        |> Ash.Query.sort(email: :asc, id: :asc)
    end
  end

  defp inside_ids(site_id) do
    members =
      ProjectMember
      |> Ash.Query.select([:user_id])
      |> Ash.read!(tenant: site_id, authorize?: false)

    removed =
      MishkaAutomation.Removal
      |> Ash.Query.filter(is_nil(given_back_at))
      |> Ash.Query.select([:user_id])
      |> Ash.read!(tenant: site_id, authorize?: false)

    Enum.map(members ++ removed, & &1.user_id)
  end

  @doc """
  A picker of the form's site's projects whose people the person on the page may manage: all of
  them for a master or a holder of all of Automation, else those they are a publisher of; by name.
  """
  @spec managed_projects(Ash.Query.t(), map()) :: Ash.Query.t()
  def managed_projects(query, state) do
    case site_id(state) do
      nil ->
        Ash.Query.filter(query, false)

      site_id ->
        query
        |> Ash.Query.filter(site_id == ^site_id)
        |> mine(state.current_user, [:publisher])
        |> Ash.Query.sort(name: :asc, id: :asc)
    end
  end

  defp member_ids(state) do
    case state |> Map.get(:defaults, %{}) |> value(:project_id) do
      project_id when is_binary(project_id) ->
        ProjectMember
        |> Ash.Query.filter(project_id == ^project_id)
        |> Ash.Query.select([:user_id])
        |> Ash.read!(tenant: site_id(state), authorize?: false)
        |> Enum.map(& &1.user_id)

      _none ->
        []
    end
  end

  @doc """
  A picker of the form's site's projects a workflow may be made in: all of them for a master or a
  holder of all of Automation, else those the person is an editor or publisher of; by name.
  """
  @spec projects(Ash.Query.t(), map()) :: Ash.Query.t()
  def projects(query, state) do
    case site_id(state) do
      nil ->
        Ash.Query.filter(query, false)

      site_id ->
        query
        |> Ash.Query.filter(site_id == ^site_id)
        |> mine(state.current_user, [:editor, :publisher])
        |> Ash.Query.sort(name: :asc, id: :asc)
    end
  end

  @doc """
  A picker of the form's site's projects the person may start work in, as `Run :start` asks: all of them
  for a master or a holder of all of Automation, else those where their role holds `run`
  (`MishkaAutomation.Settings.Roles`); by name.
  """
  @spec run_projects(Ash.Query.t(), map()) :: Ash.Query.t()
  def run_projects(query, state) do
    case site_id(state) do
      nil ->
        Ash.Query.filter(query, false)

      site_id ->
        query
        |> Ash.Query.filter(site_id == ^site_id)
        |> mine(state.current_user, ProjectRole.at_least(:runner, site_id))
        |> Ash.Query.sort(name: :asc, id: :asc)
    end
  end

  @doc "Whether `project_id` is one of `run_projects/2` for `user` on the site `site_id`. At most two queries."
  @spec runs_in?(map(), String.t(), String.t()) :: boolean()
  def runs_in?(user, site_id, project_id) do
    MishkaAutomation.Project
    |> Ash.Query.filter(id == ^project_id)
    |> run_projects(%{current_user: user, defaults: %{site_id: site_id}})
    |> Ash.exists?(tenant: site_id, authorize?: false)
  end

  @doc """
  A picker of every project of the form's site, by name: the projects a connection of that site
  may be kept for. The person already holds the site's Automation settings.
  """
  @spec site_projects(Ash.Query.t(), map()) :: Ash.Query.t()
  def site_projects(query, state) do
    case site_id(state) do
      nil ->
        Ash.Query.filter(query, false)

      site_id ->
        query |> Ash.Query.filter(site_id == ^site_id) |> Ash.Query.sort(name: :asc, id: :asc)
    end
  end

  @doc """
  `query` of workflows kept to the ones `user` may change in the builder, as `:save_draft`'s policy says: every
  one for a master or a holder of all of Automation, else those of the projects they are an editor of. No
  workflow a bot runs as and no template try, which no page opens in the builder.
  """
  @spec changeable_workflows(Ash.Query.t(), map() | nil) :: Ash.Query.t()
  def changeable_workflows(query, nil), do: Ash.Query.filter(query, false)

  def changeable_workflows(query, user) do
    query = Ash.Query.filter(query, listed)

    case AdminSite.master?(user) or AccessPermissions.match?(user, %{}, permissions: @all) do
      true ->
        query

      false ->
        %{id: user_id, site_id: site_id} = user
        roles = ProjectRole.at_least(:editor, site_id)
        Ash.Query.filter(query, exists(project.members, user_id == ^user_id and role in ^roles))
    end
  end

  defp mine(query, %{site_id: nil}, _roles), do: query

  defp mine(query, user, roles) do
    case AccessPermissions.match?(user, %{}, permissions: @all) do
      true ->
        query

      false ->
        user_id = user.id

        project_ids =
          ProjectMember
          |> Ash.Query.filter(user_id == ^user_id and role in ^roles)
          |> Ash.Query.select([:project_id])
          |> Ash.read!(tenant: user.site_id, authorize?: false)
          |> Enum.map(& &1.project_id)

        Ash.Query.filter(query, id in ^project_ids)
    end
  end

  @doc """
  The project of the site `site_id` a new workflow of `user` starts in: the one named as a new
  site's first project is (`MishkaAutomation.Project.default_name/0`, "General") when `user` may
  make a workflow in it, else the first of `projects/2` by name; `nil` when there is none. `among` keeps it to
  these ids, and `offered` is the picker it is the first of when that is another one (`run_projects/2`).
  """
  @spec default_project(map(), String.t(), [String.t()] | :all, (Ash.Query.t(), map() ->
                                                                   Ash.Query.t())) ::
          struct() | nil
  def default_project(user, site_id, among \\ :all, offered \\ &projects/2) do
    general = MishkaAutomation.Project.default_name()

    mine =
      MishkaAutomation.Project
      |> Ash.Query.new()
      |> among(among)
      |> offered.(%{current_user: user, defaults: %{site_id: site_id}})
      |> Ash.Query.limit(1)

    named = Ash.Query.filter(mine, name == ^general)

    Ash.read_one!(named, tenant: site_id, authorize?: false) ||
      Ash.read_one!(mine, tenant: site_id, authorize?: false)
  end

  defp among(query, :all), do: query
  defp among(query, ids), do: Ash.Query.filter(query, id in ^ids)

  @doc """
  A picker of workflows for the Decisions page's workflow pick: a master's on the site picked in
  the form (`site_id/1`), or every site's while they have picked none; anyone else's on their own
  site only, whatever the form says. Template tries are left out; by name.
  """
  @spec workflows(Ash.Query.t(), map()) :: Ash.Query.t()
  def workflows(query, state) do
    query = Ash.Query.filter(query, listed)

    filtered =
      case {master?(state), site_id(state), state |> Map.get(:current_user) |> own_site()} do
        {true, nil, _own} -> query
        {true, site_id, _own} -> Ash.Query.filter(query, site_id == ^site_id)
        {false, _site_id, own} when is_binary(own) -> Ash.Query.filter(query, site_id == ^own)
        {false, _site_id, _nobody} -> Ash.Query.filter(query, false)
      end

    Ash.Query.sort(filtered, name: :asc, id: :asc)
  end

  @doc """
  `query` of workflows, each read with what tells it from another of its name on its site, for
  `workflow_label/2`: its project when the other is in another one, else its number in the order
  they were made. An archived one is told from the archived ones only. In the picker's own query.
  """
  @spec told_apart(Ash.Query.t()) :: Ash.Query.t()
  def told_apart(query) do
    namesake = namesake()

    query
    |> Ash.Query.load(:project_name)
    |> Ash.Query.calculate(:project_slug, :string, expr(project.slug))
    |> Ash.Query.calculate(
      :name_elsewhere,
      :boolean,
      expr(exists(Workflow, ^namesake and project_id != parent(project_id)))
    )
    |> Ash.Query.calculate(:names_before, :integer, names_before(namesake))
  end

  # Another workflow of the name on the row's site, archived when the row is.
  defp namesake do
    expr(
      listed and name == parent(name) and site_id == parent(site_id) and
        ((state == :archived and parent(state) == :archived) or
           (state != :archived and parent(state) != :archived))
    )
  end

  # `namesake/0` holds the row's site, so the count reads past the tenant a master has none of.
  defp names_before(namesake) do
    earlier =
      expr(
        inserted_at < parent(inserted_at) or
          (inserted_at == parent(inserted_at) and id < parent(id))
      )

    expr(
      count(Workflow,
        multitenancy: :bypass,
        filter: ^namesake and project_id == parent(project_id) and ^earlier
      )
    )
  end

  @doc """
  What a workflow reads as in `workflows/2`: its name, "(archived)" when it is, with its site's for
  a master on All sites, from the sites the node keeps in memory
  (`MishkaCmsCore.Runtime.States.SiteState`, no query). One read by `told_apart/1` is told from
  another of its name: "Orders · Shop", "Orders (2)".
  """
  @spec workflow_label(map(), map()) :: String.t()
  def workflow_label(%{site_id: site_id} = workflow, %{current_user: %{site_id: nil}})
      when is_binary(site_id) do
    case SiteState.get(site_id) do
      {:ok, %{name: site}} -> "#{workflow_name(workflow)} · #{site}"
      _gone -> workflow_name(workflow)
    end
  end

  def workflow_label(workflow, _state), do: workflow_name(workflow)

  defp workflow_name(%{state: :archived} = workflow),
    do: dgettext("mishka_gervaz", "{$name} (archived)", name: apart(workflow))

  defp workflow_name(workflow), do: apart(workflow)

  defp apart(%{name: name, calculations: %{names_before: before} = read} = workflow) do
    name = if before in [nil, 0], do: name, else: "#{name} (#{before + 1})"

    if read.name_elsewhere,
      do: "#{name} · #{numbered(%{name: workflow.project_name, slug: read.project_slug})}",
      else: name
  end

  defp apart(%{name: name}), do: name

  @doc """
  The options of a CMS event picker (a `:select` field in `:search` mode): the events a trigger
  may start on in the form's site (`MishkaAutomation.Triggers.Events.options/2`), grouped by
  extension and resource, each label holding its key so a search finds either. The event the form
  already holds stays among them when it is no longer offered. No query: the events are read from
  memory and the site's extensions from the settings cache.
  """
  @spec events(map()) :: [{String.t(), [{String.t(), String.t()}]}]
  def events(state) do
    kept =
      case MishkaAutomationWeb.FormState.value(state, :event, "") do
        "" -> nil
        event -> event
      end

    MishkaAutomation.Triggers.Events.options(site_id(state), kept)
  end

  @doc """
  A picker of the CMS permissions the person holds (each name one of theirs, or one under a wildcard
  of theirs), by name: what they may ask of whoever starts a workflow
  (`MishkaAutomation.Workflow.StarterPermission`). Theirs are read when not loaded yet.
  """
  @spec held_permissions(Ash.Query.t(), map()) :: Ash.Query.t()
  def held_permissions(query, state) do
    %{permissions: held} =
      AccessPermissions.with_permissions(Map.get(state, :current_user)) || %{permissions: []}

    {wildcards, names} =
      held |> Enum.map(& &1.name) |> Enum.split_with(&String.ends_with?(&1, "*"))

    wildcards
    |> Enum.map(&String.trim_trailing(&1, "*"))
    |> Enum.reduce(Ash.Expr.expr(name in ^names), fn prefix, held ->
      Ash.Expr.expr(^held or string_starts_with(name, ^prefix))
    end)
    |> then(&Ash.Query.filter(query, ^&1))
    |> Ash.Query.sort(name: :asc, id: :asc)
  end

  @doc "A picker of sites for a master's form: the active ones, by name."
  @spec sites(Ash.Query.t(), map()) :: Ash.Query.t()
  def sites(query, _state),
    do: query |> Ash.Query.filter(active == true) |> Ash.Query.sort(name: :asc, id: :asc)

  @doc """
  The options of a template picker (a `:select` field in `:search` mode): the templates the person
  may use on the form's site (`MishkaAutomation.Template.list/1`), each `{name, key}` under its
  group, so a search finds a template by its name or its group and the list is read a page at a
  time. One list read for each search or page.
  """
  @spec templates(map()) :: [{String.t(), [{String.t(), String.t()}]}]
  def templates(state) do
    state
    |> offered()
    |> Enum.group_by(&(&1.group || ""), &{&1.name, &1.key})
    |> Enum.sort_by(fn {group, _options} -> group end)
  end

  @doc """
  The templates of the gallery `person` may use on `site_id`: one whose extension is missing is left
  out. A page reads it as its "New workflow" form opens and hands it in the form's `defaults`
  (`gallery`), so no change of the form reads it again.
  """
  @spec gallery(map() | nil, String.t() | nil) :: [MishkaAutomation.Template.Page.Entry.t()]
  def gallery(person, site_id),
    do:
      %{actor: person, site_id: site_id}
      |> MishkaAutomation.Template.list()
      |> Enum.filter(&is_nil(&1.refused))

  defp offered(state) do
    site_id = site_id(state)
    defaults = Map.get(state, :defaults) || %{}

    case {defaults[:site_id], defaults} do
      {^site_id, %{gallery: gallery}} -> gallery
      _of_another_site -> gallery(Map.get(state, :current_user), site_id)
    end
  end

  @doc """
  The template cards under the "New workflow" form's template search
  (`MishkaAutomationWeb.FieldTypes.TemplateCards`), from the templates the person may use on the
  form's site (`gallery/2`):

    * `{:featured, entries}`: the newest `count` featured on that site
      (`MishkaAutomation.TemplateFeature`), the newest featured first;
    * `{:newest, entries}` when the site features none: the newest `count`, the saved ones newest
      first, then the modules in their order, so the cards are never empty while a template is.
  """
  @spec start_templates(map(), pos_integer()) ::
          {:featured | :newest, [MishkaAutomation.Template.Page.Entry.t()]}
  def start_templates(state, count \\ 3) do
    entries = offered(state)

    case entries
         |> Enum.filter(& &1.featured_at)
         |> Enum.sort_by(& &1.featured_at, {:desc, DateTime}) do
      [] ->
        {saved, modules} = Enum.split_with(entries, & &1.saved?)
        {:newest, Enum.take(saved ++ modules, count)}

      featured ->
        {:featured, Enum.take(featured, count)}
    end
  end

  @doc """
  A form's `on_validate` hook for the "New workflow" form: `site_picked/2`, `template_picked/2` and
  `wish_told/2`.
  """
  @spec picked(map(), map()) :: map()
  def picked(params, state),
    do: params |> site_picked(state) |> template_picked(state) |> wish_told(state)

  @doc """
  The sentence typed under "What should it do?" also fills "What it does, in one sentence"
  (`MishkaAutomation.Resources.Changes.KeepWish.sentence/1`) while that is empty or holds what this
  put there; a sentence of the person's own stays.
  """
  @spec wish_told(map(), map()) :: map()
  def wish_told(%{"_target" => ["form", "wish"], "form" => %{} = form} = params, state) do
    told = state |> FormState.value(:wish, "") |> KeepWish.sentence()

    case form["description"] in [nil, "", told] do
      true ->
        Map.put(
          params,
          "form",
          Map.put(form, "description", KeepWish.sentence(form["wish"]) || "")
        )

      false ->
        params
    end
  end

  def wish_told(params, _state), do: params

  @doc """
  The template picked in the "New workflow" form's "From a template", in its search or on one of
  the cards under it (`start_templates/2`), is sent to the page as `{:template_picked, key}`,
  which opens that template's one-click window on the Templates page.
  The params stay as they are.
  """
  @spec template_picked(map(), map()) :: map()
  def template_picked(%{"_target" => ["form", field], "form" => form} = params, _state)
      when field in ["template", "recent_template"] do
    case form[field] do
      key when is_binary(key) and key != "" -> send(self(), {:template_picked, key})
      _none -> :ok
    end

    params
  end

  def template_picked(params, _state), do: params

  @doc """
  A form's `on_validate` hook: the Site picked in a master's form is sent to the page as
  `{:site_picked, resource, site_id}` (gervaz runs the form in the page's process), so the page can
  put what that site offers in the form's `defaults` (`site_id` with it). The params stay as they
  are.
  """
  @spec site_picked(map(), map()) :: map()
  def site_picked(
        %{"_target" => ["form", "site_id"], "form" => %{"site_id" => site_id}} = params,
        %{master_user?: true, static: %{resource: resource}}
      )
      when is_binary(site_id) and site_id != "" do
    send(self(), {:site_picked, resource, site_id})
    params
  end

  def site_picked(params, _state), do: params

  @doc """
  Whether the page's `defaults` speak for the site the form works in now: they name it as
  `site_id`, as the page writes them for a site admin at once and for a master once told.
  """
  @spec ready?(map()) :: boolean()
  def ready?(state) do
    site_id = site_id(state)
    is_binary(site_id) and site_id == state |> Map.get(:defaults, %{}) |> value(:site_id)
  end

  defp user_id(%{current_user: %{id: id}}), do: id
  defp user_id(_state), do: nil

  @doc """
  A picker of the people a Decisions card may be given to: those the page found may answer it
  (`defaults`, `answerer_ids`, from `MishkaAutomation.Decisions.People.may_answer/2`), by email.
  """
  @spec answerers(Ash.Query.t(), map()) :: Ash.Query.t()
  def answerers(query, state) do
    case state |> Map.get(:defaults, %{}) |> value(:answerer_ids) do
      [_ | _] = user_ids ->
        query
        |> Ash.Query.filter(id in ^user_ids)
        |> Ash.Query.sort(email: :asc, id: :asc)

      _nobody ->
        Ash.Query.filter(query, false)
    end
  end

  @doc """
  A table filter's picker of the projects the person sees, as the table's own read sees them:
  every site's for a master on All sites, else their site's, all of them for a holder of all of
  Automation, else those they hold any role in; by name.
  """
  @spec seen_projects(Ash.Query.t(), map()) :: Ash.Query.t()
  def seen_projects(query, %{current_user: user}),
    do: query |> seen(user) |> Ash.Query.sort(name: :asc, id: :asc)

  @doc """
  What a project reads as in `seen_projects/2`: its name, with its site's for a master on All
  sites when the filter loads the site (`preload do master [:site] end`).
  """
  @spec seen_project(map(), map()) :: String.t()
  def seen_project(%{site: %{name: site}} = project, %{current_user: %{site_id: nil}}),
    do: "#{numbered(project)} · #{site}"

  def seen_project(project, _state), do: numbered(project)

  @doc """
  What a project reads as in the picker of a form: its name, with its site's for a master (from the sites
  the node keeps in memory, no query). A site may have two projects of one name from before it refused
  that, so the second reads "General (2)", as its address does.
  """
  @spec project_label(map(), map()) :: String.t()
  def project_label(%{site_id: site_id} = project, %{current_user: %{site_id: nil}})
      when is_binary(site_id) do
    case SiteState.get(site_id) do
      {:ok, %{name: site}} -> "#{numbered(project)} · #{site}"
      _gone -> numbered(project)
    end
  end

  def project_label(project, _state), do: numbered(project)

  @doc """
  A project's name in a list of one site: its name, "General (2)" for the second of two that had the same
  one before a site refused it (`MishkaAutomation.Resources.Validations.ProjectName`). Give it the `slug`.
  """
  @spec project_name(map()) :: String.t()
  def project_name(project), do: numbered(project)

  @doc "A memory's name in a list: a project's own memory is told apart as its project is (load `project: [:slug]`)."
  @spec memory_name(map()) :: String.t()
  def memory_name(%{name: name, project: %{slug: slug}}), do: numbered(%{name: name, slug: slug})
  def memory_name(%{name: name}), do: to_string(name)

  # `MishkaSlug.Change` ends the slug of a name that is taken with a number.
  defp numbered(%{name: name, slug: slug}) when is_binary(slug) do
    with [_all, number] <- Regex.run(~r/-(\d+)$/, slug),
         false <- String.ends_with?(name, number) do
      "#{name} (#{number})"
    else
      _its_own_name -> name
    end
  end

  defp numbered(%{name: name}), do: name

  @doc """
  A table filter's picker of the people who may own a workflow the person sees: the person, and
  the editors and publishers of the projects of `seen_projects/2`; by email.
  """
  @spec seen_people(Ash.Query.t(), map()) :: Ash.Query.t()
  def seen_people(query, %{current_user: user}) do
    project_ids =
      MishkaAutomation.Project
      |> seen(user)
      |> Ash.Query.select([:id])
      |> Ash.read!(action: :read_any, authorize?: false)
      |> Enum.map(& &1.id)

    user_ids =
      ProjectMember
      |> Ash.Query.filter(project_id in ^project_ids and role in [:editor, :publisher])
      |> Ash.Query.select([:user_id])
      |> Ash.read!(action: :read_any, authorize?: false)
      |> Enum.map(& &1.user_id)

    query
    |> Ash.Query.filter(id in ^Enum.uniq([user.id | user_ids]))
    |> Ash.Query.sort(email: :asc, id: :asc)
  end

  defp seen(query, %{site_id: nil}), do: query

  defp seen(query, %{site_id: site_id} = user) do
    query = Ash.Query.filter(query, site_id == ^site_id)

    case AccessPermissions.match?(user, %{}, permissions: @all) do
      true ->
        query

      false ->
        user_id = user.id

        project_ids =
          ProjectMember
          |> Ash.Query.filter(user_id == ^user_id)
          |> Ash.Query.select([:project_id])
          |> Ash.read!(tenant: site_id, authorize?: false)
          |> Enum.map(& &1.project_id)

        Ash.Query.filter(query, id in ^project_ids)
    end
  end
end
