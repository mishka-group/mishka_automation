# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Conformance.SessionHeader do
  @moduledoc """
  The check `session_header`, for a provider whose row names a session header (a gateway that
  needs a stable id per conversation): the calls of the test carried one id in that header
  (`MishkaAutomation.AI.Call.session/1`) and the provider answered them. It makes no call of its
  own: it reads the answer of `text`.
  """

  use MishkaAutomation.AI.Conformance.Check,
    key: "session_header",
    label: "The session header",
    summary: "Its calls carry one id of the conversation in the header the provider asks for.",
    order: 16

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  @impl true
  def applies?(%{provider: %{session_header: header}}), do: is_binary(header) and header != ""
  def applies?(_model), do: false

  @impl true
  def run(%{answers: %{"text" => _answer}, provider: provider}),
    do:
      {:passed,
       plain(
         "default",
         gettext_noop("Its calls carried one id of the conversation in {$header}."),
         header: provider.session_header
       )}

  def run(_ctx),
    do: {:not_run, plain("default", gettext_noop("Not run: the plain answer failed first."), [])}

  @impl true
  def stand_in(_model), do: []
end
