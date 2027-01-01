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

  alias MishkaAutomation.{Connection, Plugins, Template}
  alias MishkaAutomation.Resources.Changes.{Draft, PutStepTypes}

  @typedoc "One step: its `id`, its `name` when it has one, and the sentence about its connection."
  @type found :: %{id: String.t() | nil, name: String.t() | nil, message: String.t()}

  @doc "The steps of `draft` whose connection is not on `site_id`, in their order."
  @spec steps(map() | nil, String.t() | nil) :: [found()]
  def steps(draft, site_id) do
    for {step, name} <- without(draft, site_id) do
      %{id: Draft.get(step, ["id"]), name: Draft.get(step, ["name"]), message: message(name)}
    end
  end

  @typedoc "One connection to make: its `name`, the `kind` it signs in with, nil when nothing says it, and the ids of the `steps` that name it."
  @type wanted :: %{name: String.t(), kind: String.t() | nil, steps: [String.t() | nil]}

  @doc """
  The connections the steps of `draft` name and `site_id` does not have, each once, in the order of the
  steps. Its kind is what the draft's template says it needs, else that of the code host whose step
  names it (`MishkaAutomation.Coding.Host`).
  """
  @spec wanted(map() | nil, String.t() | nil) :: [wanted()]
  def wanted(draft, site_id) do
    case without(draft, site_id) do
      [] -> []
      steps -> draft |> template_kinds(site_id) |> each_once(steps)
    end
  end

  defp each_once(kinds, steps) do
    by_name = Enum.group_by(steps, fn {_step, name} -> key(name) end, &elem(&1, 0))

    for {_step, name} <- Enum.uniq_by(steps, fn {_step, name} -> key(name) end) do
      same = by_name[key(name)]
      kind = kinds[key(name)] || Enum.find_value(same, &host_kind(Draft.get(&1, ["type"])))
      %{name: String.trim(name), kind: kind, steps: Enum.map(same, &Draft.get(&1, ["id"]))}
    end
  end

  # Each step that names a connection the site does not have, with that name.
  defp without(_draft, nil), do: []

  defp without(draft, site_id) do
    missing = draft |> PutStepTypes.connections() |> missing(site_id)

    for %{} = step <- in_order(draft, missing),
        name = Draft.get(step, ["settings", "connection"]),
        is_binary(name) and key(name) in missing,
        do: {step, name}
  end

  defp template_kinds(draft, site_id) do
    with key when is_binary(key) <- Draft.get(draft, ["metadata", "template"]),
         {:ok, entry} <- Template.fetch(key, %{site_id: site_id}) do
      for %{name: "" <> name, connection_kind: "" <> kind} <- entry.needs,
          into: %{},
          do: {key(name), kind}
    else
      _no_template -> %{}
    end
  end

  defp host_kind("" <> type) do
    Enum.find_value(Plugins.all(:coding_hosts), fn host ->
      if String.starts_with?(type, Plugins.key(host) <> "."), do: host.info().connection_kind
    end)
  end

  defp host_kind(_no_type), do: nil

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
