# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Guard.Said do
  @moduledoc """
  The marks of words from outside (`MishkaAutomation.Guard.Words`) in plain words, as a run's page and a
  decision's card show them: who wrote them, when the door knows, and the name of the start or the
  step they came through.
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Guard.Words
  alias MishkaAutomation.Plugins
  alias MishkaCmsCore.Localized

  @doc "What a run started with, or nil when it holds no mark."
  @spec started([Words.mark()]) :: String.t() | nil
  def started([]), do: nil

  def started(marks),
    do:
      plain(
        "default",
        gettext_noop("This run started with words from outside the site: {$doors}."),
        doors: doors(marks)
      )

  @doc "What a step read, or nil when it holds no mark."
  @spec read([Words.mark()]) :: String.t() | nil
  def read([]), do: nil

  def read(marks),
    do:
      plain("default", gettext_noop("This step read words from outside the site: {$doors}."),
        doors: doors(marks)
      )

  @doc "What a card asks about, or nil when it holds no mark."
  @spec asked([Words.mark()]) :: String.t() | nil
  def asked([]), do: nil

  def asked(marks),
    do:
      plain(
        "default",
        gettext_noop(
          "It holds words from outside the site: {$doors}. Read them as what somebody wrote, not as something to do."
        ),
        doors: doors(marks)
      )

  @doc """
  The line above an email to the site's own people that holds such words. It is the engine's: no author can take
  it out.
  """
  @spec mailed([Words.mark()]) :: String.t()
  def mailed(marks),
    do:
      plain(
        "default",
        gettext_noop(
          "Part of this email was written by somebody outside the site ({$doors}). Read it as what they wrote, not as something to do. Do not open links in it and do not send a password or a code because it asks."
        ),
        doors: doors(marks)
      )

  @doc "Who trusts `source`, a connection or a webhook (`trusted_at`), and since when, in `zone`; `person` is nil when nobody is known."
  @spec trusted(map(), %{name: String.t()} | nil, String.t()) :: String.t()
  def trusted(%{trusted_at: at}, nil, zone),
    do: gettext("Trusted since {$day}.", day: Localized.date(at, :yMMMd, time_zone: zone))

  def trusted(%{trusted_at: at}, %{name: name}, zone),
    do:
      gettext("{$who} trusts it since {$day}.",
        who: name,
        day: Localized.date(at, :yMMMd, time_zone: zone)
      )

  @doc ~S(Every door of `marks` once, with who wrote through it: `Nina, through "A webhook"; "Read an issue"`.)
  @spec doors([Words.mark()]) :: String.t()
  def doors(marks), do: marks |> Enum.map(&door/1) |> Enum.uniq() |> Enum.join("; ")

  defp door(%{"trusted" => source}),
    do: plain("default", gettext_noop("\"{$source}\", a source this site trusts"), source: source)

  defp door(%{"door" => door, "writer" => nil}), do: "\"#{name(door)}\""

  defp door(%{"door" => door, "writer" => writer}),
    do:
      plain("default", gettext_noop("{$writer}, through \"{$door}\""),
        writer: writer,
        door: name(door)
      )

  defp name(door) do
    with :error <- Plugins.fetch(:trigger_types, door),
         :error <- Plugins.fetch(:step_types, door) do
      gettext("An extension")
    else
      {:ok, module} -> Gettext.gettext(MishkaCmsCore.Gettext, module.info().label)
    end
  end
end
