# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.WaitReason.Said do
  @moduledoc """
  What a page says of one thing a workflow waits for (`c:MishkaAutomation.WaitReason.said/2`), each a
  part of the answer to what a person asks when they see runs wait: what, since when, who and why,
  what happens next, and what they can press.
  """

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  guardedstruct do
    field :what, String.t(),
      enforce: true,
      derives: "sanitize(trim) validate(string, not_empty, max_len=300)",
      doc: "What is missing, with no full stop: `\"Publish a post\" is off`."

    field :since, struct(), doc: "Since when, a `DateTime`; nil when nobody can say."

    field :by, String.t(),
      derives: "sanitize(trim) validate(optional=[string, max_len=200])",
      doc: "Who made it so, by name."

    field :why, String.t(),
      derives: "sanitize(trim) validate(optional=[string, max_len=500])",
      doc: "Why, in that person's own words."

    field :next, String.t(),
      derives: "sanitize(trim) validate(optional=[string, max_len=300])",
      doc: "What brings it back, a whole sentence."

    field :may, boolean(),
      default: false,
      derives: "validate(boolean)",
      doc: "Whether the reader may bring it back themselves."

    field :who, String.t(),
      derives: "sanitize(trim) validate(optional=[string, max_len=300])",
      doc: "Who can, a whole sentence, for a reader who may not."

    field :link, String.t(),
      derives: "sanitize(trim) validate(optional=[string, max_len=500])",
      doc: "The page where it is changed."

    field :open, String.t(),
      derives: "sanitize(trim) validate(optional=[string, max_len=80])",
      doc: "The words of the button to that page."
  end

  @doc """
  What is missing, who made it so and why, in one sentence, for a notice: `"Publish a post" is off, by
  Sara: "wrong posts went out".`
  """
  @spec sentence(t()) :: String.t()
  def sentence(%__MODULE__{what: what, by: nil, why: nil}), do: what <> "."

  def sentence(%__MODULE__{what: what, by: by, why: nil}),
    do: plain("default", gettext_noop("{$what}, by {$who}."), what: what, who: by)

  def sentence(%__MODULE__{what: what, by: nil, why: why}),
    do: plain("default", gettext_noop(~s({$what}: "{$why}".)), what: what, why: bare(why))

  def sentence(%__MODULE__{what: what, by: by, why: why}),
    do:
      plain("default", gettext_noop(~s({$what}, by {$who}: "{$why}".)),
        what: what,
        who: by,
        why: bare(why)
      )

  defp bare(why), do: String.trim_trailing(why, ".")
end
