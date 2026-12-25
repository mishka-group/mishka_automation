# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Try do
  @moduledoc """
  What one try of one task has come to: kept in the task's folder after every change, so a runner
  that died goes on from it, and turned into the reports the site gets.

  A line waits in `unsent` until the site took it. Its number goes up by one across the whole try, so
  a report that is sent twice adds nothing there. `tokens`, `spent` and `refused` are the sums of the
  whole try, as the report names them (`test/fixtures/coding/report.json`).
  """

  alias MishkaRunner.{Envelope, Home}

  @most_lines 200
  @most_letters 2_000

  @enforce_keys [:body, :envelope, :session, :until]
  defstruct @enforce_keys ++
              [
                known?: false,
                number: 0,
                turn: 0,
                cost: nil,
                tokens: [],
                spent: nil,
                refused: [],
                crashes: 0,
                unsent: [],
                ended: nil,
                why: nil,
                finished: nil
              ]

  @type t :: %__MODULE__{}

  @kept ~w(body session until known? number turn cost tokens spent refused crashes unsent ended why finished)a

  @doc "A new try of the work in `body`, which must be over at the unix second `now` plus its minutes."
  @spec new(String.t(), Envelope.t(), integer()) :: t()
  def new(body, envelope, now) do
    resumed? = envelope.kind == "resume" and is_binary(envelope.session)

    %__MODULE__{
      body: body,
      envelope: envelope,
      session: if(resumed?, do: envelope.session, else: uuid()),
      known?: resumed?,
      until: now + envelope.minutes * 60
    }
  end

  @doc "The try with a conversation of its own, for an agent that ended before it began one."
  @spec afresh(t()) :: t()
  def afresh(try), do: %{try | session: uuid(), known?: false}

  @doc "Keeps `try` in `folder`."
  @spec keep(t(), String.t()) :: t()
  def keep(try, folder) do
    Home.write!(file(folder), Map.take(try, @kept))
    try
  end

  @doc "The try kept in `folder`."
  @spec read(String.t()) :: {:ok, t()} | :none
  def read(folder) do
    with {:ok, %{"body" => body} = kept} <- Home.read(file(folder)),
         {:ok, envelope} <- Envelope.read(body) do
      sums = %{tokens: kept["tokens"] || [], refused: kept["refused"] || []}

      {:ok,
       @kept
       |> Map.new(&{&1, kept[to_string(&1)]})
       |> Map.merge(sums)
       |> built(envelope)}
    else
      _none -> :none
    end
  end

  defp built(kept, envelope), do: struct!(__MODULE__, Map.put(kept, :envelope, envelope))

  defp file(folder), do: Path.join(folder, "try")

  @doc "Adds what the agent said, a long text as several lines; nothing for a blank one."
  @spec say(t(), String.t(), String.t()) :: t()
  def say(try, text, tag \\ "turn") do
    text
    |> String.replace_invalid()
    |> String.trim()
    |> pieces()
    |> Enum.reduce(try, &line(&2, &1, tag))
  end

  defp pieces(""), do: []

  defp pieces(text) do
    {piece, rest} = String.split_at(text, @most_letters)
    if String.trim(piece) == "", do: pieces(rest), else: [piece | pieces(rest)]
  end

  defp line(try, text, tag) do
    line = %{"number" => try.number + 1, "turn" => try.turn, "tag" => tag, "text" => text}
    %{try | number: try.number + 1, unsent: try.unsent ++ [line]}
  end

  @doc "The next report. The end is in it only with the last of the lines."
  @spec report(t()) :: map()
  def report(try) do
    {lines, more} = Enum.split(try.unsent, @most_lines)

    %{
      "task" => try.envelope.task,
      "attempt" => try.envelope.attempt,
      "session" => try.session,
      "turn" => try.turn,
      "cost" => try.cost,
      "tokens" => try.tokens,
      "spent" => try.spent,
      "refused" => try.refused,
      "lines" => lines,
      "ended" => if(more == [], do: try.ended),
      "why" => if(more == [], do: try.why)
    }
  end

  @doc "The try once the site took `report`."
  @spec taken(t(), map()) :: t()
  def taken(try, %{"lines" => lines}), do: %{try | unsent: Enum.drop(try.unsent, length(lines))}

  @doc "The try with what its door counted (`MishkaRunner.Door.said/1`)."
  @spec counted(t(), map()) :: t()
  def counted(try, %{"tokens" => tokens, "spent" => spent, "refused" => refused}),
    do: %{try | tokens: tokens, spent: spent, refused: refused}

  @doc "What is left to spend, or nil without a limit."
  @spec left(t()) :: number() | nil
  def left(%{envelope: %{dollars: nil}}), do: nil
  def left(%{envelope: %{dollars: dollars}, cost: cost}), do: max(dollars - (cost || 0), 0)

  defp uuid do
    <<a::48, _::4, b::12, _::2, c::62>> = :crypto.strong_rand_bytes(16)
    hex = Base.encode16(<<a::48, 4::4, b::12, 2::2, c::62>>, case: :lower)

    [{0, 8}, {8, 4}, {12, 4}, {16, 4}, {20, 12}]
    |> Enum.map_join("-", fn {from, count} -> binary_part(hex, from, count) end)
  end
end
