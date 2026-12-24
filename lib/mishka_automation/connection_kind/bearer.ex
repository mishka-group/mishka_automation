# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ConnectionKind.Bearer do
  @moduledoc "The core connection kind `bearer`: the secret after the word Bearer in `Authorization`."
  use MishkaAutomation.ConnectionKind,
    key: "bearer",
    label: "A bearer token",
    summary: "A token after the word Bearer.",
    sends?: true,
    token?: true

  @impl true
  def attach(req, _settings, secret), do: Req.merge(req, auth: {:bearer, secret})
end
