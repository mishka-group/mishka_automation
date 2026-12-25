# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Agent.Setting do
  @moduledoc """
  Which model an agent asks, and where: what the machine's owner says in this program's environment. For the
  agent `opencode`:

  | Name | What it says |
  |---|---|
  | `MISHKA_RUNNER_OPENCODE_MODEL` | the model, by the name the site has a price for |
  | `MISHKA_RUNNER_OPENCODE_ADDRESS` | where its maker or a gateway is asked, such as `https://api.example.com/v1` |
  | `MISHKA_RUNNER_OPENCODE_WIRE` | how it is asked there (`MishkaRunner.Door.Wire`): `anthropic`, `openai_responses` or `openai_chat` |
  | `MISHKA_RUNNER_OPENCODE_KEY` | the name of the variable that holds the key |

  What is not said is as the agent has it (`c:MishkaRunner.Agent.usual/0`), so Claude Code and Codex need only their
  model and their key. An `http://` address is one of the machine's own network, as for a model that runs there: with a name
  that leads out into the world nothing is asked, since the key would go there in clear.

  The key stays in this program: `door/3` is what the door asks with, and an agent in its box never gets it.
  """

  alias MishkaRunner.Door.Wire

  @enforce_keys [:agent, :model, :address, :wire, :key]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          agent: module(),
          model: String.t() | nil,
          address: String.t() | nil,
          wire: module() | nil,
          key: String.t() | nil
        }

  @doc "What this machine says for `agent`."
  @spec read(module()) :: t()
  def read(agent) do
    said = fn name ->
      from = "MISHKA_RUNNER_#{String.upcase("#{agent.key()}_#{name}")}"
      if System.get_env(from) in [nil, ""], do: agent.usual()[name], else: System.get_env(from)
    end

    %__MODULE__{
      agent: agent,
      model: said.(:model),
      address: said.(:address),
      wire: Wire.all()[said.(:wire)],
      key: said.(:key)
    }
  end

  @doc "Whether the key is there."
  @spec key?(t()) :: boolean()
  def key?(setting), do: secret(setting) != nil

  @doc "The key, for hiding it in what is told."
  @spec secret(t()) :: String.t() | nil
  def secret(%{key: nil}), do: nil
  def secret(%{key: name}), do: if(System.get_env(name) != "", do: System.get_env(name))

  @doc "What is missing before the agent can ask `model`, in words for the task, or nil."
  @spec missing(t(), String.t() | nil) :: String.t() | nil
  def missing(setting, model) do
    cond do
      model == nil -> "Neither the task nor this machine names a model."
      setting.address == nil -> "This machine does not say where the model of the agent is asked."
      setting.wire == nil -> "This machine does not say how the model of the agent is asked."
      not key?(setting) -> "This machine has no key for the model of the agent."
      true -> nil
    end
  end

  @doc "What the door asks `models` with, each by the site's name for it (`t:MishkaRunner.Door.Route.model/0`)."
  @spec door(t(), [String.t()]) :: MishkaRunner.Door.Route.model()
  def door(setting, models) do
    %{
      address: setting.address |> String.trim_trailing("/") |> above(setting.wire),
      wire: setting.wire,
      key: fn -> secret(setting) end,
      models: Map.new(models, &{setting.agent.asks(&1), &1}),
      near?: String.starts_with?(setting.address, "http://")
    }
  end

  # A wire's paths begin with the version where its maker writes it as part of the address.
  defp above(address, wire) do
    versioned? = Enum.any?(Map.keys(wire.paths()), &String.starts_with?(&1, "/v1/"))
    if versioned?, do: String.replace_suffix(address, "/v1", ""), else: address
  end
end
