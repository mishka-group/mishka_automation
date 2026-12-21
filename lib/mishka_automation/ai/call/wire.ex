# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Call.Wire do
  @moduledoc """
  What a model call adds to ReqLLM's own request on the Anthropic Messages wire (#270): a Req
  plugin that `MishkaAutomation.AI.Call` hands ReqLLM in `req_http_options`.

    * With `fallbacks: true` the body carries `fallbacks: "default"`: the provider runs a refused
      request again on another of its models (`beta/0` is the beta header that allows it).
      ReqLLM has no option for the field.
    * An answer's `usage.iterations`, one entry for each attempt the provider made, is kept as
      `"iterations"` in the response's `provider_meta`; ReqLLM drops it.
    * An error answer that names a `retry-after` keeps its headers, so
      `MishkaAutomation.AI.Said.heard/2` waits for the time the provider asked for; ReqLLM's
      Anthropic provider drops them.

  A stream goes to Finch and never through these steps. It keeps an error's headers by itself.
  It is not sent `fallbacks`: ReqLLM drops the `fallback` block that marks where another model
  took over, and Anthropic needs that block back in an agent's next turn.
  """

  alias ReqLLM.Error.API

  @doc "The beta header of Anthropic's server-side fallback, the version that takes `\"default\"`."
  @spec beta() :: String.t()
  def beta, do: "server-side-fallback-2026-07-01"

  @doc "The Req plugin (see the moduledoc). `opts`: `fallbacks`, false by default."
  @spec plugin(keyword()) :: (Req.Request.t() -> Req.Request.t())
  def plugin(opts \\ []) do
    asks = if opts[:fallbacks], do: [ai_fallbacks: &with_fallbacks/1], else: []

    fn request ->
      request
      |> Req.Request.prepend_request_steps(asks)
      |> Req.Request.append_response_steps(ai_heard: &heard/1)
    end
  end

  defp with_fallbacks(%{options: %{json: body}} = request),
    do: Req.merge(request, json: Map.put(body, :fallbacks, "default"))

  defp heard({request, %{status: status} = response}) when status >= 400 do
    case Req.Response.get_header(response, "retry-after") do
      [] -> {request, response}
      _named -> {request, slowed(response)}
    end
  end

  defp heard({request, %{body: %{"usage" => %{"iterations" => attempts}}} = response}),
    do: {request, put_in(response.body["iterations"], attempts)}

  defp heard(answered), do: answered

  defp slowed(response),
    do:
      API.Response.exception(
        reason: "HTTP #{response.status}",
        status: response.status,
        response_body: response.body,
        headers: response.headers
      )
end
