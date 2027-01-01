# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.PictureSizes do
  @moduledoc """
  The `sizes` of an `<img>` of the media library (#412): how wide the page draws it, read from the
  Tailwind classes of the picture and of the grid it stands in, so a browser loads the file that fits. A
  picture 16rem wide that says `100vw` loads one as wide as the window.

  Read are a width (`w-64`, `size-16`, `w-1/2`, `w-[18rem]`), a greatest width (`max-w-md`) and the columns
  of a grid (`grid-cols-3`), each from its breakpoint on. What they do not say counts as the whole
  window, so a picture is never loaded smaller than it is drawn.
  """

  @whole "100vw"
  @from %{"sm" => 640, "md" => 768, "lg" => 1024, "xl" => 1280, "2xl" => 1536}
  @named %{
    "3xs" => 16,
    "2xs" => 18,
    "xs" => 20,
    "sm" => 24,
    "md" => 28,
    "lg" => 32,
    "xl" => 36,
    "2xl" => 42,
    "3xl" => 48,
    "4xl" => 56,
    "5xl" => 64,
    "6xl" => 72,
    "7xl" => 80
  }

  @doc """
  The `sizes` of a picture with the classes `own` in an element with the classes `around`.

      iex> MishkaAutomation.Builder.PictureSizes.of("w-64 rounded-xl", nil)
      "16rem"
      iex> MishkaAutomation.Builder.PictureSizes.of("w-full", "grid gap-6 md:grid-cols-3")
      "(min-width: 768px) 34vw, 100vw"
      iex> MishkaAutomation.Builder.PictureSizes.of("w-full max-w-md md:w-96", "flex")
      "(min-width: 768px) 24rem, min(100vw, 28rem)"
      iex> MishkaAutomation.Builder.PictureSizes.of(nil, nil)
      "100vw"
  """
  @spec of(String.t() | nil, String.t() | nil) :: String.t()
  def of(own, around) do
    said = said(own, &width/1) ++ said(around, &columns/1)

    [0 | Map.values(@from)]
    |> Enum.sort()
    |> Enum.map_reduce(%{}, fn from, state ->
      state = for {^from, rule} <- said, into: state, do: rule
      {{from, drawn(state)}, state}
    end)
    |> elem(0)
    |> Enum.dedup_by(&elem(&1, 1))
    |> Enum.reverse()
    |> Enum.map_join(", ", fn
      {0, width} -> width
      {from, width} -> "(min-width: #{from}px) #{width}"
    end)
  end

  defp said(nil, _read), do: []

  defp said(classes, read) do
    for class <- String.split(classes),
        {from, name} <- [from(class)],
        rule <- List.wrap(read.(name)),
        do: {from, rule}
  end

  # A class under another condition, such as hover:w-full, says nothing of the width.
  defp from(class) do
    case String.split(class, ":") do
      [name] -> {0, name}
      [screen, name] -> {@from[screen], name}
      _more -> {nil, class}
    end
  end

  defp width("max-w-" <> most), do: {:most, @named[most] || long(most)}
  defp width("size-" <> width), do: width("w-" <> width)
  defp width("w-" <> width), do: {:width, share(width) || long(width)}
  defp width(_class), do: nil

  defp columns("grid-cols-" <> count) do
    case Integer.parse(count) do
      {count, ""} when count > 0 -> {:columns, count}
      _another -> nil
    end
  end

  defp columns(_class), do: nil

  defp share(width) do
    with [part, whole] <- String.split(width, "/"),
         {part, ""} <- Integer.parse(part),
         {whole, ""} when whole >= part <- Integer.parse(whole) do
      {:share, part / whole}
    else
      _no_share -> nil
    end
  end

  # In rem, as Tailwind's spacing is, a quarter for each step; or a length of its own in brackets.
  defp long("[" <> length) do
    case Regex.run(~r/\A([\d.]+(?:rem|px|vw))\]\z/, length) do
      [_all, length] -> length
      nil -> nil
    end
  end

  defp long(steps) do
    case Float.parse(steps) do
      {steps, ""} -> steps / 4
      _a_word -> nil
    end
  end

  defp drawn(%{width: width} = _fixed) when is_number(width) or is_binary(width), do: css(width)

  defp drawn(state) do
    share = with {:share, share} <- state[:width], do: share
    within = percent((share || 1) / (state[:columns] || 1))

    case state[:most] do
      nil -> within
      most -> "min(#{within}, #{css(most)})"
    end
  end

  defp percent(1.0), do: @whole
  defp percent(share), do: "#{ceil(share * 100)}vw"

  defp css("" <> length), do: length
  defp css(rem) when rem == trunc(rem), do: "#{trunc(rem)}rem"
  defp css(rem), do: "#{rem}rem"
end
