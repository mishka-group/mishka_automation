# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Design.Icons do
  @moduledoc """
  The 86 icons of the Automation design (`develop/mishka_automation_design/kit2/icons.json`), as
  the `d` of one 24 by 24 stroked path each. `MishkaAutomationWeb.Components.glyph/1` draws them.

  Copied from the design, never drawn by hand: when the design adds an icon, regenerate this map
  from `icons.json`. Three are not in it: "minus", "reply", and "down", the arrow of "download"
  without its tray, for the way a list is sorted.
  """

  @icons %{
    "at" =>
      "M12 16a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM16 8v5a2.500 2.500 0 0 0 5 0v-1a9 9 0 1 0-4 7.500",
    "back" => "M15 6l-6 6 6 6",
    "beaker" => "M9 3h6M10 3v6l-5 9a2 2 0 0 0 1.8 3h10.4a2 2 0 0 0 1.8-3l-5-9V3M7.5 15h9",
    "bell" => "M6 16v-5a6 6 0 1 1 12 0v5l2 2H4zM10 20a2 2 0 0 0 4 0",
    "bolt" => "M13 2L4 14h7l-1 8 9-12h-7z",
    "book" =>
      "M12 6c-2-1.5-5-2-8-1.5v13c3-.5 6 0 8 1.5 2-1.5 5-2 8-1.5v-13c-3-.5-6 0-8 1.5zM12 6v13",
    "bot" =>
      "M12 3v3M6 6h12a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2zM9 11v2M15 11v2",
    "branch" => "M6 3v18M18 21v-6a4 4 0 0 0-4-4H6",
    "brush" => "M15 4l5 5-9 9H6v-5zM13 6l5 5",
    "cal" => "M5 6h14v14H5zM5 10h14M9 4v4M15 4v4",
    "chat" => "M4 5h16v11H9l-5 4z",
    "check" => "M5 12.5l4.5 4.5L19 7.5",
    "checkc" => "M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM8.5 12.5l2.5 2.5 4.5-5",
    "chevd" => "M6 9l6 6 6-6",
    "chevr" => "M9 6l6 6-6 6",
    "clock" => "M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM12 7v5l3 2",
    "code" => "M8 8l-4 4 4 4M16 8l4 4-4 4M13.5 5l-3 14",
    "cog" =>
      "M12 9a3 3 0 1 0 0 6 3 3 0 0 0 0-6zM12 3v3M12 18v3M3 12h3M18 12h3M5.6 5.6l2.1 2.1M16.3 16.3l2.1 2.1M5.6 18.4l2.1-2.1M16.3 7.7l2.1-2.1",
    "coin" =>
      "M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM9 9.500h4.500a2 2 0 0 1 0 4H10a2 2 0 0 0 0 4h5M12 7v2.500M12 17v-1",
    "copy" => "M9 9h11v11H9zM5 15H4V4h11v1",
    "data" =>
      "M4 6c0-1.7 3.6-3 8-3s8 1.3 8 3-3.6 3-8 3-8-1.3-8-3zM4 6v12c0 1.7 3.6 3 8 3s8-1.3 8-3V6M4 12c0 1.7 3.6 3 8 3s8-1.3 8-3",
    "doc" => "M7 3h7l5 5v13H7zM14 3v5h5",
    "docs" => "M8 3h8l4 4v10H8zM16 3v4h4M4 7v14h12",
    "dots" => "M5 12h.01M12 12h.01M19 12h.01",
    "down" => "M12 5v14M7 14l5 5 5-5",
    "download" => "M12 4v11M7 11l5 5 5-5M5 19h14",
    "edit" => "M4 20h4L19 9l-4-4L4 16zM13.5 6.5l4 4",
    "ext" => "M14 4h6v6M20 4l-9 9M18 14v6H4V6h6",
    "eye" => "M2 12s4-7 10-7 10 7 10 7-4 7-10 7S2 12 2 12zM12 15a3 3 0 1 0 0-6 3 3 0 0 0 0 6z",
    "filter" => "M4 5h16l-6 8v6l-4-2v-4z",
    "flag" => "M5 21V4h11l-2 4 2 4H5",
    "flow" => "M5 4h5v5H5zM14 15h5v5h-5zM7.5 9v3.5a2 2 0 0 0 2 2H14",
    "folder" => "M3 6h6l2 2h10v11H3z",
    "git" =>
      "M6 4v12M6 16a2 2 0 1 0 0 4 2 2 0 0 0 0-4zM18 8a2 2 0 1 0 0-4 2 2 0 0 0 0 4zM18 8c0 5-12 3-12 8",
    "globe" =>
      "M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM3 12h18M12 3c3 3.5 3 14.5 0 18M12 3c-3 3.5-3 14.5 0 18",
    "grid" => "M4 4h7v7H4zM13 4h7v7h-7zM4 13h7v7H4zM13 13h7v7h-7z",
    "hash" => "M9 4L7 20M17 4l-2 16M4 9h16M3 15h16",
    "history" => "M4 12a8 8 0 1 0 2.500-5.800L4 8.500M4 4v4.500h4.500M12 8v4l3 2",
    "home" => "M3 11l9-7 9 7M5 9.500V20h5v-6h4v6h5V9.500",
    "inbox" => "M4 13l3-8h10l3 8v6H4zM4 13h5l1 2h4l1-2h5",
    "info" => "M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM12 11v5M12 8h.01",
    "key" =>
      "M15 4a5 5 0 1 0 1.400 9.800L21 18.500V21h-2.500v-2H16v-2h-1.500l-2-2A5 5 0 0 0 15 4zM16.500 8.500h.010",
    "lang" =>
      "M4 6h9M8.500 4v2c0 4-2 7-4.500 8.500M6 10c1 2.500 3 4 5.500 5M13 20l4-9 4 9M14.300 17h5.400",
    "laptop" => "M5 5h14v10H5zM2 19h20",
    "layers" => "M12 3l9 5-9 5-9-5zM3 13l9 5 9-5M3 17l9 5 9-5",
    "layout" => "M4 5h7v6H4zM4 14h7v5H4zM14 5h6v14h-6z",
    "link" =>
      "M10 14a4 4 0 0 0 5.7 0l3-3a4 4 0 0 0-5.7-5.7l-1 1M14 10a4 4 0 0 0-5.7 0l-3 3a4 4 0 0 0 5.7 5.7l1-1",
    "list" => "M4 6h16M4 12h16M4 18h16",
    "lock" => "M6 11h12v9H6zM9 11V8a3 3 0 0 1 6 0v3",
    "loop" => "M4 12a8 8 0 0 1 14-5.3L20 9M20 4v5h-5M20 12a8 8 0 0 1-14 5.3L4 15M4 20v-5h5",
    "mail" => "M4 6h16v12H4zM4 7l8 6 8-6",
    "menu" => "M4 7h16M4 12h16M4 17h16",
    "minus" => "M5 12h14",
    "moon" => "M20 14A8 8 0 1 1 10 4a6.5 6.5 0 0 0 10 10z",
    "more" => "M12 6h.01M12 12h.01M12 18h.01",
    "pause" => "M8 5v14M16 5v14",
    "phone" => "M8 3h8a1 1 0 0 1 1 1v16a1 1 0 0 1-1 1H8a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1zM11 18h2",
    "photo" => "M4 5h16v14H4zM4 15l4-4 4 4 3-3 5 5",
    "pin" =>
      "M12 21s7-6.200 7-11a7 7 0 1 0-14 0c0 4.800 7 11 7 11zM12 12.500a2.500 2.500 0 1 0 0-5 2.500 2.500 0 0 0 0 5z",
    "play" => "M7 4.5l12 7.5-12 7.5z",
    "plug" => "M9 3v5M15 3v5M6 8h12v3a6 6 0 0 1-12 0zM12 17v4",
    "plus" => "M12 5v14M5 12h14",
    "pulse" => "M3 12h4l2-6 4 12 3-9 2 3h3",
    "refresh" => "M20 11a8 8 0 1 0-2.3 5.7M20 4v7h-7",
    "route" =>
      "M6 19a2 2 0 1 0 0-4 2 2 0 0 0 0 4zM18 9a2 2 0 1 0 0-4 2 2 0 0 0 0 4zM8 17h5a3 3 0 0 0 3-3v-1a3 3 0 0 0-3-3h-2a3 3 0 0 1-3-3h8",
    "sandbox" => "M4 8l8-4 8 4v8l-8 4-8-4zM4 8l8 4 8-4M12 12v8",
    "search" => "M11 18a7 7 0 1 0 0-14 7 7 0 0 0 0 14zM16.5 16.5L20 20",
    "send" => "M4 12l16-8-6 16-3-7z",
    "server" => "M4 4h16v6H4zM4 14h16v6H4zM8 7h.01M8 17h.01",
    "shield" => "M12 3l8 3v6c0 5-3.5 8-8 9-4.5-1-8-4-8-9V6z",
    "sliders" => "M5 6h8M17 6h2M5 12h2M11 12h8M5 18h10M19 18h0M15 4v4M9 10v4M17 16v4",
    "spark" =>
      "M12 3l1.8 5.2L19 10l-5.2 1.8L12 17l-1.8-5.2L5 10l5.2-1.8zM19 16l.8 2.2L22 19l-2.2.8L19 22l-.8-2.2L16 19l2.2-.8z",
    "split" => "M5 4v6a4 4 0 0 0 4 4h6a4 4 0 0 1 4 4v2M5 20v-6",
    "star" => "M12 3l2.7 5.6 6.1.9-4.4 4.3 1 6.1L12 17l-5.4 2.9 1-6.100L3.200 9.500l6.100-.900z",
    "stop" => "M7 7h10v10H7z",
    "sun" =>
      "M12 16a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM12 3v2M12 19v2M3 12h2M19 12h2M5.600 5.600L7 7M17 17l1.400 1.400M5.600 18.400L7 17M17 7l1.400-1.400",
    "swap" => "M4 8h13l-3-3M20 16H7l3 3",
    "tag" => "M4 4h8l8 8-8 8-8-8zM8.5 8.5h.01",
    "target" =>
      "M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM12 16a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM12 12h.01",
    "trash" => "M5 7h14M9 7V4h6v3M7 7l1 13h8l1-13",
    "trend" => "M4 16l5-5 4 4 7-8M15 7h5v5",
    "undo" => "M9 7L4 12l5 5M4 12h10a6 6 0 0 1 0 12",
    "upload" => "M12 16V5M7 9l5-5 5 5M5 19h14",
    "user" => "M12 12a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM4 21a8 8 0 0 1 16 0",
    "users" =>
      "M9 11a3.5 3.5 0 1 0 0-7 3.5 3.5 0 0 0 0 7zM2.5 20a6.5 6.5 0 0 1 13 0M16 4.5a3.5 3.5 0 0 1 0 6.5M18 14.500a6.500 6.500 0 0 1 3.500 5.500",
    "reply" => "M9 14l-5-5 5-5M4 9h9a7 7 0 0 1 7 7v3",
    "wand" => "M5 19L16 8l-2-2L3 17zM14 4v2M19 9h2M17.500 3.500l-1 1M20.500 12.500l-1-1",
    "warn" => "M12 4l9 15H3zM12 10v4M12 17h.01",
    "x" => "M6 6l12 12M18 6L6 18"
  }

  @doc "Every icon name the design has."
  @spec names() :: [String.t()]
  def names, do: @icons |> Map.keys() |> Enum.sort()

  @doc "The path of one icon, or `nil` for a name the design does not have."
  @spec path(String.t()) :: String.t() | nil
  def path(name) when is_binary(name), do: Map.get(@icons, name)
end
