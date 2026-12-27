# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.CodeShelf do
  @moduledoc """
  GitHub as the coding agents' tests see it: `stand!/1` answers each request a test names and tells
  the test about it, and no test reaches GitHub.

  **The answers are written from the docs, not recorded** (docs.github.com, REST API version
  `2026-03-10`, read on 2026-12-23): the fields Automation reads, with the names and the shapes the
  pages give. What a real token is shown has to be seen on a real one once.
  """

  import ExUnit.Assertions, only: [refute: 2]

  @base "https://93.184.215.14"
  @token "github_" <> "pat_never_said_9f3c"
  @key "octo-org/site"
  @sha String.duplicate("a", 40)
  @tree String.duplicate("b", 40)

  def base, do: @base
  def token, do: @token
  def key, do: @key
  def sha, do: @sha
  def tree, do: @tree

  @doc "A connection of the kind `github` on the site of `opts`."
  def connection!(opts, attrs \\ %{}) do
    %{name: "Code", kind: "github", secret: @token, base_url: @base}
    |> Map.merge(attrs)
    |> MishkaAutomation.create_connection!(opts)
  end

  @doc """
  Answers `routes`, `%{"GET /user/repos" => answer}`: an answer is JSON, `{status, json}`,
  `{status, json, headers}`, `{:text, words}`, or a function of the request that gives one. The test is sent
  `{:asked, "GET /user/repos", request}`, its `request` with `:query`, `:body` and `:headers`.
  """
  def stand!(routes) do
    test = self()

    MishkaAutomation.Test.Case.stub_net(fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      asked = conn.method <> " " <> conn.request_path

      request = %{
        query: URI.decode_query(conn.query_string),
        body: if(body == "", do: nil, else: JSON.decode!(body)),
        headers: Map.new(conn.req_headers)
      }

      send(test, {:asked, asked, request})
      routes |> Map.get(asked, {404, %{"message" => "Not Found"}}) |> answered(request, conn)
    end)
  end

  @doc "A GitHub that must not be asked."
  def silent! do
    MishkaAutomation.Test.Case.stub_net(fn conn ->
      refute conn.method, "GitHub was asked"
      conn
    end)
  end

  defp answered(answer, request, conn) when is_function(answer, 1),
    do: request |> answer.() |> answered(request, conn)

  defp answered({:text, words}, _request, conn), do: Req.Test.text(conn, words)
  defp answered({status, json}, request, conn), do: answered({status, json, %{}}, request, conn)

  defp answered({status, json, headers}, _request, conn) do
    headers
    |> Enum.reduce(conn, fn {name, value}, conn ->
      Plug.Conn.put_resp_header(conn, name, value)
    end)
    |> Plug.Conn.put_status(status)
    |> Req.Test.json(json)
  end

  defp answered(json, request, conn), do: answered({200, json}, request, conn)

  @doc "A repository, as a list and its own address answer it to a token that only reads."
  def repository(key \\ @key, attrs \\ %{}) do
    Map.merge(
      %{
        "full_name" => key,
        "name" => key |> String.split("/") |> List.last(),
        "html_url" => "https://github.com/" <> key,
        "default_branch" => "main",
        "private" => true,
        "archived" => false
      },
      attrs
    )
  end

  @doc "A branch with its last commit."
  def branch(name, attrs \\ %{}) do
    Map.merge(
      %{
        "name" => name,
        "commit" => %{"sha" => @sha, "commit" => %{"tree" => %{"sha" => @tree}}},
        "protected" => false
      },
      attrs
    )
  end

  @doc "A pull request of the branch `name`."
  def pull(name, number \\ 7, sha \\ @sha, key \\ @key),
    do: %{
      "number" => number,
      "html_url" => "https://github.com/#{key}/pull/#{number}",
      "state" => "open",
      "draft" => true,
      "head" => %{"ref" => name, "sha" => sha, "repo" => %{"full_name" => key}}
    }

  @doc "The answers with which a pull request of `agent/fix-12` opens, `more` over them."
  def ready(more \\ %{}) do
    Map.merge(
      %{
        "GET /repos/#{@key}" => repository(),
        "GET /repos/#{@key}/branches/agent%2Ffix-12" => branch("agent/fix-12"),
        "GET /repos/#{@key}/pulls" => [],
        "POST /repos/#{@key}/pulls" => {201, pull("agent/fix-12")}
      },
      more
    )
  end

  @doc "What such a pull request is asked for with."
  def proposal(attrs \\ %{}),
    do:
      Map.merge(
        %{
          branch: "agent/fix-12",
          base: "",
          tree: @tree,
          title: "The cart keeps its lines",
          body: "It lost them on a reload.",
          draft?: true
        },
        attrs
      )
end
