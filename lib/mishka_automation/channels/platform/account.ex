# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Platform.Account do
  @moduledoc """
  A site's account on a chat platform, as a platform's callbacks are handed it
  (`MishkaAutomation.Channels.Platform`): a plain value with its secrets opened, for one call.

  `settings` is the platform's own guarded struct without its secrets, and `secrets` holds those by
  name, opened for this call alone. They are never in `inspect/1`, and never kept or logged.
  `address` is where the platform sends this account's events, nil while it has none; `external_id`
  is who the account is on the platform, nil before the first `check/1`. `way` is the key of the way it
  listens in, one of the platform's own (`MishkaAutomation.Channels.Platform.Guide`), nil for its first.
  """

  use GuardedStruct

  @derive {Inspect, except: [:secrets]}
  guardedstruct authorized_fields: true do
    field :id, String.t(), enforce: true, derives: "validate(uuid)"
    field :site_id, String.t(), enforce: true, derives: "validate(uuid)"

    field :platform, String.t(),
      enforce: true,
      derives: "validate(string, not_empty, max_len=80)"

    field :name, String.t(), derives: "validate(optional=[string, max_len=200])"
    field :external_id, String.t(), derives: "validate(optional=[string, max_len=200])"

    field :listening, atom(),
      default: :webhook,
      derives: "validate(enum=Atom[webhook::poll::socket])"

    field :way, String.t(), derives: "validate(optional=[string, max_len=40])"
    field :address, String.t(), derives: "validate(optional=[string, max_len=2000])"
    field :settings, struct()
    dynamic_field :secrets, default: %{}
  end
end
