# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ConnectionKind do
  @moduledoc """
  How a connection signs in (`MishkaAutomation.Connection`): an API key in a header, a bearer
  token, a name and a password, a webhook secret. An extension adds its own on
  `"automation:connection_kinds"` (`MishkaAutomation.Plugins`), the way it adds a group rule.

  A kind is a Req plugin: `attach/3` takes the `Req.Request` a step is about to send and returns
  it signed, the way `ReqS3.attach/2` does. What Req already knows is one line (`auth:`,
  `aws_sigv4:`); anything else is a Req request step, which sees the final method, URL and body:

      defmodule MyExtension.ConnectionKind.Hmac do
        use MishkaAutomation.ConnectionKind,
          key: "my_extension.hmac",
          label: "A signed request",
          summary: "Signs the time and the body of each request with the secret.",
          sends?: true

        @impl true
        def attach(req, _settings, secret),
          do: Req.Request.append_request_steps(req, hmac: &sign(&1, secret))

        defp sign(request, secret) do
          time = to_string(System.os_time(:second))
          mac = :crypto.mac(:hmac, :sha256, secret, time <> "." <> (request.body || ""))

          request
          |> Req.Request.put_header("x-timestamp", time)
          |> Req.Request.put_header("x-signature", Base.encode16(mac, case: :lower))
        end
      end

  The values are checked when the kind compiles, and its text is translated by `info/0`
  (`GuardedStruct.Contract`).

  `settings` is the guarded_struct of what the kind keeps beside its secret (a header's name, an
  account's name): never a secret. The New connection form draws its fields from it.

  `attach/3` is called only while a step runs, with the built settings and the opened secret, and
  only for a connection whose kind `sends?`; what it adds goes on that one request and is never
  written anywhere. A kind that only checks what comes in (a webhook secret) does not define it.
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  guardedstruct do
    field :sends?, boolean(),
      enforce: true,
      derives: "validate(boolean)",
      doc: """
      Whether a step may put it on a request it sends. A kind that only checks what comes in (a
      webhook secret) is false: it needs no hosts, and no step can pick it.
      """

    callback :attach,
             [req :: Req.Request.t(), settings :: struct() | nil, secret :: String.t()],
             Req.Request.t(),
             optional: true,
             doc:
               "The request a step is about to send, signed with the built settings and the opened secret."
  end

  @doc "The keys of the kinds a step may send, after the kind's plugins had their say."
  @spec sent_keys() :: [String.t()]
  def sent_keys do
    for module <- MishkaAutomation.Plugins.all(:connection_kinds),
        MishkaAutomation.Plugins.values(module).sends?,
        do: MishkaAutomation.Plugins.key(module)
  end
end

defmodule MishkaAutomation.ConnectionKind.ApiKey do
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
  def attach(req, %{header: header}, secret), do: Req.Request.put_header(req, header, secret)
end

defmodule MishkaAutomation.ConnectionKind.Bearer do
  @moduledoc "The core connection kind `bearer`: the secret after the word Bearer in `Authorization`."
  use MishkaAutomation.ConnectionKind,
    key: "bearer",
    label: "A bearer token",
    summary: "A token after the word Bearer.",
    sends?: true

  @impl true
  def attach(req, _settings, secret), do: Req.merge(req, auth: {:bearer, secret})
end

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

defmodule MishkaAutomation.ConnectionKind.WebhookSecret do
  @moduledoc """
  The core connection kind `webhook_secret`: the other side signs what it sends and the signature
  is checked with it. It is never sent, so it needs no hosts and no step picks it.
  """
  use MishkaAutomation.ConnectionKind,
    key: "webhook_secret",
    label: "A webhook secret",
    summary: "The other side signs what it sends. We check the signature.",
    sends?: false
end
