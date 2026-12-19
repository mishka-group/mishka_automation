# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.PipeColour do
  @moduledoc """
  A colour a person may give a pipe of the Builder: one dot of the line menu's colour row and one
  choice of the Pipe tab's Colour field. A pipe's colour is the person's and its meaning is its
  kind's (`MishkaAutomation.PipeKind`, ADR 0032): a red condition line is never a failure path.

  The core's are Grey (`plain`), Green (`ok`), Red (`no`), Blue, Purple, Teal and Pink, and Amber
  (`loop`), which stays the loop's and is never offered (`pickable: false`): the canvas routes a
  line of tone `loop` as a loop. An extension adds its own on `"automation:pipe_colours"`
  (`MishkaAutomation.Plugins`), with one hook and one module:

      defmodule MyExtension.PipeColour.Brand do
        use MishkaAutomation.PipeColour,
          key: "my_extension.brand",
          label: "Brand",
          summary: "The shop's own colour.",
          colours: %{line: "#0e7490", fill: "#ecfeff", border: "#a5f3fc", ink: "#155e75"}
      end

  Its tone, the name the pipe stores, is its key with each dot made an underscore
  (`my_extension_brand`, `tone/1`). The workflow's four (`plain`, `ok`, `no`, `loop`) take the
  workflow kind's colours and carry none here; any other needs its `colours` (`line` for the line,
  the ports and the badge, and the badge's `fill`, `border` and `ink`), handed to the canvas each
  time it draws (`edge_colours/0`). A builder colour token (`var(--pb-…)`) follows dark mode.

  Besides the palette, a pipe may have any colour of its own, a `"#rrggbb"` value (`hex?/1`);
  the canvas draws its badge's words black or white, whichever reads better. Such a colour close
  to the loop's amber on a forward line is an Audit warning, never refused (`near_loop?/1`).
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  alias MishkaAutomation.Plugins

  @workflow ~w(plain ok no loop)
  @hex ~r/\A#[0-9a-f]{6}\z/

  guardedstruct main_validator: {__MODULE__, :check} do
    sub_field :colours, struct(),
      doc: """
      Its colours: `line` (its line, ports and badge), and the badge's `fill`, `border` and `ink`.
      Only for a colour that is not one of the workflow's four.
      """ do
      field :line, String.t(), enforce: true, derives: "validate(string, not_empty, max_len=120)"
      field :fill, String.t(), derives: "validate(string, not_empty, max_len=120)"
      field :border, String.t(), derives: "validate(string, not_empty, max_len=120)"
      field :ink, String.t(), derives: "validate(string, not_empty, max_len=120)"
    end

    field :pickable, boolean(),
      default: true,
      derives: "validate(boolean)",
      doc: "Whether a person may pick it for a forward line; the loop's amber may not."

    callback :too_close?, [hex :: String.t()], boolean(),
      doc: """
      Whether a forward line of the colour of its own `hex` (`"#rrggbb"`) may be read as this one,
      so the Audit warns: the loop's amber answers it, as a line of amber is a loop's.
      """,
      optional: true
  end

  @doc false
  @spec check(map()) :: {:ok, map()} | {:error, map()}
  def check(attrs) do
    tone = attrs |> Map.get(:key, "") |> String.replace(".", "_")

    case {tone in @workflow, Map.get(attrs, :colours)} do
      {false, nil} ->
        {:error,
         %{field: :colours, action: :colours, message: "A colour of its own needs its colours."}}

      {true, %{}} ->
        {:error,
         %{
           field: :colours,
           action: :colours,
           message: "A workflow tone (plain, ok, no, loop) keeps the workflow's colours."
         }}

      _fits ->
        {:ok, attrs}
    end
  end

  @doc "The tone a pipe of `colour` stores: its key, each dot an underscore."
  @spec tone(module()) :: String.t()
  def tone(colour), do: colour |> Plugins.key() |> String.replace(".", "_")

  @doc """
  The colours a person may pick, `[{tone, name}]` in the palette's order: every installed colour
  but the loop's amber.
  """
  @spec palette() :: [{String.t(), String.t()}]
  def palette do
    for colour <- Plugins.all(:pipe_colours),
        colour.info().pickable,
        do: {tone(colour), colour.info().label}
  end

  @doc "The name of the colour a pipe of `tone` is drawn in: its palette name, or the hex value."
  @spec name(String.t() | atom() | nil) :: String.t() | nil
  def name(tone) do
    tone = to_string(tone)

    Enum.find_value(Plugins.all(:pipe_colours), fn colour ->
      if tone(colour) == tone, do: colour.info().label
    end) || (hex?(tone) && tone) || nil
  end

  @doc """
  Whether `tone` may be stored on a pipe that goes forwards: a pickable colour of the palette or a
  `"#rrggbb"` value of its own.
  """
  @spec pickable?(term()) :: boolean()
  def pickable?(tone) when is_binary(tone),
    do: hex?(tone) or Enum.any?(palette(), &(elem(&1, 0) == tone))

  def pickable?(_tone), do: false

  @doc "Whether `tone` is a colour of its own, a lower-case `\"#rrggbb\"` value."
  @spec hex?(term()) :: boolean()
  def hex?(tone) when is_binary(tone), do: Regex.match?(@hex, tone)
  def hex?(_tone), do: false

  @doc """
  Whether a forward line of the `"#rrggbb"` colour `hex` may be read as a loop: a colour that is
  not pickable (the loop's amber) says it is too close (`too_close?/1`).
  """
  @spec near_loop?(term()) :: boolean()
  def near_loop?(hex) do
    hex?(hex) and
      Enum.any?(Plugins.all(:pipe_colours), fn colour ->
        not colour.info().pickable and function_exported?(colour, :too_close?, 1) and
          colour.too_close?(hex)
      end)
  end

  @doc """
  The distance of two `"#rrggbb"` colours in plain RGB, 0 for the same colour, about 441 for black
  and white: what a colour's `too_close?/1` may measure by.
  """
  @spec distance(String.t(), String.t()) :: float()
  def distance("#" <> one, "#" <> other) do
    [one, other]
    |> Enum.map(&(&1 |> Base.decode16!(case: :mixed) |> :binary.bin_to_list()))
    |> Enum.zip_with(fn [a, b] -> (a - b) ** 2 end)
    |> Enum.sum()
    |> :math.sqrt()
  end

  @doc """
  The colours of every installed colour that carries its own (not the workflow's four), by tone,
  as the builder takes them (`MishkaCmsCore.Builder.Kind.Document` `edge_colours/0`).
  """
  @spec edge_colours() :: [{String.t(), keyword()}]
  def edge_colours do
    for colour <- Plugins.all(:pipe_colours),
        %{colours: %{} = colours} <- [Plugins.values(colour)],
        do:
          {tone(colour),
           colours |> Map.take([:line, :fill, :border, :ink]) |> Enum.reject(&is_nil(elem(&1, 1)))}
  end
end
