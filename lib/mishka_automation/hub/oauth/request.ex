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

  ## Calls a minute

  The consent page (`GET` and `POST /oauth/authorize`) and the token address, with revocations, are
  counted per caller's address and site (`left/3`, `MishkaCmsCore.Runtime.States.RateLimitState`,
  under `"hub:oauth:<kind>:<site id>:<address>"`): #{30} a minute each, then `429` with the time
  to wait. A developer sets each:

      config :mishka_automation, MishkaAutomation.Hub.OAuth.Request,
        authorize_a_minute: 30,
        token_a_minute: 30
  """

  alias MishkaAutomation.Hub.Strict
  alias MishkaCmsCore.Runtime.States.RateLimitState

  @biggest 16 * 1024
  @a_minute 30
  @options %{authorize: :authorize_a_minute, token: :token_a_minute}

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
  Counts one `kind` request (`:authorize` or `:token`) from `address` (`MishkaAutomation.Hub.Auth.address/1`)
  on `site_id`: `:ok` while the address has calls left this minute, else `{:slow_down, ms}`, the
  time until it has. No query.
  """
  @spec left(:authorize | :token, String.t(), String.t()) :: :ok | {:slow_down, pos_integer()}
  def left(kind, site_id, address) when is_map_key(@options, kind) do
    case RateLimitState.hit("hub:oauth:#{kind}:#{site_id}:#{address}", 60_000, a_minute(kind)) do
      {:allow, _count} -> :ok
      {:deny, wait} -> {:slow_down, max(wait, 1)}
    end
  end

  @doc "How many `kind` requests one address may make on a site in a minute (see the moduledoc)."
  @spec a_minute(:authorize | :token) :: pos_integer()
  def a_minute(kind) when is_map_key(@options, kind),
    do:
      Keyword.get(
        Application.get_env(:mishka_automation, __MODULE__, []),
        @options[kind],
        @a_minute
      )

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
