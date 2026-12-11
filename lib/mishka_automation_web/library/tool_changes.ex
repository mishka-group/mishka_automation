# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Library.ToolChanges do
  @moduledoc """
  How the Library's pages change what a tool may do: through `MishkaAutomation.ToolChange`'s
  `:record`, so the change is saved with its line in the activity log and a loosening change asks
  why. The Library page's policy menu and the Tool page's policy cards, Turn it off and Turn it on
  all come here.

    * `policy/6` sets the tool's policy (`:alone`, `:ask`, `:never`, or nil to follow All sites);
    * `switch/5` turns it on or off;
    * `looser?/2` says whether a policy gives more freedom than another, so the page asks why
      before it saves.

  Each answers `:ok`, `{:error, :locked}`, `{:error, :why}` (a loosening change with no reason)
  or `{:error, :refused}`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  @doc "Whether `to` gives the tool more freedom than `from`."
  @spec looser?(atom() | nil, atom() | nil) :: boolean()
  def looser?(to, from)
      when is_atom(to) and is_atom(from) and not is_nil(to) and not is_nil(from),
      do: rank(to) < rank(from)

  def looser?(_to, _from), do: false

  defp rank(:alone), do: 0
  defp rank(:ask), do: 1
  defp rank(_never), do: 2

  @doc "The word an Undo is kept with in the activity log."
  @spec undo_reason() :: String.t()
  def undo_reason, do: gettext("Undone from the toast")

  @doc """
  Sets `tool` (a `MishkaAutomation.Tools` struct whose policy on `site_id` is `from`) to `to`, as
  `actor`, with `reason`.
  """
  @spec policy(map(), String.t() | nil, map(), atom() | nil, atom() | nil, String.t() | nil) ::
          :ok | {:error, :locked | :why | :refused}
  def policy(actor, site_id, tool, from, to, reason \\ nil) do
    change(actor, site_id, tool, from, %{kind: :policy, to: to && Atom.to_string(to)}, reason)
  end

  @doc """
  Turns `tool` on (`true`) or off (`false`) on `site_id`, as `actor`, with `reason`; nil takes the
  site's own switch away, so the tool follows All sites again (kept as turned on).
  """
  @spec switch(map(), String.t() | nil, map(), boolean() | nil, String.t() | nil) ::
          :ok | {:error, :locked | :why | :refused}
  def switch(actor, site_id, tool, on?, reason \\ nil) do
    attrs = %{kind: kind(on?), follow: is_nil(on?)}
    change(actor, site_id, tool, nil, attrs, reason)
  end

  defp kind(false), do: :off
  defp kind(_on_or_follow), do: :on

  defp change(actor, site_id, tool, from, attrs, reason) do
    {follow?, attrs} = Map.pop(attrs, :follow, false)
    subject = tool |> Map.from_struct() |> Map.merge(%{policy: from, follow: follow?})

    attrs
    |> Map.merge(%{tool: tool.name, reason: reason, subject: subject})
    |> MishkaAutomation.change_tool(actor: actor, tenant: site_id)
    |> case do
      {:ok, _line} -> :ok
      {:error, error} -> {:error, why(error)}
    end
  end

  defp why(%Ash.Error.Invalid{errors: errors}) do
    cond do
      Enum.any?(errors, &(Map.get(&1, :field) == :reason)) -> :why
      Enum.any?(errors, &(Map.get(&1, :field) == :subject)) -> :locked
      true -> :refused
    end
  end

  defp why(_forbidden), do: :refused
end
