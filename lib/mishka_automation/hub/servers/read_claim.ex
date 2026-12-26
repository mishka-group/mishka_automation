# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Servers.ReadClaim do
  @moduledoc """
  What an outside server says about one of its tools, and what a person of the site made of it
  (ADR 0046). A server's `readOnlyHint` is a claim: the tool counts as a change
  (`risk: :outside`) until a person who may change what the site's tools do confirms that it only
  reads, on the tool's page or in the server's Tools tab.

    * `says`: `:reads` (`readOnlyHint` is true), `:deletes` (`destructiveHint` is true, whatever
      else it says) or `:nothing`;
    * `confirmed?`: whether a person's confirmation holds now;
    * `changed`: what the server changed since a person confirmed it (`:server`, its address
      among it, `:name`, `:schema`, `:description`, `:hint`), so the confirmation no longer holds;
      `[]` when nobody confirmed it or it still holds;
    * `by_id` and `at`: who confirmed it and when, kept when it no longer holds;
    * `alone_changed`: what the server changed since the site let the tool run alone, the same
      parts; while there is one the tool asks first (`MishkaAutomation.Settings.StandIns.policy_of/2`)
      until a person chooses again. `[]` when the site did not let it, or it still holds;
    * `place`: the mark of where a call of the tool goes, the server's address among it, which a
      yes to a call holds to as well (`MishkaAutomation.Hub.Call`);
    * `listed`: what the server lists of the tool a card shows (its title, description and input
      schema), as it sent them, so what a yes holds to is the same in every language
      (`MishkaAutomation.Hub.Asked.mark/1`).

  A confirmation is kept for the site with a mark of the tool as the person saw it (`mark/2`), a
  hash of each part, and holds only while every part is the same and the server still says that
  the tool only reads. It is compared each time the tool is built, so a changed tool is a change
  again with nothing to clean up, in every door at once: they all read the tool from
  `MishkaAutomation.Hub.Servers`. No query: the confirmations are read from the settings' memory
  (`MishkaAutomation.Settings.StandIns.tool_reads/1`).

  "On its own", the site's choice for a tool, stands on the same mark
  (`MishkaAutomation.Settings.StandIns.tools_alone/1`).
  """

  @parts [:server, :name, :schema, :description, :hint]

  @enforce_keys [:says]
  defstruct [
    :says,
    :by_id,
    :at,
    :place,
    :listed,
    confirmed?: false,
    changed: [],
    alone_changed: []
  ]

  @typedoc "A part of a tool a mark holds a hash of."
  @type part :: :server | :name | :schema | :description | :hint

  @typedoc "One tool's claim, see the moduledoc."
  @type t :: %__MODULE__{
          says: :reads | :deletes | :nothing,
          by_id: String.t() | nil,
          at: String.t() | nil,
          place: String.t() | nil,
          listed: [term()] | nil,
          confirmed?: boolean(),
          changed: [part()],
          alone_changed: [part()]
        }

  @doc """
  The claim of `definition`, a tool `server` lists, with the confirmation the site kept of it and
  the mark it let the tool run alone with, nil for none.
  """
  @spec of(map(), map(), map() | nil, map() | nil) :: t()
  def of(server, definition, confirmation, alone \\ nil)

  def of(server, definition, nil, nil),
    do: %__MODULE__{
      says: says(definition),
      place: place(server, definition),
      listed: listed(definition)
    }

  def of(server, definition, confirmation, alone) do
    now = mark(server, definition)
    says = says(definition)
    kept = confirmation["mark"]
    changed = changed(now, kept)

    %__MODULE__{
      says: says,
      confirmed?: is_map(kept) and changed == [] and says == :reads,
      changed: changed,
      alone_changed: changed(now, alone),
      by_id: confirmation["by"],
      at: confirmation["at"],
      place: place(server, definition),
      listed: listed(definition)
    }
  end

  defp listed(definition),
    do: [definition["title"], definition["description"], definition["inputSchema"]]

  defp changed(now, %{} = kept),
    do: Enum.reject(@parts, &(now[to_string(&1)] == kept[to_string(&1)]))

  defp changed(_now, _no_mark), do: []

  @doc "The risk of a tool with `claim`: a read only once confirmed; one that says it deletes is permanent."
  @spec risk(t()) :: :read | :outside | :permanent
  def risk(%__MODULE__{confirmed?: true}), do: :read
  def risk(%__MODULE__{says: :deletes}), do: :permanent
  def risk(%__MODULE__{}), do: :outside

  @doc """
  The mark of `definition` as `server` lists it now: a hash of each part a person's confirmation
  stands on. The order of an object's keys does not change it.
  """
  @spec mark(map(), map()) :: %{String.t() => String.t()}
  def mark(server, definition) do
    %{
      "server" => hash([server.id, server.kind, server.url]),
      "name" => hash(definition["name"]),
      "schema" => hash([definition["inputSchema"], definition["outputSchema"]]),
      "description" => hash([definition["title"], definition["description"]]),
      "hint" => definition |> hint() |> hash()
    }
  end

  # Where a call of the tool goes: the server at its address, and for an API's operation the
  # request it makes there.
  defp place(server, definition),
    do: hash([server.id, server.kind, server.url, recipe(definition)])

  # For an API's operation the place its call goes to and where each input lands count too: a person
  # confirmed that request.
  defp hint(definition) do
    case recipe(definition) do
      nil -> definition["annotations"]
      recipe -> [definition["annotations"], recipe]
    end
  end

  defp recipe(%{"_meta" => %{"mishka/request" => %{} = recipe}}), do: recipe
  defp recipe(_definition), do: nil

  defp says(%{"annotations" => %{"destructiveHint" => true}}), do: :deletes
  defp says(%{"annotations" => %{"readOnlyHint" => true}}), do: :reads
  defp says(_definition), do: :nothing

  defp hash(value) do
    :sha256
    |> :crypto.hash(value |> ordered() |> JSON.encode!())
    |> Base.url_encode64(padding: false)
  end

  defp ordered(%{} = map),
    do: ["object" | map |> Enum.sort() |> Enum.map(fn {key, value} -> [key, ordered(value)] end)]

  defp ordered(list) when is_list(list), do: ["list" | Enum.map(list, &ordered/1)]
  defp ordered(value), do: value
end
