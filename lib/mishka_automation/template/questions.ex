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
    * `connection`, "Which connection do its steps use?": a connection of the site, by name.
      `connection_key/1` offers the site's connections that may be sent, after "The one it was
      saved with" (an empty answer); `put_connection/2` names the answer on every step that signs
      in with a connection.

  It also turns what a questions' guarded_struct refused into the sentences the page shows
  (`error/1`), and lists the connections a draft names (`connections/1`), so a template saved
  from a workflow asks to connect them.

  `MishkaAutomation.Template.Questions.Saved` is the questions of a template a person saved: the
  ones its maker chose (`asked/1`), and `saved_draft/3` puts each answer in its place.
  """

  use Gettext, backend: MishkaCmsCore.Gettext
  alias MishkaAutomation.Plugins

  require Ash.Query

  @default_approver "role:editor"
  @saved_asks [:connection, :approver]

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

  @doc """
  The `:key_map` key of "Which connection do its steps use?" for `context` (`%{site_id:, actor:}`):
  "The one it was saved with" (empty), then the site's connections that may be sent, by name (one
  read; none on All sites).
  """
  @spec connection_key(map()) :: keyword()
  def connection_key(context) do
    [
      name: :connection,
      type: :select,
      options: [{gettext("The one it was saved with"), ""} | site_connections(context)],
      label: gettext("Which connection do its steps use?")
    ]
  end

  defp site_connections(%{site_id: site_id, actor: actor}) when is_binary(site_id) do
    case MishkaAutomation.list_sendable_connections(tenant: site_id, actor: actor) do
      {:ok, rows} -> Enum.map(rows, &{to_string(&1.name), to_string(&1.name)})
      {:error, _error} -> []
    end
  end

  defp site_connections(_context), do: []

  @doc """
  `draft` with `connection` named on every step that signs in with one (its `connection` setting
  is not empty); the draft as it is when the answer is empty.
  """
  @spec put_connection(map(), String.t() | nil) :: map()
  def put_connection(draft, connection) when is_binary(connection) and connection != "" do
    steps =
      draft
      |> Map.get("steps", [])
      |> Enum.map(fn
        %{"settings" => %{"connection" => named} = settings} = step
        when is_binary(named) and named != "" ->
          Map.put(step, "settings", Map.put(settings, "connection", connection))

        step ->
          step
      end)

    Map.put(draft, "steps", steps)
  end

  def put_connection(draft, _connection), do: draft

  @doc """
  The questions a saved template asks, from its row's `asks` (`MishkaAutomation.SavedTemplate`),
  in the order the form shows them: the connection, then who answers its cards.
  """
  @spec asked([String.t()] | nil) :: [atom()]
  def asked(asks) do
    given = List.wrap(asks)
    Enum.filter(@saved_asks, &(Atom.to_string(&1) in given))
  end

  @doc """
  The draft a saved template makes from `draft` with the built `answers`: each question it `asks`
  puts its answer in its place, and a question it does not ask changes nothing.
  """
  @spec saved_draft(map(), [atom()] | nil, struct() | nil) :: map()
  def saved_draft(draft, asks, %{approver: approver, connection: connection}) do
    Enum.reduce(asks || [], draft, fn
      :approver, acc -> put_approver(acc, approver)
      :connection, acc -> put_connection(acc, connection)
    end)
  end

  def saved_draft(draft, _asks, _answers), do: draft

  @doc """
  The keys of the questions of a saved template: the ones `context` names in `asks`
  (`asked/1`), who approves when it names none.
  """
  @spec setup_keys(map()) :: [keyword()]
  def setup_keys(context) do
    Enum.map(context[:asks] || [:approver], fn
      :approver -> approver_key(context)
      :connection -> connection_key(context)
    end)
  end

  defmodule Saved do
    @moduledoc """
    The questions of a template a person saved: who approves before it acts, and which connection
    its steps use (empty keeps the one it was saved with). Each has a default, so a question its
    maker did not choose is never asked.
    """
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :approver, String.t(),
        default: "role:editor",
        derives:
          "sanitize(trim) validate(string, not_empty, max_len=160, regex=^(user|role|permission):[A-Za-z0-9_:*.-]{1,120}$)"

      field :connection, String.t(),
        default: "",
        derives: "sanitize(trim) validate(string, max_len=80)"
    end
  end
end
