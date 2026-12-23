# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Connection.Missing do
  @moduledoc """
  The steps of a draft that name a connection their site does not have, by the name in their
  settings (`"connection"`), in any case. Such a step would fail in every run, so the builder's
  Audit says it on the step (`MishkaAutomationWeb.Builder.Audit`, `no_connection`) and a publish is
  refused with the same sentence (`MishkaAutomation.Resources.Changes.Publish`). A try in the sandbox
  needs none: such a step only writes down what it would send (`MishkaAutomation.Engine.Sandbox`).

  One query for a draft that names a connection, none for one that does not. A connection that is
  there but paused, ended or refused is not missing: its own page says so and a person puts it right
  there.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.Connection
  alias MishkaAutomation.Resources.Changes.{Draft, PutStepTypes}

  @typedoc "One step: its `id`, its `name` when it has one, and the sentence about its connection."
  @type found :: %{id: String.t() | nil, name: String.t() | nil, message: String.t()}

  @doc "The steps of `draft` whose connection is not on `site_id`, in their order."
  @spec steps(map() | nil, String.t() | nil) :: [found()]
  def steps(_draft, nil), do: []

  def steps(draft, site_id) do
    missing = draft |> PutStepTypes.connections() |> missing(site_id)

    for %{} = step <- in_order(draft, missing),
        name = Draft.get(step, ["settings", "connection"]),
        is_binary(name) and key(name) in missing do
      %{id: Draft.get(step, ["id"]), name: Draft.get(step, ["name"]), message: message(name)}
    end
  end

  @doc "Whether `site_id` has no connection `name`, in any case; false for a step that names none."
  @spec missing?(String.t() | nil, String.t() | nil) :: boolean()
  def missing?(name, site_id) when is_binary(name) and is_binary(site_id) do
    case String.trim(name) do
      "" -> false
      name -> missing([key(name)], site_id) != []
    end
  end

  def missing?(_no_name, _site_id), do: false

  defp missing([], _site_id), do: []

  defp missing(names, site_id) do
    here =
      Connection
      |> Ash.Query.filter(name in ^names)
      |> Ash.Query.select([:name])
      |> Ash.read!(tenant: site_id, authorize?: false)
      |> Enum.map(&key(to_string(&1.name)))

    names -- here
  end

  defp in_order(_draft, []), do: []
  defp in_order(draft, _missing), do: draft |> Draft.get(["steps"]) |> List.wrap()

  defp key(name), do: name |> String.trim() |> String.downcase()

  defp message(name) do
    plain("default", gettext_noop("The connection \"{$name}\" is not connected yet."), name: name)
  end
end
