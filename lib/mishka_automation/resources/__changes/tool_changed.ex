# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.ToolChanged do
  @moduledoc """
  The change of `MishkaAutomation.ToolChange`'s `:record`: asks for a reason when the change
  loosens the tool (a choice taken back is judged by what the tool follows without it), keeps the policy it had (`from`), and writes the change in the site's settings
  in the line's own transaction (`MishkaAutomation.Settings.Store.write/4`), so the setting and
  its line are kept together or not at all; a change the settings refuse adds the error and writes
  neither. A confirmation that an outside tool only reads (`:reads_confirmed`) is kept with the
  person, the time and the `mark` of the tool as they saw it, so one the server changed meanwhile
  is not confirmed; "On its own" for an outside tool is kept with that mark as well. After the commit
  it refreshes the settings' memory and announces the setting
  (`MishkaAutomation.Settings.Store.written/4`: the memory reads the saved row from its own
  process, which the open transaction would hold back), then tells the open activity logs of the
  site.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Evals.AfterChange
  alias MishkaAutomation.Settings.{StandIns, Store}
  alias MishkaCmsCore.Activity.Behaviours.UnionSource

  @changed [:mishka_cms, :automation_tool, :changed]
  @rank %{"alone" => 0, "ask" => 1, "never" => 2}

  @doc "The telemetry event of a change kept, see `MishkaAutomation.ToolChange`."
  @spec changed_event() :: [atom()]
  def changed_event, do: @changed

  @impl true
  def change(changeset, _opts, context) do
    tool = Changeset.get_argument(changeset, :subject)
    kind = Changeset.get_attribute(changeset, :kind)
    to = Changeset.get_attribute(changeset, :to)
    from = from(kind, tool)
    reason = changeset |> Changeset.get_attribute(:reason) |> blank()

    changeset = Changeset.force_change_attribute(changeset, :from, from)

    cond do
      not own_site?(context.actor, changeset.to_tenant) ->
        Changeset.add_error(changeset,
          field: :subject,
          message: gettext("You may change a tool only on your own site.")
        )

      looser?(kind, from, to || followed(changeset.to_tenant, tool)) and is_nil(reason) ->
        Changeset.add_error(changeset,
          field: :reason,
          message: gettext("Say why: this gives the tool more freedom.")
        )

      true ->
        changeset
        |> Changeset.before_action(&save(&1, context.actor, tool, kind, to))
        |> Changeset.after_transaction(&committed(&1, &2, context.actor))
    end
  end

  defp own_site?(%{site_id: site_id}, tenant) when is_binary(site_id), do: site_id == tenant
  defp own_site?(_master_or_system, _tenant), do: true

  defp from(:policy, %{policy: policy}) when is_atom(policy) and not is_nil(policy),
    do: Atom.to_string(policy)

  defp from(_kind, _tool), do: nil

  defp followed(site_id, %{default: default} = tool) when is_atom(default),
    do: site_id |> StandIns.followed_policy(tool) |> Atom.to_string()

  defp followed(_site_id, _tool), do: nil

  defp looser?(kind, _from, _to) when kind in [:on, :reads_confirmed], do: true

  defp looser?(:policy, from, to) when is_binary(from) and is_binary(to),
    do: Map.get(@rank, to, 2) < Map.get(@rank, from, 2)

  defp looser?(_kind, _from, _to), do: false

  defp blank(nil), do: nil

  defp blank(text) do
    case String.trim(text) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp save(changeset, actor, tool, kind, to) do
    site_id = changeset.to_tenant

    outcome =
      with {:ok, settings} <-
             StandIns.tool_setting(site_id, tool, setting(kind, to, tool, actor)),
           :ok <- write(settings, actor, site_id),
           do: {:ok, settings}

    case outcome do
      {:ok, settings} ->
        Changeset.put_context(changeset, :tool_settings, settings)

      {:error, :locked} ->
        Changeset.add_error(changeset,
          field: :subject,
          message: gettext("This tool is locked to Never.")
        )

      {:error, _refused} ->
        Changeset.add_error(changeset,
          field: :to,
          message: gettext("You may not change what a tool may do on this site.")
        )
    end
  end

  defp write(settings, actor, site_id) do
    Enum.reduce_while(settings, :ok, fn {key, own}, :ok ->
      case Store.write(actor, site_id, key, own) do
        {:ok, _own} -> {:cont, :ok}
        {:error, _refused} = error -> {:halt, error}
      end
    end)
  end

  # What the change writes, as `StandIns.tool_setting/3` takes it.
  defp setting(:policy, to, _tool, _actor), do: {:policy, to && String.to_existing_atom(to)}
  defp setting(:off, _to, _tool, _actor), do: {:switch, false}
  defp setting(:on, _to, tool, _actor), do: {:switch, on_value(tool)}
  defp setting(:reads_withdrawn, _to, _tool, _actor), do: {:reads, nil}

  defp setting(:reads_confirmed, _to, tool, actor),
    do:
      {:reads,
       %{
         "by" => actor.id,
         "at" => DateTime.to_iso8601(DateTime.utc_now(:second)),
         "mark" => Map.get(tool, :mark)
       }}

  defp on_value(%{follow: true}), do: nil
  defp on_value(_tool), do: true

  defp committed(changeset, {:ok, line}, actor) do
    for {key, own} <- changeset.context.tool_settings,
        do: :ok = Store.written(actor, changeset.to_tenant, key, {:ok, own})

    kept(line)
  end

  defp committed(_changeset, error, _actor), do: error

  defp kept(line) do
    :telemetry.execute(@changed, %{count: 1}, %{
      site_id: line.site_id,
      tool: line.tool,
      kind: line.kind,
      from: line.from,
      to: line.to
    })

    UnionSource.changed(line.site_id)
    :ok = AfterChange.tool(line.site_id, AfterChange.named(line.tool))
    {:ok, line}
  end
end
