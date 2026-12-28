# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.Audience do
  @moduledoc """
  The one rule of who may answer a decision card (#30, #32), as Ash expressions the database
  evaluates on a `MishkaAutomation.Wait` row. The deck of Decisions, the check of every answer,
  "Give it to someone else", the bell's audience of a role and the People page's counts all ask
  it, so they never disagree.

  A card waits for a person when the person is of the card's site (or a master), and:

    * a card a sandbox try opened (`sandbox_for`) only for the person who tried;
    * otherwise for a master and for a holder of all of Automation on the dashboard
      (`admin:dashboard:automation:*`, or a wildcard covering it such as `*`, `admin:*`,
      `admin:dashboard:*`): they read every card of their site (`reads_all/1`);
    * a level card (`purpose: :level`) for a member of its workflow's project whose ceiling
      (`raise_to`) reaches the level it asks for (`to`, 4 when unset);
    * any other card when it names them (`asked`): `user:<id>`; `permission:<name>` they hold as
      the CMS's checks match it (`covers/2`, on the dashboard: a required `admin:api:…` name never
      counts); `role:<role>` a role at least that high in the project of the card's run, with
      "May answer" on and the role holding `answer` on the site
      (`MishkaAutomation.Resources.Checks.ProjectRole.answering/2`; a role name it does not know
      counts as `publisher`). A master holds no role.

  "Only the cards that name me" (`only_named`) keeps the named cards and drops the rest: no level
  card, nothing read only because the person reads every card.

  An MCP hub card (`purpose: :hub`) is also locked (`hub_lock/1`) for anyone but the person it acts
  as (`acts_as`) who does not reach that person (a master; or a user of the card's site when the
  card acts as one of them) or lacks one of their permissions: `:master_only` when only a master
  may answer it, `:rights` when someone with at least that person's rights may, `:none` when
  nothing locks it. Their rights are those they had when the card was asked (`acts_with` of the
  Wait), whatever they hold since. A card that kept none (one older than the list) is held to what
  they hold now, and to `:rights` for anyone but a master when that is nothing.

  A card about something only the person it acts as may read, such as a note in their own notebook, is
  that person's alone, whatever rights another holds: `:own` for whoever could answer it otherwise, who
  may only end it. The call says so when it asks (`MishkaAutomation.Knowledge.OwnCall`); one of
  Knowledge's that kept no answer, and one about a note that became one person's own since, count as such.

  Asking to share a note lets the people who decide read it on its card, until they have decided.
  So a card that asks it (`purpose: :share`, `MishkaAutomation.Knowledge.ShareCard`) has a lock
  too (`hub_lock/1` again):

    * `:none`: they may answer it, or the note is their own;
    * `:not_yours`: somebody else answers it;
    * `:owner_first`: the note is one person's own and that person has not asked by their own hand
      (`owner_asked` of `MishkaAutomation.KnowledgeShareRequest`), so nobody else reads or approves it.
      Such a card waits for its owner alone (`unasked/0`): it stands in no other deck and no number;
    * `:gone`: its note is archived or gone, so it can only be closed;
    * `:kept`: it was decided or ended, and they may not read the note itself
      (`MishkaAutomation.Resources.Checks.KnowledgeReach`'s rule for a page).

  ## The person

  Every block takes the person as `person/2` (a known id and site, nil for a master, as
  `MishkaCmsCore.Accounts.AdminSite.master?/1` sees them) or `parent_person/0` (the user row a read
  of accounts stands on, one level above the card). The calculations `waits_for` and `hub_lock` of
  the Wait take the first; a read of people builds its filter with the second.

  ## Card first, person first

  `waits_for/3` asks the rule of a card for one person: the deck, an answer, a card's people.
  `waited_by/2` asks it the other way, of a user row for a set of cards ("one of these cards
  waits for this person"), from the same blocks: each branch starts from what the person holds
  (their name, their sandbox tries, their permissions, their memberships and ceilings) and is
  joined to the cards by an equality, so the database matches every person and every card in one
  pass instead of trying each pair. The property worlds hold both forms to the same reference.

  ## Roles on many sites

  Which roles hold `answer` is a setting of each site (`MishkaAutomation.Settings.Roles`), read
  from memory. A read of one site asks that site's (`{:site, site_id}`); a read of every site
  asks each override at once (`:all`, `MishkaAutomation.Settings.Roles.answer_sets/0`): the sites
  that keep the same table share one clause.
  """

  import Ash.Expr

  require Ash.Query

  alias MishkaAutomation.{
    KnowledgeItem,
    KnowledgeNote,
    KnowledgeShareRequest,
    ProjectMember,
    Wait
  }

  alias MishkaAutomation.Knowledge.OwnCall
  alias MishkaAutomation.Resources.Checks.ProjectRole
  alias MishkaCmsCore.Accounts.{Permission, UserPermission}

  @reads_all "admin:dashboard:automation:*"

  @typedoc "A person as the blocks read them, see the moduledoc."
  @type person :: %{
          optional(:reads_all) => boolean(),
          optional(:asked) => [String.t()],
          at: Ash.Expr.t(),
          in: Ash.Expr.t(),
          deep: Ash.Expr.t(),
          master: Ash.Expr.t(),
          same_site: Ash.Expr.t()
        }

  @typedoc "Whose role tables a read asks: one site's, or every site's."
  @type sites :: {:site, String.t() | nil} | :all

  @doc "The permission that holds all of Automation on the dashboard: who holds it reads every card."
  @spec reads_all_name() :: String.t()
  def reads_all_name, do: @reads_all

  @doc """
  The person `id` of `site_id` (nil for a master, a master acting in a picked site included), as
  the calculations of the Wait take them.
  """
  @spec person(String.t(), String.t() | nil) :: person()
  def person(id, site_id) do
    %{
      at: expr(^id),
      in: expr(^id),
      deep: expr(^id),
      master: expr(^is_nil(site_id)),
      same_site: same_site(site_id)
    }
  end

  @doc """
  As `person/2`, with whether the person reads every card of their site (`reads_all/1`) already
  known, as a reader's own loaded permissions say it (`MishkaCmsCore.Accounts.Checks.AccessPermissions`,
  the check the database's `covers/2` follows): the rule then leaves out the part it decides, so
  a read of the deck or an answer's check carries the smaller rule. nil asks the database.
  """
  @spec person(String.t(), String.t() | nil, boolean() | nil) :: person()
  def person(id, site_id, nil), do: person(id, site_id)

  def person(id, site_id, reads_all) when is_boolean(reads_all),
    do: id |> person(site_id) |> Map.put(:reads_all, reads_all or is_nil(site_id))

  defp same_site(nil), do: expr(true)
  defp same_site(site_id), do: expr(site_id == ^site_id)

  @doc """
  The user row a read of accounts stands on, seen from a card one level below it
  (`exists(Wait, ...)` in a filter of `MishkaCmsCore.Accounts.User`).
  """
  @spec parent_person() :: person()
  def parent_person, do: person_above(1)

  # The user row `levels` above the card.
  defp person_above(levels) do
    site = above(expr(site_id), levels)

    %{
      at: above(expr(id), levels),
      in: above(expr(id), levels + 1),
      deep: above(expr(id), levels + 2),
      master: expr(is_nil(^site)),
      same_site: expr(is_nil(^site) or ^site == site_id)
    }
  end

  defp above(ref, levels), do: Enum.reduce(1..levels, ref, fn _level, up -> expr(parent(^up)) end)

  @doc """
  The user row a read of accounts stands on, seen from that row itself: for `reads_all/1` and
  `holds/2` in a filter or a calculation of `MishkaCmsCore.Accounts.User`.
  """
  @spec row_person() :: person()
  def row_person do
    %{
      at: expr(id),
      in: expr(parent(id)),
      deep: expr(parent(parent(id))),
      master: expr(is_nil(site_id)),
      same_site: expr(true)
    }
  end

  @doc """
  The calculation arguments of the person `user` (`%{person_id:, person_site_id:}`): a master,
  one acting in a picked site too, has no site.
  """
  @spec args(map()) :: %{person_id: String.t(), person_site_id: String.t() | nil}
  def args(%{id: id} = user) do
    case MishkaCmsCore.Accounts.AdminSite.master?(user) do
      true -> %{person_id: id, person_site_id: nil}
      false -> %{person_id: id, person_site_id: user.site_id}
    end
  end

  @doc """
  Whether the held permission name `held` covers the required name `required`, both expressions
  of text, as `MishkaCmsCore.Accounts.Checks.AccessPermissions.covers?/2` decides it: a whole
  segment `*` matches one segment, or everything left when it is the last one; anything else
  matches only itself.
  """
  @spec covers(Ash.Expr.t() | String.t(), Ash.Expr.t() | String.t()) :: Ash.Expr.t()
  def covers(held, required) do
    expr(
      fragment(
        "(? = ? OR ? = '*' OR (strpos(?, '*') > 0 AND ? ~ ('^' || regexp_replace(regexp_replace(regexp_replace(?, '([.^$|()\\[\\]{}*+\\?\\\\])', '\\\\\\1', 'g'), '(^|:)\\\\\\*(\\?=:)', '\\1[^:]*', 'g'), '(^|:)\\\\\\*$', '\\1.*') || '$')))",
        ^held,
        ^required,
        ^held,
        ^held,
        ^required,
        ^held
      )
    )
  end

  @doc "Whether `person` holds a permission covering `name`."
  @spec holds(person(), String.t()) :: Ash.Expr.t()
  def holds(person, name),
    do:
      expr(
        exists(
          UserPermission,
          user_id == ^person.in and
            exists(Permission, id == parent(permission_id) and ^covers(expr(name), name))
        )
      )

  @doc "Whether `person` reads every card of their site: a master, or a holder of all of Automation."
  @spec reads_all(person()) :: Ash.Expr.t()
  def reads_all(%{reads_all: known}) when is_boolean(known), do: expr(^known)
  def reads_all(person), do: expr(^person.master or ^holds(person, @reads_all))

  @doc "The person a sandbox try opened the card for, as text; nil for any other card."
  @spec sandbox() :: Ash.Expr.t()
  def sandbox, do: expr(fragment("(? ->> 'sandbox_for')", decision))

  @doc "Whether `person` may raise the level card's workflow to the level it asks for."
  @spec raises(person()) :: Ash.Expr.t()
  def raises(person) do
    expr(
      exists(
        workflow.project.members,
        user_id == ^person.in and not is_nil(raise_to) and
          raise_to >= ^level_to(expr(parent(decision)))
      )
    )
  end

  # The level a level card asks for, 4 when unset.
  defp level_to(decision), do: expr(fragment("coalesce((? ->> 'to')::int, 4)", ^decision))

  @doc "Whether the card names `person` (`user:<id>`)."
  @spec named_user(person()) :: Ash.Expr.t()
  def named_user(person),
    do: expr(fragment("? @> ARRAY['user:' || ?::text]", ^asked(person), ^person.at))

  @doc """
  Whether the card names a permission `person` holds (`permission:<name>`), on the dashboard: a
  required `admin:api:…` name never counts.
  """
  @spec named_permission(person()) :: Ash.Expr.t()
  def named_permission(person) do
    expr(
      ^asks_permission(asked(person)) and
        exists(
          UserPermission,
          user_id == ^person.in and
            ^asked_covered(asked(person, expr(parent(asked))), expr(permission.name))
        )
    )
  end

  # Whom the card names, or those the person is asked about in its place (`answers_as?/3`).
  defp asked(person, own \\ expr(asked))
  defp asked(%{asked: names}, _own), do: expr(fragment("?::text[]", ^names))
  defp asked(_person, own), do: own

  # The card asks for some permission.
  defp asks_permission(asked),
    do:
      expr(fragment("EXISTS (SELECT 1 FROM unnest(?) AS n WHERE n LIKE 'permission:%')", ^asked))

  # A permission the card's `asked` names is covered by the held name `held`, on the dashboard.
  defp asked_covered(asked, held) do
    expr(
      fragment(
        "EXISTS (SELECT 1 FROM unnest(?) AS n WHERE n LIKE 'permission:%' AND substr(n, 12) NOT LIKE 'admin:api:%' AND (? = substr(n, 12) OR ? = '*' OR (strpos(?, '*') > 0 AND substr(n, 12) ~ ('^' || regexp_replace(regexp_replace(regexp_replace(?, '([.^$|()\\[\\]{}*+\\?\\\\])', '\\\\\\1', 'g'), '(^|:)\\\\\\*(\\?=:)', '\\1[^:]*', 'g'), '(^|:)\\\\\\*$', '\\1.*') || '$'))))",
        ^asked,
        ^held,
        ^held,
        ^held,
        ^held
      )
    )
  end

  @doc """
  Whether the card names a role `person` holds at least in the project of its run (`role:<role>`),
  with "May answer" on and the role answering on the card's site (`sites`).
  """
  @spec named_role(person(), sites()) :: Ash.Expr.t()
  def named_role(person, sites) do
    ProjectRole.roles()
    |> Enum.map(&role_clause(person, &1, sites))
    |> Enum.reduce(&expr(^&2 or ^&1))
    |> then(&expr(not (^person.master) and ^&1))
  end

  defp role_clause(person, level, sites) do
    expr(
      ^asks_role(level, asked(person)) and
        exists(run.workflow.project.members, user_id == ^person.in and ^reaches(level, sites))
    )
  end

  @doc """
  A filter of `MishkaAutomation.ProjectMember`: what a role named at `level` (`role:<level>`)
  reaches in the member's project: "May answer" is on and the member's role answers at least
  `level` on `sites` (`MishkaAutomation.Resources.Checks.ProjectRole.answering_expr/2`). A card's
  `role:` names (`named_role/2`) and a Notify step's (`MishkaAutomation.Decisions.Notices.audience/3`)
  reach the same members.
  """
  @spec reaches(atom(), sites()) :: Ash.Expr.t()
  def reaches(level, sites),
    do: expr(may_answer == true and ^ProjectRole.answering_expr(level, sites))

  defp asks_role(:publisher, asked),
    do:
      expr(
        fragment(
          "EXISTS (SELECT 1 FROM unnest(?) AS n WHERE n LIKE 'role:%' AND n NOT IN ('role:viewer', 'role:runner', 'role:editor'))",
          ^asked
        )
      )

  defp asks_role(level, asked), do: expr(fragment("? = ANY(?)", ^"role:#{level}", ^asked))

  @doc "Whether the card names `person` in any way."
  @spec named(person(), sites()) :: Ash.Expr.t()
  def named(person, sites),
    do: expr(^named_user(person) or ^named_permission(person) or ^named_role(person, sites))

  @doc """
  Whether the card is `person`'s own to answer, and not one they see because they read every card of
  the site: it was given to them, or was given to nobody and names them (`named/2`), asks for a level
  they may raise the workflow to, or was opened by a sandbox try of theirs, the only ones they see.
  Somebody known not to read every card (`person/3`) sees no others, so theirs are all but those given
  to somebody else.
  """
  @spec own(person(), sites()) :: Ash.Expr.t()
  def own(%{reads_all: false} = person, _sites),
    do: expr(is_nil(given_to_id) or given_to_id == ^person.at)

  def own(person, sites) do
    expr(
      if is_nil(given_to_id) do
        not is_nil(^sandbox()) or
          if(purpose == :level, do: ^raises(person), else: ^named(person, sites))
      else
        given_to_id == ^person.at
      end
    )
  end

  @doc "Whose role tables a calculation of `context` asks: its tenant's, or with none every site's."
  @spec sites(map()) :: sites()
  def sites(%{tenant: tenant}) when is_binary(tenant), do: {:site, tenant}
  def sites(_context), do: :all

  @doc """
  Whether the card waits for `person`: see the moduledoc. With `only_named`, only a card that
  names them.
  """
  @spec waits_for(person(), boolean(), sites()) :: Ash.Expr.t()
  def waits_for(person, only_named, sites),
    do: expr(not (^kept_from(person)) and ^asks(person, only_named, sites))

  @doc """
  The open decision cards that wait for somebody who answers cards, `unasked/0` ones left out: what
  every number of waiting cards counts, the menu's, the Overview's, the Control room's and the
  People page's alike.
  """
  @spec open_cards() :: Ash.Expr.t()
  def open_cards, do: expr(kind == :decision and state == :open and not (^unasked()))

  @doc """
  Those of `open_cards/0` that wait for `person` (`waits_for/3`), the ones they can only read
  (`only_reads/1`) included.
  """
  @spec open_cards_of(person(), sites()) :: Ash.Expr.t()
  def open_cards_of(person, sites), do: expr(^open_cards() and ^asks(person, false, sites))

  @doc """
  Whether `person`, whom the open card waits for, can answer or end it (not `only_reads/1`): of
  `open_cards_of/2`, what the number beside a person's name counts and "Has to answer" on their page
  lists.
  """
  @spec acts_on(person()) :: Ash.Expr.t()
  def acts_on(person), do: expr(not (^only_reads(person)))

  defp asks(person, only_named, sites) do
    expr(
      ^person.same_site and
        if is_nil(^sandbox()) do
          ^choose(person, only_named, sites)
        else
          ^sandbox() == fragment("?::text", ^person.at)
        end
    )
  end

  defp choose(person, true, sites), do: expr(purpose != :level and ^named(person, sites))

  defp choose(%{reads_all: true}, false, _sites), do: expr(true)

  defp choose(%{reads_all: false} = person, false, sites),
    do:
      expr(
        (purpose == :level and ^raises(person)) or
          (purpose != :level and ^named(person, sites))
      )

  defp choose(person, false, sites),
    do:
      expr(
        ^reads_all(person) or
          (purpose == :level and ^raises(person)) or
          (purpose != :level and ^named(person, sites))
      )

  @doc """
  A filter of `MishkaCmsCore.Accounts.User`, person first: one of the cards `cards` (a filter of
  the Wait, such as the open decision cards of a site, or one card's id) waits for the user row,
  by the rule `waits_for/3` asks card first (see "Card first, person first"). `sites` is whose
  role tables answer, as for `named_role/2`; with `{:site, site_id}` the cards are that site's
  only (`cards` holds them to it).
  """
  @spec waited_by(Ash.Expr.t(), sites()) :: Ash.Expr.t()
  def waited_by(cards, sites),
    do: expr(^counted_by(cards, sites) or ^owner_waited(expr(^cards and is_nil(^sandbox()))))

  @doc """
  `waited_by/2` for the People page's people that cards wait for: an `unasked/0` card among `cards` counts for
  nobody (`open_cards_of/2`), though its owner finds it in their own deck.
  """
  @spec counted_by(Ash.Expr.t(), sites()) :: Ash.Expr.t()
  def counted_by(cards, sites) do
    plain = expr(^cards and is_nil(^sandbox()))
    waited(cards, plain, expr(^plain and not (^unasked())), sites)
  end

  # `asking` is those of `plain` that wait for more than a note's owner.
  defp waited(cards, plain, asking, sites) do
    expr(
      (is_nil(site_id) and ^master_waited(cards, asking)) or
        (not is_nil(site_id) and ^site_waited(cards, plain, asking, sites))
    )
  end

  # The owner of a note, by an open card about it that they have not asked for by their own hand.
  defp owner_waited(cards) do
    expr(
      exists(
        KnowledgeNote,
        owner_id == parent(id) and scope == :personal and is_nil(archived_at) and
          exists(KnowledgeShareRequest, note_id == parent(id) and ^unasked_request(cards))
      )
    )
  end

  # An open request nobody asked for by hand, whose card, one of `cards`, is for the user row above it.
  defp unasked_request(cards) do
    card =
      expr(
        id == parent(card_id) and ^cards and purpose == :share and ^named_share(person_above(3))
      )

    expr(state == :open and owner_asked == false and exists(Wait, ^card))
  end

  # A master: every plain card, and their own sandbox tries.
  defp master_waited(cards, asking),
    do:
      expr(
        exists(Wait, ^asking) or
          exists(Wait, ^cards and ^sandbox() == fragment("?::text", parent(id)))
      )

  # A person of a site: their own sandbox tries there, and the plain cards of their site a full
  # admin reads, their roles reach, their level ceilings raise, their permissions cover or that
  # name them, each part from what they hold. A card that asks to share a note names no role and no
  # ceiling, so only the other parts leave out the unasked ones.
  defp site_waited(cards, plain, asking, sites) do
    own_site = expr(^asking and site_id == parent(site_id))

    expr(
      exists(
        Wait,
        ^cards and site_id == parent(site_id) and ^sandbox() == fragment("?::text", parent(id))
      ) or
        (^holds(row_person(), @reads_all) and exists(Wait, ^own_site)) or
        ^held_first(plain, asking, own_site, sites)
    )
  end

  defp held_first(plain, asking, own_site, sites),
    do:
      expr(
        ^role_first(plain, sites) or ^level_first(plain) or ^permission_first(asking, sites) or
          exists(Wait, ^own_site and purpose != :level and ^named_user(parent_person()))
      )

  # A permission the user holds covers one a plain card of their site asks for. On one site the
  # permissions that cover a card are found once, by name, and then the people holding one.
  defp permission_first(asking, {:site, site_id}) do
    expr(
      site_id == ^site_id and
        exists(
          UserPermission,
          user_id == parent(id) and
            exists(
              Permission,
              id == parent(permission_id) and
                exists(
                  Wait,
                  ^asking and purpose != :level and ^asks_permission(expr(asked)) and
                    ^asked_covered(expr(asked), expr(parent(name)))
                )
            )
        )
    )
  end

  defp permission_first(asking, :all) do
    expr(
      exists(
        UserPermission,
        user_id == parent(id) and
          exists(
            Wait,
            ^asking and site_id == parent(user.site_id) and purpose != :level and
              ^asks_permission(expr(asked)) and
              ^asked_covered(expr(asked), expr(parent(permission.name)))
          )
      )
    )
  end

  # A membership of the user whose ceiling reaches the level a level card of its project asks.
  defp level_first(plain) do
    expr(
      exists(
        ProjectMember,
        user_id == parent(id) and not is_nil(raise_to) and
          exists(
            Wait,
            ^plain and purpose == :level and
              workflow.project_id == parent(project_id) and
              parent(raise_to) >= ^level_to(expr(decision))
          )
      )
    )
  end

  # A membership of the user, "May answer" on, whose role answers a role a plain card of its
  # project asks for.
  defp role_first(plain, sites) do
    ProjectRole.roles()
    |> Enum.map(fn level ->
      expr(
        ^reaches(level, sites) and
          exists(
            Wait,
            ^plain and purpose not in [:level, :share] and
              run.workflow.project_id == parent(project_id) and
              ^asks_role(level, expr(asked))
          )
      )
    end)
    |> Enum.reduce(&expr(^&2 or ^&1))
    |> then(&expr(exists(ProjectMember, user_id == parent(id) and ^&1)))
  end

  @doc """
  Whether `person` may answer the card: it waits for them and nothing locks it (`hub_lock/1`).
  """
  @spec answers(person(), sites()) :: Ash.Expr.t()
  def answers(person, sites),
    do: expr(^waits_for(person, false, sites) and ^hub_lock(person) == :none)

  @doc """
  A filter of `MishkaCmsCore.Accounts.User`: the user row may answer the card `wait`: the card waits
  for them (`waited_by/2`) and nothing locks it (`hub_lock/1` with `parent_person/0`), so a read of
  accounts finds who may answer a card in one query. What the card is for says which parts of the
  rule can hold for it, so the query asks no others.
  """
  @spec answering(map()) :: Ash.Expr.t()
  def answering(%{id: wait_id, site_id: site_id, purpose: :share} = wait),
    do: expr(^waited_by(one(wait), {:site, site_id}) and ^unlocked(wait_id))

  def answering(%{id: wait_id, purpose: :hub} = wait),
    do: expr(^waited_as_asked(wait) and ^unlocked(wait_id))

  def answering(wait), do: waited_as_asked(wait)

  # Only a card that asks to share a note is ever kept for the note's owner.
  defp waited_as_asked(%{site_id: site_id} = wait) do
    plain = expr(^one(wait) and is_nil(^sandbox()))
    waited(one(wait), plain, plain, {:site, site_id})
  end

  defp one(%{id: wait_id, site_id: site_id}), do: expr(id == ^wait_id and site_id == ^site_id)

  defp unlocked(wait_id),
    do: expr(exists(Wait, id == ^wait_id and ^hub_lock(parent_person()) == :none))

  @doc """
  Whether the person `person_id` may answer the card `wait`, as the answer is checked: one query
  of the person's account with the card in it (`answering/1`), so a master and a person of the
  card's site are read alike.
  """
  @spec may?(map(), String.t() | nil) :: boolean()
  def may?(%{id: _wait_id} = wait, person_id) when is_binary(person_id) do
    MishkaCmsCore.Accounts.User
    |> Ash.Query.filter(id == ^person_id and ^answering(wait))
    |> Ash.exists?(authorize?: false, tenant: nil)
  end

  def may?(_wait, _nobody), do: false

  @doc """
  Whether `person` could answer a card of the same run as `wait` that asks `names` instead (`user:`,
  `permission:` and `role:` names), by the same rule. One query.
  """
  @spec answers_as?(map(), [String.t()], map()) :: boolean()
  def answers_as?(%{id: wait_id, site_id: site_id}, names, person) do
    args = args(person)
    asked_of = args.person_id |> person(args.person_site_id) |> Map.put(:asked, names)

    Wait
    |> Ash.Query.for_read(:engine_read)
    |> Ash.Query.filter(id == ^wait_id and ^waits_for(asked_of, false, {:site, site_id}))
    |> Ash.exists?(tenant: site_id, authorize?: false)
  end

  @doc """
  What locks the card for `person`: of an MCP hub card `:none`, `:rights`, `:master_only` or `:own`, of a
  card that asks to share a note `:none`, `:not_yours`, `:owner_first`, `:gone` or `:kept`, see the
  moduledoc. `:none` for any other card.
  """
  @spec hub_lock(person()) :: Ash.Expr.t()
  def hub_lock(person) do
    expr(
      cond do
        purpose == :share -> ^share_lock(person)
        purpose == :hub -> ^call_lock(person)
        true -> :none
      end
    )
  end

  defp call_lock(person) do
    expr(
      cond do
        ^acts(person) -> :none
        ^free(person) -> if ^own_card(), do: :own, else: :none
        ^person.master or ^acting_here() -> :rights
        true -> :master_only
      end
    )
  end

  # Every reader of a share card is one of these, the first that is true.
  defp share_lock(person) do
    expr(
      cond do
        state != :open and ^reads_note(person) -> :none
        state != :open -> :kept
        ^asks_own(person) -> :none
        not (^named_share(person)) -> :not_yours
        not (^asks_here(expr(true))) -> :gone
        ^share_readable() -> :none
        true -> :owner_first
      end
    )
  end

  @doc """
  Whether the card asks to share a note that is one person's own and that person has not asked by their
  own hand: it waits for nobody but them, so it stands in no deck but theirs and is counted for nobody
  else.
  """
  @spec unasked() :: Ash.Expr.t()
  def unasked do
    expr(
      purpose == :share and state == :open and
        ^asks_here(expr(scope == :personal and parent(owner_asked) == false))
    )
  end

  # `unasked/0`, about a note that is not `person`'s own: the card waits for its owner alone.
  defp kept_from(person) do
    expr(
      purpose == :share and state == :open and
        ^asks_here(
          expr(
            scope == :personal and parent(owner_asked) == false and
              is_distinct_from(owner_id, ^person.deep)
          )
        )
    )
  end

  @doc """
  Whether the people who decide the open share card may read its note: it is nobody's own (a
  project's, a workflow's, a run's, a lesson), or its owner asked by their own hand.
  """
  @spec share_readable() :: Ash.Expr.t()
  def share_readable, do: asks_here(expr(scope != :personal or parent(owner_asked) == true))

  # The open request of the card, about a note that is still there and true to `rule`, whose
  # `parent` is the request.
  defp asks_here(rule) do
    expr(
      exists(
        KnowledgeShareRequest,
        card_id == parent(id) and state == :open and
          exists(note, is_nil(archived_at) and ^rule)
      )
    )
  end

  # The note the card asks about is the person's own.
  defp asks_own(person),
    do: asks_here(expr(scope == :personal and owner_id == ^person.deep))

  @doc """
  Whether `person`, whom the open agent's card waits for, can only end it: it is about something only
  the person it acts as may read (`hub_lock/1`, `:own`).
  """
  @spec ends_only(person()) :: Ash.Expr.t()
  def ends_only(person), do: expr(purpose == :hub and not (^acts(person)) and ^own_card())

  @doc "Whether the open card asks to share a note that is gone, so anybody can only close it (`:gone`)."
  @spec note_gone() :: Ash.Expr.t()
  def note_gone,
    do: expr(purpose == :share and state == :open and not (^asks_here(expr(true))))

  @doc """
  Whether `person`, whom the open agent's card waits for, can only read that it waits: it acts as
  somebody whose rights they lack (`hub_lock/1`, `:rights` and `:master_only`).
  """
  @spec reads_only(person()) :: Ash.Expr.t()
  def reads_only(person),
    do: expr(purpose == :hub and not (^acts(person)) and not (^free(person)))

  @doc """
  Whether nobody lets `person` answer or end the card, whatever they hold: they asked it themselves, so
  a second person answers it (`not_by`), or its workflow is archived.
  """
  @spec barred(person()) :: Ash.Expr.t()
  def barred(person) do
    expr(
      fragment("coalesce(? ->> 'not_by' = ?::text, false)", decision, ^person.at) or
        (not is_nil(run_id) and run.workflow.state == :archived)
    )
  end

  @doc "Whether `person`, whom the card waits for, can neither answer nor end it: `reads_only/1` or `barred/1`."
  @spec only_reads(person()) :: Ash.Expr.t()
  def only_reads(person), do: expr(^reads_only(person) or ^barred(person))

  @doc "Whether `person` may approve the open share card or keep its note narrow, now."
  @spec decides_share(person()) :: Ash.Expr.t()
  def decides_share(person), do: expr(^named_share(person) and ^share_readable())

  @doc """
  Whether `person` may read the note of the share card: on the card while they may
  (`hub_lock/1`), or because the note itself is theirs to read.
  """
  @spec reads_share(person()) :: Ash.Expr.t()
  def reads_share(person), do: expr(^share_lock(person) == :none or ^reads_note(person))

  # A share card names a person or a permission, never a role.
  defp named_share(person) do
    expr(
      ^person.same_site and
        (^reads_all(person) or ^named_user(person) or ^named_permission(person))
    )
  end

  # Whether the person reads the note of the card in Knowledge, wherever it is now. Every read of the
  # cards asks it, so a member is looked up by the note's project, without the projects.
  defp reads_note(person) do
    expr(
      ^person.same_site and
        (^its_note(
           expr(
             scope == :site or (scope == :personal and owner_id == ^person.in) or
               (scope != :personal and
                  exists(
                    ProjectMember,
                    project_id == parent(project_id) and user_id == ^person.deep
                  ))
           )
         ) or (^reads_all(person) and ^its_note(expr(scope != :personal))))
    )
  end

  defp its_note(rule) do
    expr(
      exists(
        KnowledgeNote,
        id == ^uuid_of(expr(parent(decision)), "note_id") and site_id == parent(site_id) and
          is_nil(archived_at) and ^rule
      )
    )
  end

  # The person the card acts as answers it. False, never NULL, for a card that names nobody, so
  # `not` of it holds.
  defp acts(person),
    do: expr(fragment("coalesce(? ->> 'acts_as' = ?::text, false)", decision, ^person.at))

  # So does anyone else who reaches them and holds their rights.
  defp free(person) do
    expr(
      (^person.master or (^person.same_site and ^acting_here())) and
        not (^uncovered(person))
    )
  end

  # The card is about something only the person it acts as may read, as its call says or as it is now.
  defp own_card do
    record = uuid_of(expr(fragment("(? -> 'about')", parent(decision))), "id")

    expr(
      fragment(
        "COALESCE(? ->> 'own', CASE WHEN (? ->> 'tool') ~ ? THEN 'true' END, 'false') = 'true'",
        decision,
        decision,
        ^OwnCall.tools()
      ) or
        exists(KnowledgeNote, id == ^record and scope == :personal) or
        exists(KnowledgeItem, id == ^record and scope == :personal)
    )
  end

  # The person the hub card acts as is a user of the card's site.
  defp acting_here do
    expr(
      exists(
        MishkaCmsCore.Accounts.User,
        id == ^acting_id(expr(parent(decision))) and site_id == parent(site_id)
      )
    )
  end

  # A permission of the person the hub card acts as that nothing `person` holds covers.
  defp uncovered(person) do
    expr(
      if is_nil(acts_with) do
        ^uncovered_now(person) or (not (^person.master) and not (^acting_holds_any()))
      else
        ^uncovered_then(person)
      end
    )
  end

  # The names the card kept when it was asked; `n` is one of them, inside the database.
  defp uncovered_then(person) do
    expr(
      fragment(
        "EXISTS (SELECT 1 FROM unnest(?) AS kept(n) WHERE NOT ?)",
        acts_with,
        exists(
          UserPermission,
          user_id == ^person.in and
            exists(
              Permission,
              id == parent(permission_id) and ^covers(expr(name), expr(fragment("kept.n")))
            )
        )
      )
    )
  end

  defp acting_holds_any,
    do: expr(exists(UserPermission, user_id == ^acting_id(expr(parent(decision)))))

  defp uncovered_now(person) do
    expr(
      exists(
        UserPermission,
        user_id == ^acting_id(expr(parent(decision))) and
          not exists(
            UserPermission,
            user_id == ^person.deep and
              ^covers(expr(permission.name), expr(parent(permission.name)))
          )
      )
    )
  end

  defp acting_id(decision), do: uuid_of(decision, "acts_as")

  # The id a card's `decision` keeps under `key`, nil for anything that is none.
  defp uuid_of(decision, key) do
    expr(
      type(
        fragment(
          "CASE WHEN (? ->> ?::text) ~ '^[0-9a-fA-F-]{36}$' THEN (? ->> ?::text) END",
          ^decision,
          ^key,
          ^decision,
          ^key
        ),
        :uuid
      )
    )
  end
end
