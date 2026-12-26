# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Asker do
  @moduledoc """
  Who asked for a run that a chat message started (#48, ADR 0090), and so what the run may read for
  them. Such a run acts as its workflow's owner, but its answer goes to somebody else, so what its
  steps look up for a message is held to whoever wrote it:

  | Who wrote it | Its agent steps and its Knowledge searches read |
  |---|---|
  | a guest, and anybody in a room others read | what a signed-out visitor of the site may (`MishkaAutomation.Bots.Guests`) |
  | a person who linked their account, in a private chat | what they may themselves, asked as them |

  The message says who it was, never its text (`MishkaAutomation.Hooks.ChatStarts` puts `person` in the
  run's input). A person who is gone, or not of this site any more, is a guest.

  A linked person's agent step has only the tools that the workflow's owner may use too, so a workflow
  never reads through who asks more than its author could have it read. What such a run keeps, it keeps as
  its owner.

  A step whose author chose what it reads ("Use a CMS tool", a file of Knowledge) still reads as the owner.
  An answer made after one that may hold more than the asker may read waits for a person (`read_more?/2`,
  `MishkaAutomation.Channels.Reply`). What an "HTTP request" reads with a connection's key is its author's
  to decide: no rule can see whose it is.
  """

  alias MishkaAutomation.Bots.{Guests, Tools}
  alias MishkaAutomation.Channels.People
  alias MishkaAutomation.{Plugins, Run, StepRun}
  alias MishkaCmsCore.Accounts.User

  require Ash.Query

  @type t :: :guest | %User{}

  # They read as the owner, whatever they hand on, or bring what another run read.
  @reads_as_owner ~w(flow.subflow agent.session team.give)
  @file_of_knowledge "knowledge.read_file"
  @tool "cms.tool_call"
  @script "script.lua"

  @doc "Who asked for `run`, or nil when no chat message started it. One read for a linked person."
  @spec of(map()) :: t() | nil
  def of(%{started_by_kind: :chat, input: %{"person" => id}, site_id: site_id})
      when is_binary(id),
      do: People.person(id, site_id) || :guest

  def of(%{started_by_kind: :chat}), do: :guest
  def of(_run), do: nil

  @doc "Who asked for the run `run_id` of `site_id` (`of/1`). One read more."
  @spec of_run(String.t(), String.t()) :: t() | nil
  def of_run(run_id, site_id) do
    Run
    |> Ash.Query.filter(id == ^run_id)
    |> Ash.Query.select([:started_by_kind, :input, :site_id])
    |> Ash.read_one!(tenant: site_id, authorize?: false)
    |> of()
  end

  @doc """
  Whether one of `step_runs`, what the run did so far, may have read more than `asker` may: a tool they
  may not use, another workflow, a coding agent, a team of bots, a script with another extension's functions, or a step type of another
  extension that looks something up. `steps` are the run's steps by their id.
  """
  @spec read_more?(t(), {[StepRun.t()], %{String.t() => map()}, String.t()}) :: boolean()
  def read_more?(asker, {step_runs, steps, site_id}),
    do: Enum.any?(step_runs, &more?(&1.type, &1, asker, {steps, site_id}))

  defp more?(type, _step_run, _asker, _run) when type in @reads_as_owner, do: true
  defp more?(@file_of_knowledge, _step_run, asker, _run), do: asker == :guest

  defp more?(@tool, %{tool: name}, asker, {_steps, site_id}),
    do: not may?(asker, is_binary(name) && Tools.named(name, site_id))

  defp more?(@script, %{step_id: id}, _asker, {steps, _site_id}),
    do: calls_another?(get_in(steps, [id, "settings", "code"]) || "")

  defp more?(type, _step_run, _asker, _run) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> not own?(module) and looks_up?(Plugins.values(module))
      :error -> true
    end
  end

  defp may?(_asker, tool) when tool in [nil, false], do: false
  defp may?(:guest, tool), do: Guests.may?(tool)
  defp may?(person, tool), do: Tools.may_use?(tool, person)

  # Automation's other steps read as whoever asked, or only what they are given. Of another extension's,
  # what writes, asks or steers looks nothing up.
  defp looks_up?(%{kind: kind, effect: effect}),
    do: kind in [:tool, :agent, :check, :ai] and effect == :none

  defp own?(module), do: Application.get_application(module) == :mishka_automation

  # The functions of `"automation:script_api"`: Knowledge's read for whoever asked.
  defp calls_another?(code) do
    MishkaAutomation.Events.script_api()
    |> MishkaInstaller.Event.Hook.call(%{modules: []})
    |> Map.get(:modules, [])
    |> Enum.reject(&own?/1)
    |> Enum.any?(&String.contains?(code, scope(&1)))
  end

  defp scope(module), do: module.scope() |> List.wrap() |> Enum.join(".")
end
