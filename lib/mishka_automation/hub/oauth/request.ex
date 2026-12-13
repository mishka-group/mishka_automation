# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.OAuth.Request do
  @moduledoc """
  What an agent sends the hub's OAuth server (`MishkaAutomationWeb.Hub.OAuthController`,
  `MishkaAutomationWeb.Hub.ConsentController`), checked before the library reads it
  (`check/2`): each parameter the server reads is text (or a list of texts) of a bounded length,
  so a wrong type or a huge value is refused with one sentence that names it.

  The OAuth specs leave these requests open: the authorization and token endpoints "MUST ignore
  unrecognized request parameters" (RFC 6749, 3.1 and 3.2), and registration "MUST ignore any
  client metadata sent by the client that it does not understand" (RFC 7591, 2). So a parameter
  no shape names passes as it came, and is bounded by the body: at most #{16} KiB on a `POST`
  (`biggest/0`).

  | Request | Bounded |
  |---|---|
  | `:token` | `grant_type`, `code`, `code_verifier` (#{43} to #{128}, RFC 7636), `redirect_uri`, `client_id`, `client_secret`, `refresh_token`, `scope`, `resource` |
  | `:revoke` | `token`, `token_type_hint`, `client_id`, `client_secret` |
  | `:register` | `redirect_uris` (at most #{10}), `client_name` (#{200}), `grant_types`, `response_types`, `token_endpoint_auth_method`, `scope`, the `*_uri` fields, `contacts`, `software_id`, `software_version` |
  | `:authorize` | `response_type`, `client_id`, `redirect_uri`, `scope`, `state`, `code_challenge` (at most #{128}: a missing or short one is the library's `invalid_request`, sent back to the agent), `code_challenge_method`, `resource` |

  An address or an id is at most #{2048} letters, a scope #{1024}, a code or a token #{512}.
  """

  alias MishkaAutomation.Hub.Strict

  @biggest 16 * 1024

  defmodule Token do
    @moduledoc "A `POST /oauth/token`, see `MishkaAutomation.Hub.OAuth.Request`."
    use GuardedStruct

    guardedstruct do
      field :grant_type, String.t(), derives: "validate(optional=[string, max_len=64])"
      field :code, String.t(), derives: "validate(optional=[string, max_len=512])"

      field :code_verifier, String.t(),
        derives: "validate(optional=[string, min_len=43, max_len=128])"

      field :redirect_uri, String.t(), derives: "validate(optional=[string, max_len=2048])"
      field :client_id, String.t(), derives: "validate(optional=[string, max_len=2048])"
      field :client_secret, String.t(), derives: "validate(optional=[string, max_len=512])"
      field :refresh_token, String.t(), derives: "validate(optional=[string, max_len=512])"
      field :scope, String.t(), derives: "validate(optional=[string, max_len=1024])"
      field :resource, String.t(), derives: "validate(optional=[string, max_len=2048])"
    end
  end

  defmodule Revoke do
    @moduledoc "A `POST /oauth/revoke`, see `MishkaAutomation.Hub.OAuth.Request`."
    use GuardedStruct

    guardedstruct do
      field :token, String.t(), derives: "validate(optional=[string, max_len=512])"
      field :token_type_hint, String.t(), derives: "validate(optional=[string, max_len=64])"
      field :client_id, String.t(), derives: "validate(optional=[string, max_len=2048])"
      field :client_secret, String.t(), derives: "validate(optional=[string, max_len=512])"
    end
  end

  defmodule Register do
    @moduledoc "A `POST /oauth/register`, see `MishkaAutomation.Hub.OAuth.Request`."
    use GuardedStruct

    guardedstruct do
      field :redirect_uris, list(String.t()),
        derives: "validate(optional=[list, max_len=10, each=[string, max_len=2048]])"

      field :client_name, String.t(), derives: "validate(optional=[string, max_len=200])"

      field :grant_types, list(String.t()),
        derives: "validate(optional=[list, max_len=10, each=[string, max_len=64]])"

      field :response_types, list(String.t()),
        derives: "validate(optional=[list, max_len=10, each=[string, max_len=64]])"

      field :token_endpoint_auth_method, String.t(),
        derives: "validate(optional=[string, max_len=64])"

      field :scope, String.t(), derives: "validate(optional=[string, max_len=1024])"
      field :client_uri, String.t(), derives: "validate(optional=[string, max_len=2048])"
      field :logo_uri, String.t(), derives: "validate(optional=[string, max_len=2048])"
      field :tos_uri, String.t(), derives: "validate(optional=[string, max_len=2048])"
      field :policy_uri, String.t(), derives: "validate(optional=[string, max_len=2048])"

      field :contacts, list(String.t()),
        derives: "validate(optional=[list, max_len=10, each=[string, max_len=256]])"

      field :software_id, String.t(), derives: "validate(optional=[string, max_len=256])"
      field :software_version, String.t(), derives: "validate(optional=[string, max_len=256])"
    end
  end

  defmodule Authorize do
    @moduledoc "A `GET /oauth/authorize`, see `MishkaAutomation.Hub.OAuth.Request`."
    use GuardedStruct

    guardedstruct do
      field :response_type, String.t(), derives: "validate(optional=[string, max_len=32])"
      field :client_id, String.t(), derives: "validate(optional=[string, max_len=2048])"
      field :redirect_uri, String.t(), derives: "validate(optional=[string, max_len=2048])"
      field :scope, String.t(), derives: "validate(optional=[string, max_len=1024])"
      field :state, String.t(), derives: "validate(optional=[string, max_len=2048])"

      field :code_challenge, String.t(), derives: "validate(optional=[string, max_len=128])"

      field :code_challenge_method, String.t(), derives: "validate(optional=[string, max_len=16])"

      field :resource, String.t(), derives: "validate(optional=[string, max_len=2048])"
    end
  end

  @shapes %{token: Token, revoke: Revoke, register: Register, authorize: Authorize}

  @doc "The largest body a `POST` to the OAuth server may send, in bytes."
  @spec biggest() :: pos_integer()
  def biggest, do: @biggest

  @doc """
  Checks `params`, the request `kind` (`:token`, `:revoke`, `:register` or `:authorize`): `:ok`
  or `{:error, sentence}`. No query.

      Request.check(:token, %{"grant_type" => "authorization_code", "code" => ["a"]})
      #=> {:error, "code is text."}
  """
  @spec check(:token | :revoke | :register | :authorize, map()) :: :ok | {:error, String.t()}
  def check(kind, params) when is_map_key(@shapes, kind) and is_map(params) do
    shape = Map.fetch!(@shapes, kind)

    case shape.builder(params) do
      {:ok, _built} -> :ok
      {:error, errors} -> {:error, Strict.sentence(shape, errors)}
    end
  end
end
