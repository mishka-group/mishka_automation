# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ConnectionKind do
  @moduledoc """
  How a connection signs in (`MishkaAutomation.Connection`): an API key in a header, a bearer
  token, a name and a password, a webhook secret. An extension adds its own on
  `"automation:connection_kinds"` (`MishkaAutomation.Plugins`), the way it adds a group rule:

      defmodule MyExtension.ConnectionKinds.Signed do
        use MishkaAutomation.ConnectionKind,
          key: "my_extension.signed",
          label: "A signed request",
          summary: "Signs each request with the secret.",
          sends?: true

        @impl true
        def headers(_settings, secret), do: %{"x-signature" => sign(secret)}
      end

  The values are checked when the kind compiles, and its text is translated by `info/0`
  (`GuardedStruct.Contract`).

  `settings` is the guarded_struct of what the kind keeps beside its secret (a header's name, an
  account's name): never a secret. The New connection form draws its fields from it.

  `headers/2` is called only while a step runs, with the built settings and the opened secret, and
  only for a connection whose kind `sends?`; what it answers goes on that one request and is
  never written anywhere.
  """

  use GuardedStruct

  guardedstruct gettext: MishkaCmsCore.Gettext do
    field :key, String.t(),
      enforce: true,
      derives: "validate(string, regex=^[a-z][a-z0-9_]*(\\.[a-z][a-z0-9_]*)?$)",
      doc: "Its key, unique among connection kinds."

    field :label, String.t(),
      enforce: true,
      translate: true,
      doc: ~s[The name a page shows, as an answer to "How does it sign in?".]

    field :summary, String.t(),
      enforce: true,
      translate: true,
      doc: "One sentence on how it signs in."

    field :settings, module(),
      doc: "The guarded_struct module of what it keeps beside its secret, or nil."

    field :sends?, boolean(),
      enforce: true,
      derives: "validate(boolean)",
      doc: """
      Whether a step may put it on a request it sends. A kind that only checks what comes in (a
      webhook secret) is false: it needs no hosts, and no step can pick it.
      """

    callback :headers,
             [settings :: struct() | nil, secret :: String.t()],
             %{
               optional(String.t()) => String.t()
             },
             doc:
               "The headers it adds to one request, from its built settings and its opened secret."
  end
end

defmodule MishkaAutomation.ConnectionKinds.ApiKey do
  @moduledoc "The core connection kind `api_key`: the secret in a header of each request, `X-Api-Key` unless another is named."

  defmodule Settings do
    @moduledoc "What an API key connection keeps beside its key: the header it goes in."
    use GuardedStruct
    use Gettext, backend: MishkaCmsCore.Gettext

    guardedstruct authorized_fields: true, main_validator: {__MODULE__, :check} do
      field :header, String.t(),
        default: "X-Api-Key",
        derives: "sanitize(trim) validate(string, not_empty, max_len=128)"
    end

    @doc false
    def check(%{header: header} = attrs) when is_binary(header) do
      case Regex.match?(~r/^[A-Za-z0-9!#$%&'*+.^_`|~-]{1,128}$/, String.trim(header)) do
        true ->
          {:ok, attrs}

        false ->
          {:error,
           %{field: :header, action: :header, message: gettext("A header name has no spaces.")}}
      end
    end

    def check(attrs), do: {:ok, attrs}
  end

  use MishkaAutomation.ConnectionKind,
    key: "api_key",
    label: "An API key",
    summary: "A key in a header of each request.",
    settings: Settings,
    sends?: true

  @impl true
  def headers(%{header: header}, secret), do: %{header => secret}
end

defmodule MishkaAutomation.ConnectionKinds.Bearer do
  @moduledoc "The core connection kind `bearer`: the secret after the word Bearer in `Authorization`."
  use MishkaAutomation.ConnectionKind,
    key: "bearer",
    label: "A bearer token",
    summary: "A token after the word Bearer.",
    sends?: true

  @impl true
  def headers(_settings, secret), do: %{"authorization" => "Bearer " <> secret}
end

defmodule MishkaAutomation.ConnectionKinds.Basic do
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
  def headers(%{user: user}, secret),
    do: %{"authorization" => "Basic " <> Base.encode64(user <> ":" <> secret)}
end

defmodule MishkaAutomation.ConnectionKinds.WebhookSecret do
  @moduledoc """
  The core connection kind `webhook_secret`: the other side signs what it sends and the signature
  is checked with it. It is never sent, so it needs no hosts and no step picks it.
  """
  use MishkaAutomation.ConnectionKind,
    key: "webhook_secret",
    label: "A webhook secret",
    summary: "The other side signs what it sends. We check the signature.",
    sends?: false

  @impl true
  def headers(_settings, _secret), do: %{}
end
