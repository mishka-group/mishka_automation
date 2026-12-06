# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ConnectionKind.Basic do
  @moduledoc "The core connection kind `basic`: a name and a password, as HTTP Basic sign-in."

  defmodule Settings do
    @moduledoc "What a name-and-password connection keeps beside its password: the name."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :user, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=200)"
    end
  end

  use MishkaAutomation.ConnectionKind,
    key: "basic",
    label: "A name and a password",
    summary: "For older services.",
    settings: Settings,
    sends?: true

  @impl true
  def attach(req, %{user: user}, secret),
    do: Req.merge(req, auth: {:basic, user <> ":" <> secret})
end
