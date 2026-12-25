# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Triggers.Answer.Shape do
  @moduledoc """
  How the data of a CMS event becomes a run's input, and how the run's answer goes back into it
  (`t:MishkaAutomation.Triggers.Events.answer/0`, #146).

  ## A changeset

  The input is the record as it would be saved: its public attributes that are not sensitive, with
  the proposed values over the kept ones, and `action`, the name of the action that asks. The step
  "Answer the caller" says:

    * `allow`: yes or no (`true`, `"true"`, `"yes"`, `false`, `"false"`, `"no"`);
    * `reason`, when it is no: the sentence the person reads on the form;
    * `field`, when the sentence belongs under one field: its name.

  A no is one more error on the changeset, as the core's `PluginBeforeHook` reads it.

  ## A value

  With `{:key, :price}` the answer's `price` is put under the data's key `:price`, as the plain
  value the step handed out: a text, a number, yes or no, a list or a map.

  ## An extension's own

  `{MyShop.Answers, :discount}` is called with the event's data and the answer (a map with text
  keys) and gives `{:ok, data}`, the data as it goes back, or `:error` for an answer it cannot use.
  It runs in the asking run's helper, never in the action's own process, so a raise there is a run
  that did not answer.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Triggers.Events

  @yes [true, "true", "yes", "1", 1]
  @no [false, "false", "no", "0", 0]
  @longest 300

  @typedoc "What an answer does to the event's data (`put/2`)."
  @type decision ::
          :pass
          | {:refuse, String.t() | nil, atom() | nil}
          | {:put, atom() | String.t(), term()}
          | {:replace, term()}

  @doc "The names an Answer step must hand out for an event answered the way `answer` says."
  @spec needed(Events.answer()) :: [String.t()]
  def needed(:changeset), do: ["allow"]
  def needed({:key, name}), do: [to_string(name)]
  def needed(_own), do: []

  @doc "The input of the run that answers: the event's `data` as plain values with text keys."
  @spec input(term()) :: map()
  def input(%Changeset{data: data, attributes: attributes, action: action}) do
    data
    |> Map.merge(attributes)
    |> Events.fields()
    |> Map.put_new("action", to_string(action.name))
  end

  def input(%{} = data), do: Events.fields(data)
  def input(_other), do: %{}

  @doc """
  What `said`, the answer of a run, does to `data`: `{:ok, decision}`, or `:error` for an answer
  that does not say what the event asks.
  """
  @spec decide(Events.answer(), map(), term()) :: {:ok, decision()} | :error
  def decide(:changeset, said, data) do
    case said["allow"] |> lower() do
      yes when yes in @yes -> {:ok, :pass}
      no when no in @no -> {:ok, {:refuse, sentence(said["reason"]), field(said["field"], data)}}
      _unread -> :error
    end
  end

  def decide({:key, name}, said, _data) do
    case Map.fetch(said, to_string(name)) do
      {:ok, value} -> {:ok, {:put, name, value}}
      :error -> :error
    end
  end

  def decide({module, function}, said, data) do
    case apply(module, function, [data, said]) do
      {:ok, new_data} -> {:ok, {:replace, new_data}}
      _unread -> :error
    end
  end

  defp lower(text) when is_binary(text), do: text |> String.trim() |> String.downcase()
  defp lower(value), do: value

  defp sentence(text) when is_binary(text) do
    case String.trim(text) do
      "" -> nil
      said -> String.slice(said, 0, @longest)
    end
  end

  defp sentence(_none), do: nil

  defp field(name, %Changeset{resource: resource, action: action}) when is_binary(name) do
    names = Ash.Resource.Info.public_attributes(resource) ++ action.arguments
    Enum.find_value(names, &(to_string(&1.name) == name && &1.name))
  end

  defp field(_none, _data), do: nil

  @doc "`data` with `decision` in it. Total: any data it does not fit goes back as it came."
  @spec put(decision(), term()) :: term()
  def put(:pass, data), do: data

  def put({:refuse, sentence, field}, %Changeset{} = changeset) do
    message = sentence || gettext("A workflow of this site refused this.")

    case field do
      nil -> Changeset.add_error(changeset, message: message)
      field -> Changeset.add_error(changeset, field: field, message: message)
    end
  end

  def put({:put, name, value}, data) when is_map(data) and not is_struct(data),
    do: Map.put(data, name, value)

  def put({:replace, new_data}, _data), do: new_data
  def put(_unfit, data), do: data
end
