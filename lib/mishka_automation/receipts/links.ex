# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Receipts.Links do
  @moduledoc """
  "Open the record" of a saved receipt (#82): the page of the record its operation changed, asked
  of the extensions on `"automation:receipt:links"` (`MishkaAutomation.Events.receipt_links/0`).

  A hook is handed `%{site_id:, operation:, resource:, action:, subject_id:, link: nil}` and
  answers the map with `link: %{label: "Open the post", path: "/admin/..."}` when the record is
  one of its own; it leaves `link` as it found it otherwise.

  Only a path on the site is kept: it starts with one `/` (never `//` or a backslash, so it cannot
  leave the site) and is at most 2,000 characters. Anything else, or no answer, is no link: the
  page shows the subject id as text to copy.
  """

  alias MishkaAutomation.Events

  require Logger

  @event Events.receipt_links()

  @doc "The event the link is asked on."
  @spec event() :: String.t()
  def event, do: @event

  @doc "The link to the record `receipt` names, `%{label:, path:}`, or nil."
  @spec link(map()) :: %{label: String.t(), path: String.t()} | nil
  def link(%{subject_id: subject_id} = receipt) when is_binary(subject_id) and subject_id != "" do
    asked = %{
      site_id: receipt.site_id,
      operation: receipt.operation,
      resource: receipt.resource,
      action: receipt.action,
      subject_id: subject_id,
      link: nil
    }

    case MishkaInstaller.Event.Hook.call(@event, asked) do
      %{link: nil} -> nil
      %{link: link} -> kept(link)
      _other -> nil
    end
  end

  def link(_receipt), do: nil

  defp kept(%{label: label, path: "/" <> rest = path} = link)
       when is_binary(label) and label != "" and byte_size(path) <= 2_000 do
    case String.starts_with?(rest, ["/", "\\"]) or String.contains?(path, ["\\", "\n", "\r"]) do
      true -> dropped(link)
      false -> %{label: label, path: path}
    end
  end

  defp kept(link), do: dropped(link)

  defp dropped(link) do
    Logger.warning("dropped a receipt link that is not a path on the site: #{inspect(link)}")
    nil
  end
end
