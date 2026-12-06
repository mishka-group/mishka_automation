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
