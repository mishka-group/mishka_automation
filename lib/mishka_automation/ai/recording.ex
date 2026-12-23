# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Recording do
  @moduledoc """
  How long a recording is, read from its own bytes before it is sent to a provider
  (`MishkaAutomation.AI.Parser.Recording`): a provider bills speech by the minute, so the budget
  gate holds the price of these seconds, and the usage row keeps them when the provider's answer
  names none.

  It reads what each format says about itself: the header of a `wav`, the movie header of an
  `m4a` or `mp4`, the last page of an `ogg` (Opus or Vorbis), the duration of a `webm`, and the
  frames of an `mp3` (their count when the file says it, else its size at its bitrate). No sound
  is decoded. A file that says nothing answers `nil` (a browser's live `webm` often does).
  """

  @bytes_a_second 2_000

  # The bitrates of an MPEG layer III frame in kbit/s, by its index: MPEG 1, then MPEG 2 and 2.5.
  @mpeg1 {0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320}
  @mpeg2 {0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160}
  @rates %{
    3 => {44_100, 48_000, 32_000},
    2 => {22_050, 24_000, 16_000},
    0 => {11_025, 12_000, 8000}
  }

  @doc """
  The length of the recording `bytes` in whole seconds, rounded up, or `nil` when it does not say.

      iex> format = <<16::32-little, 1::16-little, 1::16-little, 8000::32-little, 16_000::32-little, 0::32>>
      iex> wav = <<"RIFF", 0::32, "WAVEfmt ", format::binary, "data", 40_000::32-little>>
      iex> MishkaAutomation.AI.Recording.seconds(wav)
      3
      iex> MishkaAutomation.AI.Recording.seconds("not a recording")
      nil
  """
  @spec seconds(binary()) :: pos_integer() | nil
  def seconds(<<"RIFF", _size::32, "WAVE", chunks::binary>>), do: chunks |> wav(nil) |> whole()
  def seconds(<<_size::32, "ftyp", _rest::binary>> = bytes), do: bytes |> mp4() |> whole()
  def seconds(<<"OggS", _rest::binary>> = bytes), do: bytes |> ogg() |> whole()
  def seconds(<<0x1A45DFA3::32, _rest::binary>> = bytes), do: bytes |> webm() |> whole()

  def seconds(<<"ID3", _version::16, _flags, a, b, c, d, rest::binary>>) do
    # The size of an ID3 tag is written in seven bits a byte.
    tag = Bitwise.bsl(a, 21) + Bitwise.bsl(b, 14) + Bitwise.bsl(c, 7) + d

    case rest do
      <<_tag::binary-size(^tag), frames::binary>> -> frames |> mp3() |> whole()
      _cut -> nil
    end
  end

  def seconds(bytes) when is_binary(bytes), do: bytes |> mp3() |> whole()

  @doc """
  The most seconds the recording `bytes` may hold: what it says itself (`seconds/1`), else its
  size at #{@bytes_a_second * 8 / 1000} kbit/s, about the lowest a voice note is kept at.
  """
  @spec most_seconds(binary()) :: pos_integer()
  def most_seconds(bytes), do: seconds(bytes) || div(byte_size(bytes), @bytes_a_second) + 1

  defp whole(seconds) when is_number(seconds) and seconds > 0, do: ceil(seconds)
  defp whole(_unsaid), do: nil

  defp wav(
         <<"fmt ", _size::32, _format::32, _rate::32, a_second::32-little, _::binary>> = all,
         _
       ),
       do: next_chunk(all, a_second)

  defp wav(<<"data", size::32-little, _sound::binary>>, a_second)
       when is_integer(a_second) and a_second > 0,
       do: size / a_second

  defp wav(<<_name::32, _rest::binary>> = all, a_second), do: next_chunk(all, a_second)
  defp wav(_end, _a_second), do: nil

  defp next_chunk(<<_name::32, size::32-little, rest::binary>>, a_second) do
    case rest do
      <<_chunk::binary-size(^size), rest::binary>> -> wav(rest, a_second)
      _cut -> nil
    end
  end

  defp next_chunk(_cut, _a_second), do: nil

  defp mp4(bytes) do
    case after_match(bytes, "mvhd") do
      <<0, _flags::24, _dates::64, scale::32, length::32, _::binary>> when scale > 0 ->
        length / scale

      <<1, _flags::24, _dates::128, scale::32, length::64, _::binary>> when scale > 0 ->
        length / scale

      _none ->
        nil
    end
  end

  # The last page says how many samples came before its end.
  defp ogg(bytes) do
    with rate when is_integer(rate) and rate > 0 <- ogg_rate(bytes),
         {at, _length} <- bytes |> :binary.matches("OggS") |> List.last(),
         <<_before::binary-size(^at), "OggS", _head::16, samples::64-little, _::binary>> <- bytes do
      samples / rate
    else
      _unsaid -> nil
    end
  end

  defp ogg_rate(bytes) do
    case {after_match(bytes, "OpusHead"), after_match(bytes, <<1, "vorbis">>)} do
      {<<_opus::binary>>, _vorbis} -> 48_000
      {nil, <<_version::32, _channels, rate::32-little, _::binary>>} -> rate
      _other -> nil
    end
  end

  # Its duration is counted in ticks of `scale` nanoseconds, a million unless it says so.
  defp webm(bytes) do
    head = binary_part(bytes, 0, min(byte_size(bytes), 4096))

    scale =
      case after_match(head, <<0x2AD7B1::24, 0x83>>) do
        <<scale::24, _::binary>> -> scale
        _default -> 1_000_000
      end

    case after_match(head, <<0x4489::16>>) do
      <<0x84, ticks::float-32, _::binary>> -> ticks * scale / 1_000_000_000
      <<0x88, ticks::float-64, _::binary>> -> ticks * scale / 1_000_000_000
      _none -> nil
    end
  end

  # A frame of layer III: eleven bits set, its version, its layer and its bitrate.
  defp mp3(
         <<0x7FF::11, version::2, 1::2, _crc::1, bitrate::4, rate::2, _::18, _::binary>> = bytes
       )
       when version != 1 and bitrate in 1..14 and rate < 3 do
    {bitrates, samples} = if version == 3, do: {@mpeg1, 1152}, else: {@mpeg2, 576}
    head = binary_part(bytes, 0, min(byte_size(bytes), 200))

    case after_match(head, "Xing") || after_match(head, "Info") do
      <<_flags::31, 1::1, frames::32, _::binary>> ->
        frames * samples / elem(@rates[version], rate)

      _none ->
        byte_size(bytes) / (elem(bitrates, bitrate) * 125)
    end
  end

  defp mp3(_other), do: nil

  defp after_match(bytes, pattern) do
    case :binary.match(bytes, pattern) do
      {at, length} -> binary_part(bytes, at + length, byte_size(bytes) - at - length)
      :nomatch -> nil
    end
  end
end
