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
    * `connection` names a connection of the channel's site of a kind that is sent
      (`MishkaAutomation.ConnectionKind.sent_keys/0`): one read, by name, whoever saves it, since
      the connection's secret is never read here.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.StepType.Helpers

  @placeholders ~w(text to subject)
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

  @impl true
  def validate(changeset, _opts, _context) do
    with :ok <- path(Changeset.get_attribute(changeset, :path)),
         :ok <- body(Changeset.get_attribute(changeset, :body)) do
      connection(changeset.tenant, Changeset.get_attribute(changeset, :connection))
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
           gettext(
             "Give a path under the connection's address, like /v2/messages: no full address, no // and no .."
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
         message:
           gettext(
             "The body may hold only \\{\\{text\\}\\}, \\{\\{to\\}\\} and \\{\\{subject\\}\\}."
           )}

      _not_json ->
        {:error,
         field: :body,
         message:
           gettext(~S|The body is not JSON: write an object, like \{"text": "\{\{text\}\}"\}.|)}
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
         message: gettext("This site has no connection of this name that may be sent.")}
    end
  end

  defp connection(_site_id, _name), do: :ok
end
