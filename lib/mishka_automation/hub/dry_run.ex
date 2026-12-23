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

    * `{:ok, preview}`, with `"would"` (`"create"`, `"update"`, `"destroy"`, `"read"` or `"run"`),
      the record's `"id"` as `"record"` for an update or a removal, and `"changes"`: each public
      field it would set (`%{"name" => "New"}` for a create, `%{"name" => %{"from" => "Old", "to"
      => "New"}}` for an update); a sensitive field shows `"•••"`, the site's own field none;
    * `{:invalid, sentence}`: an input it does not take, a record it cannot reach, or the action's
      own validation, in words;
    * `{:refused, :forbidden}`: the action's policies say no.

  `check/3` is the same without the preview, for a call a person is about to be asked about
  (`MishkaAutomation.Hub.Call`): it refuses only what the action certainly refuses, so a policy
  that cannot be known yet passes.

  `refused/3` answers the errors of an action that certainly refuses its input, each with its
  `field`, for a form that says one under each field (`MishkaAutomation.Hub.Page.ToolArgs`).

  Its sentences are plain text (`MishkaCmsCore.Localized.plain/3`), as a call's answer is.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Resource.Info
  alias MishkaAutomation.Hub.{Error, Tool}

  @hidden "•••"

  @type answer :: {:ok, map()} | {:invalid, String.t()} | {:refused, :forbidden}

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
      {:ok, shown(action.type, subject, record)}
    end
  end

  @doc """
  Whether the action of `tool` would take `args`: `:ok`, or `preview/3`'s refusal when it
  certainly would not. An update or a removal costs the read of its record, a policy with a filter
  its own query. A tool of an outside server has no action to put it to.
  """
  @spec check(Tool.t(), map(), keyword()) ::
          :ok | {:invalid, String.t()} | {:refused, :forbidden}
  def check(%Tool{} = tool, args, opts) do
    with {:ok, _action, subject, _record} <- built(tool, args, opts),
         do: may(subject, opts, true)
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

  defp record(_tool, id, _opts) when not is_binary(id) or id == "",
    do: {:invalid, plain("default", gettext_noop("Name the record to change by its \"id\"."), [])}

  # A master twin reads its record with the twin of the primary read, as its call does
  # (`MishkaAutomation.Hub.Tool.read_action/1`).
  defp record(tool, id, opts) do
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
