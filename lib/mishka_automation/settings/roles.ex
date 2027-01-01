# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.Roles do
  @moduledoc """
  What each project role may do on a site: the "Who may use it" table of the Settings page (#31),
  and the rule every project policy reads (`MishkaAutomation.Resources.Checks.ProjectRole`). A
  person's role in a project (`MishkaAutomation.ProjectMember`) is one of `viewer`, `runner`,
  `editor` and `publisher`; the site owner (a person holding all of Automation) may do
  everything.

  | Ability | Lets a role | As it ships |
  |---|---|---|
  | `see` | see the project's workflows, runs and their data | every role |
  | `run` | start a run by hand | runner, editor, publisher |
  | `answer` | answer the project's decision cards that ask for a role | runner, editor, publisher |
  | `edit` | make and change drafts | editor, publisher |
  | `publish` | publish, pause, archive and move workflows, manage the members | publisher |
  | `raise` | raise a level or a budget | the site owner only |
  | `settings` | change these settings | the site owner only |

  A site keeps its own table under `automation.roles` (`%{role => [ability]}`), a master on All
  sites every site's default, through `MishkaAutomation.Settings.Store`; a role a site never
  changed keeps the shipped row. A change applies at once: the next read, start or save of every
  member of that role is checked against it (the core's settings are read from memory, so a check
  costs no query).

  Each ability is what one role stands for (`role_ability/1`): a policy written
  `{ProjectRole, role: :runner}` lets in every role of the site that holds `run`.

  ## The CMS permissions

  Automation's two permissions of the CMS (`admin:dashboard:automation`, `admin:api:automation`)
  are held by people, granted on the CMS's own Users page or in "Who has ..." of this table
  (`MishkaAutomation.People.Holders`); `holders/3` reads who holds one on a
  site, as the core's checks match it: the permission, anything under it, or a wildcard above it.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Bots.Account
  alias MishkaAutomation.Settings.Store
  alias MishkaCmsCore.Settings

  @key "automation.roles"
  @abilities ~w(see run answer edit publish raise settings)
  @owners_only ~w(raise settings)
  @roles ~w(viewer runner editor publisher)
  @shipped %{
    "viewer" => ~w(see),
    "runner" => ~w(see run answer),
    "editor" => ~w(see run answer edit),
    "publisher" => ~w(see run answer edit publish)
  }
  @stands_for %{viewer: "see", runner: "run", editor: "edit", publisher: "publish"}

  @doc "The settings key the table is kept under."
  @spec key() :: String.t()
  def key, do: @key

  @doc "Every ability a role may hold, in the order of the table."
  @spec abilities() :: [String.t()]
  def abilities, do: @abilities

  @doc "The project roles a site may change, lowest first (the site owner is not one of them)."
  @spec roles() :: [String.t()]
  def roles, do: @roles

  @doc "The ability a project role stands for: `see`, `run`, `edit` or `publish`."
  @spec role_ability(atom()) :: String.t()
  def role_ability(role), do: Map.fetch!(@stands_for, role)

  @doc "What the role `role` (`\"owner\"` for the site owner) may do on `site_id`."
  @spec role_abilities(String.t(), String.t() | nil) :: [String.t()]
  def role_abilities("owner", _site_id), do: @abilities

  def role_abilities(role, site_id) do
    case Map.get(Store.map(@key, site_id), role) do
      [_ | _] = set -> Enum.filter(@abilities, &(&1 in set))
      _unset -> Map.get(@shipped, role, ["see"])
    end
  end

  @doc """
  The project roles that hold `ability` on `site_id`, as atoms, lowest first. A policy lets in a
  member whose role is one of them.
  """
  @spec holding(String.t(), String.t() | nil) :: [atom()]
  def holding(ability, site_id) do
    set = Store.map(@key, site_id)

    for role <- @roles,
        ability in (Map.get(set, role) |> held(role)),
        do: String.to_existing_atom(role)
  end

  defp held([_ | _] = set, _role), do: set
  defp held(_unset, role), do: Map.fetch!(@shipped, role)

  @doc """
  The roles holding `answer` on every site at once, from memory: `default`, every site's that
  keeps no table of its own (All sites' table, else the shipped one), and `sites`, each site whose
  own table answers with other roles. A read of every site's cards asks it once
  (`MishkaAutomation.Decisions.Audience`).
  """
  @spec answer_sets() :: %{default: [atom()], sites: %{String.t() => [atom()]}}
  def answer_sets do
    default = holding("answer", nil)

    sites =
      for {site_id, _own} <- Settings.per_site(@key),
          roles = holding("answer", site_id),
          roles != default,
          into: %{},
          do: {site_id, roles}

    %{default: default, sites: sites}
  end

  @doc """
  Saves what the role `role` may do on `site_id` as `actor`: it must at least see, a role that
  publishes must also change a draft, and raising a level or changing these settings stay the
  site owner's. Answers `{:ok, abilities}` or `{:error, sentence}`.
  """
  @spec save(map(), String.t() | nil, String.t(), [String.t()]) ::
          {:ok, [String.t()]} | {:error, term()}
  def save(_actor, _site_id, "owner", _abilities),
    do: {:error, gettext("The site owner may do everything. This role cannot be changed.")}

  def save(actor, site_id, role, abilities) when role in @roles do
    kept = Enum.filter(@abilities -- @owners_only, &(&1 in abilities))

    cond do
      "see" not in kept ->
        {:error, gettext(~s(Without "See workflows and runs" nothing else can work.))}

      "publish" in kept and "edit" not in kept ->
        {:error, gettext("A role that may publish must also be able to change a draft.")}

      true ->
        table = Map.put(Store.map(@key, site_id), role, kept)
        with {:ok, _value} <- Store.put(actor, site_id, @key, table), do: {:ok, kept}
    end
  end

  def save(_actor, _site_id, _role, _abilities), do: {:error, :refused}

  @doc """
  The people of `site_id` (every site's for nil) who hold the CMS permission `key`, or anything
  under the prefix of `{:under, prefix}` (such as `{:under, "admin:dashboard:automation"}`): it,
  anything under it, or a wildcard above it (`*`, `admin:*`, `admin:dashboard:*`). A bot's account is
  nobody of them (`MishkaAutomation.Bots.Account.person_expr/0`). `:masters` in the site's place is the
  people of no site. One query; `:count` is all of
  them, `:names` the first `limit`, by email.
  """
  @spec holders(String.t() | {:under, String.t()}, String.t() | :masters | nil, pos_integer()) ::
          %{
            count: non_neg_integer(),
            names: [String.t()]
          }
  def holders(key, site_id, limit \\ 4)

  def holders({:under, prefix}, site_id, limit), do: holders(prefix, site_id, limit)

  def holders(key, site_id, limit) do
    people =
      MishkaCmsCore.Accounts.User
      |> Ash.Query.select([:id, :email])
      |> of_permission(key)
      |> in_site(site_id)
      |> Ash.Query.sort(email: :asc)
      |> Ash.read!(authorize?: false, tenant: nil)

    %{count: length(people), names: people |> Enum.take(limit) |> Enum.map(&to_string(&1.email))}
  end

  @doc """
  The accounts of `query` that are a person's and hold the CMS permission `key`, anything under it or a
  wildcard above it: whom `holders/3` counts.
  """
  @spec of_permission(Ash.Query.t(), String.t()) :: Ash.Query.t()
  def of_permission(query, key) do
    covering = covering(key)
    under = key <> ":%"

    query
    |> Ash.Query.filter(exists(permissions, name in ^covering or like(name, ^under)))
    |> Ash.Query.filter(^Account.person_expr())
  end

  defp in_site(query, nil), do: query
  defp in_site(query, :masters), do: Ash.Query.filter(query, is_nil(site_id))
  defp in_site(query, site_id), do: Ash.Query.filter(query, site_id == ^site_id)

  # The permission and every wildcard above it: "a:b:c" is covered by "*", "a:*", "a:b:*", "a:b:c".
  defp covering(key) do
    parts = String.split(key, ":")

    wildcards =
      for size <- 0..(length(parts) - 1),
          do: Enum.join(Enum.take(parts, size) ++ ["*"], ":")

    [key | wildcards]
  end
end
