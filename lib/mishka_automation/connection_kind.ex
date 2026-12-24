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
  only for a connection whose kind `sends?` and a request over https
  (`MishkaAutomation.Connection.Address`); what it adds goes on that one request and is never
  written anywhere. A kind that only checks what comes in (a webhook secret) does not define it.

  A kind of one service may say more, each optional: `check/2` is its own "Test it", when one
  `GET` to the address says too little; `labels/0` and `setup_note/0` are the words of its settings
  in the New connection form.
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

    field :token?, boolean(),
      default: false,
      derives: "validate(boolean)",
      doc:
        "Whether its secret is one word, a token: one pasted with a space in it is refused at its field."

    callback :attach,
             [req :: Req.Request.t(), settings :: struct() | nil, secret :: String.t()],
             Req.Request.t(),
             optional: true,
             doc:
               "The request a step is about to send, signed with the built settings and the opened secret."

    callback :check,
             [
               connection :: MishkaAutomation.Connection.t(),
               attach :: (Req.Request.t() -> Req.Request.t())
             ],
             %{
               outcome: :answered | :refused | :failed,
               status: pos_integer() | nil,
               message: String.t() | nil
             },
             optional: true,
             doc: """
             What "Test it" found, asked through `MishkaAutomation.StepType.Net` with `attach`, which signs
             each request. `:refused` says that the other side does not take the secret, `:failed` that the
             connection cannot be used as it is or that nothing was learned; `message` is what a person
             reads. Without it "Test it" sends one `GET` to the connection's address and reads its status.
             """

    callback :labels, [], %{atom() => String.t()},
      optional: true,
      doc:
        "The words of its settings' fields, by name; a field it does not name is read from its name."

    callback :setup_note, [], String.t(),
      optional: true,
      doc: "One sentence under its settings: what a person should know before they fill them in."
  end

  @doc "The keys of the kinds a step may send, after the kind's plugins had their say."
  @spec sent_keys() :: [String.t()]
  def sent_keys do
    for module <- MishkaAutomation.Plugins.all(:connection_kinds),
        MishkaAutomation.Plugins.values(module).sends?,
        do: MishkaAutomation.Plugins.key(module)
  end
end
