# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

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
