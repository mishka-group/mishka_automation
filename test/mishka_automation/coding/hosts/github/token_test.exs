# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Hosts.GitHub.TokenTest do
  @moduledoc """
  The connection kind `github` and its own "Test it": whether GitHub takes the token, and whether
  it shows that it may push. It never says that a token only reads, since GitHub hides the sign at
  times. A kind without a check of its own is tested as before, with one request.
  """
  use MishkaAutomation.Test.Case, async: true

  import MishkaAutomation.Test.CodeShelf

  alias MishkaAutomation.{ConnectionCall, ConnectionChange}

  @unknown "GitHub takes it. We can't tell whether this token may push."

  setup :automation_site

  setup ctx, do: %{connection: connection!(opts(ctx))}

  defp tested(ctx, connection \\ nil) do
    (connection || ctx.connection)
    |> MishkaAutomation.test_connection!(opts(ctx))
    |> then(& &1.__metadata__.test)
    |> Map.update!(:message, &unmarked/1)
  end

  test "can't tell when GitHub shows no sign, or the token has no repository", ctx do
    stand!(%{"GET /user/repos" => [repository()], "GET /repos/#{key()}" => repository()})
    assert %{outcome: :answered, status: 200, message: @unknown} = tested(ctx)

    # A repository that may not be read says nothing either.
    stand!(%{"GET /user/repos" => [repository()]})
    assert %{outcome: :answered, message: @unknown} = tested(ctx)

    stand!(%{"GET /user/repos" => []})
    assert %{outcome: :answered, message: @unknown} = tested(ctx)
  end

  test "does not pass while the token may push and nobody said it may", ctx do
    for list <- [
          {200, [repository()], %{"x-oauth-scopes" => "repo, workflow"}},
          [repository("octo-org/a"), repository()]
        ] do
      stand!(%{
        "GET /user/repos" => list,
        "GET /repos/octo-org/a" => repository("octo-org/a"),
        "GET /repos/#{key()}" => repository(key(), %{"allow_merge_commit" => false})
      })

      assert %{outcome: :failed, message: "This token may push to " <> _where} = tested(ctx)

      said =
        MishkaAutomation.update_connection!(
          ctx.connection,
          %{options: %{"may_push" => true}},
          opts(ctx)
        )

      assert %{outcome: :answered, message: "It may push to " <> _where} = tested(ctx, said)

      MishkaAutomation.update_connection!(said, %{options: %{"may_push" => false}}, opts(ctx))
    end
  end

  test "says that GitHub does not take it, and marks the connection", ctx do
    stand!(%{"GET /user/repos" => {401, %{"message" => "Bad credentials"}}})
    tested = MishkaAutomation.test_connection!(ctx.connection, opts(ctx))

    assert %{outcome: :refused, status: 401} = tested.__metadata__.test
    assert tested.refused_at

    stand!(%{"GET /user/repos" => {429, %{}, %{"retry-after" => "60"}}})
    assert %{outcome: :failed, status: 429} = tested(ctx)
  end

  test "a token that may push is not saved by \"test and save\", unless the box is ticked", ctx do
    stand!(%{"GET /user/repos" => {200, [], %{"x-oauth-scopes" => "repo"}}})
    attrs = %{name: "New", kind: "github", secret: token(), base_url: base(), check: true}

    assert {:error, error} = MishkaAutomation.create_connection(attrs, opts(ctx))
    assert Exception.message(error) =~ "It may push"

    assert {:ok, _saved} =
             attrs
             |> Map.put(:options, %{"may_push" => true})
             |> MishkaAutomation.create_connection(opts(ctx))
  end

  test "\"It may push\" is off, and switching it is kept with who did it", ctx do
    assert ctx.connection.options == %{"may_push" => false}

    MishkaAutomation.update_connection!(
      ctx.connection,
      %{options: %{"may_push" => true}, reason: "Our own release bot"},
      opts(ctx)
    )

    [change | _older] =
      ConnectionChange
      |> Ash.Query.for_read(:of_connection, %{connection_id: ctx.connection.id}, opts(ctx))
      |> Ash.read!()

    assert %{kind: :changed, reason: "Our own release bot"} = change
    assert change.by_id == ctx.admin.id
  end

  test "keeps one line of the test, with nothing of the token", ctx do
    stand!(%{"GET /user/repos" => [repository()], "GET /repos/#{key()}" => repository()})
    tested(ctx)

    assert [%{source: :test, outcome: :answered} = call] = Ash.read!(ConnectionCall, opts(ctx))
    refute inspect(call) =~ token()
  end

  test "a kind without a check of its own asks its address once, and reads the status", ctx do
    warehouse =
      MishkaAutomation.create_connection!(
        %{name: "Warehouse", kind: "bearer", secret: token(), base_url: base() <> "/v1"},
        opts(ctx)
      )

    stand!(%{"GET /v1" => {204, %{}}})

    assert %{outcome: :answered, status: 204, message: nil} =
             MishkaAutomation.test_connection!(warehouse, opts(ctx)).__metadata__.test

    assert_received {:asked, "GET /v1", _request}
    refute_received {:asked, _what, _request}
  end
end
