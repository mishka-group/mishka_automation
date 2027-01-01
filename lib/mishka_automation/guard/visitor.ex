# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Guard.Visitor do
  @moduledoc """
  What a run reads for somebody outside the site who asked for it (#390, ADR 0100): what a signed-out visitor of
  the site may, and nothing else. An agent step whose run was started with words from outside holds to it
  (`MishkaAutomation.AI.StepType.Agent.Tools`), whatever its instructions or those words say.

    * **A tool its extension opened to anyone** (`open_to: :anyone`) is read as nobody
      (`MishkaAutomation.Hub.Open`), so its own policy lets nobody in and its answer holds only its open fields.
    * **Every other tool that reads** is not offered.
    * **A tool that changes something** is offered as its run's person has it, and asks a person first
      (`MishkaAutomation.Guard.Floor`).
  """

  alias MishkaAutomation.Guard.Words
  alias MishkaAutomation.Hub.{Caller, Group, Open, Tool}

  @doc """
  Whether a run with `data` was asked for by somebody outside the site: its input has a mark of no source the site
  trusts.
  """
  @spec asked?(map() | nil) :: boolean()
  def asked?(%{"touched" => %{"input" => [_one | _more] = marks}}),
    do: Words.strangers(marks) != []

  def asked?(_data), do: false

  @doc "Whether an agent in such a run is offered `tool`."
  @spec may?(Tool.t()) :: boolean()
  def may?(%{risk: :read} = tool), do: open?(tool) or is_binary(Map.get(tool, :server_id))
  def may?(_asks_a_person), do: true

  @doc "Whether `tool` is read as nobody."
  @spec open?(Tool.t()) :: boolean()
  def open?(%{risk: :read, open_to: :anyone}), do: true
  def open?(_tool), do: false

  @doc "Who calls `tool` in such a run that `caller` runs: nobody for an open read, else the caller."
  @spec caller(Caller.t(), Tool.t()) :: Caller.t()
  def caller(%Caller{site_id: site_id} = caller, %{name: name} = tool) do
    case open?(tool) do
      true ->
        Open.caller(site_id, %Group{
          key: "open",
          label: "open",
          access: :open,
          open_to: :anyone,
          holds: :picked,
          tools: [name],
          reads_only: true
        })

      false ->
        caller
    end
  end
end
