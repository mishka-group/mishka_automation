# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Schema.Option do
  @moduledoc """
  One choice of a `select` or `multi_select` field (`MishkaAutomation.Schema.Field`): the value
  stored and the words the form shows. The value is short and plain, so it is safe in a URL, a
  log line and a `derives` string.
  """

  use GuardedStruct

  guardedstruct authorized_fields: true do
    field :value, String.t(),
      enforce: true,
      derives: "sanitize(trim) validate(string, max_len=64, regex=^[A-Za-z0-9_.:-]+$)"

    field :label, String.t(),
      enforce: true,
      derives: "sanitize(trim, squish) validate(string, not_empty, max_len=120)"
  end
end
