# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.Questions do
  @moduledoc """
  The questions templates share (#34, "Questions of step 3"), so every template asks them the same
  way and puts the answer in the same place:

    * `approver`, "Who approves before it acts?": who answers its cards, as `role:<role>` of the
      workflow's project, `user:<id>` or `permission:<area>` (`MishkaAutomation.StepType.Human`).
      `approver_key/1` offers the roles of the project, "Only me" and the people of the site;
      `put_approver/2` names the answer on every step that asks a person.

  It also turns what a questions' guarded_struct refused into the sentences the page shows
  (`error/1`), and lists the connections a draft names (`connections/1`), so a template saved
  from a workflow asks to connect them.

  `MishkaAutomation.Template.Questions.Saved` is the questions of a template a person saved: the
  approver only, asked when its maker chose so.
  """

  use Gettext, backend: MishkaCmsCore.Gettext
  alias MishkaAutomation.Plugins

  require Ash.Query

  @default_approver "role:editor"

  @doc "The answer \"Who approves\" starts with: the editors of the workflow's project."
  @spec default_approver() :: String.t()
  def default_approver, do: @default_approver

  @doc """
  The `:key_map` key of "Who approves before it acts?" for `context` (`%{site_id:, actor:}`):
  a choice of the project's roles, "Only me" and the site's people who may edit a workflow.
  """
  @spec approver_key(map()) :: keyword()
  def approver_key(context) do
    [
      name: :approver,
      type: :select,
      options: approver_options(context),
      label: gettext("Who approves before it acts?"),
      required: true
    ]
  end

  @doc "The answers of \"Who approves\" for `context`, as `{label, value}`."
  @spec approver_options(map()) :: [{String.t(), String.t()}]
  def approver_options(context) do
    roles = [
      {gettext("Editors of its project"), "role:editor"},
      {gettext("Publishers of its project"), "role:publisher"}
    ]

    roles ++ me(context[:actor]) ++ people(context)
  end

  defp me(%{id: id}), do: [{gettext("Only me"), "user:" <> id}]
  defp me(_actor), do: []

  defp people(%{site_id: site_id, actor: %{id: me} = actor}) when is_binary(site_id) do
    MishkaAutomation.ProjectMember
    |> Ash.Query.for_read(:read_any, %{}, actor: actor)
    |> Ash.Query.filter(site_id == ^site_id and role in [:editor, :publisher] and user_id != ^me)
    |> Ash.Query.load(user: [:email])
    |> Ash.read()
    |> case do
      {:ok, members} ->
        members
        |> Enum.uniq_by(& &1.user_id)
        |> Enum.flat_map(&person/1)

      {:error, _error} ->
        []
    end
  end

  defp people(_context), do: []

  defp person(%{user: %{email: %Ash.CiString{} = email}, user_id: id}),
    do: [{to_string(email), "user:" <> id}]

  defp person(%{user: %{email: email}, user_id: id}) when is_binary(email),
    do: [{email, "user:" <> id}]

  defp person(_member), do: []

  @doc """
  `draft` with `approver` named as who answers on every step that asks a person
  (`kind: :human`); the draft as it is when there is no answer.
  """
  @spec put_approver(map(), String.t() | nil) :: map()
  def put_approver(draft, approver) when is_binary(approver) and approver != "" do
    steps =
      draft
      |> Map.get("steps", [])
      |> Enum.map(fn step ->
        case human?(step["type"]) do
          true ->
            settings = Map.put(step["settings"] || %{}, "answered_by", [approver])
            Map.put(step, "settings", settings)

          false ->
            step
        end
      end)

    Map.put(draft, "steps", steps)
  end

  def put_approver(draft, _approver), do: draft

  defp human?(type) do
    case MishkaAutomation.Plugins.fetch(:step_types, type) do
      {:ok, module} -> Plugins.values(module).kind == :human
      :error -> false
    end
  end

  @doc """
  The connections `draft`'s steps name (an HTTP step's `connection`), as needs of a template
  (`MishkaAutomation.Template`), one per name.
  """
  @spec connections(map()) :: [map()]
  def connections(draft) do
    draft
    |> Map.get("steps", [])
    |> Enum.map(&get_in(&1, ["settings", "connection"]))
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.uniq_by(&String.downcase/1)
    |> Enum.map(
      &%{
        kind: :connection,
        name: &1,
        help: gettext("A connection of this site, named in its steps."),
        connection_kind: "bearer"
      }
    )
  end

  @doc """
  The sentences the page shows for what a questions' guarded_struct refused, each
  `%{field:, message:}`: "This is needed." for an empty answer, "A number is needed." for a number
  that is not one, else the struct's own sentence.
  """
  @spec error(map()) :: [map()]
  def error(%{action: :required_fields, fields: fields}),
    do: Enum.map(fields, &%{field: &1, message: gettext("This is needed.")})

  def error(%{action: :required_fields, field: field}),
    do: [%{field: field, message: gettext("This is needed.")}]

  def error(%{field: field, action: action}) when action in [:integer, :float, :number],
    do: [%{field: field, message: gettext("A number is needed.")}]

  def error(%{field: field, action: :not_empty}),
    do: [%{field: field, message: gettext("This is needed.")}]

  def error(%{field: field, message: message}), do: [%{field: field, message: message}]
  def error(%{message: message}), do: [%{field: nil, message: message}]
  def error(_other), do: [%{field: nil, message: gettext("These answers are not complete.")}]

  @doc "The keys of the questions of a saved template that asks who approves."
  @spec setup_keys(map()) :: [keyword()]
  def setup_keys(context), do: [approver_key(context)]

  defmodule Saved do
    @moduledoc "The questions of a template a person saved: who approves before it acts."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :approver, String.t(),
        default: "role:editor",
        derives:
          "sanitize(trim) validate(string, not_empty, max_len=160, regex=^(user|role|permission):[A-Za-z0-9_:*.-]{1,120}$)"
    end
  end
end
