# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.RecordingTest do
  @moduledoc """
  How long a recording says it is (#316), read from files of each format an encoder wrote (2.4
  seconds of a tone, `test/support/fixtures/knowledge/recordings/`), and `nil`, never a raise,
  for one that is cut short or is no recording.
  """
  use ExUnit.Case, async: true

  import MishkaAutomation.Test.Knowledge, only: [recording: 1]

  alias MishkaAutomation.AI.Recording

  doctest MishkaAutomation.AI.Recording

  @fixtures Path.expand("../../support/fixtures/knowledge/recordings", __DIR__)

  defp tone(format), do: File.read!(Path.join(@fixtures, "tone." <> format))

  test "every format says its own length, rounded up" do
    for format <- ~w(mp3 m4a ogg webm),
        do: assert({format, Recording.seconds(tone(format))} == {format, 3})

    assert Recording.seconds(recording(90)) == 90
  end

  test "an mp3 with no count of its frames is measured by its size and bitrate" do
    # 32 kbit/s, 44.1 kHz: 4000 bytes a second.
    frames = <<0xFF, 0xFB, 0x10, 0xC0>> <> :binary.copy(<<0>>, 39_996)
    assert Recording.seconds(frames) == 10
  end

  test "a file that says nothing has no length, and the most it may hold comes from its size" do
    assert Recording.seconds("not a recording") == nil
    assert Recording.seconds("") == nil
    assert Recording.most_seconds(:binary.copy("x", 20_000)) == 11
    assert Recording.most_seconds(recording(5)) == 5
  end

  test "a file cut anywhere is never a raise" do
    for format <- ~w(mp3 m4a ogg webm), bytes = tone(format), at <- 0..400 do
      assert Recording.most_seconds(binary_part(bytes, 0, at)) > 0
    end

    for at <- 0..60, do: assert(Recording.seconds(binary_part(recording(1), 0, at)) in [nil, 1])
  end
end
