# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.DryRun do
  @moduledoc """
  What a hub tool would do, without doing it (#182, One tool's "Dry run"): the last step of
  `MishkaAutomation.Hub.Call.dry_run/3`, after the door's own checks. It builds what the tool's
  action would run on, through Ash's own path, and stops before the data layer:

    * a create, an update or a removal: its changeset (`Ash.Changeset.for_create/4`,
      `for_update/4`, `for_destroy/4`), so the action's accepted inputs, its validations and the
      `change/3` of its changes run; an update or a removal first reads its record by `"id"` as
      the caller, as the real call does;
    * a read: its query (`Ash.Query.for_read/4`); a generic action: its input
      (`Ash.ActionInput.for_action/4`).

  It then asks the action's policies with `Ash.can/3` (queries run, so a filter check reads the
  record), as the caller, on the caller's site. Nothing is saved: the before and after hooks of
  an action (a slug made unique, a first publisher, a mail) never run, so a dry run says what the
  caller sent and what the action's changes set, not what its hooks would add. A tool of an outside
  server has no such path: only the server knows what a call does, so it is not tried.

  The answer:

    * `{:ok, preview}`, with `"would"` (`"create"`, `"update"`, an archive too, `"destroy"`,
      `"read"` or `"run"`),
      the record's `"id"` as `"record"` for an update or a removal, and `"changes"`: each public
      field it would set (`%{"name" => "New"}` for a create, `%{"name" => %{"from" => "Old", "to"
      => "New"}}` for an update); a sensitive field shows `"•••"`, the site's own field none;
    * `{:invalid, sentence}`: an input it does not take, a record it cannot reach, or the action's
      own validation, in words;
    * `{:refused, :forbidden}`: the action's policies say no.

  `check/3` is the same without the preview, for a call a person is about to be asked about
  (`MishkaAutomation.Hub.Call`): it refuses only what the action certainly refuses, so a policy
  that cannot be known yet passes. It also asks the action's changes what they refuse once they run
  (`MishkaAutomation.Resources.Changes.Helpers.foreseen/2`: a workflow with no published version, a
  draft that cannot be published, a run that has ended), so nobody approves a call that then fails.

  `writes/4` says every value such a call writes, for the card that asks.

  `refused/3` answers the errors of an action that certainly refuses its input, each with its
  `field`, for a form that says one under each field (`MishkaAutomation.Hub.Page.ToolArgs`).

  Its sentences are plain text (`MishkaCmsCore.Localized.plain/3`), as a call's answer is.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Expr
  require Ash.Query

  alias Ash.Resource.Info
  alias MishkaAutomation.Hub.{Error, Limits, Reach, Tool}
  alias MishkaAutomation.Resources.Changes.Helpers, as: Changes
  alias MishkaAutomation.SiteClock
  alias MishkaAutomation.Tools.Handed
  alias MishkaAutomation.Workflow
  alias MishkaAutomation.Workflow.InWords
  alias MishkaCmsCore.Localized
  alias MishkaCmsCore.Runtime.States.SiteState

  @hidden "•••"
  @hidden_value "[hidden]"
  @names [:name, :title, :label, :subject, :slug, :key, :path]
  @own_numbers ["number", "version", "revision", "count", "position"]

  @type answer :: {:ok, map()} | {:invalid, String.t()} | {:refused, :forbidden}
  @typep built :: {map(), Ash.Changeset.t() | Ash.Query.t() | Ash.ActionInput.t(), struct() | nil}
  @type writes :: %{
          values: [{String.t(), term()} | {String.t(), term(), term()}],
          record: %{resource: module(), name: String.t() | nil} | nil
        }

  @doc """
  What `tool` would do with `args`, see the moduledoc. `opts` are the real call's: `:actor`,
  `:tenant` and `:context`.
  """
  @spec preview(Tool.t(), map(), keyword()) :: answer()
  def preview(%Tool{server_id: server_id}, _args, _opts) when is_binary(server_id),
    do:
      {:invalid,
       plain(
         "default",
         gettext_noop(
           "A tool of an outside server cannot be tried without calling it: only the server knows what it would do."
         ),
         []
       )}

  def preview(%Tool{} = tool, args, opts) do
    with {:ok, action, subject, record} <- built(tool, args, opts),
         :ok <- may(subject, opts, false) do
      {:ok, shown(kind(action), subject, record)}
    end
  end

  @doc """
  Whether the action of `tool` would take `args`: `{:ok, built}`, what the action built of them
  (`writes/4` reads it), or `preview/3`'s refusal when it certainly would not. An update or a removal
  costs the read of its record, a policy with a filter its own query, and what the action's changes
  foresee their own reads. A tool of an outside server has no action to put it to.
  """
  @spec check(Tool.t(), map(), keyword()) ::
          {:ok, built()} | {:invalid, String.t()} | {:refused, :forbidden}
  def check(%Tool{} = tool, args, opts) do
    with {:ok, action, subject, record} <- built(tool, args, opts),
         :ok <- may(subject, opts, true),
         :ok <- foreseen(subject, tool.resource),
         do: {:ok, {action, subject, record}}
  end

  # What the action's changes say they refuse only once it runs
  # (`MishkaAutomation.Resources.Changes.Helpers.foreseen/2`): they are asked now.
  defp foreseen(%Ash.Changeset{} = changeset, resource),
    do: changeset |> Changes.refusals() |> valid(resource)

  defp foreseen(_no_changeset, _resource), do: :ok

  @doc """
  Why the policies of `tool`'s action refuse `args`, as a sentence that says what to do, or nil when
  they do not say or the call is refused for something else: the refusing policy's own
  `error_message` ("Agents are off for this page. A person turns them on…"), or the permissions one
  of which the person lacks (`MishkaAutomation.Hub.Reach.missing/2`). A record the caller cannot
  read answers nil, as one that is not there: the sentence never says it exists. For a call that
  was just refused: it costs the read of its record and its policies' queries again.
  """
  @spec forbidden(Tool.t(), map(), keyword()) :: String.t() | nil
  def forbidden(%Tool{} = tool, args, opts) do
    with {:ok, action, subject, _record} <- built(tool, args, opts),
         {:ok, false, error} <-
           Ash.can(subject, opts[:actor],
             tenant: opts[:tenant],
             maybe_is: false,
             return_forbidden_error?: true
           ) do
      Error.own_words(error) || lacks(tool.resource, action.name, opts[:actor])
    else
      _refused_otherwise -> nil
    end
  end

  defp lacks(resource, action, actor) do
    case resource |> Reach.plan(action) |> Reach.missing(actor) do
      [] ->
        nil

      names ->
        plain(
          "default",
          gettext_noop(
            "The person this runs as needs one of these permissions: {$names}. An administrator gives it to them; until then the same call is refused again."
          ),
          names: Enum.join(names, ", ")
        )
    end
  end

  @doc """
  Every value the call of `tool` with `args` writes, as the pairs a decision card says them by
  (`MishkaAutomation.Tools.Handed`), and the record it changes. `built` is `check/3`'s, or nil for a
  tool of an outside server, whose arguments are said as they are:

    * the record's name first, for a change or a removal;
    * each input the call sends, as the action saves it, and what the action sets by itself. Beside
      a value the record already holds stands the one it has now ("Title", "Title, as it is now");
    * an input that names other records by their ids (a run's `workflow_id`, a user's
      `permission_ids`) with each record's name;
    * the call's own options, its `id` too.

  A sensitive input reads "[hidden]", at any depth, and so does what the record holds of it. One read
  for each input that names other records, as the caller: `opts` are its `:actor` and the call's site.
  """
  @spec writes(Tool.t(), map(), built() | nil, keyword()) :: writes()
  def writes(_tool, args, nil, _opts), do: %{values: Handed.ordered(args), record: nil}

  def writes(tool, args, {action, subject, record}, opts) do
    {input, options} = tool |> Tool.args(args) |> Map.pop("input")
    input = input || %{}
    name = record && named(record)

    values =
      for {key, value} <-
            input |> Map.merge(set(action, subject, record, input)) |> Handed.ordered(),
          pair <- beside(key, value, {tool.resource, action, subject, record}, opts),
          do: pair

    record_named = if name, do: [{gettext("Record"), name}], else: []

    %{
      values:
        record_named ++
          Enum.map(values, &timed(&1, opts[:tenant])) ++
          (options |> with_site(opts[:tenant]) |> Handed.ordered()),
      record: record && %{resource: tool.resource, name: name}
    }
  end

  @doc """
  The values of `writes/4` a card says itself: all of them but the id of the record it calls by its
  name, which stays in the card's details.
  """
  @spec on_card(writes()) :: [{String.t(), term()} | {String.t(), term(), term()}]
  def on_card(%{values: values, record: %{name: "" <> _name}}),
    do: Enum.reject(values, &match?({"id", _id}, &1))

  def on_card(%{values: values}), do: values

  # A moment as a person of the site reads it: a card stands for hours, so it says the day and the zone.
  defp timed(values, site_id) when is_tuple(values),
    do: values |> Tuple.to_list() |> Enum.map(&timed(&1, site_id)) |> List.to_tuple()

  defp timed(values, site_id) when is_list(values), do: Enum.map(values, &timed(&1, site_id))
  defp timed(%Date{} = day, _site_id), do: Localized.date(day, :yMMMd)

  defp timed(%DateTime{} = at, site_id), do: SiteClock.full(at, site_id)

  defp timed(%{} = value, site_id) when not is_struct(value),
    do: Map.new(value, fn {name, held} -> {name, timed(held, site_id)} end)

  defp timed(value, _site_id), do: value

  # A master names a site by its id or its host; a person knows it by its name and its host.
  defp with_site(%{"site" => _named} = options, site_id) do
    case SiteState.get(site_id) do
      {:ok, %{name: name, host: host}} -> %{options | "site" => "#{name} (#{host})"}
      _gone -> options
    end
  end

  defp with_site(options, _site_id), do: options

  # What the action's own changes set beside the inputs sent: public fields only, not the site's own
  # field, not a default, and for a change only what differs. An id or data nobody sent says nothing
  # to a person, so neither is said; a workflow's draft is, in words (`beside/4`).
  defp set(%{type: type}, changeset, record, input) when type in [:create, :update, :destroy] do
    site = Info.multitenancy_attribute(changeset.resource)
    kept = own_numbers(changeset.resource)

    for {name, value} <- changeset.attributes,
        attribute = Info.attribute(changeset.resource, name),
        attribute.public? and name != site and name not in changeset.defaults,
        name not in kept,
        key = to_string(name),
        said_alone?(attribute, changeset.resource),
        not is_map_key(input, key) and (is_nil(record) or Map.get(record, name) != value),
        into: %{},
        do: {key, value}
  end

  defp set(_action, _subject, _record, _input), do: %{}

  # The numbers a record keeps for itself, such as its version: no action takes them, so nobody
  # decides by them.
  defp own_numbers(resource) do
    taken = resource |> Info.actions() |> Enum.flat_map(&(Map.get(&1, :accept) || []))

    for %{name: name, type: Ash.Type.Integer} <- Info.attributes(resource),
        name not in taken,
        name |> to_string() |> String.split("_") |> List.last() |> Kernel.in(@own_numbers),
        do: name
  end

  defp said_alone?(%{name: :draft}, Workflow), do: true

  defp said_alone?(%{type: type}, _resource),
    do: type not in [Ash.Type.UUID, Ash.Type.UUIDv7, Ash.Type.Map, {:array, Ash.Type.Map}]

  @doc "The name of the value the record holds now, beside the one a call writes under `name`."
  @spec as_it_is_now(String.t()) :: String.t()
  def as_it_is_now(name),
    do: plain("default", gettext_noop("{$name}, as it is now"), name: name)

  # A workflow's draft is said as a person reads it, not as the data it is.
  defp beside("draft", %{} = draft, {Workflow, _action, _subject, record}, opts) do
    now =
      if record, do: record.draft |> Kernel.||(%{}) |> InWords.pairs(opts[:tenant]) |> Map.new()

    for {name, said} <- InWords.pairs(draft, opts[:tenant]),
        pair <- against(name, said, now),
        do: pair
  end

  # A value and, when the record holds another one, the one it holds now.
  defp beside(key, given, {resource, action, subject, record}, opts) do
    attribute = Enum.find(Info.attributes(resource), &(to_string(&1.name) == key))
    value = given |> saved(attribute, action, subject) |> shown_value(key, resource, action)

    case held(record, attribute, key, resource, action) do
      {:ok, now} when now != value ->
        [
          {key, with_name(value, key, {resource, action}, opts), now},
          {as_it_is_now(key), with_name(now, key, {resource, action}, opts), value}
        ]

      _new_or_same ->
        [{key, with_name(value, key, {resource, action}, opts)}]
    end
  end

  defp against(name, said, now) when is_nil(now) when :erlang.map_get(name, now) == said,
    do: [{name, said}]

  defp against(name, said, now),
    do: [{name, said, now[name]}, {as_it_is_now(name), now[name], said}]

  defp saved(_given, %{name: name} = attribute, %{accept: accept}, %Ash.Changeset{} = changeset)
       when is_list(accept) do
    value = Ash.Changeset.get_attribute(changeset, name)
    value(%{attribute | sensitive?: false}, value)
  end

  defp saved(given, _attribute, _action, _subject), do: given

  defp held(%{} = record, %{public?: true, name: name} = attribute, key, resource, action) do
    case Map.get(record, name) do
      %Ash.ForbiddenField{} ->
        :unknown

      %Ash.NotLoaded{} ->
        :unknown

      now ->
        {:ok,
         %{attribute | sensitive?: false} |> value(now) |> shown_value(key, resource, action)}
    end
  end

  defp held(_no_record, _attribute, _key, _resource, _action), do: :unknown

  defp shown_value(value, key, resource, action) do
    {secret, nested} = Limits.secrets(resource)

    case key in secret or key in Limits.sensitive(resource, action) do
      true -> @hidden_value
      false -> value |> said() |> masked(nested[key])
    end
  end

  defp masked(value, nil), do: value
  defp masked(values, resource) when is_list(values), do: Enum.map(values, &masked(&1, resource))

  defp masked(%{} = value, resource) do
    {secret, nested} = Limits.secrets(resource)

    Map.new(value, fn {key, held} ->
      {key, if(key in secret, do: @hidden_value, else: masked(held, nested[key]))}
    end)
  end

  defp masked(value, _resource), do: value

  # A value in the few kinds a card says: texts, numbers, yes and no, lists and maps.
  defp said(value) when is_boolean(value) or is_nil(value) or is_number(value), do: value
  defp said(value) when is_binary(value), do: value
  defp said(value) when is_atom(value), do: Atom.to_string(value)
  defp said(values) when is_list(values), do: Enum.map(values, &said/1)

  # A moment stays one until the card is written, so two that differ by a second are not alike.
  defp said(%struct{} = at) when struct in [DateTime, Date], do: at

  defp said(value) when is_struct(value) do
    case String.Chars.impl_for(value) do
      nil -> value |> Map.from_struct() |> said()
      _module -> to_string(value)
    end
  end

  defp said(%{} = value), do: Map.new(value, fn {key, held} -> {to_string(key), said(held)} end)
  defp said(value), do: inspect(value)

  # The ids of other records the input names (`workflow_id`, `permission_ids`), each with its record's
  # name: in one read, as the caller. An id that is no record of theirs stays an id.
  defp with_name(value, key, {resource, action}, opts) do
    ids = value |> List.wrap() |> Enum.filter(&uuid?/1)

    with [_id | _more] <- ids,
         destination when not is_nil(destination) <- named_by(key, resource, action) do
      called(value, names(destination, ids, opts))
    else
      _names_none -> value
    end
  end

  @doc """
  What a person calls each record of `resource` with an id of `ids`, by id: in one read, as the
  `:actor` of `opts`. A record they may not read, or with no words of its own, is left out.
  """
  @spec names(module(), [String.t()], keyword()) :: %{String.t() => String.t()}
  def names(resource, ids, opts) do
    with [id_name] <- Info.primary_key(resource),
         %{} <- Info.primary_action(resource, :read),
         {:ok, records} <-
           resource
           |> Ash.Query.filter(^Ash.Expr.ref(id_name) in ^ids)
           |> Ash.read(Keyword.put(opts, :page, false)) do
      for record <- records,
          name = named(record),
          into: %{},
          do: {to_string(Map.get(record, id_name)), name}
    else
      _not_read -> %{}
    end
  end

  defp uuid?(id), do: is_binary(id) and match?({:ok, _id}, Ecto.UUID.cast(id))

  @doc "`id` with its record's name of `names/3` before it, or as it is: \"Autumn news (2f6c…)\"."
  @spec called(term(), %{String.t() => String.t()}) :: term()
  def called(ids, names) when is_list(ids), do: Enum.map(ids, &called(&1, names))

  def called(id, names) do
    case names[id] do
      nil -> id
      name -> "#{name} (#{id})"
    end
  end

  @doc """
  The resource the input `key` of `action` names by id, or nil: through its own `belongs_to`, or the
  relationship an argument of the action manages.
  """
  @spec named_by(String.t(), module(), map()) :: module() | nil
  def named_by(key, resource, action) do
    own = Enum.find(Info.relationships(resource), &(to_string(source(&1)) == key))
    if own, do: own.destination, else: managed(key, resource, action)
  end

  defp source(%{type: :belongs_to, source_attribute: name}), do: name
  defp source(_other), do: nil

  defp managed(key, resource, action) do
    with %{changes: changes} <- action,
         {_change, opts} <-
           Enum.find_value(changes, fn
             %{change: {Ash.Resource.Change.ManageRelationship, opts} = change} ->
               to_string(opts[:argument]) == key and change

             _other ->
               nil
           end),
         %{destination: destination} <- Info.relationship(resource, opts[:relationship]) do
      destination
    else
      _none -> nil
    end
  end

  # What a person calls `record`: the first of its own words it has.
  defp named(%resource{} = record) do
    Enum.find_value(@names, fn name ->
      with %{public?: true, sensitive?: false} <- Info.attribute(resource, name),
           value when is_binary(value) or is_struct(value, Ash.CiString) <- Map.get(record, name),
           text when text != "" <- value |> to_string() |> String.trim() do
        String.slice(text, 0, 120)
      else
        _none -> nil
      end
    end)
  end

  @doc """
  The Ash errors with a `field` that the action of `tool` answers `args` with before anything runs,
  or none: also when only the call itself can say (an outside server's tool, a record it does not
  find). `opts` and the cost as for `check/3`, without the policies.
  """
  @spec refused(Tool.t(), map(), keyword()) :: [Exception.t()]
  def refused(%Tool{server_id: server_id}, _args, _opts) when is_binary(server_id), do: []

  def refused(%Tool{} = tool, args, opts) do
    args = Tool.args(tool, args)
    action = Info.action(tool.resource, tool.action)

    case subject(tool, action, args, args["input"] || %{}, opts) do
      {:ok, %{valid?: false, errors: errors}, _record} ->
        for %{field: field, path: []} = error when not is_nil(field) <- errors, do: error

      _taken_or_not_known ->
        []
    end
  end

  defp built(tool, args, opts) do
    args = Tool.args(tool, args)
    action = Info.action(tool.resource, tool.action)
    input = args["input"] || %{}

    with :ok <- object(input),
         :ok <- known(tool.resource, action, input),
         {:ok, subject, record} <- subject(tool, action, args, input, opts),
         :ok <- valid(subject, tool.resource) do
      {:ok, action, subject, record}
    end
  end

  defp object(%{}), do: :ok

  defp object(_input),
    do: {:invalid, plain("default", gettext_noop("Send its inputs as one JSON object."), [])}

  defp known(resource, action, input) do
    takes = resource |> Info.action_inputs(action.name) |> Enum.map(&to_string/1)

    case Map.keys(input) -- takes do
      [] ->
        :ok

      unknown ->
        {:invalid,
         plain("default", gettext_noop("It does not take {$names}. It takes {$takes}."),
           names: Enum.join(unknown, ", "),
           takes: Enum.join(Enum.sort(takes), ", ")
         )}
    end
  end

  defp subject(%Tool{resource: resource}, %{type: :create} = action, _args, input, opts),
    do: {:ok, Ash.Changeset.for_create(resource, action.name, input, opts), nil}

  defp subject(%Tool{} = tool, %{type: type} = action, args, input, opts)
       when type in [:update, :destroy] do
    with {:ok, record} <- record(tool, args["id"], opts) do
      changeset =
        case type do
          :update -> Ash.Changeset.for_update(record, action.name, input, opts)
          :destroy -> Ash.Changeset.for_destroy(record, action.name, input, opts)
        end

      {:ok, changeset, record}
    end
  end

  defp subject(%Tool{resource: resource}, %{type: :read} = action, _args, input, opts),
    do: {:ok, Ash.Query.for_read(resource, action.name, input, opts), nil}

  defp subject(%Tool{resource: resource}, action, _args, input, opts),
    do: {:ok, Ash.ActionInput.for_action(resource, action.name, input, opts), nil}

  @doc """
  The record an update or a removal of `tool` changes, by its `id`, read as `opts` say and as the
  call itself reads it, or `{:invalid, sentence}` when it is not there for them.
  """
  @spec record(Tool.t(), term(), keyword()) :: {:ok, struct()} | {:invalid, String.t()}
  def record(_tool, id, _opts) when not is_binary(id) or id == "",
    do: {:invalid, plain("default", gettext_noop("Name the record to change by its \"id\"."), [])}

  def record(tool, id, opts) do
    opts =
      case Tool.read_action(tool) do
        nil -> opts
        read -> Keyword.put(opts, :action, read)
      end

    case Ash.get(tool.resource, id, opts) do
      {:ok, record} ->
        {:ok, record}

      {:error, _not_reached} ->
        {:invalid, Error.not_there()}
    end
  end

  defp valid(%{valid?: true}, _resource), do: :ok

  defp valid(%{errors: errors}, resource),
    do:
      {:invalid,
       errors
       |> Ash.Error.to_error_class()
       |> MishkaGervaz.Errors.extract_error_message(resource)}

  defp may(subject, opts, maybe) do
    case Ash.can(subject, opts[:actor], tenant: opts[:tenant], maybe_is: maybe) do
      {:ok, true} -> :ok
      {:ok, true, _subject} -> :ok
      {:ok, false} -> {:refused, :forbidden}
      {:ok, false, _reason} -> {:refused, :forbidden}
      {:error, _error} -> {:refused, :forbidden}
    end
  end

  # A destroy that keeps the row (AshArchival) changes it, so it is shown as the change it is.
  defp kind(%{type: :destroy, soft?: true}), do: :update
  defp kind(%{type: type}), do: type

  defp shown(:create, changeset, nil),
    do: %{"would" => "create", "changes" => changes(changeset, nil)}

  defp shown(:update, changeset, record),
    do: %{"would" => "update", "record" => record.id, "changes" => changes(changeset, record)}

  defp shown(:destroy, _changeset, record), do: %{"would" => "destroy", "record" => record.id}
  defp shown(:read, _query, _record), do: %{"would" => "read"}
  defp shown(_generic, _input, _record), do: %{"would" => "run"}

  # The public fields it would set, the site's own left out; an update's each from and to.
  defp changes(changeset, record) do
    resource = changeset.resource
    site = Info.multitenancy_attribute(resource)

    for {name, value} <- changeset.attributes,
        attribute = Info.attribute(resource, name),
        attribute.public? and name != site,
        change = change(attribute, record && Map.get(record, name), value, record),
        change != :same,
        into: %{},
        do: {to_string(name), change}
  end

  defp change(_attribute, same, same, %{}), do: :same

  defp change(attribute, from, to, %{}),
    do: %{"from" => value(attribute, from), "to" => value(attribute, to)}

  defp change(attribute, _from, to, nil), do: value(attribute, to)

  defp value(_attribute, nil), do: nil
  defp value(%{sensitive?: true}, _value), do: @hidden

  defp value(attribute, value) do
    case Ash.Type.dump_to_embedded(attribute.type, value, attribute.constraints) do
      {:ok, dumped} -> dumped
      _cannot -> nil
    end
  end
end
