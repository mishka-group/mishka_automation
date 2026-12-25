# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Door.Wire do
  @moduledoc """
  How the makers of models are asked: a module for each way of asking, which the config
  `:mishka_runner, :wires` lists. `MishkaRunner.Door.Wires.Anthropic`, `Responses` and `Chat` ship. An
  agent's settings name one by its `key/0`.

  `MishkaRunner.Door.Route` reads the request, the model and the answer; a wire knows only the words:

    * `carries/1`, the header that holds the key.
    * `paths/0`, what may be asked there: `:ask` costs money, `:free` does not. Nothing else passes.
    * `ask/1`, the request as it goes on. What would make the maker fetch, run or ask something on its
      own side is refused, since the box may reach only its list. What makes the same answer dearer than
      its price, or asks another model, is taken out.
    * `used/2`, the tokens an answer tells of, whole or one event of a stream at a time.
  """

  @typedoc "The tokens known so far; `out` only once it is the last word."
  @type known :: %{
          optional(:in) => non_neg_integer(),
          optional(:out) => non_neg_integer(),
          optional(:cache_read) => non_neg_integer(),
          optional(:cache_write) => non_neg_integer()
        }

  @callback key() :: String.t()
  @doc "The header that carries the `key` of the models."
  @callback carries(key :: String.t()) :: {String.t(), String.t()}
  @doc "The paths below the address of the models, and whether asking there costs money."
  @callback paths() :: %{String.t() => :ask | :free}
  @doc "The names of the agent's own headers that go on."
  @callback headers() :: [String.t()]
  @doc "The request as it goes on, with the most tokens its answer may have."
  @callback ask(map()) :: {:ok, map(), pos_integer()} | {:refuse, String.t()}
  @doc "`known` with what `said` adds, an answer or one event of it, and whether that was the end."
  @callback used(map(), known()) :: {known(), boolean()}

  @ours [
    MishkaRunner.Door.Wires.Anthropic,
    MishkaRunner.Door.Wires.Responses,
    MishkaRunner.Door.Wires.Chat
  ]

  # What an answer may have when neither the request nor the wire says so.
  @most 128_000

  @doc "The wires of this program, by key."
  @spec all() :: %{String.t() => module()}
  def all, do: :mishka_runner |> Application.get_env(:wires, @ours) |> Map.new(&{&1.key(), &1})

  @doc "The first of `given` that is a number of tokens, or the most an answer has anywhere."
  @spec most([term()]) :: pos_integer()
  def most(given), do: Enum.find(given, @most, &(is_integer(&1) and &1 > 0))

  @doc "Why `body` is refused for a tool that runs on the maker's side, or `:ok`; `own?` knows the agent's own by their type."
  @spec own_tools(map(), (String.t() | nil -> boolean())) :: :ok | {:refuse, String.t()}
  def own_tools(%{"tools" => tools}, own?) when is_list(tools),
    do: Enum.find_value(tools, :ok, &with(:ok <- own_tool(&1, own?), do: nil))

  def own_tools(%{"tools" => tools}, _own?) when not is_nil(tools),
    do: {:refuse, "The tools of a question are a list."}

  def own_tools(_body, _own?), do: :ok

  # A group of tools holds more of them.
  defp own_tool(tool, own?) do
    type = if is_map(tool), do: tool["type"], else: "unknown"

    if (is_nil(type) or is_binary(type)) and own?.(type),
      do: own_tools(tool, own?),
      else:
        {:refuse,
         "The tool #{inspect(type)} runs at the model's maker, and this box may not use it."}
  end

  @doc "Why a part of a message with a picture or a file at an `address` is refused: the maker would fetch or look it up."
  @spec elsewhere() :: {:refuse, String.t()}
  def elsewhere,
    do:
      {:refuse,
       "A picture or a file is sent as it is, not as an address or a number the model's maker would look up."}

  @doc "The counts of `usage` that are there, `names` says under which name."
  @spec counts(map(), [{atom(), String.t()}]) :: known()
  def counts(usage, names),
    do:
      for(
        {kind, name} <- names,
        is_integer(usage[name]),
        into: %{},
        do: {kind, max(usage[name], 0)}
      )
end
