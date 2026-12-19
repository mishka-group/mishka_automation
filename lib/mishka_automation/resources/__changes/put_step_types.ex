# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.PutStepTypes do
  @moduledoc """
  Keeps which step types a `MishkaAutomation.Workflow` holds (#63, "Used by"), so one indexed read
  finds every workflow that holds a type:

    * `live_step_types`, the types of its live version, set when a version is made (any action
      that sets `live_version_id`: the draft is then the version's own);
    * `step_types`, those of its draft and of its live version together, set whenever the draft
      or the live version changes;
    * `connections`, the names of the connections the steps of its draft and of its live version
      name in their settings (`"connection"`, as `MishkaAutomation.StepType.Http` keeps it), in
      lower case as a connection's name is matched whatever its case, kept the same way, so a connection's page finds what uses it in one read (#72, "Used by");
    * `tools`, the Library tools its "Use a CMS tool" steps call (`cms.tool_call`, its `tool`),
      kept the same way, so a tool's page finds what calls it in one read
      (`MishkaAutomation.Tools.Use`);
    * `channels`, the channel keys its "Send a message" steps send through (`cms.send_message`,
      its `channel`), kept the same way, so a channel in use is not removed
      (`MishkaAutomation.Resources.Validations.ChannelUnused`).

  Its hook is added after the action's own (`:create`'s first draft, `:save_draft`, `:publish`),
  so it reads the draft the action put.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Resources.Changes.{Draft, StepTypesOn}

  @send_message "cms.send_message"

  @impl true
  def change(changeset, _opts, _context), do: Changeset.before_action(changeset, &put/1)

  defp put(changeset) do
    held = Changeset.get_attribute(changeset, :draft)
    draft = types(held)
    named = connections(held)
    called = tools(held)
    sent = channels(held)

    cond do
      Changeset.changing_attribute?(changeset, :live_version_id) ->
        Changeset.force_change_attributes(changeset, %{
          live_step_types: draft,
          step_types: draft,
          live_connections: named,
          connections: named,
          live_tools: called,
          tools: called,
          live_channels: sent,
          channels: sent
        })

      Changeset.changing_attribute?(changeset, :draft) ->
        live = Changeset.get_attribute(changeset, :live_step_types) || []
        live_named = Changeset.get_attribute(changeset, :live_connections) || []
        live_called = Changeset.get_attribute(changeset, :live_tools) || []
        live_sent = Changeset.get_attribute(changeset, :live_channels) || []

        Changeset.force_change_attributes(changeset, %{
          step_types: Enum.uniq(draft ++ live),
          connections: Enum.uniq(named ++ live_named),
          tools: Enum.uniq(called ++ live_called),
          channels: Enum.uniq(sent ++ live_sent)
        })

      true ->
        changeset
    end
  end

  @doc "The step type keys a draft holds, each once, in their order."
  @spec types(map() | nil) :: [String.t()]
  def types(draft), do: draft |> StepTypesOn.held() |> Enum.map(& &1.type) |> Enum.uniq()

  @doc "The connection names the steps of a draft name in their settings, in lower case, each once."
  @spec connections(map() | nil) :: [String.t()]
  def connections(draft) when is_map(draft) do
    for step <- List.wrap(Draft.get(draft, ["steps"])),
        is_map(step),
        name = Draft.get(step, ["settings", "connection"]),
        is_binary(name) and String.trim(name) != "",
        uniq: true,
        do: name |> String.trim() |> String.downcase()
  end

  def connections(_draft), do: []

  @doc "The tools the \"Use a CMS tool\" steps of a draft call (`MishkaAutomation.Tools.Use.tool_of/1`), each once."
  @spec tools(map() | nil) :: [String.t()]
  def tools(draft) when is_map(draft) do
    for step <- List.wrap(Draft.get(draft, ["steps"])),
        is_map(step),
        name = MishkaAutomation.Tools.Use.tool_of(step),
        is_binary(name),
        uniq: true,
        do: name
  end

  def tools(_draft), do: []

  @doc "The channel keys the \"Send a message\" steps of a draft send through, each once."
  @spec channels(map() | nil) :: [String.t()]
  def channels(draft) when is_map(draft) do
    for step <- List.wrap(Draft.get(draft, ["steps"])),
        is_map(step),
        Draft.get(step, ["type"]) == @send_message,
        key = Draft.get(step, ["settings", "channel"]),
        is_binary(key) and key != "",
        uniq: true,
        do: key
  end

  def channels(_draft), do: []
end
