# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.ToolChanged do
  @moduledoc """
  The change of `MishkaAutomation.ToolChange`'s `:record`: asks for a reason when the change
  loosens the tool, keeps the policy it had (`from`), then saves the change in the site's settings
  before the line's transaction (the settings' cache reads the row it wrote, which a transaction
  would hold); a change the settings refuse adds the error and writes no line. Tells the open activity logs of the site once the line is kept.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Settings.StandIns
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

      looser?(kind, from, to) and is_nil(reason) ->
        Changeset.add_error(changeset,
          field: :reason,
          message: gettext("Say why: this gives the tool more freedom.")
        )

      true ->
        changeset
        |> Changeset.before_transaction(&save(&1, context.actor, tool, kind, to))
        |> Changeset.after_action(fn _changeset, line -> kept(line) end)
    end
  end

  defp own_site?(%{site_id: site_id}, tenant) when is_binary(site_id), do: site_id == tenant
  defp own_site?(_master_or_system, _tenant), do: true

  defp from(:policy, %{policy: policy}) when is_atom(policy) and not is_nil(policy),
    do: Atom.to_string(policy)

  defp from(_kind, _tool), do: nil

  defp looser?(:on, _from, _to), do: true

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
      case kind do
        :policy ->
          StandIns.set_tool_policy(actor, site_id, tool, to && String.to_existing_atom(to))

        :off ->
          StandIns.set_tool(actor, site_id, tool, false)

        :on ->
          StandIns.set_tool(actor, site_id, tool, on_value(tool))
      end

    case outcome do
      {:ok, _value} ->
        changeset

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

  defp on_value(%{follow: true}), do: nil
  defp on_value(_tool), do: true

  defp kept(line) do
    :telemetry.execute(@changed, %{count: 1}, %{
      site_id: line.site_id,
      tool: line.tool,
      kind: line.kind,
      from: line.from,
      to: line.to
    })

    UnionSource.changed(line.site_id)
    {:ok, line}
  end
end
