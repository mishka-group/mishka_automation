# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.ChannelRequest do
  @moduledoc """
  What a `MishkaAutomation.Channel` may send, checked on each save, each refusal one sentence
  under its field:

    * `path` is a path under the connection's address: it starts with `/`, holds only the
      characters of a URL path and query, and no `//`, `..`, `\\`, scheme or placeholder, so the
      signed request can never go to another host (`path?/1`);
    * `body` is JSON once its placeholders are masked, an object or a list, and its placeholders
      are only `{{text}}`, `{{to}}` and `{{subject}}` (`placeholders/0`);
    * `key_header`, when given, is the name of a header that signs nothing and says nothing of the
      request itself (`key_header?/1`), so the key never takes the place of the connection's own;
    * `connection` names a connection of the channel's site of a kind that is sent
      (`MishkaAutomation.ConnectionKind.sent_keys/0`): one read, by name, whoever saves it, since
      the connection's secret is never read here.

  A bad path, header and body are refused together, each under its field; the connection is read
  only once they pass, so a refused save costs no query. Each sentence is an `"errors"` message
  that mishka_gervaz translates once where it shows it, and a JSON example or a placeholder in
  it is a var (`%{example}`), so its braces never reach the message parser.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.StepType.{Helpers, Http}

  @placeholders ~w(text to subject)
  @reserved ~w(host content-type content-length transfer-encoding connection accept accept-encoding user-agent)
  @path ~r/\A\/[A-Za-z0-9\-._~!$&'()*+,;=:@%\/?]*\z/

  @doc "Every placeholder a body may hold; any other is refused, so a body never reads a run."
  @spec placeholders() :: [String.t()]
  def placeholders, do: @placeholders

  @doc """
  Whether `path` is a path under an address and nothing more.

      iex> MishkaAutomation.Resources.Validations.ChannelRequest.path?("/v2/messages?room=ops")
      true
      iex> MishkaAutomation.Resources.Validations.ChannelRequest.path?("//evil.test/x")
      false
      iex> MishkaAutomation.Resources.Validations.ChannelRequest.path?("/a/../b")
      false
  """
  @spec path?(term()) :: boolean()
  def path?(path) when is_binary(path),
    do: Regex.match?(@path, path) and not String.contains?(path, ["//", "..", "://"])

  def path?(_path), do: false

  @doc """
  Whether `name` is a header a key may be sent in: not one that carries a secret, nor one that
  says what the request is.

      iex> MishkaAutomation.Resources.Validations.ChannelRequest.key_header?("idempotency-key")
      true
      iex> MishkaAutomation.Resources.Validations.ChannelRequest.key_header?("authorization")
      false
      iex> MishkaAutomation.Resources.Validations.ChannelRequest.key_header?("content-type")
      false
  """
  @spec key_header?(String.t()) :: boolean()
  def key_header?(name) do
    name = name |> String.trim() |> String.downcase()

    name not in @reserved and not String.starts_with?(name, "x-mishka-") and
      Http.check_headers(%{name => ""}) == :ok
  end

  @impl true
  def validate(changeset, _opts, _context) do
    [
      path(Changeset.get_attribute(changeset, :path)),
      key_header(Changeset.get_attribute(changeset, :key_header)),
      body(Changeset.get_attribute(changeset, :body))
    ]
    |> Enum.reject(&(&1 == :ok))
    |> case do
      [] -> connection(changeset.tenant, Changeset.get_attribute(changeset, :connection))
      refused -> {:error, Enum.map(refused, &elem(&1, 1))}
    end
  end

  defp path(path) do
    case path?(path) do
      true ->
        :ok

      false ->
        {:error,
         field: :path,
         message:
           dgettext_noop(
             "errors",
             "Give a path under the connection's address, like /v2/messages: no full address, no // and no .."
           )}
    end
  end

  defp key_header(nil), do: :ok

  defp key_header(name) do
    case key_header?(name) do
      true ->
        :ok

      false ->
        {:error,
         field: :key_header,
         message:
           dgettext_noop(
             "errors",
             "Give the name of the header the service reads the key in, like Idempotency-Key: not one that signs or describes the request."
           )}
    end
  end

  defp body(body) when is_binary(body) do
    with {:ok, json} when is_map(json) or is_list(json) <-
           body |> Helpers.masked("null") |> JSON.decode(),
         [] <- Helpers.placeholders(body) -- @placeholders do
      :ok
    else
      [_ | _] ->
        {:error,
         field: :body,
         message: dgettext_noop("errors", "The body may hold only %{text}, %{to} and %{subject}."),
         text: "{{text}}",
         to: "{{to}}",
         subject: "{{subject}}"}

      _not_json ->
        {:error,
         field: :body,
         message:
           dgettext_noop("errors", "The body is not JSON: write an object, like %{example}."),
         example: ~s({"text": "{{text}}"})}
    end
  end

  defp body(_none), do: :ok

  defp connection(site_id, name) when is_binary(site_id) and not is_nil(name) do
    MishkaAutomation.Connection
    |> Ash.Query.filter(
      name == ^to_string(name) and kind in ^MishkaAutomation.ConnectionKind.sent_keys()
    )
    |> Ash.exists?(tenant: site_id, authorize?: false)
    |> case do
      true ->
        :ok

      false ->
        {:error,
         field: :connection,
         message:
           dgettext_noop("errors", "This site has no connection of this name that may be sent.")}
    end
  end

  defp connection(_site_id, _name), do: :ok
end
