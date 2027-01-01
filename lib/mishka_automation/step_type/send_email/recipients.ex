# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.SendEmail.Recipients do
  @moduledoc """
  Whom a "Send an email" step writes to (`MishkaAutomation.StepType.SendEmail`), read from its `to`,
  one or several separated by commas:

    * an address, or a `{{path}}` of the run that gives one;
    * `user:<id>`, a person of the site, or a master;
    * `role:<name>`, the members of the workflow's project who hold at least that role, as a card's
      `role:` reaches them (`MishkaAutomation.Decisions.Notices.audience/3`);
    * `starter`, the person the run acts as: who started it, or the workflow's owner.

  A name is read from what the step says, never from a value of the run. A person is written to at the
  address they confirmed, so the draft holds no address and follows them when it changes. One with no
  confirmed address, and one of another site, is left out and counted; so is one who is not staff of the site, when
  the email holds words from outside nobody looked at (`staff_only`). What the site reads never says a
  master's address: they are "a master" there (`shown/1`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Decisions.Notices
  alias MishkaAutomation.Hub.Auth
  alias MishkaAutomation.Resources.Checks.ProjectRole
  alias MishkaAutomation.StepType.Helpers
  alias MishkaCmsCore.Accounts.User

  @typedoc "One part of a `to`: a named person, a role, who started the run, or an address as written."
  @type part :: {:user, String.t()} | {:role, String.t()} | :starter | {:written, String.t()}

  @typedoc "One who gets it: the address, and whether it is a master's, named by who they are."
  @type recipient :: %{address: String.t(), master?: boolean()}

  @typedoc "Who gets it, each address once, how many of the people named are left out, and whether only staff may get it."
  @type found :: %{
          recipients: [recipient()],
          left_out: non_neg_integer(),
          staff_only: boolean()
        }

  @doc "How a page of the site calls the recipient."
  @spec shown(recipient()) :: String.t()
  def shown(%{master?: true}), do: gettext("a master")
  def shown(%{address: address}), do: address

  @doc """
  The parts of `to`: the named ones, then the written ones, each in its order.

      iex> MishkaAutomation.StepType.SendEmail.Recipients.parts("starter, role:editor, ana@example.org")
      [:starter, {:role, "editor"}, {:written, "ana@example.org"}]
      iex> MishkaAutomation.StepType.SendEmail.Recipients.parts(~s("Doe, Ana" <ana@example.org>))
      [{:written, ~s("Doe, Ana" <ana@example.org>)}]
  """
  @spec parts(String.t() | nil) :: [part()]
  def parts(to) do
    {written, named} =
      to
      |> to_string()
      |> String.split(",")
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))
      |> Enum.map(&part/1)
      |> Enum.split_with(&match?({:written, _text}, &1))

    named ++ together(written)
  end

  defp part("starter"), do: :starter
  defp part("user:" <> id), do: {:user, id}
  defp part("role:" <> role), do: {:role, role}
  defp part(text), do: {:written, text}

  # A comma inside a written name is no border: such an address stays whole.
  defp together(written) do
    case Enum.all?(written, fn {:written, text} -> text =~ ~r/@|\{\{/ end) do
      true -> written
      false -> [{:written, Enum.map_join(written, ", ", &elem(&1, 1))}]
    end
  end

  @doc "The text of `parts`, as a step's `to` holds them."
  @spec text([part()]) :: String.t()
  def text(parts) do
    Enum.map_join(parts, ", ", fn
      :starter -> "starter"
      {:user, id} -> "user:" <> id
      {:role, role} -> "role:" <> role
      {:written, text} -> text
    end)
  end

  @doc "Why `to` names nobody the step can write to, or nil."
  @spec refused(String.t()) :: String.t() | nil
  def refused(to), do: to |> parts() |> Enum.find_value(&wrong/1)

  defp wrong({:user, id}) do
    if Ecto.UUID.cast(id) == :error,
      do:
        gettext("\"{$name}\" names no person: it takes user: and the person's id.",
          name: "user:" <> id
        )
  end

  defp wrong({:role, role}) do
    roles = Enum.map(ProjectRole.roles(), &Atom.to_string/1)

    if role not in roles,
      do:
        gettext("\"{$name}\" is no role of a project. There are: {$roles}.",
          name: role,
          roles: Enum.join(roles, ", ")
        )
  end

  defp wrong({:written, "permission:" <> _name = text}),
    do:
      gettext(
        "An email goes to an address, a person, a role or who started the run, not to \"{$name}\".",
        name: text
      )

  # A text with a value of the run in it is known only in the run.
  defp wrong({:written, text}) do
    if not (text =~ "{{" or address?(text) or text =~ ~r/<[^@\s<>]+@[^@\s<>]+>\z/),
      do: gettext("This is no email address: \"{$to}\".", to: String.slice(text, 0, 80))
  end

  defp wrong(_part), do: nil

  @doc "Whether `text` is one email address."
  @spec address?(String.t()) :: boolean()
  def address?(text), do: String.match?(text, ~r/\A[^@\s]+@[^@\s]+\z/)

  @doc "Whether a step whose `to` is `to` writes only to people it names, and to no address."
  @spec own_people?(term()) :: boolean()
  def own_people?(to) when is_binary(to) do
    parts = parts(to)
    parts != [] and not Enum.any?(parts, &match?({:written, _text}, &1))
  end

  def own_people?(_none), do: false

  @doc """
  Who gets the email of a step whose `to` is `to`, in the run `context` (`:site_id`, `:run_id`,
  `:actor`), its addresses filled from `data`. One read of the people, and one of the project's members
  when a role is named; none for addresses alone. With `staff_only` a person it names who is not staff of the
  site (`MishkaAutomation.Hub.Auth.staff/2`) gets none, in the same read.
  """
  @spec find(String.t(), map(), map(), boolean()) :: found()
  def find(to, data, context, staff_only \\ false) do
    parts = parts(to)

    written =
      for {:written, text} <- parts,
          do: %{address: text |> Helpers.written(data) |> String.trim(), master?: false}

    ids = ids(parts, context)
    people = people(ids, context[:site_id], staff_only)

    %{
      recipients: Enum.uniq_by(written ++ people, &String.downcase(&1.address)),
      left_out: length(ids) - length(people),
      staff_only: staff_only
    }
  end

  defp ids(parts, context) do
    roles = for {:role, _role} = part <- parts, do: text([part])
    members = Notices.audience(roles, context[:site_id], context[:run_id])

    parts
    |> Enum.flat_map(fn
      {:user, id} -> [id]
      :starter -> [actor_id(context[:actor])]
      _another -> []
    end)
    |> Kernel.++(Keyword.get(members, :users, []))
    |> Enum.uniq()
  end

  defp actor_id(%{id: id}), do: id
  defp actor_id(_nobody), do: nil

  @doc """
  The "Send an email" steps of `draft` (text keys) that name only people and roles none of whom can be
  written to, so that every run would fail there: what refuses a publish of the workflow and what the
  editor's Audit says before it. One that names an address, one the run gives (`{{path}}`) or who started
  the run is never one of them, since who gets it is known only then. What is live runs on. One read of the people each such step names, and one of the project's
  members when it names a role.
  """
  @spec nobody(map() | nil, String.t(), String.t() | nil) :: [
          %{id: String.t(), name: String.t() | nil, message: String.t(), suggestion: String.t()}
        ]
  def nobody(draft, site_id, workflow_id) do
    for %{"type" => "cms.send_email", "id" => id, "settings" => %{"to" => to}} = step
        when is_binary(to) <- List.wrap((draft || %{})["steps"]),
        parts = parts(to),
        parts != [] and Enum.all?(parts, &match?({kind, _name} when kind in [:user, :role], &1)),
        [] == reached(parts, site_id, workflow_id) do
      %{
        id: id,
        name: step["name"],
        message: gettext("Nobody would get this email"),
        suggestion: gettext("Pick somebody else in the step's Setup, or write an address there.")
      }
    end
  end

  defp reached(parts, site_id, workflow_id) do
    named = for {:user, id} <- parts, do: id
    roles = for {:role, role} <- parts, do: role
    people(named ++ Notices.role_members(roles, site_id, workflow_id), site_id)
  end

  @doc """
  The people `ids` with a confirmed address who are of the site or masters, only its staff with `staff_only`. One
  read, none for nobody.
  """
  @spec people([String.t() | nil], String.t() | nil, boolean()) :: [recipient()]
  def people(ids, site_id, staff_only \\ false) do
    case Enum.filter(ids, &match?({:ok, _id}, Ecto.UUID.cast(&1))) do
      [] ->
        []

      known ->
        User
        |> Ash.Query.filter(
          id in ^known and (site_id == ^site_id or is_nil(site_id)) and not is_nil(confirmed_at)
        )
        |> staff(staff_only, site_id)
        |> Ash.Query.select([:email, :site_id])
        |> Ash.Query.sort(email: :asc)
        |> Ash.read!(authorize?: false)
        |> Enum.map(&%{address: to_string(&1.email), master?: is_nil(&1.site_id)})
    end
  end

  defp staff(query, true, site_id), do: Auth.staff(query, site_id)
  defp staff(query, false, _site_id), do: query
end
