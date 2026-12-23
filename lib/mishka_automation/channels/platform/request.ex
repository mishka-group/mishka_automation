# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Platform.Request do
  @moduledoc """
  What reached a site from a chat platform, as a platform's callbacks are handed it
  (`MishkaAutomation.Channels.Platform`): the raw body, byte for byte as it came, since a signature
  is over that and nothing else; the headers, their names in small letters; and when it arrived.

  It says nothing about where it came from, on purpose: an address proves nothing. Neither the body
  nor the headers are in `inspect/1`: one holds what people wrote, the others may hold a secret.
  """

  use GuardedStruct

  @derive {Inspect, except: [:body, :headers]}
  guardedstruct authorized_fields: true do
    field :method, atom(), default: :post, derives: "validate(enum=Atom[post::get])"
    dynamic_field :headers, default: %{}
    field :body, binary(), default: ""
    field :at, DateTime.t(), enforce: true, validator: {MishkaAutomation.Channels.Heard, :time}
  end
end
