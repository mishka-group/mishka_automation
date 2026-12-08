# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.Notices do
  @moduledoc """
  What the people who may answer a card are told, through the core's notifications
  (`MishkaCmsCore.Notify`: the bell, and mail where the site sends cards by email):

    * `automation:card:given` to the person a card was given to;
    * `automation:card:new` when a card is made, to the people it names (`user:`), the holders of
      the permission it names (`permission:`) and the members of the run's project it names
      (`role:`);
    * `automation:card:reminder` to the same people when it waited too long.

  Each links to the card on the Decisions page. The audience is read with no actor: who may
  answer is the card's own rule, not the reader's.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Resources.Checks.ProjectRole
  alias MishkaCmsCore.Notify

  @source "mishka_automation"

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
      [user: wait.given_to_id],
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
        audience(wait),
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
        audience(wait),
        nil
      )

  defp deliver(_wait, _type, _title, [], _actor), do: :ok

  defp deliver(wait, type, title, audience, actor) do
    Notify.deliver(
      %{
        type: type,
        title: title,
        body: wait.title,
        icon: "hero-hand-raised",
        link: card_path(wait),
        source: @source,
        metadata: %{"wait_id" => wait.id, "run_id" => wait.run_id}
      },
      audience ++ [site_id: wait.site_id, actor: actor]
    )

    :ok
  end

  # The people a card names: users by id, permission holders of its site, and the members of the
  # run's project holding at least the role.
  defp audience(wait) do
    {users, permissions, roles} =
      Enum.reduce(wait.asked || [], {[], [], []}, fn
        "user:" <> id, {users, permissions, roles} -> {[id | users], permissions, roles}
        "permission:" <> name, {users, permissions, roles} -> {users, [name | permissions], roles}
        "role:" <> role, {users, permissions, roles} -> {users, permissions, [role | roles]}
        _other, acc -> acc
      end)

    ids = users ++ members(wait, roles)

    Enum.reject(
      [users: Enum.uniq(ids), tenant_permissions: permissions],
      fn {_key, value} -> value == [] end
    )
  end

  defp members(_wait, []), do: []

  defp members(wait, roles) do
    held =
      roles
      |> Enum.flat_map(fn role ->
        case Enum.find(ProjectRole.roles(), &(Atom.to_string(&1) == role)) do
          nil -> []
          known -> ProjectRole.answering(known, wait.site_id)
        end
      end)
      |> Enum.uniq()

    run_id = wait.run_id

    MishkaAutomation.ProjectMember
    |> Ash.Query.filter(role in ^held and exists(project.workflows, exists(runs, id == ^run_id)))
    |> Ash.Query.select([:user_id])
    |> Ash.read!(tenant: wait.site_id, authorize?: false)
    |> Enum.map(& &1.user_id)
  end
end
