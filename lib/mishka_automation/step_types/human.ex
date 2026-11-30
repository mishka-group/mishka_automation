# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypes.Human do
  @moduledoc """
  What the two human step types share: the settings of a question to a person, the decision a
  step stops on, and how its timeout is read. `MishkaAutomation.StepTypes.Approval` asks yes or
  no; `MishkaAutomation.StepTypes.Question` asks for a form, an admin-made
  `MishkaAutomation.Schema`.

  `answered_by` names who may answer, each as `user:<id>`, `role:<name>` or
  `permission:<area>`; the Decisions page (#11, #36) shows the card only to them.
  """

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Schema

  guardedstruct authorized_fields: true do
    field :prompt, String.t(),
      enforce: true,
      derives: "sanitize(trim) validate(string, not_empty, max_len=2000)"

    field :answered_by, list(),
      enforce: true,
      derives:
        "sanitize(uniq) validate(list, not_empty, max_len=20, each=[string, regex=^(user|role|permission):[A-Za-z0-9_:*.-]{1,120}$])"

    field :timeout_hours, integer(),
      default: 72,
      derives: "validate(integer, min_len=1, max_len=720)"

    field :on_timeout, String.t(),
      default: "reject",
      derives: "sanitize(trim, downcase) validate(enum=String[reject::approve::fail])",
      doc:
        "What an approval does when nobody answers in time. A question times out as `timed_out`, or fails with `fail`."

    field :form, struct(),
      struct: Schema,
      doc: "The form a question asks: an admin-made shape. An approval has none."
  end

  @doc "The decision a human step stops on."
  @spec decision(String.t(), t(), map()) :: map()
  def decision(kind, settings, context) do
    now = Map.get(context, :now) || DateTime.utc_now()

    %{
      kind: kind,
      prompt: settings.prompt,
      answered_by: settings.answered_by,
      form: settings.form,
      expires_at: DateTime.add(now, settings.timeout_hours * 3600, :second)
    }
  end

  @doc "The error of a step that waited too long and was set to fail."
  @spec timed_out() :: String.t()
  def timed_out, do: gettext("Nobody answered in time.")
end
