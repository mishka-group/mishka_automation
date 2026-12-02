# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ConnectionKinds.ApiKey do
  @moduledoc "The core connection kind `api_key`: the secret in a header of each request, `X-Api-Key` unless another is named."
  @behaviour MishkaAutomation.ConnectionKind
  use Gettext, backend: MishkaCmsCore.Gettext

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

  @impl true
  def key, do: "api_key"
  @impl true
  def label, do: gettext("An API key")
  @impl true
  def summary, do: gettext("A key in a header of each request.")
  @impl true
  def settings, do: Settings
  @impl true
  def sends?, do: true
  @impl true
  def headers(%{header: header}, secret), do: %{header => secret}
end

defmodule MishkaAutomation.ConnectionKinds.Bearer do
  @moduledoc "The core connection kind `bearer`: the secret after the word Bearer in `Authorization`."
  @behaviour MishkaAutomation.ConnectionKind
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def key, do: "bearer"
  @impl true
  def label, do: gettext("A bearer token")
  @impl true
  def summary, do: gettext("A token after the word Bearer.")
  @impl true
  def settings, do: nil
  @impl true
  def sends?, do: true
  @impl true
  def headers(_settings, secret), do: %{"authorization" => "Bearer " <> secret}
end

defmodule MishkaAutomation.ConnectionKinds.Basic do
  @moduledoc "The core connection kind `basic`: a name and a password, as HTTP Basic sign-in."
  @behaviour MishkaAutomation.ConnectionKind
  use Gettext, backend: MishkaCmsCore.Gettext

  defmodule Settings do
    @moduledoc "What a name-and-password connection keeps beside its password: the name."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :user, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=200)"
    end
  end

  @impl true
  def key, do: "basic"
  @impl true
  def label, do: gettext("A name and a password")
  @impl true
  def summary, do: gettext("For older services.")
  @impl true
  def settings, do: Settings
  @impl true
  def sends?, do: true
  @impl true
  def headers(%{user: user}, secret),
    do: %{"authorization" => "Basic " <> Base.encode64(user <> ":" <> secret)}
end

defmodule MishkaAutomation.ConnectionKinds.WebhookSecret do
  @moduledoc """
  The core connection kind `webhook_secret`: the other side signs what it sends and the signature
  is checked with it. It is never sent, so it needs no hosts and no step picks it.
  """
  @behaviour MishkaAutomation.ConnectionKind
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def key, do: "webhook_secret"
  @impl true
  def label, do: gettext("A webhook secret")
  @impl true
  def summary, do: gettext("The other side signs what it sends. We check the signature.")
  @impl true
  def settings, do: nil
  @impl true
  def sends?, do: false
  @impl true
  def headers(_settings, _secret), do: %{}
end
