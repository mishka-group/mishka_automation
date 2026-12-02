# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ConnectionKind do
  @moduledoc """
  How a connection signs in (`MishkaAutomation.Connection`): an API key in a header, a bearer
  token, a name and a password, a webhook secret. The core's are in
  `MishkaAutomation.ConnectionKinds`; an extension adds its own on
  `"automation:connection_kinds"` (`MishkaAutomation.Plugins`), the way it adds a group rule:

      defmodule MyExtension.ConnectionKinds.Signed do
        @behaviour MishkaAutomation.ConnectionKind
        use Gettext, backend: MishkaCmsCore.Gettext

        @impl true
        def key, do: "my_extension.signed"
        @impl true
        def label, do: gettext("A signed request")
        @impl true
        def summary, do: gettext("Signs each request with the secret.")
        @impl true
        def settings, do: nil
        @impl true
        def sends?, do: true
        @impl true
        def headers(_settings, secret), do: %{"x-signature" => sign(secret)}
      end

  `settings/0` is the guarded_struct of what the kind keeps beside its secret (a header's name, an
  account's name): never a secret. The New connection form draws its fields from it.

  `headers/2` is called only while a step runs, with the built settings and the opened secret, and
  only for a connection whose kind `sends?/0`; what it answers goes on that one request and is
  never written anywhere.
  """

  @doc "Its key, unique among connection kinds."
  @callback key() :: String.t()
  @doc "The name a page shows, as an answer to \"How does it sign in?\"."
  @callback label() :: String.t()
  @doc "One sentence on how it signs in."
  @callback summary() :: String.t()
  @doc "The guarded_struct module of what it keeps beside its secret, or nil."
  @callback settings() :: module() | nil
  @doc """
  Whether a step may put it on a request it sends. A kind that only checks what comes in (a
  webhook secret) answers false: it needs no hosts, and no step can pick it.
  """
  @callback sends?() :: boolean()
  @doc "The headers it adds to one request, from its built settings and its opened secret."
  @callback headers(settings :: struct() | nil, secret :: String.t()) :: %{
              optional(String.t()) => String.t()
            }
end
