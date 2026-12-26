# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.StartDraft do
  @moduledoc """
  The first draft of a new workflow: the one given (a template or an import), or a workflow
  started empty with no steps yet. The name given wins over the draft's own, and a draft with a
  name needs no other. Only the top two levels, the ones a caller names in code, may have atom
  keys; the rest is kept as given.

  A workflow started empty from the "New workflow" form also gets the form's answers: the
  sentence of what it does (`meta.description`), its main trigger, the first of `triggers`
  (`trigger_type` and the answers of that type), its level (`limits.level`), who answers its cards (`metadata.cards`), kept until the
  steps that ask read them, how it was started (`metadata.started`), and `metadata.sandbox_first`
  `false` when "Try it in the sandbox first" was turned off (`MishkaAutomation.Workflow.ToDo`). How long a card waits
  and what happens then are the workflow's own settings (`card_wait_hours`, `card_then`).

  The draft is put as `:save_draft` puts one (`MishkaAutomation.Resources.Changes.SaveDraft.put/2`),
  so a run limit it carries is kept on the workflow.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Helpers.Value
  alias MishkaAutomation.Resources.Changes.{Draft, SaveDraft}

  @impl true
  def change(changeset, _opts, _context) do
    draft = changeset |> Changeset.get_argument(:draft) |> first_draft()

    case changeset |> Draft.refuse_kinds(draft) |> Draft.refuse_keys(draft) do
      ^changeset -> started(changeset, draft)
      refused -> refused
    end
  end

  defp started(changeset, draft) do
    draft =
      draft
      |> answered(Changeset.get_argument(changeset, :draft), changeset.arguments)
      |> named(Changeset.get_attribute(changeset, :name))

    changeset
    |> SaveDraft.put(draft)
    |> Changeset.force_change_attributes(card_settings(changeset.arguments))
  end

  # How long its cards wait and what happens then are the workflow's own settings.
  @hours %{"1h" => 1, "4h" => 4, "24h" => 24, "3d" => 72}

  defp card_settings(arguments) do
    %{card_wait_hours: @hours[arguments[:card_wait]], card_then: then(arguments[:card_then])}
    |> Map.reject(fn {_key, value} -> is_nil(value) end)
  end

  defp then(answer) when answer in ["stop", "next", "owner"], do: String.to_existing_atom(answer)
  defp then(_answer), do: nil

  defp first_draft(%{} = draft) when map_size(draft) > 0, do: Value.string_keys(draft)
  defp first_draft(_draft), do: %{"triggers" => [%{"type" => "manual"}], "steps" => []}

  defp answered(draft, given, _arguments) when is_map(given) and map_size(given) > 0, do: draft

  defp answered(draft, _given, arguments) do
    draft
    |> put_in_draft(["triggers"], triggers(arguments))
    |> put_in_draft(["meta", "description"], arguments[:description])
    |> put_in_draft(["limits", "level"], arguments[:level])
    |> put_in_draft(["metadata", "cards"], cards(arguments))
    |> put_in_draft(["metadata", "started"], arguments[:start_with])
    |> put_in_draft(
      ["metadata", "sandbox_first"],
      if(arguments[:sandbox_first] == false, do: false)
    )
  end

  defp triggers(%{trigger_type: type} = arguments) when is_binary(type),
    do: [%{"type" => type} |> put_in_draft(["settings"], settings(type, arguments))]

  defp triggers(_arguments), do: nil

  defp settings("schedule", arguments) do
    %{
      "cron" => cron(arguments[:how_often] || "day", arguments[:cron]),
      "timezone" => arguments[:timezone] || "Etc/UTC"
    }
  end

  defp settings("event", %{event: event}) when is_binary(event), do: %{"event" => event}
  defp settings("webhook", arguments), do: %{"verify" => arguments[:verify] || "hmac_sha256"}
  defp settings("chat", arguments), do: %{"channel" => arguments[:channel]}
  defp settings("signal", arguments), do: %{"name" => arguments[:signal]}
  defp settings(_type, _arguments), do: nil

  @doc """
  The cron line of a form's "How often" (`15m`, `hour`, `day`, `week`, or `cron` with the line
  typed), shared by the "New workflow" form and the trigger form.
  """
  @spec cron(String.t(), String.t() | nil) :: String.t()
  def cron("15m", _cron), do: "*/15 * * * *"
  def cron("hour", _cron), do: "0 * * * *"
  def cron("week", _cron), do: "0 2 * * 1"
  def cron("cron", cron) when is_binary(cron), do: cron
  def cron(_day, _cron), do: "0 2 * * *"

  @doc "The \"How often\" choice a cron line was made from: `cron` for a line typed by hand."
  @spec how_often(String.t() | nil) :: String.t()
  def how_often("*/15 * * * *"), do: "15m"
  def how_often("0 * * * *"), do: "hour"
  def how_often("0 2 * * *"), do: "day"
  def how_often("0 2 * * 1"), do: "week"
  def how_often(_cron), do: "cron"

  defp cards(%{answered_by: [_ | _] = people}), do: %{"answered_by" => people}
  defp cards(_arguments), do: nil

  defp put_in_draft(draft, _path, nil), do: draft

  defp put_in_draft(draft, [key], value), do: Map.put(draft, key, value)

  defp put_in_draft(draft, [key | rest], value),
    do:
      Map.put(
        draft,
        key,
        put_in_draft(Value.string_keys(Map.get(draft, key) || %{}), rest, value)
      )

  defp named(draft, name) when is_binary(name),
    do:
      Map.update(draft, "meta", %{"name" => name}, &Map.put(Value.string_keys(&1), "name", name))

  defp named(draft, _name), do: draft
end
