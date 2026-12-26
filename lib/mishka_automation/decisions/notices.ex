# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.Notices do
  @moduledoc """
  What the people who may answer a card are told, through the core's notifications
  (`MishkaCmsCore.Notify`, the bell):

    * `automation:card:given` to the person a card was given to;
    * `automation:card:new` when a card is made, to the people it names (`user:`), the holders of
      the permission it names (`permission:`) and the members of the run's project its `role:`
      names reach, as the card's own rule finds them
      (`MishkaAutomation.Decisions.Audience.named_role/2`, one query);
    * `automation:card:reminder` to the same people when it waited too long.

  Each waits for the person it tells, so each is a `:warn` notice, amber in the bell.

  Each is a switch on the CMS's Settings page, for the site and for each person
  (`MishkaAutomation.Hooks.NoticeSettings`). Each links to the card on the Decisions page. The audience is read with no actor: who may
  answer is the card's own rule, not the reader's.

  ## By email

  When the site sends cards by email too ("Send cards to", `automation.cards.channels`,
  `MishkaAutomation.Decisions.Settings`), each of these people also gets one email through the
  core's mail (`MishkaCmsCore.Mail`, the site's own provider and sender), about the card
  (`about: {MishkaAutomation.Wait, id}`) and with the purpose of its type
  (`automation_card_new`, `automation_card_reminder`, `automation_card_given`). The people are
  resolved as the bell's are (`MishkaCmsCore.Notify.Delivery.stream/2`), and the same switches
  hold: a type the site turned off, or a person turned off for themselves, sends no email.

  ## In their own chat

  While "Chat" is among them, as it is unless a site changes it, each of these people who linked a chat account
  gets the card itself in their own chat with the bot (`MishkaAutomation.Channels.Cards.to_people/2`), which hears of
  it on `"automation:decision:changed"` after the commit, so a chat that fails keeps no run from going on. A person needs
  no email address for it.

  ## Telemetry

    * `[:mishka_cms, :automation_card, :emailed]` when a card's emails were handed to the mail
      (sent, or kept as not sent on the site's Email tab when it has no provider), with
      `:site_id`, `:wait_id`, `:type`; measurement `:count` (the people emailed).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Expr
  require Ash.Query

  alias MishkaAutomation.Decisions.Audience
  alias MishkaAutomation.Decisions.Settings
  alias MishkaAutomation.Helpers.Email
  alias MishkaAutomation.Resources.Checks.ProjectRole
  alias MishkaCmsCore.{Mail, Notify}
  alias MishkaCmsCore.Notify.Delivery
  alias MishkaCmsCore.Runtime.States.SiteState

  @source "mishka_automation"
  @emailed [:mishka_cms, :automation_card, :emailed]

  @doc "The telemetry event of a card's emails, see the moduledoc."
  @spec emailed_event() :: [atom()]
  def emailed_event, do: @emailed

  @doc "The address of the card `wait` on the Decisions page."
  @spec card_path(map()) :: String.t()
  def card_path(%{id: id}), do: "/admin/dashboard/automation/decisions?card=" <> id

  @doc "Tells the person `wait` was given to."
  @spec given(map(), map() | nil) :: :ok
  def given(%{given_to_id: nil}, _giver), do: :ok

  def given(wait, giver) do
    deliver(
      wait,
      "automation:card:given",
      gettext_noop("A card was given to you"),
      [users: [wait.given_to_id]],
      giver
    )
  end

  @doc "Tells the people who may answer `wait` that it waits for them."
  @spec new_card(map()) :: :ok
  def new_card(wait),
    do:
      deliver(
        wait,
        "automation:card:new",
        gettext_noop("A decision waits for you"),
        card_audience(wait),
        nil
      )

  @doc "Reminds the people who may answer `wait` that it still waits."
  @spec reminder(map()) :: :ok
  def reminder(wait),
    do:
      deliver(
        wait,
        "automation:card:reminder",
        gettext_noop("A decision still waits for you"),
        card_audience(wait),
        nil
      )

  @doc """
  The people who are told that `what` happened to `wait` (`:asked`, `:given` or `:reminded`), while the site and
  they themselves keep that notice on.
  """
  @spec people(map(), :asked | :given | :reminded) :: [map()]
  def people(%{given_to_id: id} = wait, :given),
    do: recipients(wait, "automation:card:given", users: [id])

  def people(wait, :asked), do: recipients(wait, "automation:card:new", card_audience(wait))

  def people(wait, :reminded),
    do: recipients(wait, "automation:card:reminder", card_audience(wait))

  defp deliver(_wait, _type, _title, [], _actor), do: :ok

  defp deliver(wait, type, title, audience, actor) do
    Notify.deliver(
      %{
        type: type,
        title: title,
        body: wait.title,
        icon: "hero-hand-raised",
        severity: :warn,
        link: card_path(wait),
        source: @source,
        metadata: %{"wait_id" => wait.id, "run_id" => wait.run_id}
      },
      audience ++ [site_id: wait.site_id, actor: actor]
    )

    if "email" in Settings.get(wait.site_id).channels, do: email(wait, type, title, audience)
    :ok
  end

  defp email(wait, type, title, audience) do
    site_id = wait.site_id
    url = Email.address(SiteState.get(site_id), card_path(wait))
    people = wait |> recipients(type, audience) |> Enum.filter(& &1.email)
    Enum.each(people, &send_email(&1, wait, type, title, url))

    :telemetry.execute(@emailed, %{count: length(people)}, %{
      site_id: site_id,
      wait_id: wait.id,
      type: type
    })
  end

  # The people of the audience, once each, as the bell resolves them, and only while the site and
  # the person keep the type on.
  defp recipients(wait, type, audience) do
    case MishkaCmsCore.Settings.get(Notify.setting_key(type), true, wait.site_id) do
      true ->
        pref = Notify.user_setting_key(type)

        audience
        |> Enum.flat_map(fn
          {:users, ids} -> [{:users, ids}]
          {:tenant_permissions, names} -> [{:permission, names, wait.site_id}]
        end)
        |> Stream.flat_map(&Delivery.stream(&1, []))
        |> Stream.uniq_by(& &1.id)
        |> Enum.filter(&MishkaCmsCore.Settings.get_user(pref, &1.id, true))

      _off ->
        []
    end
  end

  defp send_email(person, wait, type, title, url) do
    subject = Gettext.gettext(MishkaCmsCore.Gettext, title)
    open = gettext("Open the card")
    key = Enum.join([type, wait.id, person.id, wait.reminders_sent, wait.given_at], ":")

    email =
      Mail.email(wait.site_id,
        to: to_string(person.email),
        subject: subject,
        html: Email.html(wait.title, url, open),
        text: Email.text(wait.title, url, open)
      )

    Mail.deliver(email,
      site_id: wait.site_id,
      purpose: String.replace(type, ":", "_"),
      about: {MishkaAutomation.Wait, wait.id},
      idempotency_key: key
    )
  end

  # A card's audience: who it names by id and by permission, and the people its `role:` names
  # reach by the card's own rule, read in one query when it names a role.
  defp card_audience(wait) do
    {users, permissions, roles} = split(wait.asked)
    ids = users ++ role_people(roles, wait)

    Enum.reject(
      [users: Enum.uniq(ids), tenant_permissions: permissions],
      fn {_key, value} -> value == [] end
    )
  end

  defp role_people([], _wait), do: []
  defp role_people(_roles, %{run_id: nil}), do: []

  defp role_people(_roles, %{id: wait_id, site_id: site_id}) do
    named = Audience.named_role(Audience.parent_person(), {:site, site_id})

    MishkaCmsCore.Accounts.User
    |> Ash.Query.filter(
      site_id == ^site_id and exists(MishkaAutomation.Wait, id == ^wait_id and ^named)
    )
    |> Ash.Query.select([:id])
    |> Ash.read!(authorize?: false, tenant: nil)
    |> Enum.map(& &1.id)
  end

  defp split(asked) do
    Enum.reduce(asked || [], {[], [], []}, fn
      "user:" <> id, {users, permissions, roles} -> {[id | users], permissions, roles}
      "permission:" <> name, {users, permissions, roles} -> {users, [name | permissions], roles}
      "role:" <> role, {users, permissions, roles} -> {users, permissions, [role | roles]}
      _other, acc -> acc
    end)
  end

  @doc """
  The audience of `MishkaCmsCore.Notify.deliver/2` for the names `asked` of a Notify step
  (`user:<id>`, `permission:<name>`, `role:<role>`, as a step's `to` holds them) on `site_id`: the
  users by id, the holders of the permissions on the site, and the members of the project of the
  run `run_id` a role reaches as a card's `role:` does (`MishkaAutomation.Decisions.Audience.reaches/2`:
  "May answer" on, the role answering at least that level; one query, only when a role is named).
  Empty when nobody is named. A card's own audience follows the card's rule instead (`new_card/1`).
  """
  @spec audience([String.t()] | nil, String.t(), String.t() | nil) :: keyword()
  def audience(asked, site_id, run_id) do
    {users, permissions, roles} = split(asked)
    ids = users ++ members(roles, site_id, run_id)

    Enum.reject(
      [users: Enum.uniq(ids), tenant_permissions: permissions],
      fn {_key, value} -> value == [] end
    )
  end

  defp members([], _site_id, _run_id), do: []
  defp members(_roles, _site_id, nil), do: []

  defp members(roles, site_id, run_id),
    do: read_members(roles, site_id, Ash.Expr.expr(exists(runs, id == ^run_id)))

  @doc """
  The ids of the members the roles `roles` (their names) reach in the project of the workflow
  `workflow_id`, as `audience/3` reaches them for one of its runs. One read, none for no role.
  """
  @spec role_members([String.t()], String.t(), String.t() | nil) :: [String.t()]
  def role_members([], _site_id, _workflow_id), do: []
  def role_members(_roles, _site_id, nil), do: []

  def role_members(roles, site_id, workflow_id),
    do: read_members(roles, site_id, Ash.Expr.expr(id == ^workflow_id))

  defp read_members(roles, site_id, workflow) do
    reach =
      roles
      |> Enum.flat_map(fn role ->
        Enum.filter(ProjectRole.roles(), &(Atom.to_string(&1) == role))
      end)
      |> Enum.map(&Audience.reaches(&1, {:site, site_id}))
      |> Enum.reduce(Ash.Expr.expr(false), &Ash.Expr.expr(^&2 or ^&1))

    MishkaAutomation.ProjectMember
    |> Ash.Query.filter(^reach and exists(project.workflows, ^workflow))
    |> Ash.Query.select([:user_id])
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Enum.map(& &1.user_id)
    |> Enum.uniq()
  end
end
