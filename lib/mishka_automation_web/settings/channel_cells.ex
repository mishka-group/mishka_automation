# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Settings.ChannelCells do
  @moduledoc """
  The pieces of the channel form and rows (`MishkaAutomation.Resources.Fragments.ChannelAdmin`):
  the choices of its Connection and Method fields, and the line under its Body.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  @doc """
  The Connection field's choices: the connections of the form's site that are sent
  (`MishkaAutomation.ConnectionKind.sent_keys/0`), by name: a site user's own site whatever the
  form holds, a master's picked site (`MishkaAutomationWeb.Pickers.site_id/1`). One read; none
  before a master picks a site.
  """
  @spec connection_options(map()) :: [{String.t(), String.t()}]
  def connection_options(state) do
    case site_id(state) do
      nil ->
        []

      site_id ->
        MishkaAutomation.Connection
        |> Ash.Query.filter(kind in ^MishkaAutomation.ConnectionKind.sent_keys())
        |> Ash.Query.select([:id, :name])
        |> Ash.Query.sort(name: :asc, id: :asc)
        |> Ash.read!(tenant: site_id, authorize?: false, page: false)
        |> Enum.map(&{to_string(&1.name), to_string(&1.name)})
    end
  end

  defp site_id(%{current_user: %{site_id: site_id}}) when is_binary(site_id), do: site_id
  defp site_id(state), do: MishkaAutomationWeb.Pickers.site_id(state)

  @doc "The Method field's choices."
  @spec method_options() :: [{String.t(), String.t()}]
  def method_options, do: [{"POST", "post"}, {"PUT", "put"}]

  @doc "The line under the Body field: what it holds and how it is filled."
  @spec body_text() :: String.t()
  def body_text,
    do:
      gettext(
        "JSON, with \\{\\{text\\}\\}, \\{\\{to\\}\\} and \\{\\{subject\\}\\} where the step's values go. They are filled as JSON, so a message cannot break out of its string."
      )
end
